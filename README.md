# Ubuntu Touch 24.04 (Noble) for Samsung Galaxy A70 (`a70q` / SM-A705FN)

Unofficial adaptation of **Ubuntu Touch 24.04-2.x** (UBports, `arm64/android9plus`) on top of the **Halium 9** port for the Samsung Galaxy A70 (`a70q`) originally created by `@ataberkozen` (`MacTavishAO` / [ubports-a70q](https://github.com/ubports-a70q)).

## Upstream References
- Original XDA thread: `[ROM][ALPHA][UBports] Ubuntu Touch for Galaxy A70` (`4397397`)
- Original Halium 9 repositories:
  - [ubports-a70q/android_kernel_samsung_a70q](https://github.com/ubports-a70q/android_kernel_samsung_a70q) (`lineage-16.0`)
  - [ubports-a70q/android_device_samsung_a70q](https://github.com/ubports-a70q/android_device_samsung_a70q) (`halium-9`)
  - [ubports-a70q/proprietary_vendor_samsung](https://github.com/ubports-a70q/proprietary_vendor_samsung) (`halium-9`)

## What Was Fixed for Ubuntu Touch 24.04 (systemd 255)
1. **Initramfs `init=/sbin/init` override** ([scripts/patch-initrd.sh](scripts/patch-initrd.sh)):
   The Samsung A70 bootloader appends `init=/init` to `/proc/cmdline`. On Ubuntu Touch 24.04, `/init` is UBports' `jumpercable` script (intended for initramfs-less devices), which conflicts with `initramfs-tools-halium`. Forcing `init=/sbin/init` in the initramfs boots `systemd` cleanly.
2. **Samsung `security/security.c` `call_int_hook` bug** ([patches/kernel/0001-a70q-ubuntu-touch-24.04-fixes.patch](patches/kernel/0001-a70q-ubuntu-touch-24.04-fixes.patch)):
   Samsung's `security_integrity_current()` check overwrote `RC = IRC` (`-EOPNOTSUPP`) with `0`, causing `security_secid_to_secctx()` under AppArmor to return `0` with uninitialized `secdata`/`seclen` and crash `systemd-journald` in `put_cmsg()` (`SO_PASSSEC`).
3. **Samsung `fs/super.c` `mount_ns_option` bug** ([patches/kernel/0001-a70q-ubuntu-touch-24.04-fixes.patch](patches/kernel/0001-a70q-ubuntu-touch-24.04-fixes.patch)):
   When `systemd-hostnamed` mounted `procfs` with `hidepid=invisible`, Samsung's `mount_ns_option()` returned `ERR_PTR(EINVAL)` (positive `0x16`) instead of `ERR_PTR(-EINVAL)`, causing a kernel NULL pointer dereference in `mount_fs()`.
4. **Kernel config**: enabled `CONFIG_CGROUP_PIDS=y` in `a70q_halium_defconfig`.
5. **Device overlay**: added `/etc/deviceinfo/devices/halium.yaml` (`a70q`) alongside `70-android.rules` and `android.conf`.

## Repository Layout
- `patches/kernel/` — Kernel patch against `ubports-a70q/android_kernel_samsung_a70q`
- `overlay/` — Device overlays applied into the Ubuntu Touch 24.04 rootfs
- `scripts/` — Reproducible build, repack, and TWRP/ADB flash scripts

## Quick Build & Flash Guide

### Prerequisites
- Linux host with `docker`, `fakeroot`, `e2fsprogs` (`mke2fs`), `python3`, `curl`, `adb`
- Samsung Galaxy A70 (`SM-A705FN` / `a70q`) with unlocked bootloader and TWRP recovery
- Halium 9 base images extracted from `ubports-a70q_alpha-1_30012022.zip` into `build-24.04/halium9-base/`:
  - `vendor.img`
  - `dtbo.img`
  - `halium-boot-orig.img`
  - `android-rootfs.img`

### 1. Build the patched kernel (`Image.gz-dtb`)
```bash
./scripts/build-kernel-docker.sh
```

### 2. Patch the Halium initrd (`init=/sbin/init`)
```bash
./scripts/patch-initrd.sh
```

### 3. Repack `halium-boot-24.04-patched.img`
```bash
python3 ./scripts/repack-boot.py \
  --orig build-24.04/halium9-base/halium-boot-orig.img \
  --kernel build-24.04/kernel-out/arch/arm64/boot/Image.gz-dtb \
  --ramdisk build-24.04/initrd-24.04-fixed.img \
  --out build-24.04/halium-boot-24.04-patched.img
```

### 4. Build the Ubuntu Touch 24.04 rootfs image
```bash
fakeroot ./scripts/build-rootfs.sh 24.04-2.x
```

### 5. Flash via TWRP + ADB
Boot the phone into TWRP, connect via USB, and run:
```bash
./scripts/flash-twrp.sh
```
