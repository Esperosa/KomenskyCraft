#!/bin/bash
# Sestaví přenosnou složku dist/KomenskyCraft (spustitelné po zkopírování na čistý počítač s Windows).
set -e
cd "$(dirname "$0")"
D=dist/KomenskyCraft
mkdir -p "$D"; rm -rf "$D/runtime" "$D/KomenskyCraft.exe" "$D/licenses"; mkdir -p "$D/runtime/mods"
(cd host && cargo build --release)
cp host/target/release/komenskycraft.exe "$D/KomenskyCraft.exe"
cp luanti/lwproxy/target/release/lwproxy.exe "$D/runtime/lwproxy.exe"
cp -r luanti/luanti-5.18.1-win64 "$D/runtime/luanti"
rm -rf "$D/runtime/luanti/games/voxelibre/.git"
cp -r luanti/www "$D/runtime/www"
for m in luanti/worlds/kc/worldmods/kc_*; do cp -r "$m" "$D/runtime/mods/$(basename "$m")"; done
mkdir -p "$D/licenses"; cp -r THIRD-PARTY-NOTICES.md "$D/licenses/" 2>/dev/null || true
echo "Hotovo: $D"
