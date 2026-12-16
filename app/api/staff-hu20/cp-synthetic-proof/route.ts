// CP-only synthetic rollback proof. Never changes the operational Staff Portal.
import type { NextRequest } from "next/server";
import { createHash, randomBytes } from "node:crypto";
import { getSystemContext } from "@/lib/systemAuth";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
const TEST_DB = "https://vlvyqdjhzdcxatilbdiv.supabase.co";
const TEST_BRANCH = "feature/hu20-biometric-capability";
const MODE = "synthetic-rollback-proof";
const GYM = "bgm-talqroqq";
const API = "/api/staff-hu20/cp-synthetic-proof";
const hash = (value:string) => createHash("sha256").update(value,"utf8").digest("hex");
const proofHash = (token:string) => hash("BGM-CP-SYNTHETIC-V1:"+token);
const uuid = (v:unknown): v is string => typeof v==="string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(v);
const token = (v:unknown): v is string => typeof v==="string" && /^[0-9a-f]{64}$/.test(v);
type Row=Record<string,unknown>;
const row=(v:unknown):v is Row=>!!v&&typeof v==="object"&&!Array.isArray(v);
const headers={"Cache-Control":"private, no-store, max-age=0","Pragma":"no-cache","X-Robots-Tag":"noindex","Referrer-Policy":"no-referrer","X-Content-Type-Options":"nosniff"};
function origin(req:Request) {
 const host=process.env.VERCEL_URL;
 if(process.env.NODE_ENV!=="production"||process.env.VERCEL_ENV!=="preview"||
 process.env.VERCEL_GIT_COMMIT_REF!==TEST_BRANCH||
 process.env.SUPABASE_URL!==TEST_DB||process.env.NEXT_PUBLIC_SUPABASE_URL!==TEST_DB||
 process.env.BGM_HU20_TEST_ENABLED!=="true"||!host||!/^[a-z0-9-]+\.vercel\.app$/.test(host)) return null;
 const expected="https://"+host;
 return new URL(req.url).origin===expected?expected:null;
}
function json(value:Row,status=200){return Response.json(value,{status,headers});}
function fail(status:number){return json({ok:false,error:"CP TEST proof not confirmed."},status);}
async function body(req:Request):Promise<Row|null>{
 if(!req.body||!/^application\/json(?:\s*;|$)/i.test(req.headers.get("content-type")||""))return null;
 const reader=req.body.getReader(), chunks:Uint8Array[]=[];let size=0;
 try{for(;;){const part=await reader.read();if(part.done)break;size+=part.value.byteLength;if(size>1024){await reader.cancel();return null;}chunks.push(part.value);}
 const value:unknown=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(Buffer.concat(chunks)));return row(value)?value:null;
 }catch{return null;}finally{reader.releaseLock();}
}
export async function GET(req:NextRequest){
 if(!origin(req))return fail(404);
 if(req.nextUrl.searchParams.get("page")!=="1")return json({ok:true,mode:MODE,version:"CP-S1",physicalCapture:false,productionRelease:false,attendancePersisted:false});
 const user=await getSystemContext(req);
 if(!user||user.role!=="gym_staff"||user.isSuperAdmin||user.gymId!==GYM||!uuid(user.systemUserId))return fail(403);
 const nonce=randomBytes(18).toString("base64");
 const html='<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>BGM CP synthetic proof</title><style nonce="'+nonce+'">body{font:16px system-ui,sans-serif;background:#f4f4f5;color:#18181b;padding:24px}main{max-width:620px;margin:auto;background:white;border-radius:16px;padding:24px}button{background:#ffb400;color:#18181b;border:0;border-radius:8px;padding:12px 18px;font:inherit;font-weight:700;cursor:pointer}input{box-sizing:border-box;width:100%;margin:16px 0;padding:12px;border:1px solid #71717a;border-radius:6px;color:#18181b;background:white}p{line-height:1.55}small{color:#52525b}</style><main><small>BESTGYMSMALTA · TEST ONLY · CP-S1</small><h1>Synthetic attendance proof</h1><p>Use only the CP proof runner. This creates a single-use ticket valid for 90 seconds. No fingerprint capture or committed attendance. V11.1 remains locked.</p><button id="issue">Generate proof ticket</button><input id="ticket" type="password" readonly aria-label="Temporary proof ticket" autocomplete="off"><button id="copy" disabled>Copy ticket</button> <button id="clear" disabled>Clear</button><p id="status" role="status">Prepare the CP runner before generating a ticket.</p><p><a href="/staff">Return to TEST Staff Portal</a></p></main><script nonce="'+nonce+'">const issue=document.getElementById("issue"),ticket=document.getElementById("ticket"),copy=document.getElementById("copy"),clear=document.getElementById("clear"),status=document.getElementById("status");let timer;function reset(){ticket.value="";copy.disabled=true;clear.disabled=true;clearTimeout(timer);}issue.onclick=async()=>{reset();issue.disabled=true;status.textContent="Requesting ticket…";try{const r=await fetch("'+API+'",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({operation:"issue"}),cache:"no-store"});const b=await r.json();if(!r.ok||b.ok!==true||b.mode!=="'+MODE+'"||!/^[0-9a-f]{64}$/.test(b.ticket))throw Error();ticket.value=b.ticket;copy.disabled=false;clear.disabled=false;status.textContent="Copy this ticket directly into the CP runner. Expires in 90 seconds.";timer=setTimeout(()=>{reset();status.textContent="Ticket expired. Generate a fresh one only if the previous proof was not submitted.";},90000);}catch{status.textContent="Ticket not confirmed. Check TEST staff login.";}finally{issue.disabled=false;}};copy.onclick=async()=>{try{await navigator.clipboard.writeText(ticket.value);status.textContent="Copied. Paste into the CP runner now.";}catch{status.textContent="Clipboard unavailable.";}};clear.onclick=()=>{reset();status.textContent="Ticket cleared.";};</script></html>';
 return new Response(html,{headers:{...headers,"Content-Type":"text/html; charset=utf-8","Content-Security-Policy":"default-src 'none'; script-src 'nonce-"+nonce+"'; style-src 'nonce-"+nonce+"'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"}});
}
export async function POST(req:NextRequest){
 const host=origin(req);if(!host)return fail(404);
 const b=await body(req);if(!b)return fail(400);
 try{
  if(b.operation==="issue"&&Object.keys(b).length===1){
   if(req.headers.get("origin")!==host||req.headers.has("authorization"))return fail(403);
   const user=await getSystemContext(req);
   if(!user||user.role!=="gym_staff"||user.isSuperAdmin||user.gymId!==GYM||!uuid(user.systemUserId))return fail(403);
   const t=randomBytes(32).toString("hex");
   const result=await getSupabaseAdmin().rpc("bgm_hu20_test_issue_portal_launch",{p_user_id:user.systemUserId,p_token_hash:proofHash(t)});
   if(result.error)return fail(409);
   return json({ok:true,mode:MODE,ticket:t,expiresInSeconds:90});
  }
  if(b.operation==="run"&&Object.keys(b).length===2&&token(b.ticket)){
   if(req.headers.has("origin")||req.cookies.has("bgm_system_session"))return fail(403);
   const id=req.headers.get("x-bgm-hu20-terminal-id"),auth=/^Bearer ([0-9a-f]{64})$/.exec(req.headers.get("authorization")||"");
   if(!uuid(id)||!auth)return fail(403);
   const r=await getSupabaseAdmin().rpc("bgm_hu20_cp_synthetic_proof",{p_terminal:id,p_credential_hash:"sha256:v1:"+hash(auth[1]),p_ticket_hash:proofHash(b.ticket)});
   const v:unknown=r.data;
   if(r.error||!row(v)||v.ok!==true||v.mode!==MODE||v.terminalId!==id||v.clockIn!==true||v.clockOut!==true||v.rolledBack!==true||v.attendancePersisted!==false||v.physicalCapture!==false||v.productionRelease!==false)return fail(409);
   return json({ok:true,mode:MODE,terminalId:id,clockIn:true,clockOut:true,rolledBack:true,attendancePersisted:false,physicalCapture:false,productionRelease:false});
  }
  return fail(400);
 }catch{return fail(409);}
}
