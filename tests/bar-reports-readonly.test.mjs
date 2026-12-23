import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { isOpenBarSheet, recentBarReports, barClosingAmount } from "../lib/barReportsCore.ts";

const sheet = { locked_at: null, updated_at: "2026-12-23T09:00:00Z", status: "submitted" };
test("persistent sheet belongs to the current unclosed shift, not its original business date", () => {
  assert.equal(isOpenBarSheet(sheet, "2026-12-22T19:00:00Z"), true);
  assert.equal(isOpenBarSheet(sheet, null), true);
  assert.equal(isOpenBarSheet(sheet, "2026-12-23T09:01:00Z"), false);
  assert.equal(isOpenBarSheet({ ...sheet, locked_at: "2026-12-23T09:01:00Z" }, null), false);
  assert.equal(isOpenBarSheet({ ...sheet, status: "cancelled" }, null), false);
  assert.equal(isOpenBarSheet({ ...sheet, updated_at: "invalid" }, null), false);
});
test("closed shift and current sheet are ordered consistently, with accurate cap disclosure", () => {
  const historical = { id: "closed", submitted_at: "2026-12-22T19:00:00Z" };
  const open = { id: "open", submitted_at: "2026-12-23T09:00:00Z" };
  assert.deepEqual(recentBarReports([historical, open], 2), { orders: [open, historical], truncated: false });
  assert.deepEqual(recentBarReports([historical, open], 1), { orders: [open], truncated: true });
  assert.equal(recentBarReports([open], 2, true).truncated, true);
});
test("closed shift reconciliation uses cash plus card, never cash alone; open remains neutral", () => {
  assert.equal(barClosingAmount({ source: "closed_shift", cash_found_cents: null, bar_cash_cents: -100, bar_card_cents: 500 }), 400);
  assert.equal(barClosingAmount({ source: "closed_shift", cash_found_cents: null, bar_cash_cents: 100, bar_card_cents: null }), null);
  assert.equal(barClosingAmount({ source: "open_shift", cash_found_cents: 900 }), null);
  assert.equal(barClosingAmount({ source: "legacy", cash_found_cents: 900 }), 900);
});
test("both admin views use a dedicated read-only Super Admin Bar report endpoint", () => {
  const route=readFileSync(new URL("../app/api/system/bar/reports/route.ts",import.meta.url),"utf8");
  assert.match(route,/requireSuperAdmin\(request\)/);
  assert.match(route,/bgm_end_of_day_reports/);
  assert.match(route,/bgm_end_of_day_bar_items/);
  assert.match(route,/\.eq\("is_daily_sheet", true\)/);
  assert.match(route,/\.eq\("is_daily_sheet", false\)/);
  assert.match(route,/isOpenBarSheet\(row, latest\.data\?\.shift_ended_at/);
  assert.doesNotMatch(route,/export async function (POST|PATCH|PUT|DELETE)|\.(insert|update|delete|upsert|rpc)\(/);
  for (const component of ["BarReportsAdmin","OperationsDashboardAdmin"]) {
    assert.match(readFileSync(new URL("../components/staff/"+component+".tsx",import.meta.url),"utf8"),/\/api\/system\/bar\/reports\?/);
  }
  assert.match(readFileSync(new URL("../components/staff/OperationsDashboardAdmin.tsx",import.meta.url),"utf8"),/\/api\/system\/orders\?/);
});