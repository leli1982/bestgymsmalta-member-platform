"use client";

import { formatEuropeanDateTime } from "@/lib/europeanDate";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  Barcode,
  Beer,
  Bell,
  Boxes,
  Clock3,
  ClipboardList,
  LayoutDashboard,
  Dumbbell,
  LogOut,
  RefreshCw,
  Settings2,
  UserPlus,
  UsersRound,
  X,
} from "lucide-react";
import StaffMemberBrowser from "@/components/staff/StaffMemberBrowser";
import StaffMembershipQueue from "@/components/staff/StaffMembershipQueue";
import StaffHomeScanner from "@/components/staff/StaffHomeScanner";
import StaffRealtimeBridge from "@/components/staff/StaffRealtimeBridge";

type SystemUser = {
  id: string;
  gymId: string | null;
  username: string;
  displayName: string;
  isSuperAdmin: boolean;
  role?: "gym_staff" | "gym_manager" | "super_admin";
  permissions: string[];
};

type Props = {
  user: SystemUser;
  onLogout: () => void | Promise<void>;
};

type RealtimeStatus = "connecting" | "connected" | "disconnected" | "disabled";

function MaltaClock() {
  const [now, setNow] = useState(() => new Date());

  useEffect(() => {
    const interval = window.setInterval(() => setNow(new Date()), 30_000);
    return () => window.clearInterval(interval);
  }, []);

  return <span suppressHydrationWarning>{formatEuropeanDateTime(now, "")}</span>;
}

function Tile({ label, icon: Icon, href, onClick, badge, disabled = false }: {
  label: string;
  icon: typeof UsersRound;
  href?: string;
  onClick?: () => void;
  badge?: string;
  disabled?: boolean;
}) {
  const content = (
    <>
      <span className="relative flex h-14 w-14 items-center justify-center rounded-2xl bg-zinc-950 text-white">
        <Icon className="h-7 w-7" strokeWidth={2.2} />
        {badge && <span className="absolute -right-3 -top-3 rounded-full bg-[#ff5a0a] px-2 py-1 text-[10px] font-black text-white shadow-sm">{badge}</span>}
      </span>
      <span className="mt-3 text-center text-sm font-black leading-tight text-zinc-950">{label}</span>
    </>
  );
  const cls = `group flex min-h-32 flex-col items-center justify-center rounded-3xl border bg-white p-4 shadow-sm transition ${disabled ? "cursor-not-allowed border-zinc-200 opacity-45" : "border-zinc-200 hover:-translate-y-0.5 hover:border-orange-200 hover:shadow-md"}`;
  if (disabled) return <div className={cls}>{content}</div>;
  if (href) return <a href={href} aria-label={label} className={cls}>{content}</a>;
  return <button type="button" aria-label={label} onClick={onClick} className={cls}>{content}</button>;
}

// Isolated R17 preview handoff. Never replaces the operational Punch Clock tile.
// The API independently enforces the exact preview origin, branch, TEST DB and staff role.
function R17TestLaunch() {
  const [available, setAvailable] = useState(false);
  const [busy, setBusy] = useState(false);
  const [uri, setUri] = useState("");
  const [message, setMessage] = useState("");
  const pending = useRef<AbortController | null>(null);
  const mounted = useRef(false);
  useEffect(() => {
    mounted.current = true;
    const controller = new AbortController();
    void fetch("/api/staff-hu20/r17-test", {
      cache: "no-store", credentials: "same-origin", signal: controller.signal,
    }).then(async res => res.ok ? res.json() : null).then(body => {
      if (!controller.signal.aborted && mounted.current)
        setAvailable(body?.ok === true && body.mode === "synthetic-test" &&
          body.version === "R17" && body.physicalCapture === false && body.productionRelease === false);
    }).catch(() => { if (!controller.signal.aborted && mounted.current) setAvailable(false); });
    return () => { mounted.current = false; controller.abort(); pending.current?.abort(); pending.current = null; };
  }, []);
  useEffect(() => {
    if (!uri) return;
    const timer = window.setTimeout(() => {
      setUri("");
      setMessage("TEST launch expired. Prepare a fresh launch only if needed.");
    }, 75000);
    return () => window.clearTimeout(timer);
  }, [uri]);
  async function prepare() {
    if (!available || pending.current || uri) return;
    const controller = new AbortController();
    pending.current = controller;
    setBusy(true); setMessage(""); setUri("");
    const timeout = window.setTimeout(() => controller.abort(), 12000);
    try {
      const res = await fetch("/api/staff-hu20/r17-test", {
        method: "POST", cache: "no-store", credentials: "same-origin",
        headers: {"Content-Type": "application/json"},
        body: JSON.stringify({operation: "launch"}), signal: controller.signal,
      });
      const body = await res.json();
      if (!res.ok || body?.ok !== true || body.mode !== "synthetic-test" ||
          typeof body.launchUri !== "string" ||
          !/^bgm-hu20-r17-test:\/\/launch\/[0-9a-f]{64}$/.test(body.launchUri))
        throw new Error("TEST launch not confirmed");
      if (mounted.current && !controller.signal.aborted) setUri(body.launchUri);
    } catch {
      if (mounted.current) setMessage("R17 TEST launch unavailable. The existing Staff Portal remains available.");
    } finally {
      window.clearTimeout(timeout);
      if (pending.current === controller) pending.current = null;
      if (mounted.current) setBusy(false);
    }
  }
  if (!available) return null;
  return <section className="mt-3 rounded-xl border border-zinc-200 bg-white p-3 text-sm">
    <p className="font-bold text-zinc-950">Punch Clock R17 TEST — synthetic only</p>
    <p className="mt-1 text-zinc-700">Separate development handoff. Do not use for staff attendance.</p>
    <button type="button" className="mt-2 rounded-lg bg-zinc-950 px-3 py-2 font-bold text-white disabled:opacity-50"
      disabled={busy || !!uri} onClick={() => void prepare()}>{busy ? "Preparing…" : "Prepare TEST launch"}</button>
    {uri && <a className="ml-3 font-bold underline" href={uri}
      onClick={() => { window.setTimeout(() => { if (mounted.current) { setUri(""); setMessage("TEST launch handed to Windows. No automatic retry."); } }, 0); }}>
      Open R17 TEST kiosk
    </a>}
    {uri && <button type="button" className="ml-3 underline" onClick={() => setUri("")}>Discard</button>}
    {message && <p role="status" className="mt-2 text-zinc-800">{message}</p>}
  </section>;
}

