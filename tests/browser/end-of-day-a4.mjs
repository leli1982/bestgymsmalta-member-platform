import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { chromium } from "playwright";

const origin = "http://127.0.0.1:3117";
const server = spawn(process.execPath,
  ["node_modules/next/dist/bin/next", "start", "-p", "3117", "-H", "127.0.0.1"],
  { stdio: ["ignore", "pipe", "pipe"] });
let output = "";
for (const stream of [server.stdout, server.stderr]) {
  stream.on("data", chunk => { output = (output + chunk).slice(-5000); });
}
let browser;

async function waitForServer() {
  for (let attempt = 0; ; attempt++) {
    try { if ((await fetch(origin + "/staff/end-of-day")).ok) return; } catch {}
    if (attempt > 120 || server.exitCode !== null) {
      throw new Error("Next server did not start: " + output);
    }
    await new Promise(resolve => setTimeout(resolve, 100));
  }
}

function fixture(count, combined = false) {
  const voucherCents = Math.min(count * 200, 11500);
  const barCash = Math.floor(count * 100 / 2);
  const barCard = count * 100 - barCash;
  return {
    id: "11111111-2222-4333-8444-555555555555",
    gymName: "Tal Qroqq Gym",
    businessDate: "2026-11-18",
    staffName: "Example Staff",
    memberships: { cashCents: 5000, cardCents: 10000, otherCents: 0 },
    renewals: { cashCents: 2000, cardCents: 1500, otherCents: 0 },
    vouchers: Array.from({ length: count }, (_, i) => ({
      voucherCode: "VOUCHER-" + (i+1), quantity: 1, reimbursementTotalCents: 200,
    })),
    barItems: Array.from({ length: count }, (_, i) => ({
      itemName: "Example bar item " + (i+1), quantity: 1, unitPriceCents: 100, lineTotalCents: 100,
    })),
    voucherReimbursementCents: voucherCents,
    ...(combined ? { countedCashCents: 7000 + barCash, countedCardCents: 11500 - voucherCents + barCard, barCashCents: barCash, barCardCents: barCard, barDiscrepancyReason: null } : {}),
    barSalesCents: count * 100,
    grossCents: 18500 + count * 100,
    expenses: Array.from({ length: count }, (_, i) => ({
      id: "expense-" + (i+1), description: "Example expense " + (i+1), amountCents: 10,
    })),
    expensesTotalCents: count * 10,
    dailyTotalCents: 18500 + count * 90,
    submittedAt: "2026-11-18T10:00:00.000Z",
  };
}

