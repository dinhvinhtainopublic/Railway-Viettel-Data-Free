# VLESS Xray + Cloudflare Quick Tunnel (Railway)

Dự án đóng gói XrayMaxSpeed và Cloudflare Tunnel thành Docker image để triển khai trên Railway. Khi chạy thành công, runtime stdout chỉ in **một dòng VLESS URI**.

## Cấu trúc

```text
.
├── Dockerfile
├── entrypoint.sh
├── .dockerignore
└── README.md
```

## Triển khai lên GitHub và Railway

1. Tạo repository GitHub mới.
2. Đưa toàn bộ các file trong thư mục này lên repository (giữ nguyên tên `Dockerfile` và `entrypoint.sh`).
3. Trong Railway, chọn **New Project → Deploy from GitHub Repo**.
4. Chọn repository vừa tạo. Railway sẽ tự nhận diện Dockerfile và build.
5. Không cần cấu hình Domain/Port công khai trên Railway vì Cloudflare Quick Tunnel tạo kết nối outbound.

## Biến môi trường Railway

| Biến | Mặc định | Ý nghĩa |
|---|---|---|
| `UUID` | `90dfadc4-7795-4045-b1e7-0f7a2da6c1fa` | UUID VLESS |
| `WSPATH` | `/viettel-0d-cdn` | WebSocket/HTTPUpgrade path |
| `TRANSPORT` | `ws` | `ws` hoặc `httpupgrade` |
| `CF_PROTO` | `quic` | Giao thức kết nối Cloudflare edge |
| `EDGE_IP` | `4` | IP edge: `4` hoặc `6` |
| `CAP_MBIT` | `0` | Giữ lại để tương thích cấu hình cũ; không áp dụng QoS trên Railway |

## Log

Khi khởi động thành công, Railway runtime log chỉ có dạng:

```text
vless://UUID@www.speedtest.net:443?...
```

Log Xray và cloudflared được chuyển hướng khỏi stdout/stderr để không làm bẩn log. Nếu khởi động thất bại, script sẽ in một dòng `ERROR: ...` để báo nguyên nhân tổng quát.

## Lưu ý kỹ thuật quan trọng

- Dockerfile hiện nhắm tới `linux/amd64`, phù hợp Railway amd64 và bản XrayMaxSpeed ở URL tùy chỉnh. Build ARM64 sẽ bị dừng có chủ đích thay vì âm thầm dùng nhầm bản Xray.
- Railway chạy container với quyền hạn hạn chế. `sysctl`, `modprobe`, `tc qdisc` thường không được phép hoặc không tác động lên network namespace/host như trên VPS có quyền root. Vì vậy phần tinh chỉnh kernel và QoS của shell script gốc không được đưa vào runtime.
- `CAP_MBIT` không giới hạn băng thông trong bản Railway này.
- Cloudflare Quick Tunnel là hostname tạm; hostname có thể thay đổi khi container khởi động lại.
- Đây là Quick Tunnel, không phải named tunnel có hostname cố định.
- URI vẫn dùng `www.speedtest.net:443` làm address theo cấu hình gốc; hostname tunnel được đặt ở `sni` và `host`.
- Không commit UUID riêng tư hoặc thông tin xác thực vào repository công khai nếu bạn không muốn người khác sử dụng endpoint.
