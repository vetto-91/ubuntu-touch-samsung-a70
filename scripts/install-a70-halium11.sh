#!/bin/bash
set -euo pipefail

# All-in-one installer & safe factory-reset tool for
# Ubuntu Touch 24.04-1.x (Halium 11 + Linux 4.14.190) on Samsung Galaxy A70 (SM-A705FN / a70q).
#
# Usage:
#   ./scripts/install-a70-halium11.sh            # Interactive menu
#   ./scripts/install-a70-halium11.sh --install  # Full install / reinstall via TWRP
#   ./scripts/install-a70-halium11.sh --wipe     # Safe factory reset (keeps rootfs.img)
#   ./scripts/install-a70-halium11.sh --guide    # Show bootloader unlock & TWRP guide

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
H11_BUILD="$REPO_ROOT/build-halium11"
BACKUPS_DIR="$REPO_ROOT/backups"
RELEASE="24.04-1.x"
ROOTFS_IMG="$REPO_ROOT/build-${RELEASE}/rootfs.img"
HALIUM11_GSI_URL="https://ci.ubports.com/job/UBportsCommunityPortsJenkinsCI/job/ubports%252Fporting%252Fcommunity-ports%252Fjenkins-ci%252Fgeneric_arm64/job/halium-11.0/lastSuccessfulBuild/artifact/halium_halium_arm64.tar.xz"
HEIMDALL_RELEASE_BASE="https://github.com/vetto-91/ubuntu-touch-samsung-a70/releases/download/heimdall-v1"
TOOLS_DIR="$REPO_ROOT/build-tools"

BOOT_DEV="/dev/block/bootdevice/by-name/boot"
DTBO_DEV="/dev/block/bootdevice/by-name/dtbo"
USERDATA_DEV="/dev/block/bootdevice/by-name/userdata"
LUKS_MAPPER="ut_data"

print_help() {
  cat <<EOF
Usage: $0 [OPTION]

All-in-one installer & safe factory-reset tool for Ubuntu Touch ${RELEASE}
(Halium 11 + Linux 4.14.190) on Samsung Galaxy A70 (SM-A705FN / a70q).

Options:
  (no args)        Open the interactive menu.
  --install        Full install / reinstall of Ubuntu Touch ${RELEASE} via TWRP.
                   Builds/reuses kernel, LUKS2 unl0kr initrd, and rootfs.img,
                   pre-encrypts userdata with LUKS2 (silent boot or random 10-char
                   passphrase), installs /cache/a70-luks offline tool, and reboots.
  --wipe           Safe factory reset (deletes only user/app/system/android data
                   and keeps rootfs.img, android-rootfs.img, and encryption intact).
                   Supports both LUKS2-encrypted and legacy unencrypted installs.
  --get-heimdall   Download prebuilt Grimler/Heimdall CLI into build-tools/
                   (used to flash TWRP from Download Mode).
  --guide          Show prerequisites, Bootloader Unlock, Developer Mode & TWRP guide.
  -h, --help       Show this help message and exit.

When to use:
  - First-time install or clean reinstall:  $0 --install
  - Reset user data without reinstalling:   $0 --wipe
  - Manage LUKS2 keys later (no data loss): ./scripts/twrp-luks-open.sh --help
EOF
}

print_guide() {
  cat <<'EOF'
========================================================================
 Samsung Galaxy A70 (SM-A705FN / a70q) — Prerequisites & Setup Guide
========================================================================

1) STOCK FIRMWARE REQUIREMENT
   - Your phone MUST be on Samsung stock Android 11 vendor
     (tested on A705FNXXU5DXD2 / U5 bootloader).

2) ENABLE DEVELOPER MODE & OEM UNLOCKING (from Android)
   - Open Settings -> About phone -> Software information.
   - Tap "Build number" 7 times until "Developer mode has been turned on".
   - Go back to Settings -> Developer options:
       * Enable "OEM unlocking" (requires internet + Samsung account/time check).
       * Enable "USB debugging".

