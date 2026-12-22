export type DirectPaymentMethod = 'manual_upi' | 'manual_neft';
export type BillingInterval = 'monthly' | 'annual';

export interface PlanPricingInr {
  readonly monthlyPaise: number;
  readonly annualPaise: number;
}

export const DIRECT_PLAN_PRICING_INR: Readonly<Record<'pro' | 'family', PlanPricingInr>> = {
  pro: {
    monthlyPaise: 19900, // ₹199 / month
    annualPaise: 149900, // ₹1,499 / year
  },
  family: {
    monthlyPaise: 34900, // ₹349 / month
    annualPaise: 299900, // ₹2,999 / year
  },
};

export interface UpiPaymentUriParams {
  readonly upiId: string;
  readonly payeeName: string;
  readonly amountPaise: number;
  readonly transactionNote: string;
}

/**
 * Builds a standards-compliant NPCI UPI deep-link URI (upi://pay?...)
 * that opens GPay, PhonePe, Paytm, or BHIM with prefilled amount & reference.
 */
export function buildUpiPaymentUri(params: UpiPaymentUriParams): string {
  const rupees = (Math.max(0, params.amountPaise) / 100).toFixed(2);
  const query = new URLSearchParams({
    pa: params.upiId.trim(),
    pn: params.payeeName.trim(),
    am: rupees,
    cu: 'INR',
    tn: params.transactionNote.trim().slice(0, 50),
  });
  return `upi://pay?${query.toString()}`;
}

/**
 * Validates Indian UPI UTR (12 digits) or NEFT/IMPS reference numbers (10-22 alphanumeric chars).
 */
export function isValidUtrReference(reference: string): boolean {
  const cleaned = reference.trim().toUpperCase();
  return /^[A-Z0-9]{10,22}$/.test(cleaned);
}
