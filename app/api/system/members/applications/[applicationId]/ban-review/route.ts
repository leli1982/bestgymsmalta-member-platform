import { NextRequest, NextResponse } from "next/server";
import { requireSystemPermission } from "@/lib/systemAuth";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { isMemberUuid } from "@/lib/memberCancellationCore";
import { broadcastStaffMembershipRefresh } from "@/lib/staffRealtime";

export const dynamic="force-dynamic";
const headers={"Cache-Control":"private, no-store, max-age=0"};
const fail=(error:string,status:number)=>NextResponse.json({error},{status,headers});

export async function POST(request:NextRequest,{params}:{params:Promise<{applicationId:string}>}) {
  try {
    const auth=await requireSystemPermission(request,"members.create");
    if(auth.error || !auth.context) return auth.error;
    const {applicationId}=await params;
    const body=await request.json().catch(()=>null);
    if(!isMemberUuid(applicationId) || !body || !isMemberUuid(body.participantId)
      || !isMemberUuid(body.banId) || typeof body.revision!=="string" || !/^[a-f0-9]{32}$/.test(body.revision) || !["same_person","different_person"].includes(body.decision)) {
      return fail("Invalid member ban review.",400);
    }
    const db=getSupabaseAdmin();
    const app=await db.from("bgm_membership_applications").select("id,enrollment_gym_id").eq("id",applicationId).maybeSingle();
    if(app.error) throw app.error;
    if(!app.data) return fail("Application not found.",404);
    if(!auth.context.isSuperAdmin && app.data.enrollment_gym_id!==auth.context.gymId) return fail("This application belongs to another gym.",403);
    const result=await db.rpc("bgm_review_member_ban",{
      p_system_user_id:auth.context.systemUserId,p_application_id:applicationId,
      p_participant_id:body.participantId,p_ban_id:body.banId,p_decision:body.decision,p_expected_revision:body.revision,
    });
    if(result.error) {
      const message=String(result.error.message||"");
      if(/another gym|active staff account/i.test(message)) return fail(message,403);
      if(/changed|no longer|not found|cannot be overridden|declined|contact super admin|invalid/i.test(message)) return fail(message,409);
      console.error("Ban review RPC failed",result.error.code);
      return fail("Could not confirm the ban review. Reload the application.",500);
    }
    await broadcastStaffMembershipRefresh(app.data.enrollment_gym_id).catch(()=>undefined);
    return NextResponse.json({ok:true,...result.data},{headers});
  } catch {
    return fail("Could not confirm the ban review.",500);
  }
}
