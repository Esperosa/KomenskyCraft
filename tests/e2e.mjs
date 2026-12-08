import { chromium } from 'playwright-core';
const b = await chromium.launch({ executablePath:'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe', args:['--enable-gpu','--ignore-gpu-blocklist'] });
const ctx = await b.newContext({viewport:{width:1280,height:720}, ignoreHTTPSErrors:true});
const p = await ctx.newPage();
await p.goto('https://192.168.1.133:8443/'); await p.waitForTimeout(3000);
await p.fill('#nick','Tester'); await p.fill('#pw','heslo1234'); await p.click('#go');
await p.waitForTimeout(80000);
await p.screenshot({path:'e2e_game.png'});
await b.close();
