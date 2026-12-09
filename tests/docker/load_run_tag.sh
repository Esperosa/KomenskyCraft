#!/bin/bash
# Zátěžový test v Dockeru s aktivními boty (těžba, stavění, boj s moby, chat, truhly) nebo minihrou.
# Použití: load_run.sh <hráči> <doba_s> <cpu> <dohled> <režim: activity|game|idle> <tag> [netem]
#   netem např. "delay 60ms 15ms loss 2%" (zhoršená síť klient<->server, oba směry)
set -e
export MSYS_NO_PATHCONV=1
N=${1:-30}; DUR=${2:-300}; CPUS=${3:-2}; VIEW=${4:-90}; MODE=${5:-activity}; TAG=${6:-load}; NETEM=${7:-}
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
OUT="$HERE/../sim_results"; mkdir -p "$OUT"
W="$HERE/../sim_work_$TAG"; rm -rf "$W"; mkdir -p "$W/world/worldmods" "$W/world/kc"; WW="$(cd "$W" && pwd -W)"
for m in "$ROOT"/luanti/worlds/kc/worldmods/kc_*; do cp -r "$m" $W/world/worldmods/; done
cp -r "$HERE/kc_testbots" $W/world/worldmods/
printf 'gameid = voxelibre\nbackend = sqlite3\nplayer_backend = sqlite3\nauth_backend = sqlite3\nmod_storage_backend = sqlite3\nworld_name = sim\n' > $W/world/world.mt
echo '{"registration_open":true,"registration_code":"","pvp":false}' > $W/world/kc/config.json
echo 1 > $W/world/kc/testmode; echo ok > $W/world/kc/pregen.done
[ "$MODE" = game ] && echo 1 > $W/world/kc/gametest
grep -v -E '^(port|bind_address|max_users|enable_pvp|mapgen_limit)\b' "$ROOT/dist/KomenskyCraft/data/server.conf" > $W/server.conf || true
printf 'port = 30000\nbind_address = 0.0.0.0\nmax_users = 60\nserver_announce = false\nmapgen_limit = 2500\nfixed_map_seed = 20261208\nenable_pvp = true\nkc_test_bots = %s\nkc_test_activity = %s\nkc_test_scen = load\nkc_test_mortal = %s\n' $N $([ "$MODE" = activity ] && echo true || echo false) false >> $W/server.conf
if [ -n "$EXTRA_CONF" ]; then printf "%b
" "$EXTRA_CONF" >> $W/server.conf; fi
GAME="$(cd "$ROOT/dist/KomenskyCraft/runtime/luanti/games/voxelibre" && pwd -W)"
docker rm -f kc-$TAG-server kc-$TAG-clients >/dev/null 2>&1 || true
docker network create kcsim_$TAG >/dev/null 2>&1 || true
docker volume inspect kcgame >/dev/null 2>&1 || { docker volume create kcgame >/dev/null; docker run --rm -v kcgame:/g -v "$GAME":/src:ro kc-luanti:5.18.1 bash -c "cp -r /src/. /g/"; }
docker create --name kc-$TAG-server --network kcsim_$TAG --cpus=$CPUS --memory=2g --cap-add=NET_ADMIN -v kcgame:/opt/l/games/voxelibre:ro kc-luanti:5.18.1 /opt/l/bin/luantiserver --config /sim/server.conf --world /sim/world --gameid voxelibre >/dev/null
docker cp "$WW/." kc-$TAG-server:/sim
docker start kc-$TAG-server >/dev/null
sleep 22
if [ -n "$NETEM" ]; then docker exec -u 0 kc-$TAG-server bash -c "apt-get update -qq >/dev/null 2>&1; apt-get install -y -qq iproute2 >/dev/null 2>&1; tc qdisc replace dev eth0 root netem $NETEM"; fi
docker create --name kc-$TAG-clients --network kcsim_$TAG --cpus=6 --memory=10g --cap-add=NET_ADMIN --entrypoint /bin/bash kc-luanti:5.18.1 /clients.sh $N kc-$TAG-server 2 $VIEW "$NETEM" >/dev/null
docker cp "$(cd "$HERE" && pwd -W)/clients.sh" kc-$TAG-clients:/clients.sh
docker start kc-$TAG-clients >/dev/null
T0=$(date +%s); CSV="$OUT/$TAG.csv"; echo "t,online,p50,p95,max,srv_cpu,srv_mem_mb,rx,tx" > $CSV
END=$((T0 + N*2 + 30 + DUR))
while [ $(date +%s) -lt $END ]; do
  sleep 5
  S=$(docker exec kc-$TAG-server cat /sim/world/kc/simstats.json 2>/dev/null || echo '{}')
  ST=$(docker stats --no-stream --format '{{.CPUPerc}};{{.MemUsage}}' kc-$TAG-server 2>/dev/null)
  NET=$(docker exec kc-$TAG-server awk '/eth0/{gsub(":"," ");print $2";"$10}' /proc/net/dev 2>/dev/null)
  python - "$S" "$ST" "$NET" $(( $(date +%s)-T0 )) >> $CSV <<'PY'
