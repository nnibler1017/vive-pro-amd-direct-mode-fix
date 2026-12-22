"""
Register HTC Vive Pro (Original, EDID VID=0xD222 / PID=0xAA02) as a hidden
Direct Display Mode headset in AMD LiquidVR (amdlvr64.dll).

Why this is needed:
SteamVR's vrserver.exe skips calling AMD's RegisterHiddenDisplay for the
original Vive Pro (0xD222 / 0xAA02) because it checks for a legacy AMD file
(ati2erec.dll >= 23.20.15033.5003) that modern AMD Adrenalin drivers no longer
ship. Calling RegisterHiddenDisplay directly via amdlvr64.dll performs the
exact registration that SteamVR skips.
"""

import ctypes
import os
import sys

ALVR_VERSION = 0x00010000000B0000
VIVE_PRO_VID = 0xD222
VIVE_PRO_PID = 0xAA02

# ALVRDisplayManager vtable byte offsets (64-bit)
VTBL_RELEASE = 0x10
VTBL_CREATE_DISPLAY_MANAGER = 0x00
VTBL_ENUMERATE_DISPLAYS = 0x48
VTBL_ENUM_NEXT = 0x20
VTBL_DESC_GET_ID = 0x18
VTBL_DESC_GET_VID = 0x58
VTBL_DESC_GET_PID = 0x60
VTBL_REGISTER_HIDDEN = 0x60
VTBL_UNREGISTER_HIDDEN = 0x68


def get_vfn(obj_ptr: ctypes.c_void_p, byte_offset: int, restype, *argtypes):
    vtbl = ctypes.c_void_p.from_address(obj_ptr.value).value
    fn_addr = ctypes.c_void_p.from_address(vtbl + byte_offset).value
    return ctypes.WINFUNCTYPE(restype, *argtypes)(fn_addr)


def release_obj(obj_ptr: ctypes.c_void_p) -> None:
    if obj_ptr and obj_ptr.value:
        rel = get_vfn(obj_ptr, VTBL_RELEASE, ctypes.c_ulong, ctypes.c_void_p)
        rel(obj_ptr)


def enumerate_displays(mgr: ctypes.c_void_p, mode: int):
    enum_fn = get_vfn(
        mgr,
        VTBL_ENUMERATE_DISPLAYS,
        ctypes.c_int,
        ctypes.c_void_p,
        ctypes.c_uint32,
        ctypes.POINTER(ctypes.c_void_p),
    )
    enum_ptr = ctypes.c_void_p()
    res = enum_fn(mgr, mode, ctypes.byref(enum_ptr))
    displays = []
    if res != 0:
        return res, displays
    if not enum_ptr.value:
        # A successful call without an enumerator gives us no visibility data.
        return None, displays

    try:
        next_fn = get_vfn(
            enum_ptr,
            VTBL_ENUM_NEXT,
            ctypes.c_int,
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_void_p),
        )
        while True:
            desc = ctypes.c_void_p()
            if next_fn(enum_ptr, ctypes.byref(desc)) != 0 or not desc.value:
                break
            try:
                vid = get_vfn(desc, VTBL_DESC_GET_VID, ctypes.c_uint16, ctypes.c_void_p)(desc)
                pid = get_vfn(desc, VTBL_DESC_GET_PID, ctypes.c_uint16, ctypes.c_void_p)(desc)
                did = get_vfn(desc, VTBL_DESC_GET_ID, ctypes.c_uint64, ctypes.c_void_p)(desc)
                displays.append((did, vid, pid))
            finally:
                release_obj(desc)
    finally:
        release_obj(enum_ptr)

    return 0, displays


def visibility_message(private, public):
    """Report only what the two display lists establish, regardless of the command."""
    private_result, priv = private
    public_result, pub = public
    if private_result != 0 or public_result != 0:
        return "Status: Display enumeration failed. Vive Pro visibility is unknown."
    vive_priv = any(v == VIVE_PRO_VID and p == VIVE_PRO_PID for _, v, p in priv)
    vive_pub = any(v == VIVE_PRO_VID and p == VIVE_PRO_PID for _, v, p in pub)
    if vive_priv and vive_pub:
        return "Status: Both display lists contain the Vive Pro. Check again with --status."
    if vive_priv:
        return "Status: AMD lists the Vive Pro as HIDDEN from the desktop."
    if vive_pub:
        return "Status: Vive Pro is currently listed as a desktop monitor."
    return "Status: No matching Vive Pro detected. Check Link Box power and retry --status."


