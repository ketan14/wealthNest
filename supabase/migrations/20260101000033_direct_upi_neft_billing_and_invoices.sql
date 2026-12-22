-- ==============================================================================
-- WealthNest Stage 3A: Zero-Fee Direct UPI / NEFT Billing, Subscriptions & Invoices
-- Migration: 20260101000033_direct_upi_neft_billing_and_invoices.sql
--
-- Provider-agnostic billing schema supporting Direct UPI / NEFT (Phase 3A) now
-- and Razorpay Checkout / Webhooks (Phase 3B) later with zero schema rewrite.
-- ==============================================================================

-- 1. Extend plan_upgrade_requests with payment method, UTR reference, and amount
ALTER TABLE public.plan_upgrade_requests
  ADD COLUMN IF NOT EXISTS payment_method text NOT NULL DEFAULT 'manual_upi'
    CHECK (payment_method IN ('manual_upi', 'manual_neft', 'razorpay', 'complimentary')),
  ADD COLUMN IF NOT EXISTS payment_reference text,
  ADD COLUMN IF NOT EXISTS amount_paise bigint NOT NULL DEFAULT 0 CHECK (amount_paise >= 0),
  ADD COLUMN IF NOT EXISTS billing_interval text NOT NULL DEFAULT 'annual'
    CHECK (billing_interval IN ('monthly', 'annual', 'lifetime'));

-- 2. Provider-agnostic household_subscriptions
CREATE TABLE IF NOT EXISTS public.household_subscriptions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  provider text NOT NULL CHECK (provider IN ('manual_upi', 'manual_neft', 'razorpay', 'complimentary')),
  provider_subscription_id text,
  plan_tier text NOT NULL CHECK (plan_tier IN ('free', 'pro', 'family')),
  billing_interval text NOT NULL DEFAULT 'annual' CHECK (billing_interval IN ('monthly', 'annual', 'lifetime')),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'past_due', 'cancelled', 'expired')),
  current_period_start timestamptz NOT NULL DEFAULT now(),
  current_period_end timestamptz,
  cancel_at_period_end boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uniq_household_subscription UNIQUE (household_id)
);

ALTER TABLE public.household_subscriptions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Household members read own subscription" ON public.household_subscriptions;
CREATE POLICY "Household members read own subscription"
  ON public.household_subscriptions
  FOR SELECT
  TO authenticated
  USING (public.is_household_member(household_id, auth.uid()));

-- 3. Immutable billing_invoices
CREATE TABLE IF NOT EXISTS public.billing_invoices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_number text NOT NULL UNIQUE,
  household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  upgrade_request_id uuid REFERENCES public.plan_upgrade_requests(id) ON DELETE SET NULL,
  provider text NOT NULL CHECK (provider IN ('manual_upi', 'manual_neft', 'razorpay', 'complimentary')),
  payment_reference text,
  plan_tier text NOT NULL CHECK (plan_tier IN ('pro', 'family')),
  billing_interval text NOT NULL DEFAULT 'annual' CHECK (billing_interval IN ('monthly', 'annual', 'lifetime')),
  amount_paise bigint NOT NULL CHECK (amount_paise >= 0),
  currency text NOT NULL DEFAULT 'INR',
  status text NOT NULL DEFAULT 'paid' CHECK (status IN ('paid', 'void', 'refunded')),
  issued_at timestamptz NOT NULL DEFAULT now(),
  issued_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  notes text
);

CREATE INDEX IF NOT EXISTS idx_billing_invoices_household
  ON public.billing_invoices (household_id, issued_at DESC);

ALTER TABLE public.billing_invoices ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Household members read own invoices" ON public.billing_invoices;
CREATE POLICY "Household members read own invoices"
  ON public.billing_invoices
  FOR SELECT
  TO authenticated
  USING (public.is_household_member(household_id, auth.uid()));

