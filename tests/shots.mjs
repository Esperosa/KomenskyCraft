import { chromium } from 'playwright-core';
const b = await chromium.launch({ executablePath:'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe', args:['--enable-gpu','--ignore-gpu-blocklist'] });
const ctx = await b.newContext({viewport:{width:1366,height:820}, ignoreHTTPSErrors:true});
const jobs=[['http://127.0.0.1:8099/','admin.png',3500],['https://192.168.1.133:8443/','portal.png',5000],['https://192.168.1.133:8443/map','map.png',6000],['https://192.168.1.133:8443/display','display.png',6000],['https://192.168.1.133:8443/stats','stats.png',4000]];
for (const [u,o,w] of jobs){const p=await ctx.newPage();const errs=[];p.on('pageerror',e=>errs.push(e.message.slice(0,120)));await p.goto(u);await p.waitForTimeout(w);await p.screenshot({path:o});console.log(o,errs.join('|')||'ok');await p.close()}
await b.close();
