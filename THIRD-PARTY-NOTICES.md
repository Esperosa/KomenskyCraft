# Použité open-source komponenty a licence

KomenskyCraft je sestava hotových open-source projektů. Vlastní kód je jen hostitelská aplikace (`host/`), mod `kc_core`, drobné úpravy proxy a webového klienta a build skripty.

## Herní jádro (součást distribuce)

| Komponenta | Verze | Licence | Poznámka |
|---|---|---|---|
| [Luanti](https://github.com/luanti-org/luanti) (server, nativní Windows) | 5.18.1 | LGPL-2.1+ (média CC BY-SA 3.0) | herní server, nezměněn |
| [VoxeLibre](https://github.com/VoxeLibre/VoxeLibre) (dříve MineClone2) | 0.93.0-SNAPSHOT | kód GPL-3.0+, média CC BY-SA 4.0 / CC BY / CC0 | hra: vesničané, golemové, portály, Nether, End, crafting… Textury vycházejí z Pixel Perfection (XSSheep, CC BY-SA 4.0). Podrobně `runtime/luanti/games/voxelibre/LEGAL.md` a `CREDITS.md`. |
| [minetest-wasm / Luanti-wasm](https://github.com/paradust7/minetest-wasm) | commit z 2026-12 | MIT (+ licence Luanti) | klient v prohlížeči. Build skripty upraveny (statické zstd a libzip, LF konce řádků, balíček `file`). `index.html` upraven: lokální proxy, bez sondování veřejných serverů, grafické profily, předání hesla. |
| [lwproxy](https://github.com/paradust7/lwproxy) | 0.1.0 | MIT | WebSocket → UDP proxy. Upraveno: UDP smí jen na adresu herního serveru (proměnná `LWPROXY_ALLOW`). |
| Emscripten, OpenSSL 1.1.1n, curl 7.82, libarchive 3.6, zstd, libzip | viz `lw_probe/sources` | MIT / Apache-2.0 / BSD | knihovny překládané do WebAssembly |

## Hostitelská aplikace (`host/`)

axum, tokio, tower-http, rust-embed, serde (MIT/Apache-2.0), rustls, rcgen (MIT/Apache-2.0), tao + wry (Apache-2.0/MIT, WebView2), rusqlite (MIT, SQLite public domain), sysinfo, zip, walkdir, if-addrs, qrcode, chrono, mime_guess (MIT/Apache-2.0). Úplný seznam: `cargo tree` v `host/`.

## Ověřené, ale nepoužité (v repozitáři `source/` pro srovnání)

- **Voxelize** (MIT) – první zkoušený základ; vlastní server `kcserver` byl odložen, protože neobsahuje herní obsah.
- **Pixel Perfection CE** (CC BY-SA 4.0, XSSheep a komunita) – textury pro Voxelize variantu; do distribuce nejdou (VoxeLibre má vlastní odvozené).
- **MadCraft** (MIT) – prohlížečový klon Minecraftu; kvůli zastaralým závislostem nerozjeto, nepoužito.

## Upozornění

- Žádné Mojang assety ani kód se nepoužívají. Textury VoxeLibre jsou odvozeny z Pixel Perfection (CC BY-SA 4.0); jeho komunitní vydání uvádí, že občas mohla být do balíčku vložena textura ze hry; VoxeLibre uvádí, že žádná nesvobodná licence není použita. Před veřejným šířením mimo školu doporučujeme projít `LEGAL.md` VoxeLibre.
- GPL-3.0 (VoxeLibre) a CC BY-SA vyžadují při dalším šíření zachovat licence a zdrojové kódy; ty jsou v distribuci (složka `runtime/luanti/games/voxelibre`).
- Aplikace běží offline; nevolá žádnou veřejnou službu.
