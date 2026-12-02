import {NextRequest,NextResponse} from "next/server";
import {getSystemContext} from "@/lib/systemAuth";
import {getSupabaseAdmin} from "@/lib/supabaseAdmin";
import {validOnlineApplicationId} from "@/lib/onlinePreparationCore";
import {onlineCompletionSection,type OnlineCompletion} from "@/lib/onlineOnboardingCore";
export const dynamic="force-dynamic";
const reply=(body:object,status=200)=>NextResponse.json(body,{status,headers:{"Cache-Control":"private, no-store"}});
type EodRow={entitlement_id:string;order_reference:string;slot_number:number;gym_id:string;membership_type:OnlineCompletion["membershipType"];duration_key:OnlineCompletion["durationKey"];participant_count:number;historical_paid_cents:number|string;completed_at:string};
export async function GET(request:NextRequest){
 try{
  const actor=await getSystemContext(request);
  if(!actor)return reply({error:"System login required."},401);
  if(!actor.isSuperAdmin&&(actor.role!=="gym_staff"||!actor.gymId))return reply({error:"Report unavailable."},403);
  const reportId=request.nextUrl.searchParams.get("reportId");
  if(!validOnlineApplicationId(reportId))return reply({error:"Valid closing report required."},400);
  const db=getSupabaseAdmin();
  // Authorize report before returning any financial information.
  let query=db.from("bgm_end_of_day_reports").select("id,gym_id,shift_ended_at").eq("id",reportId);
  if(!actor.isSuperAdmin)query=query.eq("gym_id",actor.gymId!);
  const report=await query.maybeSingle();
  if(report.error||!report.data)return reply({error:"Report unavailable."},404);
  const reportGymId=report.data.gym_id;
  const reportShiftEnd=report.data.shift_ended_at;
  const result=await db.rpc("bgm_online_eod_items",{p_actor:actor.systemUserId,p_report_id:reportId});
  if(result.error||!Array.isArray(result.data))return reply({error:"Online membership section unavailable. Existing closing totals are unchanged."},503);
  const items=(result.data as EodRow[]).map(r=>({
   entitlementId:r.entitlement_id,orderReference:r.order_reference,slotNumber:r.slot_number,gymId:r.gym_id,
   membershipType:r.membership_type,durationKey:r.duration_key,participantCount:r.participant_count,
   historicalPaidCents:Number(r.historical_paid_cents),completedAt:r.completed_at,
  }));
  if(items.some(r=>r.gymId!==reportGymId||Date.parse(r.completedAt)>Date.parse(reportShiftEnd)))throw new Error("Report boundaries differ.");
  return reply({reportId,section:onlineCompletionSection(items)});
 }catch{return reply({error:"Online membership section unavailable. Existing closing totals are unchanged."},503);}
}
