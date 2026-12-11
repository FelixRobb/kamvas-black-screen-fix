#!/usr/bin/env python3
"""Take the Kamvas out of macOS "independent output" (window/app mirroring) mode.

This is a diagnostic tool. It switches the mode off for the running session only;
macOS restores the saved setting a few seconds later. fix-kamvas.command is the
lasting fix.

Usage:
  python3 kamvas-independent-fix.py           # list displays only
  python3 kamvas-independent-fix.py --apply   # switch independent output off
  python3 kamvas-independent-fix.py --watch   # apply, then re-apply for 2 minutes
                                              # whenever macOS demotes it again
Output is also written to ~/kamvas-fix-log.txt.
"""
import ctypes
import os
import sys
import time

KAMVAS_VENDOR = 0x2034  # EDID manufacturer "HAT" (Huion)
KAMVAS_MODEL = 0x1563
kCGConfigurePermanently = 2

LOG_PATH = os.path.expanduser("~/kamvas-fix-log.txt")
log_file = open(LOG_PATH, "a")


def log(msg=""):
    print(msg)
    log_file.write(msg + "\n")
    log_file.flush()


cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
sl = ctypes.CDLL("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight")

u32 = ctypes.c_uint32
cg.CGMainDisplayID.restype = u32
cg.CGGetOnlineDisplayList.argtypes = [u32, ctypes.POINTER(u32), ctypes.POINTER(u32)]
cg.CGGetActiveDisplayList.argtypes = [u32, ctypes.POINTER(u32), ctypes.POINTER(u32)]
for name in ("CGDisplayVendorNumber", "CGDisplayModelNumber", "CGDisplaySerialNumber",
             "CGDisplayPixelsWide", "CGDisplayPixelsHigh"):
    getattr(cg, name).argtypes = [u32]
    getattr(cg, name).restype = u32
for name in ("CGDisplayIsActive", "CGDisplayIsOnline", "CGDisplayIsBuiltin",
             "CGDisplayIsInMirrorSet", "CGDisplayIsAsleep"):
    getattr(cg, name).argtypes = [u32]
    getattr(cg, name).restype = ctypes.c_int
cg.CGBeginDisplayConfiguration.argtypes = [ctypes.POINTER(ctypes.c_void_p)]
cg.CGCompleteDisplayConfiguration.argtypes = [ctypes.c_void_p, u32]
cg.CGCancelDisplayConfiguration.argtypes = [ctypes.c_void_p]

sl.SLSGetDisplayList.argtypes = [u32, ctypes.POINTER(u32), ctypes.POINTER(u32)]
sl.SLSDisplaySupportsIndependentOutput.argtypes = [u32]
sl.SLSDisplaySupportsIndependentOutput.restype = ctypes.c_int
sl.SLSConfigureDisplayIndependentOutput.argtypes = [ctypes.c_void_p, u32, ctypes.c_int]
sl.SLSConfigureDisplayIndependentOutput.restype = ctypes.c_int


def id_list(fn):
    ids = (u32 * 32)()
    count = u32(0)
    err = fn(32, ids, ctypes.byref(count))
    return err, [ids[i] for i in range(count.value)]


def describe(did):
    return (f"id={did:#x} vendor={cg.CGDisplayVendorNumber(did):#06x} "
            f"model={cg.CGDisplayModelNumber(did):#06x} "
            f"{cg.CGDisplayPixelsWide(did)}x{cg.CGDisplayPixelsHigh(did)} "
            f"online={cg.CGDisplayIsOnline(did)} active={cg.CGDisplayIsActive(did)} "
            f"builtin={cg.CGDisplayIsBuiltin(did)} mirrored={cg.CGDisplayIsInMirrorSet(did)} "
            f"supportsIndependent={sl.SLSDisplaySupportsIndependentOutput(did)}")


def survey(title):
    log(f"--- {title} ---")
    err, online = id_list(cg.CGGetOnlineDisplayList)
    log(f"CG online (err={err}): {[hex(i) for i in online]}")
    err, active = id_list(cg.CGGetActiveDisplayList)
    log(f"CG active (err={err}): {[hex(i) for i in active]}")
    err, sls = id_list(sl.SLSGetDisplayList)
    log(f"SLS list  (err={err}): {[hex(i) for i in sls]}")
    candidates = set(online) | set(active) | set(sls) | set(range(1, 65))
    found = []
    for did in sorted(candidates):
        if cg.CGDisplayVendorNumber(did) == 0xFFFFFFFF:
            continue
        log("  " + describe(did))
        if (cg.CGDisplayVendorNumber(did) == KAMVAS_VENDOR
                and cg.CGDisplayModelNumber(did) == KAMVAS_MODEL):
            found.append(did)
    return found


def make_regular(did):
    cfg = ctypes.c_void_p()
    err = cg.CGBeginDisplayConfiguration(ctypes.byref(cfg))
    log(f"CGBeginDisplayConfiguration err={err}")
    if err:
        return False
    err = sl.SLSConfigureDisplayIndependentOutput(cfg, did, 0)
    log(f"SLSConfigureDisplayIndependentOutput({did:#x}, off) err={err}")
    if err:
        cg.CGCancelDisplayConfiguration(cfg)
        return False
    err = cg.CGCompleteDisplayConfiguration(cfg, kCGConfigurePermanently)
    log(f"CGCompleteDisplayConfiguration(permanent) err={err}")
    return err == 0


def watch(did, seconds=120):
    log(f"Watching {did:#x} for {seconds}s; re-applying whenever it drops out of the desktop")
    flips = 0
    end = time.time() + seconds
    while time.time() < end:
        if not cg.CGDisplayIsActive(did):
            flips += 1
            log(f"{time.strftime('%H:%M:%S')} Kamvas demoted again (#{flips}); re-applying")
            make_regular(did)
        time.sleep(0.25)
    log(f"Watch finished. Demotions seen: {flips}")


def main():
    log(f"===== {time.strftime('%Y-%m-%d %H:%M:%S')} =====")
    kamvas = survey("before")
    if not kamvas:
        log("Kamvas not found by WindowServer. Is the cable plugged in?")
        return 1
    log(f"Kamvas display id(s): {[hex(d) for d in kamvas]}")
    if "--apply" not in sys.argv and "--watch" not in sys.argv:
        log("Dry run only. Re-run with --apply to switch independent output off.")
        return 0

    for did in kamvas:
        if not make_regular(did):
            return 1

    time.sleep(3)
    survey("after")
    if "--watch" in sys.argv:
        watch(kamvas[0])
        survey("after watch")
    return 0


if __name__ == "__main__":
    sys.exit(main())
