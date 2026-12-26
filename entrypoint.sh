#!/bin/sh
# Xray Railway Singapore: VLESS + HTTPUpgrade sau domain HTTPS cua Railway.
# Bien moi truong (Variables tren Railway):
#   UUID            (nen dat co dinh; khong dat thi tu sinh moi lan restart)
#   WS_PATH         mac dinh /viettel-0d-cdn
#   TRANSPORT       httpupgrade (nhanh nhat) | ws (du phong)
#   PASTEFY_API_KEY + PASTEFY_NOTE_ID  (mac dinh da dien san, tu cap nhat
#                                       link len Pastefy sau moi lan deploy.
#                                       CANH BAO: dung up entrypoint.sh len
#                                       GitHub public vi chua API key.)
set -eu
cd "$(dirname "$0")"

PASTEFY_API_KEY="${PASTEFY_API_KEY:-uKbje1x2bzdF2I084af9oP4ZSqSLSmwzBmGx2ag0St5A7oeTyuyp5DRIz0sK}"
PASTEFY_NOTE_ID="${PASTEFY_NOTE_ID:-xnelWqS5}"
PORT="${PORT:-8080}"
WS_PATH="${WS_PATH:-/viettel-0d-cdn}"
TRANSPORT="${TRANSPORT:-httpupgrade}"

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
    "listen": "0.0.0.0",
    "protocol": "vless",
    "settings": {"clients": [{"id": "$UUID", "level": 0}], "decryption": "none"},
    "streamSettings": {
      "network": "$T_TYPE",
      "security": "none",
      $T_SET,
      "sockopt": {"tcpKeepAliveIdle": 30, "tcpKeepAliveInterval": 10}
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
echo "Xray config OK | transport=$T_TYPE | port=$PORT | region=${RAILWAY_REPLICA_REGION:-local}"

DOMAIN="${RAILWAY_PUBLIC_DOMAIN:-}"
if [ -n "$DOMAIN" ]; then
  ENCPATH=$(printf '%s' "$WS_PATH" | sed 's|/|%2F|g')
  LINK="vless://${UUID}@${DOMAIN}:443?encryption=none&security=tls&sni=${DOMAIN}&alpn=http%2F1.1&fp=chrome&type=${T_TYPE}&host=${DOMAIN}&path=${ENCPATH}%3Fed%3D2560#Railway-SG"
  echo "================ LINK VLESS ================"
  echo "$LINK"
  echo "============================================"
  if [ -n "${PASTEFY_API_KEY:-}" ] && [ -n "${PASTEFY_NOTE_ID:-}" ]; then
    printf '{"content": "%s\\n"}' "$LINK" > /tmp/pastefy.json
    CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 -X PUT \
      -H "Authorization: Bearer $PASTEFY_API_KEY" \
      -H "Content-Type: application/json" \
      --data-binary @/tmp/pastefy.json \
      "https://pastefy.app/api/v2/paste/$PASTEFY_NOTE_ID" 2>/dev/null) || CODE=000
    echo "Pastefy update note $PASTEFY_NOTE_ID: HTTP $CODE"
  fi
else
  echo "Chua co RAILWAY_PUBLIC_DOMAIN. Vao Settings > Networking > Generate Domain,"
  echo "roi redeploy, link VLESS se in o day trong Deploy Logs."
fi

exec ./xray run -c /tmp/config.json
