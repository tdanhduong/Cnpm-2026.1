#!/usr/bin/env bash
# Khôi phục database parking_db từ file .dump do backup_db.sh tạo ra
# Cách dùng (tại thư mục gốc dự án, nên tắt backend trước): bash backend/scripts/restore_db.sh <file.dump>
# CẢNH BÁO: dữ liệu hiện tại của database sẽ bị thay bằng dữ liệu trong file sao lưu.
set -euo pipefail

IN="${1:?Thiếu đường dẫn file .dump}"
DB="${DB:-parking_db}"
DB_USER="${DB_USER:-parking}"
[ -f "$IN" ] || { echo "Không tìm thấy file $IN" >&2; exit 1; }

read -r -p "Dữ liệu hiện tại của $DB sẽ bị ghi đè. Gõ YES để tiếp tục: " answer
[ "$answer" = "YES" ] || { echo "Đã huỷ."; exit 1; }

docker compose cp "$IN" db:/tmp/restore.dump
docker compose exec -T db pg_restore -U "$DB_USER" -d "$DB" --clean --if-exists --no-owner /tmp/restore.dump
docker compose exec -T db rm -f /tmp/restore.dump

echo "Đã khôi phục $DB từ $IN"
