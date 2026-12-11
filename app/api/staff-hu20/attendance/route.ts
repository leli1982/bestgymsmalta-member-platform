import { NextRequest, NextResponse } from "next/server";
import { authenticateHu20Terminal, isHu20TestRequestEnabled } from "@/lib/hu20TerminalServer";
import { validHu20TerminalId } from "@/lib/hu20TerminalSecurity";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { hu20RealStaffPilotEnabled } from "@/lib/hu20RealStaffPilot";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
const headers = { "Cache-Control": "private, no-store, max-age=0" };
function fail(error: string, status: number) {
  return NextResponse.json({ ok: false, error }, { status, headers });
}

// Separately enabled, fictional-only attendance. The existing recognition
// endpoint remains diagnostic: it never punches.
function enabled() {
  return isHu20TestRequestEnabled() &&
    process.env.BGM_HU20_RECOGNITION_TEST_ENABLED === "true" &&
    process.env.BGM_HU20_ATTENDANCE_TEST_ENABLED === "true";
}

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
    if (!terminal) return fail("Unauthorised TEST terminal.", 401);
    if (!(request.headers.get("content-type") || "").startsWith("application/json")) {
      return fail("JSON required.", 415);
    }
    const raw = await request.text();
    if (raw.length > 512) return fail("Request too large.", 413);
    const body: unknown = JSON.parse(raw);
    if (!body || typeof body !== "object" || Array.isArray(body) ||
        Object.keys(body).length !== 1 ||
        !("testId" in body) || typeof body.testId !== "string" ||
        !validHu20TerminalId(body.testId.trim())) {
      return fail("Valid TEST recognition ID required.", 400);
    }
    const db = getSupabaseAdmin();
    const gym = await db.from("bgm_gyms")
      .select("status,hu20_punch_clock_enabled").eq("id", terminal.gymId).maybeSingle();
    if (gym.error) throw gym.error;
    if (gym.data?.status !== "active" || gym.data?.hu20_punch_clock_enabled !== true) {
      return fail("Punch Clock is disabled for this TEST gym.", 409);
    }
    // The DB RPC repeats this check and locks the gym row for atomic shutdown.
    const recorded = await db.rpc(continuousMode ? "bgm_hu20_test_continuous_record_attendance" : hu20RealStaffPilotEnabled() ? "bgm_hu20_pilot_record_attendance" : "bgm_hu20_test_record_attendance", {
      p_test_id: body.testId.trim(),
      p_terminal_id: terminal.id,
    });
    if (recorded.error?.code === "P0001") {
      return fail("TEST punch rejected: recognition missing, expired, revoked or already invalid.", 409);
    }
    if (recorded.error) throw recorded.error;
    const result = Array.isArray(recorded.data) ? recorded.data[0] : recorded.data;
    if (!result || !["clocked_in", "clocked_out", "duplicate_ignored"].includes(result.outcome)) {
      throw new Error("Invalid fictional TEST attendance outcome.");
    }
    // Read-only, best-effort display metadata AFTER the attendance RPC commits.
    // Never turn a successful punch into a failed response if a profile lookup fails.
    // Never expose ID card numbers, photo storage paths or personal contact details.
    let display: { name: string | null; gymName: string | null; recordedAt: string | null; staffNumber: string | null; photoBase64: string | null } = {
      name: null, gymName: null, recordedAt: null, staffNumber: null, photoBase64: null,
    };
    if (result.outcome === "clocked_in" || result.outcome === "clocked_out") {
      try {
        const [employee, gymName, event] = await Promise.all([
          db.from("bgm_staff_employees").select("first_name,surname,staff_number,photo_path,id_number").eq("id", result.result_employee_id).maybeSingle(),
          db.from("bgm_gyms").select("name").eq("id", result.result_gym_id).maybeSingle(),
          db.from("bgm_staff_punch_events")
            .select("source_timestamp,employee_id,gym_id,terminal_id")
            .eq("id", result.result_punch_event_id).maybeSingle(),
        ]);
        const matchingEvent = !event.error && event.data &&
          event.data.employee_id === result.result_employee_id &&
          event.data.gym_id === result.result_gym_id && event.data.terminal_id === terminal.id;
        if (matchingEvent && event.data) {
          const stamp = event.data.source_timestamp;
          const parsedStamp = typeof stamp === "string" ? Date.parse(stamp) : NaN;
          const first = employee.error ? "" : (employee.data?.first_name || "").trim();
          const last = employee.error ? "" : (employee.data?.surname || "").trim();
          display = {
            name: [first, last].filter(Boolean).join(" ").slice(0, 100) || null,
            gymName: gymName.error ? null : (gymName.data?.name || "").slice(0, 80) || null,
            recordedAt: Number.isFinite(parsedStamp) ? new Date(parsedStamp).toISOString() : null,
            staffNumber: !employee.error && employee.data && Number.isSafeInteger(employee.data.staff_number) && employee.data.staff_number > 0
              ? "STAFF" + String(employee.data.staff_number).padStart(4, "0") : null,
            photoBase64: null,
          };
          // Optional portrait of ONLY the employee whose verified punch just committed.
          // The private bucket stays private; no URL, storage path or credential is returned.
          const photoPath = employee.error ? null : employee.data?.photo_path;
          if (!employee.error && typeof employee.data?.id_number === "string" &&
              employee.data.id_number.startsWith("HU20-TEST-") && typeof photoPath === "string" &&
              photoPath.startsWith(`employees/${result.result_employee_id}/`) &&
              photoPath.endsWith(".webp")) {
            try {
              const downloaded = await db.storage.from("bgm-staff-photos").download(photoPath);
              if (!downloaded.error && downloaded.data &&
                  downloaded.data.size > 0 && downloaded.data.size <= 5 * 1024 * 1024) {
                const { default: sharp } = await import("sharp");
                const jpeg = await sharp(Buffer.from(await downloaded.data.arrayBuffer()), {
                  limitInputPixels: 4_000_000, failOn: "error",
                }).rotate().resize(360, 360, { fit: "cover", position: "centre" })
                  .flatten({ background: "#171717" }).jpeg({ quality: 82 }).toBuffer();
                if (jpeg.length <= 256 * 1024) {
                  display.photoBase64 = jpeg.toString("base64");
                  console.info("HU20 fictional TEST portrait prepared");
                } else console.warn("HU20 fictional TEST portrait exceeds response limit");
              }
              else console.warn("HU20 fictional TEST portrait download unavailable");
            } catch {
              console.warn("HU20 fictional TEST portrait conversion unavailable");
              // No portrait is preferable to a failed or repeated punch.
            }
          }
        }
      } catch {
        // Attendance is already recorded: optional presentation data must not change its outcome.
      }
    }
    return NextResponse.json({
      display,
      ok: true, testOnly: true,
      fictionalTestOnly: continuousMode || !hu20RealStaffPilotEnabled(),
      realStaffPilot: !continuousMode && hu20RealStaffPilotEnabled(),
      outcome: result.outcome,
      employeeId: result.result_employee_id,
      sessionId: result.result_session_id,
      punchEventId: result.result_punch_event_id,
      gymId: result.result_gym_id,
    }, { headers });
  } catch (error) {
    console.error("HU20 fictional TEST attendance failed", error instanceof Error ? error.name : "unknown");
    return fail("Unable to process fictional TEST attendance.", 500);
  }
}
