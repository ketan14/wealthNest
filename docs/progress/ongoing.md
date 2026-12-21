# WealthNest: Ongoing Progress & Implementation Status

**System:** WealthNest — Institutional-Grade Personal Wealth & Asset Operating System  
**Architecture:** Modular Monolith Clean Architecture (`apps/web`, `packages/application`, `packages/domain`, `packages/shared`)  
**Locale & Standards:** India-First Architecture (`₹ INR`, Lakhs/Crores `en-IN`, NSE/BSE, AMFI Mutual Funds, SGBs, PPF/EPF, Union Budget 2024 Section 112A)  
**Last Updated:** December 2026  
**Primary Tracker:** `docs/progress/ongoing.md`

---

## 📌 Executive Status Matrix

| Milestone / Phase                                                                                                       | Scope & Modules                                                                                                                                                                                                                                                                                                   |   Status    | QA Test Suite | Notes                                                                                                                                                                                          |
| :---------------------------------------------------------------------------------------------------------------------- | :---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :---------: | :-----------: | :--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Phase 0: Scaffold & Infra**                                                                                           | Monorepo npm workspaces, strict TS references, Docker Compose dev/prod, Nginx reverse proxy                                                                                                                                                                                                                       | ✅ Complete |  ✅ Verified  | Port `30000` via Nginx, Port `5174` direct Vite.                                                                                                                                               |
| **Phase 1: Database & Auth**                                                                                            | Supabase PostgreSQL, RLS multi-tenant policies, auth trigger, Inbucket email mock                                                                                                                                                                                                                                 | ✅ Complete |  ✅ Verified  | Clean separation of profiles and system auth users.                                                                                                                                            |
| **Phase 1.1: Settings & Export**                                                                                        | User profile, Lakh/Crore vs Million toggle, full JSON/CSV portfolio backup & restore                                                                                                                                                                                                                              | ✅ Complete |  ✅ Verified  | Dedicated `/settings` page with system health checks.                                                                                                                                          |
| **Phase 2: Portfolio & Valuation**                                                                                      | India-First Lakh/Crore (`₹ L / Cr`) formatting, asset class allocation, pure domain valuation                                                                                                                                                                                                                     | ✅ Complete |  ✅ Verified  | Zero floating-point drift with integer paise.                                                                                                                                                  |
| **Phase 2.1: CAS Import Engine**                                                                                        | Client-side in-memory NSDL/CDSL CAS PDF extraction, password decryption (PAN+DOB), ISIN matching                                                                                                                                                                                                                  | ✅ Complete |  ✅ Verified  | Client-side parsing ensures total privacy.                                                                                                                                                     |
| **Phase 3: Transactions & Cashflow**                                                                                    | Chronological audit ledger, trade-holding sync with weighted average cost & realized gains                                                                                                                                                                                                                        | ✅ Complete |  ✅ Verified  | Inflow/outflow tracking, capital gains tags.                                                                                                                                                   |
| **Phase 3.1: Loans & Liabilities**                                                                                      | Mortgages, EMIs, collateral linking, LTV ratios, and true Net Worth reconciliation                                                                                                                                                                                                                                | ✅ Complete |  ✅ Verified  | Complete `/liabilities` dashboard with debt KPIs.                                                                                                                                              |
| **Phase 4: Performance Analytics**                                                                                      | Newton-Raphson XIRR solver, CAGR, SVG trajectory chart, Nifty 50 TRI alpha, rebalance radar                                                                                                                                                                                                                       | ✅ Complete |  ✅ Verified  | Full `/analytics` dashboard with Indian benchmarks.                                                                                                                                            |
| **Phase 5: Financial Goals**                                                                                            | Inflation-adjusted target corpus math, reverse SIP calculator, emergency fund runway buffer                                                                                                                                                                                                                       | ✅ Complete |  ✅ Verified  | Complete `/goals` dashboard with milestone cards.                                                                                                                                              |
| **Phase 6A: Multi-Demat & Family**                                                                                      | Legal entities (Self, Spouse, HUF, Child, Parent), multi-broker accounts (Zerodha, Groww, ICICI Direct), multi-entity Section 112A tax benefits, goal beneficiaries & joint liabilities                                                                                                                           | ✅ Complete |  ✅ Verified  | Migrations 7 & 8 applied; domain math & application use cases complete; full frontend UI integrated in `/portfolio`, `/analytics`, `/transactions`, `/goals`, `/liabilities`, and `/settings`. |
| **Phase 6.2: Broker CSV Importers**                                                                                     | Direct tradebook & holdings CSV parsers for Zerodha (Kite & Console) and Groww (Holdings & Orders), Zero Float drift BigInt paise calculation                                                                                                                                                                     | ✅ Complete |  ✅ Verified  | Direct statement dropzone in Import CAS modal.                                                                                                                                                 |
| **Phase 7: Admin Portal & Access Control**                                                                              | Centralized user directory, platform-level RBAC (super_admin, support_admin, auditor), user lifecycle management (suspend, reactivate, invite, password reset), append-only immutable audit trail, zero-knowledge financial isolation boundary                                                                    | ✅ Complete |  ✅ Verified  | Migration 9 applied; clean architecture domain/app layers complete; full frontend UI integrated at `/admin` with AdminGuard protection.                                                        |
| **Phase 8: Admin View-as-User & Support Mode**                                                                          | Secure, auditable admin troubleshooting impersonation mode with zero credential swapping, untouched private table RLS, server security-definer RPCs, 15-minute TTL countdown timer, mutation locks, and immutable audit logs                                                                                      | ✅ Complete |  ✅ Verified  | Migration 10 applied; pure domain invariants, application use cases, Supabase adapter, context, SupportModeBanner, ViewAsUserModal, and PortfolioPage integration complete.                    |
| **Phase 9.1: Local Persistence & Decoupling**                                                                           | Local SQLite schema (12 tables), composite foreign keys, dynamic RepositoryProvider injection, in-memory SQLite parity tests, and atomic restore                                                                                                                                                                  | ✅ Complete |  ✅ Verified  | Eliminates direct Supabase coupling from UI pages; enables 100% offline persistence. 303/303 tests passing.                                                                                    |
| **Phase 9.2: Mobile Responsive UI & Touch**                                                                             | Adaptive navigation (bottom tab bar on mobile, sidebar on desktop), responsive cards for holdings/transactions, touch targets $\ge 44\text{px}$, responsive SVG trajectory chart                                                                                                                                  | ✅ Complete |  ✅ Verified  | Mobile phone (< 768px) and touch tablet ergonomics with safe-area insets. 316/316 tests passing.                                                                                               |
| **Phase 10: Cross-Platform Desktop & Mobile Runtime**                                                                   | Tauri 2 compilation for Desktop (Win, Mac, Linux) & Mobile (Android, iOS) with OS sandboxing, native file dialogs, runtime detection, and SQLite bridge                                                                                                                                                           | ✅ Complete |  ✅ Verified  | Scaffolding, runtime detection, native file dialogs, SQLite bridge, desktop titlebar, 332 tests passing.                                                                                       |
| **Phase 10.6: Multi-Platform Installers & CI Pipeline**                                                                 | Windows NSIS `.exe` / `.msi` and Android signed `.apk` automated GitHub Actions workflow, Node 22 upgrade, high-resolution multi-platform icon generator                                                                                                                                                          | ✅ Complete |  ✅ Verified  | `.github/workflows/build-installers.yml`, `scripts/generate-icons.py`, multi-res `.ico`/`.icns`, Android mipmaps, Web PWA icons.                                                               |
| **Phase 10.7: LAN Testing & Dynamic Server Connection**                                                                 | Dynamic server switcher (`ServerConnectionSettings`), transparent Supabase proxy client, automated Windows port forwarding                                                                                                                                                                                        | ✅ Complete |  ✅ Verified  | Connect mobile/desktop to LAN IP with zero rebuilds. `docs/development/lan-testing.md`, `setup-lan-portproxy.ps1`. 356 tests passing.                                                          |
| **Phase 11: QA Cloud Hosting & Zero-Cost Architecture**                                                                 | Step-by-step production-parity QA deployment plan, ₹0 billing guarantee (Supabase Free + Spend Cap + Cloudflare Pages), anonymized 3-tier seed script, 7-day inactivity keep-alive workflow                                                                                                                       | ✅ Complete |  ✅ Verified  | `docs/deployment/qa-environment-hosting.md`, `supabase/seed_qa.sql`, `.github/workflows/keep-qa-alive.yml`.                                                                                    |
| **Phase 12: Unified Multi-Currency & CAMS/KFintech Integration**                                                        | Single active visual currency display without FX drift, dynamic symbol reactivity across forms/tables, CAMS & KFintech CAS parser domain engine & UI surface                                                                                                                                                      | ✅ Complete |  ✅ Verified  | Steps 1 & 2 complete; CAMS & KFintech UI and test fixtures active. 362 tests passing.                                                                                                          |
| **Phase 13: Holding Valuations & Dynamic Asset Re-evaluation**                                                          | Valuation & quantity update modal across all asset classes (Real Estate appraisal tracking, SGBs, Equities, Mutual Funds, Private Equity)                                                                                                                                                                         | ✅ Complete |  ✅ Verified  | `UpdateHoldingValuesUseCase`, `EditHoldingModal.tsx`, desktop table & mobile card integrations. 362 tests passing.                                                                             |
| **Phase 14: Household Accounting, Tax 112A & Alerts**                                                                   | Inter-account cashflow double-entry (`FIN-TXN-01`), Emergency runway & household alert engine (`FIN-ALERT-01`), Section 112A LTCG tax harvesting simulator (`TAX-112A-01`)                                                                                                                                        | ✅ Complete |  ✅ Verified  | Pure domain engines, Supabase migrations, Analytics & Home integrations.                                                                                                                       |
| **Phase 15: Family Document Vault (`VAULT-DOC-01`)**                                                                    | Private household RLS storage bucket (`family-vault`), `family_documents` table, SQLite parity, `DocumentsPage` & `UploadDocumentModal`                                                                                                                                                                           | ✅ Complete |  ✅ Verified  | Migration 16, `ManageDocumentVaultUseCase`, `/documents` route & renewal tracking.                                                                                                             |
| **Phase 16: Real Estate, Bundle Splitting, Mobile Quick-Add & A11Y (`UX-02`–`UX-04`, `PERF-01`, `A11Y-01`, `DESK-01`)** | Dedicated `/real-estate` LTV & rental yield engine, `PortfolioPage` modularization, lazy `pdfjs-dist` & route splitting, mobile Quick-Add vault/real-estate actions, accessible SVG data-table fallbacks, and `Ctrl+K` Command Palette                                                                            | ✅ Complete |  ✅ Verified  | `tsc -b` 0 errors, 78/78 test files (389/389 tests) passing, production `vite build` green.                                                                                                    |
| **Phase 17: Reconciliation, Projections, Alerts, Prepayments, Recurring Rules & Privacy**                               | CAS ↔ Broker tradebook reconciler, Goal step-up SIP projection curves, Automated Household Alerts (`FIN-ALERT-02`), Compound point-in-time loan amortization & prepayment simulator, Recurring SIP/EMI rules, `AnalyticsPage` modularization, and Member-Level Privacy Controls (`shared_family` vs `owner_only`) | ✅ Complete |  ✅ Verified  | `tsc -b` 0 errors, 89/89 test files (412/412 tests) passing, production `vite build` green.                                                                                                    |
| **Phase 18A: Responsive Modal Shell & Household-Rooted Ownership**                                                      | `<ResponsiveModalShell>` across 23 modals/sheets, `household_id` tenancy (`primary_owner`, `admin`, `member`, `viewer`), `holding_owners` & `liability_parties` 100% share triggers, SHA-256 `household_invitations`, `<household_id>/...` Storage RLS, `HouseholdProvider` & `JointOwnershipEditor`              | ✅ Complete |  ✅ Verified  | Migrations `000020`–`000024` applied; pgTAP suite `03` + `HouseholdAccessControl.test.tsx` green.                                                                                              |
| **Phase 18B & 18C (Core): Security Hardening & Capacitor Android Shell**                                                | Security remediation (`000017`–`000019`), `in.wealthnest.app` Capacitor Android project, Keystore-backed `capacitorSecureStorage`, Android back-button & virtual keyboard ergonomics, `network_security_config.xml` TLS enforcement, `allowBackup="false"`                                                        | ✅ Complete |  ✅ Verified  | `ConnectionManager` wired to Keystore storage; `cap sync android` & Edge Function CORS verified.                                                                                               |
| **Phase 18D (Core) & Data Reset: Atomic Financial RPCs & Selective Reset**                                              | Transactional `record_emi_payment_atomic`, `record_asset_valuation_atomic`, `record_transaction_atomic` (`FOR UPDATE` row locks), plus audited `reset_household_financial_data` with dependency warnings                                                                                                          | ✅ Complete |  ✅ Verified  | Migrations `000025`–`000026` applied; pgTAP suite `04_atomic_financial_rpcs.sql` green.                                                                                                        |
| **Plan Monetization (Phases 1 & 2): Plan Tiers, Quotas & Upgrade Queue**                                                | `free` / `pro` / `family` household tiers, PostgreSQL quota triggers + frontend `PlanLimitModal` (including `?action=new` deep-link checks), admin per-household quota overrides, upgrade request queue, and 1-step admin plan provisioning                                                                       | ✅ Complete |  ✅ Verified  | Migrations `000027`–`000028` & `000030`; pgTAP suite `05` + `PlanQuotaEnforcement.test.tsx` green.                                                                                             |
| **Phase 19 (19A–19D): Progressive Onboarding & Personalized Calibration**                                               | Versioned 3-step `/onboarding` wizard, `user_financial_profiles` + `user_preferences`, zero-PII `localStorage` DPDP guardrails, personalized emergency runway / retirement / allocation insights, brand logo alignment (`b0cd15c`), `react-router-dom` `^7.18.7` security upgrade                                 | ✅ Complete |  ✅ Verified  | Migrations `000029`–`000030`; pgTAP suite `06` (`106/106` DB assertions) + `105` Vitest suites green.                                                                                          |

