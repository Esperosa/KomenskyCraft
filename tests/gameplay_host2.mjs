// Scénář hry: jeden headless prohlížeč (bez okna, bez zásahu do myši uživatele). Snímky + ověření stavu přes admin API.
import { chromium } from 'playwright-core';
import fs from 'node:fs';
const base = 'https://192.168.1.133:8443', out = '../screenshots/gameplay';
const cmd = (o) => fetch('http://127.0.0.1:8099/api/act/cmd', { method: 'POST', headers: { 'content-type': 'application/json', 'x-kc': '1' }, body: JSON.stringify(o) });
const stats = async () => (await fetch('http://127.0.0.1:8099/api/state').then(r => r.json())).stats;
const b = await chromium.launch({ executablePath: 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe', args: ['--enable-gpu', '--ignore-gpu-blocklist'] });
const ctx = await b.newContext({ viewport: { width: 1280, height: 720 }, ignoreHTTPSErrors: true });
const p = await ctx.newPage();
const name = 'Zak' + (Date.now() % 1000);
await p.goto(base + '/'); await p.evaluate(() => sessionStorage.setItem('kc_pw', 'heslo1234'));
await cmd({ cmd: 'time', value: 6000 });
await p.goto(`${base}/play/?go&name=${name}&address=192.168.1.133&port=30000&q=mid&storage=memory&debug`);
const shot = async n => { await p.screenshot({ path: `${out}/${n}.png` }); console.log('shot', n); };
let joined = false;
for (let i = 0; i < 40 && !joined; i++) { await p.waitForTimeout(3000); joined = (await stats()).players?.some(x => x.name === name); }
console.log('joined', joined);
await p.getByText('Got it').click({ timeout: 3000 }).catch(() => {});
await p.waitForTimeout(3000);
await cmd({ cmd: 'tp_spawn', name }); await cmd({ cmd: 'time', value: 6000 });
await p.waitForTimeout(4000);
await p.getByText('Oživit').click({ timeout: 2000 }).catch(() => {});
await p.mouse.click(640, 360).catch(() => {});
await shot('h01-spawn');
await p.keyboard.down('w'); await p.waitForTimeout(3500); await p.keyboard.up('w'); await shot('h02-walk');
await p.keyboard.press('e'); await p.waitForTimeout(1500); await shot('h03-inventory'); await p.keyboard.press('Escape'); await p.waitForTimeout(600);
await cmd({ cmd: 'give', name, item: 'mcl_core:diamond 5' });
await p.keyboard.press('t'); await p.keyboard.type('/ukoly'); await p.keyboard.press('Enter'); await p.waitForTimeout(2500); await shot('h04-quests-chat');
// těžba: přibližně 20 s držení levého tlačítka při pohledu na zem
await p.mouse.move(640, 500); await p.mouse.down(); await p.waitForTimeout(6000); await p.mouse.up();
await shot('h05-digging');
const s = await stats(); const me = (s.board || []).find(x => x.name === name) || {};
console.log('STATS', JSON.stringify({ online: s.online, me }));
fs.writeFileSync('gameplay_host2.json', JSON.stringify({ joined, me, online: s.online }, null, 1));
await b.close();
