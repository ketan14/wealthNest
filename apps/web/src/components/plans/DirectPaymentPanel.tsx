import { useState } from 'react';
import {
  BillingInterval,
  DIRECT_PLAN_PRICING_INR,
  DirectPaymentMethod,
  PLAN_ENTITLEMENTS,
  buildUpiPaymentUri,
  isValidUtrReference,
} from '@wealthnest/domain';
import { Button } from '@/components/ui/Button';
import { Check, Copy, ExternalLink, Landmark, QrCode, Send, ShieldCheck } from 'lucide-react';

const BILLING_UPI_ID =
  (typeof import.meta !== 'undefined' && import.meta.env?.VITE_BILLING_UPI_ID?.trim()) ||
  'wealthnest@upi';
const BILLING_PAYEE_NAME =
  (typeof import.meta !== 'undefined' && import.meta.env?.VITE_BILLING_PAYEE_NAME?.trim()) ||
  'WealthNest India';
const BILLING_NEFT_ACCOUNT =
  (typeof import.meta !== 'undefined' && import.meta.env?.VITE_BILLING_NEFT_ACCOUNT?.trim()) ||
  'Configure VITE_BILLING_NEFT_ACCOUNT';
const BILLING_NEFT_IFSC =
  (typeof import.meta !== 'undefined' && import.meta.env?.VITE_BILLING_NEFT_IFSC?.trim()) ||
  'Configure VITE_BILLING_NEFT_IFSC';

export interface DirectPaymentSubmission {
  readonly requestedPlan: 'pro' | 'family';
  readonly paymentMethod: DirectPaymentMethod;
  readonly billingInterval: BillingInterval;
  readonly amountPaise: number;
  readonly paymentReference: string;
  readonly userNotes?: string;
}

interface DirectPaymentPanelProps {
  readonly requestedPlan: 'pro' | 'family';
  readonly householdName: string;
  readonly isSubmitting?: boolean;
  readonly onSubmit: (submission: DirectPaymentSubmission) => Promise<void> | void;
}

