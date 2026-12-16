"use client";

import { useEffect, useRef, useState } from "react";
type Finance={todayCents:number;monthCents:number;yearCents:number;previousCents:number|null;comparisonCurrentCents:number|null;firstReportDate:string|null;previousFrom:string|null;previousThrough:string|null;comparisonFrom:string|null;comparisonThrough:string|null};
type Gym={id:string;name:string;checkins:number;activity:number[];finance:Finance|null};
type Snapshot={environment:"production"|"test";generatedAt:string;businessDate:string;financeIncluded:boolean;gyms:Gym[]};
const endpoint="/api/system/live-performance";
const eur=new Intl.NumberFormat("en-MT",{style:"currency",currency:"EUR",minimumFractionDigits:2,maximumFractionDigits:2});
const money=(c:number|null|undefined)=>c==null?"—":eur.format(c/100);
const date=(v:string)=>v.split("-").reverse().join("/");
const time=(v:string)=>new Intl.DateTimeFormat("en-MT",{timeZone:"Europe/Malta",hour:"2-digit",minute:"2-digit",second:"2-digit",hourCycle:"h23"}).format(new Date(v));

// Score balanced layouts by usable tile dimensions, never by fixed aspect ratio.
function layout(n:number,w:number,h:number){
 if(!n)return [];
 let best:number[]=[n],bestScore=-Infinity;
 for(let r=1;r<=n;r++){
  const low=Math.floor(n/r),extra=n%r;
  const rows=Array.from({length:r},(_,i)=>low+(i<extra?1:0));
  const cw=w/Math.max(...rows),ch=h/r;
  const score=Math.min(cw/255,ch/250)-Math.abs(Math.log((cw/ch)/1.05))*.11-(extra?0.035:0);
  if(score>bestScore){bestScore=score;best=rows;}
 }
 return best;
}
function Graph({values}:{values:number[]}){
 const max=Math.max(1,...values);
 const pts=values.map((v,i)=>[i*300/Math.max(1,values.length-1),46-40*v/max]);
 const line=pts.map(([x,y])=>x+","+y).join(" ");
 const area="0,48 "+line+" 300,48";
 const end=pts[pts.length-1]||[300,46];
 return <svg viewBox="0 0 300 50" preserveAspectRatio="none" style={{width:"100%",height:"100%",minHeight:0,overflow:"visible"}} role="img" aria-label="Successful check-ins over the last hour, in five-minute intervals">
  {[10,26,42].map(y=><line key={y} x1="0" x2="300" y1={y} y2={y} stroke="#303b36" strokeDasharray="3 5" vectorEffect="non-scaling-stroke"/>)}
  <polygon points={area} fill="#29d98a" opacity=".10"/>
  <polyline points={line} fill="none" stroke="#39d98a" strokeWidth="1.7" strokeLinejoin="round" strokeLinecap="round" vectorEffect="non-scaling-stroke"/>
  <circle cx={end[0]} cy={end[1]} r="2" fill="#39d98a"/>
 </svg>;
}
export default function PerformanceMonitor(){
 const [snapshot,setSnapshot]=useState<Snapshot|null>(null);
 const [status,setStatus]=useState<"loading"|"live"|"stale"|"denied">("loading");
 const [full,setFull]=useState(false);
 const [size,setSize]=useState({w:1200,h:650});
 const root=useRef<HTMLElement>(null),grid=useRef<HTMLDivElement>(null);
 useEffect(()=>{
  let stopped=false;let timer:ReturnType<typeof setTimeout>;let ctl:AbortController|null=null;
  let previous:Snapshot|null=null;let financeAt=0;let denied=false;
  async function refresh(){
   if(stopped||denied)return;
   const now=Date.now();
   const local=new Intl.DateTimeFormat("en-CA",{timeZone:"Europe/Malta",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date());
   const financial=!previous||now-financeAt>=30000||previous.businessDate!==local;
   ctl=new AbortController();
   const timeout=setTimeout(()=>ctl?.abort(),8000);
   try{
    const r=await fetch(endpoint+(financial?"":"?mode=activity"),{cache:"no-store",signal:ctl.signal});
    if(r.status===401||r.status===403){denied=true;previous=null;if(!stopped){setSnapshot(null);setStatus("denied");}return;}
    if(!r.ok)throw Error();
    const next:Snapshot=await r.json();
    if(!Array.isArray(next.gyms)||next.financeIncluded!==financial||!(next.environment==="production"||next.environment==="test"))throw Error();
    if(financial){financeAt=Date.now();previous=next;}
    else {
     const old=new Map(previous?.gyms.map(g=>[g.id,g.finance]));
     if(previous?.businessDate!==next.businessDate||next.gyms.some(g=>!old.has(g.id))){financeAt=0;}
     previous={...next,gyms:next.gyms.map(g=>({...g,finance:old.get(g.id)??null}))};
    }
    if(!stopped){setSnapshot(previous);setStatus("live");}
   }catch{if(!stopped)setStatus("stale");}
   finally{clearTimeout(timeout);if(!stopped&&!denied)timer=setTimeout(refresh,10000);}
  }
  void refresh();
  return()=>{stopped=true;clearTimeout(timer);ctl?.abort();};
 },[]);
 useEffect(()=>{
  const el=grid.current;if(!el)return;
  const obs=new ResizeObserver(([e])=>setSize({w:e.contentRect.width,h:e.contentRect.height}));
  obs.observe(el);return()=>obs.disconnect();
 },[snapshot!==null]);
 useEffect(()=>{
  const update=()=>setFull(Boolean(document.fullscreenElement));
  document.addEventListener("fullscreenchange",update);return()=>document.removeEventListener("fullscreenchange",update);
 },[]);
 const gyms=snapshot?.gyms??[];
 const rows=layout(gyms.length,size.w,size.h);
 const allFinance=gyms.length>0&&gyms.every(g=>g.finance!==null);
 const sum=(key:"todayCents"|"monthCents"|"yearCents")=>allFinance?gyms.reduce((v,g)=>v+(g.finance?.[key]??0),0):null;
 let offset=0;
 const years=Number(snapshot?.businessDate.slice(0,4)||new Date().getFullYear());
 const cols=Math.max(1,...rows);
 const tileW=size.w/cols,tileH=size.h/Math.max(1,rows.length);
 const fs=Math.max(10,Math.min(tileW/18,tileH/17,32));
 return <main ref={root} style={{position:"fixed",inset:0,zIndex:1000,background:"#0b0c0e",color:"#f7f7f8",display:"flex",flexDirection:"column",gap:"clamp(4px,0.65vw,14px)",padding:"clamp(6px,0.7vw,18px)",fontFamily:"Arial,Helvetica,sans-serif",fontVariantNumeric:"tabular-nums",overflow:"hidden"}}>
  <header style={{display:"flex",alignItems:"center",justifyContent:"space-between",gap:8,flexWrap:"wrap",flexShrink:0}}>
   <div><div style={{fontWeight:900,color:"#ffb400",fontSize:"clamp(12px,1.3vw,30px)",letterSpacing:".07em"}}>BGM | LIVE PERFORMANCE</div>
    <div style={{fontSize:"clamp(9px,.8vw,16px)",color:"#a1a1aa"}}>{snapshot?.environment==="test"?"TEST PREVIEW · ":""}Gross income incl. reimbursements · {snapshot?date(snapshot.businessDate):"—"} · {gyms.length} active gyms</div></div>
   <div style={{display:"flex",alignItems:"center",gap:12,fontSize:"clamp(10px,.8vw,18px)"}}>
    <span style={{color:status==="live"?"#39d98a":status==="stale"?"#ffb400":"#a1a1aa"}}>● {status==="live"?"LIVE":status==="stale"?"STALE / RECONNECTING":status==="denied"?"ACCESS DENIED":"CONNECTING"} {snapshot?time(snapshot.generatedAt):""}</span>
    <button onClick={()=>{if(document.fullscreenElement)void document.exitFullscreen().catch(()=>{});else void root.current?.requestFullscreen().catch(()=>{});}} style={{border:"1px solid #444",borderRadius:5,padding:"5px 9px",color:"#ffb400",background:"#191a1d"}}>{full?"Exit full screen":"Full screen"}</button>
    <a href="/staff/admin" style={{color:"#a1a1aa"}}>Exit</a>
   </div>
  </header>
  {status==="denied"?<p style={{margin:"auto"}}>Super Admin login required. <a href="/staff" style={{color:"#ffb400"}}>Return to Staff Portal</a></p>:!snapshot?<p style={{margin:"auto"}}>{status==="stale"?"Connection unavailable. Reconnecting…":"Loading monitor…"}</p>:<>
   <section aria-label="Group overview" style={{background:"#FFB400",border:"1px solid #e6a200",borderRadius:8,padding:"clamp(7px,.8vw,20px) clamp(9px,1.1vw,28px)",display:"flex",flexDirection:"column",gap:"clamp(5px,.45vw,12px)",flexShrink:0,boxShadow:"0 3px 12px #0005",marginBottom:"clamp(2px,.3vh,8px)"}}>
    <div style={{display:"flex",alignItems:"center",justifyContent:"space-between",gap:8}}>
     <h2 style={{margin:0,color:"#171717",fontSize:"clamp(10px,.95vw,22px)",fontWeight:900,letterSpacing:".12em",lineHeight:1.15}}>GROUP OVERVIEW</h2>
     <span style={{color:"#493400",fontSize:"clamp(9px,.7vw,16px)",whiteSpace:"nowrap"}}>ALL {gyms.length} ACTIVE GYMS</span>
    </div>
    <div style={{display:"grid",gridTemplateColumns:size.w<560?"repeat(2,minmax(0,1fr))":"repeat(4,minmax(0,1fr))",gap:"clamp(5px,.8vw,20px)"}}>
     {[[ "TODAY",money(sum("todayCents"))],["THIS MONTH",money(sum("monthCents"))],["THIS YEAR",money(sum("yearCents"))],["CHECK-INS TODAY",String(gyms.reduce((s,g)=>s+g.checkins,0))]].map(([label,value],i)=><div key={label} style={{minWidth:0,borderLeft:i% (size.w<560?2:4)===0?"none":"1px solid #17171735",paddingLeft:i% (size.w<560?2:4)===0?0:"clamp(6px,.8vw,20px)"}}><div style={{color:"#493400",fontSize:"clamp(9px,.8vw,18px)",fontWeight:700,letterSpacing:".045em"}}>{label}</div><div style={{color:i===3?"#123d24":"#171717",fontSize:"clamp(12px,1.9vw,44px)",fontWeight:850,whiteSpace:"nowrap",letterSpacing:"-.035em",lineHeight:1.15}}>{value}</div></div>)}
    </div>
   </section>
   <div ref={grid} style={{flex:1,minHeight:0,display:"flex",flexDirection:"column",gap:"clamp(4px,.5vw,10px)"}}>
    {!gyms.length&&<p style={{margin:"auto"}}>No active gyms.</p>}
    {rows.map((n,r)=>{
     const items=gyms.slice(offset,offset+n);offset+=n;
     return <div key={r} style={{display:"grid",gridTemplateColumns:"repeat("+n+",minmax(0,1fr))",gap:"clamp(4px,.5vw,10px)",flex:1,minHeight:0}}>
      {items.map(g=>{
       const f=g.finance,prior=f?.previousCents,comp=f?.comparisonCurrentCents;
       const change=prior!=null&&prior>0&&comp!=null?100*(comp-prior)/prior:null;
       return <section key={g.id} style={{background:"#191b1f",border:"1px solid #2e3035",borderRadius:7,minWidth:0,minHeight:0,padding:"clamp(5px,.65vw,16px)",display:"flex",flexDirection:"column",gap:Math.max(2,fs*.23),fontSize:fs,overflow:"hidden"}}>
        <h2 style={{color:"#ffb400",fontWeight:900,fontSize:fs*1.04,margin:0,lineHeight:1.05,textTransform:"uppercase",overflowWrap:"anywhere"}}>{g.name}</h2>
        <div style={{fontSize:fs*.72,color:"#a1a1aa",lineHeight:1}}>TODAY</div>
        <div style={{fontSize:fs*2.00,fontWeight:900,letterSpacing:"-.045em",whiteSpace:"nowrap",lineHeight:1.08}}>{money(f?.todayCents)}</div>
        <div style={{display:"flex",justifyContent:"space-between",alignItems:"baseline",gap:3}}><div><div style={{color:"#a1a1aa",fontSize:fs*.68}}>THIS MONTH</div><strong style={{fontSize:fs*1.03,whiteSpace:"nowrap"}}>{money(f?.monthCents)}</strong></div><div style={{textAlign:"right"}}><div style={{color:"#a1a1aa",fontSize:fs*.68}}>VISITS</div><strong style={{color:"#39d98a",fontSize:fs*1.15}}>{g.checkins}</strong></div></div>
        <div style={{display:"grid",gridTemplateColumns:"1fr 1fr",gap:4,borderTop:"1px solid #35373b",paddingTop:fs*.25}}>
         <div style={{minWidth:0}}><div style={{color:"#ffb400",fontSize:fs*.68}}>{years} YTD</div><strong style={{fontSize:fs*.88,whiteSpace:"nowrap"}}>{money(f?.yearCents)}</strong></div>
         <div style={{minWidth:0}}><div style={{color:"#a1a1aa",fontSize:fs*.68}}>{years-1} YTD*</div><strong style={{fontSize:fs*.88,whiteSpace:"nowrap"}}>{prior==null?"N/A":money(prior)}</strong></div>
        </div>
        {change!=null&&<div title={f?.comparisonFrom+" – "+f?.comparisonThrough+" vs "+f?.previousFrom+" – "+f?.previousThrough} style={{fontSize:fs*.66,color:change>=0?"#39d98a":"#ff8b8b"}}>{change>=0?"+":""}{change.toFixed(1)}% matched dates</div>}
        <div style={{display:"flex",justifyContent:"space-between",fontSize:fs*.65,color:"#a1a1aa",marginTop:"auto"}}><span>CHECK-IN ACTIVITY</span><span style={{color:"#39d98a"}}>{g.activity[g.activity.length-1]??0} / 5 min</span></div>
        <div style={{flex:1,minHeight:10}}><Graph values={g.activity}/></div>
        <div style={{display:"flex",justifyContent:"space-between",color:"#85858d",fontSize:fs*.60}}><span>−60 min</span><span>NOW</span></div>
       </section>;
      })}
     </div>;
    })}
   </div>
   <footer style={{color:"#a1a1aa",fontSize:"clamp(8px,.65vw,14px)",flexShrink:0}}>* Prior-year available records through yesterday's equivalent date; growth uses matching completed dates. {snapshot.environment==="test"?" TEST figures are not production financial records.":""}</footer>
  </>}
 </main>;
}