-- 4. RPC: submit_direct_payment_upgrade_request
CREATE OR REPLACE FUNCTION public.submit_direct_payment_upgrade_request(
  p_household_id uuid,
  p_requested_plan text,
  p_payment_method text DEFAULT 'manual_upi',
  p_payment_reference text DEFAULT NULL,
  p_amount_paise bigint DEFAULT 0,
  p_billing_interval text DEFAULT 'annual',
  p_user_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_current_plan text;
  v_req_id uuid;
  v_clean_ref text;
  v_combined_notes text;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_household_member(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Permission denied. Caller is not a member of household %.', p_household_id
      USING ERRCODE = '42501';
  END IF;

  IF p_requested_plan NOT IN ('pro', 'family') THEN
    RAISE EXCEPTION 'Requested plan must be pro or family.' USING ERRCODE = '22023';
  END IF;

  IF p_payment_method NOT IN ('manual_upi', 'manual_neft', 'razorpay', 'complimentary') THEN
    RAISE EXCEPTION 'Unsupported payment method %.', p_payment_method USING ERRCODE = '22023';
  END IF;

  SELECT plan_tier INTO v_current_plan
  FROM public.households
  WHERE id = p_household_id;

  v_clean_ref := NULLIF(BTRIM(COALESCE(p_payment_reference, '')), '');
  v_combined_notes := CASE
    WHEN v_clean_ref IS NOT NULL THEN
      '[' || UPPER(REPLACE(p_payment_method, 'manual_', '')) || ' REF: ' || v_clean_ref || ']' ||
      CASE WHEN NULLIF(BTRIM(COALESCE(p_user_notes, '')), '') IS NOT NULL THEN ' ' || BTRIM(p_user_notes) ELSE '' END
    ELSE NULLIF(BTRIM(COALESCE(p_user_notes, '')), '')
  END;

  INSERT INTO public.plan_upgrade_requests (
    user_id,
    household_id,
    current_plan,
    requested_plan,
    status,
    payment_method,
    payment_reference,
    amount_paise,
    billing_interval,
    user_notes
  )
  VALUES (
    v_caller_id,
    p_household_id,
    COALESCE(v_current_plan, 'free'),
    p_requested_plan,
    'pending',
    p_payment_method,
    v_clean_ref,
    GREATEST(0, COALESCE(p_amount_paise, 0)),
    COALESCE(NULLIF(BTRIM(p_billing_interval), ''), 'annual'),
    v_combined_notes
  )
  RETURNING id INTO v_req_id;

  RETURN jsonb_build_object(
    'success', true,
    'request_id', v_req_id,
    'payment_reference', v_clean_ref
  );
END;
$$;

-- 5. RPC: admin_approve_payment_and_issue_invoice
CREATE OR REPLACE FUNCTION public.admin_approve_payment_and_issue_invoice(
  p_request_id uuid,
  p_admin_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_req record;
  v_period_end timestamptz;
  v_invoice_number text;
  v_invoice_id uuid;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL OR NOT public.is_platform_admin(v_caller_id) THEN
    RAISE EXCEPTION 'Platform administrator privileges required.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req
  FROM public.plan_upgrade_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Upgrade request % not found.', p_request_id USING ERRCODE = 'P0002';
  END IF;

  IF v_req.status <> 'pending' THEN
    RAISE EXCEPTION 'Upgrade request % is already %.', p_request_id, v_req.status USING ERRCODE = '22023';
  END IF;

  v_period_end := CASE v_req.billing_interval
    WHEN 'monthly' THEN now() + interval '1 month'
    WHEN 'annual' THEN now() + interval '1 year'
    ELSE NULL
  END;

  -- 1. Approve upgrade request
  UPDATE public.plan_upgrade_requests
  SET status = 'approved',
      admin_notes = COALESCE(NULLIF(BTRIM(p_admin_notes), ''), admin_notes),
      reviewed_by = v_caller_id,
      reviewed_at = now()
  WHERE id = p_request_id;

  -- 2. Activate household plan
  UPDATE public.households
  SET plan_tier = v_req.requested_plan,
      plan_expires_at = v_period_end,
      updated_at = now()
  WHERE id = v_req.household_id;

  -- 3. Upsert active subscription
  INSERT INTO public.household_subscriptions (
    household_id,
    provider,
    plan_tier,
    billing_interval,
    status,
    current_period_start,
    current_period_end,
    updated_at
  )
  VALUES (
    v_req.household_id,
    v_req.payment_method,
    v_req.requested_plan,
    v_req.billing_interval,
    'active',
    now(),
    v_period_end,
    now()
  )
  ON CONFLICT (household_id)
  DO UPDATE SET
    provider = EXCLUDED.provider,
    plan_tier = EXCLUDED.plan_tier,
    billing_interval = EXCLUDED.billing_interval,
    status = 'active',
    current_period_start = now(),
    current_period_end = EXCLUDED.current_period_end,
    cancel_at_period_end = false,
    updated_at = now();

  -- 4. Issue immutable invoice receipt
  v_invoice_number := 'WN-' || to_char(now(), 'YYYY') || '-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', ''), 1, 6));

  INSERT INTO public.billing_invoices (
    invoice_number,
    household_id,
    upgrade_request_id,
    provider,
    payment_reference,
    plan_tier,
    billing_interval,
    amount_paise,
    currency,
    status,
    issued_by,
    notes
  )
  VALUES (
    v_invoice_number,
    v_req.household_id,
    v_req.id,
    v_req.payment_method,
    v_req.payment_reference,
    v_req.requested_plan,
    v_req.billing_interval,
    v_req.amount_paise,
    'INR',
    'paid',
    v_caller_id,
    p_admin_notes
  )
  RETURNING id INTO v_invoice_id;

  RETURN jsonb_build_object(
    'success', true,
    'invoice_id', v_invoice_id,
    'invoice_number', v_invoice_number,
    'plan_tier', v_req.requested_plan,
    'period_end', v_period_end
  );
END;
$$;

REVOKE ALL ON FUNCTION public.submit_direct_payment_upgrade_request(uuid, text, text, text, bigint, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.admin_approve_payment_and_issue_invoice(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_direct_payment_upgrade_request(uuid, text, text, text, bigint, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_approve_payment_and_issue_invoice(uuid, text) TO authenticated;
