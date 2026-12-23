# Sao lưu và khôi phục cơ sở dữ liệu

Áp dụng khi PostgreSQL chạy bằng `docker compose up -d` (dịch vụ `db` trong `docker-compose.yml`).
Script nằm trong `backend/scripts/`, chạy **tại thư mục gốc dự án**. File sao lưu dùng định dạng nén của
`pg_dump` (`-F c`), lưu mặc định trong thư mục `backups/` (đã có trong `.gitignore`, không đưa lên GitHub).

## 1. Sao lưu

Windows (PowerShell):

```powershell
.\backend\scripts\backup_db.ps1
# hoặc chỉ định nơi lưu:
.\backend\scripts\backup_db.ps1 -Output D:\sao_luu\bai_xe.dump
```

macOS / Linux / Git Bash:

```bash
bash backend/scripts/backup_db.sh
bash backend/scripts/backup_db.sh /duong/dan/bai_xe.dump
```

Kết quả: `backups/parking_db_<yyyyMMdd_HHmmss>.dump`. Có thể sao lưu khi backend đang chạy; `pg_dump` đọc một
ảnh chụp nhất quán của database tại thời điểm bắt đầu.

## 2. Khôi phục

1. Tắt backend (Ctrl + C ở terminal `flask run`) để không có thao tác ghi trong lúc khôi phục.
2. Chạy script, gõ `YES` khi được hỏi:

```powershell
.\backend\scripts\restore_db.ps1 -File backups\parking_db_20261224_093000.dump
```

```bash
bash backend/scripts/restore_db.sh backups/parking_db_20261224_093000.dump
```

3. Bật lại backend và đăng nhập kiểm tra dữ liệu.

Script dùng `pg_restore --clean --if-exists`: các bảng có trong file sao lưu được xoá và tạo lại với dữ liệu
lúc sao lưu. File sao lưu phải được tạo từ cùng phiên bản migration với code đang chạy; nếu khác, chạy
`flask db upgrade` sau khi khôi phục.

## 3. Kiểm tra định kỳ

Nên thử khôi phục một bản sao lưu ít nhất một lần sau khi thiết lập:

1. Sao lưu, ghi lại số lượt gửi đang có ở trang *Tra cứu lượt gửi*.
2. Nhận thêm một xe thử.
3. Khôi phục bản vừa sao lưu → xe thử không còn, số lượt gửi trở về như bước 1.

## 4. Khởi động lại máy hoặc container

Dữ liệu nằm trong Docker volume `pgdata`, nên tắt máy, `docker compose stop` hay `docker compose down`
**không** làm mất dữ liệu. Chỉ `docker compose down -v` (xoá volume) mới xoá toàn bộ database; hãy sao lưu
trước khi chạy lệnh này.

## 5. Khi không dùng Docker

Với PostgreSQL cài trực tiếp trên máy, dùng thẳng công cụ đi kèm PostgreSQL:

```bash
pg_dump -h localhost -U parking -d parking_db -F c -f backups/parking_db.dump
pg_restore -h localhost -U parking -d parking_db --clean --if-exists --no-owner backups/parking_db.dump
```
