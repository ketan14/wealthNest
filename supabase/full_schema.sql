-- >>> 20260101000000_initial_scaffold.sql <<<
-- WealthNest Database Migration Scaffold (Phase 0)
-- Production-oriented PostgreSQL schema definitions will be added in Phase 1+.
-- Do not run migrations yet; local Supabase instance is not required for Phase 0.

-- Placeholder migration entry to establish version control tracking
COMMENT ON SCHEMA public IS 'WealthNest core schema - Phase 0 scaffold initialized';

-- >>> 20260101000001_core_schema.sql <<<
-- ==============================================================================
-- WealthNest Phase 1: Core PostgreSQL Schema Migration
-- ==============================================================================

-- 1. Profiles Table (Linked to Supabase Auth)
CREATE TABLE IF NOT EXISTS public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  display_name text,
  default_currency text NOT NULL DEFAULT 'USD',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 2. Asset Classes (Taxonomy with visual tokens)
CREATE TABLE IF NOT EXISTS public.asset_classes (
  id text PRIMARY KEY,
  name text NOT NULL,
  description text,
  color_hex text NOT NULL,
  display_order int NOT NULL DEFAULT 0
);

-- Seed standard institutional asset classes (India First taxonomy)
INSERT INTO public.asset_classes (id, name, description, color_hex, display_order)
VALUES
  ('cash', 'Cash & Liquid Savings', 'Savings accounts, emergency fund, liquid mutual funds', '#10b981', 1),
  ('equity', 'Equities & Mutual Funds', 'NSE/BSE stocks, mutual funds, SIPs, Nifty index ETFs', '#3b82f6', 2),
  ('fixed_income', 'Fixed Income & Debt', 'Fixed deposits (FD), PPF, EPF, government bonds', '#8b5cf6', 3),
  ('commodity', 'Gold & Precious Metals', 'Sovereign Gold Bonds (SGB), physical 24K gold, silver', '#eab308', 4),
  ('real_estate', 'Real Estate & Land', 'Primary residence, commercial property, Indian REITs', '#f59e0b', 5),
  ('crypto', 'Digital Assets & Crypto', 'Major cryptocurrencies (subject to Indian VDA tax)', '#ec4899', 6),
  ('alternative', 'Alternative & Startups', 'Angel investments, private equity, collectibles', '#6366f1', 7)
ON CONFLICT (id) DO UPDATE SET
  name = EXCLUDED.name,
  description = EXCLUDED.description,
  color_hex = EXCLUDED.color_hex,
  display_order = EXCLUDED.display_order;

-- 3. Assets Table (User asset definitions)
CREATE TABLE IF NOT EXISTS public.assets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name text NOT NULL,
  ticker text,
  asset_class_id text NOT NULL REFERENCES public.asset_classes(id),
  currency text NOT NULL DEFAULT 'INR',
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 4. Holdings Table (Quantities and integer paise valuations)
CREATE TABLE IF NOT EXISTS public.holdings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  asset_id uuid NOT NULL REFERENCES public.assets(id) ON DELETE CASCADE,
  quantity numeric(20, 8) NOT NULL DEFAULT 0,
  unit_cost_cents bigint NOT NULL DEFAULT 0,
  current_value_cents bigint NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT unique_user_asset UNIQUE (user_id, asset_id)
);

-- 5. Transactions Table (Cashflow and trade audit log)
CREATE TABLE IF NOT EXISTS public.transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  asset_id uuid REFERENCES public.assets(id) ON DELETE SET NULL,
  type text NOT NULL CHECK (type IN ('buy', 'sell', 'deposit', 'withdrawal', 'dividend', 'fee')),
  quantity numeric(20, 8),
  amount_cents bigint NOT NULL,
  currency text NOT NULL DEFAULT 'INR',
  transaction_date timestamptz NOT NULL DEFAULT now(),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- ==============================================================================
-- Row Level Security (RLS) Policies
-- Strict multi-tenant isolation: Users can ONLY access their own records
-- ==============================================================================

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.asset_classes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.holdings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.transactions ENABLE ROW LEVEL SECURITY;

-- Profiles Policies
CREATE POLICY "Users can view their own profile"
  ON public.profiles FOR SELECT
  USING (auth.uid() = id);

CREATE POLICY "Users can update their own profile"
  ON public.profiles FOR UPDATE
  USING (auth.uid() = id);

-- Asset Classes Policy (Readable by all authenticated users)
CREATE POLICY "Asset classes are readable by authenticated users"
  ON public.asset_classes FOR SELECT
  TO authenticated, anon
  USING (true);

-- Assets Policies
CREATE POLICY "Users can view their own assets"
  ON public.assets FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Users can create their own assets"
  ON public.assets FOR INSERT
  WITH CHECK (auth.uid() = user_id);

CREATE POLICY "Users can update their own assets"
  ON public.assets FOR UPDATE
  USING (auth.uid() = user_id);

CREATE POLICY "Users can delete their own assets"
  ON public.assets FOR DELETE
  USING (auth.uid() = user_id);

-- Holdings Policies
CREATE POLICY "Users can view their own holdings"
  ON public.holdings FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Users can manage their own holdings"
  ON public.holdings FOR ALL
  USING (auth.uid() = user_id);

-- Transactions Policies
CREATE POLICY "Users can view their own transactions"
  ON public.transactions FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Users can insert their own transactions"
  ON public.transactions FOR INSERT
  WITH CHECK (auth.uid() = user_id);

-- ==============================================================================
-- Automatic User Profile Trigger on Signup
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger AS $$
BEGIN
  INSERT INTO public.profiles (id, display_name, default_currency)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'full_name', NEW.raw_user_meta_data->>'name', split_part(NEW.email, '@', 1)),
    'USD'
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Trigger execution on auth.users insert
DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- >>> 20260101000002_cas_import_schema.sql <<<
-- Migration: 20260101000002_cas_import_schema.sql
-- Description: Add ISIN to assets table and create import_batches audit table for NSDL/CDSL CAS ingestion

-- 1. Add ISIN column to assets table
ALTER TABLE public.assets ADD COLUMN IF NOT EXISTS isin text;

-- Index for fast lookup and duplicate prevention per user
CREATE INDEX IF NOT EXISTS idx_assets_user_isin ON public.assets (user_id, isin) WHERE isin IS NOT NULL;

-- 2. Import Batches Table (Audit trail without storing document contents)
CREATE TABLE IF NOT EXISTS public.import_batches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  provider text NOT NULL CHECK (provider IN ('NSDL', 'CDSL', 'UNKNOWN')),
  statement_date date NOT NULL,
  total_records int NOT NULL DEFAULT 0,
  imported_records int NOT NULL DEFAULT 0,
  updated_records int NOT NULL DEFAULT 0,
  skipped_records int NOT NULL DEFAULT 0,
  failed_records int NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'completed' CHECK (status IN ('pending', 'completed', 'failed', 'partial')),
  notes text,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 3. Row Level Security (RLS) for import_batches
ALTER TABLE public.import_batches ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Users can view their own import batches"
  ON public.import_batches FOR SELECT
  USING (auth.uid() = user_id);

CREATE POLICY "Users can insert their own import batches"
  ON public.import_batches FOR INSERT
  WITH CHECK (auth.uid() = user_id);

-- >>> 20260101000003_add_mutual_fund_asset_class.sql <<<
-- Migration 20260101000003: Add Mutual Funds as distinct institutional asset class
-- Separates direct listed equities and mutual fund schemes for precise asset allocation and taxation

INSERT INTO public.asset_classes (id, name, description, color_hex, display_order)
VALUES
  ('equity', 'Equities & Stocks', 'NSE/BSE listed stocks, shares, and Demat holdings', '#3b82f6', 1),
  ('mutual_fund', 'Mutual Funds', 'Direct & regular mutual fund folios, SIPs, ELSS', '#06b6d4', 2),
  ('fixed_income', 'Fixed Income & Debt', 'Fixed deposits (FD), PPF, EPF, government bonds', '#8b5cf6', 3),
  ('commodity', 'Gold & Precious Metals', 'Sovereign Gold Bonds (SGB), physical 24K gold, silver', '#eab308', 4),
  ('real_estate', 'Real Estate & Land', 'Primary residence, commercial property, Indian REITs', '#f59e0b', 5),
  ('cash', 'Cash & Liquid Savings', 'Savings accounts, emergency fund, liquid savings', '#10b981', 6),
  ('crypto', 'Digital Assets & Crypto', 'Major cryptocurrencies (subject to Indian VDA tax)', '#ec4899', 7),
  ('alternative', 'Alternative & Startups', 'Angel investments, private equity, collectibles', '#6366f1', 8)
ON CONFLICT (id) DO UPDATE SET
  name = EXCLUDED.name,
  description = EXCLUDED.description,
  color_hex = EXCLUDED.color_hex,
  display_order = EXCLUDED.display_order;

-- >>> 20260101000004_separate_equities_and_mutual_funds.sql <<<
-- Migration 20260101000004: Separate Direct Equities and Mutual Funds
-- Adds structured instrument details, folios, demat accounts, and relaxes single-holding per asset constraint

-- 1. Structured instrument fields on assets table
ALTER TABLE public.assets ADD COLUMN IF NOT EXISTS instrument_type text DEFAULT 'equity_share';
ALTER TABLE public.assets ADD COLUMN IF NOT EXISTS amc_name text;

-- 2. Structured holding columns for Demat accounts, Folios, Plans, and Cost Basis verification
ALTER TABLE public.holdings ADD COLUMN IF NOT EXISTS demat_account_id text;
ALTER TABLE public.holdings ADD COLUMN IF NOT EXISTS folio_number text;
ALTER TABLE public.holdings ADD COLUMN IF NOT EXISTS amc_name text;
ALTER TABLE public.holdings ADD COLUMN IF NOT EXISTS scheme_plan text;
ALTER TABLE public.holdings ADD COLUMN IF NOT EXISTS cost_basis_verified boolean NOT NULL DEFAULT false;
ALTER TABLE public.holdings ADD COLUMN IF NOT EXISTS source text NOT NULL DEFAULT 'manual';

-- 3. Relax single-holding constraint to support multiple folios of the same scheme or multiple demat accounts
ALTER TABLE public.holdings DROP CONSTRAINT IF EXISTS unique_user_asset;

-- Unique index ensuring idempotent holdings per user + asset + folio + demat account
CREATE UNIQUE INDEX IF NOT EXISTS idx_holdings_user_asset_account 
  ON public.holdings (user_id, asset_id, COALESCE(folio_number, ''), COALESCE(demat_account_id, ''));

-- Fast lookup indexes
CREATE INDEX IF NOT EXISTS idx_holdings_folio ON public.holdings (user_id, folio_number) WHERE folio_number IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_holdings_demat ON public.holdings (user_id, demat_account_id) WHERE demat_account_id IS NOT NULL;

-- >>> 20260101000005_loans_and_liabilities.sql <<<
-- ==============================================================================
-- WealthNest Phase 5: Loans & Liabilities Module Schema Migration
-- ==============================================================================

-- 1. Asset Valuations Table (Dated historical valuations for properties and assets)
CREATE TABLE IF NOT EXISTS public.asset_valuations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  asset_id uuid NOT NULL REFERENCES public.assets(id) ON DELETE CASCADE,
  valuation_cents bigint NOT NULL CHECK (valuation_cents >= 0),
  currency text NOT NULL DEFAULT 'INR',
  as_of_date date NOT NULL,
  source text NOT NULL DEFAULT 'manual_appraisal',
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT unique_user_asset_valuation_date UNIQUE (user_id, asset_id, as_of_date)
);

CREATE INDEX IF NOT EXISTS idx_asset_valuations_asset_date 
  ON public.asset_valuations (asset_id, as_of_date DESC);

CREATE INDEX IF NOT EXISTS idx_asset_valuations_user_date 
  ON public.asset_valuations (user_id, as_of_date DESC);

-- 2. Liabilities Table (Household/user-owned loans and debt obligations)
CREATE TABLE IF NOT EXISTS public.liabilities (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name text NOT NULL,
  loan_type text NOT NULL CHECK (
    loan_type IN ('home_loan', 'vehicle_loan', 'personal_loan', 'education_loan', 'credit_card', 'gold_loan', 'business_loan', 'other')
  ),
  lender text NOT NULL,
  account_number text,
  original_principal_cents bigint NOT NULL CHECK (original_principal_cents > 0),
  interest_rate numeric(5, 2) NOT NULL CHECK (interest_rate >= 0),
  interest_type text NOT NULL DEFAULT 'floating' CHECK (interest_type IN ('fixed', 'floating')),
  tenure_months integer CHECK (tenure_months > 0),
  emi_amount_cents bigint NOT NULL DEFAULT 0 CHECK (emi_amount_cents >= 0),
  currency text NOT NULL DEFAULT 'INR',
  start_date date,
  end_date date,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'closed', 'refinanced', 'defaulted')),
  linked_asset_id uuid REFERENCES public.assets(id) ON DELETE SET NULL,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_liabilities_user_status 
  ON public.liabilities (user_id, status);

CREATE INDEX IF NOT EXISTS idx_liabilities_linked_asset 
  ON public.liabilities (linked_asset_id) WHERE linked_asset_id IS NOT NULL;

