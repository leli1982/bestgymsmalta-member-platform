import { randomUUID } from "node:crypto";
import { NextRequest,NextResponse } from "next/server";
import { getSystemContext } from "@/lib/systemAuth";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { todayMaltaDate } from "@/lib/maltaDate";
import { parseOnlinePreparation,validOnlineApplicationId,validWebpHeader,ONLINE_PREP_PHOTO_BUCKET,MAX_PREP_PHOTO_BYTES } from "@/lib/onlinePreparationCore";
import type { RegistrationParticipant } from "@/lib/membershipRegistrationTypes";
export const dynamic="force-dynamic";
export const runtime="nodejs";
const reply=(body:object,status=200)=>NextResponse.json(body,{status,headers:{"Cache-Control":"no-store"}});
async function staffContext(request:NextRequest){
 const auth=await getSystemContext(request);
 return auth&&!auth.isSuperAdmin&&auth.role==="gym_staff"&&auth.gymId?auth:null;
}
async function loadApplication(db:ReturnType<typeof getSupabaseAdmin>,id:string,gymId:string){
 const result=await db.from("bgm_online_application_requests").select("application_id,enrollment_gym_id,membership_type,duration_key,order_reference,status,revision,participant_payload,created_at")
  .eq("application_id",id).eq("enrollment_gym_id",gymId).eq("status","verified").maybeSingle();
 if(result.error)throw result.error;
 return result.data;
}
export async function GET(request:NextRequest){
 try{
  const auth=await staffContext(request);
  if(!auth)return reply({error:"Enrollment gym staff login required."},403);
  const id=request.nextUrl.searchParams.get("applicationId");
  if(!validOnlineApplicationId(id))return reply({error:"Invalid application."},400);
  const db=getSupabaseAdmin();
  const a=await loadApplication(db,id,auth.gymId!);
  if(!a)return reply({error:"Application unavailable."},404);
  return reply({applicationId:a.application_id,revision:a.revision,membershipType:a.membership_type,durationKey:a.duration_key,
    orderReference:a.order_reference,submittedOn:todayMaltaDate(new Date(a.created_at)),participants:a.participant_payload});
 }catch{return reply({error:"Applicant review unavailable."},503);}
}
export async function POST(request:NextRequest){
 try{
  const auth=await staffContext(request);
  if(!auth)return reply({error:"Enrollment gym staff login required."},403);
  if(process.env.BGM_ONLINE_ONBOARDING_RELEASE_READY!=="true")return reply({error:"Online processing is not released."},503);
  if(request.headers.get("origin")!==request.nextUrl.origin)return reply({error:"Invalid request origin."},403);
  if(!(request.headers.get("content-type")||"").toLowerCase().startsWith("multipart/form-data"))return reply({error:"Invalid request format."},415);
  if(Number(request.headers.get("content-length")||0)>3400000)return reply({error:"Photos are too large."},413);
  const form=await request.formData();
  const raw=form.get("payload");
  if(typeof raw!=="string"||raw.length>12000)return reply({error:"Invalid review."},400);
  let payload;
  try{payload=JSON.parse(raw);}catch{return reply({error:"Invalid review."},400);}
  if(!validOnlineApplicationId(payload?.applicationId))return reply({error:"Invalid application."},400);
  const db=getSupabaseAdmin();
  const a=await loadApplication(db,payload.applicationId,auth.gymId!);
  if(!a)return reply({error:"Application unavailable. Refresh the queue."},409);
  const settings=await db.from("bgm_online_onboarding_settings").select("enabled,enabled_gym_ids").eq("singleton",true).single();
  if(settings.error||!settings.data?.enabled||!settings.data.enabled_gym_ids?.includes(auth.gymId))return reply({error:"Online processing is disabled at this gym."},409);
  let review;
  try{review=parseOnlinePreparation(payload,{membershipType:a.membership_type,participants:a.participant_payload as RegistrationParticipant[]},todayMaltaDate(new Date(a.created_at)));}
  catch(e){return reply({error:e instanceof Error?e.message:"Invalid review."},400);}
  if(review.revision!==Number(a.revision))return reply({error:"Application changed. Reload the review."},409);
  const photos:Uint8Array[]=[];
  for(let i=0;i<review.participants.length;i++){
   const file=form.get("photo"+i);
   if(!(file instanceof File)||file.type!=="image/webp"||file.size<16||file.size>MAX_PREP_PHOTO_BYTES)return reply({error:"Each official photo must be WebP and 1.5 MB or smaller."},400);
   const bytes=new Uint8Array(await file.arrayBuffer());
   if(!validWebpHeader(bytes))return reply({error:"Invalid photo."},400);
   photos.push(bytes);
  }
  // Reject conflicts before uploading; SQL repeats these checks under transaction.
  for(const person of review.participants){
   const available=await db.rpc("bgm_online_candidate_card_available",{p_barcode:person.barcode});
   if(available.error||available.data!==true)return reply({error:"A physical card is unavailable. Scan another card."},409);
  }
  const attempt=randomUUID();
  const paths:string[]=[];
  for(let i=0;i<photos.length;i++){
   const path=review.applicationId+"/"+attempt+"/"+(i+1)+".webp";
   const upload=await db.storage.from(ONLINE_PREP_PHOTO_BUCKET).upload(path,photos[i],{contentType:"image/webp",upsert:false,cacheControl:"60"});
   if(upload.error){
    if(paths.length)await db.storage.from(ONLINE_PREP_PHOTO_BUCKET).remove(paths);
    return reply({error:"Official photo upload failed."},503);
   }
   paths.push(path);
  }
  const saved=await db.rpc("bgm_online_prepare_request",{p_application_id:review.applicationId,p_actor:auth.systemUserId,
    p_expected_revision:review.revision,p_same_address_verified:review.sameAddressVerified,
    p_reviews:review.participants.map((v,i)=>({...v,photoPath:paths[i]}))});
  // Do not delete files after an ambiguous RPC result: the transaction might
  // have committed. A later scoped orphan-cleanup job must handle failed attempts.
  if(saved.error||saved.data!==review.applicationId)return reply({error:"Preparation not confirmed. Refresh the queue before retrying."},409);
  return reply({ok:true,status:"prepared",amountToCollectCents:0});
 }catch{return reply({error:"Applicant review unavailable."},503);}
}
