import type {RegistrationParticipant} from "./membershipRegistrationTypes";
import {validOnlineApplicationId} from "./onlinePreparationCore.ts";
export type OnlinePrintSnapshot={
 applicationId:string;orderReference:string;slotNumber:number;gymName:string;membershipType:string;durationKey:string;
 accessScope:string;startsOn:string;expiresOn:string;historicalPaidCents:number;amountToCollectCents:0;
 participants:{participantOrder:number;person:RegistrationParticipant;review:{barcode:string;photoPath:string;idVerified:boolean;studentVerified:boolean;guardianPresent:boolean};guardianRequired:boolean;supervisionRequired:boolean}[];
 declarations:Record<string,{id:string;body:string;versionNo:number;contentSha256:string}>;
 sameAddressVerified:boolean;issuedBy:string;
};
export function parseOnlinePrintAction(raw:unknown){
 if(!raw||typeof raw!=="object"||Array.isArray(raw))throw new Error("Invalid print request.");
 const v=raw as Record<string,unknown>;
 if(!validOnlineApplicationId(v.applicationId))throw new Error("Invalid application.");
 if(v.action==="issue"){
  if(typeof v.revision!=="number"||!Number.isSafeInteger(v.revision)||v.revision<0)throw new Error("Reload application.");
  return {action:"issue" as const,applicationId:v.applicationId,revision:v.revision};
 }
 if(v.action!=="confirm"||!validOnlineApplicationId(v.printId)||v.signedPaperConfirmed!==true)throw new Error("Confirm the signed paper.");
 function orders(value:unknown){
  if(!Array.isArray(value)||value.length>2||value.some(n=>n!==1&&n!==2)||new Set(value).size!==value.length)throw new Error("Invalid signature selection.");
  return [...value].sort((a,b)=>a-b) as number[];
 }
 return {action:"confirm" as const,applicationId:v.applicationId,printId:v.printId,applicantOrders:orders(v.applicantOrders),guardianOrders:orders(v.guardianOrders)};
}
export function signatureRequirements(snapshot:OnlinePrintSnapshot){
 const applicantOrders=snapshot.participants.map(p=>p.participantOrder).sort((a,b)=>a-b);
 const guardianOrders=snapshot.participants.filter(p=>p.guardianRequired).map(p=>p.participantOrder).sort((a,b)=>a-b);
 return {applicantOrders,guardianOrders};
}
