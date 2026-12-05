# Test scripts\windows\backup-phone.ps1 against tests\windows\fake_adb.py.
# Covers: a folder pull that fails part-way (recovered file by file), a file
# the host cannot store (reported, exit 1), a non-English file name, split
# APKs, SHA256SUMS, re-running to fill a gap, and the phone dropping off USB.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\windows\test-backup-phone.ps1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$T = Join-Path ([IO.Path]::GetTempPath()) ('h3-backup-test-' + [guid]::NewGuid().ToString('N'))
$script:pass = 0; $script:fail = 0
function Check([string] $name, [scriptblock] $cond) {
    if (& $cond) { Write-Host "ok   - $name"; $script:pass++ } else { Write-Host "FAIL - $name"; $script:fail++ }
}
function Put([string] $path, [string] $text) {
    New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
    [IO.File]::WriteAllText($path, $text)
}
function Read([string] $path) { [IO.File]::ReadAllText($path) }

try {
    $P = Join-Path $T 'phone'
    Put "$P\sdcard\DCIM\Camera\IMG_0001.jpg" 'jpeg-1'
    Put "$P\sdcard\DCIM\Camera\IMG_0002_flaky.jpg" 'jpeg-2-flaky'
    Put "$P\sdcard\Download\file with spaces.pdf" 'pdf'
    Put "$P\sdcard\Download\BADNAME.txt" 'x'
    Put "$P\sdcard\Download\empty.txt" ''
    Put ("$P\sdcard\Music\caf" + [char]0x00E9 + '.mp3') 'music'
    Put "$P\sdcard\Android\media\app\voice.opus" 'media'
    Put "$P\apps\com.example-1\base.apk" 'apk-base'
    Put "$P\apps\com.example-1\split_config.arm64_v8a.apk" 'apk-split'

    $py = (Get-Command python.exe -ErrorAction SilentlyContinue)
    if (-not $py) { $py = Get-Command python3.exe }
    $env:H3_ADB = $py.Source
    $env:H3_ADB_PREFIX = Join-Path $PSScriptRoot 'fake_adb.py'
    $env:FAKE = $P
    $env:PYTHONIOENCODING = 'utf-8'   # real adb prints UTF-8
    $B = Join-Path $T 'backup'
    $ps1 = Join-Path $Root 'scripts\windows\backup-phone.ps1'

    # --- run 1 ----------------------------------------------------------------
    $ErrorActionPreference = 'Continue'
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $ps1 $B 6>&1 2>&1 | Out-String
    $rc = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    Check 'exit 1 when a file could not be copied' { $rc -eq 1 }
    Check 'inventory lists 7 files' { @(Get-Content -LiteralPath "$B\phone-files.txt").Count -eq 7 }
    Check 'flaky file recovered by the file-by-file retry' { (Read "$B\internal-storage\DCIM\Camera\IMG_0002_flaky.jpg") -eq 'jpeg-2-flaky' }
    Check 'file name with spaces copied' { Test-Path -LiteralPath "$B\internal-storage\Download\file with spaces.pdf" }
    Check 'non-English file name copied' { Test-Path -LiteralPath ("$B\internal-storage\Music\caf" + [char]0x00E9 + '.mp3') }
    Check 'empty file copied' { Test-Path -LiteralPath "$B\internal-storage\Download\empty.txt" }
    Check 'Android/media copied' { Test-Path -LiteralPath "$B\internal-storage\Android\media\app\voice.opus" }
    Check 'only the unstorable file is reported' { (Read "$B\not-copied.txt").Trim() -eq '1 Download/BADNAME.txt' }
    Check 'summary names the count' { $out -match 'NOT COPIED: 1 files' }
    Check 'both split APKs copied' { (Test-Path "$B\apks\com.example\base.apk") -and (Test-Path "$B\apks\com.example\split_config.arm64_v8a.apk") }
    Check 'device info and package list saved' { ((Get-Item "$B\device-info.txt").Length -gt 0) -and ((Read "$B\packages.txt") -match 'com.example') }
    Check 'SHA256SUMS matches the files' {
        $ok = $true
        foreach ($l in (Get-Content -LiteralPath "$B\SHA256SUMS" -Encoding UTF8)) {
            $h, $rel = $l -split '  ', 2
            $f = Join-Path $B ($rel -replace '/', '\')
            if ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant() -ne $h) { $ok = $false }
        }
        $ok -and @(Get-Content -LiteralPath "$B\SHA256SUMS").Count -eq 8
    }

    # --- run 2: a lost local file is fetched again; unstorable file gone --------
    Remove-Item -LiteralPath "$B\internal-storage\DCIM\Camera\IMG_0001.jpg", "$P\sdcard\Download\BADNAME.txt"
    $ErrorActionPreference = 'Continue'
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $ps1 $B -NoHash 6>&1 2>&1 | Out-String
    $rc = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    Check 're-run exits 0 when everything is copied' { $rc -eq 0 }
    Check 're-run restored the missing file' { (Read "$B\internal-storage\DCIM\Camera\IMG_0001.jpg") -eq 'jpeg-1' }
    Check 'nothing left in not-copied.txt' { (Get-Item -LiteralPath "$B\not-copied.txt").Length -eq 0 }
    if ($script:fail -gt 0) { Write-Host $out }

    # --- run 3: the phone drops off USB in the middle of DCIM ------------------
    $B3 = Join-Path $T 'backup3'
    $env:FAKE_DROP_ON = 'DCIM'
    $env:FAKE_STATE = Join-Path $T 'drop-state'
    $env:H3_WAIT_SECONDS = '0'
    $ErrorActionPreference = 'Continue'
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $ps1 $B3 -NoHash 6>&1 2>&1 | Out-String
    $rc = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    Remove-Item Env:FAKE_DROP_ON, Env:FAKE_STATE, Env:H3_WAIT_SECONDS
    Check 'disconnect was simulated' { (Read (Join-Path $T 'drop-state')).Trim() -eq '0' }
    Check 'waited for the phone and said so' { ($out -match 'no longer connected') -and ($out -match 'connected again') }
    Check 'backup completes after the disconnect' { $rc -eq 0 }
    Check 'every DCIM file copied after the disconnect' {
        ((Read "$B3\internal-storage\DCIM\Camera\IMG_0001.jpg") -eq 'jpeg-1') -and
        ((Read "$B3\internal-storage\DCIM\Camera\IMG_0002_flaky.jpg") -eq 'jpeg-2-flaky')
    }
    Check 'folders after DCIM copied too' { Test-Path -LiteralPath ("$B3\internal-storage\Music\caf" + [char]0x00E9 + '.mp3') }

    # --- run 4: a partly copied folder is completed without re-copying it ------
    Remove-Item -LiteralPath "$B3\internal-storage\DCIM\Camera\IMG_0002_flaky.jpg"
    $keep = (Get-Item -LiteralPath "$B3\internal-storage\DCIM\Camera\IMG_0001.jpg").LastWriteTimeUtc
    Start-Sleep -Milliseconds 1100
    $ErrorActionPreference = 'Continue'
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $ps1 $B3 -NoHash 6>&1 2>&1 | Out-String
    $rc = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    Check 'partly copied folder completed' { ($rc -eq 0) -and ((Read "$B3\internal-storage\DCIM\Camera\IMG_0002_flaky.jpg") -eq 'jpeg-2-flaky') }
    Check 'files already copied are not copied again' {
        ($out -notmatch 'copying DCIM') -and ((Get-Item -LiteralPath "$B3\internal-storage\DCIM\Camera\IMG_0001.jpg").LastWriteTimeUtc -eq $keep)
    }
    if ($script:fail -gt 0) { Write-Host $out }
} finally {
    Remove-Item -LiteralPath $T -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host "backup-phone (Windows) tests: $($script:pass) passed, $($script:fail) failed"
if ($script:fail -gt 0) { exit 1 }
