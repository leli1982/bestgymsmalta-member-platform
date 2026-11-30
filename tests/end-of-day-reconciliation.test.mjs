import assert from "node:assert/strict";
import test from "node:test";
import { combinedPayments, validBarPayment } from "../lib/endOfDayReconciliationCore.ts";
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
