# Sao lưu database parking_db từ container PostgreSQL (docker compose) ra file .dump
# Cách dùng (tại thư mục gốc dự án):
#   .\backend\scripts\backup_db.ps1                      -> backups\parking_db_<ngày-giờ>.dump
#   .\backend\scripts\backup_db.ps1 -Output D:\sao_luu\bai_xe.dump
param(
    [string]$Output = "",
    [string]$Database = "parking_db",
    [string]$User = "parking"
)
$ErrorActionPreference = "Stop"

if (-not $Output) {
    New-Item -ItemType Directory -Force -Path "backups" | Out-Null
    $Output = Join-Path "backups" ("{0}_{1}.dump" -f $Database, (Get-Date -Format "yyyyMMdd_HHmmss"))
}

# Dump bên trong container rồi copy ra ngoài, tránh PowerShell làm hỏng dữ liệu nhị phân khi chuyển qua pipe
docker compose exec -T db pg_dump -U $User -d $Database -F c -f /tmp/backup.dump
if ($LASTEXITCODE -ne 0) { throw "pg_dump thất bại. Kiểm tra Docker Desktop và lệnh 'docker compose up -d'." }

docker compose cp db:/tmp/backup.dump $Output
if ($LASTEXITCODE -ne 0) { throw "Không copy được file sao lưu ra máy." }
docker compose exec -T db rm -f /tmp/backup.dump | Out-Null

Write-Host "Đã sao lưu $Database -> $Output"
