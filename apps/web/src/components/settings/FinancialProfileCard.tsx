import React, { useState } from 'react';
import {
  AnnualIncomeBand,
  INCOME_BAND_OPTIONS,
  OCCUPATION_OPTIONS,
  OccupationType,
  RESIDENCY_OPTIONS,
  RISK_PROFILE_OPTIONS,
  ResidencyStatus,
  RiskProfile,
  getRecommendedEmergencyRunwayMonths,
  validateOnboardingStep1,
} from '@wealthnest/domain';
import { usePreferences } from '@/lib/preferences/preferences-context';
import { useToast } from '@/components/ui/Toast';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/Card';
import { Button } from '@/components/ui/Button';
import { Badge } from '@/components/ui/Badge';
import { ResponsiveModalShell } from '@/components/ui/ResponsiveModalShell';
import { Compass, Loader2, Pencil, Sparkles } from 'lucide-react';

export function FinancialProfileCard() {
  const { financialProfile, onboardingVersion, updateFinancialProfile } = usePreferences();
  const { showToast } = useToast();

  const [isOpen, setIsOpen] = useState(false);
  const [dateOfBirth, setDateOfBirth] = useState('');
  const [occupationType, setOccupationType] = useState<OccupationType>('salaried');
  const [residencyStatus, setResidencyStatus] = useState<ResidencyStatus>('resident_indian');
  const [annualIncomeBand, setAnnualIncomeBand] = useState<AnnualIncomeBand | ''>('');
  const [riskProfile, setRiskProfile] = useState<RiskProfile>('moderate');
  const [city, setCity] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);

  const openEditor = () => {
    setDateOfBirth(financialProfile?.dateOfBirth || '');
    setOccupationType(financialProfile?.occupationType || 'salaried');
    setResidencyStatus(financialProfile?.residencyStatus || 'resident_indian');
    setAnnualIncomeBand(financialProfile?.annualIncomeBand || '');
    setRiskProfile(financialProfile?.riskProfile || 'moderate');
    setCity(financialProfile?.city || '');
    setError(null);
    setIsOpen(true);
  };

  const handleSave = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);

    const errs = validateOnboardingStep1({
      dateOfBirth,
      occupationType,
      residencyStatus,
      annualIncomeBand: annualIncomeBand || null,
    });
    const firstErr = Object.values(errs).find(Boolean);
    if (firstErr) {
      setError(firstErr);
      return;
    }

    setSaving(true);
    const ok = await updateFinancialProfile({
      dateOfBirth,
      occupationType,
      residencyStatus,
      annualIncomeBand: (annualIncomeBand as AnnualIncomeBand) || null,
      riskProfile,
      city: city.trim() || null,
    });
    setSaving(false);

    if (!ok) {
      setError('Could not save planning profile. Please try again.');
      return;
    }

    showToast('Financial planning profile updated', 'success');
    setIsOpen(false);
  };

  const occupationLabel =
    OCCUPATION_OPTIONS.find((o) => o.value === financialProfile?.occupationType)?.label ||
    'Not configured';
  const residencyLabel =
    RESIDENCY_OPTIONS.find((r) => r.value === financialProfile?.residencyStatus)?.label ||
    'Not configured';
  const riskLabel =
    RISK_PROFILE_OPTIONS.find((r) => r.value === financialProfile?.riskProfile)?.label ||
    'Not configured';
  const incomeLabel =
    INCOME_BAND_OPTIONS.find((i) => i.value === financialProfile?.annualIncomeBand)?.label ||
    'Not specified';
  const runway = getRecommendedEmergencyRunwayMonths(financialProfile?.occupationType);

  return (
    <>
      <Card className="bg-slate-900 border-slate-800">
        <CardHeader className="p-4 pb-2 flex flex-row items-center justify-between gap-2 space-y-0">
          <CardTitle className="text-base text-white flex items-center gap-2">
            <Compass className="w-4 h-4 text-emerald-400" />
            Financial Planning Profile
          </CardTitle>
          <Button
            type="button"
            variant="outline"
            size="sm"
            onClick={openEditor}
            className="h-8 px-2.5 text-xs border-slate-700 hover:bg-slate-800 gap-1.5"
          >
            <Pencil className="w-3.5 h-3.5" />
            <span>{financialProfile ? 'Edit Planning Profile' : 'Complete Planning Profile'}</span>
          </Button>
        </CardHeader>

        <CardContent className="p-4 pt-2">
          {!financialProfile ? (
            <div className="rounded-xl bg-slate-950/70 border border-slate-800 p-3.5 flex items-start justify-between gap-3">
              <div className="space-y-1">
                <div className="text-xs font-semibold text-white flex items-center gap-1.5">
                  <Sparkles className="w-3.5 h-3.5 text-amber-400" />
                  <span>
                    {onboardingVersion === 0
                      ? 'Personalize Goal & Emergency Runway Insights'
                      : 'Planning Baseline Not Set Yet'}
                  </span>
                </div>
                <p className="text-xs text-slate-400">
                  Add your date of birth, occupation, residency status, and risk baseline to
                  calibrate retirement horizons and emergency reserve targets.
                </p>
              </div>
            </div>
          ) : (
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 pt-1">
              <div className="p-2.5 rounded-lg bg-slate-950/70 border border-slate-800/80">
                <div className="text-[11px] uppercase tracking-wider text-slate-400">
                  Date of Birth
                </div>
                <div className="text-sm font-medium text-white mt-0.5 font-mono">
                  {financialProfile.dateOfBirth || '—'}
                </div>
              </div>

              <div className="p-2.5 rounded-lg bg-slate-950/70 border border-slate-800/80">
                <div className="text-[11px] uppercase tracking-wider text-slate-400">
                  Occupation &amp; Runway
                </div>
                <div className="text-sm font-medium text-white mt-0.5 truncate">
                  {occupationLabel}
                </div>
                <div className="text-[11px] text-emerald-400 mt-0.5">
                  Target buffer:{' '}
                  {runway.minMonths === runway.maxMonths
                    ? `${runway.minMonths} mos`
                    : `${runway.minMonths}–${runway.maxMonths} mos`}
                </div>
              </div>

              <div className="p-2.5 rounded-lg bg-slate-950/70 border border-slate-800/80">
                <div className="text-[11px] uppercase tracking-wider text-slate-400">
                  Tax Residency
                </div>
                <div className="text-sm font-medium text-white mt-0.5">{residencyLabel}</div>
              </div>

              <div className="p-2.5 rounded-lg bg-slate-950/70 border border-slate-800/80">
                <div className="text-[11px] uppercase tracking-wider text-slate-400">
                  Risk Baseline &amp; Income Band
                </div>
                <div className="flex items-center gap-2 flex-wrap mt-0.5">
                  <Badge
                    variant="outline"
                    className="text-[11px] border-emerald-500/30 bg-emerald-500/10 text-emerald-300"
                  >
                    {riskLabel}
                  </Badge>
                  <span className="text-xs text-slate-300">{incomeLabel}</span>
                </div>
              </div>
            </div>
          )}
        </CardContent>
      </Card>

      {isOpen && (
        <ResponsiveModalShell
          portal
          variant="sheet"
          onBackdropClick={() => setIsOpen(false)}
          onDismiss={() => setIsOpen(false)}
          ariaLabel="Edit Financial Planning Profile"
          panelClassName="max-w-lg bg-slate-900 border border-slate-800 rounded-2xl shadow-2xl"
          header={
            <div className="px-5 py-4 border-b border-slate-800 flex items-center justify-between">
              <div>
                <h2 className="text-base font-bold text-white">Edit Financial Planning Profile</h2>
                <p className="text-xs text-slate-400">
                  Updates your personal horizon, residency, and emergency runway baseline
                </p>
              </div>
            </div>
          }
          formProps={{ onSubmit: handleSave }}
          footer={
            <div className="px-5 py-3.5 border-t border-slate-800 flex items-center justify-end gap-2">
              <Button
                type="button"
                variant="outline"
                size="sm"
                onClick={() => setIsOpen(false)}
                disabled={saving}
              >
                Cancel
              </Button>
              <Button
                type="submit"
                size="sm"
                disabled={saving}
                className="bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-semibold gap-1.5"
              >
                {saving && <Loader2 className="w-3.5 h-3.5 animate-spin" />}
                <span>Save Planning Profile</span>
              </Button>
            </div>
          }
        >
          <div className="p-5 space-y-4">
            {error && (
              <div
                role="alert"
                className="p-3 rounded-xl bg-rose-500/10 border border-rose-500/30 text-rose-200 text-xs"
              >
                {error}
              </div>
            )}

            <div>
              <label
                htmlFor="settings-fin-dob"
                className="block text-xs font-medium text-slate-200 mb-1"
              >
                Date of Birth
              </label>
              <input
                id="settings-fin-dob"
                type="date"
                value={dateOfBirth}
                max={new Date().toISOString().split('T')[0]}
                onChange={(e) => setDateOfBirth(e.target.value)}
                className="w-full h-10 px-3 rounded-xl bg-slate-950 border border-slate-800 text-sm text-white"
              />
            </div>

            <div>
              <label
                htmlFor="settings-fin-occupation"
                className="block text-xs font-medium text-slate-200 mb-1"
              >
                Primary Occupation
              </label>
              <select
                id="settings-fin-occupation"
                value={occupationType}
                onChange={(e) => setOccupationType(e.target.value as OccupationType)}
                className="w-full h-10 px-3 rounded-xl bg-slate-950 border border-slate-800 text-sm text-white"
              >
                {OCCUPATION_OPTIONS.map((o) => (
                  <option key={o.value} value={o.value}>
                    {o.label}
                  </option>
                ))}
              </select>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <div>
                <label
                  htmlFor="settings-fin-residency"
                  className="block text-xs font-medium text-slate-200 mb-1"
                >
                  Tax Residency
                </label>
                <select
                  id="settings-fin-residency"
                  value={residencyStatus}
                  onChange={(e) => setResidencyStatus(e.target.value as ResidencyStatus)}
                  className="w-full h-10 px-3 rounded-xl bg-slate-950 border border-slate-800 text-sm text-white"
                >
                  {RESIDENCY_OPTIONS.map((r) => (
                    <option key={r.value} value={r.value}>
                      {r.label}
                    </option>
                  ))}
                </select>
              </div>

              <div>
                <label
                  htmlFor="settings-fin-risk"
                  className="block text-xs font-medium text-slate-200 mb-1"
                >
                  Risk Baseline
                </label>
                <select
                  id="settings-fin-risk"
                  value={riskProfile}
                  onChange={(e) => setRiskProfile(e.target.value as RiskProfile)}
                  className="w-full h-10 px-3 rounded-xl bg-slate-950 border border-slate-800 text-sm text-white"
                >
                  {RISK_PROFILE_OPTIONS.map((r) => (
                    <option key={r.value} value={r.value}>
                      {r.label}
                    </option>
                  ))}
                </select>
              </div>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
              <div>
                <label
                  htmlFor="settings-fin-income"
                  className="block text-xs font-medium text-slate-200 mb-1"
                >
                  Annual Income Band (Optional)
                </label>
                <select
                  id="settings-fin-income"
                  value={annualIncomeBand}
                  onChange={(e) => setAnnualIncomeBand(e.target.value as AnnualIncomeBand)}
                  className="w-full h-10 px-3 rounded-xl bg-slate-950 border border-slate-800 text-sm text-white"
                >
                  <option value="">Prefer not to specify</option>
                  {INCOME_BAND_OPTIONS.map((i) => (
                    <option key={i.value} value={i.value}>
                      {i.label}
                    </option>
                  ))}
                </select>
              </div>

              <div>
                <label
                  htmlFor="settings-fin-city"
                  className="block text-xs font-medium text-slate-200 mb-1"
                >
                  City / State (Optional)
                </label>
                <input
                  id="settings-fin-city"
                  type="text"
                  value={city}
                  onChange={(e) => setCity(e.target.value)}
                  placeholder="e.g. Ahmedabad, GJ"
                  className="w-full h-10 px-3 rounded-xl bg-slate-950 border border-slate-800 text-sm text-white"
                />
              </div>
            </div>
          </div>
        </ResponsiveModalShell>
      )}
    </>
  );
}
