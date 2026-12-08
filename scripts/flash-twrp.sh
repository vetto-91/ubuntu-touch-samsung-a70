#!/bin/bash
set -euo pipefail

# Flashes the Halium 9 base + Ubuntu Touch 24.04 images onto a Samsung Galaxy A70 (a70q)
# booted into TWRP recovery with ADB enabled.
#
# Expected files under build-24.04/:
#   halium9-base/vendor.img
#   halium9-base/dtbo.img
#   halium9-base/android-rootfs.img
#   halium-boot-24.04-patched.img
#   rootfs.img

case "${1:-}" in
  -h|--help)
    cat <<EOF
Usage: $0 [BUILD_DIR] [BOOT_IMG]

LEGACY (Halium 9) flash helper: flashes Halium 9 vendor/dtbo/boot/android-rootfs
and rootfs.img onto a Galaxy A70 (a70q) in TWRP via ADB.

Arguments:
  BUILD_DIR   Directory containing Halium 9 artifacts (default: build-24.04).
  BOOT_IMG    Path to patched boot image (default: <BUILD_DIR>/halium-boot-24.04-patched.img).

Options:
  -h, --help  Show this help message and exit.

When to use:
  - ONLY for legacy Halium 9 / Android 9 vendor setups.
  - For Halium 11 (recommended, Android 11 stock vendor), use:
      ./scripts/install-a70-halium11.sh --help
EOF
    exit 0
    ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${1:-$REPO_ROOT/build-24.04}"
BOOT_IMG="${2:-$BUILD/halium-boot-24.04-patched.img}"

for f in \
  "$BUILD/halium9-base/vendor.img" \
  "$BUILD/halium9-base/dtbo.img" \
  "$BUILD/halium9-base/android-rootfs.img" \
  "$BOOT_IMG" \
  "$BUILD/rootfs.img"; do
  if [ ! -f "$f" ]; then
    echo "ERROR: Missing required file: $f" >&2
    exit 1
  fi
done

adb devices -l
adb shell "umount /vendor 2>/dev/null || true; umount /system_root 2>/dev/null || true"

echo ">>> Pushing android-rootfs.img -> /data/android-rootfs.img"
adb push "$BUILD/halium9-base/android-rootfs.img" /data/android-rootfs.img

echo ">>> Flashing vendor.img -> /dev/block/by-name/vendor"
adb push "$BUILD/halium9-base/vendor.img" /data/vendor.img.tmp
adb shell "dd if=/data/vendor.img.tmp of=/dev/block/by-name/vendor bs=1048576 && rm -f /data/vendor.img.tmp"

echo ">>> Flashing dtbo.img & boot.img"
adb push "$BUILD/halium9-base/dtbo.img" /tmp/dtbo.img
adb push "$BOOT_IMG" /tmp/boot.img
adb shell "dd if=/tmp/dtbo.img of=/dev/block/by-name/dtbo bs=1048576 && dd if=/tmp/boot.img of=/dev/block/by-name/boot bs=1048576 && rm -f /tmp/dtbo.img /tmp/boot.img"

echo ">>> Pushing rootfs.img -> /data/rootfs.img"
adb push "$BUILD/rootfs.img" /data/rootfs.img
adb shell "sync"

echo ">>> Done! Rebooting..."
adb reboot
