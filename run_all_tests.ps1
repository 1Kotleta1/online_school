[CmdletBinding()]
param(
    [string]$Python = "python",
    [string]$PgBin,
    [string]$PgHost,
    [ValidateRange(1,65535)][int]$PgPort,
    [string]$PgUser,
    [string]$ReportDir,
    [ValidateRange(1,600)][int]$Seconds = 12,
    [int[]]$Clients = @(1, 8, 24),
    [switch]$SkipLoad
)
$ErrorActionPreference = "Stop"
$testArgs = @((Join-Path $PSScriptRoot "qa/run_tests.py"), "--seconds", "$Seconds", "--clients")
$testArgs += @($Clients | ForEach-Object { "$_" })
if ($PgBin) { $testArgs += @("--pg-bin", $PgBin) }
if ($ReportDir) { $testArgs += @("--report-dir", $ReportDir) }
if ($SkipLoad) { $testArgs += "--skip-load" }
$before = @{}
foreach ($setting in @(@("PgHost","PGHOST"), @("PgPort","PGPORT"), @("PgUser","PGUSER"))) {
    if ($PSBoundParameters.ContainsKey($setting[0])) {
        $before[$setting[1]] = [Environment]::GetEnvironmentVariable($setting[1], "Process")
        [Environment]::SetEnvironmentVariable($setting[1], [string]$PSBoundParameters[$setting[0]], "Process")
    }
}
try {
    & $Python @testArgs
    $result = $LASTEXITCODE
}
finally {
    foreach ($item in $before.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable($item.Key, $item.Value, "Process")
    }
}
exit $result
