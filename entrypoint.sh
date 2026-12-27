#!/bin/sh
# Xray Railway Singapore - ban toi uu ping/speed cho trial $5.
# Da do that tren SIM (2 mau moi loai): HTTPUpgrade ping ~90ms, upload
# ~30.6 Mb/s, download ~93.5 Mb/s; WebSocket ping ~101.5ms. Chot HU duy nhat,
# don toan bo tai nguyen cho mot tunnel. TRANSPORT=ws de du phong.
# Format giu nguyen: address www.speedtest.net:443, sni/host domain tunnel.
# Bien: UUID, WS_PATH, CF_PROTO=quic|http2, PASTEFY_API_KEY, PASTEFY_NOTE_ID
# CANH BAO: dung up entrypoint.sh len GitHub public vi chua API key.
set -eu
cd "$(dirname "$0")"

PASTEFY_API_KEY="${PASTEFY_API_KEY:-uKbje1x2bzdF2I084af9oP4ZSqSLSmwzBmGx2ag0St5A7oeTyuyp5DRIz0sK}"
PASTEFY_NOTE_ID="${PASTEFY_NOTE_ID:-xnelWqS5}"
CF_PROTO="${CF_PROTO:-quic}"
WS_PATH="${WS_PATH:-/viettel-0d-cdn}"
TRANSPORT="${TRANSPORT:-httpupgrade}"

if [ -z "${UUID:-}" ]; then
  UUID=$(cat /proc/sys/kernel/random/uuid)
  echo "CANH BAO: chua dat UUID, tu sinh tam: $UUID (dat vao Variables de link khong doi)"
fi

# BBR per-socket neu kernel container co san (khong sua sysctl duoc tren Railway).
# Chi bat khi chac chan co, vi set TCP_CONGESTION loi se lam hong outbound.
CC_JSON=""
if grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null; then
  CC_JSON='"tcpCongestion": "bbr",'
  echo "Congestion control: BBR per-socket"
else
  echo "Congestion control: mac dinh cua kernel (khong co BBR)"
fi

case "$TRANSPORT" in
  ws) T_TYPE="ws"; T_SET="\"wsSettings\": {\"path\": \"$WS_PATH\", \"heartbeatPeriod\": 15}" ;;
  *)  T_TYPE="httpupgrade"; T_SET="\"httpupgradeSettings\": {\"path\": \"$WS_PATH\"}" ;;
esac

cat > /tmp/config.json <<JSON
{
  "log": {"access": "none", "loglevel": "warning"},
  "dns": {
    "servers": ["https+local://1.1.1.1/dns-query", "https+local://8.8.8.8/dns-query"],
    "queryStrategy": "UseIPv4",
    "timeoutMs": 1000,
    "enableParallelQuery": true,
    "serveStale": true,
    "useSystemHosts": true
  },
  "policy": {"levels": {"0": {"handshake": 10, "connIdle": 300, "bufferSize": 256}}},
  "inbounds": [{
      "tag": "vless-in", "port": 8080, "listen": "127.0.0.1", "protocol": "vless",
      "settings": {"clients": [{"id": "$UUID", "level": 0}], "decryption": "none"},
      "streamSettings": {
        "network": "$T_TYPE", "security": "none",
        $T_SET,
        "sockopt": {$CC_JSON "trustedXForwardedFor": ["CF-Connecting-IP"], "tcpKeepAliveIdle": 30, "tcpKeepAliveInterval": 10}
      }
  }],
  "outbounds": [{
    "tag": "direct", "protocol": "freedom",
    "settings": {"domainStrategy": "UseIPv4"},
    "streamSettings": {"sockopt": {
      $CC_JSON
      "tcpFastOpen": true,
      "tcpKeepAliveIdle": 30,
      "tcpKeepAliveInterval": 10,
      "tcpUserTimeout": 15000
    }}
  }]
}
JSON

./xray run -test -c /tmp/config.json >/dev/null
echo "Xray config OK | transport=$T_TYPE:8080 | region=${RAILWAY_REPLICA_REGION:-local}"
ENCPATH=$(printf '%s' "$WS_PATH" | sed 's|/|%2F|g')

./xray run -c /tmp/config.json &
XRAY_PID=$!
CF1_PID=""; D1=""
cleanup() { kill $XRAY_PID ${CF1_PID:-} 2>/dev/null || true; }
trap 'cleanup; exit 0' INT TERM

