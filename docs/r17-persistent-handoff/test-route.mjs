import {readFileSync,writeFileSync,unlinkSync} from 'node:fs';
import assert from 'node:assert/strict';
const origin='https://synthetic-preview.vercel.app',id='11111111-1111-4111-8111-111111111111',actorId='22222222-2222-4222-8222-222222222222',receipt='33333333-3333-4333-8333-333333333333';
Object.assign(process.env,{NODE_ENV:'production',VERCEL_ENV:'preview',VERCEL_GIT_COMMIT_REF:'feature/hu20-biometric-capability',VERCEL_URL:'synthetic-preview.vercel.app',SUPABASE_URL:'https://vlvyqdjhzdcxatilbdiv.supabase.co',NEXT_PUBLIC_SUPABASE_URL:'https://vlvyqdjhzdcxatilbdiv.supabase.co',BGM_HU20_TEST_ENABLED:'true'});
let calls=[], actor=null,result=null;globalThis.__handoffMock={auth:async()=>actor,rpc:async (n,a)=>{calls.push([n,a]);return result;}};
let source=readFileSync(new URL('../../app/api/staff-hu20/r17-persistent-handoff/route.ts',import.meta.url),'utf8').replace("import { getSystemContext } from '@/lib/systemAuth';","const getSystemContext=globalThis.__handoffMock.auth;").replace("import { getSupabaseAdmin } from '@/lib/supabaseAdmin';","const getSupabaseAdmin=()=>({rpc:globalThis.__handoffMock.rpc});");
const path=new URL('./.route-test.mts',import.meta.url);writeFileSync(path,source);let n=0;
try{
 const {GET,POST}=await import(path.href);
 function req(body,headers={},url=origin+'/api/staff-hu20/r17-persistent-handoff'){const r=new Request(url,{method:body===null?'GET':'POST',headers:{'Content-Type':'application/json',...headers},...(body===null?{}:{body:JSON.stringify(body)})});r.nextUrl=new URL(url);r.cookies={has:k=>r.headers.get('cookie')?.includes(k+'=')||false};return r;}
 const check=async(r,status)=>{assert.equal(r.status,status);n++;return await r.json();};
 const native={'Authorization':'Bearer '+'a'.repeat(64),'x-bgm-hu20-terminal-id':id};const browser={origin};const safe={attendancePersisted:false,physicalCapture:false,productionRelease:false};
 await check(await GET(req(null)),200);await check(await GET(req(null,{},'https://other.invalid/api/staff-hu20/r17-persistent-handoff')),404);
 process.env.VERCEL_ENV='production';await check(await POST(req({operation:'issue'},browser)),404);process.env.VERCEL_ENV='preview';assert.equal(calls.length,0);
 await check(await POST(req({operation:'consume',ticket:'b'.repeat(64)})),403);await check(await POST(req({operation:'consume',ticket:'b'.repeat(64)},{...native,origin})),403);await check(await POST(req({operation:'consume',ticket:'b'.repeat(64)},{...native,cookie:'bgm_system_session=foo'})),403);
 await check(await POST(req({operation:'begin',launchId:id},native)),400);await check(await POST(req({operation:'consume',ticket:'b'.repeat(64),result:'one_match'},native)),400);assert.equal(calls.length,0);
 await check(await POST(req({operation:'issue'},browser)),403);actor={systemUserId:actorId,role:'gym_staff',gymId:'elsewhere',isSuperAdmin:false};await check(await POST(req({operation:'issue'},browser)),403);
 actor={systemUserId:actorId,role:'gym_staff',gymId:'bgm-talqroqq',isSuperAdmin:false};await check(await POST(req({operation:'arm',terminalId:id},browser)),403);assert.equal(calls.length,0);
 result={data:{...safe,issued:true,terminalId:id,scopeId:receipt,expiresAt:new Date(Date.now()+90000).toISOString()}};let x=await check(await POST(req({operation:'issue'},browser)),200);assert.match(x.launchUri,/^bgm-hu20-r17-test:\/\/handoff\/[0-9a-f]{64}$/);assert.equal(calls.at(-1)[0],'bgm_r17_handoff_issue');assert.notEqual(calls.at(-1)[1].p_ticket_hash,x.launchUri.split('/').at(-1));
 const page=await GET(req(null,{},origin+'/api/staff-hu20/r17-persistent-handoff?page=1'));assert.equal(page.status,200);const html=await page.text();const js=html.match(/<script nonce="[^"]+">([\s\S]*)<\/script>/)[1];new Function(js);n++;
 result={data:{...safe,consumed:true,syntheticOnly:true,terminalId:id,scopeId:id,receiptId:receipt}};await check(await POST(req({operation:'consume',ticket:'b'.repeat(64)},native)),200);assert.equal(calls.at(-1)[0],'bgm_r17_handoff_consume');
 result={data:{...result.data,attendancePersisted:true}};await check(await POST(req({operation:'consume',ticket:'b'.repeat(64)},native)),409);
 actor={systemUserId:actorId,role:'super_admin',isSuperAdmin:true};result={data:{...safe,armed:true,terminalId:id,scopeId:receipt,expiresAt:new Date(Date.now()+900000).toISOString()}};await check(await POST(req({operation:'arm',terminalId:id},browser)),200);assert.equal(calls.at(-1)[0],'bgm_r17_handoff_admin');await check(await POST(req({operation:'issue'},browser)),403);
 const page2=await GET(req(null,{},origin+'/api/staff-hu20/r17-persistent-handoff?page=1'));assert.equal(page2.status,200);new Function((await page2.text()).match(/<script nonce="[^"]+">([\s\S]*)<\/script>/)[1]);n++;
 console.log('PASS',n,'isolated API/HTML checks with generated metadata and mocked RPC; no network, biometric, employee data or attendance.');
}finally{unlinkSync(path);delete globalThis.__handoffMock;}
