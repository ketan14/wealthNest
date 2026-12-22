-- ==============================================================================
-- WealthNest Stage 2 (Phase 18E): Device Push Notification Tokens (FCM)
-- Migration: 20260101000032_device_push_tokens.sql
--
-- Stores per-user FCM device tokens with strict self-only RLS and
-- SECURITY DEFINER lifecycle RPCs (upsert_device_push_token, revoke_device_push_token).
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.user_device_tokens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  platform text NOT NULL CHECK (platform IN ('android', 'ios', 'web')),
  device_token text NOT NULL,
  device_label text,
  app_version text,
  is_active boolean NOT NULL DEFAULT true,
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT uniq_user_device_token UNIQUE (user_id, device_token)
);

CREATE INDEX IF NOT EXISTS idx_user_device_tokens_user_active
  ON public.user_device_tokens (user_id, is_active);

ALTER TABLE public.user_device_tokens ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users read own device tokens" ON public.user_device_tokens;
CREATE POLICY "Users read own device tokens"
  ON public.user_device_tokens
  FOR SELECT
  TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS "Users manage own device tokens" ON public.user_device_tokens;
CREATE POLICY "Users manage own device tokens"
  ON public.user_device_tokens
  FOR ALL
  TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- ------------------------------------------------------------------------------
-- RPC: upsert_device_push_token
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.upsert_device_push_token(
  p_platform text,
  p_device_token text,
  p_device_label text DEFAULT NULL,
  p_app_version text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_id uuid;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  IF p_platform NOT IN ('android', 'ios', 'web') THEN
    RAISE EXCEPTION 'Unsupported device platform %.', p_platform USING ERRCODE = '22023';
  END IF;

  IF NULLIF(BTRIM(COALESCE(p_device_token, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Device token cannot be empty.' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.user_device_tokens (
    user_id,
    platform,
    device_token,
    device_label,
    app_version,
    is_active,
    last_seen_at,
    updated_at
  )
  VALUES (
    v_caller_id,
    p_platform,
    BTRIM(p_device_token),
    NULLIF(BTRIM(COALESCE(p_device_label, '')), ''),
    NULLIF(BTRIM(COALESCE(p_app_version, '')), ''),
    true,
    now(),
    now()
  )
  ON CONFLICT (user_id, device_token)
  DO UPDATE SET
    platform = EXCLUDED.platform,
    device_label = COALESCE(EXCLUDED.device_label, public.user_device_tokens.device_label),
    app_version = COALESCE(EXCLUDED.app_version, public.user_device_tokens.app_version),
    is_active = true,
    last_seen_at = now(),
    updated_at = now()
  RETURNING id INTO v_id;

  RETURN jsonb_build_object(
    'success', true,
    'token_id', v_id
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- RPC: revoke_device_push_token
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.revoke_device_push_token(
  p_device_token text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_revoked int := 0;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.user_device_tokens
  SET is_active = false,
      updated_at = now()
  WHERE user_id = v_caller_id
    AND device_token = BTRIM(COALESCE(p_device_token, ''));
  GET DIAGNOSTICS v_revoked = ROW_COUNT;

  RETURN jsonb_build_object(
    'success', true,
    'revoked', v_revoked
  );
END;
$$;

REVOKE ALL ON FUNCTION public.upsert_device_push_token(text, text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.revoke_device_push_token(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.upsert_device_push_token(text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.revoke_device_push_token(text) TO authenticated;
