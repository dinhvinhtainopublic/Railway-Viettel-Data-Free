#!/bin/sh
# Xray Railway Singapore - ban toi uu ping/speed cho trial $5.
# Hai transport song song, moi cai mot Cloudflare Quick Tunnel tam:
#   - HTTPUpgrade (8080): it CPU nhat, throughput cao nhat
#   - WebSocket   (8081): early-data tot, on dinh qua CF
# Pastefy nhan 2 link, app client bat urltest/auto se tu chon ping thap nhat.
# Format giu nguyen: address www.speedtest.net:443, sni/host domain tunnel.
# Bien: UUID, WS_PATH, CF_PROTO=quic|http2, PASTEFY_API_KEY, PASTEFY_NOTE_ID
# CANH BAO: dung up entrypoint.sh len GitHub public vi chua API key.
set -eu
cd "$(dirname "$0")"

PASTEFY_API_KEY="${PASTEFY_API_KEY:-uKbje1x2bzdF2I084af9oP4ZSqSLSmwzBmGx2ag0St5A7oeTyuyp5DRIz0sK}"
PASTEFY_NOTE_ID="${PASTEFY_NOTE_ID:-xnelWqS5}"
CF_PROTO="${CF_PROTO:-quic}"
WS_PATH="${WS_PATH:-/viettel-0d-cdn}"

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
  "policy": {"levels": {"0": {"handshake": 10, "connIdle": 300, "bufferSize": 128}}},
  "inbounds": [
    {
      "tag": "vless-hu", "port": 8080, "listen": "127.0.0.1", "protocol": "vless",
      "settings": {"clients": [{"id": "$UUID", "level": 0}], "decryption": "none"},
      "streamSettings": {
        "network": "httpupgrade", "security": "none",
        "httpupgradeSettings": {"path": "$WS_PATH"},
        "sockopt": {$CC_JSON "trustedXForwardedFor": ["CF-Connecting-IP"], "tcpKeepAliveIdle": 30, "tcpKeepAliveInterval": 10}
      }
    },
    {
      "tag": "vless-ws", "port": 8081, "listen": "127.0.0.1", "protocol": "vless",
      "settings": {"clients": [{"id": "$UUID", "level": 0}], "decryption": "none"},
      "streamSettings": {
        "network": "ws", "security": "none",
        "wsSettings": {"path": "$WS_PATH", "heartbeatPeriod": 15},
        "sockopt": {$CC_JSON "trustedXForwardedFor": ["CF-Connecting-IP"], "tcpKeepAliveIdle": 30, "tcpKeepAliveInterval": 10}
      }
    }
  ],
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
echo "Xray config OK | HU:8080 + WS:8081 | region=${RAILWAY_REPLICA_REGION:-local}"
ENCPATH=$(printf '%s' "$WS_PATH" | sed 's|/|%2F|g')

./xray run -c /tmp/config.json &
XRAY_PID=$!
CF1_PID=""; CF2_PID=""; D1=""; D2=""
cleanup() { kill $XRAY_PID ${CF1_PID:-} ${CF2_PID:-} 2>/dev/null || true; }
trap 'cleanup; exit 0' INT TERM

# start_tunnel <proto> <port> <logfile> ; dat CF_PID_TMP + DOMAIN_TMP
start_tunnel() {
  : > "$3"
  GOGC=200 GOMEMLIMIT=64MiB ./cloudflared tunnel --no-autoupdate --ha-connections 4 \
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
  L1="vless://${UUID}@www.speedtest.net:443?encryption=none&security=tls&sni=${D1}&alpn=http%2F1.1&fp=chrome&type=httpupgrade&host=${D1}&path=${ENCPATH}%3Fed%3D2560#Railway-SG-HU"
  L2="vless://${UUID}@www.speedtest.net:443?encryption=none&security=tls&sni=${D2}&alpn=http%2F1.1&fp=chrome&type=ws&host=${D2}&path=${ENCPATH}%3Fed%3D2560#Railway-SG-WS"
  echo "================ LINK VLESS (HU nhanh nhat / WS du phong) ================"
  echo "$L1"
  echo "$L2"
  echo "=========================================================================="
  printf '{"content": "%s\\n%s\\n"}' "$L1" "$L2" > /tmp/pastefy.json
  CODE=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 -X PUT \
    -H "Authorization: Bearer $PASTEFY_API_KEY" \
    -H "Content-Type: application/json" \
    --data-binary @/tmp/pastefy.json \
    "https://pastefy.app/api/v2/paste/$PASTEFY_NOTE_ID" 2>/dev/null) || CODE=000
  echo "Pastefy update note $PASTEFY_NOTE_ID (2 link): HTTP $CODE"
}

if ! bring_up 8080 /tmp/cf1.log; then echo "LOI tunnel HU:"; cat /tmp/cf1.log; cleanup; exit 1; fi
CF1_PID=$CF_PID_TMP; D1=$DOMAIN_TMP
if ! bring_up 8081 /tmp/cf2.log; then echo "LOI tunnel WS:"; cat /tmp/cf2.log; cleanup; exit 1; fi
CF2_PID=$CF_PID_TMP; D2=$DOMAIN_TMP
publish_links

while true; do
  if ! kill -0 $XRAY_PID 2>/dev/null; then
    echo "Xray da dung, thoat de Railway restart."; cleanup; exit 1
  fi
  if ! kill -0 ${CF1_PID:-} 2>/dev/null; then
    echo "Tunnel HU chet, dung lai..."
    if bring_up 8080 /tmp/cf1.log; then CF1_PID=$CF_PID_TMP; D1=$DOMAIN_TMP; publish_links
    else echo "LOI dung lai tunnel HU:"; cat /tmp/cf1.log; cleanup; exit 1; fi
  fi
  if ! kill -0 ${CF2_PID:-} 2>/dev/null; then
    echo "Tunnel WS chet, dung lai..."
    if bring_up 8081 /tmp/cf2.log; then CF2_PID=$CF_PID_TMP; D2=$DOMAIN_TMP; publish_links
    else echo "LOI dung lai tunnel WS:"; cat /tmp/cf2.log; cleanup; exit 1; fi
  fi
  sleep 5
done
