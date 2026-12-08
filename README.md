# KomenskyCraft

Školní multiplayerová Minecraft-like hra pro výuku informatiky. Hráči se připojují **z prohlížeče**; učitel spouští jednu Windows aplikaci, která zajistí server, proxy, HTTPS web, mapu, tabuli, statistiky, zálohy a administraci.

- Hra: **VoxeLibre v Luanti** (hotový open-source Minecraft-like: vesničané, golemové, portály, Nether, End, crafting…), v prohlížeči přes **Luanti-wasm**.
- Vlastní kód: hostitelská aplikace (`host/`, Rust), mod `kc_core` (statistiky, mapa, spawn s truhlou, questy, příkazy z administrace), úpravy proxy a webového klienta.
- Rychlý start: `release/README-CZ.txt`. Dokumentace: `documentation/`. Skutečný stav a omezení: `documentation/KNOWN-LIMITATIONS.md`, `documentation/TESTING.md`.

Struktura: `host/` aplikace · `luanti/` server, proxy, mod, klient · `tests/` testovací skripty · `reports/` výsledky · `screenshots/` · `release/` ZIP a kontrolní součty · `build_release.sh` sestaví distribuci.
