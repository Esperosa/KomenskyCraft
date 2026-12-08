# Testování – co bylo skutečně provedeno

Vývojový počítač: Windows 11 Pro, Intel i7-13700K, 64 GB RAM, reálná GPU. Cílový hostitel (HP Pro Mini 400 G9: Intel Core i3-14100T 4 jádra/8 vláken, 16 GB RAM, UHD 730, Windows 11) nebyl k dispozici – podle fotografie parametrů je jednovláknově slabší, ale ne řádově. **Žádný test neběžel na HP micro ani na čistém Windows (VM)**; čísla jsou proto horní odhad možností silného stroje. Simulace běží v Dockeru (Linux), aby nezasahovaly do plochy a myši uživatele; vykreslování hry (WebGL) v Dockeru nejde, proto herní snímky pořizuje neviditelný (headless) prohlížeč na hostiteli.

## 1. Funkční ověření (prošlo)

| Co | Výsledek |
|---|---|
| Start EXE, průvodce, start/stop serveru z okna, režim `--headless` | ✔ |
| Portál přes HTTPS na LAN IP, registrace heslem, vstup do hry v prohlížeči (headless Edge, 57 FPS) | ✔ `tests/gameplay_host2.mjs`, `screenshots/gameplay/` |
| Mapa, tabule (5 režimů), statistiky, QR, žebříčky se skutečnými daty | ✔ |
| Násilné ukončení serveru: obnova do 25 s, účty a svět zachovány | ✔ |
| Obnova ze zálohy end-to-end: záloha (258 účtů) → smazáno 112 účtů → obnova → 258 účtů, server běží za 3 s | ✔ |
| Ochrana proti smyčce restartů (5 pádů / 2 min) | ✔ |
| Online záloha (ZIP + SQLite backup API), retence | ✔ |
| Automatické předgenerování nového světa (poloměr 240, ~20 s) | ✔ |
| Připojení přes `http://` bez TLS | ✘ nefunguje (SharedArrayBuffer vyžaduje HTTPS) – proto průvodce s certifikátem |

**Nalezená a opravená chyba (gameplay):** nový hráč se objevil na VoxeLibre výchozím spawnu `(0,8,0)`, který byl uvnitř terénu → udušení při vstupu. Mod `kc_core` nyní při startu najde suchý rovný bod u středu světa, nastaví ho jako spawn a hráče uvnitř bloku přesune (ověřeno: nový hráč 0 smrtí, spawn y=27).

## 2. UX a responzivita (provedeno)

Snímky `screenshots/ux/`: portál, mapa, statistiky, nápověda, průvodce připojením (`http://IP:8080`), tabule a administrace ve velikostech telefon 390×844, tablet 820×1180, notebook 1366×768, tabule 1920×1080; světlý i tmavý motiv. Skripty `tests/shots_ux.mjs` (veřejné stránky v Dockeru, Chromium) a `tests/admin_shots.mjs` (administrace naslouchá jen na 127.0.0.1, proto headless Edge na hostiteli). Automatická kontrola: **žádný vodorovný přesah ani chyba JavaScriptu** na žádné stránce ani velikosti. Nebyla provedena kontrola čtečkou obrazovky ani audit WCAG nástrojem; cíle dotyku mají min. 44 px, fokus je viditelný, respektuje se `prefers-reduced-motion`.

## 3. Simulace zátěže v Dockeru (naměřeno)

Server: Luanti 5.18.1 (Linux, sestaveno z oficiálních zdrojů) + VoxeLibre + `kc_core`, omezené `--cpus` a 4 GB RAM. Klienti: nativní klienti Luanti 5.18.1 bez vykreslování (`video_driver=null`), každý je skutečné spojení s přihlášením, stažením médií a příjmem bloků. Mod `kc_testbots` (jen testy) je 4,3 bloku/s prochází po náhodných trasách k novým oblastem, takže se generuje svět a přenáší bloky; nekopou, nestaví a nebojují. Krok serveru je měřen přímo v `globalstep` (nominálně 100 ms). Skripty `tests/docker/`, data `tests/sim_results/`.

