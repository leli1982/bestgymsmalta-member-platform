import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdir } from "node:fs/promises";
import { chromium } from "playwright";

const origin = "http://127.0.0.1:3101";
const artifacts = "test-artifacts/staff-ui";
const user = {
  id: "browser-staff-user",
  gymId: "bgm-browser-gym",
  username: "browser-gym",
  displayName: "Browser Gym Reception",
  isSuperAdmin: false,
  permissions: [
    "members.view",
    "members.create",
    "members.renew",
    "members.photos.view",
    "members.photos.capture",
    "membership.activate",
    "cards.assign",
    "cards.replace",
    "barcode.scan",
    "orders.sundries.submit",
    "orders.bar.submit",
  ],
};
const member = {
  id: "browser-member",
  memberNumber: "0012345",
  firstName: "Existing",
  lastName: "Member",
  fullName: "Existing Member",
  status: "active",
  classification: "active",
  membershipExpiry: "2027-12-31",
  mobile: "79000000",
  email: "existing@example.test",
  idNumber: "123456M",
  enrollmentGymId: "bgm-browser-gym",
  legacyPkCustomer: "",
  legacyGym: "Browser Gym",
  photoUrl: null,
};

let cardAssigned = false;
let idVerified = false;
let reviewed = false;
let printConfirmed = false;
let paid = false;
let paymentCalls = 0;
const receivedAt = '2026-09-15T12:00:00.000Z';
const receiptId = 'receipt-browser';
const revision = '2026-09-15T11:00:00.000Z';
let activated = false;
let voucherApproved = false;
const applicationId = "app-browser";
const participantId = "participant-browser";
let banMatches=[{banId:"synthetic-ban",participantId,participantOrder:1,memberId:"fictional-banned-member",
  memberNumber:"BGMTESTBAN",fullName:"Browser Queue Member",dateOfBirth:"1990-01-01",
  reason:"Fictional conduct reason",hasPhoto:true,photoUrl:`/api/system/members/photo?applicationMemberId=${participantId}&inline=1`,
  hardMatch:false,declined:false,revision:"0123456789abcdef0123456789abcdef"}];
let banReviewCalls=0;

function queueApplication() {
  return {
    id: applicationId,
    reference: "BGMAPP-BROWSER",
    kind: "new",
    source: "tablet",
    reviewedBySystemUserId: reviewed ? user.id : null,
    status: activated ? "activated" : paid ? "paid_pending_signature" : "submitted",
    membershipType: "single",
    enrollmentGymId: "bgm-browser-gym",
    enrollmentGymName: "Browser Gym",
    submittedAt: "2026-09-15T11:00:00.000Z",
    createdAt: "2026-09-15T11:00:00.000Z",
    participants: [
      {
        id: participantId,
        participantOrder: 1,
        fullName: "Browser Queue Member",
        hasPhoto: true,
        cardAssigned,
        reservedBarcode: cardAssigned ? "CARD-12345" : null,
      },
    ],
  };
}

