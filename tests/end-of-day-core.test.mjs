import test from "node:test";
import assert from "node:assert/strict";
import { calculateEndOfDayTotals, summarizeEndOfDayVoucherUsage } from "../lib/endOfDayCore.ts";

test("student voucher reimbursement is card income for new memberships without double-counting gross", () => {
  const rows = [1, 2, 3].map(() => ({
    applicationKind: "new",
    paymentMethod: "card",
    finalAmountCents: 0,
    discountCodeSnapshot: "STUDENT VOUCHER",
    discountReimbursementCentsSnapshot: 30000,
  }));
  const totals = calculateEndOfDayTotals(rows, [], []);
  assert.equal(totals.memberships.cardCents, 90000);
  assert.equal(totals.voucherReimbursementCents, 90000);
  assert.deepEqual(totals.vouchers, [{
    voucherCode: "STUDENT VOUCHER",
    quantity: 3,
    reimbursementTotalCents: 90000,
  }]);
  assert.equal(totals.grossCents, 90000, "voucher reimbursement is already inside membership Card sales");
});

test("voucher reimbursement is included once in renewal card income", () => {
  const totals = calculateEndOfDayTotals([{
    applicationKind: "renewal",
    paymentMethod: "card",
    finalAmountCents: 5000,
    discountCodeSnapshot: "STUDENT VOUCHER",
    discountReimbursementCentsSnapshot: 30000,
  }], [], []);
  assert.equal(totals.renewals.cardCents, 35000);
  assert.equal(totals.voucherReimbursementCents, 30000);
  assert.equal(totals.vouchers.length, 1);
  assert.equal(totals.vouchers[0].quantity, 1);
  assert.equal(totals.grossCents, 35000);
});

test("cash/card/other, bar and expenses combine into final End of Day total", () => {
  const totals = calculateEndOfDayTotals([
    { applicationKind: "new", paymentMethod: "cash", finalAmountCents: 7900 },
    { applicationKind: "new", paymentMethod: "other", finalAmountCents: 1000 },
    { applicationKind: "renewal", paymentMethod: "card", finalAmountCents: 5000 },
  ], [
    { itemName: "Water", quantity: 2, unitPriceCents: 150, lineTotalCents: 300 },
  ], [
    { description: "Cleaning", amountCents: 900 },
  ]);
  assert.equal(totals.memberships.cashCents, 7900);
  assert.equal(totals.memberships.otherCents, 1000);
  assert.equal(totals.renewals.cardCents, 5000);
  assert.equal(totals.barSalesCents, 300);
  assert.equal(totals.grossCents, 14200);
  assert.equal(totals.dailyTotalCents, 13300);
});

test("SPRACHCAFE counts only the exact discounted price for new and renewal cash/card sales", () => {
  for (const [price, base] of [[36500,49500],[23800,30000],[14800,20000],[5900,7900],[2700,3500]]) {
    for (const applicationKind of ["new", "renewal"]) {
      for (const paymentMethod of ["cash", "card"]) {
        const rows = [{ applicationKind, paymentMethod, basePriceCents: base, discountAmountCents: base-price, finalAmountCents: price, discountCodeSnapshot: "SPRACHCAFE", discountReimbursementCentsSnapshot: 0 }];
        const totals = calculateEndOfDayTotals(rows, []);
        const target = applicationKind === "new" ? totals.memberships : totals.renewals;
        assert.equal(target[paymentMethod+"Cents"], price);
        assert.equal(totals.grossCents, price);
        assert.equal(totals.dailyTotalCents, price);
        assert.equal(totals.voucherReimbursementCents, 0);
        assert.deepEqual(totals.vouchers, []);
        assert.deepEqual(summarizeEndOfDayVoucherUsage(rows), [{voucherCode:"SPRACHCAFE",quantity:1,newCount:applicationKind==="new"?1:0,renewalCount:applicationKind==="renewal"?1:0,basePriceCents:base,discountAmountCents:base-price,paidCents:price,reimbursementCents:0}]);
      }
    }
  }
});

test("voucher usage includes zero-payment and duration vouchers and excludes undiscounted sales", () => {
  const rows = [
    { applicationKind: "new", paymentMethod: "cash", basePriceCents: 49500, discountAmountCents: 13000, finalAmountCents: 36500, discountCodeSnapshot: "SPRACHCAFE" },
    { applicationKind: "renewal", paymentMethod: "card", basePriceCents: 30000, discountAmountCents: 6200, finalAmountCents: 23800, discountCodeSnapshot: "SPRACHCAFE" },
    { applicationKind: "new", paymentMethod: "card", basePriceCents: 30000, discountAmountCents: 30000, finalAmountCents: 0, discountCodeSnapshot: "STUDENT VOUCHER", discountReimbursementCentsSnapshot: 30000 },
    { applicationKind: "renewal", paymentMethod: "cash", basePriceCents: 10000, discountAmountCents: 0, finalAmountCents: 10000, discountCodeSnapshot: "EXTRA MONTH" },
    { applicationKind: "new", paymentMethod: "cash", basePriceCents: 5000, discountAmountCents: 0, finalAmountCents: 5000 },
  ];
  const before = calculateEndOfDayTotals(rows, []);
  const usage = summarizeEndOfDayVoucherUsage(rows);
  assert.deepEqual(usage.find(row => row.voucherCode === "SPRACHCAFE"), {
    voucherCode: "SPRACHCAFE", quantity: 2, newCount: 1, renewalCount: 1,
    basePriceCents: 79500, discountAmountCents: 19200, paidCents: 60300, reimbursementCents: 0,
  });
  assert.equal(usage.length, 3);
  assert.equal(usage.find(row => row.voucherCode === "STUDENT VOUCHER").reimbursementCents, 30000);
  assert.equal(usage.find(row => row.voucherCode === "EXTRA MONTH").discountAmountCents, 0);
  assert.equal(before.grossCents, 105300);
  assert.equal(before.voucherReimbursementCents, 30000);
  assert.deepEqual(calculateEndOfDayTotals(rows, []), before);
});