| Hráči | CPU serveru | dohled klientů | krok p50 | krok p95 | nejhorší špička | CPU serveru (ø) | RAM max |
|---|---|---|---|---|---|---|---|
| 15 | 1 jádro | 30 bloků | 101 ms | 119 ms | 487 ms | 30 % | 911 MB |
| 15 | 2 jádro | 30 bloků | 100 ms | 112 ms | 435 ms | 19 % | 824 MB |
| 30 | 1 jádro | 90 bloků | 101 ms | 153 ms | 779 ms | 60 % | 1339 MB |
| 30 | 2 jádro | 30 bloků | 101 ms | 139 ms | 828 ms | 43 % | 1121 MB |
| 3 | 2 jádro | 30 bloků | 101 ms | 104 ms | 266 ms | 10 % | 529 MB |

**Čtení:** „krok p50/p95“ je medián z oken délky kroku serveru (100 ms = bez zpoždění). Výsledky jsou **naměřené** na tomto stroji, přepočet na HP micro je jen odhad: jádro v i7-13700K je řádově rychlejší než v nízkopříkonovém CPU, takže na HP micro očekávej horší hodnoty. Simulace tedy ukazuje, že **architektura 30 hráčů unese a server není úzké hrdlo (0,4–0,9 jádra)**, ne že to HP micro zvládne.

**Oprava dřívějšího závěru:** dřívější měření „lag ø 3,8 s“ při 15 hráčích na Windows bylo zkresleno tím, že 15 prohlížečů Edge běželo na stejném počítači jako server (a boti se rodili uvnitř terénu). Při oddělení klientů od serveru v Dockeru je krok serveru při 15 hráčích p95 ≈ 112–119 ms.

**Omezení simulace:** boti nekopou, nestaví ani nebojují (méně aktivity entit a změn světa než skuteční žáci); klienti jsou nativní, ne prohlížeče (WASM klient je pomalejší, ale zátěž serveru je stejná síťová); jedna simulace na konfiguraci, bez opakování; 300 s, ne hodiny.


## 3b. Minihry (kc_games) – test v Dockeru (naměřeno)

Scénář `tests/docker/kc_testbots/gametest.lua` (spouští `tests/docker/game_sim.sh`): 6 nativních klientů v Dockeru (Luanti 5.18.1 + VoxeLibre), server omezen na 2 jádra. Tři hry za sebou, simulované souboje přes `ObjectRef:punch` (stejná cesta jako skutečný zásah včetně brnění VoxeLibre), jeden hráč za hranicí v každé hře (poškození hranicí), kontrola po konci hry.

| Hra | Režim / mapa / výbava | Kol | Trvání | Vypadlí → duch | Inventář vrácen | Zpět v lobby | Práva vrácena |
|---|---|---|---|---|---|---|---|
| 1 | ffa / arena / knight | 2 | 92 s | 4 | ano | ano | ano |
| 2 | teams / fort / archer | 2 | 88 s | 4 | ano | ano | ano |
| 3 | ffa / sky / diamond | 1 | 51 s | 4 | ano | ano | ano |

Bez chyby Lua v logu serveru, hra vždy skončila vítězem a hráči dostali zpět původní věci. **Nalezená a opravená chyba:** `on_player_hpchange` modifikátor nevracel číslo → pád serveru při prvním zásahu (zachyceno v testu před vydáním). Zásah "mimo hranici" a "propast" vyřadí hráče bez obrazovky smrti.

Na skutečném sestavení pro Windows (EXE, headless) jsem pustil týmovou hru Kolosseum se 6 nativními klienty z Dockeru: odpočet, rozdělení do 2 týmů, radar na tabuli, přehled v administraci (`screenshots/ux/displaygame-board-light.png`, `admin-games-laptop.png`). Mapy lobby, Kolosseum, ostrovů a pevnosti jsou ve `screenshots/games/` (lobby, Kolosseum, ostrovy; pevnost jsem prohlédl jen letmo).

**Neověřeno u miniher:** skutečný boj lidí v prohlížeči (zásahy myší, luk, projektily, léčivé lektvary z truhel), hra více než 6 hráčů, tabule při 30 hráčích, kompletní chování `/spec` s přichycením kamery (ověřena logika ducha a příkazy; kvalitu pohledu jsem v prohlížeči nezkoušel), týmový chat, formulář `/hry` v prohlížeči, truhly s kořistí a brnění z výbav (chybějící předměty se jen zalogují).


