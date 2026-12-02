import assert from "node:assert/strict";
import test from "node:test";
import { normalizeOnlineOrderReference, parseOnlineSettings, onlineCompletionSection } from "../lib/onlineOnboardingCore.ts";
import { calculateEndOfDayTotals } from "../lib/endOfDayCore.ts";
import { buildEodWithOnlineSection } from "../lib/onlineEodBoundary.ts";
import { combinedPayments } from "../lib/endOfDayReconciliationCore.ts";

test("online switch is explicit, deduplicated and fail-closed", () => {
  assert.deepEqual(parseOnlineSettings({enabled:false,enabledGymIds:[],revision:0}),{enabled:false,enabledGymIds:[],revision:0});
  assert.deepEqual(parseOnlineSettings({enabled:true,enabledGymIds:["bgm-sliema","bgm-marsa","bgm-sliema"],revision:2}).enabledGymIds,["bgm-marsa","bgm-sliema"]);
  for (const bad of [null,{}, {enabled:"true",enabledGymIds:[],revision:0},{enabled:true,enabledGymIds:[],revision:0},{enabled:false,enabledGymIds:[null],revision:0},{enabled:false,enabledGymIds:[],revision:-1},{enabled:false,enabledGymIds:["*"],revision:0}]) assert.throws(()=>parseOnlineSettings(bad));
});
test("reference canonicalization rejects zero, malformed and oversized references",()=>{
  assert.equal(normalizeOnlineOrderReference(" #00018452 "), "18452");
  for (const bad of ["#0","0","#","AB123","1e3","12 34",123,"9".repeat(21),null]) assert.throws(()=>normalizeOnlineOrderReference(bad));
});
const single={entitlementId:"e1",orderReference:"18452",slotNumber:1,gymId:"bgm-sliema",membershipType:"single",durationKey:"6_months",participantCount:1,historicalPaidCents:33000,completedAt:"2026-12-02T10:00:00Z"};
const couple={...single,entitlementId:"e2",slotNumber:2,membershipType:"couples",durationKey:"1_year",participantCount:2,historicalPaidCents:90000};
test("online report counts one Couples entitlement and two participants; no physical money",()=>{
  const section=onlineCompletionSection([single,couple]);
  assert.equal(section.completedCount,2);
  assert.equal(section.participantCount,3);
  assert.equal(section.historicalPaidCents,123000);
  assert.equal(section.physicalTakingsCents,0);
  assert.equal(section.items[1].redemptionReference,"#18452-02");
  assert.equal(onlineCompletionSection([]).historicalPaidCents,0);
});
test("duplicate redemption and invalid paid values cannot silently inflate online section",()=>{
  for (const rows of [[single,single],[{...single,historicalPaidCents:-1}],[{...single,historicalPaidCents:1.5}],[{...couple,participantCount:1}],[{...single,slotNumber:0}],[{...single,completedAt:"invalid"}]]) assert.throws(()=>onlineCompletionSection(rows));
});
const payments=[{applicationKind:"new",paymentMethod:"cash",finalAmountCents:35000},{applicationKind:"new",paymentMethod:"card",finalAmountCents:45000,discountCodeSnapshot:"STUDENT",discountReimbursementCentsSnapshot:30000},{applicationKind:"renewal",paymentMethod:"card",finalAmountCents:30000},{applicationKind:"renewal",paymentMethod:"other",finalAmountCents:2500}];
const bar=[{itemName:"Water",quantity:20,unitPriceCents:100,lineTotalCents:2000}];
const expenses=[{description:"Expense",amountCents:500}];
test("online completion cannot change any physical EOD or voucher totals, even if misclassified as paid",()=>{
  const before=calculateEndOfDayTotals(payments,bar,expenses);
  const onlineRows=[null,"cash","card","other","unknown"].map(paymentMethod=>({applicationSource:"online",applicationKind:"new",paymentMethod,finalAmountCents:90000,discountCodeSnapshot:"STUDENT",discountReimbursementCentsSnapshot:30000}));
  const {onlineMemberships, ...after}=buildEodWithOnlineSection([...payments,...onlineRows],bar,expenses,[single,couple]);
  assert.equal(onlineMemberships.historicalPaidCents,123000);
  assert.equal(onlineMemberships.physicalTakingsCents,0);
  assert.deepEqual(after,before);
  const closing={countedCashCents:36000,countedCardCents:76000};
  assert.deepEqual(combinedPayments(after.memberships,after.renewals,closing,after.barSalesCents,after.voucherReimbursementCents),combinedPayments(before.memberships,before.renewals,closing,before.barSalesCents,before.voucherReimbursementCents));
  assert.equal(onlineCompletionSection([single,couple]).historicalPaidCents,123000);
});
test("ordinary legacy missing-method behavior is unchanged",()=>{
  assert.equal(calculateEndOfDayTotals([{applicationKind:"new",paymentMethod:null,finalAmountCents:1000}],[]).memberships.otherCents,1000);
});
