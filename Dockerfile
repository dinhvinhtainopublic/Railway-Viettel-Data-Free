FROM debian:bookworm-slim

ARG TARGETARCH=amd64
ARG XRAY_URL=https://github.com/dinhvinhtainopublic/xraythehemoi/releases/latest/download/Xray-linux-64.zip

ENV DEBIAN_FRONTEND=noninteractive
WORKDIR /app

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl unzip bash \
 && rm -rf /var/lib/apt/lists/*

# Railway mặc định chạy amd64. Bản XrayMaxSpeed trong URL tùy chỉnh là bản x86_64.
RUN test "$TARGETARCH" = "amd64" \
 && curl -fsSL --retry 3 "$XRAY_URL" -o /tmp/xray.zip \
 && unzip -oq /tmp/xray.zip -d /app \
 && rm -f /tmp/xray.zip \
 && chmod +x /app/xray \
 && /app/xray version | grep -Fq XrayMaxSpeed

RUN case "$TARGETARCH" in \
      amd64) CF_ARCH=amd64 ;; \
      arm64) CF_ARCH=arm64 ;; \
      *) echo "Unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac \
 && curl -fsSL --retry 3 \
      "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${CF_ARCH}" \
      -o /app/cloudflared \
 && chmod +x /app/cloudflared

COPY entrypoint.sh /app/entrypoint.sh
RUN chmod +x /app/entrypoint.sh

ENV UUID=90dfadc4-7795-4045-b1e7-0f7a2da6c1fa \
    WSPATH=/viettel-0d-cdn \
    TRANSPORT=ws \
    CF_PROTO=quic \
    EDGE_IP=4 \
    CAP_MBIT=0

# Không cần EXPOSE: Cloudflare Tunnel tạo kết nối outbound tới Railway.
CMD ["/app/entrypoint.sh"]
