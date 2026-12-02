import { createHmac } from "node:crypto";
import { NextRequest,NextResponse } from "next/server";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { parseOnlineIntake } from "@/lib/onlineIntakeCore";
import { todayMaltaDate } from "@/lib/maltaDate";

export const dynamic="force-dynamic";
export const runtime="nodejs";
const reply=(body:object,status=200)=>NextResponse.json(body,{status,headers:{"Cache-Control":"no-store"}});
async function readBounded(request:NextRequest) {
  const reader=request.body?.getReader();
  if(!reader) throw new Error("Invalid application.");
  const chunks:Uint8Array[]=[];
  let size=0;
  try {
    while(true) {
      const {done,value}=await reader.read();
      if(done)break;
      size+=value.byteLength;
      if(size>24000){await reader.cancel();throw new Error("Application too large.");}
      chunks.push(value);
    }
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } finally { reader.releaseLock(); }
}
export async function POST(request:NextRequest) {
  if(process.env.BGM_ONLINE_ONBOARDING_RELEASE_READY!=="true")return reply({error:"Online onboarding is currently unavailable."},503);
  if(!(request.headers.get("content-type")||"").toLowerCase().startsWith("application/json"))return reply({error:"Invalid application format."},415);
  const salt=process.env.BGM_ONLINE_INTAKE_RATE_SECRET;
  if(!salt || salt.length<32)return reply({error:"Online onboarding is currently unavailable."},503);
  try {
    const db=getSupabaseAdmin();
    const settings=await db.from("bgm_online_onboarding_settings").select("enabled").eq("singleton",true).single();
    if(settings.error||!settings.data?.enabled)return reply({error:"Online onboarding is currently unavailable."},503);
    // Vercel-controlled address; unknown clients share a single limit.
    const ip=request.headers.get("x-vercel-forwarded-for")?.split(",")[0]?.trim()||"unknown";
    const rate=await db.rpc("bgm_online_consume_intake_rate",{p_rate_key:createHmac("sha256",salt).update(ip).digest("hex")});
    if(rate.error)return reply({error:"Online onboarding is currently unavailable."},503);
    if(rate.data!==true)return reply({error:"Too many applications. Please try again later."},429);
    let form;
    try{form=parseOnlineIntake(await readBounded(request),todayMaltaDate());}
    catch(e){return reply({error:e instanceof SyntaxError?"Invalid application.":e instanceof Error?e.message:"Check the application details."},400);}
    const result=await db.rpc("bgm_online_submit_request",{p_order_reference:form.orderReference,p_gym_id:form.enrollmentGymId,
      p_membership_type:form.membershipType,p_duration_key:form.durationKey,p_access_scope:form.accessScope,
      p_participants:form.participants,p_versions:form.declarationVersions});
    if(result.error||!result.data)return reply({error:"Application could not be submitted. Reload and verify the selected gym and declarations."},409);
    return reply({ok:true,applicationId:result.data},201);
  }catch{return reply({error:"Online onboarding is currently unavailable."},503);}
}
