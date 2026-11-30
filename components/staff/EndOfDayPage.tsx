"use client";

import { useEffect, useMemo, useState } from "react";
import { ArrowLeft, Minus, Plus } from "lucide-react";
import { formatBarEuro, parseEuroCents } from "@/lib/barSalesCore";
import EndOfDayReconciliation from "./EndOfDayReconciliation";
import { combinedPayments, type BarReconciliation } from "@/lib/endOfDayReconciliationCore";

type MoneySplit = { cashCents: number; cardCents: number; otherCents: number };
type Voucher = { voucherCode: string; quantity: number; reimbursementTotalCents: number };
type BarItem = { itemName: string; quantity: number; unitPriceCents: number; lineTotalCents: number };
type Expense = { id?: string; description: string; amountCents: number };
type Report = BarReconciliation & {
  id: string;
  gymName: string;
  businessDate: string;
  staffName: string;
  memberships: MoneySplit;
  renewals: MoneySplit;
  vouchers: Voucher[];
  barItems: BarItem[];
  voucherReimbursementCents: number;
  studentVoucherReviewCount?: number;
  barSalesCents: number;
  grossCents: number;
  expensesTotalCents: number;
  dailyTotalCents: number;
  expenses: Expense[];
  submittedAt: string;
};
type Preview = {
  gymId: string;
  gymName: string;
  businessDate: string;
  submitted: boolean;
  shiftStartedAt: string | null;
  report?: Report | null;
  memberships?: MoneySplit;
  renewals?: MoneySplit;
  vouchers?: Voucher[];
  barItems?: BarItem[];
  voucherReimbursementCents?: number;
  barSalesCents?: number;
  grossCents?: number;
};
type ExpenseDraft = { id: number; description: string; value: string };

function displayDate(value: string) {
  const [y, m, d] = value.split("-");
  return y && m && d ? `${d}/${m}/${y}` : value;
}

function Split({ title, values }: { title: string; values: MoneySplit }) {
  return (
    <section className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
      <h2 className="text-xl font-black">{title}</h2>
      <div className="mt-4 grid grid-cols-3 gap-3">
        {([['Cash', values.cashCents], ['Card', values.cardCents], ['Other', values.otherCents]] as const).map(([label, cents]) => (
          <div key={label} className="rounded-2xl bg-zinc-50 p-4"><p className="text-xs font-black uppercase tracking-wide text-zinc-500">{label}</p><p className="mt-1 text-xl font-black tabular-nums">{formatBarEuro(cents)}</p></div>
        ))}
      </div>
    </section>
  );
}


