import { NextRequest, NextResponse } from "next/server";
import { authenticateHu20Terminal, isHu20TestRequestEnabled } from "@/lib/hu20TerminalServer";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { validHu20TerminalId } from "@/lib/hu20TerminalSecurity";
import { openHu20Template } from "@/lib/hu20BiometricVault";
import { hu20RealStaffPilotEnabled } from "@/lib/hu20RealStaffPilot";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
const headers = { "Cache-Control": "no-store, private, max-age=0", "Pragma": "no-cache" };
function fail(error: string, status: number) {
  return NextResponse.json({ ok: false, error }, { status, headers });
}
function enabled() {
  return isHu20TestRequestEnabled() && process.env.BGM_HU20_RECOGNITION_TEST_ENABLED === "true";
}

/**
 * One-shot TEST roster access. Terminal authentication plus an independently
 * approved, five-minute Super Admin session are BOTH required.
 * Only fictional HU20-TEST employee credentials may be distributed.
 * Templates are decrypted solely into transient server and Windows RAM.
 */
export async function POST(request: NextRequest) {
  if (!enabled()) return fail("Unavailable.", 404);
  try {
    const continuousMode = request.headers.get("x-bgm-hu20-continuous-test") === "1";
    if (continuousMode && (process.env.BGM_HU20_CONTINUOUS_TEST_ENABLED !== "true" ||
        process.env.BGM_HU20_KIOSK_TEST_ENABLED !== "true" ||
        process.env.BGM_HU20_ATTENDANCE_TEST_ENABLED !== "true")) {
      return fail("Continuous fictional TEST kiosk unavailable.", 404);
    }
    const terminal = await authenticateHu20Terminal(request);
    if (!terminal) return fail("Unauthorised terminal.", 401);
    const db = getSupabaseAdmin();
    // This is an authenticated TEST request, not proof of an always-online PC.
    // Update the fleet's last contact *before* granting any roster access.
    // The active guard prevents an already-revoked terminal from reporting healthy.
    const contact = await db.from("bgm_staff_terminals")
      .update({ last_seen_at: new Date().toISOString() })
      .eq("id", terminal.id).eq("active", true)
      .select("id").maybeSingle();
    if (contact.error) throw contact.error;
    if (!contact.data) return fail("TEST terminal deactivated.", 401);
    const kioskMode = continuousMode || request.headers.get("x-bgm-hu20-kiosk-test") === "1";
    const authorizationId = (request.headers.get("x-bgm-hu20-continuous-authorization-id") || "").trim();
    if (continuousMode && !validHu20TerminalId(authorizationId)) return fail("Continuous TEST authorization required.", 400);
    if (kioskMode) {
      const gym = await db.from("bgm_gyms")
        .select("status,hu20_punch_clock_enabled").eq("id", terminal.gymId).maybeSingle();
      if (gym.error) throw gym.error;
      if (gym.data?.status !== "active" || gym.data?.hu20_punch_clock_enabled !== true) {
        return fail("Punch Clock is disabled for this TEST gym.", 409);
      }
    }
    const pilotRoster = !continuousMode && kioskMode && hu20RealStaffPilotEnabled();
    const employees = await db.from("bgm_staff_employees")
      .select("id,first_name,surname,id_number").eq("active",true)
      .like("id_number","HU20-TEST-%").limit(9);
    if (employees.error) throw employees.error;
    let allowedPilot: typeof employees.data = [];
    if (pilotRoster) {
      const permissions = await db.from("bgm_hu20_real_staff_pilot")
        .select("employee_id").eq("enabled",true).limit(9);
      if (permissions.error) throw permissions.error;
      const ids = (permissions.data || []).map((item) => item.employee_id);
      if (ids.length > 0) {
        const real = await db.from("bgm_staff_employees")
          .select("id,first_name,surname,id_number").in("id",ids).eq("active",true);
        if (real.error) throw real.error;
        allowedPilot = (real.data || []).filter((person) =>
          !person.id_number.startsWith("HU20-TEST-"));
      }
    }
    const rosterEmployees = [...(employees.data || []), ...(allowedPilot || [])];
    if (rosterEmployees.length > 8) return fail("TEST pilot roster too large (maximum 8).", 409);
    const people = new Map(rosterEmployees.map(employee =>
      [employee.id, [employee.first_name,employee.surname].join(" ")]));
    const employeeIds = Array.from(people.keys());
    const records = employeeIds.length === 0
      ? { data: [], error: null }
      : await db.from("bgm_staff_biometrics")
        .select("id,employee_id,encrypted_template,template_version")
        .in("employee_id",employeeIds)
        .eq("adapter_key","secugen-hu20-ansi378-v1")
        .eq("active",true).eq("status","enrolled")
        .order("enrolled_at",{ascending:true}).limit(9);
    if (records.error) throw records.error;
    if ((records.data || []).length > 8) return fail("TEST roster too large.", 409);
    if ((records.data || []).some(rec =>
      !rec.encrypted_template || rec.template_version !== "ANSI378" ||
      !people.has(rec.employee_id))) return fail("Invalid TEST template reference.", 409);

    // Atomic single-use claim protects against concurrent/duplicate roster fetches.
    if (kioskMode && (process.env.BGM_HU20_KIOSK_TEST_ENABLED !== "true" ||
        process.env.BGM_HU20_ATTENDANCE_TEST_ENABLED !== "true")) {
      return fail("HU20 unattended TEST kiosk unavailable.", 404);
    }
    const claimed = continuousMode
      ? await db.rpc("bgm_hu20_test_claim_continuous_recognition", { p_terminal_id: terminal.id, p_authorization_id: authorizationId })
      : await db.rpc(kioskMode ? "bgm_hu20_test_claim_kiosk_recognition" : "bgm_hu20_test_claim_recognition",
          { p_terminal_id: terminal.id });
    if (claimed.error?.code === "P0002" && kioskMode) return fail("TEST kiosk cooldown. Retry later.", 429);
    if (claimed.error?.code === "P0001") return fail(
      continuousMode ? "Continuous TEST authorization unavailable." : kioskMode ? "No active fictional TEST kiosk window." : "No active Super Admin recognition authorisation.", 409);
    if (claimed.error) throw claimed.error;
    const session = Array.isArray(claimed.data) ? claimed.data[0] : claimed.data;
    if (!session?.test_id || !session?.valid_until) {
      throw new Error("Recognition claim did not return a valid session.");
    }

    const roster = [];
    for (const record of records.data || []) {
      let template: Buffer | null = null;
      try {
        template = openHu20Template(record.encrypted_template, {
          employeeId: record.employee_id,
          credentialId: record.id,
          templateFormat: "ANSI378",
        }, process.env);
        roster.push({
          credentialId: record.id,
          employeeName: people.get(record.employee_id),
          templateFormat: "ANSI378",
          templateBase64: template.toString("base64"),
        });
      } finally {
        if (template) template.fill(0);
      }
    }
    // Each credential in the continuous TEST response receives a fresh UUID
    // scoped to this recognition. The terminal still uses its existing field.
    if (continuousMode) {
      const bound = await db.rpc("bgm_hu20_test_bind_continuous_roster", {
        p_terminal_id: terminal.id,
        p_test_id: session.test_id,
        p_credential_ids: roster.map(entry => entry.credentialId),
      });
      if (bound.error) throw bound.error;
      if (!bound.data || typeof bound.data !== "object" || Array.isArray(bound.data)) {
        throw new Error("TEST roster binding not confirmed.");
      }
      const aliases = new Map<string,string>();
      for (const [alias, credential] of Object.entries(bound.data)) {
        if (!validHu20TerminalId(alias) || typeof credential !== "string" ||
            !validHu20TerminalId(credential) || aliases.has(credential)) {
          throw new Error("Invalid TEST roster binding.");
        }
        aliases.set(credential, alias);
      }
      if (aliases.size !== roster.length) throw new Error("Incomplete TEST roster binding.");
      for (const entry of roster) {
        const alias = aliases.get(entry.credentialId);
        if (!alias) throw new Error("Unbound TEST roster entry.");
        entry.credentialId = alias;
      }
    }
    return NextResponse.json({
      ok: true,
      testId: session.test_id,
      expiresAt: session.valid_until,
      roster,
      fingerprintMatchingOnTerminal: true,
      attendanceEnabled: false,
      vendorSecurityLevel: continuousMode ? "HIGH_TEST_ONLY" : "NORMAL_TEST_ONLY",
      kioskTestOnly: kioskMode,
      continuousTestOnly: continuousMode,
      realStaffPilot: pilotRoster,
    }, { headers });
  } catch (error) {
    console.error("HU20 recognition TEST roster failed", error instanceof Error ? error.name : "unknown");
    return fail("Unable to start TEST recognition.", 500);
  }
}
