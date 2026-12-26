#!/bin/sh
# Xray Railway Singapore.
# Dung Cloudflare Quick Tunnel tam (trycloudflare):
#   address = www.speedtest.net:443 (khong doi)
#   sni/host = domain trycloudflare, Xray nghe 127.0.0.1:8080 sau tunnel.
#   Khong can Generate Domain tren Railway.
# Bien moi truong (Variables tren Railway):
#   UUID, WS_PATH=/viettel-0d-cdn, TRANSPORT=httpupgrade|ws, CF_PROTO=quic|http2
#   PASTEFY_API_KEY + PASTEFY_NOTE_ID (mac dinh da dien san; CANH BAO dung
#   up entrypoint.sh len GitHub public vi chua API key)
set -eu
cd "$(dirname "$0")"

PASTEFY_API_KEY="${PASTEFY_API_KEY:-uKbje1x2bzdF2I084af9oP4ZSqSLSmwzBmGx2ag0St5A7oeTyuyp5DRIz0sK}"
PASTEFY_NOTE_ID="${PASTEFY_NOTE_ID:-xnelWqS5}"
CF_PROTO="${CF_PROTO:-quic}"
WS_PATH="${WS_PATH:-/viettel-0d-cdn}"
TRANSPORT="${TRANSPORT:-httpupgrade}"

PORT=8080; LISTEN="127.0.0.1"

if [ -z "${UUID:-}" ]; then
  UUID=$(cat /proc/sys/kernel/random/uuid)
  echo "CANH BAO: chua dat bien UUID, da tu sinh UUID tam: $UUID"
  echo "Hay dat UUID nay vao Variables tren Railway de link khong doi sau restart."
fi

case "$TRANSPORT" in
  ws)  T_TYPE="ws";          T_SET="\"wsSettings\": {\"path\": \"$WS_PATH\", \"heartbeatPeriod\": 15}" ;;
  *)   T_TYPE="httpupgrade"; T_SET="\"httpupgradeSettings\": {\"path\": \"$WS_PATH\"}" ;;
esac

cat > /tmp/config.json <<JSON
{
  "log": {"access": "none", "loglevel": "warning"},
  "dns": {
    "servers": ["https+local://1.1.1.1/dns-query"],
    "queryStrategy": "UseIPv4",
    "timeoutMs": 1500,
    "enableParallelQuery": true,
    "serveStale": true,
    "useSystemHosts": true
  },
  "policy": {"levels": {"0": {"handshake": 15, "connIdle": 300, "bufferSize": 256}}},
  "inbounds": [{
    "tag": "vless-in",
    "port": $PORT,
    "listen": "$LISTEN",
    "protocol": "vless",
    "settings": {"clients": [{"id": "$UUID", "level": 0}], "decryption": "none"},
    "streamSettings": {
      "network": "$T_TYPE",
      "security": "none",
      $T_SET,
      "sockopt": {"trustedXForwardedFor": ["CF-Connecting-IP"], "tcpKeepAliveIdle": 30, "tcpKeepAliveInterval": 10}
    }
  }],
  "outbounds": [{
    "tag": "direct",
    "protocol": "freedom",
    "settings": {"domainStrategy": "UseIPv4"},
    "streamSettings": {"sockopt": {
      "tcpFastOpen": true,
      "tcpKeepAliveIdle": 30,
      "tcpKeepAliveInterval": 10,
      "tcpUserTimeout": 15000
    }}
  }]
}
JSON

./xray run -test -c /tmp/config.json >/dev/null
echo "Xray config OK | cloudflare-tunnel | transport=$T_TYPE | listen=$LISTEN:$PORT | region=${RAILWAY_REPLICA_REGION:-local}"

ENCPATH=$(printf '%s' "$WS_PATH" | sed 's|/|%2F|g')

publish_link() {
  LINK="$1"
  echo "================ LINK VLESS ================"
  echo "$LINK"
  echo "============================================"
  printf '{"content": "%s\\n"}' "$LINK" > /tmp/pastefy.json
  CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 -X PUT \
    -H "Authorization: Bearer $PASTEFY_API_KEY" \
    -H "Content-Type: application/json" \
    --data-binary @/tmp/pastefy.json \
    "https://pastefy.app/api/v2/paste/$PASTEFY_NOTE_ID" 2>/dev/null) || CODE=000
  echo "Pastefy update note $PASTEFY_NOTE_ID: HTTP $CODE"
}

./xray run -c /tmp/config.json &
XRAY_PID=$!
trap 'kill $XRAY_PID ${CF_PID:-} 2>/dev/null || true' INT TERM

start_tunnel() {
  : > /tmp/cloudflared.log
  GOGC=200 GOMEMLIMIT=96MiB ./cloudflared tunnel --no-autoupdate --ha-connections 2 \
    --protocol "$1" --edge-ip-version 4 \
    --quic-connection-level-flow-control-limit=16777216 \
    --url http://127.0.0.1:8080 > /tmp/cloudflared.log 2>&1 &
  CF_PID=$!
  i=0
  while [ $i -lt 60 ]; do
    D=$(grep -oE '[a-z]+(-[a-z]+)+\.trycloudflare\.com' /tmp/cloudflared.log | grep -v '^api\.' | head -1 || true)
    [ -n "$D" ] && { echo "$D"; return 0; }
    kill -0 $CF_PID 2>/dev/null || return 1
    sleep 1; i=$((i+1))
  done
  return 1
}

D=$(start_tunnel "$CF_PROTO") || D=""
if [ -z "$D" ] && [ "$CF_PROTO" != "http2" ]; then
  echo "Tunnel $CF_PROTO khong len, thu lai bang http2..."
  kill ${CF_PID:-} 2>/dev/null || true; sleep 2
  D=$(start_tunnel http2) || D=""
fi
if [ -z "$D" ]; then
  echo "LOI: khong tao duoc Cloudflare Tunnel tam. Log:"
  cat /tmp/cloudflared.log
  kill $XRAY_PID 2>/dev/null || true
  exit 1
fi

publish_link "vless://${UUID}@www.speedtest.net:443?encryption=none&security=tls&sni=${D}&alpn=http%2F1.1&fp=chrome&type=${T_TYPE}&host=${D}&path=${ENCPATH}%3Fed%3D2560#Viettel0D-WS"

wait $XRAY_PID
