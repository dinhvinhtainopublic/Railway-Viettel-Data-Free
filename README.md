# Xray Railway Singapore — ping thấp, tốc độ cao

VLESS + HTTPUpgrade trên Xray-core v26.12.22 bản tối ưu build riêng
`GOAMD64=v3` (CPU Railway đời mới, AVX2): buffer 32 KiB, TCP_NODELAY +
TCP_QUICKACK, UDP socket buffer 1 MiB, keepalive mặc định.
Benchmark loopback 1 CPU (client+server chung): HTTPUpgrade **8.339 Mbps**,
latency trung vị 0,078 ms, CPU 0,13 s cho echo 128 MiB — nhanh hơn bản
GOAMD64=v2 cho VPS cũ (7.545 Mbps). Đây là số loopback, không phải số đo
trên Railway/SIM thật.

Bản tối ưu cho trial $5, đã đo thật trên SIM (2 mẫu mỗi transport):
HTTPUpgrade ping trung bình 90 ms, upload 30,6 Mb/s, download 93,5 Mb/s;
WebSocket ping 101,5 ms, upload 24,4 Mb/s, download 100,2 Mb/s. Chốt
**HTTPUpgrade duy nhất**, dồn toàn bộ tài nguyên cho một **Cloudflare
Quick Tunnel tạm** (`trycloudflare.com`, QUIC, ha-connections 4, cửa sổ
flow-control 32 MiB, tự fallback http2). Thêm: BBR per-socket nếu kernel
container có sẵn, `bufferSize 256` cân bằng ping/tốc độ, DNS song song
1.1.1.1 + 8.8.8.8, `GOMEMLIMIT=256MiB` tiết kiệm credit. Đặt
`TRANSPORT=ws` nếu muốn quay lại WebSocket.
Format giữ nguyên: **address giữ nguyên `www.speedtest.net:443`, sni/host là domain
tunnel tạm**, Xray nghe `127.0.0.1:8080` sau cloudflared (QUIC, 2
ha-connections, tự fallback http2). Server ở Singapore
(`asia-southeast1-eqsg3a`, đã khóa trong `railway.json`). Không cần Generate
Domain trên Railway. Mỗi lần restart tunnel đổi domain mới và link tự cập
nhật lên Pastefy. Entrypoint có watchdog: cloudflared chết giữa chừng thì
tự dựng lại tunnel + cập nhật lại link lên Pastefy; Xray chết thì thoát để
Railway restart container (không còn cảnh container sống mà link đã chết).

## Deploy (là chạy)

1. Đẩy thư mục này lên một repo GitHub (nên để **private**), hoặc dùng
   Railway CLI: `railway init` rồi `railway up`.
2. Railway tự nhận `Dockerfile` + `railway.json` (region Singapore, 1 replica,
   không sleep).
3. Không cần Generate Domain. Vào **Variables** đặt `UUID` = UUID của bạn
   (không đặt thì container tự sinh và in trong log, nhưng restart là đổi
   link).
4. Redeploy, mở **Deploy Logs**, copy dòng link
   `vless://...@www.speedtest.net:443?...sni=<domain-tunnel>...#Viettel0D-WS`
   vào app client
   (v2rayNG/NekoBox/Streisand/Hiddify bản mới hỗ trợ `type=httpupgrade`;
   app cũ không hỗ trợ thì đặt `TRANSPORT=ws`). Link cũng tự cập nhật lên
   Pastefy note.

Dockerfile tự tải `xray.zip` từ GitHub Release
`Railway-Viettel-Data-Free` (tag `xray`) và kiểm tra SHA256 khi build,
dự án không còn chứa sẵn file binary.

Pastefy đã điền sẵn API key + note id trong `entrypoint.sh`: mỗi lần deploy
link mới tự cập nhật lên note (thử lại 3 lần nếu Pastefy lỗi tạm thời, watchdog thử lại mỗi 60 giây tới khi thành công). Vì vậy **không up `entrypoint.sh` lên GitHub
public**; muốn an toàn hơn thì xóa key mặc định trong file và đặt
`PASTEFY_API_KEY` + `PASTEFY_NOTE_ID` trong Variables của Railway.

Cài đặt phía điện thoại cho ping tốt: tắt Mux, bật UDP nếu chơi game,
giữ `fp=chrome`, `alpn=http/1.1`, path có `ed=2560`.

## Lưu ý credit Free Trial 30 ngày

Trial cho **$5 credit dùng trong 30 ngày**, tối đa 2 vCPU / 1 GB RAM mỗi
service. Xray idle chỉ ~30 MB RAM và gần như 0 CPU nên phần compute rất rẻ;
thứ ăn credit chính là **egress ~$0.05/GB**, tức $5 tương đương khoảng
90 GB lưu lượng ra sau khi trừ compute. Speedtest liên tục sẽ đốt credit
nhanh. Hết credit hoặc hết 30 ngày service sẽ dừng.

Không sửa được sysctl/BBR trong container Railway (không có quyền kernel),
bản này bù bằng tối ưu trong binary + config: `bufferSize 256`,
DNS parallel + serveStale, `GOGC=200`, `GOMEMLIMIT=384MiB`, `GOMAXPROCS=2`.

## Biến môi trường

| Biến | Mặc định | Ý nghĩa |
|---|---|---|
| `UUID` | tự sinh | UUID VLESS, nên đặt cố định |
| `WS_PATH` | `/viettel-0d-cdn` | path của HTTPUpgrade/WS |
| `TRANSPORT` | `httpupgrade` | `httpupgrade` nhanh nhất, `ws` dự phòng |
| `CF_PROTO` | `quic` | giao thức cloudflared, tự fallback `http2` |
| `PASTEFY_API_KEY` | đã điền sẵn | ghi đè key mặc định trong entrypoint |
| `PASTEFY_NOTE_ID` | đã điền sẵn | ghi đè note id mặc định |

SHA256 file `xray` trong dự án:
`c2a4951da0477a2fedb952e07b5a828f0b332d1131452af45e2afcfb52494dca`
