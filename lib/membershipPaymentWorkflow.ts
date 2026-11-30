// Pure presentation/state helpers for the staged payment flow.
 // Database RPCs must enforce the same invariants under row locks; this
 // helper never authorizes payment or activation by itself.
export const PAID_PENDING_SIGNATURE = "paid_pending_signature" as const;

export type MembershipPaymentState = {
  status: string;
  paymentReceivedAt: string | null;
  finalAmountCents: number | null;
  paymentMethod: string | null;
  // Only the server-recorded confirmation for this paid form counts.
  paidPrintConfirmedAt: string | null;
};

export type MembershipPaymentStage =
  | "unpaid"
  | "paid_needs_print"
  | "paid_needs_signature"
  | "activated"
  | "closed"
  | "inconsistent";

function timestamp(value: string | null): number {
  return value ? Date.parse(value) : NaN;
}

export function membershipPaymentStage(state: MembershipPaymentState): MembershipPaymentStage {
  if (state.status === "activated") return "activated";
  if (state.status === "cancelled" || state.status === "rejected" || state.status === "draft") return "closed";
  if (state.status === "submitted" || state.status === "awaiting_payment") {
    return state.paymentReceivedAt === null ? "unpaid" : "inconsistent";
  }
  if (state.status !== PAID_PENDING_SIGNATURE) return "inconsistent";

  const paidAt = timestamp(state.paymentReceivedAt);
  if (!Number.isFinite(paidAt) || state.finalAmountCents === null ||
      !Number.isSafeInteger(state.finalAmountCents) || state.finalAmountCents < 0 ||
      !["cash", "card", "other"].includes(state.paymentMethod || "")) {
    return "inconsistent";
  }
  const printedAt = timestamp(state.paidPrintConfirmedAt);
  return Number.isFinite(printedAt) && printedAt >= paidAt
    ? "paid_needs_signature" : "paid_needs_print";
}

export function membershipPaymentActions(state: MembershipPaymentState, prerequisites: {
  reviewAndCardReady: boolean;
  signaturesConfirmed: boolean;
  guardianSignoffReady: boolean;
}) {
  const stage = membershipPaymentStage(state);
  return {
    stage,
    canRecordPayment: stage === "unpaid" && prerequisites.reviewAndCardReady,
    canPrintPaidForm: stage === "paid_needs_print" || stage === "paid_needs_signature" || stage === "activated",
    canActivate: stage === "paid_needs_signature" && prerequisites.signaturesConfirmed && prerequisites.guardianSignoffReady,
    canEditUnpaidApplication: stage === "unpaid",
    canRejectUnpaidApplication: stage === "unpaid",
  };
}
