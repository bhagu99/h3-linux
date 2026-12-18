<#
.SYNOPSIS
  Boot H3 Linux on a supported phone WITHOUT writing anything to it.
  Native Windows version of scripts/temporary-boot.sh.

.DESCRIPTION
  `fastboot boot` loads boot.img into RAM and runs it once. Restarting the
  phone (hold Power, on a OnePlus 6T Power + Volume Up, for 10-15 s) returns
  to whatever is installed. No partition, slot or bootloader setting changes.

  Needs: unlocked bootloader, phone in fastboot mode (adb reboot bootloader),
  USB cable, fastboot (PATH, or -Fastboot, or the copy backup-phone.cmd
  downloads).

  The image is checked against boot.img.json (written when it was built):
  its SHA-256, and which phone it is for. If H3_DEVICE is set it must match.

.EXAMPLE
  temporary-boot.cmd
  temporary-boot.cmd out\ci-fajita\boot.img
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)] [string] $Image,
    [string] $Fastboot,
    [switch] $Yes
)

Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path

function Say([string] $m)  { Write-Host "[h3] $m" -ForegroundColor Cyan }
function Warn([string] $m) { Write-Host "[h3] WARNING: $m" -ForegroundColor Yellow }
function Fail([string] $m) { Write-Host "[h3] ERROR: $m" -ForegroundColor Red; exit 2 }

function Find-Fastboot {
    if ($Fastboot) { return $Fastboot }
    if ($env:H3_FASTBOOT) { return $env:H3_FASTBOOT }   # also the test hook
    $c = Get-Command fastboot.exe -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    $local = Join-Path $env:LOCALAPPDATA 'H3Linux\platform-tools\fastboot.exe'
    if (Test-Path -LiteralPath $local) { return $local }
    Fail 'fastboot not found. Install Android SDK Platform-Tools and add it to PATH, or pass -Fastboot <path to fastboot.exe>.'
}

function ConvertTo-Arg([string] $a) {
    if ($a -eq '') { return '""' }
    if ($a -notmatch '[\s"]') { return $a }
    $q = [regex]::Replace($a, '(\\*)"', '$1$1\"')
    $q = [regex]::Replace($q, '(\\+)$', '$1$1')
    return '"' + $q + '"'
}