export default function StaffDashboard({ user, onLogout }: Props) {
  const [queueCount, setQueueCount] = useState(0);
  const [queueRefreshToken, setQueueRefreshToken] = useState(0);
  const [realtimeStatus, setRealtimeStatus] = useState<RealtimeStatus>(user.gymId ? "connecting" : "disabled");
  const [memberFocusToken, setMemberFocusToken] = useState(0);
  const [membersOpen, setMembersOpen] = useState(false);
  const [punchClockEnabled, setPunchClockEnabled] = useState(false);
  const [punchLaunching, setPunchLaunching] = useState(false);
  const [punchLaunchError, setPunchLaunchError] = useState("");
  const [punchLaunchUri, setPunchLaunchUri] = useState("");
  async function launchPunchClock() {
    if (punchLaunching) return;
    setPunchLaunching(true); setPunchLaunchError(""); setPunchLaunchUri("");
    try {
      const response = await fetch("/api/staff-hu20/portal-launch", { method:"POST", cache:"no-store" });
      const body = await response.json();
      if (!response.ok || body.ok !== true || typeof body.launchUri !== "string" ||
          !/^bgm-hu20-test:\/\/launch\/[0-9a-f]{64}$/.test(body.launchUri)) {
        throw new Error(body.error || "Cannot prepare Punch Clock.");
      }
      setPunchLaunchUri(body.launchUri);
      window.location.href = body.launchUri;
    } catch (caught) {
      setPunchLaunchError(caught instanceof Error ? caught.message : "Punch Clock unavailable.");
    } finally { setPunchLaunching(false); }
  }


  useEffect(() => {
    let active = true;
    setPunchClockEnabled(false); setPunchLaunchUri(""); setPunchLaunchError("");
    if (!user.gymId) return;
    void fetch("/api/staff-hu20/portal-capability", { cache: "no-store" })
      .then(async (res) => res.ok ? res.json() : null)
      .then((body) => { if (active) setPunchClockEnabled(body?.punchClockEnabled === true); })
      .catch(() => { if (active) setPunchClockEnabled(false); });
    return () => { active = false; };
  }, [user.gymId]);
  const can = useCallback((permission: string) => user.isSuperAdmin || user.permissions.includes(permission), [user.isSuperAdmin, user.permissions]);
  const signalQueueRefresh = useCallback(() => setQueueRefreshToken((value) => value + 1), []);

  const realtimeLabel = useMemo(() => {
    if (!user.gymId) return "Network view";
    if (realtimeStatus === "connected") return "Realtime connected";
    if (realtimeStatus === "connecting") return "Realtime connecting";
    if (realtimeStatus === "disabled") return "Realtime disabled";
    return "Realtime disconnected";
  }, [realtimeStatus, user.gymId]);

  function focusMembers() {
    setMembersOpen(true);
    setMemberFocusToken((value) => value + 1);
    window.setTimeout(() => document.getElementById("staff-members")?.scrollIntoView({ behavior: "smooth", block: "start" }), 0);
  }

  function focusWaiting() {
    document.getElementById("staff-waiting")?.scrollIntoView({ behavior: "smooth", block: "start" });
  }

  const canCreateMembership = can("members.create");
  const canRenewMembership = can("members.renew") && can("members.view");

  return (
    <main className="min-h-screen bg-[#f6f6f6] text-zinc-950">
      {user.gymId && <StaffRealtimeBridge onQueueChanged={signalQueueRefresh} onConnectionChange={(connected) => setRealtimeStatus(connected ? "connected" : "disconnected")} />}
      <div className="mx-auto w-full max-w-7xl px-4 py-5 sm:px-6 lg:px-8">
        <header className="rounded-3xl border border-zinc-200 bg-white px-5 py-4 shadow-sm sm:px-6">
          <div className="flex flex-wrap items-center justify-between gap-4">
            <div className="flex min-w-0 items-center gap-3">
              <span className="flex h-12 w-12 shrink-0 items-center justify-center rounded-2xl bg-[#ff5a0a] text-white"><Dumbbell className="h-7 w-7" /></span>
              <div className="min-w-0"><p className="text-xs font-black uppercase tracking-[0.18em] text-[#ff5a0a]">BestGymsMalta Staff</p><h1 className="truncate text-xl font-black tracking-tight sm:text-2xl">{user.displayName}</h1><p className="mt-0.5 text-xs font-semibold text-zinc-400"><MaltaClock /></p></div>
            </div>
            <div className="flex flex-wrap items-center justify-end gap-2">
              {queueCount > 0 && <button type="button" onClick={focusWaiting} className="rounded-full bg-[#ff5a0a] px-3 py-2 text-xs font-black text-white">{queueCount} WAITING</button>}
              <span className={`inline-flex items-center gap-2 rounded-full px-3 py-2 text-xs font-bold ${realtimeStatus === "connected" ? "bg-emerald-50 text-emerald-700" : "bg-zinc-100 text-zinc-600"}`}><span className={`h-2 w-2 rounded-full ${realtimeStatus === "connected" ? "bg-emerald-500" : "bg-zinc-400"}`} />{realtimeLabel}</span>
              <button type="button" onClick={() => void onLogout()} className="inline-flex items-center gap-2 rounded-xl border border-zinc-200 bg-white px-3 py-2 text-sm font-bold text-zinc-700 hover:bg-zinc-50"><LogOut className="h-4 w-4" /> Log Out</button>
            </div>
          </div>
        </header>

        <StaffHomeScanner user={user} />

        <section className="mt-5 grid grid-cols-2 gap-3 sm:grid-cols-4 xl:grid-cols-8">
          <Tile label="Members" icon={UsersRound} onClick={focusMembers} disabled={!can("members.view")} />
          <Tile label="New Member" icon={UserPlus} href="/staff/members/enroll?kind=new" disabled={!canCreateMembership} />
          <Tile label="Renew" icon={RefreshCw} href="/staff/members/enroll?kind=renewal" disabled={!canRenewMembership} />
          <Tile label="Waiting" icon={Bell} onClick={focusWaiting} badge={queueCount > 0 ? String(queueCount) : undefined} />
          <Tile label="Reception Tools" icon={Barcode} href="/staff/reception" disabled={!can("barcode.scan")} />
          <Tile label="Sundries" icon={Boxes} href="/staff/sundries" disabled={!can("orders.sundries.submit")} />
          <Tile label="Bar" icon={Beer} href="/staff/bar" disabled={!can("orders.bar.submit")} />
          {!user.isSuperAdmin && <Tile label="End of Day" icon={ClipboardList} href="/staff/end-of-day" disabled={!can("end_of_day.submit")} />}
          {punchClockEnabled && <Tile label="Punch Clock" icon={Clock3} onClick={() => void launchPunchClock()} disabled={punchLaunching} />}
          {user.isSuperAdmin && <Tile label="Super Admin" icon={LayoutDashboard} href="/staff/admin" />}
          {user.isSuperAdmin && <Tile label="Operations" icon={ClipboardList} href="/staff/operations" />}
          {user.isSuperAdmin && <Tile label="Membership Settings" icon={Settings2} href="/staff/membership-settings" />}
        </section>

        {punchLaunchError && <p role="alert" className="mt-3 rounded-xl bg-red-50 p-3 text-sm text-red-800">{punchLaunchError}</p>}
        {punchLaunchUri && <div role="status" className="mt-3 rounded-xl bg-white p-3 text-sm">
          If prompted, allow Windows to open BGM Punch Clock. If nothing opens, <a className="font-bold underline" href={punchLaunchUri}>open the installed kiosk</a> within 90 seconds, or click Punch Clock again. If Windows reports no application, ask the technician to install the local launcher.
          <button type="button" className="ml-3 font-bold underline" onClick={()=>setPunchLaunchUri("")}>Dismiss</button>
        </div>}
        {user.gymId === "bgm-talqroqq" && user.role === "gym_staff" && !user.isSuperAdmin && <R17TestLaunch key={user.id} />}
        <div className="mt-5"><StaffMembershipQueue refreshToken={queueRefreshToken} onCountChange={setQueueCount} compact /></div>

        {membersOpen && (
          <div className="mt-5">
            <div className="mb-3 flex justify-end"><button type="button" onClick={() => setMembersOpen(false)} className="inline-flex items-center gap-2 rounded-xl border border-zinc-200 bg-white px-3 py-2 text-sm font-bold text-zinc-600 shadow-sm hover:bg-zinc-50"><X className="h-4 w-4" /> Close Members</button></div>
            <StaffMemberBrowser focusToken={memberFocusToken} canRenew={canRenewMembership} />
          </div>
        )}
      </div>
    </main>
  );
}
