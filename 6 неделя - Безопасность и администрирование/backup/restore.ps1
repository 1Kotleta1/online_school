# =====================================================================
# Online school platform - restore from a pg_dump file
#
# Restore CHECK into a separate database (safe, default):
#   powershell -ExecutionPolicy Bypass -File restore.ps1 -File dumps\online_school_20261109_020000.dump
#
# Restore INTO the working database (destructive, asks for -Force):
#   powershell -ExecutionPolicy Bypass -File restore.ps1 -File <dump> -TargetDb online_school -Force
#
# Steps: verify SHA-256 -> recreate target DB -> pg_restore -> compare row
# counts with the source database -> register result in backup_history.
# Requires a role with CREATEDB (postgres by default).
# This file is ASCII-only on purpose (Windows PowerShell 5.1).
# =====================================================================
param(
    [Parameter(Mandatory = $true)][string]$File,
    [string]$PgBin    = "",
    [string]$DbHost   = "localhost",
    [int]   $Port     = 5432,
    [string]$User     = "postgres",
    [string]$SourceDb = "online_school",
    [string]$TargetDb = "online_school_restore_check",
    [switch]$Force
)
$ErrorActionPreference = "Stop"
$env:PGCLIENTENCODING = "UTF8"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

if ($PgBin -eq "") {
    $cmd = Get-Command pg_restore.exe -ErrorAction SilentlyContinue
    if ($cmd) { $PgBin = Split-Path -Parent $cmd.Source }
    else {
        $cand = Get-ChildItem "C:\Program Files\PostgreSQL" -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending | Select-Object -First 1
        if ($cand) { $PgBin = Join-Path $cand.FullName "bin" }
    }
}
$pgRestore = Join-Path $PgBin "pg_restore.exe"
$psql      = Join-Path $PgBin "psql.exe"
if (-not (Test-Path $pgRestore)) { throw "pg_restore.exe not found. Pass -PgBin." }

$File = (Resolve-Path $File).Path
if ($TargetDb -eq $SourceDb -and -not $Force) {
    throw "Restoring into the working database $SourceDb destroys current data. Add -Force to confirm."
}

function Q([string]$db, [string]$sql) {
    $r = & $psql -X -q -At -h $DbHost -p $Port -U $User -d $db -c $sql
    if ($LASTEXITCODE -ne 0) { throw "psql failed: $sql" }
    return $r
}

# 1. checksum
$started = (Get-Date).ToString("yyyy-MM-ddTHH:mm:sszzz")
if (Test-Path "$File.sha256") {
    $expected = (Get-Content "$File.sha256").Split(" ")[0]
    $actual   = (Get-FileHash $File -Algorithm SHA256).Hash.ToLower()
    if ($expected -ne $actual) { throw "Checksum mismatch: file is damaged" }
    Write-Host "Checksum OK" -ForegroundColor Green
} else {
    Write-Host "No .sha256 file - checksum not verified" -ForegroundColor Yellow
}

# 2. recreate target database
Write-Host "Recreating database $TargetDb ..."
Q "postgres" "DROP DATABASE IF EXISTS $TargetDb WITH (FORCE)" | Out-Null
Q "postgres" "CREATE DATABASE $TargetDb ENCODING 'UTF8' TEMPLATE template0" | Out-Null

# 3. restore
$err = Join-Path $env:TEMP "pg_restore.err"
$p = Start-Process -FilePath $pgRestore -NoNewWindow -Wait -PassThru -RedirectStandardError $err `
     -ArgumentList @("-h", $DbHost, "-p", $Port, "-U", $User, "-d", $TargetDb,
                     "--exit-on-error", "--jobs=2", "`"$File`"")
if ($p.ExitCode -ne 0) {
    Get-Content $err | ForEach-Object { Write-Host "  $_" -ForegroundColor Red }
    $status = "failed"
} else {
    $status = "success"
    Write-Host "pg_restore OK" -ForegroundColor Green
}

# 4. compare row counts with the source database
$tables = @("users", "user_roles", "courses", "lessons", "enrollments", "homework_submissions",
            "certificates", "payments", "refunds", "audit_log", "backup_history")
if ($status -eq "success" -and $TargetDb -ne $SourceDb) {
    Write-Host ""
    Write-Host ("{0,-22}{1,10}{2,10}" -f "table", "source", "restored")
    foreach ($t in $tables) {
        $a = Q $SourceDb "SELECT COUNT(*) FROM $t"
        $b = Q $TargetDb "SELECT COUNT(*) FROM $t"
        Write-Host ("{0,-22}{1,10}{2,10}" -f $t, $a, $b)
    }
    Write-Host "(the source may contain newer rows created after the backup)"
}

# 5. register the check in the source database
$name = Split-Path -Leaf $File
Q $SourceDb "CALL sp_register_backup(NULL, 'restore_check', '$name', NULL, NULL, '$status', '$started'::timestamptz, 'restore.ps1 -> $TargetDb')" | Out-Null
Write-Host ""
Write-Host "Restore check: $status (database $TargetDb)"
if ($status -ne "success") { exit 1 }
