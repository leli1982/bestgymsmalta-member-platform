import { NextResponse } from "next/server";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
export const dynamic = "force-dynamic";
const reply=(body:object,status=200)=>NextResponse.json(body,{status,headers:{"Cache-Control":"no-store"}});
export async function GET() {
  if(process.env.BGM_ONLINE_ONBOARDING_RELEASE_READY!=="true") return reply({error:"Online onboarding is currently unavailable."},503);
  try {
    const db=getSupabaseAdmin();
    const settings=await db.from("bgm_online_onboarding_settings").select("enabled,enabled_gym_ids").eq("singleton",true).single();
    if(settings.error||!settings.data?.enabled||!settings.data.enabled_gym_ids?.length) return reply({error:"Online onboarding is currently unavailable."},503);
    const [gyms,declarations]=await Promise.all([
      db.from("bgm_gyms").select("id,name,single_gym_pricing_enabled").eq("status","active").in("id",settings.data.enabled_gym_ids).order("name"),
      db.from("bgm_membership_declaration_versions").select("id,content_key,body").eq("status","published").in("content_key",["gym_rules","privacy","health","guardian"]),
    ]);
    if(gyms.error||declarations.error||!gyms.data?.length||declarations.data?.length!==4) return reply({error:"Online onboarding is currently unavailable."},503);
    return reply({gyms:gyms.data,declarations:declarations.data});
  } catch { return reply({error:"Online onboarding is currently unavailable."},503); }
}
