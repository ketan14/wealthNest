import { Result, ok, err } from '@wealthnest/shared';
import {
  TransactionRepositoryPort,
  TransactionDetailDto,
  CreateTransactionParams,
} from '@wealthnest/application';
import { RecordVisibility, TransactionType } from '@wealthnest/domain';
import { supabase } from './client';
import { toValidUuidOrNull } from './uuid-utils';
import { resolveHouseholdIdForWrite, syncRestrictedRecordGrants } from './household-scope';

interface JoinedTransactionRow {
  id: string;
  household_id: string;
  visibility: RecordVisibility;
  created_by: string | null;
  asset_id: string | null;
  type: string;
  quantity: number | string | null;
  amount_cents: number | string;
  currency: string;
  transaction_date: string;
  notes: string | null;
  member_id: string | null;
  account_id: string | null;
  destination_account_id: string | null;
  created_at: string;
  assets: {
    id: string;
    name: string;
    ticker: string | null;
  } | null;
}

export class SupabaseTransactionAdapter implements TransactionRepositoryPort {
  async listByHousehold(householdId: string): Promise<Result<TransactionDetailDto[]>> {
    try {
      const validHouseholdId = toValidUuidOrNull(householdId);
      if (!validHouseholdId) {
        return ok([]);
      }

      const { data, error } = await supabase
        .from('transactions')
        .select(
          `
          id,
          household_id,
          visibility,
          created_by,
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
          created_at,
          assets (
            id,
            name,
            ticker
          )
        `
        )
        .eq('household_id', validHouseholdId)
        .order('transaction_date', { ascending: false });

      if (error) {
        return err(new Error(error.message));
      }

      const rows = (data || []) as unknown as JoinedTransactionRow[];
      const mapped: TransactionDetailDto[] = rows.map((row) => ({
        id: row.id,
        householdId: row.household_id,
        userId: row.created_by ?? row.household_id,
        visibility: row.visibility,
        createdBy: row.created_by ?? undefined,
        assetId: row.asset_id ?? undefined,
        assetName: row.assets?.name,
        assetTicker: row.assets?.ticker ?? undefined,
        type: row.type as TransactionType,
        quantity: row.quantity !== null ? Number(row.quantity) : undefined,
        amountCents: Number(row.amount_cents),
        currency: row.currency,
        transactionDate: row.transaction_date,
        notes: row.notes ?? undefined,
        memberId: row.member_id ?? undefined,
        accountId: row.account_id ?? undefined,
        destinationAccountId: row.destination_account_id ?? undefined,
        createdAt: row.created_at,
      }));

      return ok(mapped);
    } catch (e) {
      return err(e instanceof Error ? e : new Error(String(e)));
    }
  }

  async listByUser(scopeId: string): Promise<Result<TransactionDetailDto[]>> {
    return this.listByHousehold(scopeId);
  }