function PrintableEndOfDay({ report }: { report: Report }) {
  const splits = [
    { title: "New memberships", value: report.memberships },
    { title: "Renewals", value: report.renewals },
  ];
  const sums = combinedPayments(report.memberships, report.renewals, report, report.barSalesCents, report.voucherReimbursementCents);
  return (
    <article className="bgm-eod-print-only" aria-label="A4 End of Day report">
      <div className="bgm-eod-print-header">
        <div><strong>BESTGYMSMALTA</strong><h1>END OF DAY REPORT</h1></div>
        <div className="bgm-eod-print-meta"><strong>{report.gymName}</strong><div>{displayDate(report.businessDate)}</div><div>Staff: {report.staffName}</div></div>
      </div>
      <table className="bgm-eod-print-money">
        <thead><tr><th>Revenue source</th><th>Cash</th><th>Card</th><th>Other</th><th>Total</th></tr></thead>
        <tbody>
          {splits.map(({ title, value }) => <tr key={title}>
            <th>{title}</th><td>{formatBarEuro(value.cashCents)}</td><td>{formatBarEuro(value.cardCents)}</td><td>{formatBarEuro(value.otherCents)}</td>
            <td><strong>{formatBarEuro(value.cashCents + value.cardCents + value.otherCents)}</strong></td>
          </tr>)}
          {sums ? <>
            <tr><th>Bar (declared)</th><td>{formatBarEuro(report.barCashCents!)}</td><td>{formatBarEuro(report.barCardCents!)}</td><td>—</td><td><strong>{formatBarEuro(sums.declaredBar)}</strong></td></tr>
            <tr><th>Combined payments</th><td><strong>{formatBarEuro(sums.cash)}</strong></td><td><strong>{formatBarEuro(sums.card)}</strong></td><td>{formatBarEuro(sums.other)}</td><td>{formatBarEuro(sums.total)}</td></tr>
            {report.voucherReimbursementCents > 0 && <tr><th colSpan={4}>Card terminal total (excluding voucher reimbursements)</th><td>{formatBarEuro(sums.terminalCard)}</td></tr>}
            <tr><th>Bar expected / difference</th><td colSpan={2}>{formatBarEuro(report.barSalesCents)}</td><td colSpan={2}>{formatBarEuro(sums.difference)}</td></tr>
            {sums.difference !== 0 && <tr><th>Discrepancy reason</th><td colSpan={4} style={{overflowWrap:"anywhere"}}>{report.barDiscrepancyReason}</td></tr>}
          </> : <tr><th>Bar sales (split not recorded)</th><td colSpan={3}></td><td><strong>{formatBarEuro(report.barSalesCents)}</strong></td></tr>}
        </tbody>
      </table>
      <div className="bgm-eod-print-columns">
        <section><h2>Bar items</h2>
          {report.barItems.length ? <><table><tbody>{report.barItems.slice(0, 12).map((item, i) => <tr key={i}><td>{item.itemName.slice(0, 72)} × {item.quantity}</td><td>{formatBarEuro(item.lineTotalCents)}</td></tr>)}</tbody></table>{report.barItems.length > 12 && <p>+{report.barItems.length - 12} additional bar items: see digital report.</p>}</> : <p>None</p>}
        </section>
        <div>
          <section><h2>Expected voucher reimbursements (included above)</h2>
            {report.vouchers.length ? <><table><tbody>{report.vouchers.slice(0, 8).map((item, i) => <tr key={i}><td>{item.voucherCode.slice(0, 72)} × {item.quantity}</td><td>{formatBarEuro(item.reimbursementTotalCents)}</td></tr>)}</tbody></table>{report.vouchers.length > 8 && <p>+{report.vouchers.length - 8} additional vouchers: see digital report.</p>}</> : <p>None</p>}
            {!!report.studentVoucherReviewCount && <p>Eligibility review required: {report.studentVoucherReviewCount} historical Student Voucher use(s) outside current six-month student rules. Reimbursement not confirmed.</p>}
          </section>
          <section><h2>Expenses</h2>
            {report.expenses.length ? <><table><tbody>{report.expenses.slice(0, 12).map((item, i) => <tr key={item.id || i}><td>{item.description.slice(0, 72)}</td><td>{formatBarEuro(item.amountCents)}</td></tr>)}</tbody></table>{report.expenses.length > 12 && <p>+{report.expenses.length - 12} additional expenses: see digital report.</p>}</> : <p>None</p>}
          </section>
        </div>
      </div>
      <table className="bgm-eod-print-totals"><tbody>
        <tr><th>Gross income</th><td>{formatBarEuro(report.grossCents)}</td></tr>
        <tr><th>Expenses</th><td>- {formatBarEuro(report.expensesTotalCents)}</td></tr>
        <tr className="bgm-eod-print-grand"><th>END OF DAY TOTAL</th><td>{formatBarEuro(report.dailyTotalCents)}</td></tr>
      </tbody></table>
      <p className="bgm-eod-print-footer">Report reference: {report.id} · Submitted {new Date(report.submittedAt).toLocaleString("en-GB", { timeZone: "Europe/Malta" })}</p>
    </article>
  );
}

