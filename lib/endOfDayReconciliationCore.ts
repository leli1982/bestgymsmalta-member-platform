type Split = { cashCents: number; cardCents: number; otherCents: number };
export type BarReconciliation = {
  barCashCents?: number | null;
  barCardCents?: number | null;
  barDiscrepancyReason?: string | null;
  countedCashCents?: number | null;
  countedCardCents?: number | null;
};
export function validBarPayment(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0 && value <= 100_000_000;
}
export function combinedPayments(memberships: Split, renewals: Split, bar: BarReconciliation, expected: number, vouchers: number) {
  if (bar.countedCashCents != null || bar.countedCardCents != null) {
    return staffClosingPayments(memberships, renewals, bar.countedCashCents, bar.countedCardCents, expected, vouchers);
  }
  if (!validBarPayment(bar.barCashCents) || !validBarPayment(bar.barCardCents)) return null;
  const cash = memberships.cashCents + renewals.cashCents + bar.barCashCents;
  const card = memberships.cardCents + renewals.cardCents + bar.barCardCents;
  const other = memberships.otherCents + renewals.otherCents;
  return { cash, card, other, terminalCard: card - vouchers, declaredBar: bar.barCashCents + bar.barCardCents,
    difference: bar.barCashCents + bar.barCardCents - expected, total: cash + card + other };
}

/** New closures use the one combined till and card terminal. Historic
 * Bar-only declarations are deliberately not reinterpreted. */
export function staffClosingPayments(memberships: Split, renewals: Split, countedCash: unknown, countedCard: unknown, expected: number, vouchers: number) {
  if (!validBarPayment(countedCash) || !validBarPayment(countedCard)) return null;
  const membershipCash = memberships.cashCents + renewals.cashCents;
  const membershipCardGross = memberships.cardCents + renewals.cardCents;
  const membershipCard = membershipCardGross - vouchers;
  if (!Number.isSafeInteger(membershipCash) || membershipCash < 0 ||
      !Number.isSafeInteger(membershipCard) || membershipCard < 0 ||
      !Number.isSafeInteger(vouchers) || vouchers < 0 ||
      !Number.isSafeInteger(expected) || expected < 0) return null;
  const barCash = countedCash - membershipCash;
  const barCard = countedCard - membershipCard;
  const declaredBar = barCash + barCard;
  const difference = declaredBar - expected;
  const other = memberships.otherCents + renewals.otherCents;
  return { cash: countedCash, card: countedCard + vouchers, other,
    terminalCard: countedCard, declaredBar, difference, total: countedCash + countedCard + vouchers + other,
    membershipCash, membershipCard, membershipCardGross, barCash, barCard,
    needsReview: difference !== 0 || barCash < 0 || barCard < 0 };
}

/** Gross closing comparison; the bar payment-method split is not independently recorded. */
export function simplifiedClosingTotals(sums: NonNullable<ReturnType<typeof staffClosingPayments>>, expectedBarCents: number, expensesCents = 0) {
  const grandExpected = sums.membershipCash + sums.membershipCardGross + sums.other + expectedBarCents;
  return {
    cashCounted: sums.cash,
    cashExpected: expectedBarCents === 0 ? sums.membershipCash : null,
    cardCounted: sums.terminalCard,
    cardExpected: expectedBarCents === 0 ? sums.membershipCard : null,
    grandCounted: sums.total,
    grandExpected,
    expenses: expensesCents,
    netCounted: sums.total - expensesCents,
    netExpected: grandExpected - expensesCents,
    difference: sums.difference,
  };
}