function applicationDetail() {
  return {
    banMatches,
    id: applicationId,
    reference: "BGMAPP-BROWSER",
    kind: "new",
    source: "tablet",
    reviewedBySystemUserId: reviewed ? user.id : null,
    printConfirmedAt: printConfirmed ? "2026-09-15T12:00:00.000Z" : null,
    status: activated ? "activated" : paid ? "paid_pending_signature" : "submitted",
    membershipType: "single",
    durationKey: "1_month",
    startDate: "2026-09-15",
    expiryDate: "2026-10-15",
    enrollmentGymId: "bgm-browser-gym",
    enrollmentGymName: "Browser Gym",
    submittedAt: "2026-09-15T11:00:00.000Z",
    paymentReceivedAt: paid ? receivedAt : null,
    updatedAt: revision,
    activatedAt: activated ? receivedAt : null,
    paymentReceipt: paid ? {id:receiptId,receivedAt,paymentMethod:"cash",paymentOtherText:null,staffName:"Browser Staff",basePriceCents:3000,discountAmountCents:300,finalAmountCents:2700,voucherCode:"SAVE10",reimbursementCents:0,extensionMonths:0,extensionDays:0,expiryDate:"2026-10-15",printedAt:printConfirmed?receivedAt:null,signedAt:activated?receivedAt:null} : null,
    basePriceCents: 3000,
    currency: "EUR",
    priceCatalogVersionId: "catalog-browser",
    declarationSnapshot: {
      gymRules: { versionNo: 1, body: "Browser gym rules" },
      privacy: { versionNo: 1, body: "Browser privacy notice" },
      health: { versionNo: 1, body: "Browser health declaration" },
    },
    sameAddressVerified: false,
    participants: [
      {
        id: participantId,
        participantOrder: 1,
        updatedAt: revision,
        existingMemberId: null,
        matchedMemberId: null,
        identityMatchState: "clear",
        duplicateContactWarning: false,
        under18AtSubmission: false,
        firstName: "Browser",
        lastName: "Queue Member",
        addressLine1: "1 Test Street",
        addressLine2: "",
        town: "Browser Town",
        postcode: "BGM 1000",
        idNumber: "999999M",
        dateOfBirth: "1990-01-01",
        phone: "79000001",
        email: "queue@example.test",
        nextOfKin: "Test Kin",
        guardianName: "",
        guardianIdNumber: "",
        guardianRelationship: "",
        guardianPhone: "",
        guardianEmail: "",
        guardianAddress: "",
        idVerified,
        studentEligibilityVerified: false,
        guardianPresentVerified: false,
        guardianCosignVerified: false,
        hasPhoto: true,
        photoUrl: `/api/system/members/photo?applicationMemberId=${participantId}`,
        applicationPhotoUrl: `/api/system/members/photo?applicationMemberId=${participantId}`,
        reservedBarcode: cardAssigned ? "CARD-12345" : null,
        currentBarcode: "BGM-BROWSER-DISPLAY-ONLY",
        currentCredentialBarcode: null,
        cardVerified: false,
        renewalCardAction: null,
        scannedBarcode: null,
      },
    ],
  };
}

const server = spawn(
  process.execPath,
  ["node_modules/next/dist/bin/next", "start", "-p", "3101", "-H", "127.0.0.1"],
  { stdio: ["ignore", "pipe", "pipe"] }
);
let serverOutput = "";
for (const stream of [server.stdout, server.stderr]) {
  stream.on("data", (data) => {
    serverOutput = (serverOutput + data).slice(-6000);
  });
}

let browser;
let page;
const pageErrors = [];

async function waitVisible(locator) {
  await locator.waitFor({ state: "visible", timeout: 15000 });
}