function CardClosingSummary({ sums, voucherCents }: { sums: ReturnType<typeof combinedPayments>; voucherCents: number }) {
  return (
    <section aria-label="Card closing reconciliation" className="rounded-3xl border-2 border-zinc-300 bg-white p-5 shadow-sm">
      <h2 className="text-xl font-black text-zinc-950">Card closing reconciliation</h2>
      {sums ? <>
        <div className="mt-3 flex justify-between gap-3 text-sm"><span>Total card sales (memberships and Bar)</span><strong>{formatBarEuro(sums.card)}</strong></div>
        <div className="mt-2 flex justify-between gap-3 text-sm"><span>Less: expected voucher reimbursements</span><strong>− {formatBarEuro(voucherCents)}</strong></div>
        <div className="mt-3 flex justify-between gap-3 border-t border-zinc-200 pt-3 font-black text-zinc-950"><span>Expected card terminal total</span><span className="text-2xl tabular-nums">{formatBarEuro(sums.terminalCard)}</span></div>
        <p className="mt-2 text-xs text-zinc-500">Compare with the card terminal closing report. Voucher reimbursements remain included in official shift income.</p>
      </> : <p className="mt-2 text-sm text-zinc-500">Card closing total is available when the Bar payment split has been recorded.</p>}
    </section>
  );
}

function SubmittedReport({ report }: { report: Report }) {
  const sums = combinedPayments(report.memberships, report.renewals, report, report.barSalesCents, report.voucherReimbursementCents);
  return (
    <div>
      <PrintableEndOfDay report={report} />
      <div className="bgm-eod-screen-report space-y-5">
      <button type="button" onClick={() => window.print()} className="w-full rounded-xl bg-[#ffb400] px-4 py-3 text-sm font-black text-zinc-950">PRINT / REPRINT A4 END OF DAY</button>
      <div className="rounded-3xl border border-emerald-200 bg-emerald-50 p-5 text-emerald-900">
        <p className="text-xs font-black uppercase tracking-widest">End of Day submitted</p>
        <p className="mt-2 text-2xl font-black">{report.gymName} · {displayDate(report.businessDate)}</p>
        <p className="mt-1 text-sm font-bold">Staff: {report.staffName}</p>
      </div>
      <Split title="New Memberships" values={report.memberships} />
      <Split title="Renewals" values={report.renewals} />
      <section className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
        <h2 className="text-xl font-black">Bar</h2>
        <div className="mt-3 space-y-2">{report.barItems.length ? report.barItems.map((item, index) => <div key={`${item.itemName}-${index}`} className="flex justify-between gap-3 text-sm"><span>{item.itemName} × {item.quantity}</span><strong>{formatBarEuro(item.lineTotalCents)}</strong></div>) : <p className="text-sm text-zinc-500">No Bar sales.</p>}</div>
        <p className="mt-4 border-t border-zinc-200 pt-3 text-right text-xl font-black">{formatBarEuro(report.barSalesCents)}</p>
      </section>
      <EndOfDayReconciliation {...report} />
      {!!report.studentVoucherReviewCount && <p className="text-sm font-bold text-amber-700">{report.studentVoucherReviewCount} Student Voucher use(s) require eligibility review; expected reimbursement is not confirmed received.</p>}
      <section className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm"><h2 className="text-xl font-black">Expenses</h2><div className="mt-3 space-y-2">{report.expenses.length ? report.expenses.map((expense, index) => <div key={expense.id || index} className="flex justify-between gap-3 text-sm"><span>{expense.description}</span><strong>{formatBarEuro(expense.amountCents)}</strong></div>) : <p className="text-sm text-zinc-500">No expenses.</p>}</div></section>
      <section className="rounded-3xl bg-zinc-950 p-5 text-white"><div className="flex justify-between"><span>Gross</span><strong>{formatBarEuro(report.grossCents)}</strong></div><div className="mt-2 flex justify-between"><span>Expenses</span><strong>- {formatBarEuro(report.expensesTotalCents)}</strong></div><div className="mt-4 flex justify-between border-t border-zinc-700 pt-4 text-2xl font-black"><span>End of Day Total</span><span className="text-orange-400">{formatBarEuro(report.dailyTotalCents)}</span></div></section>
      <CardClosingSummary sums={sums} voucherCents={report.voucherReimbursementCents} />
      </div>
    </div>
  );
}

