import type { getSupabaseAdmin } from "@/lib/supabaseAdmin";
import { GYM_COVER_BUCKET, GYM_COVER_PREFIX, gymCoverFile, gymCoverPath } from "@/lib/gymCoverCore";

type Admin = ReturnType<typeof getSupabaseAdmin>;

export function coverPublicUrl(supabase: Admin, gymId: string, version: string) {
  const { data } = supabase.storage.from(GYM_COVER_BUCKET).getPublicUrl(gymCoverPath(gymId));
  return data.publicUrl + "?v=" + encodeURIComponent(version);
}

export async function listGymCovers(supabase: Admin) {
  const result = await supabase.storage.from(GYM_COVER_BUCKET).list(GYM_COVER_PREFIX, { limit: 1000 });
  if (result.error) throw result.error;
  const covers = new Map<string,string>();
  for (const object of result.data || []) {
    if (!object.name.endsWith(".webp") || !object.id) continue;
    const id = object.name.slice(0,-5);
    try {
      if (gymCoverFile(id) !== object.name) continue;
      covers.set(id, coverPublicUrl(supabase, id, object.updated_at || object.created_at || object.id));
    } catch { /* ignore unexpected storage filenames */ }
  }
  return covers;
}
