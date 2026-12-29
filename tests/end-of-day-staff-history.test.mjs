import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { stripTypeScriptTypes } from "node:module";

// Execute the actual GET route with isolated authentication and query fixtures.
// No network or database credentials are required.
const source = readFileSync("app/api/system/end-of-day/route.ts", "utf8")
  .replace(/^import .*$/gm, "").replace(/^export /gm, "");
const compiled = stripTypeScriptTypes(source);
const own = "11111111-2222-4333-8444-555555555555";
const other = "22222222-3333-4444-8555-666666666666";
const earlier = "33333333-4444-4555-8666-777777777777";
const records = [
  { id: own, gym_id: "gym-a", business_date: "2026-12-29", shift_sequence: 2, daily_total_cents: 12345, staff_name: "Example Staff" },
  { id: other, gym_id: "gym-b", business_date: "2026-12-29", shift_sequence: 2, daily_total_cents: 99999, staff_name: "Other gym" },
  { id: earlier, gym_id: "gym-a", business_date: "2026-12-28", shift_sequence: 1, daily_total_cents: 5678, staff_name: "Earlier Staff" },
];

function harness({ context = { gymId: "gym-a", isSuperAdmin: false }, denied = false } = {}) {
  const calls = [];
  const tables = {
    bgm_end_of_day_reports: records,
    bgm_gyms: [{ id: "gym-a", name: "Gym A" }],
    bgm_end_of_day_expenses: [{ id: "expense", report_id: own, description: "Saved expense", amount_cents: 100 }],
    bgm_end_of_day_bar_items: [{ id: "bar", report_id: own, item_name: "Saved Bar item", quantity: 2, unit_price_cents: 100, line_total_cents: 200 }],
    bgm_end_of_day_vouchers: [{ id: "voucher", report_id: own, voucher_code: "SAVED", quantity: 1, reimbursement_total_cents: 300 }],
  };
  const db = { from(table) {
    const call = { table, filters: [] };
    calls.push(call);
    let rows = [...(tables[table] || [])];
    let limit = Infinity;
    const q = {
      select() { return q; },
      eq(key, value) { call.filters.push([key, value]); rows = rows.filter(row => row[key] === value); return q; },
      order() { return q; },
      limit(count) { limit = count; return q; },
      maybeSingle() { return Promise.resolve({ data: rows[0] || null, error: null }); },
      then(resolve, reject) { return Promise.resolve({ data: rows.slice(0, limit), error: null }).then(resolve, reject); },
    };
    return q;
  }};
  const json = (body, options = {}) => ({ body, status: options.status || 200, headers: options.headers || {} });
  const get = new Function("NextResponse", "requireSystemPermission", "requireSuperAdmin", "getSupabaseAdmin", "isValidCalendarDate",
    compiled + "\nreturn GET;")(
    { json },
    async (_request, permission) => {
      assert.equal(permission, "end_of_day.submit");
      return denied ? { error: json({ error: "Not authorized" }, { status: 401 }) } : { context };
    },
    async () => ({ error: json({ error: "Super Admin only" }, { status: 403 }) }),
    () => db,
    date => /^\d{4}-\d{2}-\d{2}$/.test(date),
  );
  return { calls, request: query => get({ nextUrl: new URL("https://example.test/api/system/end-of-day?" + query) }) };
}

test("staff list and date filter are scoped to signed-in gym, not caller gymId", async () => {
  const h = harness();
  const result = await h.request("staffHistory=1&gymId=gym-b");
  assert.equal(result.status, 200);
  assert.deepEqual(result.body.reports.map(row => row.id), [own, earlier]);
  assert.equal(result.body.reports[0].dailyTotalCents, 12345);
  assert.equal(result.headers["Cache-Control"], "private, no-store");
  const filtered = await h.request("staffHistory=1&businessDate=2026-12-28");
  assert.deepEqual(filtered.body.reports.map(row => row.id), [earlier]);
  for (const call of h.calls) assert.deepEqual(call.filters[0], ["gym_id", "gym-a"]);
});

test("saved details reuse report snapshot; cross-gym and nonexistent IDs return 404 before child queries", async () => {
  const h = harness();
  const result = await h.request("staffHistory=1&reportId=" + own);
  assert.equal(result.status, 200);
  assert.equal(result.body.report.dailyTotalCents, 12345);
  assert.equal(result.body.report.barItems[0].itemName, "Saved Bar item");
  assert.equal(result.body.report.expenses[0].description, "Saved expense");
  assert.equal(result.body.report.vouchers[0].voucherCode, "SAVED");
  assert.equal(result.headers["Cache-Control"], "private, no-store");
  assert.deepEqual(h.calls[0].filters, [["id", own], ["gym_id", "gym-a"]]);
  h.calls.length = 0;
  const rejected = await h.request("staffHistory=1&reportId=" + other + "&gymId=gym-b");
  assert.equal(rejected.status, 404);
  assert.deepEqual(h.calls.map(call => call.table), ["bgm_end_of_day_reports"]);
  assert.deepEqual(h.calls[0].filters, [["id", other], ["gym_id", "gym-a"]]);
  assert.equal((await h.request("staffHistory=1&reportId=bogus")).status, 400);
});

test("unauthenticated, unassigned and Super Admin sessions cannot use staff history", async () => {
  for (const config of [{ denied: true }, { context: { gymId: null } }, { context: { gymId: "gym-a", isSuperAdmin: true } }]) {
    const h = harness(config);
    assert.ok([401, 403].includes((await h.request("staffHistory=1")).status));
    assert.equal(h.calls.length, 0);
  }
  const h = harness();
  assert.equal((await h.request("reportId=" + own)).status, 403, "existing admin route stays restricted");
  assert.equal((await h.request("admin=1")).status, 403);
});

test("history is linked separately and uses the existing printable report; no submit handler", () => {
  const flow = readFileSync("components/staff/EndOfDayPage.tsx", "utf8");
  const history = readFileSync("components/staff/EndOfDayHistory.tsx", "utf8");
  const page = readFileSync("app/staff/end-of-day/history/page.tsx", "utf8");
  assert.match(flow, /href="\/staff\/end-of-day\/history" target="_blank"/);
  assert.match(history, /<SubmittedReport report=\{report\}/);
  assert.match(page, /<EndOfDayPrintBridge/);
  assert.doesNotMatch(history, /method:\s*"POST"|dispatchEvent|window\.print\(/);
});
