#!/bin/bash
# Bezpečnostní kontrola zvenčí sítě (z kontejneru): co je dostupné z LAN a co ne. Použití: security_test.sh <IP>
IP=${1:-192.168.1.133}; P=0; F=0
ok(){ echo "PASS  $1"; P=$((P+1)); }; bad(){ echo "FAIL  $1"; F=$((F+1)); }
code(){ curl -sk -o /dev/null -w '%{http_code}' --max-time 8 "$@"; }
# 1 administrace není dostupná z LAN
timeout 5 bash -c "echo > /dev/tcp/$IP/8099" 2>/dev/null && bad "admin port 8099 dostupný z LAN" || ok "admin port 8099 není dostupný z LAN"
# 2 admin API na veřejném portu
for p in /api/act/stop /api/act/quit /api/state /api/hw /api/export /api/import /api/log/luanti; do
  c=$(code -X POST https://$IP:8443$p); [ "$c" = 404 ] || [ "$c" = 405 ] && ok "veřejný port nevystavuje $p ($c)" || { c2=$(code https://$IP:8443$p); [ "$c2" = 404 ] && ok "veřejný port nevystavuje $p (GET $c2)" || bad "$p -> $c/$c2"; }
done
# 3 path traversal
for u in "/play/../../data/certs/server.key" "/play/%2e%2e/%2e%2e/data/certs/server.key" "/play/..%2f..%2fdata%2fcerts%2fserver.key" "/play/%252e%252e/data/server.conf" "/..%5c..%5cdata%5cconfig.json"; do
  body=$(curl -sk --path-as-is --max-time 8 "https://$IP:8443$u"); echo "$body" | grep -q "PRIVATE KEY\|world_name\|admin_name" && bad "únik souboru přes $u" || ok "bez úniku přes $u"
done
# 4 HTTP 8080 nenabízí API ani klíč
body=$(curl -s --max-time 8 http://$IP:8080/ca.crt); echo "$body" | grep -q "PRIVATE" && bad "ca.crt obsahuje soukromý klíč" || ok "ca.crt neobsahuje soukromý klíč"
echo "$body" | grep -q "BEGIN CERTIFICATE" && ok "ca.crt je certifikát" || bad "ca.crt není certifikát"
[ "$(code http://$IP:8080/api/state)" = 307 ] && ok "HTTP 8080: /api/state jen přesměrováno" || bad "HTTP 8080 /api/state"
# 5 hlavičky
H=$(curl -skI --max-time 8 https://$IP:8443/)
for h in cross-origin-opener-policy cross-origin-embedder-policy x-content-type-options; do echo "$H" | grep -qi "^$h" && ok "hlavička $h" || bad "chybí hlavička $h"; done
# 6 TLS
for v in tls1 tls1_1; do echo | timeout 8 openssl s_client -connect $IP:8443 -$v >/dev/null 2>&1 && bad "TLS $v povoleno" || ok "TLS $v odmítnuto"; done
echo | timeout 8 openssl s_client -connect $IP:8443 -tls1_3 >/dev/null 2>&1 && ok "TLS 1.3 funguje (TLS 1.2 server nenabízí – jen moderní prohlížeče)" || bad "TLS 1.3 nefunguje"
# 7 neplatné vstupy
[ "$(code "https://$IP:8443/api/qr?text=$(head -c 5000 /dev/zero | tr '\0' A)")" != 500 ] && ok "QR s dlouhým vstupem nespadne" || bad "QR 500"
S=$(curl -sk --max-time 8 https://$IP:8443/api/stats); echo "$S" | grep -qE '"(dug|placed|playtime|coins|crafted|quests|distance)"' && bad "veřejné /api/stats obsahuje osobní statistiky" || ok "veřejné /api/stats neobsahuje osobní statistiky"
[ "$(code https://$IP:8443/api/status)" = 200 ] && ok "server po testech žije" || bad "server neodpovídá"
echo "VÝSLEDEK: $P prošlo, $F selhalo"
