"use client";
import { useCallback, useEffect, useState } from "react";
import { formatEuropeanDateTime } from "@/lib/europeanDate";

type Terminal = { id: string; gym_id: string; name: string; active: boolean; last_seen_at: string | null };
type Gym = { id: string; name: string; status: string; hu20_punch_clock_enabled: boolean };
type Authorization = { id: string; terminal_id: string; enabled_at: string; last_claim_at: string | null };
type State = { startAvailable: boolean; authorizations: Authorization[] };
const endpoint = "/api/system/staff-hu20/continuous";

export default function Hu20ContinuousKioskPanel({ terminals, gyms }: { terminals: Terminal[]; gyms: Gym[] }) {
  const [state, setState] = useState<State | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [unavailable, setUnavailable] = useState(false);
  const load = useCallback(async () => {
    try {
      const response = await fetch(endpoint, { cache: "no-store" });
      if (response.status === 404) { setUnavailable(true); setState(null); return; }
      const body = await response.json();
      if (!response.ok || body.ok !== true || body.fictionalTestOnly !== true ||
          typeof body.startAvailable !== "boolean" || !Array.isArray(body.authorizations)) {
        throw new Error(body.error || "Cannot confirm continuous TEST status.");
      }
      setUnavailable(false); setState(body); setError("");
    } catch (caught) {
      setState(null);
      setError(caught instanceof Error ? caught.message : "Cannot confirm continuous TEST status.");
    }
  }, []);
  useEffect(() => { void load(); }, [load]);
  async function send(terminal: Terminal, action: "start" | "stop") {
    if (busy) return;
    if (!window.confirm(action === "start"
      ? "Authorize " + terminal.name + " for continuous fictional TEST scans until stopped? No real staff or production payroll."
      : "STOP continuous TEST authorization for " + terminal.name + "? New and unfinished attendance requests will be rejected after revocation.")) return;
    setBusy(true); setError(""); setNotice("");
    try {
      const response = await fetch(endpoint, {
        method: "POST", cache: "no-store", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ terminalId: terminal.id, action }),
      });
      const body = await response.json();
      if (!response.ok || body.ok !== true || body.enabled !== (action === "start")) {
        throw new Error(body.error || "Could not confirm authorization update.");
      }
      await load();
      setNotice(action === "start"
        ? "Server authorization granted. Requires a continuous-mode Windows kiosk; this is not proof of scanner readiness."
        : "Server authorization revoked. Already recorded punches are unchanged.");
    } catch (caught) {
      await load();
      setError(caught instanceof Error ? caught.message : "Could not confirm authorization update.");
    } finally { setBusy(false); }
  }
  if (unavailable) return null;
  const authorizations = new Map((state?.authorizations || []).map(a => [a.terminal_id, a]));
  const gymMap = new Map(gyms.map(g => [g.id, g]));
  return <section className="mt-6 rounded border-2 border-amber-400 bg-white p-4">
    <div className="flex flex-wrap items-center justify-between gap-2">
      <h2 className="text-xl font-semibold">Continuous HU20 kiosk — FICTIONAL TEST ONLY</h2>
      <button type="button" disabled={busy} onClick={() => void load()} className="rounded border px-3 py-2 text-sm">Refresh authorization</button>
    </div>
    <p className="mt-2 text-sm text-slate-700">One centrally revocable authorization per terminal, without the 10-minute or six-scan limit. Stop temporary testing before starting continuous mode. Only fictional TEST employees are supported.</p>
    {state && !state.startAvailable && <p className="mt-2 text-sm font-semibold text-amber-800">Continuous START is disabled on this Preview. STOP remains available for existing authorizations.</p>}
    {error && <p role="alert" className="mt-2 rounded bg-red-100 p-3 text-red-900">{error}</p>}
    {notice && <p role="status" className="mt-2 rounded bg-green-50 p-3 text-green-900">{notice}</p>}
    {!state && !error && <p className="mt-2 text-sm">Checking server authorization…</p>}
    {state && <div className="mt-4 grid gap-2">
      {terminals.filter(t => t.active || authorizations.has(t.id)).map(t => {
        const a = authorizations.get(t.id);
        const gym = gymMap.get(t.gym_id);
        const eligible = t.active && gym?.status === "active" && gym.hu20_punch_clock_enabled === true;
        return <article key={t.id} className="rounded border p-3 text-sm">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <div>
              <p className="font-semibold">{t.name} — {gym?.name || t.gym_id}</p>
              <p className="font-semibold">{a ? (eligible && state.startAvailable ? "Authorized" : "Authorized but scanning disabled") : "Stopped"}</p>
              <p>Last continuous claim: {a?.last_claim_at ? formatEuropeanDateTime(a.last_claim_at) : "None in this authorization"}</p>
              <p>Last known terminal request: {t.last_seen_at ? formatEuropeanDateTime(t.last_seen_at) : "Never recorded"}</p>
              {a && <p>Authorized since {formatEuropeanDateTime(a.enabled_at)}</p>}
            </div>
            {a ? <button type="button" disabled={busy} onClick={() => void send(t,"stop")} className="rounded bg-red-700 px-4 py-2 font-semibold text-white disabled:opacity-50">STOP continuous TEST</button>
            : <button type="button" disabled={busy || !eligible || !state.startAvailable} onClick={() => void send(t,"start")} className="rounded bg-amber-400 px-4 py-2 font-semibold text-slate-950 disabled:opacity-50">START continuous TEST</button>}
          </div>
        </article>;
      })}
      {terminals.length === 0 && <p>No registered TEST terminals.</p>}
    </div>}
    <p className="mt-3 text-xs text-slate-600">Authorization status is not a live reader or network health indicator. A recent claim or request does not prove that the kiosk is currently scanning.</p>
  </section>;
}
