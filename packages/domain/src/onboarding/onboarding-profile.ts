import { ISODateString } from '@wealthnest/shared';

export type OnboardingStatus = 'not_started' | 'in_progress' | 'completed' | 'action_required';

export const CURRENT_ONBOARDING_VERSION = 1;

export type OccupationType =
  | 'salaried'
  | 'freelancer_consultant'
  | 'business_owner'
  | 'government_retired'
  | 'homemaker'
  | 'student'
  | 'nri_overseas'
  | 'other';

export type ResidencyStatus = 'resident_indian' | 'nri' | 'rnor';

export type AnnualIncomeBand =
  | 'below_7l'
  | '7l_15l'
  | '15l_30l'
  | '30l_50l'
  | 'above_50l'
  | 'prefer_not_to_say';

export type RiskProfile = 'conservative' | 'moderate' | 'aggressive';

export interface UserFinancialProfile {
  readonly dateOfBirth: string;
  readonly occupationType: OccupationType;
  readonly residencyStatus: ResidencyStatus;
  readonly annualIncomeBand?: AnnualIncomeBand | null;
  readonly riskProfile: RiskProfile;
  readonly state?: string | null;
  readonly city?: string | null;
  readonly createdAt?: ISODateString;
  readonly updatedAt?: ISODateString;
}

export interface SaveOnboardingDraftInput {
  readonly dateOfBirth?: string | null;
  readonly occupationType?: OccupationType | null;
  readonly residencyStatus?: ResidencyStatus | null;
  readonly annualIncomeBand?: AnnualIncomeBand | null;
  readonly riskProfile?: RiskProfile | null;
  readonly state?: string | null;
  readonly city?: string | null;
}

export interface CompleteOnboardingInput {
  readonly dateOfBirth: string;
  readonly occupationType: OccupationType;
  readonly residencyStatus: ResidencyStatus;
  readonly annualIncomeBand?: AnnualIncomeBand | null;
  readonly riskProfile: RiskProfile;
  readonly taxRegime: 'new' | 'old';
  readonly numberFormat?: 'en-IN' | 'en-US';
  readonly defaultCurrency?: string;
  readonly displayName?: string | null;
  readonly householdName?: string | null;
  readonly state?: string | null;
  readonly city?: string | null;
}

export const OCCUPATION_OPTIONS: ReadonlyArray<{
  readonly value: OccupationType;
  readonly label: string;
  readonly runwayHint: string;
}> = [
  {
    value: 'salaried',
    label: 'Salaried (Private / Corporate)',
    runwayHint: 'Recommended emergency buffer: 6 months of expenses',
  },
  {
    value: 'freelancer_consultant',
    label: 'Freelancer / Independent Consultant',
    runwayHint: 'Recommended emergency buffer: 9–12 months (variable inflows)',
  },
  {
    value: 'business_owner',
    label: 'Business Owner / Entrepreneur',
    runwayHint: 'Recommended emergency buffer: 12 months (separate from working capital)',
  },
  {
    value: 'government_retired',
    label: 'Government / PSU / Pensioned',
    runwayHint: 'Recommended emergency buffer: 3–6 months (stable cashflows)',
  },
  {
    value: 'nri_overseas',
    label: 'Overseas Employment (NRI / Global)',
    runwayHint: 'Recommended emergency buffer: 6–9 months across NRE/NRO & overseas accounts',
  },
  {
    value: 'homemaker',
    label: 'Homemaker / Family Wealth Manager',
    runwayHint: 'Recommended emergency buffer: 6 months household runway',
  },
  {
    value: 'student',
    label: 'Student / Early Career',
    runwayHint: 'Recommended emergency buffer: 3–6 months starter reserve',
  },
  {
    value: 'other',
    label: 'Other / Independent Investor',
    runwayHint: 'Recommended emergency buffer: 6–9 months',
  },
];

export const RESIDENCY_OPTIONS: ReadonlyArray<{
  readonly value: ResidencyStatus;
  readonly label: string;
  readonly description: string;
}> = [
  {
    value: 'resident_indian',
    label: 'Resident Indian (ROR)',
    description: 'Residing in India (182+ days in the financial year) — standard resident tax rules.',
  },
  {
    value: 'nri',
    label: 'Non-Resident Indian (NRI)',
    description: 'Residing outside India with NRE/NRO/FCNR accounts and TDS repatriation rules.',
  },
  {
    value: 'rnor',
    label: 'Resident but Not Ordinarily Resident (RNOR)',
    description: 'Returning NRI transitional status (typically 2–3 FYs after returning to India).',
  },
];

