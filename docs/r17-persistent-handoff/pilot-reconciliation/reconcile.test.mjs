import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {parseCSV,reconcile,renderReport} from './reconcile.mjs';
const HEADER='staff_ref,gym_id,event_type,event_time\n';
const line=(staff,kind,time)=>[staff,'bgm-talqroqq',kind,time].join(',');
const csv=(...rows)=>HEADER+rows.join('\n')+(rows.length?'\n':'');
const event=(staff,kind,time)=>line(staff,kind,'2026-12-18T'+time+'+01:00');
const parse=(s)=>parseCSV(s,'Fixture');
const report=(old,newer,options={})=>reconcile(parse(csv(...old)),parse(csv(...newer)),{from:'2026-12-18',to:'2026-12-18',...options});

test('exact match with explicit UTC versus Malta offset; equivalent instants',()=>{
 const r=report([event('STAFF1','IN','08:00:00'),event('STAFF1','OUT','12:00:00')],
 [line('STAFF1','IN','2026-12-18T07:00:00Z'),line('STAFF1','OUT','2026-12-18T11:00:00Z')]);
 assert.equal(r.matches.length,2);assert.equal(r.oldOnly.length,0);assert.equal(r.newOnly.length,0);
 assert.equal(r.sessions[0].old,14400);assert.equal(r.sessions[0].newer,14400);assert.equal(r.sessions[0].delta,0);
});
test('sequential parallel punches show signed event and session deltas',()=>{
 const r=report([event('STAFF1','IN','08:00:00'),event('STAFF1','OUT','12:00:00')],
 [event('STAFF1','IN','08:00:30'),event('STAFF1','OUT','12:01:00')]);
 assert.deepEqual(r.matches.map(x=>x.deltaSec),[30,60]);assert.equal(r.sessions[0].delta,30);
});
test('same date and time but different staff or type never matches',()=>{
 const r=report([event('STAFF1','IN','08:00:00')],[event('STAFF2','IN','08:00:00'),event('STAFF1','OUT','08:00:00')]);
 assert.equal(r.matches.length,0);assert.equal(r.oldOnly.length,1);assert.equal(r.newOnly.length,2);
});
test('tolerance inclusive, outside unmatched',()=>{
 const r=report([event('A','IN','08:00:00'),event('A','OUT','12:00:00')],[event('A','IN','08:02:00'),event('A','OUT','12:02:01')]);
 assert.equal(r.matches.length,1);assert.equal(r.oldOnly.length,1);assert.equal(r.newOnly.length,1);
});
test('maximal matching before minimizing total offset; no reuse',()=>{
 const r=report([event('A','IN','08:00:00'),event('A','IN','08:01:00')],[event('A','IN','07:59:30'),event('A','IN','08:00:15')],{toleranceSeconds:60});
 assert.equal(r.matches.length,2);assert.equal(r.ambiguous.length,2);
 assert.equal(new Set(r.matches.map(x=>x.newer.row)).size,2);
});
test('minimum total offset preferred when one of two is closer',()=>{
 const r=report([event('A','IN','08:00:00')],[event('A','IN','07:58:30'),event('A','IN','08:00:15')]);
 assert.equal(r.matches[0].deltaSec,15);assert.equal(r.ambiguous.length,1);assert.equal(r.newOnly.length,1);
});
test('duplicate punches retained and flagged, invalid total suppressed',()=>{
 const r=report([event('A','IN','08:00:00'),event('A','IN','08:00:00'),event('A','OUT','12:00:00')],[event('A','IN','08:00:00'),event('A','OUT','12:00:00')]);
 assert.equal(r.oldCount,3);assert.equal(r.oldOnly.length,1);
 assert.ok(r.sessionIssues.some(x=>x.reason.includes('duplicate')));assert.ok(r.sessions.every(x=>x.uncertain&&x.old===null));
});
test('multiple complete shifts are summed, unsorted input sorted chronologically',()=>{
 const old=[event('A','OUT','17:00:00'),event('A','IN','13:00:00'),event('A','OUT','12:00:00'),event('A','IN','08:00:00')];
 const r=report(old,old);assert.equal(r.sessions[0].old,28800);assert.equal(r.sessionIssues.length,0);
});
test('cross-midnight session assigned to start date with visible warning',()=>{
 const rows=[line('A','IN','2026-12-18T23:00:00+01:00'),line('A','OUT','2026-12-19T01:00:00+01:00')];
 const r=report(rows,rows,{to:'2026-12-19'});assert.equal(r.sessions[0].old,7200);
 assert.equal(r.sessions[0].day,'2026-12-18');assert.ok(r.sessionIssues.every(x=>x.reason.includes('cross-midnight')));
});
test('match across local midnight and flag date difference',()=>{
 const r=report([line('A','IN','2026-12-18T23:59:50+01:00')],[line('A','IN','2026-12-19T00:00:10+01:00')],{to:'2026-12-19'});
 assert.equal(r.matches.length,1);assert.equal(r.crossDate.length,1);
});
test('empty exports are a coverage question, never a successful pilot',()=>{
 const r=report([],[]);assert.equal(r.emptyDays.length,1);
 assert.match(renderReport(r),/coverage questions/);assert.match(renderReport(r),/not payroll approval/);
});
test('isolated unmatched OUT and IN without closure are flagged',()=>{
 const r=report([event('A','OUT','12:00:00')],[event('A','IN','08:00:00')]);
 assert.ok(r.sessionIssues.some(x=>x.reason.includes('OUT without')));
 assert.ok(r.sessionIssues.some(x=>x.reason.includes('IN without')));
});
test('quoted CSV, BOM, CRLF and strict header',()=>{
 const r=parse('\uFEFF'+HEADER.replace('\n','\r\n')+'"A","bgm-talqroqq","IN","2026-12-18T08:00:00+01:00"\r\n');
 assert.equal(r.length,1);assert.equal(r[0].staff,'A');
 assert.throws(()=>parse('staff_ref,event_type,event_time\n'),/expected exact header/);
 assert.throws(()=>parse(HEADER+'"A"junk,bgm-talqroqq,IN,2026-12-18T08:00:00+01:00'),/quoted/);
});
test('malformed dates, ambiguous time, unknown gym and negative IDs rejected',()=>{
 for(const t of ['2026-02-30T08:00:00Z','2026-12-18T08:00:00','2026-12-18T24:00:00Z','2026-12-18T08:00:00+14:30'])assert.throws(()=>parse(csv(line('A','IN',t))));
 assert.throws(()=>parse(csv('A,bgm-marsa,IN,2026-12-18T08:00:00Z')),/not the Tal-Qroqq/);
 assert.throws(()=>parse(csv(line('=unsafe','IN','2026-12-18T08:00:00Z'))),/invalid staff reference/);
});
test('comparison period and tolerance limits fail closed',()=>{
 assert.throws(()=>report([line('A','IN','2026-12-17T08:00:00Z')],[]),/outside requested/);
 assert.throws(()=>report([],[],{toleranceSeconds:301}),/Tolerance/);
 assert.throws(()=>report([],[],{to:'2026-11-18'}),/window/);
});
test('Malta autumn clock change uses elapsed instants, not wall-clock subtraction',()=>{
 const rows=[line('A','IN','2026-10-25T02:30:00+02:00'),line('A','OUT','2026-10-25T02:30:00+01:00')];
 const r=report(rows,rows,{from:'2026-10-25',to:'2026-10-25'});assert.equal(r.sessions[0].old,3600);
});
test('HTML report contains review details and stays offline',()=>{
 const r=report([event('A','IN','08:00:00')],[event('A','IN','08:00:01')]);
 const html=renderReport(r);
 for(const x of ['Tal-Qroqq','Old events','Matched events','Session exceptions','Observed session totals','old system remains authoritative'])assert.ok(html.includes(x),x);
 assert.doesNotMatch(html,/<script|https?:\/\//i);
});
test('CLI produces a real local report, refuses overwrite and identical input',()=>{
 const t=fs.mkdtempSync(path.join(os.tmpdir(),'bgm-pilot-fixture-'));
 try{
  const a=path.join(t,'old.csv'),b=path.join(t,'new.csv'),out=path.join(t,'report.html');
  fs.writeFileSync(a,csv(event('A','IN','08:00:00'),event('A','OUT','12:00:00')));
  fs.writeFileSync(b,csv(event('A','IN','08:00:03'),event('A','OUT','12:00:01')));
  const script=fileURLToPath(new URL('./reconcile.mjs',import.meta.url));
  const args=[script,'--old',a,'--new',b,'--from','2026-12-18','--to','2026-12-18','--out',out];
  const ok=spawnSync(process.execPath,args,{encoding:'utf8'});assert.equal(ok.status,0,ok.stderr);assert.match(fs.readFileSync(out,'utf8'),/Matched pairs/);
  const old=fs.readFileSync(out,'utf8');
  assert.notEqual(spawnSync(process.execPath,args).status,0);assert.equal(fs.readFileSync(out,'utf8'),old);
  const same=[...args];same[4]=a;assert.notEqual(spawnSync(process.execPath,same).status,0);
 }finally{fs.rmSync(t,{recursive:true,force:true});}
});
