import { describe, it, expect } from 'vitest';
import { Money } from '../money/money.js';
import { calculateGoalsSummary } from '../goals/goal-calculator.js';
import {
  calculateRetirementTargetDate,
  getRecommendedEmergencyRunwayMonths,
  getRecommendedEmergencyTargetMonths,
  isOnboardingRequired,
  mapRiskProfileToAllocationModel,
  validateCompleteOnboardingInput,
  validateDateOfBirth,
  validateOnboardingStep1,
  validateOnboardingStep2,
} from '../onboarding/onboarding-profile.js';

describe('Phase 19: Progressive Onboarding & Financial Profile Domain Rules', () => {
  it('identifies statuses requiring onboarding redirect vs non-blocking access', () => {
    expect(isOnboardingRequired('not_started')).toBe(true);
    expect(isOnboardingRequired('in_progress')).toBe(true);
    expect(isOnboardingRequired('completed')).toBe(false);
    expect(isOnboardingRequired('action_required')).toBe(false);
    expect(isOnboardingRequired(undefined)).toBe(false);
  });

  it('validates date of birth against empty, malformed, and future dates', () => {
    const refNow = new Date('2026-12-02T00:00:00Z');
    expect(validateDateOfBirth('', refNow)).toMatch(/required/i);
    expect(validateDateOfBirth('15-08-1992', refNow)).toMatch(/YYYY-MM-DD/i);
    expect(validateDateOfBirth('2027-01-01', refNow)).toMatch(/future/i);
    expect(validateDateOfBirth('1800-01-01', refNow)).toMatch(/realistic/i);
    expect(validateDateOfBirth('1992-08-15', refNow)).toBeUndefined();
  });

  it('validates Step 1, Step 2, and complete onboarding inputs including invited household mode', () => {
    const emptyStep1 = validateOnboardingStep1({
      dateOfBirth: '',
      occupationType: null,
      residencyStatus: null,
    });
    expect(emptyStep1.dateOfBirth).toBeDefined();
    expect(emptyStep1.occupationType).toBeDefined();
    expect(emptyStep1.residencyStatus).toBeDefined();

    const validStep2 = validateOnboardingStep2({
      taxRegime: 'old',
      riskProfile: 'moderate',
    });
    expect(Object.keys(validStep2)).toHaveLength(0);

    const soloMissingHousehold = validateCompleteOnboardingInput(
      {
        dateOfBirth: '1990-04-12',
        occupationType: 'salaried',
        residencyStatus: 'resident_indian',
        riskProfile: 'moderate',
        taxRegime: 'new',
        householdName: 'A',
      },
      { requireHouseholdName: true }
    );
    expect(soloMissingHousehold.householdName).toMatch(/at least 2 characters/i);

    const invitedValid = validateCompleteOnboardingInput(
      {
        dateOfBirth: '1990-04-12',
        occupationType: 'salaried',
        residencyStatus: 'resident_indian',
        riskProfile: 'moderate',
        taxRegime: 'new',
        householdName: null,
      },
      { requireHouseholdName: false }
    );
    expect(Object.keys(invitedValid)).toHaveLength(0);
  });

  it('maps occupation profiles to conservative emergency-fund runway heuristics', () => {
    expect(getRecommendedEmergencyRunwayMonths('salaried')).toEqual({
      minMonths: 6,
      maxMonths: 6,
    });
    expect(getRecommendedEmergencyRunwayMonths('business_owner')).toEqual({
      minMonths: 9,
      maxMonths: 12,
    });
    expect(getRecommendedEmergencyRunwayMonths('government_retired')).toEqual({
      minMonths: 3,
      maxMonths: 6,
    });
  });

  it('calibrates concrete emergency target months, allocation models, and retirement dates from financial profile', () => {
    expect(getRecommendedEmergencyTargetMonths('business_owner')).toBe(12);
    expect(getRecommendedEmergencyTargetMonths('freelancer_consultant')).toBe(9);
    expect(getRecommendedEmergencyTargetMonths('salaried')).toBe(6);
    expect(getRecommendedEmergencyTargetMonths(undefined)).toBe(6);

    expect(mapRiskProfileToAllocationModel('aggressive')).toBe('aggressive');
    expect(mapRiskProfileToAllocationModel('moderate')).toBe('balanced');
    expect(mapRiskProfileToAllocationModel('conservative')).toBe('conservative');

    const refNow = new Date('2026-12-02T00:00:00Z');
    expect(calculateRetirementTargetDate('1991-03-20', 60, refNow)).toBe('2051-03-20');
    expect(calculateRetirementTargetDate('1964-05-10', 60, refNow)).toBe('2031-05-10');

    const summary = calculateGoalsSummary(
      [],
      Money.fromDecimal(400000, 'INR'),
      Money.fromDecimal(50000, 'INR'),
      'INR',
      12
    );
    expect(summary.emergencyFund.monthsRunway).toBe(8);
    expect(summary.emergencyFund.status).toBe('warning');
    expect(summary.emergencyFund.recommendedTargetCorpus.toDecimal()).toBe(600000);
  });
});
