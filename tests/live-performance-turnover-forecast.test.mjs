import test from "node:test";
import assert from "node:assert/strict";
import { getTurnoverForecast } from "../app/staff/admin/live-performance/turnover-forecast.ts";

const M = 100_000 * 100;
test("shows both fields without forecasting from 2026 launch-year sales", () => {
  for (const date of ["2026-11-24", "2026-12-24", "2026-12-31"]) {
    assert.deepEqual(getTurnoverForecast(date, 3*M, M), {
      visible: true, completedMonths: 0, averageMonthlyCents: null, expectedAnnualCents: null,
    });
  }
});
test("January 2027 shows no forecast until a month is completed", () => {
  assert.deepEqual(getTurnoverForecast("2027-01-01", 0, 0), {
    visible: true, completedMonths: 0, averageMonthlyCents: null, expectedAnnualCents: null,
  });
  assert.equal(getTurnoverForecast("2027-01-31", 2*M, 2*M).expectedAnnualCents, null);
});
test("1 February forecasts from January only", () => {
  const f = getTurnoverForecast("2027-02-01", 2*M, 0);
  assert.equal(f.averageMonthlyCents, 2*M);
  assert.equal(f.expectedAnnualCents, 24*M);
});
test("client example: Jan €200k, Feb €100k, March open €40k", () => {
  const f = getTurnoverForecast("2027-03-15", 3*M + 40_000*100, 40_000*100);
  assert.equal(f.completedMonths, 2);
  assert.equal(f.averageMonthlyCents, 150_000*100);
  assert.equal(f.expectedAnnualCents, 1_800_000*100);
});
test("the open month never affects the completed-month projection", () => {
  assert.deepEqual(getTurnoverForecast("2027-03-01", 3*M, 0),
    getTurnoverForecast("2027-03-31", 4*M, M));
});
test("December excludes December and uses the 11 prior months", () => {
  const f = getTurnoverForecast("2027-12-31", 12*M, M);
  assert.equal(f.completedMonths, 11);
  assert.equal(f.averageMonthlyCents, M);
  assert.equal(f.expectedAnnualCents, 12*M);
});
test("resets automatically each January, with no carry-over", () => {
  assert.equal(getTurnoverForecast("2028-01-01", 50_000, 50_000).expectedAnnualCents, null);
});
test("legitimate zero-turnover months count as completed calendar months", () => {
  const f = getTurnoverForecast("2027-03-05", M, M);
  assert.equal(f.averageMonthlyCents, 0);
  assert.equal(f.expectedAnnualCents, 0);
});
test("missing, non-finite, or unsafe finance data produces no misleading forecast", () => {
  for (const [year, month] of [[null, 0], [M, null], [NaN, 0], [Infinity, 0], [Number.MAX_SAFE_INTEGER+1, 0]]) {
    assert.equal(getTurnoverForecast("2027-03-05", year, month).expectedAnnualCents, null);
  }
});
test("does not round monthly averages before annualising", () => {
  const f = getTurnoverForecast("2027-04-01", 100, 0);
  assert.equal(f.expectedAnnualCents, 400);
});
test("invalid or absent month data remains hidden", () => {
  for (const d of [undefined, "2027-13-01", "2027-00-01", "bad"]) {
    assert.equal(getTurnoverForecast(d, M, 0).visible, false);
  }
});
