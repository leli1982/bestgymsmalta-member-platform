import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(path, "utf8");
const renewal = read("components/staff/StaffRenewalEnrollmentPage.tsx");
const price = read("app/api/system/members/available-prices/route.ts");
const submit = read("app/api/system/members/enroll/route.ts");
const print = read("app/api/system/members/applications/[applicationId]/print/route.ts");
const review = read("components/staff/StaffMembershipReviewModal.tsx");
const policy = read("lib/guardianConsentSafety.ts");

test("minor staff renewal displays currently published guardian wording and under-16 extra clause", () => {
  assert.match(price, /guardianDeclaration: guardianResult\.data/);
  assert.match(renewal, /guardianDeclaration\.body/);
  assert.match(renewal, /UNDER16_SUPERVISION_CLAUSE/);
  assert.match(renewal, /under16 \? <p/);
  assert.match(renewal, /guardianDeclarationPresented/);
  assert.match(renewal, /Guardian full name/);
  assert.match(renewal, /guardianDeclarationVersionId: guardianDeclaration\?\.id/);
});

test("server uses permanent existing-member DOB and stores new immutable guardian snapshot", () => {
  assert.match(submit, /corresponding\.date_of_birth !== member\.date_of_birth/);
  assert.match(submit, /isUnder18On\(member\.date_of_birth \|\| verifiedBirthDate, submittedOnMalta\)/);
  assert.match(submit, /actualBirth \|\| participant\.date_of_birth/);
  assert.match(submit, /clean\(body\.guardianDeclarationVersionId\) !== published\.id/);
  assert.match(submit, /guardianDeclarationPresented !== true/);
  assert.match(submit, /under_18_at_submission: under18Orders\.includes\(index \+ 1\)/);
  assert.match(submit, /guardian_name: optional\(guardian\.fullName\)/);
  assert.match(submit, /supervisionUnder16Orders: under16Orders/);
  assert.match(submit, /declaration_snapshot: guardianSnapshot/);
  assert.match(submit, /submitted_on_malta: submittedOnMalta/);
});

test("online payment requires guardian presence, then signed paid A4 before activation; offline retains its old checks", () => {
  assert.match(print, /pendingGuardianConsentGap/);
  assert.match(review, /participant\.under18AtSubmission && \(!legacyOffline \|\| application\.printConfirmedAt\)/);
  assert.match(review, /guardianSignoffReady/);
  assert.match(review, /legacyOffline \? !guardianSignoffReady \|\| !application\.printConfirmedAt : !guardianPaymentReady/);
  assert.match(review, /!required\.every\(id=>guardianSignedIds\.includes\(id\)\)/);
  const payment = read("app/api/system/members/applications/[applicationId]/payment/route.ts");
  assert.match(payment, /p\.under_18_at_submission && !p\.guardian_present_verified_at/);
  assert.match(payment, /pendingGuardianConsentGap\(app\.submitted_at,app\.declaration_snapshot,participants\)/);
  assert.match(payment, /p_guardian_signed_participant_ids: body\.guardianSignedParticipantIds/);
  const signed = read("docs/payment-flow/04-signed-activation-draft.sql");
  assert.match(signed, /v_required_guardians is distinct from v_confirmed_guardians/);
  assert.match(signed, /guardian_cosign_verified_at=r\.signed_at/);
  assert.match(submit, /pendingGuardianConsentGap\([\s\S]*guardianParticipants,[\s\S]*true,/);
  assert.match(policy, /guardian_present_verified_at/);
  assert.match(policy, /guardian_cosign_verified_at/);
});
