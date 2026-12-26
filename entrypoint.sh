#!/usr/bin/env bash
set -Eeuo pipefail

UUID="${UUID:-90dfadc4-7795-4045-b1e7-0f7a2da6c1fa}"
WSPATH="${WSPATH:-/viettel-0d-cdn}"
TRANSPORT="${TRANSPORT:-ws}"
CF_PROTO="${CF_PROTO:-quic}"
EDGE_IP="${EDGE_IP:-4}"
CAP_MBIT="${CAP_MBIT:-0}"

XRAY=/app/xray
CLOUDFLARED=/app/cloudflared
CONFIG=/tmp/xray-config.json
CF_LOG=/tmp/cloudflared-startup.log

# Kiểm tra đầu vào để tránh tạo cấu hình sai.
[[ "$UUID" =~ ^[0-9a-fA-F-]{36}$ ]] || { echo "ERROR: UUID không hợp lệ"; exit 1; }
[[ "$WSPATH" == /* ]] || { echo "ERROR: WSPATH phải bắt đầu bằng /"; exit 1; }
case "$TRANSPORT" in
  ws) T_NET="ws"; T_SET='"wsSettings":{"path":"'"$WSPATH"'","heartbeatPeriod":20}'; T_TYPE="ws" ;;
  httpupgrade) T_NET="httpupgrade"; T_SET='"httpupgradeSettings":{"path":"'"$WSPATH"'"}'; T_TYPE="httpupgrade" ;;
  *) echo "ERROR: TRANSPORT chỉ nhận ws hoặc httpupgrade"; exit 1 ;;
esac

# Railway thường không cấp NET_ADMIN/sysctl trong container.
# Vì vậy không chạy sysctl/tc ở đây: các chỉnh sửa đó không có hiệu lực
# hoặc bị từ chối trong môi trường Railway.

cat > "$CONFIG" <<JSON
{
  "log": {"loglevel": "none"},
  "dns": {
    "servers": ["https+local://1.1.1.1/dns-query"],
    "queryStrategy": "UseIPv4",
    "useSystemHosts": true
  },
  "inbounds": [{
    "port": 8080,
    "listen": "127.0.0.1",
    "protocol": "vless",
    "settings": {
      "clients": [{"id": "$UUID", "level": 0}],
      "decryption": "none"
    },
    "streamSettings": {
      "network": "$T_NET",
      "security": "none",
      $T_SET,
      "sockopt": {"trustedXForwardedFor": ["CF-Connecting-IP"]}
    }
  }],
  "outbounds": [{
    "tag": "direct",
    "protocol": "freedom",
    "settings": {},
    "streamSettings": {
      "sockopt": {
        "domainStrategy": "UseIPv4",
        "tcpFastOpen": true,
        "tcpKeepAliveIdle": 30,
        "tcpKeepAliveInterval": 10,
        "tcpUserTimeout": 15000
      }
    }
  }]
}
JSON

"$XRAY" run -test -c "$CONFIG" >/dev/null 2>&1 || {
  echo "ERROR: Xray config validation failed"
  exit 1
}

# Chạy Xray nền và loại toàn bộ log của tiến trình khỏi Railway runtime logs.
GOGC=200 "$XRAY" run -c "$CONFIG" >/dev/null 2>&1 &
XRAY_PID=$!

cleanup() {
  kill "$XRAY_PID" "${CF_PID:-}" 2>/dev/null || true
  wait 2>/dev/null || true
}
trap cleanup EXIT INT TERM

sleep 1
kill -0 "$XRAY_PID" 2>/dev/null || {
  echo "ERROR: Xray process did not stay running"
  exit 1
}

# Khởi động Cloudflare Quick Tunnel, giữ log trong file tạm để lấy hostname.
DOMAIN=""
attempt=1
while [[ "$attempt" -le 3 && -z "$DOMAIN" ]]; do
  : > "$CF_LOG"
  "$CLOUDFLARED" tunnel \
    --no-autoupdate \
    --protocol "$CF_PROTO" \
    --edge-ip-version "$EDGE_IP" \
    --url http://127.0.0.1:8080 \
    >"$CF_LOG" 2>&1 &
  CF_PID=$!

  for _ in $(seq 1 30); do
    DOMAIN="$(grep -Eo 'https://[A-Za-z0-9.-]+\.trycloudflare\.com' "$CF_LOG" 2>/dev/null | head -n 1 | sed 's#^https://##' || true)"
    [[ -n "$DOMAIN" ]] && break
    kill -0 "$CF_PID" 2>/dev/null || break
    sleep 1
  done

  if [[ -z "$DOMAIN" ]]; then
    kill "$CF_PID" 2>/dev/null || true
    wait "$CF_PID" 2>/dev/null || true
    unset CF_PID
    sleep 2
  fi
  attempt=$((attempt + 1))
done

if [[ -z "$DOMAIN" ]]; then
  echo "ERROR: Không lấy được hostname Cloudflare Quick Tunnel"
  exit 1
fi

# Chỉ in đúng một dòng VLESS URI ra stdout.
ENC_PATH="$(python3 -c 'import os,urllib.parse; print(urllib.parse.quote(os.environ["WSPATH"], safe=""))' 2>/dev/null)" || ENC_PATH="%2Fviettel-0d-cdn"
printf 'vless://%s@www.speedtest.net:443?encryption=none&security=tls&sni=%s&alpn=http%%2F1.1&fp=chrome&type=%s&host=%s&path=%s%%3Fed%%3D2560#Viettel0D-WS\n' \
  "$UUID" "$DOMAIN" "$T_TYPE" "$DOMAIN" "$ENC_PATH"

# Giữ container sống; nếu một trong hai tiến trình chính dừng thì container thoát.
while kill -0 "$XRAY_PID" 2>/dev/null && kill -0 "$CF_PID" 2>/dev/null; do
  sleep 5
done
echo "ERROR: Xray hoặc cloudflared đã dừng"
exit 1
