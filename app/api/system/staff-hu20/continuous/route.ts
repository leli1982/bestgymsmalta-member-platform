import { NextRequest, NextResponse } from "next/server";
import { isHu20TestRequestEnabled } from "@/lib/hu20TerminalServer";
import { validHu20TerminalId } from "@/lib/hu20TerminalSecurity";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { requireSuperAdmin } from "@/lib/systemAuth";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
const headers = { "Cache-Control": "private, no-store, max-age=0" };
function fail(error: string, status: number) {
  return NextResponse.json({ ok: false, error }, { status, headers });
}
function canStart() {
  return process.env.BGM_HU20_CONTINUOUS_TEST_ENABLED === "true" &&
    process.env.BGM_HU20_RECOGNITION_TEST_ENABLED === "true" &&
    process.env.BGM_HU20_ATTENDANCE_TEST_ENABLED === "true" &&
    process.env.BGM_HU20_KIOSK_TEST_ENABLED === "true";
}
// STOP remains available if a continuous-mode feature flag is switched off.
export async function GET(request: NextRequest) {
  if (!isHu20TestRequestEnabled()) return fail("Unavailable outside isolated TEST.", 404);
  const auth = await requireSuperAdmin(request);
  if (auth.error || !auth.context) return auth.error;
  try {
    const result = await getSupabaseAdmin().from("bgm_hu20_test_continuous_authorizations")
      .select("id,terminal_id,enabled_at,last_claim_at").is("revoked_at", null);
    if (result.error) throw result.error;
    return NextResponse.json({ ok: true, fictionalTestOnly: true, startAvailable: canStart(),
      authorizations: result.data || [] }, { headers });
  } catch {
    return fail("Cannot load continuous TEST authorizations.", 500);
  }
}
export async function POST(request: NextRequest) {
  if (!isHu20TestRequestEnabled()) return fail("Unavailable outside isolated TEST.", 404);
  const auth = await requireSuperAdmin(request);
  if (auth.error || !auth.context) return auth.error;
  if (request.headers.get("origin") !== new URL(request.url).origin) return fail("Invalid origin.", 403);
  if (!(request.headers.get("content-type") || "").startsWith("application/json")) return fail("JSON required.", 415);
  const raw = await request.text();
  if (raw.length > 256) return fail("Request too large.", 413);
  let body: unknown;
  try { body = JSON.parse(raw); } catch { return fail("Invalid JSON.", 400); }
  if (!body || typeof body !== "object" || Array.isArray(body) || Object.keys(body).length !== 2 ||
      !("terminalId" in body) || typeof body.terminalId !== "string" || !validHu20TerminalId(body.terminalId) ||
      !("action" in body) || (body.action !== "start" && body.action !== "stop")) return fail("Invalid TEST action.", 400);
  const start = body.action === "start";
  if (start && !canStart()) return fail("Continuous TEST start is disabled.", 409);
  try {
    const result = await getSupabaseAdmin().rpc("bgm_hu20_test_set_continuous_authorization", {
      p_terminal_id: body.terminalId, p_admin_id: auth.context.systemUserId, p_enabled: start,
    });
    if (result.error?.code === "42501") return fail("Active Super Admin required.", 403);
    if (result.error?.code === "P0001") return fail("Terminal unavailable or temporary approval still active. Refresh status.", 409);
    if (result.error) throw result.error;
    if (start && typeof result.data !== "string") throw new Error("Missing authorization");
    return NextResponse.json({ ok: true, fictionalTestOnly: true, enabled: start,
      authorizationId: result.data || null }, { headers });
  } catch {
    return fail("TEST authorization update could not be confirmed. Refresh before retrying.", 500);
  }
}
