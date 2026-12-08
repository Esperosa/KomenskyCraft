#!/bin/bash
# Simulace v Dockeru: server Luanti 5.18.1 + VoxeLibre + kc_core s omezeným CPU/RAM a N nativních klientů.
# Použití: sim_run.sh <hráči> <doba_s> <cpu_server> [profil]  – výstup: tests/sim_results/<tag>.json
set -e
export MSYS_NO_PATHCONV=1
N=${1:-10}; DUR=${2:-300}; CPUS=${3:-2}; PROFILE=${4:-balanced}; VIEW=${5:-30}
TAG="n${N}_cpu${CPUS}_${PROFILE}_v${VIEW}"
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
OUT="$HERE/../sim_results"; mkdir -p "$OUT"
GAME="$(cd "$ROOT/dist/KomenskyCraft/runtime/luanti/games/voxelibre" && pwd -W)"
W="$HERE/../sim_work"; rm -rf "$W"; mkdir -p "$W"; WW="$(cd "$W" && pwd -W)"
mkdir -p $W/world/worldmods $W/world/kc
for m in "$ROOT"/luanti/worlds/kc/worldmods/kc_*; do cp -r "$m" $W/world/worldmods/; done
cp -r "$HERE/kc_testbots" $W/world/worldmods/
printf 'gameid = voxelibre\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\nworld_name = sim\n' > $W/world/world.mt
echo '{"registration_open":true,"registration_code":""}' > $W/world/kc/config.json
echo 1 > $W/world/kc/testmode
echo ok > $W/world/kc/pregen.done
grep -v -E '^(port|bind_address|max_users)\b' "$ROOT/dist/KomenskyCraft/data/server.conf" > $W/server.conf || true
printf 'port = 30000\nbind_address = 0.0.0.0\nmax_users = 60\nserver_announce = false\nmapgen_limit = 4000\nfixed_map_seed = 20261208\n' >> $W/server.conf
docker rm -f kc-sim-server kc-sim-clients >/dev/null 2>&1 || true
docker network create kcsim >/dev/null 2>&1 || true
docker volume inspect kcgame >/dev/null 2>&1 || { docker volume create kcgame >/dev/null; docker run --rm -v kcgame:/g -v "$GAME":/src:ro kc-luanti:5.18.1 bash -c "cp -r /src/. /g/"; }
docker create --name kc-sim-server --network kcsim --cpus=$CPUS --memory=4g -v kcgame:/opt/l/games/voxelibre:ro kc-luanti:5.18.1 /opt/l/bin/luantiserver --config /sim/server.conf --world /sim/world --gameid voxelibre >/dev/null
docker cp "$WW/." kc-sim-server:/sim

docker start kc-sim-server >/dev/null
echo "server startuje…"; sleep 25
docker create --name kc-sim-clients --network kcsim --cpus=6 --memory=10g --entrypoint /bin/bash kc-luanti:5.18.1 /clients.sh $N kc-sim-server 4 $VIEW >/dev/null
docker cp "$(cd "$HERE" && pwd -W)/clients.sh" kc-sim-clients:/clients.sh
docker start kc-sim-clients >/dev/null
T0=$(date +%s); CSV="$OUT/$TAG.csv"; echo "t,online,p50,p95,max,srv_cpu,srv_mem_mb" > $CSV
END=$((T0 + N*4 + DUR))
while [ $(date +%s) -lt $END ]; do
  sleep 5
  S=$(docker exec kc-sim-server cat /sim/world/kc/simstats.json 2>/dev/null || echo '{}')
  ST=$(docker stats --no-stream --format '{{.CPUPerc}};{{.MemUsage}}' kc-sim-server 2>/dev/null)
  python - "$S" "$ST" $(( $(date +%s)-T0 )) >> $CSV <<'PY'
import sys,json
try: s=json.loads(sys.argv[1])
except Exception: s={}
cpu,mem=(sys.argv[2].split(';')+['0%','0MiB'])[:2]
m=mem.split('/')[0].strip(); mb=float(''.join(c for c in m if c in '0123456789.'))*(1024 if 'GiB' in m else 1)
print(f"{sys.argv[3]},{s.get('players',0)},{s.get('p50',0):.1f},{s.get('p95',0):.1f},{s.get('max',0):.1f},{cpu.strip('%')},{mb:.0f}")
PY
done
docker logs kc-sim-server 2>&1 | tail -400 > "$OUT/$TAG.server.log"
python - "$(cygpath -m "$CSV")" "$(cygpath -m "$OUT/$TAG.json")" $N $DUR $CPUS $PROFILE <<'PY'
import sys,csv,json
rows=list(csv.DictReader(open(sys.argv[1])))
N=int(sys.argv[3]); full=[r for r in rows if int(r['online'])>=max(1,N-1)]
def q(v,p): v=sorted(v); return v[min(len(v)-1,int(p*(len(v)-1)))] if v else None
f=lambda k,rs:[float(r[k]) for r in rs]
res={"players_requested":N,"duration_s":int(sys.argv[4]),"server_cpus":float(sys.argv[5]),"profile":sys.argv[6],"online_max":max(int(r['online']) for r in rows),"samples":len(rows),"samples_at_full_load":len(full),
 "step_ms_p50_median":q(f('p50',full),.5),"step_ms_p95_median":q(f('p95',full),.5),"step_ms_max_worst":max(f('max',full)) if full else None,"step_ms_max_p95_of_windows":q(f('max',full),.95),
 "server_cpu_pct_avg":sum(f('srv_cpu',full))/len(full) if full else None,"server_mem_mb_max":max(f('srv_mem_mb',rows))}
json.dump(res,open(sys.argv[2],'w'),indent=1); print(json.dumps(res,indent=1))
PY
docker rm -f kc-sim-server kc-sim-clients >/dev/null 2>&1
