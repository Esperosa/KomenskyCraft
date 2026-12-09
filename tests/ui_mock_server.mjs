// Malý server: servíruje host/ui a zamockovaná API (bez herního serveru). Použití: node ui_mock_server.mjs [port]
// Prostředí: MOCK_PLAYERS (výchozí 24), MOCK_ITEMS (výchozí 420), MOCK_TILES (výchozí 400).
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { fileURLToPath } from 'node:url';

const UI = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../host/ui');
const crcT = new Uint32Array(256).map((_, n) => { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1; return c >>> 0; });
const crc = b => { let c = 0xffffffff; for (const x of b) c = crcT[(c ^ x) & 255] ^ (c >>> 8); return (c ^ 0xffffffff) >>> 0; };
function chunk(t, d) { const l = Buffer.alloc(4); l.writeUInt32BE(d.length); const td = Buffer.concat([Buffer.from(t), d]); const c = Buffer.alloc(4); c.writeUInt32BE(crc(td)); return Buffer.concat([l, td, c]); }
function png(w, h, px) { const raw = Buffer.alloc((w * 4 + 1) * h); for (let y = 0; y < h; y++) { raw[y * (w * 4 + 1)] = 0; for (let x = 0; x < w; x++) { const o = y * (w * 4 + 1) + 1 + x * 4, p = px(x, y); raw[o] = p[0]; raw[o + 1] = p[1]; raw[o + 2] = p[2]; raw[o + 3] = p[3] ?? 255; } }
  const ih = Buffer.alloc(13); ih.writeUInt32BE(w, 0); ih.writeUInt32BE(h, 4); ih[8] = 8; ih[9] = 6;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ih), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]); }
const hue = n => { const h = (n * 47) % 360, c = [0, 8, 4].map(o => Math.round(128 + 110 * Math.sin((h + o * 40) * Math.PI / 180))); return c; };
const iconCache = new Map();
const icon = n => { if (!iconCache.has(n)) { const c = hue(n); iconCache.set(n, png(16, 16, (x, y) => (x < 2 || y < 2 || x > 13 || y > 13) ? [30, 30, 30, 0] : ((x + y + n) % 5 === 0 ? [255, 255, 255] : c))); } return iconCache.get(n); };

