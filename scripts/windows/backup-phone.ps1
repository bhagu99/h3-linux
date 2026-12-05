<#
.SYNOPSIS
  Back up an Android phone over USB (adb) before unlocking the bootloader
  erases it. Native Windows version of scripts/backup-phone.sh.

.DESCRIPTION
  Read-only: nothing on the phone is changed, moved or deleted.

  Copies into the destination folder:
    internal-storage\   the whole internal storage (/storage/emulated/0):
                        DCIM, Pictures, Movies, Music, Download, Documents,
                        Android\media (e.g. WhatsApp photos), ...
    apks\<package>\     the APK files of apps you installed (not app data)
    packages.txt, device-info.txt, phone-files.txt (inventory of the phone)
    SHA256SUMS          checksums of the copy (skip with -NoHash)

  Without root it CANNOT copy: app private data (chats, game saves, app
  settings), SMS, call log, contacts. Back those up with the apps themselves
  or Google backup first.

  Every file is checked against the phone's size list. Anything that could
  not be copied is listed in not-copied.txt. Running again with the same
  destination only fetches what is still missing.

.EXAMPLE
  backup-phone.cmd
  backup-phone.cmd D:\PhoneBackup
  powershell -ExecutionPolicy Bypass -File backup-phone.ps1 D:\PhoneBackup -NoHash
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)] [string] $Destination,
    [switch] $NoApks,
    [switch] $NoHash
)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$Src = '/storage/emulated/0'
$Utf8 = New-Object System.Text.UTF8Encoding($false)
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$script:ErrLog = $null
$script:WaitSeconds = 3
if ($env:H3_WAIT_SECONDS) { $script:WaitSeconds = [int] $env:H3_WAIT_SECONDS }   # test hook

function Say([string] $m)  { Write-Host "[h3] $m" -ForegroundColor Cyan }
function Warn([string] $m) { Write-Host "[h3] WARNING: $m" -ForegroundColor Yellow }
function Fail([string] $m) { Write-Host "[h3] ERROR: $m" -ForegroundColor Red; exit 2 }

# --- adb ----------------------------------------------------------------------
function Find-Adb {
    if ($env:H3_ADB) { return $env:H3_ADB }   # test hook (see tests\windows)
    $c = Get-Command adb.exe -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $home3 = Join-Path $env:LOCALAPPDATA 'H3Linux'
    $local = Join-Path $home3 'platform-tools\adb.exe'
    if (Test-Path -LiteralPath $local) { return $local }

    $url = 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip'
    Write-Host ''
    Write-Host 'adb (Android SDK Platform-Tools) was not found on this computer.'
    Write-Host 'It can be downloaded now from Google:'
    Write-Host "  $url"
    Write-Host "  (about 15 MB; use is subject to the Android SDK license; it is"
    Write-Host "   unpacked to $home3\platform-tools and nothing else is installed)"
    $ans = Read-Host 'Download it now? Type yes to continue'
    if ($ans -ne 'yes') {
        Fail 'adb is needed. Install Android SDK Platform-Tools, add it to PATH, then run this again.'
    }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    New-Item -ItemType Directory -Force -Path $home3 | Out-Null
    $zip = Join-Path $home3 'platform-tools-latest-windows.zip'
    Say 'downloading Platform-Tools'
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip
    Expand-Archive -LiteralPath $zip -DestinationPath $home3 -Force
    Remove-Item -LiteralPath $zip
    if (-not (Test-Path -LiteralPath $local)) { Fail "adb.exe not found in the download ($local)" }
    return $local
}

# Quote one argument for a Windows command line (MSVC rules, used by adb.exe).
function ConvertTo-Arg([string] $a) {
    if ($a -eq '') { return '""' }
    if ($a -notmatch '[\s"]') { return $a }
    $q = [regex]::Replace($a, '(\\*)"', '$1$1\"')
    $q = [regex]::Replace($q, '(\\+)$', '$1$1')
    return '"' + $q + '"'
}

