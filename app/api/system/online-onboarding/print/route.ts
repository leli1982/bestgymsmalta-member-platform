import {NextRequest,NextResponse} from "next/server";
import {getSystemContext} from "@/lib/systemAuth";
import {getSupabaseAdmin} from "@/lib/supabaseAdmin";
import {parseOnlinePrintAction} from "@/lib/onlinePrintCore";
import {validOnlineApplicationId,ONLINE_PREP_PHOTO_BUCKET} from "@/lib/onlinePreparationCore";
import type {OnlinePrintSnapshot} from "@/lib/onlinePrintCore";
export const dynamic="force-dynamic";
const reply=(body:object,status=200)=>NextResponse.json(body,{status,headers:{"Cache-Control":"private, no-store"}});
async function staff(request:NextRequest){
 const a=await getSystemContext(request);
 return a&&!a.isSuperAdmin&&a.role==="gym_staff"&&a.gymId?a:null;
}
export async function GET(request:NextRequest){
 try{
  const actor=await staff(request);if(!actor)return reply({error:"Enrollment gym staff required."},403);
  const id=request.nextUrl.searchParams.get("printId");if(!validOnlineApplicationId(id))return reply({error:"Invalid print."},400);
  const db=getSupabaseAdmin();
  const pr=await db.from("bgm_online_prints").select("id,application_id,snapshot,starts_on").eq("id",id).maybeSingle();
  if(pr.error||!pr.data)return reply({error:"Print unavailable."},404);
  const a=await db.from("bgm_online_application_requests").select("application_id,status,enrollment_gym_id").eq("application_id",pr.data.application_id).eq("enrollment_gym_id",actor.gymId!).maybeSingle();
  if(a.error||!a.data)return reply({error:"Print unavailable."},404);
  const snap=pr.data.snapshot as OnlinePrintSnapshot;
  const photo=request.nextUrl.searchParams.get("photo");
  if(photo!==null){
   const person=snap.participants.find(p=>String(p.participantOrder)===photo);
   if(!person||!person.review.photoPath.startsWith(pr.data.application_id+"/"))return reply({error:"Photo unavailable."},404);
   const img=await db.storage.from(ONLINE_PREP_PHOTO_BUCKET).download(person.review.photoPath);
   if(img.error||!img.data)return reply({error:"Photo unavailable."},404);
   return new NextResponse(img.data,{headers:{"Content-Type":"image/webp","Cache-Control":"private, no-store","X-Content-Type-Options":"nosniff"}});
  }
  const confirmed=await db.from("bgm_online_signature_confirmations").select("confirmed_at").eq("print_id",id).maybeSingle();
  if(confirmed.error)return reply({error:"Print unavailable."},503);
  // Do not disclose private storage paths in the printable response.
  return reply({printId:id,status:a.data.status,confirmedAt:confirmed.data?.confirmed_at||null,snapshot:{...snap,
   participants:snap.participants.map(p=>({...p,review:{...p.review,photoPath:""}}))}});
 }catch{return reply({error:"Print unavailable."},503);}
}
export async function POST(request:NextRequest){
 try{
  const actor=await staff(request);if(!actor)return reply({error:"Enrollment gym staff required."},403);
  if(process.env.BGM_ONLINE_ONBOARDING_RELEASE_READY!=="true")return reply({error:"Online processing is not released."},503);
  if(request.headers.get("origin")!==request.nextUrl.origin)return reply({error:"Invalid request origin."},403);
  if(!(request.headers.get("content-type")||"").toLowerCase().startsWith("application/json"))return reply({error:"Invalid request format."},415);
  if(Number(request.headers.get("content-length")||0)>4096)return reply({error:"Invalid print request."},413);
  let action;
  try{const body=await request.text();if(body.length>4096)throw new Error("Invalid print request.");action=parseOnlinePrintAction(JSON.parse(body));}
  catch(e){return reply({error:e instanceof SyntaxError?"Invalid print request.":e instanceof Error?e.message:"Invalid print request."},400);}
  const db=getSupabaseAdmin();
  const result=action.action==="issue"?await db.rpc("bgm_online_issue_print",{p_application_id:action.applicationId,p_actor:actor.systemUserId,p_expected_revision:action.revision}):
   await db.rpc("bgm_online_confirm_signatures",{p_application_id:action.applicationId,p_print_id:action.printId,p_actor:actor.systemUserId,
    p_applicant_orders:action.applicantOrders,p_guardian_orders:action.guardianOrders,p_signed_paper_confirmed:true});
  if(result.error||!result.data)return reply({error:"Print or signature confirmation could not be completed. Refresh the application and verify the current date and all required signatures."},409);
  return reply({ok:true,printId:result.data,activated:false,amountToCollectCents:0});
 }catch{return reply({error:"Online printing unavailable."},503);}
}
