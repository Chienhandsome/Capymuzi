# Đóng gói và triển khai Capymuzi

## Kiểm tra Docker trên máy local

Đảm bảo file `.env` đã có đủ ba biến Discord, sau đó chạy:

```powershell
docker compose up --build -d
docker compose ps
docker compose logs -f capymuzi
```

Khi log hiện `Ready as ...`, bot đã online. Dừng container bằng:

```powershell
docker compose down
```

Không thêm `-v` khi muốn giữ lịch sử. `docker compose down -v` sẽ xóa cả volume SQLite.

## Triển khai trên VPS

Yêu cầu VPS Linux có Docker Engine và Docker Compose plugin.

```bash
git clone https://github.com/Chienhandsome/Capymuzi.git
cd Capymuzi
cp .env.example .env
# Điền DISCORD_CLIENT_ID, DISCORD_GUILD_ID và DISCORD_BOT_TOKEN vào .env
docker compose up --build -d
docker compose logs -f capymuzi
```

Cập nhật phiên bản mới:

```bash
git pull
docker compose up --build -d
```

SQLite nằm trong Docker volume `capymuzi-data` và được giữ lại qua các lần recreate container.

### Tự deploy khi push

Mỗi phút, VPS kiểm tra nhánh `main` trên GitHub; có commit mới thì tự build và chạy bản mới.
VPS chủ động kéo code nên không cần đưa khóa SSH hay secret nào lên GitHub.

- Đang có người nghe nhạc: đợi hết nhạc rồi mới deploy, vì khởi động lại sẽ mất hàng chờ.
- Build lỗi: bot cũ vẫn chạy, thử lại sau 1 giờ hoặc khi có commit mới.
- Bản mới không khởi động được: tự quay về bản trước, đợi commit mới.

Cài một lần trên VPS (service giả định user `ubuntu` và thư mục `/home/ubuntu/Capymuzi`,
sửa lại nếu khác):

```bash
sudo cp deploy/capymuzi-deploy.* /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now capymuzi-deploy.timer
```

Xem lịch sử deploy:

```bash
journalctl -u capymuzi-deploy.service --since today | grep -v systemd
```

Tạm tắt tự deploy (đổi `disable` thành `enable` để bật lại):

```bash
sudo systemctl disable --now capymuzi-deploy.timer
```

Đừng sửa code trực tiếp trên VPS vì deploy sẽ dừng khi trùng file. Thay đổi trong `.env`
không tự áp dụng, cần chạy `docker compose up -d`. GitHub Actions chỉ kiểm tra code có
build được không, không quyết định việc deploy.

## Triển khai trên Render

File `render.yaml` tạo một Docker Background Worker và disk 1 GB. Trong Render Dashboard:

1. Chọn **New > Blueprint** và kết nối repository `Chienhandsome/Capymuzi`.
2. Xác nhận service `capymuzi`.
3. Điền ba secret Discord khi Render yêu cầu.
4. Deploy và theo dõi log đến khi thấy `Ready as ...`.

### YouTube chặn IP cloud (`Sign in to confirm you’re not a bot`)

YouTube đôi khi chặn địa chỉ IP của VPS/Render, dù bot và từ khóa tìm kiếm đều đúng.
Để xác thực `yt-dlp`, đăng nhập YouTube trên máy cá nhân, xuất cookie ở định dạng
**Netscape cookies.txt**, rồi mã hóa file thành base64:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\duong-dan\youtube-cookies.txt"))
```

Trên Render, vào **Environment** và tạo secret `YTDLP_COOKIES_B64` với giá trị đó,
sau đó deploy lại. Trên VPS/Docker, đặt cùng biến này trong `.env` rồi chạy lại
`docker compose up --build -d`. Cookie được giải mã vào thư mục tạm của container,
không được ghi vào image hay volume. Đây là thông tin đăng nhập nhạy cảm: không
commit, gửi chat hay dùng cookie của tài khoản chính nếu không cần thiết. Cookie có
thể hết hạn, khi đó hãy xuất lại và thay secret.

Background Worker và persistent disk của Render cần gói trả phí. Không dùng Free Web Service cho bot voice: service có thể sleep và free service không gắn được persistent disk.

## Tự cập nhật yt-dlp

YouTube thường xuyên đổi player khiến bản `yt-dlp` cũ không lấy được nhạc. Bot tự kiểm
tra bản mới lúc khởi động và mỗi 24 giờ; nếu đang phát nhạc, bot đợi đến khi rảnh mới
thay file. Nếu cập nhật lỗi, bot giữ bản đang dùng và thử lại sau 1 giờ. Đặt
`YTDLP_AUTO_UPDATE=false` để tắt.

Log sẽ hiện `Updated yt-dlp ... -> ...` hoặc `yt-dlp ... is up to date`. Bản cập nhật nằm
trong container, nên khi container được tạo lại bot sẽ tự tải lại lúc khởi động. Kiểm
tra phiên bản đang dùng:

```bash
docker exec capymuzi node_modules/youtube-dl-exec/bin/yt-dlp --version
```

## Kiểm tra sức khỏe

Container cung cấp endpoint nội bộ `GET /health` trên cổng `3000`. Docker tự gọi endpoint này mỗi 30 giây. Endpoint không trả token hoặc dữ liệu nhạy cảm.

## Secrets và dữ liệu

- Không commit `.env`.
- Không chia sẻ output của `docker compose config` vì lệnh này có thể hiển thị giá trị secret đã được resolve.
- Nếu token từng bị lộ, reset token trong Discord Developer Portal.
- Backup volume hoặc file `music-bot.sqlite` trước khi chuyển máy.