  async createTransaction(params: CreateTransactionParams): Promise<Result<TransactionDetailDto>> {
    try {
      const householdId = await resolveHouseholdIdForWrite(params.householdId, params.userId);
      const visibility: RecordVisibility = params.visibility ?? 'household_shared';
      const actorId = toValidUuidOrNull(params.userId);
      const transactionDate = params.transactionDate || new Date().toISOString();

      // Attempt atomic execution via transfer_between_accounts_atomic for inter-account transfers,
      // or record_transaction_atomic for standard ledger entries (FIN-02).
      const validAssetId = toValidUuidOrNull(params.assetId);
      const validSourceAccountId = toValidUuidOrNull(params.accountId);
      const validDestAccountId = toValidUuidOrNull(params.destinationAccountId);

      if (params.type === 'transfer' && validSourceAccountId && validDestAccountId) {
        const { data: transferRpcData, error: transferRpcErr } = await supabase.rpc(
          'transfer_between_accounts_atomic',
          {
            p_household_id: householdId,
            p_source_account_id: validSourceAccountId,
            p_destination_account_id: validDestAccountId,
            p_amount_cents: params.amountCents,
            p_transaction_date: transactionDate,
            p_currency: params.currency || 'INR',
            p_member_id: toValidUuidOrNull(params.memberId),
            p_notes: params.notes || null,
            p_visibility: visibility,
          }
        );

        if (!transferRpcErr && transferRpcData?.success) {
          return ok({
            id: transferRpcData.transaction_id,
            householdId,
            userId: actorId ?? householdId,
            visibility,
            createdBy: actorId ?? undefined,
            type: params.type,
            amountCents: params.amountCents,
            currency: params.currency || 'INR',
            transactionDate,
            notes: params.notes,
            memberId: params.memberId,
            accountId: params.accountId,
            destinationAccountId: params.destinationAccountId,
            createdAt: transactionDate,
          });
        }
      }

      const { data: rpcData, error: rpcErr } = await supabase.rpc('record_transaction_atomic', {
        p_household_id: householdId,
        p_type: params.type,
        p_amount_cents: params.amountCents,
        p_transaction_date: transactionDate,
        p_asset_id: validAssetId,
        p_quantity: params.quantity !== undefined ? params.quantity : null,
        p_currency: params.currency || 'INR',
        p_member_id: toValidUuidOrNull(params.memberId),
        p_account_id: toValidUuidOrNull(params.accountId),
        p_destination_account_id: toValidUuidOrNull(params.destinationAccountId),
        p_notes: params.notes || null,
        p_visibility: visibility,
      });

      if (!rpcErr && rpcData?.success) {
        let assetName: string | undefined;
        let assetTicker: string | undefined;

        if (params.assetId) {
          const { data: assetData } = await supabase
            .from('assets')
            .select('name, ticker')
            .eq('id', params.assetId)
            .maybeSingle();

          if (assetData) {
            assetName = assetData.name;
            assetTicker = assetData.ticker ?? undefined;
          }
        }

        return ok({
          id: rpcData.transaction_id,
          householdId,
          userId: actorId ?? householdId,
          visibility,
          createdBy: actorId ?? undefined,
          assetId: params.assetId,
          assetName,
          assetTicker,
          type: params.type,
          quantity: params.quantity,
          amountCents: params.amountCents,
          currency: params.currency || 'INR',
          transactionDate,
          notes: params.notes,
          memberId: params.memberId,
          accountId: params.accountId,
          destinationAccountId: params.destinationAccountId,
          createdAt: transactionDate,
        });
      }

      // Fallback to standard insert if RPC fails or not matched
      const { data, error } = await supabase
        .from('transactions')
        .insert({
          household_id: householdId,
          visibility,
          ...(actorId ? { created_by: actorId, updated_by: actorId } : {}),
          asset_id: toValidUuidOrNull(params.assetId),
          type: params.type,
          quantity: params.quantity !== undefined ? params.quantity : null,
          amount_cents: params.amountCents,
          currency: params.currency || 'INR',
          transaction_date: transactionDate,
          notes: params.notes || null,
          member_id: toValidUuidOrNull(params.memberId),
          account_id: toValidUuidOrNull(params.accountId),
          destination_account_id: toValidUuidOrNull(params.destinationAccountId),
        })
        .select('id, created_at, transaction_date')
        .single();

      if (error || !data) {
        return err(new Error(`Failed to record transaction: ${error?.message || 'Unknown error'}`));
      }

      if (visibility === 'restricted' && params.restrictedGranteeUserIds?.length) {
        await syncRestrictedRecordGrants({
          householdId,
          recordType: 'transaction',
          recordId: data.id,
          visibility,
          granteeUserIds: params.restrictedGranteeUserIds,
        });
      }

      let assetName: string | undefined;
      let assetTicker: string | undefined;

      if (params.assetId) {
        const { data: assetData } = await supabase
          .from('assets')
          .select('name, ticker')
          .eq('id', params.assetId)
          .maybeSingle();

        if (assetData) {
          assetName = assetData.name;
          assetTicker = assetData.ticker ?? undefined;
        }
      }

      const created: TransactionDetailDto = {
        id: data.id,
        householdId,
        userId: actorId ?? householdId,
        visibility,
        createdBy: actorId ?? undefined,
        assetId: params.assetId,
        assetName,
        assetTicker,
        type: params.type,
        quantity: params.quantity,
        amountCents: params.amountCents,
        currency: params.currency || 'INR',
        transactionDate: data.transaction_date,
        notes: params.notes,
        memberId: params.memberId,
        accountId: params.accountId,
        destinationAccountId: params.destinationAccountId,
        createdAt: data.created_at,
      };

      return ok(created);
    } catch (e) {
      return err(e instanceof Error ? e : new Error(String(e)));
    }
  }

  async deleteTransaction(transactionId: string, _scopeId: string): Promise<Result<void>> {
    try {
      const { error } = await supabase.from('transactions').delete().eq('id', transactionId);

      if (error) {
        return err(new Error(error.message));
      }

      return ok(undefined);
    } catch (e) {
      return err(e instanceof Error ? e : new Error(String(e)));
    }
  }
}