def main() -> int:
    args = sys.argv[1:]
    usage = "Usage: python fix_vive_pro_direct_mode.py [--status | --unregister | --disable]"
    if args in (["-h"], ["--help"]):
        print(usage)
        print("No arguments registers the Vive Pro. --status only checks visibility.")
        return 0
    status_only = args == ["--status"]
    unregister = args in (["--unregister"], ["--disable"])
    if args and not (status_only or unregister):
        print(usage, file=sys.stderr)
        return 2
    if sys.platform != "win32" or ctypes.sizeof(ctypes.c_void_p) != 8:
        print("ERROR: Use 64-bit Python on Windows or the PowerShell script.", file=sys.stderr)
        return 1

    return run(status_only=status_only, unregister=unregister)


def run(*, status_only: bool, unregister: bool) -> int:
    dll_path = os.path.join(
        os.environ.get("SystemRoot", r"C:\Windows"), "System32", "amdlvr64.dll"
    )
    try:
        lvr = ctypes.WinDLL(dll_path)
    except OSError as exc:
        print(f"ERROR: Could not load AMD LiquidVR DLL ({dll_path}): {exc}")
        print("Make sure AMD Software: Adrenalin Edition drivers are installed.")
        return 1

    alvr_disp_init = lvr.ALVRDisplayInit
    alvr_disp_init.argtypes = [ctypes.c_uint64, ctypes.POINTER(ctypes.c_void_p)]
    alvr_disp_init.restype = ctypes.c_int

    disp_factory = ctypes.c_void_p()
    res = alvr_disp_init(ALVR_VERSION, ctypes.byref(disp_factory))
    if res != 0 or not disp_factory.value:
        print(f"ERROR: ALVRDisplayInit failed with code {res}.")
        return 1

    create_mgr = get_vfn(
        disp_factory,
        VTBL_CREATE_DISPLAY_MANAGER,
        ctypes.c_int,
        ctypes.c_void_p,
        ctypes.c_uint32,
        ctypes.POINTER(ctypes.c_void_p),
    )
    mgr = ctypes.c_void_p()
    res = create_mgr(disp_factory, 0, ctypes.byref(mgr))
    if res != 0 or not mgr.value:
        print(f"ERROR: CreateDisplayManager failed with code {res}.")
        return 1

    try:
        if not status_only:
            if unregister:
                fn = get_vfn(
                    mgr,
                    VTBL_UNREGISTER_HIDDEN,
                    ctypes.c_int,
                    ctypes.c_void_p,
                    ctypes.c_uint16,
                    ctypes.c_uint16,
                    ctypes.c_uint16,
                )
                r = fn(mgr, VIVE_PRO_VID, VIVE_PRO_PID, VIVE_PRO_PID)
                if r != 0:
                    print(f"ERROR: UnregisterHiddenDisplay failed with code {r}.")
                    return 1
                print(
                    f"SUCCESS: Unregistered Vive Pro (VID=0x{VIVE_PRO_VID:04X}, "
                    f"PID=0x{VIVE_PRO_PID:04X}) from AMD Direct Display Mode."
                )
            else:
                fn = get_vfn(
                    mgr,
                    VTBL_REGISTER_HIDDEN,
                    ctypes.c_int,
                    ctypes.c_void_p,
                    ctypes.c_uint16,
                    ctypes.c_uint16,
                    ctypes.c_uint16,
                )
                r = fn(mgr, VIVE_PRO_VID, VIVE_PRO_PID, VIVE_PRO_PID)
                if r != 0:
                    print(f"ERROR: RegisterHiddenDisplay failed with code {r}.")
                    return 1
                print(
                    f"SUCCESS: Registered Vive Pro (VID=0x{VIVE_PRO_VID:04X}, "
                    f"PID=0x{VIVE_PRO_PID:04X}) for AMD Direct Display Mode."
                )

        # Re-open DisplayManager to reflect updated display visibility state
        release_obj(mgr)
        mgr = ctypes.c_void_p()
        if create_mgr(disp_factory, 0, ctypes.byref(mgr)) == 0 and mgr.value:
            print(visibility_message(enumerate_displays(mgr, 2), enumerate_displays(mgr, 0)))
        else:
            print("Status: Cannot reopen the display manager. Vive Pro visibility is unknown.")
    finally:
        release_obj(mgr)

    return 0


if __name__ == "__main__":
    sys.exit(main())
