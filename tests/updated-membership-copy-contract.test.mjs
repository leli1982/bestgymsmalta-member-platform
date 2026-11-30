import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
const read=path=>readFileSync(new URL("../"+path,import.meta.url),"utf8");
test("updated copy is a separate permission-checked read-only endpoint",()=>{
 const route=read("app/api/system/members/[memberId]/updated-form/route.ts");
 assert.match(route,/requireSystemPermission\(request, "members.edit"\)/);
 assert.match(route,/export async function GET/);
 assert.doesNotMatch(route,/export async function (POST|PATCH|DELETE)|\.(insert|update|delete|upsert|rpc)\(/);
 assert.match(route,/archived_at/);
 assert.match(route,/loadPrintableMembershipApplication\(latest.application_id\)/);
 assert.match(route,/find\(p=>p.memberId===memberId\)/);
 assert.match(route,/\.\.\.application,participants:\[current\]/);
 assert.match(route,/finalAmountCents:null/);
 assert.match(route,/declarationSnapshot:null/);
});
test("updated form is optional after successful save and cannot confirm original print",()=>{
 const editor=read("components/staff/StaffMemberPersonalDetailsEditor.tsx");
 const screen=read("components/staff/StaffUpdatedMembershipPrint.tsx");
 const sheet=read("components/staff/MembershipA4Sheet.tsx");
 assert.match(editor,/message &&[\s\S]*?!changed && !photo && !saving[\s\S]*?PRINT UPDATED MEMBERSHIP FORM/);
 assert.doesNotMatch(screen,/reserve-numbers|confirm_print|activate_signed|method:\s*"POST"/);
 assert.match(screen,/disabled=\{printFit!=="fits"\}/);
 assert.match(sheet,/Updated Copy —/);
 assert.match(sheet,/Original enrolment form, payment and declarations are unavailable/);
});