# start_tunnel <proto> <port> <logfile> ; dat CF_PID_TMP + DOMAIN_TMP
start_tunnel() {
  : > "$3"
  GOGC=200 GOMEMLIMIT=96MiB ./cloudflared tunnel --no-autoupdate --ha-connections 4 \
    --protocol "$1" --edge-ip-version 4 \
    --quic-connection-level-flow-control-limit=33554432 \
    --quic-stream-level-flow-control-limit=8388608 \
    --url "http://127.0.0.1:$2" > "$3" 2>&1 &
  CF_PID_TMP=$!
  DOMAIN_TMP=""
  i=0
  while [ $i -lt 60 ]; do
    D=$(grep -oE '[a-z]+(-[a-z]+)+\.trycloudflare\.com' "$3" | grep -v '^api\.' | head -1 || true)
    if [ -n "$D" ]; then
      DOMAIN_TMP="$D"
      j=0
      while [ $j -lt 15 ]; do
        grep -q "Registered tunnel connection" "$3" && return 0
        kill -0 $CF_PID_TMP 2>/dev/null || return 1
        sleep 1; j=$((j+1))
      done
      return 0
    fi
    kill -0 $CF_PID_TMP 2>/dev/null || return 1
    sleep 1; i=$((i+1))
  done
  return 1
}

bring_up() { # <port> <logfile>
  if start_tunnel "$CF_PROTO" "$1" "$2"; then return 0; fi
  kill ${CF_PID_TMP:-} 2>/dev/null || true; wait ${CF_PID_TMP:-} 2>/dev/null || true
  if [ "$CF_PROTO" != "http2" ]; then
    echo "Tunnel port $1 ($CF_PROTO) khong len, thu http2..."
    sleep 2
    if start_tunnel http2 "$1" "$2"; then return 0; fi
    kill ${CF_PID_TMP:-} 2>/dev/null || true; wait ${CF_PID_TMP:-} 2>/dev/null || true
  fi
  return 1
}

publish_links() {
  L1="vless://${UUID}@www.speedtest.net:443?encryption=none&security=tls&sni=${D1}&alpn=http%2F1.1&fp=chrome&type=${T_TYPE}&host=${D1}&path=${ENCPATH}%3Fed%3D2560#%F0%9F%87%B8%F0%9F%87%AC%20Viettel0D-SG"
  echo "================ LINK VLESS ================"
  echo "$L1"
  echo "============================================"
  printf '{"content": "%s\\n"}' "$L1" > /tmp/pastefy.json
  attempt=1
  while [ $attempt -le 3 ]; do
    CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -X PUT \
      -H "Authorization: Bearer $PASTEFY_API_KEY" \
      -H "Content-Type: application/json" \
      --data-binary @/tmp/pastefy.json \
      "https://pastefy.app/api/v2/paste/$PASTEFY_NOTE_ID" 2>/dev/null) || CODE=000
    echo "Pastefy update note $PASTEFY_NOTE_ID: HTTP $CODE (lan $attempt/3)"
    case "$CODE" in 2*) return 0 ;; esac
    [ $attempt -lt 3 ] && sleep $((attempt * 3))
    attempt=$((attempt + 1))
  done
  echo "Pastefy chua cap nhat duoc, watchdog se thu lai sau 60s."
  return 1
}

if ! bring_up 8080 /tmp/cf1.log; then echo "LOI tunnel:"; cat /tmp/cf1.log; cleanup; exit 1; fi
CF1_PID=$CF_PID_TMP; D1=$DOMAIN_TMP
PUBLISH_OK=0; publish_links && PUBLISH_OK=1
RETRY_TICKS=0

while true; do
  if ! kill -0 $XRAY_PID 2>/dev/null; then
    echo "Xray da dung, thoat de Railway restart."; cleanup; exit 1
  fi
  if ! kill -0 ${CF1_PID:-} 2>/dev/null; then
    echo "Tunnel chet, dung lai..."
    if bring_up 8080 /tmp/cf1.log; then CF1_PID=$CF_PID_TMP; D1=$DOMAIN_TMP; PUBLISH_OK=0; publish_links && PUBLISH_OK=1; RETRY_TICKS=0
    else echo "LOI dung lai tunnel:"; cat /tmp/cf1.log; cleanup; exit 1; fi
  fi
  if [ "$PUBLISH_OK" = "0" ]; then
    RETRY_TICKS=$((RETRY_TICKS + 1))
    if [ $RETRY_TICKS -ge 12 ]; then
      RETRY_TICKS=0
      publish_links && PUBLISH_OK=1
    fi
  fi
  sleep 5
done