const NAMES = ['Anna', 'Honza_07', 'Eliska', 'Tomas', 'Petra', 'Jakub', 'Klara', 'Ondra', 'Lucie', 'Matej', 'Veronika', 'David', 'Tereza', 'Filip', 'Natalie', 'Vojta', 'Adela', 'Sam', 'Barbora', 'Dan'];
const nPl = +(process.env.MOCK_PLAYERS || 24), nIt = +(process.env.MOCK_ITEMS || 420), nTi = +(process.env.MOCK_TILES || 400);
const TEAMS = ['red', 'blue', 'green', 'yellow'];
const players = Array.from({ length: nPl }, (_, i) => { const nm = (NAMES[i % NAMES.length] + (i >= NAMES.length ? '_' + Math.floor(i / NAMES.length) : '')); const ing = i % 3 !== 2, alive = i % 7 !== 3; return { name: nm, ingame: ing, alive: ing ? alive : true, team: ing ? TEAMS[i % 4] : null, zone: i % 3 === 2 || i % 5 === 0, gm: 'survival', rtt_ms: 12 + (i * 7) % 90 }; });
const pos = (p, i, t) => { const ang = t / 6000 + i, r = p.zone ? 0 : 20 + (i * 13) % 160; return p.zone ? { x: 1400 + 20 + (i * 17) % 120 + Math.round(8 * Math.sin(ang)), z: 1400 + 15 + (i * 23) % 120 + Math.round(8 * Math.cos(ang)) } : { x: Math.round(r * Math.cos(ang * .3 + i)), z: Math.round(r * Math.sin(ang * .3 + i)) }; };
const REAL = [['mcl_core:diamond', 'Diamond', 'suroviny'], ['mcl_core:iron_ingot', 'Iron Ingot', 'suroviny'], ['mcl_tools:sword_diamond', 'Diamond Sword', 'zbraně'], ['mcl_tools:pick_iron', 'Iron Pickaxe', 'nástroje'], ['mcl_core:apple', 'Apple', 'jídlo'], ['mcl_core:bedrock', 'Bedrock', 'bloky', true], ['mcl_core:stone', 'Stone', 'bloky'], ['mcl_armor:helmet_diamond', 'Diamond Helmet', 'brnění'], ['mcl_tnt:tnt', 'TNT', 'redstone'], ['mcl_core:emerald', 'Emerald', 'suroviny']];
const ADJ = ['Oak', 'Birch', 'Spruce', 'Red', 'Blue', 'Golden', 'Iron', 'Stone', 'Wooden', 'Copper', 'Mossy', 'Polished', 'Cracked'], NOUN = ['Planks', 'Block', 'Stairs', 'Slab', 'Fence', 'Door', 'Pickaxe', 'Axe', 'Shovel', 'Sword', 'Bread', 'Steak', 'Wool', 'Ingot', 'Lantern', 'Chest'], CATS = ['nástroje', 'zbraně', 'brnění', 'jídlo', 'bloky', 'suroviny', 'redstone', 'ostatní'];
const items = [...REAL.map((r, i) => ({ name: r[0], desc: r[1], cat: r[2], icon: 'icon_' + i + '.png', stack: r[2] === 'zbraně' || r[2] === 'nástroje' || r[2] === 'brnění' ? 1 : 64, kind: 'node', danger: !!r[3] }))];
for (let i = items.length; i < nIt; i++) { const a = ADJ[i % ADJ.length], n = NOUN[(i * 7) % NOUN.length]; items.push({ name: `mcl_x:${a.toLowerCase()}_${n.toLowerCase()}_${i}`, desc: `${a} ${n} ${i}`, cat: CATS[i % CATS.length], icon: i % 11 === 0 ? '' : 'icon_' + (i % 97) + '.png', stack: i % 6 === 0 ? 1 : i % 5 === 0 ? 16 : 64, kind: 'node', danger: false }); }
items.sort((a, b) => a.cat.localeCompare(b.cat) || a.desc.localeCompare(b.desc));
let rev = 1; const tileCache = new Map();
const tileUrl = (x, z) => { const k = x + ',' + z; if (!tileCache.has(k)) { const h = (x * 73 + z * 31) & 255; tileCache.set(k, 'data:image/png;base64,' + png(16, 16, (px, py) => { const v = ((px >> 2) + (py >> 2) + h) % 3; return v === 0 ? [70, 140 + (h % 40), 70] : v === 1 ? [110, 90, 60] : [60, 110, 170]; }).toString('base64')); } return tileCache.get(k); };
const side = Math.ceil(Math.sqrt(nTi));
const tiles = () => { const o = {}; let n = 0; for (let i = 0; i < side && n < nTi; i++) for (let j = 0; j < side && n < nTi; j++, n++) o[`${i - (side >> 1)},${j - (side >> 1)}`] = tileUrl(i, j); return o; };
const kits = [{ id: 'warrior', name: 'Bojovník', items: ['mcl_tools:sword_iron', 'mcl_core:apple 16'], armor: ['mcl_armor:helmet_iron'] }, { id: 'k_builder123', name: 'Stavitel', custom: true, items: ['mcl_core:stone 64', 'mcl_tools:pick_iron'], armor: [] }];
let game = { state: 'running', arena_name: 'Kolosseum', round: 2, rounds: 3, time_left: 245, round_time: 420, border_r: 38, border_r0: 60, paused: false, mode: 'teams', kit_name: 'Bojovník', cfg: { mode: 'teams', arena: 'arena', kit: 'warrior', rounds: 3, teams: 2, min_players: 2, countdown: 10, grace: 45, shrink: 120, round_time: 420, border: true, friendly_fire: false, auto: false, survival_pvp: false }, maps: { arena: 'Kolosseum', sky: 'Nebeské ostrovy' }, kits, maps_built: true, center: { x: 0, z: 0 } };
const cmds = [];
const send = (res, code, body, type = 'application/json', h = {}) => { res.writeHead(code, { 'content-type': type, ...h }); res.end(typeof body === 'string' || Buffer.isBuffer(body) ? body : JSON.stringify(body)); };

