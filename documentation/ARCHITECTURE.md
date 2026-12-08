# Architektura

## Přehled

```
 Prohlížeč žáka (Chrome/Edge)                      Počítač učitele (Windows)
┌──────────────────────────────┐   HTTPS 8443   ┌─────────────────────────────────────────────┐
│ Portál, mapa, tabule, statist.│◄──────────────►│ KomenskyCraft.exe  (Rust: axum + tao/wry)    │
│ Luanti-wasm (hra, WebGL)      │  wss 7778      │  ├─ HTTPS web (portál, /play, /map, /display)│
│   └─ UDP přes WebSocket ──────┼───────────────►│  ├─ lwproxy.exe  (WebSocket → UDP, omezený)  │
└──────────────────────────────┘                │  ├─ luanti.exe --server (VoxeLibre) UDP 30000│
                                                │  ├─ mod kc_core (statistiky, mapa, questy)   │
   Okno správy (WebView2) ─ 127.0.0.1:8099 ────►│  └─ zálohy, metriky, certifikáty, dohled     │
                                                └─────────────────────────────────────────────┘
```

## Proč tahle architektura

- **Hotová hra.** Hledání ukázalo, že kompletní Minecraft-like hru (vesničané, golemové, portály, Nether, End, složitý crafting, truhly, pece, vesnice, dungeony) má jen Luanti s VoxeLibre. Psát to znovu by trvalo řádově déle (první pokus na Voxelize byl technické demo bez herního obsahu).
- **Prohlížeč.** Luanti nemá oficiální webový klient; použit je port `minetest-wasm` (MIT). Prohlížeč neumí UDP, proto `lwproxy` překládá WebSocket → UDP. Proxy jsme omezili jen na herní server.
- **HTTPS je nutné.** WASM klient potřebuje `SharedArrayBuffer` → bezpečný kontext + hlavičky COOP/COEP. Přes `http://IP` klient nenaběhne (ověřeno). Aplikace si proto vytváří vlastní certifikační autoritu a certifikát pro všechny IPv4 adresy počítače; zařízení žáků musí CA jednou přijmout.
- **Jedna aplikace.** `KomenskyCraft.exe` spouští a hlídá všechny procesy (restart po pádu s ochranou proti smyčce), generuje konfiguraci i certifikáty, servíruje web a nabízí administraci.

## Perzistence

Svět: `data/world/map.sqlite` (SQLite), hráči a autentizace: `players.sqlite`/`auth.sqlite`, statistiky a mapa: `mod_storage.sqlite` + `kc/*.json`. Server ukládá každých 30 s a při vypnutí (bezpečné vypnutí přes soubor `kc/stop.flag`, na který čeká mod). Zálohy: ZIP s konzistentní kopií SQLite (online backup API), retence nastavitelná. Data (`data/`) jsou oddělena od programu (`runtime/`), aktualizace programu je nemaže.

## Bezpečnost

- Hesla hráčů hashuje Luanti (SRP, ne v prohlížeči jako plaintext do chatu); prázdná hesla zakázána.
- Administrace je jen na `127.0.0.1:8099` v okně aplikace, ze sítě není dostupná.
- Veřejné stránky jsou jen pro čtení; nevystavují hesla ani administraci.
- Proxy předává UDP jen na herní server (jinak by šlo zneužít jako relay).
- Kód serveru je autoritativní (Luanti): inventář, pozice a svět řídí server.
- HTTPS s lokální CA; LAN se nepovažuje za důvěryhodnou.

## Adresáře distribuce

```
KomenskyCraft.exe
runtime/   luanti/ (server + hra), lwproxy.exe, www/ (WASM klient), mods/kc_core
data/      config.json, certs/, world/, backups/, logs/   (vzniká při prvním spuštění)
```
