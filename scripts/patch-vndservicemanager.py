#!/usr/bin/env python3
"""Patch stock Samsung Android 11 (A705FNXXU5DXD2) /vendor/bin/vndservicemanager
to bypass SELinux checks under Halium 11 (selinux=0, AppArmor enabled).

Why:
Stock /vendor/bin/vndservicemanager aborts with:
  Check failed: selinux_status_open(true) >= 0
Replacing it with /system/bin/servicemanager fails because Android 11
servicemanager uses the "SYST" binder parcel header while vendor HALs
(such as vendor.hwcomposer-2-4 / display.qservice) send "VNDR" over /dev/vndbinder.
Patching the 5 SELinux call sites in stock vndservicemanager to `mov w0, #0`
preserves native "VNDR" protocol support while allowing it to run with selinux=0.
"""
import argparse
import hashlib
import sys

# Verified against SM-A705FN stock Android 11 firmware A705FNXXU5DXD2
EXPECTED_ORIG_SHA256 = "7a6768992fc27c261a476ab5df4c0e7fbe8a6fb5aec0bbfd0bd37f9263f72819"
MOV_W0_ZERO = bytes.fromhex("00008052")  # ARM64: mov w0, #0

PATCH_SITES = {
    0x50A0: bytes.fromhex("68170094"),  # bl selinux_status_open
    0x50AC: bytes.fromhex("69170094"),  # bl selinux_status_updated / check
    0x554C: bytes.fromhex("91160094"),  # bl selinux_check_access (canAdd)
    0x55DC: bytes.fromhex("7D160094"),  # bl selinux_check_access (canFind)
    0x578C: bytes.fromhex("11160094"),  # bl selinux_check_access (canList)
}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--in", dest="inp", required=True, help="Original /vendor/bin/vndservicemanager")
    parser.add_argument("--out", dest="out", required=True, help="Patched output path")
    parser.add_argument("--force", action="store_true", help="Skip SHA-256 check (still checks instruction bytes)")
    args = parser.parse_args()

    with open(args.inp, "rb") as f:
        data = bytearray(f.read())

    sha = hashlib.sha256(data).hexdigest()
    if not args.force and sha != EXPECTED_ORIG_SHA256:
        sys.exit(
            f"SHA-256 mismatch: got {sha}, expected {EXPECTED_ORIG_SHA256}.\n"
            "Verify offsets for your vendor firmware before patching."
        )

    for off, expected in PATCH_SITES.items():
        actual = bytes(data[off : off + 4])
        if actual != expected:
            sys.exit(
                f"Instruction mismatch at 0x{off:04x}: got {actual.hex()}, expected {expected.hex()}"
            )
        data[off : off + 4] = MOV_W0_ZERO

    with open(args.out, "wb") as f:
        f.write(data)

    print(f"Patched {len(PATCH_SITES)} SELinux call sites -> {args.out}")
    print(f"Output SHA-256: {hashlib.sha256(data).hexdigest()}")


if __name__ == "__main__":
    main()