-- 3. Liability Balances Table (Dated outstanding principal snapshots)
CREATE TABLE IF NOT EXISTS public.liability_balances (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  liability_id uuid NOT NULL REFERENCES public.liabilities(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  balance_cents bigint NOT NULL CHECK (balance_cents >= 0),
  as_of_date date NOT NULL,
  source text NOT NULL DEFAULT 'manual',
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT unique_liability_balance_date UNIQUE (liability_id, as_of_date)
);

CREATE INDEX IF NOT EXISTS idx_liability_balances_lookup 
  ON public.liability_balances (liability_id, as_of_date DESC);

CREATE INDEX IF NOT EXISTS idx_liability_balances_user_date 
  ON public.liability_balances (user_id, as_of_date DESC);

-- 4. Asset Liability Links Table (Supports multiple loans per property / asset)
CREATE TABLE IF NOT EXISTS public.asset_liability_links (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  asset_id uuid NOT NULL REFERENCES public.assets(id) ON DELETE CASCADE,
  liability_id uuid NOT NULL REFERENCES public.liabilities(id) ON DELETE CASCADE,
  link_type text NOT NULL DEFAULT 'mortgage' CHECK (
    link_type IN ('mortgage', 'collateral', 'pledge', 'hypothecation', 'unsecured')
  ),
  ownership_share_percentage numeric(5, 2) NOT NULL DEFAULT 100.00 CHECK (
    ownership_share_percentage > 0 AND ownership_share_percentage <= 100
  ),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT unique_asset_liability_link UNIQUE (asset_id, liability_id)
);

CREATE INDEX IF NOT EXISTS idx_asset_liability_links_asset 
  ON public.asset_liability_links (asset_id);

CREATE INDEX IF NOT EXISTS idx_asset_liability_links_liability 
  ON public.asset_liability_links (liability_id);

-- 5. Loan Payments Table (Principal and interest components separated)
CREATE TABLE IF NOT EXISTS public.loan_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  liability_id uuid NOT NULL REFERENCES public.liabilities(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  payment_date date NOT NULL,
  total_payment_cents bigint NOT NULL CHECK (total_payment_cents >= 0),
  principal_cents bigint NOT NULL DEFAULT 0 CHECK (principal_cents >= 0),
  interest_cents bigint NOT NULL DEFAULT 0 CHECK (interest_cents >= 0),
  extra_payment_cents bigint NOT NULL DEFAULT 0 CHECK (extra_payment_cents >= 0),
  currency text NOT NULL DEFAULT 'INR',
  transaction_id uuid REFERENCES public.transactions(id) ON DELETE SET NULL,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT check_payment_components CHECK (principal_cents + interest_cents + extra_payment_cents <= total_payment_cents)
);

CREATE INDEX IF NOT EXISTS idx_loan_payments_liability_date 
  ON public.loan_payments (liability_id, payment_date DESC);

-- ==============================================================================
-- Row Level Security (RLS) Policies
-- Strict multi-tenant isolation: Users can ONLY access their own records
-- ==============================================================================

ALTER TABLE public.asset_valuations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.liabilities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.liability_balances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.asset_liability_links ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.loan_payments ENABLE ROW LEVEL SECURITY;

-- asset_valuations RLS
CREATE POLICY "Users can manage their own asset valuations"
  ON public.asset_valuations FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- liabilities RLS
CREATE POLICY "Users can manage their own liabilities"
  ON public.liabilities FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- liability_balances RLS
CREATE POLICY "Users can manage their own liability balances"
  ON public.liability_balances FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- asset_liability_links RLS
CREATE POLICY "Users can manage their own asset liability links"
  ON public.asset_liability_links FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- loan_payments RLS
CREATE POLICY "Users can manage their own loan payments"
  ON public.loan_payments FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- >>> 20260101000006_financial_goals.sql <<<
-- ==============================================================================
-- WealthNest Phase 5: Financial Goals & Milestones Schema Migration
-- ==============================================================================

-- 1. Goals Table (User-defined financial targets, retirement, emergency fund)
CREATE TABLE IF NOT EXISTS public.goals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name text NOT NULL,
  category text NOT NULL CHECK (
    category IN ('emergency_fund', 'retirement', 'home_purchase', 'education', 'wealth_creation', 'vehicle', 'vacation', 'other')
  ),
  target_amount_cents bigint NOT NULL CHECK (target_amount_cents > 0),
  target_date date NOT NULL,
  initial_saved_cents bigint NOT NULL DEFAULT 0 CHECK (initial_saved_cents >= 0),
  monthly_contribution_cents bigint NOT NULL DEFAULT 0 CHECK (monthly_contribution_cents >= 0),
  expected_return_rate numeric(5, 2) NOT NULL DEFAULT 12.00 CHECK (expected_return_rate >= 0),
  inflation_rate numeric(5, 2) NOT NULL DEFAULT 6.00 CHECK (inflation_rate >= 0),
  priority text NOT NULL DEFAULT 'medium' CHECK (priority IN ('low', 'medium', 'high', 'critical')),
  currency text NOT NULL DEFAULT 'INR',
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_goals_user_category 
  ON public.goals (user_id, category);

CREATE INDEX IF NOT EXISTS idx_goals_user_target_date 
  ON public.goals (user_id, target_date ASC);

-- 2. Goal Holding Allocations Table (Links specific assets/holdings to a goal)
CREATE TABLE IF NOT EXISTS public.goal_holding_allocations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  goal_id uuid NOT NULL REFERENCES public.goals(id) ON DELETE CASCADE,
  holding_id uuid NOT NULL REFERENCES public.holdings(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  allocation_percentage numeric(5, 2) NOT NULL DEFAULT 100.00 CHECK (
    allocation_percentage > 0 AND allocation_percentage <= 100.00
  ),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT unique_goal_holding UNIQUE (goal_id, holding_id)
);

CREATE INDEX IF NOT EXISTS idx_goal_holding_allocations_goal 
  ON public.goal_holding_allocations (goal_id);

CREATE INDEX IF NOT EXISTS idx_goal_holding_allocations_holding 
  ON public.goal_holding_allocations (holding_id);

-- ==============================================================================
-- Row-Level Security (RLS)
-- ==============================================================================

ALTER TABLE public.goals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.goal_holding_allocations ENABLE ROW LEVEL SECURITY;

-- Goals Policies
CREATE POLICY "Users can manage their own goals"
  ON public.goals FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- Goal Holding Allocations Policies
CREATE POLICY "Users can manage their own goal holding allocations"
  ON public.goal_holding_allocations FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- >>> 20260101000007_family_entities_and_accounts.sql <<<
-- ==============================================================================
-- WealthNest Phase 6A: Multi-Demat & Family Portfolios Schema Migration
-- ==============================================================================

-- 1. Family Members Table (Legal entities, HUF, Spouse, Children, Self)
CREATE TABLE IF NOT EXISTS public.family_members (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name text NOT NULL,
  relationship text NOT NULL CHECK (
    relationship IN ('self', 'spouse', 'huf', 'child', 'parent', 'other')
  ),
  pan_masked text,
  color_hex text NOT NULL DEFAULT '#3b82f6',
  is_primary boolean NOT NULL DEFAULT false,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_family_members_user_rel 
  ON public.family_members (user_id, relationship);

-- 2. Portfolio Accounts Table (Demat accounts, Mutual Fund Folios, PPF/NPS accounts)
CREATE TABLE IF NOT EXISTS public.portfolio_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  member_id uuid NOT NULL REFERENCES public.family_members(id) ON DELETE CASCADE,
  account_name text NOT NULL,
  broker_name text NOT NULL,
  depository text NOT NULL DEFAULT 'CDSL' CHECK (
    depository IN ('CDSL', 'NSDL', 'CAMS', 'KFINTECH', 'RBI', 'OTHER')
  ),
  account_number_masked text,
  account_type text NOT NULL DEFAULT 'demat' CHECK (
    account_type IN ('demat', 'mutual_fund_folio', 'savings_bank', 'ppf_epf', 'nps', 'other')
  ),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_portfolio_accounts_user_member 
  ON public.portfolio_accounts (user_id, member_id);

-- 3. Extend Holdings with Entity & Account References
ALTER TABLE public.holdings 
  ADD COLUMN IF NOT EXISTS member_id uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS account_id uuid REFERENCES public.portfolio_accounts(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_holdings_member 
  ON public.holdings (member_id);

CREATE INDEX IF NOT EXISTS idx_holdings_account 
  ON public.holdings (account_id);

-- 4. Extend Transactions with Entity & Account References
ALTER TABLE public.transactions 
  ADD COLUMN IF NOT EXISTS member_id uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS account_id uuid REFERENCES public.portfolio_accounts(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_transactions_member 
  ON public.transactions (member_id);

CREATE INDEX IF NOT EXISTS idx_transactions_account 
  ON public.transactions (account_id);

-- ==============================================================================
-- Row-Level Security (RLS)
-- ==============================================================================

ALTER TABLE public.family_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.portfolio_accounts ENABLE ROW LEVEL SECURITY;

-- Family Members Policies
CREATE POLICY "Users can manage their own family members"
  ON public.family_members FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- Portfolio Accounts Policies
CREATE POLICY "Users can manage their own portfolio accounts"
  ON public.portfolio_accounts FOR ALL
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- >>> 20260101000008_family_goals_and_liabilities.sql <<<
-- ==============================================================================
-- WealthNest Phase 6A Extended: Family Goals & Liabilities Scoping Migration
-- ==============================================================================

-- 1. Extend Goals Table with Family Member / Beneficiary Reference
ALTER TABLE public.goals 
  ADD COLUMN IF NOT EXISTS member_id uuid REFERENCES public.family_members(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_goals_member 
  ON public.goals (member_id);

-- 2. Extend Liabilities Table with Primary Borrower & Co-Borrower References
ALTER TABLE public.liabilities 
  ADD COLUMN IF NOT EXISTS member_id uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS co_borrower_ids uuid[] DEFAULT '{}';

CREATE INDEX IF NOT EXISTS idx_liabilities_member 
  ON public.liabilities (member_id);

-- >>> 20260101000009_admin_portal_and_access_control.sql <<<
-- ==============================================================================
-- WealthNest Phase 7: Complete Admin Portal, User Management & Security Migration
-- ==============================================================================

-- 1. Create Platform Admin Roles Table
-- Independent of household/family roles; strictly governs administrative access
CREATE TABLE IF NOT EXISTS public.platform_admin_roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN ('super_admin', 'support_admin', 'auditor')),
  is_active boolean NOT NULL DEFAULT true,
  granted_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  granted_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  revoked_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

-- Index for fast role lookup
CREATE INDEX IF NOT EXISTS idx_platform_admin_roles_active 
  ON public.platform_admin_roles (user_id, role) 
  WHERE is_active = true;

-- Helper functions to check admin roles
CREATE OR REPLACE FUNCTION public.is_platform_admin(check_user_id uuid)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 
    FROM public.platform_admin_roles 
    WHERE user_id = check_user_id 
      AND is_active = true
  );
$$;

CREATE OR REPLACE FUNCTION public.get_platform_admin_role(check_user_id uuid)
RETURNS text
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT role 
  FROM public.platform_admin_roles 
  WHERE user_id = check_user_id 
    AND is_active = true 
  ORDER BY 
    CASE role 
      WHEN 'super_admin' THEN 1 
      WHEN 'support_admin' THEN 2 
      WHEN 'auditor' THEN 3 
      ELSE 4 
    END ASC 
  LIMIT 1;
$$;

-- 2. User Access Status Table
-- Tracks lifecycle states: invited, active, suspended, deactivated
CREATE TABLE IF NOT EXISTS public.user_access_status (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('invited', 'active', 'suspended', 'deactivated')),
  reason_code text,
  reason_details text,
  changed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_user_access_status_status 
  ON public.user_access_status (status);

-- 3. Append-Only Admin Audit Logs Table
-- Immutable audit record of all administrative and security-relevant actions
CREATE TABLE IF NOT EXISTS public.admin_audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  target_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  action text NOT NULL,
  outcome text NOT NULL CHECK (outcome IN ('success', 'failure', 'denied')),
  reason_code text,
  ip_address text,
  safe_metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_admin_audit_logs_actor ON public.admin_audit_logs (actor_user_id);
CREATE INDEX IF NOT EXISTS idx_admin_audit_logs_target ON public.admin_audit_logs (target_user_id);
CREATE INDEX IF NOT EXISTS idx_admin_audit_logs_action ON public.admin_audit_logs (action);
CREATE INDEX IF NOT EXISTS idx_admin_audit_logs_created ON public.admin_audit_logs (created_at DESC);

-- Trigger to guarantee append-only immutability for audit logs
CREATE OR REPLACE FUNCTION public.prevent_audit_log_modification()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'admin_audit_logs records are strictly append-only and immutable. UPDATE and DELETE are prohibited.';
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_audit_log_mod ON public.admin_audit_logs;
CREATE TRIGGER trg_prevent_audit_log_mod
  BEFORE UPDATE OR DELETE ON public.admin_audit_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_audit_log_modification();

-- Helper function to log administrative actions
CREATE OR REPLACE FUNCTION public.log_admin_action(
  p_actor_user_id uuid,
  p_target_user_id uuid,
  p_action text,
  p_outcome text,
  p_reason_code text DEFAULT NULL,
  p_safe_metadata jsonb DEFAULT '{}'::jsonb,
  p_ip_address text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_log_id uuid;
BEGIN
  INSERT INTO public.admin_audit_logs (
    actor_user_id,
    target_user_id,
    action,
    outcome,
    reason_code,
    safe_metadata,
    ip_address
  ) VALUES (
    p_actor_user_id,
    p_target_user_id,
    p_action,
    p_outcome,
    p_reason_code,
    p_safe_metadata,
    p_ip_address
  ) RETURNING id INTO v_log_id;

  RETURN v_log_id;
END;
$$;

-- 4. Multi-User Households & Membership Tables
CREATE TABLE IF NOT EXISTS public.households (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE TABLE IF NOT EXISTS public.household_members (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  household_role text NOT NULL DEFAULT 'member' CHECK (household_role IN ('primary_owner', 'member', 'viewer')),
  joined_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  UNIQUE (household_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_household_members_user ON public.household_members (user_id);

-- 5. Row-Level Security Configuration
ALTER TABLE public.platform_admin_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_access_status ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.admin_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.households ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.household_members ENABLE ROW LEVEL SECURITY;

-- platform_admin_roles policies:
-- Users can see their own role; Platform admins can see all; only super_admin can modify
DROP POLICY IF EXISTS "Users can view own platform admin role" ON public.platform_admin_roles;
CREATE POLICY "Users can view own platform admin role"
  ON public.platform_admin_roles FOR SELECT
  USING (auth.uid() = user_id OR public.is_platform_admin(auth.uid()));

-- user_access_status policies:
-- Users can view their own status; Platform admins can see all; only platform admins can modify
DROP POLICY IF EXISTS "Users can view own access status" ON public.user_access_status;
CREATE POLICY "Users can view own access status"
  ON public.user_access_status FOR SELECT
  USING (auth.uid() = user_id OR public.is_platform_admin(auth.uid()));

-- admin_audit_logs policies:
-- Only platform admins can view audit logs; append-only via security definer or admin insert
DROP POLICY IF EXISTS "Platform admins can view audit logs" ON public.admin_audit_logs;
CREATE POLICY "Platform admins can view audit logs"
  ON public.admin_audit_logs FOR SELECT
  USING (public.is_platform_admin(auth.uid()));

DROP POLICY IF EXISTS "Platform admins can insert audit logs" ON public.admin_audit_logs;
CREATE POLICY "Platform admins can insert audit logs"
  ON public.admin_audit_logs FOR INSERT
  WITH CHECK (public.is_platform_admin(auth.uid()) OR auth.uid() IS NULL);

-- households policies:
-- Household members can view/manage their households; platform admins can view metadata
DROP POLICY IF EXISTS "Household members view household" ON public.households;
CREATE POLICY "Household members view household"
  ON public.households FOR SELECT
  USING (
    EXISTS (SELECT 1 FROM public.household_members WHERE household_id = public.households.id AND user_id = auth.uid())
    OR public.is_platform_admin(auth.uid())
  );

DROP POLICY IF EXISTS "Household members view members" ON public.household_members;
CREATE POLICY "Household members view members"
  ON public.household_members FOR SELECT
  USING (
    household_id IN (SELECT household_id FROM public.household_members WHERE user_id = auth.uid())
    OR public.is_platform_admin(auth.uid())
  );

-- Update profiles policy so platform admins can view user display names
DROP POLICY IF EXISTS "Platform admins can view profiles" ON public.profiles;
CREATE POLICY "Platform admins can view profiles"
  ON public.profiles FOR SELECT
  USING (auth.uid() = id OR public.is_platform_admin(auth.uid()));

-- 6. Administrative RPC Functions

-- RPC: List users with pagination, filtering, status, and role
CREATE OR REPLACE FUNCTION public.admin_get_users(
  p_page int DEFAULT 1,
  p_limit int DEFAULT 20,
  p_search text DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_role text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offset int;
  v_total int;
  v_users jsonb;
BEGIN
  -- Authorize caller
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_limit, 1);

  -- Count total matching
  SELECT COUNT(DISTINCT u.id) INTO v_total
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  LEFT JOIN public.user_access_status s ON s.user_id = u.id
  LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
  WHERE (p_search IS NULL OR p_search = '' OR u.email ILIKE '%' || p_search || '%' OR p.display_name ILIKE '%' || p_search || '%')
    AND (p_status IS NULL OR p_status = '' OR COALESCE(s.status, 'active') = p_status)
    AND (p_role IS NULL OR p_role = '' OR r.role = p_role);

  -- Fetch items
  SELECT jsonb_agg(row_to_json(t)) INTO v_users
  FROM (
    SELECT 
      u.id,
      u.email,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS display_name,
      COALESCE(s.status, 'active') AS status,
      s.reason_code,
      s.reason_details,
      r.role AS platform_role,
      u.created_at,
      u.last_sign_in_at,
      (SELECT COUNT(*) FROM public.household_members hm WHERE hm.user_id = u.id) AS household_count
    FROM auth.users u
    LEFT JOIN public.profiles p ON p.id = u.id
    LEFT JOIN public.user_access_status s ON s.user_id = u.id
    LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
    WHERE (p_search IS NULL OR p_search = '' OR u.email ILIKE '%' || p_search || '%' OR p.display_name ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR p_status = '' OR COALESCE(s.status, 'active') = p_status)
      AND (p_role IS NULL OR p_role = '' OR r.role = p_role)
    ORDER BY u.created_at DESC
    LIMIT p_limit OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'users', COALESCE(v_users, '[]'::jsonb),
    'total', v_total,
    'page', p_page,
    'limit', p_limit
  );
END;
$$;

-- RPC: Get User Detail (Explicitly isolated from financial balances / holdings / transactions)
CREATE OR REPLACE FUNCTION public.admin_get_user_detail(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user jsonb;
  v_households jsonb;
  v_audit_history jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  SELECT jsonb_build_object(
    'id', u.id,
    'email', u.email,
    'display_name', COALESCE(p.display_name, split_part(u.email, '@', 1)),
    'default_currency', p.default_currency,
    'status', COALESCE(s.status, 'active'),
    'reason_code', s.reason_code,
    'reason_details', s.reason_details,
    'status_updated_at', s.updated_at,
    'platform_role', r.role,
    'role_granted_at', r.granted_at,
    'created_at', u.created_at,
    'last_sign_in_at', u.last_sign_in_at
  ) INTO v_user
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  LEFT JOIN public.user_access_status s ON s.user_id = u.id
  LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
  WHERE u.id = p_user_id;

  IF v_user IS NULL THEN
    RAISE EXCEPTION 'User not found';
  END IF;

  -- Associated households metadata (metadata only, no financial portfolios)
  SELECT jsonb_agg(row_to_json(h_row)) INTO v_households
  FROM (
    SELECT 
      h.id,
      h.name,
      hm.household_role,
      hm.joined_at,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id) AS total_members
    FROM public.household_members hm
    JOIN public.households h ON h.id = hm.household_id
    WHERE hm.user_id = p_user_id
  ) h_row;

  -- Target audit trail
  SELECT jsonb_agg(row_to_json(a_row)) INTO v_audit_history
  FROM (
    SELECT 
      a.id,
      a.action,
      a.outcome,
      a.reason_code,
      a.created_at,
      a.safe_metadata,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS actor_name
    FROM public.admin_audit_logs a
    LEFT JOIN auth.users u ON u.id = a.actor_user_id
    LEFT JOIN public.profiles p ON p.id = a.actor_user_id
    WHERE a.target_user_id = p_user_id
    ORDER BY a.created_at DESC
    LIMIT 20
  ) a_row;

  RETURN jsonb_build_object(
    'user', v_user,
    'households', COALESCE(v_households, '[]'::jsonb),
    'recent_audits', COALESCE(v_audit_history, '[]'::jsonb)
  );
END;
$$;

-- RPC: Set User Status (Lifecycle management with mandatory audit and self-protection)
CREATE OR REPLACE FUNCTION public.admin_set_user_status(
  p_target_user_id uuid,
  p_status text,
  p_reason_code text,
  p_reason_details text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_current_status text;
BEGIN
  v_caller_role := public.get_platform_admin_role(v_caller_id);
  
  IF v_caller_role NOT IN ('super_admin', 'support_admin') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient permissions to change user status';
  END IF;

  -- Invariant: Administrator cannot suspend or deactivate themselves
  IF p_target_user_id = v_caller_id AND p_status IN ('suspended', 'deactivated') THEN
    PERFORM public.log_admin_action(
      v_caller_id, 
      p_target_user_id, 
      'USER_STATUS_CHANGE', 
      'denied', 
      'SELF_STATUS_CHANGE_PROHIBITED', 
      jsonb_build_object('attempted_status', p_status)
    );
    RAISE EXCEPTION 'Administrative Invariant: You cannot suspend or deactivate your own account';
  END IF;

  SELECT status INTO v_current_status
  FROM public.user_access_status
  WHERE user_id = p_target_user_id;

  INSERT INTO public.user_access_status (
    user_id, status, reason_code, reason_details, changed_by, updated_at
  ) VALUES (
    p_target_user_id, p_status, p_reason_code, p_reason_details, v_caller_id, now()
  )
  ON CONFLICT (user_id) DO UPDATE SET
    status = EXCLUDED.status,
    reason_code = EXCLUDED.reason_code,
    reason_details = EXCLUDED.reason_details,
    changed_by = EXCLUDED.changed_by,
    updated_at = now();

  -- Record audit log
  PERFORM public.log_admin_action(
    v_caller_id,
    p_target_user_id,
    'USER_STATUS_CHANGE',
    'success',
    p_reason_code,
    jsonb_build_object(
      'previous_status', COALESCE(v_current_status, 'active'),
      'new_status', p_status,
      'reason_details', p_reason_details
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'user_id', p_target_user_id,
    'new_status', p_status
  );
END;
$$;

-- RPC: Manage Platform Roles (Grant or Revoke)
CREATE OR REPLACE FUNCTION public.admin_manage_role(
  p_target_user_id uuid,
  p_role text,
  p_action text -- 'grant' or 'revoke'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_active_super_admins int;
BEGIN
  v_caller_role := public.get_platform_admin_role(v_caller_id);
  
  IF v_caller_role != 'super_admin' THEN
    RAISE EXCEPTION 'Access Denied: Only super_admin can grant or revoke platform roles';
  END IF;

  IF p_action = 'grant' THEN
    INSERT INTO public.platform_admin_roles (
      user_id, role, is_active, granted_by, granted_at
    ) VALUES (
      p_target_user_id, p_role, true, v_caller_id, now()
    );

    PERFORM public.log_admin_action(
      v_caller_id,
      p_target_user_id,
      'ROLE_GRANTED',
      'success',
      'PLATFORM_RBAC_ASSIGNMENT',
      jsonb_build_object('role', p_role)
    );

  ELSIF p_action = 'revoke' THEN
    -- Invariant: Cannot revoke the last active super_admin
    IF p_role = 'super_admin' THEN
      SELECT COUNT(*) INTO v_active_super_admins
      FROM public.platform_admin_roles
      WHERE role = 'super_admin' AND is_active = true;

      IF v_active_super_admins <= 1 THEN
        PERFORM public.log_admin_action(
          v_caller_id,
          p_target_user_id,
          'ROLE_REVOKED',
          'denied',
          'CANNOT_REVOKE_LAST_SUPER_ADMIN',
          jsonb_build_object('target_role', p_role)
        );
        RAISE EXCEPTION 'Administrative Invariant: Cannot revoke the last active super_admin';
      END IF;
    END IF;

    UPDATE public.platform_admin_roles
    SET is_active = false,
        revoked_by = v_caller_id,
        revoked_at = now(),
        updated_at = now()
    WHERE user_id = p_target_user_id AND role = p_role AND is_active = true;

    PERFORM public.log_admin_action(
      v_caller_id,
      p_target_user_id,
      'ROLE_REVOKED',
      'success',
      'PLATFORM_RBAC_REMOVAL',
      jsonb_build_object('role', p_role)
    );
  ELSE
    RAISE EXCEPTION 'Invalid action: specify grant or revoke';
  END IF;

  RETURN jsonb_build_object('success', true, 'action', p_action, 'role', p_role);
END;
$$;

-- RPC: System Overview Dashboard Stats
CREATE OR REPLACE FUNCTION public.admin_get_dashboard_stats()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_total_users int;
  v_active_users int;
  v_suspended_users int;
  v_invited_users int;
  v_total_households int;
  v_total_audit_events int;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  SELECT COUNT(*) INTO v_total_users FROM auth.users;

  SELECT 
    COUNT(*) FILTER (WHERE COALESCE(status, 'active') = 'active'),
    COUNT(*) FILTER (WHERE status = 'suspended'),
    COUNT(*) FILTER (WHERE status = 'invited')
  INTO v_active_users, v_suspended_users, v_invited_users
  FROM public.user_access_status;

  -- Add users without access status row to active count
  v_active_users := v_active_users + (v_total_users - (SELECT COUNT(*) FROM public.user_access_status));

  SELECT COUNT(*) INTO v_total_households FROM public.households;
  SELECT COUNT(*) INTO v_total_audit_events FROM public.admin_audit_logs;

  RETURN jsonb_build_object(
    'total_users', v_total_users,
    'active_users', v_active_users,
    'suspended_users', v_suspended_users,
    'invited_users', v_invited_users,
    'total_households', v_total_households,
    'total_audit_events', v_total_audit_events
  );
END;
$$;

-- RPC: Paginated Audit Log Explorer
CREATE OR REPLACE FUNCTION public.admin_get_audit_logs(
  p_page int DEFAULT 1,
  p_limit int DEFAULT 30,
  p_action text DEFAULT NULL,
  p_target_user_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offset int;
  v_total int;
  v_logs jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_limit, 1);

  SELECT COUNT(*) INTO v_total
  FROM public.admin_audit_logs a
  WHERE (p_action IS NULL OR p_action = '' OR a.action = p_action)
    AND (p_target_user_id IS NULL OR a.target_user_id = p_target_user_id);

  SELECT jsonb_agg(row_to_json(t)) INTO v_logs
  FROM (
    SELECT 
      a.id,
      a.actor_user_id,
      COALESCE(pa.display_name, split_part(ua.email, '@', 1), 'System') AS actor_name,
      a.target_user_id,
      COALESCE(pt.display_name, split_part(ut.email, '@', 1), 'N/A') AS target_name,
      a.action,
      a.outcome,
      a.reason_code,
      a.ip_address,
      a.safe_metadata,
      a.created_at
    FROM public.admin_audit_logs a
    LEFT JOIN auth.users ua ON ua.id = a.actor_user_id
    LEFT JOIN public.profiles pa ON pa.id = a.actor_user_id
    LEFT JOIN auth.users ut ON ut.id = a.target_user_id
    LEFT JOIN public.profiles pt ON pt.id = a.target_user_id
    WHERE (p_action IS NULL OR p_action = '' OR a.action = p_action)
      AND (p_target_user_id IS NULL OR a.target_user_id = p_target_user_id)
    ORDER BY a.created_at DESC
    LIMIT p_limit OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'logs', COALESCE(v_logs, '[]'::jsonb),
    'total', v_total,
    'page', p_page,
    'limit', p_limit
  );
END;
$$;

-- RPC: Paginated Households Explorer
CREATE OR REPLACE FUNCTION public.admin_get_households(
  p_page int DEFAULT 1,
  p_limit int DEFAULT 20,
  p_search text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offset int;
  v_total int;
  v_households jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_limit, 1);

  SELECT COUNT(*) INTO v_total
  FROM public.households h
  WHERE (p_search IS NULL OR p_search = '' OR h.name ILIKE '%' || p_search || '%');

  SELECT jsonb_agg(row_to_json(t)) INTO v_households
  FROM (
    SELECT 
      h.id,
      h.name,
      h.created_at,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS created_by_name,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id) AS member_count
    FROM public.households h
    LEFT JOIN auth.users u ON u.id = h.created_by
    LEFT JOIN public.profiles p ON p.id = h.created_by
    WHERE (p_search IS NULL OR p_search = '' OR h.name ILIKE '%' || p_search || '%')
    ORDER BY h.created_at DESC
    LIMIT p_limit OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'households', COALESCE(v_households, '[]'::jsonb),
    'total', v_total,
    'page', p_page,
    'limit', p_limit
  );
END;
$$;

-- 7. Seed Data: Bootstrap initial admin and household for investor@wealthnest.local
DO $$
DECLARE
  v_investor_id uuid := '4c4fa116-57d5-4fc8-af89-be56b5069b50';
  v_exists boolean;
  v_household_id uuid;
BEGIN
  SELECT EXISTS (SELECT 1 FROM auth.users WHERE id = v_investor_id) INTO v_exists;

  IF v_exists THEN
    -- Ensure user_access_status is active
    INSERT INTO public.user_access_status (user_id, status, reason_code, reason_details)
    VALUES (v_investor_id, 'active', 'SYSTEM_BOOTSTRAP', 'Initial system administrator account')
    ON CONFLICT (user_id) DO NOTHING;

    -- Assign super_admin role
    INSERT INTO public.platform_admin_roles (user_id, role, is_active, granted_at)
    VALUES (v_investor_id, 'super_admin', true, now())
    ON CONFLICT DO NOTHING;

    -- Create default Vaghela Household tenant if not already present
    INSERT INTO public.households (id, name, created_by)
    VALUES ('a0000000-0000-0000-0000-000000000001'::uuid, 'Vaghela Household', v_investor_id)
    ON CONFLICT DO NOTHING;

    INSERT INTO public.household_members (household_id, user_id, household_role)
    VALUES ('a0000000-0000-0000-0000-000000000001'::uuid, v_investor_id, 'primary_owner')
    ON CONFLICT DO NOTHING;

    -- Record initial bootstrap audit event
    INSERT INTO public.admin_audit_logs (
      actor_user_id,
      target_user_id,
      action,
      outcome,
      reason_code,
      safe_metadata
    ) VALUES (
      v_investor_id,
      v_investor_id,
      'SYSTEM_BOOTSTRAP',
      'success',
      'INITIAL_DEPLOYMENT',
      jsonb_build_object('note', 'Platform admin and Vaghela Household bootstrapped')
    );
  END IF;
END;
$$;

-- >>> 20260101000010_admin_support_sessions.sql <<<
-- ==============================================================================
-- WealthNest Phase 8: Secure Support Impersonation / View-as-User Mode Migration
-- ==============================================================================

-- 1. Create Support Sessions Table
-- Tracks ephemeral, server-bound read-only support sessions initiated by administrators
CREATE TABLE IF NOT EXISTS public.admin_support_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  target_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  reason text NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  expires_at timestamptz NOT NULL DEFAULT (now() + INTERVAL '15 minutes'),
  revoked_at timestamptz,
  revoked_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_support_sessions_admin 
  ON public.admin_support_sessions (admin_user_id, is_active);

CREATE INDEX IF NOT EXISTS idx_support_sessions_target 
  ON public.admin_support_sessions (target_user_id);

CREATE INDEX IF NOT EXISTS idx_support_sessions_expiry 
  ON public.admin_support_sessions (expires_at) 
  WHERE is_active = true;

-- Enable Row Level Security
ALTER TABLE public.admin_support_sessions ENABLE ROW LEVEL SECURITY;

-- Policies:
-- Only platform admins can view support sessions
DROP POLICY IF EXISTS "Platform admins view support sessions" ON public.admin_support_sessions;
CREATE POLICY "Platform admins view support sessions"
  ON public.admin_support_sessions FOR SELECT
  USING (public.is_platform_admin(auth.uid()));

-- 2. Helper: Validate Active Support Session
-- Checks if the session exists, belongs to caller, is_active, and has not expired.
-- Returns target_user_id. Raises exception otherwise.
CREATE OR REPLACE FUNCTION public.validate_support_session(p_session_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_id uuid := auth.uid();
  v_target_user_id uuid;
  v_is_active boolean;
  v_expires_at timestamptz;
BEGIN
  IF v_admin_id IS NULL THEN
    RAISE EXCEPTION 'Access Denied: Unauthenticated support request';
  END IF;

  SELECT target_user_id, is_active, expires_at
  INTO v_target_user_id, v_is_active, v_expires_at
  FROM public.admin_support_sessions
  WHERE id = p_session_id AND admin_user_id = v_admin_id;

  IF v_target_user_id IS NULL THEN
    PERFORM public.log_admin_action(
      v_admin_id,
      NULL,
      'SUPPORT_SESSION_DENIED',
      'denied',
      'SESSION_NOT_FOUND_OR_FORBIDDEN',
      jsonb_build_object('session_id', p_session_id)
    );
    RAISE EXCEPTION 'Access Denied: Support session not found or does not belong to caller';
  END IF;

  IF NOT v_is_active THEN
    PERFORM public.log_admin_action(
      v_admin_id,
      v_target_user_id,
      'SUPPORT_SESSION_DENIED',
      'denied',
      'SESSION_REVOKED',
      jsonb_build_object('session_id', p_session_id)
    );
    RAISE EXCEPTION 'Access Denied: Support session has been terminated or revoked';
  END IF;

  IF v_expires_at <= now() THEN
    -- Mark session expired in database
    UPDATE public.admin_support_sessions
    SET is_active = false, updated_at = now()
    WHERE id = p_session_id;

    PERFORM public.log_admin_action(
      v_admin_id,
      v_target_user_id,
      'SUPPORT_SESSION_EXPIRED',
      'denied',
      'SESSION_TIMED_OUT',
      jsonb_build_object('session_id', p_session_id, 'expired_at', v_expires_at)
    );
    RAISE EXCEPTION 'Access Denied: Support session has expired (15-minute maximum TTL reached)';
  END IF;

  RETURN v_target_user_id;
END;
$$;

-- 3. Stored Procedure: Start Support Session
CREATE OR REPLACE FUNCTION public.admin_start_support_session(
  p_target_user_id uuid,
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_id uuid := auth.uid();
  v_admin_role text;
  v_target_name text;
  v_target_email text;
  v_session_id uuid;
  v_expires_at timestamptz;
BEGIN
  -- Verify caller is a platform administrator with support or super_admin role
  v_admin_role := public.get_platform_admin_role(v_admin_id);
  IF v_admin_role NOT IN ('super_admin', 'support_admin') THEN
    RAISE EXCEPTION 'Access Denied: Only super_admin or support_admin can initiate support sessions';
  END IF;

  -- Validate reason (minimum 8 characters required for audit completeness)
  IF p_reason IS NULL OR length(trim(p_reason)) < 8 THEN
    RAISE EXCEPTION 'Administrative Invariant: A documented support reason (min 8 chars or ticket reference) is required';
  END IF;

  -- Prohibit self-impersonation
  IF p_target_user_id = v_admin_id THEN
    RAISE EXCEPTION 'Administrative Invariant: Administrators cannot start support impersonation on their own account';
  END IF;

  -- Check target user exists
  SELECT 
    COALESCE(p.display_name, split_part(u.email, '@', 1)),
    u.email
  INTO v_target_name, v_target_email
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = p_target_user_id;

  IF v_target_email IS NULL THEN
    RAISE EXCEPTION 'Target user not found';
  END IF;

  -- Support admin cannot impersonate a super_admin
  IF v_admin_role = 'support_admin' AND public.get_platform_admin_role(p_target_user_id) = 'super_admin' THEN
    RAISE EXCEPTION 'Access Denied: Support admins cannot start support sessions for Super Administrators';
  END IF;

  -- Auto-revoke any existing active support sessions for this administrator
  UPDATE public.admin_support_sessions
  SET is_active = false,
      revoked_at = now(),
      revoked_by = v_admin_id,
      updated_at = now()
  WHERE admin_user_id = v_admin_id AND is_active = true;

  -- Set session expiry to 15 minutes from now
  v_expires_at := now() + INTERVAL '15 minutes';

  -- Create new support session
  INSERT INTO public.admin_support_sessions (
    admin_user_id,
    target_user_id,
    reason,
    is_active,
    expires_at
  ) VALUES (
    v_admin_id,
    p_target_user_id,
    trim(p_reason),
    true,
    v_expires_at
  ) RETURNING id INTO v_session_id;

  -- Append audit log
  PERFORM public.log_admin_action(
    v_admin_id,
    p_target_user_id,
    'SUPPORT_SESSION_START',
    'success',
    'SUPPORT_INVESTIGATION',
    jsonb_build_object(
      'session_id', v_session_id,
      'reason', trim(p_reason),
      'expires_at', v_expires_at,
      'target_email', v_target_email
    )
  );

  RETURN jsonb_build_object(
    'session_id', v_session_id,
    'target_user_id', p_target_user_id,
    'target_name', v_target_name,
    'target_email', v_target_email,
    'expires_at', v_expires_at
  );
END;
$$;

-- 4. Stored Procedure: End / Revoke Support Session
CREATE OR REPLACE FUNCTION public.admin_end_support_session(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_id uuid := auth.uid();
  v_target_user_id uuid;
BEGIN
  SELECT target_user_id INTO v_target_user_id
  FROM public.admin_support_sessions
  WHERE id = p_session_id AND admin_user_id = v_admin_id;

  IF v_target_user_id IS NULL THEN
    RAISE EXCEPTION 'Support session not found or does not belong to caller';
  END IF;

  UPDATE public.admin_support_sessions
  SET is_active = false,
      revoked_at = now(),
      revoked_by = v_admin_id,
      updated_at = now()
  WHERE id = p_session_id;

  PERFORM public.log_admin_action(
    v_admin_id,
    v_target_user_id,
    'SUPPORT_SESSION_ENDED',
    'success',
    'ADMIN_TERMINATED',
    jsonb_build_object('session_id', p_session_id)
  );

  RETURN jsonb_build_object(
    'success', true,
    'session_id', p_session_id,
    'revoked_at', now()
  );
END;
$$;

-- 5. Read-Only Query Procedures (Strict Read-Only Access Bound to Validated Session)

-- 5.1 Read-Only Portfolio Holdings
CREATE OR REPLACE FUNCTION public.support_get_user_portfolio(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target_user_id uuid;
  v_holdings jsonb;
BEGIN
  v_target_user_id := public.validate_support_session(p_session_id);

  SELECT jsonb_agg(row_to_json(t)) INTO v_holdings
  FROM (
    SELECT 
      h.id,
      h.asset_id,
      a.name AS asset_name,
      a.symbol,
      ac.name AS asset_class_name,
      ac.id AS asset_class_id,
      h.quantity,
      h.cost_basis_cents,
      h.current_value_cents,
      h.currency,
      h.member_id,
      fm.name AS member_name,
      h.account_id,
      pa.account_name,
      pa.broker_name,
      h.updated_at
    FROM public.holdings h
    JOIN public.assets a ON a.id = h.asset_id
    JOIN public.asset_classes ac ON ac.id = a.asset_class_id
    LEFT JOIN public.family_members fm ON fm.id = h.member_id
    LEFT JOIN public.portfolio_accounts pa ON pa.id = h.account_id
    WHERE h.user_id = v_target_user_id
    ORDER BY h.current_value_cents DESC
  ) t;

  RETURN jsonb_build_object(
    'target_user_id', v_target_user_id,
    'holdings', COALESCE(v_holdings, '[]'::jsonb)
  );
END;
$$;

-- 5.2 Read-Only Liabilities & Loans
CREATE OR REPLACE FUNCTION public.support_get_user_liabilities(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target_user_id uuid;
  v_liabilities jsonb;
BEGIN
  v_target_user_id := public.validate_support_session(p_session_id);

  SELECT jsonb_agg(row_to_json(t)) INTO v_liabilities
  FROM (
    SELECT 
      l.id,
      l.name,
      l.liability_type,
      l.original_principal_cents,
      l.interest_rate,
      l.start_date,
      l.tenure_months,
      l.monthly_payment_cents,
      l.outstanding_balance_cents,
      l.member_id,
      fm.name AS primary_borrower_name,
      l.co_borrower_ids,
      l.status,
      l.created_at
    FROM public.liabilities l
    LEFT JOIN public.family_members fm ON fm.id = l.member_id
    WHERE l.user_id = v_target_user_id
    ORDER BY l.created_at DESC
  ) t;

  RETURN jsonb_build_object(
    'target_user_id', v_target_user_id,
    'liabilities', COALESCE(v_liabilities, '[]'::jsonb)
  );
END;
$$;

-- 5.3 Read-Only Financial Goals
CREATE OR REPLACE FUNCTION public.support_get_user_goals(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target_user_id uuid;
  v_goals jsonb;
BEGIN
  v_target_user_id := public.validate_support_session(p_session_id);

  SELECT jsonb_agg(row_to_json(t)) INTO v_goals
  FROM (
    SELECT 
      g.id,
      g.name,
      g.target_amount_cents,
      g.target_date,
      g.current_amount_cents,
      g.category,
      g.priority,
      g.member_id,
      fm.name AS beneficiary_name,
      g.notes,
      g.created_at
    FROM public.goals g
    LEFT JOIN public.family_members fm ON fm.id = g.member_id
    WHERE g.user_id = v_target_user_id
    ORDER BY g.created_at DESC
  ) t;

  RETURN jsonb_build_object(
    'target_user_id', v_target_user_id,
    'goals', COALESCE(v_goals, '[]'::jsonb)
  );
END;
$$;

-- 5.4 Read-Only Transactions Ledger
CREATE OR REPLACE FUNCTION public.support_get_user_transactions(
  p_session_id uuid,
  p_limit int DEFAULT 30
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target_user_id uuid;
  v_transactions jsonb;
BEGIN
  v_target_user_id := public.validate_support_session(p_session_id);

  SELECT jsonb_agg(row_to_json(t)) INTO v_transactions
  FROM (
    SELECT 
      tr.id,
      tr.transaction_type,
      tr.transaction_date,
      tr.quantity,
      tr.unit_price_cents,
      tr.total_amount_cents,
      tr.currency,
      a.name AS asset_name,
      a.symbol,
      fm.name AS member_name,
      pa.account_name,
      tr.notes,
      tr.created_at
    FROM public.transactions tr
    JOIN public.assets a ON a.id = tr.asset_id
    LEFT JOIN public.family_members fm ON fm.id = tr.member_id
    LEFT JOIN public.portfolio_accounts pa ON pa.id = tr.account_id
    WHERE tr.user_id = v_target_user_id
    ORDER BY tr.transaction_date DESC
    LIMIT p_limit
  ) t;

  RETURN jsonb_build_object(
    'target_user_id', v_target_user_id,
    'transactions', COALESCE(v_transactions, '[]'::jsonb)
  );
END;
$$;

-- 5.5 Read-Only Summary Aggregates (Integer Paise Math)
CREATE OR REPLACE FUNCTION public.support_get_user_summary(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target_user_id uuid;
  v_profile jsonb;
  v_total_assets_cents bigint := 0;
  v_total_debt_cents bigint := 0;
  v_net_worth_cents bigint := 0;
  v_holdings_count int := 0;
  v_liabilities_count int := 0;
  v_goals_count int := 0;
BEGIN
  v_target_user_id := public.validate_support_session(p_session_id);

  -- Profile metadata
  SELECT jsonb_build_object(
    'id', u.id,
    'email', u.email,
    'display_name', COALESCE(p.display_name, split_part(u.email, '@', 1)),
    'default_currency', COALESCE(p.default_currency, 'INR'),
    'created_at', u.created_at
  ) INTO v_profile
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = v_target_user_id;

  -- Assets aggregate
  SELECT 
    COALESCE(SUM(current_value_cents), 0),
    COUNT(*)
  INTO v_total_assets_cents, v_holdings_count
  FROM public.holdings
  WHERE user_id = v_target_user_id;

  -- Debt aggregate
  SELECT 
    COALESCE(SUM(outstanding_balance_cents), 0),
    COUNT(*)
  INTO v_total_debt_cents, v_liabilities_count
  FROM public.liabilities
  WHERE user_id = v_target_user_id AND status = 'active';

  -- Net worth
  v_net_worth_cents := v_total_assets_cents - v_total_debt_cents;

  -- Goals count
  SELECT COUNT(*) INTO v_goals_count
  FROM public.goals
  WHERE user_id = v_target_user_id;

  RETURN jsonb_build_object(
    'profile', v_profile,
    'total_assets_cents', v_total_assets_cents,
    'total_debt_cents', v_total_debt_cents,
    'net_worth_cents', v_net_worth_cents,
    'holdings_count', v_holdings_count,
    'liabilities_count', v_liabilities_count,
    'goals_count', v_goals_count
  );
END;
$$;

-- >>> 20260101000011_grant_public_table_privileges.sql <<<
-- Migration: 20260101000011_grant_public_table_privileges.sql
-- Description: Grant table, sequence, and routine privileges on public schema to PostgREST roles (anon, authenticated, service_role).
-- Row Level Security (RLS) policies govern row-level data access.

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON ALL ROUTINES IN SCHEMA public TO anon, authenticated, service_role;

ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON SEQUENCES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON ROUTINES TO anon, authenticated, service_role;


-- >>> 20260101000012_import_batches_cams_kfin_provider.sql <<<
-- Migration 20260101000012: allow CAMS/KFin Consolidated Account Summary (and broker CSV) imports
-- in the import_batches audit trail.
ALTER TABLE public.import_batches DROP CONSTRAINT IF EXISTS import_batches_provider_check;
ALTER TABLE public.import_batches
  ADD CONSTRAINT import_batches_provider_check
  CHECK (provider IN ('NSDL', 'CDSL', 'CAMS_KFIN', 'ZERODHA', 'GROWW', 'UNKNOWN'));

-- >>> 20260101000013_profiles_insert_policy_and_inr_default.sql <<<
-- Migration 20260101000013: profile persistence fixes
-- 1. Users could not INSERT/UPSERT their own profile row (only SELECT/UPDATE policies existed),
--    so saving settings through an upsert was rejected by RLS and the DB value never changed.
-- 2. WealthNest is India-first: new profiles default to INR instead of USD.

DROP POLICY IF EXISTS "Users can insert their own profile" ON public.profiles;
CREATE POLICY "Users can insert their own profile"
  ON public.profiles FOR INSERT
  WITH CHECK (auth.uid() = id);

ALTER TABLE public.profiles ALTER COLUMN default_currency SET DEFAULT 'INR';

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger AS $$
BEGIN
  INSERT INTO public.profiles (id, display_name, default_currency)
  VALUES (
    NEW.id,
    COALESCE(NEW.raw_user_meta_data->>'full_name', NEW.raw_user_meta_data->>'name', split_part(NEW.email, '@', 1)),
    'INR'
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;


-- >>> 20260101000014_household_collaboration_rls.sql <<<
-- ==============================================================================
-- WealthNest Phase 14: Multi-User Household Collaboration & RLS Sharing Migration
-- ==============================================================================
-- 1. Helper function: Returns true if user_a and user_b share an active household
-- 2. Helper function: Returns true if user has edit/write access in a household
-- 3. Update RLS policies on financial tables:
--    - holdings
--    - assets
--    - transactions
--    - liabilities
--    - liability_balances
--    - asset_valuations
--    - goals
--    - goal_holding_allocations
--    - family_members
--    - portfolio_accounts
-- ==============================================================================

-- 1. Function to check if check_user_id and target_user_id belong to the same household
CREATE OR REPLACE FUNCTION public.is_same_household(check_user_id uuid, target_user_id uuid)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT (
    check_user_id = target_user_id
    OR EXISTS (
      SELECT 1
      FROM public.household_members m1
      JOIN public.household_members m2 ON m1.household_id = m2.household_id
      WHERE m1.user_id = check_user_id
        AND m2.user_id = target_user_id
    )
  );
$$;

-- 2. Function to check if a user has edit permissions for records owned by target_user_id
CREATE OR REPLACE FUNCTION public.can_edit_household_record(check_user_id uuid, target_user_id uuid)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT (
    check_user_id = target_user_id
    OR EXISTS (
      SELECT 1
      FROM public.household_members m1
      JOIN public.household_members m2 ON m1.household_id = m2.household_id
      WHERE m1.user_id = check_user_id
        AND m2.user_id = target_user_id
        AND m1.household_role IN ('primary_owner', 'member')
    )
  );
$$;

-- ==============================================================================
-- RLS POLICIES UPDATE
-- ==============================================================================

-- 3. Assets Table
DROP POLICY IF EXISTS "Users can view their own assets" ON public.assets;
CREATE POLICY "Users and household members can view assets"
  ON public.assets FOR SELECT
  USING (public.is_same_household(auth.uid(), user_id));

DROP POLICY IF EXISTS "Users can update their own assets" ON public.assets;
CREATE POLICY "Users and household editors can update assets"
  ON public.assets FOR UPDATE
  USING (public.can_edit_household_record(auth.uid(), user_id));

DROP POLICY IF EXISTS "Users can delete their own assets" ON public.assets;
CREATE POLICY "Users and household editors can delete assets"
  ON public.assets FOR DELETE
  USING (public.can_edit_household_record(auth.uid(), user_id));

-- 4. Holdings Table
DROP POLICY IF EXISTS "Users can view their own holdings" ON public.holdings;
CREATE POLICY "Users and household members can view holdings"
  ON public.holdings FOR SELECT
  USING (public.is_same_household(auth.uid(), user_id));

DROP POLICY IF EXISTS "Users can manage their own holdings" ON public.holdings;
CREATE POLICY "Users and household editors can manage holdings"
  ON public.holdings FOR ALL
  USING (public.can_edit_household_record(auth.uid(), user_id))
  WITH CHECK (public.can_edit_household_record(auth.uid(), user_id));

-- 5. Transactions Table
DROP POLICY IF EXISTS "Users can view their own transactions" ON public.transactions;
CREATE POLICY "Users and household members can view transactions"
  ON public.transactions FOR SELECT
  USING (public.is_same_household(auth.uid(), user_id));

DROP POLICY IF EXISTS "Users can insert their own transactions" ON public.transactions;
CREATE POLICY "Users and household editors can insert transactions"
  ON public.transactions FOR INSERT
  WITH CHECK (public.can_edit_household_record(auth.uid(), user_id));

-- 6. Liabilities Table
DROP POLICY IF EXISTS "Users can manage their own liabilities" ON public.liabilities;
CREATE POLICY "Users and household editors can manage liabilities"
  ON public.liabilities FOR ALL
  USING (public.is_same_household(auth.uid(), user_id))
  WITH CHECK (public.can_edit_household_record(auth.uid(), user_id));

-- 7. Liability Balances Table
DROP POLICY IF EXISTS "Users can manage their own liability balances" ON public.liability_balances;
CREATE POLICY "Users and household editors can manage liability balances"
  ON public.liability_balances FOR ALL
  USING (public.is_same_household(auth.uid(), user_id))
  WITH CHECK (public.can_edit_household_record(auth.uid(), user_id));

-- 8. Asset Valuations Table
DROP POLICY IF EXISTS "Users can manage their own asset valuations" ON public.asset_valuations;
CREATE POLICY "Users and household editors can manage asset valuations"
  ON public.asset_valuations FOR ALL
  USING (public.is_same_household(auth.uid(), user_id))
  WITH CHECK (public.can_edit_household_record(auth.uid(), user_id));

-- 9. Goals Table
DROP POLICY IF EXISTS "Users can manage their own goals" ON public.goals;
CREATE POLICY "Users and household editors can manage goals"
  ON public.goals FOR ALL
  USING (public.is_same_household(auth.uid(), user_id))
  WITH CHECK (public.can_edit_household_record(auth.uid(), user_id));

-- 10. Goal Holding Allocations Table
DROP POLICY IF EXISTS "Users can manage their own goal holding allocations" ON public.goal_holding_allocations;
CREATE POLICY "Users and household editors can manage goal allocations"
  ON public.goal_holding_allocations FOR ALL
  USING (public.is_same_household(auth.uid(), user_id))
  WITH CHECK (public.can_edit_household_record(auth.uid(), user_id));

-- 11. Family Members Table
DROP POLICY IF EXISTS "Users can manage their own family members" ON public.family_members;
CREATE POLICY "Users and household editors can manage family members"
  ON public.family_members FOR ALL
  USING (public.is_same_household(auth.uid(), user_id))
  WITH CHECK (public.can_edit_household_record(auth.uid(), user_id));

-- 12. Portfolio Accounts Table
DROP POLICY IF EXISTS "Users can manage their own portfolio accounts" ON public.portfolio_accounts;
CREATE POLICY "Users and household editors can manage portfolio accounts"
  ON public.portfolio_accounts FOR ALL
  USING (public.is_same_household(auth.uid(), user_id))
  WITH CHECK (public.can_edit_household_record(auth.uid(), user_id));


-- >>> 20260101000015_inter_account_transfers.sql <<<
-- ==============================================================================
-- WealthNest Phase 15: Inter-Account Transfers & Double-Entry Cashflow
-- ==============================================================================
-- 1. Update CHECK constraint on transactions.type to include 'transfer'
-- 2. Add destination_account_id to transactions table for inter-account money movements
-- 3. Update RLS policies and indices
-- ==============================================================================

-- 1. Drop old constraint and add updated CHECK constraint including 'transfer'
ALTER TABLE public.transactions DROP CONSTRAINT IF EXISTS transactions_type_check;

ALTER TABLE public.transactions 
  ADD CONSTRAINT transactions_type_check 
  CHECK (type IN ('buy', 'sell', 'deposit', 'withdrawal', 'dividend', 'fee', 'transfer'));

-- 2. Add destination_account_id column to track destination demat/bank account
ALTER TABLE public.transactions
  ADD COLUMN IF NOT EXISTS destination_account_id uuid REFERENCES public.portfolio_accounts(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_transactions_dest_account 
  ON public.transactions (destination_account_id);


-- >>> 20260101000016_family_document_vault.sql <<<
-- ==============================================================================
-- WealthNest VAULT-DOC-01: Family Document Vault & Storage RLS Policies
-- ==============================================================================
-- 1. public.family_documents metadata table
-- 2. Household-aware RLS policies using is_same_household & can_edit_household_record
-- 3. Private Supabase Storage bucket 'family-vault' (20MB max, strict MIME types)
-- 4. Storage object RLS policies scoped to <owner_user_id>/<document_id>/<file_name>
-- ==============================================================================

-- 1. Family Documents Metadata Table
CREATE TABLE IF NOT EXISTS public.family_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  member_id uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  title text NOT NULL,
  category text NOT NULL CHECK (
    category IN (
      'identity_pan',
      'property_deed',
      'cas_statement',
      'insurance_policy',
      'huf_deed',
      'tax_itr',
      'loan_agreement',
      'other'
    )
  ),
  file_name text NOT NULL,
  file_size_bytes bigint NOT NULL CHECK (file_size_bytes > 0 AND file_size_bytes <= 20971520),
  mime_type text NOT NULL,
  storage_path text NOT NULL,
  document_date date,
  expiry_date date,
  notes text,
  is_encrypted boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_family_documents_user_cat
  ON public.family_documents (user_id, category);

CREATE INDEX IF NOT EXISTS idx_family_documents_member
  ON public.family_documents (user_id, member_id);

-- 2. Enable RLS & Grant Table Privileges
ALTER TABLE public.family_documents ENABLE ROW LEVEL SECURITY;

GRANT ALL ON TABLE public.family_documents TO authenticated;
GRANT ALL ON TABLE public.family_documents TO service_role;

DROP POLICY IF EXISTS "Users and household members can view family documents" ON public.family_documents;
CREATE POLICY "Users and household members can view family documents"
  ON public.family_documents FOR SELECT
  USING (public.is_same_household(auth.uid(), user_id));

DROP POLICY IF EXISTS "Users and household editors can insert family documents" ON public.family_documents;
CREATE POLICY "Users and household editors can insert family documents"
  ON public.family_documents FOR INSERT
  WITH CHECK (public.can_edit_household_record(auth.uid(), user_id));

DROP POLICY IF EXISTS "Users and household editors can update family documents" ON public.family_documents;
CREATE POLICY "Users and household editors can update family documents"
  ON public.family_documents FOR UPDATE
  USING (public.can_edit_household_record(auth.uid(), user_id));

DROP POLICY IF EXISTS "Users and household editors can delete family documents" ON public.family_documents;
CREATE POLICY "Users and household editors can delete family documents"
  ON public.family_documents FOR DELETE
  USING (public.can_edit_household_record(auth.uid(), user_id));

-- 3. Private Supabase Storage Bucket: 'family-vault'
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'family-vault',
  'family-vault',
  false,
  20971520, -- 20 MB limit
  ARRAY[
    'application/pdf',
    'image/png',
    'image/jpeg',
    'image/webp',
    'text/csv',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'application/vnd.ms-excel'
  ]
)
ON CONFLICT (id) DO NOTHING;

-- 4. Storage Object RLS Policies for 'family-vault'
-- Object path convention: <owner_user_id>/<document_id>/<sanitized_file_name>
DROP POLICY IF EXISTS "Household members can read family-vault objects" ON storage.objects;
CREATE POLICY "Household members can read family-vault objects"
  ON storage.objects FOR SELECT
  USING (
    bucket_id = 'family-vault'
    AND public.is_same_household(auth.uid(), (storage.foldername(name))[1]::uuid)
  );

DROP POLICY IF EXISTS "Household editors can upload family-vault objects" ON storage.objects;
CREATE POLICY "Household editors can upload family-vault objects"
  ON storage.objects FOR INSERT
  WITH CHECK (
    bucket_id = 'family-vault'
    AND public.can_edit_household_record(auth.uid(), (storage.foldername(name))[1]::uuid)
  );

DROP POLICY IF EXISTS "Household editors can update family-vault objects" ON storage.objects;
CREATE POLICY "Household editors can update family-vault objects"
  ON storage.objects FOR UPDATE
  USING (
    bucket_id = 'family-vault'
    AND public.can_edit_household_record(auth.uid(), (storage.foldername(name))[1]::uuid)
  );

DROP POLICY IF EXISTS "Household editors can delete family-vault objects" ON storage.objects;
CREATE POLICY "Household editors can delete family-vault objects"
  ON storage.objects FOR DELETE
  USING (
    bucket_id = 'family-vault'
    AND public.can_edit_household_record(auth.uid(), (storage.foldername(name))[1]::uuid)
  );


-- >>> 20260101000017_security_hardening_rls_and_grants.sql <<<
-- ==============================================================================
-- Migration 20260101000017: Security Hardening (Audit Log RLS, search_path, anon grants)
-- ==============================================================================

-- 1. Remove `OR auth.uid() IS NULL` from admin_audit_logs INSERT policy
DROP POLICY IF EXISTS "Platform admins can insert audit logs" ON public.admin_audit_logs;
CREATE POLICY "Platform admins can insert audit logs"
  ON public.admin_audit_logs FOR INSERT
  WITH CHECK (public.is_platform_admin(auth.uid()));

-- 2. Harden SECURITY DEFINER search_path on handle_new_user()
ALTER FUNCTION public.handle_new_user() SET search_path = public;

-- 3. Drop seed_qa_grant_admin if it was ever applied to a live database
DROP FUNCTION IF EXISTS public.seed_qa_grant_admin(uuid, text);

-- 4. Revoke blanket ALL privileges from anon in schema public, keeping only minimal read access for public taxonomy/health checks
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon;
REVOKE ALL ON ALL ROUTINES IN SCHEMA public FROM anon;

GRANT SELECT ON TABLE public.asset_classes TO anon;

ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON TABLES FROM anon;
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;
ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON ROUTINES FROM anon;


-- >>> 20260101000018_fix_admin_rpc_null_role_checks.sql <<<
-- ==============================================================================
-- Migration 20260101000018: Fix NULL-Logic Role Bypasses in SECURITY DEFINER Admin RPCs
-- ==============================================================================
-- In SQL three-valued logic, `NULL != 'super_admin'` and `NULL NOT IN (...)`
-- evaluate to NULL (treated as FALSE in PL/pgSQL IF statements), allowing a
-- non-admin caller whose get_platform_admin_role() returns NULL to bypass
-- authorization guards in admin_set_user_status, admin_manage_role, and
-- admin_start_support_session.

-- 1. Fix admin_set_user_status
CREATE OR REPLACE FUNCTION public.admin_set_user_status(
  p_target_user_id uuid,
  p_status text,
  p_reason_code text,
  p_reason_details text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_current_status text;
BEGIN
  v_caller_role := public.get_platform_admin_role(v_caller_id);

  IF v_caller_id IS NULL OR v_caller_role IS NULL OR v_caller_role NOT IN ('super_admin', 'support_admin') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient permissions to change user status';
  END IF;

  -- Invariant: Administrator cannot suspend or deactivate themselves
  IF p_target_user_id = v_caller_id AND p_status IN ('suspended', 'deactivated') THEN
    PERFORM public.log_admin_action(
      v_caller_id,
      p_target_user_id,
      'USER_STATUS_CHANGE',
      'denied',
      'SELF_STATUS_CHANGE_PROHIBITED',
      jsonb_build_object('attempted_status', p_status)
    );
    RAISE EXCEPTION 'Administrative Invariant: You cannot suspend or deactivate your own account';
  END IF;

  SELECT status INTO v_current_status
  FROM public.user_access_status
  WHERE user_id = p_target_user_id;

  INSERT INTO public.user_access_status (
    user_id, status, reason_code, reason_details, changed_by, updated_at
  ) VALUES (
    p_target_user_id, p_status, p_reason_code, p_reason_details, v_caller_id, now()
  )
  ON CONFLICT (user_id) DO UPDATE SET
    status = EXCLUDED.status,
    reason_code = EXCLUDED.reason_code,
    reason_details = EXCLUDED.reason_details,
    changed_by = EXCLUDED.changed_by,
    updated_at = now();

  -- Record audit log
  PERFORM public.log_admin_action(
    v_caller_id,
    p_target_user_id,
    'USER_STATUS_CHANGE',
    'success',
    p_reason_code,
    jsonb_build_object(
      'previous_status', COALESCE(v_current_status, 'active'),
      'new_status', p_status,
      'reason_details', p_reason_details
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'user_id', p_target_user_id,
    'new_status', p_status
  );
END;
$$;

-- 2. Fix admin_manage_role
CREATE OR REPLACE FUNCTION public.admin_manage_role(
  p_target_user_id uuid,
  p_role text,
  p_action text -- 'grant' or 'revoke'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_active_super_admins int;
BEGIN
  v_caller_role := public.get_platform_admin_role(v_caller_id);

  IF v_caller_id IS NULL OR v_caller_role IS DISTINCT FROM 'super_admin' THEN
    RAISE EXCEPTION 'Access Denied: Only super_admin can grant or revoke platform roles';
  END IF;

  IF p_action = 'grant' THEN
    INSERT INTO public.platform_admin_roles (
      user_id, role, is_active, granted_by, granted_at
    ) VALUES (
      p_target_user_id, p_role, true, v_caller_id, now()
    );

    PERFORM public.log_admin_action(
      v_caller_id,
      p_target_user_id,
      'ROLE_GRANTED',
      'success',
      'PLATFORM_RBAC_ASSIGNMENT',
      jsonb_build_object('role', p_role)
    );

  ELSIF p_action = 'revoke' THEN
    -- Invariant: Cannot revoke the last active super_admin
    IF p_role = 'super_admin' THEN
      SELECT COUNT(*) INTO v_active_super_admins
      FROM public.platform_admin_roles
      WHERE role = 'super_admin' AND is_active = true;

      IF v_active_super_admins <= 1 THEN
        PERFORM public.log_admin_action(
          v_caller_id,
          p_target_user_id,
          'ROLE_REVOKED',
          'denied',
          'CANNOT_REVOKE_LAST_SUPER_ADMIN',
          jsonb_build_object('target_role', p_role)
        );
        RAISE EXCEPTION 'Administrative Invariant: Cannot revoke the last active super_admin';
      END IF;
    END IF;

    UPDATE public.platform_admin_roles
    SET is_active = false,
        revoked_by = v_caller_id,
        revoked_at = now(),
        updated_at = now()
    WHERE user_id = p_target_user_id AND role = p_role AND is_active = true;

    PERFORM public.log_admin_action(
      v_caller_id,
      p_target_user_id,
      'ROLE_REVOKED',
      'success',
      'PLATFORM_RBAC_REMOVAL',
      jsonb_build_object('role', p_role)
    );
  ELSE
    RAISE EXCEPTION 'Invalid action: specify grant or revoke';
  END IF;

  RETURN jsonb_build_object('success', true, 'action', p_action, 'role', p_role);
END;
$$;

-- 3. Fix admin_start_support_session
CREATE OR REPLACE FUNCTION public.admin_start_support_session(
  p_target_user_id uuid,
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_id uuid := auth.uid();
  v_admin_role text;
  v_target_name text;
  v_target_email text;
  v_session_id uuid;
  v_expires_at timestamptz;
BEGIN
  -- Verify caller is a platform administrator with support or super_admin role
  v_admin_role := public.get_platform_admin_role(v_admin_id);
  IF v_admin_id IS NULL OR v_admin_role IS NULL OR v_admin_role NOT IN ('super_admin', 'support_admin') THEN
    RAISE EXCEPTION 'Access Denied: Only super_admin or support_admin can initiate support sessions';
  END IF;

  -- Validate reason (minimum 8 characters required for audit completeness)
  IF p_reason IS NULL OR length(trim(p_reason)) < 8 THEN
    RAISE EXCEPTION 'Administrative Invariant: A documented support reason (min 8 chars or ticket reference) is required';
  END IF;

  -- Prohibit self-impersonation
  IF p_target_user_id = v_admin_id THEN
    RAISE EXCEPTION 'Administrative Invariant: Administrators cannot start support impersonation on their own account';
  END IF;

  -- Check target user exists
  SELECT
    COALESCE(p.display_name, split_part(u.email, '@', 1)),
    u.email
  INTO v_target_name, v_target_email
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = p_target_user_id;

  IF v_target_email IS NULL THEN
    RAISE EXCEPTION 'Target user not found';
  END IF;

  -- Support admin cannot impersonate a super_admin
  IF v_admin_role = 'support_admin' AND public.get_platform_admin_role(p_target_user_id) = 'super_admin' THEN
    RAISE EXCEPTION 'Access Denied: Support admins cannot start support sessions for Super Administrators';
  END IF;

  -- Auto-revoke any existing active support sessions for this administrator
  UPDATE public.admin_support_sessions
  SET is_active = false,
      revoked_at = now(),
      revoked_by = v_admin_id,
      updated_at = now()
  WHERE admin_user_id = v_admin_id AND is_active = true;

  -- Set session expiry to 15 minutes from now
  v_expires_at := now() + INTERVAL '15 minutes';

  -- Create new support session
  INSERT INTO public.admin_support_sessions (
    admin_user_id,
    target_user_id,
    reason,
    is_active,
    expires_at
  ) VALUES (
    v_admin_id,
    p_target_user_id,
    trim(p_reason),
    true,
    v_expires_at
  ) RETURNING id INTO v_session_id;

  -- Append audit log
  PERFORM public.log_admin_action(
    v_admin_id,
    p_target_user_id,
    'SUPPORT_SESSION_START',
    'success',
    'SUPPORT_INVESTIGATION',
    jsonb_build_object(
      'session_id', v_session_id,
      'reason', trim(p_reason),
      'expires_at', v_expires_at,
      'target_email', v_target_email
    )
  );

  RETURN jsonb_build_object(
    'session_id', v_session_id,
    'target_user_id', p_target_user_id,
    'target_name', v_target_name,
    'target_email', v_target_email,
    'expires_at', v_expires_at
  );
END;
$$;


-- >>> 20260101000019_household_membership_write_rls.sql <<<
-- ============================================================================
-- Migration 000019: Household & Household Membership Write RLS + Helper Functions
-- Resolves HH-03: Enforces least-privilege INSERT, UPDATE, and DELETE policies
-- on public.households and public.household_members and replaces the recursive
-- inline SELECT policy on public.household_members with SECURITY DEFINER helpers.
-- ============================================================================

-- 1. Non-recursive SECURITY DEFINER helper functions
CREATE OR REPLACE FUNCTION public.is_household_member(
  check_household_id uuid,
  check_user_id uuid
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.household_members hm
    WHERE hm.household_id = check_household_id
      AND hm.user_id = check_user_id
  );
$$;

CREATE OR REPLACE FUNCTION public.is_household_primary_owner(
  check_household_id uuid,
  check_user_id uuid
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.household_members hm
    WHERE hm.household_id = check_household_id
      AND hm.user_id = check_user_id
      AND hm.household_role = 'primary_owner'
  );
$$;

CREATE OR REPLACE FUNCTION public.can_bootstrap_household_owner(
  check_household_id uuid,
  check_user_id uuid
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.households h
    WHERE h.id = check_household_id
      AND h.created_by = check_user_id
  )
  AND NOT EXISTS (
    SELECT 1
    FROM public.household_members hm
    WHERE hm.household_id = check_household_id
  );
$$;

CREATE OR REPLACE FUNCTION public.household_creator_unchanged(
  check_household_id uuid,
  new_created_by uuid
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.households h
    WHERE h.id = check_household_id
      AND h.created_by IS NOT DISTINCT FROM new_created_by
  );
$$;

REVOKE ALL ON FUNCTION public.is_household_member(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_household_primary_owner(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_bootstrap_household_owner(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.household_creator_unchanged(uuid, uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.is_household_member(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_household_primary_owner(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_bootstrap_household_owner(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.household_creator_unchanged(uuid, uuid) TO authenticated;

-- 2. Replace & harden policies on public.households
ALTER TABLE public.households ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Household members view household" ON public.households;
CREATE POLICY "Household members view household"
  ON public.households FOR SELECT
  TO authenticated
  USING (
    public.is_household_member(id, auth.uid())
    OR created_by = auth.uid()
  );

DROP POLICY IF EXISTS "Authenticated users can create households" ON public.households;
CREATE POLICY "Authenticated users can create households"
  ON public.households FOR INSERT
  TO authenticated
  WITH CHECK (
    created_by = auth.uid()
  );

DROP POLICY IF EXISTS "Primary owners can update households" ON public.households;
CREATE POLICY "Primary owners can update households"
  ON public.households FOR UPDATE
  TO authenticated
  USING (
    public.is_household_primary_owner(id, auth.uid())
  )
  WITH CHECK (
    public.is_household_primary_owner(id, auth.uid())
    AND public.household_creator_unchanged(id, created_by)
  );

DROP POLICY IF EXISTS "Primary owners can delete households" ON public.households;
CREATE POLICY "Primary owners can delete households"
  ON public.households FOR DELETE
  TO authenticated
  USING (
    public.is_household_primary_owner(id, auth.uid())
  );

-- 3. Replace & harden policies on public.household_members
ALTER TABLE public.household_members ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Household members view members" ON public.household_members;
CREATE POLICY "Household members view members"
  ON public.household_members FOR SELECT
  TO authenticated
  USING (
    public.is_household_member(household_id, auth.uid())
    OR user_id = auth.uid()
  );

DROP POLICY IF EXISTS "Primary owners or creator bootstrap can add household members" ON public.household_members;
CREATE POLICY "Primary owners or creator bootstrap can add household members"
  ON public.household_members FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_household_primary_owner(household_id, auth.uid())
    OR (
      user_id = auth.uid()
      AND household_role = 'primary_owner'
      AND public.can_bootstrap_household_owner(household_id, auth.uid())
    )
  );

DROP POLICY IF EXISTS "Primary owners can update household members" ON public.household_members;
CREATE POLICY "Primary owners can update household members"
  ON public.household_members FOR UPDATE
  TO authenticated
  USING (
    public.is_household_primary_owner(household_id, auth.uid())
  )
  WITH CHECK (
    public.is_household_primary_owner(household_id, auth.uid())
  );

DROP POLICY IF EXISTS "Primary owners can remove members or members can leave" ON public.household_members;
CREATE POLICY "Primary owners can remove members or members can leave"
  ON public.household_members FOR DELETE
  TO authenticated
  USING (
    public.is_household_primary_owner(household_id, auth.uid())
    OR user_id = auth.uid()
  );


-- >>> 20260101000020_household_identity_and_governance.sql <<<
-- ==============================================================================
-- WealthNest Phase 18A Part 2 (Phase 1):
-- Household Identity, Multi-Admin Governance, Family Entities & Onboarding Trigger
-- ==============================================================================
-- Implements Approved Product Decisions #1–#7 and #14:
--   1. Auto-create a personal household + primary_owner + self family_member on signup
--   2. Exactly one active primary_owner per household (partial unique index + guard)
--   3. Support multiple active household admins alongside primary_owner
--   4. Only primary_owner can appoint/remove admins and transfer primary ownership
--   5. Family members exist cleanly without login accounts (linked_user_id NULL)
--   6. Support explicit delegation (family_member_access) & household audit logs
--   7. Multi-household access per auth.users identity without duplicate people
--
-- Beta Data Disposition (Option A Approved 2026-11-15):
--   Cleanly resets pre-household disposable single-user financial rows & legacy
--   family_members rows while keeping auth.users, profiles, households, and
--   immutable platform audit logs intact.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. Option A Disposable Financial Reset (Foreign-Key Safe Order)
-- ------------------------------------------------------------------------------
DELETE FROM public.goal_holding_allocations;
DELETE FROM public.goals;
DELETE FROM public.loan_payments;
DELETE FROM public.liability_balances;
DELETE FROM public.asset_liability_links;
DELETE FROM public.liabilities;
DELETE FROM public.asset_valuations;
DELETE FROM public.transactions;
DELETE FROM public.holdings;
DELETE FROM public.import_batches;
DELETE FROM public.family_documents;
DELETE FROM public.assets;
DELETE FROM public.portfolio_accounts;
DELETE FROM public.family_members;

-- ------------------------------------------------------------------------------
-- 2. Harden & Extend public.household_members Governance Schema
-- ------------------------------------------------------------------------------
ALTER TABLE public.household_members
  DROP CONSTRAINT IF EXISTS household_members_household_role_check;

ALTER TABLE public.household_members
  ADD CONSTRAINT household_members_household_role_check
  CHECK (household_role IN ('primary_owner', 'admin', 'member', 'viewer'));

ALTER TABLE public.household_members
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'active';

ALTER TABLE public.household_members
  DROP CONSTRAINT IF EXISTS household_members_status_check;

ALTER TABLE public.household_members
  ADD CONSTRAINT household_members_status_check
  CHECK (status IN ('active', 'suspended', 'revoked'));

ALTER TABLE public.household_members
  ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now());

-- Guarantee at most ONE active primary_owner per household
CREATE UNIQUE INDEX IF NOT EXISTS uniq_household_single_active_primary_owner
  ON public.household_members (household_id)
  WHERE household_role = 'primary_owner' AND status = 'active';

CREATE INDEX IF NOT EXISTS idx_household_members_user_status
  ON public.household_members (user_id, status);

-- Drop legacy 000019 policies on households and household_members before updating helpers
DO $$
DECLARE
  pol record;
BEGIN
  FOR pol IN
    SELECT policyname, tablename
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN ('households', 'household_members')
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', pol.policyname, pol.tablename);
  END LOOP;
END;
$$;

DROP FUNCTION IF EXISTS public.is_household_member(uuid, uuid);
DROP FUNCTION IF EXISTS public.is_household_primary_owner(uuid, uuid);
DROP FUNCTION IF EXISTS public.can_bootstrap_household_owner(uuid, uuid);
DROP FUNCTION IF EXISTS public.household_creator_unchanged(uuid, uuid);

-- Canonical active-status-aware governance helpers (non-recursive SECURITY DEFINER)
CREATE OR REPLACE FUNCTION public.is_household_member(
  p_household_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_household_id IS NULL OR p_user_id IS NULL THEN false
    ELSE EXISTS (
      SELECT 1
      FROM public.household_members hm
      WHERE hm.household_id = p_household_id
        AND hm.user_id = p_user_id
        AND hm.status = 'active'
    )
  END;
$$;

CREATE OR REPLACE FUNCTION public.get_household_role(
  p_household_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS text
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT hm.household_role
  FROM public.household_members hm
  WHERE hm.household_id = p_household_id
    AND hm.user_id = p_user_id
    AND hm.status = 'active'
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.is_household_primary_owner(
  p_household_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE(public.get_household_role(p_household_id, p_user_id) = 'primary_owner', false);
$$;

CREATE OR REPLACE FUNCTION public.is_household_admin_or_owner(
  p_household_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE(public.get_household_role(p_household_id, p_user_id) IN ('primary_owner', 'admin'), false);
$$;

CREATE OR REPLACE FUNCTION public.can_edit_household_content(
  p_household_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE(public.get_household_role(p_household_id, p_user_id) IN ('primary_owner', 'admin', 'member'), false);
$$;

CREATE OR REPLACE FUNCTION public.can_bootstrap_household_owner(
  p_household_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT (
    p_household_id IS NOT NULL
    AND p_user_id IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.households h
      WHERE h.id = p_household_id
        AND h.created_by = p_user_id
    )
    AND NOT EXISTS (
      SELECT 1
      FROM public.household_members hm
      WHERE hm.household_id = p_household_id
    )
  );
$$;

CREATE OR REPLACE FUNCTION public.household_creator_unchanged(
  p_household_id uuid,
  p_created_by uuid
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.households h
    WHERE h.id = p_household_id
      AND h.created_by IS NOT DISTINCT FROM p_created_by
  );
$$;

-- Guard primary owner invariant against direct PostgREST demotion/suspension/deletion
CREATE OR REPLACE FUNCTION public.guard_household_primary_owner_invariant()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Bypass for controlled SECURITY DEFINER ownership transfer or direct admin/cascade maintenance
  IF current_setting('wealthnest.allow_owner_transition', true) = 'true' OR auth.uid() IS NULL THEN
    IF TG_OP = 'UPDATE' THEN
      NEW.updated_at := timezone('utc'::text, now());
      RETURN NEW;
    END IF;
    RETURN OLD;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.household_id IS DISTINCT FROM OLD.household_id OR NEW.user_id IS DISTINCT FROM OLD.user_id THEN
      RAISE EXCEPTION 'Household membership identity fields cannot be reassigned directly';
    END IF;

    IF OLD.household_role = 'primary_owner' AND OLD.status = 'active'
       AND (NEW.household_role IS DISTINCT FROM 'primary_owner' OR NEW.status IS DISTINCT FROM 'active') THEN
      RAISE EXCEPTION 'Active primary_owner cannot be demoted or suspended directly; use transfer_household_primary_owner()';
    END IF;

    IF NEW.household_role = 'primary_owner' AND OLD.household_role IS DISTINCT FROM 'primary_owner' THEN
      RAISE EXCEPTION 'Direct promotion to primary_owner is prohibited; use transfer_household_primary_owner()';
    END IF;

    NEW.updated_at := timezone('utc'::text, now());
    RETURN NEW;
  END IF;

  IF TG_OP = 'DELETE' THEN
    IF OLD.household_role = 'primary_owner' AND OLD.status = 'active' THEN
      -- Permit household teardown or auth account deletion CASCADE, while blocking direct removal
      IF EXISTS (SELECT 1 FROM public.households h WHERE h.id = OLD.household_id)
         AND EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.user_id) THEN
        RAISE EXCEPTION 'Active primary_owner cannot leave or be removed without transferring household ownership first';
      END IF;
    END IF;
    RETURN OLD;
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_household_primary_owner ON public.household_members;
CREATE TRIGGER trg_guard_household_primary_owner
  BEFORE UPDATE OR DELETE ON public.household_members
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_household_primary_owner_invariant();

-- ------------------------------------------------------------------------------
-- 3. Evolve public.family_members (Household-Scoped Entities, Optional Auth Link)
-- ------------------------------------------------------------------------------
-- Decouple auth user deletion from deleting family financial identities.
-- Legacy user_id is made nullable now and dropped completely in Phase 4 after
-- legacy RLS policies depending on it are replaced.
ALTER TABLE public.family_members
  DROP CONSTRAINT IF EXISTS family_members_user_id_fkey;

ALTER TABLE public.family_members
  ALTER COLUMN user_id DROP NOT NULL;

ALTER TABLE public.family_members
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS linked_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS entity_type text NOT NULL DEFAULT 'individual',
  ADD COLUMN IF NOT EXISTS email text,
  ADD COLUMN IF NOT EXISTS created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.family_members
  DROP CONSTRAINT IF EXISTS family_members_entity_type_check;

ALTER TABLE public.family_members
  ADD CONSTRAINT family_members_entity_type_check
  CHECK (entity_type IN ('individual', 'huf', 'minor'));

CREATE UNIQUE INDEX IF NOT EXISTS uniq_family_member_household_linked_user
  ON public.family_members (household_id, linked_user_id)
  WHERE linked_user_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_family_members_household
  ON public.family_members (household_id);

CREATE INDEX IF NOT EXISTS idx_family_members_linked_user
  ON public.family_members (linked_user_id)
  WHERE linked_user_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.validate_family_member_integrity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.relationship = 'huf' AND NEW.entity_type = 'individual' THEN
    NEW.entity_type := 'huf';
  ELSIF NEW.relationship = 'child' AND NEW.entity_type = 'individual' AND NEW.linked_user_id IS NULL THEN
    -- Allow either explicit minor or adult child; preserve explicit minor if chosen
    NULL;
  END IF;

  IF NEW.entity_type IN ('huf', 'minor') AND NEW.linked_user_id IS NOT NULL THEN
    RAISE EXCEPTION 'HUF and minor entities cannot carry a direct linked_user_id';
  END IF;

  IF NEW.linked_user_id IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.linked_user_id IS DISTINCT FROM OLD.linked_user_id) THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.household_members hm
      WHERE hm.household_id = NEW.household_id
        AND hm.user_id = NEW.linked_user_id
        AND hm.status = 'active'
    ) THEN
      RAISE EXCEPTION 'linked_user_id must belong to an active household_members record in the same household';
    END IF;
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.created_by := COALESCE(auth.uid(), NEW.created_by);
    NEW.updated_by := COALESCE(auth.uid(), NEW.updated_by);
  ELSE
    IF NEW.household_id IS DISTINCT FROM OLD.household_id THEN
      RAISE EXCEPTION 'family_members.household_id cannot be moved across households';
    END IF;
    NEW.updated_by := COALESCE(auth.uid(), NEW.updated_by);
    NEW.updated_at := timezone('utc'::text, now());
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_family_member_integrity ON public.family_members;
CREATE TRIGGER trg_validate_family_member_integrity
  BEFORE INSERT OR UPDATE ON public.family_members
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_family_member_integrity();

-- ------------------------------------------------------------------------------
-- 4. Create public.family_member_access (Scoped Per-Member Delegation)
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.family_member_access (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  family_member_id uuid NOT NULL REFERENCES public.family_members(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  permission text NOT NULL CHECK (permission IN ('view', 'manage')),
  granted_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  expires_at timestamptz,
  UNIQUE (family_member_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_family_member_access_household_user
  ON public.family_member_access (household_id, user_id);

CREATE OR REPLACE FUNCTION public.validate_family_member_access_integrity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_fm_household uuid;
BEGIN
  SELECT fm.household_id INTO v_fm_household
  FROM public.family_members fm
  WHERE fm.id = NEW.family_member_id;

  IF v_fm_household IS NULL OR v_fm_household IS DISTINCT FROM NEW.household_id THEN
    RAISE EXCEPTION 'Cross-household invariant violation: family_member_id does not belong to household_id';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.household_members hm
    WHERE hm.household_id = NEW.household_id
      AND hm.user_id = NEW.user_id
      AND hm.status = 'active'
  ) THEN
    RAISE EXCEPTION 'Delegated grantee must be an active member of the same household';
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.granted_by := COALESCE(auth.uid(), NEW.granted_by);
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_family_member_access ON public.family_member_access;
CREATE TRIGGER trg_validate_family_member_access
  BEFORE INSERT OR UPDATE ON public.family_member_access
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_family_member_access_integrity();

-- ------------------------------------------------------------------------------
-- 5. Create Append-Only public.household_audit_logs
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.household_audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  household_id uuid,
  actor_user_id uuid,
  target_user_id uuid,
  target_family_member_id uuid,
  action text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_household_audit_logs_household_created
  ON public.household_audit_logs (household_id, created_at DESC);

CREATE OR REPLACE FUNCTION public.prevent_household_audit_log_modification()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  RAISE EXCEPTION 'household_audit_logs records are strictly append-only and immutable. UPDATE and DELETE are prohibited.';
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_household_audit_log_mod ON public.household_audit_logs;
CREATE TRIGGER trg_prevent_household_audit_log_mod
  BEFORE UPDATE OR DELETE ON public.household_audit_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_household_audit_log_modification();

CREATE OR REPLACE FUNCTION public.log_household_action(
  p_household_id uuid,
  p_actor_user_id uuid,
  p_action text,
  p_target_user_id uuid DEFAULT NULL,
  p_target_family_member_id uuid DEFAULT NULL,
  p_metadata jsonb DEFAULT '{}'::jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id uuid;
BEGIN
  INSERT INTO public.household_audit_logs (
    household_id,
    actor_user_id,
    target_user_id,
    target_family_member_id,
    action,
    metadata
  ) VALUES (
    p_household_id,
    p_actor_user_id,
    p_target_user_id,
    p_target_family_member_id,
    p_action,
    COALESCE(p_metadata, '{}'::jsonb)
  ) RETURNING id INTO v_id;

  RETURN v_id;
END;
$$;

-- ------------------------------------------------------------------------------
-- 6. RLS Policies for Governance, Access Grants, and Audit Logs
-- ------------------------------------------------------------------------------
ALTER TABLE public.households ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.household_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.family_member_access ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.household_audit_logs ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.households FROM anon, PUBLIC;
REVOKE ALL ON TABLE public.household_members FROM anon, PUBLIC;
REVOKE ALL ON TABLE public.family_member_access FROM anon, PUBLIC;
REVOKE ALL ON TABLE public.household_audit_logs FROM anon, PUBLIC;

GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.households TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.household_members TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.family_member_access TO authenticated;
GRANT SELECT ON TABLE public.household_audit_logs TO authenticated;

GRANT ALL ON TABLE public.households TO service_role;
GRANT ALL ON TABLE public.household_members TO service_role;
GRANT ALL ON TABLE public.family_member_access TO service_role;
GRANT ALL ON TABLE public.household_audit_logs TO service_role;

-- households policies
CREATE POLICY "Household members can view their households"
  ON public.households FOR SELECT
  USING (public.is_household_member(id, auth.uid()));

CREATE POLICY "Authenticated users can create households"
  ON public.households FOR INSERT
  WITH CHECK (auth.uid() IS NOT NULL AND created_by = auth.uid());

CREATE POLICY "Primary owner or admin can update household metadata"
  ON public.households FOR UPDATE
  USING (public.is_household_admin_or_owner(id, auth.uid()))
  WITH CHECK (
    public.is_household_admin_or_owner(id, auth.uid())
    AND public.household_creator_unchanged(id, created_by)
  );

CREATE POLICY "Only primary owner can delete household"
  ON public.households FOR DELETE
  USING (public.is_household_primary_owner(id, auth.uid()));

-- household_members policies
CREATE POLICY "Household members can view household membership"
  ON public.household_members FOR SELECT
  USING (public.is_household_member(household_id, auth.uid()));

CREATE POLICY "Owners, admins, or creator bootstrap can add household members"
  ON public.household_members FOR INSERT
  WITH CHECK (
    (
      public.is_household_primary_owner(household_id, auth.uid())
      AND household_role IN ('admin', 'member', 'viewer')
    )
    OR (
      public.is_household_admin_or_owner(household_id, auth.uid())
      AND household_role IN ('member', 'viewer')
    )
    OR (
      user_id = auth.uid()
      AND household_role = 'primary_owner'
      AND status = 'active'
      AND public.can_bootstrap_household_owner(household_id, auth.uid())
    )
  );

CREATE POLICY "Governance roles can update non-owner household memberships"
  ON public.household_members FOR UPDATE
  USING (
    (
      public.is_household_primary_owner(household_id, auth.uid())
      AND household_role <> 'primary_owner'
    )
    OR (
      public.get_household_role(household_id, auth.uid()) = 'admin'
      AND household_role IN ('member', 'viewer')
    )
  )
  WITH CHECK (
    (
      public.is_household_primary_owner(household_id, auth.uid())
      AND household_role IN ('admin', 'member', 'viewer')
    )
    OR (
      public.get_household_role(household_id, auth.uid()) = 'admin'
      AND household_role IN ('member', 'viewer')
    )
  );

CREATE POLICY "Owners, admins, or departing members can delete memberships"
  ON public.household_members FOR DELETE
  USING (
    household_role <> 'primary_owner'
    AND (
      public.is_household_primary_owner(household_id, auth.uid())
      OR (
        public.get_household_role(household_id, auth.uid()) = 'admin'
        AND household_role IN ('member', 'viewer')
      )
      OR user_id = auth.uid()
    )
  );

-- family_member_access policies:
-- Linked members own their own delegation decisions; admins/owners only manage
-- delegation for unlinked profiles (minors, HUF, offline elders).
CREATE OR REPLACE FUNCTION public.can_manage_family_member_access(
  p_family_member_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.family_members fm
    WHERE fm.id = p_family_member_id
      AND (
        fm.linked_user_id = p_user_id
        OR (
          fm.linked_user_id IS NULL
          AND public.is_household_admin_or_owner(fm.household_id, p_user_id)
        )
      )
  );
$$;

CREATE POLICY "Grantees, owning linked users, and unlinked admins can view member access grants"
  ON public.family_member_access FOR SELECT
  USING (
    public.is_household_member(household_id, auth.uid())
    AND (
      user_id = auth.uid()
      OR public.can_manage_family_member_access(family_member_id, auth.uid())
    )
  );

CREATE POLICY "Linked member or admin for unlinked member can grant access"
  ON public.family_member_access FOR INSERT
  WITH CHECK (
    public.is_household_member(household_id, auth.uid())
    AND public.can_manage_family_member_access(family_member_id, auth.uid())
  );

CREATE POLICY "Linked member or admin for unlinked member can update access"
  ON public.family_member_access FOR UPDATE
  USING (public.can_manage_family_member_access(family_member_id, auth.uid()))
  WITH CHECK (public.can_manage_family_member_access(family_member_id, auth.uid()));

CREATE POLICY "Linked member, admin for unlinked member, or grantee can revoke access"
  ON public.family_member_access FOR DELETE
  USING (
    user_id = auth.uid()
    OR public.can_manage_family_member_access(family_member_id, auth.uid())
  );

-- household_audit_logs policies (append-only SELECT for owner/admin only)
CREATE POLICY "Household owners and admins can view household audit logs"
  ON public.household_audit_logs FOR SELECT
  USING (public.is_household_admin_or_owner(household_id, auth.uid()));

-- ------------------------------------------------------------------------------
-- 7. Onboarding Trigger & Default Household Bootstrap Functions
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.ensure_user_default_household(
  p_user_id uuid DEFAULT auth.uid(),
  p_display_name text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_existing_household_id uuid;
  v_new_household_id uuid;
  v_name text;
  v_email text;
BEGIN
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  -- If called via client RPC, never allow provisioning for another user
  IF auth.uid() IS NOT NULL AND auth.uid() IS DISTINCT FROM p_user_id THEN
    RAISE EXCEPTION 'Access Denied: Cannot bootstrap household for another user';
  END IF;

  SELECT hm.household_id INTO v_existing_household_id
  FROM public.household_members hm
  WHERE hm.user_id = p_user_id
    AND hm.status = 'active'
  ORDER BY CASE hm.household_role WHEN 'primary_owner' THEN 1 WHEN 'admin' THEN 2 ELSE 3 END,
           hm.joined_at ASC
  LIMIT 1;

  IF v_existing_household_id IS NOT NULL THEN
    RETURN v_existing_household_id;
  END IF;

  SELECT
    u.email,
    COALESCE(
      NULLIF(trim(p_display_name), ''),
      NULLIF(trim(p.display_name), ''),
      NULLIF(trim(u.raw_user_meta_data->>'full_name'), ''),
      NULLIF(trim(u.raw_user_meta_data->>'display_name'), ''),
      NULLIF(trim(u.raw_user_meta_data->>'name'), ''),
      split_part(COALESCE(u.email, 'Member'), '@', 1)
    )
  INTO v_email, v_name
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = p_user_id;

  IF v_name IS NULL THEN
    RAISE EXCEPTION 'User not found in auth.users';
  END IF;

  INSERT INTO public.households (name, created_by)
  VALUES (v_name || '''s Household', p_user_id)
  RETURNING id INTO v_new_household_id;

  INSERT INTO public.household_members (household_id, user_id, household_role, status)
  VALUES (v_new_household_id, p_user_id, 'primary_owner', 'active');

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
    v_new_household_id,
    p_user_id,
    'individual',
    v_name,
    'self',
    '#3b82f6',
    true,
    v_email,
    p_user_id
  )
  ON CONFLICT DO NOTHING;

  PERFORM public.log_household_action(
    v_new_household_id,
    p_user_id,
    'HOUSEHOLD_AUTO_CREATED',
    p_user_id,
    NULL,
    jsonb_build_object('source', 'bootstrap')
  );

  RETURN v_new_household_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_display_name text;
  v_household_id uuid;
  v_skip_default boolean;
BEGIN
  v_display_name := COALESCE(
    NULLIF(trim(NEW.raw_user_meta_data->>'full_name'), ''),
    NULLIF(trim(NEW.raw_user_meta_data->>'display_name'), ''),
    NULLIF(trim(NEW.raw_user_meta_data->>'name'), ''),
    split_part(COALESCE(NEW.email, 'User'), '@', 1)
  );

  INSERT INTO public.profiles (id, display_name, default_currency)
  VALUES (NEW.id, v_display_name, 'INR')
  ON CONFLICT (id) DO NOTHING;

  v_skip_default := LOWER(COALESCE(NEW.raw_user_meta_data->>'skip_default_household', 'false')) = 'true';

  IF NOT v_skip_default THEN
    INSERT INTO public.households (name, created_by)
    VALUES (v_display_name || '''s Household', NEW.id)
    RETURNING id INTO v_household_id;

    INSERT INTO public.household_members (household_id, user_id, household_role, status)
    VALUES (v_household_id, NEW.id, 'primary_owner', 'active');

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
      NEW.id,
      'individual',
      v_display_name,
      'self',
      '#3b82f6',
      true,
      NEW.email,
      NEW.id
    );

    PERFORM public.log_household_action(
      v_household_id,
      NEW.id,
      'HOUSEHOLD_AUTO_CREATED',
      NEW.id,
      NULL,
      jsonb_build_object('source', 'signup_trigger')
    );
  END IF;

  RETURN NEW;
END;
$$;

-- Backfill existing auth.users who have no household yet, and ensure every
-- household primary_owner/member has a clean linked family_member record.
DO $$
DECLARE
  u record;
  hm record;
BEGIN
  FOR u IN SELECT id, email, raw_user_meta_data FROM auth.users LOOP
    INSERT INTO public.profiles (id, display_name, default_currency)
    VALUES (
      u.id,
      COALESCE(
        NULLIF(trim(u.raw_user_meta_data->>'full_name'), ''),
        NULLIF(trim(u.raw_user_meta_data->>'display_name'), ''),
        NULLIF(trim(u.raw_user_meta_data->>'name'), ''),
        split_part(COALESCE(u.email, 'User'), '@', 1)
      ),
      'INR'
    )
    ON CONFLICT (id) DO NOTHING;

    IF NOT EXISTS (
      SELECT 1 FROM public.household_members m WHERE m.user_id = u.id AND m.status = 'active'
    ) THEN
      PERFORM public.ensure_user_default_household(u.id, NULL);
    END IF;
  END LOOP;

  FOR hm IN
    SELECT m.household_id, m.user_id, m.household_role, au.email,
           COALESCE(p.display_name, split_part(COALESCE(au.email, 'Member'), '@', 1)) AS display_name
    FROM public.household_members m
    JOIN auth.users au ON au.id = m.user_id
    LEFT JOIN public.profiles p ON p.id = m.user_id
    WHERE m.status = 'active'
  LOOP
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
    )
    SELECT
      hm.household_id,
      hm.user_id,
      'individual',
      hm.display_name,
      CASE WHEN hm.household_role = 'primary_owner' THEN 'self' ELSE 'other' END,
      '#3b82f6',
      (hm.household_role = 'primary_owner'),
      hm.email,
      hm.user_id
    WHERE NOT EXISTS (
      SELECT 1
      FROM public.family_members fm
      WHERE fm.household_id = hm.household_id
        AND fm.linked_user_id = hm.user_id
    );
  END LOOP;
END;
$$;

-- ------------------------------------------------------------------------------
-- 8. Governance RPCs (Admin Appointment, Role Changes, Ownership Transfer)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.appoint_household_admin(
  p_household_id uuid,
  p_target_user_id uuid,
  p_grant boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_target_role text;
  v_new_role text;
BEGIN
  IF v_caller_id IS NULL OR NOT public.is_household_primary_owner(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Access Denied: Only the household primary_owner can appoint or remove administrators';
  END IF;

  IF p_target_user_id = v_caller_id THEN
    RAISE EXCEPTION 'Administrative Invariant: Primary owner cannot be modified via appoint_household_admin';
  END IF;

  SELECT household_role INTO v_target_role
  FROM public.household_members
  WHERE household_id = p_household_id
    AND user_id = p_target_user_id
    AND status = 'active'
  FOR UPDATE;

  IF v_target_role IS NULL THEN
    RAISE EXCEPTION 'Target user is not an active member of this household';
  END IF;

  IF v_target_role = 'primary_owner' THEN
    RAISE EXCEPTION 'Cannot demote primary_owner via appoint_household_admin';
  END IF;

  v_new_role := CASE WHEN p_grant THEN 'admin' ELSE 'member' END;

  UPDATE public.household_members
  SET household_role = v_new_role,
      updated_at = timezone('utc'::text, now())
  WHERE household_id = p_household_id
    AND user_id = p_target_user_id;

  PERFORM public.log_household_action(
    p_household_id,
    v_caller_id,
    CASE WHEN p_grant THEN 'ADMIN_APPOINTED' ELSE 'ADMIN_REMOVED' END,
    p_target_user_id,
    NULL,
    jsonb_build_object('previous_role', v_target_role, 'new_role', v_new_role)
  );

  RETURN jsonb_build_object(
    'success', true,
    'household_id', p_household_id,
    'target_user_id', p_target_user_id,
    'household_role', v_new_role
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.set_household_member_role(
  p_household_id uuid,
  p_target_user_id uuid,
  p_role text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_target_role text;
BEGIN
  IF p_role NOT IN ('admin', 'member', 'viewer') THEN
    RAISE EXCEPTION 'Invalid household role: % (ownership must use transfer_household_primary_owner)', p_role;
  END IF;

  v_caller_role := public.get_household_role(p_household_id, v_caller_id);
  IF v_caller_role IS NULL OR v_caller_role NOT IN ('primary_owner', 'admin') THEN
    RAISE EXCEPTION 'Access Denied: Caller does not manage roles in this household';
  END IF;

  SELECT household_role INTO v_target_role
  FROM public.household_members
  WHERE household_id = p_household_id
    AND user_id = p_target_user_id
    AND status = 'active'
  FOR UPDATE;

  IF v_target_role IS NULL THEN
    RAISE EXCEPTION 'Target user is not an active member of this household';
  END IF;

  IF v_target_role = 'primary_owner' THEN
    RAISE EXCEPTION 'Cannot change primary_owner role directly; use transfer_household_primary_owner()';
  END IF;

  IF (p_role = 'admin' OR v_target_role = 'admin') AND v_caller_role IS DISTINCT FROM 'primary_owner' THEN
    RAISE EXCEPTION 'Access Denied: Only the primary_owner can appoint or demote administrators';
  END IF;

  UPDATE public.household_members
  SET household_role = p_role,
      updated_at = timezone('utc'::text, now())
  WHERE household_id = p_household_id
    AND user_id = p_target_user_id;

  PERFORM public.log_household_action(
    p_household_id,
    v_caller_id,
    'MEMBER_ROLE_CHANGED',
    p_target_user_id,
    NULL,
    jsonb_build_object('previous_role', v_target_role, 'new_role', p_role)
  );

  RETURN jsonb_build_object(
    'success', true,
    'household_id', p_household_id,
    'target_user_id', p_target_user_id,
    'household_role', p_role
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.transfer_household_primary_owner(
  p_household_id uuid,
  p_new_owner_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_target_status text;
  v_confirmed_at timestamptz;
BEGIN
  IF v_caller_id IS NULL OR NOT public.is_household_primary_owner(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Access Denied: Only the active primary_owner can transfer household ownership';
  END IF;

  IF p_new_owner_user_id IS NULL OR p_new_owner_user_id = v_caller_id THEN
    RAISE EXCEPTION 'Transfer target must be another active member of the household';
  END IF;

  SELECT hm.status INTO v_target_status
  FROM public.household_members hm
  WHERE hm.household_id = p_household_id
    AND hm.user_id = p_new_owner_user_id
  FOR UPDATE;

  IF v_target_status IS DISTINCT FROM 'active' THEN
    RAISE EXCEPTION 'Ownership transfer requires an active household member';
  END IF;

  SELECT u.email_confirmed_at INTO v_confirmed_at
  FROM auth.users u
  WHERE u.id = p_new_owner_user_id;

  IF v_confirmed_at IS NULL THEN
    RAISE EXCEPTION 'Ownership can only be transferred to a verified account';
  END IF;

  -- Perform atomic demote-then-promote under controlled transition flag
  PERFORM set_config('wealthnest.allow_owner_transition', 'true', true);

  UPDATE public.household_members
  SET household_role = 'admin',
      updated_at = timezone('utc'::text, now())
  WHERE household_id = p_household_id
    AND user_id = v_caller_id
    AND household_role = 'primary_owner'
    AND status = 'active';

  UPDATE public.household_members
  SET household_role = 'primary_owner',
      updated_at = timezone('utc'::text, now())
  WHERE household_id = p_household_id
    AND user_id = p_new_owner_user_id
    AND status = 'active';

  PERFORM set_config('wealthnest.allow_owner_transition', 'false', true);

  PERFORM public.log_household_action(
    p_household_id,
    v_caller_id,
    'PRIMARY_OWNER_TRANSFERRED',
    p_new_owner_user_id,
    NULL,
    jsonb_build_object('previous_owner_user_id', v_caller_id, 'new_owner_user_id', p_new_owner_user_id)
  );

  RETURN jsonb_build_object(
    'success', true,
    'household_id', p_household_id,
    'previous_owner_user_id', v_caller_id,
    'new_owner_user_id', p_new_owner_user_id
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.revoke_or_restore_household_member(
  p_household_id uuid,
  p_target_user_id uuid,
  p_status text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_target_role text;
  v_prev_status text;
BEGIN
  IF p_status NOT IN ('active', 'suspended', 'revoked') THEN
    RAISE EXCEPTION 'Invalid membership status: %', p_status;
  END IF;

  v_caller_role := public.get_household_role(p_household_id, v_caller_id);
  IF v_caller_role IS NULL OR v_caller_role NOT IN ('primary_owner', 'admin') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient household permissions';
  END IF;

  SELECT household_role, status INTO v_target_role, v_prev_status
  FROM public.household_members
  WHERE household_id = p_household_id
    AND user_id = p_target_user_id
  FOR UPDATE;

  IF v_target_role IS NULL THEN
    RAISE EXCEPTION 'Target membership not found';
  END IF;

  IF v_target_role = 'primary_owner' THEN
    RAISE EXCEPTION 'Active primary_owner cannot be suspended or revoked; transfer ownership first';
  END IF;

  IF v_target_role = 'admin' AND v_caller_role IS DISTINCT FROM 'primary_owner' THEN
    RAISE EXCEPTION 'Access Denied: Only the primary_owner can suspend or revoke an administrator';
  END IF;

  UPDATE public.household_members
  SET status = p_status,
      updated_at = timezone('utc'::text, now())
  WHERE household_id = p_household_id
    AND user_id = p_target_user_id;

  PERFORM public.log_household_action(
    p_household_id,
    v_caller_id,
    'MEMBER_STATUS_CHANGED',
    p_target_user_id,
    NULL,
    jsonb_build_object('previous_status', v_prev_status, 'new_status', p_status, 'role', v_target_role)
  );

  RETURN jsonb_build_object(
    'success', true,
    'household_id', p_household_id,
    'target_user_id', p_target_user_id,
    'status', p_status
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.create_household_with_self(
  p_name text,
  p_display_name text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_household_id uuid;
  v_family_member_id uuid;
  v_member_name text;
  v_email text;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF p_name IS NULL OR length(trim(p_name)) < 2 THEN
    RAISE EXCEPTION 'Household name must be at least 2 characters';
  END IF;

  SELECT
    u.email,
    COALESCE(
      NULLIF(trim(p_display_name), ''),
      NULLIF(trim(p.display_name), ''),
      split_part(COALESCE(u.email, 'Member'), '@', 1)
    )
  INTO v_email, v_member_name
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = v_caller_id;

  INSERT INTO public.households (name, created_by)
  VALUES (trim(p_name), v_caller_id)
  RETURNING id INTO v_household_id;

  INSERT INTO public.household_members (household_id, user_id, household_role, status)
  VALUES (v_household_id, v_caller_id, 'primary_owner', 'active');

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
    v_caller_id,
    'individual',
    v_member_name,
    'self',
    '#3b82f6',
    true,
    v_email,
    v_caller_id
  )
  RETURNING id INTO v_family_member_id;

  PERFORM public.log_household_action(
    v_household_id,
    v_caller_id,
    'HOUSEHOLD_CREATED',
    v_caller_id,
    v_family_member_id,
    jsonb_build_object('household_name', trim(p_name))
  );

  RETURN jsonb_build_object(
    'id', v_household_id,
    'name', trim(p_name),
    'household_role', 'primary_owner',
    'linked_family_member_id', v_family_member_id
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.get_my_households()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_rows jsonb;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT jsonb_agg(row_to_json(t)) INTO v_rows
  FROM (
    SELECT
      h.id,
      h.name,
      hm.household_role,
      hm.status,
      hm.joined_at,
      fm.id AS linked_family_member_id,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id AND m.status = 'active') AS active_member_count,
      (SELECT COUNT(*) FROM public.family_members f WHERE f.household_id = h.id) AS family_entity_count
    FROM public.household_members hm
    JOIN public.households h ON h.id = hm.household_id
    LEFT JOIN public.family_members fm ON fm.household_id = h.id AND fm.linked_user_id = v_caller_id
    WHERE hm.user_id = v_caller_id
      AND hm.status = 'active'
    ORDER BY
      CASE hm.household_role WHEN 'primary_owner' THEN 1 WHEN 'admin' THEN 2 WHEN 'member' THEN 3 ELSE 4 END,
      hm.joined_at ASC
  ) t;

  RETURN COALESCE(v_rows, '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_household_access_members(p_household_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_rows jsonb;
BEGIN
  v_caller_role := public.get_household_role(p_household_id, v_caller_id);
  IF v_caller_role IS NULL THEN
    RAISE EXCEPTION 'Access Denied: You do not belong to this household';
  END IF;

  SELECT jsonb_agg(row_to_json(t)) INTO v_rows
  FROM (
    SELECT
      hm.id,
      hm.household_id,
      hm.user_id,
      hm.household_role,
      hm.status,
      hm.joined_at,
      COALESCE(p.display_name, split_part(COALESCE(u.email, 'User'), '@', 1)) AS display_name,
      CASE
        WHEN v_caller_role IN ('primary_owner', 'admin') OR hm.user_id = v_caller_id THEN u.email
        ELSE NULL
      END AS email,
      fm.id AS linked_family_member_id,
      fm.name AS linked_family_member_name
    FROM public.household_members hm
    JOIN auth.users u ON u.id = hm.user_id
    LEFT JOIN public.profiles p ON p.id = hm.user_id
    LEFT JOIN public.family_members fm ON fm.household_id = hm.household_id AND fm.linked_user_id = hm.user_id
    WHERE hm.household_id = p_household_id
    ORDER BY
      CASE hm.household_role WHEN 'primary_owner' THEN 1 WHEN 'admin' THEN 2 WHEN 'member' THEN 3 ELSE 4 END,
      hm.joined_at ASC
  ) t;

  RETURN COALESCE(v_rows, '[]'::jsonb);
END;
$$;

-- Restrict execute permissions explicitly (defense against 000011 default grants)
REVOKE ALL ON FUNCTION public.is_household_member(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_household_role(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_household_primary_owner(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_household_admin_or_owner(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_edit_household_content(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_bootstrap_household_owner(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.household_creator_unchanged(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_manage_family_member_access(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.log_household_action(uuid, uuid, text, uuid, uuid, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ensure_user_default_household(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.appoint_household_admin(uuid, uuid, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_household_member_role(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.transfer_household_primary_owner(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.revoke_or_restore_household_member(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_household_with_self(text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_my_households() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_household_access_members(uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.is_household_member(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_household_role(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_household_primary_owner(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_household_admin_or_owner(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_edit_household_content(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_bootstrap_household_owner(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.household_creator_unchanged(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_manage_family_member_access(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ensure_user_default_household(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.appoint_household_admin(uuid, uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_household_member_role(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.transfer_household_primary_owner(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.revoke_or_restore_household_member(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_household_with_self(text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_my_households() TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_household_access_members(uuid) TO authenticated;

-- >>> 20260101000021_household_invitations.sql <<<
-- ==============================================================================
-- WealthNest Phase 18A Part 2 (Phase 2):
-- Secure Household Invitations & Explicit Account-to-FamilyMember Linking
-- ==============================================================================
-- Implements Approved Product Decisions #5, #6, #7, #14:
--   * No silent email auto-linking at signup or login
--   * Cryptographic hashed opaque invite tokens (raw token returned once at issue)
--   * Explicit verification of caller email_confirmed_at IS NOT NULL + exact
--     normalized email match upon acceptance
--   * Preserves existing family_member financial records when unlinking/linking
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.household_invitations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  family_member_id uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  invited_email text NOT NULL,
  role text NOT NULL CHECK (role IN ('admin', 'member', 'viewer')),
  token_hash text NOT NULL UNIQUE,
  invited_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  expires_at timestamptz NOT NULL DEFAULT (timezone('utc'::text, now()) + interval '7 days'),
  accepted_at timestamptz,
  accepted_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  revoked_at timestamptz,
  revoked_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  CHECK (length(trim(invited_email)) > 3 AND position('@' IN invited_email) > 1)
);

CREATE INDEX IF NOT EXISTS idx_household_invitations_household_created
  ON public.household_invitations (household_id, created_at DESC);

CREATE UNIQUE INDEX IF NOT EXISTS uniq_active_household_invitation_email
  ON public.household_invitations (household_id, lower(trim(invited_email)))
  WHERE accepted_at IS NULL AND revoked_at IS NULL;

CREATE OR REPLACE FUNCTION public.validate_household_invitation_integrity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_fm_household uuid;
BEGIN
  IF NEW.family_member_id IS NOT NULL THEN
    SELECT fm.household_id INTO v_fm_household
    FROM public.family_members fm
    WHERE fm.id = NEW.family_member_id;

    IF v_fm_household IS NULL OR v_fm_household IS DISTINCT FROM NEW.household_id THEN
      RAISE EXCEPTION 'Cross-household invariant violation: family_member_id does not belong to invitation household_id';
    END IF;
  END IF;

  NEW.invited_email := lower(trim(NEW.invited_email));
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_household_invitation_integrity ON public.household_invitations;
CREATE TRIGGER trg_validate_household_invitation_integrity
  BEFORE INSERT OR UPDATE ON public.household_invitations
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_household_invitation_integrity();

-- Row-Level Security & Least-Privilege Table Grants
ALTER TABLE public.household_invitations ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.household_invitations FROM anon, PUBLIC;
REVOKE INSERT, UPDATE, DELETE ON TABLE public.household_invitations FROM authenticated;
GRANT SELECT ON TABLE public.household_invitations TO authenticated;
GRANT ALL ON TABLE public.household_invitations TO service_role;

CREATE POLICY "Household owners and admins can view invitations"
  ON public.household_invitations FOR SELECT
  USING (public.is_household_admin_or_owner(household_id, auth.uid()));

-- Helper: mask email safely for pre-auth invitation preview
CREATE OR REPLACE FUNCTION public.mask_email_preview(p_email text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_local text;
  v_domain text;
BEGIN
  v_local := split_part(COALESCE(p_email, ''), '@', 1);
  v_domain := split_part(COALESCE(p_email, ''), '@', 2);
  IF v_local = '' OR v_domain = '' THEN
    RETURN '***';
  END IF;
  RETURN left(v_local, 1) || '***@' || v_domain;
END;
$$;

-- ------------------------------------------------------------------------------
-- RPC: Create Household Invitation
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_household_invitation(
  p_household_id uuid,
  p_invited_email text,
  p_role text DEFAULT 'member',
  p_family_member_id uuid DEFAULT NULL,
  p_expires_in_hours int DEFAULT 168
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_norm_email text;
  v_fm_household uuid;
  v_fm_linked_user uuid;
  v_raw_token text;
  v_token_hash text;
  v_expires_at timestamptz;
  v_inv_id uuid;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF p_role NOT IN ('admin', 'member', 'viewer') THEN
    RAISE EXCEPTION 'Invalid invitation role: % (only admin, member, viewer permitted)', p_role;
  END IF;

  v_caller_role := public.get_household_role(p_household_id, v_caller_id);
  IF v_caller_role IS NULL OR v_caller_role NOT IN ('primary_owner', 'admin') THEN
    RAISE EXCEPTION 'Access Denied: Only household primary_owner or admins can issue invitations';
  END IF;

  IF p_role = 'admin' AND v_caller_role IS DISTINCT FROM 'primary_owner' THEN
    RAISE EXCEPTION 'Access Denied: Only the primary_owner can invite an administrator';
  END IF;

  v_norm_email := lower(trim(COALESCE(p_invited_email, '')));
  IF length(v_norm_email) < 5 OR position('@' IN v_norm_email) <= 1 THEN
    RAISE EXCEPTION 'A valid recipient email address is required';
  END IF;

  IF p_expires_in_hours IS NULL OR p_expires_in_hours < 1 OR p_expires_in_hours > 720 THEN
    RAISE EXCEPTION 'Invitation expiration must be between 1 and 720 hours';
  END IF;

  IF p_family_member_id IS NOT NULL THEN
    SELECT household_id, linked_user_id INTO v_fm_household, v_fm_linked_user
    FROM public.family_members
    WHERE id = p_family_member_id
    FOR UPDATE;

    IF v_fm_household IS NULL OR v_fm_household IS DISTINCT FROM p_household_id THEN
      RAISE EXCEPTION 'Selected family member profile does not belong to this household';
    END IF;

    IF v_fm_linked_user IS NOT NULL THEN
      RAISE EXCEPTION 'Selected family member profile is already linked to a user login';
    END IF;
  END IF;

  -- Revoke any prior open invitation for the same email in this household
  UPDATE public.household_invitations
  SET revoked_at = timezone('utc'::text, now()),
      revoked_by = v_caller_id
  WHERE household_id = p_household_id
    AND lower(trim(invited_email)) = v_norm_email
    AND accepted_at IS NULL
    AND revoked_at IS NULL;

  v_raw_token := encode(
    sha256(convert_to(gen_random_uuid()::text || ':' || gen_random_uuid()::text || ':' || clock_timestamp()::text, 'UTF8')),
    'hex'
  );
  v_token_hash := encode(sha256(convert_to(v_raw_token, 'UTF8')), 'hex');
  v_expires_at := timezone('utc'::text, now()) + make_interval(hours => p_expires_in_hours);

  INSERT INTO public.household_invitations (
    household_id,
    family_member_id,
    invited_email,
    role,
    token_hash,
    invited_by,
    expires_at
  ) VALUES (
    p_household_id,
    p_family_member_id,
    v_norm_email,
    p_role,
    v_token_hash,
    v_caller_id,
    v_expires_at
  ) RETURNING id INTO v_inv_id;

  PERFORM public.log_household_action(
    p_household_id,
    v_caller_id,
    'INVITATION_CREATED',
    NULL,
    p_family_member_id,
    jsonb_build_object(
      'invitation_id', v_inv_id,
      'invited_email_masked', public.mask_email_preview(v_norm_email),
      'role', p_role,
      'expires_at', v_expires_at
    )
  );

  RETURN jsonb_build_object(
    'invitation_id', v_inv_id,
    'household_id', p_household_id,
    'family_member_id', p_family_member_id,
    'invited_email', v_norm_email,
    'role', p_role,
    'expires_at', v_expires_at,
    'invite_token', v_raw_token
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- RPC: List Safe Invitations for Household Governance UI (Excludes token_hash)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.list_household_invitations(p_household_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_rows jsonb;
BEGIN
  IF NOT public.is_household_admin_or_owner(p_household_id, auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Only household owners or admins can view pending invitations';
  END IF;

  SELECT jsonb_agg(row_to_json(t)) INTO v_rows
  FROM (
    SELECT
      inv.id,
      inv.household_id,
      inv.family_member_id,
      fm.name AS family_member_name,
      inv.invited_email,
      inv.role,
      inv.invited_by,
      inv.expires_at,
      inv.accepted_at,
      inv.revoked_at,
      inv.created_at,
      CASE
        WHEN inv.revoked_at IS NOT NULL THEN 'revoked'
        WHEN inv.accepted_at IS NOT NULL THEN 'accepted'
        WHEN inv.expires_at <= timezone('utc'::text, now()) THEN 'expired'
        ELSE 'pending'
      END AS status
    FROM public.household_invitations inv
    LEFT JOIN public.family_members fm ON fm.id = inv.family_member_id
    WHERE inv.household_id = p_household_id
    ORDER BY inv.created_at DESC
  ) t;

  RETURN COALESCE(v_rows, '[]'::jsonb);
END;
$$;

-- ------------------------------------------------------------------------------
-- RPC: Revoke Invitation
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.revoke_household_invitation(p_invitation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_inv public.household_invitations%ROWTYPE;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_inv
  FROM public.household_invitations
  WHERE id = p_invitation_id
  FOR UPDATE;

  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'Invitation not found';
  END IF;

  v_caller_role := public.get_household_role(v_inv.household_id, v_caller_id);
  IF v_caller_role IS NULL OR v_caller_role NOT IN ('primary_owner', 'admin') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient permissions to revoke invitation';
  END IF;

  IF v_inv.role = 'admin' AND v_caller_role IS DISTINCT FROM 'primary_owner' THEN
    RAISE EXCEPTION 'Access Denied: Only primary_owner can revoke an administrator invitation';
  END IF;

  IF v_inv.accepted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Invitation has already been accepted';
  END IF;

  IF v_inv.revoked_at IS NOT NULL THEN
    RETURN jsonb_build_object('success', true, 'invitation_id', v_inv.id, 'status', 'revoked');
  END IF;

  UPDATE public.household_invitations
  SET revoked_at = timezone('utc'::text, now()),
      revoked_by = v_caller_id
  WHERE id = v_inv.id;

  PERFORM public.log_household_action(
    v_inv.household_id,
    v_caller_id,
    'INVITATION_REVOKED',
    NULL,
    v_inv.family_member_id,
    jsonb_build_object('invitation_id', v_inv.id)
  );

  RETURN jsonb_build_object('success', true, 'invitation_id', v_inv.id, 'status', 'revoked');
END;
$$;

-- ------------------------------------------------------------------------------
-- RPC: Safe Pre-Signup / Pre-Accept Invitation Metadata Preview (No PII Leak)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.preview_household_invitation(p_token text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_token_hash text;
  v_inv public.household_invitations%ROWTYPE;
  v_household_name text;
  v_member_name text;
BEGIN
  IF p_token IS NULL OR length(trim(p_token)) < 16 THEN
    RETURN jsonb_build_object('valid', false, 'reason', 'INVALID_TOKEN');
  END IF;

  v_token_hash := encode(sha256(convert_to(trim(p_token), 'UTF8')), 'hex');

  SELECT * INTO v_inv
  FROM public.household_invitations
  WHERE token_hash = v_token_hash;

  IF v_inv.id IS NULL THEN
    RETURN jsonb_build_object('valid', false, 'reason', 'NOT_FOUND');
  END IF;

  IF v_inv.revoked_at IS NOT NULL THEN
    RETURN jsonb_build_object('valid', false, 'reason', 'REVOKED');
  END IF;

  IF v_inv.accepted_at IS NOT NULL THEN
    RETURN jsonb_build_object('valid', false, 'reason', 'ALREADY_ACCEPTED');
  END IF;

  IF v_inv.expires_at <= timezone('utc'::text, now()) THEN
    RETURN jsonb_build_object('valid', false, 'reason', 'EXPIRED');
  END IF;

  SELECT name INTO v_household_name FROM public.households WHERE id = v_inv.household_id;
  IF v_inv.family_member_id IS NOT NULL THEN
    SELECT name INTO v_member_name FROM public.family_members WHERE id = v_inv.family_member_id;
  END IF;

  RETURN jsonb_build_object(
    'valid', true,
    'household_name', COALESCE(v_household_name, 'Household'),
    'role', v_inv.role,
    'masked_email', public.mask_email_preview(v_inv.invited_email),
    'family_member_name', v_member_name,
    'expires_at', v_inv.expires_at
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- RPC: Accept Household Invitation (Verified Email + Explicit Link)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.accept_household_invitation(p_token text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_email text;
  v_email_confirmed_at timestamptz;
  v_display_name text;
  v_token_hash text;
  v_inv public.household_invitations%ROWTYPE;
  v_existing_member_role text;
  v_existing_linked_fm_id uuid;
  v_target_fm_linked_user uuid;
  v_final_fm_id uuid;
  v_final_role text;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required to accept a household invitation';
  END IF;

  SELECT
    lower(trim(u.email)),
    u.email_confirmed_at,
    COALESCE(
      NULLIF(trim(p.display_name), ''),
      NULLIF(trim(u.raw_user_meta_data->>'full_name'), ''),
      NULLIF(trim(u.raw_user_meta_data->>'display_name'), ''),
      split_part(COALESCE(u.email, 'Member'), '@', 1)
    )
  INTO v_caller_email, v_email_confirmed_at, v_display_name
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = v_caller_id;

  IF v_caller_email IS NULL OR v_caller_email = '' THEN
    RAISE EXCEPTION 'Authenticated account lacks an email address';
  END IF;

  IF v_email_confirmed_at IS NULL THEN
    RAISE EXCEPTION 'Access Denied: Verified email confirmation is required before accepting a household invitation';
  END IF;

  IF p_token IS NULL OR length(trim(p_token)) < 16 THEN
    RAISE EXCEPTION 'Invalid invitation token';
  END IF;

  v_token_hash := encode(sha256(convert_to(trim(p_token), 'UTF8')), 'hex');

  SELECT * INTO v_inv
  FROM public.household_invitations
  WHERE token_hash = v_token_hash
  FOR UPDATE;

  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'Invitation not found or invalid token';
  END IF;

  IF v_inv.revoked_at IS NOT NULL THEN
    RAISE EXCEPTION 'This invitation has been revoked';
  END IF;

  IF v_inv.accepted_at IS NOT NULL THEN
    RAISE EXCEPTION 'This invitation has already been accepted';
  END IF;

  IF v_inv.expires_at <= timezone('utc'::text, now()) THEN
    RAISE EXCEPTION 'This invitation has expired';
  END IF;

  IF v_caller_email IS DISTINCT FROM lower(trim(v_inv.invited_email)) THEN
    RAISE EXCEPTION 'Access Denied: Signed-in email does not match the invited email address';
  END IF;

  -- Upsert household_members without demoting an existing primary_owner
  SELECT household_role INTO v_existing_member_role
  FROM public.household_members
  WHERE household_id = v_inv.household_id
    AND user_id = v_caller_id
  FOR UPDATE;

  IF v_existing_member_role IS NULL THEN
    INSERT INTO public.household_members (household_id, user_id, household_role, status)
    VALUES (v_inv.household_id, v_caller_id, v_inv.role, 'active');
    v_final_role := v_inv.role;
  ELSIF v_existing_member_role = 'primary_owner' THEN
    UPDATE public.household_members
    SET status = 'active',
        updated_at = timezone('utc'::text, now())
    WHERE household_id = v_inv.household_id
      AND user_id = v_caller_id;
    v_final_role := 'primary_owner';
  ELSE
    UPDATE public.household_members
    SET household_role = v_inv.role,
        status = 'active',
        updated_at = timezone('utc'::text, now())
    WHERE household_id = v_inv.household_id
      AND user_id = v_caller_id;
    v_final_role := v_inv.role;
  END IF;

  -- Link or create family_members entity in the target household
  SELECT id INTO v_existing_linked_fm_id
  FROM public.family_members
  WHERE household_id = v_inv.household_id
    AND linked_user_id = v_caller_id
  FOR UPDATE;

  IF v_inv.family_member_id IS NOT NULL THEN
    SELECT linked_user_id INTO v_target_fm_linked_user
    FROM public.family_members
    WHERE id = v_inv.family_member_id
      AND household_id = v_inv.household_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Target family member record no longer exists in this household';
    END IF;

    IF v_target_fm_linked_user IS NOT NULL AND v_target_fm_linked_user IS DISTINCT FROM v_caller_id THEN
      RAISE EXCEPTION 'Conflict: Target family member is already linked to another login account';
    END IF;

    IF v_existing_linked_fm_id IS NOT NULL AND v_existing_linked_fm_id IS DISTINCT FROM v_inv.family_member_id THEN
      RAISE EXCEPTION 'Conflict: Your account is already linked to another family member profile in this household';
    END IF;

    UPDATE public.family_members
    SET linked_user_id = v_caller_id,
        email = COALESCE(email, v_caller_email),
        updated_by = v_caller_id,
        updated_at = timezone('utc'::text, now())
    WHERE id = v_inv.family_member_id;

    v_final_fm_id := v_inv.family_member_id;
  ELSIF v_existing_linked_fm_id IS NOT NULL THEN
    v_final_fm_id := v_existing_linked_fm_id;
  ELSE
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
      v_inv.household_id,
      v_caller_id,
      'individual',
      v_display_name,
      'other',
      '#ec4899',
      false,
      v_caller_email,
      v_caller_id
    )
    RETURNING id INTO v_final_fm_id;
  END IF;

  UPDATE public.household_invitations
  SET accepted_at = timezone('utc'::text, now()),
      accepted_by = v_caller_id
  WHERE id = v_inv.id;

  PERFORM public.log_household_action(
    v_inv.household_id,
    v_caller_id,
    'INVITATION_ACCEPTED',
    v_caller_id,
    v_final_fm_id,
    jsonb_build_object('invitation_id', v_inv.id, 'assigned_role', v_final_role)
  );

  RETURN jsonb_build_object(
    'success', true,
    'household_id', v_inv.household_id,
    'household_role', v_final_role,
    'family_member_id', v_final_fm_id
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- RPC: Safely Unlink Login Account from Family Member (Preserving Financial Data)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.unlink_family_member_account(
  p_household_id uuid,
  p_family_member_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_fm public.family_members%ROWTYPE;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  v_caller_role := public.get_household_role(p_household_id, v_caller_id);

  SELECT * INTO v_fm
  FROM public.family_members
  WHERE id = p_family_member_id
    AND household_id = p_household_id
  FOR UPDATE;

  IF v_fm.id IS NULL THEN
    RAISE EXCEPTION 'Family member not found in household';
  END IF;

  IF v_fm.linked_user_id IS NULL THEN
    RETURN jsonb_build_object('success', true, 'family_member_id', p_family_member_id, 'status', 'already_unlinked');
  END IF;

  IF v_fm.linked_user_id IS DISTINCT FROM v_caller_id AND v_caller_role IS DISTINCT FROM 'primary_owner' THEN
    RAISE EXCEPTION 'Access Denied: Only the linked user or household primary_owner can unlink a login';
  END IF;

  UPDATE public.family_members
  SET linked_user_id = NULL,
      updated_by = v_caller_id,
      updated_at = timezone('utc'::text, now())
  WHERE id = v_fm.id;

  PERFORM public.log_household_action(
    p_household_id,
    v_caller_id,
    'FAMILY_MEMBER_UNLINKED',
    v_fm.linked_user_id,
    v_fm.id,
    jsonb_build_object('member_name', v_fm.name)
  );

  RETURN jsonb_build_object('success', true, 'family_member_id', v_fm.id, 'previous_user_id', v_fm.linked_user_id);
END;
$$;

-- Explicit Execution Grants
REVOKE ALL ON FUNCTION public.validate_household_invitation_integrity() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.mask_email_preview(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.create_household_invitation(uuid, text, text, uuid, int) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.list_household_invitations(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.revoke_household_invitation(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.preview_household_invitation(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.accept_household_invitation(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.unlink_family_member_account(uuid, uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.mask_email_preview(text) TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.preview_household_invitation(text) TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.create_household_invitation(uuid, text, text, uuid, int) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_household_invitations(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.revoke_household_invitation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.accept_household_invitation(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unlink_family_member_account(uuid, uuid) TO authenticated;

-- >>> 20260101000022_household_financial_ownership_and_privacy.sql <<<
-- ==============================================================================
-- WealthNest Phase 18A Part 2 (Phase 3):
-- Financial Table Tenant Scoping (household_id), Explicit Visibility,
-- Joint Ownership (holding_owners / liability_parties), & Integrity Triggers
-- ==============================================================================
-- Implements Approved Product Decisions #10, #11, #12, #14:
--   * Every financial/vault table is strictly scoped by NOT NULL household_id
--   * Explicit visibility ('household_shared' | 'owner_only' | 'restricted')
--   * Joint ownership via holding_owners (DEFERRABLE SUM = 100.0000 check)
--   * Co-borrowing & guarantor parties via liability_parties (DEFERRABLE SUM = 100.0000)
--   * Drops liabilities.co_borrower_ids UUID[] hack and auth.users CASCADE FKs
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. Remove auth.users CASCADE Foreign Keys & Make Legacy user_id Nullable
--    (user_id columns will be dropped in Phase 4 immediately after replacing
--     legacy RLS policies and RPCs that still reference them)
-- ------------------------------------------------------------------------------
DO $$
DECLARE
  fk record;
  tbl text;
  target_tables text[] := ARRAY[
    'family_members',
    'portfolio_accounts',
    'assets',
    'holdings',
    'transactions',
    'import_batches',
    'asset_valuations',
    'liabilities',
    'liability_balances',
    'asset_liability_links',
    'loan_payments',
    'goals',
    'goal_holding_allocations',
    'family_documents'
  ];
BEGIN
  FOREACH tbl IN ARRAY target_tables LOOP
    FOR fk IN
      SELECT c.conname
      FROM pg_constraint c
      JOIN pg_class rel ON rel.oid = c.conrelid
      JOIN pg_namespace ns ON ns.oid = rel.relnamespace
      JOIN pg_attribute att ON att.attrelid = rel.oid AND att.attnum = ANY(c.conkey)
      WHERE ns.nspname = 'public'
        AND rel.relname = tbl
        AND c.contype = 'f'
        AND att.attname = 'user_id'
    LOOP
      EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT IF EXISTS %I', tbl, fk.conname);
    END LOOP;

    IF EXISTS (
      SELECT 1 FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = tbl AND column_name = 'user_id'
    ) THEN
      EXECUTE format('ALTER TABLE public.%I ALTER COLUMN user_id DROP NOT NULL', tbl);
    END IF;
  END LOOP;
END;
$$;

-- Drop obsolete single-user unique constraints / user-scoped indexes
ALTER TABLE public.holdings DROP CONSTRAINT IF EXISTS unique_user_asset;
ALTER TABLE public.asset_valuations DROP CONSTRAINT IF EXISTS unique_user_asset_valuation_date;
DROP INDEX IF EXISTS public.idx_assets_user_isin;
DROP INDEX IF EXISTS public.idx_holdings_user_asset_account;
DROP INDEX IF EXISTS public.idx_holdings_folio;
DROP INDEX IF EXISTS public.idx_holdings_demat;
DROP INDEX IF EXISTS public.idx_asset_valuations_user_date;
DROP INDEX IF EXISTS public.idx_liabilities_user_status;
DROP INDEX IF EXISTS public.idx_liability_balances_user_date;
DROP INDEX IF EXISTS public.idx_goals_user_category;
DROP INDEX IF EXISTS public.idx_goals_user_target_date;
DROP INDEX IF EXISTS public.idx_family_documents_user_cat;
DROP INDEX IF EXISTS public.idx_family_documents_member;

-- ------------------------------------------------------------------------------
-- 2. Evolve All 13 Financial & Vault Tables to household_id + visibility
-- ------------------------------------------------------------------------------

-- 2.1 portfolio_accounts
ALTER TABLE public.portfolio_accounts
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS visibility text NOT NULL DEFAULT 'household_shared',
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.portfolio_accounts DROP CONSTRAINT IF EXISTS portfolio_accounts_visibility_check;
ALTER TABLE public.portfolio_accounts
  ADD CONSTRAINT portfolio_accounts_visibility_check
  CHECK (visibility IN ('household_shared', 'owner_only', 'restricted'));

CREATE INDEX IF NOT EXISTS idx_portfolio_accounts_household
  ON public.portfolio_accounts (household_id, member_id);

-- 2.2 assets
ALTER TABLE public.assets
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS visibility text NOT NULL DEFAULT 'household_shared',
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.assets DROP CONSTRAINT IF EXISTS assets_visibility_check;
ALTER TABLE public.assets
  ADD CONSTRAINT assets_visibility_check
  CHECK (visibility IN ('household_shared', 'owner_only', 'restricted'));

CREATE INDEX IF NOT EXISTS idx_assets_household_isin
  ON public.assets (household_id, isin) WHERE isin IS NOT NULL;

-- 2.3 holdings
ALTER TABLE public.holdings
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS visibility text NOT NULL DEFAULT 'household_shared',
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.holdings DROP CONSTRAINT IF EXISTS holdings_visibility_check;
ALTER TABLE public.holdings
  ADD CONSTRAINT holdings_visibility_check
  CHECK (visibility IN ('household_shared', 'owner_only', 'restricted'));

CREATE UNIQUE INDEX IF NOT EXISTS uniq_holdings_household_asset_scope
  ON public.holdings (
    household_id,
    asset_id,
    COALESCE(account_id::text, ''),
    COALESCE(member_id::text, ''),
    COALESCE(folio_number, ''),
    COALESCE(demat_account_id, '')
  );

CREATE INDEX IF NOT EXISTS idx_holdings_household_member
  ON public.holdings (household_id, member_id, account_id);

-- 2.4 transactions
ALTER TABLE public.transactions
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS visibility text NOT NULL DEFAULT 'household_shared',
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.transactions DROP CONSTRAINT IF EXISTS transactions_visibility_check;
ALTER TABLE public.transactions
  ADD CONSTRAINT transactions_visibility_check
  CHECK (visibility IN ('household_shared', 'owner_only', 'restricted'));

CREATE INDEX IF NOT EXISTS idx_transactions_household_date
  ON public.transactions (household_id, transaction_date DESC);

-- 2.5 import_batches
ALTER TABLE public.import_batches
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS member_id uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS visibility text NOT NULL DEFAULT 'household_shared',
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.import_batches DROP CONSTRAINT IF EXISTS import_batches_visibility_check;
ALTER TABLE public.import_batches
  ADD CONSTRAINT import_batches_visibility_check
  CHECK (visibility IN ('household_shared', 'owner_only', 'restricted'));

CREATE INDEX IF NOT EXISTS idx_import_batches_household_created
  ON public.import_batches (household_id, created_at DESC);

-- 2.6 asset_valuations
ALTER TABLE public.asset_valuations
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.asset_valuations
  DROP CONSTRAINT IF EXISTS unique_asset_valuation_date;

ALTER TABLE public.asset_valuations
  ADD CONSTRAINT unique_asset_valuation_date UNIQUE (asset_id, as_of_date);

CREATE INDEX IF NOT EXISTS idx_asset_valuations_household_date
  ON public.asset_valuations (household_id, as_of_date DESC);

-- 2.7 liabilities
ALTER TABLE public.liabilities
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS visibility text NOT NULL DEFAULT 'household_shared',
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.liabilities
  DROP COLUMN IF EXISTS co_borrower_ids;

ALTER TABLE public.liabilities DROP CONSTRAINT IF EXISTS liabilities_visibility_check;
ALTER TABLE public.liabilities
  ADD CONSTRAINT liabilities_visibility_check
  CHECK (visibility IN ('household_shared', 'owner_only', 'restricted'));

CREATE INDEX IF NOT EXISTS idx_liabilities_household_status
  ON public.liabilities (household_id, status);

-- 2.8 liability_balances
ALTER TABLE public.liability_balances
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_liability_balances_household_date
  ON public.liability_balances (household_id, as_of_date DESC);

-- 2.9 asset_liability_links
ALTER TABLE public.asset_liability_links
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_asset_liability_links_household
  ON public.asset_liability_links (household_id);

-- 2.10 loan_payments
ALTER TABLE public.loan_payments
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_loan_payments_household_date
  ON public.loan_payments (household_id, payment_date DESC);

-- 2.11 goals
ALTER TABLE public.goals
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS visibility text NOT NULL DEFAULT 'household_shared',
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.goals DROP CONSTRAINT IF EXISTS goals_visibility_check;
ALTER TABLE public.goals
  ADD CONSTRAINT goals_visibility_check
  CHECK (visibility IN ('household_shared', 'owner_only', 'restricted'));

CREATE INDEX IF NOT EXISTS idx_goals_household_category
  ON public.goals (household_id, category);

CREATE INDEX IF NOT EXISTS idx_goals_household_target_date
  ON public.goals (household_id, target_date ASC);

-- 2.12 goal_holding_allocations
ALTER TABLE public.goal_holding_allocations
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_goal_holding_allocations_household
  ON public.goal_holding_allocations (household_id);

-- 2.13 family_documents
ALTER TABLE public.family_documents
  ADD COLUMN IF NOT EXISTS household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS visibility text NOT NULL DEFAULT 'household_shared',
  ADD COLUMN IF NOT EXISTS created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE public.family_documents DROP CONSTRAINT IF EXISTS family_documents_visibility_check;
ALTER TABLE public.family_documents
  ADD CONSTRAINT family_documents_visibility_check
  CHECK (visibility IN ('household_shared', 'owner_only', 'restricted'));

CREATE INDEX IF NOT EXISTS idx_family_documents_household_cat
  ON public.family_documents (household_id, category);

CREATE INDEX IF NOT EXISTS idx_family_documents_household_member
  ON public.family_documents (household_id, member_id);

-- ------------------------------------------------------------------------------
-- 3. Joint Ownership, Co-Borrower Parties, and Restricted Record Grants
-- ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.holding_owners (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  holding_id uuid NOT NULL REFERENCES public.holdings(id) ON DELETE CASCADE,
  family_member_id uuid NOT NULL REFERENCES public.family_members(id) ON DELETE CASCADE,
  ownership_share numeric(7, 4) NOT NULL CHECK (ownership_share > 0 AND ownership_share <= 100),
  is_primary_owner boolean NOT NULL DEFAULT false,
  created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  UNIQUE (holding_id, family_member_id)
);

CREATE INDEX IF NOT EXISTS idx_holding_owners_holding ON public.holding_owners (holding_id);
CREATE INDEX IF NOT EXISTS idx_holding_owners_member ON public.holding_owners (family_member_id);
CREATE INDEX IF NOT EXISTS idx_holding_owners_household ON public.holding_owners (household_id);

CREATE TABLE IF NOT EXISTS public.liability_parties (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  liability_id uuid NOT NULL REFERENCES public.liabilities(id) ON DELETE CASCADE,
  family_member_id uuid NOT NULL REFERENCES public.family_members(id) ON DELETE CASCADE,
  party_role text NOT NULL CHECK (party_role IN ('primary_borrower', 'co_borrower', 'guarantor')),
  liability_share numeric(7, 4) NOT NULL CHECK (liability_share >= 0 AND liability_share <= 100),
  created_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  UNIQUE (liability_id, family_member_id)
);

CREATE INDEX IF NOT EXISTS idx_liability_parties_liability ON public.liability_parties (liability_id);
CREATE INDEX IF NOT EXISTS idx_liability_parties_member ON public.liability_parties (family_member_id);
CREATE INDEX IF NOT EXISTS idx_liability_parties_household ON public.liability_parties (household_id);

CREATE TABLE IF NOT EXISTS public.restricted_record_grants (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  record_type text NOT NULL CHECK (
    record_type IN (
      'portfolio_account',
      'asset',
      'holding',
      'transaction',
      'import_batch',
      'liability',
      'goal',
      'family_document'
    )
  ),
  record_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  permission text NOT NULL CHECK (permission IN ('view', 'manage')),
  granted_by uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  UNIQUE (record_type, record_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_restricted_record_grants_lookup
  ON public.restricted_record_grants (record_type, record_id, user_id);

-- ------------------------------------------------------------------------------
-- 4. Cross-Household Referential Integrity & Ownership Math Triggers
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.assert_same_household_fk(
  p_expected_household_id uuid,
  p_table text,
  p_fk_id uuid,
  p_col_label text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_actual_household_id uuid;
BEGIN
  IF p_fk_id IS NULL THEN
    RETURN;
  END IF;

  EXECUTE format('SELECT household_id FROM public.%I WHERE id = $1', p_table)
    INTO v_actual_household_id
    USING p_fk_id;

  IF v_actual_household_id IS NULL OR v_actual_household_id IS DISTINCT FROM p_expected_household_id THEN
    RAISE EXCEPTION 'Cross-household integrity violation: % (%) does not belong to household %',
      p_col_label, p_fk_id, p_expected_household_id;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.validate_financial_row_integrity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NEW.household_id IS DISTINCT FROM OLD.household_id THEN
    RAISE EXCEPTION 'Financial records cannot move between households';
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.created_by := COALESCE(auth.uid(), NEW.created_by);
    NEW.updated_by := COALESCE(auth.uid(), NEW.updated_by);
  ELSE
    NEW.created_by := OLD.created_by;
    NEW.updated_by := COALESCE(auth.uid(), NEW.updated_by);
  END IF;

  IF TG_TABLE_NAME IN ('portfolio_accounts', 'assets', 'holdings', 'liabilities', 'asset_valuations', 'goals', 'family_documents') THEN
    NEW.updated_at := timezone('utc'::text, now());
  END IF;

  -- Table-specific cross-household foreign key validation
  IF TG_TABLE_NAME = 'portfolio_accounts' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'family_members', NEW.member_id, 'member_id');

  ELSIF TG_TABLE_NAME = 'holdings' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'assets', NEW.asset_id, 'asset_id');
    PERFORM public.assert_same_household_fk(NEW.household_id, 'family_members', NEW.member_id, 'member_id');
    PERFORM public.assert_same_household_fk(NEW.household_id, 'portfolio_accounts', NEW.account_id, 'account_id');

  ELSIF TG_TABLE_NAME = 'transactions' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'assets', NEW.asset_id, 'asset_id');
    PERFORM public.assert_same_household_fk(NEW.household_id, 'family_members', NEW.member_id, 'member_id');
    PERFORM public.assert_same_household_fk(NEW.household_id, 'portfolio_accounts', NEW.account_id, 'account_id');
    PERFORM public.assert_same_household_fk(NEW.household_id, 'portfolio_accounts', NEW.destination_account_id, 'destination_account_id');

  ELSIF TG_TABLE_NAME = 'import_batches' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'family_members', NEW.member_id, 'member_id');

  ELSIF TG_TABLE_NAME = 'asset_valuations' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'assets', NEW.asset_id, 'asset_id');

  ELSIF TG_TABLE_NAME = 'liabilities' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'family_members', NEW.member_id, 'member_id');
    PERFORM public.assert_same_household_fk(NEW.household_id, 'assets', NEW.linked_asset_id, 'linked_asset_id');

  ELSIF TG_TABLE_NAME = 'liability_balances' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'liabilities', NEW.liability_id, 'liability_id');

  ELSIF TG_TABLE_NAME = 'asset_liability_links' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'assets', NEW.asset_id, 'asset_id');
    PERFORM public.assert_same_household_fk(NEW.household_id, 'liabilities', NEW.liability_id, 'liability_id');

  ELSIF TG_TABLE_NAME = 'loan_payments' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'liabilities', NEW.liability_id, 'liability_id');
    PERFORM public.assert_same_household_fk(NEW.household_id, 'transactions', NEW.transaction_id, 'transaction_id');

  ELSIF TG_TABLE_NAME = 'goals' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'family_members', NEW.member_id, 'member_id');

  ELSIF TG_TABLE_NAME = 'goal_holding_allocations' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'goals', NEW.goal_id, 'goal_id');
    PERFORM public.assert_same_household_fk(NEW.household_id, 'holdings', NEW.holding_id, 'holding_id');

  ELSIF TG_TABLE_NAME = 'family_documents' THEN
    PERFORM public.assert_same_household_fk(NEW.household_id, 'family_members', NEW.member_id, 'member_id');
  END IF;

  RETURN NEW;
END;
$$;

DO $$
DECLARE
  tbl text;
  validated_tables text[] := ARRAY[
    'portfolio_accounts',
    'assets',
    'holdings',
    'transactions',
    'import_batches',
    'asset_valuations',
    'liabilities',
    'liability_balances',
    'asset_liability_links',
    'loan_payments',
    'goals',
    'goal_holding_allocations',
    'family_documents'
  ];
BEGIN
  FOREACH tbl IN ARRAY validated_tables LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_validate_financial_row ON public.%I', tbl);
    EXECUTE format(
      'CREATE TRIGGER trg_validate_financial_row BEFORE INSERT OR UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.validate_financial_row_integrity()',
      tbl
    );
  END LOOP;
END;
$$;

-- Cross-household triggers for joint ownership and restricted grants
CREATE OR REPLACE FUNCTION public.validate_holding_owner_row()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.assert_same_household_fk(NEW.household_id, 'holdings', NEW.holding_id, 'holding_id');
  PERFORM public.assert_same_household_fk(NEW.household_id, 'family_members', NEW.family_member_id, 'family_member_id');
  IF TG_OP = 'INSERT' THEN
    NEW.created_by := COALESCE(auth.uid(), NEW.created_by);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_holding_owner_row ON public.holding_owners;
CREATE TRIGGER trg_validate_holding_owner_row
  BEFORE INSERT OR UPDATE ON public.holding_owners
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_holding_owner_row();

CREATE OR REPLACE FUNCTION public.validate_liability_party_row()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.assert_same_household_fk(NEW.household_id, 'liabilities', NEW.liability_id, 'liability_id');
  PERFORM public.assert_same_household_fk(NEW.household_id, 'family_members', NEW.family_member_id, 'family_member_id');
  IF TG_OP = 'INSERT' THEN
    NEW.created_by := COALESCE(auth.uid(), NEW.created_by);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_liability_party_row ON public.liability_parties;
CREATE TRIGGER trg_validate_liability_party_row
  BEFORE INSERT OR UPDATE ON public.liability_parties
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_liability_party_row();

CREATE OR REPLACE FUNCTION public.validate_restricted_record_grant_row()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_table_name text;
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM public.household_members hm
    WHERE hm.household_id = NEW.household_id
      AND hm.user_id = NEW.user_id
      AND hm.status = 'active'
  ) THEN
    RAISE EXCEPTION 'Restricted grant recipient must be an active member of the record household';
  END IF;

  v_table_name := CASE NEW.record_type
    WHEN 'portfolio_account' THEN 'portfolio_accounts'
    WHEN 'asset' THEN 'assets'
    WHEN 'holding' THEN 'holdings'
    WHEN 'transaction' THEN 'transactions'
    WHEN 'import_batch' THEN 'import_batches'
    WHEN 'liability' THEN 'liabilities'
    WHEN 'goal' THEN 'goals'
    WHEN 'family_document' THEN 'family_documents'
    ELSE NULL
  END;

  PERFORM public.assert_same_household_fk(NEW.household_id, v_table_name, NEW.record_id, 'record_id');

  IF TG_OP = 'INSERT' THEN
    NEW.granted_by := COALESCE(auth.uid(), NEW.granted_by);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_restricted_record_grant_row ON public.restricted_record_grants;
CREATE TRIGGER trg_validate_restricted_record_grant_row
  BEFORE INSERT OR UPDATE ON public.restricted_record_grants
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_restricted_record_grant_row();

-- Deferred Ownership Share Sum (= 100.0000%) Constraint Triggers
CREATE OR REPLACE FUNCTION public.enforce_holding_owners_sum_100()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_holding_id uuid;
  v_parent_exists boolean;
  v_count int;
  v_sum numeric;
BEGIN
  v_holding_id := COALESCE(NEW.holding_id, OLD.holding_id);

  SELECT EXISTS (SELECT 1 FROM public.holdings WHERE id = v_holding_id)
  INTO v_parent_exists;

  -- Skip check if parent holding itself was deleted (CASCADE cleanup)
  IF NOT v_parent_exists THEN
    RETURN NULL;
  END IF;

  SELECT COUNT(*), COALESCE(SUM(ownership_share), 0)
  INTO v_count, v_sum
  FROM public.holding_owners
  WHERE holding_id = v_holding_id;

  IF v_count > 0 AND v_sum <> 100 THEN
    RAISE EXCEPTION 'Joint ownership shares for holding % must sum to 100%% (got % percent)', v_holding_id, v_sum;
  END IF;

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_holding_owners_sum_100 ON public.holding_owners;
CREATE CONSTRAINT TRIGGER trg_enforce_holding_owners_sum_100
  AFTER INSERT OR UPDATE OR DELETE ON public.holding_owners
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_holding_owners_sum_100();

CREATE OR REPLACE FUNCTION public.enforce_liability_parties_sum_100()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_liability_id uuid;
  v_parent_exists boolean;
  v_count int;
  v_sum numeric;
BEGIN
  v_liability_id := COALESCE(NEW.liability_id, OLD.liability_id);

  SELECT EXISTS (SELECT 1 FROM public.liabilities WHERE id = v_liability_id)
  INTO v_parent_exists;

  IF NOT v_parent_exists THEN
    RETURN NULL;
  END IF;

  SELECT COUNT(*), COALESCE(SUM(liability_share), 0)
  INTO v_count, v_sum
  FROM public.liability_parties
  WHERE liability_id = v_liability_id;

  IF v_count > 0 AND v_sum <> 100 THEN
    RAISE EXCEPTION 'Joint liability shares for liability % must sum to 100%% (got % percent)', v_liability_id, v_sum;
  END IF;

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_liability_parties_sum_100 ON public.liability_parties;
CREATE CONSTRAINT TRIGGER trg_enforce_liability_parties_sum_100
  AFTER INSERT OR UPDATE OR DELETE ON public.liability_parties
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_liability_parties_sum_100();

REVOKE ALL ON FUNCTION public.assert_same_household_fk(uuid, text, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_financial_row_integrity() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_holding_owner_row() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_liability_party_row() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_restricted_record_grant_row() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enforce_holding_owners_sum_100() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enforce_liability_parties_sum_100() FROM PUBLIC, anon, authenticated;

-- >>> 20260101000023_household_rls_storage_and_rpcs.sql <<<
-- ==============================================================================
-- WealthNest Phase 18A Part 2 (Phase 4):
-- Non-Recursive Ownership/Privacy RLS, Private Vault Storage Policies,
-- Joint Split RPCs, and Household-Aware Support/Admin RPCs
-- ==============================================================================
-- Implements Approved Product Decisions #8–#14:
--   * Administrators & owners CANNOT automatically view 'owner_only' or
--     'restricted' records belonging to linked family members
--   * Linked members manage their own permitted financial records
--   * Joint ownership visibility & write checks span holding_owners & liability_parties
--   * 'family-vault' Storage bucket migrated from <user_id>/<doc>/<file> to
--     <household_id>/<document_id>/<file> with document-level privacy check
--   * Legacy user_id columns dropped completely from financial & vault tables
--   * Support session RPCs fixed and scoped to active target household visibility
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. Drop Legacy Financial / Vault / Storage RLS Policies & Deprecated Helpers
-- ------------------------------------------------------------------------------
DO $$
DECLARE
  pol record;
BEGIN
  FOR pol IN
    SELECT policyname, tablename
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN (
        'family_members',
        'portfolio_accounts',
        'assets',
        'holdings',
        'transactions',
        'import_batches',
        'asset_valuations',
        'liabilities',
        'liability_balances',
        'asset_liability_links',
        'loan_payments',
        'goals',
        'goal_holding_allocations',
        'family_documents',
        'holding_owners',
        'liability_parties',
        'restricted_record_grants'
      )
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', pol.policyname, pol.tablename);
  END LOOP;
END;
$$;

DROP POLICY IF EXISTS "Household members can read family-vault objects" ON storage.objects;
DROP POLICY IF EXISTS "Household editors can upload family-vault objects" ON storage.objects;
DROP POLICY IF EXISTS "Household editors can update family-vault objects" ON storage.objects;
DROP POLICY IF EXISTS "Household editors can delete family-vault objects" ON storage.objects;

DROP FUNCTION IF EXISTS public.is_same_household(uuid, uuid);
DROP FUNCTION IF EXISTS public.can_edit_household_record(uuid, uuid);

-- Drop legacy user_id columns cleanly now that policies depending on them are removed
DO $$
DECLARE
  tbl text;
  legacy_tables text[] := ARRAY[
    'family_members',
    'portfolio_accounts',
    'assets',
    'holdings',
    'transactions',
    'import_batches',
    'asset_valuations',
    'liabilities',
    'liability_balances',
    'asset_liability_links',
    'loan_payments',
    'goals',
    'goal_holding_allocations',
    'family_documents'
  ];
BEGIN
  FOREACH tbl IN ARRAY legacy_tables LOOP
    EXECUTE format('ALTER TABLE public.%I DROP COLUMN IF EXISTS user_id', tbl);
  END LOOP;
END;
$$;

-- Ensure all public financial tables enforce RLS and block anon completely
DO $$
DECLARE
  tbl text;
  all_fin_tables text[] := ARRAY[
    'family_members',
    'portfolio_accounts',
    'assets',
    'holdings',
    'transactions',
    'import_batches',
    'asset_valuations',
    'liabilities',
    'liability_balances',
    'asset_liability_links',
    'loan_payments',
    'goals',
    'goal_holding_allocations',
    'family_documents',
    'holding_owners',
    'liability_parties',
    'restricted_record_grants'
  ];
BEGIN
  FOREACH tbl IN ARRAY all_fin_tables LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
    EXECUTE format('REVOKE ALL ON TABLE public.%I FROM anon, PUBLIC', tbl);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.%I TO authenticated', tbl);
    EXECUTE format('GRANT ALL ON TABLE public.%I TO service_role', tbl);
  END LOOP;
END;
$$;

-- ------------------------------------------------------------------------------
-- 2. Canonical Ownership & Privacy Evaluation Functions (Non-Recursive)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.try_parse_uuid(p_text text)
RETURNS uuid
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
  IF p_text IS NULL OR length(trim(p_text)) = 0 THEN
    RETURN NULL;
  END IF;
  RETURN trim(p_text)::uuid;
EXCEPTION WHEN OTHERS THEN
  RETURN NULL;
END;
$$;

-- Checks whether p_user_id is the linked person or holds active delegation
CREATE OR REPLACE FUNCTION public.can_act_for_family_member(
  p_household_id uuid,
  p_family_member_id uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_permission text DEFAULT 'view'
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_household_id IS NULL OR p_family_member_id IS NULL OR p_user_id IS NULL THEN false
    WHEN NOT public.is_household_member(p_household_id, p_user_id) THEN false
    WHEN p_permission = 'manage' AND public.get_household_role(p_household_id, p_user_id) = 'viewer' THEN false
    ELSE EXISTS (
      SELECT 1
      FROM public.family_members fm
      WHERE fm.id = p_family_member_id
        AND fm.household_id = p_household_id
        AND (
          fm.linked_user_id = p_user_id
          OR EXISTS (
            SELECT 1
            FROM public.family_member_access fma
            WHERE fma.household_id = p_household_id
              AND fma.family_member_id = fm.id
              AND fma.user_id = p_user_id
              AND (fma.expires_at IS NULL OR fma.expires_at > timezone('utc'::text, now()))
              AND (p_permission = 'view' OR fma.permission = 'manage')
          )
        )
    )
  END;
$$;

-- Helper: checks whether a single family_member entity is unlinked
CREATE OR REPLACE FUNCTION public.is_family_member_unlinked(
  p_household_id uuid,
  p_family_member_id uuid
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT CASE
    WHEN p_family_member_id IS NULL THEN true
    ELSE EXISTS (
      SELECT 1
      FROM public.family_members fm
      WHERE fm.id = p_family_member_id
        AND fm.household_id = p_household_id
        AND fm.linked_user_id IS NULL
    )
  END;
$$;

-- Core visibility + ownership evaluator for standard member-scoped records
CREATE OR REPLACE FUNCTION public.can_access_household_record(
  p_household_id uuid,
  p_record_type text,
  p_record_id uuid,
  p_visibility text,
  p_member_id uuid,
  p_created_by uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_mode text DEFAULT 'view'
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_role text;
  v_perm text := CASE WHEN p_mode = 'edit' THEN 'manage' ELSE 'view' END;
  v_has_explicit_grant boolean;
BEGIN
  IF p_household_id IS NULL OR p_user_id IS NULL THEN
    RETURN false;
  END IF;

  v_role := public.get_household_role(p_household_id, p_user_id);
  IF v_role IS NULL THEN
    RETURN false;
  END IF;

  IF p_mode = 'edit' AND v_role = 'viewer' THEN
    RETURN false;
  END IF;

  IF p_visibility = 'household_shared' THEN
    IF p_mode = 'view' THEN
      RETURN true;
    END IF;
    RETURN v_role IN ('primary_owner', 'admin', 'member');
  END IF;

  -- Check direct member ownership or explicit member delegation
  IF p_member_id IS NOT NULL AND public.can_act_for_family_member(p_household_id, p_member_id, p_user_id, v_perm) THEN
    RETURN true;
  END IF;

  -- Unlinked or unassigned private records remain accessible to their creator only until linked
  IF (p_member_id IS NULL OR public.is_family_member_unlinked(p_household_id, p_member_id))
     AND p_created_by = p_user_id THEN
    RETURN true;
  END IF;

  IF p_visibility = 'restricted' AND p_record_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.restricted_record_grants rrg
      WHERE rrg.household_id = p_household_id
        AND rrg.record_type = p_record_type
        AND rrg.record_id = p_record_id
        AND rrg.user_id = p_user_id
        AND (p_mode = 'view' OR rrg.permission = 'manage')
    ) INTO v_has_explicit_grant;

    RETURN COALESCE(v_has_explicit_grant, false);
  END IF;

  RETURN false;
END;
$$;

-- Holding access evaluator (supports holding_owners joint ownership + parent account privacy)
CREATE OR REPLACE FUNCTION public.can_access_holding_row(
  p_holding_id uuid,
  p_household_id uuid,
  p_visibility text,
  p_member_id uuid,
  p_account_id uuid,
  p_created_by uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_mode text DEFAULT 'view'
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_role text;
  v_perm text := CASE WHEN p_mode = 'edit' THEN 'manage' ELSE 'view' END;
  v_acc public.portfolio_accounts%ROWTYPE;
  v_has_joint_owner boolean;
  v_has_any_linked_joint_owner boolean;
  v_has_explicit_grant boolean;
BEGIN
  IF p_household_id IS NULL OR p_user_id IS NULL THEN
    RETURN false;
  END IF;

  v_role := public.get_household_role(p_household_id, p_user_id);
  IF v_role IS NULL THEN
    RETURN false;
  END IF;

  IF p_mode = 'edit' AND v_role = 'viewer' THEN
    RETURN false;
  END IF;

  -- Respect privacy of parent portfolio_account when assigned
  IF p_account_id IS NOT NULL THEN
    SELECT * INTO v_acc FROM public.portfolio_accounts WHERE id = p_account_id;
    IF v_acc.id IS NOT NULL AND v_acc.visibility IN ('owner_only', 'restricted') THEN
      IF NOT public.can_access_household_record(
        v_acc.household_id,
        'portfolio_account',
        v_acc.id,
        v_acc.visibility,
        v_acc.member_id,
        v_acc.created_by,
        p_user_id,
        p_mode
      ) THEN
        RETURN false;
      END IF;
    END IF;
  END IF;

  IF p_visibility = 'household_shared' THEN
    IF p_mode = 'view' THEN
      RETURN true;
    END IF;
    RETURN v_role IN ('primary_owner', 'admin', 'member');
  END IF;

  -- Direct single-member ownership
  IF p_member_id IS NOT NULL AND public.can_act_for_family_member(p_household_id, p_member_id, p_user_id, v_perm) THEN
    RETURN true;
  END IF;

  -- Joint owners in holding_owners
  IF p_holding_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.holding_owners ho
      WHERE ho.holding_id = p_holding_id
        AND public.can_act_for_family_member(p_household_id, ho.family_member_id, p_user_id, v_perm)
    ) INTO v_has_joint_owner;

    IF v_has_joint_owner THEN
      RETURN true;
    END IF;

    SELECT EXISTS (
      SELECT 1
      FROM public.holding_owners ho
      JOIN public.family_members fm ON fm.id = ho.family_member_id
      WHERE ho.holding_id = p_holding_id
        AND fm.linked_user_id IS NOT NULL
    ) INTO v_has_any_linked_joint_owner;
  ELSE
    v_has_any_linked_joint_owner := false;
  END IF;

  IF NOT COALESCE(v_has_any_linked_joint_owner, false)
     AND (p_member_id IS NULL OR public.is_family_member_unlinked(p_household_id, p_member_id))
     AND p_created_by = p_user_id THEN
    RETURN true;
  END IF;

  IF p_visibility = 'restricted' AND p_holding_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.restricted_record_grants rrg
      WHERE rrg.household_id = p_household_id
        AND rrg.record_type = 'holding'
        AND rrg.record_id = p_holding_id
        AND rrg.user_id = p_user_id
        AND (p_mode = 'view' OR rrg.permission = 'manage')
    ) INTO v_has_explicit_grant;

    RETURN COALESCE(v_has_explicit_grant, false);
  END IF;

  RETURN false;
END;
$$;

-- Transaction access evaluator (respects source/destination account privacy)
CREATE OR REPLACE FUNCTION public.can_access_transaction_row(
  p_tx_id uuid,
  p_household_id uuid,
  p_visibility text,
  p_member_id uuid,
  p_account_id uuid,
  p_destination_account_id uuid,
  p_created_by uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_mode text DEFAULT 'view'
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_acc public.portfolio_accounts%ROWTYPE;
BEGIN
  IF p_account_id IS NOT NULL THEN
    SELECT * INTO v_acc FROM public.portfolio_accounts WHERE id = p_account_id;
    IF v_acc.id IS NOT NULL AND v_acc.visibility IN ('owner_only', 'restricted') THEN
      IF NOT public.can_access_household_record(
        v_acc.household_id, 'portfolio_account', v_acc.id, v_acc.visibility,
        v_acc.member_id, v_acc.created_by, p_user_id, p_mode
      ) THEN
        RETURN false;
      END IF;
    END IF;
  END IF;

  IF p_destination_account_id IS NOT NULL THEN
    SELECT * INTO v_acc FROM public.portfolio_accounts WHERE id = p_destination_account_id;
    IF v_acc.id IS NOT NULL AND v_acc.visibility IN ('owner_only', 'restricted') THEN
      IF NOT public.can_access_household_record(
        v_acc.household_id, 'portfolio_account', v_acc.id, v_acc.visibility,
        v_acc.member_id, v_acc.created_by, p_user_id, p_mode
      ) THEN
        RETURN false;
      END IF;
    END IF;
  END IF;

  RETURN public.can_access_household_record(
    p_household_id,
    'transaction',
    p_tx_id,
    p_visibility,
    p_member_id,
    p_created_by,
    p_user_id,
    p_mode
  );
END;
$$;

-- Liability access evaluator (supports liability_parties joint borrowers + guarantors)
CREATE OR REPLACE FUNCTION public.can_access_liability_row(
  p_liability_id uuid,
  p_household_id uuid,
  p_visibility text,
  p_member_id uuid,
  p_created_by uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_mode text DEFAULT 'view'
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_role text;
  v_perm text := CASE WHEN p_mode = 'edit' THEN 'manage' ELSE 'view' END;
  v_has_party_access boolean;
  v_has_any_linked_party boolean;
  v_has_explicit_grant boolean;
BEGIN
  IF p_household_id IS NULL OR p_user_id IS NULL THEN
    RETURN false;
  END IF;

  v_role := public.get_household_role(p_household_id, p_user_id);
  IF v_role IS NULL THEN
    RETURN false;
  END IF;

  IF p_mode = 'edit' AND v_role = 'viewer' THEN
    RETURN false;
  END IF;

  IF p_visibility = 'household_shared' THEN
    IF p_mode = 'view' THEN
      RETURN true;
    END IF;
    RETURN v_role IN ('primary_owner', 'admin', 'member');
  END IF;

  IF p_member_id IS NOT NULL AND public.can_act_for_family_member(p_household_id, p_member_id, p_user_id, v_perm) THEN
    RETURN true;
  END IF;

  IF p_liability_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.liability_parties lp
      WHERE lp.liability_id = p_liability_id
        AND (p_mode = 'view' OR lp.party_role IN ('primary_borrower', 'co_borrower'))
        AND public.can_act_for_family_member(p_household_id, lp.family_member_id, p_user_id, v_perm)
    ) INTO v_has_party_access;

    IF v_has_party_access THEN
      RETURN true;
    END IF;

    SELECT EXISTS (
      SELECT 1
      FROM public.liability_parties lp
      JOIN public.family_members fm ON fm.id = lp.family_member_id
      WHERE lp.liability_id = p_liability_id
        AND fm.linked_user_id IS NOT NULL
    ) INTO v_has_any_linked_party;
  ELSE
    v_has_any_linked_party := false;
  END IF;

  IF NOT COALESCE(v_has_any_linked_party, false)
     AND (p_member_id IS NULL OR public.is_family_member_unlinked(p_household_id, p_member_id))
     AND p_created_by = p_user_id THEN
    RETURN true;
  END IF;

  IF p_visibility = 'restricted' AND p_liability_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.restricted_record_grants rrg
      WHERE rrg.household_id = p_household_id
        AND rrg.record_type = 'liability'
        AND rrg.record_id = p_liability_id
        AND rrg.user_id = p_user_id
        AND (p_mode = 'view' OR rrg.permission = 'manage')
    ) INTO v_has_explicit_grant;

    RETURN COALESCE(v_has_explicit_grant, false);
  END IF;

  RETURN false;
END;
$$;

-- INSERT guard preventing callers from creating private records impersonating
-- another linked user without explicit delegation
CREATE OR REPLACE FUNCTION public.can_insert_household_record(
  p_household_id uuid,
  p_visibility text,
  p_member_id uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_account_id uuid DEFAULT NULL,
  p_destination_account_id uuid DEFAULT NULL
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_acc public.portfolio_accounts%ROWTYPE;
BEGIN
  IF NOT public.can_edit_household_content(p_household_id, p_user_id) THEN
    RETURN false;
  END IF;

  -- Never attach rows to a private portfolio_account the caller cannot edit
  IF p_account_id IS NOT NULL THEN
    SELECT * INTO v_acc FROM public.portfolio_accounts WHERE id = p_account_id;
    IF v_acc.id IS NULL OR v_acc.household_id IS DISTINCT FROM p_household_id THEN
      RETURN false;
    END IF;
    IF v_acc.visibility IN ('owner_only', 'restricted') THEN
      IF NOT public.can_access_household_record(
        v_acc.household_id, 'portfolio_account', v_acc.id, v_acc.visibility,
        v_acc.member_id, v_acc.created_by, p_user_id, 'edit'
      ) THEN
        RETURN false;
      END IF;
    END IF;
  END IF;

  IF p_destination_account_id IS NOT NULL THEN
    SELECT * INTO v_acc FROM public.portfolio_accounts WHERE id = p_destination_account_id;
    IF v_acc.id IS NULL OR v_acc.household_id IS DISTINCT FROM p_household_id THEN
      RETURN false;
    END IF;
    IF v_acc.visibility IN ('owner_only', 'restricted') THEN
      IF NOT public.can_access_household_record(
        v_acc.household_id, 'portfolio_account', v_acc.id, v_acc.visibility,
        v_acc.member_id, v_acc.created_by, p_user_id, 'edit'
      ) THEN
        RETURN false;
      END IF;
    END IF;
  END IF;

  IF p_visibility = 'household_shared' THEN
    RETURN true;
  END IF;

  IF p_member_id IS NULL OR public.is_family_member_unlinked(p_household_id, p_member_id) THEN
    RETURN true;
  END IF;

  RETURN public.can_act_for_family_member(p_household_id, p_member_id, p_user_id, 'manage');
END;
$$;

-- Wrapper lookup functions for child tables & Storage policies
CREATE OR REPLACE FUNCTION public.can_access_asset(
  p_asset_id uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_mode text DEFAULT 'view'
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE((
    SELECT public.can_access_household_record(
      a.household_id, 'asset', a.id, a.visibility, NULL, a.created_by, p_user_id, p_mode
    )
    FROM public.assets a
    WHERE a.id = p_asset_id
  ), false);
$$;

CREATE OR REPLACE FUNCTION public.can_access_holding(
  p_holding_id uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_mode text DEFAULT 'view'
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE((
    SELECT public.can_access_holding_row(
      h.id, h.household_id, h.visibility, h.member_id, h.account_id, h.created_by, p_user_id, p_mode
    )
    FROM public.holdings h
    WHERE h.id = p_holding_id
  ), false);
$$;

CREATE OR REPLACE FUNCTION public.can_access_liability(
  p_liability_id uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_mode text DEFAULT 'view'
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE((
    SELECT public.can_access_liability_row(
      l.id, l.household_id, l.visibility, l.member_id, l.created_by, p_user_id, p_mode
    )
    FROM public.liabilities l
    WHERE l.id = p_liability_id
  ), false);
$$;

CREATE OR REPLACE FUNCTION public.can_access_goal(
  p_goal_id uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_mode text DEFAULT 'view'
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE((
    SELECT public.can_access_household_record(
      g.household_id, 'goal', g.id, g.visibility, g.member_id, g.created_by, p_user_id, p_mode
    )
    FROM public.goals g
    WHERE g.id = p_goal_id
  ), false);
$$;

CREATE OR REPLACE FUNCTION public.can_access_family_document(
  p_document_id uuid,
  p_user_id uuid DEFAULT auth.uid(),
  p_mode text DEFAULT 'view'
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE((
    SELECT public.can_access_household_record(
      d.household_id, 'family_document', d.id, d.visibility, d.member_id, d.created_by, p_user_id, p_mode
    )
    FROM public.family_documents d
    WHERE d.id = p_document_id
  ), false);
$$;

-- Checks whether caller is allowed to manage grants on a restricted record
CREATE OR REPLACE FUNCTION public.can_manage_restricted_record(
  p_household_id uuid,
  p_record_type text,
  p_record_id uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
BEGIN
  IF p_user_id IS NULL OR NOT public.is_household_member(p_household_id, p_user_id) THEN
    RETURN false;
  END IF;

  IF p_record_type = 'holding' THEN
    RETURN public.can_access_holding(p_record_id, p_user_id, 'edit');
  ELSIF p_record_type = 'liability' THEN
    RETURN public.can_access_liability(p_record_id, p_user_id, 'edit');
  ELSIF p_record_type = 'asset' THEN
    RETURN public.can_access_asset(p_record_id, p_user_id, 'edit');
  ELSIF p_record_type = 'goal' THEN
    RETURN public.can_access_goal(p_record_id, p_user_id, 'edit');
  ELSIF p_record_type = 'family_document' THEN
    RETURN public.can_access_family_document(p_record_id, p_user_id, 'edit');
  ELSIF p_record_type = 'portfolio_account' THEN
    RETURN COALESCE((
      SELECT public.can_access_household_record(
        pa.household_id, 'portfolio_account', pa.id, pa.visibility, pa.member_id, pa.created_by, p_user_id, 'edit'
      )
      FROM public.portfolio_accounts pa WHERE pa.id = p_record_id AND pa.household_id = p_household_id
    ), false);
  ELSIF p_record_type = 'transaction' THEN
    RETURN COALESCE((
      SELECT public.can_access_transaction_row(
        tr.id, tr.household_id, tr.visibility, tr.member_id, tr.account_id, tr.destination_account_id, tr.created_by, p_user_id, 'edit'
      )
      FROM public.transactions tr WHERE tr.id = p_record_id AND tr.household_id = p_household_id
    ), false);
  ELSIF p_record_type = 'import_batch' THEN
    RETURN COALESCE((
      SELECT public.can_access_household_record(
        ib.household_id, 'import_batch', ib.id, ib.visibility, ib.member_id, ib.created_by, p_user_id, 'edit'
      )
      FROM public.import_batches ib WHERE ib.id = p_record_id AND ib.household_id = p_household_id
    ), false);
  END IF;

  RETURN false;
END;
$$;

-- ------------------------------------------------------------------------------
-- 3. RLS Policies on All 14 Financial/Vault Tables + Ownership & Grant Tables
-- ------------------------------------------------------------------------------

-- 3.1 family_members
CREATE POLICY "Household members view family entities"
  ON public.family_members FOR SELECT
  USING (public.is_household_member(household_id, auth.uid()));

CREATE POLICY "Household editors add unlinked or self family entities"
  ON public.family_members FOR INSERT
  WITH CHECK (
    public.can_edit_household_content(household_id, auth.uid())
    AND (linked_user_id IS NULL OR linked_user_id = auth.uid())
    AND (
      public.is_household_admin_or_owner(household_id, auth.uid())
      OR linked_user_id = auth.uid()
      OR entity_type IN ('huf', 'minor', 'individual')
    )
  );

CREATE POLICY "Linked member or admin for unlinked entity can update family entity"
  ON public.family_members FOR UPDATE
  USING (
    public.is_household_member(household_id, auth.uid())
    AND (
      linked_user_id = auth.uid()
      OR (
        linked_user_id IS NULL
        AND public.can_edit_household_content(household_id, auth.uid())
      )
    )
  )
  WITH CHECK (
    public.is_household_member(household_id, auth.uid())
    AND (
      linked_user_id = auth.uid()
      OR (
        linked_user_id IS NULL
        AND public.can_edit_household_content(household_id, auth.uid())
      )
    )
  );

CREATE POLICY "Owners or admins can delete unlinked family entities"
  ON public.family_members FOR DELETE
  USING (
    linked_user_id IS NULL
    AND public.is_household_admin_or_owner(household_id, auth.uid())
  );

-- 3.2 portfolio_accounts
CREATE POLICY "Permitted members view portfolio accounts"
  ON public.portfolio_accounts FOR SELECT
  USING (public.can_access_household_record(household_id, 'portfolio_account', id, visibility, member_id, created_by, auth.uid(), 'view'));

CREATE POLICY "Permitted editors insert portfolio accounts"
  ON public.portfolio_accounts FOR INSERT
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid()));

CREATE POLICY "Permitted editors update portfolio accounts"
  ON public.portfolio_accounts FOR UPDATE
  USING (public.can_access_household_record(household_id, 'portfolio_account', id, visibility, member_id, created_by, auth.uid(), 'edit'))
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid()));

CREATE POLICY "Permitted editors delete portfolio accounts"
  ON public.portfolio_accounts FOR DELETE
  USING (public.can_access_household_record(household_id, 'portfolio_account', id, visibility, member_id, created_by, auth.uid(), 'edit'));

-- 3.3 assets
CREATE POLICY "Permitted members view assets"
  ON public.assets FOR SELECT
  USING (public.can_access_household_record(household_id, 'asset', id, visibility, NULL, created_by, auth.uid(), 'view'));

CREATE POLICY "Permitted editors insert assets"
  ON public.assets FOR INSERT
  WITH CHECK (public.can_insert_household_record(household_id, visibility, NULL, auth.uid()));

CREATE POLICY "Permitted editors update assets"
  ON public.assets FOR UPDATE
  USING (public.can_access_household_record(household_id, 'asset', id, visibility, NULL, created_by, auth.uid(), 'edit'))
  WITH CHECK (public.can_insert_household_record(household_id, visibility, NULL, auth.uid()));

CREATE POLICY "Permitted editors delete assets"
  ON public.assets FOR DELETE
  USING (public.can_access_household_record(household_id, 'asset', id, visibility, NULL, created_by, auth.uid(), 'edit'));

-- 3.4 holdings
CREATE POLICY "Permitted members view holdings"
  ON public.holdings FOR SELECT
  USING (public.can_access_holding_row(id, household_id, visibility, member_id, account_id, created_by, auth.uid(), 'view'));

CREATE POLICY "Permitted editors insert holdings"
  ON public.holdings FOR INSERT
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid(), account_id));

CREATE POLICY "Permitted editors update holdings"
  ON public.holdings FOR UPDATE
  USING (public.can_access_holding_row(id, household_id, visibility, member_id, account_id, created_by, auth.uid(), 'edit'))
  WITH CHECK (public.can_access_holding_row(id, household_id, visibility, member_id, account_id, created_by, auth.uid(), 'edit'));

CREATE POLICY "Permitted editors delete holdings"
  ON public.holdings FOR DELETE
  USING (public.can_access_holding_row(id, household_id, visibility, member_id, account_id, created_by, auth.uid(), 'edit'));

-- 3.5 transactions
CREATE POLICY "Permitted members view transactions"
  ON public.transactions FOR SELECT
  USING (public.can_access_transaction_row(id, household_id, visibility, member_id, account_id, destination_account_id, created_by, auth.uid(), 'view'));

CREATE POLICY "Permitted editors insert transactions"
  ON public.transactions FOR INSERT
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid(), account_id, destination_account_id));

CREATE POLICY "Permitted editors update transactions"
  ON public.transactions FOR UPDATE
  USING (public.can_access_transaction_row(id, household_id, visibility, member_id, account_id, destination_account_id, created_by, auth.uid(), 'edit'))
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid(), account_id, destination_account_id));

CREATE POLICY "Permitted editors delete transactions"
  ON public.transactions FOR DELETE
  USING (public.can_access_transaction_row(id, household_id, visibility, member_id, account_id, destination_account_id, created_by, auth.uid(), 'edit'));

-- 3.6 import_batches
CREATE POLICY "Permitted members view import batches"
  ON public.import_batches FOR SELECT
  USING (public.can_access_household_record(household_id, 'import_batch', id, visibility, member_id, created_by, auth.uid(), 'view'));

CREATE POLICY "Permitted editors insert import batches"
  ON public.import_batches FOR INSERT
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid()));

CREATE POLICY "Permitted editors update import batches"
  ON public.import_batches FOR UPDATE
  USING (public.can_access_household_record(household_id, 'import_batch', id, visibility, member_id, created_by, auth.uid(), 'edit'))
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid()));

CREATE POLICY "Permitted editors delete import batches"
  ON public.import_batches FOR DELETE
  USING (public.can_access_household_record(household_id, 'import_batch', id, visibility, member_id, created_by, auth.uid(), 'edit'));

-- 3.7 asset_valuations (inherits parent asset visibility & edit rules)
CREATE POLICY "Permitted members view asset valuations"
  ON public.asset_valuations FOR SELECT
  USING (public.is_household_member(household_id, auth.uid()) AND public.can_access_asset(asset_id, auth.uid(), 'view'));

CREATE POLICY "Permitted editors write asset valuations"
  ON public.asset_valuations FOR ALL
  USING (public.can_edit_household_content(household_id, auth.uid()) AND public.can_access_asset(asset_id, auth.uid(), 'edit'))
  WITH CHECK (public.can_edit_household_content(household_id, auth.uid()) AND public.can_access_asset(asset_id, auth.uid(), 'edit'));

-- 3.8 liabilities
CREATE POLICY "Permitted members view liabilities"
  ON public.liabilities FOR SELECT
  USING (public.can_access_liability_row(id, household_id, visibility, member_id, created_by, auth.uid(), 'view'));

CREATE POLICY "Permitted editors insert liabilities"
  ON public.liabilities FOR INSERT
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid()));

CREATE POLICY "Permitted editors update liabilities"
  ON public.liabilities FOR UPDATE
  USING (public.can_access_liability_row(id, household_id, visibility, member_id, created_by, auth.uid(), 'edit'))
  WITH CHECK (public.can_access_liability_row(id, household_id, visibility, member_id, created_by, auth.uid(), 'edit'));

CREATE POLICY "Permitted editors delete liabilities"
  ON public.liabilities FOR DELETE
  USING (public.can_access_liability_row(id, household_id, visibility, member_id, created_by, auth.uid(), 'edit'));

-- 3.9 liability_balances
CREATE POLICY "Permitted members view liability balances"
  ON public.liability_balances FOR SELECT
  USING (public.is_household_member(household_id, auth.uid()) AND public.can_access_liability(liability_id, auth.uid(), 'view'));

CREATE POLICY "Permitted editors write liability balances"
  ON public.liability_balances FOR ALL
  USING (public.can_edit_household_content(household_id, auth.uid()) AND public.can_access_liability(liability_id, auth.uid(), 'edit'))
  WITH CHECK (public.can_edit_household_content(household_id, auth.uid()) AND public.can_access_liability(liability_id, auth.uid(), 'edit'));

-- 3.10 asset_liability_links
CREATE POLICY "Permitted members view asset liability links"
  ON public.asset_liability_links FOR SELECT
  USING (
    public.is_household_member(household_id, auth.uid())
    AND public.can_access_asset(asset_id, auth.uid(), 'view')
    AND public.can_access_liability(liability_id, auth.uid(), 'view')
  );

CREATE POLICY "Permitted editors write asset liability links"
  ON public.asset_liability_links FOR ALL
  USING (
    public.can_edit_household_content(household_id, auth.uid())
    AND public.can_access_asset(asset_id, auth.uid(), 'edit')
    AND public.can_access_liability(liability_id, auth.uid(), 'edit')
  )
  WITH CHECK (
    public.can_edit_household_content(household_id, auth.uid())
    AND public.can_access_asset(asset_id, auth.uid(), 'edit')
    AND public.can_access_liability(liability_id, auth.uid(), 'edit')
  );

-- 3.11 loan_payments
CREATE POLICY "Permitted members view loan payments"
  ON public.loan_payments FOR SELECT
  USING (public.is_household_member(household_id, auth.uid()) AND public.can_access_liability(liability_id, auth.uid(), 'view'));

CREATE POLICY "Permitted editors write loan payments"
  ON public.loan_payments FOR ALL
  USING (public.can_edit_household_content(household_id, auth.uid()) AND public.can_access_liability(liability_id, auth.uid(), 'edit'))
  WITH CHECK (public.can_edit_household_content(household_id, auth.uid()) AND public.can_access_liability(liability_id, auth.uid(), 'edit'));

-- 3.12 goals
CREATE POLICY "Permitted members view goals"
  ON public.goals FOR SELECT
  USING (public.can_access_household_record(household_id, 'goal', id, visibility, member_id, created_by, auth.uid(), 'view'));

CREATE POLICY "Permitted editors insert goals"
  ON public.goals FOR INSERT
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid()));

CREATE POLICY "Permitted editors update goals"
  ON public.goals FOR UPDATE
  USING (public.can_access_household_record(household_id, 'goal', id, visibility, member_id, created_by, auth.uid(), 'edit'))
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid()));

CREATE POLICY "Permitted editors delete goals"
  ON public.goals FOR DELETE
  USING (public.can_access_household_record(household_id, 'goal', id, visibility, member_id, created_by, auth.uid(), 'edit'));

-- 3.13 goal_holding_allocations
CREATE POLICY "Permitted members view goal allocations"
  ON public.goal_holding_allocations FOR SELECT
  USING (
    public.is_household_member(household_id, auth.uid())
    AND public.can_access_goal(goal_id, auth.uid(), 'view')
    AND public.can_access_holding(holding_id, auth.uid(), 'view')
  );

CREATE POLICY "Permitted editors write goal allocations"
  ON public.goal_holding_allocations FOR ALL
  USING (
    public.can_edit_household_content(household_id, auth.uid())
    AND public.can_access_goal(goal_id, auth.uid(), 'edit')
    AND public.can_access_holding(holding_id, auth.uid(), 'view')
  )
  WITH CHECK (
    public.can_edit_household_content(household_id, auth.uid())
    AND public.can_access_goal(goal_id, auth.uid(), 'edit')
    AND public.can_access_holding(holding_id, auth.uid(), 'view')
  );

-- 3.14 family_documents
CREATE POLICY "Permitted members view family documents"
  ON public.family_documents FOR SELECT
  USING (public.can_access_household_record(household_id, 'family_document', id, visibility, member_id, created_by, auth.uid(), 'view'));

CREATE POLICY "Permitted editors insert family documents"
  ON public.family_documents FOR INSERT
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid()));

CREATE POLICY "Permitted editors update family documents"
  ON public.family_documents FOR UPDATE
  USING (public.can_access_household_record(household_id, 'family_document', id, visibility, member_id, created_by, auth.uid(), 'edit'))
  WITH CHECK (public.can_insert_household_record(household_id, visibility, member_id, auth.uid()));

CREATE POLICY "Permitted editors delete family documents"
  ON public.family_documents FOR DELETE
  USING (public.can_access_household_record(household_id, 'family_document', id, visibility, member_id, created_by, auth.uid(), 'edit'));

-- 3.15 holding_owners
CREATE POLICY "Permitted members view holding owners"
  ON public.holding_owners FOR SELECT
  USING (public.is_household_member(household_id, auth.uid()) AND public.can_access_holding(holding_id, auth.uid(), 'view'));

CREATE POLICY "Permitted editors manage holding owners"
  ON public.holding_owners FOR ALL
  USING (public.can_edit_household_content(household_id, auth.uid()) AND public.can_access_holding(holding_id, auth.uid(), 'edit'))
  WITH CHECK (public.can_edit_household_content(household_id, auth.uid()) AND public.can_access_holding(holding_id, auth.uid(), 'edit'));

-- 3.16 liability_parties
CREATE POLICY "Permitted members view liability parties"
  ON public.liability_parties FOR SELECT
  USING (public.is_household_member(household_id, auth.uid()) AND public.can_access_liability(liability_id, auth.uid(), 'view'));

CREATE POLICY "Permitted editors manage liability parties"
  ON public.liability_parties FOR ALL
  USING (public.can_edit_household_content(household_id, auth.uid()) AND public.can_access_liability(liability_id, auth.uid(), 'edit'))
  WITH CHECK (public.can_edit_household_content(household_id, auth.uid()) AND public.can_access_liability(liability_id, auth.uid(), 'edit'));

-- 3.17 restricted_record_grants (strictly record owner / explicit manager, never arbitrary admins)
CREATE POLICY "Restricted grantees and record owners view grants"
  ON public.restricted_record_grants FOR SELECT
  USING (
    public.is_household_member(household_id, auth.uid())
    AND (
      user_id = auth.uid()
      OR public.can_manage_restricted_record(household_id, record_type, record_id, auth.uid())
    )
  );

CREATE POLICY "Record owners manage restricted grants"
  ON public.restricted_record_grants FOR ALL
  USING (public.can_manage_restricted_record(household_id, record_type, record_id, auth.uid()))
  WITH CHECK (public.can_manage_restricted_record(household_id, record_type, record_id, auth.uid()));

-- ------------------------------------------------------------------------------
-- 4. Private Storage Policies for 'family-vault' (<household_id>/<doc_id>/<file>)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.can_read_vault_storage_object(
  p_name text,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.family_documents d
    WHERE d.household_id = public.try_parse_uuid((storage.foldername(p_name))[1])
      AND d.id = public.try_parse_uuid((storage.foldername(p_name))[2])
      AND d.storage_path = p_name
      AND public.can_access_family_document(d.id, p_user_id, 'view')
  );
$$;

CREATE OR REPLACE FUNCTION public.can_write_vault_storage_object(
  p_name text,
  p_owner uuid,
  p_user_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT CASE
    WHEN public.try_parse_uuid((storage.foldername(p_name))[1]) IS NULL
      OR public.try_parse_uuid((storage.foldername(p_name))[2]) IS NULL THEN false
    WHEN EXISTS (
      SELECT 1
      FROM public.family_documents d
      WHERE d.household_id = public.try_parse_uuid((storage.foldername(p_name))[1])
        AND d.id = public.try_parse_uuid((storage.foldername(p_name))[2])
        AND d.storage_path = p_name
    ) THEN EXISTS (
      SELECT 1
      FROM public.family_documents d
      WHERE d.household_id = public.try_parse_uuid((storage.foldername(p_name))[1])
        AND d.id = public.try_parse_uuid((storage.foldername(p_name))[2])
        AND d.storage_path = p_name
        AND public.can_access_family_document(d.id, p_user_id, 'edit')
    )
    -- Allow uploader rollback cleanup only if metadata insert hasn't committed
    ELSE p_owner = p_user_id
      AND public.can_edit_household_content(public.try_parse_uuid((storage.foldername(p_name))[1]), p_user_id)
  END;
$$;

CREATE POLICY "Permitted household members read family-vault objects"
  ON storage.objects FOR SELECT
  USING (
    bucket_id = 'family-vault'
    AND public.can_read_vault_storage_object(name, auth.uid())
  );

CREATE POLICY "Household editors upload family-vault objects"
  ON storage.objects FOR INSERT
  WITH CHECK (
    bucket_id = 'family-vault'
    AND array_length(storage.foldername(name), 1) >= 2
    AND public.try_parse_uuid((storage.foldername(name))[2]) IS NOT NULL
    AND public.can_edit_household_content(public.try_parse_uuid((storage.foldername(name))[1]), auth.uid())
  );

CREATE POLICY "Permitted editors update family-vault objects"
  ON storage.objects FOR UPDATE
  USING (
    bucket_id = 'family-vault'
    AND public.can_write_vault_storage_object(name, owner, auth.uid())
  );

CREATE POLICY "Permitted editors delete family-vault objects"
  ON storage.objects FOR DELETE
  USING (
    bucket_id = 'family-vault'
    AND public.can_write_vault_storage_object(name, owner, auth.uid())
  );

-- ------------------------------------------------------------------------------
-- 5. Transactional Joint Ownership & Split RPCs (Atomic SUM = 100%)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_holding_owners(
  p_holding_id uuid,
  p_owners jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_household_id uuid;
  v_item jsonb;
  v_member_id uuid;
  v_share numeric(7, 4);
  v_is_primary boolean;
  v_primary_member_id uuid;
  v_total_share numeric := 0;
  v_count int := 0;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT household_id INTO v_household_id
  FROM public.holdings
  WHERE id = p_holding_id
  FOR UPDATE;

  IF v_household_id IS NULL THEN
    RAISE EXCEPTION 'Holding not found';
  END IF;

  IF NOT public.can_access_holding(p_holding_id, v_caller_id, 'edit') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient permissions to update holding ownership';
  END IF;

  IF p_owners IS NULL OR jsonb_typeof(p_owners) <> 'array' OR jsonb_array_length(p_owners) = 0 THEN
    RAISE EXCEPTION 'At least one holding owner with 100%% total share is required';
  END IF;

  DELETE FROM public.holding_owners WHERE holding_id = p_holding_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_owners) LOOP
    v_member_id := (v_item->>'family_member_id')::uuid;
    v_share := (v_item->>'ownership_share')::numeric(7, 4);
    v_is_primary := COALESCE((v_item->>'is_primary_owner')::boolean, false);

    PERFORM public.assert_same_household_fk(v_household_id, 'family_members', v_member_id, 'family_member_id');

    INSERT INTO public.holding_owners (
      household_id, holding_id, family_member_id, ownership_share, is_primary_owner, created_by
    ) VALUES (
      v_household_id, p_holding_id, v_member_id, v_share, v_is_primary, v_caller_id
    );

    IF v_is_primary OR v_primary_member_id IS NULL THEN
      v_primary_member_id := v_member_id;
    END IF;

    v_total_share := v_total_share + v_share;
    v_count := v_count + 1;
  END LOOP;

  IF v_total_share <> 100 THEN
    RAISE EXCEPTION 'Joint ownership shares must sum to 100%% (got % percent)', v_total_share;
  END IF;

  UPDATE public.holdings
  SET member_id = v_primary_member_id,
      updated_by = v_caller_id,
      updated_at = timezone('utc'::text, now())
  WHERE id = p_holding_id;

  RETURN jsonb_build_object(
    'success', true,
    'holding_id', p_holding_id,
    'owner_count', v_count,
    'primary_member_id', v_primary_member_id
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.set_liability_parties(
  p_liability_id uuid,
  p_parties jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_household_id uuid;
  v_item jsonb;
  v_member_id uuid;
  v_role text;
  v_share numeric(7, 4);
  v_primary_member_id uuid;
  v_total_share numeric := 0;
  v_count int := 0;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT household_id INTO v_household_id
  FROM public.liabilities
  WHERE id = p_liability_id
  FOR UPDATE;

  IF v_household_id IS NULL THEN
    RAISE EXCEPTION 'Liability not found';
  END IF;

  IF NOT public.can_access_liability(p_liability_id, v_caller_id, 'edit') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient permissions to update liability borrowers';
  END IF;

  IF p_parties IS NULL OR jsonb_typeof(p_parties) <> 'array' OR jsonb_array_length(p_parties) = 0 THEN
    RAISE EXCEPTION 'At least one liability party with 100%% total share is required';
  END IF;

  DELETE FROM public.liability_parties WHERE liability_id = p_liability_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_parties) LOOP
    v_member_id := (v_item->>'family_member_id')::uuid;
    v_role := COALESCE(v_item->>'party_role', 'co_borrower');
    v_share := (v_item->>'liability_share')::numeric(7, 4);

    PERFORM public.assert_same_household_fk(v_household_id, 'family_members', v_member_id, 'family_member_id');

    INSERT INTO public.liability_parties (
      household_id, liability_id, family_member_id, party_role, liability_share, created_by
    ) VALUES (
      v_household_id, p_liability_id, v_member_id, v_role, v_share, v_caller_id
    );

    IF v_role = 'primary_borrower' OR v_primary_member_id IS NULL THEN
      v_primary_member_id := v_member_id;
    END IF;

    v_total_share := v_total_share + v_share;
    v_count := v_count + 1;
  END LOOP;

  IF v_total_share <> 100 THEN
    RAISE EXCEPTION 'Joint liability shares must sum to 100%% (got % percent)', v_total_share;
  END IF;

  UPDATE public.liabilities
  SET member_id = v_primary_member_id,
      updated_by = v_caller_id,
      updated_at = timezone('utc'::text, now())
  WHERE id = p_liability_id;

  RETURN jsonb_build_object(
    'success', true,
    'liability_id', p_liability_id,
    'party_count', v_count,
    'primary_member_id', v_primary_member_id
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 6. Upgrade Admin & Privacy-Respecting Support Impersonation RPCs (000009 / 000010)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_get_users(
  p_page int DEFAULT 1,
  p_limit int DEFAULT 20,
  p_search text DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_role text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offset int;
  v_total int;
  v_users jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_limit, 1);

  SELECT COUNT(DISTINCT u.id) INTO v_total
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  LEFT JOIN public.user_access_status s ON s.user_id = u.id
  LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
  WHERE (p_search IS NULL OR p_search = '' OR u.email ILIKE '%' || p_search || '%' OR p.display_name ILIKE '%' || p_search || '%')
    AND (p_status IS NULL OR p_status = '' OR COALESCE(s.status, 'active') = p_status)
    AND (p_role IS NULL OR p_role = '' OR r.role = p_role);

  SELECT jsonb_agg(row_to_json(t)) INTO v_users
  FROM (
    SELECT
      u.id,
      u.email,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS display_name,
      COALESCE(s.status, 'active') AS status,
      s.reason_code,
      s.reason_details,
      r.role AS platform_role,
      u.created_at,
      u.last_sign_in_at,
      (SELECT COUNT(*) FROM public.household_members hm WHERE hm.user_id = u.id AND hm.status = 'active') AS household_count
    FROM auth.users u
    LEFT JOIN public.profiles p ON p.id = u.id
    LEFT JOIN public.user_access_status s ON s.user_id = u.id
    LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
    WHERE (p_search IS NULL OR p_search = '' OR u.email ILIKE '%' || p_search || '%' OR p.display_name ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR p_status = '' OR COALESCE(s.status, 'active') = p_status)
      AND (p_role IS NULL OR p_role = '' OR r.role = p_role)
    ORDER BY u.created_at DESC
    LIMIT p_limit OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'users', COALESCE(v_users, '[]'::jsonb),
    'total', v_total,
    'page', p_page,
    'limit', p_limit
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_user_detail(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user jsonb;
  v_households jsonb;
  v_audit_history jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  SELECT jsonb_build_object(
    'id', u.id,
    'email', u.email,
    'display_name', COALESCE(p.display_name, split_part(u.email, '@', 1)),
    'default_currency', p.default_currency,
    'status', COALESCE(s.status, 'active'),
    'reason_code', s.reason_code,
    'reason_details', s.reason_details,
    'status_updated_at', s.updated_at,
    'platform_role', r.role,
    'role_granted_at', r.granted_at,
    'created_at', u.created_at,
    'last_sign_in_at', u.last_sign_in_at
  ) INTO v_user
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  LEFT JOIN public.user_access_status s ON s.user_id = u.id
  LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
  WHERE u.id = p_user_id;

  IF v_user IS NULL THEN
    RAISE EXCEPTION 'User not found';
  END IF;

  SELECT jsonb_agg(row_to_json(h_row)) INTO v_households
  FROM (
    SELECT
      h.id,
      h.name,
      hm.household_role,
      hm.status,
      hm.joined_at,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id AND m.status = 'active') AS total_members
    FROM public.household_members hm
    JOIN public.households h ON h.id = hm.household_id
    WHERE hm.user_id = p_user_id
  ) h_row;

  SELECT jsonb_agg(row_to_json(a_row)) INTO v_audit_history
  FROM (
    SELECT
      a.id,
      a.action,
      a.outcome,
      a.reason_code,
      a.created_at,
      a.safe_metadata,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS actor_name
    FROM public.admin_audit_logs a
    LEFT JOIN auth.users u ON u.id = a.actor_user_id
    LEFT JOIN public.profiles p ON p.id = a.actor_user_id
    WHERE a.target_user_id = p_user_id
    ORDER BY a.created_at DESC
    LIMIT 20
  ) a_row;

  RETURN jsonb_build_object(
    'user', v_user,
    'households', COALESCE(v_households, '[]'::jsonb),
    'recent_audits', COALESCE(v_audit_history, '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_households(
  p_page int DEFAULT 1,
  p_limit int DEFAULT 20,
  p_search text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offset int;
  v_total int;
  v_households jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_limit, 1);

  SELECT COUNT(*) INTO v_total
  FROM public.households h
  WHERE (p_search IS NULL OR p_search = '' OR h.name ILIKE '%' || p_search || '%');

  SELECT jsonb_agg(row_to_json(t)) INTO v_households
  FROM (
    SELECT
      h.id,
      h.name,
      h.created_at,
      COALESCE(p_own.display_name, split_part(u_own.email, '@', 1), p.display_name, split_part(u.email, '@', 1)) AS created_by_name,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id AND m.status = 'active') AS member_count
    FROM public.households h
    LEFT JOIN auth.users u ON u.id = h.created_by
    LEFT JOIN public.profiles p ON p.id = h.created_by
    LEFT JOIN public.household_members hm_own ON hm_own.household_id = h.id AND hm_own.household_role = 'primary_owner' AND hm_own.status = 'active'
    LEFT JOIN auth.users u_own ON u_own.id = hm_own.user_id
    LEFT JOIN public.profiles p_own ON p_own.id = hm_own.user_id
    WHERE (p_search IS NULL OR p_search = '' OR h.name ILIKE '%' || p_search || '%')
    ORDER BY h.created_at DESC
    LIMIT p_limit OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'households', COALESCE(v_households, '[]'::jsonb),
    'total', v_total,
    'page', p_page,
    'limit', p_limit
  );
END;
$$;

-- Support Session Read-Only Procedures (Household + Target Privacy Scoped)
CREATE OR REPLACE FUNCTION public.support_get_user_portfolio(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target_user_id uuid;
  v_holdings jsonb;
BEGIN
  v_target_user_id := public.validate_support_session(p_session_id);

  SELECT jsonb_agg(row_to_json(t)) INTO v_holdings
  FROM (
    SELECT
      h.id,
      h.household_id,
      h.asset_id,
      a.name AS asset_name,
      a.ticker AS symbol,
      ac.name AS asset_class_name,
      ac.id AS asset_class_id,
      h.quantity,
      h.unit_cost_cents AS cost_basis_cents,
      h.current_value_cents,
      a.currency,
      h.member_id,
      fm.name AS member_name,
      h.account_id,
      pa.account_name,
      pa.broker_name,
      h.visibility,
      h.updated_at
    FROM public.holdings h
    JOIN public.assets a ON a.id = h.asset_id
    JOIN public.asset_classes ac ON ac.id = a.asset_class_id
    LEFT JOIN public.family_members fm ON fm.id = h.member_id
    LEFT JOIN public.portfolio_accounts pa ON pa.id = h.account_id
    WHERE public.can_access_holding_row(h.id, h.household_id, h.visibility, h.member_id, h.account_id, h.created_by, v_target_user_id, 'view')
    ORDER BY h.current_value_cents DESC
  ) t;

  RETURN jsonb_build_object(
    'target_user_id', v_target_user_id,
    'holdings', COALESCE(v_holdings, '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.support_get_user_liabilities(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target_user_id uuid;
  v_liabilities jsonb;
BEGIN
  v_target_user_id := public.validate_support_session(p_session_id);

  SELECT jsonb_agg(row_to_json(t)) INTO v_liabilities
  FROM (
    SELECT
      l.id,
      l.household_id,
      l.name,
      l.loan_type AS liability_type,
      l.original_principal_cents,
      l.interest_rate,
      l.start_date,
      l.tenure_months,
      l.emi_amount_cents AS monthly_payment_cents,
      COALESCE(
        (SELECT lb.balance_cents FROM public.liability_balances lb WHERE lb.liability_id = l.id ORDER BY lb.as_of_date DESC LIMIT 1),
        l.original_principal_cents
      ) AS outstanding_balance_cents,
      l.member_id,
      fm.name AS primary_borrower_name,
      l.visibility,
      l.status,
      l.created_at
    FROM public.liabilities l
    LEFT JOIN public.family_members fm ON fm.id = l.member_id
    WHERE public.can_access_liability_row(l.id, l.household_id, l.visibility, l.member_id, l.created_by, v_target_user_id, 'view')
    ORDER BY l.created_at DESC
  ) t;

  RETURN jsonb_build_object(
    'target_user_id', v_target_user_id,
    'liabilities', COALESCE(v_liabilities, '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.support_get_user_goals(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target_user_id uuid;
  v_goals jsonb;
BEGIN
  v_target_user_id := public.validate_support_session(p_session_id);

  SELECT jsonb_agg(row_to_json(t)) INTO v_goals
  FROM (
    SELECT
      g.id,
      g.household_id,
      g.name,
      g.target_amount_cents,
      g.target_date,
      g.initial_saved_cents AS current_amount_cents,
      g.category,
      g.priority,
      g.member_id,
      fm.name AS beneficiary_name,
      g.visibility,
      g.notes,
      g.created_at
    FROM public.goals g
    LEFT JOIN public.family_members fm ON fm.id = g.member_id
    WHERE public.can_access_household_record(g.household_id, 'goal', g.id, g.visibility, g.member_id, g.created_by, v_target_user_id, 'view')
    ORDER BY g.created_at DESC
  ) t;

  RETURN jsonb_build_object(
    'target_user_id', v_target_user_id,
    'goals', COALESCE(v_goals, '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.support_get_user_transactions(
  p_session_id uuid,
  p_limit int DEFAULT 30
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target_user_id uuid;
  v_transactions jsonb;
BEGIN
  v_target_user_id := public.validate_support_session(p_session_id);

  SELECT jsonb_agg(row_to_json(t)) INTO v_transactions
  FROM (
    SELECT
      tr.id,
      tr.household_id,
      tr.type AS transaction_type,
      tr.transaction_date,
      tr.quantity,
      tr.amount_cents AS total_amount_cents,
      tr.currency,
      a.name AS asset_name,
      a.ticker AS symbol,
      fm.name AS member_name,
      pa.account_name,
      tr.visibility,
      tr.notes,
      tr.created_at
    FROM public.transactions tr
    LEFT JOIN public.assets a ON a.id = tr.asset_id
    LEFT JOIN public.family_members fm ON fm.id = tr.member_id
    LEFT JOIN public.portfolio_accounts pa ON pa.id = tr.account_id
    WHERE public.can_access_transaction_row(
      tr.id, tr.household_id, tr.visibility, tr.member_id, tr.account_id, tr.destination_account_id, tr.created_by, v_target_user_id, 'view'
    )
    ORDER BY tr.transaction_date DESC
    LIMIT p_limit
  ) t;

  RETURN jsonb_build_object(
    'target_user_id', v_target_user_id,
    'transactions', COALESCE(v_transactions, '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.support_get_user_summary(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target_user_id uuid;
  v_profile jsonb;
  v_total_assets_cents bigint := 0;
  v_total_debt_cents bigint := 0;
  v_net_worth_cents bigint := 0;
  v_holdings_count int := 0;
  v_liabilities_count int := 0;
  v_goals_count int := 0;
BEGIN
  v_target_user_id := public.validate_support_session(p_session_id);

  SELECT jsonb_build_object(
    'id', u.id,
    'email', u.email,
    'display_name', COALESCE(p.display_name, split_part(u.email, '@', 1)),
    'default_currency', COALESCE(p.default_currency, 'INR'),
    'created_at', u.created_at
  ) INTO v_profile
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = v_target_user_id;

  SELECT
    COALESCE(SUM(h.current_value_cents), 0),
    COUNT(*)
  INTO v_total_assets_cents, v_holdings_count
  FROM public.holdings h
  WHERE public.can_access_holding_row(h.id, h.household_id, h.visibility, h.member_id, h.account_id, h.created_by, v_target_user_id, 'view');

  SELECT
    COALESCE(SUM(
      COALESCE(
        (SELECT lb.balance_cents FROM public.liability_balances lb WHERE lb.liability_id = l.id ORDER BY lb.as_of_date DESC LIMIT 1),
        l.original_principal_cents
      )
    ), 0),
    COUNT(*)
  INTO v_total_debt_cents, v_liabilities_count
  FROM public.liabilities l
  WHERE l.status = 'active'
    AND public.can_access_liability_row(l.id, l.household_id, l.visibility, l.member_id, l.created_by, v_target_user_id, 'view');

  v_net_worth_cents := v_total_assets_cents - v_total_debt_cents;

  SELECT COUNT(*) INTO v_goals_count
  FROM public.goals g
  WHERE public.can_access_household_record(g.household_id, 'goal', g.id, g.visibility, g.member_id, g.created_by, v_target_user_id, 'view');

  RETURN jsonb_build_object(
    'profile', v_profile,
    'total_assets_cents', v_total_assets_cents,
    'total_debt_cents', v_total_debt_cents,
    'net_worth_cents', v_net_worth_cents,
    'holdings_count', v_holdings_count,
    'liabilities_count', v_liabilities_count,
    'goals_count', v_goals_count
  );
END;
$$;

-- Revoke & Grant RPC/Helper Permissions
REVOKE ALL ON FUNCTION public.try_parse_uuid(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.can_act_for_family_member(uuid, uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_family_member_unlinked(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_access_household_record(uuid, text, uuid, text, uuid, uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_access_holding_row(uuid, uuid, text, uuid, uuid, uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_access_transaction_row(uuid, uuid, text, uuid, uuid, uuid, uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_access_liability_row(uuid, uuid, text, uuid, uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_insert_household_record(uuid, text, uuid, uuid, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_access_asset(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_access_holding(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_access_liability(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_access_goal(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_access_family_document(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_manage_restricted_record(uuid, text, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_read_vault_storage_object(text, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_write_vault_storage_object(text, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_holding_owners(uuid, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_liability_parties(uuid, jsonb) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.try_parse_uuid(text) TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.can_act_for_family_member(uuid, uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_family_member_unlinked(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_household_record(uuid, text, uuid, text, uuid, uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_holding_row(uuid, uuid, text, uuid, uuid, uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_transaction_row(uuid, uuid, text, uuid, uuid, uuid, uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_liability_row(uuid, uuid, text, uuid, uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_insert_household_record(uuid, text, uuid, uuid, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_asset(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_holding(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_liability(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_goal(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_access_family_document(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_manage_restricted_record(uuid, text, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_read_vault_storage_object(text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_write_vault_storage_object(text, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_holding_owners(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_liability_parties(uuid, jsonb) TO authenticated;

-- >>> 20260101000024_restore_anon_asset_classes_select.sql <<<
-- ==============================================================================
-- Migration 20260101000024: Restore anon SELECT on public.asset_classes
-- ==============================================================================
-- Why this forward-only migration is needed:
--   Migration 20260101000017 was initially pushed (commit 807beec) with
--   `REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;` and later updated in
--   place (commit edc7a14) to add `GRANT SELECT ON TABLE public.asset_classes TO anon;`.
--   Any live database (such as QA) that already recorded version 20260101000017
--   in `supabase_migrations.schema_migrations` skipped re-running it, causing
--   PostgREST health checks (/rest/v1/asset_classes?select=id&limit=1) to fail
--   with SQLSTATE 42501 ("permission denied for table asset_classes").

GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT SELECT ON TABLE public.asset_classes TO anon, authenticated;

ALTER TABLE public.asset_classes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Asset classes are readable by authenticated users"
  ON public.asset_classes;

CREATE POLICY "Asset classes are readable by authenticated users"
  ON public.asset_classes FOR SELECT
  TO authenticated, anon
  USING (true);

-- >>> 20260101000025_atomic_financial_rpcs.sql <<<
-- ==============================================================================
-- WealthNest Phase 18D: Atomic Financial PostgreSQL RPCs
-- Migration: 20260101000025_atomic_financial_rpcs.sql
--
-- Provides transactional, ACID-safe, SECURITY DEFINER functions for multi-table
-- financial mutations across households, with row-level locks (FOR UPDATE),
-- BigInt paise arithmetic, and caller authorization checks:
--
-- 1. record_emi_payment_atomic (FIN-01):
--    Atomically inserts loan_payments row, updates liability_balances,
--    and updates liabilities.updated_at in a single rollback-safe transaction.
--
-- 2. record_asset_valuation_atomic (FIN-06):
--    Inserts/upserts asset_valuations row, and conditionally updates
--    holdings.current_value_cents ONLY if as_of_date >= latest valuation date.
--
-- 3. record_transaction_atomic (FIN-02):
--    Atomically inserts transactions ledger row, updates holdings quantity/value
--    with row-level lock (FOR UPDATE), preventing negative quantities on sell.
--
-- 4. correct_transaction_atomic (FIN-03):
--    Compensating reversal and transaction correction with audit trail.
--
-- 5. confirm_cas_import_batch_atomic (FIN-04):
--    Transactional bulk-commit for CAS import statement batches.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. record_emi_payment_atomic
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.record_emi_payment_atomic(
  p_liability_id uuid,
  p_payment_date date,
  p_total_amount_cents bigint,
  p_principal_cents bigint,
  p_interest_cents bigint,
  p_extra_payment_cents bigint DEFAULT 0,
  p_new_balance_cents bigint DEFAULT NULL,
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
  v_payment_id uuid;
  v_balance_id uuid;
  v_calculated_balance bigint;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  -- Validate inputs
  IF p_total_amount_cents < 0 OR p_principal_cents < 0 OR p_interest_cents < 0 OR p_extra_payment_cents < 0 THEN
    RAISE EXCEPTION 'Payment amounts cannot be negative.' USING ERRCODE = '22003';
  END IF;

  IF (p_principal_cents + p_interest_cents + p_extra_payment_cents) > p_total_amount_cents THEN
    RAISE EXCEPTION 'Payment components exceed total payment amount.' USING ERRCODE = '22023';
  END IF;

  -- Lock target liability FOR UPDATE to prevent race conditions
  SELECT * INTO v_liability
  FROM public.liabilities
  WHERE id = p_liability_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Liability % not found.', p_liability_id USING ERRCODE = 'P0002';
  END IF;

  -- Verify household editor permissions
  IF NOT public.can_access_liability(p_liability_id, v_caller_id, 'edit') THEN
    RAISE EXCEPTION 'Permission denied. Caller cannot edit liabilities for this household.' USING ERRCODE = '42501';
  END IF;

  -- Calculate new remaining principal balance if not explicitly provided
  IF p_new_balance_cents IS NOT NULL THEN
    v_calculated_balance := GREATEST(0, p_new_balance_cents);
  ELSE
    -- Fetch the latest recorded balance
    SELECT balance_cents INTO v_calculated_balance
    FROM public.liability_balances
    WHERE liability_id = p_liability_id
    ORDER BY as_of_date DESC, created_at DESC
    LIMIT 1;

    IF v_calculated_balance IS NULL THEN
      v_calculated_balance := v_liability.original_principal_cents;
    END IF;

    v_calculated_balance := GREATEST(0, v_calculated_balance - p_principal_cents - p_extra_payment_cents);
  END IF;

  -- 1. Insert into loan_payments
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
    p_total_amount_cents,
    p_principal_cents,
    p_interest_cents,
    p_extra_payment_cents,
    v_liability.currency,
    p_notes,
    v_caller_id,
    v_caller_id
  )
  RETURNING id INTO v_payment_id;

  -- 2. Upsert into liability_balances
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
    v_calculated_balance,
    p_payment_date,
    'emi_bifurcation',
    p_notes,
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

  -- 3. Update liability status if fully paid off
  IF v_calculated_balance = 0 THEN
    UPDATE public.liabilities
    SET status = 'closed',
        updated_at = now(),
        updated_by = v_caller_id
    WHERE id = p_liability_id;
  ELSE
    UPDATE public.liabilities
    SET updated_at = now(),
        updated_by = v_caller_id
    WHERE id = p_liability_id;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'payment_id', v_payment_id,
    'balance_id', v_balance_id,
    'remaining_balance_cents', v_calculated_balance,
    'status', CASE WHEN v_calculated_balance = 0 THEN 'closed' ELSE v_liability.status END
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 2. record_asset_valuation_atomic
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.record_asset_valuation_atomic(
  p_asset_id uuid,
  p_valuation_cents bigint,
  p_as_of_date date,
  p_source text DEFAULT 'manual_appraisal',
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_asset record;
  v_valuation_id uuid;
  v_latest_date date;
  v_holdings_updated int := 0;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  IF p_valuation_cents < 0 THEN
    RAISE EXCEPTION 'Valuation cents cannot be negative.' USING ERRCODE = '22003';
  END IF;

  SELECT * INTO v_asset
  FROM public.assets
  WHERE id = p_asset_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Asset % not found.', p_asset_id USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.can_access_asset(p_asset_id, v_caller_id, 'edit') THEN
    RAISE EXCEPTION 'Permission denied. Caller cannot edit valuations for this household.' USING ERRCODE = '42501';
  END IF;

  -- Check the latest existing valuation date for this asset
  SELECT MAX(as_of_date) INTO v_latest_date
  FROM public.asset_valuations
  WHERE asset_id = p_asset_id;

  -- Insert the historical valuation entry
  INSERT INTO public.asset_valuations (
    asset_id,
    household_id,
    valuation_cents,
    currency,
    as_of_date,
    source,
    notes,
    created_by,
    updated_by
  )
  VALUES (
    p_asset_id,
    v_asset.household_id,
    p_valuation_cents,
    v_asset.currency,
    p_as_of_date,
    p_source,
    p_notes,
    v_caller_id,
    v_caller_id
  )
  RETURNING id INTO v_valuation_id;

  -- Only update holdings current_value_cents if as_of_date >= latest existing valuation date (FIN-06)
  IF v_latest_date IS NULL OR p_as_of_date >= v_latest_date THEN
    UPDATE public.holdings
    SET current_value_cents = p_valuation_cents,
        updated_at = now(),
        updated_by = v_caller_id
    WHERE asset_id = p_asset_id;
    GET DIAGNOSTICS v_holdings_updated = ROW_COUNT;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'valuation_id', v_valuation_id,
    'as_of_date', p_as_of_date,
    'holdings_updated', v_holdings_updated
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 3. record_transaction_atomic
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.record_transaction_atomic(
  p_household_id uuid,
  p_type text,
  p_amount_cents bigint,
  p_transaction_date timestamptz DEFAULT now(),
  p_asset_id uuid DEFAULT NULL,
  p_quantity numeric DEFAULT NULL,
  p_currency text DEFAULT 'INR',
  p_member_id uuid DEFAULT NULL,
  p_account_id uuid DEFAULT NULL,
  p_destination_account_id uuid DEFAULT NULL,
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
  v_holding record;
  v_new_quantity numeric;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  -- Verify caller has editor access to the household
  IF NOT public.is_household_member(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Permission denied. Caller is not a member of household %.', p_household_id USING ERRCODE = '42501';
  END IF;

  -- Validate transaction type
  IF p_type NOT IN ('buy', 'sell', 'dividend', 'interest', 'deposit', 'withdrawal', 'transfer', 'fee', 'tax') THEN
    RAISE EXCEPTION 'Invalid transaction type %.', p_type USING ERRCODE = '22023';
  END IF;

  -- If tied to an asset and holding, atomically update quantity with row lock
  IF p_asset_id IS NOT NULL AND p_quantity IS NOT NULL THEN
    SELECT * INTO v_holding
    FROM public.holdings
    WHERE asset_id = p_asset_id AND household_id = p_household_id
    FOR UPDATE;

    IF FOUND THEN
      IF p_type = 'buy' THEN
        v_new_quantity := v_holding.quantity + p_quantity;
      ELSIF p_type = 'sell' THEN
        IF v_holding.quantity < p_quantity THEN
          RAISE EXCEPTION 'Insufficient holding quantity (Available: %, Requested: %).', v_holding.quantity, p_quantity USING ERRCODE = '22003';
        END IF;
        v_new_quantity := v_holding.quantity - p_quantity;
      ELSE
        v_new_quantity := v_holding.quantity;
      END IF;

      UPDATE public.holdings
      SET quantity = v_new_quantity,
          updated_at = now(),
          updated_by = v_caller_id
      WHERE id = v_holding.id;
    END IF;
  END IF;

  -- Insert into transactions
  INSERT INTO public.transactions (
    id,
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
    COALESCE(p_idempotency_key, gen_random_uuid()),
    p_household_id,
    p_visibility,
    p_asset_id,
    p_type,
    p_quantity,
    p_amount_cents,
    p_currency,
    p_transaction_date,
    p_notes,
    p_member_id,
    p_account_id,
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
-- 4. Grants
-- ------------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.record_emi_payment_atomic TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_asset_valuation_atomic TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_transaction_atomic TO authenticated;

-- >>> 20260101000026_household_data_reset_rpc.sql <<<
-- ==============================================================================
-- WealthNest Stage 1 (P0): Household Selective Financial Data Management & Reset
-- Migration: 20260101000026_household_data_reset_rpc.sql
--
-- Provides:
-- 1. get_household_data_reset_preview(p_household_id uuid):
--    Returns exact record counts per resettable financial category and
--    cross-category dependency counts for the specified household.
-- 2. reset_household_financial_data_atomic(p_household_id uuid, p_categories text[]):
--    SECURITY DEFINER transactional reset restricted strictly to the active
--    household primary_owner. Deletes selected financial categories in
--    foreign-key dependency order, unlinks surviving references cleanly,
--    preserves household identity/members/accounts/preferences, and appends an
--    immutable audit entry to public.household_audit_logs.
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.get_household_data_reset_preview(
  p_household_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_investment_portfolio_count int := 0;
  v_real_estate_count int := 0;
  v_loans_liabilities_count int := 0;
  v_transactions_count int := 0;
  v_financial_goals_count int := 0;
  v_documents_vault_count int := 0;
  v_cas_import_history_count int := 0;
  v_linked_home_loans_count int := 0;
  v_linked_goal_holdings_count int := 0;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL OR NOT public.is_household_member(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Permission denied. Caller is not an active member of household %.', p_household_id
      USING ERRCODE = '42501';
  END IF;

  SELECT COUNT(*) INTO v_investment_portfolio_count
  FROM public.holdings h
  JOIN public.assets a ON a.id = h.asset_id
  WHERE h.household_id = p_household_id
    AND COALESCE(a.asset_class_id, 'equity') <> 'real_estate';

  SELECT COUNT(*) INTO v_real_estate_count
  FROM public.holdings h
  JOIN public.assets a ON a.id = h.asset_id
  WHERE h.household_id = p_household_id
    AND a.asset_class_id = 'real_estate';

  SELECT COUNT(*) INTO v_loans_liabilities_count
  FROM public.liabilities
  WHERE household_id = p_household_id;

  SELECT COUNT(*) INTO v_transactions_count
  FROM public.transactions
  WHERE household_id = p_household_id;

  SELECT COUNT(*) INTO v_financial_goals_count
  FROM public.goals
  WHERE household_id = p_household_id;

  SELECT COUNT(*) INTO v_documents_vault_count
  FROM public.family_documents
  WHERE household_id = p_household_id;

  SELECT COUNT(*) INTO v_cas_import_history_count
  FROM public.import_batches
  WHERE household_id = p_household_id;

  SELECT COUNT(*) INTO v_linked_home_loans_count
  FROM public.liabilities
  WHERE household_id = p_household_id
    AND linked_asset_id IS NOT NULL;

  SELECT COUNT(*) INTO v_linked_goal_holdings_count
  FROM public.goal_holding_allocations gha
  JOIN public.goals g ON g.id = gha.goal_id
  WHERE g.household_id = p_household_id;

  RETURN jsonb_build_object(
    'investment_portfolio', v_investment_portfolio_count,
    'real_estate', v_real_estate_count,
    'loans_liabilities', v_loans_liabilities_count,
    'transactions', v_transactions_count,
    'financial_goals', v_financial_goals_count,
    'documents_vault', v_documents_vault_count,
    'cas_import_history', v_cas_import_history_count,
    'linked_home_loans', v_linked_home_loans_count,
    'linked_goal_holdings', v_linked_goal_holdings_count
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.reset_household_financial_data_atomic(
  p_household_id uuid,
  p_categories text[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_deleted_investment_portfolio int := 0;
  v_deleted_real_estate int := 0;
  v_deleted_loans_liabilities int := 0;
  v_deleted_transactions int := 0;
  v_deleted_financial_goals int := 0;
  v_deleted_documents_vault int := 0;
  v_deleted_cas_import_history int := 0;
  v_audit_id uuid;
  v_summary jsonb;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  -- Strictly enforce primary_owner authorization on the server
  IF NOT public.is_household_primary_owner(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Permission denied. Only the household primary owner can reset household financial data.'
      USING ERRCODE = '42501';
  END IF;

  IF p_categories IS NULL OR array_length(p_categories, 1) IS NULL THEN
    RAISE EXCEPTION 'At least one financial category must be selected for reset.'
      USING ERRCODE = '22023';
  END IF;

  -- 1. Financial Goals
  IF 'financial_goals' = ANY(p_categories) THEN
    DELETE FROM public.goal_holding_allocations
    WHERE goal_id IN (SELECT id FROM public.goals WHERE household_id = p_household_id);

    DELETE FROM public.restricted_record_grants
    WHERE household_id = p_household_id AND record_type = 'goal';

    DELETE FROM public.goals
    WHERE household_id = p_household_id;
    GET DIAGNOSTICS v_deleted_financial_goals = ROW_COUNT;
  END IF;

  -- 2. Loans & Liabilities
  IF 'loans_liabilities' = ANY(p_categories) THEN
    DELETE FROM public.loan_payments
    WHERE household_id = p_household_id;

    DELETE FROM public.liability_balances
    WHERE household_id = p_household_id;

    DELETE FROM public.asset_liability_links
    WHERE household_id = p_household_id;

    DELETE FROM public.liability_parties
    WHERE household_id = p_household_id;

    DELETE FROM public.restricted_record_grants
    WHERE household_id = p_household_id AND record_type = 'liability';

    DELETE FROM public.liabilities
    WHERE household_id = p_household_id;
    GET DIAGNOSTICS v_deleted_loans_liabilities = ROW_COUNT;
  END IF;

  -- 3. Transactions
  IF 'transactions' = ANY(p_categories) THEN
    DELETE FROM public.restricted_record_grants
    WHERE household_id = p_household_id AND record_type = 'transaction';

    DELETE FROM public.transactions
    WHERE household_id = p_household_id;
    GET DIAGNOSTICS v_deleted_transactions = ROW_COUNT;
  END IF;

  -- 4. Real Estate (holdings + assets where asset_class_id = 'real_estate')
  IF 'real_estate' = ANY(p_categories) THEN
    -- Unlink surviving loans pointing to real estate assets
    UPDATE public.liabilities l
    SET linked_asset_id = NULL,
        updated_at = timezone('utc'::text, now()),
        updated_by = v_caller_id
    FROM public.assets a
    WHERE l.household_id = p_household_id
      AND l.linked_asset_id = a.id
      AND a.asset_class_id = 'real_estate';

    DELETE FROM public.asset_liability_links all_lnk
    USING public.assets a
    WHERE all_lnk.household_id = p_household_id
      AND all_lnk.asset_id = a.id
      AND a.asset_class_id = 'real_estate';

    DELETE FROM public.goal_holding_allocations gha
    USING public.holdings h, public.assets a
    WHERE gha.holding_id = h.id
      AND h.asset_id = a.id
      AND h.household_id = p_household_id
      AND a.asset_class_id = 'real_estate';

    DELETE FROM public.holding_owners ho
    USING public.holdings h, public.assets a
    WHERE ho.holding_id = h.id
      AND h.asset_id = a.id
      AND h.household_id = p_household_id
      AND a.asset_class_id = 'real_estate';

    DELETE FROM public.holdings h
    USING public.assets a
    WHERE h.asset_id = a.id
      AND h.household_id = p_household_id
      AND a.asset_class_id = 'real_estate';
    GET DIAGNOSTICS v_deleted_real_estate = ROW_COUNT;

    DELETE FROM public.asset_valuations av
    USING public.assets a
    WHERE av.asset_id = a.id
      AND av.household_id = p_household_id
      AND a.asset_class_id = 'real_estate';

    -- Only delete real_estate assets not referenced by surviving transactions
    DELETE FROM public.assets a
    WHERE a.household_id = p_household_id
      AND a.asset_class_id = 'real_estate'
      AND NOT EXISTS (
        SELECT 1 FROM public.transactions t
        WHERE t.household_id = p_household_id AND t.asset_id = a.id
      );
  END IF;

  -- 5. Investment Portfolio (holdings + assets where asset_class_id <> 'real_estate')
  IF 'investment_portfolio' = ANY(p_categories) THEN
    UPDATE public.liabilities l
    SET linked_asset_id = NULL,
        updated_at = timezone('utc'::text, now()),
        updated_by = v_caller_id
    FROM public.assets a
    WHERE l.household_id = p_household_id
      AND l.linked_asset_id = a.id
      AND COALESCE(a.asset_class_id, 'equity') <> 'real_estate';

    DELETE FROM public.asset_liability_links all_lnk
    USING public.assets a
    WHERE all_lnk.household_id = p_household_id
      AND all_lnk.asset_id = a.id
      AND COALESCE(a.asset_class_id, 'equity') <> 'real_estate';

    DELETE FROM public.goal_holding_allocations gha
    USING public.holdings h, public.assets a
    WHERE gha.holding_id = h.id
      AND h.asset_id = a.id
      AND h.household_id = p_household_id
      AND COALESCE(a.asset_class_id, 'equity') <> 'real_estate';

    DELETE FROM public.holding_owners ho
    USING public.holdings h, public.assets a
    WHERE ho.holding_id = h.id
      AND h.asset_id = a.id
      AND h.household_id = p_household_id
      AND COALESCE(a.asset_class_id, 'equity') <> 'real_estate';

    DELETE FROM public.holdings h
    USING public.assets a
    WHERE h.asset_id = a.id
      AND h.household_id = p_household_id
      AND COALESCE(a.asset_class_id, 'equity') <> 'real_estate';
    GET DIAGNOSTICS v_deleted_investment_portfolio = ROW_COUNT;

    DELETE FROM public.asset_valuations av
    USING public.assets a
    WHERE av.asset_id = a.id
      AND av.household_id = p_household_id
      AND COALESCE(a.asset_class_id, 'equity') <> 'real_estate';

    DELETE FROM public.assets a
    WHERE a.household_id = p_household_id
      AND COALESCE(a.asset_class_id, 'equity') <> 'real_estate'
      AND NOT EXISTS (
        SELECT 1 FROM public.transactions t
        WHERE t.household_id = p_household_id AND t.asset_id = a.id
      );
  END IF;

  -- 6. Documents Vault
  IF 'documents_vault' = ANY(p_categories) THEN
    DELETE FROM public.restricted_record_grants
    WHERE household_id = p_household_id AND record_type = 'family_document';

    DELETE FROM public.family_documents
    WHERE household_id = p_household_id;
    GET DIAGNOSTICS v_deleted_documents_vault = ROW_COUNT;
  END IF;

  -- 7. CAS & Import History
  IF 'cas_import_history' = ANY(p_categories) THEN
    DELETE FROM public.import_batches
    WHERE household_id = p_household_id;
    GET DIAGNOSTICS v_deleted_cas_import_history = ROW_COUNT;
  END IF;

  v_summary := jsonb_build_object(
    'investment_portfolio', v_deleted_investment_portfolio,
    'real_estate', v_deleted_real_estate,
    'loans_liabilities', v_deleted_loans_liabilities,
    'transactions', v_deleted_transactions,
    'financial_goals', v_deleted_financial_goals,
    'documents_vault', v_deleted_documents_vault,
    'cas_import_history', v_deleted_cas_import_history
  );

  -- Record immutable audit log outside reset targets
  v_audit_id := public.log_household_action(
    p_household_id,
    v_caller_id,
    'household_financial_data_reset',
    NULL,
    NULL,
    jsonb_build_object(
      'categories', to_jsonb(p_categories),
      'deleted_counts', v_summary,
      'executed_at', timezone('utc'::text, now())
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'audit_log_id', v_audit_id,
    'deleted_counts', v_summary
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_household_atomic(
  p_household_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid;
  v_household_name text;
  v_other_active_households int := 0;
  v_audit_id uuid;
BEGIN
  v_caller_id := auth.uid();
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_household_primary_owner(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Permission denied. Only the household primary owner can delete a household.'
      USING ERRCODE = '42501';
  END IF;

  SELECT name INTO v_household_name
  FROM public.households
  WHERE id = p_household_id;

  IF v_household_name IS NULL THEN
    RAISE EXCEPTION 'Household % not found.', p_household_id USING ERRCODE = 'P0002';
  END IF;

  SELECT COUNT(*) INTO v_other_active_households
  FROM public.household_members
  WHERE user_id = v_caller_id
    AND status = 'active'
    AND household_id <> p_household_id;

  IF v_other_active_households < 1 THEN
    RAISE EXCEPTION 'Cannot delete your only active household. Use Full Household Reset to clear financial data while preserving your household.'
      USING ERRCODE = '22023';
  END IF;

  -- Record immutable audit log entry prior to household deletion
  v_audit_id := public.log_household_action(
    p_household_id,
    v_caller_id,
    'household_deleted',
    NULL,
    NULL,
    jsonb_build_object(
      'household_name', v_household_name,
      'deleted_at', timezone('utc'::text, now())
    )
  );

  -- Delete all financial and membership data for this household in FK-safe order
  DELETE FROM public.goal_holding_allocations
  WHERE goal_id IN (SELECT id FROM public.goals WHERE household_id = p_household_id);
  DELETE FROM public.goals WHERE household_id = p_household_id;
  DELETE FROM public.loan_payments WHERE household_id = p_household_id;
  DELETE FROM public.liability_balances WHERE household_id = p_household_id;
  DELETE FROM public.asset_liability_links WHERE household_id = p_household_id;
  DELETE FROM public.liability_parties WHERE household_id = p_household_id;
  DELETE FROM public.liabilities WHERE household_id = p_household_id;
  DELETE FROM public.asset_valuations WHERE household_id = p_household_id;
  DELETE FROM public.transactions WHERE household_id = p_household_id;
  DELETE FROM public.holding_owners WHERE household_id = p_household_id;
  DELETE FROM public.holdings WHERE household_id = p_household_id;
  DELETE FROM public.import_batches WHERE household_id = p_household_id;
  DELETE FROM public.family_documents WHERE household_id = p_household_id;
  DELETE FROM public.assets WHERE household_id = p_household_id;
  DELETE FROM public.restricted_record_grants WHERE household_id = p_household_id;
  DELETE FROM public.family_member_access WHERE household_id = p_household_id;
  DELETE FROM public.portfolio_accounts WHERE household_id = p_household_id;
  DELETE FROM public.household_invitations WHERE household_id = p_household_id;
  DELETE FROM public.family_members WHERE household_id = p_household_id;
  DELETE FROM public.household_members WHERE household_id = p_household_id;
  DELETE FROM public.households WHERE id = p_household_id;

  RETURN jsonb_build_object(
    'success', true,
    'deleted_household_id', p_household_id,
    'deleted_household_name', v_household_name,
    'audit_log_id', v_audit_id
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_household_data_reset_preview(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reset_household_financial_data_atomic(uuid, text[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_household_atomic(uuid) TO authenticated;

-- >>> 20260101000027_plan_tiers_and_quotas.sql <<<
-- ==============================================================================
-- WealthNest Phase 1: Plan Tiers, Quotas & Admin Plan Management
-- Migration: 20260101000027_plan_tiers_and_quotas.sql
--
-- Implements:
--   1. plan_tier ('free' | 'pro' | 'family') on public.profiles & public.households
--   2. Server-side quota enforcement triggers on holdings (investment & real_estate),
--      liabilities (active), goals, family_members, portfolio_accounts, family_documents
--   3. Updated get_my_households(), admin_get_users(), admin_get_user_detail(),
--      admin_get_households(), create_household_with_self() exposing plan_tier
--   4. Admin RPCs: admin_set_user_plan() and admin_set_household_plan()
--      with immutable admin_audit_logs tracking (PLAN_TIER_CHANGED)
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. Add plan_tier columns to profiles and households
-- ------------------------------------------------------------------------------
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS plan_tier text NOT NULL DEFAULT 'free';

ALTER TABLE public.profiles
  DROP CONSTRAINT IF EXISTS profiles_plan_tier_check;

ALTER TABLE public.profiles
  ADD CONSTRAINT profiles_plan_tier_check
  CHECK (plan_tier IN ('free', 'pro', 'family'));

ALTER TABLE public.households
  ADD COLUMN IF NOT EXISTS plan_tier text NOT NULL DEFAULT 'free';

ALTER TABLE public.households
  DROP CONSTRAINT IF EXISTS households_plan_tier_check;

ALTER TABLE public.households
  ADD CONSTRAINT households_plan_tier_check
  CHECK (plan_tier IN ('free', 'pro', 'family'));

-- Preserve unlimited Family Office access for the bootstrapped platform owner & Vaghela Household
UPDATE public.profiles
SET plan_tier = 'family',
    updated_at = timezone('utc'::text, now())
WHERE id = '4c4fa116-57d5-4fc8-af89-be56b5069b50';

UPDATE public.households
SET plan_tier = 'family',
    updated_at = timezone('utc'::text, now())
WHERE id = 'a0000000-0000-0000-0000-000000000001'::uuid
   OR created_by = '4c4fa116-57d5-4fc8-af89-be56b5069b50'::uuid;

-- ------------------------------------------------------------------------------
-- 2. Helper: Get active household plan tier (defaults safely to 'free')
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_household_plan_tier(p_household_id uuid)
RETURNS text
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE(
    (
      SELECT h.plan_tier
      FROM public.households h
      WHERE h.id = p_household_id
      LIMIT 1
    ),
    'free'
  );
$$;

-- ------------------------------------------------------------------------------
-- 3. Inherit creator's profile plan_tier in create_household_with_self()
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_household_with_self(
  p_name text,
  p_display_name text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_household_id uuid;
  v_family_member_id uuid;
  v_member_name text;
  v_email text;
  v_plan_tier text;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF p_name IS NULL OR length(trim(p_name)) < 2 THEN
    RAISE EXCEPTION 'Household name must be at least 2 characters';
  END IF;

  SELECT
    u.email,
    COALESCE(
      NULLIF(trim(p_display_name), ''),
      NULLIF(trim(p.display_name), ''),
      split_part(COALESCE(u.email, 'Member'), '@', 1)
    ),
    COALESCE(p.plan_tier, 'free')
  INTO v_email, v_member_name, v_plan_tier
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = v_caller_id;

  IF v_plan_tier IS NULL OR v_plan_tier NOT IN ('free', 'pro', 'family') THEN
    v_plan_tier := 'free';
  END IF;

  INSERT INTO public.households (name, created_by, plan_tier)
  VALUES (trim(p_name), v_caller_id, v_plan_tier)
  RETURNING id INTO v_household_id;

  INSERT INTO public.household_members (household_id, user_id, household_role, status)
  VALUES (v_household_id, v_caller_id, 'primary_owner', 'active');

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
    v_caller_id,
    'individual',
    v_member_name,
    'self',
    '#3b82f6',
    true,
    v_email,
    v_caller_id
  )
  RETURNING id INTO v_family_member_id;

  PERFORM public.log_household_action(
    v_household_id,
    v_caller_id,
    'HOUSEHOLD_CREATED',
    v_caller_id,
    v_family_member_id,
    jsonb_build_object('household_name', trim(p_name), 'plan_tier', v_plan_tier)
  );

  RETURN jsonb_build_object(
    'id', v_household_id,
    'name', trim(p_name),
    'household_role', 'primary_owner',
    'plan_tier', v_plan_tier,
    'linked_family_member_id', v_family_member_id
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 4. Update get_my_households() to return plan_tier
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_my_households()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_rows jsonb;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT jsonb_agg(row_to_json(t)) INTO v_rows
  FROM (
    SELECT
      h.id,
      h.name,
      COALESCE(h.plan_tier, 'free') AS plan_tier,
      hm.household_role,
      hm.status,
      hm.joined_at,
      fm.id AS linked_family_member_id,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id AND m.status = 'active') AS active_member_count,
      (SELECT COUNT(*) FROM public.family_members f WHERE f.household_id = h.id) AS family_entity_count
    FROM public.household_members hm
    JOIN public.households h ON h.id = hm.household_id
    LEFT JOIN public.family_members fm ON fm.household_id = h.id AND fm.linked_user_id = v_caller_id
    WHERE hm.user_id = v_caller_id
      AND hm.status = 'active'
    ORDER BY
      CASE hm.household_role WHEN 'primary_owner' THEN 1 WHEN 'admin' THEN 2 WHEN 'member' THEN 3 ELSE 4 END,
      hm.joined_at ASC
  ) t;

  RETURN COALESCE(v_rows, '[]'::jsonb);
END;
$$;

-- ------------------------------------------------------------------------------
-- 5. Update Admin Read RPCs to include plan_tier
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_get_users(
  p_page int DEFAULT 1,
  p_limit int DEFAULT 20,
  p_search text DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_role text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offset int;
  v_total int;
  v_users jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_limit, 1);

  SELECT COUNT(DISTINCT u.id) INTO v_total
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  LEFT JOIN public.user_access_status s ON s.user_id = u.id
  LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
  WHERE (p_search IS NULL OR p_search = '' OR u.email ILIKE '%' || p_search || '%' OR p.display_name ILIKE '%' || p_search || '%')
    AND (p_status IS NULL OR p_status = '' OR COALESCE(s.status, 'active') = p_status)
    AND (p_role IS NULL OR p_role = '' OR r.role = p_role);

  SELECT jsonb_agg(row_to_json(t)) INTO v_users
  FROM (
    SELECT
      u.id,
      u.email,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS display_name,
      COALESCE(s.status, 'active') AS status,
      s.reason_code,
      s.reason_details,
      r.role AS platform_role,
      COALESCE(p.plan_tier, 'free') AS plan_tier,
      u.created_at,
      u.last_sign_in_at,
      (SELECT COUNT(*) FROM public.household_members hm WHERE hm.user_id = u.id AND hm.status = 'active') AS household_count
    FROM auth.users u
    LEFT JOIN public.profiles p ON p.id = u.id
    LEFT JOIN public.user_access_status s ON s.user_id = u.id
    LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
    WHERE (p_search IS NULL OR p_search = '' OR u.email ILIKE '%' || p_search || '%' OR p.display_name ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR p_status = '' OR COALESCE(s.status, 'active') = p_status)
      AND (p_role IS NULL OR p_role = '' OR r.role = p_role)
    ORDER BY u.created_at DESC
    LIMIT p_limit OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'users', COALESCE(v_users, '[]'::jsonb),
    'total', v_total,
    'page', p_page,
    'limit', p_limit
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_user_detail(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user jsonb;
  v_households jsonb;
  v_audit_history jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  SELECT jsonb_build_object(
    'id', u.id,
    'email', u.email,
    'display_name', COALESCE(p.display_name, split_part(u.email, '@', 1)),
    'default_currency', p.default_currency,
    'plan_tier', COALESCE(p.plan_tier, 'free'),
    'status', COALESCE(s.status, 'active'),
    'reason_code', s.reason_code,
    'reason_details', s.reason_details,
    'status_updated_at', s.updated_at,
    'platform_role', r.role,
    'role_granted_at', r.granted_at,
    'created_at', u.created_at,
    'last_sign_in_at', u.last_sign_in_at
  ) INTO v_user
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  LEFT JOIN public.user_access_status s ON s.user_id = u.id
  LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
  WHERE u.id = p_user_id;

  IF v_user IS NULL THEN
    RAISE EXCEPTION 'User not found';
  END IF;

  SELECT jsonb_agg(row_to_json(h_row)) INTO v_households
  FROM (
    SELECT
      h.id,
      h.name,
      COALESCE(h.plan_tier, 'free') AS plan_tier,
      hm.household_role,
      hm.status,
      hm.joined_at,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id AND m.status = 'active') AS total_members
    FROM public.household_members hm
    JOIN public.households h ON h.id = hm.household_id
    WHERE hm.user_id = p_user_id
  ) h_row;

  SELECT jsonb_agg(row_to_json(a_row)) INTO v_audit_history
  FROM (
    SELECT
      a.id,
      a.action,
      a.outcome,
      a.reason_code,
      a.created_at,
      a.safe_metadata,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS actor_name
    FROM public.admin_audit_logs a
    LEFT JOIN auth.users u ON u.id = a.actor_user_id
    LEFT JOIN public.profiles p ON p.id = a.actor_user_id
    WHERE a.target_user_id = p_user_id
    ORDER BY a.created_at DESC
    LIMIT 20
  ) a_row;

  RETURN jsonb_build_object(
    'user', v_user,
    'households', COALESCE(v_households, '[]'::jsonb),
    'recent_audits', COALESCE(v_audit_history, '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_households(
  p_page int DEFAULT 1,
  p_limit int DEFAULT 20,
  p_search text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offset int;
  v_total int;
  v_households jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_limit, 1);

  SELECT COUNT(*) INTO v_total
  FROM public.households h
  WHERE (p_search IS NULL OR p_search = '' OR h.name ILIKE '%' || p_search || '%');

  SELECT jsonb_agg(row_to_json(t)) INTO v_households
  FROM (
    SELECT
      h.id,
      h.name,
      COALESCE(h.plan_tier, 'free') AS plan_tier,
      h.created_at,
      COALESCE(p_own.display_name, split_part(u_own.email, '@', 1), p.display_name, split_part(u.email, '@', 1)) AS created_by_name,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id AND m.status = 'active') AS member_count
    FROM public.households h
    LEFT JOIN auth.users u ON u.id = h.created_by
    LEFT JOIN public.profiles p ON p.id = h.created_by
    LEFT JOIN public.household_members hm_own ON hm_own.household_id = h.id AND hm_own.household_role = 'primary_owner' AND hm_own.status = 'active'
    LEFT JOIN auth.users u_own ON u_own.id = hm_own.user_id
    LEFT JOIN public.profiles p_own ON p_own.id = hm_own.user_id
    WHERE (p_search IS NULL OR p_search = '' OR h.name ILIKE '%' || p_search || '%')
    ORDER BY h.created_at DESC
    LIMIT p_limit OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'households', COALESCE(v_households, '[]'::jsonb),
    'total', v_total,
    'page', p_page,
    'limit', p_limit
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 6. Admin Plan Mutation RPCs (null-safe RBAC guards + immutable audit logging)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_set_user_plan(
  p_target_user_id uuid,
  p_plan_tier text,
  p_reason_details text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_previous_plan text;
  v_email text;
  v_display_name text;
  v_households_updated int := 0;
BEGIN
  v_caller_role := public.get_platform_admin_role(v_caller_id);

  IF v_caller_id IS NULL OR v_caller_role IS NULL OR v_caller_role NOT IN ('super_admin', 'support_admin') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient permissions to change user plan';
  END IF;

  IF p_plan_tier IS NULL OR p_plan_tier NOT IN ('free', 'pro', 'family') THEN
    RAISE EXCEPTION 'Invalid plan tier: %. Allowed values: free, pro, family', p_plan_tier;
  END IF;

  SELECT
    u.email,
    COALESCE(p.display_name, split_part(COALESCE(u.email, 'User'), '@', 1)),
    COALESCE(p.plan_tier, 'free')
  INTO v_email, v_display_name, v_previous_plan
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = p_target_user_id;

  IF v_email IS NULL AND NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_target_user_id) THEN
    RAISE EXCEPTION 'Target user not found';
  END IF;

  INSERT INTO public.profiles (id, display_name, default_currency, plan_tier, updated_at)
  VALUES (
    p_target_user_id,
    COALESCE(v_display_name, 'Investor'),
    'INR',
    p_plan_tier,
    timezone('utc'::text, now())
  )
  ON CONFLICT (id) DO UPDATE SET
    plan_tier = EXCLUDED.plan_tier,
    updated_at = timezone('utc'::text, now());

  -- Sync all households where the target user is the active primary_owner (or creator fallback)
  UPDATE public.households h
  SET plan_tier = p_plan_tier,
      updated_at = timezone('utc'::text, now())
  WHERE h.id IN (
    SELECT hm.household_id
    FROM public.household_members hm
    WHERE hm.user_id = p_target_user_id
      AND hm.household_role = 'primary_owner'
      AND hm.status = 'active'
  )
  OR (
    h.created_by = p_target_user_id
    AND NOT EXISTS (
      SELECT 1
      FROM public.household_members hm2
      WHERE hm2.household_id = h.id
        AND hm2.household_role = 'primary_owner'
        AND hm2.status = 'active'
        AND hm2.user_id <> p_target_user_id
    )
  );

  GET DIAGNOSTICS v_households_updated = ROW_COUNT;

  PERFORM public.log_admin_action(
    v_caller_id,
    p_target_user_id,
    'PLAN_TIER_CHANGED',
    'success',
    'ADMIN_PLAN_UPDATE',
    jsonb_build_object(
      'scope', 'user',
      'previous_plan', COALESCE(v_previous_plan, 'free'),
      'new_plan', p_plan_tier,
      'households_updated', v_households_updated,
      'reason_details', p_reason_details
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'user_id', p_target_user_id,
    'previous_plan', COALESCE(v_previous_plan, 'free'),
    'new_plan', p_plan_tier,
    'households_updated', v_households_updated
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_set_household_plan(
  p_household_id uuid,
  p_plan_tier text,
  p_reason_details text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_previous_plan text;
  v_household_name text;
  v_owner_id uuid;
BEGIN
  v_caller_role := public.get_platform_admin_role(v_caller_id);

  IF v_caller_id IS NULL OR v_caller_role IS NULL OR v_caller_role NOT IN ('super_admin', 'support_admin') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient permissions to change household plan';
  END IF;

  IF p_plan_tier IS NULL OR p_plan_tier NOT IN ('free', 'pro', 'family') THEN
    RAISE EXCEPTION 'Invalid plan tier: %. Allowed values: free, pro, family', p_plan_tier;
  END IF;

  SELECT h.name, COALESCE(h.plan_tier, 'free'), h.created_by
  INTO v_household_name, v_previous_plan, v_owner_id
  FROM public.households h
  WHERE h.id = p_household_id;

  IF v_household_name IS NULL THEN
    RAISE EXCEPTION 'Household not found';
  END IF;

  SELECT COALESCE(
    (
      SELECT hm.user_id
      FROM public.household_members hm
      WHERE hm.household_id = p_household_id
        AND hm.household_role = 'primary_owner'
        AND hm.status = 'active'
      LIMIT 1
    ),
    v_owner_id
  )
  INTO v_owner_id;

  UPDATE public.households
  SET plan_tier = p_plan_tier,
      updated_at = timezone('utc'::text, now())
  WHERE id = p_household_id;

  PERFORM public.log_admin_action(
    v_caller_id,
    v_owner_id,
    'PLAN_TIER_CHANGED',
    'success',
    'ADMIN_HOUSEHOLD_PLAN_UPDATE',
    jsonb_build_object(
      'scope', 'household',
      'household_id', p_household_id,
      'household_name', v_household_name,
      'previous_plan', COALESCE(v_previous_plan, 'free'),
      'new_plan', p_plan_tier,
      'reason_details', p_reason_details
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'household_id', p_household_id,
    'previous_plan', COALESCE(v_previous_plan, 'free'),
    'new_plan', p_plan_tier
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 7. Server-Side Quota Enforcement Triggers (Tamper-Proof BEFORE INSERT Guards)
-- ------------------------------------------------------------------------------

-- 7a. Holdings quota trigger (investment holdings vs real_estate properties)
CREATE OR REPLACE FUNCTION public.enforce_holding_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_asset_class text;
  v_limit int;
  v_current_count int;
  v_resource text;
BEGIN
  IF NEW.household_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);

  SELECT a.asset_class_id INTO v_asset_class
  FROM public.assets a
  WHERE a.id = NEW.asset_id;

  IF v_asset_class = 'real_estate' THEN
    v_resource := 'realEstate';
    v_limit := CASE v_plan
      WHEN 'free' THEN 1
      WHEN 'pro' THEN 5
      ELSE NULL
    END;

    IF v_limit IS NOT NULL THEN
      SELECT COUNT(*) INTO v_current_count
      FROM public.holdings h
      JOIN public.assets a ON a.id = h.asset_id
      WHERE h.household_id = NEW.household_id
        AND a.asset_class_id = 'real_estate';

      IF v_current_count >= v_limit THEN
        RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:%:%:Your % plan allows up to % Real Estate property entries. Upgrade your plan to add more.',
          v_resource, v_limit, v_plan, v_limit
          USING ERRCODE = 'P0001';
      END IF;
    END IF;
  ELSE
    v_resource := 'holdings';
    v_limit := CASE v_plan
      WHEN 'free' THEN 5
      ELSE NULL
    END;

    IF v_limit IS NOT NULL THEN
      SELECT COUNT(*) INTO v_current_count
      FROM public.holdings h
      JOIN public.assets a ON a.id = h.asset_id
      WHERE h.household_id = NEW.household_id
        AND COALESCE(a.asset_class_id, '') <> 'real_estate';

      IF v_current_count >= v_limit THEN
        RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:%:%:Your % plan allows up to % investment holdings. Upgrade your plan to add more.',
          v_resource, v_limit, v_plan, v_limit
          USING ERRCODE = 'P0001';
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_holding_plan_quota ON public.holdings;
CREATE TRIGGER trg_enforce_holding_plan_quota
  BEFORE INSERT ON public.holdings
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_holding_plan_quota();

-- 7b. Active Liabilities quota trigger
CREATE OR REPLACE FUNCTION public.enforce_liability_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_limit int;
  v_current_count int;
BEGIN
  IF NEW.household_id IS NULL OR COALESCE(NEW.status, 'active') = 'closed' THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);
  v_limit := CASE v_plan
    WHEN 'free' THEN 1
    WHEN 'pro' THEN 5
    ELSE NULL
  END;

  IF v_limit IS NOT NULL THEN
    SELECT COUNT(*) INTO v_current_count
    FROM public.liabilities l
    WHERE l.household_id = NEW.household_id
      AND COALESCE(l.status, 'active') <> 'closed';

    IF v_current_count >= v_limit THEN
      RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:activeLoans:%:Your % plan allows up to % active loan(s). Upgrade your plan to add more.',
        v_limit, v_plan, v_limit
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_liability_plan_quota ON public.liabilities;
CREATE TRIGGER trg_enforce_liability_plan_quota
  BEFORE INSERT ON public.liabilities
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_liability_plan_quota();

-- 7c. Financial Goals quota trigger
CREATE OR REPLACE FUNCTION public.enforce_goal_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_limit int;
  v_current_count int;
BEGIN
  IF NEW.household_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);
  v_limit := CASE v_plan
    WHEN 'free' THEN 2
    ELSE NULL
  END;

  IF v_limit IS NOT NULL THEN
    SELECT COUNT(*) INTO v_current_count
    FROM public.goals g
    WHERE g.household_id = NEW.household_id;

    IF v_current_count >= v_limit THEN
      RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:goals:%:Your % plan allows up to % financial goal(s). Upgrade your plan to add more.',
        v_limit, v_plan, v_limit
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_goal_plan_quota ON public.goals;
CREATE TRIGGER trg_enforce_goal_plan_quota
  BEFORE INSERT ON public.goals
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_goal_plan_quota();

-- 7d. Family Members quota trigger (allows initial self member creation)
CREATE OR REPLACE FUNCTION public.enforce_family_member_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_limit int;
  v_current_count int;
BEGIN
  IF NEW.household_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);
  v_limit := CASE v_plan
    WHEN 'free' THEN 1
    WHEN 'pro' THEN 2
    ELSE NULL
  END;

  IF v_limit IS NOT NULL THEN
    SELECT COUNT(*) INTO v_current_count
    FROM public.family_members fm
    WHERE fm.household_id = NEW.household_id;

    IF v_current_count >= v_limit THEN
      RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:familyMembers:%:Your % plan allows up to % family member profile(s). Upgrade your plan to add more.',
        v_limit, v_plan, v_limit
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_family_member_plan_quota ON public.family_members;
CREATE TRIGGER trg_enforce_family_member_plan_quota
  BEFORE INSERT ON public.family_members
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_family_member_plan_quota();

-- 7e. Portfolio / Broker / Demat Accounts quota trigger
CREATE OR REPLACE FUNCTION public.enforce_portfolio_account_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_limit int;
  v_current_count int;
BEGIN
  IF NEW.household_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);
  v_limit := CASE v_plan
    WHEN 'free' THEN 1
    WHEN 'pro' THEN 5
    ELSE NULL
  END;

  IF v_limit IS NOT NULL THEN
    SELECT COUNT(*) INTO v_current_count
    FROM public.portfolio_accounts pa
    WHERE pa.household_id = NEW.household_id;

    IF v_current_count >= v_limit THEN
      RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:accounts:%:Your % plan allows up to % broker/demat account(s). Upgrade your plan to add more.',
        v_limit, v_plan, v_limit
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_portfolio_account_plan_quota ON public.portfolio_accounts;
CREATE TRIGGER trg_enforce_portfolio_account_plan_quota
  BEFORE INSERT ON public.portfolio_accounts
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_portfolio_account_plan_quota();

-- 7f. Family Documents Vault quota trigger
CREATE OR REPLACE FUNCTION public.enforce_document_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_limit int;
  v_current_count int;
BEGIN
  IF NEW.household_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);
  v_limit := CASE v_plan
    WHEN 'free' THEN 3
    WHEN 'pro' THEN 50
    ELSE NULL
  END;

  IF v_limit IS NOT NULL THEN
    SELECT COUNT(*) INTO v_current_count
    FROM public.family_documents fd
    WHERE fd.household_id = NEW.household_id;

    IF v_current_count >= v_limit THEN
      RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:documents:%:Your % plan allows up to % vault document(s). Upgrade your plan to upload more.',
        v_limit, v_plan, v_limit
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_document_plan_quota ON public.family_documents;
CREATE TRIGGER trg_enforce_document_plan_quota
  BEFORE INSERT ON public.family_documents
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_document_plan_quota();

-- ------------------------------------------------------------------------------
-- 8. Explicit Function Grants
-- ------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.get_household_plan_tier(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_set_user_plan(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_set_household_plan(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.enforce_holding_plan_quota() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.enforce_liability_plan_quota() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.enforce_goal_plan_quota() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.enforce_family_member_plan_quota() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.enforce_portfolio_account_plan_quota() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.enforce_document_plan_quota() FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.get_household_plan_tier(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_user_plan(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_household_plan(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_household_with_self(text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_my_households() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_users(int, int, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_user_detail(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_households(int, int, text) TO authenticated;

-- >>> 20260101000028_plan_phase2_overrides_and_upgrade_requests.sql <<<
-- ==============================================================================
-- WealthNest Phase 2: Live Plan Usage, Custom Admin Overrides, Trial Expiry &
-- Self-Service Plan Upgrade Requests
-- Migration: 20260101000028_plan_phase2_overrides_and_upgrade_requests.sql
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. Schema Extensions: custom_limits, plan_expires_at & plan_upgrade_requests
-- ------------------------------------------------------------------------------
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS plan_expires_at timestamptz DEFAULT NULL;

ALTER TABLE public.households
  ADD COLUMN IF NOT EXISTS custom_limits jsonb DEFAULT NULL,
  ADD COLUMN IF NOT EXISTS plan_expires_at timestamptz DEFAULT NULL;

CREATE TABLE IF NOT EXISTS public.plan_upgrade_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  household_id uuid NOT NULL REFERENCES public.households(id) ON DELETE CASCADE,
  current_plan text NOT NULL CHECK (current_plan IN ('free', 'pro', 'family')),
  requested_plan text NOT NULL CHECK (requested_plan IN ('pro', 'family')),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
  user_notes text,
  admin_notes text,
  reviewed_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE UNIQUE INDEX IF NOT EXISTS uniq_pending_upgrade_request_per_household
  ON public.plan_upgrade_requests (household_id)
  WHERE status = 'pending';

CREATE INDEX IF NOT EXISTS idx_plan_upgrade_requests_status_created
  ON public.plan_upgrade_requests (status, created_at DESC);

ALTER TABLE public.plan_upgrade_requests ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view their own plan upgrade requests" ON public.plan_upgrade_requests;
CREATE POLICY "Users can view their own plan upgrade requests"
  ON public.plan_upgrade_requests FOR SELECT
  USING (auth.uid() = user_id OR public.is_household_member(household_id, auth.uid()));

DROP POLICY IF EXISTS "Users can create plan upgrade requests for their households" ON public.plan_upgrade_requests;
CREATE POLICY "Users can create plan upgrade requests for their households"
  ON public.plan_upgrade_requests FOR INSERT
  WITH CHECK (auth.uid() = user_id AND public.is_household_member(household_id, auth.uid()));

GRANT SELECT, INSERT ON TABLE public.plan_upgrade_requests TO authenticated;
GRANT ALL ON TABLE public.plan_upgrade_requests TO service_role;

-- ------------------------------------------------------------------------------
-- 2. Effective Plan Tier & Custom Quota Helper Functions
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_household_plan_tier(p_household_id uuid)
RETURNS text
LANGUAGE sql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
  SELECT COALESCE(
    (
      SELECT CASE
        WHEN COALESCE(h.plan_tier, 'free') <> 'free'
         AND h.plan_expires_at IS NOT NULL
         AND h.plan_expires_at < timezone('utc'::text, now())
        THEN 'free'
        ELSE COALESCE(h.plan_tier, 'free')
      END
      FROM public.households h
      WHERE h.id = p_household_id
      LIMIT 1
    ),
    'free'
  );
$$;

CREATE OR REPLACE FUNCTION public.get_household_effective_limit(
  p_household_id uuid,
  p_resource text
)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_custom_limits jsonb;
  v_override_type text;
BEGIN
  v_plan := public.get_household_plan_tier(p_household_id);

  SELECT h.custom_limits INTO v_custom_limits
  FROM public.households h
  WHERE h.id = p_household_id
  LIMIT 1;

  IF v_custom_limits IS NOT NULL AND v_custom_limits ? p_resource THEN
    v_override_type := jsonb_typeof(v_custom_limits -> p_resource);
    IF v_override_type = 'null' THEN
      RETURN NULL;
    ELSIF v_override_type = 'number' THEN
      RETURN GREATEST(0, floor((v_custom_limits ->> p_resource)::numeric)::int);
    END IF;
  END IF;

  RETURN CASE p_resource
    WHEN 'holdings' THEN
      CASE v_plan WHEN 'free' THEN 5 ELSE NULL END
    WHEN 'realEstate' THEN
      CASE v_plan WHEN 'free' THEN 1 WHEN 'pro' THEN 5 ELSE NULL END
    WHEN 'activeLoans' THEN
      CASE v_plan WHEN 'free' THEN 1 WHEN 'pro' THEN 5 ELSE NULL END
    WHEN 'goals' THEN
      CASE v_plan WHEN 'free' THEN 2 ELSE NULL END
    WHEN 'familyMembers' THEN
      CASE v_plan WHEN 'free' THEN 1 WHEN 'pro' THEN 2 ELSE NULL END
    WHEN 'accounts' THEN
      CASE v_plan WHEN 'free' THEN 1 WHEN 'pro' THEN 5 ELSE NULL END
    WHEN 'documents' THEN
      CASE v_plan WHEN 'free' THEN 3 WHEN 'pro' THEN 50 ELSE NULL END
    ELSE NULL
  END;
END;
$$;

-- ------------------------------------------------------------------------------
-- 3. Upgrade Trigger Functions to Respect Effective Limits (Overrides & Expiry)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.enforce_holding_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_asset_class text;
  v_limit int;
  v_current_count int;
  v_resource text;
BEGIN
  IF NEW.household_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);

  SELECT a.asset_class_id INTO v_asset_class
  FROM public.assets a
  WHERE a.id = NEW.asset_id;

  IF v_asset_class = 'real_estate' THEN
    v_resource := 'realEstate';
    v_limit := public.get_household_effective_limit(NEW.household_id, v_resource);

    IF v_limit IS NOT NULL THEN
      SELECT COUNT(*) INTO v_current_count
      FROM public.holdings h
      JOIN public.assets a ON a.id = h.asset_id
      WHERE h.household_id = NEW.household_id
        AND a.asset_class_id = 'real_estate';

      IF v_current_count >= v_limit THEN
        RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:%:%:Your % plan allows up to % Real Estate property entries. Upgrade your plan to add more.',
          v_resource, v_limit, v_plan, v_limit
          USING ERRCODE = 'P0001';
      END IF;
    END IF;
  ELSE
    v_resource := 'holdings';
    v_limit := public.get_household_effective_limit(NEW.household_id, v_resource);

    IF v_limit IS NOT NULL THEN
      SELECT COUNT(*) INTO v_current_count
      FROM public.holdings h
      JOIN public.assets a ON a.id = h.asset_id
      WHERE h.household_id = NEW.household_id
        AND COALESCE(a.asset_class_id, '') <> 'real_estate';

      IF v_current_count >= v_limit THEN
        RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:%:%:Your % plan allows up to % investment holdings. Upgrade your plan to add more.',
          v_resource, v_limit, v_plan, v_limit
          USING ERRCODE = 'P0001';
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.enforce_liability_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_limit int;
  v_current_count int;
BEGIN
  IF NEW.household_id IS NULL OR COALESCE(NEW.status, 'active') = 'closed' THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);
  v_limit := public.get_household_effective_limit(NEW.household_id, 'activeLoans');

  IF v_limit IS NOT NULL THEN
    SELECT COUNT(*) INTO v_current_count
    FROM public.liabilities l
    WHERE l.household_id = NEW.household_id
      AND COALESCE(l.status, 'active') <> 'closed';

    IF v_current_count >= v_limit THEN
      RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:activeLoans:%:Your % plan allows up to % active loan(s). Upgrade your plan to add more.',
        v_limit, v_plan, v_limit
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.enforce_goal_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_limit int;
  v_current_count int;
BEGIN
  IF NEW.household_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);
  v_limit := public.get_household_effective_limit(NEW.household_id, 'goals');

  IF v_limit IS NOT NULL THEN
    SELECT COUNT(*) INTO v_current_count
    FROM public.goals g
    WHERE g.household_id = NEW.household_id;

    IF v_current_count >= v_limit THEN
      RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:goals:%:Your % plan allows up to % financial goal(s). Upgrade your plan to add more.',
        v_limit, v_plan, v_limit
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.enforce_family_member_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_limit int;
  v_current_count int;
BEGIN
  IF NEW.household_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);
  v_limit := public.get_household_effective_limit(NEW.household_id, 'familyMembers');

  IF v_limit IS NOT NULL THEN
    SELECT COUNT(*) INTO v_current_count
    FROM public.family_members fm
    WHERE fm.household_id = NEW.household_id;

    IF v_current_count >= v_limit THEN
      RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:familyMembers:%:Your % plan allows up to % family member profile(s). Upgrade your plan to add more.',
        v_limit, v_plan, v_limit
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.enforce_portfolio_account_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_limit int;
  v_current_count int;
BEGIN
  IF NEW.household_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);
  v_limit := public.get_household_effective_limit(NEW.household_id, 'accounts');

  IF v_limit IS NOT NULL THEN
    SELECT COUNT(*) INTO v_current_count
    FROM public.portfolio_accounts pa
    WHERE pa.household_id = NEW.household_id;

    IF v_current_count >= v_limit THEN
      RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:accounts:%:Your % plan allows up to % broker/demat account(s). Upgrade your plan to add more.',
        v_limit, v_plan, v_limit
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.enforce_document_plan_quota()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_plan text;
  v_limit int;
  v_current_count int;
BEGIN
  IF NEW.household_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_plan := public.get_household_plan_tier(NEW.household_id);
  v_limit := public.get_household_effective_limit(NEW.household_id, 'documents');

  IF v_limit IS NOT NULL THEN
    SELECT COUNT(*) INTO v_current_count
    FROM public.family_documents fd
    WHERE fd.household_id = NEW.household_id;

    IF v_current_count >= v_limit THEN
      RAISE EXCEPTION 'PLAN_LIMIT_EXCEEDED:documents:%:Your % plan allows up to % vault document(s). Upgrade your plan to upload more.',
        v_limit, v_plan, v_limit
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- ------------------------------------------------------------------------------
-- 4. Update get_my_households() to include custom_limits and plan_expires_at
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_my_households()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_rows jsonb;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT jsonb_agg(row_to_json(t)) INTO v_rows
  FROM (
    SELECT
      h.id,
      h.name,
      COALESCE(h.plan_tier, 'free') AS plan_tier,
      h.custom_limits,
      h.plan_expires_at,
      hm.household_role,
      hm.status,
      hm.joined_at,
      fm.id AS linked_family_member_id,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id AND m.status = 'active') AS active_member_count,
      (SELECT COUNT(*) FROM public.family_members f WHERE f.household_id = h.id) AS family_entity_count
    FROM public.household_members hm
    JOIN public.households h ON h.id = hm.household_id
    LEFT JOIN public.family_members fm ON fm.household_id = h.id AND fm.linked_user_id = v_caller_id
    WHERE hm.user_id = v_caller_id
      AND hm.status = 'active'
    ORDER BY
      CASE hm.household_role WHEN 'primary_owner' THEN 1 WHEN 'admin' THEN 2 WHEN 'member' THEN 3 ELSE 4 END,
      hm.joined_at ASC
  ) t;

  RETURN COALESCE(v_rows, '[]'::jsonb);
END;
$$;

-- ------------------------------------------------------------------------------
-- 5. Live Household Usage & Self-Service Plan Upgrade Request RPCs
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_household_plan_usage(p_household_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_raw_plan text;
  v_effective_plan text;
  v_custom_limits jsonb;
  v_plan_expires_at timestamptz;
  v_holdings_count int := 0;
  v_real_estate_count int := 0;
  v_active_loans_count int := 0;
  v_goals_count int := 0;
  v_family_members_count int := 0;
  v_accounts_count int := 0;
  v_documents_count int := 0;
  v_pending_request jsonb := NULL;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF NOT public.is_household_member(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Access Denied: Caller is not an active member of this household';
  END IF;

  SELECT COALESCE(h.plan_tier, 'free'), h.custom_limits, h.plan_expires_at
  INTO v_raw_plan, v_custom_limits, v_plan_expires_at
  FROM public.households h
  WHERE h.id = p_household_id;

  IF v_raw_plan IS NULL THEN
    RAISE EXCEPTION 'Household not found';
  END IF;

  v_effective_plan := public.get_household_plan_tier(p_household_id);

  SELECT
    COUNT(*) FILTER (WHERE COALESCE(a.asset_class_id, '') <> 'real_estate'),
    COUNT(*) FILTER (WHERE a.asset_class_id = 'real_estate')
  INTO v_holdings_count, v_real_estate_count
  FROM public.holdings h
  JOIN public.assets a ON a.id = h.asset_id
  WHERE h.household_id = p_household_id;

  SELECT COUNT(*) INTO v_active_loans_count
  FROM public.liabilities l
  WHERE l.household_id = p_household_id
    AND COALESCE(l.status, 'active') <> 'closed';

  SELECT COUNT(*) INTO v_goals_count
  FROM public.goals g
  WHERE g.household_id = p_household_id;

  SELECT COUNT(*) INTO v_family_members_count
  FROM public.family_members fm
  WHERE fm.household_id = p_household_id;

  SELECT COUNT(*) INTO v_accounts_count
  FROM public.portfolio_accounts pa
  WHERE pa.household_id = p_household_id;

  SELECT COUNT(*) INTO v_documents_count
  FROM public.family_documents fd
  WHERE fd.household_id = p_household_id;

  SELECT jsonb_build_object(
    'id', r.id,
    'user_id', r.user_id,
    'household_id', r.household_id,
    'household_name', h.name,
    'requester_name', COALESCE(p.display_name, split_part(COALESCE(u.email, 'User'), '@', 1)),
    'requester_email', COALESCE(u.email, ''),
    'current_plan', r.current_plan,
    'requested_plan', r.requested_plan,
    'status', r.status,
    'user_notes', r.user_notes,
    'admin_notes', r.admin_notes,
    'created_at', r.created_at
  )
  INTO v_pending_request
  FROM public.plan_upgrade_requests r
  JOIN public.households h ON h.id = r.household_id
  LEFT JOIN auth.users u ON u.id = r.user_id
  LEFT JOIN public.profiles p ON p.id = r.user_id
  WHERE r.household_id = p_household_id
    AND r.status = 'pending'
  ORDER BY r.created_at DESC
  LIMIT 1;

  RETURN jsonb_build_object(
    'household_id', p_household_id,
    'plan_tier', v_raw_plan,
    'effective_plan_tier', v_effective_plan,
    'custom_limits', v_custom_limits,
    'plan_expires_at', v_plan_expires_at,
    'usage', jsonb_build_object(
      'holdings', v_holdings_count,
      'realEstate', v_real_estate_count,
      'activeLoans', v_active_loans_count,
      'goals', v_goals_count,
      'familyMembers', v_family_members_count,
      'accounts', v_accounts_count,
      'documents', v_documents_count
    ),
    'pending_request', v_pending_request
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_plan_upgrade_request(
  p_household_id uuid,
  p_requested_plan text,
  p_user_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_current_plan text;
  v_household_name text;
  v_requester_name text;
  v_requester_email text;
  v_existing_id uuid;
  v_request_id uuid;
  v_created_at timestamptz;
BEGIN
  IF v_caller_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF NOT public.is_household_member(p_household_id, v_caller_id) THEN
    RAISE EXCEPTION 'Access Denied: Caller is not an active member of this household';
  END IF;

  IF p_requested_plan IS NULL OR p_requested_plan NOT IN ('pro', 'family') THEN
    RAISE EXCEPTION 'Invalid requested plan: %. Choose pro or family.', p_requested_plan;
  END IF;

  v_current_plan := public.get_household_plan_tier(p_household_id);

  IF v_current_plan = p_requested_plan OR (v_current_plan = 'family' AND p_requested_plan = 'pro') THEN
    RAISE EXCEPTION 'Household is already on the % plan or higher.', v_current_plan;
  END IF;

  SELECT id INTO v_existing_id
  FROM public.plan_upgrade_requests
  WHERE household_id = p_household_id AND status = 'pending'
  LIMIT 1;

  IF v_existing_id IS NOT NULL THEN
    RAISE EXCEPTION 'An upgrade request is already pending for this household.';
  END IF;

  SELECT h.name INTO v_household_name
  FROM public.households h
  WHERE h.id = p_household_id;

  SELECT
    COALESCE(p.display_name, split_part(COALESCE(u.email, 'Investor'), '@', 1)),
    COALESCE(u.email, '')
  INTO v_requester_name, v_requester_email
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = v_caller_id;

  INSERT INTO public.plan_upgrade_requests (
    user_id,
    household_id,
    current_plan,
    requested_plan,
    status,
    user_notes
  ) VALUES (
    v_caller_id,
    p_household_id,
    v_current_plan,
    p_requested_plan,
    'pending',
    NULLIF(trim(COALESCE(p_user_notes, '')), '')
  )
  RETURNING id, created_at INTO v_request_id, v_created_at;

  RETURN jsonb_build_object(
    'id', v_request_id,
    'user_id', v_caller_id,
    'household_id', p_household_id,
    'household_name', COALESCE(v_household_name, 'Household'),
    'requester_name', COALESCE(v_requester_name, 'Investor'),
    'requester_email', COALESCE(v_requester_email, ''),
    'current_plan', v_current_plan,
    'requested_plan', p_requested_plan,
    'status', 'pending',
    'user_notes', NULLIF(trim(COALESCE(p_user_notes, '')), ''),
    'created_at', v_created_at
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 6. Upgrade Admin Read & Dashboard Stats RPCs
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_get_dashboard_stats()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_total_users int;
  v_active_users int;
  v_suspended_users int;
  v_invited_users int;
  v_total_households int;
  v_total_audit_events int;
  v_free_users int := 0;
  v_pro_users int := 0;
  v_family_users int := 0;
  v_pending_requests int := 0;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  SELECT COUNT(*) INTO v_total_users FROM auth.users;

  SELECT
    COUNT(*) FILTER (WHERE COALESCE(status, 'active') = 'active'),
    COUNT(*) FILTER (WHERE status = 'suspended'),
    COUNT(*) FILTER (WHERE status = 'invited')
  INTO v_active_users, v_suspended_users, v_invited_users
  FROM public.user_access_status;

  v_active_users := v_active_users + (v_total_users - (SELECT COUNT(*) FROM public.user_access_status));

  SELECT
    COUNT(*) FILTER (WHERE COALESCE(p.plan_tier, 'free') = 'free'),
    COUNT(*) FILTER (WHERE COALESCE(p.plan_tier, 'free') = 'pro'),
    COUNT(*) FILTER (WHERE COALESCE(p.plan_tier, 'free') = 'family')
  INTO v_free_users, v_pro_users, v_family_users
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id;

  SELECT COUNT(*) INTO v_total_households FROM public.households;
  SELECT COUNT(*) INTO v_total_audit_events FROM public.admin_audit_logs;
  SELECT COUNT(*) INTO v_pending_requests FROM public.plan_upgrade_requests WHERE status = 'pending';

  RETURN jsonb_build_object(
    'total_users', v_total_users,
    'active_users', v_active_users,
    'suspended_users', v_suspended_users,
    'invited_users', v_invited_users,
    'total_households', v_total_households,
    'total_audit_events', v_total_audit_events,
    'plan_breakdown', jsonb_build_object(
      'free', v_free_users,
      'pro', v_pro_users,
      'family', v_family_users
    ),
    'pending_upgrade_requests', v_pending_requests
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_users(
  p_page int DEFAULT 1,
  p_limit int DEFAULT 20,
  p_search text DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_role text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offset int;
  v_total int;
  v_users jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_limit, 1);

  SELECT COUNT(DISTINCT u.id) INTO v_total
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  LEFT JOIN public.user_access_status s ON s.user_id = u.id
  LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
  WHERE (p_search IS NULL OR p_search = '' OR u.email ILIKE '%' || p_search || '%' OR p.display_name ILIKE '%' || p_search || '%')
    AND (p_status IS NULL OR p_status = '' OR COALESCE(s.status, 'active') = p_status)
    AND (p_role IS NULL OR p_role = '' OR r.role = p_role);

  SELECT jsonb_agg(row_to_json(t)) INTO v_users
  FROM (
    SELECT
      u.id,
      u.email,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS display_name,
      COALESCE(s.status, 'active') AS status,
      s.reason_code,
      s.reason_details,
      r.role AS platform_role,
      COALESCE(p.plan_tier, 'free') AS plan_tier,
      p.plan_expires_at,
      u.created_at,
      u.last_sign_in_at,
      (SELECT COUNT(*) FROM public.household_members hm WHERE hm.user_id = u.id AND hm.status = 'active') AS household_count
    FROM auth.users u
    LEFT JOIN public.profiles p ON p.id = u.id
    LEFT JOIN public.user_access_status s ON s.user_id = u.id
    LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
    WHERE (p_search IS NULL OR p_search = '' OR u.email ILIKE '%' || p_search || '%' OR p.display_name ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR p_status = '' OR COALESCE(s.status, 'active') = p_status)
      AND (p_role IS NULL OR p_role = '' OR r.role = p_role)
    ORDER BY u.created_at DESC
    LIMIT p_limit OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'users', COALESCE(v_users, '[]'::jsonb),
    'total', v_total,
    'page', p_page,
    'limit', p_limit
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_user_detail(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user jsonb;
  v_households jsonb;
  v_audit_history jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  SELECT jsonb_build_object(
    'id', u.id,
    'email', u.email,
    'display_name', COALESCE(p.display_name, split_part(u.email, '@', 1)),
    'default_currency', p.default_currency,
    'plan_tier', COALESCE(p.plan_tier, 'free'),
    'plan_expires_at', p.plan_expires_at,
    'status', COALESCE(s.status, 'active'),
    'reason_code', s.reason_code,
    'reason_details', s.reason_details,
    'status_updated_at', s.updated_at,
    'platform_role', r.role,
    'role_granted_at', r.granted_at,
    'created_at', u.created_at,
    'last_sign_in_at', u.last_sign_in_at
  ) INTO v_user
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  LEFT JOIN public.user_access_status s ON s.user_id = u.id
  LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
  WHERE u.id = p_user_id;

  IF v_user IS NULL THEN
    RAISE EXCEPTION 'User not found';
  END IF;

  SELECT jsonb_agg(row_to_json(h_row)) INTO v_households
  FROM (
    SELECT
      h.id,
      h.name,
      COALESCE(h.plan_tier, 'free') AS plan_tier,
      h.custom_limits,
      h.plan_expires_at,
      hm.household_role,
      hm.status,
      hm.joined_at,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id AND m.status = 'active') AS total_members
    FROM public.household_members hm
    JOIN public.households h ON h.id = hm.household_id
    WHERE hm.user_id = p_user_id
  ) h_row;

  SELECT jsonb_agg(row_to_json(a_row)) INTO v_audit_history
  FROM (
    SELECT
      a.id,
      a.action,
      a.outcome,
      a.reason_code,
      a.created_at,
      a.safe_metadata,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS actor_name
    FROM public.admin_audit_logs a
    LEFT JOIN auth.users u ON u.id = a.actor_user_id
    LEFT JOIN public.profiles p ON p.id = a.actor_user_id
    WHERE a.target_user_id = p_user_id
    ORDER BY a.created_at DESC
    LIMIT 20
  ) a_row;

  RETURN jsonb_build_object(
    'user', v_user,
    'households', COALESCE(v_households, '[]'::jsonb),
    'recent_audits', COALESCE(v_audit_history, '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_households(
  p_page int DEFAULT 1,
  p_limit int DEFAULT 20,
  p_search text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offset int;
  v_total int;
  v_households jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_limit, 1);

  SELECT COUNT(*) INTO v_total
  FROM public.households h
  WHERE (p_search IS NULL OR p_search = '' OR h.name ILIKE '%' || p_search || '%');

  SELECT jsonb_agg(row_to_json(t)) INTO v_households
  FROM (
    SELECT
      h.id,
      h.name,
      COALESCE(h.plan_tier, 'free') AS plan_tier,
      h.custom_limits,
      h.plan_expires_at,
      h.created_at,
      COALESCE(p_own.display_name, split_part(u_own.email, '@', 1), p.display_name, split_part(u.email, '@', 1)) AS created_by_name,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id AND m.status = 'active') AS member_count
    FROM public.households h
    LEFT JOIN auth.users u ON u.id = h.created_by
    LEFT JOIN public.profiles p ON p.id = h.created_by
    LEFT JOIN public.household_members hm_own ON hm_own.household_id = h.id AND hm_own.household_role = 'primary_owner' AND hm_own.status = 'active'
    LEFT JOIN auth.users u_own ON u_own.id = hm_own.user_id
    LEFT JOIN public.profiles p_own ON p_own.id = hm_own.user_id
    WHERE (p_search IS NULL OR p_search = '' OR h.name ILIKE '%' || p_search || '%')
    ORDER BY h.created_at DESC
    LIMIT p_limit OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'households', COALESCE(v_households, '[]'::jsonb),
    'total', v_total,
    'page', p_page,
    'limit', p_limit
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 7. Upgrade Admin Plan Mutation RPCs + Upgrade Request Review RPCs
-- ------------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.admin_set_user_plan(uuid, text, text);
CREATE OR REPLACE FUNCTION public.admin_set_user_plan(
  p_target_user_id uuid,
  p_plan_tier text,
  p_reason_details text DEFAULT NULL,
  p_custom_limits jsonb DEFAULT NULL,
  p_plan_expires_at timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_previous_plan text;
  v_email text;
  v_display_name text;
  v_households_updated int := 0;
  v_sanitized_limits jsonb;
BEGIN
  v_caller_role := public.get_platform_admin_role(v_caller_id);

  IF v_caller_id IS NULL OR v_caller_role IS NULL OR v_caller_role NOT IN ('super_admin', 'support_admin') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient permissions to change user plan';
  END IF;

  IF p_plan_tier IS NULL OR p_plan_tier NOT IN ('free', 'pro', 'family') THEN
    RAISE EXCEPTION 'Invalid plan tier: %. Allowed values: free, pro, family', p_plan_tier;
  END IF;

  v_sanitized_limits := CASE
    WHEN p_custom_limits IS NULL OR p_custom_limits = '{}'::jsonb THEN NULL
    ELSE p_custom_limits
  END;

  SELECT
    u.email,
    COALESCE(p.display_name, split_part(COALESCE(u.email, 'User'), '@', 1)),
    COALESCE(p.plan_tier, 'free')
  INTO v_email, v_display_name, v_previous_plan
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  WHERE u.id = p_target_user_id;

  IF v_email IS NULL AND NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_target_user_id) THEN
    RAISE EXCEPTION 'Target user not found';
  END IF;

  INSERT INTO public.profiles (id, display_name, default_currency, plan_tier, plan_expires_at, updated_at)
  VALUES (
    p_target_user_id,
    COALESCE(v_display_name, 'Investor'),
    'INR',
    p_plan_tier,
    p_plan_expires_at,
    timezone('utc'::text, now())
  )
  ON CONFLICT (id) DO UPDATE SET
    plan_tier = EXCLUDED.plan_tier,
    plan_expires_at = EXCLUDED.plan_expires_at,
    updated_at = timezone('utc'::text, now());

  UPDATE public.households h
  SET plan_tier = p_plan_tier,
      custom_limits = v_sanitized_limits,
      plan_expires_at = p_plan_expires_at,
      updated_at = timezone('utc'::text, now())
  WHERE h.id IN (
    SELECT hm.household_id
    FROM public.household_members hm
    WHERE hm.user_id = p_target_user_id
      AND hm.household_role = 'primary_owner'
      AND hm.status = 'active'
  )
  OR (
    h.created_by = p_target_user_id
    AND NOT EXISTS (
      SELECT 1
      FROM public.household_members hm2
      WHERE hm2.household_id = h.id
        AND hm2.household_role = 'primary_owner'
        AND hm2.status = 'active'
        AND hm2.user_id <> p_target_user_id
    )
  );

  GET DIAGNOSTICS v_households_updated = ROW_COUNT;

  PERFORM public.log_admin_action(
    v_caller_id,
    p_target_user_id,
    'PLAN_TIER_CHANGED',
    'success',
    CASE WHEN v_sanitized_limits IS NOT NULL THEN 'PLAN_CUSTOM_LIMITS_UPDATED' ELSE 'ADMIN_PLAN_UPDATE' END,
    jsonb_build_object(
      'scope', 'user',
      'previous_plan', COALESCE(v_previous_plan, 'free'),
      'new_plan', p_plan_tier,
      'households_updated', v_households_updated,
      'custom_limits', v_sanitized_limits,
      'plan_expires_at', p_plan_expires_at,
      'reason_details', p_reason_details
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'user_id', p_target_user_id,
    'previous_plan', COALESCE(v_previous_plan, 'free'),
    'new_plan', p_plan_tier,
    'households_updated', v_households_updated,
    'custom_limits', v_sanitized_limits,
    'plan_expires_at', p_plan_expires_at
  );
END;
$$;

DROP FUNCTION IF EXISTS public.admin_set_household_plan(uuid, text, text);
CREATE OR REPLACE FUNCTION public.admin_set_household_plan(
  p_household_id uuid,
  p_plan_tier text,
  p_reason_details text DEFAULT NULL,
  p_custom_limits jsonb DEFAULT NULL,
  p_plan_expires_at timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_previous_plan text;
  v_household_name text;
  v_owner_id uuid;
  v_sanitized_limits jsonb;
BEGIN
  v_caller_role := public.get_platform_admin_role(v_caller_id);

  IF v_caller_id IS NULL OR v_caller_role IS NULL OR v_caller_role NOT IN ('super_admin', 'support_admin') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient permissions to change household plan';
  END IF;

  IF p_plan_tier IS NULL OR p_plan_tier NOT IN ('free', 'pro', 'family') THEN
    RAISE EXCEPTION 'Invalid plan tier: %. Allowed values: free, pro, family', p_plan_tier;
  END IF;

  v_sanitized_limits := CASE
    WHEN p_custom_limits IS NULL OR p_custom_limits = '{}'::jsonb THEN NULL
    ELSE p_custom_limits
  END;

  SELECT h.name, COALESCE(h.plan_tier, 'free'), h.created_by
  INTO v_household_name, v_previous_plan, v_owner_id
  FROM public.households h
  WHERE h.id = p_household_id;

  IF v_household_name IS NULL THEN
    RAISE EXCEPTION 'Household not found';
  END IF;

  SELECT COALESCE(
    (
      SELECT hm.user_id
      FROM public.household_members hm
      WHERE hm.household_id = p_household_id
        AND hm.household_role = 'primary_owner'
        AND hm.status = 'active'
      LIMIT 1
    ),
    v_owner_id
  )
  INTO v_owner_id;

  UPDATE public.households
  SET plan_tier = p_plan_tier,
      custom_limits = v_sanitized_limits,
      plan_expires_at = p_plan_expires_at,
      updated_at = timezone('utc'::text, now())
  WHERE id = p_household_id;

  PERFORM public.log_admin_action(
    v_caller_id,
    v_owner_id,
    'PLAN_TIER_CHANGED',
    'success',
    CASE WHEN v_sanitized_limits IS NOT NULL THEN 'PLAN_CUSTOM_LIMITS_UPDATED' ELSE 'ADMIN_HOUSEHOLD_PLAN_UPDATE' END,
    jsonb_build_object(
      'scope', 'household',
      'household_id', p_household_id,
      'household_name', v_household_name,
      'previous_plan', COALESCE(v_previous_plan, 'free'),
      'new_plan', p_plan_tier,
      'custom_limits', v_sanitized_limits,
      'plan_expires_at', p_plan_expires_at,
      'reason_details', p_reason_details
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'household_id', p_household_id,
    'previous_plan', COALESCE(v_previous_plan, 'free'),
    'new_plan', p_plan_tier,
    'custom_limits', v_sanitized_limits,
    'plan_expires_at', p_plan_expires_at
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_upgrade_requests(
  p_status text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_requests jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  SELECT jsonb_agg(row_to_json(t)) INTO v_requests
  FROM (
    SELECT
      r.id,
      r.user_id,
      r.household_id,
      COALESCE(h.name, 'Household') AS household_name,
      COALESCE(p_req.display_name, split_part(COALESCE(u_req.email, 'User'), '@', 1)) AS requester_name,
      COALESCE(u_req.email, '') AS requester_email,
      r.current_plan,
      r.requested_plan,
      r.status,
      r.user_notes,
      r.admin_notes,
      r.created_at,
      r.reviewed_at,
      COALESCE(p_rev.display_name, split_part(u_rev.email, '@', 1)) AS reviewed_by_name
    FROM public.plan_upgrade_requests r
    LEFT JOIN public.households h ON h.id = r.household_id
    LEFT JOIN auth.users u_req ON u_req.id = r.user_id
    LEFT JOIN public.profiles p_req ON p_req.id = r.user_id
    LEFT JOIN auth.users u_rev ON u_rev.id = r.reviewed_by
    LEFT JOIN public.profiles p_rev ON p_rev.id = r.reviewed_by
    WHERE (p_status IS NULL OR p_status = '' OR r.status = p_status)
    ORDER BY
      CASE r.status WHEN 'pending' THEN 1 WHEN 'approved' THEN 2 ELSE 3 END,
      r.created_at DESC
    LIMIT 100
  ) t;

  RETURN COALESCE(v_requests, '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_review_upgrade_request(
  p_request_id uuid,
  p_decision text,
  p_admin_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller_id uuid := auth.uid();
  v_caller_role text;
  v_req record;
  v_reviewer_name text;
  v_household_name text;
  v_requester_name text;
  v_requester_email text;
BEGIN
  v_caller_role := public.get_platform_admin_role(v_caller_id);

  IF v_caller_id IS NULL OR v_caller_role IS NULL OR v_caller_role NOT IN ('super_admin', 'support_admin') THEN
    RAISE EXCEPTION 'Access Denied: Insufficient permissions to review upgrade requests';
  END IF;

  IF p_decision IS NULL OR p_decision NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'Invalid decision: %. Specify approved or rejected.', p_decision;
  END IF;

  SELECT * INTO v_req
  FROM public.plan_upgrade_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Upgrade request not found';
  END IF;

  IF v_req.status <> 'pending' THEN
    RAISE EXCEPTION 'Upgrade request has already been reviewed (%).', v_req.status;
  END IF;

  UPDATE public.plan_upgrade_requests
  SET status = p_decision,
      admin_notes = NULLIF(trim(COALESCE(p_admin_notes, '')), ''),
      reviewed_by = v_caller_id,
      reviewed_at = timezone('utc'::text, now()),
      updated_at = timezone('utc'::text, now())
  WHERE id = p_request_id;

  IF p_decision = 'approved' THEN
    UPDATE public.profiles
    SET plan_tier = v_req.requested_plan,
        plan_expires_at = NULL,
        updated_at = timezone('utc'::text, now())
    WHERE id = v_req.user_id;

    UPDATE public.households
    SET plan_tier = v_req.requested_plan,
        plan_expires_at = NULL,
        updated_at = timezone('utc'::text, now())
    WHERE id = v_req.household_id;
  END IF;

  PERFORM public.log_admin_action(
    v_caller_id,
    v_req.user_id,
    CASE WHEN p_decision = 'approved' THEN 'PLAN_UPGRADE_APPROVED' ELSE 'PLAN_UPGRADE_REJECTED' END,
    'success',
    'ADMIN_UPGRADE_REVIEW',
    jsonb_build_object(
      'request_id', p_request_id,
      'household_id', v_req.household_id,
      'previous_plan', v_req.current_plan,
      'requested_plan', v_req.requested_plan,
      'decision', p_decision,
      'admin_notes', NULLIF(trim(COALESCE(p_admin_notes, '')), '')
    )
  );

  SELECT h.name INTO v_household_name FROM public.households h WHERE h.id = v_req.household_id;
  SELECT COALESCE(p.display_name, split_part(COALESCE(u.email, 'User'), '@', 1)), COALESCE(u.email, '')
  INTO v_requester_name, v_requester_email
  FROM auth.users u LEFT JOIN public.profiles p ON p.id = u.id WHERE u.id = v_req.user_id;
  SELECT COALESCE(p.display_name, split_part(COALESCE(u.email, 'Admin'), '@', 1))
  INTO v_reviewer_name
  FROM auth.users u LEFT JOIN public.profiles p ON p.id = u.id WHERE u.id = v_caller_id;

  RETURN jsonb_build_object(
    'id', v_req.id,
    'user_id', v_req.user_id,
    'household_id', v_req.household_id,
    'household_name', COALESCE(v_household_name, 'Household'),
    'requester_name', COALESCE(v_requester_name, 'Investor'),
    'requester_email', COALESCE(v_requester_email, ''),
    'current_plan', v_req.current_plan,
    'requested_plan', v_req.requested_plan,
    'status', p_decision,
    'user_notes', v_req.user_notes,
    'admin_notes', NULLIF(trim(COALESCE(p_admin_notes, '')), ''),
    'created_at', v_req.created_at,
    'reviewed_at', timezone('utc'::text, now()),
    'reviewed_by_name', v_reviewer_name
  );
END;
$$;

-- ------------------------------------------------------------------------------
-- 8. Explicit Function Grants
-- ------------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.get_household_effective_limit(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_household_plan_usage(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.submit_plan_upgrade_request(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_set_user_plan(uuid, text, text, jsonb, timestamptz) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_set_household_plan(uuid, text, text, jsonb, timestamptz) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_get_upgrade_requests(text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_review_upgrade_request(uuid, text, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.get_household_effective_limit(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_household_plan_usage(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_plan_upgrade_request(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_user_plan(uuid, text, text, jsonb, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_set_household_plan(uuid, text, text, jsonb, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_upgrade_requests(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_review_upgrade_request(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_my_households() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_dashboard_stats() TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_users(int, int, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_user_detail(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_households(int, int, text) TO authenticated;

-- >>> 20260101000029_progressive_onboarding_and_financial_profile.sql <<<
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

-- >>> 20260101000030_admin_onboarding_visibility_and_plan_provisioning.sql <<<
-- ==============================================================================
-- WealthNest Phase 19E: Admin Onboarding Visibility (Zero-PII)
-- Migration: 20260101000030_admin_onboarding_visibility_and_plan_provisioning.sql
--
-- Updates admin_get_users() and admin_get_user_detail() to expose non-sensitive
-- onboarding_status and onboarding_version metadata while keeping private
-- planning attributes (date_of_birth, annual_income_band, residency_status)
-- strictly isolated inside public.user_financial_profiles.
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.admin_get_users(
  p_page int DEFAULT 1,
  p_limit int DEFAULT 20,
  p_search text DEFAULT NULL,
  p_status text DEFAULT NULL,
  p_role text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_offset int;
  v_total int;
  v_users jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  v_offset := (GREATEST(p_page, 1) - 1) * GREATEST(p_limit, 1);

  SELECT COUNT(DISTINCT u.id) INTO v_total
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  LEFT JOIN public.user_access_status s ON s.user_id = u.id
  LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
  WHERE (p_search IS NULL OR p_search = '' OR u.email ILIKE '%' || p_search || '%' OR p.display_name ILIKE '%' || p_search || '%')
    AND (p_status IS NULL OR p_status = '' OR COALESCE(s.status, 'active') = p_status)
    AND (p_role IS NULL OR p_role = '' OR r.role = p_role);

  SELECT jsonb_agg(row_to_json(t)) INTO v_users
  FROM (
    SELECT
      u.id,
      u.email,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS display_name,
      COALESCE(s.status, 'active') AS status,
      s.reason_code,
      s.reason_details,
      r.role AS platform_role,
      COALESCE(p.plan_tier, 'free') AS plan_tier,
      p.plan_expires_at,
      COALESCE(p.onboarding_status, 'completed') AS onboarding_status,
      COALESCE(p.onboarding_version, 0) AS onboarding_version,
      u.created_at,
      u.last_sign_in_at,
      (SELECT COUNT(*) FROM public.household_members hm WHERE hm.user_id = u.id AND hm.status = 'active') AS household_count
    FROM auth.users u
    LEFT JOIN public.profiles p ON p.id = u.id
    LEFT JOIN public.user_access_status s ON s.user_id = u.id
    LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
    WHERE (p_search IS NULL OR p_search = '' OR u.email ILIKE '%' || p_search || '%' OR p.display_name ILIKE '%' || p_search || '%')
      AND (p_status IS NULL OR p_status = '' OR COALESCE(s.status, 'active') = p_status)
      AND (p_role IS NULL OR p_role = '' OR r.role = p_role)
    ORDER BY u.created_at DESC
    LIMIT p_limit OFFSET v_offset
  ) t;

  RETURN jsonb_build_object(
    'users', COALESCE(v_users, '[]'::jsonb),
    'total', v_total,
    'page', p_page,
    'limit', p_limit
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.admin_get_user_detail(p_user_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user jsonb;
  v_households jsonb;
  v_audit_history jsonb;
BEGIN
  IF NOT public.is_platform_admin(auth.uid()) THEN
    RAISE EXCEPTION 'Access Denied: Caller does not have platform administrative privileges';
  END IF;

  SELECT jsonb_build_object(
    'id', u.id,
    'email', u.email,
    'display_name', COALESCE(p.display_name, split_part(u.email, '@', 1)),
    'default_currency', p.default_currency,
    'plan_tier', COALESCE(p.plan_tier, 'free'),
    'plan_expires_at', p.plan_expires_at,
    'onboarding_status', COALESCE(p.onboarding_status, 'completed'),
    'onboarding_version', COALESCE(p.onboarding_version, 0),
    'onboarding_completed_at', p.onboarding_completed_at,
    'status', COALESCE(s.status, 'active'),
    'reason_code', s.reason_code,
    'reason_details', s.reason_details,
    'status_updated_at', s.updated_at,
    'platform_role', r.role,
    'role_granted_at', r.granted_at,
    'created_at', u.created_at,
    'last_sign_in_at', u.last_sign_in_at
  ) INTO v_user
  FROM auth.users u
  LEFT JOIN public.profiles p ON p.id = u.id
  LEFT JOIN public.user_access_status s ON s.user_id = u.id
  LEFT JOIN public.platform_admin_roles r ON r.user_id = u.id AND r.is_active = true
  WHERE u.id = p_user_id;

  IF v_user IS NULL THEN
    RAISE EXCEPTION 'User not found';
  END IF;

  SELECT jsonb_agg(row_to_json(h_row)) INTO v_households
  FROM (
    SELECT
      h.id,
      h.name,
      COALESCE(h.plan_tier, 'free') AS plan_tier,
      h.custom_limits,
      h.plan_expires_at,
      hm.household_role,
      hm.status,
      hm.joined_at,
      (SELECT COUNT(*) FROM public.household_members m WHERE m.household_id = h.id AND m.status = 'active') AS total_members
    FROM public.household_members hm
    JOIN public.households h ON h.id = hm.household_id
    WHERE hm.user_id = p_user_id
  ) h_row;

  SELECT jsonb_agg(row_to_json(a_row)) INTO v_audit_history
  FROM (
    SELECT
      a.id,
      a.action,
      a.outcome,
      a.reason_code,
      a.created_at,
      a.safe_metadata,
      COALESCE(p.display_name, split_part(u.email, '@', 1)) AS actor_name
    FROM public.admin_audit_logs a
    LEFT JOIN auth.users u ON u.id = a.actor_user_id
    LEFT JOIN public.profiles p ON p.id = a.actor_user_id
    WHERE a.target_user_id = p_user_id
    ORDER BY a.created_at DESC
    LIMIT 20
  ) a_row;

  RETURN jsonb_build_object(
    'user', v_user,
    'households', COALESCE(v_households, '[]'::jsonb),
    'recent_audits', COALESCE(v_audit_history, '[]'::jsonb)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_get_users(int, int, text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.admin_get_user_detail(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_get_users(int, int, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.admin_get_user_detail(uuid) TO authenticated;

-- >>> 20260101000031_atomic_bulk_and_ledger_rpcs.sql <<<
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

-- >>> 20260101000032_device_push_tokens.sql <<<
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

-- >>> 20260101000033_direct_upi_neft_billing_and_invoices.sql <<<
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

