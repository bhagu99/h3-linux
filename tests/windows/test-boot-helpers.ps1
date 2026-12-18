# Test scripts\windows\temporary-boot.ps1 (fake fastboot: tests\fakes) and
# scripts\windows\collect-report.ps1 (a local web server standing in for the
# phone's report endpoint).
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\windows\test-boot-helpers.ps1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$T = Join-Path ([IO.Path]::GetTempPath()) ('h3-boot-test-' + [guid]::NewGuid().ToString('N'))
$script:pass = 0; $script:fail = 0
function Check([string] $name, [scriptblock] $cond) {
    if (& $cond) { Write-Host "ok   - $name"; $script:pass++ } else { Write-Host "FAIL - $name"; $script:fail++; Write-Host $script:out }
}
# Run a script in a fresh PowerShell with optional stdin text.
function Run([string] $ps1, [string[]] $a, [string] $stdin = '') {
    $ErrorActionPreference = 'Continue'
    $script:out = ($stdin | & powershell -NoProfile -ExecutionPolicy Bypass -File $ps1 @a 6>&1 2>&1 | Out-String)
    $script:rc = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
}
function Booted { $l = Join-Path $T 'flash.log'; if (Test-Path $l) { [IO.File]::ReadAllText($l) } else { '' } }

$srv = $null
try {
    New-Item -ItemType Directory -Force -Path $T | Out-Null
    $py = (Get-Command python.exe -ErrorAction SilentlyContinue)
    if (-not $py) { $py = Get-Command python3.exe }
    $env:FAKE = $T
    $env:H3_FASTBOOT = $py.Source
    $env:H3_FASTBOOT_PREFIX = Join-Path $Root 'tests\fakes\partitions_fastboot.py'
    $boot = Join-Path $Root 'scripts\windows\temporary-boot.ps1'

    # A boot image with a matching manifest for the 6T.
    $img = Join-Path $T 'boot.img'
    [IO.File]::WriteAllBytes($img, [byte[]] (1..4096 | ForEach-Object { $_ % 251 }))
    $sha = (Get-FileHash -LiteralPath $img -Algorithm SHA256).Hash.ToLowerInvariant()
    [IO.File]::WriteAllText("$img.json", "{`"sha256`": `"$sha`", `"device`": `"oneplus-fajita`"}")

    Run $boot @($img) 'no'
    Check 'wrong confirmation: nothing sent' { $script:rc -eq 1 -and (Booted) -eq '' -and $script:out -match 'Is this phone a OnePlus 6T \(fajita\)\?' -and $script:out -match 'aborted' }

    $env:FAKE_FB_LOCKED = '1'
    Run $boot @($img, '-Yes')
    Remove-Item Env:FAKE_FB_LOCKED
    Check 'locked bootloader refused' { $script:rc -eq 2 -and (Booted) -eq '' -and $script:out -match 'not unlocked' }

    $env:H3_DEVICE = 'oneplus-guacamole'
    Run $boot @($img, '-Yes')
    Remove-Item Env:H3_DEVICE
    Check 'image for another device refused' { $script:rc -eq 2 -and (Booted) -eq '' -and $script:out -match 'built for oneplus-fajita' }

    $env:FAKE_FB_REJECT = '1'
    Run $boot @($img, '-Yes')
    Remove-Item Env:FAKE_FB_REJECT
    Check 'fastboot refusal reported' { $script:rc -eq 2 -and $script:out -match 'did not accept' -and $script:out -match 'dtb not found' }

    Run $boot @($img) 'boot'
    Check 'typed confirmation boots the verified image' { $script:rc -eq 0 -and (Booted).Trim() -eq "boot $sha" -and $script:out -match 'current-slot=b' }

    [IO.File]::WriteAllBytes($img, [byte[]] (1..4096 | ForEach-Object { 7 }))
    Remove-Item -LiteralPath (Join-Path $T 'flash.log')
    Run $boot @($img, '-Yes')
    Check 'image that does not match its manifest refused' { $script:rc -eq 2 -and (Booted) -eq '' -and $script:out -match 'does not match' }

    # --- collect-report -------------------------------------------------------
    $collect = Join-Path $Root 'scripts\windows\collect-report.ps1'
    $www = Join-Path $T 'www'
    New-Item -ItemType Directory -Force -Path $www | Out-Null
    Copy-Item (Join-Path $Root 'tests\fixtures\phase1-report-6t-synthetic.json') (Join-Path $www 'idle-report.json')
    [IO.File]::WriteAllText((Join-Path $www 'dmesg-boot.txt'), 'dmesg')
    $port = 18000 + (Get-Random -Maximum 1000)
    $srv = Start-Process -FilePath $py.Source -ArgumentList @('-m', 'http.server', "$port", '--bind', '127.0.0.1', '--directory', "`"$www`"") -PassThru -WindowStyle Hidden
    $up = $false
    foreach ($i in 1..50) {
        try { (New-Object Net.Sockets.TcpClient('127.0.0.1', $port)).Close(); $up = $true; break } catch { Start-Sleep -Milliseconds 200 }
    }
    Check 'test web server started' { $up }

    $before = @(Get-ChildItem (Join-Path $Root 'out\device-reports') -Directory -ErrorAction SilentlyContinue | ForEach-Object FullName)
    Run $collect @('127.0.0.1', '-Port', "$port")
    $new = @(Get-ChildItem (Join-Path $Root 'out\device-reports') -Directory | Where-Object { $before -notcontains $_.FullName })
    Check 'report fetched and accepted' { $script:rc -eq 0 -and $script:out -match 'Phase 1: ACCEPTED' -and $new.Count -eq 1 }
    Check 'files saved, missing ones skipped' {
        (Test-Path (Join-Path $new[0].FullName 'idle-report.json')) -and (Test-Path (Join-Path $new[0].FullName 'dmesg-boot.txt')) -and
        (Test-Path (Join-Path $new[0].FullName 'acceptance.txt')) -and -not (Test-Path (Join-Path $new[0].FullName 'sensors.json'))
    }
    $new | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force }

    Remove-Item (Join-Path $www 'idle-report.json')
    Run $collect @('127.0.0.1', '-Port', "$port")
    Check 'no idle report: exit 2' { $script:rc -eq 2 -and $script:out -match 'no idle report' }
} finally {
    if ($srv -and -not $srv.HasExited) { Stop-Process -Id $srv.Id -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "boot helper (Windows) tests: $($script:pass) passed, $($script:fail) failed"
if ($script:fail -gt 0) { exit 1 }
