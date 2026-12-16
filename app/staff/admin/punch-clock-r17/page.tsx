"use client";

import { useState } from "react";

type Data = Record<string, unknown>;
type Terminal = {terminal_id:string;name:string;enabled:boolean;verified:boolean;revoked:boolean};
type Employee = {id:string;label:string;active:boolean};
const API = "/api/staff-hu20/r17-test";
export default function R17TestPage() {
  const [inventory,setInventory] = useState<{globalEnabled:boolean;terminals:Terminal[];employees:Employee[]}|null>(null);
  const [name,setName] = useState("R17 TEST CP Laptop");
  const [registration,setRegistration] = useState<{terminalId:string;terminalSecret:string}|null>(null);
  const [busy,setBusy] = useState(false);
  const [message,setMessage] = useState("");
  async function call(operation:string, args:Data={}) {
    const response = await fetch(API,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({operation,...args}),cache:"no-store"});
    const result = await response.json();
    if (!response.ok || result.ok !== true || result.mode !== "synthetic-test") throw new Error("TEST request not confirmed. Check your Super Admin login and TEST environment.");
    return result;
  }
  async function refresh() {
    const result = await call("inventory");
    setInventory({globalEnabled:result.globalEnabled,terminals:result.terminals,employees:result.employees});
  }
  async function run(action:()=>Promise<void>) {
    if (busy) return;
    setBusy(true);setMessage("");
    try { await action(); } catch {setMessage("TEST operation not confirmed. Do not retry an uncertain registration; refresh the inventory first.");}
    finally {setBusy(false);}
  }
  return <main className="bgm-admin-light min-h-screen bg-zinc-100 p-6 text-zinc-900">
    <div className="mx-auto max-w-3xl space-y-5">
      <a href="/staff/admin" className="text-sm font-bold text-orange-700">Back to Super Admin</a>
      <header className="rounded-2xl bg-white p-6">
        <p className="text-xs font-black uppercase tracking-wide text-orange-700">TEST ONLY · R17</p>
        <h1 className="mt-2 text-2xl font-black">Punch Clock integration</h1>
        <p className="mt-2 text-sm">Synthetic records only. Physical fingerprint capture is not supported on this page. Production release remains locked.</p>
        <button disabled={busy} onClick={()=>void run(refresh)} className="mt-4 rounded-lg bg-[#ffb400] px-4 py-2 font-bold disabled:opacity-50">Load TEST inventory</button>
        {message&&<p role="alert" className="mt-3 text-sm font-bold">{message}</p>}
      </header>
      {inventory&&<>
        <section className="rounded-2xl bg-white p-5 space-y-3">
          <h2 className="font-black">TEST state: {inventory.globalEnabled?"ON":"OFF"}</h2>
          <p className="text-sm">Only Tal-Qroqq R17 terminal registration is available. Registering a terminal never enables attendance.</p>
          <label className="block text-sm font-bold">Terminal name<input value={name} onChange={e=>setName(e.target.value)} maxLength={70} className="mt-1 block w-full rounded-lg border p-2"/></label>
          <button disabled={busy||registration!==null} onClick={()=>void run(async()=>{const r=await call("register",{name});setRegistration({terminalId:r.terminalId,terminalSecret:r.terminalSecret});await refresh();})} className="rounded-lg bg-[#ffb400] px-4 py-2 font-bold disabled:opacity-50">Register disabled TEST terminal</button>
          {registration&&<div className="rounded-lg border p-4 space-y-2">
            <p className="font-bold">One-time credentials. Enter directly in the reviewed TEST installer only. Do not send them in chat, reports or screenshots.</p>
            <label className="block text-xs font-bold">Terminal ID<input readOnly value={registration.terminalId} className="block w-full rounded border p-2 font-mono text-sm"/></label>
            <label className="block text-xs font-bold">Terminal secret<input readOnly type="password" value={registration.terminalSecret} className="block w-full rounded border p-2 font-mono text-sm"/></label>
            <button type="button" onClick={()=>void navigator.clipboard.writeText(registration.terminalSecret).catch(()=>setMessage("Clipboard unavailable."))} className="rounded border px-3 py-2 text-sm">Copy secret</button>
            <button type="button" onClick={()=>setRegistration(null)} className="ml-2 rounded border px-3 py-2 text-sm">Clear credentials</button>
          </div>}
        </section>
        <section className="rounded-2xl bg-white p-5 space-y-3">
          <h2 className="font-black">R17 TEST terminals</h2>
          {inventory.terminals.length===0&&<p className="text-sm">No R17 terminals registered.</p>}
          {inventory.terminals.map(t=><div key={t.terminal_id} className="flex flex-wrap items-center justify-between gap-2 border-b pb-3">
            <div><p className="font-bold">{t.name}</p><p className="text-xs text-zinc-600">{t.revoked?"Revoked":t.verified?"Verified":"Awaiting verification"} · {t.enabled?"Enabled":"Disabled"}</p></div>
            {!t.revoked&&<button disabled={busy} onClick={()=>{if(window.confirm("Permanently revoke this R17 TEST terminal?"))void run(async()=>{await call("revoke",{terminalId:t.terminal_id});await refresh();});}} className="rounded-lg border px-3 py-2 text-sm">Revoke</button>}
          </div>)}
        </section>
        <section className="rounded-2xl bg-white p-5 space-y-2">
          <h2 className="font-black">Allowlisted test employees</h2>
          {inventory.employees.map(e=><p key={e.id} className="text-sm">{e.label}{!e.active?" (inactive)":""}</p>)}
          <p className="text-xs text-zinc-600">Existing legacy fingerprint credentials are excluded from R17 synthetic enrollment.</p>
        </section>
        <button disabled={busy} onClick={()=>void run(async()=>{await call("stop",{scope:"global",target:"global",reason:"R17 TEST operator emergency stop"});await refresh();})} className="rounded-lg border border-red-700 px-4 py-2 font-bold text-red-700">Stop R17 TEST globally</button>
      </>}
    </div>
  </main>;
}
