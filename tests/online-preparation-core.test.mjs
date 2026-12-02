import test from "node:test";
import assert from "node:assert/strict";
import {parseOnlinePreparation,normalizeCandidateCard,validWebpHeader} from "../lib/onlinePreparationCore.ts";
const adult={idNumber:"TEST-100A",dateOfBirth:"1990-01-01"};
const child={idNumber:"TEST-200B",dateOfBirth:"2012-01-01",guardian:{fullName:"Fictional guardian"}};
const person={idVerified:true,barcode:"x01234",confirmBarcode:"X01234",studentVerified:false,guardianPresent:false};
const base={applicationId:"aaaaaaaa-1111-2222-3333-444444444444",revision:1,participants:[person],sameAddressVerified:false};
const today="2026-12-02";
const single={membershipType:"single",participants:[adult]};
test("normalizes candidate scans and excludes customer payment fields",()=>{
 const data=parseOnlinePreparation({...base,paymentMethod:"cash",paymentReceived:true},single,today);
 assert.equal(data.participants[0].barcode,"X01234");
 assert.equal("paymentMethod" in data,false);assert.equal("paymentReceived" in data,false);
});
test("rejects mismatched scans, aliases and invalid candidate values",()=>{
 for(const bad of ["","BGM11640","retired-X01234","X 1","X01234\nX01235","X".repeat(129)])assert.throws(()=>normalizeCandidateCard(bad));
 assert.throws(()=>parseOnlinePreparation({...base,participants:[{...person,confirmBarcode:"X99999"}]},single,today));
});
test("student and minor review require respective document checks",()=>{
 assert.throws(()=>parseOnlinePreparation(base,{membershipType:"student",participants:[adult]},today));
 assert.throws(()=>parseOnlinePreparation(base,{membershipType:"single",participants:[child]},today));
 assert.equal(parseOnlinePreparation({...base,participants:[{...person,guardianPresent:true}]},{membershipType:"single",participants:[child]},today).participants[0].under18,true);
});
test("couples require two adults, separate cards and same-address verification",()=>{
 const pair={membershipType:"couples",participants:[adult,{...adult,idNumber:"TEST-300C"}]};
 const two={...base,sameAddressVerified:true,participants:[person,{...person,barcode:"X01235",confirmBarcode:"X01235"}]};
 assert.equal(parseOnlinePreparation(two,pair,today).participants.length,2);
 assert.throws(()=>parseOnlinePreparation({...two,sameAddressVerified:false},pair,today));
 assert.throws(()=>parseOnlinePreparation({...two,participants:[person,person]},pair,today));
 assert.throws(()=>parseOnlinePreparation(two,{...pair,participants:[adult,child]},today));
});
test("photo header requires a WebP container",()=>{
 assert.equal(validWebpHeader(new Uint8Array(Buffer.from("RIFF0000WEBPVP8 "))),true);
 assert.equal(validWebpHeader(new Uint8Array(Buffer.from("not an image file"))),false);
});

test("guardian requirement remains tied to submission date across eighteenth birthday",()=>{
 const applicant={idNumber:"TEST-BIRTHDAY",dateOfBirth:"2008-12-03",guardian:{fullName:"Fictional guardian"}};
 const app={membershipType:"single",participants:[applicant]};
 const reviewed={...base,participants:[{...person,guardianPresent:true}]};
 assert.equal(parseOnlinePreparation(reviewed,app,"2026-12-02").participants[0].under18,true);
 assert.throws(()=>parseOnlinePreparation(base,app,"2026-12-02"));
});
