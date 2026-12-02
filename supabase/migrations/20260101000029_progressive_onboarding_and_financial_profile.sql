-- ==============================================================================
-- WealthNest Phase 19: Progressive Onboarding, Financial Profile & Preferences
-- Migration: 20260101000029_progressive_onboarding_and_financial_profile.sql
--
-- Implements:
--   1. Versioned onboarding state on public.profiles (onboarding_status,
--      onboarding_version, onboarding_completed_at) + grandfather backfill for
--      pre-cutover users (onboarding_version = 0, status = 'completed')
--   2. Tamper-proof BEFORE INSERT OR UPDATE guard preventing direct client REST
--      bypass of profiles.onboarding_* columns
--   3. public.user_financial_profiles (strict 1:1 auth.uid() RLS & CHECKs)
--   4. public.user_preferences (promoting UserPreferences from localStorage to DB)
--   5. Transactional SECURITY DEFINER RPCs: save_onboarding_draft() and
--      complete_user_onboarding() with per-user advisory locks & invite awareness
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. Extend public.profiles with Versioned Onboarding State & Grandfather Existing
-- ------------------------------------------------------------------------------
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS onboarding_status text NOT NULL DEFAULT 'not_started',
  ADD COLUMN IF NOT EXISTS onboarding_version integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS onboarding_completed_at timestamptz DEFAULT NULL;

ALTER TABLE public.profiles
  DROP CONSTRAINT IF EXISTS profiles_onboarding_status_check;

ALTER TABLE public.profiles
  ADD CONSTRAINT profiles_onboarding_status_check
  CHECK (onboarding_status IN ('not_started', 'in_progress', 'completed', 'action_required'));

ALTER TABLE public.profiles
  DROP CONSTRAINT IF EXISTS profiles_onboarding_version_check;

ALTER TABLE public.profiles
  ADD CONSTRAINT profiles_onboarding_version_check
  CHECK (onboarding_version >= 0);

-- Grandfather pre-existing accounts at migration time so live / QA users are never locked out
UPDATE public.profiles
SET onboarding_status = 'completed',
    onboarding_version = 0,
    onboarding_completed_at = COALESCE(onboarding_completed_at, timezone('utc'::text, now()))
WHERE onboarding_status = 'not_started';

-- ------------------------------------------------------------------------------
-- 2. Tamper-Proof Column Guard on public.profiles.onboarding_*
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_profile_onboarding_columns()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Trusted server RPCs (setting wealthnest.allow_onboarding_transition = 'true')
  -- and privileged auth/migration sessions (auth.uid() IS NULL) are permitted.
  IF auth.uid() IS NULL
     OR COALESCE(current_setting('wealthnest.allow_onboarding_transition', true), '') = 'true' THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.onboarding_status <> 'not_started'
       OR NEW.onboarding_version <> 0
       OR NEW.onboarding_completed_at IS NOT NULL THEN
      RAISE EXCEPTION 'Forbidden: Direct client writes to onboarding status columns are prohibited; use complete_user_onboarding()'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.onboarding_status IS DISTINCT FROM OLD.onboarding_status
       OR NEW.onboarding_version IS DISTINCT FROM OLD.onboarding_version
       OR NEW.onboarding_completed_at IS DISTINCT FROM OLD.onboarding_completed_at THEN
      RAISE EXCEPTION 'Forbidden: Direct client writes to onboarding status columns are prohibited; use complete_user_onboarding()'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_profile_onboarding_columns ON public.profiles;
CREATE TRIGGER trg_guard_profile_onboarding_columns
  BEFORE INSERT OR UPDATE ON public.profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_profile_onboarding_columns();

