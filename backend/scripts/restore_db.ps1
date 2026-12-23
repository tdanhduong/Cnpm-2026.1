# Khôi phục database parking_db từ file .dump do backup_db.ps1 tạo ra
# Cách dùng (tại thư mục gốc dự án, nên tắt backend trước):
#   .\backend\scripts\restore_db.ps1 -File backups\parking_db_20261224_093000.dump
# CẢNH BÁO: dữ liệu hiện tại của database sẽ bị thay bằng dữ liệu trong file sao lưu.
param(
    [Parameter(Mandatory = $true)][string]$File,
    [string]$Database = "parking_db",
    [string]$User = "parking"
)
$ErrorActionPreference = "Stop"

if (-not (Test-Path $File)) { throw "Không tìm thấy file $File" }

$answer = Read-Host "Dữ liệu hiện tại của $Database sẽ bị ghi đè. Gõ YES để tiếp tục"
if ($answer -ne "YES") { Write-Host "Đã huỷ."; exit 1 }

docker compose cp $File db:/tmp/restore.dump
if ($LASTEXITCODE -ne 0) { throw "Không copy được file vào container. Kiểm tra 'docker compose up -d'." }

# --clean --if-exists: xoá đối tượng cũ trước khi tạo lại; --no-owner: không phụ thuộc user gốc
docker compose exec -T db pg_restore -U $User -d $Database --clean --if-exists --no-owner /tmp/restore.dump
$code = $LASTEXITCODE
docker compose exec -T db rm -f /tmp/restore.dump | Out-Null
if ($code -ne 0) { throw "pg_restore báo lỗi (mã $code). Xem thông báo phía trên." }

Write-Host "Đã khôi phục $Database từ $File"
