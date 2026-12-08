// Jeden bot (headless Chromium v Dockeru, softwarové WebGL) – snímky hry. node gameplay_docker.mjs <https-base> <ip> <out>
import { chromium } from 'playwright-core';
const [base, ip, out] = process.argv.slice(2);
const b = await chromium.launch({ executablePath: 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe', args: ['--enable-gpu', '--ignore-gpu-blocklist', '--disable-background-timer-throttling', '--disable-renderer-backgrounding'] });
const ctx = await b.newContext({ viewport: { width: 1280, height: 720 }, ignoreHTTPSErrors: true });
const p = await ctx.newPage();
p.on('console', m => { const t = m.text(); if (/error|exited|denied/i.test(t)) console.log('CONSOLE', t.slice(0, 160)); });
await p.goto(base + '/'); console.log('isolated', await p.evaluate(() => window.crossOriginIsolated));
await p.evaluate(() => sessionStorage.setItem('kc_pw', 'heslo1234'));
const name = 'Test' + (Date.now() % 10000);
await p.goto(`${base}/play/?go&name=${name}&address=${ip}&port=30000&q=low&storage=memory&debug`);
const shot = async n => { await p.screenshot({ path: `${out}/${n}.png` }); console.log('shot', n); };
await p.waitForTimeout(25000); await shot('g01-loading');
await p.waitForTimeout(50000); await shot('g02-joined');
await p.mouse.click(640, 360).catch(() => {});
for (const k of ['w']) { await p.keyboard.down(k); await p.waitForTimeout(4000); await p.keyboard.up(k); }
await shot('g03-walk');
await p.keyboard.press('i'); await p.waitForTimeout(2000); await shot('g04-inventory'); await p.keyboard.press('Escape'); await p.waitForTimeout(500);
await p.keyboard.press('t'); await p.keyboard.type('/ukoly'); await p.keyboard.press('Enter'); await p.waitForTimeout(2500); await shot('g05-quests');
await b.close();
