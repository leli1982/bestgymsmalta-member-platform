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
const finance = (yearCents, monthCents) => ({
  todayCents: 0, monthCents, yearCents, previousCents: null, comparisonCurrentCents: null,
  firstReportDate: "2026-11-24", previousFrom: null, previousThrough: null, comparisonFrom: null, comparisonThrough: null,
});
const snapshot = (businessDate, financeIncluded = true, year = 34_000_000, month = 4_000_000) => ({
  environment:"test", generatedAt:businessDate+"T09:00:00Z", businessDate, financeIncluded,
  gyms:Array.from({length:10},(_,i)=>({
    id:"gym-"+i,name:"Fixture Gym "+(i+1),checkins:i,activity:Array(12).fill(1),
    finance:financeIncluded?finance(year/10,month/10):null,
  })),
});
try {
  for (let i=0;;i++) {
    try { if ((await fetch(origin+"/staff/admin/live-performance")).ok) break; } catch {}
    if (i===100 || server.exitCode!==null) throw Error("Next startup failed: "+output);
    await new Promise(resolve=>setTimeout(resolve,200));
  }
  browser = await chromium.launch({headless:true, ...(process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE?{executablePath:process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE}:{}),args:["--no-sandbox"]});
  for (const [businessDate,width,height] of [
    ["2026-12-24",1920,1080],["2026-12-24",390,844],["2026-12-31",1920,1080],["2027-01-01",1920,1080],["2027-03-15",1920,1080],
    ["2027-03-15",1280,720],["2027-03-15",900,900],["2027-03-15",390,844],["2027-03-15",320,640],["2027-03-15",844,390],
  ]) {
    const context=await browser.newContext({viewport:{width,height},timezoneId:"Europe/Malta"});
    // Fixture-only: no real APIs, accounts, or databases are used.
    await context.route("**/*",route=>{
      const url=new URL(route.request().url());
      if(url.origin!==origin) return route.abort();
      if(url.pathname==="/api/system/live-performance") {
        const isFinancial=url.searchParams.get("mode")!=="activity";
        return route.fulfill({json:businessDate==="2027-01-01"?snapshot(businessDate,isFinancial,0,0):snapshot(businessDate,isFinancial)});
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
    const yearValue=businessDate==="2027-01-01"?0:34_000_000;
    const monthValue=businessDate==="2027-01-01"?0:4_000_000;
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
      assert.match(await group.innerText(),/after January closes/);
      if(businessDate.startsWith("2026")) assert.match(await group.innerText(),/2027 forecast/);
    } else {
      assert.ok(averageText.includes(currency(15_000_000)));
      assert.ok(annualText.includes(currency(180_000_000)));
    }
    for(const label of [average,annual]) {
      const fits=await label.locator("..").evaluate(cell=>cell.lastElementChild.scrollWidth<=cell.lastElementChild.clientWidth+1);
      assert.ok(fits,"forecast amount must fit "+width+"px viewport");
    }
    if(width<=767||height<=540) {
      const first=page.getByRole("heading",{name:"Fixture Gym 1",exact:true});
      const last=page.getByRole("heading",{name:"Fixture Gym 10",exact:true});
      await last.scrollIntoViewIfNeeded();
      assert.ok(await last.isVisible(),"last gym remains reachable on a phone");
      const lastCard=last.locator("..");
      const year=Number(businessDate.slice(0,4));
      for(const label of ["TODAY","THIS MONTH","VISITS",year+" YTD",(year-1)+" YTD*","CHECK-IN ACTIVITY","NOW"]) {
        assert.equal(await lastCard.getByText(label,{exact:true}).count(),1,"mobile retains "+label);
      }
      assert.ok(await lastCard.evaluate(el=>el.scrollHeight<=el.clientHeight+1 && el.scrollWidth<=el.clientWidth+1),"last card has no clipped content");
      assert.ok(await first.locator("..").evaluate(el=>el.scrollHeight<=el.clientHeight+1 && el.scrollWidth<=el.clientWidth+1),"first card has no clipped content");
      const footer=page.locator("footer").filter({hasText:"Prior-year available records"});
      await footer.scrollIntoViewIfNeeded();
      assert.ok(await footer.isVisible(),"comparison footnote remains reachable");
    }
    assert.deepEqual(errors,[]);
    console.log("PASS",businessDate,width+"x"+height);
    await context.close();
  }
} finally {
  if(browser) await browser.close();
  server.kill();
}