async function verifySubmittedReport(context, count, combined = false) {
  const page = await context.newPage();
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.addInitScript(() => {
    window.__printTestCalls = 0;
    window.print = () => { window.__printTestCalls += 1; };
  });
  await page.route("**/api/system/end-of-day*", route =>
    route.fulfill({ json: { gymId: "bgm-browser-gym", gymName: "Tal Qroqq Gym",
      businessDate: "2026-11-18", submitted: true, report: fixture(count, combined) } })
  );
  await page.goto(origin + "/staff/end-of-day");
  await page.getByText("End of Day submitted").waitFor({ timeout: 15000 });
  // An already-closed report must not be printed automatically on load.
  await page.waitForTimeout(150);
  assert.equal(await page.evaluate(() => window.__printTestCalls), 0,
    "opening previous report must never trigger automatic print");
  const printed = await page.pdf({ preferCSSPageSize: true, printBackground: false });
  const pageCount = (Buffer.from(printed).toString("latin1").match(/\/Type\s*\/Page\b/g) || []).length;
  assert.equal(pageCount, 1, "End of Day " + count + " item fixture must fit on one A4 sheet");
  const text = await page.locator(".bgm-eod-print-only").textContent();
  assert.match(text, /END OF DAY TOTAL/);
  assert.match(text, /Example Staff/);
  if (count > 12) assert.match(text, /additional bar items: see digital report/);
  if (combined) {
    assert.match(text, /Staff Closing Reconciliation/);
    const footer = page.locator(".bgm-eod-print-only [aria-label='Staff Closing Reconciliation']");
    const rows = await footer.locator("tbody tr").allTextContents();
    assert.equal(rows.length, 7, "printed footer includes closing rows, expenses and net totals");
    assert.match(rows[0], /Total cash/);
    assert.match(rows[1], /Total cards \(excl\. vouchers\)/);
    assert.match(rows[2], /Grand total counted/);
    assert.match(rows[3], /Grand total expected/);
    assert.match(rows[4], /Total expenses/);
    assert.match(rows[5], /END OF DAY TOTAL \(net after expenses/);
    assert.equal(await page.locator(".bgm-eod-print-only .bgm-eod-print-totals").count(), 0, "combined print avoids repeating the same gross, expenses and net totals");
    const expectedNet = new Intl.NumberFormat("en-MT", { style: "currency", currency: "EUR" }).format(fixture(count, combined).dailyTotalCents / 100);
    assert.equal((await footer.locator("tbody tr").nth(5).locator("td").last().textContent()).trim(), expectedNet, "expected net matches the stored report total");
    assert.match(rows[6], /Difference.*SHIFT BALANCED/);
    if (count > 0) assert.match(rows[0], /Not recorded/);
    assert.doesNotMatch(await footer.textContent(), /Calculated Bar cash|Calculated Bar card/);
  } else assert.doesNotMatch(text, /Staff Closing Reconciliation/);
  await page.getByRole("button", { name: /PRINT \/ REPRINT A4 END OF DAY/ }).click();
  assert.equal(await page.evaluate(() => window.__printTestCalls), 1, "manual reprint available");
  assert.deepEqual(errors, [], "no browser exceptions");
  await page.close();
}

async function verifyPreviousReport(context) {
  const page = await context.newPage();
  const report = fixture(3, true);
  const errors = [];
  const requests = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.addInitScript(() => {
    window.__printTestCalls = 0;
    window.print = () => { window.__printTestCalls += 1; };
  });
  await page.route("**/api/system/end-of-day*", async route => {
    requests.push(route.request().method());
    const params = new URL(route.request().url()).searchParams;
    if (params.get("staffHistory") !== "1") {
      return route.fulfill({ json: { ...report, gymId: "bgm-browser-gym", submitted: false, shiftStartedAt: null } });
    }
    if (params.get("reportId")) return route.fulfill({ json: { report } });
    return route.fulfill({ json: { reports: [{
      id: report.id, businessDate: report.businessDate, staffName: report.staffName,
      shiftSequence: 2, shiftStartedAt: null, shiftEndedAt: report.submittedAt, dailyTotalCents: report.dailyTotalCents,
    }], hasMore: false } });
  });
  await page.goto(origin + "/staff/end-of-day");
  const historyLink = page.getByRole("link", { name: "Reprint Previous End of Day" });
  await historyLink.waitFor();
  assert.equal(await historyLink.getAttribute("target"), "_blank");
  await page.goto(origin + "/staff/end-of-day/history");
  await page.getByRole("button", { name: /18\/11\/2026 · Shift 2/ }).click();
  await page.getByRole("button", { name: "PRINT / REPRINT A4 END OF DAY" }).waitFor();
  assert.equal(await page.evaluate(() => window.__printTestCalls), 0);
  const article = page.locator(".bgm-eod-print-only");
  assert.equal(await article.count(), 1);
  assert.match(await article.textContent(), new RegExp(report.id));
  const printed = await page.pdf({ preferCSSPageSize: true, printBackground: false });
  assert.equal((Buffer.from(printed).toString("latin1").match(/\/Type\s*\/Page\b/g) || []).length, 1);
  for (let i = 0; i < 2; i++) await page.getByRole("button", { name: "PRINT / REPRINT A4 END OF DAY" }).click();
  assert.equal(await page.evaluate(() => window.__printTestCalls), 2);
  await page.getByRole("button", { name: "Back to previous reports" }).click();
  await page.getByRole("button", { name: /Shift 2/ }).waitFor();
  assert.equal(await article.count(), 0);
  assert.ok(requests.length >= 3);
  assert.ok(requests.every(method => method === "GET"));
  assert.deepEqual(errors, []);
  await page.close();
}

async function verifyCombinedEntry(context) {
  const page = await context.newPage();
  const report = { ...fixture(0), memberships:{cashCents:49500,cardCents:30000,otherCents:0}, renewals:{cashCents:49500,cardCents:15800,otherCents:0}, vouchers:[{voucherCode:"STUDENT VOUCHER",quantity:1,reimbursementTotalCents:30000}], barItems:[{itemName:"Test Bar sales",quantity:1,lineTotalCents:15290,unitPriceCents:15290}], voucherReimbursementCents:30000, barSalesCents:15290, grossCents:160090, dailyTotalCents:160090, countedCashCents:101920,countedCardCents:28170,barCashCents:2920,barCardCents:12370 };
  let body;
  await page.addInitScript(() => { window.print = () => {}; });
  await page.route("**/api/system/end-of-day*", async route => {
    if (route.request().method() === "POST") {
      body = route.request().postDataJSON();
      return route.fulfill({ json:{ ok:true, report } });
    }
    return route.fulfill({ json:{ ...report, gymId:"bgm-browser-gym", submitted:false, shiftStartedAt:null } });
  });
  await page.goto(origin + "/staff/end-of-day");
  await page.getByLabel("Total cash counted", {exact:true}).fill("1019.20");
  await page.getByLabel("Total card slips found", {exact:true}).fill("281.70");
  const summary=page.locator(".bgm-eod-screen-report [aria-label='Staff Closing Reconciliation']").or(page.locator("section[aria-label='Staff Closing Reconciliation']"));
  await summary.getByText("SHIFT BALANCED").waitFor();
  assert.match(await summary.textContent(), /29\.20/);
  assert.match(await summary.textContent(), /123\.70/);
  assert.match(await summary.textContent(), /281\.70/);
  assert.equal(await page.getByLabel("Bar discrepancy reason").count(),0);
  await page.getByLabel("Total cash counted", {exact:true}).fill("1009.20");
  await page.getByLabel("Bar discrepancy reason").waitFor();
  await page.getByLabel("Total cash counted", {exact:true}).fill("1019.20");
  await page.getByLabel("End of Day Staff Name").fill("Example Staff");
  await page.getByRole("button",{name:"Print + Submit"}).click();
  await page.getByText("End of Day submitted").waitFor();
  assert.equal(body.countedCashCents,101920);
  assert.equal(body.countedCardCents,28170);
  assert.equal(body.expectedMembershipCashCents,99000);
  assert.equal(body.expectedMembershipCardCents,45800);
  assert.equal(body.expectedVoucherCents,30000);
  assert.equal(body.barDiscrepancyReason,"");
  assert.equal("barCashCents" in body,false);
  await page.close();
}

try {
  await waitForServer();
  browser = await chromium.launch({ headless: true });
  const context = await browser.newContext({ viewport: { width: 1200, height: 900 } });
  await verifySubmittedReport(context, 3);
  await verifySubmittedReport(context, 70);
  await verifySubmittedReport(context, 3, true);
  await verifySubmittedReport(context, 70, true);
  await verifyCombinedEntry(context);
  await verifyPreviousReport(context);
  console.log("PASS: monochrome End of Day A4 PDF is one page, no unintended reprint on reopen, manual reprint available");
} finally {
  if (browser) await browser.close();
  server.kill("SIGTERM");
}
