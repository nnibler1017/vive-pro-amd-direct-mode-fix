# HTC Vive Pro AMD Direct Display Mode Fix

A zero-dependency one-click fix for the **original HTC Vive Pro** showing up as a standard desktop monitor on **AMD Radeon GPUs**, where SteamVR gets stuck in an endless **"Enable Direct Display Mode"** loop.

## Symptoms

- Pressing the power button on your Vive Pro Link Box makes Windows treat the headset as an extra extended monitor (`2880x1600`).
- SteamVR prompts you to **Enable Direct Display Mode**, restarts, and keeps showing the exact same prompt.
- Reinstalling or rolling back AMD Adrenalin drivers (including Factory Reset / DDU) does not fix it, or a fresh AMD driver install breaks it again.

## Quick Fix (No Dependencies Required)

1. Download this repository (**Code → Download ZIP** and extract it, or `git clone`).
2. Double-click **`Fix Vive Pro Direct Mode.bat`**.
   - Works out of the box on 64-bit Windows 10 and Windows 11 using built-in PowerShell (no Python or administrator rights required).
3. Power on (or power-cycle) your Vive Pro Link Box and launch **SteamVR**.

> **Note:** If a future AMD Adrenalin update or Factory Reset clears the display registration and the headset acts like a monitor again, just double-click **`Fix Vive Pro Direct Mode.bat`** once more.

## Why This Happens (Root Cause)

On AMD GPUs, SteamVR uses AMD's LiquidVR API (`amdlvr64.dll` → `ALVRDisplayManager::RegisterHiddenDisplay`) to tell the AMD display driver to hide VR headsets from the Windows desktop and route them directly to SteamVR's compositor.

In SteamVR's `vrserver.exe`, before calling `RegisterHiddenDisplay`, there is a hardcoded legacy check **exclusively for the original HTC Vive Pro (`VID=0xD222`, `PID=0xAA02`)**:

1. It checks that `amdlvr64.dll` version is `>= 1.0.3.16` (passes on modern AMD drivers).
2. **Only when `VID == 0xD222 && PID == 0xAA02`**, it calls `GetFileVersionInfoSizeW("ati2erec.dll")` and requires version `>= 23.20.15033.5003` (an old 2018 AMD driver file check).
3. Because modern AMD Adrenalin drivers no longer ship `ati2erec.dll`, that check fails and SteamVR silently skips registering the Vive Pro every time—while still succeeding for the original Vive (`0xD222 / 0xAA01`) and Valve Index (`0xD94D / 0xC207`).

You can verify this in `C:\Program Files (x86)\Steam\logs\vrserver.txt`: you'll see `[Display] Enabling direct mode for AMD` for `0xD222 / 0xAA01` and `0xD94D / 0xC207`, but never for `0xD222 / 0xAA02`.

## How This Fix Works

This tool does **not** patch SteamVR, modify Windows system files, or alter your regular desktop monitors. It simply loads AMD's own `C:\Windows\System32\amdlvr64.dll` and calls:

```text
ALVRDisplayManager::RegisterHiddenDisplay(0xD222, 0xAA02, 0xAA02)
```

—the exact same call SteamVR makes for other headsets, bypassing the broken `ati2erec.dll` check.

## Command-Line Options & Alternatives

### Zero-Dependency PowerShell (`fix_vive_pro_direct_mode.ps1`)

Used automatically by `Fix Vive Pro Direct Mode.bat`. You can also run it from PowerShell:

```powershell
# Register Vive Pro for AMD Direct Display Mode (default)
.\fix_vive_pro_direct_mode.ps1

# Check whether AMD currently sees the Vive Pro as hidden (Direct Mode) or on desktop
.\fix_vive_pro_direct_mode.ps1 -Status

# Undo / unregister the Vive Pro from AMD Direct Display Mode
.\fix_vive_pro_direct_mode.ps1 -Unregister
```

*(Double-dash flags `--status` and `--unregister` are also supported, including when passed to `Fix Vive Pro Direct Mode.bat`.)*

### 64-bit Python 3 Alternative (`fix_vive_pro_direct_mode.py`)

Use **64-bit Python on Windows**. The LiquidVR offsets assume 64-bit pointers. If your Python is 32-bit, use the PowerShell script above. No extra packages are needed.

Running without arguments registers the headset. Use `--help` for usage or `--status` to check visibility. Unknown or combined options exit before loading LiquidVR.

```powershell
python fix_vive_pro_direct_mode.py
python fix_vive_pro_direct_mode.py --status
python fix_vive_pro_direct_mode.py --unregister
```

### Checking the result

After either script succeeds, allow Windows a few seconds to update. If the headset still appears as a monitor, follow the Link Box step above. Check that your other displays retain their layout. Start SteamVR and look for `Headset is using direct mode` in the **latest startup** in Steam's `logs/vrcompositor.txt`. Confirm that you see VR and that the view follows head movement. A successful registration alone cannot verify headset output.

## Compatibility

- **Headset:** Original **HTC Vive Pro** (`DISPLAY\HVRAA02`, EDID `VID=0xD222`, `PID=0xAA02`)
  - *Note: Not needed for HTC Vive Pro 2 (which uses VIVE Console).*
- **GPU:** AMD Radeon GPUs running AMD Software: Adrenalin Edition with `amdlvr64.dll`
- **OS:** Windows 10 / Windows 11 (64-bit)

## License

MIT License — see [LICENSE](LICENSE).
