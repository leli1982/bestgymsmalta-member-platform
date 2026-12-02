"use client";
import { useEffect,useState,useCallback } from "react";
import OnlineOrderVerification from "@/components/online/OnlineOrderVerification";
import OnlineReceptionPreparation from "@/components/online/OnlineReceptionPreparation";
type Item={applicationId:string;orderReference:string;gymId:string;membershipType:string;durationKey:string;accessScope:string;names:string[];status:string;submittedAt:string;amountToCollectCents:0;revision:number};
export default function OnlineWaitingList(){
 const [items,setItems]=useState<Item[]>([]),[loading,setLoading]=useState(true),[error,setError]=useState("");
 const [canVerify,setCanVerify]=useState(false),[gyms,setGyms]=useState<{id:string;name:string}[]>([]),[selected,setSelected]=useState<string|null>(null),[message,setMessage]=useState("");
 const [issuing,setIssuing]=useState<string|null>(null);
 async function issuePrint(item:Item){
  if(issuing)return;setIssuing(item.applicationId);setError("");
  try{const r=await fetch("/api/system/online-onboarding/print",{method:"POST",credentials:"same-origin",headers:{"Content-Type":"application/json"},body:JSON.stringify({action:"issue",applicationId:item.applicationId,revision:item.revision})});const data=await r.json();if(!r.ok||data.ok!==true)throw new Error(data.error||"Could not issue print.");window.location.assign("/staff/online-memberships/print/"+encodeURIComponent(data.printId));}catch(e){setError(e instanceof Error?e.message:"Could not issue print.");}finally{setIssuing(null);}
 }
 const load=useCallback(async()=>{setLoading(true);setError("");try{const r=await fetch("/api/system/online-onboarding/queue",{cache:"no-store",credentials:"same-origin"});const data=await r.json();if(!r.ok)throw new Error(data.error||"Could not load online waiting list.");setItems(data.items||[]);setCanVerify(data.canVerify===true);setGyms(data.gyms||[]);}catch(e){setItems([]);setCanVerify(false);setError(e instanceof Error?e.message:"Could not load online waiting list.");}finally{setLoading(false);}},[]);
 useEffect(()=>{void load();},[load]);
 return <main className="min-h-screen bg-zinc-100 p-4 text-zinc-950 sm:p-8"><div className="mx-auto max-w-5xl space-y-4">
 <header className="flex flex-wrap items-center justify-between gap-3 rounded-3xl bg-white p-5"><div><p className="text-xs font-bold uppercase text-zinc-500">Previously paid online</p><h1 className="text-2xl font-black">Online memberships</h1><p className="mt-2 text-sm text-zinc-600">Separate from reception memberships. No payment is collected.</p></div><button disabled={loading} onClick={()=>void load()} className="rounded-xl bg-[#ffb400] px-4 py-2 font-black disabled:opacity-50">Refresh</button></header>
 {message&&<p role="status" className="rounded-xl bg-emerald-50 p-3 font-bold text-emerald-900">{message}</p>}
 {error&&<p role="alert" className="rounded-xl bg-red-50 p-3 text-red-800">{error}</p>}{loading&&<p role="status">Loading online applications…</p>}
 {!loading&&!error&&!items.length&&<p className="rounded-xl bg-white p-4">No open online applications.</p>}
 {!error&&items.map(item=><article key={item.applicationId} className="rounded-2xl border border-zinc-200 bg-white p-4"><div className="flex flex-wrap justify-between gap-2"><div><h2 className="font-black">{item.names.join(" & ")||"Applicant"}</h2><p className="text-sm">Order #{item.orderReference} · {item.gymId}</p><p className="text-sm capitalize">{item.membershipType} · {item.durationKey.replaceAll("_"," ")} · {item.accessScope.replaceAll("_"," ")}</p><p className="mt-1 text-xs text-zinc-500">{new Date(item.submittedAt).toLocaleString("en-GB",{timeZone:"Europe/Malta"})}</p></div><div className="text-right"><p className="text-sm font-black uppercase">{item.status}</p><p className="mt-1 font-black">€0.00 to collect</p></div></div>
 {canVerify&&item.status==="submitted"&&selected!==item.applicationId&&<button type="button" className="mt-3 rounded-lg bg-[#ffb400] px-4 py-2 font-black" onClick={()=>{setSelected(item.applicationId);setMessage("");}}>Verify purchase</button>}
 {canVerify&&selected===item.applicationId&&item.status==="submitted"&&<OnlineOrderVerification key={item.applicationId} item={item} gyms={gyms} onClose={()=>setSelected(null)} onDone={()=>{setSelected(null);setMessage("Purchase verified and membership reserved. No payment recorded.");void load();}}/>}
 {canVerify&&item.status==="verified"&&selected!==item.applicationId&&<button type="button" className="mt-3 rounded-lg bg-[#ffb400] px-4 py-2 font-black" onClick={()=>{setSelected(item.applicationId);setMessage("");}}>Review & prepare membership</button>}
 {canVerify&&item.status==="verified"&&selected===item.applicationId&&<OnlineReceptionPreparation key={item.applicationId} applicationId={item.applicationId} onClose={()=>setSelected(null)} onDone={()=>{setSelected(null);setMessage("Reception preparation saved. Membership not activated; no payment recorded.");void load();}}/>}
 {canVerify&&["prepared","printed","signed"].includes(item.status)&&<button type="button" disabled={!!issuing} onClick={()=>void issuePrint(item)} className="mt-3 rounded-lg bg-[#ffb400] px-4 py-2 font-black disabled:opacity-50">{issuing===item.applicationId?"Preparing form…":item.status==="prepared"?"Print membership form":"Open / reprint current form"}</button>}
 {item.status==="signed"&&<p className="mt-3 text-sm font-semibold">Signed — awaiting final activation.</p>}
 </article>)}
 {!loading&&!error&&items.length===100&&<p className="text-sm">Showing the first 100 open applications.</p>}
 <p className="text-sm text-zinc-500">Print and signature confirmation do not activate the membership or collect payment. Final activation remains locked.</p></div></main>;
}