# Run adb. Output is read as UTF-8 so non-English file names survive.
# -Live: adb prints its own progress to this window (only errors captured).
function Invoke-Adb([string[]] $Arguments, [switch] $Live) {
    $all = @($script:AdbPrefix) + $Arguments
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:Adb
    $psi.Arguments = (($all | ForEach-Object { ConvertTo-Arg $_ }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardErrorEncoding = $Utf8
    if (-not $Live) {
        $psi.RedirectStandardOutput = $true
        $psi.StandardOutputEncoding = $Utf8
    }
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $out = ''
    $te = $p.StandardError.ReadToEndAsync()
    if (-not $Live) {
        $to = $p.StandardOutput.ReadToEndAsync()
        $p.WaitForExit()
        $out = $to.Result -replace "`r", ''
    } else {
        $p.WaitForExit()
    }
    $err = $te.Result
    if ($err -and $script:ErrLog) { [IO.File]::AppendAllText($script:ErrLog, $err, $Utf8) }
    if ($err -and $Live) { Write-Host $err.TrimEnd() -ForegroundColor DarkYellow }
    return [pscustomobject]@{ Code = $p.ExitCode; Out = $out; Err = $err }
}

function Test-PhoneConnected {
    $log = $script:ErrLog; $script:ErrLog = $null   # don't log every poll
    try { return ((Invoke-Adb @('get-state')).Out.Trim() -eq 'device') } finally { $script:ErrLog = $log }
}

# Block until the phone is back (cable unplugged, phone locked or asleep,
# USB debugging prompt shown again). Gives up after 30 minutes.
function Wait-Phone {
    if (Test-PhoneConnected) { return }
    Write-Host ''
    Warn 'the phone is no longer connected. Check the cable, unlock the phone and accept'
    Warn '"Allow USB debugging?" if it appears. Waiting for it (Ctrl+C to stop; running this'
    Warn 'again later continues where it stopped).'
    $deadline = (Get-Date).AddMinutes(30)
    while (-not (Test-PhoneConnected)) {
        if ((Get-Date) -gt $deadline) { Fail 'the phone did not come back within 30 minutes. Run this again to continue.' }
        Start-Sleep -Seconds $script:WaitSeconds
    }
    Say 'phone connected again, continuing'
}

# adb pull that survives disconnections: if it fails because the phone went
# away, wait for it and try again. Returns $true on success.
function Invoke-Pull([string[]] $Arguments, [switch] $Live) {
    for ($try = 1; $try -le 5; $try++) {
        $r = Invoke-Adb (@('pull') + $Arguments) -Live:$Live
        if ($r.Code -eq 0) { return $true }
        if (Test-PhoneConnected) { return $false }   # a real per-file error
        Wait-Phone
    }
    return $false
}

function Get-PhoneLines([string] $Command) {
    return @((Invoke-Adb @('shell', $Command)).Out -split "`n" | Where-Object { $_ -ne '' })
}

function Write-Lines([string] $Path, [string[]] $Lines) {
    [IO.File]::WriteAllLines($Path, [string[]] @($Lines | Where-Object { $null -ne $_ }), $Utf8)
}

# Local Windows path for a phone path relative to internal storage, or $null
# if Windows cannot represent it (characters like : * ? " < > |).
function Get-LocalPath([string] $Rel) {
    try {
        $p = [IO.Path]::Combine($script:Store, ($Rel -replace '/', '\'))
        return [IO.Path]::GetFullPath($p)
    } catch { return $null }
}

function Test-Copied([string] $Rel, [long] $Size) {
    $p = Get-LocalPath $Rel
    if (-not $p) { return $false }
    try {
        $fi = New-Object IO.FileInfo($p)
        return ($fi.Exists -and $fi.Length -eq $Size)
    } catch { return $false }
}

function Get-Missing {
    $m = New-Object System.Collections.Generic.List[string]
    foreach ($k in $script:PhoneFiles.Keys) {
        if (-not (Test-Copied $k $script:PhoneFiles[$k])) { $m.Add($k) }
    }
    return , $m
}

# --- 1. Exactly one phone, USB debugging authorised ---------------------------
$script:Adb = Find-Adb
$script:AdbPrefix = @()
if ($env:H3_ADB_PREFIX) { $script:AdbPrefix = @($env:H3_ADB_PREFIX) }   # test hook

$devs = @((Invoke-Adb @('devices')).Out -split "`n" | Select-Object -Skip 1 |
    Where-Object { $_ -match '^\S+\s+\S+' })
if ($devs.Count -eq 0) {
    Fail 'no phone found: connect the cable, turn on USB debugging, unlock the screen and accept the prompt'
}
if ($devs.Count -gt 1) { Fail "more than one device connected: $($devs -join ', ')" }
$state = ($devs[0] -split '\s+')[1]
if ($state -eq 'unauthorized') {
    Fail 'the phone has not authorised this computer: unlock it and accept "Allow USB debugging?"'
}
if ($state -ne 'device') { Fail "phone state is '$state' (it must be running Android with USB debugging on)" }

$model = ((Invoke-Adb @('shell', 'getprop ro.product.model')).Out).Trim()
$serial = ((Invoke-Adb @('get-serialno')).Out).Trim()
$android = ((Invoke-Adb @('shell', 'getprop ro.build.version.release')).Out).Trim()
Say "phone: $model (serial $serial, Android $android)"

if (-not $Destination) {
    $safe = ($model -replace '[^A-Za-z0-9]', '-')
    if (-not $safe) { $safe = 'android' }
    $Destination = Join-Path $RepoRoot ("backup\phone-$safe-" + (Get-Date -Format 'yyyyMMdd'))
}
New-Item -ItemType Directory -Force -Path $Destination | Out-Null
$Dest = (Resolve-Path -LiteralPath $Destination).Path
$script:Store = Join-Path $Dest 'internal-storage'
New-Item -ItemType Directory -Force -Path $script:Store | Out-Null
$script:ErrLog = Join-Path $Dest 'adb-errors.log'
Say "backup folder: $Dest"

# --- 2. Inventory of the phone ------------------------------------------------
Write-Lines (Join-Path $Dest 'device-info.txt') (Get-PhoneLines 'getprop')
Write-Lines (Join-Path $Dest 'packages.txt') (Get-PhoneLines 'pm list packages -3 -f')
Say 'listing internal storage (can take a minute)'
$script:PhoneFiles = New-Object 'System.Collections.Generic.SortedDictionary[string,long]' ([StringComparer]::Ordinal)
$prefix = '^' + [regex]::Escape($Src) + '/+'
foreach ($l in (Get-PhoneLines "find $Src/ -type f -exec stat -c '%s %n' {} + 2>/dev/null")) {
    if ($l -match '^(\d+) (.+)$') {
        $script:PhoneFiles[($Matches[2] -replace $prefix, '')] = [long] $Matches[1]
    }
}
$inv = foreach ($k in $script:PhoneFiles.Keys) { "$($script:PhoneFiles[$k]) $k" }
Write-Lines (Join-Path $Dest 'phone-files.txt') @($inv)
$nfiles = $script:PhoneFiles.Count
$nbytes = [long] 0
foreach ($v in $script:PhoneFiles.Values) { $nbytes += $v }
Say ("internal storage: {0} files, {1:N0} MiB" -f $nfiles, ($nbytes / 1MB))
if ($nfiles -eq 0) { Warn 'no files listed: is the phone unlocked (past the lock screen)?' }

$free = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Dest))).AvailableFreeSpace
if ($nbytes + 1GB -gt $free) {
    Fail ("not enough space: need about {0:N0} MiB, {1:N0} MiB free on {2}" -f (($nbytes + 1GB) / 1MB), ($free / 1MB), [IO.Path]::GetPathRoot($Dest))
}

# --- 3. Copy: whole top-level folders first, then file by file what's missing --
Say 'keep the phone unlocked and on the cable until this finishes. If it locks or'
Say 'sleeps, adb loses it: turn on Developer options > Stay awake, or set a long'
Say 'screen timeout. If the phone drops off anyway, this waits for it to come back.'
# A folder is copied in one go only when none of its files are here yet (first
# run). A partly copied folder (an earlier run was cut off) is completed file
# by file below, so nothing already copied is sent again.
$missing = Get-Missing
$total = @{}; $absent = @{}
foreach ($k in $script:PhoneFiles.Keys) { $t = ($k -split '/', 2)[0]; $total[$t] = 1 + [int] $total[$t] }
foreach ($k in $missing) { $t = ($k -split '/', 2)[0]; $absent[$t] = 1 + [int] $absent[$t] }
foreach ($e in (Get-PhoneLines "ls -A1 $Src/")) {
    $lp = Get-LocalPath $e
    if (-not $lp) { continue }   # name Windows cannot store; reported below
    $here = Test-Path -LiteralPath $lp
    if ($here -and ([int] $absent[$e] -eq 0 -or [int] $absent[$e] -lt [int] $total[$e])) { continue }
    Wait-Phone
    Say "copying $e"
    $r = Invoke-Adb @('pull', '-a', "$Src/$e", $script:Store) -Live
    if ($r.Code -ne 0) {
        Warn "$($e): not everything copied in one go, the rest is fetched file by file"
        Wait-Phone
    }
}

$missing = Get-Missing
if ($missing.Count -gt 0) {
    Say "copying $($missing.Count) remaining files one by one"
    $i = 0
    foreach ($rel in $missing) {
        $i++
        Write-Progress -Activity 'Copying remaining files' -Status $rel -PercentComplete (100 * $i / $missing.Count)
        $lp = Get-LocalPath $rel
        if (-not $lp) { continue }
        try { [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($lp)) | Out-Null } catch { continue }
        Invoke-Pull @('-a', "$Src/$rel", $lp) | Out-Null
    }
    Write-Progress -Activity 'Copying remaining files' -Completed
}
$notCopied = Get-Missing
Write-Lines (Join-Path $Dest 'not-copied.txt') @($notCopied | ForEach-Object { "$($script:PhoneFiles[$_]) $_" })

# --- 4. App packages (APKs only: app data needs root) -------------------------
$pkgs = @()
if (-not $NoApks) {
    $pkgs = @(Get-PhoneLines 'pm list packages -3' | ForEach-Object { $_ -replace '^package:', '' } | Sort-Object)
    Say "copying the APKs of $($pkgs.Count) installed apps"
    foreach ($p in $pkgs) {
        $dir = Join-Path (Join-Path $Dest 'apks') $p
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        foreach ($apk in (Get-PhoneLines "pm path $p" | ForEach-Object { $_ -replace '^package:', '' })) {
            $target = Join-Path $dir ($apk -replace '^.*/', '')
            if ((Test-Path -LiteralPath $target) -and (Get-Item -LiteralPath $target).Length -gt 0) { continue }
            if (-not (Invoke-Pull @($apk, $target))) { Warn "could not copy $p ($apk)" }
        }
    }
}

# --- 5. Checksums and summary -------------------------------------------------
if (-not $NoHash) {
    Say 'writing SHA256SUMS (reads the whole backup once)'
    $files = @(foreach ($d in 'internal-storage', 'apks') {
        $full = Join-Path $Dest $d
        if (Test-Path -LiteralPath $full) { Get-ChildItem -LiteralPath $full -Recurse -File -Force }
    })
    $sums = New-Object System.Collections.Generic.List[string]
    $i = 0
    foreach ($f in ($files | Sort-Object FullName)) {
        $i++
        if ($i % 50 -eq 1) { Write-Progress -Activity 'SHA256SUMS' -Status $f.Name -PercentComplete (100 * $i / $files.Count) }
        $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        $sums.Add("$h  " + ($f.FullName.Substring($Dest.Length + 1) -replace '\\', '/'))
    }
    Write-Progress -Activity 'SHA256SUMS' -Completed
    Write-Lines (Join-Path $Dest 'SHA256SUMS') $sums.ToArray()
}

$bad = $notCopied.Count
Write-Host ''
Write-Host "Backup of $model in $Dest"
Write-Host "  internal storage: $($nfiles - $bad) of $nfiles files copied and size-checked"
if (-not $NoApks) { Write-Host "  apps: APKs in apks\ ($($pkgs.Count) packages; app data is not included)" }
if ($bad -gt 0) {
    Write-Host "  NOT COPIED: $bad files, listed in not-copied.txt. Common cause:" -ForegroundColor Yellow
    Write-Host '  names containing : * ? " < > | or ending in a dot or space. Rename them on' -ForegroundColor Yellow
    Write-Host '  the phone (or zip them there) and run this again.' -ForegroundColor Yellow
    exit 1
}
Write-Host '  every listed file was copied. Not included (needs root): app data, SMS,' -ForegroundColor Green
Write-Host '  call log, contacts. Check those are backed up by Google or the apps.' -ForegroundColor Green
exit 0