3) UNLOCK BOOTLOADER (WARNING: ERASES ALL ANDROID DATA!)
   - Power off the phone completely.
   - Hold Volume Up + Volume Down together while plugging the USB cable
     into your PC to enter Download Mode.
   - Long-press Volume Up to enter "Device Unlock Mode", then press
     Volume Up again to confirm unlocking the bootloader.
   - After reboot, complete minimal Android setup and re-enable
     Developer options -> USB debugging (verify OEM unlocking is greyed out/ON).

4) INSTALL & BOOT TWRP RECOVERY
   - Flash a compatible TWRP image for a70q via Odin or Heimdall in Download Mode
     (along with vbmeta disabled if required by your TWRP build).
   - Boot directly into TWRP:
       * Connect USB cable, hold Volume Up + Power until the Samsung logo
         appears, then keep holding Volume Up until TWRP loads.

5) SAFE FACTORY RESET LATER (IMPORTANT!)
   - In Ubuntu Touch, "Settings -> Reset -> Erase all data" expects UBports
     recovery and is ignored by TWRP.
   - NEVER use TWRP's "Wipe -> Data" if you want to keep Ubuntu Touch,
     because /data/rootfs.img and /data/android-rootfs.img live inside /data!
   - Instead, use option [2] ("Safe Factory Reset") of this script.
========================================================================
EOF
}

require_tool() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: Required tool '$1' is not installed." >&2
    echo "       On Ubuntu/Debian, install dependencies with:" >&2
    echo "         sudo apt update && sudo apt install -y adb curl python3 fakeroot e2fsprogs cpio xz-utils docker.io" >&2
    exit 1
  fi
}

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
            if ! adb shell -t "sudo reboot recovery"; then
              echo ""
              echo ">>> ADB cannot reboot Ubuntu Touch directly (adbd runs unprivileged)."
              echo "    To enter TWRP, do ONE of the following on the phone:"
              echo "      1) Open the Terminal app on the phone and run:"
              echo "           sudo reboot recovery"
              echo "      2) Or power off and hold Vol+ + Power while connected via USB."
              echo ""
            else
              echo ">>> Waiting for TWRP recovery..."
              sleep 6
              continue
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
        echo "    Make sure the phone is connected via USB and booted into TWRP."
        read -r -p "Show Bootloader Unlock / Developer Mode / TWRP guide? [y/N]: " show_g
        if [[ "${show_g:-N}" =~ ^[Yy]$ ]]; then
          print_guide
        fi
        ;;
    esac

    read -r -p "Press ENTER to re-check ADB (or Ctrl+C to abort)... " _
  done
}

