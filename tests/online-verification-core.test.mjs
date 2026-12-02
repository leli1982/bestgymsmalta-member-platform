import test from "node:test";
import assert from "node:assert/strict";
import {parseOnlineVerification,euroInputToCents} from "../lib/onlineVerificationCore.ts";
const item={membership_type:"single",duration_key:"6_months",access_scope:"network",access_gym_id:null,paid_cents:33000};
const valid={applicationId:"aaaaaaaa-1111-2222-3333-444444444444",revision:0,orderReference:"#001234",originalPaidConfirmationChecked:true,items:[item],membershipTotalCents:33000};
test("manual paid confirmation, canonical reference, historical values only",()=>{
 const data=parseOnlineVerification({...valid,paymentMethod:"cash",paymentReceived:true,actor:"fake"});
 assert.equal(data.orderReference,"1234");
 assert.equal(data.membershipTotalCents,33000);
 assert.equal("paymentMethod" in data,false);assert.equal("actor" in data,false);
 assert.throws(()=>parseOnlineVerification({...valid,originalPaidConfirmationChecked:false}));
});
test("multiple identical items and couples remain distinct purchased entitlements",()=>{
 const couple={...item,membership_type:"couples",duration_key:"1_year",paid_cents:90000};
 const data=parseOnlineVerification({...valid,items:[item,item,couple],membershipTotalCents:156000});
 assert.equal(data.items.length,3);assert.equal(data.items[2].membership_type,"couples");
});
test("incorrect totals, invalid durations and access gyms are rejected",()=>{
 for(const patch of [{membershipTotalCents:1},{revision:-1},{items:[{...item,membership_type:"student",duration_key:"2_weeks"}]},{items:[{...item,access_scope:"single_gym"}]},{items:[{...item,access_scope:"neptunes_only",access_gym_id:"bgm-marsa"}]},{items:[{...item,paid_cents:33000.5}]}])assert.throws(()=>parseOnlineVerification({...valid,...patch}));
});
test("decimal euro amount conversion uses integer cents",()=>{
 assert.equal(euroInputToCents("36.70"),3670);
 assert.equal(euroInputToCents("0.01"),1);
 assert.equal(euroInputToCents("0"),0);
 for(const value of ["1.001","-1","1e2","","12,34","Infinity"])assert.throws(()=>euroInputToCents(value));
});
