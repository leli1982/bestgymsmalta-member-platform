import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";

const worker=readFileSync(new URL("../public/staff-sw.js",import.meta.url),"utf8");
const origin="https://test.example";
const renewal=origin+"/staff/members/enroll?kind=renewal&memberNumber=BGMTEST";
function harness(network, cached={}) {
  const handlers={}, calls=[], writes=[];
  const caches={
    match:async key=>cached[typeof key==="string"?key:key.url],
    open:async()=>({put:async(...args)=>writes.push(args)})
  };
  runInNewContext(worker,{
    self:{location:{origin},addEventListener:(name,fn)=>handlers[name]=fn},
    URL,Request,Response,Headers,caches,
    fetch:async(req,options)=>{calls.push({url:req.url,cache:options?.cache});return network(calls.length);}
  });
  const navigate=(url=renewal)=>{
    let result;
    handlers.fetch({request:{url,method:"GET",mode:"navigate"},respondWith:value=>{result=value;}});
    return result;
  };
  return {navigate,calls,writes};
}

test("first renewal click bypasses browser HTTP cache and retries transient 404 only once",async()=>{
  const h=harness(n=>new Response(n===1?"stale 404":"renewal form",{status:n===1?404:200}));
  const r=await h.navigate();
  assert.equal(await r.text(),"renewal form");
  assert.deepEqual(h.calls,[{url:renewal,cache:"no-store"},{url:renewal,cache:"reload"}]);
  assert.equal(h.writes.length,0);
});
test("successful renewal never needs a reload or stores a member-specific document",async()=>{
  const h=harness(()=>new Response("form"));
  assert.equal((await h.navigate()).status,200);
  assert.equal(h.calls.length,1);
  assert.equal(h.writes.length,0);
});
test("genuine not-found returns the second response without a retry loop or caching",async()=>{
  const h=harness(()=>new Response("not found",{status:404}));
  assert.equal((await h.navigate()).status,404);
  assert.equal(h.calls.length,2);
  assert.equal(h.writes.length,0);
});
test("other HTTP errors are not retried or cached",async()=>{
  const h=harness(()=>new Response("denied",{status:403}));
  assert.equal((await h.navigate()).status,403);
  assert.equal(h.calls.length,1);
  assert.equal(h.writes.length,0);
});
test("network failure uses valid generic shell, not a stale member-specific 404",async()=>{
  const h=harness(()=>{throw Error("offline");},{
    [renewal]:new Response("cached error",{status:404}),
    "/staff/members/enroll":new Response("generic shell")
  });
  assert.equal(await (await h.navigate()).text(),"generic shell");
});
test("invalid generic cached shell falls back to existing offline page",async()=>{
  const h=harness(()=>{throw Error("offline");},{
    "/staff/members/enroll":new Response("bad shell",{status:404}),
    "/staff/offline":new Response("offline page")
  });
  assert.equal(await (await h.navigate()).text(),"offline page");
});
test("new membership navigation retains previous fetch and cache behaviour",async()=>{
  const h=harness(()=>new Response("new form"));
  const url=origin+"/staff/members/enroll?kind=new";
  assert.equal(await (await h.navigate(url)).text(),"new form");
  await Promise.resolve();
  assert.deepEqual(h.calls,[{url,cache:undefined}]);
  assert.equal(h.writes.length,1);
});
