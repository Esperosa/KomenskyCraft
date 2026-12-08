# Sestavení (reprodukovatelný build)

Vývojový počítač: Windows 10/11 x64, Git Bash, Rust (MSVC), Docker Desktop (jen pro WASM klient), WebView2 (je součástí Windows 11).

1. **WASM klient** (jednou; výsledek je `luanti/www`):
   ```
   git clone https://github.com/paradust7/minetest-wasm lw_probe && cd lw_probe   # upstream (MIT); do repozitáře KomenskyCraft není zahrnut
   # skripty musí mít LF (Git na Windows je může převést na CRLF!)
   docker build -t luanti-wasm .
   docker create --name lwout luanti-wasm && docker cp lwout:/luanti-wasm/www ../luanti/www   # pak přepsat www/index.html verzí z tohoto repozitáře
   ```
   Úpravy proti upstreamu: `Dockerfile` (balíčky `file xz-utils bzip2`), `build_zstd.sh` (`-DZSTD_BUILD_SHARED=OFF`), `build_libzip.sh` (`-DBUILD_SHARED_LIBS=OFF`), a `www/index.html` (lokální proxy, grafický profil, heslo ze `sessionStorage`).
2. **lwproxy**: zdroj je v `luanti/lwproxy` (upstream paradust7/lwproxy, commit 4f885cd, MIT) včetně našeho patche `udp_target_allowed()` v `src/service/net/network.rs`. `cd luanti/lwproxy && cargo build --release`.
3. **Luanti server**: `luanti-5.18.1-win64.zip` z GitHub releases rozbalit do `luanti/`, do `games/voxelibre` dát klon VoxeLibre.
4. **Distribuce**: `./build_release.sh` (sestaví `host/` a složí `dist/KomenskyCraft`), potom `python build_bundle.py` vyrobí `release/KomenskyCraft.exe` (jediný soubor, ZIP s runtime připojený za EXE; viz `host/src/bundle.rs`) a `release/KomenskyCraft-portable.zip` + `SHA256SUMS.txt`.

Poznámky: build se opírá o internet jen při vývoji (stažení závislostí); hotová aplikace je offline. Aplikace není digitálně podepsaná (SmartScreen varuje) – podpis kódovým certifikátem je doporučený další krok.


## Testy v Dockeru (bez zásahu do plochy)

`tests/docker/Dockerfile.luanti` sestaví Linux Luanti 5.18.1 (server i klient). `tests/docker/sim_run.sh <hráči> <sekundy> <cpu>` pustí server s omezeným CPU/RAM, N nativních klientů bez vykreslování a mod `kc_testbots`, který boty prochází po světě; výsledky jdou do `tests/sim_results/`. Snímky UI: `tests/shots_ux.mjs` v kontejneru `mcr.microsoft.com/playwright`.
