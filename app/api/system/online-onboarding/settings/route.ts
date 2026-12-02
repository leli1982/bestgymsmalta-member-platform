import { NextRequest, NextResponse } from "next/server";
import { requireSuperAdmin } from "@/lib/systemAuth";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { parseOnlineSettings } from "@/lib/onlineOnboardingCore";

export const dynamic = "force-dynamic";
const response = (body: object, status = 200) =>
  NextResponse.json(body, { status, headers: { "Cache-Control": "no-store" } });

export async function GET(request: NextRequest) {
  try {
    const auth = await requireSuperAdmin(request);
    if (auth.error || !auth.context) return auth.error;
    const db = getSupabaseAdmin();
    const [settings, gyms] = await Promise.all([
      db.from("bgm_online_onboarding_settings").select("enabled,enabled_gym_ids,revision").eq("singleton", true).single(),
      db.from("bgm_gyms").select("id,name").eq("status", "active").order("name"),
    ]);
    if (settings.error || gyms.error || !settings.data) return response({ error: "Online onboarding settings unavailable." }, 503);
    return response({
      settings: parseOnlineSettings({ enabled: settings.data.enabled, enabledGymIds: settings.data.enabled_gym_ids, revision: Number(settings.data.revision) }),
      gyms: gyms.data || [],
      releaseReady: process.env.BGM_ONLINE_ONBOARDING_RELEASE_READY === "true",
    });
  } catch {
    return response({ error: "Online onboarding settings unavailable." }, 503);
  }
}

export async function PATCH(request: NextRequest) {
  try {
    const auth = await requireSuperAdmin(request);
    if (auth.error || !auth.context) return auth.error;
    let settings;
    try {
      settings = parseOnlineSettings(await request.json());
    } catch {
      return response({ error: "Invalid online onboarding settings." }, 400);
    }
    // A separate release gate prevents accidental activation before the
    // feature has passed its complete test and deployment review.
    // Turning off remains possible even when this gate is closed.
    if (settings.enabled && process.env.BGM_ONLINE_ONBOARDING_RELEASE_READY !== "true") {
      return response({ error: "Online onboarding has not been released for activation." }, 409);
    }
    const db = getSupabaseAdmin();
    const result = await db.rpc("bgm_online_set_onboarding", {
      p_actor: auth.context.systemUserId,
      p_enabled: settings.enabled,
      p_gym_ids: settings.enabledGymIds,
      p_expected_revision: settings.revision,
    });
    if (result.error || !result.data) return response({ error: "Settings could not be saved. Reload and verify the selected gyms." }, 409);
    return response({ settings: parseOnlineSettings(result.data) });
  } catch {
    return response({ error: "Online onboarding settings unavailable." }, 503);
  }
}
