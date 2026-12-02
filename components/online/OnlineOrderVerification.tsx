"use client";
import {useState} from "react";
import {onlineDurations,type OnlineType,type OnlineDuration,type OnlineScope} from "@/lib/onlineIntakeCore";
import {euroInputToCents} from "@/lib/onlineVerificationCore";
type Gym={id:string;name:string};
type DraftItem={membership_type:OnlineType;duration_key:OnlineDuration;access_scope:OnlineScope;access_gym_id:string|null;amount:string};
type Request={applicationId:string;orderReference:string;gymId:string;membershipType:string;durationKey:string;accessScope:string;revision:number};
const blank=():DraftItem=>({membership_type:"single",duration_key:"3_months",access_scope:"network",access_gym_id:null,amount:""});
const field="mt-1 w-full rounded-lg border border-zinc-300 bg-white p-2 text-sm";
export default function OnlineOrderVerification({item,gyms,onDone,onClose}:{item:Request;gyms:Gym[];onDone:()=>void;onClose:()=>void}){
 const [reference,setReference]=useState(""),[total,setTotal]=useState(""),[rows,setRows]=useState<DraftItem[]>([blank()]),[confirmed,setConfirmed]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState("");
 const change=(index:number,patch:Partial<DraftItem>)=>{setRows(r=>r.map((v,i)=>i===index?{...v,...patch}:v));setConfirmed(false);};
 async function verify(e:React.FormEvent<HTMLFormElement>){
  e.preventDefault();if(busy||!confirmed)return;setBusy(true);setError("");
  try{
   const items=rows.map(({amount,...v})=>({...v,paid_cents:euroInputToCents(amount)}));
   const membershipTotalCents=euroInputToCents(total);
   if(items.reduce((sum,v)=>sum+v.paid_cents,0)!==membershipTotalCents)throw new Error("The historical membership subtotal must equal all listed amounts.");
   const response=await fetch("/api/system/online-onboarding/verify",{method:"POST",credentials:"same-origin",headers:{"Content-Type":"application/json"},body:JSON.stringify({applicationId:item.applicationId,revision:item.revision,orderReference:reference,originalPaidConfirmationChecked:confirmed,items,membershipTotalCents})});
   const data=await response.json();if(!response.ok||data.ok!==true)throw new Error(data.error||"Could not verify order.");
   onDone();
  }catch(e){setError(e instanceof Error?e.message:"Could not verify order.");}finally{setBusy(false);}
 }
 return <form onSubmit={verify} className="mt-4 space-y-4 rounded-xl border border-zinc-300 bg-zinc-50 p-4">
 <h3 className="font-black">Verify original WooCommerce order</h3>
 <p className="text-sm">Inspect the customer's original paid confirmation. Enter all purchased membership items in their original order, including repeated quantities. One Couples item covers two applicants. Use historical amounts after discounts, excluding unrelated products. If the confirmation is unclear, stop and refer to Super Admin.</p>
 <p className="text-sm font-bold">Application requests: {item.membershipType} · {item.durationKey.replaceAll("_"," ")} · {item.accessScope.replaceAll("_"," ")}</p>
 {error&&<p role="alert" className="rounded-lg bg-red-50 p-3 text-red-800">{error}</p>}
 <fieldset disabled={busy} className="space-y-4">
 <label className="block text-sm font-bold">Reference from original confirmation<input required value={reference} maxLength={32} onChange={e=>{setReference(e.target.value);setConfirmed(false);}} className={field}/></label>
 {rows.map((row,index)=><section key={index} className="space-y-2 rounded-xl border border-zinc-200 bg-white p-3">
 <div className="flex items-center justify-between"><h4 className="text-sm font-bold">Purchased membership {index+1}</h4>{rows.length>1&&<button type="button" className="text-sm font-bold text-red-800" onClick={()=>{setRows(r=>r.filter((_,i)=>i!==index));setConfirmed(false);}}>Remove</button>}</div>
 <div className="grid gap-3 sm:grid-cols-2">
 <label className="text-sm font-semibold">Type<select value={row.membership_type} className={field} onChange={e=>{const type=e.target.value as OnlineType;change(index,{membership_type:type,duration_key:onlineDurations(type).includes(row.duration_key)?row.duration_key:"3_months"});}}><option value="single">Regular</option><option value="student">Student</option><option value="couples">Couples (two applicants)</option></select></label>
 <label className="text-sm font-semibold">Duration<select value={row.duration_key} className={field} onChange={e=>change(index,{duration_key:e.target.value as OnlineDuration})}>{onlineDurations(row.membership_type).map(d=><option key={d} value={d}>{d.replaceAll("_"," ")}</option>)}</select></label>
 <label className="text-sm font-semibold">Purchased access<select value={row.access_scope} className={field} onChange={e=>{const scope=e.target.value as OnlineScope;change(index,{access_scope:scope,access_gym_id:scope==="network"?null:scope==="neptunes_only"?"bgm-neptunes":""});}}><option value="network">Full network</option><option value="single_gym">Single gym</option><option value="neptunes_only">Neptunes only</option></select></label>
 {row.access_scope==="single_gym"&&<label className="text-sm font-semibold">Access gym<select required value={row.access_gym_id||""} className={field} onChange={e=>change(index,{access_gym_id:e.target.value})}><option value="">Select gym</option>{gyms.map(g=><option key={g.id} value={g.id}>{g.name}</option>)}</select></label>}
 <label className="text-sm font-semibold">Previously paid (€)<input required inputMode="decimal" maxLength={10} value={row.amount} onChange={e=>change(index,{amount:e.target.value})} className={field}/></label>
 </div></section>)}
 <button type="button" disabled={rows.length>=100} className="rounded-lg border border-zinc-400 bg-white px-3 py-2 text-sm font-bold disabled:opacity-50" onClick={()=>{setRows(r=>[...r,blank()]);setConfirmed(false);}}>+ Add another purchased membership</button>
 <label className="block text-sm font-bold">Total membership value previously paid (€)<input required inputMode="decimal" maxLength={12} value={total} onChange={e=>{setTotal(e.target.value);setConfirmed(false);}} className={field}/></label>
 <label className="flex items-start gap-2 text-sm"><input required type="checkbox" checked={confirmed} onChange={e=>setConfirmed(e.target.checked)}/>I checked the original paid order confirmation, purchase reference, full membership quantities, types, durations, access and historical amounts. This is not a new payment.</label>
 <div className="rounded-lg bg-zinc-200 p-3 font-black">Amount to collect at reception: €0.00</div>
 <div className="flex flex-wrap gap-2"><button disabled={busy||!confirmed} className="rounded-lg bg-[#ffb400] px-4 py-3 font-black disabled:opacity-50">{busy?"Verifying…":"Verify purchase & reserve membership"}</button><button type="button" onClick={onClose} className="rounded-lg border border-zinc-300 bg-white px-4 py-3 font-bold">Cancel</button></div>
 </fieldset></form>;
}
