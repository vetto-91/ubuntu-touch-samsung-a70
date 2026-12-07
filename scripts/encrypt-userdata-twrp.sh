#!/bin/bash
set -euo pipefail

# Encrypts Samsung Galaxy A70 (a70q) userdata (/dev/block/bootdevice/by-name/userdata)
# with LUKS2 (AES-256-XTS / SHA-256 / Argon2id), installs Ubuntu Touch 24.04-1.x
# (Halium 11) inside the encrypted partition, and flashes halium-boot-h11-luks.img
# with unl0kr on-screen touch keyboard (Italian layout by default).
#
# WARNING: This ERASES all current data on /data (userdata)!
#
# Usage:
#   ./scripts/encrypt-userdata-twrp.sh [KEYBOARD_LAYOUT]
# Example:
#   ./scripts/encrypt-userdata-twrp.sh it

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
H11_BUILD="$REPO_ROOT/build-halium11"

case "${1:-}" in
  --change-key)
    echo "NOTE: To change your LUKS2 passphrase WITHOUT losing data, run:" >&2
    echo "  ./scripts/twrp-luks-open.sh --change-key" >&2
    exit 1
    ;;
  --erase)
    echo "NOTE: To erase all LUKS2 keys (crypto-shred), run:" >&2
    echo "  ./scripts/twrp-luks-open.sh --erase" >&2
    exit 1
    ;;
  -*)
    echo "Usage: $0 [KEYBOARD_LAYOUT]   (e.g. $0 it)" >&2
    echo "For passphrase change, mount, or key erase, use ./scripts/twrp-luks-open.sh" >&2
    exit 1
    ;;
esac

KB_LAYOUT="${1:-it}"
RELEASE="24.04-1.x"

USERDATA_DEV="/dev/block/bootdevice/by-name/userdata"
BOOT_DEV="/dev/block/bootdevice/by-name/boot"
MAPPER="ut_data"

ROOTFS_IMG="$REPO_ROOT/build-${RELEASE}/rootfs.img"
ANDROID_IMG="$H11_BUILD/stock-a11/android-rootfs.img"
[ -f "$ANDROID_IMG" ] || ANDROID_IMG="$H11_BUILD/android-rootfs.img"
ORIG_BOOT="$H11_BUILD/stock-a11/boot.img"
[ -f "$ORIG_BOOT" ] || ORIG_BOOT="$REPO_ROOT/backups/boot.img"
KERNEL_IMG="$H11_BUILD/kernel-out/arch/arm64/boot/Image.gz-dtb"
LUKS_INITRD="$H11_BUILD/initrd-24.04-luks.img"
LUKS_BOOT="$H11_BUILD/halium-boot-h11-luks.img"

if ! adb devices | awk 'NR>1 && $2=="recovery" {found=1} END{exit !found}'; then
  echo "ERROR: Boot the phone into TWRP recovery and connect via USB first." >&2
  exit 1
fi

for req in "$ROOTFS_IMG" "$ANDROID_IMG" "$ORIG_BOOT" "$KERNEL_IMG"; do
  if [ ! -f "$req" ]; then
    echo "ERROR: Missing required file: $req" >&2
    echo "       Run ./scripts/install-a70-halium11.sh --install first to build base artifacts." >&2
    exit 1
  fi
done

echo ">>> Building LUKS2 initrd (unl0kr layout=${KB_LAYOUT}) and boot image..."
"$REPO_ROOT/scripts/patch-initrd-luks.sh" "$H11_BUILD" "$KB_LAYOUT"

python3 "$REPO_ROOT/scripts/repack-boot.py" \
  --orig "$ORIG_BOOT" \
  --kernel "$KERNEL_IMG" \
  --ramdisk "$LUKS_INITRD" \
  --ramdisk-addr 0x02000000 \
  --second-addr 0x00f00000 \
  --cmdline-add "loop.max_part=7" \
  --cmdline-add "selinux=0" \
  --cmdline-add "apparmor=1" \
  --cmdline-add "security=apparmor" \
  --out "$LUKS_BOOT"

echo ""
echo "========================================================================"
echo " WARNING: FULL-DISK ENCRYPTION (LUKS2 AES-256-XTS + Argon2id)"
echo " This will ERASE /data ($USERDATA_DEV) and reinstall Ubuntu Touch $RELEASE"
echo " inside the newly encrypted partition."
echo "========================================================================"
echo ""
read -r -p "Type YES to continue: " confirm
if [ "$confirm" != "YES" ]; then
  echo "Aborted."
  exit 1
