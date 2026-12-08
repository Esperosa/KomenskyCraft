// Snímky administrace ve více velikostech (headless Edge, bez okna). Admin naslouchá jen na 127.0.0.1.
import { chromium } from 'playwright-core';
const out = '../screenshots/ux';
const VPS = { phone: [390, 844], tablet: [820, 1180], laptop: [1366, 768] };
const PANELS = ['games', 'overview', 'worlds', 'players', 'monitor', 'net', 'backup', 'settings'];
const b = await chromium.launch({ executablePath: 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe' });
const problems = [];
// průvodce prvním spuštěním (pokud ještě není hotový)
const st0 = await (await fetch('http://127.0.0.1:8099/api/state')).json();
if (!st0.setup_done) {
  for (const [vn, [w, h]] of Object.entries(VPS)) {
    const c = await b.newContext({ viewport: { width: w, height: h }, deviceScaleFactor: vn === 'phone' ? 2 : 1 });
    const pg = await c.newPage(); await pg.goto('http://127.0.0.1:8099/'); await pg.waitForTimeout(1500);
    await pg.screenshot({ path: `${out}/wizard-${vn}.png` });
    const ov = await pg.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
    if (ov > 1) problems.push(`wizard/${vn}: přesah ${ov}`);
    await c.close();
  }
  await fetch('http://127.0.0.1:8099/api/act/settings', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ ...st0.settings, setup_done: true }) });
}
for (const [vn, [w, h]] of Object.entries(VPS)) {
  const ctx = await b.newContext({ viewport: { width: w, height: h }, deviceScaleFactor: vn === 'phone' ? 2 : 1, hasTouch: vn !== 'laptop' });
  const p = await ctx.newPage(); const errs = [];
  p.on('pageerror', e => errs.push(String(e)));
  for (const pn of PANELS) {
    await p.goto('http://127.0.0.1:8099/'); await p.evaluate(k => localStorage.setItem('kc_panel', k), pn); await p.reload({ waitUntil: 'networkidle' });
    await p.waitForTimeout(1200);
    const m = await p.evaluate(() => { const mn = document.getElementById('main'); return { sw: document.documentElement.scrollWidth, cw: document.documentElement.clientWidth, mw: mn.scrollWidth, mc: mn.clientWidth }; });
    if (m.sw > m.cw + 1 || m.mw > m.mc + 1) problems.push(`admin/${pn}/${vn}: přesah ${JSON.stringify(m)}`);
    await p.screenshot({ path: `${out}/admin-${pn}-${vn}.png` });
  }
  if (vn !== 'laptop') { await p.click('#mb'); await p.waitForTimeout(400); await p.screenshot({ path: `${out}/admin-menu-${vn}.png` }); }
  if (errs.length) problems.push(`${vn}: ${errs.slice(0, 2).join(' | ')}`);
  await ctx.close();
}
await b.close();
console.log(problems.length ? 'PROBLÉMY:\n' + problems.join('\n') : 'admin: bez přesahů a chyb');