import sys,json
try: s=json.loads(sys.argv[1])
except Exception: s={}
cpu,mem=(sys.argv[2].split(';')+['0%','0MiB'])[:2]
m=mem.split('/')[0].strip(); mb=float(''.join(c for c in m if c in '0123456789.') or 0)*(1024 if 'GiB' in m else 1)
rx,tx=(sys.argv[3].split(';')+['0','0'])[:2]
print(f"{sys.argv[4]},{s.get('players',0)},{s.get('p50',0):.1f},{s.get('p95',0):.1f},{s.get('max',0):.1f},{cpu.strip('%')},{mb:.0f},{rx},{tx}")
PY
done
docker exec kc-$TAG-server cat /sim/world/kc/activity.json > "$OUT/$TAG.activity.json" 2>/dev/null || echo '{}' > "$OUT/$TAG.activity.json"
docker exec kc-$TAG-server cat /sim/world/kc/gametest_result.json > "$OUT/$TAG.gametest.json" 2>/dev/null || true
docker cp kc-$TAG-server:/sim/world/profiler "$OUT/$TAG.profiler" >/dev/null 2>&1 || true
docker logs kc-$TAG-server 2>&1 > "$OUT/$TAG.server.full.log" || true
grep -cE "leaves game|timed out" "$OUT/$TAG.server.full.log" > "$OUT/$TAG.leaves.txt" || echo 0 > "$OUT/$TAG.leaves.txt"
grep -cE "ERROR\[|stack traceback" "$OUT/$TAG.server.full.log" > "$OUT/$TAG.errors.txt" || echo 0 > "$OUT/$TAG.errors.txt"
grep -E "ERROR\[|attempt to" "$OUT/$TAG.server.full.log" | head -20 > "$OUT/$TAG.errors.log" || true
docker exec kc-$TAG-clients bash -c 'for f in /tmp/bot*/out.log; do a=$(grep -m1 "Connected to" $f | cut -c1-19); b=$(grep -m1 "joined the game" $f | cut -c1-19); echo "$f|$a|$b"; done' > "$OUT/$TAG.joins.txt" 2>/dev/null || true
python - "$(cygpath -m "$CSV")" "$(cygpath -m "$OUT/$TAG.json")" $N $DUR $CPUS "$MODE" "$VIEW" "$NETEM" "$(cygpath -m "$OUT/$TAG.leaves.txt")" "$(cygpath -m "$OUT/$TAG.errors.txt")" "$(cygpath -m "$OUT/$TAG.activity.json")" "$(cygpath -m "$OUT/$TAG.joins.txt")" <<'PY'
import sys,csv,json,datetime
rows=list(csv.DictReader(open(sys.argv[1])))
N=int(sys.argv[3]); full=[r for r in rows if int(r['online'])>=max(1,N-1)]
def q(v,p): v=sorted(v); return v[min(len(v)-1,int(p*(len(v)-1)))] if v else None
f=lambda k,rs:[float(r[k]) for r in rs]
res={"players":N,"duration_s":int(sys.argv[4]),"server_cpus":float(sys.argv[5]),"mode":sys.argv[6],"view":int(sys.argv[7]),"netem":sys.argv[8],
 "online_max":max(int(r['online']) for r in rows),"samples_full":len(full),
 "step_p50_ms":q(f('p50',full),.5),"step_p95_ms_median":q(f('p95',full),.5),"step_p95_ms_worst":max(f('p95',full)) if full else None,"step_max_ms_worst":max(f('max',full)) if full else None,
 "step_max_p95_windows":q(f('max',full),.95),"windows_over_200ms":sum(1 for r in full if float(r['max'])>200),"windows_over_500ms":sum(1 for r in full if float(r['max'])>500),
 "server_cpu_avg_pct":sum(f('srv_cpu',full))/len(full) if full else None,"server_mem_max_mb":max(f('srv_mem_mb',rows)),
 "leaves_or_timeouts":int(open(sys.argv[9]).read().strip() or 0),"server_errors":int(open(sys.argv[10]).read().strip() or 0)}
if len(full)>3:
    a,b=full[0],full[-1]; dt=float(b['t'])-float(a['t'])
    if dt>0:
        res["net_down_kbit_per_player_s"]=(float(b['tx'])-float(a['tx']))*8/1000/dt/N  # server->clients
        res["net_up_kbit_per_player_s"]=(float(b['rx'])-float(a['rx']))*8/1000/dt/N
    # trend paměti a kroku v první a druhé polovině
    h=len(full)//2
    res["mem_first_half_mb"]=sum(f('srv_mem_mb',full[:h]))/max(1,h); res["mem_second_half_mb"]=sum(f('srv_mem_mb',full[h:]))/max(1,len(full)-h)
    res["p95_first_half"]=q(f('p95',full[:h]),.5); res["p95_second_half"]=q(f('p95',full[h:]),.5)
try: res["activity"]=json.load(open(sys.argv[11]))
except Exception: pass
# doby připojení
ds=[]
try:
    for l in open(sys.argv[12]):
        p=l.strip().split('|')
        if len(p)==3 and p[1] and p[2]:
            t1=datetime.datetime.strptime(p[1],'%Y-%m-%d %H:%M:%S'); t2=datetime.datetime.strptime(p[2],'%Y-%m-%d %H:%M:%S'); ds.append((t2-t1).total_seconds())
except Exception: pass
if ds: res["join_time_s"]={"n":len(ds),"median":q(ds,.5),"max":max(ds)}
json.dump(res,open(sys.argv[2],'w'),indent=1); print(json.dumps(res,indent=1))
PY
docker rm -f kc-$TAG-server kc-$TAG-clients >/dev/null 2>&1; docker network rm kcsim_$TAG >/dev/null 2>&1 || true
