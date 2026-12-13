import { formatBarEuro } from "@/lib/barSalesCore";
import { combinedPayments, staffClosingPayments, simplifiedClosingTotals, type BarReconciliation } from "@/lib/endOfDayReconciliationCore";
type Split = { cashCents: number; cardCents: number; otherCents: number };
type Props = BarReconciliation & { memberships: Split; renewals: Split; barSalesCents: number; voucherReimbursementCents: number };
export default function EndOfDayReconciliation(props: Props) {
  const sums = combinedPayments(props.memberships, props.renewals, props, props.barSalesCents, props.voucherReimbursementCents);
  const closing = staffClosingPayments(props.memberships, props.renewals, props.countedCashCents, props.countedCardCents, props.barSalesCents, props.voucherReimbursementCents);
  if (!sums) return <p className="text-sm text-zinc-500">Bar payment split not recorded (historical report).</p>;
  const rows = [
    [closing ? "Calculated Bar cash" : "Bar cash", props.barCashCents!], [closing ? "Calculated Bar card" : "Bar card", props.barCardCents!],
    [closing ? "Calculated Bar total" : "Declared Bar total", sums.declaredBar], ["Expected Bar total", props.barSalesCents],
    ["Bar difference (declared − expected)", sums.difference],
    ["TOTAL CASH", sums.cash], ["TOTAL CARD (including expected voucher reimbursements)", sums.card],
    ["TOTAL OTHER", sums.other], ["Total income (including expected reimbursements)", sums.total],
  ] as const;
  return <section className="rounded-2xl bg-zinc-50 p-4">
    <h3 className="font-black">Payment reconciliation</h3>
    <div className="mt-2 space-y-1">
      {rows.map(([label, amount]) => <div key={label} className="flex justify-between gap-3 text-sm"><span>{label}</span><strong className={label.startsWith("Bar difference") ? (amount === 0 ? "text-emerald-700" : "text-red-700") : ""}>{formatBarEuro(amount)}</strong></div>)}
      {props.voucherReimbursementCents > 0 && <div className="flex justify-between gap-3 text-sm"><span>Card terminal total (excluding reimbursements)</span><strong>{formatBarEuro(sums.terminalCard)}</strong></div>}
    </div>
    {(closing ? closing.needsReview : sums.difference !== 0) && <p className="mt-2 break-words text-sm font-bold text-red-700">Reason: {props.barDiscrepancyReason}</p>}
    <p className="mt-2 text-xs text-zinc-500">Existing End of Day income and balance use expected Bar sales; counted takings are shown separately.</p>
  </section>;
}

export function StaffClosingSummary({ sums, expectedBarCents, print = false }: { sums: ReturnType<typeof staffClosingPayments>; expectedBarCents: number; print?: boolean }) {
  const format = (value: number | null) => value === null ? "Not recorded" : formatBarEuro(value);
  if (!sums) return print ? null : <section aria-label="Staff Closing Reconciliation" className="rounded-3xl border-2 border-zinc-300 bg-white p-5"><h2 className="text-xl font-black">Staff Closing Reconciliation</h2><p className="mt-2 text-sm text-zinc-500">Enter both combined cash and card closing amounts.</p></section>;
  const t = simplifiedClosingTotals(sums, expectedBarCents);
  const status = sums.difference > 0 ? "OVER" : sums.difference < 0 ? "SHORT" : sums.needsReview ? "PAYMENT SPLIT NEEDS REVIEW" : "SHIFT BALANCED";
  const table = <table aria-label={print ? "Staff Closing Reconciliation" : undefined} className={print ? "bgm-eod-print-money" : "mt-3 w-full text-sm tabular-nums"}>
    <thead>{print && <tr><th colSpan={3}>Staff Closing Reconciliation</th></tr>}<tr><th className="text-left">Description</th><th className="text-right">Counted</th><th className="text-right">Expected</th></tr></thead>
    <tbody>
      <tr className="border-t border-zinc-200"><th className="py-2 text-left">Total cash</th><td className="text-right">{format(t.cashCounted)}</td><td className="text-right">{format(t.cashExpected)}</td></tr>
      <tr className="border-t border-zinc-200"><th className="py-2 text-left">Total cards (excl. vouchers)</th><td className="text-right">{format(t.cardCounted)}</td><td className="text-right">{format(t.cardExpected)}</td></tr>
      <tr className="border-t border-zinc-200"><th colSpan={2} className="py-2 text-left">Grand total counted (incl. vouchers)</th><td className="text-right font-black">{format(t.grandCounted)}</td></tr>
      <tr className="border-t border-zinc-200"><th colSpan={2} className="py-2 text-left">Grand total expected (incl. vouchers)</th><td className="text-right font-black">{format(t.grandExpected)}</td></tr>
      <tr className={print ? "" : "border-t-2 border-zinc-300 " + (sums.needsReview ? "text-red-700" : "text-emerald-700")}><th colSpan={2} className="py-2 text-left">Difference</th><td className="text-right font-black">{t.difference > 0 ? "+" : ""}{format(t.difference)} · {status}</td></tr>
    </tbody>
  </table>;
  return print ? table : <section aria-label="Staff Closing Reconciliation" className="rounded-3xl border-2 border-zinc-300 bg-white p-5 shadow-sm"><h2 className="text-xl font-black text-zinc-950">Staff Closing Reconciliation</h2>{table}</section>;
}