try {
  await mkdir(artifacts, { recursive: true });
  for (let attempt = 0; ; attempt++) {
    try {
      if ((await fetch(origin + "/staff")).ok) break;
    } catch {}
    if (attempt > 100 || server.exitCode !== null) {
      throw new Error("Next.js did not start: " + serverOutput);
    }
    await new Promise((resolve) => setTimeout(resolve, 100));
  }

  browser = await chromium.launch({ headless: true });
  const context = await browser.newContext({ viewport: { width: 1024, height: 768 } });
  await context.addInitScript(() => { window.print = () => {}; });
  await context.route(`**/api/system/members/applications/${applicationId}/reserve-numbers`, (route) => {
    assert.equal(route.request().method(), "POST");
    return route.fulfill({ json: { ok: true, reserved: { newReservations: 0 } } });
  });

  await context.route(`**/api/system/members/applications/${applicationId}/print`, (route) => {
    if (route.request().method() === "POST") {
      throw new Error("Online paid print must use receipt-specific confirmation");
    }
    assert.equal(route.request().method(), "GET");
    const detail = applicationDetail();
    return route.fulfill({
      json: {
        application: {
          ...detail,
          applicationReference: detail.reference,
          applicationStaffName: "Browser Staff",
          activationStaffName: null,
          paymentReceiptId: paid ? receiptId : null,
          paidPrintConfirmedAt: printConfirmed ? receivedAt : null,
          paymentMethod: paid ? "cash" : null,
          paymentStaffName: paid ? "Browser Staff" : null,
          discountCode: paid ? "SAVE10" : null,
          discountPercentage: paid ? 10 : null,
          discountAmountCents: paid ? 300 : null,
          finalAmountCents: paid ? 2700 : detail.basePriceCents,
          participants: detail.participants.map((participant) => ({
            ...participant,
            memberId: null,
            // Actual BGM number reserved before this first printed agreement.
            memberNumber: "BGM15000",
            barcode: cardAssigned ? "CARD-12345" : null,
            photoUrl: null,
          })),
        },
      },
    });
  });
  page = await context.newPage();
  page.on("pageerror", (error) => pageErrors.push(error.message));

  await page.route("**/api/system/auth", async (route) => {
    const method = route.request().method();
    if (method === "GET") {
      return route.fulfill({ json: { authenticated: true, user } });
    }
    if (method === "DELETE") {
      return route.fulfill({ json: { ok: true } });
    }
    return route.fulfill({ status: 405, json: { error: "Unexpected auth method" } });
  });

  await page.route("**/api/system/staff/realtime", (route) =>
    route.fulfill({ json: { enabled: false } })
  );

  let homeScanCount = 0;
  await page.route("**/api/system/barcode/scan", (route) => {
    assert.equal(route.request().method(), "POST");
    const payload = route.request().postDataJSON();
    assert.equal(payload.membershipNumber, "BGM0000123");
    homeScanCount += 1;
    return route.fulfill({
      json: {
        result: "granted",
        granted: true,
        duplicate: false,
        scanId: "scan-home-browser",
        scannedAt: "2026-09-18T10:00:00.000Z",
        scannedBarcode: "BGM0000123",
        credentialKind: "member_number",
        cardStatus: "member_number",
        gym: { id: "bgm-browser-gym", name: "Browser Gym" },
        member: {
          id: member.id,
          memberNumber: "BGM0000123",
          fullName: "Existing Member",
          status: "active",
          membershipExpiry: "2027-12-31",
          enrollmentGymId: "bgm-browser-gym",
          enrollmentGymName: "Browser Gym",
          hasPhoto: true,
          photoRequired: false,
          photoUrl: null,
        },
      },
    });
  });

  await page.route("**/api/system/members/search?*", (route) => {
    const url = new URL(route.request().url());
    assert.ok(url.searchParams.has("status"));
    return route.fulfill({ json: { candidates: [member], hasMore: false } });
  });

  await page.route("**/api/system/members/applications", (route) =>
    route.fulfill({ json: { applications: activated ? [] : [queueApplication()] } })
  );

  await page.route("**/api/system/members/photo?**", (route) => {
    const url = new URL(route.request().url());
    assert.equal(url.searchParams.get("applicationMemberId"), participantId);
    assert.equal(url.searchParams.get("inline"), "1");
    return route.fulfill({
      contentType: "image/svg+xml",
      body: '<svg xmlns="http://www.w3.org/2000/svg" width="80" height="100"><rect width="80" height="100" fill="#999"/></svg>',
    });
  });

  await page.route(`**/api/system/members/applications/${applicationId}/ban-review`,route=>{
    assert.equal(route.request().method(),"POST");
    assert.deepEqual(route.request().postDataJSON(),{banId:"synthetic-ban",participantId,decision:"different_person",revision:"0123456789abcdef0123456789abcdef"});
    banReviewCalls++;
    banMatches=[];
    return route.fulfill({json:{ok:true,declined:false,paymentReviewRequired:false}});
  });
  await page.route(`**/api/system/members/applications/${applicationId}`, async (route) => {
    if (route.request().method() === "PATCH") {
      const payload = route.request().postDataJSON();
      assert.equal(payload.action, "save_review");
      assert.equal(payload.membershipType, "single");
      assert.equal(payload.participants?.[0]?.idVerified, true);
      idVerified = true;
      reviewed = true;
      return route.fulfill({ json: { ok: true, review: { applicationId } } });
    }
    return route.fulfill({ json: { application: applicationDetail() } });
  });

  // The payment quote must follow edits immediately, before any real
  // application save or activation. All values are fictional.
  await page.route(`**/api/system/members/applications/${applicationId}/price-preview?*`, (route) => {
    assert.equal(route.request().method(), "GET");
    const url = new URL(route.request().url());
    assert.equal(url.searchParams.get("membershipType"), "single");
    const durationKey = url.searchParams.get("durationKey");
    if (durationKey === "6_months") {
      return route.fulfill({ status: 409, json: {
        error: "This membership duration is not available at a published price.",
      } });
    }
    assert.ok(["1_month", "3_months"].includes(durationKey));
    return route.fulfill({ json: {
      membershipType: "single", durationKey,
      basePriceCents: durationKey === "3_months" ? 9000 : 3000,
      currency: "EUR", priceCatalogVersionId: "catalog-browser",
      source: durationKey === "1_month" ? "saved" : "current",
    } });
  });

  await page.route("**/api/system/members/card/assign", (route) => {
    assert.equal(route.request().method(), "POST");
    const payload = route.request().postDataJSON();
    assert.deepEqual(payload, {
      applicationMemberId: participantId,
      barcode: "CARD-12345",
    });
    cardAssigned = true;
    return route.fulfill({
      json: {
        ok: true,
        reservation: {
          id: "credential-browser",
          applicationMemberId: participantId,
          barcodeValue: "CARD-12345",
          status: "reserved",
        },
      },
    });
  });

  await page.route("**/api/system/members/active-vouchers*", (route) => {
    assert.equal(route.request().method(), "GET");
    return route.fulfill({ json: {
      vouchers: [
        { code: "SAVE10", percentage: 10 },
        { code: "STUDENT VOUCHER", percentage: 100 },
      ],
    } });
  });

  await page.route(`**/api/system/members/applications/${applicationId}/voucher-approval?*`, (route) => {
    assert.equal(route.request().method(), "GET");
    return route.fulfill({ json: {
      status: voucherApproved ? "approved" : "pending",
      note: null,
    } });
  });

  await page.route(`**/api/system/members/applications/${applicationId}/discount`, (route) => {
    assert.equal(route.request().method(), "POST");
    const payload = route.request().postDataJSON();
    assert.deepEqual(payload, { code: "SAVE10" });
    return route.fulfill({
      json: {
        code: "SAVE10",
        percentage: 10,
        basePriceCents: 3000,
        discountAmountCents: 300,
        finalAmountCents: 2700,
        requiresVerification: true,
        approvalStatus: "pending",
        currency: "EUR",
        priceCatalogVersionId: "catalog-browser",
        voucherQuote: { testQuote: true },
      },
    });
  });

  await page.route("**/api/system/members/enroll", () => { throw new Error("Online workflow must not call legacy activation"); });
  await context.route(`**/api/system/members/applications/${applicationId}/payment`, (route) => {
    assert.equal(route.request().method(), "POST");
    const payload = route.request().postDataJSON();
    if (payload.action === "record_payment") {
      assert.equal(paid, false);
      assert.equal(activated, false);
      assert.equal(voucherApproved,true);
      assert.equal(payload.paymentMethod,"cash");
      assert.equal(payload.staffName,"Browser Staff");
      assert.equal(payload.discountCode,"SAVE10");
      assert.equal(payload.expectedFinalAmountCents,2700);
      assert.equal(payload.expectedUpdatedAt,revision);
      assert.deepEqual(payload.expectedParticipants,[{id:participantId,updatedAt:revision,reservedBarcode:"CARD-12345",currentBarcode:null}]);
      assert.deepEqual(payload.voucherQuote,{testQuote:true});
      paymentCalls++;
      paid=true;
      return route.fulfill({json:{ok:true,result:{receiptId,status:"paid_pending_signature",paymentReceivedAt:receivedAt,expiryDate:"2026-10-15"}}});
    }
    assert.equal(paid,true);
    assert.equal(payload.receiptId,receiptId);
    if(payload.action==="confirm_paid_print"){
      assert.equal(activated,false);
      printConfirmed=true;
      return route.fulfill({json:{ok:true,result:{receiptId,confirmedAt:receivedAt}}});
    }
    assert.equal(payload.action,"activate_signed");
    assert.equal(printConfirmed,true);
    assert.equal(payload.signedFormConfirmed,true);
    assert.equal(payload.staffName,"Browser Staff");
    assert.deepEqual(payload.guardianSignedParticipantIds,[]);
    assert.equal(paymentCalls,1);
    activated=true;
    return route.fulfill({json:{ok:true,result:{receiptId,applicationId,expiryDate:"2026-10-15"}}});
  });

  await page.goto(origin + "/staff");
  await waitVisible(page.getByRole("heading", { name: "Browser Gym Reception", exact: true }));
  await waitVisible(page.getByRole("heading", { name: "READY TO SCAN", exact: true }));
  const homeScanner = page.getByPlaceholder("Barcode scanner input");
  await homeScanner.fill("BGM0000123");
  await page.getByRole("button", { name: "Scan", exact: true }).click();
  await waitVisible(page.getByRole("heading", { name: "ACCESS GRANTED", exact: true }));
  await waitVisible(page.getByText("Scanned via BGM member number", { exact: true }));
  await page.getByRole("button", { name: "Close / Scan Next", exact: true }).click();
  await waitVisible(page.getByRole("heading", { name: "READY TO SCAN", exact: true }));
  assert.equal(homeScanCount, 1, "staff home must process a barcode without opening Reception");
  await waitVisible(page.getByRole("button", { name: "Members", exact: true }));
  await waitVisible(page.getByRole("link", { name: "New Member", exact: true }));
  await waitVisible(page.getByRole("link", { name: "Renew", exact: true }));
  await waitVisible(page.getByRole("button", { name: "Waiting", exact: true }));
  await waitVisible(page.getByRole("link", { name: "Reception Tools", exact: true }));
  await waitVisible(page.getByRole("link", { name: "Sundries", exact: true }));
  await waitVisible(page.getByRole("link", { name: "Bar", exact: true }));
  assert.equal(await page.getByText("1 WAITING", { exact: true }).count() >= 1, true);
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, "staff dashboard must fit tablet viewport");
  await page.screenshot({ path: artifacts + "/dashboard-1024.png", fullPage: true });

  await page.getByRole("button", { name: "Members", exact: true }).click();
  await waitVisible(page.getByPlaceholder("Search name, BGM number, card / pkCustomer, ID, phone or email"));
  await page.getByPlaceholder("Search name, BGM number, card / pkCustomer, ID, phone or email").fill("123456M");
  await waitVisible(page.getByText("Existing Member", { exact: true }));
  await page.getByRole("button", { name: "ACTIVE", exact: true }).click();
  await waitVisible(page.getByText("Existing Member", { exact: true }));
  await page.getByRole("button", { name: "ALL", exact: true }).click();

  await page.getByText("Browser Queue Member", { exact: true }).click();
  const banWarning=page.getByRole("dialog",{name:"SUSPECTED BANNED PERSON"});
  await waitVisible(banWarning);
  await waitVisible(banWarning.getByText("Fictional conduct reason",{exact:true}));
  await waitVisible(banWarning.getByRole("img",{name:"Recorded member photograph"}));
  await waitVisible(banWarning.getByRole("button",{name:"Same person — decline membership"}));
  assert.equal(await page.getByRole("button",{name:"CONFIRM REVIEW → CONTINUE",exact:true}).count(),0);
  await page.screenshot({path:artifacts+"/member-ban-warning.png",fullPage:true});
  await banWarning.getByRole("button",{name:"Different person — please proceed"}).click();
  await waitVisible(page.getByRole("heading", { name: "Review online application", exact: true }));
  assert.equal(banReviewCalls,1);
  await waitVisible(page.getByRole("button", { name: "CONFIRM REVIEW → CONTINUE", exact: true }));
  // The global scanner must interrupt another Staff popup without losing
  // the current applicant review or changing a focused checkbox.
  const idCheck = page.getByLabel("ID / passport verified");
  await idCheck.focus();
  await page.keyboard.press("F9");
  await page.keyboard.type("BGM0000123", { delay: 4 });
  await page.keyboard.press("Enter");
  const globalAccess = page.getByRole("dialog", { name: "ACCESS GRANTED" });
  await waitVisible(globalAccess);
  assert.equal(await idCheck.isChecked(), false);
  await globalAccess.getByRole("button", { name: "Close / Return to Staff Task" }).click();
  await waitVisible(page.getByRole("heading", { name: "Review online application", exact: true }));
  assert.equal(await idCheck.isChecked(), false);

  const applicantPhoto = page.getByRole("img", { name: "Browser Queue Member photo" });
  await waitVisible(applicantPhoto);
  await applicantPhoto.evaluate(async (image) => {
    if (!(image instanceof HTMLImageElement)) throw new Error("Expected applicant photo");
    if (!image.complete) await new Promise((resolve, reject) => {
      image.addEventListener("load", resolve, { once: true });
      image.addEventListener("error", reject, { once: true });
    });
    if (image.naturalWidth === 0) throw new Error("Applicant photo failed to render");
  });
  assert.equal(await page.getByRole("button", { name: "CONFIRM REVIEW → CONTINUE", exact: true }).isDisabled(), true);
  assert.equal(await page.getByRole("button", { name: "SCAN CARD", exact: true }).count(), 0);
  assert.equal(await page.getByRole("button", { name: "PAYMENT RECEIVED", exact: true }).count(), 0);
  await page.screenshot({ path: artifacts + "/review-1024.png", fullPage: true });

  await page.getByLabel("ID / passport verified").check();
  await page.getByRole("button", { name: "CONFIRM REVIEW → CONTINUE", exact: true }).click();
  await waitVisible(page.getByRole("heading", { name: "Complete membership", exact: true }));
  await waitVisible(page.getByRole("button", { name: "SCAN CARD", exact: true }));
  assert.equal(await page.getByRole("button", { name: "PAYMENT RECEIVED", exact: true }).isDisabled(), true);
  assert.equal(await page.getByRole("button", { name: "PRINT MEMBERSHIP", exact: true }).count(), 0);

  await page.getByRole("button", { name: "SCAN CARD", exact: true }).click();
  await waitVisible(page.getByPlaceholder("Scanner input", { exact: true }));
  await page.getByRole("button", { name: /Enter card manually/i }).click();
  await waitVisible(page.getByPlaceholder("Enter card barcode manually"));
  await page.getByPlaceholder("Enter card barcode manually").fill("CARD-12345");
  await page.getByRole("button", { name: "Confirm card", exact: true }).click();
  await page.getByText("CARD ASSIGNED ✓", { exact: true }).waitFor({ state: "visible", timeout: 15000 });
  assert.equal(await page.getByRole("button", { name: "PAYMENT RECEIVED", exact: true }).isEnabled(), true);
  assert.equal(await page.getByRole("button", { name: "PRINT MEMBERSHIP", exact: true }).count(), 0);
  await page.getByRole("button", { name: "PAYMENT RECEIVED", exact: true }).click();
  await waitVisible(page.getByText("Base Price", { exact: true }));
  await waitVisible(page.getByText("Saved application price confirmed.", { exact: true }));
  const paymentPanel = page.getByRole("heading", { name: "Confirm payment received" }).locator("..");
  assert.equal(await paymentPanel.getByText("€30.00", { exact: true }).count(), 2);

  // Regression from the real Staff recording: changing duration used to keep
  // the old €30 displayed until the form was saved. It must now show €90.
  const duration = page.getByRole("combobox", { name: "Duration" });
  await duration.selectOption("3_months");
  await waitVisible(page.getByText("Updated published price for this membership. Reapply any discount.", { exact: true }));
  assert.equal(await paymentPanel.getByText("€90.00", { exact: true }).count(), 2);
  assert.equal(await page.getByLabel("Expiry date").inputValue(), "15/12/2026");
  await page.screenshot({ path: artifacts + "/payment-updated-duration-90.png", fullPage: true });

  // An unavailable duration is never silently quoted at the old price.
  await duration.selectOption("6_months");
  await waitVisible(page.getByText("This membership duration is not available at a published price.", { exact: true }));
  assert.equal(await paymentPanel.getByText("€90.00", { exact: true }).count(), 0);

  // Restore the original selection for the established voucher + activation flow.
  await duration.selectOption("1_month");
  await waitVisible(page.getByText("Saved application price confirmed.", { exact: true }));
  assert.equal(await paymentPanel.getByText("€30.00", { exact: true }).count(), 2);
  assert.equal(await page.getByLabel("Expiry date").inputValue(), "15/10/2026");
  const voucherSelect = page.getByRole("combobox", { name: "Discount code" });
  await waitVisible(voucherSelect);
  await page.waitForFunction(() => {
    const dropdown = document.querySelector('select[aria-label="Discount code"]');
    return dropdown && dropdown.querySelector('option[value="SAVE10"]');
  });
  assert.equal(await voucherSelect.inputValue(), "", "No voucher should be selected by default");
  await voucherSelect.selectOption("SAVE10");
  await page.getByRole("button", { name: "Apply code", exact: true }).click();
  await waitVisible(page.getByText("10% · -€3.00", { exact: true }));
  await waitVisible(page.getByText(/Awaiting Super Admin approval/));
  assert.equal(await page.getByRole("button", {name:"PAYMENT RECEIVED & PRINT",exact:true}).isDisabled(),true,
    "Staff must not activate a voucher pending Super Admin approval");
  voucherApproved = true;
  await page.getByText(/Super Admin approved this voucher/).waitFor({state:"visible",timeout:16000});
  assert.equal(await page.getByRole("button", {name:"PAYMENT RECEIVED & PRINT",exact:true}).isDisabled(),true,
    "Normal payment fields are still required after approval");
  await page.getByLabel("Cash").check();
  await waitVisible(page.getByPlaceholder("Payment Staff Name"));
  await page.getByPlaceholder("Payment Staff Name").fill("Browser Staff");
  const popupEvent = page.waitForEvent("popup");
  await page.getByRole("button", { name: "PAYMENT RECEIVED & PRINT", exact: true }).click();
  const popup = await popupEvent;
  popup.on("pageerror",error=>pageErrors.push(error.message));
  await waitVisible(page.getByRole("heading",{name:"PAID — AWAITING SIGNATURE",exact:true}));
  assert.equal(paymentCalls,1);
  assert.equal(activated,false);
  assert.equal(await page.getByRole("button",{name:"SIGN CONFIRMED & ACTIVATE MEMBERSHIP",exact:true}).count(),0);
  await waitVisible(popup.getByRole("button",{name:"CONFIRM PRINTED",exact:true}));
  await popup.getByRole("button",{name:"CONFIRM PRINTED",exact:true}).click();
  await waitVisible(popup.getByRole("button",{name:"Return to Staff Flow",exact:true}));
  await popup.close();
  await page.bringToFront();
  await page.getByRole("button",{name:"Refresh payment status",exact:true}).click();
  await waitVisible(page.getByRole("button",{name:"SIGN CONFIRMED & ACTIVATE MEMBERSHIP",exact:true}));
  assert.equal(await page.getByRole("button",{name:"SIGN CONFIRMED & ACTIVATE MEMBERSHIP",exact:true}).isDisabled(),true);
  // Close the dialog and reopen the same paid application: never collect again.
  await page.getByRole("button",{name:"Close review",exact:true}).click();
  await page.getByText("Browser Queue Member",{exact:true}).click();
  await waitVisible(page.getByRole("heading",{name:"PAID — AWAITING SIGNATURE",exact:true}));
  assert.equal(await page.getByRole("button",{name:"PAYMENT RECEIVED",exact:true}).count(),0);
  await page.getByLabel("I confirm the paid form has been signed by the member(s) and staff.").check();
  await page.getByPlaceholder("Activation Staff Name").fill("Browser Staff");
  await page.getByRole("button",{name:"SIGN CONFIRMED & ACTIVATE MEMBERSHIP",exact:true}).click();
  await waitVisible(page.getByRole("heading", { name: "MEMBERSHIP ACTIVE", exact: true }));
  await page.screenshot({ path: artifacts + "/success-1024.png", fullPage: true });

  for (let attempt = 0; attempt < 50; attempt++) {
    if ((await page.getByText("0 WAITING", { exact: true }).count()) > 0) break;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  assert.equal(await page.getByText("0 WAITING", { exact: true }).count() >= 1, true, "activated application must leave the waiting queue");
  assert.deepEqual(pageErrors, [], "staff dashboard must not raise browser errors");
  console.log("PASS staff dashboard review → card → payment → print → recover → sign → activate");
} catch (error) {
  if (page) {
    await page.screenshot({ path: artifacts + "/failure.png", fullPage: true }).catch(() => {});
  }
  throw error;
} finally {
  if (browser) await browser.close();
  server.kill("SIGTERM");
}

