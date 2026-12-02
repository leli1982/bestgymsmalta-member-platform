import { isUnder18On, normalizeIdentityDocument } from "./membershipRegistrationCore.ts";
import type { RegistrationParticipant } from "./membershipRegistrationTypes";

export const ONLINE_PREP_PHOTO_BUCKET = "bgm-online-preparation-photos";
export const MAX_PREP_PHOTO_BYTES = 1500000;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const validOnlineApplicationId=(v:unknown):v is string=>typeof v==="string"&&uuid.test(v);

function record(v:unknown):Record<string,unknown>{
 if(!v||typeof v!=="object"||Array.isArray(v))throw new Error("Invalid preparation details.");
 return v as Record<string,unknown>;
}
export function normalizeCandidateCard(v:unknown){
 if(typeof v!=="string")throw new Error("Scan the physical card.");
 const barcode=v.trim().toUpperCase();
 if(!/^[A-Z0-9][A-Z0-9-]{0,127}$/.test(barcode)||barcode.startsWith("RETIRED-")||barcode.startsWith("BGM"))throw new Error("Invalid physical card barcode.");
 return barcode;
}
export function parseOnlinePreparation(raw:unknown, application:{
 membershipType:string; participants:RegistrationParticipant[];
},today:string){
 const v=record(raw);
 if(!validOnlineApplicationId(v.applicationId)||typeof v.revision!=="number"||!Number.isSafeInteger(v.revision)||v.revision<0)throw new Error("Reload the application.");
 const n=application.membershipType==="couples"?2:1;
 if(application.participants.length!==n||!Array.isArray(v.participants)||v.participants.length!==n)throw new Error("Verify every applicant.");
 if(n===2&&v.sameAddressVerified!==true)throw new Error("Verify both applicants live at the same address.");
 const cards=new Set<string>(),ids=new Set<string>();
 const participants=v.participants.map((raw,i)=>{
  const a=record(raw), person=application.participants[i];
  const id=normalizeIdentityDocument(person.idNumber);
  if(!id||ids.has(id))throw new Error("Applicant identity requires review.");
  ids.add(id);
  const under18=isUnder18On(person.dateOfBirth,today);
  if(under18&&n===2)throw new Error("Couples applicants must be adults.");
  if(a.idVerified!==true)throw new Error("Verify each original ID or passport.");
  if(application.membershipType==="student"&&a.studentVerified!==true)throw new Error("Verify student eligibility.");
  if(under18&&(!person.guardian||a.guardianPresent!==true))throw new Error("The parent or legal guardian must attend.");
  const barcode=normalizeCandidateCard(a.barcode);
  if(barcode!==normalizeCandidateCard(a.confirmBarcode))throw new Error("The two card scans do not match.");
  if(cards.has(barcode))throw new Error("Each applicant needs a different physical card.");
  cards.add(barcode);
  return {barcode,idVerified:true,studentVerified:application.membershipType==="student",guardianPresent:under18,under18};
 });
 return {applicationId:v.applicationId,revision:v.revision,sameAddressVerified:n===2,participants};
}
export function validWebpHeader(bytes:Uint8Array){
 return bytes.length>=16&&String.fromCharCode(...Array.from(bytes.slice(0,4)))==="RIFF"&&String.fromCharCode(...Array.from(bytes.slice(8,12)))==="WEBP"&&
  ["VP8 ","VP8L","VP8X"].includes(String.fromCharCode(...Array.from(bytes.slice(12,16))));
}
