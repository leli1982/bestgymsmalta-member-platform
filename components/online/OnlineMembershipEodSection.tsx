"use client";
import {useEffect,useState} from "react";
import type {onlineCompletionSection} from "@/lib/onlineOnboardingCore";
type Section=ReturnType<typeof onlineCompletionSection>;
const euro=(cents:number)=>(cents/100).toLocaleString("en-MT",{style:"currency",currency:"EUR"});
export default function OnlineMembershipEodSection({reportId}:{reportId:string}){
 const [section,setSection]=useState<Section|null>(null),[error,setError]=useState(""),[loading,setLoading]=useState(true);
 useEffect(()=>{
  let active=true;setSection(null);setError("");setLoading(true);
  fetch("/api/system/online-onboarding/end-of-day?reportId="+encodeURIComponent(reportId),{cache:"no-store",credentials:"same-origin"})
  .then(async r=>{const data=await r.json();if(!r.ok||!data.section||data.reportId!==reportId)throw new Error(data.error||"Online membership section unavailable.");if(active)setSection(data.section);})
  .catch(e=>{if(active)setError(e.message||"Online membership section unavailable.");})
  .finally(()=>{if(active)setLoading(false);});
  return()=>{active=false;};
 },[reportId]);
 return <section className="space-y-3 rounded-xl border border-zinc-300 bg-white p-4 text-zinc-950">
 <h2 className="font-black uppercase">Online memberships completed — previously paid</h2>
 <p className="text-sm">For information only. Excluded from cash, card, other payments, vouchers and closing totals.</p>
 {loading&&<p role="status" className="text-sm">Loading online membership section…</p>}
 {error&&<p role="alert" className="text-sm font-bold text-red-800">{error}</p>}
 {section&&<>{section.items.length?<div className="overflow-x-auto"><table className="w-full border-collapse text-left text-xs"><thead><tr className="border-b"><th className="p-2">Order / redemption</th><th className="p-2">Membership</th><th className="p-2">Applicants</th><th className="p-2 text-right">Previously paid</th></tr></thead><tbody>{section.items.map(i=><tr key={i.entitlementId} className="border-b" style={{breakInside:"avoid"}}><td className="p-2">{i.redemptionReference}</td><td className="p-2 capitalize">{i.membershipType} · {i.durationKey.replaceAll("_"," ")}</td><td className="p-2">{i.participantCount}</td><td className="p-2 text-right">{euro(i.historicalPaidCents)}</td></tr>)}</tbody></table></div>:<p className="text-sm">No completed online memberships in this shift.</p>}
 <dl className="space-y-1 text-sm"><div className="flex justify-between"><dt>Completed memberships</dt><dd>{section.completedCount}</dd></div><div className="flex justify-between"><dt>Applicants</dt><dd>{section.participantCount}</dd></div><div className="flex justify-between font-bold"><dt>Previously paid online (informational)</dt><dd>{euro(section.historicalPaidCents)}</dd></div><div className="flex justify-between border-t pt-2 font-black"><dt>Contribution to reception takings</dt><dd>€0.00</dd></div></dl></>}
 </section>;
}
