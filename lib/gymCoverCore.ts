export const GYM_COVER_BUCKET = "bgm-gym-logos";
export const GYM_COVER_PREFIX = "gym-covers-v1";
export const MAX_COVER_BYTES = 3 * 1024 * 1024;

const gymCoverImages: Record<string, string> = {
  "bgm-birkirkara": "/visuals/gyms/birkirkara.jpg",
  "bgm-birzebbuga": "/visuals/gyms/birzebbuga.jpg",
  "bgm-build": "/visuals/gyms/build.jpg",
  "bgm-kirkop": "/visuals/gyms/kirkop.jpg",
  "bgm-marsa": "/visuals/gyms/marsa.jpg",
  "bgm-marsascala": "/visuals/gyms/marsascala.jpg",
  "bgm-neptunes": "/visuals/gyms/neptunes.jpg",
  "bgm-pembroke": "/visuals/gyms/pembroke.jpg",
  "bgm-sliema": "/visuals/gyms/sliema.jpg",
  "bgm-talqroqq": "/visuals/gyms/talqroqq.jpg",
  "bgm-birgu": "/visuals/gyms/birgu.jpg",
};

export function defaultGymCover(gymId: string) {
  return Object.prototype.hasOwnProperty.call(gymCoverImages, gymId)
    ? gymCoverImages[gymId] : "/visuals/gyms.jpg";
}

export function gymCoverFile(gymId: string) {
  if (!/^bgm-[a-z0-9]+(?:-[a-z0-9]+)*$/.test(gymId) || gymId.length > 100) {
    throw new Error("Invalid gym ID.");
  }
  return gymId + ".webp";
}

export function gymCoverPath(gymId: string) {
  return GYM_COVER_PREFIX + "/" + gymCoverFile(gymId);
}

export function isWebpCover(bytes: Uint8Array) {
  if (bytes.length < 20 || bytes.length > MAX_COVER_BYTES) return false;
  const ascii = (start: number, end: number) => String.fromCharCode(...Array.from(bytes.slice(start,end)));
  const size = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength).getUint32(4,true);
  return ascii(0,4) === "RIFF" && size + 8 === bytes.length && ascii(8,12) === "WEBP"
    && ["VP8 ", "VP8L", "VP8X"].includes(ascii(12,16));
}
