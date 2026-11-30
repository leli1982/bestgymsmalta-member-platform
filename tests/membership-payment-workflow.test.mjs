import test from "node:test";
import assert from "node:assert/strict";
import { membershipPaymentStage, membershipPaymentActions } from "../lib/membershipPaymentWorkflow.ts";

const unpaid = {status:"awaiting_payment",paymentReceivedAt:null,finalAmountCents:21500,paymentMethod:null,paidPrintConfirmedAt:null};
const paid = {...unpaid,status:"paid_pending_signature",paymentReceivedAt:"2026-11-30T23:59:00+01:00",paymentMethod:"card"};
const ready = {reviewAndCardReady:true,signaturesConfirmed:true,guardianSignoffReady:true};

test("unpaid review can collect payment but cannot activate or print paid form",()=>{
  assert.deepEqual(membershipPaymentActions(unpaid,ready),{stage:"unpaid",canRecordPayment:true,canPrintPaidForm:false,canActivate:false,canEditUnpaidApplication:true,canRejectUnpaidApplication:true});
  assert.equal(membershipPaymentActions(unpaid,{...ready,reviewAndCardReady:false}).canRecordPayment,false);
});
test("paid state survives reload and never presents a second payment or edit action",()=>{
  const actions=membershipPaymentActions(JSON.parse(JSON.stringify(paid)),ready);
  assert.equal(actions.stage,"paid_needs_print");
  assert.equal(actions.canRecordPayment,false);
  assert.equal(actions.canPrintPaidForm,true);
  assert.equal(actions.canActivate,false);
  assert.equal(actions.canEditUnpaidApplication,false);
  assert.equal(actions.canRejectUnpaidApplication,false);
});
test("old unsigned or prepayment print cannot unlock activation",()=>{
  assert.equal(membershipPaymentStage({...paid,paidPrintConfirmedAt:"2026-11-30T21:00:00+01:00"}),"paid_needs_print");
});
test("midnight print and signatures are independent of payment date",()=>{
  const printed={...paid,paidPrintConfirmedAt:"2026-12-01T00:02:00+01:00"};
  assert.equal(membershipPaymentActions(printed,ready).canActivate,true);
  assert.equal(membershipPaymentActions(printed,{...ready,signaturesConfirmed:false}).canActivate,false);
  assert.equal(membershipPaymentActions(printed,{...ready,guardianSignoffReady:false}).canActivate,false);
});
test("zero euro voucher payment is valid; missing, negative and malformed receipts fail closed",()=>{
  assert.equal(membershipPaymentStage({...paid,finalAmountCents:0}),"paid_needs_print");
  for (const patch of [{finalAmountCents:null},{finalAmountCents:-1},{finalAmountCents:1.5},{paymentMethod:null},{paymentReceivedAt:null},{paymentReceivedAt:"invalid"}]) {
    const actions=membershipPaymentActions({...paid,...patch},ready);
    assert.equal(actions.stage,"inconsistent");
    assert.equal(actions.canRecordPayment,false);
    assert.equal(actions.canActivate,false);
  }
  assert.equal(membershipPaymentStage({...paid,status:"awaiting_payment"}),"inconsistent");
});
test("activated or cancelled applications never offer collection or activation again",()=>{
  for (const status of ["activated","cancelled","rejected"]) {
    const actions=membershipPaymentActions({...paid,status},ready);
    assert.equal(actions.canRecordPayment,false);
    assert.equal(actions.canActivate,false);
    assert.equal(actions.canEditUnpaidApplication,false);
  }
});
