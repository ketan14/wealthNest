import React, { useEffect, useMemo, useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { useQueryClient } from '@tanstack/react-query';
import {
  AnnualIncomeBand,
  INCOME_BAND_OPTIONS,
  OCCUPATION_OPTIONS,
  OccupationType,
  RESIDENCY_OPTIONS,
  RISK_PROFILE_OPTIONS,
  ResidencyStatus,
  RiskProfile,
  validateCompleteOnboardingInput,
  validateOnboardingStep1,
  validateOnboardingStep2,
} from '@wealthnest/domain';
import { useAuth } from '@/lib/supabase/auth-context';
import { usePreferences } from '@/lib/preferences/preferences-context';
import { useHousehold } from '@/lib/supabase/household-context';
import { useFamily } from '@/lib/family/family-context';
import { useToast } from '@/components/ui/Toast';
import { AuthSplitLayout } from '@/components/auth/AuthSplitLayout';
import { AuthBrandingPanel } from '@/components/auth/AuthBrandingPanel';
import { Button } from '@/components/ui/Button';
import { Badge } from '@/components/ui/Badge';
import {
  AlertCircle,
  ArrowLeft,
  ArrowRight,
  Briefcase,
  Calendar,
  CheckCircle2,
  Crown,
  Globe2,
  Home,
  Loader2,
  LogOut,
  ShieldCheck,
  Sparkles,
  TrendingUp,
  User,
} from 'lucide-react';

type WizardStep = 1 | 2 | 3;

const STEP_META: ReadonlyArray<{ readonly step: WizardStep; readonly title: string }> = [
  { step: 1, title: 'About You' },
  { step: 2, title: 'Tax & Risk' },
  { step: 3, title: 'Household' },
];

export function OnboardingPage() {
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const { user, signOut } = useAuth();
  const {
    displayName: contextDisplayName,
    preferences,
    financialProfile,
    saveOnboardingDraft,
    completeOnboarding,
  } = usePreferences();
  const { activeHousehold, householdRole, planDefinition, refreshHouseholds } = useHousehold();
  const { refreshFamilyData } = useFamily();
  const { showToast } = useToast();

  const initialName: string =
    (user?.user_metadata?.full_name as string | undefined) ||
    (user?.user_metadata?.display_name as string | undefined) ||
    (contextDisplayName && contextDisplayName !== 'WealthNest Investor' ? contextDisplayName : '') ||
    (user?.email ? user.email.split('@')[0] : '') ||
    'Investor';

  const isJoinedInvitedHousehold = Boolean(
    activeHousehold &&
      activeHousehold.id !== 'demo-household-vaghela' &&
      householdRole &&
      householdRole !== 'primary_owner'
  );

  const [step, setStep] = useState<WizardStep>(1);
  const [dateOfBirth, setDateOfBirth] = useState<string>(financialProfile?.dateOfBirth || '');
  const [occupationType, setOccupationType] = useState<OccupationType | ''>(
    financialProfile?.occupationType || ''
  );
  const [residencyStatus, setResidencyStatus] = useState<ResidencyStatus>(
    financialProfile?.residencyStatus || 'resident_indian'
  );
  const [annualIncomeBand, setAnnualIncomeBand] = useState<AnnualIncomeBand | ''>(
    financialProfile?.annualIncomeBand || ''
  );
  const [stateRegion, setStateRegion] = useState<string>(financialProfile?.state || '');
  const [city, setCity] = useState<string>(financialProfile?.city || '');

  const [taxRegime, setTaxRegime] = useState<'new' | 'old'>(preferences.taxRegime || 'new');
  const [riskProfile, setRiskProfile] = useState<RiskProfile>(
    financialProfile?.riskProfile || 'moderate'
  );

  const [displayName, setDisplayName] = useState<string>(initialName);
  const [householdName, setHouseholdName] = useState<string>(() => {
    if (activeHousehold && activeHousehold.id !== 'demo-household-vaghela') {
      return activeHousehold.name;
    }
    return `${initialName}'s Household`;
  });

  const [errors, setErrors] = useState<Record<string, string | undefined>>({});
  const [serverError, setServerError] = useState<string | null>(null);
  const [savingDraft, setSavingDraft] = useState(false);
  const [submitting, setSubmitting] = useState(false);

  // Hydrate draft values if financialProfile loads asynchronously on resume
  useEffect(() => {
    if (!financialProfile) return;
    if (!dateOfBirth && financialProfile.dateOfBirth) {
      setDateOfBirth(financialProfile.dateOfBirth);
    }
    if (!occupationType && financialProfile.occupationType) {
      setOccupationType(financialProfile.occupationType);
    }
    if (financialProfile.residencyStatus) {
      setResidencyStatus(financialProfile.residencyStatus);
    }
    if (!annualIncomeBand && financialProfile.annualIncomeBand) {
      setAnnualIncomeBand(financialProfile.annualIncomeBand);
    }
    if (financialProfile.riskProfile) {
      setRiskProfile(financialProfile.riskProfile);
    }
    if (!stateRegion && financialProfile.state) {
      setStateRegion(financialProfile.state);
    }
    if (!city && financialProfile.city) {
      setCity(financialProfile.city);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [financialProfile]);

  useEffect(() => {
    if (
      activeHousehold &&
      activeHousehold.id !== 'demo-household-vaghela' &&
      householdName.endsWith("'s Household")
    ) {
      setHouseholdName(activeHousehold.name);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeHousehold?.id, activeHousehold?.name]);

  const selectedOccupationHint = useMemo(() => {
    return OCCUPATION_OPTIONS.find((opt) => opt.value === occupationType)?.runwayHint ?? null;
  }, [occupationType]);

  const handleStep1Next = async () => {
    setServerError(null);
    const stepErrors = validateOnboardingStep1({
      dateOfBirth,
      occupationType: occupationType || null,
      residencyStatus,
      annualIncomeBand: annualIncomeBand || null,
    });
    setErrors(stepErrors as Record<string, string | undefined>);
    if (Object.keys(stepErrors).length > 0) return;

    setSavingDraft(true);
    try {
      await saveOnboardingDraft({
        dateOfBirth,
        occupationType: occupationType as OccupationType,
        residencyStatus,
        annualIncomeBand: (annualIncomeBand as AnnualIncomeBand) || null,
        state: stateRegion.trim() || null,
        city: city.trim() || null,
      });
    } finally {
      setSavingDraft(false);
    }
    setStep(2);
  };

  const handleStep2Next = () => {
    setServerError(null);
    const stepErrors = validateOnboardingStep2({
      taxRegime,
      riskProfile,
    });
    setErrors(stepErrors as Record<string, string | undefined>);
    if (Object.keys(stepErrors).length > 0) return;
    setStep(3);
  };

  const handleFinalSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setServerError(null);

    const validationErrors = validateCompleteOnboardingInput(
      {
        dateOfBirth,
        occupationType: occupationType as OccupationType,
        residencyStatus,
        annualIncomeBand: (annualIncomeBand as AnnualIncomeBand) || null,
        riskProfile,
        taxRegime,
        displayName: displayName.trim() || initialName,
        householdName: isJoinedInvitedHousehold ? undefined : householdName.trim(),
        state: stateRegion.trim() || null,
        city: city.trim() || null,
      },
      { requireHouseholdName: !isJoinedInvitedHousehold }
    );

    if (displayName.trim().length < 2) {
      setErrors({
        ...(validationErrors as Record<string, string | undefined>),
        displayName: 'Display name must be at least 2 characters',
      });
      return;
    }

    setErrors(validationErrors as Record<string, string | undefined>);
    if (Object.keys(validationErrors).length > 0) return;

    setSubmitting(true);
    try {
      const outcome = await completeOnboarding({
        dateOfBirth,
        occupationType: occupationType as OccupationType,
        residencyStatus,
        annualIncomeBand: (annualIncomeBand as AnnualIncomeBand) || null,
        riskProfile,
        taxRegime,
        numberFormat: preferences.numberFormat || 'en-IN',
        defaultCurrency: preferences.defaultCurrency || 'INR',
        displayName: displayName.trim(),
        householdName: isJoinedInvitedHousehold ? null : householdName.trim(),
        state: stateRegion.trim() || null,
        city: city.trim() || null,
      });

      if (!outcome.success) {
        setServerError(outcome.error || 'Could not complete onboarding setup. Please try again.');
        setSubmitting(false);
        return;
      }

      await refreshHouseholds(outcome.householdId);
      await refreshFamilyData();
      await queryClient.invalidateQueries();

      showToast('Welcome to WealthNest! Your planning profile is ready.', 'success');
      navigate('/', { replace: true });
    } catch (err: any) {
      setServerError(err?.message || 'Unexpected error completing onboarding.');
      setSubmitting(false);
    }
  };

  const handleSignOut = async () => {
    await signOut();
    navigate('/login', { replace: true });
  };

  return (
    <AuthSplitLayout branding={<AuthBrandingPanel />}>
      <div className="bg-slate-900/80 border border-slate-800 rounded-2xl p-5 sm:p-7 backdrop-blur-xl shadow-2xl space-y-5">
        {/* Top Identity & Escape Hatch */}
        <div className="flex items-center justify-between gap-3 border-b border-slate-800/80 pb-4">
          <div className="flex items-center gap-2.5 min-w-0">
            <div className="w-9 h-9 rounded-xl bg-emerald-500/15 border border-emerald-500/30 flex items-center justify-center text-emerald-400 shrink-0">
              <Sparkles className="w-4 h-4" />
            </div>
            <div className="min-w-0">
              <h1 className="text-base sm:text-lg font-bold text-white leading-tight">
                Personalize Your Wealth Engine
              </h1>
              <p className="text-[11px] text-slate-400 truncate">
                Signed in as {user?.email || 'Investor'}
              </p>
            </div>
          </div>

          <Button
            type="button"
            variant="ghost"
            size="sm"
            onClick={handleSignOut}
            className="h-8 px-2.5 text-xs text-slate-400 hover:text-white hover:bg-slate-800 gap-1.5 shrink-0"
          >
            <LogOut className="w-3.5 h-3.5" />
            <span>Sign out</span>
          </Button>
        </div>

        {/* 3-Step Progress Indicator */}
        <ol
          aria-label="Onboarding steps"
          className="grid grid-cols-3 gap-2"
        >
          {STEP_META.map((item) => {
            const isActive = step === item.step;
            const isCompleted = step > item.step;
            return (
              <li
                key={item.step}
                className={`rounded-xl border px-2.5 py-2 text-xs transition-colors flex items-center gap-2 ${
                  isActive
                    ? 'bg-emerald-500/15 border-emerald-500/40 text-emerald-300 font-semibold'
                    : isCompleted
                      ? 'bg-slate-950/70 border-emerald-500/25 text-slate-200'
                      : 'bg-slate-950/40 border-slate-800 text-slate-500'
                }`}
              >
                <span
                  className={`w-5 h-5 rounded-full text-[11px] flex items-center justify-center shrink-0 font-bold ${
                    isActive
                      ? 'bg-emerald-500 text-slate-950'
                      : isCompleted
                        ? 'bg-emerald-500/20 text-emerald-400'
                        : 'bg-slate-800 text-slate-400'
                  }`}
                >
                  {isCompleted ? '✓' : item.step}
                </span>
                <span className="truncate">{item.title}</span>
              </li>
            );
          })}
        </ol>

        {/* DPDP Privacy Assurance Banner */}
        <div className="rounded-xl bg-slate-950/70 border border-slate-800/90 px-3.5 py-2.5 flex items-start gap-2.5 text-[11px] text-slate-300">
          <ShieldCheck className="w-4 h-4 text-emerald-400 shrink-0 mt-0.5" />
          <span>
            Used strictly to calibrate goal horizons, emergency runway, and Indian tax defaults. We{' '}
            <strong className="text-white">never</strong> ask for Aadhaar, bank logins, broker
            credentials, or CAS passwords.
          </span>
        </div>

        {serverError && (
          <div
            role="alert"
            className="p-3 rounded-xl bg-rose-500/10 border border-rose-500/30 text-rose-200 text-xs flex items-start gap-2"
          >
            <AlertCircle className="w-4 h-4 text-rose-400 shrink-0 mt-0.5" />
            <span>{serverError}</span>
          </div>
        )}

        <form onSubmit={handleFinalSubmit} className="space-y-4" noValidate>
          {/* ============================================================== */}
          {/* STEP 1: ABOUT YOU                                              */}
          {/* ============================================================== */}
          {step === 1 && (
            <div className="space-y-4">
              <div>
                <label
                  htmlFor="onboarding-dob"
                  className="block text-xs font-medium text-slate-200 mb-1.5"
                >
                  Date of Birth <span className="text-emerald-400">*</span>
                </label>
                <div className="relative">
                  <Calendar className="w-4 h-4 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none" />
                  <input
                    id="onboarding-dob"
                    type="date"
                    value={dateOfBirth}
                    max={new Date().toISOString().split('T')[0]}
                    onChange={(e) => {
                      setDateOfBirth(e.target.value);
                      setErrors((prev) => ({ ...prev, dateOfBirth: undefined }));
                    }}
                    className="w-full h-10 pl-9 pr-3 rounded-xl bg-slate-950 border border-slate-800 text-sm text-white focus:outline-none focus:border-emerald-500"
                  />
                </div>
                {errors.dateOfBirth ? (
                  <p className="text-[11px] text-rose-400 mt-1">{errors.dateOfBirth}</p>
                ) : (
                  <p className="text-[11px] text-slate-500 mt-1">
                    Powers retirement timeline and goal horizon projections.
                  </p>
                )}
              </div>

              <div>
                <label
                  htmlFor="onboarding-occupation"
                  className="block text-xs font-medium text-slate-200 mb-1.5"
                >
                  Primary Occupation <span className="text-emerald-400">*</span>
                </label>
                <div className="relative">
                  <Briefcase className="w-4 h-4 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none" />
                  <select
                    id="onboarding-occupation"
                    value={occupationType}
                    onChange={(e) => {
                      setOccupationType(e.target.value as OccupationType);
                      setErrors((prev) => ({ ...prev, occupationType: undefined }));
                    }}
                    className="w-full h-10 pl-9 pr-3 rounded-xl bg-slate-950 border border-slate-800 text-sm text-white focus:outline-none focus:border-emerald-500"
                  >
                    <option value="">Select occupation profile...</option>
                    {OCCUPATION_OPTIONS.map((opt) => (
                      <option key={opt.value} value={opt.value}>
                        {opt.label}
                      </option>
                    ))}
                  </select>
                </div>
                {errors.occupationType && (
                  <p className="text-[11px] text-rose-400 mt-1">{errors.occupationType}</p>
                )}
                {selectedOccupationHint && (
                  <p className="text-[11px] text-emerald-400 mt-1">{selectedOccupationHint}</p>
                )}
              </div>

              <fieldset className="space-y-2">
                <legend className="text-xs font-medium text-slate-200 flex items-center gap-1.5">
                  <Globe2 className="w-3.5 h-3.5 text-indigo-400" />
                  <span>
                    Indian Tax Residency Status <span className="text-emerald-400">*</span>
                  </span>
                </legend>
                <div className="space-y-2">
                  {RESIDENCY_OPTIONS.map((opt) => {
                    const selected = residencyStatus === opt.value;
                    return (
                      <label
                        key={opt.value}
                        className={`block rounded-xl border p-3 cursor-pointer transition-colors ${
                          selected
                            ? 'bg-indigo-500/15 border-indigo-500/50'
                            : 'bg-slate-950/60 border-slate-800 hover:border-slate-700'
                        }`}
                      >
                        <div className="flex items-start gap-2.5">
                          <input
                            type="radio"
                            name="residencyStatus"
                            value={opt.value}
                            checked={selected}
                            onChange={() => setResidencyStatus(opt.value)}
                            className="mt-0.5 accent-emerald-500"
                          />
                          <div className="min-w-0">
                            <div className="text-xs font-semibold text-white">{opt.label}</div>
                            <div className="text-[11px] text-slate-400 mt-0.5">
                              {opt.description}
                            </div>
                          </div>
                        </div>
                      </label>
                    );
                  })}
                </div>
                <p className="text-[11px] text-slate-500">
                  For planning guidance only — confirm exact residential status with your tax
                  advisor.
                </p>
              </fieldset>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 pt-1">
                <div>
                  <label
                    htmlFor="onboarding-income-band"
                    className="block text-xs font-medium text-slate-300 mb-1"
                  >
                    Annual Income Band <span className="text-slate-500">(Optional)</span>
                  </label>
                  <select
                    id="onboarding-income-band"
                    value={annualIncomeBand}
                    onChange={(e) => setAnnualIncomeBand(e.target.value as AnnualIncomeBand)}
                    className="w-full h-9 px-3 rounded-xl bg-slate-950 border border-slate-800 text-xs text-white focus:outline-none focus:border-emerald-500"
                  >
                    <option value="">Skip for now</option>
                    {INCOME_BAND_OPTIONS.map((opt) => (
                      <option key={opt.value} value={opt.value}>
                        {opt.label}
                      </option>
                    ))}
                  </select>
                </div>

                <div>
                  <label
                    htmlFor="onboarding-city"
                    className="block text-xs font-medium text-slate-300 mb-1"
                  >
                    City / State <span className="text-slate-500">(Optional)</span>
                  </label>
                  <input
                    id="onboarding-city"
                    type="text"
                    placeholder="e.g. Mumbai, MH"
                    value={city}
                    onChange={(e) => setCity(e.target.value)}
                    maxLength={60}
                    className="w-full h-9 px-3 rounded-xl bg-slate-950 border border-slate-800 text-xs text-white placeholder:text-slate-600 focus:outline-none focus:border-emerald-500"
                  />
                </div>
              </div>

              <div className="pt-2 flex justify-end">
                <Button
                  type="button"
                  onClick={handleStep1Next}
                  disabled={savingDraft}
                  className="w-full sm:w-auto h-10 px-5 bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-semibold gap-2"
                >
                  {savingDraft ? (
                    <Loader2 className="w-4 h-4 animate-spin" />
                  ) : (
                    <>
                      <span>Continue to Tax &amp; Risk</span>
                      <ArrowRight className="w-4 h-4" />
                    </>
                  )}
                </Button>
              </div>
            </div>
          )}

          {/* ============================================================== */}
          {/* STEP 2: TAX REGIME & GUIDED RISK BASELINE                      */}
          {/* ============================================================== */}
          {step === 2 && (
            <div className="space-y-4">
              <fieldset className="space-y-2">
                <legend className="text-xs font-medium text-slate-200">
                  Preferred Income Tax Regime <span className="text-emerald-400">*</span>
                </legend>
                <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                  <label
                    className={`rounded-xl border p-3 cursor-pointer transition-colors ${
                      taxRegime === 'new'
                        ? 'bg-emerald-500/15 border-emerald-500/50'
                        : 'bg-slate-950/60 border-slate-800 hover:border-slate-700'
                    }`}
                  >
                    <div className="flex items-start gap-2">
                      <input
                        type="radio"
                        name="taxRegime"
                        value="new"
                        checked={taxRegime === 'new'}
                        onChange={() => setTaxRegime('new')}
                        className="mt-0.5 accent-emerald-500"
                      />
                      <div>
                        <div className="text-xs font-semibold text-white">
                          New Regime (Sec 115BAC)
                        </div>
                        <div className="text-[11px] text-slate-400 mt-0.5">
                          Default simplified slabs with ₹75,000 salaried standard deduction.
                        </div>
                      </div>
                    </div>
                  </label>

                  <label
                    className={`rounded-xl border p-3 cursor-pointer transition-colors ${
                      taxRegime === 'old'
                        ? 'bg-emerald-500/15 border-emerald-500/50'
                        : 'bg-slate-950/60 border-slate-800 hover:border-slate-700'
                    }`}
                  >
                    <div className="flex items-start gap-2">
                      <input
                        type="radio"
                        name="taxRegime"
                        value="old"
                        checked={taxRegime === 'old'}
                        onChange={() => setTaxRegime('old')}
                        className="mt-0.5 accent-emerald-500"
                      />
                      <div>
                        <div className="text-xs font-semibold text-white">
                          Old Regime (80C / 80D / 24b)
                        </div>
                        <div className="text-[11px] text-slate-400 mt-0.5">
                          Claims PPF/ELSS 80C, health insurance 80D, HRA &amp; home loan deductions.
                        </div>
                      </div>
                    </div>
                  </label>
                </div>
                <p className="text-[11px] text-slate-500">
                  Editable anytime under Settings → Localization &amp; Tax Standards.
                </p>
              </fieldset>

              <fieldset className="space-y-2">
                <legend className="text-xs font-medium text-slate-200 flex items-center gap-1.5">
                  <TrendingUp className="w-3.5 h-3.5 text-emerald-400" />
                  <span>
                    Investment Horizon &amp; Risk Baseline <span className="text-emerald-400">*</span>
                  </span>
                </legend>
                <div className="space-y-2">
                  {RISK_PROFILE_OPTIONS.map((opt) => {
                    const selected = riskProfile === opt.value;
                    return (
                      <label
                        key={opt.value}
                        className={`block rounded-xl border p-3 cursor-pointer transition-colors ${
                          selected
                            ? 'bg-emerald-500/15 border-emerald-500/50'
                            : 'bg-slate-950/60 border-slate-800 hover:border-slate-700'
                        }`}
                      >
                        <div className="flex items-start gap-2.5">
                          <input
                            type="radio"
                            name="riskProfile"
                            value={opt.value}
                            checked={selected}
                            onChange={() => setRiskProfile(opt.value)}
                            className="mt-1 accent-emerald-500"
                          />
                          <div className="min-w-0 flex-1">
                            <div className="flex items-center justify-between gap-2 flex-wrap">
                              <span className="text-xs font-semibold text-white">{opt.label}</span>
                              <span className="text-[10px] px-2 py-0.5 rounded-full bg-slate-900 border border-slate-700 text-slate-300">
                                {opt.badge}
                              </span>
                            </div>
                            <div className="text-[11px] text-emerald-300/90 mt-0.5">
                              {opt.horizonHint} · {opt.drawdownComfort}
                            </div>
                            <div className="text-[11px] text-slate-400 mt-0.5">
                              {opt.description}
                            </div>
                          </div>
                        </div>
                      </label>
                    );
                  })}
                </div>
                {errors.riskProfile && (
                  <p className="text-[11px] text-rose-400 mt-1">{errors.riskProfile}</p>
                )}
              </fieldset>

              <div className="pt-2 flex items-center justify-between gap-3">
                <Button
                  type="button"
                  variant="outline"
                  onClick={() => setStep(1)}
                  className="h-10 px-4 border-slate-700 text-xs gap-1.5"
                >
                  <ArrowLeft className="w-3.5 h-3.5" />
                  <span>Back</span>
                </Button>
                <Button
                  type="button"
                  onClick={handleStep2Next}
                  className="h-10 px-5 bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-semibold gap-2"
                >
                  <span>Continue to Household</span>
                  <ArrowRight className="w-4 h-4" />
                </Button>
              </div>
            </div>
          )}

          {/* ============================================================== */}
          {/* STEP 3: HOUSEHOLD & STARTER PLAN CONFIRMATION                  */}
          {/* ============================================================== */}
          {step === 3 && (
            <div className="space-y-4">
              <div>
                <label
                  htmlFor="onboarding-display-name"
                  className="block text-xs font-medium text-slate-200 mb-1.5"
                >
                  Your Display Name <span className="text-emerald-400">*</span>
                </label>
                <div className="relative">
                  <User className="w-4 h-4 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none" />
                  <input
                    id="onboarding-display-name"
                    type="text"
                    value={displayName}
                    onChange={(e) => {
                      setDisplayName(e.target.value);
                      setErrors((prev) => ({ ...prev, displayName: undefined }));
                    }}
                    maxLength={80}
                    className="w-full h-10 pl-9 pr-3 rounded-xl bg-slate-950 border border-slate-800 text-sm text-white focus:outline-none focus:border-emerald-500"
                  />
                </div>
                {errors.displayName && (
                  <p className="text-[11px] text-rose-400 mt-1">{errors.displayName}</p>
                )}
              </div>

              {isJoinedInvitedHousehold ? (
                <div className="rounded-xl bg-emerald-500/10 border border-emerald-500/30 p-3.5 space-y-1.5">
                  <div className="flex items-center justify-between gap-2">
                    <span className="text-xs font-semibold text-emerald-300 flex items-center gap-1.5">
                      <CheckCircle2 className="w-4 h-4" />
                      Joined Family Workspace
                    </span>
                    <Badge
                      variant="outline"
                      className="text-[10px] uppercase border-emerald-500/40 text-emerald-300"
                    >
                      {householdRole}
                    </Badge>
                  </div>
                  <div className="text-sm font-bold text-white">{activeHousehold?.name}</div>
                  <p className="text-[11px] text-slate-300">
                    Your invitation is active — we will connect you directly to this household
                    without creating a duplicate solo workspace.
                  </p>
                </div>
              ) : (
                <div>
                  <label
                    htmlFor="onboarding-household-name"
                    className="block text-xs font-medium text-slate-200 mb-1.5"
                  >
                    Household Workspace Name <span className="text-emerald-400">*</span>
                  </label>
                  <div className="relative">
                    <Home className="w-4 h-4 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2 pointer-events-none" />
                    <input
                      id="onboarding-household-name"
                      type="text"
                      value={householdName}
                      onChange={(e) => {
                        setHouseholdName(e.target.value);
                        setErrors((prev) => ({ ...prev, householdName: undefined }));
                      }}
                      placeholder="e.g. Vaghela Family Household"
                      maxLength={80}
                      className="w-full h-10 pl-9 pr-3 rounded-xl bg-slate-950 border border-slate-800 text-sm text-white focus:outline-none focus:border-emerald-500"
                    />
                  </div>
                  {errors.householdName ? (
                    <p className="text-[11px] text-rose-400 mt-1">{errors.householdName}</p>
                  ) : (
                    <p className="text-[11px] text-slate-500 mt-1">
                      You can add spouse, HUF, children, or parents later from Family &amp; Demats.
                    </p>
                  )}
                </div>
              )}

              {/* Active Plan Tier Summary Card */}
              <div className="rounded-xl bg-slate-950/80 border border-slate-800 p-3.5 flex items-center justify-between gap-3">
                <div className="min-w-0">
                  <div className="text-[11px] uppercase tracking-wider text-slate-400 flex items-center gap-1.5">
                    <Crown className="w-3.5 h-3.5 text-amber-400" />
                    <span>Active Household Plan</span>
                  </div>
                  <div className="text-sm font-semibold text-white mt-0.5">
                    {planDefinition.name}
                  </div>
                  <div className="text-[11px] text-slate-400 mt-0.5">{planDefinition.tagline}</div>
                </div>
                <Badge
                  variant="outline"
                  className="text-[11px] border-indigo-500/30 bg-indigo-500/10 text-indigo-300 shrink-0"
                >
                  {planDefinition.shortLabel}
                </Badge>
              </div>

              <div className="pt-2 flex flex-col-reverse sm:flex-row sm:items-center sm:justify-between gap-2.5">
                <Button
                  type="button"
                  variant="outline"
                  onClick={() => setStep(2)}
                  disabled={submitting}
                  className="h-10 px-4 border-slate-700 text-xs gap-1.5"
                >
                  <ArrowLeft className="w-3.5 h-3.5" />
                  <span>Back</span>
                </Button>

                <Button
                  type="submit"
                  disabled={submitting}
                  className="h-10 px-5 bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-semibold gap-2"
                >
                  {submitting ? (
                    <>
                      <Loader2 className="w-4 h-4 animate-spin" />
                      <span>Provisioning Workspace...</span>
                    </>
                  ) : (
                    <>
                      <CheckCircle2 className="w-4 h-4" />
                      <span>Complete Setup &amp; Open Dashboard</span>
                    </>
                  )}
                </Button>
              </div>
            </div>
          )}
        </form>
      </div>
    </AuthSplitLayout>
  );
}
