import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {captureGeneratedRecognitionStart,buildGeneratedCompletionExpected,assertRecognitionStartRuntimeRelease} from './RecognitionStartReview.mjs';
import {classifyGeneratedCompletion} from './completion-receipt.mjs';
const cases=JSON.parse(readFileSync(new URL('./recognition-start.fixtures.json',import.meta.url),'utf8'));
for(const c of cases) test(c.name,()=>{
 if(!c.accept){assert.throws(()=>captureGeneratedRecognitionStart(c.metadata,c.binding,c.serverObservedAt));return;}
 const start=captureGeneratedRecognitionStart(c.metadata,c.binding,c.serverObservedAt);
 const expected=buildGeneratedCompletionExpected(start,'no_match');
 assert.deepEqual(expected,{recognitionId:c.metadata.recognitionId,terminalId:c.metadata.terminalId,launchId:c.metadata.launchId,
   result:'no_match',issuedAt:Date.parse(c.metadata.issuedAt),expiresAt:Date.parse(c.metadata.expiresAt)});
 assert(Object.isFrozen(start)&&Object.isFrozen(expected));
 const receipt={recognitionId:expected.recognitionId,terminalId:expected.terminalId,launchId:expected.launchId,
   outcome:'no_match',attendanceRecorded:false,generatedOnly:true,completedAt:c.metadata.issuedAt};
 const direct=classifyGeneratedCompletion(receipt,expected,Date.parse(c.serverObservedAt));
 const late=classifyGeneratedCompletion(receipt,expected,expected.expiresAt+60000);
 assert.equal(direct.state,'confirmed');assert.equal(late.state,'confirmed');
 assert.equal(direct.allowAutomaticRetry,false);assert.equal(late.allowAutomaticRetry,false);
 assert.equal(classifyGeneratedCompletion({...receipt,recognitionId:'10000000-0000-4000-8000-000000000004'},expected,Date.parse(c.serverObservedAt)).state,'review_required');
});
test('reject invalid result and corrupted protected timing',()=>{
 const c=cases[0]; const s=captureGeneratedRecognitionStart(c.metadata,c.binding,c.serverObservedAt);
 assert.throws(()=>buildGeneratedCompletionExpected(s,'guessed'));
 assert.throws(()=>buildGeneratedCompletionExpected({...s,expiresAt:s.issuedAt},'cancelled'));
});
test('reject accessors without invoking them',()=>{
 const c=cases[0];let accessed=false;
 const meta={...c.metadata};Object.defineProperty(meta,'issuedAt',{get(){accessed=true;return c.metadata.issuedAt},enumerable:true});
 assert.throws(()=>captureGeneratedRecognitionStart(meta,c.binding,c.serverObservedAt));assert.equal(accessed,false);
});
test('runtime locked',()=>assert.throws(assertRecognitionStartRuntimeRelease));
