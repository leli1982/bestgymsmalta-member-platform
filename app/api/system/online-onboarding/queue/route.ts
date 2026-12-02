import { NextRequest,NextResponse } from "next/server";
import { getSystemContext } from "@/lib/systemAuth";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
export const dynamic="force-dynamic";
const reply=(body:object,status=200)=>NextResponse.json(body,{status,headers:{"Cache-Control":"no-store"}});
export async function GET(request:NextRequest){
  try{
    const auth=await getSystemContext(request);
    if(!auth)return reply({error:"System login required."},401);
    if(!auth.isSuperAdmin&&(auth.role!=="gym_staff"||!auth.gymId))return reply({error:"Gym staff or Super Admin required."},403);
    const db=getSupabaseAdmin();
    // Never use a caller-provided gym ID for staff authorization.
    let query=db.from("bgm_online_application_requests").select("application_id,order_reference,enrollment_gym_id,membership_type,duration_key,access_scope,participant_payload,status,created_at,revision")
      .in("status",["submitted","verified","prepared","printed","signed","disputed"]).order("created_at",{ascending:true}).order("application_id").limit(100);
    if(!auth.isSuperAdmin)query=query.eq("enrollment_gym_id",auth.gymId!);
    const result=await query;
    if(result.error)return reply({error:"Online waiting list unavailable."},503);
    const items=(result.data||[]).map(row=>({
      applicationId:row.application_id,orderReference:row.order_reference,gymId:row.enrollment_gym_id,
      membershipType:row.membership_type,durationKey:row.duration_key,accessScope:row.access_scope,
      names:Array.isArray(row.participant_payload)?row.participant_payload.map((v:{firstName?:string;lastName?:string})=>[v.firstName,v.lastName].filter(Boolean).join(" ")):[],
      status:row.status,submittedAt:row.created_at,revision:row.revision,
      amountToCollectCents:0,
    }));
    const settings=await db.from("bgm_online_onboarding_settings").select("enabled,enabled_gym_ids").eq("singleton",true).single();
    const gyms=await db.from("bgm_gyms").select("id,name").eq("status","active").order("name");
    // Read-only visibility survives a failed settings lookup or disabled feature.
    const canVerify=process.env.BGM_ONLINE_ONBOARDING_RELEASE_READY==="true"&&!auth.isSuperAdmin&&
      auth.role==="gym_staff"&&!settings.error&&settings.data?.enabled===true&&
      Array.isArray(settings.data.enabled_gym_ids)&&settings.data.enabled_gym_ids.includes(auth.gymId)&&!gyms.error;
    return reply({items,readOnly:!canVerify,canVerify:!!canVerify,gyms:gyms.error?[]:gyms.data||[],limit:100});
  }catch{return reply({error:"Online waiting list unavailable."},503);}
}
