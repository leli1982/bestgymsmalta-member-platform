export type BarReportSource = "legacy" | "closed_shift" | "open_shift";

export type BarReportLine = {
  id: string;
  item_name: string;
  quantity: number;
  unit: string | null;
  notes: string | null;
  unit_price_cents: number | null;
  line_total_cents: number | null;
  sort_order: number;
};

export type BarReportEntry = {
  id: string;
  order_type: "bar";
  gym_id: string;
  gym_name: string;
  staff_name: string;
  status: string;
  business_date: string | null;
  submitted_at: string;
  total_cents: number | null;
  cash_found_cents: number | null;
  bar_cash_cents: number | null;
  bar_card_cents: number | null;
  notes: string | null;
  email_notification_status: string;
  push_notification_status: string;
  source: BarReportSource;
  shift_sequence: number | null;
  items: BarReportLine[];
};

export function isOpenBarSheet(
  sheet: { locked_at: string | null; updated_at: string; status: string },
  latestShiftEnd: string | null,
) {
  const updated = Date.parse(sheet.updated_at);
  return sheet.status !== "cancelled" && !sheet.locked_at &&
    Number.isFinite(updated) &&
    (!latestShiftEnd || updated >= Date.parse(latestShiftEnd));
}

export function recentBarReports<T extends { id: string; submitted_at: string }>(
  rows: T[],
  limit = 200,
  sourceTruncated = false,
) {
  const ordered = [...rows].sort((a, b) =>
    Date.parse(b.submitted_at) - Date.parse(a.submitted_at) || a.id.localeCompare(b.id)
  );
  return { orders: ordered.slice(0, limit), truncated: sourceTruncated || ordered.length > limit };
}

export function barClosingAmount(row: {
  source?: BarReportSource;
  cash_found_cents: number | null;
  bar_cash_cents?: number | null;
  bar_card_cents?: number | null;
}) {
  if (row.source === "open_shift") return null;
  if (row.source === "closed_shift") {
    return row.bar_cash_cents == null || row.bar_card_cents == null
      ? null : row.bar_cash_cents + row.bar_card_cents;
  }
  return row.cash_found_cents;
}
