// R17 TEST-only synthetic integration. No production transport, biometric capture or release unlock.
import type { NextRequest } from "next/server";
import { createHash, randomBytes } from "node:crypto";
import { getSystemContext } from "@/lib/systemAuth";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
const TEST_DB = "https://vlvyqdjhzdcxatilbdiv.supabase.co";
const TEST_BRANCH = "feature/hu20-biometric-capability";
const GYM = "bgm-talqroqq";
const FIXTURE = "SYNTHETIC-NOT-A-FINGERPRINT-R17";
const MODE = "synthetic-test";
type Row = Record<string, unknown>;
const isRow = (v: unknown): v is Row => !!v && typeof v === "object" && !Array.isArray(v);
const uuid = (v: unknown): v is string => typeof v === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(v);
const token = (v: unknown): v is string => typeof v === "string" && /^[0-9a-f]{64}$/.test(v);
const reason = (v: unknown): v is string => typeof v === "string" && v.trim().length >= 10 && v.trim().length <= 500 && !/[\x00-\x1f\x7f]/.test(v);
const hash = (v: string) => createHash("sha256").update(v, "utf8").digest("hex");
const issue = () => randomBytes(32).toString("hex");
function origin(req: Request): string | null {
  const host = process.env.VERCEL_URL;
  if (process.env.NODE_ENV !== "production" || process.env.VERCEL_ENV !== "preview" ||
      process.env.VERCEL_GIT_COMMIT_REF !== TEST_BRANCH ||
      process.env.SUPABASE_URL !== TEST_DB || process.env.NEXT_PUBLIC_SUPABASE_URL !== TEST_DB ||
      process.env.BGM_HU20_TEST_ENABLED !== "true" ||
      !host || !/^[a-z0-9-]+\.vercel\.app$/.test(host)) return null;
  const expected = "https://" + host;
  return new URL(req.url).origin === expected ? expected : null;
}
function json(value: Row, status = 200) {
  return Response.json(value, {status, headers: {"Cache-Control":"private, no-store, max-age=0","Pragma":"no-cache","X-Robots-Tag":"noindex"}});
}
const unavailable = () => json({ok:false,error:"R17 TEST unavailable."},404);
const denied = () => json({ok:false,error:"Not authorized."},403);
const invalid = () => json({ok:false,error:"Invalid TEST request."},400);
const rejected = () => json({ok:false,error:"TEST operation not confirmed."},409);
const ok = (v: Row = {}, status = 200) => json({ok:true,mode:MODE,...v},status);
function exact(b: Row, keys: string[]) {
  return Object.keys(b).length === keys.length + 1 && keys.every(k => Object.hasOwn(b,k));
}
async function body(req: Request): Promise<Row|null> {
  if (!req.body || !/^application\/json(?:\s*;|$)/i.test(req.headers.get("content-type") || "")) return null;
  const reader = req.body.getReader(), chunks: Uint8Array[] = [];
  let size = 0;
  try {
    for (;;) {
      const part = await reader.read();
      if (part.done) break;
      size += part.value.byteLength;
      if (size > 2048) { await reader.cancel(); return null; }
      chunks.push(part.value);
    }
    const value: unknown = JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(Buffer.concat(chunks)));
    return isRow(value) ? value : null;
  } catch { return null; } finally { reader.releaseLock(); }
}
function one(value: unknown): Row {
  const r = Array.isArray(value) ? (value.length === 1 ? value[0] : null) : value;
  if (!isRow(r)) throw new Error("Unconfirmed TEST result");
  return r;
}
const nativeOps = new Set(["verify","consume","begin","complete","release","display","check-hold","enrollment-context","enrollment-submit"]);
const adminOps = new Set(["inventory","register","revoke","stop","enrollment-issue","enrollment-status","enrollment-approve","withdraw","review","resolve-hold"]);