export function DirectPaymentPanel({
  requestedPlan,
  householdName,
  isSubmitting = false,
  onSubmit,
}: DirectPaymentPanelProps) {
  const [paymentMethod, setPaymentMethod] = useState<DirectPaymentMethod>('manual_upi');
  const [billingInterval, setBillingInterval] = useState<BillingInterval>('annual');
  const [utrReference, setUtrReference] = useState('');
  const [notes, setNotes] = useState('');
  const [copiedField, setCopiedField] = useState<string | null>(null);
  const [validationError, setValidationError] = useState<string | null>(null);

  const pricing = DIRECT_PLAN_PRICING_INR[requestedPlan];
  const amountPaise = billingInterval === 'annual' ? pricing.annualPaise : pricing.monthlyPaise;
  const amountInrFormatted = `₹${(amountPaise / 100).toLocaleString('en-IN')}`;
  const upiUri = buildUpiPaymentUri({
    upiId: BILLING_UPI_ID,
    payeeName: BILLING_PAYEE_NAME,
    amountPaise,
    transactionNote: `WN ${requestedPlan.toUpperCase()} ${householdName}`,
  });

  const handleCopy = async (label: string, value: string) => {
    try {
      await navigator.clipboard.writeText(value);
      setCopiedField(label);
      setTimeout(() => setCopiedField(null), 2000);
    } catch {
      // ignore clipboard errors
    }
  };

  const handleConfirm = async () => {
    setValidationError(null);
    const cleanedUtr = utrReference.trim().toUpperCase();
    if (!isValidUtrReference(cleanedUtr)) {
      setValidationError(
        'Please enter a valid 12-digit UPI UTR or 10–22 character NEFT/IMPS reference number.'
      );
      return;
    }

    await onSubmit({
      requestedPlan,
      paymentMethod,
      billingInterval,
      amountPaise,
      paymentReference: cleanedUtr,
      userNotes: notes.trim() || undefined,
    });
  };

  return (
    <div className="rounded-xl border border-border bg-muted/20 p-4 space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <p className="text-sm font-semibold text-foreground flex items-center gap-1.5">
            <ShieldCheck className="w-4 h-4 text-emerald-500" />
            Zero-Fee Direct Payment ({PLAN_ENTITLEMENTS[requestedPlan].name})
          </p>
          <p className="text-xs text-muted-foreground">
            Pay directly via UPI or NEFT/IMPS with ₹0 gateway surcharge.
          </p>
        </div>
        <div className="inline-flex rounded-lg border border-border bg-background p-0.5 text-xs">
          <button
            type="button"
            onClick={() => setBillingInterval('annual')}
            className={`px-2.5 py-1 rounded-md font-medium transition-colors ${
              billingInterval === 'annual'
                ? 'bg-primary text-primary-foreground'
                : 'text-muted-foreground hover:text-foreground'
            }`}
          >
            Annual
          </button>
          <button
            type="button"
            onClick={() => setBillingInterval('monthly')}
            className={`px-2.5 py-1 rounded-md font-medium transition-colors ${
              billingInterval === 'monthly'
                ? 'bg-primary text-primary-foreground'
                : 'text-muted-foreground hover:text-foreground'
            }`}
          >
            Monthly
          </button>
        </div>
      </div>

      {/* Method Selector */}
      <div className="grid grid-cols-2 gap-2">
        <button
          type="button"
          onClick={() => setPaymentMethod('manual_upi')}
          className={`flex items-center justify-center gap-2 rounded-lg border px-3 py-2 text-xs font-semibold transition-colors ${
            paymentMethod === 'manual_upi'
              ? 'border-primary bg-primary/10 text-primary'
              : 'border-border bg-background text-muted-foreground hover:text-foreground'
          }`}
        >
          <QrCode className="w-4 h-4" />
          UPI ({amountInrFormatted})
        </button>
        <button
          type="button"
          onClick={() => setPaymentMethod('manual_neft')}
          className={`flex items-center justify-center gap-2 rounded-lg border px-3 py-2 text-xs font-semibold transition-colors ${
            paymentMethod === 'manual_neft'
              ? 'border-primary bg-primary/10 text-primary'
              : 'border-border bg-background text-muted-foreground hover:text-foreground'
          }`}
        >
          <Landmark className="w-4 h-4" />
          NEFT / IMPS
        </button>
      </div>

      {/* Payment Details */}
      {paymentMethod === 'manual_upi' ? (
        <div className="rounded-lg border border-border bg-background p-3 space-y-2.5">
          <div className="flex items-center justify-between gap-2">
            <div>
              <p className="text-[11px] uppercase tracking-wider text-muted-foreground">UPI ID</p>
              <p className="text-sm font-mono font-semibold text-foreground">{BILLING_UPI_ID}</p>
            </div>
            <div className="flex items-center gap-1.5">
              <Button
                type="button"
                variant="outline"
                size="sm"
                onClick={() => void handleCopy('upi', BILLING_UPI_ID)}
              >
                {copiedField === 'upi' ? (
                  <Check className="w-3.5 h-3.5 text-emerald-500" />
                ) : (
                  <Copy className="w-3.5 h-3.5" />
                )}
              </Button>
              <a
                href={upiUri}
                className="inline-flex items-center gap-1 rounded-lg bg-emerald-600 px-3 py-1.5 text-xs font-semibold text-white hover:bg-emerald-700 transition-colors"
              >
                Pay {amountInrFormatted}
                <ExternalLink className="w-3 h-3" />
              </a>
            </div>
          </div>
          <p className="text-[11px] text-muted-foreground">
            Tap <strong>Pay {amountInrFormatted}</strong> on mobile to open GPay / PhonePe / Paytm,
            or send to <code>{BILLING_UPI_ID}</code> and paste your 12-digit UTR below.
          </p>
        </div>
      ) : (
        <div className="rounded-lg border border-border bg-background p-3 space-y-2 text-xs">
          <div className="flex items-center justify-between">
            <span className="text-muted-foreground">Beneficiary</span>
            <span className="font-semibold text-foreground">{BILLING_PAYEE_NAME}</span>
          </div>
          <div className="flex items-center justify-between">
            <span className="text-muted-foreground">Account Number</span>
            <span className="font-mono font-semibold text-foreground">{BILLING_NEFT_ACCOUNT}</span>
          </div>
          <div className="flex items-center justify-between">
            <span className="text-muted-foreground">IFSC Code</span>
            <span className="font-mono font-semibold text-foreground">{BILLING_NEFT_IFSC}</span>
          </div>
          <div className="flex items-center justify-between">
            <span className="text-muted-foreground">Amount</span>
            <span className="font-semibold text-emerald-500">{amountInrFormatted}</span>
          </div>
        </div>
      )}

      {/* UTR Submission */}
      <div className="space-y-2">
        <label className="block text-xs font-medium text-foreground">
          UPI UTR / NEFT Reference Number <span className="text-destructive">*</span>
        </label>
        <input
          type="text"
          value={utrReference}
          onChange={(e) => setUtrReference(e.target.value)}
          placeholder="e.g. 435612987654"
          className="w-full rounded-lg border border-border bg-background px-3 py-2 text-sm font-mono text-foreground focus:outline-none focus:ring-2 focus:ring-primary/40"
        />
        <input
          type="text"
          value={notes}
          onChange={(e) => setNotes(e.target.value)}
          placeholder="Optional note (e.g. GSTIN or billing contact)"
          className="w-full rounded-lg border border-border bg-background px-3 py-2 text-xs text-foreground focus:outline-none focus:ring-2 focus:ring-primary/40"
        />
        {validationError && <p className="text-xs text-destructive">{validationError}</p>}
      </div>

      <Button
        type="button"
        onClick={() => void handleConfirm()}
        disabled={isSubmitting}
        className="w-full flex items-center justify-center gap-2"
      >
        <Send className="w-4 h-4" />
        {isSubmitting
          ? 'Submitting Payment Reference...'
          : `Submit UTR & Request ${PLAN_ENTITLEMENTS[requestedPlan].shortLabel} Activation`}
      </Button>
    </div>
  );
}
