// Forecast only completed Malta calendar months, using the existing group totals.
export const FIRST_FORECAST_DATE = "2027-01-01";

type TurnoverForecast = {
  visible: boolean;
  completedMonths: number;
  averageMonthlyCents: number | null;
  expectedAnnualCents: number | null;
};

export function getTurnoverForecast(
  businessDate: string | undefined,
  yearCents: number | null,
  monthCents: number | null,
): TurnoverForecast {
  const hidden = { visible: false, completedMonths: 0, averageMonthlyCents: null, expectedAnnualCents: null };
  if (!businessDate || !/^\d{4}-\d{2}-\d{2}$/.test(businessDate)) return hidden;
  const month = Number(businessDate.slice(5, 7));
  if (month < 1 || month > 12) return hidden;
  // Show the fields before launch, but never forecast from 2026 pilot/partial data.
  if (businessDate < FIRST_FORECAST_DATE) return { ...hidden, visible: true };

  const completedMonths = month - 1;
  const unavailable = { visible: true, completedMonths, averageMonthlyCents: null, expectedAnnualCents: null };
  if (completedMonths === 0 || yearCents === null || monthCents === null ||
      !Number.isSafeInteger(yearCents) || !Number.isSafeInteger(monthCents)) return unavailable;

  // Current-month turnover is already included in YTD on the same gross basis.
  const completedCents = yearCents - monthCents;
  if (!Number.isSafeInteger(completedCents)) return unavailable;
  const averageMonthlyCents = completedCents / completedMonths;
  const expectedAnnualCents = averageMonthlyCents * 12;
  if (Math.abs(expectedAnnualCents) > Number.MAX_SAFE_INTEGER) return unavailable;
  return { visible: true, completedMonths, averageMonthlyCents, expectedAnnualCents };
}