function state() {
  const t = Date.now(), gp = players.filter(p => p.ingame);
  const g = { ...game, players: gp.map(p => ({ name: p.name, alive: p.alive, team: p.team, kills: p.name.length % 4, hp: 14 })), queue: players.filter(p => !p.ingame).map(p => p.name), alive: gp.filter(p => p.alive).map(p => p.name), team_defs: TEAMS.slice(0, 4).map((id, i) => ({ id, name: ['Červený', 'Modrý', 'Zelený', 'Žlutý'][i] })), team_assign: Object.fromEntries(gp.map(p => [p.name, p.team])), teams: TEAMS.slice(0, 2).map((id, i) => ({ id, name: ['Červený', 'Modrý'][i], color: i ? '#3d86e5' : '#e5483d', alive: 5, members: gp.filter(p => p.team === id).map(p => p.name), score: 3 - i })), board: [{ name: 'Anna', wins: 4, kills: 11 }], winner: '' };
  const ps = players.map((p, i) => ({ ...p, ...pos(p, i, t), y: 64 }));
  return { running: true, setup_done: true, event: 'Server běží (mock)', uptime: 4000, ip: '192.168.1.10', crashes: 0, last_backup: '2026-12-08 18:00', backups: ['backup-1.zip', 'backup-2.zip'], firewall_rule: true,
    ips: [{ ip: '192.168.1.10', name: 'Wi-Fi' }], links: { start: 'http://192.168.1.10:8080', play: 'https://192.168.1.10:8443', map: 'https://192.168.1.10:8443/map', display: 'https://192.168.1.10:8443/display', stats: 'https://192.168.1.10:8443/stats', ca: 'http://192.168.1.10:8080/ca.crt' },
    sample: { cpu: 34, srv_cpu: 22, mem_used: 2.1e9, mem_total: 16e9, srv_mem: 1.2e9, disk_free: 2e11, net_rx: 12000, net_tx: 30000, lag_ms: 42 },
    settings: { world_name: 'kc', seed: '', world_size: 2000, max_players: 60, pvp: false, mobs: true, difficulty: 'normal', time_speed: 72, creative: false, registration_open: true, registration_code: '', announcement: 'Dnes stavíme věž.', server_name: 'KomenskyCraft', motd: 'Vítej!', profile: 'balanced', view_distance: 8, rotate_secs: 20, https_port: 8443, http_port: 8080, game_port: 30000, backup_minutes: 30, backup_keep: 5 },
    stats: { online: ps.length, players: ps, spawn: { x: 0, y: 64, z: 0 }, zone: { x1: 1400, z1: 1400, x2: 1560, z2: 1560 }, board: ps.map((p, i) => ({ name: p.name, playtime: 600 + i * 60, quests: i % 7, coins: i * 10, dug: i * 5, placed: i * 4, crafted: i, deaths: i % 3, distance: i * 100 })) }, game: g, players_live: ps.map(p => ({ name: p.name, x: p.x, y: p.y, z: p.z, team: p.team, zone: p.zone })) };
}
const statsPub = () => { const s = state(); return { ...s.stats, game: s.game, pvp_board: [{ name: 'Anna', wins: 4, kills: 11, games: 6 }, { name: 'Tomas', wins: 2, kills: 7, games: 5 }] }; };

