import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import {
  CURRENCIES,
  CompleteOnboardingInput,
  CurrencyCode,
  DEFAULT_USER_PREFERENCES,
  Money,
  OnboardingStatus,
  SaveOnboardingDraftInput,
  UserFinancialProfile,
  UserId,
  UserPreferences,
} from '@wealthnest/domain';
import { useAuth } from '../supabase/auth-context';
import { userAdapter } from '../supabase/user.adapter';
import { toValidUuidOrNull } from '../supabase/uuid-utils';

const LEGAL_NAME_STORAGE_PREFIX = 'wealthnest_legal_name_';

function readStoredLegalName(userId: string, isLiveAuthenticated: boolean): string {
  if (isLiveAuthenticated) {
    // DPDP / MOB-SEC-02: Purge any legacy legalName cached in localStorage for authenticated users
    try {
      window.localStorage.removeItem(`${LEGAL_NAME_STORAGE_PREFIX}${userId}`);
    } catch {
      // ignore storage errors
    }
    return '';
  }
  try {
    return window.localStorage.getItem(`${LEGAL_NAME_STORAGE_PREFIX}${userId}`) || '';
  } catch {
    return '';
  }
}

function writeStoredLegalName(
  userId: string,
  legalName: string,
  isLiveAuthenticated: boolean
): void {
  if (isLiveAuthenticated) {
    // Never persist authenticated legalName PII in browser localStorage
    return;
  }
  try {
    const key = `${LEGAL_NAME_STORAGE_PREFIX}${userId}`;
    if (legalName) {
      window.localStorage.setItem(key, legalName);
    } else {
      window.localStorage.removeItem(key);
    }
  } catch {
    // ignore storage errors
  }
}

export interface CompleteOnboardingOutcome {
  readonly success: boolean;
  readonly householdId?: string;
  readonly error?: string;
}

interface PreferencesContextType {
  preferences: UserPreferences;
  currencyCode: CurrencyCode;
  currencySymbol: string;
  displayName: string;
  legalName: string;
  email: string;
  onboardingStatus: OnboardingStatus;
  onboardingVersion: number;
  financialProfile: UserFinancialProfile | null;
  isLoading: boolean;
  updatePreferences: (partial: Partial<UserPreferences>) => Promise<void>;
  updateDisplayName: (name: string) => Promise<void>;
  updateLegalName: (name: string) => Promise<void>;
  saveOnboardingDraft: (draft: SaveOnboardingDraftInput) => Promise<boolean>;
  completeOnboarding: (input: CompleteOnboardingInput) => Promise<CompleteOnboardingOutcome>;
  updateFinancialProfile: (partial: Partial<UserFinancialProfile>) => Promise<boolean>;
  refreshProfile: () => Promise<void>;
  formatAmount: (cents: number | bigint, options?: { compact?: boolean }) => string;
  resetPreferences: () => Promise<void>;
}

const PreferencesContext = createContext<PreferencesContextType>({
  preferences: DEFAULT_USER_PREFERENCES,
  currencyCode: 'INR',
  currencySymbol: '₹',
  displayName: 'WealthNest Investor',
  legalName: '',
  email: 'investor@wealthnest.in',
  onboardingStatus: 'completed',
  onboardingVersion: 1,
  financialProfile: null,
  isLoading: false,
  updatePreferences: async () => {},
  updateDisplayName: async () => {},
  updateLegalName: async () => {},
  saveOnboardingDraft: async () => true,
  completeOnboarding: async () => ({ success: true }),
  updateFinancialProfile: async () => true,
  refreshProfile: async () => {},
  formatAmount: () => '',
  resetPreferences: async () => {},
});

