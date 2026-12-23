#!/usr/bin/env bash
# Sao lưu database parking_db từ container PostgreSQL (docker compose) ra file .dump
# Cách dùng (tại thư mục gốc dự án): bash backend/scripts/backup_db.sh [file_đích]
set -euo pipefail

DB="${DB:-parking_db}"
DB_USER="${DB_USER:-parking}"
OUT="${1:-backups/${DB}_$(date +%Y%m%d_%H%M%S).dump}"
mkdir -p "$(dirname "$OUT")"

docker compose exec -T db pg_dump -U "$DB_USER" -d "$DB" -F c -f /tmp/backup.dump
docker compose cp db:/tmp/backup.dump "$OUT"
docker compose exec -T db rm -f /tmp/backup.dump

echo "Đã sao lưu $DB -> $OUT"
