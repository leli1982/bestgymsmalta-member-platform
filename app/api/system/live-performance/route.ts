import { NextRequest, NextResponse } from "next/server";
import { requireSuperAdmin } from "@/lib/systemAuth";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";
const headers = {"Cache-Control":"private, no-store, max-age=0","Pragma":"no-cache","X-Robots-Tag":"noindex"};
const TEST_DB = "https://vlvyqdjhzdcxatilbdiv.supabase.co";
export async function GET(request:NextRequest) {
  // Bind each deployment to its intended database and branch; fail closed.
  const LIVE_DB = "https://jsuolemirhivqhjbjetv.supabase.co";
  // Match the existing server client's URL precedence; the public URL is optional.
  const matches = (url:string) => {
    const server = process.env.SUPABASE_URL;
    const client = process.env.NEXT_PUBLIC_SUPABASE_URL;
    return (server || client) === url && (!client || client === url);
  };
  const isTest = process.env.VERCEL_ENV === "preview" &&
      process.env.VERCEL_GIT_COMMIT_REF === "feature/live-performance-monitor" && matches(TEST_DB);
  const isLive = process.env.VERCEL_ENV === "production" &&
      process.env.VERCEL_GIT_COMMIT_REF === "main" && matches(LIVE_DB);
  if (!isTest && !isLive)
    return NextResponse.json({error:"Monitor not released."},{status:404,headers});
  try {
    const auth = await requireSuperAdmin(request);
    if (auth.error || !auth.context) return auth.error || NextResponse.json({error:"Not authorized."},{status:403,headers});
    const finance = request.nextUrl.searchParams.get("mode") !== "activity";
    const result = await getSupabaseAdmin().rpc("bgm_live_performance_snapshot",{p_finance:finance});
    if (result.error || !result.data || !Array.isArray(result.data.gyms)) throw new Error("Snapshot unavailable");
    return NextResponse.json({...result.data,environment:isLive?"production":"test"},{headers});
  } catch {
    return NextResponse.json({error:"Monitor data unavailable."},{status:503,headers});
  }
}
