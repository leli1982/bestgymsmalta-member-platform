"use client";

import { useCallback, useEffect, useState } from "react";
import { ArrowLeft, ChevronDown, ChevronUp, RefreshCcw } from "lucide-react";
import EuropeanDateInput from "@/components/ui/EuropeanDateInput";
import { formatBarEuro } from "@/lib/barSalesCore";
import EndOfDayReconciliation from "./EndOfDayReconciliation";
import { staffClosingPayments, simplifiedClosingTotals, type BarReconciliation } from "@/lib/endOfDayReconciliationCore";
import type { EndOfDayVoucherUsage } from "@/lib/endOfDayCore";
import { todayMaltaDate } from "@/lib/maltaDate";

type Gym = { id: string; name: string; status?: string };
type ReportRow = {
  id: string;
  gymId: string;
  gymName: string;
  staffName: string;
  businessDate: string;
  submittedAt: string;
  shiftSequence: number;
  shiftStartedAt: string | null;
  shiftEndedAt: string | null;
  dailyTotalCents: number;
};
type DailyTotalRow = {
  gymId: string;
  gymName: string;
  businessDate: string;
  shiftCount: number;
  dailyTotalCents: number;
};
type MoneySplit = { cashCents: number; cardCents: number; otherCents: number };
type ReportDetail = ReportRow & BarReconciliation & {
  memberships: MoneySplit;
  renewals: MoneySplit;
  voucherReimbursementCents: number;
  studentVoucherReviewCount?: number;
  barSalesCents: number;
  grossCents: number;
  expensesTotalCents: number;
  expenses: Array<{ id: string; description: string; amountCents: number }>;
  barItems: Array<{ id: string; itemName: string; quantity: number; unitPriceCents: number; lineTotalCents: number }>;
  vouchers: Array<{ id: string; voucherCode: string; quantity: number; reimbursementTotalCents: number }>;
  voucherUsage?: EndOfDayVoucherUsage[] | null;
};

function displayDate(value: string) {
  const [y, m, d] = value.split("-");
  return y && m && d ? `${d}/${m}/${y}` : value;
}

function displayTime(value: string | null) {
  if (!value) return "—";
  return new Intl.DateTimeFormat("en-GB", {
    timeZone: "Europe/Malta",
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
  }).format(new Date(value));
}

function SplitRows({ title, values }: { title: string; values: MoneySplit }) {
  return (
    <div className="rounded-2xl bg-zinc-50 p-4">
      <h3 className="font-black">{title}</h3>
      <div className="mt-3 grid grid-cols-3 gap-2 text-sm">
        <div><span className="block text-xs font-bold text-zinc-500">Cash</span><strong>{formatBarEuro(values.cashCents)}</strong></div>
        <div><span className="block text-xs font-bold text-zinc-500">Card</span><strong>{formatBarEuro(values.cardCents)}</strong></div>
        <div><span className="block text-xs font-bold text-zinc-500">Other</span><strong>{formatBarEuro(values.otherCents)}</strong></div>
      </div>
    </div>
  );
}


