"use client";
import { useEffect,useState } from "react";
import { onlineDurations, type OnlineType,type OnlineDuration,type OnlineScope } from "@/lib/onlineIntakeCore";
import type { RegistrationParticipant,GuardianDetails } from "@/lib/membershipRegistrationTypes";
import { isUnder18On } from "@/lib/membershipRegistrationCore";

type Gym={id:string;name:string;single_gym_pricing_enabled:boolean};
type Declaration={id:string;content_key:string;body:string};
type Config={gyms:Gym[];declarations:Declaration[]};
const initialPerson=():RegistrationParticipant=>({firstName:"",lastName:"",idNumber:"",dateOfBirth:"",addressLine1:"",addressLine2:"",town:"",postcode:"",phone:"",email:"",nextOfKin:""});
const initialGuardian=():GuardianDetails=>({fullName:"",idNumber:"",relationship:"",mobile:"",email:"",address:""});
const fields:[Exclude<keyof RegistrationParticipant,"guardian">,string,string?][]=[
 ["firstName","First name"],["lastName","Last name"],["idNumber","ID / passport number"],["dateOfBirth","Date of birth","date"],
 ["addressLine1","Address"],["addressLine2","Address line 2 (optional)"],["town","Town / locality"],["postcode","Postcode (optional)"],
 ["phone","Mobile number","tel"],["email","Email","email"],["nextOfKin","Emergency contact / next of kin"],
];
const guardianFields:[keyof GuardianDetails,string,string?][]=[["fullName","Full name"],["idNumber","ID / passport number"],["relationship","Relationship"],["mobile","Mobile","tel"],["email","Email","email"],["address","Address"]];
const durationLabels:Record<OnlineDuration,string>={"1_session":"1 session","1_week":"1 week","2_weeks":"2 weeks","1_month":"1 month","3_months":"3 months","6_months":"6 months","1_year":"1 year"};
const inputClass="mt-1 w-full rounded-xl border border-zinc-300 bg-white px-3 py-2.5 text-base";
function maltaToday(){return new Intl.DateTimeFormat("en-CA",{timeZone:"Europe/Malta",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date());}
function under18(person:RegistrationParticipant){try{return isUnder18On(person.dateOfBirth,maltaToday());}catch{return false;}}
export default function OnlineEnrollmentForm(){
 const [config,setConfig]=useState<Config|null>(null);
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState("");
 const [busy,setBusy]=useState(false);
 const [reference,setReference]=useState("");
 const [gym,setGym]=useState("");
 const [type,setType]=useState<OnlineType>("single");
 const [duration,setDuration]=useState<OnlineDuration>("3_months");
 const [scope,setScope]=useState<OnlineScope>("network");
 const [people,setPeople]=useState<RegistrationParticipant[]>([initialPerson()]);
 const [acceptances,setAcceptances]=useState<Record<string,boolean>[]>([{}]);
 const [documents,setDocuments]=useState(false);
 const [newMember,setNewMember]=useState(false);
 const [guardianAck,setGuardianAck]=useState(false);
 const [submitted,setSubmitted]=useState<{gymName:string;applicationId:string}|null>(null);
 useEffect(()=>{let active=true;fetch("/api/public/online-onboarding/config",{cache:"no-store"})
 .then(async r=>{const data=await r.json();if(!r.ok)throw new Error(data.error||"Online onboarding unavailable.");if(active)setConfig(data);})
 .catch(e=>{if(active)setError(e.message||"Online onboarding unavailable.");})
 .finally(()=>{if(active)setLoading(false);});return()=>{active=false;};},[]);
 const selectedGym=config?.gyms.find(g=>g.id===gym);
 const minor=people.some(under18);
 function changeType(next:OnlineType){
  setType(next);if(!onlineDurations(next).includes(duration))setDuration("3_months");
  setPeople(p=>next==="couples"?[p[0],p[1]||initialPerson()]:[p[0]]);
  setAcceptances(a=>next==="couples"?[a[0],{}]:[a[0]]);
  setGuardianAck(false);
 }
 function changePerson(index:number,key:Exclude<keyof RegistrationParticipant,"guardian">,value:string){
  setPeople(p=>p.map((a,i)=>i===index?{...a,[key]:value}:a));
  if(key==="dateOfBirth")setGuardianAck(false);
 }
 async function submit(event:React.FormEvent<HTMLFormElement>){
  event.preventDefault();if(busy||!config||!selectedGym)return;setBusy(true);setError("");
  try{
   const response=await fetch("/api/public/online-onboarding/submit",{method:"POST",headers:{"Content-Type":"application/json"},
    body:JSON.stringify({orderReference:reference,enrollmentGymId:gym,membershipType:type,durationKey:duration,accessScope:scope,
     participants:people,acceptances,documentReadinessAcknowledged:documents,newMembershipAcknowledged:newMember,
     guardianAcknowledged:guardianAck,declarationVersions:Object.fromEntries(config.declarations.map(d=>[d.content_key,d.id]))})});
   const data=await response.json();if(!response.ok||data.ok!==true)throw new Error(data.error||"Could not submit application.");
   setSubmitted({gymName:selectedGym.name,applicationId:data.applicationId});
   setPeople([initialPerson()]);setReference("");setAcceptances([{}]);
  }catch(e){setError(e instanceof Error?e.message:"Could not submit application.");}
  finally{setBusy(false);}
 }
 return <main className="min-h-screen bg-zinc-100 px-4 py-8 text-zinc-950">
 <div className="mx-auto max-w-3xl space-y-5">
 <header className="rounded-3xl bg-zinc-950 p-6 text-white"><p className="text-sm font-bold text-[#ffb400]">BESTGYMSMALTA</p><h1 className="mt-2 text-3xl font-black">Start your onboarding</h1><p className="mt-2 text-sm text-zinc-300">For memberships already purchased online. No payment is collected here.</p></header>
 {loading&&<p role="status">Loading onboarding…</p>}
 {error&&<p role="alert" className="rounded-xl bg-red-50 p-4 text-red-800">{error}</p>}
 {submitted?<section className="rounded-3xl bg-white p-6"><h2 className="text-xl font-black">Application submitted</h2><p className="mt-3">Visit {submitted.gymName} with your original purchase confirmation, ID and any required supporting documents. Reception will verify your purchase, take your official photo, assign your card and complete your membership.</p><p className="mt-2 font-semibold">Your membership has not started yet.</p><p className="mt-3 break-all text-xs">Application reference: {submitted.applicationId}</p></section>
 :config&&<form onSubmit={submit} className="space-y-5">
 <fieldset disabled={busy} className="space-y-5">
 <section className="space-y-3 rounded-3xl bg-white p-5"><h2 className="text-xl font-black">Your purchase</h2>
 <label className="block font-semibold">WooCommerce order reference<input required maxLength={32} value={reference} onChange={e=>setReference(e.target.value)} className={inputClass}/></label>
 <label className="block font-semibold">Gym where you will complete enrollment<select required value={gym} onChange={e=>{setGym(e.target.value);setScope("network");}} className={inputClass}><option value="">Select a gym</option>{config.gyms.map(g=><option key={g.id} value={g.id}>{g.name}</option>)}</select></label>
 <label className="block font-semibold">Purchased membership<select value={type} onChange={e=>changeType(e.target.value as OnlineType)} className={inputClass}><option value="single">Regular</option><option value="student">Student</option><option value="couples">Couples</option></select></label>
 <label className="block font-semibold">Purchased duration<select value={duration} onChange={e=>setDuration(e.target.value as OnlineDuration)} className={inputClass}>{onlineDurations(type).map(d=><option key={d} value={d}>{durationLabels[d]}</option>)}</select></label>
 <label className="block font-semibold">Purchased gym access<select value={scope} onChange={e=>setScope(e.target.value as OnlineScope)} className={inputClass}><option value="network">Full network</option>{selectedGym?.single_gym_pricing_enabled&&<option value="single_gym">Selected gym only</option>}{gym==="bgm-neptunes"&&<option value="neptunes_only">Neptunes only (legacy)</option>}</select></label>
 <p className="text-sm text-zinc-600">Enter the details exactly as shown in your purchase confirmation. Reception will verify them. Choose a separate application for each purchased membership, except Couples, which includes both applicants.</p></section>
 {people.map((person,index)=><section key={index} className="rounded-3xl bg-white p-5"><h2 className="text-xl font-black">Applicant {index+1}</h2><div className="mt-3 grid gap-3 sm:grid-cols-2">
 {fields.filter(([key])=>!(type==="couples"&&index===1&&["addressLine1","addressLine2","town","postcode"].includes(key))).map(([key,label,kind])=><label key={key} className="block text-sm font-semibold">{label}<input required={!["addressLine2","postcode"].includes(key)} type={kind||"text"} value={person[key]} onChange={e=>changePerson(index,key,e.target.value)} maxLength={key==="email"?254:200} className={inputClass}/></label>)}
 </div>{type==="couples"&&index===1&&<p className="mt-3 text-sm">The shared address of applicant 1 will be used for both applicants.</p>}
 {under18(person)&&<div className="mt-5 space-y-3 rounded-xl border border-amber-300 p-4"><h3 className="font-black">Parent / legal guardian</h3><p className="text-sm">Your guardian must attend reception and sign. Under-16 members must be supervised.</p>
 {guardianFields.map(([key,label,kind])=><label key={key} className="block text-sm font-semibold">{label}<input required type={kind||"text"} value={person.guardian?.[key]||""} onChange={e=>setPeople(p=>p.map((a,i)=>i===index?{...a,guardian:{...(a.guardian||initialGuardian()),[key]:e.target.value}}:a))} className={inputClass}/></label>)}</div>}</section>)}
 <section className="space-y-4 rounded-3xl bg-white p-5"><h2 className="text-xl font-black">Declarations</h2>
 {config.declarations.filter(d=>d.content_key!=="guardian"||minor).map(d=><div key={d.id} className="space-y-2 border-b border-zinc-200 pb-4"><h3 className="font-bold capitalize">{d.content_key.replaceAll("_"," ")}</h3><div className="max-h-64 overflow-auto whitespace-pre-wrap rounded-xl bg-zinc-50 p-3 text-sm">{d.body}</div>
 {d.content_key==="guardian"?<label className="flex items-start gap-2 text-sm"><input required type="checkbox" checked={guardianAck} onChange={e=>setGuardianAck(e.target.checked)}/>I acknowledge the guardian declaration and attendance requirement.</label>:people.map((_,i)=><label key={i} className="flex items-start gap-2 text-sm"><input required type="checkbox" checked={!!acceptances[i]?.[d.content_key]} onChange={e=>setAcceptances(a=>a.map((v,j)=>j===i?{...v,[d.content_key]:e.target.checked}:v))}/>Applicant {i+1} accepts this declaration.</label>)}</div>)}
 <label className="flex items-start gap-2 text-sm"><input required type="checkbox" checked={documents} onChange={e=>setDocuments(e.target.checked)}/>I will bring the original purchase confirmation, ID, and applicable student, same-address or guardian documents.</label>
 <label className="flex items-start gap-2 text-sm"><input required type="checkbox" checked={newMember} onChange={e=>setNewMember(e.target.checked)}/>This application is for a new membership, not a renewal.</label>
 </section><button disabled={busy||!gym} className="w-full rounded-xl bg-[#ffb400] px-4 py-4 font-black disabled:opacity-50">{busy?"Submitting…":"Submit application"}</button></fieldset></form>}</div></main>;
}
