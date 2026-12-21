import test from "node:test";
import assert from "node:assert/strict";
import { voucherRowsForIds, isCurrentVoucherMembership, isCurrentVoucherMember, legacyVoucherEligibility, cancellationInPeriod } from "../lib/voucherReportCore.ts";

const today = "2026-12-21";
const membership = { status:"active", start_date:"2026-11-23", expiry_date:"2027-01-23", cancellation_effective_date:null };
const member = { status:"active", membership_expiry:"2027-01-23", cancellation_effective_date:null, archived_at:null };
test("active report excludes cancelled, expired, future and archived memberships or members", () => {
  assert.equal(isCurrentVoucherMembership(membership,today),true);
  assert.equal(isCurrentVoucherMember(member,today),true);
  for (const patch of [{status:"cancelled"},{expiry_date:"2026-12-20"},{start_date:"2026-12-22"},{cancellation_effective_date:today}])
    assert.equal(isCurrentVoucherMembership({...membership,...patch},today),false);
  for (const patch of [{status:"inactive"},{membership_expiry:"2026-12-20"},{membership_expiry:null},{archived_at:today},{cancellation_effective_date:today}])
    assert.equal(isCurrentVoucherMember({...member,...patch},today),false);
  assert.equal(isCurrentVoucherMembership({...membership,cancellation_effective_date:"2026-12-22"},today),true);
});
test("batch and paginate every ID list without losing visits or sending large URLs", async () => {
  const ids = Array.from({length:768},(_,i)=>String(i));
  const result = await voucherRowsForIds([...ids,ids[0]],async (batch,from,to)=>{
    assert.ok(batch.length<=100);
    const visits=batch.flatMap(id=>Array.from({length:13},(_,i)=>id+":"+i));
    return {data:visits.slice(from,to+1),error:null};
  });
  assert.equal(result.length,768*13);
  assert.equal(new Set(result).size,result.length);
});
test("legacy attendance is clipped to coverage and cancellation uses effective date",()=>{
  assert.deepEqual(legacyVoucherEligibility(null,"2027-04-21","2026-01-01",today),{startDate:"2026-11-23",endDate:today});
  assert.equal(legacyVoucherEligibility(null,"2027-04-21","2026-10-01","2026-10-31"),null);
  assert.equal(cancellationInPeriod(today,"2026-12-01",today,today),true);
  assert.equal(cancellationInPeriod("2026-12-22","2026-12-01","2026-12-31",today),false);
});
