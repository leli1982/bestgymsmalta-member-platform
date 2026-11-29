type Split = { cashCents: number; cardCents: number; otherCents: number };
export type BarReconciliation = {
  barCashCents?: number | null;
  barCardCents?: number | null;
  barDiscrepancyReason?: string | null;
};
export function validBarPayment(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0 && value <= 100_000_000;
}
export function combinedPayments(memberships: Split, renewals: Split, bar: BarReconciliation, expected: number, vouchers: number) {
  if (!validBarPayment(bar.barCashCents) || !validBarPayment(bar.barCardCents)) return null;
  const cash = memberships.cashCents + renewals.cashCents + bar.barCashCents;
  const card = memberships.cardCents + renewals.cardCents + bar.barCardCents;
  const other = memberships.otherCents + renewals.otherCents;
  return { cash, card, other, terminalCard: card - vouchers, declaredBar: bar.barCashCents + bar.barCardCents,
    difference: bar.barCashCents + bar.barCardCents - expected, total: cash + card + other };
}
