import test from "node:test";
import assert from "node:assert/strict";
import { registerHooks } from "node:module";

// Node's type stripping does not resolve Next.js path aliases.
const hook = registerHooks({
  resolve(specifier, context, nextResolve) {
    if (specifier === "@/lib/maltaDate") {
      return nextResolve(new URL("../lib/maltaDate.ts", import.meta.url).href, context);
    }
    return nextResolve(specifier, context);
  },
});
const { extendVoucherExpiry, effectiveVoucherDays, effectiveVoucherExtension, buildVoucherQuote, parseVoucherPromotion, parseTimedVoucherBonus, isVoucherEligible } = await import("../lib/voucherDurationCore.ts");
hook.deregister();
const base = {code:"QA", percentage:10, active:true, valid_from:null, valid_until:null, max_uses:null, reimbursement_value_cents:null, requires_verification:false, extension_months:0, eligible_duration_keys:null, eligible_membership_types:null, eligible_application_kinds:null, eligible_gym_ids:null};
const app = {id:"qa", membership_type:"single", duration_key:"1_month", application_kind:"new", enrollment_gym_id:"qa", start_date:"2026-11-01", expiry_date:"2026-11-30", base_price_cents:7900, price_catalog_version_id:null, access_scope:"network", access_gym_id:null};
test("days and calendar months preserve previous rollover",()=> {
 assert.equal(extendVoucherExpiry("2026-11-30",0,7),"2026-12-07");
 assert.equal(extendVoucherExpiry("2026-11-30",1,7),"2027-01-06");
 assert.equal(extendVoucherExpiry("2027-01-31",1,0),"2027-03-03");
 assert.equal(extendVoucherExpiry("2028-02-28",0,2),"2028-03-01");
 assert.throws(()=>extendVoucherExpiry("2026-11-30",0,-1));
 assert.throws(()=>extendVoucherExpiry("2026-11-30",0,1.5));
});
test("timed days apply on inclusive dates and expire independently",()=> {
 const v={...base,extension_days:7,bonus_months:1,bonus_days:3,bonus_valid_from:"2026-11-30",bonus_valid_until:"2026-12-01"};
 for(const d of ["2026-11-30","2026-12-01"]){assert.equal(effectiveVoucherDays(v,d),10);assert.equal(effectiveVoucherExtension(v,d),1);}
 for(const d of ["2026-11-29","2026-12-02"]){assert.equal(effectiveVoucherDays(v,d),7);assert.equal(effectiveVoucherExtension(v,d),0);}
});
test("zero days do not alter stored legacy voucher quote",()=> {
 const legacy={...base,extension_months:2};
 assert.deepEqual(buildVoucherQuote(legacy,app,"2026-11-30"),buildVoucherQuote({...legacy,extension_days:0,bonus_days:0},app,"2026-11-30"));
 assert.equal(buildVoucherQuote({...base,extension_days:7},app,"2026-11-30").voucherTerms.extensionDays,7);
});
test("day-only validation and single-session restrictions",()=> {
 assert.equal(parseVoucherPromotion({extensionMonths:0,extensionDays:7}).extension_days,7);
 assert.throws(()=>parseVoucherPromotion({extensionDays:7,eligibleDurationKeys:["1_session"]}));
 assert.equal(isVoucherEligible({...base,extension_days:7},{...app,duration_key:"1_session"}),false);
 assert.throws(()=>parseTimedVoucherBonus({bonusDays:366},10,0));
 assert.equal(parseTimedVoucherBonus({bonusDays:7,bonusValidFrom:"2026-11-30",bonusValidUntil:"2026-12-01"},10,0).bonus_days,7);
});

test("legacy timed voucher retains its complete quote when day defaults are zero",()=> {
 const v={...base,percentage:100,reimbursement_value_cents:30000,bonus_months:2,bonus_valid_from:"2026-11-25",bonus_valid_until:"2026-12-01",eligible_duration_keys:["6_months"],eligible_membership_types:["student"],eligible_application_kinds:["new","renewal"]};
 for(const date of ["2026-11-24","2026-11-25","2026-12-01","2026-12-02"]){
   assert.deepEqual(buildVoucherQuote(v,app,date),buildVoucherQuote({...v,extension_days:0,bonus_days:0},app,date));
 }
});
