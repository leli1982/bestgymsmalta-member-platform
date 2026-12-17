// R17 persistent handoff acceptance only. No recognition, fingerprint, employee or attendance operation.
import type { NextRequest } from 'next/server';
import { createHash, randomBytes } from 'node:crypto';
import { getSystemContext } from '@/lib/systemAuth';
import { getSupabaseAdmin } from '@/lib/supabaseAdmin';
export const runtime='nodejs';
export const dynamic='force-dynamic';
const DB='https://vlvyqdjhzdcxatilbdiv.supabase.co',BRANCH='feature/hu20-biometric-capability',GYM='bgm-talqroqq',MODE='persistent-handoff-test';
const API='/api/staff-hu20/r17-persistent-handoff';
const HEADERS={'Cache-Control':'private, no-store, max-age=0','Pragma':'no-cache','X-Robots-Tag':'noindex','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff'};
type Row=Record<string,unknown>;
const row=(x:unknown):x is Row=>!!x&&typeof x==='object'&&!Array.isArray(x);
const uuid=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(x);
const token=(x:unknown):x is string=>typeof x==='string'&&/^[0-9a-f]{64}$/.test(x);
const hash=(x:string)=>createHash('sha256').update(x,'utf8').digest('hex');
const ticketHash=(x:string)=>hash('BGM-R17-PERSISTENT-HANDOFF-V1:'+x);
const safe=(x:Row)=>x.attendancePersisted===false&&x.physicalCapture===false&&x.productionRelease===false;
const ok=(x:Row={})=>Response.json({ok:true,mode:MODE,attendancePersisted:false,physicalCapture:false,productionRelease:false,...x},{headers:HEADERS});
const fail=(status:number)=>Response.json({ok:false,error:'R17 synthetic handoff not confirmed.'},{status,headers:HEADERS});
function origin(req:Request){
 const host=process.env.VERCEL_URL;
 if(process.env.NODE_ENV!=='production'||process.env.VERCEL_ENV!=='preview'||process.env.VERCEL_GIT_COMMIT_REF!==BRANCH||process.env.SUPABASE_URL!==DB||process.env.NEXT_PUBLIC_SUPABASE_URL!==DB||process.env.BGM_HU20_TEST_ENABLED!=='true'||!host||!/^[a-z0-9-]+\.vercel\.app$/.test(host))return null;
 const expected='https://'+host;return new URL(req.url).origin===expected?expected:null;
}
async function readBody(req:Request):Promise<Row|null>{
 if(!req.body||!/^application\/json(?:\s*;|$)/i.test(req.headers.get('content-type')||''))return null;
 const rd=req.body.getReader(),chunks:Uint8Array[]=[];let size=0;
 try{for(;;){const p=await rd.read();if(p.done)break;size+=p.value.byteLength;if(size>1024){await rd.cancel();return null;}chunks.push(p.value);}const b:unknown=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(Buffer.concat(chunks)));return row(b)?b:null;}catch{return null;}finally{rd.releaseLock();}
}
const exact=(b:Row,keys:string[])=>Object.keys(b).length===keys.length&&keys.every(k=>Object.hasOwn(b,k));
const expiry=(x:unknown,seconds:number)=>typeof x==='string'&&Number.isFinite(Date.parse(x))&&Date.parse(x)>Date.now()&&Date.parse(x)<=Date.now()+seconds*1000+5000;
export async function GET(req:NextRequest){
 if(!origin(req))return fail(404);
 if(req.nextUrl.searchParams.get('page')!=='1')return ok({version:'R17-PERSISTENT-HANDOFF-V1',syntheticOnly:true});
 const actor=await getSystemContext(req);
 if(!actor||!uuid(actor.systemUserId))return fail(403);
 const admin=actor.role==='super_admin'&&actor.isSuperAdmin;
 const staff=actor.role==='gym_staff'&&!actor.isSuperAdmin&&actor.gymId===GYM;
 if(!admin&&!staff)return fail(403);
 const nonce=randomBytes(18).toString('base64');
 const controls=admin?'<label for="terminal">Stopped, verified R17 TEST terminal UUID</label><input id="terminal" autocomplete="off" maxlength="36"><button id="arm">Arm for 15 minutes</button> <button id="close">Close scope</button>':'<button id="issue">Prepare synthetic handoff</button> <button id="launch" disabled>Open installed TEST kiosk</button>';
 const script=admin?`const terminal=document.getElementById('terminal'),arm=document.getElementById('arm'),close=document.getElementById('close');async function act(op){arm.disabled=close.disabled=true;try{const b=await post({operation:op,terminalId:terminal.value.trim()});if(op==='arm'&&b.armed===true){status.textContent='Scope armed until '+new Date(b.expiresAt).toLocaleTimeString()+'. Attendance remains OFF.';}else if(op==='close'&&b.closed===true){status.textContent='Scope closed.';}else throw Error();}catch{status.textContent='Not confirmed. Check the stopped terminal and TEST scope.';}finally{arm.disabled=close.disabled=false;}}arm.onclick=()=>act('arm');close.onclick=()=>act('close');`:`const issue=document.getElementById('issue'),launch=document.getElementById('launch');let uri=null,timer;issue.onclick=async()=>{uri=null;launch.disabled=true;issue.disabled=true;clearTimeout(timer);try{const b=await post({operation:'issue'});if(typeof b.launchUri!=='string'||!new RegExp('^bgm-hu20-r17-test://handoff/[0-9a-f]{64}$').test(b.launchUri))throw Error();uri=b.launchUri;launch.disabled=false;status.textContent='Open the installed kiosk now. Ticket expires shortly.';timer=setTimeout(()=>{uri=null;launch.disabled=true;issue.disabled=false;status.textContent='Ticket expired.';},Math.min(90000,Math.max(0,Date.parse(b.expiresAt)-Date.now())));}catch{issue.disabled=false;status.textContent='Ticket not confirmed. Ask TEST Super Admin to arm the scope.';}};launch.onclick=()=>{if(!uri)return;const u=uri;uri=null;launch.disabled=true;issue.disabled=false;clearTimeout(timer);status.textContent='Handoff passed to Windows. Do not retry an uncertain result.';window.location.href=u;};`;
 const html='<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>BGM R17 isolated TEST handoff</title><style nonce="'+nonce+'">body{font:16px system-ui,sans-serif;background:#f4f4f5;color:#18181b;padding:24px}main{max-width:620px;margin:auto;background:white;border-radius:12px;padding:24px}button{background:#ffb400;color:#18181b;border:0;border-radius:6px;padding:12px 16px;font:inherit;font-weight:700;cursor:pointer}button:disabled{opacity:.5}input{box-sizing:border-box;width:100%;margin:12px 0;padding:12px}p{line-height:1.55}</style><main><small>BESTGYMSMALTA · R17 · TEST ONLY</small><h1>Isolated persistent handoff</h1><p>No fingerprint capture or attendance. Operational punch gates remain stopped. One verified disabled terminal; maximum four tickets.</p>'+controls+'<p id="status" role="status">'+(admin?'Arm only after the installed worker has verified its terminal.':'Wait until the installer has completed and the TEST administrator has armed the scope.')+'</p><p><a href="/staff">Return to TEST Staff Portal</a></p></main><script nonce="'+nonce+'">const status=document.getElementById("status");async function post(body){const r=await fetch("'+API+'",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body),cache:"no-store"});const b=await r.json();if(!r.ok||b.ok!==true||b.mode!=="'+MODE+'"||b.attendancePersisted!==false||b.physicalCapture!==false||b.productionRelease!==false)throw Error();return b;}'+script+'</script></html>';
 return new Response(html,{headers:{...HEADERS,'Content-Type':'text/html; charset=utf-8','Content-Security-Policy':"default-src 'none'; script-src 'nonce-"+nonce+"'; style-src 'nonce-"+nonce+"'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"}});
}
export async function POST(req:NextRequest){
 const host=origin(req);if(!host)return fail(404);
 const b=await readBody(req);if(!b)return fail(400);
 try{
  const op=b.operation;
  if(op==='consume'){
   if(!exact(b,['operation','ticket'])||!token(b.ticket))return fail(400);
   if(req.headers.has('origin')||req.cookies.has('bgm_system_session'))return fail(403);
   const id=req.headers.get('x-bgm-hu20-terminal-id'),auth=/^Bearer ([0-9a-f]{64})$/.exec(req.headers.get('authorization')||'');if(!uuid(id)||!auth)return fail(403);
   const r=await getSupabaseAdmin().rpc('bgm_r17_handoff_consume',{p_terminal:id,p_credential_hash:'sha256:v1:'+hash(auth[1]),p_origin:host,p_ticket_hash:ticketHash(b.ticket)});
   const x:unknown=r.data;if(r.error||!row(x)||!safe(x)||x.consumed!==true||x.syntheticOnly!==true||x.terminalId!==id||!uuid(x.scopeId)||!uuid(x.receiptId))return fail(409);
   return ok({consumed:true,syntheticOnly:true,terminalId:id,scopeId:x.scopeId,receiptId:x.receiptId});
  }
  if(op!=='arm'&&op!=='close'&&op!=='issue')return fail(400);
  if(req.headers.get('origin')!==host||req.headers.has('authorization'))return fail(403);
  const actor=await getSystemContext(req);if(!actor||!uuid(actor.systemUserId))return fail(403);
  if(op==='issue'){
   if(!exact(b,['operation']))return fail(400);
   if(actor.role!=='gym_staff'||actor.isSuperAdmin||actor.gymId!==GYM)return fail(403);
   const t=randomBytes(32).toString('hex');const r=await getSupabaseAdmin().rpc('bgm_r17_handoff_issue',{p_actor:actor.systemUserId,p_origin:host,p_ticket_hash:ticketHash(t)});
   const x:unknown=r.data;if(r.error||!row(x)||!safe(x)||x.issued!==true||!uuid(x.terminalId)||!uuid(x.scopeId)||!expiry(x.expiresAt,90))return fail(409);
   return ok({launchUri:'bgm-hu20-r17-test://handoff/'+t,expiresAt:x.expiresAt});
  }
  if(!exact(b,['operation','terminalId'])||!uuid(b.terminalId))return fail(400);
  if(actor.role!=='super_admin'||!actor.isSuperAdmin)return fail(403);
  const r=await getSupabaseAdmin().rpc('bgm_r17_handoff_admin',{p_actor:actor.systemUserId,p_action:op,p_terminal:b.terminalId,p_origin:host});
  const x:unknown=r.data;if(r.error||!row(x)||!safe(x))return fail(409);
  if(op==='close')return x.closed===true?ok({closed:true}):fail(409);
  if(x.armed!==true||x.terminalId!==b.terminalId||!uuid(x.scopeId)||!expiry(x.expiresAt,900))return fail(409);
  return ok({armed:true,terminalId:x.terminalId,scopeId:x.scopeId,expiresAt:x.expiresAt});
 }catch{return fail(409);}
}
