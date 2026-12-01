import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const detail=readFileSync(new URL("../app/api/system/members/applications/[applicationId]/route.ts",import.meta.url),"utf8");
const review=readFileSync(new URL("../components/staff/StaffMembershipReviewModal.tsx",import.meta.url),"utf8");
const sql=readFileSync(new URL("../docs/payment-flow/02-record-payment-draft.sql",import.meta.url),"utf8");
test("legacy display number is not sent as an active physical card credential",()=>{
  assert.match(detail,/currentCredentialBarcode: activeCard\?\.barcode_value \?\? null/);
  assert.match(detail,/currentBarcode:\s*activeCard\?\.barcode_value \|\| existingMember\?\.member_number \|\| null/);
  assert.match(review,/currentBarcode:p\.currentCredentialBarcode/);
  assert.doesNotMatch(review,/currentBarcode:p\.currentBarcode/);
  assert.match(sql,/expected_participant->>'currentBarcode' is distinct from reviewed_current_barcode/);
  assert.match(sql,/Verified card has changed/);
});
