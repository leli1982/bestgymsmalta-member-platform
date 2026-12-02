"use client";

import { useCallback, useEffect, useState } from "react";
import type { OnlineSettings } from "@/lib/onlineOnboardingCore";

type Payload = { settings: OnlineSettings; gyms: { id: string; name: string }[]; releaseReady: boolean };
const endpoint = "/api/system/online-onboarding/settings";

export default function OnlineOnboardingAdmin() {
  const [data, setData] = useState<Payload | null>(null);
  const [selected, setSelected] = useState<string[]>([]);
  const [enabled, setEnabled] = useState(false);
  const [busy, setBusy] = useState(false);
  const [loading, setLoading] = useState(true);
  const [message, setMessage] = useState("");
  const [error, setError] = useState("");

  const load = useCallback(async () => {
    setLoading(true);
    setError("");
    setMessage("");
    try {
      const response = await fetch(endpoint, { cache: "no-store", credentials: "same-origin" });
      const json = await response.json();
      if (!response.ok) throw new Error(json.error || "Could not load online onboarding settings.");
      const next = json as Payload;
      setData(next);
      setEnabled(next.settings.enabled);
      setSelected(next.settings.enabledGymIds);
    } catch (caught) {
      setData(null);
      setError(caught instanceof Error ? caught.message : "Could not load online onboarding settings.");
    } finally { setLoading(false); }
  }, []);
  useEffect(() => { void load(); }, [load]);

  async function save(nextEnabled: boolean, gymIds: string[]) {
    if (!data || busy || loading) return;
    if (nextEnabled && (!data.releaseReady || gymIds.length === 0)) return;
    if (nextEnabled && !window.confirm("Enable online membership onboarding for the selected gyms?")) return;
    setBusy(true);
    setError("");
    setMessage("");
    try {
      const response = await fetch(endpoint, {
        method: "PATCH", credentials: "same-origin",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ enabled: nextEnabled, enabledGymIds: gymIds, revision: data.settings.revision }),
      });
      const json = await response.json();
      if (!response.ok) throw new Error(json.error || "Could not save settings. Refresh and retry.");
      const settings = json.settings as OnlineSettings;
      setData({ ...data, settings });
      setEnabled(settings.enabled);
      setSelected(settings.enabledGymIds);
      setMessage(settings.enabled ? "Online onboarding enabled for the selected gyms." : "Online onboarding disabled.");
    } catch (caught) {
      setError(caught instanceof Error ? caught.message : "Could not save settings. Refresh and retry.");
    } finally { setBusy(false); }
  }

  return (
    <main className="min-h-screen bg-[#f6f6f6] px-4 py-6 text-zinc-950 sm:px-8">
      <div className="mx-auto max-w-3xl space-y-5">
        <a href="/staff/admin" className="text-sm font-bold text-zinc-700 underline">← Super Admin</a>
        <header className="rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
          <p className="text-xs font-black uppercase tracking-wide text-zinc-500">Membership management</p>
          <h1 className="mt-1 text-2xl font-black">Online membership onboarding</h1>
          <p className="mt-2 text-sm text-zinc-600">Control which gyms may process previously paid online memberships. Normal reception payments, renewals and bar sales remain separate.</p>
        </header>
        {error && <p role="alert" className="rounded-xl border border-red-200 bg-red-50 p-4 text-sm font-semibold text-red-800">{error}</p>}
        {message && <p role="status" className="rounded-xl border border-emerald-200 bg-emerald-50 p-4 text-sm font-semibold text-emerald-800">{message}</p>}
        {loading && <p role="status" className="text-sm">Loading settings…</p>}
        {data && (
          <section className="space-y-5 rounded-3xl border border-zinc-200 bg-white p-5 shadow-sm">
            <div className="flex flex-wrap items-center justify-between gap-3">
              <div>
                <h2 className="font-black">Current status</h2>
                <p className="mt-1 text-sm text-zinc-600">{data.settings.enabled ? "Accepting online onboarding at the enabled gyms." : "Online onboarding is switched off."}</p>
              </div>
              <span className={data.settings.enabled ? "rounded-full bg-emerald-100 px-3 py-1 text-xs font-black text-emerald-900" : "rounded-full bg-zinc-100 px-3 py-1 text-xs font-black text-zinc-700"}>
                {data.settings.enabled ? "ENABLED" : "DISABLED"}
              </span>
            </div>
            {!data.releaseReady && <p className="rounded-xl border border-amber-200 bg-amber-50 p-3 text-sm text-amber-900">Activation is locked until the online onboarding release has been approved. Disabling remains available.</p>}
            <fieldset disabled={busy || loading} className="space-y-4">
              <legend className="sr-only">Online onboarding configuration</legend>
              <label className="flex items-center gap-3 rounded-xl border border-zinc-200 p-3 font-bold">
                <input type="checkbox" checked={enabled} disabled={!data.releaseReady} onChange={event => setEnabled(event.target.checked)} className="h-5 w-5 accent-[#ffb400]" />
                Enable online onboarding
              </label>
              <fieldset className="space-y-2">
                <legend className="mb-2 text-sm font-bold">Participating gyms</legend>
                {data.gyms.map(gym => (
                  <label key={gym.id} className="flex items-center gap-3 rounded-xl border border-zinc-200 p-3 text-sm font-semibold">
                    <input type="checkbox" checked={selected.includes(gym.id)}
                      onChange={event => setSelected(previous => event.target.checked ? [...previous, gym.id] : previous.filter(id => id !== gym.id))}
                      className="h-5 w-5 accent-[#ffb400]" />{gym.name}
                  </label>
                ))}
              </fieldset>
              <button type="button" disabled={enabled && (!data.releaseReady || !selected.length)} onClick={() => void save(enabled, selected)} className="w-full rounded-xl bg-[#ffb400] px-4 py-3 font-black text-zinc-950 disabled:opacity-50">Save settings</button>
              {data.settings.enabled && <button type="button" onClick={() => void save(false, data.settings.enabledGymIds)} className="w-full rounded-xl border border-red-300 bg-red-50 px-4 py-3 font-black text-red-800">Disable online onboarding now</button>}
            </fieldset>
            <p className="text-xs text-zinc-500">Disabling prevents new online processing. Completed online membership records remain available for reporting.</p>
          </section>
        )}
        <button type="button" disabled={busy || loading} onClick={() => void load()} className="rounded-xl border border-zinc-300 bg-white px-4 py-2 text-sm font-bold disabled:opacity-50">Refresh settings</button>
      </div>
    </main>
  );
}