-- ------------------------------------------------------------------------------
-- 3. Create public.user_financial_profiles (1:1 Planning Context, DPDP-Isolated)
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.user_financial_profiles (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  date_of_birth date,
  occupation_type text,
  residency_status text,
  annual_income_band text,
  risk_profile text,
  state text,
  city text,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  CONSTRAINT user_financial_profiles_dob_check CHECK (
    date_of_birth IS NULL
    OR (date_of_birth >= DATE '1900-01-01' AND date_of_birth <= CURRENT_DATE)
  ),
  CONSTRAINT user_financial_profiles_occupation_check CHECK (
    occupation_type IS NULL
    OR occupation_type IN (
      'salaried',
      'freelancer_consultant',
      'business_owner',
      'government_retired',
      'homemaker',
      'student',
      'nri_overseas',
      'other'
    )
  ),
  CONSTRAINT user_financial_profiles_residency_check CHECK (
    residency_status IS NULL
    OR residency_status IN ('resident_indian', 'nri', 'rnor')
  ),
  CONSTRAINT user_financial_profiles_income_band_check CHECK (
    annual_income_band IS NULL
    OR annual_income_band IN (
      'below_7l',
      '7l_15l',
      '15l_30l',
      '30l_50l',
      'above_50l',
      'prefer_not_to_say'
    )
  ),
  CONSTRAINT user_financial_profiles_risk_check CHECK (
    risk_profile IS NULL
    OR risk_profile IN ('conservative', 'moderate', 'aggressive')
  )
);

ALTER TABLE public.user_financial_profiles ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.user_financial_profiles FROM anon, PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.user_financial_profiles TO authenticated;
GRANT ALL ON TABLE public.user_financial_profiles TO service_role;

DROP POLICY IF EXISTS "Users can view own financial profile" ON public.user_financial_profiles;
CREATE POLICY "Users can view own financial profile"
  ON public.user_financial_profiles FOR SELECT
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can insert own financial profile" ON public.user_financial_profiles;
CREATE POLICY "Users can insert own financial profile"
  ON public.user_financial_profiles FOR INSERT
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can update own financial profile" ON public.user_financial_profiles;
CREATE POLICY "Users can update own financial profile"
  ON public.user_financial_profiles FOR UPDATE
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can delete own financial profile" ON public.user_financial_profiles;
CREATE POLICY "Users can delete own financial profile"
  ON public.user_financial_profiles FOR DELETE
  USING (auth.uid() = user_id);

