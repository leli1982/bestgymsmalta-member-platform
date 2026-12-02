"use client";
import {useEffect,useState} from "react";
import {signatureRequirements,type OnlinePrintSnapshot} from "@/lib/onlinePrintCore";
import {todayMaltaDate} from "@/lib/maltaDate";
import {UNDER16_SUPERVISION_CLAUSE} from "@/lib/guardianConsentPolicy";

type PrintResponse={printId:string;status:string;confirmedAt:string|null;snapshot:OnlinePrintSnapshot};
const endpoint="/api/system/online-onboarding/print";
const euro=(cents:number)=>(cents/100).toLocaleString("en-MT",{style:"currency",currency:"EUR"});
const date=(v:string)=>v.split("-").reverse().join("/");
const titles:Record<string,string>={gym_rules:"Gym rules",privacy:"Privacy declaration",health:"Health declaration",guardian:"Parent / legal guardian declaration"};
export default function OnlineMembershipPrint({printId}:{printId:string}){
 const [data,setData]=useState<PrintResponse|null>(null),[error,setError]=useState(""),[busy,setBusy]=useState(false),[loading,setLoading]=useState(true);
 const [signed,setSigned]=useState<number[]>([]),[guardians,setGuardians]=useState<number[]>([]),[paper,setPaper]=useState(false);
 const [loadedPhotos,setLoadedPhotos]=useState<number[]>([]);
 useEffect(()=>{let active=true;
  fetch(endpoint+"?printId="+encodeURIComponent(printId),{cache:"no-store",credentials:"same-origin"})
  .then(async r=>{const json=await r.json();if(!r.ok)throw new Error(json.error||"Print unavailable.");if(active)setData(json);})
  .catch(e=>{if(active)setError(e.message||"Print unavailable.");}).finally(()=>{if(active)setLoading(false);});
  return()=>{active=false;};
 },[printId]);
 if(loading)return <main className="p-6">Loading membership form…</main>;
 if(!data)return <main className="p-6 text-red-800" role="alert">{error||"Print unavailable."}</main>;
 const s=data.snapshot,required=signatureRequirements(s),current=s.startsOn===todayMaltaDate(),photosReady=s.participants.every(p=>loadedPhotos.includes(p.participantOrder));
 const canConfirm=current&&["printed","signed"].includes(data.status)&&paper&&photosReady&&
 required.applicantOrders.every(n=>signed.includes(n))&&required.guardianOrders.every(n=>guardians.includes(n));
 const toggle=(values:number[],n:number,checked:boolean)=>checked?Array.from(new Set([...values,n])):values.filter(v=>v!==n);
 async function confirm(){
  if(!canConfirm||busy||!data)return;
  setBusy(true);setError("");
  try{
   const r=await fetch(endpoint,{method:"POST",credentials:"same-origin",headers:{"Content-Type":"application/json"},
    body:JSON.stringify({action:"confirm",applicationId:s.applicationId,printId:data.printId,applicantOrders:signed,guardianOrders:guardians,signedPaperConfirmed:true})});
   const result=await r.json();if(!r.ok||result.ok!==true)throw new Error(result.error||"Could not confirm signatures.");
   // Reload the authoritative confirmation; do not infer a persisted timestamp.
   const reread=await fetch(endpoint+"?printId="+encodeURIComponent(printId),{cache:"no-store",credentials:"same-origin"});
   const fresh=await reread.json();if(!reread.ok||!fresh.confirmedAt)throw new Error("Confirmation not verified. Refresh before continuing.");
   setData(fresh);
  }catch(e){setError(e instanceof Error?e.message:"Could not confirm signatures.");}finally{setBusy(false);}
 }
 return <main className="min-h-screen bg-zinc-100 p-4 text-zinc-950">
 <style>{'@media print {@page{size:A4 portrait;margin:12mm}body{background:white!important}body *{visibility:hidden!important}#online-print-sheet,#online-print-sheet *{visibility:visible!important}#online-print-sheet{position:absolute;left:0;top:0;width:100%;margin:0!important;padding:0!important;box-shadow:none!important;border:0!important;font-size:10pt}.online-no-print{display:none!important}.online-keep{break-inside:avoid}.online-declaration{white-space:pre-wrap;overflow-wrap:anywhere}}'}</style>
 <div className="online-no-print mx-auto mb-4 max-w-3xl space-y-3 rounded-xl bg-white p-4">
 <a href="/staff/online-memberships" className="text-sm font-bold underline">← Online memberships</a>
 <h1 className="text-xl font-black">Print & confirm signatures</h1>
 <p className="text-sm">This is an online membership agreement, not a payment receipt. Print, obtain all signatures and retain the signed document according to the gym's procedure.</p>
 {!current&&<p role="alert" className="rounded-lg bg-amber-50 p-3 font-bold">This form is dated {date(s.startsOn)}. Return to the waiting list and issue a new form for today before activation.</p>}
 {error&&<p role="alert" className="rounded-lg bg-red-50 p-3 text-red-800">{error}</p>}
 <button type="button" disabled={!photosReady||busy} onClick={()=>window.print()} className="rounded-lg bg-[#ffb400] px-4 py-3 font-black disabled:opacity-50">Print membership form</button>
 {!photosReady&&<p className="text-sm">Waiting for official photos. If a photo cannot load, resolve it before printing.</p>}
 {data.confirmedAt&&current?<p className="rounded-lg bg-emerald-50 p-3 font-bold text-emerald-900">Signatures confirmed. Membership has not been activated.</p>:
 <fieldset disabled={!current||busy||!["printed","signed"].includes(data.status)} className="space-y-2 border-t pt-3">
 {s.participants.map(p=><div key={p.participantOrder} className="space-y-2">
 <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={signed.includes(p.participantOrder)} onChange={e=>setSigned(v=>toggle(v,p.participantOrder,e.target.checked))}/>{p.person.firstName} {p.person.lastName} signed the printed form.</label>
 {p.guardianRequired&&<label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={guardians.includes(p.participantOrder)} onChange={e=>setGuardians(v=>toggle(v,p.participantOrder,e.target.checked))}/>Parent / legal guardian co-signed for {p.person.firstName} {p.person.lastName}.</label>}
 </div>)}
 <label className="flex items-start gap-2 text-sm font-bold"><input type="checkbox" checked={paper} onChange={e=>setPaper(e.target.checked)}/>I checked the original signed paper and all required signatures against this exact print reference.</label>
 <button type="button" disabled={!canConfirm||busy} onClick={()=>void confirm()} className="rounded-lg bg-zinc-900 px-4 py-3 font-bold text-white disabled:opacity-50">{busy?"Confirming…":"Confirm signatures"}</button>
 </fieldset>}
 </div>
 <article id="online-print-sheet" className="mx-auto max-w-[190mm] space-y-4 border border-zinc-300 bg-white p-6 shadow-sm">
 <header className="online-keep border-b-2 border-zinc-900 pb-3"><p className="text-xs font-black tracking-wide">BESTGYMSMALTA</p><h2 className="text-xl font-black">Online membership agreement</h2><p className="font-bold">Previously paid online — €0.00 to collect</p><p className="mt-1 break-all text-xs">Print reference: {data.printId}</p></header>
 <section className="online-keep grid grid-cols-2 gap-2 text-sm">
 {([["Original order","#"+s.orderReference+"-"+String(s.slotNumber).padStart(2,"0")],["Enrollment gym",s.gymName],["Membership",s.membershipType],["Duration",s.durationKey.replaceAll("_"," ")],["Access",s.accessScope.replaceAll("_"," ")],["Start date",date(s.startsOn)],["Expiry date",date(s.expiresOn)],["Previously paid",euro(s.historicalPaidCents)],["Reception payment due","€0.00"],["Prepared by",s.issuedBy]] as const).map(([k,v])=><div key={k}><span className="font-bold">{k}: </span>{v}</div>)}
 </section>
 {s.participants.map(p=><section key={p.participantOrder} className="online-keep border-t pt-3 text-sm">
 <div className="flex gap-4"><div className="min-w-0 flex-1"><h3 className="font-black">Applicant {p.participantOrder}: {p.person.firstName} {p.person.lastName}</h3>
 <dl className="mt-2 grid grid-cols-2 gap-1">{[["ID / passport",p.person.idNumber],["Date of birth",date(p.person.dateOfBirth)],["Address",[p.person.addressLine1,p.person.addressLine2,p.person.town,p.person.postcode].filter(Boolean).join(", ")],["Mobile",p.person.phone],["Email",p.person.email],["Emergency contact",p.person.nextOfKin],["Candidate physical card",p.review.barcode],["Member number","Assigned on final activation"]].map(([k,v])=><div key={k} className="break-words"><dt className="text-xs font-bold">{k}</dt><dd>{v||"—"}</dd></div>)}</dl></div>
 <img alt={"Official photo of applicant "+p.participantOrder} src={endpoint+"?printId="+encodeURIComponent(printId)+"&photo="+p.participantOrder} onLoad={()=>setLoadedPhotos(v=>Array.from(new Set([...v,p.participantOrder])))} onError={()=>setError("Official photo unavailable. Resolve it before printing.")} className="h-24 w-24 rounded-md object-cover"/>
 </div>
 {p.guardianRequired&&<div className="mt-2 text-xs"><p className="font-bold">Parent / legal guardian</p><p>{p.person.guardian?.fullName} · {p.person.guardian?.relationship} · ID {p.person.guardian?.idNumber}</p><p>{p.person.guardian?.address} · {p.person.guardian?.mobile} · {p.person.guardian?.email}</p></div>}
 {p.supervisionRequired&&<p className="mt-2 font-semibold">{UNDER16_SUPERVISION_CLAUSE}</p>}
 </section>)}
 {["gym_rules","privacy","health","guardian"].map(key=>s.declarations[key]?<section key={key} className="border-t pt-3"><h3 className="mb-1 font-black">{titles[key]}</h3><div className="online-declaration whitespace-pre-wrap text-xs leading-relaxed">{s.declarations[key].body}</div></section>:null)}
 <section className="online-keep border-t pt-4 text-sm"><p>I confirm the details and declarations printed above. This agreement takes effect only after final reception activation on the stated start date.</p>
 {s.participants.map(p=><div key={p.participantOrder} className="mt-8 space-y-7"><p>Applicant {p.participantOrder} signature: ______________________________</p>{p.guardianRequired&&<p>Parent / legal guardian signature: ______________________________</p>}</div>)}
 <p className="mt-8">Reception staff signature: ______________________________</p><p className="mt-3">Date: {date(s.startsOn)}</p></section>
 </article></main>;
}
