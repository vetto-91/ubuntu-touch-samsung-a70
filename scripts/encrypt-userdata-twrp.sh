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

print_help() {
  cat <<EOF
Usage: $0 [KEYBOARD_LAYOUT]

Enables LUKS2 (AES-256-XTS / SHA-256 / Argon2id) Full-Disk Encryption on
Samsung Galaxy A70 (a70q) userdata via TWRP recovery.

Arguments:
  KEYBOARD_LAYOUT  unl0kr touch keyboard layout (default: it; e.g. it, us, de, fr).

Options:
  -h, --help       Show this help message and exit.

What it does & when to use:
  - If userdata is ALREADY pre-encrypted (installed via install-a70-halium11.sh):
    automatically upgrades in-place to your secret passphrase with ZERO data loss.
  - If userdata is unencrypted (legacy install):
    builds halium-boot-h11-luks.img, ERASES userdata, formats it with LUKS2,
    reinstalls Ubuntu Touch 24.04-1.x inside it, and installs /cache/a70-luks.

Other LUKS2 operations (change key, disable password, mount, reset, erase):
  ./scripts/twrp-luks-open.sh --help
EOF
}

case "${1:-}" in
  -h|--help)
    print_help
    exit 0
    ;;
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
    echo "Unknown option: $1" >&2
    echo "Run '$0 --help' for usage." >&2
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

wait_for_twrp() {
  while true; do
    local state
    state="$(adb devices | awk 'NR>1 && NF==2 {print $2; exit}')"

    case "$state" in
      recovery)
        echo ">>> Detected device in TWRP recovery."
        return 0
        ;;
      device)
        if adb shell "[ -d /home/phablet ]" < /dev/null 2>/dev/null; then
          echo ">>> Detected device booted in Ubuntu Touch (ADB active)."
          read -r -p "Attempt to reboot into TWRP recovery via ADB? [Y/n]: " ans
          if [[ "${ans:-Y}" =~ ^[Yy]$ ]]; then
            echo ">>> Trying 'sudo reboot recovery' via ADB (enter your phone PIN/passphrase if prompted)..."
            if adb shell -t "sudo reboot recovery"; then
              echo ">>> Waiting for TWRP recovery..."
              sleep 6
              continue
            else
              echo ""
              echo ">>> ADB could not reboot Ubuntu Touch directly."
              echo "    To enter TWRP, do ONE of the following on the phone:"
              echo "      1) Open the Terminal app on the phone and run:"
              echo "           sudo reboot recovery"
              echo "      2) Or power off and hold Vol+ + Power while connected via USB."
              echo ""
            fi
          fi
        else
          echo ">>> Detected device booted in Android (USB debugging active)."
          read -r -p "Reboot device into TWRP recovery now? [Y/n]: " ans
          if [[ "${ans:-Y}" =~ ^[Yy]$ ]]; then
            adb reboot recovery || echo ">>> Could not reboot via ADB. Hold Vol+ + Power with USB connected to enter TWRP."
            echo ">>> Waiting for TWRP recovery..."
            sleep 6
            continue
          fi
        fi
        ;;
      unauthorized)
        echo ">>> Device detected, but USB debugging is UNAUTHORIZED."
        echo "    Accept the 'Allow USB debugging?' prompt on your phone screen."
        ;;
      *)
        echo ">>> No device detected in TWRP recovery via ADB."
        echo "    If your phone is booted in Ubuntu Touch:"
        echo "      - Enable Developer Mode: Settings -> About -> Developer mode (requires a screen lock PIN/passphrase)"
        echo "      - Or open Terminal on the phone and run:  sudo reboot recovery"
        echo "    Or power off and hold Vol+ + Power while connected via USB to enter TWRP."
        ;;
    esac

    read -r -p "Press ENTER to re-check ADB once in TWRP (or Ctrl+C to abort)... " _
  done
}

wait_for_twrp

# Check if userdata is ALREADY pre-encrypted with LUKS2!
# If it uses the open default key ('a70q-unlocked'), upgrade in-place with ZERO data loss.
BUNDLE_DIR="$H11_BUILD/unl0kr-bundle"
if [ -x "$BUNDLE_DIR/sbin/cryptsetup" ] && [ -x "$BUNDLE_DIR/lib/ld-musl-aarch64.so.1" ]; then
  adb shell "mkdir -p /tmp/cs /run/cryptsetup" < /dev/null
  if ! adb shell "[ -x /tmp/cs/cryptsetup ] && [ -x /tmp/cs/lib/ld-musl-aarch64.so.1 ]" < /dev/null; then
    adb push "$BUNDLE_DIR/lib" /tmp/cs/lib >/dev/null
    adb push "$BUNDLE_DIR/usr/lib" /tmp/cs/usrlib >/dev/null
    adb push "$BUNDLE_DIR/sbin/cryptsetup" /tmp/cs/cryptsetup >/dev/null
    adb shell "chmod 755 /tmp/cs/lib/ld-musl-aarch64.so.1 /tmp/cs/cryptsetup" < /dev/null
  fi
  CS_CHECK="/tmp/cs/lib/ld-musl-aarch64.so.1 --library-path /tmp/cs/lib:/tmp/cs/usrlib /tmp/cs/cryptsetup"
  if adb shell "$CS_CHECK isLuks $USERDATA_DEV" < /dev/null 2>/dev/null; then
    if adb shell "printf '%s' 'a70q-unlocked' | $CS_CHECK luksOpen --test-passphrase --disable-locks $USERDATA_DEV -" < /dev/null 2>/dev/null; then
      echo ">>> Detected pre-encrypted LUKS2 volume (transparent open key)!"
      echo ">>> Enabling your secret passphrase in-place with ZERO data loss..."
      exec "$REPO_ROOT/scripts/twrp-luks-open.sh" --enable-encryption
    else
      echo ">>> $USERDATA_DEV is ALREADY encrypted with a custom passphrase!"
      echo "    - To change passphrase without losing data:  ./scripts/twrp-luks-open.sh --change-key"
      echo "    - To erase all keys and start fresh:         ./scripts/twrp-luks-open.sh --erase"
      exit 0
    fi
  fi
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

echo ">>> Installing offline TWRP LUKS manager (/cache/a70-luks)..."
"$REPO_ROOT/scripts/twrp-luks-open.sh" --install-offline

echo ">>> Syncing, unmounting /data, and closing LUKS2 mapper..."
adb shell "sync && ls -lh /data/rootfs.img /data/android-rootfs.img && umount /data && /tmp/cs/lib/ld-musl-aarch64.so.1 --library-path /tmp/cs/lib:/tmp/cs/usrlib /tmp/cs/cryptsetup luksClose --disable-locks $MAPPER && rm -rf /tmp/cs && sync" < /dev/null

echo ""
echo ">>> Encryption & installation complete!"
echo "    Tap 'Reboot -> System' in TWRP (or run 'adb reboot')."
echo "    At boot, enter your LUKS2 passphrase on the unl0kr keyboard!"
