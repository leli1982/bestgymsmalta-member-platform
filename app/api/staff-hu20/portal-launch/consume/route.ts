import { NextRequest, NextResponse } from "next/server";
import { createHash } from "node:crypto";
import { authenticateHu20Terminal, isHu20TestRequestEnabled } from "@/lib/hu20TerminalServer";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
export const runtime = "nodejs";
export const dynamic = "force-dynamic";
const headers = { "Cache-Control": "private, no-store, max-age=0" };
function fail(error:string,status:number) { return NextResponse.json({ok:false,error},{status,headers}); }
function enabled() { return isHu20TestRequestEnabled() && ["BGM_HU20_CONTINUOUS_TEST_ENABLED","BGM_HU20_KIOSK_TEST_ENABLED","BGM_HU20_RECOGNITION_TEST_ENABLED","BGM_HU20_ATTENDANCE_TEST_ENABLED"].every(k=>process.env[k]==="true"); }
function hash(token:string) { return createHash("sha256").update(token).digest("hex"); }
export async function POST(request:NextRequest) {
 if(!enabled()) return fail("Punch Clock launch unavailable.",404);
 try {
  const terminal=await authenticateHu20Terminal(request);
  if(!terminal) return fail("Registered terminal authentication failed.",401);
  const raw=await request.text();
  if(raw.length>256) return fail("Invalid launch request.",400);
  const body=JSON.parse(raw);
  if(typeof body?.ticket!=="string"||! /^[0-9a-f]{64}$/.test(body.ticket)) return fail("Invalid launch request.",400);
  const result=await getSupabaseAdmin().rpc("bgm_hu20_test_consume_portal_launch",{p_terminal_id:terminal.id,p_token_hash:hash(body.ticket)});
  if(result.error?.code==="P0003") return fail("This computer belongs to a different gym. Log into the correct Staff Portal.",409);
  if(result.error?.code==="P0004") return fail("Ask Super Admin to authorize this terminal.",409);
  if(result.error?.code==="P0001") return fail("Launch request expired or already used. Click Punch Clock again.",409);
  if(result.error?.code==="42501") return fail("Staff authorization changed. Log in again.",403);
  if(result.error) throw result.error;
  const row=Array.isArray(result.data)?result.data[0]:result.data;
  if(!row?.authorization_id || row.gym_id!==terminal.gymId) throw new Error("Unconfirmed launch");
  return NextResponse.json({ok:true,fictionalTestOnly:true,terminalId:terminal.id,gymId:terminal.gymId,authorizationId:row.authorization_id},{headers});
 } catch { return fail("Could not verify local Punch Clock launch.",500); }
}
