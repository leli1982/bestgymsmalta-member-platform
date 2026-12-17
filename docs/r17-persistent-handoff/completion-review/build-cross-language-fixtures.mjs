import { writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
import { classifyGeneratedCompletion as classify } from './completion-receipt.mjs';
const id=n=>`00000000-0000-4000-8000-${String(n).padStart(12,'0')}`;
const now=Date.parse('2026-01-01T10:00:30.000Z');const fmt=t=>new Date(t).toISOString();
const expected={recognitionId:id(1),launchId:id(2),terminalId:id(3),result:'one_match',issuedAt:now-10000,expiresAt:now+20000};
const receipt={recognitionId:id(1),launchId:id(2),terminalId:id(3),outcome:'clocked_in',attendanceRecorded:true,generatedOnly:true,completedAt:fmt(now-1000),punchEventId:id(4),sessionId:id(5)};
const cases=[];
function add(name,r,e=expected,t=now,ok=false,eventIdsIncluded=false){
 const result=classify(r,e,t);const state=ok?'confirmed':'review_required';assert.equal(result.state,state,name);assert.equal(result.allowAutomaticRetry,false,name);
 if(ok)assert.equal(Object.hasOwn(result.receipt,'punchEventId'),eventIdsIncluded,name);
 cases.push({name,receipt:r,expected:e,now:t,state,outcome:ok?r.outcome:null,attendanceRecorded:ok?r.attendanceRecorded:false,eventIdsIncluded});
}
add('clock-in',receipt,expected,now,true,true);
add('clock-out',{...receipt,outcome:'clocked_out'},expected,now,true,true);
add('late valid receipt',receipt,expected,now+60000,true,true);
add('duplicate',{...receipt,outcome:'duplicate_ignored',attendanceRecorded:false},expected,now,true,false);
for(const key of ['recognitionId','launchId','terminalId']){add('wrong '+key,{...receipt,[key]:id(9)});const copy={...receipt};delete copy[key];add('missing '+key,copy);}
for(const outcome of ['no_match','ambiguous','cancelled']){
 const r={recognitionId:id(1),launchId:id(2),terminalId:id(3),outcome,attendanceRecorded:false,generatedOnly:true,completedAt:fmt(now-1000)};
 add(outcome,r,{...expected,result:outcome},now,true,false);
 add(outcome+' extra event',{...r,punchEventId:id(4)},{...expected,result:outcome});
 add(outcome+' wrong response',receipt,{...expected,result:outcome});
}
add('duplicate with attendance',{...receipt,outcome:'duplicate_ignored'});
add('nonboolean attendance',{...receipt,attendanceRecorded:'true'});
add('clock-in without attendance',{...receipt,attendanceRecorded:false});
add('missing event id',{...receipt,punchEventId:null});
add('invalid session id',{...receipt,sessionId:'invalid'});
add('stale completion',{...receipt,completedAt:fmt(expected.issuedAt-1)});
add('past deadline',{...receipt,completedAt:fmt(expected.expiresAt)},expected,now+30000);
add('future completion',{...receipt,completedAt:fmt(now+1)});
add('invalid calendar date',{...receipt,completedAt:'2026-02-30T10:00:00.000Z'});
add('unknown field',{...receipt,extra:true});
add('runtime mode disabled',{...receipt,generatedOnly:false});
add('unknown or unconfirmed response',null);
add('invalid expected window',receipt,{...expected,expiresAt:now+60000});
add('wrong case outcome',{...receipt,outcome:'CLOCKED_IN'});
add('wrong case field name',Object.fromEntries(Object.entries(receipt).map(([k,v])=>[k==='recognitionId'?'RecognitionId':k,v])));
writeFileSync(fileURLToPath(new URL('./generated-metadata-fixtures.json',import.meta.url)),JSON.stringify(cases,null,2)+'\n');
console.log(`PASS: ${cases.length} fixed cross-language metadata fixtures validated in JavaScript.`);