export const INCOME_BAND_OPTIONS: ReadonlyArray<{
  readonly value: AnnualIncomeBand;
  readonly label: string;
}> = [
  { value: 'below_7l', label: 'Up to ₹7 Lakh / yr' },
  { value: '7l_15l', label: '₹7 Lakh – ₹15 Lakh / yr' },
  { value: '15l_30l', label: '₹15 Lakh – ₹30 Lakh / yr' },
  { value: '30l_50l', label: '₹30 Lakh – ₹50 Lakh / yr' },
  { value: 'above_50l', label: 'Above ₹50 Lakh / yr' },
  { value: 'prefer_not_to_say', label: 'Prefer not to say' },
];

export const RISK_PROFILE_OPTIONS: ReadonlyArray<{
  readonly value: RiskProfile;
  readonly label: string;
  readonly badge: string;
  readonly horizonHint: string;
  readonly drawdownComfort: string;
  readonly description: string;
}> = [
  {
    value: 'conservative',
    label: 'Conservative',
    badge: 'Capital Preservation',
    horizonHint: '1–3 yr primary horizon · High liquidity focus',
    drawdownComfort: 'Prefers < 10% temporary portfolio dip',
    description:
      'Prioritizes steady fixed-income, FDs, debt funds, and Sovereign Gold over equity volatility.',
  },
  {
    value: 'moderate',
    label: 'Moderate / Balanced',
    badge: 'Balanced Growth',
    horizonHint: '3–7 yr horizon · Blended liquidity & compounding',
    drawdownComfort: 'Comfortable riding 10%–20% market corrections',
    description:
      'Balances index/flexi-cap equities with debt, PPF/EPF, and gold for inflation-beating wealth.',
  },
  {
    value: 'aggressive',
    label: 'Growth / Aggressive',
    badge: 'Long-Term Wealth',
    horizonHint: '7+ yr horizon · High equity allocation',
    drawdownComfort: 'Stays invested through 20%+ equity drawdowns',
    description:
      'Focuses on long-horizon equity compounding across Direct Stocks, Mutual Funds, and Mid/Small-caps.',
  },
];

const VALID_OCCUPATIONS = new Set<OccupationType>(OCCUPATION_OPTIONS.map((o) => o.value));
const VALID_RESIDENCIES = new Set<ResidencyStatus>(RESIDENCY_OPTIONS.map((r) => r.value));
const VALID_INCOME_BANDS = new Set<AnnualIncomeBand>(INCOME_BAND_OPTIONS.map((i) => i.value));
const VALID_RISK_PROFILES = new Set<RiskProfile>(RISK_PROFILE_OPTIONS.map((r) => r.value));

export function isOnboardingRequired(status: OnboardingStatus | undefined | null): boolean {
  return status === 'not_started' || status === 'in_progress';
}

export function getRecommendedEmergencyRunwayMonths(
  occupationType: OccupationType | undefined | null
): { readonly minMonths: number; readonly maxMonths: number } {
  switch (occupationType) {
    case 'business_owner':
      return { minMonths: 9, maxMonths: 12 };
    case 'freelancer_consultant':
      return { minMonths: 9, maxMonths: 12 };
    case 'nri_overseas':
    case 'other':
      return { minMonths: 6, maxMonths: 9 };
    case 'government_retired':
    case 'student':
      return { minMonths: 3, maxMonths: 6 };
    case 'salaried':
    case 'homemaker':
    default:
      return { minMonths: 6, maxMonths: 6 };
  }
}

/**
 * Resolves a single concrete emergency-fund target month count for runway calculators.
 * Defaults to 6 months when occupation is unset or salaried.
 */
export function getRecommendedEmergencyTargetMonths(
  occupationType: OccupationType | undefined | null
): number {
  switch (occupationType) {
    case 'business_owner':
      return 12;
    case 'freelancer_consultant':
    case 'nri_overseas':
      return 9;
    case 'government_retired':
    case 'student':
      return 6;
    case 'salaried':
    case 'homemaker':
    case 'other':
    default:
      return 6;
  }
}

/**
 * Maps user onboarding RiskProfile to the portfolio analytics AllocationModelType.
 */
export function mapRiskProfileToAllocationModel(
  riskProfile: RiskProfile | undefined | null
): 'aggressive' | 'balanced' | 'conservative' {
  switch (riskProfile) {
    case 'aggressive':
      return 'aggressive';
    case 'conservative':
      return 'conservative';
    case 'moderate':
    default:
      return 'balanced';
  }
}

