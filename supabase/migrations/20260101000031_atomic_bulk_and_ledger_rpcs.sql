-- ==============================================================================
-- WealthNest Stage 1 (Phase 18D Part 2): Atomic Bulk & Ledger Financial RPCs
-- Migration: 20260101000031_atomic_bulk_and_ledger_rpcs.sql
--
-- Completes the remaining transactional, ACID-safe, SECURITY DEFINER RPCs:
-- 1. confirm_cas_import_batch_atomic (FIN-04):
--    Single-transaction CAS / Broker CSV batch import with optional scoped wipe
--    and full rollback on any asset/holding/quota failure.
-- 2. correct_transaction_atomic (FIN-03):
--    Compensating reversal + optional replacement transaction with FOR UPDATE
--    holding quantity adjustment.
-- 3. restore_portfolio_atomic (FIN-05):
--    Single-transaction household backup restore (primary_owner / admin only).
-- 4. transfer_between_accounts_atomic:
--    Cross-household-safe inter-account transfer ledger entry.
-- 5. record_loan_prepayment_atomic:
--    Atomic lump-sum loan principal prepayment, balance update, and auto-close.
-- ==============================================================================

-- Helper: Verify caller is an active household editor (primary_owner, admin, member)
CREATE OR REPLACE FUNCTION public.is_household_editor(
  p_household_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.household_members hm
    WHERE hm.household_id = p_household_id
      AND hm.user_id = p_user_id
      AND hm.status = 'active'
      AND hm.household_role IN ('primary_owner', 'admin', 'member')
  );
$$;

-- Helper: Verify caller is an active household admin or primary_owner
CREATE OR REPLACE FUNCTION public.is_household_admin_or_owner(
  p_household_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.household_members hm
    WHERE hm.household_id = p_household_id
      AND hm.user_id = p_user_id
      AND hm.status = 'active'
      AND hm.household_role IN ('primary_owner', 'admin')
  );
$$;