function VoucherUsagePanel({ usage }: { usage: EndOfDayVoucherUsage[] | null | undefined }) {
  const amount = (value: number | null) => value === null ? "Not recorded" : formatBarEuro(value);
  return (
    <div className="rounded-2xl bg-white p-4 lg:col-span-2">
      <h3 className="font-black">Vouchers Used</h3>
      <p className="mt-1 text-xs text-zinc-500">Based on current recorded payments for this shift. Later voucher corrections may change this breakdown. Informational only — not added to shift totals.</p>
      {usage == null ? <p className="mt-3 text-sm text-zinc-500">Voucher usage details unavailable.</p> : usage.length === 0 ? <p className="mt-3 text-sm text-zinc-500">No vouchers used.</p> : (
        <div className="mt-3 grid gap-3 md:grid-cols-2">
          {usage.map(voucher => (
            <div key={voucher.voucherCode} className="rounded-xl border border-zinc-200 p-3">
              <div className="flex flex-wrap justify-between gap-2"><strong>{voucher.voucherCode}</strong><span className="text-sm font-bold">{voucher.quantity} {voucher.quantity === 1 ? "use" : "uses"}</span></div>
              <p className="mb-3 text-xs text-zinc-500">{voucher.newCount} new · {voucher.renewalCount} renewals</p>
              <dl className="space-y-2 text-sm">
                <div className="flex justify-between gap-3"><dt>Original membership value</dt><dd className="font-bold">{amount(voucher.basePriceCents)}</dd></div>
                <div className="flex justify-between gap-3"><dt>Discount given</dt><dd className="font-bold">{amount(voucher.discountAmountCents)}</dd></div>
                <div className="flex justify-between gap-3"><dt>Membership payments</dt><dd className="font-bold">{amount(voucher.paidCents)}</dd></div>
                <div className="flex justify-between gap-3"><dt>Expected reimbursement</dt><dd className="font-bold">{formatBarEuro(voucher.reimbursementCents)}</dd></div>
              </dl>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}


function StaffClosingSummary({ sums, expectedBarCents, expensesCents }: { sums: ReturnType<typeof staffClosingPayments>; expectedBarCents: number; expensesCents: number }) {
  if (!sums) return null;
  const t = simplifiedClosingTotals(sums, expectedBarCents, expensesCents);
  const format = (value: number | null) => value === null ? "Not recorded" : formatBarEuro(value);
  const status = sums.difference > 0 ? "OVER" : sums.difference < 0 ? "SHORT" : sums.needsReview ? "PAYMENT SPLIT NEEDS REVIEW" : "SHIFT BALANCED";
  return <section aria-label="Staff Closing Reconciliation" className="rounded-3xl border-2 border-zinc-300 bg-white p-5 shadow-sm">
    <h2 className="text-xl font-black text-zinc-950">Closing summary</h2>
    <p className="mt-1 text-xs text-zinc-500">Gross takings and net totals after expenses. Expected cash/card split is not independently recorded for Bar sales.</p>
    <table className="mt-3 w-full text-sm tabular-nums">
      <thead><tr><th className="text-left">Description</th><th className="text-right">Counted</th><th className="text-right">Expected</th></tr></thead>
      <tbody>
        <tr className="border-t border-zinc-200"><th className="py-2 text-left">Total cash</th><td className="text-right">{format(t.cashCounted)}</td><td className="text-right">{format(t.cashExpected)}</td></tr>
        <tr className="border-t border-zinc-200"><th className="py-2 text-left">Total cards (excl. vouchers)</th><td className="text-right">{format(t.cardCounted)}</td><td className="text-right">{format(t.cardExpected)}</td></tr>
        <tr className="border-t border-zinc-200"><th colSpan={2} className="py-2 text-left">Grand total counted (incl. vouchers)</th><td className="text-right font-black">{format(t.grandCounted)}</td></tr>
        <tr className="border-t border-zinc-200"><th colSpan={2} className="py-2 text-left">Grand total expected (incl. vouchers)</th><td className="text-right font-black">{format(t.grandExpected)}</td></tr>
        <tr className="border-t border-zinc-200"><th colSpan={2} className="py-2 text-left">Total expenses (deducted)</th><td className="text-right font-black">{format(-t.expenses)}</td></tr>
        <tr className="border-t border-zinc-200"><th className="py-2 text-left">Net total after expenses (incl. vouchers)</th><td className="text-right font-black">{format(t.netCounted)}</td><td className="text-right font-black">{format(t.netExpected)}</td></tr>
        <tr className={"border-t-2 border-zinc-300 " + (sums.difference < 0 ? "text-red-700" : sums.difference === 0 && sums.needsReview ? "text-amber-700" : "text-emerald-700")}><th colSpan={2} className="py-2 text-left">Difference</th><td className="text-right font-black">{t.difference > 0 ? "+" : ""}{format(t.difference)} · {status}</td></tr>
      </tbody>
    </table>
  </section>;
}

export default function EndOfDayAdminPage() {
  const [reports, setReports] = useState<ReportRow[]>([]);
  const [dailyTotals, setDailyTotals] = useState<DailyTotalRow[]>([]);
  const [gyms, setGyms] = useState<Gym[]>([]);
  const [gymId, setGymId] = useState("");
  const [businessDate, setBusinessDate] = useState(() => todayMaltaDate());
  const [openId, setOpenId] = useState("");
  const [details, setDetails] = useState<Record<string, ReportDetail>>({});
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");

  const loadReports = useCallback(async (filterGymId = "", filterBusinessDate = "") => {
    setLoading(true);
    setError("");
    try {
      const query = new URLSearchParams({ admin: "1" });
      if (filterGymId) query.set("gymId", filterGymId);
      if (filterBusinessDate) query.set("businessDate", filterBusinessDate);
      const response = await fetch(`/api/system/end-of-day?${query.toString()}`, { cache: "no-store" });
      const payload = await response.json();
      if (!response.ok) throw new Error(payload.error || "Could not load End of Day reports.");
      setReports(payload.reports || []);
      setDetails({});
      setOpenId("");
      setDailyTotals(payload.dailyTotals || []);
    } catch (loadError) {
      setError(loadError instanceof Error ? loadError.message : "Could not load End of Day reports.");
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    let active = true;
    (async () => {
      try {
        const gymsResponse = await fetch("/api/gyms", { cache: "no-store" });
        const payload = gymsResponse.ok ? await gymsResponse.json() : { gyms: [] };
        if (active) setGyms(payload.gyms || []);
      } catch {
        // Report rows still carry the gym name even if the filter list fails.
      }
      if (active) await loadReports("", todayMaltaDate());
    })();
    return () => { active = false; };
  }, [loadReports]);

  async function toggleReport(id: string) {
    if (openId === id) {
      setOpenId("");
      return;
    }
    setOpenId(id);
    if (details[id]) return;
    try {
      const response = await fetch(`/api/system/end-of-day?reportId=${encodeURIComponent(id)}`, { cache: "no-store" });
      const payload = await response.json();
      if (!response.ok) throw new Error(payload.error || "Could not load this report.");
      setDetails((current) => ({ ...current, [id]: payload.report }));
    } catch (detailError) {
      setError(detailError instanceof Error ? detailError.message : "Could not load this report.");
    }
  }

  return (
    <main className="bgm-admin-light min-h-screen bg-[#f6f6f6] px-4 py-6 text-zinc-950 sm:px-8">
      <div className="mx-auto max-w-6xl space-y-5">
        <header className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm sm:p-7">
          <a href="/staff/admin" className="inline-flex items-center gap-2 text-sm font-black text-orange-700"><ArrowLeft className="h-4 w-4" /> Super Admin</a>
          <div className="mt-4 flex flex-wrap items-end justify-between gap-4">
            <div><p className="text-xs font-black uppercase tracking-widest text-[#ffb400]">BestGymsMalta · Operations</p><h1 className="text-3xl font-black">End of Day</h1><p className="mt-1 text-sm text-zinc-600">Individual shift submissions with combined daily totals.</p></div>
            <button type="button" onClick={() => void loadReports(gymId, businessDate)} className="inline-flex items-center gap-2 rounded-xl border border-zinc-200 px-4 py-3 text-sm font-black"><RefreshCcw className="h-4 w-4" /> Refresh</button>
          </div>
          <div className="mt-5 grid gap-4 md:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto] md:items-end">
            <label className="block text-sm font-black">Filter by gym
              <select aria-label="End of Day gym filter" value={gymId} onChange={(event) => { const next = event.target.value; setGymId(next); setOpenId(""); void loadReports(next, businessDate); }} className="mt-2 w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 text-base text-zinc-950">
                <option value="">All gyms</option>
                {gyms.map((gym) => <option key={gym.id} value={gym.id}>{gym.name}</option>)}
              </select>
            </label>
            <label className="block text-sm font-black">Filter by date
              <EuropeanDateInput
                ariaLabel="End of Day date filter"
                value={businessDate}
                onValueChange={(next) => { setBusinessDate(next); setOpenId(""); void loadReports(gymId, next); }}
                className="mt-2 w-full rounded-xl border border-zinc-300 bg-white px-4 py-3 text-base text-zinc-950"
              />
            </label>
            <button type="button" onClick={() => { setGymId(""); setBusinessDate(""); setOpenId(""); void loadReports("", ""); }} className="rounded-xl border border-zinc-200 px-4 py-3 text-sm font-black">Clear filters</button>
          </div>
        </header>

        {error && <div role="alert" className="rounded-2xl border border-red-200 bg-red-50 p-4 text-sm font-bold text-red-700">{error}</div>}

        {!loading && dailyTotals.length > 0 && (
          <section className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
            <h2 className="text-xl font-black">Daily Total</h2>
            <p className="mt-1 text-sm text-zinc-500">Combined total of all submitted shifts for each gym and date.</p>
            <div className="mt-4 grid gap-3 md:grid-cols-2 xl:grid-cols-3">
              {dailyTotals.map((row) => (
                <div key={`${row.gymId}-${row.businessDate}`} className="rounded-2xl bg-zinc-50 p-4">
                  <div className="flex items-start justify-between gap-3"><div><p className="font-black">{row.gymName}</p><p className="text-xs font-bold text-zinc-500">{displayDate(row.businessDate)} · {row.shiftCount} {row.shiftCount === 1 ? "shift" : "shifts"}</p></div><strong className="text-xl">{formatBarEuro(row.dailyTotalCents)}</strong></div>
                </div>
              ))}
            </div>
          </section>
        )}

        {loading ? <div className="rounded-3xl bg-white p-6">Loading reports…</div> : reports.length === 0 ? <div className="rounded-3xl bg-white p-6 text-sm font-bold text-zinc-500">No End of Day reports found.</div> : (
          <div className="space-y-3">
            {reports.map((report) => {
              const detail = details[report.id];
              const open = openId === report.id;
              return (
                <section key={report.id} className="overflow-hidden rounded-3xl border border-zinc-200 bg-white shadow-sm">
                  <button type="button" onClick={() => void toggleReport(report.id)} className="grid w-full gap-3 p-4 text-left sm:grid-cols-[1.35fr_0.8fr_1.1fr_120px_145px_140px_auto] sm:items-center">
                    <div><span className="block text-xs font-black uppercase tracking-wide text-zinc-400">Gym</span><strong>{report.gymName}</strong></div>
                    <div><span className="block text-xs font-black uppercase tracking-wide text-zinc-400">Shift</span><strong>Shift {report.shiftSequence}</strong></div>
                    <div><span className="block text-xs font-black uppercase tracking-wide text-zinc-400">Staff</span><strong>{report.staffName}</strong></div>
                    <div><span className="block text-xs font-black uppercase tracking-wide text-zinc-400">Date</span><strong>{displayDate(report.businessDate)}</strong></div>
                    <div><span className="block text-xs font-black uppercase tracking-wide text-zinc-400">Shift time</span><strong>{displayTime(report.shiftStartedAt)}–{displayTime(report.shiftEndedAt)}</strong></div>
                    <div><span className="block text-xs font-black uppercase tracking-wide text-zinc-400">Shift Total</span><strong className="text-lg">{formatBarEuro(report.dailyTotalCents)}</strong></div>
                    {open ? <ChevronUp className="h-5 w-5 text-orange-700" /> : <ChevronDown className="h-5 w-5 text-orange-700" />}
                  </button>

                  {open && (
                    <div className="border-t border-zinc-200 bg-zinc-50/60 p-4 sm:p-5">
                      {!detail ? <p className="text-sm font-bold text-zinc-500">Loading details…</p> : (
                        <div className="grid gap-4 lg:grid-cols-2">
                          <SplitRows title="New Memberships" values={detail.memberships} />
                          <SplitRows title="Renewals" values={detail.renewals} />
                          <VoucherUsagePanel usage={detail.voucherUsage} />
                          <div className="rounded-2xl bg-white p-4"><h3 className="font-black">Expected voucher reimbursements</h3><p className="text-xs text-zinc-500">Included in Card figures; not confirmation of funds received.</p>{!!detail.studentVoucherReviewCount && <p className="mt-2 text-sm font-bold text-amber-700">{detail.studentVoucherReviewCount} Student Voucher use(s) outside current six-month student rules need eligibility review.</p>}<div className="mt-3 space-y-2">{detail.vouchers.length ? detail.vouchers.map((voucher) => <div key={voucher.id} className="flex justify-between gap-3 text-sm"><span>{voucher.voucherCode} × {voucher.quantity}</span><strong>{formatBarEuro(voucher.reimbursementTotalCents)}</strong></div>) : <p className="text-sm text-zinc-500">None.</p>}</div><p className="mt-3 border-t border-zinc-100 pt-3 text-right font-black">{formatBarEuro(detail.voucherReimbursementCents)}</p></div>
                          <div className="rounded-2xl bg-white p-4"><h3 className="font-black">Bar</h3><div className="mt-3 space-y-2">{detail.barItems.length ? detail.barItems.map((item) => <div key={item.id} className="flex justify-between gap-3 text-sm"><span>{item.itemName} × {item.quantity}</span><strong>{formatBarEuro(item.lineTotalCents)}</strong></div>) : <p className="text-sm text-zinc-500">No Bar sales.</p>}</div><p className="mt-3 border-t border-zinc-100 pt-3 text-right font-black">{formatBarEuro(detail.barSalesCents)}</p></div>
                          <EndOfDayReconciliation {...detail} adminVarianceColors />
                          <div className="rounded-2xl bg-white p-4"><h3 className="font-black">Expenses</h3><div className="mt-3 space-y-2">{detail.expenses.length ? detail.expenses.map((expense) => <div key={expense.id} className="flex justify-between gap-3 text-sm"><span>{expense.description}</span><strong>{formatBarEuro(expense.amountCents)}</strong></div>) : <p className="text-sm text-zinc-500">No expenses.</p>}</div><p className="mt-3 border-t border-zinc-100 pt-3 text-right font-black">{formatBarEuro(detail.expensesTotalCents)}</p></div>
                          <div className="rounded-2xl bg-zinc-950 p-4 text-white"><div className="flex justify-between"><span>Gross total</span><strong>{formatBarEuro(detail.grossCents)}</strong></div><div className="mt-2 flex justify-between"><span>Expenses</span><strong>- {formatBarEuro(detail.expensesTotalCents)}</strong></div><div className="mt-4 flex justify-between border-t border-zinc-700 pt-4 text-xl font-black"><span>Shift Total</span><span className="text-orange-400">{formatBarEuro(detail.dailyTotalCents)}</span></div></div>
                          {detail.countedCashCents != null && detail.countedCardCents != null && <div className="lg:col-span-2"><StaffClosingSummary sums={staffClosingPayments(detail.memberships, detail.renewals, detail.countedCashCents, detail.countedCardCents, detail.barSalesCents, detail.voucherReimbursementCents)} expectedBarCents={detail.barSalesCents} expensesCents={detail.expensesTotalCents} /></div>}
                        </div>
                      )}
                    </div>
                  )}
                </section>
              );
            })}
          </div>
        )}
      </div>
    </main>
  );
}