---

## 🛠️ Completed Work Details

### 1. Recent Bug Fixes & System Stability

- **401 Unauthorized Console Errors (Resolved)**:
  - Configured valid local Supabase anon key in `apps/web/src/lib/supabase/client.ts`.
  - Added instant bypass in `apps/web/src/lib/supabase/user.adapter.ts` for unauthenticated/demo visitors (`demo-` prefix) to prevent invalid UUID queries to PostgreSQL.
  - Set `envDir` in `apps/web/vite.config.ts`.
  - Confirmed all Supabase REST API queries return `HTTP 200 OK`.
- **504 Outdated Optimize Dep (Resolved)**:
  - Cleared stale Vite cache and updated dependency optimization configuration.

### 2. Phase 6A: Multi-Demat & Family Portfolios (Completed Layers)

- **Database Layer (`supabase/migrations/20260101000007_family_entities_and_accounts.sql`)**:
  - `family_members` table: `id`, `user_id`, `name`, `relationship` (`self`, `spouse`, `huf`, `child`, `parent`, `other`), `pan_masked`, `color_hex`, `is_primary`, `notes`, timestamps.
  - `portfolio_accounts` table: `id`, `user_id`, `member_id`, `account_name`, `broker_name` (Zerodha, Groww, Upstox, ICICI Direct, etc.), `depository` (`CDSL`, `NSDL`, `CAMS`, etc.), `account_type` (`demat`, `mutual_fund_folio`, `savings_bank`, `ppf_epf`), timestamps.
  - Extended `holdings` and `transactions` tables with `member_id` and `account_id` foreign keys and indices.
  - Row-Level Security (RLS) policies enabled for strict tenant isolation.
  - Migration successfully applied to local PostgreSQL container `supabase_db_wealthnest`.