export function PreferencesProvider({ children }: { children: React.ReactNode }) {
  const { user } = useAuth();
  const userId = (user?.id || 'demo-user-001') as UserId;
  const hasLiveUuidUser = Boolean(toValidUuidOrNull(user?.id));

  const [preferences, setPreferences] = useState<UserPreferences>(DEFAULT_USER_PREFERENCES);
  const [displayName, setDisplayName] = useState<string>('WealthNest Investor');
  const [legalName, setLegalName] = useState<string>(() =>
    readStoredLegalName(userId, hasLiveUuidUser)
  );
  const [email, setEmail] = useState<string>(user?.email || 'investor@wealthnest.in');
  const [onboardingStatus, setOnboardingStatus] = useState<OnboardingStatus>('completed');
  const [onboardingVersion, setOnboardingVersion] = useState<number>(1);
  const [financialProfile, setFinancialProfile] = useState<UserFinancialProfile | null>(null);
  const [loadedForUserId, setLoadedForUserId] = useState<string | null>(() =>
    hasLiveUuidUser ? null : userId
  );

  const loadUserProfile = useCallback(
    async (isMountedCheck?: () => boolean) => {
      const storedLegal = readStoredLegalName(userId, hasLiveUuidUser);
      const fallbackLegal =
        storedLegal ||
        (typeof user?.user_metadata?.legal_name === 'string' ? user.user_metadata.legal_name : '');
      setLegalName(fallbackLegal);

      const res = await userAdapter.getById(userId);
      if (isMountedCheck && !isMountedCheck()) return;

      if (res.success && res.value) {
        if (res.value.preferences) {
          setPreferences(res.value.preferences);
        }
        if (res.value.displayName) {
          setDisplayName(res.value.displayName);
        } else if (user?.user_metadata?.full_name) {
          setDisplayName(user.user_metadata.full_name);
        }
        const profileEmail =
          res.value.email && res.value.email !== 'user@wealthnest.local' ? res.value.email : '';
        setEmail(user?.email || profileEmail || 'investor@wealthnest.in');
        setOnboardingStatus(res.value.onboardingStatus ?? 'completed');
        setOnboardingVersion(res.value.onboardingVersion ?? 0);
        setFinancialProfile(res.value.financialProfile ?? null);
      } else if (user) {
        setEmail(user.email || 'investor@wealthnest.in');
        setDisplayName(
          user.user_metadata?.full_name || user.user_metadata?.display_name || 'WealthNest Investor'
        );
        setOnboardingStatus('completed');
        setOnboardingVersion(0);
        setFinancialProfile(null);
      } else {
        setOnboardingStatus('completed');
        setOnboardingVersion(1);
        setFinancialProfile(null);
      }
      setLoadedForUserId(userId);
    },
    [userId, user]
  );

  useEffect(() => {
    let mounted = true;
    loadUserProfile(() => mounted);
    return () => {
      mounted = false;
    };
  }, [loadUserProfile]);

  const updatePreferencesHandler = async (partial: Partial<UserPreferences>) => {
    const previous = preferences;
    setPreferences({ ...preferences, ...partial });
    const res = await userAdapter.updatePreferences(userId, partial);
    if (!res.success) {
      console.error('Failed to save preferences:', res.error.message);
      setPreferences(previous);
    }
  };

  const updateDisplayNameHandler = async (name: string) => {
    const trimmed = name.trim();
    setDisplayName(trimmed);
    await userAdapter.save({
      id: userId,
      email: user?.email || email,
      displayName: trimmed,
      defaultCurrency: preferences.defaultCurrency,
      preferences,
      onboardingStatus,
      onboardingVersion,
      financialProfile,
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString(),
    });
  };

  const updateLegalNameHandler = async (name: string) => {
    const trimmed = name.trim();
    setLegalName(trimmed);
    writeStoredLegalName(userId, trimmed, hasLiveUuidUser);
  };

  const saveOnboardingDraftHandler = async (draft: SaveOnboardingDraftInput): Promise<boolean> => {
    const res = await userAdapter.saveOnboardingDraft(userId, draft);
    if (!res.success) {
      return false;
    }
    setOnboardingStatus(res.value);
    setFinancialProfile((prev) => ({
      dateOfBirth: draft.dateOfBirth ?? prev?.dateOfBirth ?? '',
      occupationType: draft.occupationType ?? prev?.occupationType ?? 'salaried',
      residencyStatus: draft.residencyStatus ?? prev?.residencyStatus ?? 'resident_indian',
      annualIncomeBand:
        draft.annualIncomeBand !== undefined
          ? draft.annualIncomeBand
          : (prev?.annualIncomeBand ?? null),
      riskProfile: draft.riskProfile ?? prev?.riskProfile ?? 'moderate',
      state: draft.state !== undefined ? draft.state : (prev?.state ?? null),
      city: draft.city !== undefined ? draft.city : (prev?.city ?? null),
    }));
    return true;
  };

  const completeOnboardingHandler = async (
    input: CompleteOnboardingInput
  ): Promise<CompleteOnboardingOutcome> => {
    const res = await userAdapter.completeOnboarding(userId, input);
    if (!res.success) {
      return { success: false, error: res.error.message };
    }

    setOnboardingStatus('completed');
    setOnboardingVersion(res.value.onboardingVersion || 1);
    setPreferences((prev) => ({
      ...prev,
      taxRegime: input.taxRegime,
      numberFormat: input.numberFormat || prev.numberFormat,
      defaultCurrency: (input.defaultCurrency as CurrencyCode) || prev.defaultCurrency,
    }));
    if (input.displayName?.trim()) {
      setDisplayName(input.displayName.trim());
    }
    setFinancialProfile({
      dateOfBirth: input.dateOfBirth,
      occupationType: input.occupationType,
      residencyStatus: input.residencyStatus,
      annualIncomeBand: input.annualIncomeBand ?? null,
      riskProfile: input.riskProfile,
      state: input.state ?? null,
      city: input.city ?? null,
      updatedAt: new Date().toISOString(),
    });
    return {
      success: true,
      householdId: res.value.householdId,
    };
  };

  const updateFinancialProfileHandler = async (
    partial: Partial<UserFinancialProfile>
  ): Promise<boolean> => {
    const res = await userAdapter.updateFinancialProfile(userId, partial);
    if (!res.success) {
      return false;
    }
    setFinancialProfile(res.value);
    return true;
  };

  const resetPreferencesHandler = async () => {
    setPreferences(DEFAULT_USER_PREFERENCES);
    await userAdapter.updatePreferences(userId, DEFAULT_USER_PREFERENCES);
  };

  const formatAmount = useMemo(() => {
    return (cents: number | bigint, options?: { compact?: boolean }): string => {
      const money = Money.fromCents(cents, preferences.defaultCurrency);
      if (options?.compact) {
        if (preferences.defaultCurrency === 'INR') {
          return money.formatIndianCompact();
        }
        return money.format(preferences.numberFormat);
      }
      return money.format(preferences.numberFormat);
    };
  }, [preferences.defaultCurrency, preferences.numberFormat]);

  const currencyCode = preferences.defaultCurrency || 'INR';
  const currencySymbol = CURRENCIES[currencyCode]?.symbol || '₹';
  const isLoading = hasLiveUuidUser && loadedForUserId !== userId;

  return (
    <PreferencesContext.Provider
      value={{
        preferences,
        currencyCode,
        currencySymbol,
        displayName,
        legalName,
        email,
        onboardingStatus,
        onboardingVersion,
        financialProfile,
        isLoading,
        updatePreferences: updatePreferencesHandler,
        updateDisplayName: updateDisplayNameHandler,
        updateLegalName: updateLegalNameHandler,
        saveOnboardingDraft: saveOnboardingDraftHandler,
        completeOnboarding: completeOnboardingHandler,
        updateFinancialProfile: updateFinancialProfileHandler,
        refreshProfile: () => loadUserProfile(),
        formatAmount,
        resetPreferences: resetPreferencesHandler,
      }}
    >
      {children}
    </PreferencesContext.Provider>
  );
}

export function usePreferences() {
  return useContext(PreferencesContext);
}
