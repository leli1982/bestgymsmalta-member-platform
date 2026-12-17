// REVIEW ONLY. Exact response shapes from encrypted-transaction-candidate.sql, blob 1db24137b02538f12ae0a8889a6d2643f7fef875.

// No network, DB access, reader, template processing, secret or runtime release. Generated fixture metadata only.

const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

const HEX=/^[0-9a-f]{64}$/;

const UTC=/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z$/;

function reject(){throw new Error("Encrypted review response rejected.");}

function isUuid(v){return typeof v==="string"&&UUID.test(v);}

function isDigest(v){return typeof v==="string"&&HEX.test(v);}

function exact(v,fields){return !!v&&typeof v==="object"&&!Array.isArray(v)&&Object.keys(v).length===fields.length&&fields.every(k=>Object.hasOwn(v,k));}

function stamp(v){if(typeof v!=="string"||!UTC.test(v))reject();const t=Date.parse(v);if(!Number.isFinite(t))reject();return t;}

function assertNoRuntimeRelease(){throw new Error("Owner-only generated-data review; no physical API or runtime release.");}

function enrollmentContextReview(row,expected,now){
  if(!exact(row,["challengeId","credentialId","employeeId","rosterDigest","expiresAt"])||
    !exact(expected,["challengeId","credentialId","employeeId","rosterDigest"])||
    !Number.isFinite(now)||!isUuid(row.challengeId)||!isUuid(row.credentialId)||!isUuid(row.employeeId)||
    !isDigest(row.rosterDigest)||row.challengeId!==expected.challengeId||row.credentialId!==expected.credentialId||
    row.employeeId!==expected.employeeId||row.rosterDigest!==expected.rosterDigest)reject();
  const expires=stamp(row.expiresAt);if(expires<=now||expires>now+300000)reject();
  return {reviewOnly:true,challengeId:row.challengeId,credentialId:row.credentialId,expiresAt:row.expiresAt};
}

function completionReview(row,expected,now){
  // expected is local trusted review context, not a caller's asserted match.
  // Candidate SQL returns no recognition ID: this is a fixture response validator,
  // not proof of binding a physical result. A future API must enforce DB correlation.
  if(!exact(expected,["recognitionId","result","issuedAt","expiresAt"])||!isUuid(expected.recognitionId)||
    !["one_match","no_match","ambiguous","cancelled"].includes(expected.result)||
    !Number.isFinite(now)||!Number.isFinite(expected.issuedAt)||!Number.isFinite(expected.expiresAt)||
    expected.expiresAt<=expected.issuedAt||expected.expiresAt-expected.issuedAt>60000||
    !row||row.generatedOnly!==true||typeof row.attendanceRecorded!=="boolean")reject();
  const base=["outcome","attendanceRecorded","generatedOnly"];
  if(expected.result!=="one_match"){
    if(!exact(row,base)||row.outcome!==expected.result||row.attendanceRecorded!==false)reject();
    return {reviewOnly:true,recognitionId:expected.recognitionId,outcome:row.outcome,attendanceRecorded:false};
  }
  if(!exact(row,[...base,"punchEventId","sessionId","recordedAt"]))reject();
  const recorded=stamp(row.recordedAt);
  if(recorded<expected.issuedAt||recorded>=expected.expiresAt||recorded>now)reject();
  if(row.outcome==="duplicate_ignored"){
    if(row.attendanceRecorded!==false||!(row.punchEventId===null||isUuid(row.punchEventId))||
      !(row.sessionId===null||isUuid(row.sessionId)))reject();
    return {reviewOnly:true,recognitionId:expected.recognitionId,outcome:"duplicate_ignored",attendanceRecorded:false};
  }
  if(!["clocked_in","clocked_out"].includes(row.outcome)||row.attendanceRecorded!==true||
     !isUuid(row.punchEventId)||!isUuid(row.sessionId))reject();
  return {reviewOnly:true,recognitionId:expected.recognitionId,outcome:row.outcome,attendanceRecorded:true,punchEventId:row.punchEventId,sessionId:row.sessionId,recordedAt:row.recordedAt};
}

function selfTest(){
 const ids=Array.from({length:6},(_,i)=>`00000000-0000-4000-8000-${String(i+1).padStart(12,"0")}`);
 const now=Date.parse("2026-01-01T10:00:30.000Z"), fmt=t=>new Date(t).toISOString();
 const e={challengeId:ids[0],credentialId:ids[1],employeeId:ids[2],rosterDigest:"a".repeat(64)};
 const ctx={...e,expiresAt:fmt(now+120000)};
 const x={recognitionId:ids[3],result:"one_match",issuedAt:now-30000,expiresAt:now+30000};
 const p={outcome:"clocked_in",attendanceRecorded:true,generatedOnly:true,punchEventId:ids[4],sessionId:ids[5],recordedAt:fmt(now-1000)};
 const results=[];const pass=(name,test)=>{if(!test())throw Error("FAIL: "+name);results.push(name);};
 const denied=fn=>{try{fn();return false;}catch{return true;}};
 pass("hard runtime lock",()=>denied(assertNoRuntimeRelease));
 pass("enrollment context bound",()=>enrollmentContextReview(ctx,e,now).reviewOnly===true);
 pass("context cannot return employee identifier or template",()=>!Object.hasOwn(enrollmentContextReview(ctx,e,now),"employeeId"));
 pass("wrong credential rejected",()=>denied(()=>enrollmentContextReview({...ctx,credentialId:ids[5]},e,now)));
 pass("wrong roster digest rejected",()=>denied(()=>enrollmentContextReview({...ctx,rosterDigest:"b".repeat(64)},e,now)));
 pass("expired context rejected",()=>denied(()=>enrollmentContextReview({...ctx,expiresAt:fmt(now)},e,now)));
 pass("unrecognised context fields rejected",()=>denied(()=>enrollmentContextReview({...ctx,extra:true},e,now)));
 pass("clock-in response",()=>completionReview(p,x,now).outcome==="clocked_in");
 pass("clock-out response",()=>completionReview({...p,outcome:"clocked_out"},x,now).outcome==="clocked_out");
 pass("duplicate is not an attendance record",()=>completionReview({...p,outcome:"duplicate_ignored",attendanceRecorded:false,punchEventId:null,sessionId:null},x,now).attendanceRecorded===false);
 pass("nonmatch, ambiguous and cancelled are non-attendance",()=>["no_match","ambiguous","cancelled"].every(result=>completionReview({outcome:result,attendanceRecorded:false,generatedOnly:true},{...x,result},now).attendanceRecorded===false));
 pass("nonmatch cannot confirm a punch",()=>denied(()=>completionReview(p,{...x,result:"no_match"},now)));
 pass("actual physical-mode result rejected",()=>denied(()=>completionReview({...p,generatedOnly:false},x,now)));
 pass("missing event ID rejected",()=>denied(()=>completionReview({...p,punchEventId:null},x,now)));
 pass("recorded outside recognition period rejected",()=>denied(()=>completionReview({...p,recordedAt:fmt(x.expiresAt)},x,now)));
 pass("future recorded time rejected",()=>denied(()=>completionReview({...p,recordedAt:fmt(now+1000)},x,now)));
 return results;
}

export { assertNoRuntimeRelease, enrollmentContextReview, completionReview, selfTest };

if (typeof process !== 'undefined' && process.argv.includes('--self-test')) { for (const test of selfTest()) console.log('PASS: '+test); }