export function startMock(port = 0) {
  const srv = http.createServer((req, res) => {
    const u = new URL(req.url, 'http://x'), p = u.pathname;
    if (p.startsWith('/api/')) {
      if (p === '/api/state') return send(res, 200, state());
      if (p === '/api/items') return send(res, 200, process.env.MOCK_NOITEMS ? { v: 1, items: [] } : { v: 1, items });
      if (p.startsWith('/api/icon/')) { const m = /icon_(\d+)\.png$/.exec(p); if (!m) return send(res, 404, 'x', 'text/plain'); return send(res, 200, icon(+m[1]), 'image/png', { 'cache-control': 'public,max-age=86400' }); }
      if (p === '/api/map') { if (u.searchParams.get('rev_only')) return send(res, 200, { rev }); const et = '"' + rev + '"'; if (req.headers['if-none-match'] === et) { res.writeHead(304); return res.end(); } return send(res, 200, { rev, tiles: tiles() }, 'application/json', { etag: et }); }
      if (p === '/api/live') { const t = Date.now(); return send(res, 200, { players: players.map((q, i) => ({ name: q.name, team: q.team, zone: q.zone, ...pos(q, i, t) })) }, 'application/json', { 'cache-control': 'no-store' }); }
      if (p === '/api/stats') return send(res, 200, statsPub());
      if (p === '/api/status') return send(res, 200, { name: 'KomenskyCraft', motd: 'Vítej u nás', running: true, online: nPl, max: 60, players: players.map(q => ({ name: q.name })), announcement: 'Dnes stavíme věž.', rotate_secs: 20, tod: 8000, uptime: 4000, game_port: 30000 });
      if (p === '/api/metrics') return send(res, 200, { samples: Array.from({ length: 60 }, (_, i) => ({ cpu: 30 + i % 20, srv_cpu: 20, mem_used: 2e9, mem_total: 16e9, srv_mem: 1e9, players: nPl, lag_ms: 40 + i % 10, net_rx: 1e4, net_tx: 2e4 })) });
      if (p === '/api/hw') return send(res, 200, { os: 'Win', cpu: 'x', cores_physical: 4, cores_logical: 8, ram: 16e9, disk_free: 1e11, ips: [] });
      if (p === '/api/qr') return send(res, 200, png(8, 8, (x, y) => ((x * y) % 3 ? [0, 0, 0] : [255, 255, 255])), 'image/png');
      if (p.startsWith('/api/log/')) return send(res, 200, 'řádek logu\n'.repeat(20), 'text/plain');
      if (p === '/api/export/token') return send(res, 200, { token: 'abc' });
      if (p === '/api/__cmds') return send(res, 200, cmds);
      if (p.startsWith('/api/act/')) { let b = ''; req.on('data', d => b += d); req.on('end', () => { let j = {}; try { j = JSON.parse(b || '{}'); } catch { } cmds.push({ a: p.slice(9), ...j });
        if (p === '/api/act/cmd') { if (j.cmd === 'weather' && j.value === 'thunder') return send(res, 200, { ok: false, msg: 'Počasí není dostupné (mcl_weather chybí)' }); if (j.cmd === 'give_item') { const n = (j.names || []).length || nPl; return send(res, 200, { ok: true, msg: `Dáno ${n} hráčům (1 měl plný inventář)` }); } if (j.cmd === 'game_pause') game.paused = true; if (j.cmd === 'game_resume') game.paused = false; if (j.cmd === 'game_stop') game.state = 'idle'; if (j.cmd === 'game_start') game.state = 'running'; return send(res, 200, { ok: true, msg: 'Hotovo: ' + j.cmd }); }
        send(res, 200, { ok: true }); }); return; }
      return send(res, 404, { error: 'x' });
    }
    const map = { '/': 'admin.html', '/portal': 'portal.html', '/map': 'map.html', '/display': 'display.html', '/stats': 'stats.html', '/help': 'help.html' };
    const f = path.join(UI, map[p] || p.slice(1));
    if (!f.startsWith(UI) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) return send(res, 404, 'nenalezeno', 'text/plain');
    const ext = path.extname(f); send(res, 200, fs.readFileSync(f), { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.css': 'text/css' }[ext] || 'application/octet-stream');
  });
  return new Promise(ok => srv.listen(port, '127.0.0.1', () => ok({ srv, port: srv.address().port, game })));
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) { const r = await startMock(+(process.argv[2] || 8765)); console.log('mock UI na http://127.0.0.1:' + r.port); }
