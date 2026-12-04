import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {defaultGymCover,gymCoverPath,isWebpCover} from "../lib/gymCoverCore.ts";
const read = p => readFileSync(new URL("../"+p,import.meta.url),"utf8");
test("existing gym cover defaults stay identical to both member views",()=>{
  for(const p of ["components/gyms/LiveGymsPage.tsx","components/gyms/LiveGymDetailPage.tsx"]){
    const src=read(p);
    for(const [,id,path] of src.matchAll(/"(bgm-[^"]+)": "(\/visuals\/gyms\/[^"]+)"/g)) assert.equal(defaultGymCover(id),path);
    assert.match(src,/gym\.coverImage \|\|/);
  }
  assert.equal(defaultGymCover("bgm-marsascala"),"/visuals/gyms/marsascala.jpg");
  assert.equal(defaultGymCover("bgm-new-gym"),"/visuals/gyms.jpg");
});
test("cover storage paths are isolated and cannot target logos or other directories",()=>{
  assert.equal(gymCoverPath("bgm-marsascala"),"gym-covers-v1/bgm-marsascala.webp");
  for(const bad of ["../bgm-marsa","bgm-a/bgm-b","bgm-a.webp","", "bgm-A","__proto__"]) assert.throws(()=>gymCoverPath(bad));
  assert.notEqual(gymCoverPath("bgm-marsa"),gymCoverPath("bgm-marsascala"));
});
test("cover validates WebP type and rejects arbitrary content and invalid lengths",()=>{
  const header=Buffer.from("RIFF0000WEBPVP8 0000");
  header.writeUInt32LE(header.length-8,4);
  assert.equal(isWebpCover(header),true);
  assert.equal(isWebpCover(Buffer.from("<svg>bad</svg>")),false);
  header.writeUInt32LE(999,4);
  assert.equal(isWebpCover(header),false);
});
test("cover editor is present in both admin screens, and endpoint changes no gym or staff database rows",()=>{
  for(const p of ["app/bgm-admin/page.tsx","components/staff/SuperAdminGyms.tsx"]) assert.match(read(p),/<GymCoverEditor /);
  const route=read("app/api/admin/gym-cover/route.ts");
  assert.match(route,/isSuperAdmin/);
  assert.match(route,/\.from\("bgm_gyms"\)\.select\("id"\)\.eq\("id",gymId\)/);
  assert.doesNotMatch(route,/\.from\("bgm_gyms"\)[\s\S]*?\.update\(/);
  assert.match(route,/\.remove\(\[path\]\)/);
  assert.match(read("app/api/gyms/route.ts"),/coverImage: covers\.get\(gym\.id\) \|\| undefined/);
});
