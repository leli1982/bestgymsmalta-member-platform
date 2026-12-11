import { NextRequest, NextResponse } from "next/server";
import { createHash, randomBytes } from "node:crypto";
import { getSystemContext } from "@/lib/systemAuth";
import { isHu20TestRequestEnabled } from "@/lib/hu20TerminalServer";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
export const runtime = "nodejs";
export const dynamic = "force-dynamic";
const headers = { "Cache-Control": "private, no-store, max-age=0" };
function fail(error:string,status:number) { return NextResponse.json({ok:false,error},{status,headers}); }
function enabled() { return isHu20TestRequestEnabled() && ["BGM_HU20_CONTINUOUS_TEST_ENABLED","BGM_HU20_KIOSK_TEST_ENABLED","BGM_HU20_RECOGNITION_TEST_ENABLED","BGM_HU20_ATTENDANCE_TEST_ENABLED"].every(k=>process.env[k]==="true"); }
function hash(token:string) { return createHash("sha256").update(token).digest("hex"); }
export async function POST(request:NextRequest) {
 if(!enabled()) return fail("Punch Clock launch unavailable.",404);
 if(request.headers.get("origin")!==new URL(request.url).origin) return fail("Invalid origin.",403);
 try {
  const user=await getSystemContext(request);
  if(!user || user.role!=="gym_staff" || !user.gymId) return fail("Log into a gym Staff Portal.",403);
  const token=randomBytes(32).toString("hex");
  const result=await getSupabaseAdmin().rpc("bgm_hu20_test_issue_portal_launch",{p_user_id:user.systemUserId,p_token_hash:hash(token)});
  if(result.error?.code==="42501") return fail("Gym staff login required.",403);
  if(result.error?.code==="P0001") return fail("Punch Clock is disabled for this gym.",409);
  if(result.error?.code==="P0002") return fail("Too many launch requests. Try again shortly.",429);
  if(result.error) throw result.error;
  return NextResponse.json({ok:true,launchUri:"bgm-hu20-test://launch/"+token},{headers});
 } catch { return fail("Could not prepare Punch Clock launch.",500); }
}
