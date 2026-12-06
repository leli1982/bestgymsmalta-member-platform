import test from "node:test";
import assert from "node:assert/strict";
import { fixedVoucherPrice, parseFixedVoucherPrices, isVoucherEligible, buildVoucherQuote } from "../lib/voucherDurationCore.ts";
import { discountAmountCents } from "../lib/membershipSettingsCore.ts";
const prices={"1_year":36500,"6_months":23800,"3_months":14800,"1_month":5900,"1_week":2700};
const voucher={code:"SPRACHCAFE",percentage:0,fixed_prices_cents:prices,active:true,valid_from:null,valid_until:null,max_uses:null,reimbursement_value_cents:null,requires_verification:false,extension_months:0,extension_days:0,eligible_duration_keys:Object.keys(prices),eligible_membership_types:["single","student"],eligible_application_kinds:["new","renewal"],eligible_gym_ids:null};
const base={single:[49500,33000,21500,7900,3500],student:[47500,31500,20500,7500,3300],singleGymSingle:[42500,28500,17500,6800,3000],singleGymStudent:[38500,24500,16000,6000,3000]};
test("exact SPRACHCAFE prices for every enabled duration, regular/student, both price scopes",()=>{
 for(const b of Object.values(base)) Object.keys(prices).forEach((key,i)=>assert.equal(fixedVoucherPrice(voucher,key,b[i]),prices[key]));
});
test("reject unsupported, non-integer, zero, negative and above-base price",()=>{
 for(const value of [{},{ "1_session":900 },{ "1_month":59.5 },{ "1_month":0 },{"1_month":-1},{"1_month":"5900"}]) assert.throws(()=>parseFixedVoucherPrices(value));
 assert.throws(()=>fixedVoucherPrice(voucher,"1_session",1000));
 assert.throws(()=>fixedVoucherPrice(voucher,"1_month",5800));
 assert.deepEqual(parseFixedVoucherPrices(prices),prices);
});
test("fixed voucher restricted to regular/student and new/renewal, all gyms",()=>{
 const application={id:"test",membership_type:"single",duration_key:"1_month",application_kind:"new",enrollment_gym_id:"any-gym",start_date:"2026-12-06",expiry_date:"2027-01-06",base_price_cents:7900,price_catalog_version_id:"catalog",access_scope:"network",access_gym_id:null};
 for(const membership_type of ["single","student"]) for(const application_kind of ["new","renewal"]) assert.equal(isVoucherEligible(voucher,{...application,membership_type,application_kind}),true);
 for(const values of [{membership_type:"couples"},{duration_key:"1_session"},{duration_key:"2_weeks"}]) assert.equal(isVoucherEligible(voucher,{...application,...values}),false);
 assert.deepEqual(buildVoucherQuote(voucher,application,"2026-12-06").voucherTerms.fixedPricesCents,prices);
 assert.equal("fixedPricesCents" in buildVoucherQuote({...voucher,fixed_prices_cents:null,percentage:10},application,"2026-12-06").voucherTerms,false);
});
test("existing percentage calculation preserved",()=>{assert.equal(fixedVoucherPrice({}, "1_month",7900),null);assert.equal(discountAmountCents(7900,36.71),2900);assert.equal(discountAmountCents(21500,36.7),7891);});