export async function GET(req: NextRequest) {
  if (!origin(req)) return unavailable();
  return ok({version:"R17",physicalCapture:false,productionRelease:false});
}
export async function POST(req: NextRequest) {
  const host = origin(req);
  if (!host) return unavailable(); // Before any auth or DB call.
  const b = await body(req);
  if (!b || typeof b.operation !== "string") return invalid();
  const op = b.operation;
  const native = nativeOps.has(op), administrator = adminOps.has(op);
  if (!native && !administrator && op !== "launch") return invalid();
  try {
    let identity: Row = {};
    if (native) {
      // Preview protection may require its own deployment-scoped cookie. It is never application auth.
      // Reject BGM browser sessions; the native operation still requires the independent terminal secret.
      if (req.headers.has("origin") || req.cookies.has("bgm_system_session")) return denied();
      const id = req.headers.get("x-bgm-hu20-terminal-id");
      const auth = /^Bearer ([0-9a-f]{64})$/.exec(req.headers.get("authorization") || "");
      if (!uuid(id) || !auth) return denied();
      identity = {p_terminal:id,p_credential_hash:"sha256:v1:" + hash(auth[1])};
    } else {
      if (req.headers.get("origin") !== host || req.headers.has("authorization")) return denied();
      const actor = await getSystemContext(req);
      if (!actor || !uuid(actor.systemUserId)) return denied();
      if (administrator ? !(actor.isSuperAdmin && actor.role === "super_admin") :
          !(actor.role === "gym_staff" && !actor.isSuperAdmin && actor.gymId === GYM)) return denied();
      identity = {p_actor:actor.systemUserId};
    }
    const db = getSupabaseAdmin();
    // Only explicit server-selected RPC names and argument shapes below.
    const rpc = async (name: string, args: Row = {}) => {
      const r = await db.rpc("bgm_hu20_live_" + name,{...identity,...args});
      if (r.error) throw new Error("Rejected TEST operation");
      return one(r.data);
    };
    switch (op) {
      case "inventory": {
        if (!exact(b,[])) return invalid();
        const r = await rpc("terminal_inventory");
        if (typeof r.global_enabled !== "boolean" || !Array.isArray(r.gyms) || !Array.isArray(r.terminals)) return rejected();
        const gyms = r.gyms.filter(x => isRow(x) && x.gym_id === GYM);
        const terminals = r.terminals.filter(x => isRow(x) && x.gym_id === GYM && x.protocol_valid === true);
        const allowed = await db.from("bgm_hu20_r16_test_employees").select("employee_id");
        if (allowed.error || allowed.data.length !== 3 || !allowed.data.every(x => uuid(x.employee_id))) return rejected();
        const staff = await db.from("bgm_staff_employees").select("id,first_name,surname,active").in("id",allowed.data.map(x=>x.employee_id));
        if (staff.error || staff.data.length !== 3) return rejected();
        return ok({globalEnabled:r.global_enabled,gyms,terminals,employees:staff.data.map(x=>({id:x.id,label:x.first_name+" "+x.surname,active:x.active}))});
      }
      case "register": {
        if (!exact(b,["name"]) || typeof b.name !== "string" || !/^R17 TEST [A-Za-z0-9][A-Za-z0-9 _.-]{0,60}$/.test(b.name)) return invalid();
        const secret = issue();
        const r = await rpc("register_terminal",{p_gym:GYM,p_name:b.name,p_credential_hash:"sha256:v1:"+hash(secret)});
        if (!uuid(r.terminal_id) || r.gym_id !== GYM || r.enabled !== false) return rejected();
        return ok({terminalId:r.terminal_id,gymId:GYM,terminalSecret:secret,enabled:false},201);
      }
      case "verify": {
        if (!exact(b,[])) return invalid();
        const r = await rpc("verify_terminal");
        if (r.terminal_id !== identity.p_terminal || r.gym_id !== GYM || r.verified !== true) return rejected();
        return ok({terminalId:r.terminal_id,gymId:GYM,verified:true,attendanceEnabled:false});
      }
      case "revoke": {
        if (!exact(b,["terminalId"]) || !uuid(b.terminalId)) return invalid();
        const r = await rpc("revoke_terminal",{p_terminal:b.terminalId});
        if (r.terminal_id !== b.terminalId || r.enabled !== false) return rejected();
        return ok({terminalId:b.terminalId,enabled:false});
      }
      case "stop": {
        if (!exact(b,["scope","target","reason"]) || !reason(b.reason)) return invalid();
        if (!((b.scope === "global" && b.target === "global") || (b.scope === "gym" && b.target === GYM) || (b.scope === "terminal" && uuid(b.target)))) return invalid();
        const r = await rpc("set_scope",{p_scope:b.scope,p_target:b.target,p_enabled:false,p_reason:b.reason.trim()});
        if (r.scope !== b.scope || r.target !== b.target || r.enabled !== false) return rejected();
        return ok({scope:r.scope,target:r.target,enabled:false});
      }
      case "launch": {
        if (!exact(b,[])) return invalid();
        const ticket = issue(), r = await rpc("issue_launch",{p_token_hash:hash(ticket)});
        if (r.issued !== true || r.gym_id !== GYM) return rejected();
        return ok({launchUri:"bgm-hu20-r17-test://launch/"+ticket});
      }
      case "consume": {
        if (!exact(b,["ticket"]) || !token(b.ticket)) return invalid();
        const r = await rpc("consume_launch",{p_token_hash:hash(b.ticket)});
        if (!uuid(r.launch_id) || r.terminal_id !== identity.p_terminal || r.gym_id !== GYM) return rejected();
        return ok({launchId:r.launch_id,terminalId:r.terminal_id,gymId:GYM,attendanceEnabled:false});
      }
      case "begin": {
        if (!exact(b,["launchId"]) || !uuid(b.launchId)) return invalid();
        const r = await rpc("begin_recognition",{p_launch:b.launchId});
        if (!uuid(r.recognition_id) || typeof r.expires_at !== "string" || !Array.isArray(r.roster) || r.roster.length < 1 || r.roster.length > 3) return rejected();
        const aliases: string[] = [];
        for (const x of r.roster) {
          if (!isRow(x) || !uuid(x.alias) || aliases.includes(x.alias) || x.encrypted_template !== FIXTURE) return rejected();
          aliases.push(x.alias);
        }
        // Never return stored templates or real employee identifiers to the synthetic client.
        return ok({recognitionId:r.recognition_id,expiresAt:r.expires_at,aliases,syntheticOnly:true});
      }
      case "complete": {
        if (!exact(b,["recognitionId","result","credentialId"]) || !uuid(b.recognitionId) ||
            !["one_match","no_match","ambiguous"].includes(String(b.result)) ||
            (b.result === "one_match" ? !uuid(b.credentialId) : b.credentialId !== null)) return invalid();
        const r = await rpc("complete_recognition",{p_recognition:b.recognitionId,p_result:b.result,p_alias:b.credentialId});
        if (r.recognition_id !== b.recognitionId) return rejected();
        if (b.result !== "one_match") return r.outcome === b.result ? ok({outcome:r.outcome,attendanceRecorded:false}) : rejected();
        if (r.outcome === "duplicate_ignored") return ok({outcome:r.outcome,attendanceRecorded:false});
        if (!["clocked_in","clocked_out"].includes(String(r.outcome)) || !uuid(r.punch_event_id) || !uuid(r.session_id) || typeof r.recorded_at !== "string") return rejected();
        return ok({outcome:r.outcome,attendanceRecorded:true,punchEventId:r.punch_event_id,sessionId:r.session_id,recordedAt:r.recorded_at});
      }
      case "release": {
        if (!exact(b,["recognitionId"]) || !uuid(b.recognitionId)) return invalid();
        const r = await rpc("release_recognition",{p_recognition:b.recognitionId});
        if (r.recognition_id !== b.recognitionId || r.released !== true) return rejected();
        return ok({recognitionId:r.recognition_id,released:true,noAttendanceRecorded:true});
      }
      case "display": {
        if (!exact(b,["recognitionId","eventId"]) || !uuid(b.recognitionId) || !uuid(b.eventId)) return invalid();
        const r = await rpc("punch_display",{p_recognition:b.recognitionId,p_event:b.eventId});
        if (r.recognition_id !== b.recognitionId || r.event_id !== b.eventId || r.photo_path !== null || typeof r.employee_name !== "string" || typeof r.gym_name !== "string") return rejected();
        return ok({recognitionId:r.recognition_id,eventId:r.event_id,employeeName:r.employee_name,gymName:r.gym_name,staffRef:r.staff_ref,recordedAt:r.recorded_at,photo:null});
      }
      case "review": {
        if (!exact(b,["recognitionId","terminalId"]) || !uuid(b.recognitionId) || !uuid(b.terminalId)) return invalid();
        const r = await rpc("review_attendance",{p_recognition:b.recognitionId,p_terminal:b.terminalId});
        if (r.recognition_id !== b.recognitionId || r.terminal_id !== b.terminalId) return rejected();
        return ok({recognitionId:r.recognition_id,terminalId:r.terminal_id,status:r.status,eventId:r.event_id,automaticRetryAllowed:false});
      }
      case "resolve-hold": {
        if (!exact(b,["recognitionId","terminalId","status","eventId","reason"]) || !uuid(b.recognitionId) || !uuid(b.terminalId) || !reason(b.reason) ||
          !["committed_in","committed_out","duplicate_ignored","closed_without_punch","pending"].includes(String(b.status)) ||
          (String(b.status).startsWith("committed_") ? !uuid(b.eventId) : b.eventId !== null)) return invalid();
        const r = await rpc("resolve_hold",{p_recognition:b.recognitionId,p_terminal:b.terminalId,p_expected_status:b.status,p_expected_event:b.eventId,p_reason:b.reason.trim()});
        if (r.recognition_id !== b.recognitionId || r.terminal_id !== b.terminalId || !uuid(r.resolution_id)) return rejected();
        return ok({recognitionId:r.recognition_id,terminalId:r.terminal_id,resolutionId:r.resolution_id,status:r.status,eventId:r.event_id,automaticRetryAllowed:false});
      }
      case "check-hold": {
        if (!exact(b,["recognitionId"]) || !uuid(b.recognitionId)) return invalid();
        const r = await rpc("check_hold",{p_recognition:b.recognitionId});
        if (r.recognition_id !== b.recognitionId || r.terminal_id !== identity.p_terminal || typeof r.cleared !== "boolean" || (r.cleared ? !uuid(r.resolution_id) : r.resolution_id !== null)) return rejected();
        return ok({recognitionId:r.recognition_id,terminalId:r.terminal_id,cleared:r.cleared,resolutionId:r.resolution_id,automaticRetryAllowed:false});
      }
      case "enrollment-issue": {
        if (!exact(b,["employeeId","terminalId","reason"]) || !uuid(b.employeeId) || !uuid(b.terminalId) || !reason(b.reason)) return invalid();
        const secret = issue();
        const r = await rpc("issue_enrollment",{p_employee:b.employeeId,p_terminal:b.terminalId,p_token_hash:hash(secret),p_reason:b.reason.trim()});
        if (!uuid(r.challenge_id) || typeof r.expires_at !== "string") return rejected();
        return ok({challengeId:r.challenge_id,token:secret,expiresAt:r.expires_at,syntheticOnly:true});
      }
      case "enrollment-context": {
        if (!exact(b,["token"]) || !token(b.token)) return invalid();
        const r = await rpc("enrollment_capture_context",{p_token_hash:hash(b.token)});
        if (!uuid(r.challenge_id) || !uuid(r.credential_id) || typeof r.roster_digest !== "string" || !/^[0-9a-f]{64}$/.test(r.roster_digest) || !Array.isArray(r.roster) ||
            !r.roster.every(x=>isRow(x)&&x.encrypted_template===FIXTURE)) return rejected();
        return ok({challengeId:r.challenge_id,credentialId:r.credential_id,expiresAt:r.expires_at,rosterDigest:r.roster_digest,syntheticOnly:true});
      }
      case "enrollment-submit": {
        // No biometric bytes can be submitted. Fixed synthetic fixture only.
        if (!exact(b,["token","challengeId","credentialId","rosterDigest"]) || !token(b.token) || !uuid(b.challengeId) || !uuid(b.credentialId) || !token(b.rosterDigest)) return invalid();
        const r = await rpc("commit_reviewable_enrollment",{p_token_hash:hash(b.token),p_challenge:b.challengeId,p_credential:b.credentialId,p_roster_digest:b.rosterDigest,p_encrypted:FIXTURE});
        if (r.challenge_id !== b.challengeId || r.credential_id !== b.credentialId || r.eligible !== false) return rejected();
        return ok({challengeId:r.challenge_id,credentialId:r.credential_id,eligible:false,syntheticOnly:true});
      }
      case "enrollment-status": {
        if (!exact(b,["challengeId"]) || !uuid(b.challengeId)) return invalid();
        const r = await rpc("enrollment_status",{p_challenge:b.challengeId});
        if (r.challenge_id !== b.challengeId || !uuid(r.employee_id) || typeof r.reviewable !== "boolean") return rejected();
        return ok({challengeId:r.challenge_id,employeeId:r.employee_id,status:r.status,reviewable:r.reviewable});
      }
      case "enrollment-approve": {
        if (!exact(b,["challengeId","employeeId","reason"]) || !uuid(b.challengeId) || !uuid(b.employeeId) || !reason(b.reason)) return invalid();
        const r = await rpc("approve_enrollment",{p_challenge:b.challengeId,p_employee:b.employeeId,p_reason:b.reason.trim()});
        if (r.challenge_id !== b.challengeId || r.employee_id !== b.employeeId || r.eligible !== true) return rejected();
        return ok({challengeId:r.challenge_id,employeeId:r.employee_id,eligible:true,syntheticOnly:true});
      }
      case "withdraw": {
        if (!exact(b,["employeeId","reason"]) || !uuid(b.employeeId) || !reason(b.reason)) return invalid();
        const r = await rpc("withdraw_employee",{p_employee:b.employeeId,p_reason:b.reason.trim()});
        if (r.employee_id !== b.employeeId || r.eligible !== false || typeof r.revoked_count !== "number") return rejected();
        return ok({employeeId:r.employee_id,eligible:false,revokedCount:r.revoked_count,changed:r.changed});
      }
      default: return invalid();
    }
  } catch { return rejected(); }
}
