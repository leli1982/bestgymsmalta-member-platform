import { NextRequest, NextResponse } from "next/server";
import { requireSuperAdmin } from "@/lib/systemAuth";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { isMemberUuid } from "@/lib/memberCancellationCore";
import { bestEffortSyncGoogleWalletMembers } from "@/lib/googleWalletSync";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";
const headers = {"Cache-Control":"private, no-store, max-age=0"};
const fail = (error:string,status:number) => NextResponse.json({error},{status,headers});

export async function POST(request:NextRequest,{params}:{params:Promise<{memberId:string}>}) {
  try {
    const auth=await requireSuperAdmin(request);
    if(auth.error || !auth.context) return auth.error;
    const {memberId}=await params;
    const body=await request.json().catch(()=>null);
    if(!isMemberUuid(memberId) || !body || !["ban","lift"].includes(body.action)
      || typeof body.reason!=="string" || !body.reason.trim() || body.reason.length>500
      || typeof body.expectedUpdatedAt!=="string" || !Number.isFinite(Date.parse(body.expectedUpdatedAt))) {
      return fail("A valid member, current record and reason are required.",400);
    }
    const result=await getSupabaseAdmin().rpc("bgm_set_member_ban",{
      p_system_user_id:auth.context.systemUserId,p_member_id:memberId,
      p_expected_updated_at:body.expectedUpdatedAt,p_action:body.action,p_reason:body.reason.trim(),
    });
    if(result.error) {
      const message=String(result.error.message||"");
      if(/Super Admin access required/.test(message)) return fail(message,403);
      if(/not found/.test(message)) return fail(message,404);
      if(/changed|Reload|already banned|no active ban|Shared active couples membership|required/.test(message)) return fail(message,409);
      console.error("Member ban RPC failed",result.error.code);
      return fail("No ban change was confirmed. Reload the member.",500);
    }
    await bestEffortSyncGoogleWalletMembers([memberId]).catch(()=>undefined);
    return NextResponse.json({ok:true,...result.data},{headers});
  } catch {
    return fail("Could not confirm the requested ban change.",500);
  }
}
