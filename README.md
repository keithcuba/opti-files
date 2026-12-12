# LatencyMeter

Windows tuning toolkit (Post Install tweaks, power plans, GPU tools, registry
files), packaged as **one portable `LatencyMeter.exe`**. Copy the exe to any
Windows 10/11 PC (or a USB stick) and run it. Nothing is installed.

## Using it

1. Download `LatencyMeter.exe` from the latest
   [GitHub Actions run](../../actions/workflows/build.yml) (artifact) or a
   release.
2. Put it wherever you want its files to live, e.g. `D:\LatencyMeter.exe` on a
   USB stick, and double-click it. It asks for administrator rights once.
3. Pick from the menu:

   | Key | Action |
   |-----|--------|
   | 1 | Run Post Install (automated system tweaks; asks you to type `YES` first) |
   | 2 | Open the toolkit folder (`opti` tools: power plans, AMD/NVIDIA, Autoruns, ...) |
   | 3 | Restore Windows Photo Viewer (`PhotoViewer.reg`) |
   | 4 | Show the TPM attestation steps |
   | 5 | Open the logs folder |

> **Heads up:** Post Install's last step disables Microsoft Defender and
> reboots into Safe Mode and back on its own. Unsigned exes built with PS2EXE
> may also trigger SmartScreen or antivirus warnings.

## Where files and logs go

Everything lives in one folder named `LatencyMeter`, **next to the exe**:

```
LatencyMeter.exe
LatencyMeter\
  Toolkit\                         unpacked toolkit (Post Install.ps1, opti\, ...)
  Logs\
    2026-12-12_165744_GAMING-PC\   one folder per run, named date_time_PC
      launcher.log                 menu choices and launcher messages
      PostInstall.log              full Post Install console output
      3_MMAgent.log ...            one transcript per Post Install step
  Work\                            scratch files written while tweaks run
```

Keeping it next to the exe makes it truly portable: run it from a USB stick
and the logs from every PC you tune collect on the stick, each in its own
folder named with that PC's name.

If that folder can't be written (read-only stick, `Program Files`, network
share) it falls back to `%LOCALAPPDATA%\LatencyMeter`. You can also choose a
folder yourself:

```
LatencyMeter.exe -DataDir C:\Tools\LatencyMeter
LatencyMeter.exe -ExtractOnly        # just unpack the toolkit and exit
```

The toolkit is only unpacked again when the exe is a newer build.

Some Defender and Control Panel steps still write their own temporary files
to `C:\Windows\Temp`, because they have to be found again after the Safe Mode
reboot.

## Building

CI (`.github/workflows/build.yml`) builds the exe on every push and pull
request, checks that it unpacks, and uploads it as an artifact. Pushing a tag
such as `v1.2.0` also attaches it to a GitHub release.

To build locally on Windows:

```powershell
Install-Module ps2exe -Scope CurrentUser
powershell -ExecutionPolicy Bypass -File build\build.ps1 -Version 1.2.0
# -> dist\LatencyMeter.exe
```

How it works: `build\build.ps1` zips `Post Install.ps1`, `PhotoViewer.reg`,
`attestation.txt` and the contents of `opti.zip`, compiles
`src\LatencyMeter.ps1` into an exe with [PS2EXE](https://github.com/MScholtes/PS2EXE),
and appends the zip to the end of the exe. At start-up the exe reads that zip
back out of itself into `LatencyMeter\Toolkit`.

To change what ships, edit the files in the repo root or `opti.zip` and
rebuild.
