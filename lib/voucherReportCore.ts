export const VOUCHER_ID_BATCH = 100;
export const VOUCHER_PAGE = 1000;
const MAX_ROWS = 150000;

// Every ID batch has its own pagination, so neither the URL nor the response
// exceeds the gateway limits. Callers must specify a stable, unique ordering.
export async function voucherRowsForIds<T>(
  ids: string[],
  loader: (ids: string[], from: number, to: number) => PromiseLike<{ data: unknown; error: any }>
): Promise<T[]> {
  const uniqueIds = Array.from(new Set(ids));
  const rows: T[] = [];
  for (let index = 0; index < uniqueIds.length; index += VOUCHER_ID_BATCH) {
    const batch = uniqueIds.slice(index, index + VOUCHER_ID_BATCH);
    for (let from = 0; ; from += VOUCHER_PAGE) {
      const result = await loader(batch, from, from + VOUCHER_PAGE - 1);
      if (result.error) throw result.error;
      const page = (result.data || []) as T[];
      rows.push(...page);
      if (rows.length > MAX_ROWS) throw new Error("Voucher report is too large. Choose a shorter date range.");
      if (page.length < VOUCHER_PAGE) break;
    }
  }
  return rows;
}

type CurrentMembership = {
  status: string | null;
  start_date: string;
  expiry_date: string;
  cancellation_effective_date: string | null;
};

type CurrentMember = {
  status: string | null;
  membership_expiry: string | null;
  cancellation_effective_date: string | null;
  archived_at: string | null;
};

export function isCurrentVoucherMembership(row: CurrentMembership, today: string) {
  return row.status === "active" && row.start_date <= today && row.expiry_date >= today &&
    (!row.cancellation_effective_date || row.cancellation_effective_date > today);
}

export function isCurrentVoucherMember(row: CurrentMember, today: string) {
  return row.status === "active" && Boolean(row.membership_expiry && row.membership_expiry >= today) &&
    !row.archived_at && (!row.cancellation_effective_date || row.cancellation_effective_date > today);
}

export const LEGACY_ATTENDANCE_COVERAGE_START = "2026-11-23";

export function legacyVoucherEligibility(enrollmentDate: string | null, expiry: string, from: string, to: string) {
  // An imported member may not have a known start date. Never assume that they
  // missed visits before reliable group-wide live check-in coverage.
  const startDate = [enrollmentDate || LEGACY_ATTENDANCE_COVERAGE_START, LEGACY_ATTENDANCE_COVERAGE_START, from].sort().at(-1)!;
  const endDate = expiry < to ? expiry : to;
  return startDate <= endDate ? { startDate, endDate } : null;
}

export function cancellationInPeriod(date: string | null, from: string, to: string, today: string) {
  return Boolean(date && date >= from && date <= to && date <= today);
}
