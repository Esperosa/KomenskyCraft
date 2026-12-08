// Snímky lobby a map (headless Edge, bez zásahu do plochy)
import { chromium } from 'playwright-core';
const base = 'https://192.168.1.133:8443', out = '../screenshots/games';
import fs from 'node:fs'; fs.mkdirSync(out, { recursive: true });
const cmd = (o) => fetch('http://127.0.0.1:8099/api/act/cmd', { method: 'POST', headers: { 'content-type': 'application/json', 'x-kc': '1' }, body: JSON.stringify(o) });
const stats = async () => (await fetch('http://127.0.0.1:8099/api/state').then(r => r.json())).stats;
const b = await chromium.launch({ executablePath: 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe', args: ['--enable-gpu', '--ignore-gpu-blocklist'] });
const ctx = await b.newContext({ viewport: { width: 1280, height: 720 }, ignoreHTTPSErrors: true });
const p = await ctx.newPage();
const name = 'Ucitel';
await p.goto(base + '/'); await p.evaluate(() => sessionStorage.setItem('kc_pw', 'heslo1234'));
await p.goto(`${base}/play/?go&name=${name}&address=192.168.1.133&port=30000&q=mid&storage=memory`);
let joined = false;
for (let i = 0; i < 50 && !joined; i++) { await p.waitForTimeout(3000); joined = (await stats()).players?.some(x => x.name === name); }
console.log('joined', joined);
await p.getByText('Got it').click({ timeout: 3000 }).catch(() => {});
const shot = async n => { await p.waitForTimeout(3500); await p.screenshot({ path: `${out}/${n}.png` }); console.log('shot', n); };
const look = async (dx, dy) => { for (let i = 0; i < 6; i++) { await p.mouse.move(640 + dx * (i + 1) * 10, 360 + dy * (i + 1) * 10); } };
await cmd({ cmd: 'time', value: 6000 });
await cmd({ cmd: 'tp', name, x: 1500.5, y: 232, z: 1510.5 }); await shot('m1-lobby');
await cmd({ cmd: 'tp', name, x: 1700.5, y: 235, z: 1470.5 }); await shot('m2-kolosseum');
await cmd({ cmd: 'tp', name, x: 1900.5, y: 232, z: 1500.5 }); await shot('m3-nebeske-ostrovy');
await cmd({ cmd: 'tp', name, x: 2100.5, y: 232, z: 1490.5 }); await shot('m4-pevnost');
await cmd({ cmd: 'tp', name, x: 1500.5, y: 232, z: 1500.5 });
fs.writeFileSync('shots_games.json', JSON.stringify({ joined }));
await b.close();
