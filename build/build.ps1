<#
.SYNOPSIS
    Builds the portable LatencyMeter.exe.

.DESCRIPTION
    1. Stages the toolkit: Post Install.ps1, PhotoViewer.reg, attestation.txt
       and the contents of opti.zip (as Toolkit\opti\...).
    2. Zips it into a payload and stamps src\LatencyMeter.ps1 with the
       version and the payload's SHA-256.
    3. Compiles the launcher with PS2EXE (requires Windows).
    4. Appends the payload to the exe, followed by an 8-byte length and the
       16-byte magic 'LATENCYMETERPAY1'. The launcher reads it back from the
       end of its own file and unpacks it into its data folder.

    Output: dist\LatencyMeter.exe (one file, nothing to install).

.PARAMETER Version
    File version, e.g. 1.2.0. Defaults to 1.0.<yyMMdd>.

.PARAMETER NoCompile
    Skip PS2EXE and write the stamped launcher script with the payload
    appended to dist\LatencyMeter.payload.bin instead. Used to test the
    packaging on machines without the Windows compiler.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File build\build.ps1
#>
param(
    [string]$Version,
    [switch]$NoCompile
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$repo  = Split-Path -Parent $PSScriptRoot
$out   = Join-Path $repo 'build\out'
$dist  = Join-Path $repo 'dist'
$stage = Join-Path $out 'Toolkit'

if (-not $Version) { $Version = '1.0.' + (Get-Date -Format 'yyMMdd') }
if ($Version -notmatch '^\d+(\.\d+){1,3}$') { throw "Version '$Version' must look like 1.2.3" }

Write-Host "Building LatencyMeter $Version" -ForegroundColor Cyan

foreach ($dir in $out, $dist) {
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
}
New-Item -ItemType Directory -Path $stage -Force | Out-Null

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

# ---- 1. Stage the toolkit --------------------------------------------------
foreach ($file in 'Post Install.ps1', 'PhotoViewer.reg', 'attestation.txt') {
    Copy-Item -LiteralPath (Join-Path $repo $file) -Destination $stage
}
# opti.zip holds a top-level opti\ folder.
[IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $repo 'opti.zip'), $stage)
if (-not (Test-Path -LiteralPath (Join-Path $stage 'opti'))) { throw 'opti.zip did not contain an opti\ folder.' }

# ---- 2. Payload zip and stamped launcher -----------------------------------
$payload = Join-Path $out 'payload.zip'
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $payload, [IO.Compression.CompressionLevel]::Optimal, $false)
$payloadId = (Get-FileHash -LiteralPath $payload -Algorithm SHA256).Hash
$payloadSize = (Get-Item -LiteralPath $payload).Length
Write-Host ("Payload: {0:N1} MB, SHA-256 {1}" -f ($payloadSize / 1MB), $payloadId)

$launcher = Join-Path $out 'LatencyMeter.ps1'
$source = [IO.File]::ReadAllText((Join-Path $repo 'src\LatencyMeter.ps1'))
$source = $source.Replace('__APP_VERSION__', $Version).Replace('__PAYLOAD_ID__', $payloadId)
[IO.File]::WriteAllText($launcher, $source, (New-Object Text.UTF8Encoding $true))

# ---- 3. Compile ------------------------------------------------------------
if ($NoCompile) {
    $exe = Join-Path $dist 'LatencyMeter.payload.bin'
    Copy-Item -LiteralPath $launcher -Destination $exe
} else {
    if (-not (Get-Command Invoke-ps2exe -ErrorAction SilentlyContinue)) {
        Import-Module ps2exe -ErrorAction SilentlyContinue
    }
    if (-not (Get-Command Invoke-ps2exe -ErrorAction SilentlyContinue)) {
        throw 'PS2EXE is not installed. Run: Install-Module ps2exe -Scope CurrentUser'
    }
    $exe = Join-Path $dist 'LatencyMeter.exe'
    $fileVersion = (($Version.Split('.') + @('0', '0', '0'))[0..3]) -join '.'
    Invoke-ps2exe -inputFile $launcher -outputFile $exe `
        -requireAdmin -supportOS -longPaths `
        -title 'LatencyMeter' -product 'LatencyMeter' -description 'LatencyMeter portable toolkit' `
        -version $fileVersion
    if (-not (Test-Path -LiteralPath $exe)) { throw 'PS2EXE did not produce an exe.' }
}

# ---- 4. Append payload -----------------------------------------------------
$fs = [IO.File]::Open($exe, [IO.FileMode]::Append, [IO.FileAccess]::Write)
try {
    $src = [IO.File]::OpenRead($payload)
    try { $src.CopyTo($fs) } finally { $src.Dispose() }
    $len = [BitConverter]::GetBytes([long]$payloadSize)
    $fs.Write($len, 0, 8)
    $magic = [Text.Encoding]::ASCII.GetBytes('LATENCYMETERPAY1')
    $fs.Write($magic, 0, 16)
} finally { $fs.Dispose() }

$size = (Get-Item -LiteralPath $exe).Length
Write-Host ("Done: {0} ({1:N1} MB)" -f $exe, ($size / 1MB)) -ForegroundColor Green
