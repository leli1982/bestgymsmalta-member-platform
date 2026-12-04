import { NextRequest, NextResponse } from "next/server";
import { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { requireAdmin } from "@/lib/adminAuth";
import { getSystemContext } from "@/lib/systemAuth";
import { GYM_COVER_BUCKET, MAX_COVER_BYTES, defaultGymCover, gymCoverPath, isWebpCover } from "@/lib/gymCoverCore";
import { coverPublicUrl, listGymCovers } from "@/lib/gymCoverStorage";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";

async function authorised(request: NextRequest) {
  if ((process.env.BGM_ADMIN_SESSION_SECRET || process.env.BGM_ADMIN_PIN) && requireAdmin(request) === null) return true;
  return Boolean((await getSystemContext(request))?.isSuperAdmin);
}

async function handle(request: NextRequest, action: "read" | "upload" | "reset") {
  try {
    if (!(await authorised(request))) return NextResponse.json({error:"Super Admin access required."}, {status:403});
    const gymId = request.nextUrl.searchParams.get("gymId") || "";
    let path: string;
    try { path = gymCoverPath(gymId); }
    catch { return NextResponse.json({error:"Invalid gym ID."}, {status:400}); }
    const supabase = getSupabaseAdmin();
    const gym = await supabase.from("bgm_gyms").select("id").eq("id",gymId).maybeSingle();
    if (gym.error) throw gym.error;
    if (!gym.data) return NextResponse.json({error:"Gym not found."}, {status:404});
    const fallback = defaultGymCover(gymId);
    if (action === "read") {
      const url = (await listGymCovers(supabase)).get(gymId);
      return NextResponse.json({coverUrl:url || fallback, custom:Boolean(url)}, {headers:{"Cache-Control":"no-store"}});
    }
    const origin = request.headers.get("origin");
    if (origin && new URL(origin).host !== request.nextUrl.host && new URL(origin).host !== request.headers.get("host")) {
      return NextResponse.json({error:"Invalid request origin."}, {status:403});
    }
    if (action === "reset") {
      const result = await supabase.storage.from(GYM_COVER_BUCKET).remove([path]);
      if (result.error) throw result.error;
      return NextResponse.json({coverUrl:fallback, custom:false});
    }
    const data = await request.formData();
    const file = data.get("file");
    if (!(file instanceof File) || file.type !== "image/webp" || file.size > MAX_COVER_BYTES) {
      return NextResponse.json({error:"Please choose a valid cover image (WebP, maximum 3 MB after resizing)."}, {status:400});
    }
    const bytes = new Uint8Array(await file.arrayBuffer());
    if (!isWebpCover(bytes)) return NextResponse.json({error:"Invalid WebP image."}, {status:400});
    const result = await supabase.storage.from(GYM_COVER_BUCKET).upload(path,file,{upsert:true,contentType:"image/webp",cacheControl:"60"});
    if (result.error) throw result.error;
    return NextResponse.json({coverUrl:coverPublicUrl(supabase,gymId,String(Date.now())),custom:true});
  } catch (error) {
    console.error("Gym cover operation failed",error);
    return NextResponse.json({error:"Could not manage gym cover. Existing images have not been intentionally changed."},{status:500});
  }
}
export async function GET(request: NextRequest) { return handle(request,"read"); }
export async function POST(request: NextRequest) { return handle(request,"upload"); }
export async function DELETE(request: NextRequest) { return handle(request,"reset"); }