- **Domain Layer (`packages/domain`)**:
  - `packages/domain/src/family/family-types.ts`: typed domain models for family members, accounts, distributions, and entity tax summaries.
  - `packages/domain/src/family/family-wealth-calculator.ts`:
    - Pure functional calculation of total family wealth, per-member distribution, and per-account distribution.
    - **Multi-Entity Section 112A Tax Segregation**: Quantifies the **HUF Tax Harvest Benefit** (where splitting capital gains across Self and HUF yields separate ₹1.25 Lakh tax exemptions, saving ₹15,625 in tax per year).
  - Unit tests in `packages/domain/src/__tests__/family-portfolio.test.ts` (100% passing).
- **Application Layer (`packages/application`)**:
  - `packages/application/src/ports/family-repository.port.ts`: `FamilyRepositoryPort`, `FamilyMemberDto`, `PortfolioAccountDto`.
  - Extended `TransactionDetailDto` and `CreateTransactionParams` in `packages/application/src/ports/transaction-repository.port.ts` with `memberId` and `accountId`.
  - `packages/application/src/use-cases/manage-family.ts`: `GetFamilyPortfolioSummaryUseCase`, `ManageFamilyMembersUseCase`, `ManagePortfolioAccountsUseCase`.
  - Extended `HoldingDetailDto` and `CreateHoldingParams` with `memberId` and `accountId`.
  - Unit tests in `packages/application/src/__tests__/family-use-case.test.ts` (100% passing).
