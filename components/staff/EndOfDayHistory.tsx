"use client";

import { useEffect, useState } from "react";
import { ArrowLeft, Printer } from "lucide-react";
import { formatBarEuro } from "@/lib/barSalesCore";
import EuropeanDateInput from "@/components/ui/EuropeanDateInput";
import { SubmittedReport, type Report } from "./EndOfDayPage";

type HistoryRow = {
  id: string;
  businessDate: string;
  staffName: string;
  shiftSequence: number;
  shiftStartedAt: string | null;
  shiftEndedAt: string | null;
  dailyTotalCents: number;
};

function displayDate(value: string) {
  const [y, m, d] = value.split("-");
  return y && m && d ? `${d}/${m}/${y}` : value;
}

function displayTime(value: string | null) {
  if (!value) return "—";
  return new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Malta", hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).format(new Date(value));
}

export default function EndOfDayHistory() {
  const [businessDate, setBusinessDate] = useState("");
  const [rows, setRows] = useState<HistoryRow[]>([]);
  const [hasMore, setHasMore] = useState(false);
  const [loading, setLoading] = useState(true);
  const [listError, setListError] = useState("");
  const [selected, setSelected] = useState<HistoryRow | null>(null);
  const [report, setReport] = useState<Report | null>(null);
  const [detailError, setDetailError] = useState("");
  const [retry, setRetry] = useState(0);

  useEffect(() => {
    const controller = new AbortController();
    setLoading(true);
    setRows([]);
    setHasMore(false);
    setListError("");
    const params = new URLSearchParams({ staffHistory: "1" });
    if (businessDate) params.set("businessDate", businessDate);
    (async () => {
      try {
        const response = await fetch(`/api/system/end-of-day?${params}`, { cache: "no-store", signal: controller.signal });
        const payload = await response.json();
        if (!response.ok || !Array.isArray(payload.reports)) throw new Error(payload.error || "Could not load previous End of Day reports.");
        if (!controller.signal.aborted) {
          setRows(payload.reports);
          setHasMore(Boolean(payload.hasMore));
        }
      } catch (error) {
        if (!controller.signal.aborted) setListError(error instanceof Error ? error.message : "Could not load previous reports.");
      } finally {
        if (!controller.signal.aborted) setLoading(false);
      }
    })();
    return () => controller.abort();
  }, [businessDate, retry]);

  useEffect(() => {
    if (!selected) return;
    const controller = new AbortController();
    const params = new URLSearchParams({ staffHistory: "1", reportId: selected.id });
    (async () => {
      try {
        const response = await fetch(`/api/system/end-of-day?${params}`, { cache: "no-store", signal: controller.signal });
        const payload = await response.json();
        if (!response.ok || payload.report?.id !== selected.id) throw new Error(payload.error || "Could not load the saved report.");
        if (!controller.signal.aborted) setReport(payload.report);
      } catch (error) {
        if (!controller.signal.aborted) setDetailError(error instanceof Error ? error.message : "Could not load the saved report.");
      }
    })();
    return () => controller.abort();
  }, [selected]);

  const openReport = (row: HistoryRow) => {
    setReport(null);
    setDetailError("");
    setSelected(row);
  };

  return (
    <main className="min-h-screen bg-[#f6f6f6] px-4 py-6 text-zinc-950 sm:px-8">
      <div className="mx-auto max-w-4xl space-y-5">
        <header className="bgm-eod-screen-report rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
          {selected ? <button type="button" onClick={() => { setSelected(null); setReport(null); setDetailError(""); }} className="inline-flex items-center gap-1 text-sm font-black text-orange-700"><ArrowLeft className="h-4 w-4" /> Back to previous reports</button> : <a href="/staff/end-of-day" className="inline-flex items-center gap-1 text-sm font-black text-orange-700"><ArrowLeft className="h-4 w-4" /> End of Day</a>}
          <h1 className="mt-3 text-3xl font-black">Reprint Previous End of Day</h1>
          <p className="mt-1 text-sm text-zinc-500">Saved reports for your gym. Reprinting does not close a shift or change any figures.</p>
          {selected && <p className="mt-3 font-black">{displayDate(selected.businessDate)} · Shift {selected.shiftSequence} · {selected.staffName}</p>}
        </header>
        {selected ? (
          report && report.id === selected.id ? <SubmittedReport report={report} /> :
          <section className="bgm-eod-screen-report rounded-3xl bg-white p-5">
            {detailError ? <p role="alert" className="font-bold text-red-700">{detailError}</p> : <p role="status">Loading saved report…</p>}
          </section>
        ) : (
          <section className="bgm-eod-screen-report rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
            <label className="block text-sm font-black">Filter by report date
              <div className="mt-2 max-w-xs"><EuropeanDateInput ariaLabel="Filter by report date" value={businessDate} onValueChange={setBusinessDate} className="block w-full rounded-xl border border-zinc-300 bg-white p-3 text-zinc-950" /></div>
            </label>
            {!!businessDate && <button type="button" onClick={() => setBusinessDate("")} className="mt-2 text-sm font-bold text-orange-700">Show recent reports</button>}
            <div className="mt-4 space-y-3">
              {loading ? <p role="status" className="text-sm">Loading previous reports…</p> : listError ? <>
                <p role="alert" className="text-sm font-bold text-red-700">{listError}</p>
                <button type="button" onClick={() => setRetry((current) => current + 1)} className="rounded-xl border border-zinc-300 px-4 py-2 text-sm font-bold">Try again</button>
              </> : !rows.length ? <p className="text-sm text-zinc-500">No submitted reports found for this gym{businessDate ? " on this date" : ""}.</p> : rows.map((row) => (
                <button key={row.id} type="button" onClick={() => openReport(row)} className="flex w-full flex-wrap items-center justify-between gap-3 rounded-xl border border-zinc-200 bg-zinc-50 p-4 text-left hover:border-[#ffb400]">
                  <div><p className="font-black">{displayDate(row.businessDate)} · Shift {row.shiftSequence}</p><p className="text-xs font-semibold text-zinc-500">{row.staffName} · {displayTime(row.shiftStartedAt)}–{displayTime(row.shiftEndedAt)}</p></div>
                  <span className="font-black tabular-nums">{formatBarEuro(row.dailyTotalCents)}</span>
                  <span className="inline-flex items-center gap-2 rounded-xl bg-[#ffb400] px-3 py-2 text-sm font-black"><Printer className="h-4 w-4" /> View / Reprint</span>
                </button>
              ))}
            </div>
            {hasMore && <p className="mt-4 text-sm text-zinc-500">Showing the latest 50 reports. Select a date to find an older report.</p>}
          </section>
        )}
      </div>
    </main>
  );
}
