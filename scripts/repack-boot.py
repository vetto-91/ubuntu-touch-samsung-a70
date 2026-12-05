#!/usr/bin/env python3
"""Repack an Android boot image v1 with a custom kernel, ramdisk, and cmdline args."""
import argparse
import hashlib
import struct


def align(n: int, page_sz: int) -> int:
    return ((n + page_sz - 1) // page_sz) * page_sz


def repack(
    orig_boot: str,
    out_boot: str,
    new_kernel_path: str | None = None,
    new_ramdisk_path: str | None = None,
    extra_cmdline_args: list[str] | None = None,
    ramdisk_addr_override: int | None = None,
    second_addr_override: int | None = None,
) -> None:
    with open(orig_boot, "rb") as f:
        orig = f.read()

    (
        magic,
        k_sz,
        k_addr,
        r_sz,
        r_addr,
        s_sz,
        s_addr,
        tags_addr,
        page_sz,
        hdr_ver,
        os_ver,
    ) = struct.unpack("<8s10I", orig[:48])
    if magic != b"ANDROID!":
        raise ValueError(f"Invalid Android boot magic: {magic!r}")

    name = orig[48:64]
    cmdline = orig[64:576].split(b"\0")[0].decode("ascii")
    extra_cmdline = orig[608:1632].split(b"\0")[0].decode("ascii")
    v1_tail = orig[1632:1648] if hdr_ver >= 1 else b""

    kernel = orig[page_sz : page_sz + k_sz]
    ramdisk_off = page_sz + align(k_sz, page_sz)
    ramdisk = orig[ramdisk_off : ramdisk_off + r_sz]
    second_off = ramdisk_off + align(r_sz, page_sz)
    second = orig[second_off : second_off + s_sz]

    if new_kernel_path:
        with open(new_kernel_path, "rb") as f:
            kernel = f.read()
    if new_ramdisk_path:
        with open(new_ramdisk_path, "rb") as f:
            ramdisk = f.read()
        if r_addr == 0 and ramdisk_addr_override is None:
            r_addr = 0x02000000
    if ramdisk_addr_override is not None:
        r_addr = ramdisk_addr_override
    if second_addr_override is not None:
        s_addr = second_addr_override

    full_cmdline = (cmdline + " " + extra_cmdline).strip()
    if "console=null" in full_cmdline.split() and "console=tty0" not in full_cmdline.split():
        full_cmdline = " ".join(
            "console=tty0" if tok == "console=null" else tok
            for tok in full_cmdline.split()
        )
    for arg in extra_cmdline_args or []:
        if arg not in full_cmdline.split():
            full_cmdline += " " + arg
    full_cmdline_bytes = full_cmdline.encode("ascii")
    if len(full_cmdline_bytes) >= 512 + 1024:
        raise ValueError("Combined cmdline exceeds Android boot header limit")
    cmd_main = full_cmdline_bytes[:511].ljust(512, b"\0")
    cmd_extra = full_cmdline_bytes[511:].ljust(1024, b"\0")

    sha = hashlib.sha1()
    for chunk in (kernel, ramdisk, second):
        sha.update(chunk)
        sha.update(struct.pack("<I", len(chunk)))
    boot_id = sha.digest().ljust(32, b"\0")

    new_hdr = (
        struct.pack(
            "<8s10I",
            magic,
            len(kernel),
            k_addr,
            len(ramdisk),
            r_addr,
            len(second),
            s_addr,
            tags_addr,
            page_sz,
            hdr_ver,
            os_ver,
        )
        + name
        + cmd_main
        + boot_id
        + cmd_extra
        + v1_tail
    ).ljust(page_sz, b"\0")

    with open(out_boot, "wb") as f:
        f.write(new_hdr)
        f.write(kernel.ljust(align(len(kernel), page_sz), b"\0"))
        f.write(ramdisk.ljust(align(len(ramdisk), page_sz), b"\0"))
        if second:
            f.write(second.ljust(align(len(second), page_sz), b"\0"))

    print(f"Wrote {out_boot} (kernel={len(kernel)}, ramdisk={len(ramdisk)})")
    print(f"Cmdline: {full_cmdline}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--orig", required=True, help="Original Halium boot.img")
    parser.add_argument("--out", required=True, help="Output boot.img path")
    parser.add_argument("--kernel", help="Replacement Image.gz-dtb path")
    parser.add_argument("--ramdisk", help="Replacement initrd path")
    parser.add_argument(
        "--cmdline-add",
        action="append",
        default=["loop.max_part=7"],
        help="Extra kernel cmdline argument(s) to append",
    )
    parser.add_argument(
        "--ramdisk-addr",
        type=lambda x: int(x, 0),
        help="Override ramdisk load address (auto-sets 0x02000000 if orig has 0x0)",
    )
    parser.add_argument(
        "--second-addr",
        type=lambda x: int(x, 0),
        help="Override second-stage load address (e.g. 0x00f00000)",
    )
    args = parser.parse_args()
    repack(
        args.orig,
        args.out,
        args.kernel,
        args.ramdisk,
        args.cmdline_add,
        args.ramdisk_addr,
        args.second_addr,
    )


if __name__ == "__main__":
    main()