- **Frontend UI Layer (`apps/web`)**:
  - `apps/web/src/lib/supabase/family.adapter.ts`: Supabase repository adapter with local storage & rich demo fallback (`mem-self`, `mem-spouse`, `mem-huf`, `mem-child`, `acc-zerodha`, `acc-groww`, `acc-icici`, `acc-cams`, `acc-sbi-ppf`).
  - `apps/web/src/lib/family/family-context.tsx`: Global family state managing active entity (`selectedMemberId`), Demat filter (`selectedAccountId`), summary calculation, and full CRUD operations.
  - `apps/web/src/components/family/FamilyFilterBar.tsx`: Responsive entity switcher with pills (`👨‍👩‍👧‍👦 Combined Family`, `👤 Self`, `💍 Spouse`, `🏛️ HUF`, `👶 Child`), scoped Demat selector, and management trigger.
  - `apps/web/src/components/family/FamilyDistributionWidget.tsx`: Multi-segment wealth allocation bar, entity card grid, and the Budget 2024 HUF Section 112A Tax Shield banner.
  - `apps/web/src/components/family/ManageFamilyModal.tsx`: Dual-tab modal for adding/deleting family entities and Demat/MF folios.
  - `apps/web/src/pages/SettingsPage.tsx`: Dedicated "Family & Demats" settings tab with registered entities, connected Demats, and Section 112A tax shield advisory.
  - `apps/web/src/pages/PortfolioPage.tsx`: Integrated filter bar, family distribution widget, dynamic holdings scoping by member & Demat account, and table entity/broker badges.
  - `apps/web/src/components/portfolio/AddHoldingModal.tsx`: Legal Entity and Demat account selectors with member-scoped broker filtering.
  - `apps/web/src/components/portfolio/ImportCasModal.tsx` & `cas-import.adapter.ts`: Entity and Demat assignment card during CAS statement preview, persisting `member_id` and `account_id` to imported positions and transactions.
  - `apps/web/src/pages/AnalyticsPage.tsx`: Integrated filter bar, dynamic scoping of XIRR, CAGR, benchmark alpha, asset allocation radar, and HUF Section 112A annual exemption indicator.
  - `apps/web/src/pages/TransactionsPage.tsx` & `RecordTransactionModal.tsx`: Integrated filter bar, cashflow KPIs scoped to entity, audit table entity & broker badges, and entity/account assignment on new transactions.
  - `apps/web/src/pages/GoalsPage.tsx` & `AddGoalModal.tsx`: Integrated filter bar, beneficiary badges on milestones (`Krisha Vaghela`, `Ketan Vaghela`, `Shamalbhai Vaghela HUF`), family member entity selection in add goal modal, and entity-scoped goal progress and emergency runway.
  - `apps/web/src/pages/LiabilitiesPage.tsx` & `AddLiabilityModal.tsx`: Integrated filter bar, primary borrower and joint co-borrower tags (`Ketan Vaghela` + `Joint: Parul Vaghela`), entity-scoped Net Worth and debt calculations, and borrower selectors in add/edit liability modal.
  - `apps/web/src/__tests__/FamilyPortfolio.test.tsx`: Comprehensive integration test suite (16 tests) covering components, modal interactions, CAS preview tagging, and page integration for Portfolio, Settings, Transactions, Analytics, Goals, and Liabilities.

### 3. Automated Live Stock CMP Feed (NSE/BSE) & AMFI Synchronization (Phase 5A Expansion)

- **Domain Layer (`packages/domain/src/market/nse-bse-cmp.ts`)**:
  - `getIndianMarketSession`: Evaluates IST (UTC+5:30) trading sessions (`OPEN` 09:15-15:30 IST, `PRE_MARKET` 09:00-09:15 IST, `POST_MARKET` 15:30-16:00 IST, `CLOSED`, `WEEKEND`).
  - `normalizeIndianTicker`: Standardizes symbols and exchange tags (`RELIANCE.NS`, `NSE:TCS`, `500325.BO`).
  - `createStockCmpRecord`: Guarantees Zero Floating-Point Drift using integer paise (`BigInt` integer cents).
  - `parseYahooQuoteJson` & `matchHoldingToStockCmp`: Real-time chart/quote parser with ISIN and symbol matching.
  - Unit tests in `packages/domain/src/__tests__/nse-bse-cmp.test.ts` (11 passing tests).
- **Application Layer (`packages/application`)**:
  - Enhanced `MarketDataPort` & `MarketQuoteDto` with `ticker`, `previousCloseCents`, `dayHighCents`, `dayLowCents`, `volume`, and market session queries.
  - `RefreshMarketQuotesUseCase`: Aggregates multi-asset quotes across both NSE/BSE equities and AMFI mutual funds, providing breakdown metrics (`equitiesCount`, `mutualFundsCount`, `marketSession`).
  - Unit tests in `packages/application/src/__tests__/market-data-use-case.test.ts` (100% passing).
- **Web Adapter & Reactive Hook (`apps/web/src/lib/market/`)**:
  - `apps/web/src/lib/market/market-data.adapter.ts`: Enhanced with Indian securities baseline dictionary (`RELIANCE`, `TCS`, `HDFCBANK`, `INFY`, `TATAMOTORS`, `SBIN`, `ICICIBANK`, `BHARTIARTL`, `SGB-2028`, `PPFAS-FLEXI`, `BANDHAN-LM`, etc.), realistic market micro-tick simulation during open hours, and 15s caching.
  - `apps/web/src/lib/market/useLiveMarketFeed.ts`: Custom React hook providing automated background polling intervals, session status updates, and synchronized quote maps.
- **Frontend UI Layer (`apps/web/src/pages/PortfolioPage.tsx`)**:
  - Live Indian Market (NSE/BSE) Session Status Badge (`🟢 NSE/BSE: OPEN` or `⚪ NSE/BSE: CLOSED (11:23 IST)`).
  - Live Auto-Polling Toggle Button (`Auto-Poll: ON / OFF`) with pulsing radar animation.
  - Multi-Asset Quote Refresh button (`Refresh Quotes (NSE & AMFI)`) and detailed feedback banner.
  - Real-time CMP and Day Change percentage indicators in Direct Equities and All Assets views.
  - Integration tests in `apps/web/src/__tests__/LiveMarketFeed.test.tsx` and `apps/web/src/__tests__/PortfolioPage.test.tsx`.

### 4. Broker Tradebook CSV Importers (Zerodha Kite & Groww)

- Dedicated CSV statement parsers for Zerodha Kite Holdings, Zerodha Console Tradebook, Groww Holdings, and Groww Orders exports with Zero Floating-Point drift paise precision.
- Application use case `ImportBrokerCsvUseCase` mapping executions into domain holdings and transactions with family member and account assignment.
- 3-way format selector in `ImportCasModal.tsx` (`CAS PDF`, `Zerodha Kite CSV`, `Groww CSV`) with drag-and-drop dropzone and fixture load buttons.

### 5. Platform Administration & Support Mode (Phases 7 & 8)

- Platform-level RBAC (`super_admin`, `support_admin`, `auditor`) with tamper-proof forensic audit trail at `/admin`.
- Support Impersonation Mode ("View as User") with zero token swapping, untouched table RLS, 15-minute countdown banner, mutation locks, and immutable audit logging.

### 6. Dedicated Authentication Pages (Phase 8.1)

- Dedicated `/signup` and `/login` routes with split-screen branding, client-side validation, password visibility toggles, terms modal, and email verification screen.

### 7. Documentation & User Guide Expansion

- 10 complete user guide chapters in `docs/userGuide/` covering Getting Started, Family & Demats, Portfolio Management, Transactions & Cashflow, Financial Goals, Loans & Liabilities, Analytics & Tax, Settings & Data Management, Admin Portal, and Support Impersonation.
- Comprehensive QA test specifications across all 15 phases in `docs/QA/`.

