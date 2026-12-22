import { describe, it, expect } from 'vitest';
import {
  DIRECT_PLAN_PRICING_INR,
  buildUpiPaymentUri,
  isValidUtrReference,
} from '../plans/direct-billing.js';

describe('Phase 3A: Direct UPI / NEFT Billing Helpers', () => {
  it('builds a valid NPCI UPI payment URI with integer paise converted to INR', () => {
    const uri = buildUpiPaymentUri({
      upiId: 'wealthnest@upi',
      payeeName: 'WealthNest India',
      amountPaise: DIRECT_PLAN_PRICING_INR.pro.annualPaise,
      transactionNote: 'WN PRO Vaghela Family',
    });

    expect(uri).toContain('upi://pay?');
    expect(uri).toContain('pa=wealthnest%40upi');
    expect(uri).toContain('am=1499.00');
    expect(uri).toContain('cu=INR');
  });

  it('validates 12-digit UPI UTR and 10-22 char NEFT/IMPS references', () => {
    expect(isValidUtrReference('435612987654')).toBe(true);
    expect(isValidUtrReference('HDFCN20261222001234')).toBe(true);
    expect(isValidUtrReference('12345')).toBe(false);
    expect(isValidUtrReference('INVALID-UTR!@#')).toBe(false);
  });
});