find_boot_img() {
  for candidate in \
    "$H11_BUILD/halium-boot-h11-v3-apparmor.img" \
    "$H11_BUILD/halium-boot-h11.img"; do
    if [ -f "$candidate" ]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

find_android_rootfs() {
  for candidate in \
    "$H11_BUILD/stock-a11/android-rootfs.img" \
    "$H11_BUILD/android-rootfs.img"; do
    if [ -f "$candidate" ]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

backup_partitions() {
  mkdir -p "$BACKUPS_DIR"
  if [ ! -f "$BACKUPS_DIR/boot.img" ]; then
    echo ">>> Backing up current boot partition to backups/boot.img..."
    adb shell "dd if=$BOOT_DEV of=/tmp/boot_bak.img bs=4194304" < /dev/null
    adb pull /tmp/boot_bak.img "$BACKUPS_DIR/boot.img"
    adb shell "rm -f /tmp/boot_bak.img" < /dev/null
  else
    echo ">>> Backup backups/boot.img already exists (keeping original)."
  fi

  if [ ! -f "$BACKUPS_DIR/dtbo.img" ]; then
    echo ">>> Backing up current dtbo partition to backups/dtbo.img..."
    adb shell "dd if=$DTBO_DEV of=/tmp/dtbo_bak.img bs=4194304" < /dev/null
    adb pull /tmp/dtbo_bak.img "$BACKUPS_DIR/dtbo.img"
    adb shell "rm -f /tmp/dtbo_bak.img" < /dev/null
  else
    echo ">>> Backup backups/dtbo.img already exists (keeping original)."
  fi
}

prepare_vendor_overrides_from_phone() {
  mkdir -p "$H11_BUILD"
  adb shell "mount /vendor 2>/dev/null || true" < /dev/null

  if [ ! -f "$H11_BUILD/vndservicemanager.patched" ]; then
    echo ">>> Pulling /vendor/bin/vndservicemanager from phone and patching SELinux checks..."
    adb pull /vendor/bin/vndservicemanager "$H11_BUILD/vndservicemanager.orig"
    python3 "$REPO_ROOT/scripts/patch-vndservicemanager.py" \
      --in "$H11_BUILD/vndservicemanager.orig" \
      --out "$H11_BUILD/vndservicemanager.patched"
  fi

  if [ ! -f "$H11_BUILD/gps.conf.patched" ]; then
    echo ">>> Pulling /vendor/etc/gps.conf from phone and generating standalone GNSS config..."
    adb pull /vendor/etc/gps.conf "$H11_BUILD/gps.conf.orig"
    "$REPO_ROOT/scripts/patch-gps-conf.sh" \
      "$H11_BUILD/gps.conf.orig" \
      "$H11_BUILD/gps.conf.patched"
  fi
}

ensure_android_rootfs() {
  local existing
  if existing="$(find_android_rootfs)"; then
    echo "$existing"
    return 0
  fi

  mkdir -p "$H11_BUILD"
  local gsi_tar="$H11_BUILD/halium11_arm64.tar.xz"
  local out_img="$H11_BUILD/android-rootfs.img"

  if [ ! -f "$gsi_tar" ]; then
    echo ">>> Downloading UBports Halium 11 arm64 GSI..." >&2
    curl -fSL -o "$gsi_tar" "$HALIUM11_GSI_URL"
  fi

  echo ">>> Extracting android-rootfs.img from Halium 11 GSI..." >&2
  tar -xJf "$gsi_tar" -O system/var/lib/lxc/android/android-rootfs.img > "$out_img"
  echo "$out_img"
}

ensure_boot_img() {
  local existing
  if existing="$(find_boot_img)"; then
    echo "$existing"
    return 0
  fi

  require_tool docker
  mkdir -p "$H11_BUILD"

  local kernel_img="$H11_BUILD/kernel-out/arch/arm64/boot/Image.gz-dtb"
  if [ ! -f "$kernel_img" ]; then
    echo ">>> Building patched Linux 4.14.190 kernel in Docker (this may take 10-20 minutes)..." >&2
    "$REPO_ROOT/scripts/build-kernel-halium11-docker.sh" >&2
  fi

  local fixed_initrd="$H11_BUILD/initrd-24.04-fixed.img"
  if [ ! -f "$fixed_initrd" ]; then
    echo ">>> Downloading and patching Halium initrd..." >&2
    if [ "$(uname -s)" = "Linux" ] && command -v fakeroot >/dev/null 2>&1 && command -v cpio >/dev/null 2>&1; then
      "$REPO_ROOT/scripts/patch-initrd.sh" "$H11_BUILD" >&2
    else
      require_tool docker
      docker run --rm -v "$REPO_ROOT:/work" -w /work ubuntu:24.04 bash -euo pipefail -c \
        "apt-get update -qq && apt-get install -y -qq --no-install-recommends ca-certificates cpio curl fakeroot gzip python3 && /work/scripts/patch-initrd.sh /work/build-halium11" >&2
    fi
  fi

  local orig_boot="$BACKUPS_DIR/boot.img"
  if [ ! -f "$orig_boot" ]; then
    echo "ERROR: Stock boot.img backup not found at $orig_boot." >&2
    exit 1
  fi

  local out_boot="$H11_BUILD/halium-boot-h11.img"
  echo ">>> Repacking Halium 11 boot image on top of stock boot.img..." >&2
  python3 "$REPO_ROOT/scripts/repack-boot.py" \
    --orig "$orig_boot" \
    --kernel "$kernel_img" \
    --ramdisk "$fixed_initrd" \
    --ramdisk-addr 0x02000000 \
    --second-addr 0x00f00000 \
    --cmdline-add "loop.max_part=7" \
    --cmdline-add "selinux=0" \
    --cmdline-add "apparmor=1" \
    --cmdline-add "security=apparmor" \
    --out "$out_boot" >&2
  echo "$out_boot"
}

do_install() {
  require_tool adb
  require_tool curl
  require_tool python3
  require_tool tar

  if [ "$(uname -s)" = "Darwin" ]; then
    echo "NOTE: macOS support is EXPERIMENTAL / UNTESTED on real macOS hardware."
    echo "      Docker Desktop + Homebrew adb (android-platform-tools) are required."
    echo ""
    require_tool docker
  fi

  echo "=== Ubuntu Touch ${RELEASE} (Halium 11) — Full Install / Reinstall ==="
  wait_for_twrp
  backup_partitions

  local android_img boot_img
  android_img="$(ensure_android_rootfs)"
  boot_img="$(ensure_boot_img)"

  prepare_vendor_overrides_from_phone

  if [ ! -f "$H11_BUILD/audio.hidl_compat_v3.default.so" ]; then
    "$REPO_ROOT/scripts/build-audio-hidl-compat.sh" "$H11_BUILD"
  fi

  if [ ! -f "$ROOTFS_IMG" ]; then
    echo ">>> Downloading & building Ubuntu Touch ${RELEASE} rootfs.img with all A70 Halium 11 overlays..."
    if [ "$(uname -s)" = "Linux" ] && command -v fakeroot >/dev/null 2>&1 && [ -x /sbin/mke2fs ]; then
      fakeroot "$REPO_ROOT/scripts/build-rootfs-halium11.sh" "$RELEASE"
    else
      require_tool docker
      "$REPO_ROOT/scripts/build-rootfs-halium11-docker.sh" "$RELEASE"
    fi
  fi

  echo ""
  read -r -p "Enable boot passphrase protection now (LUKS2 AES-256-XTS + unl0kr)? [y/N]: " enable_luks
  local use_passphrase=0
  local auto_generated_pass=0
  local init_pass="a70q-unlocked"
  local pbkdf_mem=32768
  local pbkdf_iter=200
  local kb_layout="it"
  if [[ "${enable_luks:-N}" =~ ^[Yy]$ ]]; then
    use_passphrase=1
    pbkdf_mem=131072
    pbkdf_iter=1000
    read -r -p "On-screen unlock keyboard layout [it]: " kb_in
    kb_layout="${kb_in:-it}"

    while true; do
      local pass1 pass2
      read -r -s -p "Enter LUKS2 boot passphrase (leave empty to auto-generate a random 10-char key): " pass1
      echo ""
      if [ -z "$pass1" ]; then
        init_pass="$(python3 -c 'import secrets; alphabet="ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789"; print("".join(secrets.choice(alphabet) for _ in range(10)))')"
        auto_generated_pass=1
        echo ">>> Empty passphrase: a random 10-character key will be generated and shown at the end."
        break
      fi
      read -r -s -p "Confirm LUKS2 boot passphrase: " pass2
      echo ""
      if [ "$pass1" = "$pass2" ]; then
        init_pass="$pass1"
        unset pass1 pass2
        break
      fi
      echo "Passphrases do not match. Try again (or press Enter to auto-generate)."
    done
  fi

  # Always build LUKS2-capable boot image (transparent pre-encryption when N,
  # so user can enable a real passphrase anytime later with ZERO data loss!).
  echo ">>> Building LUKS2-ready initrd (unl0kr layout=${kb_layout}) and boot image..."
  "$REPO_ROOT/scripts/patch-initrd-luks.sh" "$H11_BUILD" "$kb_layout"
  boot_img="$H11_BUILD/halium-boot-h11-luks.img"
  local orig_boot="$BACKUPS_DIR/boot.img"
  [ -f "$orig_boot" ] || orig_boot="$H11_BUILD/stock-a11/boot.img"
  python3 "$REPO_ROOT/scripts/repack-boot.py" \
    --orig "$orig_boot" \
    --kernel "$H11_BUILD/kernel-out/arch/arm64/boot/Image.gz-dtb" \
    --ramdisk "$H11_BUILD/initrd-24.04-luks.img" \
    --ramdisk-addr 0x02000000 \
    --second-addr 0x00f00000 \
    --cmdline-add "loop.max_part=7" \
    --cmdline-add "selinux=0" \
    --cmdline-add "apparmor=1" \
    --cmdline-add "security=apparmor" \
    --out "$boot_img"

  echo ""
  echo "Ready to flash:"
  echo "  - Boot image:      $boot_img -> $BOOT_DEV"
  echo "  - Android GSI:     $android_img -> /data/android-rootfs.img"
  echo "  - Ubuntu rootfs:   $ROOTFS_IMG -> /data/rootfs.img"
  if [ "$use_passphrase" -eq 1 ]; then
    if [ "$auto_generated_pass" -eq 1 ]; then
      echo "  - Encryption:      ENABLED (LUKS2 AES-256-XTS + Argon2id, random 10-char initial key)"
    else
      echo "  - Encryption:      ENABLED (LUKS2 AES-256-XTS + Argon2id, your custom passphrase)"
    fi
    echo "                     (ERASES $USERDATA_DEV)"
  else
    echo "  - Encryption:      PRE-ENCRYPTED OPEN (LUKS2 AES-256-XTS, silent boot with no password)"
    echo "                     (ERASES $USERDATA_DEV; lets you enable a passphrase later with ZERO data loss!)"
  fi
  echo ""
  read -r -p "Type YES to start flashing (experimental, proceed at your own risk): " confirm
  if [ "$confirm" != "YES" ]; then
    echo "Aborted."
    exit 1
  fi

  local bundle_dir="$H11_BUILD/unl0kr-bundle"
  local cs_cmd="/tmp/cs/lib/ld-musl-aarch64.so.1 --library-path /tmp/cs/lib:/tmp/cs/usrlib /tmp/cs/cryptsetup"

  echo ">>> Preparing LUKS2 volume on $USERDATA_DEV..."
  adb shell "rm -rf /tmp/cs && mkdir -p /tmp/cs /run/cryptsetup" < /dev/null
  adb push "$bundle_dir/lib" /tmp/cs/lib >/dev/null 2>&1
  adb push "$bundle_dir/usr/lib" /tmp/cs/usrlib >/dev/null 2>&1
  adb push "$bundle_dir/sbin/cryptsetup" /tmp/cs/cryptsetup >/dev/null 2>&1
  adb shell "chmod 755 /tmp/cs/lib/ld-musl-aarch64.so.1 /tmp/cs/cryptsetup" < /dev/null
  adb shell "umount /tmp/r 2>/dev/null || true; umount /sdcard 2>/dev/null || true; umount /data 2>/dev/null || true; $cs_cmd luksClose --disable-locks $LUKS_MAPPER 2>/dev/null || true" < /dev/null

  local tmp_k
  tmp_k="$(mktemp)"
  chmod 600 "$tmp_k"
  printf "%s" "$init_pass" > "$tmp_k"
  adb push "$tmp_k" /tmp/k_init >/dev/null 2>&1
  rm -f "$tmp_k"

  echo ">>> Formatting $USERDATA_DEV with LUKS2 (aes-xts-plain64, 512-bit, sha256, argon2id)..."
  adb shell "chmod 600 /tmp/k_init && $cs_cmd luksFormat --disable-locks --type luks2 --cipher aes-xts-plain64 --key-size 512 --hash sha256 --pbkdf argon2id --pbkdf-memory $pbkdf_mem --pbkdf-parallel 4 --iter-time $pbkdf_iter -q $USERDATA_DEV /tmp/k_init && $cs_cmd luksOpen --disable-locks --key-file /tmp/k_init $USERDATA_DEV $LUKS_MAPPER && rm -f /tmp/k_init" < /dev/null

  echo ">>> Formatting /dev/mapper/$LUKS_MAPPER as ext4 and mounting at /data..."
  adb shell "mke2fs -t ext4 -O ^metadata_csum -F /dev/mapper/$LUKS_MAPPER && mkdir -p /data && mount -t ext4 /dev/mapper/$LUKS_MAPPER /data && mountpoint -q /data" < /dev/null

  echo ">>> Flashing Halium 11 boot image..."
  adb push "$boot_img" /tmp/halium-boot.img
  adb shell "dd if=/tmp/halium-boot.img of=$BOOT_DEV bs=4194304 && rm -f /tmp/halium-boot.img && sync" < /dev/null

  echo ">>> Pushing android-rootfs.img to /data/..."
  adb push "$android_img" /data/android-rootfs.img

  echo ">>> Pushing rootfs.img (${RELEASE}) to /data/..."
  adb push "$ROOTFS_IMG" /data/rootfs.img

  adb shell "sync && ls -lh /data/rootfs.img /data/android-rootfs.img" < /dev/null

  echo ">>> Installing offline TWRP LUKS manager (/cache/a70-luks)..."
  "$REPO_ROOT/scripts/twrp-luks-open.sh" --install-offline
  echo ">>> Unmounting /data and closing LUKS2 mapper..."
  adb shell "sync && umount /data && $cs_cmd luksClose --disable-locks $LUKS_MAPPER && rm -rf /tmp/cs && sync" < /dev/null

  if [ "$use_passphrase" -eq 1 ]; then
    echo ""
    echo "========================================================================"
    echo " INSTALL COMPLETE — LUKS2 FULL-DISK ENCRYPTION ENABLED"
    echo "========================================================================"
    if [ "$auto_generated_pass" -eq 1 ]; then
      echo " INITIAL UNLOCK PASSPHRASE (10 chars):  $init_pass"
      echo ""
      echo " Write this down for your first boot on the unl0kr keyboard!"
    else
      echo " Your custom LUKS2 boot passphrase is active (unl0kr layout: ${kb_layout})."
    fi
    echo ""
    echo " How to change this passphrase anytime later (ZERO data loss):"
    echo "   Option A — From PC via USB (works from BOTH Ubuntu Touch and TWRP):"
    echo "     - If booted in Ubuntu Touch: enable Developer Mode"
    echo "       (Settings -> About -> Developer mode, requires a screen lock PIN)"
    echo "     - Run on your PC:  ./scripts/twrp-luks-open.sh --change-key"
    echo "       (auto-detects Ubuntu Touch and helps reboot into TWRP)"
    echo "   Option B — Directly on the phone in TWRP Terminal (no PC needed):"
    echo "     1) Boot into TWRP:"
    echo "          - From Ubuntu Touch Terminal:  sudo reboot recovery"
    echo "          - Or power off and hold Vol+ + Power with USB connected"
    echo "     2) In TWRP Terminal, run:"
    echo "          /cache/a70-luks change-key"
    echo "========================================================================"
    echo ""
  else
    echo ""
    echo "========================================================================"
    echo " INSTALL COMPLETE — TRANSPARENT PRE-ENCRYPTION (NO PASSWORD AT BOOT)"
    echo "========================================================================"
    echo " Your phone will boot straight into Ubuntu Touch without asking a key."
    echo " Because userdata is pre-encrypted with LUKS2, you can enable a secret"
    echo " boot passphrase ANYTIME LATER with ZERO data loss:"
    echo ""
    echo "   Option A — From PC via USB (works from BOTH Ubuntu Touch and TWRP):"
    echo "     ./scripts/twrp-luks-open.sh --enable-encryption"
    echo "     (or: ./scripts/encrypt-userdata-twrp.sh ${kb_layout})"
    echo "   Option B — Directly on the phone in TWRP Terminal (no PC needed):"
    echo "     /cache/a70-luks enable-encryption"
    echo "========================================================================"
    echo ""
  fi
  echo ">>> Rebooting into Ubuntu Touch ${RELEASE}..."
  adb reboot
}

do_wipe() {
  require_tool adb

  echo "=== Ubuntu Touch ${RELEASE} — Safe Factory Reset (via TWRP) ==="
  echo "This deletes ONLY user/app data (/data/user-data, /data/system-data, /data/android-data)"
  echo "and KEEPS /data/rootfs.img and /data/android-rootfs.img intact."
  echo ""
  wait_for_twrp

  if [ "$(adb shell "head -c 4 $USERDATA_DEV 2>/dev/null" < /dev/null | tr -d '\r\n')" = "LUKS" ]; then
    echo ">>> Detected LUKS2-encrypted userdata; delegating to twrp-luks-open.sh --factory-reset..."
    "$REPO_ROOT/scripts/twrp-luks-open.sh" --factory-reset
    echo ">>> Rebooting into Ubuntu Touch welcome wizard..."
    adb reboot
    return
  fi

  adb shell "mount /data 2>/dev/null || true" < /dev/null
  if ! adb shell "[ -f /data/rootfs.img ] && [ -f /data/android-rootfs.img ]" < /dev/null; then
    echo "ERROR: /data/rootfs.img or /data/android-rootfs.img is missing on the phone." >&2
    echo "       Run option [1] (Full Install / Reinstall) instead." >&2
    exit 1
  fi

  read -r -p "Type YES to erase all Ubuntu Touch user data and reboot: " confirm
  if [ "$confirm" != "YES" ]; then
    echo "Aborted."
    exit 1
  fi

  echo ">>> Wiping Ubuntu Touch user/system/android data..."
  adb shell "rm -rf /data/user-data /data/system-data /data/android-data /cache/recovery && sync" < /dev/null
  echo ">>> Factory reset complete! Rebooting into Ubuntu Touch welcome wizard..."
  adb reboot
}

do_get_heimdall() {
  require_tool curl
  require_tool tar

  local os arch asset
  os="$(uname -s)"
  arch="$(uname -m)"

  case "${os}:${arch}" in
    Linux:x86_64)   asset="heimdall-linux-x86_64.tar.gz" ;;
    Darwin:arm64)   asset="heimdall-macos-arm64.tar.gz" ;;
    Darwin:x86_64)  asset="heimdall-macos-x86_64.tar.gz" ;;
    *)
      echo "No prebuilt archive for ${os}/${arch}." >&2
      echo "Check https://github.com/vetto-91/ubuntu-touch-samsung-a70/releases/tag/heimdall-v1 (Windows zip also available there)." >&2
      exit 1
      ;;
  esac

  mkdir -p "$TOOLS_DIR"
  echo ">>> Downloading prebuilt Grimler/Heimdall (${asset})..."
  curl -fSL -o "$TOOLS_DIR/${asset}" "${HEIMDALL_RELEASE_BASE}/${asset}"
  tar -xzf "$TOOLS_DIR/${asset}" -C "$TOOLS_DIR"
  rm -f "$TOOLS_DIR/${asset}"

  local bin_path
  bin_path="$(find "$TOOLS_DIR" -maxdepth 2 -type f -name heimdall | head -n 1)"
  chmod +x "$bin_path"
  echo ">>> Heimdall ready at: $bin_path"
  "$bin_path" version || true
  echo ""
  echo "To flash TWRP from Download Mode (Vol+ + Vol- + USB):"
  echo "  sudo \"$bin_path\" flash --RECOVERY /path/to/twrp-a70q.img --no-reboot"
  echo "Then hold Vol+ + Power to boot straight into TWRP."
}

