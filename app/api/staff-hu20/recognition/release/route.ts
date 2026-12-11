import { NextRequest, NextResponse } from "next/server";
import { authenticateHu20Terminal, isHu20TestRequestEnabled } from "@/lib/hu20TerminalServer";
import { validHu20TerminalId } from "@/lib/hu20TerminalSecurity";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
export const runtime = "nodejs";
export const dynamic = "force-dynamic";
const headers = { "Cache-Control": "private, no-store, max-age=0" };
function fail(status:number) { return NextResponse.json({ok:false},{status,headers}); }
export async function POST(request:NextRequest) {
 if(!isHu20TestRequestEnabled() || !["BGM_HU20_CONTINUOUS_TEST_ENABLED","BGM_HU20_KIOSK_TEST_ENABLED","BGM_HU20_RECOGNITION_TEST_ENABLED","BGM_HU20_ATTENDANCE_TEST_ENABLED"].every(k=>process.env[k]==="true")) return fail(404);
 if(request.headers.get("x-bgm-hu20-continuous-test")!=="1" || request.headers.get("x-bgm-hu20-kiosk-test")!=="1") return fail(403);
 try {
  const terminal=await authenticateHu20Terminal(request);
  if(!terminal) return fail(401);
  const authorizationId=request.headers.get("x-bgm-hu20-continuous-authorization-id")||"";
  if(!validHu20TerminalId(authorizationId)) return fail(400);
  if(!(request.headers.get("content-type")||"").startsWith("application/json")) return fail(415);
  const raw=await request.text();
  if(raw.length>256) return fail(400);
  const body=JSON.parse(raw);
  if(typeof body?.testId!=="string"||!validHu20TerminalId(body.testId)) return fail(400);
  const result=await getSupabaseAdmin().rpc("bgm_hu20_test_release_portal_recognition",{p_terminal_id:terminal.id,p_authorization_id:authorizationId,p_test_id:body.testId});
  if(result.error) return fail(500);
  if(result.data!==true) return fail(409);
  return NextResponse.json({ok:true,released:true,noAttendanceWasRecorded:true},{headers});
 } catch { return fail(500); }
}
