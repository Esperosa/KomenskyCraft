// Ověření UI v1.4 proti mock serveru (headless Edge, žádná okna na ploše, žádný herní server).
// node ui_v14_shots.mjs shots   -> screenshots/v14/*.png + kontrola konzole a přesahů
// node ui_v14_shots.mjs mem     -> měření paměti (60 hráčů, 1500 itemů, 3000 dlaždic)
import { chromium } from 'playwright';
import fs from 'node:fs';
const mode = process.argv[2] || 'shots';
if (mode === 'mem') { process.env.MOCK_PLAYERS = '60'; process.env.MOCK_ITEMS = '1500'; process.env.MOCK_TILES = '3000'; }
else { process.env.MOCK_PLAYERS = process.env.MOCK_PLAYERS || '24'; }
const { startMock } = await import('./ui_mock_server.mjs');
const { srv, port } = await startMock(0);
const base = `http://127.0.0.1:${port}`;
const out = new URL('../screenshots/v14/', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1');
fs.mkdirSync(out, { recursive: true });
const b = await chromium.launch({ executablePath: 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe', headless: true });
const problems = [];
const mk = async (w, h, touch = false) => { const ctx = await b.newContext({ viewport: { width: w, height: h }, hasTouch: touch, deviceScaleFactor: 1 }); const p = await ctx.newPage(); p.errs = []; p.on('pageerror', e => p.errs.push('pageerror ' + e)); p.on('console', m => { if (m.type() === 'error' && !/favicon/.test(m.text())) p.errs.push('console ' + m.text()); }); p.on('response', r => { if (r.status() >= 400 && !/favicon/.test(r.url())) p.errs.push('HTTP ' + r.status() + ' ' + r.url()); }); p.on('requestfailed', r => p.errs.push('reqfail ' + r.url())); return { ctx, p }; };
const ovf = async (p, tag) => { const o = await p.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth); if (o > 1) problems.push(`${tag}: vodorovný přesah ${o}px`); };

if (mode === 'shots') {
  for (const w of [360, 600, 900, 1280]) {
    const h = w < 700 ? 780 : 900; const { ctx, p } = await mk(w, h, w < 700);
    await p.goto(base + '/'); await p.waitForSelector('#main .gamecard'); await p.waitForTimeout(500);
    await ovf(p, `admin-hour/${w}`); await p.screenshot({ path: `${out}/admin-hour-${w}.png`, fullPage: true });
    // dialog dávání
    await p.click('[data-a=give1]'); await p.waitForSelector('dialog.wide[open] #igw .cell'); await p.waitForTimeout(500);
    await p.screenshot({ path: `${out}/give-${w}.png` });
    await p.fill('#p_q', 'diamant'); await p.waitForTimeout(400);
    await p.press('#p_q', 'ArrowDown'); await p.keyboard.press('Enter'); await p.keyboard.press('ArrowRight'); await p.keyboard.press('Enter'); await p.waitForTimeout(300);
    const cart = await p.locator('#p_cart .crow').count(); if (cart < 2) problems.push(`give/${w}: klávesnice nepřidala 2 položky (${cart})`);
    await p.click('[data-q=all]'); await p.waitForTimeout(200);
    await p.screenshot({ path: `${out}/give-cart-${w}.png` });
    await p.click('#p_go'); await p.waitForTimeout(1500);
    if (w === 1280) { const c = await (await fetch(base + '/api/__cmds')).json(); if (!c.some(x => x.cmd === 'give_item')) problems.push('give_item nebyl odeslán'); }
    await p.keyboard.press('Escape'); await p.waitForTimeout(200);
    // akce hráče + role
    await p.click('[data-a=pmenu]'); await p.waitForSelector('dialog[open] .pbtn'); await p.screenshot({ path: `${out}/pmenu-${w}.png` });
    await p.click('dialog[open] [data-m=role]'); await p.waitForSelector('dialog[open] .rcards'); await p.screenshot({ path: `${out}/role-${w}.png` }); await p.keyboard.press('Escape');
    // chybový toast (bouřka vrací ok:false)
    await p.click('[data-a=weather][data-v=thunder]'); await p.waitForSelector('.toast.bad'); await p.screenshot({ path: `${out}/toast-${w}.png` });
    if (w < 900) { await p.click('#mb'); await p.waitForTimeout(350); await p.screenshot({ path: `${out}/admin-menu-${w}.png` }); await p.keyboard.press('Escape'); const ex = await p.getAttribute('#mb', 'aria-expanded'); if (ex !== 'false') problems.push(`drawer/${w}: Esc nezavřel menu`); }
    if (p.errs.length) problems.push(`admin/${w}: ${p.errs.slice(0, 3).join(' | ')}`);
    await ctx.close();
  }
  for (const w of [360, 600, 900, 1280]) {
    const h = w < 700 ? 780 : 900;
    for (const [name, url, sel] of [['map', '/map', '#m'], ['portal', '/portal', '#mini'], ['admin-players', '/#players', '.ptbl'], ['admin-games', '/#games', '#g_mode']]) {
      const { ctx, p } = await mk(w, h, w < 700); await p.goto(base + url); await p.waitForSelector(sel); await p.waitForTimeout(2500);
      await ovf(p, `${name}/${w}`);
      if (name === 'map') { const hasZone = await p.evaluate(() => !$('#zone').hidden); if (!hasZone) problems.push('map: banner zóny se nezobrazil'); await p.click('#pl button:not([disabled])').catch(() => { }); await p.waitForTimeout(300); }
      await p.screenshot({ path: `${out}/${name}-${w}.png`, fullPage: name === 'portal' });
      if (p.errs.length) problems.push(`${name}/${w}: ${p.errs.slice(0, 3).join(' | ')}`);
      await ctx.close();
    }
  }
  { const { ctx, p } = await mk(1280, 720); await p.goto(base + '/display?mode=game'); await p.waitForTimeout(2500); await p.screenshot({ path: `${out}/display-game-1280.png` }); if (p.errs.length) problems.push('display: ' + p.errs.join('|')); await ctx.close(); }
  { const { ctx, p } = await mk(1280, 720); await p.goto(base + '/display?mode=map'); await p.waitForTimeout(2500); await p.screenshot({ path: `${out}/display-map-1280.png` }); if (p.errs.length) problems.push('display-map: ' + p.errs.join('|')); await ctx.close(); }
}

if (mode === 'mem') {
  const mb = x => (x / 1048576).toFixed(1) + ' MB';
  const metrics = async (p, cdp) => { const m = Object.fromEntries((await cdp.send('Performance.getMetrics')).metrics.map(x => [x.name, x.value])); const heap = await p.evaluate(() => performance.memory ? performance.memory.usedJSHeapSize : 0); return { heap: mb(m.JSHeapUsedSize), total: mb(m.JSHeapTotalSize), nodes: m.Nodes, listeners: m.JSEventListeners, perfmem: mb(heap) }; };
  const proc = async (ctx, p) => { const cdp = await ctx.newCDPSession(p); await cdp.send('Performance.enable'); return cdp; };
  // admin Hodina, 60 hráčů, 1500 itemů
  { const { ctx, p } = await mk(1280, 900); const cdp = await proc(ctx, p); await p.goto(base + '/'); await p.waitForSelector('.gamecard'); await p.waitForTimeout(1000);
    console.log('admin Hodina (60 hráčů) po načtení:', JSON.stringify(await metrics(p, cdp)));
    await p.waitForTimeout(13000); console.log('admin Hodina po 13 s pollingu (4 překreslení):', JSON.stringify(await metrics(p, cdp)));
    await p.click('[data-a=bgive]'); await p.waitForSelector('dialog.wide[open] #igw .cell'); await p.waitForTimeout(500);
    const cells = await p.locator('#igw .cell').count(); const total = await p.evaluate(() => document.querySelectorAll('*').length);
    for (let i = 0; i < 25; i++) { await p.evaluate(y => { document.querySelector('#p_g').scrollTop = y; }, i * 900); await p.waitForTimeout(40); }
    console.log(`dialog itemů (1500): v DOM ${cells} buněk, celkem uzlů ${total}:`, JSON.stringify(await metrics(p, cdp)));
    await p.keyboard.press('Escape'); await p.waitForTimeout(300);
    for (let i = 0; i < 10; i++) { await p.click('[data-a=bgive]'); await p.waitForSelector('dialog.wide[open]'); await p.keyboard.press('Escape'); await p.waitForTimeout(100); }
    await cdp.send('HeapProfiler.collectGarbage').catch(() => { }); console.log('po 10× otevření/zavření dialogu + GC:', JSON.stringify(await metrics(p, cdp)));
    if (p.errs.length) problems.push('mem admin: ' + p.errs.slice(0, 3).join('|')); await ctx.close(); }
  // mapa 3000 dlaždic
  { const { ctx, p } = await mk(1280, 900); const cdp = await proc(ctx, p); const t0 = Date.now(); await p.goto(base + '/map'); await p.waitForSelector('#m');
    await p.waitForFunction(() => typeof lm !== 'undefined' && lm.tiles.size >= 3000, null, { timeout: 30000 }).catch(() => problems.push('mapa: nenačetlo se 3000 dlaždic'));
    console.log('mapa: dlaždic', await p.evaluate(() => lm.tiles.size), 'za', Date.now() - t0, 'ms:', JSON.stringify(await metrics(p, cdp)));
    await p.evaluate(() => { lm.fitTiles(); });
    const fr = await p.evaluate(() => new Promise(r => { let n = 0; const t = performance.now(); const f = () => { lm.view.x += 3; lm.req(); if (++n < 120) requestAnimationFrame(f); else r((performance.now() - t) / n); }; f(); }));
    console.log('mapa: průměr času na snímek při posunu (3000 dlaždic, celá mapa v pohledu):', fr.toFixed(1), 'ms');
    await p.waitForTimeout(9000); console.log('mapa po 9 s pollingu:', JSON.stringify(await metrics(p, cdp)));
    const reqs = await p.evaluate(() => performance.getEntriesByType('resource').filter(r => /api\/map/.test(r.name)).map(r => r.name + ' ' + Math.round(r.transferSize))); console.log('požadavky /api/map:', reqs.join(' ; '));
    if (p.errs.length) problems.push('mem map: ' + p.errs.slice(0, 3).join('|')); await ctx.close(); }
}
await b.close(); srv.close();
console.log(problems.length ? 'PROBLÉMY:\n' + problems.join('\n') : 'bez problémů (konzole bez chyb, žádné přesahy)');
process.exit(0);
