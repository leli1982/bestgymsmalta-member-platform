import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {runInNewContext} from "node:vm";
import {resolveStaffPushUrl} from "../lib/pushNotificationsCore.ts";
const worker=readFileSync(new URL("../public/staff-sw.js",import.meta.url),"utf8");
const voucherSender=readFileSync(new URL("../lib/voucherApprovalPush.ts",import.meta.url),"utf8");
const orderSender=readFileSync(new URL("../lib/pushNotifications.ts",import.meta.url),"utf8");
const canonical="https://members.bestgymsmalta.com";
const obsolete="https://bestgymsmalta-member-platfor-git-e7efcd-leliapap-2558s-projects.vercel.app";
const path="/staff/admin/voucher-approvals";
const live={SUPABASE_URL:"https://jsuolemirhivqhjbjetv.supabase.co"};
const testEnv={SUPABASE_URL:"https://vlvyqdjhzdcxatilbdiv.supabase.co"};
async function click(origin,url,windowClients=[]){
  const handlers={},opened=[];let closed=false,work;
  const clients={matchAll:async()=>windowClients,openWindow:async url=>{opened.push(url);}};
  runInNewContext(worker,{URL,clients,self:{location:{origin},addEventListener:(type,fn)=>{handlers[type]=fn;}}});
  handlers.notificationclick({notification:{data:{url},close:()=>{closed=true;}},waitUntil:promise=>{work=promise;}});
  await work;
  assert.equal(closed,true);
  return opened;
}

test("voucher and order senders both canonicalize live destinations before delivery",()=>{
  assert.match(voucherSender,/url: resolveStaffPushUrl\("\/staff\/admin\/voucher-approvals", process\.env\)/);
  assert.match(orderSender,/url: resolveStaffPushUrl\(orderPayload\.url, process\.env\)/);
});
test("obsolete preview worker opens canonical action rather than navigating an old window",async()=>{
  let navigated=false;
  const oldClient={url:obsolete+"/staff",navigate:async()=>{navigated=true;},focus:async()=>{}};
  assert.deepEqual(await click(obsolete,resolveStaffPushUrl(path,live),[oldClient]),[canonical+path]);
  assert.equal(navigated,false);
});
test("test push remains on its origin",async()=>{
  assert.deepEqual(await click(obsolete,resolveStaffPushUrl(path,testEnv)),[obsolete+path]);
});
test("existing matching live window is focused; an existing different page is navigated before focus",async()=>{
  const steps=[];
  const exact={url:canonical+path,navigate:async()=>{steps.push("unexpected");},focus:async()=>{steps.push("focus");}};
  assert.deepEqual(await click(canonical,canonical+path,[exact]),[]);
  assert.deepEqual(steps,["focus"]);
  steps.length=0;
  const other={url:canonical+"/staff",navigate:async url=>{steps.push(url);return {focus:async()=>{steps.push("focus");}};},focus:async()=>{steps.push("unexpected");}};
  assert.deepEqual(await click(canonical,canonical+path,[other]),[]);
  assert.deepEqual(steps,[canonical+path,"focus"]);
});
test("navigation failures open the correct URL; unrelated external URLs cannot redirect",async()=>{
  const other={url:canonical+"/staff",navigate:async()=>{throw new Error("closed tab");},focus:async()=>{}};
  assert.deepEqual(await click(canonical,canonical+path,[other]),[canonical+path]);
  assert.deepEqual(await click(canonical,"https://example.invalid/staff"),[canonical+"/staff"]);
});