export default function EndOfDayPage() {
  const [data, setData] = useState<Preview | null>(null);
  const [staffName, setStaffName] = useState("");
  const [barCash, setBarCash] = useState("");
  const [barCard, setBarCard] = useState("");
  const [barReason, setBarReason] = useState("");
  const [expenses, setExpenses] = useState<ExpenseDraft[]>([]);
  const [loading, setLoading] = useState(true);
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState("");
  const [nextId, setNextId] = useState(1);

  useEffect(() => {
    let active = true;
    (async () => {
      try {
        const response = await fetch("/api/system/end-of-day", { cache: "no-store" });
        const payload = await response.json();
        if (!response.ok) throw new Error(payload.error || "Could not load End of Day.");
        if (active) setData(payload as Preview);
      } catch (loadError) {
        if (active) setError(loadError instanceof Error ? loadError.message : "Could not load End of Day.");
      } finally {
        if (active) setLoading(false);
      }
    })();
    return () => { active = false; };
  }, []);

  const expenseState = useMemo(() => {
    let total = 0;
    let invalid = false;
    const prepared: Array<{ description: string; amountCents: number }> = [];
    for (const row of expenses) {
      const description = row.description.trim();
      const hasValue = Boolean(row.value.trim());
      if (!description && !hasValue) continue;
      const amountCents = parseEuroCents(row.value);
      if (!description || amountCents === null || amountCents <= 0) {
        invalid = true;
        continue;
      }
      total += amountCents;
      prepared.push({ description, amountCents });
    }
    return { total, invalid, prepared };
  }, [expenses]);

  if (loading) return <main className="min-h-screen bg-zinc-50 p-8">Loading End of Day…</main>;
  if (!data) return <main className="min-h-screen bg-zinc-50 p-8"><p role="alert">{error || "Could not load End of Day."}</p><a href="/staff" className="text-orange-700 underline">Staff Home</a></main>;
  if (data.submitted && data.report) {
    return <main className="min-h-screen bg-[#f6f6f6] px-4 py-6 text-zinc-950 sm:px-8"><div className="mx-auto max-w-4xl"><a href="/staff" className="mb-4 inline-flex items-center gap-1 text-sm font-black text-orange-700"><ArrowLeft className="h-4 w-4" /> Staff Home</a><SubmittedReport report={data.report} /></div></main>;
  }

  const memberships = data.memberships || { cashCents: 0, cardCents: 0, otherCents: 0 };
  const renewals = data.renewals || { cashCents: 0, cardCents: 0, otherCents: 0 };
  const grossCents = Number(data.grossCents || 0);
  const finalCents = grossCents - expenseState.total;
  const barCashCents = parseEuroCents(barCash);
  const barCardCents = parseEuroCents(barCard);
  const expectedBarCents = Number(data.barSalesCents || 0);
  const sums = combinedPayments(memberships, renewals, {barCashCents,barCardCents}, expectedBarCents, Number(data.voucherReimbursementCents || 0));

  async function submit() {
    if (!staffName.trim()) { setError("Enter the Staff Name before submitting End of Day."); return; }
    if (expenseState.invalid) { setError("Complete each expense description and positive amount before submitting."); return; }
    if (!sums) { setError("Enter both Bar cash and card amounts (zero is allowed)."); return; }
    if (sums.difference !== 0 && !barReason.trim()) { setError("Enter a reason for the Bar discrepancy."); return; }
    setSubmitting(true);
    setError("");
    try {
      const response = await fetch("/api/system/end-of-day", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ staffName: staffName.trim(), expenses: expenseState.prepared, barCashCents, barCardCents, barDiscrepancyReason: sums.difference !== 0 ? barReason.trim() : "", expectedBarCents, expectedShiftStart: data?.shiftStartedAt ?? null }),
      });
      const payload = await response.json();
      if (!response.ok || !payload.report?.id) throw new Error(payload.error || "Could not confirm the End of Day submission.");
      setData((current) => current ? { ...current, submitted: true, report: payload.report } : current);
      window.dispatchEvent(new Event("bgm:end-of-day-submitted"));
    } catch (submitError) {
      setError(submitError instanceof Error ? submitError.message : "Could not submit End of Day.");
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <main className="min-h-screen bg-[#f6f6f6] px-4 py-6 text-zinc-950 sm:px-8">
      <div className="mx-auto max-w-4xl space-y-5">
        <header className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
          <a href="/staff" className="inline-flex items-center gap-1 text-sm font-black text-orange-700"><ArrowLeft className="h-4 w-4" /> Staff Home</a>
          <p className="mt-3 text-xs font-black uppercase tracking-widest text-[#ffb400]">BestGymsMalta · Staff</p>
          <h1 className="text-3xl font-black">End of Day</h1>
          <p className="mt-2 text-sm font-bold text-zinc-600">{data.gymName} · {displayDate(data.businessDate)}</p>
          <p className="mt-1 text-sm text-zinc-500">Figures below are calculated automatically from the open financial period since the previous End of Day. Midnight does not reset them.</p>
        </header>
        {error && <div role="alert" className="rounded-2xl border border-red-200 bg-red-50 p-4 text-sm font-bold text-red-700">{error}</div>}

        <Split title="New Memberships" values={memberships} />
        <Split title="Renewals" values={renewals} />

        {(data.vouchers || []).length > 0 && (
          <section className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
            <h2 className="text-xl font-black">Voucher reimbursements</h2>
            <p className="mt-1 text-xs font-semibold text-zinc-500">Expected reimbursements are included in New Membership or Renewal Card figures; these are not confirmed card-terminal payments.</p>
            <div className="mt-4 space-y-2">{(data.vouchers || []).map((voucher) => <div key={voucher.voucherCode} className="flex justify-between gap-3 rounded-xl bg-zinc-50 p-3 text-sm"><span className="font-bold">{voucher.voucherCode} × {voucher.quantity}</span><strong>{formatBarEuro(voucher.reimbursementTotalCents)}</strong></div>)}</div>
          </section>
        )}

        <section className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
          <div className="flex items-end justify-between gap-3"><div><h2 className="text-xl font-black">Bar</h2><p className="mt-1 text-sm text-zinc-500">Open Bar sales since the previous End of Day.</p></div><strong className="text-2xl font-black">{formatBarEuro(Number(data.barSalesCents || 0))}</strong></div>
          <div className="mt-4 space-y-2">{(data.barItems || []).length ? (data.barItems || []).map((item, index) => <div key={`${item.itemName}-${index}`} className="flex justify-between gap-3 text-sm"><span>{item.itemName} × {item.quantity}</span><strong>{formatBarEuro(item.lineTotalCents)}</strong></div>) : <p className="text-sm text-zinc-500">No Bar sales in this open period.</p>}</div>
          <div className="mt-4 grid grid-cols-2 gap-3 border-t border-zinc-200 pt-4">
            <label className="text-sm font-black">Cash (€)<input aria-label="Bar cash" inputMode="decimal" value={barCash} onChange={e=>setBarCash(e.target.value)} placeholder="0.00" className="mt-1 w-full rounded-xl border border-zinc-300 bg-zinc-700 px-3 py-3 text-white caret-white placeholder:text-zinc-300" /></label>
            <label className="text-sm font-black">Card (€)<input aria-label="Bar card" inputMode="decimal" value={barCard} onChange={e=>setBarCard(e.target.value)} placeholder="0.00" className="mt-1 w-full rounded-xl border border-zinc-300 bg-zinc-700 px-3 py-3 text-white caret-white placeholder:text-zinc-300" /></label>
          </div>
          {sums && <div className="mt-3 space-y-2">
            <p className={sums.difference===0?"font-bold text-emerald-700":"font-bold text-red-700"}>Declared: {formatBarEuro(sums.declaredBar)} · Difference: {formatBarEuro(sums.difference)}</p>
            {sums.difference!==0 && <label className="block text-sm font-black text-red-700">Reason for discrepancy (required)<textarea aria-label="Bar discrepancy reason" maxLength={250} value={barReason} onChange={e=>setBarReason(e.target.value)} className="mt-1 w-full rounded-xl border border-red-300 bg-zinc-700 p-3 text-white caret-white placeholder:text-zinc-300" rows={2}/></label>}
          </div>}
        </section>
        {sums && <EndOfDayReconciliation memberships={memberships} renewals={renewals} barSalesCents={expectedBarCents} voucherReimbursementCents={Number(data.voucherReimbursementCents||0)} barCashCents={barCashCents} barCardCents={barCardCents} barDiscrepancyReason={barReason} />}

        <section className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
          <div className="flex flex-wrap items-center justify-between gap-3"><div><h2 className="text-xl font-black">Expenses</h2><p className="mt-1 text-sm text-zinc-500">Add each expense that belongs to this open End of Day period.</p></div><button type="button" onClick={() => { setExpenses((current) => [...current, { id: nextId, description: "", value: "" }]); setNextId((value) => value + 1); }} className="inline-flex items-center gap-2 rounded-xl bg-orange-50 px-4 py-3 text-sm font-black text-orange-700"><Plus className="h-4 w-4" /> Add expense</button></div>
          <div className="mt-4 space-y-3">{expenses.map((row) => <div key={row.id} className="grid gap-3 rounded-2xl bg-zinc-50 p-3 sm:grid-cols-[1fr_180px_auto] sm:items-end"><label className="text-xs font-black text-zinc-600">Description<input aria-label={`Expense ${row.id} description`} value={row.description} onChange={(event) => setExpenses((current) => current.map((item) => item.id === row.id ? { ...item, description: event.target.value } : item))} className="mt-1 block w-full rounded-xl border border-zinc-300 bg-white px-3 py-3 text-base text-zinc-950" /></label><label className="text-xs font-black text-zinc-600">Value €<input aria-label={`Expense ${row.id} value`} inputMode="decimal" value={row.value} onChange={(event) => setExpenses((current) => current.map((item) => item.id === row.id ? { ...item, value: event.target.value } : item))} className="mt-1 block w-full rounded-xl border border-zinc-300 bg-white px-3 py-3 text-base text-zinc-950" placeholder="0.00" /></label><button type="button" aria-label={`Remove expense ${row.id}`} onClick={() => setExpenses((current) => current.filter((item) => item.id !== row.id))} className="flex h-11 w-11 items-center justify-center rounded-xl border border-zinc-200 bg-white text-red-700"><Minus className="h-4 w-4" /></button></div>)}</div>
          {expenseState.invalid && <p className="mt-3 text-sm font-bold text-red-700">Complete both the description and a positive value for every expense row.</p>}
        </section>

        <section className="rounded-3xl bg-zinc-950 p-5 text-white shadow-sm">
          <div className="flex justify-between gap-3 text-sm"><span>Gross income</span><strong>{formatBarEuro(grossCents)}</strong></div>
          <div className="mt-2 flex justify-between gap-3 text-sm"><span>Expenses</span><strong>- {formatBarEuro(expenseState.total)}</strong></div>
          <div className="mt-4 flex justify-between gap-3 border-t border-zinc-700 pt-4 text-2xl font-black"><span>End of Day Total</span><span className="text-orange-400">{formatBarEuro(finalCents)}</span></div>
        </section>

        <CardClosingSummary sums={sums} voucherCents={Number(data.voucherReimbursementCents || 0)} />

        <section className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
          <label className="block text-sm font-black">Staff Name <span className="text-red-600">*</span>
            <input aria-label="End of Day Staff Name" value={staffName} onChange={(event) => setStaffName(event.target.value)} maxLength={120} className="mt-2 block w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 text-base" placeholder="Enter your name" />
          </label>
          {error && <p role="alert" aria-live="assertive" className="mt-4 rounded-xl border-2 border-red-500 bg-red-50 p-3 text-sm font-black text-red-900">{error}</p>}
          <button type="button" onClick={() => void submit()} disabled={submitting}
            className="mt-4 w-full rounded-2xl bg-[#ffb400] px-5 py-4 text-lg font-black text-zinc-950 disabled:opacity-40">
            {submitting ? "Submitting…" : "Print + Submit"}
          </button>
          <p className="mt-2 text-center text-xs font-semibold text-zinc-500">PRINT + SUBMIT closes the current financial period and opens the A4 print dialog after successful submission. Sales afterwards belong to the next period.</p>
        </section>
      </div>
    </main>
  );
}