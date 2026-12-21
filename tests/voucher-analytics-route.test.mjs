import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

test("actual voucher route batches long check-in queries, excludes cancelled/expired records and separates cancellations", async () => {
  const dir = mkdtempSync(join(tmpdir(), "bgm-voucher-route-"));
  const fixture = {
    bgm_discount_codes: [{id:"v",code:"BET365",percentage:100,active:true,valid_from:null,valid_until:null,max_uses:null,successful_uses:105}],
    bgm_gyms: [{id:"gym",name:"Gym"}],
    bgm_membership_applications: [],
    bgm_memberships: [],
    bgm_membership_members: [],
    bgm_members: [],
    bgm_legacy_member_voucher_corrections: [],
    bgm_member_checkins: [],
  };
  const makeMember = (i, patch={}) => ({id:"m"+i,member_number:"BGM"+i,first_name:"Member",last_name:String(i),status:"active",membership_expiry:"2027-04-21",cancellation_effective_date:null,archived_at:null,enrollment_date:null,enrollment_gym_id:"gym",postcode:null,...patch});
  for (let i=0;i<105;i++) {
    fixture.bgm_membership_applications.push({id:"a"+i,status:"activated",activated_at:"2026-11-23T12:00:00Z",discount_code_snapshot:"BET365",discount_percentage_snapshot:100,enrollment_gym_id:"gym"});
    fixture.bgm_memberships.push({id:"ms"+i,application_id:"a"+i,status:i===104?"cancelled":"active",start_date:i===103?"2026-12-22":"2026-11-23",expiry_date:i===102?"2026-12-20":"2027-04-21",cancellation_effective_date:i===104?"2026-12-21":null,enrollment_gym_id:"gym"});
    fixture.bgm_membership_members.push({membership_id:"ms"+i,member_id:"m"+i});
    fixture.bgm_members.push(makeMember(i,i===101?{status:"inactive",cancellation_effective_date:"2026-12-21"}:i===100?{archived_at:"2026-12-21"}:{}));
    if(i<100) for(let j=0;j<13;j++) fixture.bgm_member_checkins.push({id:"c"+i+"-"+j,member_id:"m"+i,gym_id:"gym",checkin_at:"2026-12-01T10:00:00Z",source:"barcode"});
  }
  fixture.bgm_members.push(makeMember("legacy",{postcode:"BET365"}),makeMember("legacycancel",{postcode:"BET365",status:"inactive",cancellation_effective_date:"2026-12-21"}),makeMember("confirmed",{member_number:"BGM25890",status:"inactive",cancellation_effective_date:"2026-12-21"}));
  fixture.bgm_members.push(makeMember("corrected"), makeMember("correctcancel",{status:"inactive",cancellation_effective_date:"2026-12-21"}), makeMember("stale"));
  fixture.bgm_legacy_member_voucher_corrections.push(
    {id:"lc1",member_id:"mcorrected",voucher_code:"BET365",voucher_percentage:100,membership_expiry_snapshot:"2027-04-21",member_enrollment_date_snapshot:null,enrollment_gym_id_snapshot:"gym"},
    {id:"lc2",member_id:"mcorrectcancel",voucher_code:"BET365",voucher_percentage:100,membership_expiry_snapshot:"2027-04-21",member_enrollment_date_snapshot:null,enrollment_gym_id_snapshot:"gym"},
    {id:"lc3",member_id:"mstale",voucher_code:"BET365",voucher_percentage:100,membership_expiry_snapshot:"2026-11-20",member_enrollment_date_snapshot:null,enrollment_gym_id_snapshot:"gym"}
  );
  let maxIdBatch=0;
  let paged=false;
  class Query {
    constructor(table){this.table=table;this.rows=[...fixture[table]];this.sorts=[];}
    select(){return this;} or(){return this;}
    not(k,op,v){this.rows=this.rows.filter(r=>r[k]!==v);return this;}
    eq(k,v){this.rows=this.rows.filter(r=>r[k]===v);return this;}
    ilike(k,v){this.rows=this.rows.filter(r=>String(r[k]).toUpperCase()===v.toUpperCase());return this;}
    in(k,v){if(k!=="source"){maxIdBatch=Math.max(maxIdBatch,v.length);assert.ok(v.length<=100,"oversized ID list");}this.rows=this.rows.filter(r=>v.includes(r[k]));return this;}
    gte(k,v){this.rows=this.rows.filter(r=>r[k]!=null&&r[k]>=v);return this;}
    lte(k,v){this.rows=this.rows.filter(r=>r[k]!=null&&r[k]<=v);return this;}
    lt(k,v){this.rows=this.rows.filter(r=>r[k]!=null&&r[k]<v);return this;}
    order(k){this.sorts.push(k);return this;}
    range(a,b){this.a=a;this.b=b;if(this.table==="bgm_member_checkins"&&a>0)paged=true;return this;}
    then(resolve,reject){try{this.rows.sort((a,b)=>{for(const k of this.sorts){const n=String(a[k]).localeCompare(String(b[k]));if(n)return n;}return 0;});return Promise.resolve({data:this.rows.slice(this.a||0,(this.b??999)+1),error:null}).then(resolve,reject);}catch(e){return Promise.reject(e).then(resolve,reject);}}
  }
  globalThis.__voucherTestDb={from:table=>new Query(table)};
  try {
    let source=readFileSync(new URL("../app/api/system/voucher-analytics/route.ts",import.meta.url),"utf8")
      .replace('import { NextRequest, NextResponse } from "next/server";','const NextResponse = { json: (body, options) => ({body, status:options?.status || 200}) };')
      .replace('import { getSupabaseAdmin } from "@/lib/supabaseAdmin";','const getSupabaseAdmin = () => globalThis.__voucherTestDb;')
      .replace('import { requireSuperAdmin } from "@/lib/systemAuth";','const requireSuperAdmin = async () => ({context:{},error:null});')
      .replace('import { isValidCalendarDate, maltaDayUtcRange, todayMaltaDate } from "@/lib/maltaDate";','const isValidCalendarDate = () => true; const maltaDayUtcRange = d => ({start:d+"T00:00:00Z",end:d+"T23:59:59Z"}); const todayMaltaDate = () => "2026-12-21";')
      .replace('"@/lib/voucherAttendanceCore"',JSON.stringify(new URL("../lib/voucherAttendanceCore.ts",import.meta.url).href))
      .replace('"@/lib/voucherReportCore"',JSON.stringify(new URL("../lib/voucherReportCore.ts",import.meta.url).href));
    const file=join(dir,"route.ts");writeFileSync(file,source);
    const {GET}=await import(pathToFileURL(file).href);
    const {body,status}=await GET({nextUrl:new URL("https://test.invalid/api?from=2026-11-23&to=2026-12-21&voucher=BET365")});
    assert.equal(status,200);
    assert.equal(body.members.length,102);
    assert.equal(body.members.filter(m=>m.attendanceStatus==="attended").length,100);
    assert.equal(body.members.filter(m=>m.attendanceStatus==="no-show").length,2);
    assert.ok(body.members.some(m=>m.memberId==="mcorrected"));
    assert.equal(body.members.reduce((n,m)=>n+m.totalVisits,0),1300);
    assert.ok(maxIdBatch<=100 && paged);
    assert.ok(!body.members.some(m=>["m100","m101","m102","m103","m104","mlegacycancel","mconfirmed","mcorrectcancel","mstale"].includes(m.memberId)));
    assert.ok(body.cancelledMembers.some(m=>m.memberId==="m104"));
    assert.ok(body.cancelledMembers.some(m=>m.memberId==="mlegacycancel"));
    assert.ok(body.cancelledMembers.some(m=>m.memberId==="mconfirmed"));
    assert.ok(body.cancelledMembers.some(m=>m.memberId==="m101"));
    assert.ok(body.cancelledMembers.some(m=>m.memberId==="mcorrectcancel"));
    assert.equal(body.cancelledMembers.filter(m=>m.voucherCode==="BET365").length,5);
  } finally {delete globalThis.__voucherTestDb;rmSync(dir,{recursive:true,force:true});}
});
