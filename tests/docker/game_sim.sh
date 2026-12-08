#!/bin/bash
# Test miniher v Dockeru: server (kc_games) + N nativních klientů; scénář v kc_testbots/gametest.lua. Použití: game_sim.sh [boti] [cpu]
set -e
export MSYS_NO_PATHCONV=1
N=${1:-6}; CPUS=${2:-2}
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
OUT="$HERE/../sim_results"; mkdir -p "$OUT"
W="$HERE/../sim_work"; rm -rf "$W"; mkdir -p "$W/world/worldmods" "$W/world/kc"; WW="$(cd "$W" && pwd -W)"
for m in "$ROOT"/luanti/worlds/kc/worldmods/kc_*; do cp -r "$m" $W/world/worldmods/; done
cp -r "$HERE/kc_testbots" $W/world/worldmods/
printf 'gameid = voxelibre\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\nworld_name = sim\n' > $W/world/world.mt
echo '{"registration_open":true,"registration_code":"","pvp":false}' > $W/world/kc/config.json
echo 1 > $W/world/kc/testmode; echo 1 > $W/world/kc/gametest; echo ok > $W/world/kc/pregen.done
grep -v -E '^(port|bind_address|max_users|enable_pvp|mapgen_limit)\b' "$ROOT/dist/KomenskyCraft/data/server.conf" > $W/server.conf || true
printf 'port = 30000\nbind_address = 0.0.0.0\nmax_users = 60\nserver_announce = false\nmapgen_limit = 2500\nfixed_map_seed = 20261208\nenable_pvp = true\nkc_test_bots = %s\n' $N >> $W/server.conf
GAME="$(cd "$ROOT/dist/KomenskyCraft/runtime/luanti/games/voxelibre" && pwd -W)"
docker rm -f kc-sim-server kc-sim-clients >/dev/null 2>&1 || true
docker network create kcsim >/dev/null 2>&1 || true
docker volume inspect kcgame >/dev/null 2>&1 || { docker volume create kcgame >/dev/null; docker run --rm -v kcgame:/g -v "$GAME":/src:ro kc-luanti:5.18.1 bash -c "cp -r /src/. /g/"; }
docker create --name kc-sim-server --network kcsim --cpus=$CPUS --memory=4g -v kcgame:/opt/l/games/voxelibre:ro kc-luanti:5.18.1 /opt/l/bin/luantiserver --config /sim/server.conf --world /sim/world --gameid voxelibre >/dev/null
docker cp "$WW/." kc-sim-server:/sim
docker start kc-sim-server >/dev/null
sleep 20
docker create --name kc-sim-clients --network kcsim --cpus=4 --memory=8g --entrypoint /bin/bash kc-luanti:5.18.1 /clients.sh $N kc-sim-server 3 30 >/dev/null
docker cp "$(cd "$HERE" && pwd -W)/clients.sh" kc-sim-clients:/clients.sh
docker start kc-sim-clients >/dev/null
T0=$(date +%s)
while [ $(( $(date +%s) - T0 )) -lt 1200 ]; do
  sleep 10
  R=$(docker exec kc-sim-server cat /sim/world/kc/gametest_result.json 2>/dev/null || true)
  echo "$R" | grep -q '"finished":true' && break
done
docker exec kc-sim-server cat /sim/world/kc/gametest_result.json > "$OUT/gametest_result.json" 2>/dev/null || true
docker exec kc-sim-server cat /sim/world/kc/game.json > "$OUT/gametest_game_final.json" 2>/dev/null || true
docker logs kc-sim-server 2>&1 | grep -E "kc_games|gametest|ERROR|Lua|stack traceback|attempt to" | tail -80 > "$OUT/gametest_server.log"
docker rm -f kc-sim-server kc-sim-clients >/dev/null 2>&1
echo "hotovo"
