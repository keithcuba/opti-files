<#
.SYNOPSIS
    LatencyMeter portable launcher.

.DESCRIPTION
    Compiled into LatencyMeter.exe by build\build.ps1. The toolkit files
    (Post Install.ps1, PhotoViewer.reg, attestation.txt and the opti\ tools)
    are appended to the end of the exe as a zip "payload".

    On start the launcher picks ONE data folder and keeps everything there:

        <folder containing LatencyMeter.exe>\LatencyMeter\
            Toolkit\   all toolkit files, unpacked from the exe
            Logs\      one sub-folder per run: <date>_<time>_<PC name>\
            Work\      scratch files used while the tweaks run

    If the exe's folder is not writable (read-only USB stick, Program Files,
    network share, ...) it falls back to %LOCALAPPDATA%\LatencyMeter.
    -DataDir overrides both.

.PARAMETER DataDir
    Use this folder as the data folder instead of the default.

.PARAMETER UnpackOnly
    Create the data folder, unpack the toolkit and exit (no menu).

.PARAMETER SelfPath
    For testing only: read the payload from this file instead of the
    running exe.

    Note: PS2EXE reserves -extract, -debug, -wait, -end and -? on compiled
    exes, so no parameter here may start with those names.
#>
param(
    [string]$DataDir,
    [switch]$UnpackOnly,
    [string]$SelfPath
)

$ErrorActionPreference = 'Stop'

# Replaced by build\build.ps1. The payload id is the SHA-256 of the payload
# zip, so a new build re-unpacks the toolkit and an unchanged one does not.
$AppName    = 'LatencyMeter'
$AppVersion = '__APP_VERSION__'
$PayloadId  = '__PAYLOAD_ID__'

$PayloadMagic = 'LATENCYMETERPAY1'   # 16 ASCII bytes at the very end of the exe

