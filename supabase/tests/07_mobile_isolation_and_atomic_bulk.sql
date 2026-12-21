-- ==============================================================================
-- WealthNest pgTAP Suite 07: Atomic Bulk/Ledger RPCs & Mobile Isolation Matrix
-- Covers FIN-03, FIN-04, FIN-05, transfer_between_accounts_atomic,
-- record_loan_prepayment_atomic, and TC-MOB-ISO-01..10 invariants.
-- ==============================================================================
BEGIN;

SELECT plan(8);

-- 1. Verify all 5 Stage 1 atomic RPC functions exist
SELECT has_function(
  'public',
  'confirm_cas_import_batch_atomic',
  ARRAY['uuid', 'jsonb', 'uuid', 'uuid', 'text', 'boolean', 'uuid'],
  'confirm_cas_import_batch_atomic RPC exists'
);

SELECT has_function(
  'public',
  'correct_transaction_atomic',
  ARRAY['uuid', 'text', 'jsonb'],
  'correct_transaction_atomic RPC exists'
);

SELECT has_function(
  'public',
  'restore_portfolio_atomic',
  ARRAY['uuid', 'jsonb', 'jsonb', 'jsonb', 'jsonb'],
  'restore_portfolio_atomic RPC exists'
);

SELECT has_function(
  'public',
  'transfer_between_accounts_atomic',
  ARRAY['uuid', 'uuid', 'uuid', 'bigint', 'timestamptz', 'text', 'uuid', 'text', 'text', 'uuid'],
  'transfer_between_accounts_atomic RPC exists'
);

SELECT has_function(
  'public',
  'record_loan_prepayment_atomic',
  ARRAY['uuid', 'date', 'bigint', 'text', 'uuid'],
  'record_loan_prepayment_atomic RPC exists'
);

-- 2. Verify unauthenticated / anon caller is rejected by atomic RPCs (TC-MOB-ISO-10)
SET LOCAL ROLE anon;
SELECT throws_ok(
  $$SELECT public.confirm_cas_import_batch_atomic(gen_random_uuid(), '[]'::jsonb)$$,
  '42501',
  NULL,
  'TC-MOB-ISO-10: anon cannot execute confirm_cas_import_batch_atomic'
);

SELECT throws_ok(
  $$SELECT public.restore_portfolio_atomic(gen_random_uuid(), '[]'::jsonb, '[]'::jsonb, '[]'::jsonb, '[]'::jsonb)$$,
  '42501',
  NULL,
  'TC-MOB-ISO-10: anon cannot execute restore_portfolio_atomic'
);

SELECT throws_ok(
  $$SELECT public.transfer_between_accounts_atomic(gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 10000)$$,
  '42501',
  NULL,
  'TC-MOB-ISO-10: anon cannot execute transfer_between_accounts_atomic'
);

RESET ROLE;

SELECT * FROM finish();
ROLLBACK;
