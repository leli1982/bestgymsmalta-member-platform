export type EndOfDayPaymentRow = {
  applicationKind: string | null;
  paymentMethod: string | null;
  finalAmountCents: number | null;
  discountCodeSnapshot?: string | null;
  discountReimbursementCentsSnapshot?: number | null;
};

export type EndOfDayBarItem = {
  itemName: string;
  quantity: number;
  unitPriceCents: number;
  lineTotalCents: number;
  sortOrder?: number;
};

export type EndOfDayExpense = {
  description: string;
  amountCents: number;
};

export type EndOfDayVoucherBreakdown = {
  voucherCode: string;
  quantity: number;
  reimbursementTotalCents: number;
};

export type EndOfDayTotals = {
  memberships: { cashCents: number; cardCents: number; otherCents: number };
  renewals: { cashCents: number; cardCents: number; otherCents: number };
  vouchers: EndOfDayVoucherBreakdown[];
  voucherReimbursementCents: number;
  barSalesCents: number;
  expensesTotalCents: number;
  grossCents: number;
  dailyTotalCents: number;
};

function cents(value: number | null | undefined) {
  return Number.isSafeInteger(value) && Number(value) > 0 ? Number(value) : 0;
}

export function calculateEndOfDayTotals(
  paymentRows: EndOfDayPaymentRow[],
  barItems: EndOfDayBarItem[],
  expenses: EndOfDayExpense[] = [],
): EndOfDayTotals {
  const memberships = { cashCents: 0, cardCents: 0, otherCents: 0 };
  const renewals = { cashCents: 0, cardCents: 0, otherCents: 0 };
  const vouchers = new Map<string, EndOfDayVoucherBreakdown>();
  let voucherReimbursementCents = 0;

  for (const row of paymentRows) {
    const kind = String(row.applicationKind || "").toLowerCase();
    const method = String(row.paymentMethod || "other").toLowerCase();
    const finalAmount = cents(row.finalAmountCents);
    const target = kind === "renewal" ? renewals : memberships;

    if (method === "cash") target.cashCents += finalAmount;
    else if (method === "card") target.cardCents += finalAmount;
    else target.otherCents += finalAmount;

    if (kind === "new" || kind === "renewal") {
      const reimbursement = cents(row.discountReimbursementCentsSnapshot);
      if (reimbursement > 0) {
        target.cardCents += reimbursement;
        voucherReimbursementCents += reimbursement;
        const voucherCode = String(row.discountCodeSnapshot || "VOUCHER").trim() || "VOUCHER";
        const current = vouchers.get(voucherCode) || {
          voucherCode,
          quantity: 0,
          reimbursementTotalCents: 0,
        };
        current.quantity += 1;
        current.reimbursementTotalCents += reimbursement;
        vouchers.set(voucherCode, current);
      }
    }
  }

  const barSalesCents = barItems.reduce((sum, item) => sum + cents(item.lineTotalCents), 0);
  const expensesTotalCents = expenses.reduce((sum, expense) => sum + cents(expense.amountCents), 0);
  const grossCents =
    memberships.cashCents + memberships.cardCents + memberships.otherCents +
    renewals.cashCents + renewals.cardCents + renewals.otherCents +
    barSalesCents;

  return {
    memberships,
    renewals,
    vouchers: Array.from(vouchers.values()).sort((a, b) => a.voucherCode.localeCompare(b.voucherCode)),
    voucherReimbursementCents,
    barSalesCents,
    expensesTotalCents,
    grossCents,
    dailyTotalCents: grossCents - expensesTotalCents,
  };
}

export type EndOfDayVoucherUsageRow = EndOfDayPaymentRow & {
  basePriceCents: number | null;
  discountAmountCents: number | null;
};

export type EndOfDayVoucherUsage = {
  voucherCode: string;
  quantity: number;
  newCount: number;
  renewalCount: number;
  basePriceCents: number | null;
  discountAmountCents: number | null;
  paidCents: number | null;
  reimbursementCents: number;
};

// Reporting only: never feed this breakdown back into closing totals.
export function summarizeEndOfDayVoucherUsage(rows: EndOfDayVoucherUsageRow[]): EndOfDayVoucherUsage[] {
  const groups = new Map<string, EndOfDayVoucherUsage>();
  function addKnown(total: number | null, value: number | null) {
    return total !== null && value !== null && Number.isSafeInteger(value) && value >= 0
      ? total + value : null;
  }
  for (const row of rows) {
    const kind = row.applicationKind;
    const voucherCode = String(row.discountCodeSnapshot || "").trim();
    if (!voucherCode || (kind !== "new" && kind !== "renewal")) continue;
    const current = groups.get(voucherCode) || {
      voucherCode, quantity: 0, newCount: 0, renewalCount: 0,
      basePriceCents: 0, discountAmountCents: 0, paidCents: 0, reimbursementCents: 0,
    };
    current.quantity++;
    if (kind === "new") current.newCount++;
    else current.renewalCount++;
    current.basePriceCents = addKnown(current.basePriceCents, row.basePriceCents);
    current.discountAmountCents = addKnown(current.discountAmountCents, row.discountAmountCents);
    current.paidCents = addKnown(current.paidCents, row.finalAmountCents);
    current.reimbursementCents += cents(row.discountReimbursementCentsSnapshot);
    groups.set(voucherCode, current);
  }
  return Array.from(groups.values()).sort((a, b) => a.voucherCode.localeCompare(b.voucherCode));
}
