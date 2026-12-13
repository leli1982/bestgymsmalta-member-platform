import assert from "node:assert/strict";
import test from "node:test";
import { combinedPayments, staffClosingPayments, simplifiedClosingTotals, validBarPayment } from "../lib/endOfDayReconciliationCore.ts";
const membership={cashCents:35000,cardCents:45000,otherCents:5000};
const renewal={cashCents:20000,cardCents:30000,otherCents:2500};
test("combined payments keep expected and declared Bar amounts distinct",()=>{
 const r=combinedPayments(membership,renewal,{barCashCents:8550,barCardCents:13400},21950,1000);
 assert.deepEqual(r,{cash:63550,card:88400,other:7500,terminalCard:87400,declaredBar:21950,difference:0,total:159450});
 assert.equal(combinedPayments(membership,renewal,{barCashCents:0,barCardCents:100},200,0).difference,-100);
 assert.equal(combinedPayments(membership,renewal,{barCashCents:300,barCardCents:0},200,0).difference,100);
});
test("missing and historical splits never masquerade as zero; explicit zero is valid",()=>{
 assert.equal(combinedPayments(membership,renewal,{},0,0),null);
 assert.equal(combinedPayments(membership,renewal,{barCashCents:0,barCardCents:null},0,0),null);
 assert.ok(combinedPayments(membership,renewal,{barCashCents:0,barCardCents:0},0,0));
 for(const v of [null,undefined,"0",-1,1.1,Infinity,100000001]) assert.equal(validBarPayment(v),false);
});

test("staff card closing subtracts reimbursements only, not cash or official combined totals",()=>{
 const newSales={cashCents:49500,cardCents:30000,otherCents:0};
 const renewals={cashCents:49500,cardCents:15800,otherCents:0};
 const bar={barCashCents:101920,barCardCents:28170};
 const r=combinedPayments(newSales,renewals,bar,15290,30000);
 assert.equal(r.card,73970);
 assert.equal(r.terminalCard,43970);
 assert.equal(r.cash,200920);
 assert.equal(r.total,274890);
 const threeVouchers=combinedPayments({...newSales,cardCents:90000},renewals,bar,15290,90000);
 assert.equal(threeVouchers.terminalCard,43970);
 assert.equal(threeVouchers.cash,r.cash);
 const noVouchers=combinedPayments({...newSales,cardCents:0},renewals,bar,15290,0);
 assert.equal(noVouchers.terminalCard,noVouchers.card);
});

test("Build Fitness example: combined count is not added to membership twice",()=>{
 const m={cashCents:49500,cardCents:30000,otherCents:0};
 const n={cashCents:49500,cardCents:15800,otherCents:0};
 const s=staffClosingPayments(m,n,101920,28170,15290,30000);
 assert.equal(s.membershipCash,99000);
 assert.equal(s.membershipCard,15800);
 assert.equal(s.barCash,2920);
 assert.equal(s.barCard,12370);
 assert.equal(s.cash,101920);
 assert.equal(s.card,58170);
 assert.equal(s.terminalCard,28170);
 assert.equal(s.declaredBar,15290);
 assert.equal(s.total,160090);
 assert.equal(s.difference,0);
 assert.equal(s.needsReview,false);
 const multiple=staffClosingPayments({...m,cardCents:90000},n,101920,28170,15290,90000);
 assert.equal(multiple.barCard,s.barCard);
 assert.equal(multiple.difference,0);
 const noVoucher=staffClosingPayments({...m,cardCents:0},n,101920,28170,15290,0);
 assert.equal(noVoucher.barCard,s.barCard);
 assert.equal(noVoucher.difference,0);
 const shortage=staffClosingPayments(m,n,100920,28170,15290,30000);
 assert.equal(shortage.difference,-1000);
 assert.equal(shortage.needsReview,true);
 const negative=staffClosingPayments(m,n,98000,28170,15290,30000);
 assert.equal(negative.barCash,-1000);
 assert.equal(negative.needsReview,true);
 const offset=staffClosingPayments(m,n,98000,32090,15290,30000);
 assert.equal(offset.difference,0);
 assert.equal(offset.needsReview,true);
 const excess=staffClosingPayments(m,n,102920,28170,15290,30000);
 assert.equal(excess.difference,1000);
 assert.equal(excess.needsReview,true);
 assert.equal(staffClosingPayments(m,n,null,28170,15290,30000),null);
 assert.equal(staffClosingPayments(m,n,101920,28170,15290,99999),null);
 const saved=combinedPayments(m,n,{countedCashCents:101920,countedCardCents:28170,barCashCents:2920,barCardCents:12370},15290,30000);
 assert.deepEqual(saved,s);
});

test("simplified Marsa close excludes vouchers from terminal counts but includes them once in gross totals",()=>{
 const m={cashCents:0,cardCents:60000,otherCents:0}, n={cashCents:0,cardCents:0,otherCents:0};
 const s=staffClosingPayments(m,n,13250,32730,33280,60000);
 assert.deepEqual(simplifiedClosingTotals(s,33280),{cashCounted:13250,cashExpected:null,cardCounted:32730,cardExpected:null,grandCounted:105980,grandExpected:93280,expenses:0,netCounted:105980,netExpected:93280,difference:12700});
 const zero=staffClosingPayments(m,n,0,0,0,60000);
 assert.deepEqual(simplifiedClosingTotals(zero,0),{cashCounted:0,cashExpected:0,cardCounted:0,cardExpected:0,grandCounted:60000,grandExpected:60000,expenses:0,netCounted:60000,netExpected:60000,difference:0});
});
test("simplified close includes other payments once and reports shortages",()=>{
 const m={cashCents:1000,cardCents:30500,otherCents:700}, n={cashCents:0,cardCents:0,otherCents:0};
 const s=staffClosingPayments(m,n,900,500,0,30000);
 assert.deepEqual(simplifiedClosingTotals(s,0),{cashCounted:900,cashExpected:1000,cardCounted:500,cardExpected:500,grandCounted:32100,grandExpected:32200,expenses:0,netCounted:32100,netExpected:32200,difference:-100});
});

test("closing summary deducts expenses once from each gross total without changing variance",()=>{
 const m={cashCents:0,cardCents:60000,otherCents:0}, n={cashCents:0,cardCents:0,otherCents:0};
 const s=staffClosingPayments(m,n,13250,32730,33280,60000);
 const t=simplifiedClosingTotals(s,33280,2500);
 assert.equal(t.expenses,2500);
 assert.equal(t.netCounted,103480);
 assert.equal(t.netExpected,90780);
 assert.equal(t.netCounted-t.netExpected,t.difference);
});