-- ------------------------------------------------------------------------------
-- 4. Create public.user_preferences (Promoted from Browser localStorage)
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.user_preferences (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  number_format text NOT NULL DEFAULT 'en-IN' CHECK (number_format IN ('en-IN', 'en-US')),
  fiscal_year_start text NOT NULL DEFAULT '04-01' CHECK (fiscal_year_start IN ('04-01', '01-01')),
  tax_regime text NOT NULL DEFAULT 'new' CHECK (tax_regime IN ('new', 'old')),
  theme text NOT NULL DEFAULT 'dark' CHECK (theme IN ('dark', 'light', 'system')),
  auto_refresh_market_data boolean NOT NULL DEFAULT true,
  updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

ALTER TABLE public.user_preferences ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.user_preferences FROM anon, PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.user_preferences TO authenticated;
GRANT ALL ON TABLE public.user_preferences TO service_role;

DROP POLICY IF EXISTS "Users can view own preferences" ON public.user_preferences;
CREATE POLICY "Users can view own preferences"
  ON public.user_preferences FOR SELECT
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can insert own preferences" ON public.user_preferences;
CREATE POLICY "Users can insert own preferences"
  ON public.user_preferences FOR INSERT
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can update own preferences" ON public.user_preferences;
CREATE POLICY "Users can update own preferences"
  ON public.user_preferences FOR UPDATE
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users can delete own preferences" ON public.user_preferences;
CREATE POLICY "Users can delete own preferences"
  ON public.user_preferences FOR DELETE
  USING (auth.uid() = user_id);

-- ------------------------------------------------------------------------------
-- 5. Save-as-You-Go Draft RPC: public.save_onboarding_draft(...)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.save_onboarding_draft(
  p_date_of_birth date DEFAULT NULL,
  p_occupation_type text DEFAULT NULL,
  p_residency_status text DEFAULT NULL,
  p_annual_income_band text DEFAULT NULL,
  p_risk_profile text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_status text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(v_uid::text, 19));

  INSERT INTO public.user_financial_profiles (
    user_id,
    date_of_birth,
    occupation_type,
    residency_status,
    annual_income_band,
    risk_profile,
    state,
    city,
    updated_at
  ) VALUES (
    v_uid,
    p_date_of_birth,
    NULLIF(trim(COALESCE(p_occupation_type, '')), ''),
    NULLIF(trim(COALESCE(p_residency_status, '')), ''),
    NULLIF(trim(COALESCE(p_annual_income_band, '')), ''),
    NULLIF(trim(COALESCE(p_risk_profile, '')), ''),
    NULLIF(trim(COALESCE(p_state, '')), ''),
    NULLIF(trim(COALESCE(p_city, '')), ''),
    timezone('utc'::text, now())
  )
  ON CONFLICT (user_id) DO UPDATE SET
    date_of_birth = COALESCE(EXCLUDED.date_of_birth, public.user_financial_profiles.date_of_birth),
    occupation_type = COALESCE(EXCLUDED.occupation_type, public.user_financial_profiles.occupation_type),
    residency_status = COALESCE(EXCLUDED.residency_status, public.user_financial_profiles.residency_status),
    annual_income_band = COALESCE(EXCLUDED.annual_income_band, public.user_financial_profiles.annual_income_band),
    risk_profile = COALESCE(EXCLUDED.risk_profile, public.user_financial_profiles.risk_profile),
    state = COALESCE(EXCLUDED.state, public.user_financial_profiles.state),
    city = COALESCE(EXCLUDED.city, public.user_financial_profiles.city),
    updated_at = timezone('utc'::text, now());

  PERFORM set_config('wealthnest.allow_onboarding_transition', 'true', true);

  UPDATE public.profiles
  SET onboarding_status = CASE
        WHEN onboarding_status = 'not_started' THEN 'in_progress'
        ELSE onboarding_status
      END,
      updated_at = timezone('utc'::text, now())
  WHERE id = v_uid
  RETURNING onboarding_status INTO v_status;

  RETURN jsonb_build_object(
    'success', true,
    'user_id', v_uid,
    'onboarding_status', COALESCE(v_status, 'in_progress')
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 6. Atomic Provisioning RPC: public.complete_user_onboarding(...)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.complete_user_onboarding(
  p_date_of_birth date,
  p_occupation_type text,
  p_residency_status text,
  p_risk_profile text,
  p_tax_regime text DEFAULT 'new',
  p_annual_income_band text DEFAULT NULL,
  p_number_format text DEFAULT 'en-IN',
  p_default_currency text DEFAULT 'INR',
  p_display_name text DEFAULT NULL,
  p_household_name text DEFAULT NULL,
  p_state text DEFAULT NULL,
  p_city text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_email text;
  v_resolved_name text;
  v_plan_tier text;
  v_household_id uuid;
  v_household_role text;
  v_household_name text;
  v_completed_at timestamptz := timezone('utc'::text, now());
  v_clean_income text := NULLIF(trim(COALESCE(p_annual_income_band, '')), '');
  v_clean_currency text := COALESCE(NULLIF(trim(COALESCE(p_default_currency, '')), ''), 'INR');
  v_clean_format text := COALESCE(NULLIF(trim(COALESCE(p_number_format, '')), ''), 'en-IN');
  v_clean_regime text := COALESCE(NULLIF(trim(COALESCE(p_tax_regime, '')), ''), 'new');
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  -- Per-user transaction lock preventing duplicate household creation under concurrent submits
  PERFORM pg_advisory_xact_lock(hashtextextended(v_uid::text, 19));

  -- Validate required planning inputs explicitly
  IF p_date_of_birth IS NULL THEN
    RAISE EXCEPTION 'date_of_birth is required';
  END IF;
  IF p_date_of_birth > CURRENT_DATE OR p_date_of_birth < DATE '1900-01-01' THEN
    RAISE EXCEPTION 'date_of_birth must be a valid past date';
  END IF;

  IF p_occupation_type IS NULL OR p_occupation_type NOT IN (
    'salaried',
    'freelancer_consultant',
    'business_owner',
    'government_retired',
    'homemaker',
    'student',
    'nri_overseas',
    'other'
  ) THEN
    RAISE EXCEPTION 'Invalid occupation_type: %', p_occupation_type;
  END IF;

  IF p_residency_status IS NULL OR p_residency_status NOT IN ('resident_indian', 'nri', 'rnor') THEN
    RAISE EXCEPTION 'Invalid residency_status: %', p_residency_status;
  END IF;

  IF p_risk_profile IS NULL OR p_risk_profile NOT IN ('conservative', 'moderate', 'aggressive') THEN
    RAISE EXCEPTION 'Invalid risk_profile: %', p_risk_profile;
  END IF;

  IF v_clean_income IS NOT NULL AND v_clean_income NOT IN (
    'below_7l',
    '7l_15l',
    '15l_30l',
    '30l_50l',
    'above_50l',
    'prefer_not_to_say'
  ) THEN
    RAISE EXCEPTION 'Invalid annual_income_band: %', v_clean_income;
  END IF;

  IF v_clean_regime NOT IN ('new', 'old') THEN
    RAISE EXCEPTION 'Invalid tax_regime: %', v_clean_regime;
  END IF;

  IF v_clean_format NOT IN ('en-IN', 'en-US') THEN
    RAISE EXCEPTION 'Invalid number_format: %', v_clean_format;
  END IF;

  SELECT
    u.email,
    COALESCE(
      NULLIF(trim(COALESCE(p_display_name, '')), ''),
      NULLIF(trim(COALESCE(p.display_name, '')), ''),
      NULLIF(trim(COALESCE(u.raw_user_meta_data->>'full_name', '')), ''),
      NULLIF(trim(COALESCE(u.raw_user_meta_data->>'display_name', '')), ''),
      split_part(COALESCE(u.email, 'Investor'), '@', 1)
    ),
    COALESCE(p.plan_tier, 'free')
  INTO v_email, v_resolved_name, v_plan_tier
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = v_uid;

  IF v_resolved_name IS NULL THEN
    RAISE EXCEPTION 'Authenticated user record not found';
  END IF;

  -- 1. Upsert user_financial_profiles
  INSERT INTO public.user_financial_profiles (
    user_id,
    date_of_birth,
    occupation_type,
    residency_status,
    annual_income_band,
    risk_profile,
    state,
    city,
    updated_at
  ) VALUES (
    v_uid,
    p_date_of_birth,
    p_occupation_type,
    p_residency_status,
    v_clean_income,
    p_risk_profile,
    NULLIF(trim(COALESCE(p_state, '')), ''),
    NULLIF(trim(COALESCE(p_city, '')), ''),
    v_completed_at
  )
  ON CONFLICT (user_id) DO UPDATE SET
    date_of_birth = EXCLUDED.date_of_birth,
    occupation_type = EXCLUDED.occupation_type,
    residency_status = EXCLUDED.residency_status,
    annual_income_band = EXCLUDED.annual_income_band,
    risk_profile = EXCLUDED.risk_profile,
    state = EXCLUDED.state,
    city = EXCLUDED.city,
    updated_at = v_completed_at;

  -- 2. Upsert user_preferences (single source of truth for tax_regime & formatting)
  INSERT INTO public.user_preferences (
    user_id,
    number_format,
    fiscal_year_start,
    tax_regime,
    theme,
    auto_refresh_market_data,
    updated_at
  ) VALUES (
    v_uid,
    v_clean_format,
    '04-01',
    v_clean_regime,
    'dark',
    true,
    v_completed_at
  )
  ON CONFLICT (user_id) DO UPDATE SET
    number_format = EXCLUDED.number_format,
    tax_regime = EXCLUDED.tax_regime,
    updated_at = v_completed_at;

  -- 3. Resolve or provision household without duplicating invited workspaces
  SELECT hm.household_id, hm.household_role
  INTO v_household_id, v_household_role
  FROM public.household_members hm
  WHERE hm.user_id = v_uid
    AND hm.status = 'active'
  ORDER BY
    CASE hm.household_role WHEN 'primary_owner' THEN 1 WHEN 'admin' THEN 2 WHEN 'member' THEN 3 ELSE 4 END,
    hm.joined_at ASC
  LIMIT 1;

  IF v_household_id IS NULL THEN
    v_household_name := COALESCE(
      NULLIF(trim(COALESCE(p_household_name, '')), ''),
      v_resolved_name || '''s Household'
    );

    IF length(v_household_name) < 2 THEN
      RAISE EXCEPTION 'Household name must be at least 2 characters';
    END IF;

    INSERT INTO public.households (name, created_by, plan_tier)
    VALUES (v_household_name, v_uid, COALESCE(v_plan_tier, 'free'))
    RETURNING id INTO v_household_id;

    v_household_role := 'primary_owner';

    INSERT INTO public.household_members (household_id, user_id, household_role, status)
    VALUES (v_household_id, v_uid, 'primary_owner', 'active');

    INSERT INTO public.family_members (
      household_id,
      linked_user_id,
      entity_type,
      name,
      relationship,
      color_hex,
      is_primary,
      email,
      created_by
    ) VALUES (
      v_household_id,
      v_uid,
      'individual',
      v_resolved_name,
      'self',
      '#3b82f6',
      true,
      v_email,
      v_uid
    )
    ON CONFLICT DO NOTHING;
  ELSE
    -- If primary_owner customized household name on Step 3, apply it cleanly
    IF v_household_role = 'primary_owner'
       AND NULLIF(trim(COALESCE(p_household_name, '')), '') IS NOT NULL THEN
      IF length(trim(p_household_name)) < 2 THEN
        RAISE EXCEPTION 'Household name must be at least 2 characters';
      END IF;

      UPDATE public.households
      SET name = trim(p_household_name),
          updated_at = v_completed_at
      WHERE id = v_household_id;
    END IF;

    -- Update linked self family_member display name if caller updated their name
    IF NULLIF(trim(COALESCE(p_display_name, '')), '') IS NOT NULL THEN
      UPDATE public.family_members
      SET name = v_resolved_name,
          updated_by = v_uid,
          updated_at = v_completed_at
      WHERE household_id = v_household_id
        AND linked_user_id = v_uid;
    END IF;

    -- Ensure primary_owner always has a linked self family_member record
    IF v_household_role = 'primary_owner'
       AND NOT EXISTS (
         SELECT 1
         FROM public.family_members fm
         WHERE fm.household_id = v_household_id
           AND fm.linked_user_id = v_uid
       ) THEN
      INSERT INTO public.family_members (
        household_id,
        linked_user_id,
        entity_type,
        name,
        relationship,
        color_hex,
        is_primary,
        email,
        created_by
      ) VALUES (
        v_household_id,
        v_uid,
        'individual',
        v_resolved_name,
        'self',
        '#3b82f6',
        true,
        v_email,
        v_uid
      )
      ON CONFLICT DO NOTHING;
    END IF;
  END IF;

  -- 4. Transition profiles.onboarding_* under trusted session flag
  PERFORM set_config('wealthnest.allow_onboarding_transition', 'true', true);

  INSERT INTO public.profiles (
    id,
    display_name,
    default_currency,
    plan_tier,
    onboarding_status,
    onboarding_version,
    onboarding_completed_at,
    updated_at
  ) VALUES (
    v_uid,
    v_resolved_name,
    v_clean_currency,
    COALESCE(v_plan_tier, 'free'),
    'completed',
    1,
    v_completed_at,
    v_completed_at
  )
  ON CONFLICT (id) DO UPDATE SET
    display_name = EXCLUDED.display_name,
    default_currency = EXCLUDED.default_currency,
    onboarding_status = 'completed',
    onboarding_version = 1,
    onboarding_completed_at = COALESCE(public.profiles.onboarding_completed_at, EXCLUDED.onboarding_completed_at),
    updated_at = v_completed_at;

  -- 5. Zero-PII audit trail (never log DOB, income band, or PAN)
  PERFORM public.log_household_action(
    v_household_id,
    v_uid,
    'ONBOARDING_COMPLETED',
    v_uid,
    NULL,
    jsonb_build_object(
      'onboarding_version', 1,
      'household_role', v_household_role
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'user_id', v_uid,
    'household_id', v_household_id,
    'household_role', v_household_role,
    'onboarding_status', 'completed',
    'onboarding_version', 1,
    'onboarding_completed_at', v_completed_at
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 7. Explicit Function Grants
-- ------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.save_onboarding_draft(date, text, text, text, text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.complete_user_onboarding(date, text, text, text, text, text, text, text, text, text, text, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.save_onboarding_draft(date, text, text, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.complete_user_onboarding(date, text, text, text, text, text, text, text, text, text, text, text) TO authenticated;
