# =====================================================================
# Online school platform - full database build and test run
#
# Usage (from the project root folder):
#   powershell -ExecutionPolicy Bypass -File install_db.ps1
#   powershell -ExecutionPolicy Bypass -File install_db.ps1 -PgBin "C:\Program Files\PostgreSQL\17\bin" -Port 5432 -RunTests
#   -Password <postgres password>  (or set PGPASSWORD / pgpass.conf beforehand)
#
# Order: DB folder (schema, seed, crud, views, procedures)
#        -> week 5, 6, 7, 8 sql\*.sql -> tests (optional).
# The database is DROPPED and created again.
#
# Note: psql on Windows cannot open paths with Cyrillic letters, so all
# scripts are copied to an ASCII temp folder before execution.
# This file is ASCII-only on purpose (Windows PowerShell 5.1).
# =====================================================================
param(
    [string]$PgBin    = "",
    [string]$DbHost   = "localhost",
    [int]   $Port     = 5432,
    [string]$User     = "postgres",
    [string]$Db       = "online_school",
    [int]   $UpToWeek = 8,
    [string]$Password = "",
    [switch]$RunTests,
    [switch]$NoDrop
)

$ErrorActionPreference = "Stop"
if ($Password -ne "") { $env:PGPASSWORD = $Password }
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$env:PGCLIENTENCODING = "UTF8"

$root = Split-Path -Parent $MyInvocation.MyCommand.Path

if ($PgBin -eq "") {
    $cmd = Get-Command psql.exe -ErrorAction SilentlyContinue
    if ($cmd) { $PgBin = Split-Path -Parent $cmd.Source }
    else {
        $cand = Get-ChildItem "C:\Program Files\PostgreSQL" -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending | Select-Object -First 1
        if ($cand) { $PgBin = Join-Path $cand.FullName "bin" }
    }
}
$psql = Join-Path $PgBin "psql.exe"
if (-not (Test-Path $psql)) { throw "psql.exe not found. Pass -PgBin <path to PostgreSQL bin>." }

$build = Join-Path $env:TEMP "online_school_build"
if (Test-Path $build) { Remove-Item $build -Recurse -Force }
New-Item -ItemType Directory -Path $build | Out-Null

function Invoke-Psql([string]$database, [string[]]$extra, [string]$tag) {
    $out = Join-Path $build "$tag.out.txt"
    $err = Join-Path $build "$tag.err.txt"
    $argList = @("-X", "-q", "-h", $DbHost, "-p", $Port, "-U", $User, "-d", $database,
                 "-v", "ON_ERROR_STOP=1", "-P", "pager=off") + ($extra | ForEach-Object {
                     if ($_ -match "\s") { '"' + $_ + '"' } else { $_ } })
    $p = Start-Process -FilePath $psql -ArgumentList $argList -NoNewWindow -Wait -PassThru `
                       -RedirectStandardOutput $out -RedirectStandardError $err
    $o = Get-Content $out -Encoding UTF8 -ErrorAction SilentlyContinue
    $e = Get-Content $err -Encoding UTF8 -ErrorAction SilentlyContinue
    return @{ Code = $p.ExitCode; Out = $o; Err = $e }
}

function Run-File([System.IO.FileInfo]$file, [string]$tag, [switch]$Show) {
    $copy = Join-Path $build "$tag.sql"
    Copy-Item $file.FullName $copy
    Push-Location $build
    [Environment]::CurrentDirectory = $build
    try { $r = Invoke-Psql $Db @("-f", "$tag.sql") $tag }
    finally { Pop-Location; [Environment]::CurrentDirectory = (Get-Location).Path }
    $rel = $file.FullName.Substring($root.Length + 1)
    if ($r.Code -ne 0) {
        Write-Host "[FAIL] $rel" -ForegroundColor Red
        $r.Out | Select-Object -Last 15 | ForEach-Object { Write-Host "   $_" }
        $r.Err | ForEach-Object { Write-Host "   $_" -ForegroundColor Red }
        throw "Script failed: $rel"
    }
    Write-Host "[ OK ] $rel" -ForegroundColor Green
    if ($Show) {
        ($r.Out + $r.Err) | Where-Object { $_ -match "OK |FAIL|NOTICE" } |
            ForEach-Object { Write-Host ("        " + ($_ -replace "^\s*(psql:[^:]+:\d+: )?(NOTICE:\s*)?", "")) }
    }
}

# --- locate folders (Cyrillic names are matched by pattern) -------------
$dbDir = Get-ChildItem $root -Directory | Where-Object { Test-Path (Join-Path $_.FullName "schema.sql") } |
         Select-Object -First 1
if (-not $dbDir) { throw "Folder with schema.sql not found in $root" }
$weekDirs = @{}
foreach ($w in 5..8) {
    $d = Get-ChildItem $root -Directory -Filter "$w *" | Select-Object -First 1
    if ($d) { $weekDirs[$w] = $d }
}

# --- (re)create database ------------------------------------------------
if (-not $NoDrop) {
    Write-Host "Recreating database $Db on ${DbHost}:$Port ..."
    $r = Invoke-Psql "postgres" @("-c", "DROP DATABASE IF EXISTS $Db WITH (FORCE)") "00_drop"
    if ($r.Code -ne 0) { $r.Err; throw "DROP DATABASE failed" }
    $r = Invoke-Psql "postgres" @("-c", "CREATE DATABASE $Db ENCODING 'UTF8' TEMPLATE template0") "00_create"
    if ($r.Code -ne 0) { $r.Err; throw "CREATE DATABASE failed" }
}

# --- build ----------------------------------------------------------------
$n = 0
foreach ($name in @("schema.sql", "seed.sql", "crud.sql", "views.sql", "procedures.sql")) {
    $n++
    Run-File (Get-Item (Join-Path $dbDir.FullName $name)) ("{0:D2}_db_{1}" -f $n, $name.Replace(".sql", ""))
}
foreach ($w in 5..8) {
    if ($w -gt $UpToWeek -or -not $weekDirs.ContainsKey($w)) { continue }
    Get-ChildItem (Join-Path $weekDirs[$w].FullName "sql") -Filter "*.sql" | Sort-Object Name | ForEach-Object {
        $n++
        Run-File $_ ("{0:D2}_w{1}_{2}" -f $n, $w, $_.BaseName)
    }
}

# --- tests ------------------------------------------------------------------
if ($RunTests) {
    Write-Host ""
    Write-Host "Running tests ..."
    foreach ($w in 5..8) {
        if ($w -gt $UpToWeek -or -not $weekDirs.ContainsKey($w)) { continue }
        Get-ChildItem (Join-Path $weekDirs[$w].FullName "tests") -Filter "test_*.sql" -ErrorAction SilentlyContinue |
            Sort-Object Name | ForEach-Object {
                $n++
                Run-File $_ ("{0:D2}_t{1}_{2}" -f $n, $w, $_.BaseName) -Show
            }
    }
}

Write-Host ""
Write-Host "Done. Database: $Db  (logs: $build)" -ForegroundColor Cyan
