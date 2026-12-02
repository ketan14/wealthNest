BEGIN;

CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;

SELECT plan(11);

-- 1-2: Verify RLS is enabled on user_financial_profiles and user_preferences
SELECT ok(
  (SELECT relrowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'user_financial_profiles'),
  'public.user_financial_profiles has RLS enabled'
);
SELECT ok(
  (SELECT relrowsecurity FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relname = 'user_preferences'),
  'public.user_preferences has RLS enabled'
);

-- 3: Anonymous access is denied on user_financial_profiles
SET LOCAL ROLE anon;
SELECT set_config('request.jwt.claims', '{}', true);
SELECT throws_ok(
  $$SELECT count(*) FROM public.user_financial_profiles$$,
  '42501',
  NULL,
  'anon is denied SELECT on public.user_financial_profiles'
);
RESET ROLE;

-- Provision solo user, invited spouse user, and outsider/admin user
INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
VALUES
  ('88888888-8888-8888-8888-888888888801'::uuid, '00000000-0000-0000-0000-000000000888'::uuid, 'authenticated', 'authenticated', 'onboard.solo@test.wealthnest.local', 'hash', now(), '{}'::jsonb, '{"full_name":"Solo Onboarder"}'::jsonb, now(), now()),
  ('88888888-8888-8888-8888-888888888802'::uuid, '00000000-0000-0000-0000-000000000888'::uuid, 'authenticated', 'authenticated', 'onboard.invited@test.wealthnest.local', 'hash', now(), '{}'::jsonb, '{"full_name":"Invited Member","skip_default_household":true}'::jsonb, now(), now()),
  ('88888888-8888-8888-8888-888888888803'::uuid, '00000000-0000-0000-0000-000000000888'::uuid, 'authenticated', 'authenticated', 'onboard.outsider@test.wealthnest.local', 'hash', now(), '{}'::jsonb, '{"full_name":"Outsider Admin","skip_default_household":true}'::jsonb, now(), now())
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.platform_admin_roles (user_id, role, is_active)
VALUES ('88888888-8888-8888-8888-888888888803'::uuid, 'super_admin', true);

-- Attach invited user to solo user's household as 'member'
INSERT INTO public.household_members (household_id, user_id, household_role, status)
VALUES (
  (SELECT household_id FROM public.household_members WHERE user_id = '88888888-8888-8888-8888-888888888801'::uuid LIMIT 1),
  '88888888-8888-8888-8888-888888888802'::uuid,
  'member',
  'active'
);

-- 4: Post-cutover signup defaults to onboarding_status = 'not_started'
SELECT is(
  (SELECT onboarding_status FROM public.profiles WHERE id = '88888888-8888-8888-8888-888888888801'::uuid),
  'not_started',
  'post-cutover signup profile defaults to not_started'
);

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"88888888-8888-8888-8888-888888888801","role":"authenticated"}', true);

-- 5: Direct client bypass of profiles.onboarding_status is blocked by trigger
SELECT throws_ok(
  $$UPDATE public.profiles SET onboarding_status = 'completed' WHERE id = '88888888-8888-8888-8888-888888888801'::uuid$$,
  '42501',
  NULL,
  'authenticated client cannot directly forge profiles.onboarding_status via UPDATE'
);

-- 6: save_onboarding_draft advances status to in_progress
SELECT lives_ok(
  $$SELECT public.save_onboarding_draft(DATE '1991-05-14', 'salaried', 'resident_indian', '15l_30l', NULL, 'Maharashtra', 'Mumbai')$$,
  'save_onboarding_draft persists Step 1 planning draft'
);

SELECT is(
  (SELECT onboarding_status FROM public.profiles WHERE id = '88888888-8888-8888-8888-888888888801'::uuid),
  'in_progress',
  'save_onboarding_draft advances onboarding_status from not_started to in_progress'
);

-- 8: Atomic complete_user_onboarding provisions preferences, household name, and completed version=1
SELECT lives_ok(
  $$SELECT public.complete_user_onboarding(
      DATE '1991-05-14',
      'salaried',
      'resident_indian',
      'moderate',
      'old',
      '15l_30l',
      'en-IN',
      'INR',
      'Solo Onboarder',
      'Solo Custom Household',
      'Maharashtra',
      'Mumbai'
    )$$,
  'complete_user_onboarding succeeds atomically'
);

SELECT is(
  (SELECT onboarding_status || ':' || onboarding_version::text FROM public.profiles WHERE id = '88888888-8888-8888-8888-888888888801'::uuid),
  'completed:1',
  'complete_user_onboarding sets status=completed and version=1'
);

-- 10: Other authenticated users (even super_admin) cannot read another user's private financial profile via RLS
SELECT set_config('request.jwt.claims', '{"sub":"88888888-8888-8888-8888-888888888803","role":"authenticated"}', true);
SELECT is(
  (SELECT count(*)::int FROM public.user_financial_profiles WHERE user_id = '88888888-8888-8888-8888-888888888801'::uuid),
  0,
  'outsider/admin cannot read another user_financial_profiles row via RLS'
);

-- 11: Invited member completing onboarding preserves existing household membership without creating duplicate solo household
SELECT set_config('request.jwt.claims', '{"sub":"88888888-8888-8888-8888-888888888802","role":"authenticated"}', true);
SELECT is(
  (
    SELECT (
      (public.complete_user_onboarding(
        DATE '1993-11-02',
        'freelancer_consultant',
        'resident_indian',
        'aggressive',
        'new'
      ))->>'household_role'
    ) || ':' || (
      SELECT count(*)::text FROM public.household_members WHERE user_id = '88888888-8888-8888-8888-888888888802'::uuid
    )
  ),
  'member:1',
  'invited member keeps member role and does not create a duplicate solo household'
);

RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
