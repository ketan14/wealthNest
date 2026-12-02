import { Result, ok, err } from '@wealthnest/shared';
import {
  AnnualIncomeBand,
  CompleteOnboardingInput,
  CurrencyCode,
  DEFAULT_USER_PREFERENCES,
  OccupationType,
  OnboardingStatus,
  ResidencyStatus,
  RiskProfile,
  SaveOnboardingDraftInput,
  UserFinancialProfile,
  UserId,
  UserPreferences,
  UserProfile,
} from '@wealthnest/domain';
import { CompleteOnboardingResult, UserRepositoryPort } from '@wealthnest/application';
import { supabase } from './client';
import { toValidUuidOrNull } from './uuid-utils';

const LOCAL_STORAGE_PREFS_KEY = 'wealthnest_user_preferences';
const LOCAL_STORAGE_PROFILE_KEY = 'wealthnest_user_profile';

const VALID_ONBOARDING_STATUSES = new Set<OnboardingStatus>([
  'not_started',
  'in_progress',
  'completed',
  'action_required',
]);

function mapFinancialProfileRow(row: Record<string, any> | null | undefined): UserFinancialProfile | null {
  if (!row) return null;
  if (!row.date_of_birth && !row.occupation_type && !row.residency_status && !row.risk_profile) {
    return null;
  }
  return {
    dateOfBirth: typeof row.date_of_birth === 'string' ? row.date_of_birth : '',
    occupationType: (row.occupation_type as OccupationType) || 'salaried',
    residencyStatus: (row.residency_status as ResidencyStatus) || 'resident_indian',
    annualIncomeBand: (row.annual_income_band as AnnualIncomeBand | null) ?? null,
    riskProfile: (row.risk_profile as RiskProfile) || 'moderate',
    state: typeof row.state === 'string' ? row.state : null,
    city: typeof row.city === 'string' ? row.city : null,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

function writeSafeProfileCache(profile: UserProfile): void {
  try {
    // DPDP Safeguard: Never write financialProfile (DOB, income band, residency) to localStorage
    const { financialProfile: _omitFinancial, ...safeCache } = profile;
    localStorage.setItem(LOCAL_STORAGE_PROFILE_KEY, JSON.stringify(safeCache));
  } catch {
    // ignore storage errors
  }
}

export class SupabaseUserAdapter implements UserRepositoryPort {
  private async safeSelectSingle(table: string, column: string, value: string): Promise<any | null> {
    try {
      const queryBuilder: any = supabase.from(table)?.select?.('*');
      const eqBuilder: any = queryBuilder?.eq?.(column, value);
      if (typeof eqBuilder?.maybeSingle !== 'function') {
        return null;
      }
      const { data, error } = await eqBuilder.maybeSingle();
      if (error && error.code !== 'PGRST116') {
        return null;
      }
      return data ?? null;
    } catch {
      return null;
    }
  }

  async getById(id: UserId): Promise<Result<UserProfile | null>> {
    try {
      let localCachedProfile: UserProfile | null = null;
      try {
        const stored = localStorage.getItem(LOCAL_STORAGE_PROFILE_KEY);
        if (stored) {
          const parsed = JSON.parse(stored);
          if (!id || id.startsWith('demo-') || parsed?.id === id) {
            localCachedProfile = parsed;
          }
        }
      } catch {
        // ignore localStorage errors in non-browser envs
      }

      // Return local default/cached profile for demo or non-UUID test users without DB query
      const validUuid = toValidUuidOrNull(id);
      if (!id || id.startsWith('demo-') || !validUuid) {
        if (localCachedProfile) {
          return ok({
            ...localCachedProfile,
            onboardingStatus: localCachedProfile.onboardingStatus ?? 'completed',
          });
        }
        let localPrefs = DEFAULT_USER_PREFERENCES;
        try {
          const storedPrefs = localStorage.getItem(LOCAL_STORAGE_PREFS_KEY);
          if (storedPrefs) {
            localPrefs = { ...localPrefs, ...JSON.parse(storedPrefs) };
          }
        } catch {
          // ignore
        }
        return ok({
          id,
          email: 'investor@wealthnest.in',
          displayName: 'WealthNest Investor',
          defaultCurrency: localPrefs.defaultCurrency || 'INR',
          preferences: localPrefs,
          onboardingStatus: 'completed',
          onboardingVersion: 1,
          financialProfile: null,
          createdAt: new Date().toISOString(),
          updatedAt: new Date().toISOString(),
        });
      }

      // Fetch profile, structured preferences, and planning profile in parallel
      const [profileRow, prefsRow, finProfileRow] = await Promise.all([
        this.safeSelectSingle('profiles', 'id', validUuid),
        this.safeSelectSingle('user_preferences', 'user_id', validUuid),
        this.safeSelectSingle('user_financial_profiles', 'user_id', validUuid),
      ]);

      if (!profileRow) {
        if (localCachedProfile) {
          return ok({
            ...localCachedProfile,
            onboardingStatus: localCachedProfile.onboardingStatus ?? 'completed',
          });
        }
        return ok(null);
      }

      let preferences: UserPreferences = { ...DEFAULT_USER_PREFERENCES };
      try {
        const storedPrefs = localStorage.getItem(LOCAL_STORAGE_PREFS_KEY);
        if (storedPrefs) {
          preferences = { ...preferences, ...JSON.parse(storedPrefs) };
        }
      } catch {
        // fallback
      }

      if (prefsRow) {
        preferences = {
          ...preferences,
          numberFormat: prefsRow.number_format === 'en-US' ? 'en-US' : 'en-IN',
          fiscalYearStart: prefsRow.fiscal_year_start === '01-01' ? '01-01' : '04-01',
          taxRegime: prefsRow.tax_regime === 'old' ? 'old' : 'new',
          theme:
            prefsRow.theme === 'light' || prefsRow.theme === 'system' ? prefsRow.theme : 'dark',
          autoRefreshMarketData:
            typeof prefsRow.auto_refresh_market_data === 'boolean'
              ? prefsRow.auto_refresh_market_data
              : true,
        };
      }

      const resolvedCurrency = (profileRow.default_currency ||
        preferences.defaultCurrency ||
        'INR') as CurrencyCode;

      preferences = {
        ...preferences,
        defaultCurrency: resolvedCurrency,
      };

      const resolvedOnboardingStatus: OnboardingStatus = VALID_ONBOARDING_STATUSES.has(
        profileRow.onboarding_status
      )
        ? (profileRow.onboarding_status as OnboardingStatus)
        : 'completed';

      const profile: UserProfile = {
        id: profileRow.id as UserId,
        email: profileRow.email || 'user@wealthnest.local',
        displayName: profileRow.display_name || 'WealthNest Investor',
        defaultCurrency: resolvedCurrency,
        preferences,
        onboardingStatus: resolvedOnboardingStatus,
        onboardingVersion:
          typeof profileRow.onboarding_version === 'number' ? profileRow.onboarding_version : 0,
        onboardingCompletedAt: profileRow.onboarding_completed_at ?? null,
        financialProfile: mapFinancialProfileRow(finProfileRow),
        createdAt: profileRow.created_at || new Date().toISOString(),
        updatedAt: profileRow.updated_at || new Date().toISOString(),
      };

      writeSafeProfileCache(profile);
      try {
        localStorage.setItem(LOCAL_STORAGE_PREFS_KEY, JSON.stringify(preferences));
      } catch {
        // ignore
      }

      return ok(profile);
    } catch (e: any) {
      return err(new Error(e?.message || 'Error fetching user profile'));
    }
  }

  async save(user: UserProfile): Promise<Result<void>> {
    try {
      writeSafeProfileCache(user);
      try {
        if (user.preferences) {
          localStorage.setItem(LOCAL_STORAGE_PREFS_KEY, JSON.stringify(user.preferences));
        }
      } catch {
        // ignore
      }

      const validUuid = toValidUuidOrNull(user.id);
      if (!user.id || user.id.startsWith('demo-') || !validUuid) {
        return ok(undefined);
      }

      const row = {
        display_name: user.displayName,
        default_currency: user.defaultCurrency,
        updated_at: new Date().toISOString(),
      };

      const { data: updatedRows, error: updateError } = await supabase
        .from('profiles')
        .update(row)
        .eq('id', validUuid)
        .select('id');

      if (updateError) {
        console.error('Failed to persist user profile to Supabase:', updateError.message);
        return err(new Error(`Could not save profile: ${updateError.message}`));
      }

      if (!updatedRows || updatedRows.length === 0) {
        const { error: insertError } = await supabase
          .from('profiles')
          .insert({ id: validUuid, ...row });
        if (insertError) {
          console.error('Failed to create user profile in Supabase:', insertError.message);
          return err(new Error(`Could not save profile: ${insertError.message}`));
        }
      }

      if (user.preferences) {
        try {
          const prefsBuilder: any = supabase.from('user_preferences');
          if (typeof prefsBuilder?.upsert === 'function') {
            await prefsBuilder.upsert(
              {
                user_id: validUuid,
                number_format: user.preferences.numberFormat,
                fiscal_year_start: user.preferences.fiscalYearStart,
                tax_regime: user.preferences.taxRegime,
                theme: user.preferences.theme,
                auto_refresh_market_data: user.preferences.autoRefreshMarketData,
                updated_at: new Date().toISOString(),
              },
              { onConflict: 'user_id' }
            );
          }
        } catch {
          // Ignore if table not yet migrated in local environment
        }
      }

      return ok(undefined);
    } catch (e: any) {
      return err(new Error(e?.message || 'Error saving user profile'));
    }
  }

  async updatePreferences(
    id: UserId,
    partialPrefs: Partial<UserPreferences>
  ): Promise<Result<UserProfile>> {
    try {
      const existingRes = await this.getById(id);
      const existing =
        existingRes.success && existingRes.value
          ? existingRes.value
          : {
              id,
              email: 'user@wealthnest.local',
              displayName: 'WealthNest Investor',
              defaultCurrency: 'INR',
              preferences: DEFAULT_USER_PREFERENCES,
              onboardingStatus: 'completed' as OnboardingStatus,
              createdAt: new Date().toISOString(),
            };

      const updatedPrefs: UserPreferences = {
        ...(existing.preferences || DEFAULT_USER_PREFERENCES),
        ...partialPrefs,
      };

      const updatedProfile: UserProfile = {
        ...existing,
        defaultCurrency: updatedPrefs.defaultCurrency,
        preferences: updatedPrefs,
        updatedAt: new Date().toISOString(),
      };

      const saveRes = await this.save(updatedProfile);
      if (!saveRes.success) return err(saveRes.error);
      return ok(updatedProfile);
    } catch (e: any) {
      return err(new Error(e?.message || 'Error updating preferences'));
    }
  }

  async saveOnboardingDraft(
    id: UserId,
    draft: SaveOnboardingDraftInput
  ): Promise<Result<OnboardingStatus>> {
    try {
      const validUuid = toValidUuidOrNull(id);
      if (!validUuid) {
        return ok('in_progress');
      }

      const { data, error } = await supabase.rpc('save_onboarding_draft', {
        p_date_of_birth: draft.dateOfBirth || null,
        p_occupation_type: draft.occupationType || null,
        p_residency_status: draft.residencyStatus || null,
        p_annual_income_band: draft.annualIncomeBand || null,
        p_risk_profile: draft.riskProfile || null,
        p_state: draft.state || null,
        p_city: draft.city || null,
      });

      if (error) {
        return err(new Error(error.message));
      }

      const status: OnboardingStatus =
        data?.onboarding_status && VALID_ONBOARDING_STATUSES.has(data.onboarding_status)
          ? (data.onboarding_status as OnboardingStatus)
          : 'in_progress';

      return ok(status);
    } catch (e: any) {
      return err(new Error(e?.message || 'Failed to save onboarding progress'));
    }
  }

  async completeOnboarding(
    id: UserId,
    input: CompleteOnboardingInput
  ): Promise<Result<CompleteOnboardingResult>> {
    try {
      const validUuid = toValidUuidOrNull(id);
      if (!validUuid) {
        return ok({
          onboardingStatus: 'completed',
          onboardingVersion: 1,
          onboardingCompletedAt: new Date().toISOString(),
        });
      }

      const { data, error } = await supabase.rpc('complete_user_onboarding', {
        p_date_of_birth: input.dateOfBirth,
        p_occupation_type: input.occupationType,
        p_residency_status: input.residencyStatus,
        p_risk_profile: input.riskProfile,
        p_tax_regime: input.taxRegime,
        p_annual_income_band: input.annualIncomeBand || null,
        p_number_format: input.numberFormat || 'en-IN',
        p_default_currency: input.defaultCurrency || 'INR',
        p_display_name: input.displayName || null,
        p_household_name: input.householdName || null,
        p_state: input.state || null,
        p_city: input.city || null,
      });

      if (error) {
        return err(new Error(error.message));
      }

      return ok({
        householdId: data?.household_id ?? undefined,
        householdRole: data?.household_role ?? undefined,
        onboardingStatus: (data?.onboarding_status as OnboardingStatus) || 'completed',
        onboardingVersion: typeof data?.onboarding_version === 'number' ? data.onboarding_version : 1,
        onboardingCompletedAt: data?.onboarding_completed_at ?? new Date().toISOString(),
      });
    } catch (e: any) {
      return err(new Error(e?.message || 'Failed to complete onboarding'));
    }
  }

  async updateFinancialProfile(
    id: UserId,
    partial: Partial<UserFinancialProfile>
  ): Promise<Result<UserFinancialProfile>> {
    try {
      const validUuid = toValidUuidOrNull(id);
      const nowIso = new Date().toISOString();

      if (!validUuid) {
        return ok({
          dateOfBirth: partial.dateOfBirth || '1990-01-01',
          occupationType: partial.occupationType || 'salaried',
          residencyStatus: partial.residencyStatus || 'resident_indian',
          annualIncomeBand: partial.annualIncomeBand ?? null,
          riskProfile: partial.riskProfile || 'moderate',
          state: partial.state ?? null,
          city: partial.city ?? null,
          updatedAt: nowIso,
        });
      }

      const existingRow = await this.safeSelectSingle('user_financial_profiles', 'user_id', validUuid);
      const payload = {
        user_id: validUuid,
        date_of_birth: partial.dateOfBirth ?? existingRow?.date_of_birth ?? null,
        occupation_type: partial.occupationType ?? existingRow?.occupation_type ?? null,
        residency_status: partial.residencyStatus ?? existingRow?.residency_status ?? null,
        annual_income_band:
          partial.annualIncomeBand !== undefined
            ? partial.annualIncomeBand
            : (existingRow?.annual_income_band ?? null),
        risk_profile: partial.riskProfile ?? existingRow?.risk_profile ?? null,
        state: partial.state !== undefined ? partial.state : (existingRow?.state ?? null),
        city: partial.city !== undefined ? partial.city : (existingRow?.city ?? null),
        updated_at: nowIso,
      };

      const { data, error } = await supabase
        .from('user_financial_profiles')
        .upsert(payload, { onConflict: 'user_id' })
        .select('*')
        .single();

      if (error) {
        return err(new Error(`Could not update financial profile: ${error.message}`));
      }

      const mapped = mapFinancialProfileRow(data);
      if (!mapped) {
        return err(new Error('Financial profile could not be parsed after save'));
      }

      return ok(mapped);
    } catch (e: any) {
      return err(new Error(e?.message || 'Failed to update financial profile'));
    }
  }
}

export const userAdapter = new SupabaseUserAdapter();
