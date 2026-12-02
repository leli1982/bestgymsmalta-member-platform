import test from "node:test";
import assert from "node:assert/strict";
import {parseOnlinePrintAction,signatureRequirements} from "../lib/onlinePrintCore.ts";
const applicationId="aaaaaaaa-1111-2222-3333-444444444444",printId="bbbbbbbb-1111-2222-3333-444444444444";
test("issue allows revision, never accepts payment or start-date overrides",()=>{
 const value=parseOnlinePrintAction({action:"issue",applicationId,revision:2,paidCents:10000,startDate:"2030-01-01"});
 assert.deepEqual(value,{action:"issue",applicationId,revision:2});
});
test("signature confirmation requires explicit signed paper attestation",()=>{
 const v={action:"confirm",applicationId,printId,applicantOrders:[2,1],guardianOrders:[],signedPaperConfirmed:true};
 assert.deepEqual(parseOnlinePrintAction(v).applicantOrders,[1,2]);
 assert.throws(()=>parseOnlinePrintAction({...v,signedPaperConfirmed:false}));
 assert.throws(()=>parseOnlinePrintAction({...v,applicantOrders:[1,1]}));
 assert.throws(()=>parseOnlinePrintAction({...v,guardianOrders:[3]}));
});
test("immutable print snapshot determines required guardian signatures",()=>{
 assert.deepEqual(signatureRequirements({participants:[{participantOrder:1,guardianRequired:true}]}),{applicantOrders:[1],guardianOrders:[1]});
 assert.deepEqual(signatureRequirements({participants:[{participantOrder:1,guardianRequired:false},{participantOrder:2,guardianRequired:false}]}),{applicantOrders:[1,2],guardianOrders:[]});
});
