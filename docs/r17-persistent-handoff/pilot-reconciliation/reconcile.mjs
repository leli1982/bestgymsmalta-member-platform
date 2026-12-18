#!/usr/bin/env node
// Offline Tal-Qroqq pilot comparison only. No databases, dependencies or network.
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const GYM = 'bgm-talqroqq';
const TZ = 'Europe/Malta';
const MAX_BYTES = 5 * 1024 * 1024;
const MAX_ROWS = 10000;
const MAX_PERSON_KIND = 500;
const HEAD = ['staff_ref', 'gym_id', 'event_type', 'event_time'];
const dayFmt = new Intl.DateTimeFormat('en-CA', {timeZone: TZ, year:'numeric', month:'2-digit', day:'2-digit'});
const timeFmt = new Intl.DateTimeFormat('en-GB', {timeZone:TZ, year:'numeric', month:'2-digit', day:'2-digit', hour:'2-digit', minute:'2-digit', second:'2-digit', hourCycle:'h23', timeZoneName:'short'});
const isoDay = ms => {
  const x = Object.fromEntries(dayFmt.formatToParts(ms).map(p=>[p.type,p.value]));
  return `${x.year}-${x.month}-${x.day}`;
};
const cmp=(a,b)=>a.t-b.t || a.row-b.row;
const by=(items,key)=>{
  const out=new Map();
  for(const x of items){const k=key(x);if(!out.has(k))out.set(k,[]);out.get(k).push(x);}
  return out;
};
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
function invalid(label,row,why){throw new Error(`${label}: row ${row}: ${why}`);}
export function parseCSV(input,label='CSV'){
  if(typeof input!=='string')throw new Error(`${label}: invalid input`);
  let s=input.replace(/^\uFEFF/,'');
  const records=[];let record=[],field='',quoted=false,closed=false;
  const pushField=()=>{record.push(field);field='';closed=false;};
  const pushRecord=()=>{pushField();records.push(record);record=[];if(records.length>MAX_ROWS+1)throw new Error(`${label}: row limit exceeded`);};
  for(let i=0;i<s.length;i++){
    const c=s[i];
    if(quoted){
      if(c==='"'){if(s[i+1]==='"'){field+='"';i++;}else{quoted=false;closed=true;}}
      else field+=c;
      continue;
    }
    if(closed && ![',','\r','\n'].includes(c))invalid(label,records.length+1,'invalid quoted field');
    if(c==='"'){if(field.length||closed)invalid(label,records.length+1,'unexpected quote');quoted=true;}
    else if(c===',')pushField();
    else if(c==='\n'||c==='\r'){if(c==='\r'){if(s[i+1]!=='\n')invalid(label,records.length+1,'bare CR');i++;}pushRecord();}
    else field+=c;
  }
  if(quoted)invalid(label,records.length+1,'unclosed quote');
  if(field.length||record.length||closed)pushRecord();
  if(!records.length||records[0].length!==HEAD.length||!HEAD.every((h,i)=>h===records[0][i]))throw new Error(`${label}: expected exact header ${HEAD.join(',')}`);
  return records.slice(1).map((cells,i)=> {
    const row=i+2;
    if(cells.length!==HEAD.length)invalid(label,row,'expected four fields');
    const [staff,gym,kind,raw]=cells;
    if(!/^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/.test(staff))invalid(label,row,'invalid staff reference');
    if(gym!==GYM)invalid(label,row,'not the Tal-Qroqq pilot gym');
    if(!['IN','OUT'].includes(kind))invalid(label,row,'event must be IN or OUT');
    const t=parseTimestamp(raw,label,row);
    return {staff,kind,raw,t,day:isoDay(t),row};
  });
}
function parseTimestamp(s,label,row){
  const m=/^(20\d\d|2100)-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(Z|[+-]\d\d:\d\d)$/.exec(s);
  if(!m)invalid(label,row,'timestamp must be ISO 8601 with seconds and explicit offset');
  const [y,mo,d,h,mi,se]=m.slice(1,7).map(Number);
  const local=Date.UTC(y,mo-1,d,h,mi,se),v=new Date(local);
  if(v.getUTCFullYear()!==y||v.getUTCMonth()!==mo-1||v.getUTCDate()!==d||v.getUTCHours()!==h||v.getUTCMinutes()!==mi||v.getUTCSeconds()!==se)invalid(label,row,'invalid calendar timestamp');
  let off=0;
  if(m[7]!=='Z'){
    const hh=Number(m[7].slice(1,3)),mm=Number(m[7].slice(4,6));
    if(hh>14||mm>59||(hh===14&&mm!==0))invalid(label,row,'invalid UTC offset');
    off=(m[7][0]==='-'?-1:1)*(hh*60+mm);
  }
  return local-off*60000;
}
function validateDate(s){
  if(typeof s!=='string'||!/^20\d\d-\d\d-\d\d$/.test(s)||new Date(s+'T00:00:00Z').toISOString().slice(0,10)!==s)throw new Error('Invalid comparison date; use YYYY-MM-DD.');
}
function dateSpan(from,to){
  validateDate(from);validateDate(to);
  const n=(Date.parse(to)-Date.parse(from))/86400000+1;
  if(n<1||n>31)throw new Error('Comparison window must be 1–31 calendar days.');
  return Array.from({length:n},(_,i)=>new Date(Date.parse(from)+i*86400000).toISOString().slice(0,10));
}
function matchGroup(old,newer,tolerance){
  const a=[...old].sort(cmp),b=[...newer].sort(cmp),n=a.length,m=b.length;
  if(n>MAX_PERSON_KIND||m>MAX_PERSON_KIND)throw new Error('Too many events for one staff reference/type; shorten the comparison window.');
  const width=m+1,size=(n+1)*width;
  const count=new Uint16Array(size),cost=new Float64Array(size),step=new Uint8Array(size);
  const ac=new Uint16Array(n),bc=new Uint16Array(m);
  const idx=(i,j)=>i*width+j;
  const better=(c,d,bc,bd)=>c>bc||(c===bc&&d<bd);
  // Order-preserving maximum-cardinality matching, then minimum total offset.
  for(let i=n-1;i>=0;i--)for(let j=m-1;j>=0;j--){
    const k=idx(i,j),skipA=idx(i+1,j),skipB=idx(i,j+1);
    let c=count[skipA],d=cost[skipA],s=1;
    if(better(count[skipB],cost[skipB],c,d)){c=count[skipB];d=cost[skipB];s=2;}
    const delta=Math.abs(a[i].t-b[j].t);
    if(delta<=tolerance){
      ac[i]++;bc[j]++;
      const next=idx(i+1,j+1),cc=count[next]+1,dd=cost[next]+delta;
      if(better(cc,dd,c,d)||(cc===c&&dd===d)){c=cc;d=dd;s=3;}
    }
    count[k]=c;cost[k]=d;step[k]=s;
  }
  const matches=[],oldOnly=[],newOnly=[];
  let i=0,j=0;
  while(i<n||j<m){
    if(i===n){newOnly.push(b[j++]);continue;}
    if(j===m){oldOnly.push(a[i++]);continue;}
    const v=step[idx(i,j)];
    if(v===3){matches.push({old:a[i],newer:b[j],deltaSec:(b[j].t-a[i].t)/1000,ambiguous:ac[i]>1||bc[j]>1});i++;j++;}
    else if(v===1)oldOnly.push(a[i++]);
    else newOnly.push(b[j++]);
  }
  return {matches,oldOnly,newOnly};
}
function sourceSessions(events,source){
  const totals=new Map(),issues=[],invalidStaff=new Set();
  const flag=(x,reason)=>{issues.push({source,staff:x.staff,raw:x.raw,row:x.row,reason});invalidStaff.add(x.staff);};
  for(const [staff,items] of by(events,x=>x.staff)){
    const seen=new Set();let pending=null;
    for(const x of [...items].sort(cmp)){
      const key=x.kind+'|'+x.t;
      if(seen.has(key))flag(x,'duplicate event (same type and instant)');
      seen.add(key);
      if(x.kind==='IN'){
        if(pending){flag(x,'consecutive IN; previous shift unresolved');}
        pending=x;
      }else if(!pending){
        flag(x,'OUT without preceding IN (check export boundary)');
      }else{
        const duration=(x.t-pending.t)/1000;
        if(duration<=0)flag(x,'non-positive session duration');
        else{
          const key=staff+'|'+pending.day;
          totals.set(key,(totals.get(key)||0)+duration);
          if(x.day!==pending.day){
            // Preserve observed duration; do not infer how payroll splits midnight.
            issues.push({source,staff,raw:x.raw,row:x.row,reason:'cross-midnight session; total assigned to IN date for review'});
          }
        }
        pending=null;
      }
    }
    if(pending)flag(pending,'IN without subsequent OUT (check export boundary)');
  }
  return {totals,issues,invalidStaff};
}
export function reconcile(old,newer,{from,to,toleranceSeconds=120}){
  const days=dateSpan(from,to);
  if(!Number.isInteger(toleranceSeconds)||toleranceSeconds<0||toleranceSeconds>300)throw new Error('Tolerance must be an integer from 0 to 300 seconds.');
  for(const [label,events] of [['Old',old],['New',newer]]){
    if(events.length>MAX_ROWS)throw new Error(`${label}: row limit exceeded`);
    for(const e of events)if(e.day<from||e.day>to)invalid(label,e.row,'event outside requested Malta dates');
  }
  const a=by(old,x=>x.staff+'|'+x.kind),b=by(newer,x=>x.staff+'|'+x.kind);
  const matches=[],oldOnly=[],newOnly=[];
  for(const key of [...new Set([...a.keys(),...b.keys()])].sort()){
    const r=matchGroup(a.get(key)||[],b.get(key)||[],toleranceSeconds*1000);
    matches.push(...r.matches);oldOnly.push(...r.oldOnly);newOnly.push(...r.newOnly);
  }
  const o=sourceSessions(old,'Old'),n=sourceSessions(newer,'New');
  const sessions=[];
  const staffs=[...new Set([...old,...newer].map(e=>e.staff))].sort();
  for(const staff of staffs)for(const day of days){
    const k=staff+'|'+day,ov=o.totals.get(k),nv=n.totals.get(k);
    if(ov===undefined&&nv===undefined)continue;
    const uncertain=o.invalidStaff.has(staff)||n.invalidStaff.has(staff);
    sessions.push({staff,day,old:uncertain?null:ov??null,newer:uncertain?null:nv??null,delta:uncertain||ov===undefined||nv===undefined?null:nv-ov,uncertain});
  }
  const oldDays=by(old,x=>x.day),newDays=by(newer,x=>x.day),oldUn=by(oldOnly,x=>x.day),newUn=by(newOnly,x=>x.day);
  const daily=days.map(day=>({day,old:oldDays.get(day)?.length||0,newer:newDays.get(day)?.length||0,oldOnly:oldUn.get(day)?.length||0,newOnly:newUn.get(day)?.length||0}));
  return {from,to,toleranceSeconds,oldCount:old.length,newCount:newer.length,matches,oldOnly,newOnly,
    ambiguous:matches.filter(x=>x.ambiguous),crossDate:matches.filter(x=>x.old.day!==x.newer.day),
    sessionIssues:[...o.issues,...n.issues],sessions,daily,
    emptyDays:daily.filter(d=>d.old===0||d.newer===0),staffCount:staffs.length};
}
const duration=s=>s===null?'Unresolved':`${s<0?'−':''}${String(Math.floor(Math.abs(s)/3600)).padStart(2,'0')}:${String(Math.floor(Math.abs(s)%3600/60)).padStart(2,'0')}:${String(Math.abs(s)%60).padStart(2,'0')}`;
const td=v=>'<td>'+esc(v)+'</td>';
const table=(heads,rows)=>'<table><thead><tr>'+heads.map(h=>'<th>'+esc(h)+'</th>').join('')+'</tr></thead><tbody>'+rows.map(r=>'<tr>'+r.map(td).join('')+'</tr>').join('')+'</tbody></table>';
const sortEvents=(list)=>[...list].sort((a,b)=>a.staff.localeCompare(b.staff)||cmp(a,b));
export function renderReport(r){
  const m=[...r.matches].sort((a,b)=>a.old.staff.localeCompare(b.old.staff)||cmp(a.old,b.old));
  const exceptions=[...sortEvents(r.oldOnly).map(x=>['OLD ONLY',x.staff,x.kind,timeFmt.format(x.t),x.row]),...sortEvents(r.newOnly).map(x=>['NEW ONLY',x.staff,x.kind,timeFmt.format(x.t),x.row])];
  const findings=r.oldOnly.length+r.newOnly.length+r.ambiguous.length+r.crossDate.length+r.sessionIssues.length+r.emptyDays.length;
  const summary=[['Old events',r.oldCount],['New events',r.newCount],['Matched pairs',r.matches.length],['Unmatched old',r.oldOnly.length],['Unmatched new',r.newOnly.length],['Ambiguous pairs',r.ambiguous.length],['Cross-date pairs',r.crossDate.length],['Session issues',r.sessionIssues.length]];
  return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>BGM Tal-Qroqq pilot comparison</title><style>'+
  'body{font:15px system-ui;margin:0 auto;padding:24px;max-width:1100px;color:#202124;background:#fafafa}h1{font-size:26px;margin:0 0 8px}h2{font-size:19px;margin:25px 0 8px;border-bottom:2px solid #ffb400;padding-bottom:5px}.banner{padding:12px;background:#fff2ca;border-left:4px solid #ffb400}.scroll{overflow-x:auto}table{border-collapse:collapse;width:100%;margin-bottom:20px;background:white}td,th{padding:7px 10px;text-align:left;border-bottom:1px solid #ddd}th{background:#eee}small{color:#555}p{line-height:1.55}@media print{body{background:white;padding:8px}table{page-break-inside:auto}tr{break-inside:avoid}h2{break-after:avoid}}</style></head><body>'+
  '<h1>BestGymsMalta — Tal-Qroqq parallel-run comparison</h1><p>'+esc(r.from)+' to '+esc(r.to)+' (Malta dates) · Match tolerance '+esc(r.toleranceSeconds)+' seconds · '+esc(r.staffCount)+' staff references</p>'+
  '<p class="banner"><strong>Review only — old system remains authoritative.</strong> '+esc(findings?'Exceptions or coverage questions found. Inspect every discrepancy.':'No listed event exceptions detected; coverage still needs confirmation.')+' This comparison is not payroll approval or independent security/transaction verification. It cannot detect missing events from both systems.</p>'+
  '<h2>Summary</h2>'+table(['Measure','Count'],summary)+
  '<h2>Daily event counts</h2>'+table(['Date','Old','New','Old only','New only','Coverage note'],r.daily.map(d=>[d.day,d.old,d.newer,d.oldOnly,d.newOnly,d.old===0||d.newer===0?'Verify export coverage / no activity':'—']))+
  '<h2>Unmatched events</h2>'+(exceptions.length?'<div class="scroll">'+table(['Finding','Staff ref','Type','Malta time','CSV row'],exceptions)+'</div>':'<p>None.</p>')+
  '<h2>Matched events</h2><p>Positive offset means the new clock recorded later. Ambiguous and cross-date pairs require manual review.</p><div class="scroll">'+table(['Staff ref','Type','Old Malta time','New Malta time','New − old (seconds)','Review'],m.map(x=>[x.old.staff,x.old.kind,timeFmt.format(x.old.t),timeFmt.format(x.newer.t),x.deltaSec,[x.ambiguous?'Ambiguous':'',x.old.day!==x.newer.day?'Cross-date':''].filter(Boolean).join('; ')||'—']))+'</div>'+
  '<h2>Session exceptions</h2>'+(r.sessionIssues.length?table(['Source','Staff ref','Original time','CSV row','Finding'],r.sessionIssues.map(x=>[x.source,x.staff,x.raw,x.row,x.reason])):'<p>None.</p>')+
  '<h2>Observed session totals by clock-in date</h2><p>Durations use actual elapsed seconds. Cross-midnight sessions are allocated to their IN date for this report, not split for payroll. Invalid sequences suppress totals for that staff reference; a missing total is unresolved, not zero.</p><div class="scroll">'+table(['Staff ref','IN date','Old HH:MM:SS','New HH:MM:SS','New − old','Review'],r.sessions.map(x=>[x.staff,x.day,duration(x.old),duration(x.newer),duration(x.delta),x.uncertain?'Unresolved event sequence':x.delta===null?'Missing comparison':x.delta===0?'Equal observed duration':'Review difference']))+'</div>'+
  '<p><small>Generated locally from supplied pseudonymous exports. No network or database access. Check coverage, identity mapping and every exception before using any findings; retain only according to your approved procedure.</small></p></body></html>';
}
function readLocal(file,label){
  const st=fs.lstatSync(file);
  if(!st.isFile()||st.isSymbolicLink()||st.size>MAX_BYTES)throw new Error(label+': input must be a regular file no larger than 5 MB');
  const bytes=fs.readFileSync(file);
  if(bytes.length>MAX_BYTES)throw new Error(label+': input exceeds size limit');
  return new TextDecoder('utf-8',{fatal:true}).decode(bytes);
}
function main(args){
  const allowed=new Set(['--old','--new','--from','--to','--out','--tolerance-seconds']),opt={};
  if(args.length%2)throw new Error('Expected named argument / value pairs.');
  for(let i=0;i<args.length;i+=2){if(!allowed.has(args[i])||Object.hasOwn(opt,args[i]))throw new Error('Unknown or repeated argument.');opt[args[i]]=args[i+1];}
  for(const k of ['--old','--new','--from','--to','--out'])if(!opt[k])throw new Error('Usage: node reconcile.mjs --old old.csv --new new.csv --from YYYY-MM-DD --to YYYY-MM-DD --out report.html [--tolerance-seconds 120]');
  if(path.extname(opt['--out']).toLowerCase()!=='.html')throw new Error('Report output must have .html extension.');
  if(fs.realpathSync(opt['--old'])===fs.realpathSync(opt['--new']))throw new Error('Old and new inputs must be distinct files.');
  const old=parseCSV(readLocal(opt['--old'],'Old'),'Old'),newer=parseCSV(readLocal(opt['--new'],'New'),'New');
  const report=reconcile(old,newer,{from:opt['--from'],to:opt['--to'],toleranceSeconds:opt['--tolerance-seconds']===undefined?120:Number(opt['--tolerance-seconds'])});
  fs.writeFileSync(opt['--out'],renderReport(report),{encoding:'utf8',flag:'wx',mode:0o600});
  console.log(`Review report written. Old ${report.oldCount}, new ${report.newCount}, matched ${report.matches.length}, unmatched old ${report.oldOnly.length}, unmatched new ${report.newOnly.length}.`);
}
if(process.argv[1]&&pathToFileURL(path.resolve(process.argv[1])).href===import.meta.url){
  try{main(process.argv.slice(2));}
  catch(e){console.error('Comparison not completed:',e?.code?'local file operation failed: '+e.code:e.message);process.exitCode=1;}
}
