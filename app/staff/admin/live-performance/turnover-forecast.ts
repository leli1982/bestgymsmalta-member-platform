// Forecast only completed Malta calendar days, using the existing group totals.
export const FIRST_FORECAST_DATE = "2027-01-01";

type TurnoverForecast = {
  visible: boolean;
  completedDays: number;
  averageMonthlyCents: number | null;
  expectedAnnualCents: number | null;
};

const DAY_MS = 86_400_000;

export function getTurnoverForecast(
  businessDate: string | undefined,
  yearCents: number | null,
  todayCents: number | null,
): TurnoverForecast {
  const hidden = { visible: false, completedDays: 0, averageMonthlyCents: null, expectedAnnualCents: null };
  if (!businessDate || !/^\d{4}-\d{2}-\d{2}$/.test(businessDate)) return hidden;
  // The snapshot date is already Malta-local. UTC here is only for calendar
  // arithmetic, so 23/25-hour DST days count as one day each.
  const day = Date.parse(businessDate + "T00:00:00Z");
  if (!Number.isFinite(day) || new Date(day).toISOString().slice(0, 10) !== businessDate) return hidden;
  // Never project from 2026 pilot/partial data.
  if (businessDate < FIRST_FORECAST_DATE) return { ...hidden, visible: true };

  const year = Number(businessDate.slice(0, 4));
  const yearStart = Date.UTC(year, 0, 1);
  const completedDays = (day - yearStart) / DAY_MS;
  const daysInYear = (Date.UTC(year + 1, 0, 1) - yearStart) / DAY_MS;
  const unavailable = { visible: true, completedDays, averageMonthlyCents: null, expectedAnnualCents: null };
  if (completedDays === 0 || yearCents === null || todayCents === null ||
      !Number.isSafeInteger(yearCents) || !Number.isSafeInteger(todayCents)) return unavailable;

  // Today's turnover is already included in YTD on the same gross basis.
  const completedCents = yearCents - todayCents;
  if (!Number.isSafeInteger(completedCents)) return unavailable;
  const expectedAnnualCents = completedCents * daysInYear / completedDays;
  if (Math.abs(expectedAnnualCents) > Number.MAX_SAFE_INTEGER) return unavailable;
  const averageMonthlyCents = expectedAnnualCents / 12;
  return { visible: true, completedDays, averageMonthlyCents, expectedAnnualCents };
}