-- ------------------------------------------------------------------------------
-- 1. confirm_cas_import_batch_atomic (FIN-04)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.confirm_cas_import_batch_atomic(
  p_household_id uuid,
  p_items jsonb,
  p_member_id uuid DEFAULT NULL,
  p_account_id uuid DEFAULT NULL,
  p_visibility text DEFAULT 'household_shared',
  p_wipe_existing_for_member boolean DEFAULT false,
  p_idempotency_key uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_item jsonb;
  v_asset_id uuid;
  v_holding_id uuid;
  v_asset_class text;
  v_instrument_type text;
  v_name text;
  v_isin text;
  v_ticker text;
  v_amc_name text;
  v_currency text;
  v_folio text;
  v_demat text;
  v_scheme_plan text;
  v_quantity numeric;
  v_unit_cost_cents bigint;
  v_current_value_cents bigint;
  v_cost_basis_verified boolean;
  v_imported int := 0;
  v_updated int := 0;
  v_wiped int := 0;
  v_equities_imported int := 0;
  v_equities_updated int := 0;
  v_mf_imported int := 0;
  v_mf_updated int := 0;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_household_editor(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Permission denied. Caller cannot import holdings into household %.', p_household_id
      USING ERRCODE = '42501';
  END IF;

  IF p_visibility NOT IN ('household_shared', 'owner_only', 'restricted') THEN
    RAISE EXCEPTION 'Invalid visibility value %.', p_visibility USING ERRCODE = '22023';
  END IF;

  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' THEN
    RAISE EXCEPTION 'p_items must be a JSON array.' USING ERRCODE = '22023';
  END IF;

  -- Serialize concurrent CAS batch imports for the same household
  PERFORM pg_advisory_xact_lock(hashtext('cas_import:' || p_household_id::text));

  -- Validate member_id / account_id belong to this household if provided
  IF p_member_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.family_members fm
    WHERE fm.id = p_member_id AND fm.household_id = p_household_id
  ) THEN
    RAISE EXCEPTION 'Family member % does not belong to household %.', p_member_id, p_household_id
      USING ERRCODE = '42501';
  END IF;

  IF p_account_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.portfolio_accounts pa
    WHERE pa.id = p_account_id AND pa.household_id = p_household_id
  ) THEN
    RAISE EXCEPTION 'Portfolio account % does not belong to household %.', p_account_id, p_household_id
      USING ERRCODE = '42501';
  END IF;

  -- Optional scoped wipe of existing equity / mutual fund / demat / folio holdings
  IF p_wipe_existing_for_member THEN
    WITH target_holdings AS (
      SELECT h.id
      FROM public.holdings h
      JOIN public.assets a ON a.id = h.asset_id
      WHERE h.household_id = p_household_id
        AND (
          (p_member_id IS NOT NULL AND (h.member_id = p_member_id OR h.member_id IS NULL))
          OR (p_member_id IS NULL AND h.member_id IS NULL)
        )
        AND (
          a.asset_class_id IN ('equity', 'mutual_fund')
          OR h.folio_number IS NOT NULL
          OR h.demat_account_id IS NOT NULL
        )
    )
    DELETE FROM public.holdings
    WHERE id IN (SELECT id FROM target_holdings);
    GET DIAGNOSTICS v_wiped = ROW_COUNT;
  END IF;

  -- Upsert each item atomically
  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_name := NULLIF(BTRIM(COALESCE(v_item->>'name', '')), '');
    IF v_name IS NULL THEN
      RAISE EXCEPTION 'Each CAS item requires a non-empty name.' USING ERRCODE = '22023';
    END IF;

    v_isin := NULLIF(BTRIM(COALESCE(v_item->>'isin', '')), '');
    v_ticker := NULLIF(BTRIM(COALESCE(v_item->>'ticker', '')), '');
    v_amc_name := NULLIF(BTRIM(COALESCE(v_item->>'amc_name', '')), '');
    v_currency := COALESCE(NULLIF(BTRIM(v_item->>'currency'), ''), 'INR');
    v_folio := NULLIF(BTRIM(COALESCE(v_item->>'folio_number', '')), '');
    v_demat := NULLIF(BTRIM(COALESCE(v_item->>'demat_account_id', '')), '');
    v_scheme_plan := NULLIF(BTRIM(COALESCE(v_item->>'scheme_plan', '')), '');
    v_asset_class := COALESCE(NULLIF(BTRIM(v_item->>'asset_class_id'), ''), 'equity');
    IF NOT EXISTS (SELECT 1 FROM public.asset_classes ac WHERE ac.id = v_asset_class) THEN
      v_asset_class := 'equity';
    END IF;
    v_instrument_type := COALESCE(
      NULLIF(BTRIM(v_item->>'instrument_type'), ''),
      CASE WHEN v_asset_class = 'mutual_fund' THEN 'mutual_fund_scheme' ELSE 'equity_share' END
    );

    v_quantity := COALESCE((v_item->>'quantity')::numeric, 0);
    v_unit_cost_cents := COALESCE((v_item->>'unit_cost_cents')::bigint, 0);
    v_current_value_cents := COALESCE((v_item->>'current_value_cents')::bigint, 0);
    v_cost_basis_verified := COALESCE((v_item->>'cost_basis_verified')::boolean, true);

    IF v_quantity < 0 OR v_unit_cost_cents < 0 OR v_current_value_cents < 0 THEN
      RAISE EXCEPTION 'Negative quantity or valuation is not permitted for %.', v_name
        USING ERRCODE = '22003';
    END IF;

    -- 1. Resolve or create asset
    v_asset_id := NULL;
    IF v_isin IS NOT NULL THEN
      SELECT a.id INTO v_asset_id
      FROM public.assets a
      WHERE a.household_id = p_household_id AND a.isin = v_isin
      LIMIT 1;
    END IF;

    IF v_asset_id IS NULL THEN
      SELECT a.id INTO v_asset_id
      FROM public.assets a
      WHERE a.household_id = p_household_id AND LOWER(a.name) = LOWER(v_name)
      LIMIT 1;
    END IF;

    IF v_asset_id IS NOT NULL THEN
      UPDATE public.assets
      SET name = v_name,
          isin = COALESCE(v_isin, isin),
          ticker = COALESCE(v_ticker, ticker),
          amc_name = COALESCE(v_amc_name, amc_name),
          instrument_type = COALESCE(v_instrument_type, instrument_type),
          updated_by = v_caller_id,
          updated_at = now()
      WHERE id = v_asset_id;
    ELSE
      INSERT INTO public.assets (
        household_id,
        visibility,
        created_by,
        updated_by,
        name,
        ticker,
        isin,
        asset_class_id,
        instrument_type,
        amc_name,
        currency
      )
      VALUES (
        p_household_id,
        p_visibility,
        v_caller_id,
        v_caller_id,
        v_name,
        v_ticker,
        v_isin,
        v_asset_class,
        v_instrument_type,
        v_amc_name,
        v_currency
      )
      RETURNING id INTO v_asset_id;
    END IF;

    -- 2. Resolve or create holding for (household, asset, member, account, folio)
    v_holding_id := NULL;
    SELECT h.id INTO v_holding_id
    FROM public.holdings h
    WHERE h.household_id = p_household_id
      AND h.asset_id = v_asset_id
      AND h.member_id IS NOT DISTINCT FROM p_member_id
      AND h.account_id IS NOT DISTINCT FROM p_account_id
      AND h.folio_number IS NOT DISTINCT FROM v_folio
    LIMIT 1
    FOR UPDATE;

    IF v_holding_id IS NOT NULL THEN
      UPDATE public.holdings
      SET quantity = v_quantity,
          unit_cost_cents = v_unit_cost_cents,
          current_value_cents = v_current_value_cents,
          demat_account_id = COALESCE(v_demat, demat_account_id),
          amc_name = COALESCE(v_amc_name, amc_name),
          scheme_plan = COALESCE(v_scheme_plan, scheme_plan),
          cost_basis_verified = v_cost_basis_verified,
          updated_by = v_caller_id,
          updated_at = now()
      WHERE id = v_holding_id;

      v_updated := v_updated + 1;
      IF v_asset_class = 'mutual_fund' THEN
        v_mf_updated := v_mf_updated + 1;
      ELSE
        v_equities_updated := v_equities_updated + 1;
      END IF;
    ELSE
      INSERT INTO public.holdings (
        household_id,
        visibility,
        created_by,
        updated_by,
        asset_id,
        quantity,
        unit_cost_cents,
        current_value_cents,
        member_id,
        account_id,
        demat_account_id,
        folio_number,
        amc_name,
        scheme_plan,
        cost_basis_verified
      )
      VALUES (
        p_household_id,
        p_visibility,
        v_caller_id,
        v_caller_id,
        v_asset_id,
        v_quantity,
        v_unit_cost_cents,
        v_current_value_cents,
        p_member_id,
        p_account_id,
        v_demat,
        v_folio,
        v_amc_name,
        v_scheme_plan,
        v_cost_basis_verified
      )
      RETURNING id INTO v_holding_id;

      v_imported := v_imported + 1;
      IF v_asset_class = 'mutual_fund' THEN
        v_mf_imported := v_mf_imported + 1;
      ELSE
        v_equities_imported := v_equities_imported + 1;
      END IF;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'success', true,
    'imported', v_imported,
    'updated', v_updated,
    'failed', 0,
    'wiped', v_wiped,
    'equities_imported', v_equities_imported,
    'equities_updated', v_equities_updated,
    'mutual_funds_imported', v_mf_imported,
    'mutual_funds_updated', v_mf_updated
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 2. correct_transaction_atomic (FIN-03)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.correct_transaction_atomic(
  p_transaction_id uuid,
  p_reason text DEFAULT 'Transaction correction',
  p_replacement jsonb DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_orig record;
  v_holding record;
  v_reversal_type text;
  v_reversal_id uuid;
  v_replacement_id uuid := NULL;
  v_new_qty numeric;
  v_rep_type text;
  v_rep_qty numeric;
  v_rep_amount bigint;
  v_rep_date timestamptz;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_orig
  FROM public.transactions
  WHERE id = p_transaction_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Transaction % not found.', p_transaction_id USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.is_household_editor(v_orig.household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Permission denied. Caller cannot correct transactions in this household.'
      USING ERRCODE = '42501';
  END IF;

  -- Determine compensating reversal type
  v_reversal_type := CASE v_orig.type
    WHEN 'buy' THEN 'sell'
    WHEN 'sell' THEN 'buy'
    WHEN 'deposit' THEN 'withdrawal'
    WHEN 'withdrawal' THEN 'deposit'
    ELSE v_orig.type
  END;

  -- Reverse original holding quantity effect if linked to an asset
  IF v_orig.asset_id IS NOT NULL AND v_orig.quantity IS NOT NULL AND v_orig.type IN ('buy', 'sell') THEN
    SELECT * INTO v_holding
    FROM public.holdings
    WHERE asset_id = v_orig.asset_id AND household_id = v_orig.household_id
    FOR UPDATE;

    IF FOUND THEN
      IF v_orig.type = 'buy' THEN
        v_new_qty := GREATEST(0, v_holding.quantity - v_orig.quantity);
      ELSE
        v_new_qty := v_holding.quantity + v_orig.quantity;
      END IF;

      UPDATE public.holdings
      SET quantity = v_new_qty,
          updated_at = now(),
          updated_by = v_caller_id
      WHERE id = v_holding.id;
    END IF;
  END IF;

  -- Insert compensating reversal ledger entry
  INSERT INTO public.transactions (
    household_id,
    visibility,
    asset_id,
    type,
    quantity,
    amount_cents,
    currency,
    transaction_date,
    notes,
    member_id,
    account_id,
    destination_account_id,
    created_by,
    updated_by
  )
  VALUES (
    v_orig.household_id,
    v_orig.visibility,
    v_orig.asset_id,
    v_reversal_type,
    v_orig.quantity,
    v_orig.amount_cents,
    v_orig.currency,
    now(),
    '[REVERSAL of ' || v_orig.id::text || '] ' || COALESCE(NULLIF(BTRIM(p_reason), ''), 'Correction'),
    v_orig.member_id,
    v_orig.account_id,
    v_orig.destination_account_id,
    v_caller_id,
    v_caller_id
  )
  RETURNING id INTO v_reversal_id;

  -- Optional replacement transaction
  IF p_replacement IS NOT NULL THEN
    v_rep_type := COALESCE(p_replacement->>'type', v_orig.type);
    v_rep_amount := COALESCE((p_replacement->>'amount_cents')::bigint, v_orig.amount_cents);
    v_rep_qty := COALESCE((p_replacement->>'quantity')::numeric, v_orig.quantity);
    v_rep_date := COALESCE((p_replacement->>'transaction_date')::timestamptz, v_orig.transaction_date);

    IF v_orig.asset_id IS NOT NULL AND v_rep_qty IS NOT NULL AND v_rep_type IN ('buy', 'sell') THEN
      SELECT * INTO v_holding
      FROM public.holdings
      WHERE asset_id = v_orig.asset_id AND household_id = v_orig.household_id
      FOR UPDATE;

      IF FOUND THEN
        IF v_rep_type = 'buy' THEN
          v_new_qty := v_holding.quantity + v_rep_qty;
        ELSE
          IF v_holding.quantity < v_rep_qty THEN
            RAISE EXCEPTION 'Insufficient holding quantity for replacement sell (Available: %, Requested: %).',
              v_holding.quantity, v_rep_qty
              USING ERRCODE = '22003';
          END IF;
          v_new_qty := v_holding.quantity - v_rep_qty;
        END IF;

        UPDATE public.holdings
        SET quantity = v_new_qty,
            updated_at = now(),
            updated_by = v_caller_id
        WHERE id = v_holding.id;
      END IF;
    END IF;

    INSERT INTO public.transactions (
      household_id,
      visibility,
      asset_id,
      type,
      quantity,
      amount_cents,
      currency,
      transaction_date,
      notes,
      member_id,
      account_id,
      destination_account_id,
      created_by,
      updated_by
    )
    VALUES (
      v_orig.household_id,
      v_orig.visibility,
      v_orig.asset_id,
      v_rep_type,
      v_rep_qty,
      v_rep_amount,
      v_orig.currency,
      v_rep_date,
      COALESCE(p_replacement->>'notes', v_orig.notes),
      v_orig.member_id,
      v_orig.account_id,
      v_orig.destination_account_id,
      v_caller_id,
      v_caller_id
    )
    RETURNING id INTO v_replacement_id;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'original_transaction_id', v_orig.id,
    'reversal_transaction_id', v_reversal_id,
    'replacement_transaction_id', v_replacement_id
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 3. restore_portfolio_atomic (FIN-05)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.restore_portfolio_atomic(
  p_household_id uuid,
  p_holdings jsonb DEFAULT '[]'::jsonb,
  p_transactions jsonb DEFAULT '[]'::jsonb,
  p_liabilities jsonb DEFAULT '[]'::jsonb,
  p_goals jsonb DEFAULT '[]'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_item jsonb;
  v_restored_holdings int := 0;
  v_restored_transactions int := 0;
  v_restored_liabilities int := 0;
  v_restored_goals int := 0;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_household_admin_or_owner(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Permission denied. Only household primary_owner or admin can restore backups.'
      USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('restore_portfolio:' || p_household_id::text));

  -- 1. Restore Assets & Holdings
  FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(p_holdings, '[]'::jsonb))
  LOOP
    INSERT INTO public.assets (
      id, household_id, visibility, created_by, updated_by,
      name, ticker, isin, asset_class_id, currency
    )
    VALUES (
      (v_item->>'asset_id')::uuid,
      p_household_id,
      COALESCE(NULLIF(v_item->>'visibility', ''), 'household_shared'),
      v_caller_id,
      v_caller_id,
      v_item->>'name',
      NULLIF(v_item->>'ticker', ''),
      NULLIF(v_item->>'isin', ''),
      COALESCE(NULLIF(v_item->>'asset_class_id', ''), 'equity'),
      COALESCE(NULLIF(v_item->>'currency', ''), 'INR')
    )
    ON CONFLICT (id) DO UPDATE SET
      name = EXCLUDED.name,
      ticker = EXCLUDED.ticker,
      isin = EXCLUDED.isin,
      asset_class_id = EXCLUDED.asset_class_id,
      currency = EXCLUDED.currency,
      updated_by = v_caller_id,
      updated_at = now()
    WHERE public.assets.household_id = p_household_id;

    INSERT INTO public.holdings (
      id, household_id, visibility, created_by, updated_by,
      asset_id, quantity, unit_cost_cents, current_value_cents,
      member_id, account_id, demat_account_id, folio_number,
      amc_name, scheme_plan, cost_basis_verified
    )
    VALUES (
      (v_item->>'holding_id')::uuid,
      p_household_id,
      COALESCE(NULLIF(v_item->>'visibility', ''), 'household_shared'),
      v_caller_id,
      v_caller_id,
      (v_item->>'asset_id')::uuid,
      COALESCE((v_item->>'quantity')::numeric, 0),
      COALESCE((v_item->>'unit_cost_cents')::bigint, 0),
      COALESCE((v_item->>'current_value_cents')::bigint, 0),
      NULLIF(v_item->>'member_id', '')::uuid,
      NULLIF(v_item->>'account_id', '')::uuid,
      NULLIF(v_item->>'demat_account_id', ''),
      NULLIF(v_item->>'folio_number', ''),
      NULLIF(v_item->>'amc_name', ''),
      NULLIF(v_item->>'scheme_plan', ''),
      COALESCE((v_item->>'cost_basis_verified')::boolean, true)
    )
    ON CONFLICT (id) DO UPDATE SET
      quantity = EXCLUDED.quantity,
      unit_cost_cents = EXCLUDED.unit_cost_cents,
      current_value_cents = EXCLUDED.current_value_cents,
      member_id = EXCLUDED.member_id,
      account_id = EXCLUDED.account_id,
      demat_account_id = EXCLUDED.demat_account_id,
      folio_number = EXCLUDED.folio_number,
      amc_name = EXCLUDED.amc_name,
      scheme_plan = EXCLUDED.scheme_plan,
      cost_basis_verified = EXCLUDED.cost_basis_verified,
      updated_by = v_caller_id,
      updated_at = now()
    WHERE public.holdings.household_id = p_household_id;

    v_restored_holdings := v_restored_holdings + 1;
  END LOOP;

  -- 2. Restore Transactions
  FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(p_transactions, '[]'::jsonb))
  LOOP
    INSERT INTO public.transactions (
      id, household_id, visibility, created_by, updated_by,
      asset_id, type, quantity, amount_cents, currency,
      transaction_date, notes, member_id, account_id
    )
    VALUES (
      (v_item->>'id')::uuid,
      p_household_id,
      COALESCE(NULLIF(v_item->>'visibility', ''), 'household_shared'),
      v_caller_id,
      v_caller_id,
      NULLIF(v_item->>'asset_id', '')::uuid,
      v_item->>'type',
      NULLIF(v_item->>'quantity', '')::numeric,
      COALESCE((v_item->>'amount_cents')::bigint, 0),
      COALESCE(NULLIF(v_item->>'currency', ''), 'INR'),
      (v_item->>'transaction_date')::timestamptz,
      NULLIF(v_item->>'notes', ''),
      NULLIF(v_item->>'member_id', '')::uuid,
      NULLIF(v_item->>'account_id', '')::uuid
    )
    ON CONFLICT (id) DO UPDATE SET
      type = EXCLUDED.type,
      quantity = EXCLUDED.quantity,
      amount_cents = EXCLUDED.amount_cents,
      transaction_date = EXCLUDED.transaction_date,
      notes = EXCLUDED.notes,
      updated_by = v_caller_id
    WHERE public.transactions.household_id = p_household_id;

    v_restored_transactions := v_restored_transactions + 1;
  END LOOP;

  -- 3. Restore Liabilities
  FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(p_liabilities, '[]'::jsonb))
  LOOP
    INSERT INTO public.liabilities (
      id, household_id, visibility, created_by, updated_by,
      name, loan_type, lender, account_number,
      original_principal_cents, interest_rate, interest_type,
      tenure_months, emi_amount_cents, currency,
      start_date, end_date, status, linked_asset_id, member_id, notes
    )
    VALUES (
      (v_item->>'id')::uuid,
      p_household_id,
      COALESCE(NULLIF(v_item->>'visibility', ''), 'household_shared'),
      v_caller_id,
      v_caller_id,
      v_item->>'name',
      v_item->>'loan_type',
      v_item->>'lender',
      NULLIF(v_item->>'account_number', ''),
      COALESCE((v_item->>'original_principal_cents')::bigint, 0),
      COALESCE((v_item->>'interest_rate')::numeric, 0),
      COALESCE(NULLIF(v_item->>'interest_type', ''), 'floating'),
      NULLIF(v_item->>'tenure_months', '')::int,
      COALESCE((v_item->>'emi_amount_cents')::bigint, 0),
      COALESCE(NULLIF(v_item->>'currency', ''), 'INR'),
      NULLIF(v_item->>'start_date', '')::date,
      NULLIF(v_item->>'end_date', '')::date,
      COALESCE(NULLIF(v_item->>'status', ''), 'active'),
      NULLIF(v_item->>'linked_asset_id', '')::uuid,
      NULLIF(v_item->>'member_id', '')::uuid,
      NULLIF(v_item->>'notes', '')
    )
    ON CONFLICT (id) DO UPDATE SET
      name = EXCLUDED.name,
      interest_rate = EXCLUDED.interest_rate,
      emi_amount_cents = EXCLUDED.emi_amount_cents,
      status = EXCLUDED.status,
      notes = EXCLUDED.notes,
      updated_by = v_caller_id,
      updated_at = now()
    WHERE public.liabilities.household_id = p_household_id;

    v_restored_liabilities := v_restored_liabilities + 1;
  END LOOP;

  -- 4. Restore Goals
  FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(p_goals, '[]'::jsonb))
  LOOP
    INSERT INTO public.goals (
      id, household_id, visibility, created_by, updated_by,
      name, category, target_amount_cents, current_amount_cents,
      target_date, priority, inflation_rate, expected_return_rate,
      currency, notes, member_id
    )
    VALUES (
      (v_item->>'id')::uuid,
      p_household_id,
      COALESCE(NULLIF(v_item->>'visibility', ''), 'household_shared'),
      v_caller_id,
      v_caller_id,
      v_item->>'name',
      COALESCE(NULLIF(v_item->>'category', ''), 'custom'),
      COALESCE((v_item->>'target_amount_cents')::bigint, 0),
      COALESCE((v_item->>'current_amount_cents')::bigint, 0),
      NULLIF(v_item->>'target_date', '')::date,
      COALESCE(NULLIF(v_item->>'priority', ''), 'medium'),
      COALESCE((v_item->>'inflation_rate')::numeric, 6.0),
      COALESCE((v_item->>'expected_return_rate')::numeric, 12.0),
      COALESCE(NULLIF(v_item->>'currency', ''), 'INR'),
      NULLIF(v_item->>'notes', ''),
      NULLIF(v_item->>'member_id', '')::uuid
    )
    ON CONFLICT (id) DO UPDATE SET
      name = EXCLUDED.name,
      target_amount_cents = EXCLUDED.target_amount_cents,
      current_amount_cents = EXCLUDED.current_amount_cents,
      target_date = EXCLUDED.target_date,
      priority = EXCLUDED.priority,
      notes = EXCLUDED.notes,
      updated_by = v_caller_id,
      updated_at = now()
    WHERE public.goals.household_id = p_household_id;

    v_restored_goals := v_restored_goals + 1;
  END LOOP;

  RETURN jsonb_build_object(
    'success', true,
    'restored_holdings', v_restored_holdings,
    'restored_transactions', v_restored_transactions,
    'restored_liabilities', v_restored_liabilities,
    'restored_goals', v_restored_goals
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 4. transfer_between_accounts_atomic
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.transfer_between_accounts_atomic(
  p_household_id uuid,
  p_source_account_id uuid,
  p_destination_account_id uuid,
  p_amount_cents bigint,
  p_transaction_date timestamptz DEFAULT now(),
  p_currency text DEFAULT 'INR',
  p_member_id uuid DEFAULT NULL,
  p_notes text DEFAULT NULL,
  p_visibility text DEFAULT 'household_shared',
  p_idempotency_key uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_tx_id uuid;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_household_editor(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Permission denied. Caller cannot record transfers for household %.', p_household_id
      USING ERRCODE = '42501';
  END IF;

  IF p_amount_cents IS NULL OR p_amount_cents <= 0 THEN
    RAISE EXCEPTION 'Transfer amount must be positive.' USING ERRCODE = '22003';
  END IF;

  IF p_source_account_id IS NULL OR p_destination_account_id IS NULL THEN
    RAISE EXCEPTION 'Source and destination accounts are required.' USING ERRCODE = '22023';
  END IF;

  IF p_source_account_id = p_destination_account_id THEN
    RAISE EXCEPTION 'Source and destination accounts must differ.' USING ERRCODE = '22023';
  END IF;

  -- Prevent cross-household FK injection
  IF NOT EXISTS (
    SELECT 1 FROM public.portfolio_accounts pa
    WHERE pa.id = p_source_account_id AND pa.household_id = p_household_id
  ) THEN
    RAISE EXCEPTION 'Source account % does not belong to household %.', p_source_account_id, p_household_id
      USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.portfolio_accounts pa
    WHERE pa.id = p_destination_account_id AND pa.household_id = p_household_id
  ) THEN
    RAISE EXCEPTION 'Destination account % does not belong to household %.', p_destination_account_id, p_household_id
      USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.transactions (
    id,
    household_id,
    visibility,
    type,
    amount_cents,
    currency,
    transaction_date,
    notes,
    member_id,
    account_id,
    destination_account_id,
    created_by,
    updated_by
  )
  VALUES (
    COALESCE(p_idempotency_key, gen_random_uuid()),
    p_household_id,
    p_visibility,
    'transfer',
    p_amount_cents,
    COALESCE(NULLIF(BTRIM(p_currency), ''), 'INR'),
    COALESCE(p_transaction_date, now()),
    p_notes,
    p_member_id,
    p_source_account_id,
    p_destination_account_id,
    v_caller_id,
    v_caller_id
  )
  RETURNING id INTO v_tx_id;

  RETURN jsonb_build_object(
    'success', true,
    'transaction_id', v_tx_id
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 5. record_loan_prepayment_atomic
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.record_loan_prepayment_atomic(
  p_liability_id uuid,
  p_payment_date date,
  p_prepayment_cents bigint,
  p_notes text DEFAULT NULL,
  p_idempotency_key uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_liability record;
  v_current_balance bigint;
  v_new_balance bigint;
  v_payment_id uuid;
  v_balance_id uuid;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  IF p_prepayment_cents IS NULL OR p_prepayment_cents <= 0 THEN
    RAISE EXCEPTION 'Prepayment amount must be positive.' USING ERRCODE = '22003';
  END IF;

  SELECT * INTO v_liability
  FROM public.liabilities
  WHERE id = p_liability_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Liability % not found.', p_liability_id USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.can_access_liability(p_liability_id, v_caller_id, 'edit') THEN
    RAISE EXCEPTION 'Permission denied. Caller cannot edit liabilities for this household.'
      USING ERRCODE = '42501';
  END IF;

  SELECT balance_cents INTO v_current_balance
  FROM public.liability_balances
  WHERE liability_id = p_liability_id
  ORDER BY as_of_date DESC, created_at DESC
  LIMIT 1;

  IF v_current_balance IS NULL THEN
    v_current_balance := v_liability.original_principal_cents;
  END IF;

  v_new_balance := GREATEST(0, v_current_balance - p_prepayment_cents);

  INSERT INTO public.loan_payments (
    id,
    liability_id,
    household_id,
    payment_date,
    total_payment_cents,
    principal_cents,
    interest_cents,
    extra_payment_cents,
    currency,
    notes,
    created_by,
    updated_by
  )
  VALUES (
    COALESCE(p_idempotency_key, gen_random_uuid()),
    p_liability_id,
    v_liability.household_id,
    p_payment_date,
    p_prepayment_cents,
    0,
    0,
    p_prepayment_cents,
    v_liability.currency,
    COALESCE(p_notes, 'Lump-sum principal prepayment'),
    v_caller_id,
    v_caller_id
  )
  RETURNING id INTO v_payment_id;

  INSERT INTO public.liability_balances (
    liability_id,
    household_id,
    balance_cents,
    as_of_date,
    source,
    notes,
    created_by,
    updated_by
  )
  VALUES (
    p_liability_id,
    v_liability.household_id,
    v_new_balance,
    p_payment_date,
    'prepayment',
    COALESCE(p_notes, 'Lump-sum principal prepayment'),
    v_caller_id,
    v_caller_id
  )
  ON CONFLICT (liability_id, as_of_date)
  DO UPDATE SET
    balance_cents = EXCLUDED.balance_cents,
    source = EXCLUDED.source,
    notes = EXCLUDED.notes,
    updated_by = EXCLUDED.updated_by
  RETURNING id INTO v_balance_id;

  UPDATE public.liabilities
  SET status = CASE WHEN v_new_balance = 0 THEN 'closed' ELSE status END,
      updated_at = now(),
      updated_by = v_caller_id
  WHERE id = p_liability_id;

  RETURN jsonb_build_object(
    'success', true,
    'payment_id', v_payment_id,
    'balance_id', v_balance_id,
    'remaining_balance_cents', v_new_balance,
    'status', CASE WHEN v_new_balance = 0 THEN 'closed' ELSE v_liability.status END
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 6. Grants
-- ------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.is_household_editor(uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.is_household_admin_or_owner(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_household_editor(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_household_admin_or_owner(uuid, uuid) TO authenticated;

GRANT EXECUTE ON FUNCTION public.confirm_cas_import_batch_atomic(uuid, jsonb, uuid, uuid, text, boolean, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.correct_transaction_atomic(uuid, text, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.restore_portfolio_atomic(uuid, jsonb, jsonb, jsonb, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.transfer_between_accounts_atomic(uuid, uuid, uuid, bigint, timestamptz, text, uuid, text, text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_loan_prepayment_atomic(uuid, date, bigint, text, uuid) TO authenticated;