---

## ⏳ Current Work In Progress & Pending Backlog

### Phase 9.1: Local-First Persistence & Repository Decoupling (The Foundation) — ✅ COMPLETE

- [x] **Remediation P0: Financial History, Cross-User Isolation & Atomic Restore Engine**
  - Standardized financial precision rules (`packages/domain/src/portfolio/precision-rules.ts`): quantity $\le 8$ decimal places, integer paise, separation of `unitCostPaise` (cost per share) and `currentValuationPaise` (aggregate market value), basis points return percentage.
  - Implemented cross-user and cross-household isolation invariants (`packages/domain/src/admin/cross-user-isolation.ts`).
  - Hardened deep backup validation (`ValidateAndParseBackupUseCase`): checks version `1.0.0`, duplicate IDs, malformed records, and cross-entity relational integrity.
  - Implemented `RestorePortfolioFromBackupUseCase` (`packages/application/src/use-cases/restore-portfolio-from-backup.ts`) with rollback safety and atomic execution.
  - Implemented `SupabaseBackupAdapter` (`apps/web/src/lib/supabase/backup.adapter.ts`) implementing `BackupPort`.
  - Wired `SettingsPage.tsx` restore button to real async restore use case with progress indicator and error reporting.
  - Verified historical net worth multi-year timeline reproducibility in pure domain calculator.
- [x] **Milestone 9.1A: Local SQLite Schema & Migration Engine**
  - Local SQLite schema with 12 relational tables, composite foreign keys `(user_id, entity_id)` for engine-level isolation.
  - Implemented 7 concrete SQLite repository adapters (`SqliteHoldingAdapter`, `SqliteTransactionAdapter`, `SqliteLiabilityAdapter`, `SqliteGoalAdapter`, `SqliteFamilyAdapter`, `SqliteAssetClassAdapter`, `SqliteBackupAdapter`).
- [x] **Milestone 9.1B: Dynamic Repository Decoupling**
  - Centralized `RepositoryProvider` and repository hooks (`useRepositories()`, `useHoldingRepository()`, etc.) fully decoupling `apps/web/src/` from `new Supabase*Adapter()`.
  - 6 in-memory SQLite test suites (20 tests) verifying schema, cross-user isolation, CRUD, atomic backup/restore, rollback safety, and DI context.

### Phase 9.2: Mobile Responsive UI & Touch Ergonomics — ✅ COMPLETE

- [x] **Milestone 9.2A: Adaptive Navigation Shell**
  - Responsive bottom navigation bar (`BottomNavigationBar.tsx`) for mobile viewports $< 768\text{px}$ with safe-area insets (`env(safe-area-inset-bottom)`).
  - Responsive collapse/hide for desktop `Sidebar` (`hidden md:flex md:w-64`).
