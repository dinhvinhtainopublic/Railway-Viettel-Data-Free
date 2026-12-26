#!/bin/sh
# Xray Railway Singapore.
# Format theo yeu cau cua ban, KHONG dung Cloudflare:
#   address = www.speedtest.net:443 (khong doi)
#   sni/host = domain Railway, Xray nghe thang tren PORT cua Railway.
# Bien moi truong (Variables tren Railway):
#   UUID, WS_PATH=/viettel-0d-cdn, TRANSPORT=httpupgrade|ws, ADDRESS=www.speedtest.net
#   PASTEFY_API_KEY + PASTEFY_NOTE_ID (mac dinh da dien san; CANH BAO dung
#   up entrypoint.sh len GitHub public vi chua API key)
set -eu
cd "$(dirname "$0")"

PASTEFY_API_KEY="${PASTEFY_API_KEY:-uKbje1x2bzdF2I084af9oP4ZSqSLSmwzBmGx2ag0St5A7oeTyuyp5DRIz0sK}"
PASTEFY_NOTE_ID="${PASTEFY_NOTE_ID:-xnelWqS5}"
ADDRESS="${ADDRESS:-www.speedtest.net}"
WS_PATH="${WS_PATH:-/viettel-0d-cdn}"
TRANSPORT="${TRANSPORT:-httpupgrade}"

PORT="${PORT:-8080}"; LISTEN="0.0.0.0"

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
echo "Xray config OK | address=$ADDRESS | transport=$T_TYPE | listen=$LISTEN:$PORT | region=${RAILWAY_REPLICA_REGION:-local}"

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

DOMAIN="${RAILWAY_PUBLIC_DOMAIN:-}"
if [ -n "$DOMAIN" ]; then
  publish_link "vless://${UUID}@${ADDRESS}:443?encryption=none&security=tls&sni=${DOMAIN}&alpn=http%2F1.1&fp=chrome&type=${T_TYPE}&host=${DOMAIN}&path=${ENCPATH}%3Fed%3D2560#Viettel0D-WS"
else
  echo "Chua co RAILWAY_PUBLIC_DOMAIN. Vao Settings > Networking > Generate Domain roi redeploy,"
  echo "link VLESS (address $ADDRESS, sni domain Railway) se in o day va tu len Pastefy."
fi

exec ./xray run -c /tmp/config.json
