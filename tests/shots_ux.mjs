// Snímky UI ve více velikostech (headless, bez zásahu do plochy). Použití: node shots_ux.mjs <baseUrl> <out> [pages]
import { chromium } from 'playwright';
const base = process.argv[2], out = process.argv[3], only = process.argv[4]?.split(',');
const VPS = { phone: [390, 844], tablet: [820, 1180], laptop: [1366, 768], board: [1920, 1080] };
const PAGES = { portal: '/', map: '/map', stats: '/stats', help: '/help', display: '/display?mode=combined', displaygame: '/display?mode=game', ranking: '/display?mode=ranking', start: '/' };
const b = await chromium.launch(process.env.EDGE ? { executablePath: process.env.EDGE } : {});
let problems = [];
for (const [pn, path] of Object.entries(PAGES)) {
  if (only && !only.includes(pn)) continue;
  for (const [vn, [w, h]] of Object.entries(VPS)) for (const theme of ['light', 'dark']) {
    if (theme === 'dark' && !['phone', 'laptop'].includes(vn)) continue;
    const ctx = await b.newContext({ viewport: { width: w, height: h }, ignoreHTTPSErrors: true, colorScheme: theme, deviceScaleFactor: vn === 'phone' ? 2 : 1, hasTouch: vn === 'phone' || vn === 'tablet' });
    const p = await ctx.newPage();
    const errs = []; p.on('pageerror', e => errs.push(String(e))); p.on('console', m => m.type() === 'error' && !/favicon|404/.test(m.text()) && errs.push(m.text()));
    const url = (pn === 'start' ? base.replace('https://', 'http://').replace(/:\d+$/, ':8080') : base) + path;
    await p.goto(url, { waitUntil: 'networkidle', timeout: 30000 }).catch(e => errs.push('goto ' + e));
    await p.waitForTimeout(1800);
    const ov = await p.evaluate(() => ({ sw: document.documentElement.scrollWidth, cw: document.documentElement.clientWidth }));
    if (ov.sw > ov.cw + 1) problems.push(`${pn}/${vn}/${theme}: vodorovný přesah ${ov.sw}>${ov.cw}`);
    if (errs.length) problems.push(`${pn}/${vn}/${theme}: ${errs.slice(0, 2).join(' | ')}`);
    await p.screenshot({ path: `${out}/${pn}-${vn}-${theme}.png`, fullPage: pn !== 'display' });
    await ctx.close();
  }
}
await b.close();
console.log(problems.length ? 'PROBLÉMY:\n' + problems.join('\n') : 'bez přesahů a chyb');
