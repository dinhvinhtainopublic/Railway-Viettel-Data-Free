# Xray toi uu (GOAMD64=v3) cho Railway Singapore - ping thap, toc do cao
# File xray.zip tai tu GitHub Release cua ban, kiem tra SHA256 khi build.
FROM alpine:3.20 AS download
RUN apk add --no-cache curl unzip \
 && curl -fsSL --retry 3 -o /tmp/xray.zip \
      https://github.com/dinhvinhtainopublic/Railway-Viettel-Data-Free/releases/download/xray/xray.zip \
 && echo "e97b94a26bf0249aa1de1c4bf98652f2cc3d3fb687676de4aade9323f1889ffe  /tmp/xray.zip" | sha256sum -c - \
 && unzip -o /tmp/xray.zip -d /tmp/xray-bin \
 && echo "c2a4951da0477a2fedb952e07b5a828f0b332d1131452af45e2afcfb52494dca  /tmp/xray-bin/xray" | sha256sum -c - \
 && chmod +x /tmp/xray-bin/xray \
 && curl -fsSL --retry 3 -o /tmp/cloudflared \
      https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-amd64 \
 && chmod +x /tmp/cloudflared

FROM alpine:3.20
RUN apk add --no-cache ca-certificates curl \
 && adduser -D -u 10001 xray

WORKDIR /app
COPY --from=download /tmp/xray-bin/xray /app/xray
COPY --from=download /tmp/cloudflared /app/cloudflared
COPY entrypoint.sh /app/entrypoint.sh
RUN chmod +x /app/xray /app/cloudflared /app/entrypoint.sh && chown -R xray:xray /app

# Railway trial: toi da 2 vCPU / 1 GB RAM moi service.
# GOMEMLIMIT 384MiB giu RAM thuc te thap de tiet kiem credit, GOGC=200 giam CPU GC.
ENV PORT=8080 \
    GOGC=200 \
    GOMEMLIMIT=384MiB \
    GOMAXPROCS=2 \
    TRANSPORT=httpupgrade \
    WS_PATH=/viettel-0d-cdn \
    CF_PROTO=quic

USER xray
EXPOSE 8080
ENTRYPOINT ["/bin/sh", "/app/entrypoint.sh"]
