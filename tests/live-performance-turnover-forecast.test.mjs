import test from "node:test";
import assert from "node:assert/strict";
import { getTurnoverForecast } from "../app/staff/admin/live-performance/turnover-forecast.ts";

const M = 100_000 * 100;
test("shows both fields without forecasting from 2026 launch-year sales", () => {
  for (const date of ["2026-11-24", "2026-12-24", "2026-12-31"]) {
    assert.deepEqual(getTurnoverForecast(date, 3*M, M), {
      visible: true, completedDays: 0, averageMonthlyCents: null, expectedAnnualCents: null,
    });
  }
});
test("no forecast on 1 January even when today's sales have arrived", () => {
  for (const today of [0, M]) assert.deepEqual(getTurnoverForecast("2027-01-01", today, today), {
    visible: true, completedDays: 0, averageMonthlyCents: null, expectedAnnualCents: null,
  });
});
test("2 January annualises the first completed day, excluding today's sales", () => {
  const f = getTurnoverForecast("2027-01-02", 1_500_000, 500_000);
  assert.equal(f.completedDays, 1);
  assert.equal(f.expectedAnnualCents, 365_000_000);
  assert.equal(f.averageMonthlyCents, 365_000_000/12);
});
test("rolling update from 5 to 6 January; all elapsed calendar days count", () => {
  const a = getTurnoverForecast("2027-01-05", 2_500_000, 500_000);
  const b = getTurnoverForecast("2027-01-06", 3_900_000, 900_000);
  assert.equal(a.completedDays, 4);
  assert.equal(a.expectedAnnualCents, 182_500_000);
  assert.equal(b.completedDays, 5);
  assert.equal(b.expectedAnnualCents, 219_000_000);
});
test("current-day turnover cannot move the projection during the day", () => {
  assert.deepEqual(getTurnoverForecast("2027-03-15", 3*M, 0),
    getTurnoverForecast("2027-03-15", 4*M, M));
});
test("month boundary uses actual elapsed days, not number of months", () => {
  const f = getTurnoverForecast("2027-02-01", 2*M, 0);
  assert.equal(f.completedDays, 31);
  assert.equal(f.expectedAnnualCents, 2*M*365/31);
  assert.equal(f.averageMonthlyCents, f.expectedAnnualCents/12);
});
test("date arithmetic handles Maltese DST transitions as calendar days", () => {
  for (const [date, days] of [["2027-03-28", 86], ["2027-03-29", 87], ["2027-10-31", 303], ["2027-11-01", 304]]) {
    assert.equal(getTurnoverForecast(date, M, 0).completedDays, days);
  }
});
test("December 31 excludes today's turnover; 1 January resets", () => {
  const f = getTurnoverForecast("2027-12-31", 365_000_000, 1_000_000);
  assert.equal(f.completedDays, 364);
  assert.equal(f.expectedAnnualCents, 365_000_000);
  assert.equal(getTurnoverForecast("2028-01-01", 50_000, 50_000).expectedAnnualCents, null);
});
test("leap year uses 366 days including February 29", () => {
  assert.equal(getTurnoverForecast("2028-02-29", 59_000_000, 0).expectedAnnualCents, 366_000_000);
  const f = getTurnoverForecast("2028-03-01", 60_000_000, 0);
  assert.equal(f.completedDays, 60);
  assert.equal(f.expectedAnnualCents, 366_000_000);
});
test("legitimate zero-turnover days count", () => {
  const f = getTurnoverForecast("2027-01-03", M, M);
  assert.equal(f.completedDays, 2);
  assert.equal(f.averageMonthlyCents, 0);
  assert.equal(f.expectedAnnualCents, 0);
});
test("missing, non-finite, or unsafe finance data produces no misleading forecast", () => {
  for (const [year, today] of [[null, 0], [M, null], [NaN, 0], [Infinity, 0], [M, 1.5], [Number.MAX_SAFE_INTEGER+1, 0], [Number.MAX_SAFE_INTEGER, -1], [Number.MAX_SAFE_INTEGER, 0]]) {
    assert.equal(getTurnoverForecast("2027-01-02", year, today).expectedAnnualCents, null);
  }
});
test("does not round any intermediate figure before annualising", () => {
  const f = getTurnoverForecast("2027-01-04", 100, 0);
  assert.equal(f.expectedAnnualCents, 100*365/3);
  assert.equal(f.averageMonthlyCents, f.expectedAnnualCents/12);
});
test("invalid or absent dates remain hidden", () => {
  for (const d of [undefined, "2027-13-01", "2027-00-01", "2027-01-00", "2027-02-29", "2027-04-31", "bad"]) {
    assert.equal(getTurnoverForecast(d, M, 0).visible, false);
  }
});
