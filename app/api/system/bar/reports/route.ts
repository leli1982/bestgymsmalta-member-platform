import { NextRequest, NextResponse } from "next/server";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { requireSuperAdmin } from "@/lib/systemAuth";
import { isValidCalendarDate, todayMaltaDate } from "@/lib/maltaDate";
import { isOpenBarSheet, recentBarReports, type BarReportEntry, type BarReportLine } from "@/lib/barReportsCore";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";

const LIMIT = 200;
const ORDER_FIELDS = "id,gym_id,staff_name,status,notes,submitted_at,business_date,total_cents,cash_found_cents,email_notification_status,push_notification_status,updated_at,locked_at,bgm_operational_order_items(id,item_name,quantity,unit,notes,unit_price_cents,line_total_cents,sort_order)";

function itemsOf(rows: Array<{
  id: string; item_name: string; quantity: number; unit?: string | null;
  notes?: string | null; unit_price_cents: number | null; line_total_cents: number | null; sort_order: number;
}> | null): BarReportLine[] {
  return (rows || []).map((item) => ({
    ...item, quantity: Number(item.quantity), unit: item.unit ?? null, notes: item.notes ?? null,
  })).sort((a, b) => a.sort_order - b.sort_order || a.id.localeCompare(b.id));
}

export async function GET(request: NextRequest) {
  try {
    const auth = await requireSuperAdmin(request);
    if (auth.error || !auth.context) return auth.error;

    const date = (request.nextUrl.searchParams.get("businessDate") || "").trim();
    const gymId = (request.nextUrl.searchParams.get("gymId") || "").trim();
    if (date && !isValidCalendarDate(date)) {
      return NextResponse.json({ error: "Invalid Malta business date." }, { status: 400 });
    }
    const today = todayMaltaDate();
    const db = getSupabaseAdmin();

    let gymsQuery = db.from("bgm_gyms").select("id,name,short_name");
    if (gymId) gymsQuery = gymsQuery.eq("id", gymId);
    const gymResult = await gymsQuery;
    if (gymResult.error) throw gymResult.error;
    const gyms = gymResult.data || [];
    if (gymId && !gyms.length) {
      return NextResponse.json({ error: "Gym not found." }, { status: 404 });
    }
    const gymName = (id: string) => {
      const gym = gyms.find((g) => g.id === id);
      return gym?.name || gym?.short_name || id;
    };

    // The persistent sheet's original business_date/submitted_at are not sales dates.
    // Read the latest sheet and its line items together before reading closed shifts.
    // A close recorded after the sheet snapshot excludes that now-stale open sheet.
    const liveSheets = (!date || date === today) ? await Promise.all(gyms.map(async (gym) => {
      const result = await db.from("bgm_operational_orders").select(ORDER_FIELDS)
        .eq("order_type", "bar").eq("is_daily_sheet", true).eq("gym_id", gym.id)
        .order("updated_at", { ascending: false }).order("id", { ascending: false })
        .limit(1).maybeSingle();
      if (result.error) throw result.error;
      return result.data;
    })) : [];

    let closedQuery = db.from("bgm_end_of_day_reports")
      .select("id,gym_id,business_date,staff_name,shift_sequence,shift_ended_at,submitted_at,bar_sales_cents,bar_cash_cents,bar_card_cents,bar_discrepancy_reason,bgm_end_of_day_bar_items(id,item_name,quantity,unit_price_cents,line_total_cents,sort_order)")
      .order("submitted_at", { ascending: false }).order("id", { ascending: false }).limit(LIMIT + 1);
    let legacyQuery = db.from("bgm_operational_orders").select(ORDER_FIELDS)
      .eq("order_type", "bar").eq("is_daily_sheet", false)
      .order("submitted_at", { ascending: false }).order("id", { ascending: false }).limit(LIMIT + 1);
    if (gymId) {
      closedQuery = closedQuery.eq("gym_id", gymId);
      legacyQuery = legacyQuery.eq("gym_id", gymId);
    }
    if (date) {
      closedQuery = closedQuery.eq("business_date", date);
      legacyQuery = legacyQuery.eq("business_date", date);
    }
    const [closedResult, legacyResult] = await Promise.all([closedQuery, legacyQuery]);
    if (closedResult.error) throw closedResult.error;
    if (legacyResult.error) throw legacyResult.error;

    const closed = closedResult.data || [];
    const legacy = legacyResult.data || [];
    const rows: BarReportEntry[] = closed.map((row) => ({
      id: row.id, order_type: "bar", gym_id: row.gym_id, gym_name: gymName(row.gym_id),
      staff_name: row.staff_name, status: "completed", business_date: row.business_date,
      submitted_at: row.submitted_at, total_cents: row.bar_sales_cents, cash_found_cents: null,
      bar_cash_cents: row.bar_cash_cents, bar_card_cents: row.bar_card_cents,
      notes: row.bar_discrepancy_reason, email_notification_status: "not_applicable",
      push_notification_status: "not_applicable", source: "closed_shift",
      shift_sequence: row.shift_sequence, items: itemsOf(row.bgm_end_of_day_bar_items),
    }));
    for (const row of legacy) {
      const { bgm_operational_order_items, ...values } = row;
      rows.push({
        ...values, order_type: "bar", gym_name: gymName(row.gym_id), source: "legacy",
        bar_cash_cents: null, bar_card_cents: null, shift_sequence: null,
        items: itemsOf(bgm_operational_order_items),
      });
    }

    // Use the same latest global shift cutoff as the staff EOD preview. An
    // unclosed shift can legitimately span midnight; include it only in today's
    // live view (or All dates), never invent a historical sales date.
    await Promise.all(liveSheets.map(async (row) => {
      if (!row) return;
      const items = itemsOf(row.bgm_operational_order_items);
      if (!items.length) return;
      const latest = await db.from("bgm_end_of_day_reports").select("shift_ended_at")
        .eq("gym_id", row.gym_id)
        .order("shift_ended_at", { ascending: false, nullsFirst: false }).limit(1).maybeSingle();
      if (latest.error) throw latest.error;
      if (!isOpenBarSheet(row, latest.data?.shift_ended_at ?? null)) return;
      rows.push({
        id: row.id, order_type: "bar", gym_id: row.gym_id, gym_name: gymName(row.gym_id),
        staff_name: row.staff_name, status: "submitted", business_date: today,
        submitted_at: row.updated_at, total_cents: items.reduce((sum, item) => sum + Number(item.line_total_cents ?? 0), 0),
        cash_found_cents: null, bar_cash_cents: null, bar_card_cents: null,
        notes: null, email_notification_status: "not_applicable", push_notification_status: "not_applicable",
        source: "open_shift", shift_sequence: null, items,
      });
    }));

    return NextResponse.json(recentBarReports(rows, LIMIT, closed.length > LIMIT || legacy.length > LIMIT),
      { headers: { "Cache-Control": "private, no-store" } });
  } catch (error) {
    console.error("Could not load Super Admin Bar reports:", error);
    return NextResponse.json({ error: "Could not load Bar reports." }, { status: 500 });
  }
}
