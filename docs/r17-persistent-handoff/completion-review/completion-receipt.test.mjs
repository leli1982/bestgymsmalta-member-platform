import { test } from 'node:test';
import assert from 'node:assert/strict';
import { assertRuntimeRelease, validateCompletionReceipt as validate, classifyGeneratedCompletion as classify } from './completion-receipt.mjs';
const id = n => `00000000-0000-4000-8000-${String(n).padStart(12,'0')}`;
const now = Date.parse('2026-01-01T10:00:30.000Z');
const fmt = t => new Date(t).toISOString();
const expected = {recognitionId:id(1),launchId:id(2),terminalId:id(3),result:'one_match',issuedAt:now-10000,expiresAt:now+20000};
const receipt = {recognitionId:id(1),launchId:id(2),terminalId:id(3),outcome:'clocked_in',attendanceRecorded:true,generatedOnly:true,completedAt:fmt(now-1000),punchEventId:id(4),sessionId:id(5)};
const nonmatch = outcome => ({recognitionId:id(1),launchId:id(2),terminalId:id(3),outcome,attendanceRecorded:false,generatedOnly:true,completedAt:fmt(now-1000)});
const deny = (name, r, e=expected, t=now) => test(name,()=>{
  assert.throws(()=>validate(r,e,t),/not confirmed/);
  assert.deepEqual(classify(r,e,t),{state:'review_required',allowAutomaticRetry:false});
});
test('hard runtime lock',()=>assert.throws(assertRuntimeRelease,/runtime locked/));
test('clock-in receipt from exact transaction',()=>assert.equal(validate(receipt,expected,now).punchEventId,id(4)));
test('clock-out receipt',()=>assert.equal(validate({...receipt,outcome:'clocked_out'},expected,now).outcome,'clocked_out'));
test('a confirmed in-window event may arrive late without retrying',()=>assert.equal(classify(receipt,expected,now+60000).state,'confirmed'));
test('confirmed result is immutable and cannot auto-retry',()=>{const r=classify(receipt,expected,now);assert.equal(r.allowAutomaticRetry,false);assert.ok(Object.isFrozen(r.receipt));});
for(const key of ['recognitionId','launchId','terminalId']) {
  deny('reject wrong '+key,{...receipt,[key]:id(9)});
  const r={...receipt};delete r[key];deny('reject missing '+key,r);
}
for(const outcome of ['no_match','ambiguous','cancelled']) {
  test('correct non-attendance result '+outcome,()=>assert.equal(validate(nonmatch(outcome),{...expected,result:outcome},now).attendanceRecorded,false));
  deny('reject nonmatch as punch '+outcome,receipt,{...expected,result:outcome});
  deny('reject unexpected event field '+outcome,{...nonmatch(outcome),punchEventId:id(4)},{...expected,result:outcome});
}
test('duplicate never displays historical event identifiers',()=>{
 const r=validate({...receipt,outcome:'duplicate_ignored',attendanceRecorded:false},expected,now);
 assert.equal(r.attendanceRecorded,false);assert.equal(Object.hasOwn(r,'punchEventId'),false);
});
deny('duplicate cannot be new attendance',{...receipt,outcome:'duplicate_ignored'});
deny('invalid attendance flag',{...receipt,attendanceRecorded:'true'});
deny('clock-in must record attendance',{...receipt,attendanceRecorded:false});
deny('missing session id',{...receipt,sessionId:null});
deny('missing event id',{...receipt,punchEventId:null});
deny('unexpected extra field',{...receipt,employeeName:'fixture'});
deny('actual runtime mode denied',{...receipt,generatedOnly:false});
deny('stale earlier completion',{...receipt,completedAt:fmt(expected.issuedAt-1)});
deny('completion at deadline',{...receipt,completedAt:fmt(expected.expiresAt)},expected,now+30000);
deny('future completion',{...receipt,completedAt:fmt(now+1)});
deny('calendar-normalized invalid date',{...receipt,completedAt:'2026-02-30T10:00:00.000Z'});
deny('deadline beyond allowed recognition window',receipt,{...expected,expiresAt:now+60000});
deny('unknown local result',receipt,{...expected,result:'anything'});
deny('unconfirmed transport response',null);
deny('legacy response cannot be repaired by caller',Object.fromEntries(Object.entries(receipt).filter(([k])=>!['recognitionId','launchId','terminalId'].includes(k))));
