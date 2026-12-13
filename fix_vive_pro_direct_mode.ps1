<#
.SYNOPSIS
Registers the original HTC Vive Pro (EDID VID=0xD222 / PID=0xAA02) as a hidden
Direct Display Mode headset in AMD LiquidVR (amdlvr64.dll).

.DESCRIPTION
SteamVR's vrserver.exe skips calling AMD's RegisterHiddenDisplay for the
original Vive Pro (0xD222 / 0xAA02) because it checks for a legacy AMD file
(ati2erec.dll >= 23.20.15033.5003) that modern AMD Adrenalin drivers no longer
ship. This script calls RegisterHiddenDisplay directly via AMD's amdlvr64.dll
with zero external dependencies.

.EXAMPLE
.\fix_vive_pro_direct_mode.ps1

.EXAMPLE
.\fix_vive_pro_direct_mode.ps1 -Status

.EXAMPLE
.\fix_vive_pro_direct_mode.ps1 -Unregister
#>

param(
    [switch]$Status,
    [switch]$Unregister,
    [uint16]$VendorId = 0xD222,
    [uint16]$ProductId = 0xAA02,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Also support POSIX-style --status / --unregister / --disable flags
if ($ExtraArgs) {
    foreach ($arg in $ExtraArgs) {
        switch ($arg.ToLowerInvariant()) {
            '--status'     { $Status = $true }
            '--unregister' { $Unregister = $true }
            '--disable'    { $Unregister = $true }
            '--help'       { Get-Help $MyInvocation.MyCommand.Path -Detailed; exit 0 }
            '-h'           { Get-Help $MyInvocation.MyCommand.Path -Detailed; exit 0 }
            default {
                Write-Host "Unknown option: $arg" -ForegroundColor Red
                Write-Host "Usage: fix_vive_pro_direct_mode.ps1 [-Status | --status] [-Unregister | --unregister]"
                exit 2
            }
        }
    }
}

if (-not [Environment]::Is64BitProcess) {
    Write-Host "ERROR: This script must run in 64-bit PowerShell to load amdlvr64.dll." -ForegroundColor Red
    exit 1
}

$csharpSource = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class AmdLiquidVrDirectMode
{
    private const ulong ALVR_VERSION = 0x00010000000B0000UL;

    private const int VTBL_CREATE_DISPLAY_MANAGER = 0x00;
    private const int VTBL_RELEASE                = 0x10;
    private const int VTBL_DESC_GET_ID            = 0x18;
    private const int VTBL_ENUM_NEXT              = 0x20;
    private const int VTBL_ENUMERATE_DISPLAYS     = 0x48;
    private const int VTBL_DESC_GET_VID           = 0x58;
    private const int VTBL_DESC_GET_PID           = 0x60;
    private const int VTBL_REGISTER_HIDDEN        = 0x60;
    private const int VTBL_UNREGISTER_HIDDEN      = 0x68;

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr LoadLibrary(string lpFileName);

    [DllImport("kernel32.dll", CharSet = CharSet.Ansi, SetLastError = true)]
    private static extern IntPtr GetProcAddress(IntPtr hModule, string procName);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int ALVRDisplayInitFn(ulong version, out IntPtr factory);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int CreateDisplayManagerFn(IntPtr self, uint flags, out IntPtr mgr);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate uint ReleaseFn(IntPtr self);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int EnumerateDisplaysFn(IntPtr self, uint mode, out IntPtr enumerator);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int EnumNextFn(IntPtr self, out IntPtr desc);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate ulong DescGetIdFn(IntPtr self);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate ushort DescGetU16Fn(IntPtr self);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int HiddenDisplayFn(IntPtr self, ushort vid, ushort pidMin, ushort pidMax);

    public sealed class DisplayInfo
    {
        public ulong Id;
        public ushort VendorId;
        public ushort ProductId;
    }

    public sealed class RunResult
    {
        public int ExitCode;
        public string Message;
        public List<DisplayInfo> PrivateDisplays = new List<DisplayInfo>();
        public List<DisplayInfo> PublicDisplays = new List<DisplayInfo>();
    }

    private static T GetVfn<T>(IntPtr objPtr, int byteOffset) where T : class
    {
        IntPtr vtbl = Marshal.ReadIntPtr(objPtr);
        IntPtr fnPtr = Marshal.ReadIntPtr(vtbl, byteOffset);
        return (T)(object)Marshal.GetDelegateForFunctionPointer(fnPtr, typeof(T));
    }

    private static void ReleaseObj(IntPtr objPtr)
    {
        if (objPtr != IntPtr.Zero)
        {
            GetVfn<ReleaseFn>(objPtr, VTBL_RELEASE)(objPtr);
        }
    }

    private static List<DisplayInfo> Enumerate(IntPtr mgr, uint mode)
    {
        var list = new List<DisplayInfo>();
        IntPtr enumPtr;
        int res = GetVfn<EnumerateDisplaysFn>(mgr, VTBL_ENUMERATE_DISPLAYS)(mgr, mode, out enumPtr);
        if (res != 0 || enumPtr == IntPtr.Zero)
        {
            return list;
        }

        try
        {
            var nextFn = GetVfn<EnumNextFn>(enumPtr, VTBL_ENUM_NEXT);
            while (true)
            {
                IntPtr desc;
                if (nextFn(enumPtr, out desc) != 0 || desc == IntPtr.Zero)
                {
                    break;
                }
                try
                {
                    list.Add(new DisplayInfo
                    {
                        Id = GetVfn<DescGetIdFn>(desc, VTBL_DESC_GET_ID)(desc),
                        VendorId = GetVfn<DescGetU16Fn>(desc, VTBL_DESC_GET_VID)(desc),
                        ProductId = GetVfn<DescGetU16Fn>(desc, VTBL_DESC_GET_PID)(desc)
                    });
                }
                finally
                {
                    ReleaseObj(desc);
                }
            }
        }
        finally
        {
            ReleaseObj(enumPtr);
        }

        return list;
    }

    public static RunResult Execute(string dllPath, ushort vid, ushort pid, bool statusOnly, bool unregister)
    {
        var result = new RunResult();

        IntPtr hMod = LoadLibrary(dllPath);
        if (hMod == IntPtr.Zero)
        {
            int err = Marshal.GetLastWin32Error();
            result.ExitCode = 1;
            result.Message = string.Format("Could not load AMD LiquidVR DLL ({0}), Win32 error {1}. Make sure AMD Adrenalin drivers are installed.", dllPath, err);
            return result;
        }

        IntPtr initProc = GetProcAddress(hMod, "ALVRDisplayInit");
        if (initProc == IntPtr.Zero)
        {
            result.ExitCode = 1;
            result.Message = "ALVRDisplayInit export was not found in amdlvr64.dll.";
            return result;
        }

        var alvrDisplayInit = (ALVRDisplayInitFn)Marshal.GetDelegateForFunctionPointer(initProc, typeof(ALVRDisplayInitFn));
        IntPtr dispFactory;
        int res = alvrDisplayInit(ALVR_VERSION, out dispFactory);
        if (res != 0 || dispFactory == IntPtr.Zero)
        {
            result.ExitCode = 1;
            result.Message = string.Format("ALVRDisplayInit failed with code {0}.", res);
            return result;
        }

        var createMgr = GetVfn<CreateDisplayManagerFn>(dispFactory, VTBL_CREATE_DISPLAY_MANAGER);
        IntPtr mgr;
        res = createMgr(dispFactory, 0, out mgr);
        if (res != 0 || mgr == IntPtr.Zero)
        {
            result.ExitCode = 1;
            result.Message = string.Format("CreateDisplayManager failed with code {0}.", res);
            return result;
        }

        try
        {
            if (!statusOnly)
            {
                int vtblOffset = unregister ? VTBL_UNREGISTER_HIDDEN : VTBL_REGISTER_HIDDEN;
                int opRes = GetVfn<HiddenDisplayFn>(mgr, vtblOffset)(mgr, vid, pid, pid);
                if (opRes != 0)
                {
                    result.ExitCode = 1;
                    result.Message = string.Format("{0} failed with code {1}.",
                        unregister ? "UnregisterHiddenDisplay" : "RegisterHiddenDisplay", opRes);
                    return result;
                }

                result.Message = string.Format("SUCCESS: {0} Vive Pro (VID=0x{1:X4}, PID=0x{2:X4}) {3} AMD Direct Display Mode.",
                    unregister ? "Unregistered" : "Registered",
                    vid,
                    pid,
                    unregister ? "from" : "for");
            }
            else
            {
                result.Message = "Read-only status check complete.";
            }

            // Re-open DisplayManager to reflect updated display visibility state
            ReleaseObj(mgr);
            mgr = IntPtr.Zero;
            if (createMgr(dispFactory, 0, out mgr) == 0 && mgr != IntPtr.Zero)
            {
                result.PrivateDisplays = Enumerate(mgr, 2);
                result.PublicDisplays = Enumerate(mgr, 0);
            }

            result.ExitCode = 0;
            return result;
        }
        finally
        {
            ReleaseObj(mgr);
        }
    }
}
'@

if (-not ('AmdLiquidVrDirectMode' -as [type])) {
    Add-Type -TypeDefinition $csharpSource -Language CSharp
}

$sysRoot = if ($env:SystemRoot) { $env:SystemRoot } else { 'C:\Windows' }
$dllPath = Join-Path $sysRoot 'System32\amdlvr64.dll'

$res = [AmdLiquidVrDirectMode]::Execute($dllPath, $VendorId, $ProductId, [bool]$Status, [bool]$Unregister)

if ($res.ExitCode -ne 0) {
    Write-Host "ERROR: $($res.Message)" -ForegroundColor Red
    exit $res.ExitCode
}

Write-Host $res.Message -ForegroundColor Green

$inPrivate = $false
foreach ($d in $res.PrivateDisplays) {
    if ($d.VendorId -eq $VendorId -and $d.ProductId -eq $ProductId) { $inPrivate = $true }
}
$inPublic = $false
foreach ($d in $res.PublicDisplays) {
    if ($d.VendorId -eq $VendorId -and $d.ProductId -eq $ProductId) { $inPublic = $true }
}

if ($inPrivate) {
    Write-Host "Status: Vive Pro is currently connected and HIDDEN in Direct Display Mode." -ForegroundColor Cyan
} elseif ($inPublic) {
    Write-Host "Status: Vive Pro is currently listed as a desktop monitor. Power-cycle the Link Box." -ForegroundColor Yellow
} else {
    if ($Status) {
        Write-Host "Status: Vive Pro is not currently powered on / detected (Private displays: $($res.PrivateDisplays.Count), Public displays: $($res.PublicDisplays.Count))."
    } else {
        Write-Host "Status: Registration applied. Turn on (or power-cycle) your Vive Pro Link Box and launch SteamVR."
    }
}

exit 0
