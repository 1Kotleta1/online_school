# =====================================================================
# Online school platform - backup (pg_dump, custom format)
#
#   powershell -ExecutionPolicy Bypass -File backup.ps1
#   powershell -ExecutionPolicy Bypass -File backup.ps1 -PgBin "C:\Program Files\PostgreSQL\17\bin" -Port 5432 -KeepDays 14
#
# * connects as the service role os_backup (pg_read_all_data + BYPASSRLS,
#   no write privileges) - see sql/02_rbac.sql;
# * file name: online_school_YYYYMMDD_HHMMSS.dump in the "dumps" folder;
# * SHA-256 checksum is saved next to the dump (.sha256);
# * the result is registered in table backup_history (sp_register_backup);
# * dumps older than -KeepDays are deleted (rotation).
# Schedule: Windows Task Scheduler, daily at 02:00 (see the regulation .md).
# Password: set PGPASSWORD or use %APPDATA%\postgresql\pgpass.conf.
# This file is ASCII-only on purpose (Windows PowerShell 5.1).
# =====================================================================
param(
    [string]$PgBin    = "",
    [string]$DbHost   = "localhost",
    [int]   $Port     = 5432,
    [string]$User     = "os_backup",
    [string]$Db       = "online_school",
    [string]$OutDir   = "",
    [int]   $KeepDays = 14
)
$ErrorActionPreference = "Stop"
$env:PGCLIENTENCODING = "UTF8"

if ($PgBin -eq "") {
    $cmd = Get-Command pg_dump.exe -ErrorAction SilentlyContinue
    if ($cmd) { $PgBin = Split-Path -Parent $cmd.Source }
    else {
        $cand = Get-ChildItem "C:\Program Files\PostgreSQL" -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending | Select-Object -First 1
        if ($cand) { $PgBin = Join-Path $cand.FullName "bin" }
    }
}
$pgDump = Join-Path $PgBin "pg_dump.exe"
$psql   = Join-Path $PgBin "psql.exe"
if (-not (Test-Path $pgDump)) { throw "pg_dump.exe not found. Pass -PgBin." }

if ($OutDir -eq "") { $OutDir = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) "dumps" }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$stamp   = Get-Date -Format "yyyyMMdd_HHmmss"
$name    = "${Db}_$stamp.dump"
$file    = Join-Path $OutDir $name
$started = (Get-Date).ToString("yyyy-MM-ddTHH:mm:sszzz")

Write-Host "Backup $Db -> $file"
$err = Join-Path $env:TEMP "pg_dump_$stamp.err"
$p = Start-Process -FilePath $pgDump -NoNewWindow -Wait -PassThru -RedirectStandardError $err `
     -ArgumentList @("-h", $DbHost, "-p", $Port, "-U", $User, "-d", $Db,
                     "--format=custom", "--compress=6", "--no-password", "--file=`"$file`"")

if ($p.ExitCode -eq 0 -and (Test-Path $file)) {
    $status = "success"
    $size   = (Get-Item $file).Length
    $hash   = (Get-FileHash $file -Algorithm SHA256).Hash.ToLower()
    Set-Content -Path "$file.sha256" -Value "$hash  $name" -Encoding ascii
    Write-Host ("OK: {0:N0} bytes, sha256 {1}" -f $size, $hash) -ForegroundColor Green
} else {
    $status = "failed"; $size = 0; $hash = ""
    Write-Host "FAILED:" -ForegroundColor Red
    Get-Content $err | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
}

# register in backup_history
$sql = "CALL sp_register_backup(NULL, 'backup', '$name', $size, NULLIF('$hash',''), '$status', '$started'::timestamptz, 'backup.ps1 (Task Scheduler)')"
& $psql -X -q -h $DbHost -p $Port -U $User -d $Db --no-password -c $sql | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Host "Warning: backup was not registered in backup_history" -ForegroundColor Yellow }

# rotation
Get-ChildItem $OutDir -Filter "${Db}_*.dump" |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$KeepDays) } |
    ForEach-Object {
        Write-Host "Rotation: delete $($_.Name)"
        Remove-Item $_.FullName, "$($_.FullName).sha256" -Force -ErrorAction SilentlyContinue
    }

if ($status -ne "success") { exit 1 }
