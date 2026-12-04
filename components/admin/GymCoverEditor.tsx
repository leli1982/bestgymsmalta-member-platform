"use client";

import { useEffect, useState } from "react";
import { defaultGymCover, MAX_COVER_BYTES } from "@/lib/gymCoverCore";

async function prepareCover(file: File) {
  if (!["image/jpeg","image/png","image/webp"].includes(file.type) || file.size > 25 * 1024 * 1024) {
    throw new Error("Choose a JPG, PNG or WebP under 25 MB.");
  }
  const url = URL.createObjectURL(file);
  try {
    const image = new Image();
    image.src = url;
    await image.decode();
    if (!image.naturalWidth || !image.naturalHeight) throw new Error("Invalid image.");
    const scale = Math.min(1,1600 / Math.max(image.naturalWidth,image.naturalHeight));
    const canvas = document.createElement("canvas");
    canvas.width = Math.max(1,Math.round(image.naturalWidth * scale));
    canvas.height = Math.max(1,Math.round(image.naturalHeight * scale));
    const context = canvas.getContext("2d");
    if (!context) throw new Error("Could not resize the image.");
    context.drawImage(image,0,0,canvas.width,canvas.height);
    const blob = await new Promise<Blob | null>(resolve => canvas.toBlob(resolve,"image/webp",0.86));
    if (!blob || blob.type !== "image/webp" || blob.size > MAX_COVER_BYTES) throw new Error("Could not create a suitable cover. Try a smaller image.");
    return blob;
  } finally { URL.revokeObjectURL(url); }
}

export default function GymCoverEditor({gymId, gymName}: {gymId:string; gymName:string}) {
  const [cover,setCover] = useState(defaultGymCover(gymId));
  const [custom,setCustom] = useState(false);
  const [ready,setReady] = useState(false);
  const [busy,setBusy] = useState(false);
  const [notice,setNotice] = useState("");
  const [error,setError] = useState("");
  const endpoint = "/api/admin/gym-cover?gymId=" + encodeURIComponent(gymId);
  useEffect(() => {
    if (!gymId) return;
    let active = true;
    setReady(false);
    fetch(endpoint,{cache:"no-store"}).then(async response => {
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "Could not load cover.");
      if (active) {setCover(result.coverUrl);setCustom(result.custom);setReady(true);}
    }).catch(err => {if (active) setError(err.message || "Could not load cover.");});
    return () => {active = false;};
  },[endpoint,gymId]);

  async function changeCover(file?: File, reset = false) {
    if (!gymId || !ready || busy || (!file && !reset)) return;
    if (reset && !window.confirm("Restore the original/default cover for " + gymName + "?")) return;
    setBusy(true);setError("");setNotice("");
    try {
      const data = new FormData();
      if (file) data.append("file",await prepareCover(file),"cover.webp");
      const response = await fetch(endpoint, reset ? {method:"DELETE"} : {method:"POST",body:data});
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "Cover update failed.");
      setCover(result.coverUrl);setCustom(result.custom);
      setNotice(reset ? "Original cover restored." : "Cover saved for " + gymName + ".");
    } catch (err) {setError(err instanceof Error ? err.message : "Cover update failed.");}
    finally {setBusy(false);}
  }
  return <section aria-label="Gym cover photo" className="space-y-3 rounded-2xl border border-zinc-300 bg-white p-4 text-zinc-950">
    <h3 className="font-black">Gym cover photo</h3>
    {!gymId ? <p className="text-sm text-zinc-600">Save the new gym first, then upload its cover photo here.</p> : <>
      <img src={cover} alt={gymName + " cover preview"} className="h-44 w-full rounded-xl object-cover" />
      <p className="text-xs text-zinc-600">Recommended: landscape 1600 × 900. JPG, PNG or WebP. This saves the cover immediately, without changing gym details or its logo.</p>
      <label className="block text-sm font-bold">Upload cover photo
        <input aria-label="Upload gym cover photo" type="file" accept="image/jpeg,image/png,image/webp" disabled={!ready || busy} onChange={event => {const file=event.target.files?.[0];event.target.value="";void changeCover(file);}} className="mt-1 block w-full text-sm"/>
      </label>
      {custom && <button type="button" disabled={!ready || busy} onClick={() => void changeCover(undefined,true)} className="rounded-lg border border-zinc-300 px-3 py-2 text-sm font-bold disabled:opacity-40">Restore original cover</button>}
      {busy && <p role="status" className="text-sm">Saving cover…</p>}
      {notice && <p role="status" className="text-sm font-bold text-emerald-700">{notice}</p>}
      {error && <p role="alert" className="text-sm font-bold text-red-700">{error}</p>}
    </>}
  </section>;
}