case "${1:-}" in
  --install)
    do_install
    ;;
  --wipe)
    do_wipe
    ;;
  --get-heimdall)
    do_get_heimdall
    ;;
  --guide)
    print_guide
    ;;
  --help|-h)
    print_help
    ;;
  "")
    echo "================================================================"
    echo " Ubuntu Touch ${RELEASE} (Halium 11) — Samsung Galaxy A70 (a70q)"
    echo "================================================================"
    echo "  1) Full Install / Reinstall Ubuntu Touch ${RELEASE} (via TWRP)"
    echo "  2) Safe Factory Reset / Wipe user data (keeps Ubuntu Touch OS)"
    echo "  3) Show Bootloader Unlock, Developer Mode & TWRP Guide"
    echo "  4) Download prebuilt Heimdall CLI (for flashing TWRP)"
    echo "  q) Quit"
    echo ""
    read -r -p "Select an option [1/2/3/4/q]: " choice
    case "$choice" in
      1) do_install ;;
      2) do_wipe ;;
      3) print_guide ;;
      4) do_get_heimdall ;;
      q|Q) exit 0 ;;
      *) echo "Invalid option." >&2; exit 1 ;;
    esac
    ;;
  *)
    echo "Unknown argument: $1 (use --install, --wipe, --get-heimdall, or --guide)" >&2
    exit 1
    ;;
esac
