import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdir } from "node:fs/promises";
import { chromium } from "playwright";

const origin = "http://127.0.0.1:3119";
const artifacts = "test-artifacts/staff-minor-renewal";
const server = spawn(process.execPath,
  ["node_modules/next/dist/bin/next", "start", "-p", "3119", "-H", "127.0.0.1"],
  { stdio: ["ignore", "pipe", "pipe"] });
let logs = "";
for (const stream of [server.stdout, server.stderr]) {
  stream.on("data", (chunk) => { logs = (logs + chunk).slice(-4000); });
}
let browser;
let page;
let submitted = null;
const errors = [];
try {
  await mkdir(artifacts, { recursive: true });
  for (let i = 0; ; i++) {
    try { if ((await fetch(origin + "/staff")).ok) break; } catch {}
    if (i > 150 || server.exitCode !== null) throw new Error("Next did not start: " + logs);
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  browser = await chromium.launch({ headless: true });
  const context = await browser.newContext({ viewport: { width: 920, height: 1100 } });
  await context.route("**/api/system/auth", route => route.fulfill({ json: {
    authenticated: true,
    user: { id: "staff-test", username: "staff", displayName: "TEST Staff",
      gymId: "gym-one", isSuperAdmin: false,
      permissions: ["members.renew", "members.create", "members.view"] },
  } }));
  await context.route("**/api/gyms", route => route.fulfill({ json: {
    gyms: [{ id: "gym-one", name: "Birkirkara", status: "active" }],
  } }));
  await context.route("**/api/system/members/available-prices", async route => {
    // Force the initial empty price state to render before rates arrive.
    await new Promise(resolve => setTimeout(resolve, 300));
    return route.fulfill({ json: {
    catalogVersionId: "catalog-test",
    entries: [
      { membershipType: "single", durationKey: "1_month", amountCents: 5000 },
      { membershipType: "student", durationKey: "1_month", amountCents: 3000 },
    ],
    guardianDeclaration: { id: "guardian-v3-test", versionNo: 3,
      body: "Parent / Guardian Declaration. The guardian consents to this renewal.",
      contentSha256: "guardian-test-hash" },
  } }); });
  await context.route("**/api/system/members/search**", route => {
    const query = new URL(route.request().url()).searchParams.get("q");
    if(query==="BGMTESTBAN") return route.fulfill({json:{candidates:[],banMatch:{
      banId:"synthetic-ban",memberId:"synthetic-member",memberNumber:"BGMTESTBAN",
      fullName:"Fictional Banned Member",dateOfBirth:"1990-01-01",reason:"Fictional conduct reason",hasPhoto:false,hardMatch:true
    }}});
    if (query === "BGMTESTACTIVE") return route.fulfill({ json: {
      candidates: [{ id: "existing-active-test", memberNumber: "BGMTESTACTIVE",
        fullName: "Fictional Active Adult", firstName: "Fictional", lastName: "Active Adult",
        status: "active", membershipExpiry: "2099-12-01", dateOfBirth: "1990-01-01",
        mobile: "79000000", email: "active@example.test" }],
      hasMore: false,
    } });
    return route.fulfill({ json: {
    candidates: [{ id: "existing-minor-test", memberNumber: "BGMTESTMINOR",
      fullName: "Fictional Minor", firstName: "Fictional", lastName: "Minor",
      status: "expired", membershipExpiry: "2026-09-01", mobile: "79000001",
      phone: "79000001", email: "minor@example.test", addressLine1: "Test Street",
      town: "Mosta", idNumber: "TESTMINOR01", dateOfBirth: "2013-02-07",
      nextOfKin: "Fictional Guardian", officialPhotoPath: null }],
  } }); });
  await context.route("**/api/system/members/enroll", route => {
    if (route.request().method() !== "POST") return route.fulfill({ status: 405 });
    submitted = route.request().postDataJSON();
    return route.fulfill({ status: 409, json: { error: "Browser test intentionally stops before saving." } });
  });
  page = await context.newPage();
  page.on("pageerror", err => errors.push(err.message));
  await page.goto(origin+"/staff/members/enroll?kind=renewal&memberNumber=BGMTESTBAN");
  const exactWarning=page.getByRole("dialog",{name:"PERMANENTLY BANNED MEMBER"});
  await exactWarning.waitFor();
  await exactWarning.getByText("Fictional conduct reason",{exact:true}).waitFor();
  await exactWarning.getByText("Photo unavailable",{exact:true}).waitFor();
  assert.equal(await exactWarning.getByRole("button",{name:"Different person — please proceed"}).count(),0);
  await exactWarning.getByRole("button",{name:"Decline / search for another person"}).click();
  assert.equal(submitted,null,"exact banned account must not submit");
  // Reproduce the reported deep link: an active existing member is preselected
  // before the staff member touches the duration field. No save or payment.
  await page.goto(origin + "/staff/members/enroll?kind=renewal&memberNumber=BGMTESTACTIVE");
  await page.getByText("Confirmed existing member", { exact: true }).waitFor();
  assert.equal(await page.getByLabel("Duration").inputValue(), "1_month");
  assert.equal(await page.getByLabel("Starting Date").inputValue(), "02/12/2099");
  assert.equal(await page.getByLabel("Expiry Date").inputValue(), "02/01/2100");
  assert.deepEqual(errors, [], "Active preselected renewal must not crash on initial pricing load");
  await page.getByRole("button", { name: "Remove selection" }).click();
  await page.getByPlaceholder("Member number, name, ID number, mobile or email").fill("BGMTESTACTIVE");
  await page.getByRole("button", { name: "Search", exact: true }).click();
  await page.getByText("Use for renewal", { exact: true }).click();
  await page.getByText("Confirmed existing member", { exact: true }).waitFor();
  assert.equal(await page.getByLabel("Starting Date").inputValue(), "02/12/2099");
  assert.deepEqual(errors, [], "Manual renewal selection must remain safe");
  await page.goto(origin + "/staff/members/enroll?kind=renewal&memberNumber=BGMTESTMINOR");
  await page.getByText("Confirmed existing member", { exact: true }).waitFor();
  await page.getByLabel("Membership Type").selectOption("student");
  await page.getByLabel("Starting Date").fill("25/09/2026");
  await page.getByLabel("Staff Name").fill("TEST Staff");
  await page.getByText("Parent / Guardian Declaration · v3").waitFor();
  await page.getByText(/members under 16 must be accompanied by a responsible adult/).waitFor();
  await page.getByLabel("Guardian full name").fill("Fictional Guardian");
  await page.getByLabel("Guardian ID / passport number").fill("GUARD123");
  await page.getByLabel("Relationship").fill("Parent");
  await page.getByLabel("Guardian mobile").fill("79000002");
  await page.getByLabel("Guardian email").fill("guardian@example.test");
  await page.getByLabel("Guardian address").fill("Test Street");
  await page.getByRole("button", { name: "SUBMIT MEMBERSHIP APPLICATION" }).click();
  await page.getByRole("alert").filter({ hasText: /guardian consent, complete guardian details and confirmation/ }).waitFor();
  assert.equal(submitted, null, "Submission must be blocked until the guardian has reviewed the declaration");
  await page.getByRole("checkbox", { name: /I confirm that the parent \/ legal guardian has reviewed/ }).check();
  await page.getByRole("button", { name: "SUBMIT MEMBERSHIP APPLICATION" }).click();
  await page.getByRole("alert").filter({ hasText: "Browser test intentionally stops before saving." }).waitFor();
  assert.equal(submitted.guardianDeclarationVersionId, "guardian-v3-test");
  assert.equal(submitted.participants.length, 1);
  assert.equal(submitted.participants[0].existingMemberId, "existing-minor-test");
  assert.equal(submitted.participants[0].guardian.fullName, "Fictional Guardian");
  assert.equal(submitted.participants[0].guardianDeclarationPresented, true);
  assert.deepEqual(errors, [], "Minor renewal form must render without client errors");
  await page.screenshot({ path: artifacts + "/minor-renewal-guardian.png", fullPage: true });
  console.log("PASS minor renewal guardian form, published terms and submission requirement");
} catch (error) {
  if (page) await page.screenshot({ path: artifacts + "/failure.png", fullPage: true }).catch(() => {});
  throw error;
} finally {
  if (browser) await browser.close();
  server.kill("SIGTERM");
}