- [x] **Milestone 9.2B: Mobile Card Presentations & Touch Target Enforcement**
  - Stacked `HoldingCard` and `TransactionCard` list views replacing wide HTML tables on screens $< 640\text{px}`via`useIsMobile`.
  - Minimum $44 \times 44\text{px}$ touch target enforcement on all buttons, links, and modal inputs.
  - Responsive SVG trajectory chart with dynamic container scaling and zero `min-w-[600px]` overflow.
  - Non-blocking, accessible `ConfirmActionModal` replacing browser `window.confirm`.

### Phase 10: Native Cross-Platform Desktop & Mobile Runtime (Tauri 2) — ✅ COMPLETE

- [x] **Milestone 10.1: Native Tauri 2 Desktop Runtime**
  - Desktop bundle configuration and capabilities (`src-tauri/tauri.conf.json`, `src-tauri/Cargo.toml`, `src-tauri/src/lib.rs`, `src-tauri/capabilities/default.json`).
  - Frameless draggable desktop titlebar (`DesktopTitlebar.tsx`) with minimize, maximize, and close controls integrated into `AppShell.tsx`.
  - Native file save and open dialogs (`tauri-file-dialog.ts`) with browser Blob fallback.
  - Concrete Tauri SQLite adapter (`tauri-sqlite-adapter.ts`) implementing application `SqliteDatabase` port.
- [x] **Milestone 10.2: Native Tauri 2 Mobile Runtime**
  - Android & iOS entry point (`src-tauri/src/lib.rs` mobile attribute).
  - Adaptive runtime & platform detection (`tauri-runtime.ts` detecting `isTauri()`, `getAppPlatform()`, `isTauriDesktop()`, `isTauriMobile()`).
  - Safe area insets for mobile gesture bars and touch targets.
- [x] **Milestone 10.3: Automated Test Matrix & Verification**
  - 4 new test suites (16 tests): `TauriRuntimeDetection.test.ts`, `TauriFileDialog.test.ts`, `TauriSqliteDatabase.test.ts`, `DesktopTitlebar.test.tsx`.
  - Total monorepo tests: **332 passed out of 332 tests across 65 test files**.
- [x] **Milestone 10.4: Native Linux Docker Builder & Debian Package (.deb)**
  - Dockerized isolated toolchain (`infra/docker/Dockerfile.tauri`) bundling Rust, Node 20, GTK3, WebKitGTK 4.1, and Tauri 2 CLI.
  - Automated build script `scripts/build-desktop-docker.sh` and npm script `npm run desktop:docker`.
  - Generated valid binary icons (`32x32.png`, `128x128.png`, `128x128@2x.png`, `icon.png`, `icon.ico`, `icon.icns`).
  - Successfully compiled and packaged `WealthNest_0.1.0_amd64.deb` (`2.99 MiB` deb, `6.2 MiB` release binary) verified via `dpkg-deb`.

---

## 🎯 Prioritized Pending Backlog (Phase 10.5 — End-to-End Native Polish & Verification)

|     Priority      |   Task ID   | Scope & Deliverable                                                                           | Target Files / Modules                                                                                                                                                               |   Status    |
| :---------------: | :---------: | :-------------------------------------------------------------------------------------------- | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :---------: |
| **P0 (Critical)** | **TASK-01** | **Implement `SqliteCasImportAdapter` for Local/Offline Mode**                                 | `packages/application/src/persistence/sqlite/sqlite-repositories.ts`<br>`packages/application/src/ports/cas-import.port.ts`<br>`apps/web/src/lib/persistence/repository-context.tsx` | ✅ Complete |
| **P0 (Critical)** | **TASK-02** | **Wire `RepositoryProvider` to Auto-Select SQLite in Tauri Runtime**                          | `apps/web/src/lib/persistence/repository-context.tsx`<br>`apps/web/src/lib/tauri/tauri-sqlite-adapter.ts`<br>`apps/web/src/App.tsx`                                                  | ✅ Complete |
|   **P1 (High)**   | **TASK-03** | **Wire Native File Dialogs (`saveTextFile` / `openTextFile`) into `SettingsPage`**            | `apps/web/src/pages/SettingsPage.tsx`<br>`apps/web/src/lib/tauri/tauri-file-dialog.ts`                                                                                               | ✅ Complete |
|   **P1 (High)**   | **TASK-04** | **Mobile/Background Lifecycle Polling Pause in `useLiveMarketFeed`**                          | `apps/web/src/lib/market/useLiveMarketFeed.ts`<br>`docs/QA/phase-10-desktop-mobile-runtime-verification.md`                                                                          | ✅ Complete |
|  **P2 (Medium)**  | **TASK-05** | **Multi-Platform Native Build Automation (`scripts/build-android.sh`, `Dockerfile.android`)** | `scripts/build-android.sh`<br>`infra/docker/Dockerfile.android`<br>`package.json`                                                                                                    | ✅ Complete |
|   **P3 (Low)**    | **TASK-06** | **Synchronize QA Trackers & Root Documentation Status**                                       | `docs/QA/README.md`<br>`docs/QA/phase-9-1-local-persistence-decoupling-verification.md`<br>`README.md`<br>`docs/architecture.md`                                                     | ✅ Complete |

### Detailed Pending Checklist

- [x] **[P0] TASK-01: Implement `SqliteCasImportAdapter` (`CasImportRepositoryPort`)**
  - Implemented `SqliteCasImportAdapter` in `packages/application/src/persistence/sqlite/sqlite-repositories.ts` supporting idempotent NSDL/CDSL CAS and Zerodha/Groww CSV imports into local SQLite with integer paise precision and family/account assignment.
  - Added unit test `TC-9.1-03G` in `packages/application/src/__tests__/sqlite-repositories.test.ts`.
- [x] **[P0] TASK-02: Auto-Bootstrap SQLite `RepositoryBundle` in Tauri Runtime**
  - Updated `RepositoryProvider` (`apps/web/src/lib/persistence/repository-context.tsx`) with `createSqliteRepositoryBundle()` so that when `isTauri()` is `true` (or `mode === 'sqlite'`), it automatically initializes `TauriSqliteAdapter` and injects all 8 `Sqlite*Adapter` instances.
  - Added unit test `TC-9.1-03D` in `apps/web/src/__tests__/RepositoryProvider.test.tsx`.
- [x] **[P1] TASK-03: Integrate Tauri Native File Dialogs in `SettingsPage.tsx`**
  - Wired `saveTextFile()` and `openTextFile()` from `apps/web/src/lib/tauri/tauri-file-dialog.ts` into `SettingsPage.tsx` for JSON backup and CSV exports/restores, with automatic browser fallback in web mode.
- [x] **[P1] TASK-04: Background/Visibility Lifecycle Handling in `useLiveMarketFeed.ts`**
  - Added `visibilitychange` listener (`document.visibilityState`) in `apps/web/src/lib/market/useLiveMarketFeed.ts` to pause auto-polling when backgrounded/minimized and resume when foregrounded.
  - Added unit test in `apps/web/src/__tests__/LiveMarketFeed.test.tsx`.
- [x] **[P2] TASK-05: Android & Desktop Build Automation (`scripts/build-android.sh` & `Dockerfile.android`)**
  - Track 1 (Linux `.deb`) is compiled and verified (`WealthNest_0.1.0_amd64.deb` via `scripts/build-desktop-docker.sh`).
  - Added automated Android APK/AAB build script `scripts/build-android.sh` (supporting both local host SDK/NDK and zero-install Docker builder `infra/docker/Dockerfile.android` via `npm run android:build` / `npm run android:docker`).
- [x] **[P3] TASK-06: Documentation & QA Index Synchronization**
  - Updated `docs/QA/README.md`, `docs/QA/phase-9-1-local-persistence-decoupling-verification.md`, `README.md`, `docs/architecture.md`, and `docs/cost/costAnalysis.md`.
- [x] **[P0] TASK-07: Multi-Platform Installers & Production CI Pipeline (Phase 10.6)**
  - Windows NSIS `.exe` / `.msi` and Android signed `.apk` pipeline in `.github/workflows/build-installers.yml`.
  - Upgraded CI runner and local Dockerfile to Node 22 for native `node:sqlite`.
  - Icon generator script `scripts/generate-icons.py` creating high-res `.ico`, `.icns`, Android mipmaps, and Web PWA icons.
- [x] **[P0] TASK-08: LAN Multi-Device Connection & Dynamic Server Switcher (Phase 10.7)**
  - Configured `server-config.ts` and `connection-manager.ts` for dynamic Supabase client switching.
  - Added `ServerConnectionSettings.tsx` to Settings page with 3 dedicated test suites.
  - Documented LAN testing in `docs/development/lan-testing.md` and automated Windows portproxy setup.
- [x] **[P1] TASK-09: QA Cloud Hosting Guide & Anonymized Seed Dataset (Phase 11)**
  - Created step-by-step ₹0/month QA hosting guide (`docs/deployment/qa-environment-hosting.md`).
  - Created 3-tier modular seed script (`supabase/seed_qa.sql`) with anonymized Sharma and Verma personas, full trade history, SIPs, dividends, and loan amortization.
  - Created GitHub Actions keep-alive workflow (`.github/workflows/keep-qa-alive.yml`) to prevent 7-day Supabase auto-pause.

## 🎯 Prioritized Pending Backlog (Phase 12 — Visual Multi-Currency & CAMS/KFintech Integration)

|     Priority      |   Task ID   | Scope & Deliverable                                                       | Target Files / Modules                                                                                                                                                                                                                                               |          Status           |
| :---------------: | :---------: | :------------------------------------------------------------------------ | :------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :-----------------------: |
| **P0 (Critical)** | **TASK-10** | **Step 1 & 2 Visual Currency Unification Across Web UI**                  | `apps/web/src/lib/preferences/preferences-context.tsx`<br>`apps/web/src/pages/HomePage.tsx`<br>`apps/web/src/pages/LiabilitiesPage.tsx`<br>`apps/web/src/pages/PortfolioPage.tsx`<br>`apps/web/src/pages/TransactionsPage.tsx`<br>`apps/web/src/pages/GoalsPage.tsx` |        ✅ Complete        |
|   **P1 (High)**   | **TASK-11** | **Surface CAMS / KFintech e-CAS Support in `ImportCasModal.tsx`**         | `apps/web/src/components/portfolio/ImportCasModal.tsx`                                                                                                                                                                                                               |        ✅ Complete        |
|   **P1 (High)**   | **TASK-12** | **Wire Dynamic Currency in `AnalyticsPage.tsx` Tax Harvest Cards**        | `apps/web/src/pages/AnalyticsPage.tsx`                                                                                                                                                                                                                               |        ✅ Complete        |
| **P0 (Critical)** | **TASK-13** | **Enable Holding Valuation & Quantity Updates Across All Asset Classes**  | `packages/application/src/use-cases/update-holding-values.ts`<br>`apps/web/src/components/portfolio/EditHoldingModal.tsx`<br>`apps/web/src/components/portfolio/HoldingCard.tsx`<br>`apps/web/src/pages/PortfolioPage.tsx`                                           |        ✅ Complete        |
|   **P1 (High)**   | **TASK-14** | **Prevent Non-UUID Demo ID Queries in `LiabilitiesPage.tsx`**             | `apps/web/src/pages/LiabilitiesPage.tsx`                                                                                                                                                                                                                             |        ✅ Complete        |
|  **P2 (Medium)**  | **TASK-15** | **Automated Installers Workflow Execution (Windows .exe + Android .apk)** | `.github/workflows/build-installers.yml`                                                                                                                                                                                                                             | ✅ Complete (`v0.1.0-qa`) |
|  **P2 (Medium)**  | **TASK-16** | **Execute Phase 11 QA Cloud Deployment & Database Seed**                  | `docs/deployment/qa-environment-hosting.md`<br>`supabase/seed_qa.sql`                                                                                                                                                                                                |        ✅ Complete        |

### Detailed Pending Checklist

- [x] **[P0] TASK-10: Single Active Visual Currency Presentation (Step 1 & Step 2)**
  - Centralized `currencyCode` and `currencySymbol` reactive helpers in `PreferencesContext`.
  - Guaranteed 1:1 balance preservation (no FX conversion distortion).
  - Standardized forms, input adornments, subtotal footers, and table columns across Home, Liabilities, Portfolio, Goals, and Transactions.
- [x] **[P1] TASK-11: CAMS / KFintech UI Exposure in `ImportCasModal.tsx`**
  - Updated modal header and dropzone copy to explicitly list CAMS and KFintech Mutual Fund CAS support alongside NSDL/CDSL.
  - Added dedicated sample fixture button (`Load Sample CAMS / KFintech CAS (Bandhan, DSP, Nippon MF)`) for rapid 1-click test ingestion.
- [x] **[P1] TASK-12: Wire Dynamic Currency in `AnalyticsPage.tsx`**
  - Connected `usePreferences().currencySymbol` and `numberFormat` to tax harvesting opportunities (`Save ~${currencySymbol}...`).
- [x] **[P0] TASK-13: Holding Valuations & Quantity Updates (All Asset Classes)**
  - Implemented `UpdateHoldingValuesUseCase` in `packages/application`.
  - Created `EditHoldingModal.tsx` with dual mode: manual appraisal tracking for Real Estate, Gold, and Private Equity, and units/buy price editing for traded stocks & mutual funds.
  - Integrated into desktop tables and mobile `HoldingCard.tsx`.
- [x] **[P1] TASK-14: Fix Non-UUID Demo Loan Deletion on QA Supabase**
  - Added `localDemoLiabilities` state in `LiabilitiesPage.tsx` to prevent sending invalid `demo-loan-1` string to PostgreSQL `UUID` column.
- [x] **[P2] TASK-15: Trigger Automated Windows & Android Installers Build**
  - Created and pushed release tag `v0.1.0-qa` to origin triggering `.github/workflows/build-installers.yml`.
  - GitHub Actions successfully compiled, signed, and published release artifacts to [Release v0.1.0-qa](https://github.com/ketan14/wealthNest/releases/tag/v0.1.0-qa):
    - `WealthNest_0.1.0_x64-setup.exe` (Windows NSIS Setup)
    - `WealthNest_0.1.0_x64_en-US.msi` (Windows MSI Installer)
    - `wealthnest.exe` (Standalone Windows Executable)
    - `wealthnest-offline-signed.apk` (Signed Installable Android Package)
- [x] **[P2] TASK-16: Cloud QA Deployment Run & Seed Execution**
  - Pushed pending migration `20260101000016_family_document_vault.sql` to the linked remote QA Supabase project via `npx supabase db push`.
  - Executed `supabase/seed_qa.sql` against the remote QA database via `npx supabase db query --linked -f supabase/seed_qa.sql`, granting `super_admin` and seeding 5 family members, 6 holdings, 15 transactions, 1 liability, and 2 goals for `user@wealthnest.local` (`ca6f6948-898f-4ad7-ae18-cf6e06d9489e`).

---

## 🚀 Prioritized Next-Phase Implementation Backlog (Post-Phase 19 Roadmap)

|        Priority         |   Task ID   | Phase / Track                            | Scope & Deliverable                                                                                                                                                                                                                                                                                    | Target Files / Modules                                                                                                                                                                                                                                                            |   Status    |
| :---------------------: | :---------: | :--------------------------------------- | :----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | :---------: |
|    **P0 (Critical)**    | **TASK-17** | **Phase 18D (Part 2)**                   | **Remaining Atomic Financial Bulk & Ledger RPCs**: Implement `confirm_cas_import_batch_atomic` (`FIN-04`), `correct_transaction_atomic` (`FIN-03`), `restore_portfolio_atomic` (`FIN-05`), `transfer_between_accounts_atomic`, and `record_loan_prepayment_atomic`, replacing sequential client writes | `supabase/migrations/20260101000031_atomic_bulk_and_ledger_rpcs.sql`<br>`apps/web/src/lib/supabase/cas-import.adapter.ts`<br>`apps/web/src/lib/supabase/backup.adapter.ts`<br>`apps/web/src/lib/supabase/transaction.adapter.ts`<br>`supabase/tests/04_atomic_financial_rpcs.sql` | ⏳ Pending  |
|    **P0 (Critical)**    | **TASK-18** | **Phase 18B (`MOB-SEC-02`)**             | **Authenticated Browser `localStorage` PII Elimination & Mobile Isolation Matrix**: Stop mirroring `family_members` (`panMasked`, names), `portfolio_accounts`, and `legalName` to `localStorage` during authenticated Supabase sessions; add `TC-MOB-ISO-01`..`10` security assertions                | `apps/web/src/lib/supabase/family.adapter.ts`<br>`apps/web/src/lib/preferences/preferences-context.tsx`<br>`supabase/tests/07_mobile_isolation_matrix.sql`                                                                                                                        | ⏳ Pending  |
|      **P1 (High)**      | **TASK-19** | **Phase 18E (`DATA-04` / `MOB-SEC-03`)** | **Android Native Security Hardening**: Add `FLAG_SECURE` task-switcher/screenshot protection in `MainActivity.java`, `BiometricPrompt` app-lock gate on background resume, and production endpoint override lockdown (`!import.meta.env.DEV`)                                                          | `android/app/src/main/java/in/wealthnest/app/MainActivity.java`<br>`apps/web/src/lib/capacitor/biometric-lock.ts`<br>`apps/web/src/components/security/BiometricLockGate.tsx`<br>`apps/web/src/lib/config/server-config.ts`                                                       | ⏳ Pending  |
|      **P1 (High)**      | **TASK-20** | **Phase 18C / 18E (`AUTH-04`)**          | **Verified App Links, Deep-Link Callback Routing & Chrome Custom Tabs PKCE**: Wire `App.addListener('appUrlOpen')` for `/invite` and `/auth/*` callbacks, publish `/.well-known/assetlinks.json`, and enforce single-flight token refresh mutex                                                        | `apps/web/public/.well-known/assetlinks.json`<br>`apps/web/src/lib/capacitor/deep-link-handler.ts`<br>`apps/web/src/App.tsx`<br>`apps/web/src/lib/services/connection-manager.ts`                                                                                                 | ⏳ Pending  |
|      **P1 (High)**      | **TASK-21** | **Phase 18E (`NET-05` / `NET-06`)**      | **Android SAF File Picker, FCM Push Alerts & Play Store Release Packaging**: Verify SAF/Photo Picker temp-file cleanup, add `user_device_tokens` + `dispatch-push-notification` Edge Function, enable R8/ProGuard shrinking, and migrate CI signing to Play App Signing secrets                        | `supabase/migrations/20260101000032_device_push_tokens.sql`<br>`supabase/functions/dispatch-push-notification/index.ts`<br>`android/app/build.gradle`<br>`scripts/build-android.sh`                                                                                               | ⏳ Pending  |
|      **P1 (High)**      | **TASK-22** | **Monetization Phase 3**                 | **Self-Serve Subscription Billing (Razorpay)**: Integrate Razorpay Checkout (UPI / Cards / Netbanking) + HMAC-verified `razorpay-webhook` Edge Function + `household_subscriptions` & `billing_invoices` tables for instant `pro` / `family` upgrades & renewals                                       | `supabase/migrations/20260101000033_subscriptions_and_invoices.sql`<br>`supabase/functions/razorpay-create-order/index.ts`<br>`supabase/functions/razorpay-webhook/index.ts`<br>`apps/web/src/components/settings/PlanAndQuotasCard.tsx`                                          | ⏳ Pending  |
|     **P2 (Medium)**     | **TASK-23** | **Cloud Ops & SecOps**                   | **Cloud Auth Posture & CI Migration Verification**: Confirm `supabase-migration.yml` green run with rotated `SUPABASE_ACCESS_TOKEN`, and verify manual Supabase Cloud Dashboard Auth settings (HIBP breached-password check, custom SMTP, Auth rate limits)                                            | `.github/workflows/supabase-migration.yml`<br>`docs/security/security-remediation-checklist.md`                                                                                                                                                                                   | ⏳ Pending  |
| **P3 (Low / Deferred)** | **TASK-24** | **Phase 19E & Phase 18F**                | **Optional Progressive Profile Expansion & SQLCipher Offline Sync**: Feature-gated `phone` / `professional_details` / HMAC `pan` dedup (`19E`), and Keystore-encrypted `@capacitor-community/sqlite` offline outbox (`18F`)                                                                            | `packages/domain/src/onboarding/`<br>`packages/application/src/persistence/sqlite/`                                                                                                                                                                                               | ⏳ Deferred |

---

## 📈 Quality Gates & System Health

- **TypeScript Compilation**: `npm run type-check` (`tsc -b`) compiles with **0 errors**.
- **Automated Frontend & Domain Test Coverage**: **105 Vitest test suites** across `@wealthnest/domain`, `@wealthnest/application`, and `@wealthnest/web` — 100% green.
- **Database Security & RLS Test Coverage**: **6 pgTAP suites (`106/106` assertions)** across `31` sequential migrations (`20260101000000` → `20260101000030`), synchronized with `supabase/full_schema.sql`.
- **Dependency Security Audit**: `npm audit --omit=dev --audit-level=high` reports **0 high/critical vulnerabilities** (`react-router-dom` upgraded to `^7.18.7`).
- **Persona & Real-World Dogfooding**: Fully personalized to the **Vaghela Family** (`Ketan Vaghela`, `Parul Vaghela`, `Krisha Vaghela`, `Shamalbhai Vaghela HUF`, `Ramilaben Vaghela`) locally, with clean anonymized multi-household personas (`Arjun Sharma`, `Pooja Sharma`, `ops.admin@wealthnest.local`) for Cloud QA.
- **Active Environments & Endpoints**:
  - Cloud QA Supabase: `https://jdgucgsvvxcpxbeubqpi.supabase.co`
  - Web App (Local): `http://localhost:30000` (Nginx Proxy) / `http://localhost:5174` (Vite)
  - Local Supabase Stack (On-Demand Docker): Studio `http://localhost:54323`, DB `127.0.0.1:54322`, Kong API `http://127.0.0.1:54321`
