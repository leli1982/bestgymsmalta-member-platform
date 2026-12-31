import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { chromium } from "playwright";

const origin = "http://127.0.0.1:3128";
const server = spawn(process.execPath, ["node_modules/next/dist/bin/next", "start", "-p", "3128", "-H", "127.0.0.1"], {
  stdio: ["ignore", "pipe", "pipe"],
  env: { ...process.env, NEXT_TELEMETRY_DISABLED: "1" },
});
let output = "", browser;
for (const stream of [server.stdout, server.stderr]) stream.on("data", data => { output = (output + data).slice(-4000); });
const currency = cents => new Intl.NumberFormat("en-MT", {style:"currency",currency:"EUR",minimumFractionDigits:2,maximumFractionDigits:2}).format(cents/100);
const finance = (yearCents, monthCents, todayCents) => ({
  todayCents, monthCents, yearCents, previousCents: 24123456, comparisonCurrentCents: 27000000,
  firstReportDate: "2026-11-24", previousFrom: null, previousThrough: null, comparisonFrom: null, comparisonThrough: null,
});
const gymNames=["Birkirkara Fitness","Birzebbuga Fitness","BUILD Fitness","Kirkop Fitness","Marsa Fitness","Marsascala Fitness","Neptunes Fitness","Pembroke Fitness","Sliema Fitness","Tal-Qroqq Fitness","Mosta Fitness","Additional Gym"] ;
const snapshot = (businessDate, financeIncluded = true, year = 34_000_000, month = 4_000_000, count=10, today=1_234_560) => ({
  environment:"test", generatedAt:businessDate+"T09:00:00Z", businessDate, financeIncluded,
  gyms:Array.from({length:count},(_,i)=>({
    id:"gym-"+i,name:gymNames[i],checkins:100+i,activity:[1,3,2,0,3,4,0,6,2,3,2,5],
    finance:financeIncluded?finance(i===0?year-(count-1)*Math.floor(year/count):Math.floor(year/count),i===0?month-(count-1)*Math.floor(month/count):Math.floor(month/count),i===0?today-(count-1)*Math.floor(today/count):Math.floor(today/count)):null,
  })),
});
try {
  for (let i=0;;i++) {
    try { if ((await fetch(origin+"/staff/admin/live-performance")).ok) break; } catch {}
    if (i===100 || server.exitCode!==null) throw Error("Next startup failed: "+output);
    await new Promise(resolve=>setTimeout(resolve,200));
  }
  browser = await chromium.launch({headless:true, ...(process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE?{executablePath:process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE}:{}),args:["--no-sandbox"]});
  for (const [businessDate,width,height,count=10] of [
    ["2026-12-24",1920,1080],["2026-12-24",390,844],["2026-12-31",1920,1080],["2027-01-01",1920,1080],["2027-01-02",1920,1080],["2027-01-02",390,844],["2027-03-15",1920,1080],
    ["2027-03-15",1280,720],["2027-03-15",900,900],["2027-03-15",390,844],["2027-03-15",320,640],["2027-03-15",844,390],["2027-03-15",320,568],["2027-03-15",640,320],["2027-03-15",430,932,11],["2027-03-15",390,844,7],["2027-03-15",390,700,12],
  ]) {
    const yearValue=businessDate==="2027-01-01"?0:businessDate==="2027-01-02"?1_500_000:34_000_000;
    const monthValue=businessDate==="2027-01-01"?0:businessDate==="2027-01-02"?1_500_000:4_000_000;
    const todayValue=businessDate==="2027-01-01"?0:businessDate==="2027-01-02"?500_000:1_234_560;
    const context=await browser.newContext({viewport:{width,height},timezoneId:"Europe/Malta",...(width<=767||height<=540?{isMobile:true,hasTouch:true,deviceScaleFactor:1}:{})});
    // Fixture-only: no real APIs, accounts, or databases are used.
    await context.route("**/*",route=>{
      const url=new URL(route.request().url());
      if(url.origin!==origin) return route.abort();
      if(url.pathname==="/api/system/live-performance") {
        const isFinancial=url.searchParams.get("mode")!=="activity";
        return route.fulfill({json:snapshot(businessDate,isFinancial,yearValue,monthValue,count,todayValue)});
      }
      if(url.pathname.startsWith("/api/")) return route.fulfill({json:{}});
      return route.continue();
    });
    const page=await context.newPage(),errors=[];
    page.on("pageerror",error=>errors.push(error.message));
    await page.goto(origin+"/staff/admin/live-performance");
    const group=page.getByRole("region",{name:"Group overview"});
    await group.waitFor({state:"visible"});
    for(const label of ["TODAY","THIS MONTH","THIS YEAR","CHECK-INS TODAY"]) assert.equal(await group.getByText(label,{exact:true}).count(),1);
    assert.ok((await group.getByText("THIS YEAR",{exact:true}).locator("..").innerText()).includes(currency(yearValue)), "existing YTD figure retained");
    assert.ok((await group.getByText("THIS MONTH",{exact:true}).locator("..").innerText()).includes(currency(monthValue)), "existing month figure retained");
    const average=group.getByText("AVERAGE PER MONTH",{exact:true});
    const annual=group.getByText("EXPECTED ANNUAL TURNOVER",{exact:true});
    assert.equal(await average.count(),1);
    assert.equal(await annual.count(),1);
    const averageText=await average.locator("..").innerText();
    const annualText=await annual.locator("..").innerText();
    if(businessDate.startsWith("2026")||businessDate==="2027-01-01") {
      assert.match(averageText,/—/);assert.match(annualText,/—/);
      assert.match(await group.innerText(),businessDate.startsWith("2026")?/2027 forecast available from 2 January/:/after today closes/);
    } else if (businessDate==="2027-01-02") {
      assert.ok(averageText.includes(currency(365_000_000/12)));
      assert.ok(annualText.includes(currency(365_000_000)));
      assert.match(await group.innerText(),/1 completed calendar day · annualised/);
    } else {
      // 73 elapsed days; 365/73=5. Exclude €12,345.60 of open-day turnover.
      assert.ok(averageText.includes(currency(163_827_200/12)));
      assert.ok(annualText.includes(currency(163_827_200)));
      assert.match(await group.innerText(),/73 completed calendar days · annualised/);
    }
    for(const label of [average,annual]) {
      const fits=await label.locator("..").evaluate(cell=>cell.lastElementChild.scrollWidth<=cell.lastElementChild.clientWidth+1);
      assert.ok(fits,"forecast amount must fit "+width+"px viewport");
    }
    const assertAllOnScreen=async()=>{
      const cards=page.locator("[data-gym-id]");
      assert.equal(await cards.count(),count);
      // ResizeObserver must have applied the measured viewport grid, not just the initial layout.
      await page.waitForTimeout(150);
      const bounds=await page.evaluate(()=>{
        const main=document.querySelector('main[style*="100dvh"]')||document.querySelector('[data-gym-id]').closest('main');
        const footer=main.querySelector('footer');
        const group=main.querySelector('[aria-label="Group overview"]');
        const elements=[main,group,footer,...main.querySelectorAll('[data-gym-id]')];
        const outside=[];
        for(const el of elements){
          const box=el.getBoundingClientRect();
          if(box.left<-.5||box.top<-.5||box.right>innerWidth+.5||box.bottom>innerHeight+.5||box.width<=0||box.height<=0) outside.push({name:el.innerText?.slice(0,32),box:box.toJSON()});
          if(el.scrollWidth>el.clientWidth+1 || el.scrollHeight>el.clientHeight+1) outside.push({name:el.innerText?.slice(0,32),client:[el.clientWidth,el.clientHeight],scroll:[el.scrollWidth,el.scrollHeight]});
          if(el.matches('[data-gym-id]')) {
            for(const child of el.querySelectorAll('h2,strong,svg')) {
              const b=child.getBoundingClientRect();
              if(b.left<box.left-.5||b.right>box.right+.5||b.top<box.top-.5||b.bottom>box.bottom+.5||b.width<=0||b.height<=0||child.scrollWidth>child.clientWidth+1) outside.push({name:el.querySelector('h2').textContent,child:child.textContent,box:box.toJSON(),actual:b.toJSON()});
            }
          }
        }
        return outside;
      });
      assert.deepEqual(bounds,[],"all gym cards, charts, group metrics and footnote fit the viewport");
      const year=Number(businessDate.slice(0,4));
      for(const card of await cards.all()) {
        for(const label of ["TODAY","THIS MONTH","VISITS",year+" YTD",(year-1)+" YTD*","CHECK-IN ACTIVITY","NOW"]) assert.equal(await card.getByText(label,{exact:true}).count(),1,"retains "+label);
        assert.equal(await card.getByRole("img",{name:/Successful check-ins/}).count(),1);
        assert.match(await card.innerText(),/matched dates/);
      }
    };
    await assertAllOnScreen();
    if(width===390&&height===844&&count===10&&businessDate==="2027-03-15") {
      if(process.env.SCREENSHOT_DIR) await page.screenshot({path:process.env.SCREENSHOT_DIR+"/portrait.png"});
      await page.setViewportSize({width:844,height:390});
      await assertAllOnScreen();
      if(process.env.SCREENSHOT_DIR) await page.screenshot({path:process.env.SCREENSHOT_DIR+"/landscape.png"});
      await page.setViewportSize({width:1920,height:1080});
      await assertAllOnScreen();
      if(process.env.SCREENSHOT_DIR) await page.screenshot({path:process.env.SCREENSHOT_DIR+"/desktop.png"});
    }
    assert.deepEqual(errors,[]);
    console.log("PASS",businessDate,width+"x"+height);
    await context.close();
  }
} finally {
  if(browser) await browser.close();
  server.kill();
}
