import { describe, it, expect, vi, beforeEach } from 'vitest';
import { SupabaseCasImportAdapter } from '../lib/supabase/cas-import.adapter';
import { SupabaseBackupAdapter } from '../lib/supabase/backup.adapter';
import { SupabaseFamilyAdapter } from '../lib/supabase/family.adapter';
import { supabase } from '../lib/supabase/client';

vi.mock('../lib/supabase/client', () => ({
  supabase: {
    rpc: vi.fn(),
    from: vi.fn(),
  },
}));

vi.mock('../lib/supabase/household-scope', () => ({
  resolveHouseholdIdForWrite: vi.fn(
    async (hhId?: string) => hhId || '11111111-1111-4111-8111-111111111111'
  ),
  syncRestrictedRecordGrants: vi.fn(async () => {}),
}));

describe('Stage 1: Atomic Bulk RPCs & Authenticated localStorage PII Hygiene', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    window.localStorage.clear();
  });

  it('calls confirm_cas_import_batch_atomic RPC for CAS batch imports (FIN-04)', async () => {
    vi.mocked(supabase.rpc).mockResolvedValueOnce({
      data: {
        success: true,
        imported: 2,
        updated: 1,
        failed: 0,
        wiped: 0,
        equities_imported: 1,
        equities_updated: 1,
        mutual_funds_imported: 1,
        mutual_funds_updated: 0,
      },
      error: null,
    } as never);

    const adapter = new SupabaseCasImportAdapter();
    const res = await adapter.upsertHoldingsFromCas({
      householdId: '11111111-1111-4111-8111-111111111111',
      userId: '22222222-2222-4222-8222-222222222222',
      provider: 'NSDL',
      statementDate: '2026-12-01',
      items: [
        {
          name: 'Reliance Industries',
          isin: 'INE002A01018',
          assetClassId: 'equity',
          quantity: 10,
          unitCostCents: 250000,
          currentValueCents: 2800000,
          currency: 'INR',
          selected: true,
        },
      ],
    });

    expect(res.success).toBe(true);
    if (res.success) {
      expect(res.value.imported).toBe(2);
      expect(res.value.updated).toBe(1);
    }
    expect(supabase.rpc).toHaveBeenCalledWith(
      'confirm_cas_import_batch_atomic',
      expect.objectContaining({
        p_household_id: '11111111-1111-4111-8111-111111111111',
      })
    );
  });

  it('propagates server quota/permission errors from confirm_cas_import_batch_atomic without falling back', async () => {
    vi.mocked(supabase.rpc).mockResolvedValueOnce({
      data: null,
      error: { code: 'P0001', message: 'PLAN_QUOTA_EXCEEDED: Free plan allows max 5 holdings.' },
    } as never);

    const adapter = new SupabaseCasImportAdapter();
    const res = await adapter.upsertHoldingsFromCas({
      householdId: '11111111-1111-4111-8111-111111111111',
      userId: '22222222-2222-4222-8222-222222222222',
      provider: 'NSDL',
      statementDate: '2026-12-01',
      items: [],
    });

    expect(res.success).toBe(false);
    if (!res.success) {
      expect(res.error.message).toContain('PLAN_QUOTA_EXCEEDED');
    }
  });

  it('calls restore_portfolio_atomic RPC for household backup restores (FIN-05)', async () => {
    vi.mocked(supabase.rpc).mockResolvedValueOnce({
      data: {
        success: true,
        restored_holdings: 3,
        restored_transactions: 5,
        restored_liabilities: 1,
        restored_goals: 2,
      },
      error: null,
    } as never);

    const adapter = new SupabaseBackupAdapter();
    const res = await adapter.restoreFromBackup('11111111-1111-4111-8111-111111111111', {
      version: '1.0.0',
      schema: 'wealthnest-portfolio-v1',
      exportedAt: new Date().toISOString(),
      user: {
        id: '22222222-2222-4222-8222-222222222222',
        email: 'owner@wealthnest.in',
        displayName: 'Owner',
        defaultCurrency: 'INR',
      },
      metrics: {
        totalHoldings: 0,
        totalTransactions: 0,
        totalLiabilities: 0,
        totalGoals: 0,
        totalAssetsCents: 0,
        totalLiabilitiesCents: 0,
        netWorthCents: 0,
      },
      holdings: [],
      transactions: [],
      liabilities: [],
      goals: [],
    });

    expect(res.success).toBe(true);
    if (res.success) {
      expect(res.value.restoredHoldings).toBe(3);
      expect(res.value.restoredGoals).toBe(2);
    }
    expect(supabase.rpc).toHaveBeenCalledWith(
      'restore_portfolio_atomic',
      expect.objectContaining({
        p_household_id: '11111111-1111-4111-8111-111111111111',
      })
    );
  });

  it('purges legacy family member PII from localStorage when loading an authenticated UUID household (MOB-SEC-02)', async () => {
    window.localStorage.setItem(
      'wealthnest_family_members',
      JSON.stringify([{ name: 'Secret', panMasked: 'ABCDE****F' }])
    );
    window.localStorage.setItem(
      'wealthnest_family_accounts',
      JSON.stringify([{ accountName: 'Zerodha' }])
    );

    const mockOrder = vi.fn().mockResolvedValue({ data: [], error: null });
    const mockEq = vi.fn().mockReturnValue({ order: mockOrder });
    const mockSelect = vi.fn().mockReturnValue({ eq: mockEq });
    vi.mocked(supabase.from).mockReturnValue({ select: mockSelect } as never);

    const adapter = new SupabaseFamilyAdapter();
    await adapter.getMembersByHousehold('11111111-1111-4111-8111-111111111111');

    expect(window.localStorage.getItem('wealthnest_family_members')).toBeNull();
    expect(window.localStorage.getItem('wealthnest_family_accounts')).toBeNull();
  });
});