# Run fastboot; returns exit code and stdout+stderr (fastboot answers on stderr).
function Invoke-Fastboot([string[]] $Arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:Fb
    $psi.Arguments = ((@($script:FbPrefix) + $Arguments | ForEach-Object { ConvertTo-Arg $_ }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $te = $p.StandardError.ReadToEndAsync()
    $out = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    return [pscustomobject]@{ Code = $p.ExitCode; Text = (($out + $te.Result) -replace "`r", '') }
}

function Get-Var([string] $Name) {
    foreach ($l in ((Invoke-Fastboot @('getvar', $Name)).Text -split "`n")) {
        if ($l -match ('^' + [regex]::Escape($Name) + ':\s*(.*)$')) { return $Matches[1].Trim() }
    }
    return ''
}

# KEY="value" lines of a device.conf
function Read-Conf([string] $Path) {
    $c = @{}
    foreach ($l in (Get-Content -LiteralPath $Path)) {
        if ($l -match '^\s*([A-Z0-9_]+)="?([^"]*)"?\s*$') { $c[$Matches[1]] = $Matches[2] }
    }
    return $c
}

# --- the image ----------------------------------------------------------------
if (-not $Image) { $Image = Join-Path $RepoRoot 'out\boot.img' }
if (-not (Test-Path -LiteralPath $Image)) { Fail "boot image not found: $Image" }
$Image = (Resolve-Path -LiteralPath $Image).Path
$imgDevice = ''
if (Test-Path -LiteralPath "$Image.json") {
    $man = Get-Content -LiteralPath "$Image.json" -Raw | ConvertFrom-Json
    $have = (Get-FileHash -LiteralPath $Image -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($have -ne $man.sha256) { Fail "$Image does not match $Image.json (corrupt or replaced)" }
    if ($man.PSObject.Properties.Name -contains 'device') { $imgDevice = [string] $man.device }
} else {
    Warn "no $Image.json next to the image: it was not verified when it was built"
}
$device = $env:H3_DEVICE
if ($imgDevice) {
    if ($device -and $device -ne $imgDevice) { Fail "$Image was built for $imgDevice, but H3_DEVICE=$device" }
    $device = $imgDevice
} elseif (-not $device) {
    Fail "cannot tell which device $Image is for: set H3_DEVICE"
}
$confPath = Join-Path $RepoRoot "device\$device\device.conf"
if (-not (Test-Path -LiteralPath $confPath)) { Fail "unknown device $device" }
$conf = Read-Conf $confPath
$name = "$($conf['DEVICE_NAME']) ($($conf['DEVICE_CODENAME']))"
Say "image is for the $name"

# --- the phone ----------------------------------------------------------------
$script:Fb = Find-Fastboot
$script:FbPrefix = @()
if ($env:H3_FASTBOOT_PREFIX) { $script:FbPrefix = @($env:H3_FASTBOOT_PREFIX) }   # test hook
$devs = @((Invoke-Fastboot @('devices')).Text -split "`n" | Where-Object { $_.Trim() } | ForEach-Object { ($_ -split '\s+')[0] })
if ($devs.Count -eq 0) { Fail 'no phone in fastboot mode (from Android: adb reboot bootloader). If the phone shows the fastboot screen, the Windows fastboot driver is missing.' }
if ($devs.Count -gt 1) { Fail "more than one phone in fastboot mode: $($devs -join ', ')" }
$product = Get-Var 'product'; $unlocked = Get-Var 'unlocked'; $slot = Get-Var 'current-slot'
Write-Host "fastboot device: serial=$($devs[0]) product=$product unlocked=$unlocked current-slot=$slot"
if ($unlocked -ne 'yes') { Fail 'bootloader is not unlocked (see docs\INSTALL.md); refusing' }

Write-Host ''
Write-Host "About to run: fastboot boot $Image"
Write-Host "  * RAM-only: nothing is flashed, the current slot ($slot) is untouched."
Write-Host '  * If the phone stays in fastboot mode after "Booting OKAY", the dtbo'
Write-Host '    partition of this slot is in the way: docs\INSTALL.md, "Prepare a slot".'
Write-Host '    If you prepared a slot before, the bootloader may have left it: run'
Write-Host '    "fastboot set_active <prepared slot>", "fastboot reboot bootloader", retry.'
Write-Host '  * H3 Linux Phase 1 is experimental and unverified on hardware.'
Write-Host '  * The screen may stay black or show the bootloader splash (the OnePlus 6T'
Write-Host '    should show the kernel console): the sign of life is a new USB network'
Write-Host '    device on this computer (this computer gets the address 172.16.42.2).'
Write-Host '  * To get back: hold Power (OnePlus 6T: Power + Volume Up) for 10-15'
Write-Host '    seconds. The phone restarts normally.'
if (-not $Yes) {
    Write-Host -NoNewline "Is this phone a ${name}? Type 'boot' to continue: "
    $ans = [Console]::In.ReadLine()
    if ("$ans".Trim() -ne 'boot') { Write-Host '[h3] aborted: nothing was sent' -ForegroundColor Yellow; exit 1 }
}
$r = Invoke-Fastboot @('boot', $Image)
Write-Host $r.Text.TrimEnd()
if ($r.Code -ne 0) {
    Fail 'fastboot did not accept the image. The phone is still in fastboot mode and unchanged; restart it with: fastboot reboot'
}
Write-Host ''
Write-Host 'Sent. Next steps (docs\INSTALL.md, "Phase 1: temporary boot"):'
Write-Host '  1. Wait 30-60 s for the USB network device (Remote NDIS) to appear.'
Write-Host '  2. scripts\windows\collect-report.cmd    downloads the phone''s report'
Write-Host '  3. telnet 172.16.42.1                    root shell (no password, USB only)'
exit 0
