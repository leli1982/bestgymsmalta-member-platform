import { formatBarEuro } from "@/lib/barSalesCore";
import { combinedPayments, staffClosingPayments, type BarReconciliation } from "@/lib/endOfDayReconciliationCore";
type Split = { cashCents: number; cardCents: number; otherCents: number };
type Props = BarReconciliation & { memberships: Split; renewals: Split; barSalesCents: number; voucherReimbursementCents: number; adminVarianceColors?: boolean };
export default function EndOfDayReconciliation(props: Props) {
  const sums = combinedPayments(props.memberships, props.renewals, props, props.barSalesCents, props.voucherReimbursementCents);
  const closing = staffClosingPayments(props.memberships, props.renewals, props.countedCashCents, props.countedCardCents, props.barSalesCents, props.voucherReimbursementCents);
  if (!sums) return <p className="text-sm text-zinc-500">Bar payment split not recorded (historical report).</p>;
  const varianceColor = props.adminVarianceColors ? (sums.difference < 0 ? "text-red-700" : "text-emerald-700") : (sums.difference === 0 ? "text-emerald-700" : "text-red-700");
  const reasonColor = props.adminVarianceColors && sums.difference >= 0 ? "text-amber-700" : "text-red-700";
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
      {rows.map(([label, amount]) => <div key={label} className="flex justify-between gap-3 text-sm"><span>{label}</span><strong className={label.startsWith("Bar difference") ? varianceColor : ""}>{formatBarEuro(amount)}</strong></div>)}
      {props.voucherReimbursementCents > 0 && <div className="flex justify-between gap-3 text-sm"><span>Card terminal total (excluding reimbursements)</span><strong>{formatBarEuro(sums.terminalCard)}</strong></div>}
    </div>
    {(closing ? closing.needsReview : sums.difference !== 0) && <p className={"mt-2 break-words text-sm font-bold " + reasonColor}>Reason: {props.barDiscrepancyReason}</p>}
    <p className="mt-2 text-xs text-zinc-500">Existing End of Day income and balance use expected Bar sales; counted takings are shown separately.</p>
  </section>;
}