## 3c. Jediný EXE z prázdné složky (provedeno)

`KomenskyCraft.exe` (119 MB, ZIP s běhovým prostředím je připojen za EXE) jsem zkopíroval do prázdné složky s izolovaným `%LOCALAPPDATA%` a spustil `--headless`: rozbalení 7 194 souborů do `%LOCALAPPDATA%\KomenskyCraftuntime` trvalo **asi 130 s** (zřejmě skenování antivirem při zápisu; na jiném počítači se bude lišit), poté start serveru, postavení lobby a map (do ~30 s), portál (HTTPS 200), úvodní stránka s certifikátem (HTTP 8080, `ca.crt` je platný certifikát), vstup do hry v prohlížeči (headless Edge, 0 smrtí) a kompletní týmová i FFA hra se 6 klienty z Dockeru proti této sestavě. Bezpečnostní kontrola (25 testů) proti ní prošla.

**Není to čistý Windows (VM):** test běžel na vývojovém počítači s izolovaným profilem a prázdnou složkou, nikoli na čisté instalaci systému; nebyl vyzkoušen dotaz Windows Firewallu při prvním startu a kontrola WebView2 na starším Windows 10.

## 4. Bezpečnostní kontrola zvenčí (provedeno, `tests/security_test.sh`)

```
PASS  admin port 8099 není dostupný z LAN
PASS  veřejný port nevystavuje /api/act/stop (404)
PASS  veřejný port nevystavuje /api/act/quit (404)
PASS  veřejný port nevystavuje /api/state (404)
PASS  veřejný port nevystavuje /api/hw (404)
PASS  veřejný port nevystavuje /api/export (404)
PASS  veřejný port nevystavuje /api/import (404)
PASS  veřejný port nevystavuje /api/log/luanti (404)
PASS  bez úniku přes /play/../../data/certs/server.key
PASS  bez úniku přes /play/%2e%2e/%2e%2e/data/certs/server.key
PASS  bez úniku přes /play/..%2f..%2fdata%2fcerts%2fserver.key
PASS  bez úniku přes /play/%252e%252e/data/server.conf
PASS  bez úniku přes /..%5c..%5cdata%5cconfig.json
PASS  ca.crt neobsahuje soukromý klíč
PASS  ca.crt je certifikát
PASS  HTTP 8080: /api/state jen přesměrováno
PASS  hlavička cross-origin-opener-policy
PASS  hlavička cross-origin-embedder-policy
PASS  hlavička x-content-type-options
PASS  TLS tls1 odmítnuto
PASS  TLS tls1_1 odmítnuto
PASS  TLS 1.3 funguje (TLS 1.2 server nenabízí – jen moderní prohlížeče)
PASS  QR s dlouhým vstupem nespadne
PASS  server po testech žije
VÝSLEDEK: 24 prošlo, 0 selhalo
```
Server nabízí jen TLS 1.3 (TLS 1.2 odmítá) – to vyžaduje moderní prohlížeč (Chrome/Edge 110+). Neprovedeno: penetrační test, test odolnosti proti DoS, test omezení UDP proxy zvenčí (ověřeno dříve jen v kódu), kontrola hesel v DB.

## 5. FPS klienta (naměřeno na silném stroji)

Luanti ladicí lišta, headless Edge s GPU, 1280×720: **56–57 FPS** (profily low i mid, strop 60). Na HP micro neměřeno; Docker (SwiftShader) hru nespustil ani za 130 s, takže softwarové vykreslování ke slabému stroji nelze použít jako náhradu.

## 6. Neprovedeno

- Testy na HP micro (FPS, tick) a na čistých Windows VM; test s fyzicky odpojeným internetem.
- Testy 60 min a 8 h; testy simulace sítě (latence, ztráty paketů, změna IP za běhu), restart Windows.
- Test s prohlížečovými klienty při 25–30 hráčích (náš dřívější pokus selhal na straně klientů na jednom počítači).
- Kontrola čtečkou obrazovky; Firefox/Safari; Chromebook; telefon s reálným dotykem (jen emulace viewportu).
- Podpis aplikace, jediný samorozbalovací EXE, tray ikona.