# ------------------------------------------------------------
# Locate the running exe (works compiled and as a plain .ps1)
# ------------------------------------------------------------
function Get-SelfPath {
    if ($SelfPath) { return (Resolve-Path -LiteralPath $SelfPath).ProviderPath }
    if ($PSCommandPath) { return $PSCommandPath }
    return [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
}

function Test-WritableFolder([string]$Path) {
    try {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        $probe = Join-Path $Path ('.write-test-' + [guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllText($probe, 'ok')
        Remove-Item -LiteralPath $probe -Force
        return $true
    } catch {
        return $false
    }
}

function Resolve-DataDir([string]$ExePath) {
    if ($DataDir) {
        if (-not (Test-WritableFolder $DataDir)) { throw "Data folder '$DataDir' is not writable." }
        return (Resolve-Path -LiteralPath $DataDir).ProviderPath
    }
    $nextToExe = Join-Path (Split-Path -Parent $ExePath) $AppName
    if (Test-WritableFolder $nextToExe) { return $nextToExe }

    $base = $env:LOCALAPPDATA
    if (-not $base) { $base = [Environment]::GetFolderPath('LocalApplicationData') }
    $fallback = Join-Path $base $AppName
    if (Test-WritableFolder $fallback) { return $fallback }

    throw "Could not create a writable data folder (tried '$nextToExe' and '$fallback')."
}

# ------------------------------------------------------------
# Logging
# ------------------------------------------------------------
$script:LogFile = $null

function Write-Log {
    param([string]$Message, [string]$Color = 'Gray')
    Write-Host $Message -ForegroundColor $Color
    if ($script:LogFile) {
        $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
        Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8
    }
}

# ------------------------------------------------------------
# Payload: zip appended to the exe, followed by an 8-byte little-endian
# length and the 16-byte magic string.
# ------------------------------------------------------------
function Export-Payload([string]$ExePath, [string]$ZipPath) {
    $fs = [IO.File]::Open($ExePath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        $trailer = 24
        if ($fs.Length -lt $trailer) { return $false }
        $fs.Seek(-$trailer, [IO.SeekOrigin]::End) | Out-Null
        $buf = New-Object byte[] $trailer
        [void]$fs.Read($buf, 0, $trailer)
        $magic = [Text.Encoding]::ASCII.GetString($buf, 8, 16)
        if ($magic -ne $PayloadMagic) { return $false }
        $len = [BitConverter]::ToInt64($buf, 0)
        if ($len -le 0 -or $len -gt ($fs.Length - $trailer)) { throw 'Payload trailer is corrupt.' }

        $fs.Seek(-($trailer + $len), [IO.SeekOrigin]::End) | Out-Null
        $out = [IO.File]::Create($ZipPath)
        try {
            $chunk = New-Object byte[] 1048576
            $left = $len
            while ($left -gt 0) {
                $n = $fs.Read($chunk, 0, [int][Math]::Min($chunk.Length, $left))
                if ($n -le 0) { throw 'Unexpected end of payload.' }
                $out.Write($chunk, 0, $n)
                $left -= $n
            }
        } finally { $out.Dispose() }
        return $true
    } finally { $fs.Dispose() }
}

function Install-Toolkit([string]$ExePath, [string]$Root) {
    $toolkit = Join-Path $Root 'Toolkit'
    $work    = Join-Path $Root 'Work'
    $stamp   = Join-Path $toolkit '.payload-id'

    if ((Test-Path -LiteralPath $stamp) -and ((Get-Content -LiteralPath $stamp -Raw).Trim() -eq $PayloadId)) {
        Write-Log "Toolkit is up to date ($toolkit)."
        return $toolkit
    }

    $zip = Join-Path $work 'payload.zip'
    if (-not (Export-Payload $ExePath $zip)) {
        if (Test-Path -LiteralPath $toolkit) {
            Write-Log 'No payload found in the exe; using the existing Toolkit folder.' 'Yellow'
            return $toolkit
        }
        throw "No toolkit payload found in '$ExePath'. Build the exe with build\build.ps1."
    }

    Write-Log "Unpacking toolkit to $toolkit ..." 'Cyan'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $staging = Join-Path $work 'Toolkit.new'
    if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force }
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $staging)
    Remove-Item -LiteralPath $zip -Force

    if (Test-Path -LiteralPath $toolkit) { Remove-Item -LiteralPath $toolkit -Recurse -Force }
    Move-Item -LiteralPath $staging -Destination $toolkit
    Set-Content -LiteralPath $stamp -Value $PayloadId -Encoding ASCII
    Write-Log 'Toolkit unpacked.' 'Green'
    return $toolkit
}

# ------------------------------------------------------------
# Actions
# ------------------------------------------------------------
function Invoke-PostInstall {
    $script = Join-Path $Toolkit 'Post Install.ps1'
    Write-Host ''
    Write-Host 'Post Install applies system-wide tweaks with no further prompts.' -ForegroundColor Yellow
    Write-Host 'Its last step disables Microsoft Defender and reboots the PC into Safe Mode' -ForegroundColor Yellow
    Write-Host 'and back on its own.' -ForegroundColor Yellow
    $answer = Read-Host 'Type YES to continue'
    if ($answer -ne 'YES') { Write-Log 'Post Install cancelled.'; return }

    $transcript = (Join-Path $RunLogs 'PostInstall.log').Replace("'", "''")
    $target     = $script.Replace("'", "''")
    $command    = "Start-Transcript -LiteralPath '$transcript' -Append | Out-Null; & '$target'; exit `$LASTEXITCODE"

    Write-Log "Starting Post Install (log: $RunLogs)" 'Cyan'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command $command
    Write-Log "Post Install finished with exit code $LASTEXITCODE."
}

function Invoke-PhotoViewer {
    $reg = Join-Path $Toolkit 'PhotoViewer.reg'
    Write-Log "Importing $reg" 'Cyan'
    $out = & reg.exe import $reg 2>&1
    $out | ForEach-Object { Write-Log "  $_" }
    if ($LASTEXITCODE -eq 0) { Write-Log 'Windows Photo Viewer restored.' 'Green' }
    else { Write-Log "reg import failed with exit code $LASTEXITCODE." 'Red' }
}

function Open-Folder([string]$Path) {
    Write-Log "Opening $Path"
    Start-Process explorer.exe -ArgumentList "`"$Path`""
}

# ------------------------------------------------------------
# Start
# ------------------------------------------------------------
$exe  = Get-SelfPath
$Root = Resolve-DataDir $exe

$Work    = Join-Path $Root 'Work'
$Logs    = Join-Path $Root 'Logs'
$RunLogs = Join-Path $Logs ('{0}_{1}' -f (Get-Date -Format 'yyyy-MM-dd_HHmmss'), $env:COMPUTERNAME)
New-Item -ItemType Directory -Path $Work, $RunLogs -Force | Out-Null
$script:LogFile = Join-Path $RunLogs 'launcher.log'

# Post Install.ps1 reads these so its temp files and per-step logs land in
# the same data folder.
$env:LATENCYMETER_HOME = $Root
$env:LATENCYMETER_WORK = $Work
$env:LATENCYMETER_LOGS = $RunLogs

try { $Host.UI.RawUI.WindowTitle = "$AppName $AppVersion (Administrator)" } catch {}

Write-Log "$AppName $AppVersion on $env:COMPUTERNAME"
Write-Log "Executable : $exe"
Write-Log "Data folder: $Root"

try {
    $Toolkit = Install-Toolkit $exe $Root
} catch {
    Write-Log "ERROR: $($_.Exception.Message)" 'Red'
    exit 1
}

if ($UnpackOnly) { exit 0 }

while ($true) {
    Write-Host ''
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host " $AppName $AppVersion" -ForegroundColor Cyan
    Write-Host " Data folder: $Root" -ForegroundColor DarkGray
    Write-Host '============================================================' -ForegroundColor Cyan
    Write-Host '  1  Run Post Install (automated system tweaks)'
    Write-Host '  2  Open the toolkit folder (opti tools, power plans, GPU tools)'
    Write-Host '  3  Restore Windows Photo Viewer'
    Write-Host '  4  Show the TPM attestation steps'
    Write-Host '  5  Open the logs folder'
    Write-Host '  Q  Quit'
    $choice = "$(Read-Host 'Choose')".Trim().ToUpper()
    Write-Log "Menu choice: $choice" 'DarkGray'

    try {
        switch ($choice) {
            '1' { Invoke-PostInstall }
            '2' { Open-Folder (Join-Path $Toolkit 'opti') }
            '3' { Invoke-PhotoViewer }
            '4' { Start-Process notepad.exe -ArgumentList "`"$(Join-Path $Toolkit 'attestation.txt')`"" }
            '5' { Open-Folder $Logs }
            'Q' { Write-Log 'Bye.'; exit 0 }
            default { Write-Host 'Unknown choice.' -ForegroundColor Yellow }
        }
    } catch {
        Write-Log "ERROR: $($_.Exception.Message)" 'Red'
    }
}
