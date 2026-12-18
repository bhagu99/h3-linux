<#
.SYNOPSIS
  Fetch the reports of a running H3 Linux phone over its USB network link and
  evaluate the Phase 1 acceptance criteria. Native Windows version of
  scripts/collect-report.sh.

.DESCRIPTION
  Downloads idle-report.json, sensors.json, dmesg-boot.txt and profile from
  http://172.16.42.1:8080/ into out\device-reports\<time>\ and runs
  tests\phase1-acceptance.py on the idle report (needs Python 3; without it
  the files are still saved). The idle report appears about 60 s after boot.

.EXAMPLE
  collect-report.cmd
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)] [string] $Ip = '172.16.42.1',
    [int] $Port = 8080
)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Say([string] $m)  { Write-Host "[h3] $m" -ForegroundColor Cyan }
function Warn([string] $m) { Write-Host "[h3] WARNING: $m" -ForegroundColor Yellow }
function Fail([string] $m) { Write-Host "[h3] ERROR: $m" -ForegroundColor Red; exit 2 }

$dir = Join-Path $RepoRoot ('out\device-reports\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $dir | Out-Null

$wc = New-Object System.Net.WebClient
$wc.Proxy = $null    # the phone is on a direct USB link, never through a proxy
foreach ($f in 'idle-report.json', 'sensors.json', 'dmesg-boot.txt', 'profile') {
    $target = Join-Path $dir $f
    try {
        $wc.DownloadFile("http://${Ip}:$Port/$f", $target)
        Say "got $f"
    } catch {
        Warn "could not fetch $f (phone not reachable, or report not written yet: it appears about 60 s after boot)"
        Remove-Item -LiteralPath $target -ErrorAction SilentlyContinue
    }
}
$report = Join-Path $dir 'idle-report.json'
if (-not (Test-Path -LiteralPath $report)) {
    $addr = @()
    try { $addr = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.IPAddress -like '172.16.42.*' }) } catch { }
    if ($addr.Count -eq 0) {
        Warn 'this computer has no 172.16.42.x address: the phone''s USB network device has not appeared'
        Warn '(Device Manager > Network adapters > "Remote NDIS Compatible Device"), or it got no address yet.'
    } else {
        Warn "this computer has the address $($addr[0].IPAddress) on the USB link, but the phone did not answer on port $Port."
    }
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    Fail 'no idle report; nothing to evaluate'
}

# A working Python 3 (not the Microsoft Store stub).
$py = $null
foreach ($c in @(@('py', '-3'), @('python'), @('python3'))) {
    try {
        & $c[0] @($c | Select-Object -Skip 1) -c 'import sys; sys.exit(sys.version_info[0] != 3)' 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) { $py = $c; break }
    } catch { }
}
Say "reports saved in $dir"
if (-not $py) {
    Warn 'Python 3 not found: the reports are saved but the Phase 1 checks were not run.'
    exit 0
}
$ErrorActionPreference = 'Continue'
$out = & $py[0] @($py | Select-Object -Skip 1) (Join-Path $RepoRoot 'tests\phase1-acceptance.py') $report 2>&1 | Out-String
$rc = $LASTEXITCODE
Write-Host $out.TrimEnd()
[IO.File]::WriteAllText((Join-Path $dir 'acceptance.txt'), $out)
exit $rc