fi

read -r -s -p "Choose LUKS2 passphrase (use characters available on '${KB_LAYOUT}' touch keyboard): " PASS1
echo ""
read -r -s -p "Confirm LUKS2 passphrase: " PASS2
echo ""
if [ -z "$PASS1" ] || [ "$PASS1" != "$PASS2" ]; then
  echo "ERROR: Passphrases are empty or do not match." >&2
  exit 1
fi
unset PASS2

BUNDLE_DIR="$H11_BUILD/unl0kr-bundle"
echo ">>> Pushing cryptsetup to TWRP /tmp/cs..."
adb shell "rm -rf /tmp/cs && mkdir -p /tmp/cs /run/cryptsetup" < /dev/null
adb push "$BUNDLE_DIR/lib" /tmp/cs/lib >/dev/null
adb push "$BUNDLE_DIR/usr/lib" /tmp/cs/usrlib >/dev/null
adb push "$BUNDLE_DIR/sbin/cryptsetup" /tmp/cs/cryptsetup >/dev/null
adb shell "chmod 755 /tmp/cs/lib/ld-musl-aarch64.so.1 /tmp/cs/cryptsetup" < /dev/null

echo ">>> Unmounting /data and closing any previous mapper..."
adb shell "umount /tmp/r 2>/dev/null || true; umount /sdcard 2>/dev/null || true; umount /data 2>/dev/null || true; /tmp/cs/lib/ld-musl-aarch64.so.1 --library-path /tmp/cs/lib:/tmp/cs/usrlib /tmp/cs/cryptsetup luksClose --disable-locks $MAPPER 2>/dev/null || true" < /dev/null

echo ">>> Formatting $USERDATA_DEV with LUKS2 (aes-xts-plain64, 512-bit, sha256, argon2id)..."
printf "%s" "$PASS1" | adb shell "/tmp/cs/lib/ld-musl-aarch64.so.1 --library-path /tmp/cs/lib:/tmp/cs/usrlib /tmp/cs/cryptsetup luksFormat --disable-locks --type luks2 --cipher aes-xts-plain64 --key-size 512 --hash sha256 --pbkdf argon2id --pbkdf-memory 131072 --pbkdf-parallel 4 --iter-time 1000 -q $USERDATA_DEV -"

echo ">>> Opening LUKS2 container as /dev/mapper/$MAPPER..."
printf "%s" "$PASS1" | adb shell "/tmp/cs/lib/ld-musl-aarch64.so.1 --library-path /tmp/cs/lib:/tmp/cs/usrlib /tmp/cs/cryptsetup luksOpen --disable-locks $USERDATA_DEV $MAPPER -"
unset PASS1

echo ">>> Formatting /dev/mapper/$MAPPER as ext4 and mounting at /data..."
adb shell "mke2fs -t ext4 -O ^metadata_csum -F /dev/mapper/$MAPPER && mkdir -p /data && mount -t ext4 /dev/mapper/$MAPPER /data" < /dev/null

echo ">>> Pushing android-rootfs.img into encrypted /data..."
adb push "$ANDROID_IMG" /data/android-rootfs.img

echo ">>> Pushing Ubuntu Touch $RELEASE rootfs.img into encrypted /data..."
adb push "$ROOTFS_IMG" /data/rootfs.img

echo ">>> Flashing LUKS2 boot image ($LUKS_BOOT)..."
adb push "$LUKS_BOOT" /tmp/halium-boot-luks.img
adb shell "dd if=/tmp/halium-boot-luks.img of=$BOOT_DEV bs=4194304 && rm -f /tmp/halium-boot-luks.img" < /dev/null

echo ">>> Syncing, unmounting /data, and closing LUKS2 mapper..."
adb shell "sync && ls -lh /data/rootfs.img /data/android-rootfs.img && umount /data && /tmp/cs/lib/ld-musl-aarch64.so.1 --library-path /tmp/cs/lib:/tmp/cs/usrlib /tmp/cs/cryptsetup luksClose --disable-locks $MAPPER && rm -rf /tmp/cs && sync" < /dev/null

echo ""
echo ">>> Encryption & installation complete!"
echo "    Tap 'Reboot -> System' in TWRP (or run 'adb reboot')."
echo "    At boot, enter your LUKS2 passphrase on the unl0kr keyboard!"
