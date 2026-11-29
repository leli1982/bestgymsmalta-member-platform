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
