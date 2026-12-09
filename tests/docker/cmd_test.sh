#!/bin/bash
# Test příkazové fronty (cmd.queue -> cmd_result.json), katalogu itemů a příkazů miniher v Dockeru.
# Použití: cmd_test.sh [TAG] [boti]; výsledek: tests/sim_results/<TAG>.cmdtest.json, log serveru <TAG>.cmdtest.log
set -e
export MSYS_NO_PATHCONV=1
TAG=${1:-cmdt}; N=${2:-4}
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
OUT="$HERE/../sim_results"; mkdir -p "$OUT"
W="$HERE/../sim_work_$TAG"; rm -rf "$W"; mkdir -p "$W/world/worldmods" "$W/world/kc"; WW="$(cd "$W" && pwd -W)"
for m in "$ROOT"/luanti/worlds/kc/worldmods/kc_*; do cp -r "$m" $W/world/worldmods/; done
cp -r "$HERE/kc_testbots" $W/world/worldmods/
printf 'gameid = voxelibre\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\nworld_name = sim\n' > $W/world/world.mt
echo '{"registration_open":true,"registration_code":"","pvp":false}' > $W/world/kc/config.json
echo 1 > $W/world/kc/testmode; echo 1 > $W/world/kc/cmdtest; echo ok > $W/world/kc/pregen.done
grep -v -E '^(port|bind_address|max_users|enable_pvp|mapgen_limit)\b' "$ROOT/dist/KomenskyCraft/data/server.conf" > $W/server.conf || true
printf 'port = 30000\nbind_address = 0.0.0.0\nmax_users = 60\nserver_announce = false\nmapgen_limit = 2500\nfixed_map_seed = 20261208\nenable_pvp = true\nkc_test_bots = %s\nkc_test_mortal = false\n' $N >> $W/server.conf
GAME="$(cd "$ROOT/dist/KomenskyCraft/runtime/luanti/games/voxelibre" && pwd -W)"
docker rm -f kc-$TAG-server kc-$TAG-clients >/dev/null 2>&1 || true
docker network create kcsim_$TAG >/dev/null 2>&1 || true
docker volume inspect kcgame >/dev/null 2>&1 || { docker volume create kcgame >/dev/null; docker run --rm -v kcgame:/g -v "$GAME":/src:ro kc-luanti:5.18.1 bash -c "cp -r /src/. /g/"; }
docker create --name kc-$TAG-server --network kcsim_$TAG --cpus=2 --memory=2g -v kcgame:/opt/l/games/voxelibre:ro kc-luanti:5.18.1 /opt/l/bin/luantiserver --config /sim/server.conf --world /sim/world --gameid voxelibre >/dev/null
docker cp "$WW/." kc-$TAG-server:/sim
docker start kc-$TAG-server >/dev/null
sleep 20
docker create --name kc-$TAG-clients --network kcsim_$TAG --cpus=4 --memory=8g --entrypoint /bin/bash kc-luanti:5.18.1 /clients.sh $N kc-$TAG-server 3 30 >/dev/null
docker cp "$(cd "$HERE" && pwd -W)/clients.sh" kc-$TAG-clients:/clients.sh
docker start kc-$TAG-clients >/dev/null
T0=$(date +%s)
while [ $(( $(date +%s) - T0 )) -lt ${CMDTEST_MAX:-900} ]; do
  sleep 10
  R=$(docker exec kc-$TAG-server cat /sim/world/kc/cmdtest_result.json 2>/dev/null || true)
  echo "$R" | grep -q '"finished":true' && break
done
docker exec kc-$TAG-server cat /sim/world/kc/cmdtest_result.json > "$OUT/$TAG.cmdtest.json" 2>/dev/null || true
docker exec kc-$TAG-server cat /sim/world/kc/cmd_result.json > "$OUT/$TAG.cmd_result.json" 2>/dev/null || true
docker exec kc-$TAG-server head -c 1500 /sim/world/kc/items.json > "$OUT/$TAG.items_head.json" 2>/dev/null || true
docker logs kc-$TAG-server 2>&1 | grep -E "kc_games|kc_core|cmdtest|ERROR|stack traceback|attempt to|WARNING" | tail -150 > "$OUT/$TAG.cmdtest.log"
docker stats --no-stream --format '{{.MemUsage}}' kc-$TAG-server > "$OUT/$TAG.mem.txt" 2>/dev/null || true
docker rm -f kc-$TAG-server kc-$TAG-clients >/dev/null 2>&1; docker network rm kcsim_$TAG >/dev/null 2>&1 || true
echo "hotovo"