/**
 * Calculates a personalized retirement target date (YYYY-MM-DD) from dateOfBirth.
 * Ensures at least a 5-year forward planning horizon if the user is already near/past retirementAge.
 */
export function calculateRetirementTargetDate(
  dateOfBirth: string | undefined | null,
  retirementAge = 60,
  now = new Date()
): string | null {
  const trimmed = (dateOfBirth ?? '').trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(trimmed)) {
    return null;
  }
  const parts = trimmed.split('-').map(Number);
  const birthYear = parts[0];
  const birthMonth = parts[1];
  const birthDay = parts[2];
  if (!birthYear || !birthMonth || !birthDay) {
    return null;
  }

  const minTargetYear = now.getUTCFullYear() + 5;
  const targetYear = Math.max(birthYear + retirementAge, minTargetYear);
  const mm = String(birthMonth).padStart(2, '0');
  const dd = String(Math.min(birthDay, 28)).padStart(2, '0');
  return `${targetYear}-${mm}-${dd}`;
}

export interface OnboardingValidationErrors {
  readonly dateOfBirth?: string;
  readonly occupationType?: string;
  readonly residencyStatus?: string;
  readonly annualIncomeBand?: string;
  readonly riskProfile?: string;
  readonly taxRegime?: string;
  readonly householdName?: string;
}

export function validateDateOfBirth(dob: string | undefined | null, now = new Date()): string | undefined {
  const trimmed = (dob ?? '').trim();
  if (!trimmed) {
    return 'Date of birth is required to personalize goal and retirement horizons';
  }
  if (!/^\d{4}-\d{2}-\d{2}$/.test(trimmed)) {
    return 'Enter a valid date in YYYY-MM-DD format';
  }
  const parsed = new Date(`${trimmed}T00:00:00Z`);
  if (Number.isNaN(parsed.getTime())) {
    return 'Enter a valid calendar date';
  }
  const todayUtc = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  if (parsed > todayUtc) {
    return 'Date of birth cannot be in the future';
  }
  const minYear = todayUtc.getUTCFullYear() - 120;
  if (parsed.getUTCFullYear() < minYear) {
    return 'Enter a realistic date of birth';
  }
  return undefined;
}

export function validateOnboardingStep1(input: {
  readonly dateOfBirth?: string | null;
  readonly occupationType?: string | null;
  readonly residencyStatus?: string | null;
  readonly annualIncomeBand?: string | null;
}): OnboardingValidationErrors {
  const errors: Record<string, string> = {};

  const dobErr = validateDateOfBirth(input.dateOfBirth);
  if (dobErr) {
    errors.dateOfBirth = dobErr;
  }

  if (!input.occupationType || !VALID_OCCUPATIONS.has(input.occupationType as OccupationType)) {
    errors.occupationType = 'Select your primary occupation or work profile';
  }

  if (!input.residencyStatus || !VALID_RESIDENCIES.has(input.residencyStatus as ResidencyStatus)) {
    errors.residencyStatus = 'Select your tax residency status';
  }

  if (
    input.annualIncomeBand &&
    !VALID_INCOME_BANDS.has(input.annualIncomeBand as AnnualIncomeBand)
  ) {
    errors.annualIncomeBand = 'Select a valid annual income band';
  }

  return errors;
}

export function validateOnboardingStep2(input: {
  readonly taxRegime?: string | null;
  readonly riskProfile?: string | null;
}): OnboardingValidationErrors {
  const errors: Record<string, string> = {};

  if (input.taxRegime !== 'new' && input.taxRegime !== 'old') {
    errors.taxRegime = 'Choose your preferred income tax regime';
  }

  if (!input.riskProfile || !VALID_RISK_PROFILES.has(input.riskProfile as RiskProfile)) {
    errors.riskProfile = 'Select an investment risk baseline';
  }

  return errors;
}

export function validateCompleteOnboardingInput(
  input: CompleteOnboardingInput,
  options?: { readonly requireHouseholdName?: boolean }
): OnboardingValidationErrors {
  const step1 = validateOnboardingStep1(input);
  const step2 = validateOnboardingStep2(input);
  const errors: Record<string, string> = { ...step1, ...step2 };

  if (options?.requireHouseholdName) {
    const trimmedHh = (input.householdName ?? '').trim();
    if (trimmedHh.length < 2) {
      errors.householdName = 'Household workspace name must be at least 2 characters';
    } else if (trimmedHh.length > 80) {
      errors.householdName = 'Household workspace name must be 80 characters or fewer';
    }
  }

  return errors;
}
