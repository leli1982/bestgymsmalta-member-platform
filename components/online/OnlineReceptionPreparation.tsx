"use client";
import {useEffect,useRef,useState} from "react";
import {normaliseStaffPhoto} from "@/lib/staffPhotoClient";
import {isUnder18On} from "@/lib/membershipRegistrationCore";
import {todayMaltaDate} from "@/lib/maltaDate";
import {parseOnlinePreparation,MAX_PREP_PHOTO_BYTES} from "@/lib/onlinePreparationCore";
import type {RegistrationParticipant} from "@/lib/membershipRegistrationTypes";

type Application={applicationId:string;revision:number;membershipType:string;durationKey:string;orderReference:string;participants:RegistrationParticipant[]};
type Review={idVerified:boolean;studentVerified:boolean;guardianPresent:boolean;barcode:string;confirmBarcode:string;photo:File|null};
const emptyReview=():Review=>({idVerified:false,studentVerified:false,guardianPresent:false,barcode:"",confirmBarcode:"",photo:null});
const field="mt-1 w-full rounded-lg border border-zinc-300 bg-white p-2 text-sm";
function PhotoPreview({file}:{file:File}){
 const [url,setUrl]=useState("");
 useEffect(()=>{const next=URL.createObjectURL(file);setUrl(next);return()=>URL.revokeObjectURL(next);},[file]);
 return url?<img alt="Selected official photo" src={url} className="mt-2 h-32 w-32 rounded-lg object-cover"/>:null;
}
function CameraPhoto({onPhoto,disabled}:{onPhoto:(file:File)=>void;disabled:boolean}){
 const video=useRef<HTMLVideoElement>(null),stream=useRef<MediaStream|null>(null),mounted=useRef(false);
 const [open,setOpen]=useState(false),[starting,setStarting]=useState(false),[error,setError]=useState("");
 useEffect(()=>{mounted.current=true;return()=>{mounted.current=false;stream.current?.getTracks().forEach(t=>t.stop());};},[]);
 function close(){stream.current?.getTracks().forEach(t=>t.stop());stream.current=null;setOpen(false);}
 useEffect(()=>{if(open&&video.current&&stream.current){video.current.srcObject=stream.current;void video.current.play().catch(()=>{});}},[open]);
 async function start(){
  if(starting||disabled)return;setStarting(true);setError("");
  try{
   const next=await navigator.mediaDevices.getUserMedia({video:{facingMode:"user",width:{ideal:1280},height:{ideal:720}},audio:false});
   if(!mounted.current){next.getTracks().forEach(t=>t.stop());return;}
   stream.current=next;setOpen(true);
  }catch{if(mounted.current)setError("Camera unavailable. Upload a photo instead.");}
  finally{if(mounted.current)setStarting(false);}
 }
 async function take(){
  const v=video.current;if(!v||!v.videoWidth||!v.videoHeight)return;
  const canvas=document.createElement("canvas"),side=Math.min(v.videoWidth,v.videoHeight);
  canvas.width=720;canvas.height=720;
  const ctx=canvas.getContext("2d");if(!ctx){setError("Could not capture photo.");return;}
  ctx.drawImage(v,(v.videoWidth-side)/2,(v.videoHeight-side)/2,side,side,0,0,720,720);
  const blob=await new Promise<Blob|null>(resolve=>canvas.toBlob(resolve,"image/webp",0.86));
  if(!mounted.current)return;
  if(!blob||blob.size>MAX_PREP_PHOTO_BYTES){setError("Could not prepare photo. Try again.");return;}
  onPhoto(new File([blob],"official.webp",{type:"image/webp"}));close();
 }
 return <div className="space-y-2">
  {error&&<p role="alert" className="text-sm text-red-800">{error}</p>}
  {!open?<button type="button" disabled={disabled||starting} onClick={()=>void start()} className="rounded-lg border border-zinc-400 bg-white px-3 py-2 text-sm font-bold disabled:opacity-50">{starting?"Opening camera…":"Open camera"}</button>:<>
   <video ref={video} muted playsInline autoPlay className="max-h-64 w-full rounded-xl bg-black"/>
   <div className="flex gap-2"><button type="button" disabled={disabled} onClick={()=>void take()} className="rounded-lg bg-[#ffb400] px-3 py-2 text-sm font-bold">Capture photo</button><button type="button" onClick={close} className="rounded-lg border px-3 py-2 text-sm">Close camera</button></div>
  </>}
 </div>;
}
export default function OnlineReceptionPreparation({applicationId,onDone,onClose}:{applicationId:string;onDone:()=>void;onClose:()=>void}){
 const [app,setApp]=useState<Application|null>(null),[reviews,setReviews]=useState<Review[]>([]),[same,setSame]=useState(false),[error,setError]=useState(""),[busy,setBusy]=useState(false),[processing,setProcessing]=useState(false);
 const [loading,setLoading]=useState(true);
 useEffect(()=>{
  let active=true;setLoading(true);
  fetch("/api/system/online-onboarding/prepare?applicationId="+encodeURIComponent(applicationId),{cache:"no-store",credentials:"same-origin"})
   .then(async r=>{const data=await r.json();if(!r.ok)throw new Error(data.error||"Could not load review.");if(active){setApp(data);setReviews(data.participants.map(emptyReview));}})
   .catch(e=>{if(active)setError(e.message||"Could not load review.");})
   .finally(()=>{if(active)setLoading(false);});
  return()=>{active=false;};
 },[applicationId]);
 const patch=(i:number,v:Partial<Review>)=>setReviews(previous=>previous.map((r,j)=>i===j?{...r,...v}:r));
 async function upload(index:number,file:File|null){
  if(!file||processing||busy)return;setProcessing(true);setError("");
  try{const photo=await normaliseStaffPhoto(file);if(photo.size>MAX_PREP_PHOTO_BYTES)throw new Error("Choose a smaller photo (maximum 1.5 MB after processing).");patch(index,{photo});}
  catch(e){setError(e instanceof Error?e.message:"Could not process photo.");}
  finally{setProcessing(false);}
 }
 async function save(e:React.FormEvent<HTMLFormElement>){
  e.preventDefault();if(!app||busy||processing)return;setError("");setBusy(true);
  try{
   const payload={applicationId:app.applicationId,revision:app.revision,sameAddressVerified:same,
    participants:reviews.map(({photo,...r})=>r)};
   parseOnlinePreparation(payload,{membershipType:app.membershipType,participants:app.participants},todayMaltaDate());
   const form=new FormData();form.set("payload",JSON.stringify(payload));
   reviews.forEach((r,i)=>{if(!r.photo)throw new Error("Capture an official photo for every applicant.");form.set("photo"+i,r.photo);});
   const res=await fetch("/api/system/online-onboarding/prepare",{method:"POST",credentials:"same-origin",body:form});
   const data=await res.json();if(!res.ok||data.ok!==true)throw new Error(data.error||"Could not save preparation.");
   onDone();
  }catch(e){setError(e instanceof Error?e.message:"Could not save preparation.");}
  finally{setBusy(false);}
 }
 return <form onSubmit={save} className="mt-4 space-y-4 rounded-xl border border-zinc-300 bg-zinc-50 p-4">
 <h3 className="font-black">Prepare verified membership</h3>
 <p className="text-sm">Compare the submitted information with the original documents. Do not proceed if details are wrong or the applicant already has a BGM membership. Any mismatch needs review before continuing.</p>
 {error&&<p role="alert" className="rounded-lg bg-red-50 p-3 text-red-800">{error}</p>}
 {loading&&<p role="status">Loading application…</p>}
 {app&&<fieldset disabled={busy||processing} className="space-y-4">
 {app.participants.map((person,i)=>{
  const r=reviews[i];if(!r)return null;
  let minor=false;try{minor=isUnder18On(person.dateOfBirth,todayMaltaDate());}catch{}
  return <section key={i} className="space-y-3 rounded-xl border border-zinc-200 bg-white p-4">
   <h4 className="font-black">{i+1}. {person.firstName} {person.lastName}</h4>
   <dl className="grid gap-2 text-sm sm:grid-cols-2">{[["ID / passport",person.idNumber],["Date of birth",person.dateOfBirth],["Address",[person.addressLine1,person.addressLine2,person.town,person.postcode].filter(Boolean).join(", ")],["Mobile",person.phone],["Email",person.email],["Emergency contact",person.nextOfKin]].map(([label,value])=><div key={label} className="break-words"><dt className="text-xs font-bold text-zinc-500">{label}</dt><dd>{value||"—"}</dd></div>)}</dl>
   <label className="flex gap-2 text-sm font-semibold"><input required type="checkbox" checked={r.idVerified} onChange={e=>patch(i,{idVerified:e.target.checked})}/>Original ID / passport and applicant details checked.</label>
   {app.membershipType==="student"&&<label className="flex gap-2 text-sm font-semibold"><input required type="checkbox" checked={r.studentVerified} onChange={e=>patch(i,{studentVerified:e.target.checked})}/>Student eligibility confirmed.</label>}
   {minor&&<div className="space-y-2 rounded-lg bg-amber-50 p-3 text-sm"><p className="font-bold">Parent / legal guardian: {person.guardian?.fullName||"Missing details"}</p><p>ID / passport: {person.guardian?.idNumber||"—"} · {person.guardian?.relationship||"—"}</p><p>{person.guardian?.mobile||"—"} · {person.guardian?.email||"—"}</p><p>{person.guardian?.address||"—"}</p><label className="flex gap-2 font-semibold"><input required type="checkbox" checked={r.guardianPresent} onChange={e=>patch(i,{guardianPresent:e.target.checked})}/>Guardian identity, relationship and attendance verified.</label><p>Guardian must also co-sign the final membership form.</p></div>}
   <label className="block text-sm font-bold">Scan physical card<input required autoComplete="off" maxLength={128} value={r.barcode} onChange={e=>patch(i,{barcode:e.target.value})} className={field} onKeyDown={e=>{if(e.key==="Enter"){e.preventDefault();const inputs=e.currentTarget.closest("section")?.querySelectorAll("input");const confirm=Array.from(inputs||[]).find(el=>el.dataset.confirmCard==="yes");confirm?.focus();}}}/></label>
   <label className="block text-sm font-bold">Scan again to confirm<input required data-confirm-card="yes" autoComplete="off" maxLength={128} value={r.confirmBarcode} onChange={e=>patch(i,{confirmBarcode:e.target.value})} className={field} onKeyDown={e=>{if(e.key==="Enter")e.preventDefault();}}/></label>
   <p className="text-xs text-zinc-600">Card is only a candidate until final activation; do not hand it out yet.</p>
   <div className="space-y-2"><p className="text-sm font-bold">Official member photo</p><CameraPhoto disabled={busy||processing} onPhoto={photo=>patch(i,{photo})}/><label className="block text-sm font-semibold">Or upload photo<input type="file" accept="image/jpeg,image/png,image/webp" className={field} onChange={e=>void upload(i,e.target.files?.[0]||null)}/></label>{r.photo&&<PhotoPreview file={r.photo}/>}</div>
  </section>;
 })}
 {app.membershipType==="couples"&&<label className="flex gap-2 text-sm font-bold"><input required type="checkbox" checked={same} onChange={e=>setSame(e.target.checked)}/>Both applicants live at the same address; supporting documents verified.</label>}
 <div className="rounded-lg bg-zinc-200 p-3 font-black">Reception payment due: €0.00</div>
 <button type="submit" disabled={busy||processing||reviews.some(r=>!r.photo)} className="rounded-lg bg-[#ffb400] px-4 py-3 font-black disabled:opacity-50">{busy?"Saving…":"Save reception preparation"}</button>
 </fieldset>}
 <button type="button" disabled={busy||processing} onClick={onClose} className="rounded-lg border bg-white px-4 py-2 font-bold">Close review</button>
 </form>;
}
