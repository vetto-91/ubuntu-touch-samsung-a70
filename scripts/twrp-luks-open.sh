#!/bin/bash
set -euo pipefail

# Manages a LUKS2-encrypted Galaxy A70 (a70q) userdata partition from TWRP via ADB.
#
# Usage:
#   ./scripts/twrp-luks-open.sh                    # Unlock and mount /data (auto-opens if pre-encrypted)
#   ./scripts/twrp-luks-open.sh --close            # Unmount /data and close LUKS2 mapper
#   ./scripts/twrp-luks-open.sh --enable-encryption  # Protect pre-encrypted volume with a secret passphrase (keeps all data)
#   ./scripts/twrp-luks-open.sh --disable-encryption # Switch back to open default key (keeps all data)
#   ./scripts/twrp-luks-open.sh --change-key       # Safely change LUKS2 passphrase (keeps all data)
#   ./scripts/twrp-luks-open.sh --factory-reset    # Safe factory reset (keeps OS & encryption)
#   ./scripts/twrp-luks-open.sh --erase            # Crypto-shred: erase ALL LUKS2 keys (IRREVERSIBLE!)
#   ./scripts/twrp-luks-open.sh --install-offline  # Install standalone /cache/a70-luks (usable in TWRP without PC)

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE_DIR="$REPO_ROOT/build-halium11/unl0kr-bundle"
USERDATA_DEV="/dev/block/bootdevice/by-name/userdata"
MAPPER="ut_data"
DEFAULT_OPEN_KEY="a70q-unlocked"
CS_CMD="/tmp/cs/lib/ld-musl-aarch64.so.1 --library-path /tmp/cs/lib:/tmp/cs/usrlib /tmp/cs/cryptsetup"

print_help() {
  cat <<EOF
Usage: $0 [OPTION]

Manages a LUKS2-encrypted Samsung Galaxy A70 (a70q) userdata partition from
TWRP recovery via ADB (auto-detects Ubuntu Touch / Android / TWRP).

Options:
  (no args)             Unlock LUKS2 userdata (auto-opens transparent key if no
                        passphrase is set) and mount /data in TWRP for maintenance.
  --close               Sync, unmount /data, and cleanly close the LUKS2 mapper.
                        Always run this after opening /data before rebooting.
  --enable-encryption   Upgrade a pre-encrypted (transparent) volume to a secret
                        boot passphrase (Argon2id) with ZERO data loss.
  --disable-encryption  Remove the boot passphrase and return to silent transparent
                        boot with ZERO data loss.
  --change-key          Change the current LUKS2 passphrase safely (verifies new
                        key before removing old one; ZERO data loss).
  --factory-reset       Safe factory reset: deletes only user/app/system/android
                        data while keeping rootfs.img, android-rootfs.img & LUKS2.
  --erase               CRYPTO-SHRED: permanently destroys all LUKS2 keys, tokens,
                        and headers (IRREVERSIBLE; all /data becomes unrecoverable).
  --install-offline     Install standalone /cache/a70-luks on the phone so all
                        commands work directly in TWRP Terminal without a PC.
  -h, --help            Show this help message and exit.

When to use:
  - Enable/disable/change boot password anytime without wiping data.
  - Mount /data in TWRP for backups or manual edits (then run --close).
  - Perform a safe factory reset or emergency crypto-shred.
EOF
}

case "${1:-}" in
  -h|--help)
    print_help
    exit 0
    ;;
esac

ensure_bundle() {
  if [ ! -x "$BUNDLE_DIR/sbin/cryptsetup" ] || [ ! -x "$BUNDLE_DIR/lib/ld-musl-aarch64.so.1" ]; then
    echo ">>> Fetching aarch64 cryptsetup bundle via Docker..."
    mkdir -p "$BUNDLE_DIR"
    docker run --rm -v "$BUNDLE_DIR:/out" alpine:edge sh -eu -c '
      apk --arch aarch64 --root /out --initdb --no-scripts --allow-untrusted \
        -X https://dl-cdn.alpinelinux.org/alpine/edge/main \
        -X https://dl-cdn.alpinelinux.org/alpine/edge/community \
        add cryptsetup
      chmod -R a+rX /out/lib /out/usr/lib /out/sbin
    '
  fi
}

push_cryptsetup() {
  ensure_bundle
  adb shell "mkdir -p /tmp/cs /run/cryptsetup" < /dev/null
  if ! adb shell "[ -x /tmp/cs/cryptsetup ] && [ -x /tmp/cs/lib/ld-musl-aarch64.so.1 ]" < /dev/null; then
    adb push "$BUNDLE_DIR/lib" /tmp/cs/lib >/dev/null
    adb push "$BUNDLE_DIR/usr/lib" /tmp/cs/usrlib >/dev/null
    adb push "$BUNDLE_DIR/sbin/cryptsetup" /tmp/cs/cryptsetup >/dev/null
    adb shell "chmod 755 /tmp/cs/lib/ld-musl-aarch64.so.1 /tmp/cs/cryptsetup" < /dev/null
  fi
}

wait_for_twrp() {
  while true; do
    local state
    state="$(adb devices | awk 'NR>1 && NF==2 {print $2; exit}')"

    case "$state" in
      recovery)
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

case "${1:-}" in
  --close)
    push_cryptsetup
    echo ">>> Unmounting /data and closing LUKS2 mapper '$MAPPER'..."
    adb shell "sync; umount /tmp/r 2>/dev/null || true; umount /data 2>/dev/null || true; $CS_CMD luksClose --disable-locks $MAPPER 2>/dev/null || true; rm -rf /tmp/cs" < /dev/null
    echo ">>> Closed cleanly."
    exit 0
    ;;

  --enable-encryption)
    push_cryptsetup
    if ! adb shell "$CS_CMD isLuks $USERDATA_DEV" < /dev/null; then
      echo "ERROR: $USERDATA_DEV is not a LUKS2 volume yet. Run ./scripts/encrypt-userdata-twrp.sh it first." >&2
      exit 1
    fi
    if ! adb shell "printf '%s' '$DEFAULT_OPEN_KEY' | $CS_CMD luksOpen --test-passphrase --disable-locks $USERDATA_DEV -" < /dev/null 2>/dev/null; then
      echo ">>> Volume is ALREADY protected by a custom passphrase."
      echo "    To change it, run: ./scripts/twrp-luks-open.sh --change-key"
      exit 0
    fi
    echo "=== Enabling Full-Disk Encryption in-place (ZERO data loss!) ==="
    read -r -s -p "Choose your new secret LUKS2 passphrase: " NEW_PASS1
    echo ""
    read -r -s -p "Confirm new LUKS2 passphrase: " NEW_PASS2
    echo ""
    if [ -z "$NEW_PASS1" ] || [ "$NEW_PASS1" != "$NEW_PASS2" ]; then
      echo "ERROR: Passphrases are empty or do not match." >&2
      exit 1
    fi
    unset NEW_PASS2

    TMP_OLD="$(mktemp)"
    TMP_NEW="$(mktemp)"
    trap 'rm -f "$TMP_OLD" "$TMP_NEW"; adb shell "rm -f /tmp/k_old /tmp/k_new" < /dev/null 2>/dev/null || true' EXIT
    chmod 600 "$TMP_OLD" "$TMP_NEW"
    printf "%s" "$DEFAULT_OPEN_KEY" > "$TMP_OLD"
    printf "%s" "$NEW_PASS1" > "$TMP_NEW"
    unset NEW_PASS1

    adb push "$TMP_OLD" /tmp/k_old >/dev/null 2>&1
    adb push "$TMP_NEW" /tmp/k_new >/dev/null 2>&1
    rm -f "$TMP_OLD" "$TMP_NEW"

    echo ">>> Adding strong Argon2id keyslot (all data untouched)..."
    adb shell "chmod 600 /tmp/k_old /tmp/k_new && $CS_CMD luksAddKey --disable-locks --pbkdf argon2id --pbkdf-memory 131072 --pbkdf-parallel 4 --iter-time 1000 --key-file /tmp/k_old $USERDATA_DEV /tmp/k_new" < /dev/null
    echo ">>> Verifying new passphrase..."
    adb shell "$CS_CMD luksOpen --test-passphrase --disable-locks --key-file /tmp/k_new $USERDATA_DEV" < /dev/null
    echo ">>> Removing default open keyslot..."
    adb shell "$CS_CMD luksRemoveKey --disable-locks $USERDATA_DEV /tmp/k_old && rm -f /tmp/k_old /tmp/k_new && sync" < /dev/null
    echo ">>> Encryption ENABLED! All existing data is now protected by your passphrase."
    echo "    You can reboot now: tap 'Reboot -> System' in TWRP (or run 'adb reboot')."
    exit 0
    ;;

  --disable-encryption)
    push_cryptsetup
    if ! adb shell "$CS_CMD isLuks $USERDATA_DEV" < /dev/null; then
      echo "ERROR: $USERDATA_DEV is not LUKS-encrypted." >&2
      exit 1
    fi
    if adb shell "printf '%s' '$DEFAULT_OPEN_KEY' | $CS_CMD luksOpen --test-passphrase --disable-locks $USERDATA_DEV -" < /dev/null 2>/dev/null; then
      echo ">>> Volume is already using the open default key (transparent boot)."
      exit 0
    fi
    echo "=== Disabling boot passphrase (switching to transparent open key, ZERO data loss) ==="
    read -r -s -p "Enter current LUKS2 passphrase: " OLD_PASS
    echo ""
    if [ -z "$OLD_PASS" ]; then
      echo "ERROR: Empty passphrase." >&2
      exit 1
    fi
    TMP_OLD="$(mktemp)"
    TMP_NEW="$(mktemp)"
    trap 'rm -f "$TMP_OLD" "$TMP_NEW"; adb shell "rm -f /tmp/k_old /tmp/k_new" < /dev/null 2>/dev/null || true' EXIT
    chmod 600 "$TMP_OLD" "$TMP_NEW"
    printf "%s" "$OLD_PASS" > "$TMP_OLD"
    printf "%s" "$DEFAULT_OPEN_KEY" > "$TMP_NEW"
    unset OLD_PASS

    adb push "$TMP_OLD" /tmp/k_old >/dev/null 2>&1
    adb push "$TMP_NEW" /tmp/k_new >/dev/null 2>&1
    rm -f "$TMP_OLD" "$TMP_NEW"

    adb shell "chmod 600 /tmp/k_old /tmp/k_new && $CS_CMD luksAddKey --disable-locks --pbkdf argon2id --pbkdf-memory 32768 --pbkdf-parallel 4 --iter-time 200 --key-file /tmp/k_old $USERDATA_DEV /tmp/k_new && $CS_CMD luksRemoveKey --disable-locks $USERDATA_DEV /tmp/k_old && rm -f /tmp/k_old /tmp/k_new && sync" < /dev/null
    echo ">>> Boot passphrase removed (transparent boot restored, all data preserved)."
    echo "    Re-enable anytime without losing data via: ./scripts/twrp-luks-open.sh --enable-encryption"
    echo "    You can reboot now: tap 'Reboot -> System' in TWRP (or run 'adb reboot')."
    exit 0
    ;;

  --change-key)
    push_cryptsetup
    if ! adb shell "$CS_CMD isLuks $USERDATA_DEV" < /dev/null; then
      echo "ERROR: $USERDATA_DEV is not LUKS-encrypted." >&2
      exit 1
    fi
    if adb shell "printf '%s' '$DEFAULT_OPEN_KEY' | $CS_CMD luksOpen --test-passphrase --disable-locks $USERDATA_DEV -" < /dev/null 2>/dev/null; then
      echo ">>> Detected pre-encrypted volume (default transparent key — no password set yet)."
      echo ">>> Setting your new secret passphrase in-place (ZERO data loss)..."
      exec "$0" --enable-encryption
    fi
    read -r -s -p "Current LUKS2 passphrase: " OLD_PASS
    echo ""
    read -r -s -p "New LUKS2 passphrase: " NEW_PASS1
    echo ""
    read -r -s -p "Confirm new LUKS2 passphrase: " NEW_PASS2
    echo ""
    if [ -z "$OLD_PASS" ] || [ -z "$NEW_PASS1" ] || [ "$NEW_PASS1" != "$NEW_PASS2" ]; then
      echo "ERROR: Passphrases are empty or do not match." >&2
      exit 1
    fi
    unset NEW_PASS2

    # Write keys via temp files on host -> adb push (avoids adb shell stdin issues)
    TMP_OLD="$(mktemp)"
    TMP_NEW="$(mktemp)"
    trap 'rm -f "$TMP_OLD" "$TMP_NEW"; adb shell "rm -f /tmp/k_old /tmp/k_new" < /dev/null 2>/dev/null || true' EXIT
    chmod 600 "$TMP_OLD" "$TMP_NEW"
    printf "%s" "$OLD_PASS" > "$TMP_OLD"
    printf "%s" "$NEW_PASS1" > "$TMP_NEW"
    unset OLD_PASS NEW_PASS1

    adb push "$TMP_OLD" /tmp/k_old >/dev/null 2>&1
    adb push "$TMP_NEW" /tmp/k_new >/dev/null 2>&1
    rm -f "$TMP_OLD" "$TMP_NEW"

    echo ">>> Verifying current passphrase..."
    adb shell "chmod 600 /tmp/k_old /tmp/k_new && $CS_CMD luksOpen --test-passphrase --disable-locks --key-file /tmp/k_old $USERDATA_DEV" < /dev/null

    echo ">>> Adding new passphrase keyslot (data untouched)..."
    adb shell "$CS_CMD luksAddKey --disable-locks --key-file /tmp/k_old $USERDATA_DEV /tmp/k_new" < /dev/null

    echo ">>> Verifying new passphrase before removing old keyslot..."
    adb shell "$CS_CMD luksOpen --test-passphrase --disable-locks --key-file /tmp/k_new $USERDATA_DEV" < /dev/null

    echo ">>> Removing old passphrase keyslot..."
    adb shell "$CS_CMD luksRemoveKey --disable-locks $USERDATA_DEV /tmp/k_old && rm -f /tmp/k_old /tmp/k_new && sync" < /dev/null
    echo ">>> Passphrase changed safely! All data preserved."
    echo "    You can reboot now: tap 'Reboot -> System' in TWRP (or run 'adb reboot')."
    exit 0
    ;;

  --factory-reset)
    push_cryptsetup
    if ! adb shell "$CS_CMD isLuks $USERDATA_DEV" < /dev/null; then
      echo "ERROR: $USERDATA_DEV is not LUKS-encrypted (use ./scripts/install-a70-halium11.sh --wipe instead)." >&2
      exit 1
    fi
    echo "=== Ubuntu Touch LUKS2 — Safe Factory Reset (keeps OS & encryption) ==="
    read -r -p "Type YES to erase all Ubuntu Touch user/app data: " confirm
    if [ "$confirm" != "YES" ]; then
      echo "Aborted."
      exit 1
    fi
    if adb shell "[ -b /dev/mapper/$MAPPER ]" < /dev/null; then
      echo ">>> /dev/mapper/$MAPPER is already open (reusing unlocked volume)."
    elif adb shell "printf '%s' '$DEFAULT_OPEN_KEY' | $CS_CMD luksOpen --disable-locks $USERDATA_DEV $MAPPER -" < /dev/null 2>/dev/null; then
      echo ">>> Auto-opened pre-encrypted volume (default open key)."
    else
      read -r -s -p "Enter LUKS2 passphrase: " PASS
      echo ""
      if [ -z "$PASS" ]; then
        echo "ERROR: Empty passphrase." >&2
        exit 1
      fi
      TMP_K="$(mktemp)"
      trap 'rm -f "$TMP_K"; adb shell "rm -f /tmp/k_open" < /dev/null 2>/dev/null || true' EXIT
      chmod 600 "$TMP_K"
      printf "%s" "$PASS" > "$TMP_K"
      unset PASS
      adb push "$TMP_K" /tmp/k_open >/dev/null
      rm -f "$TMP_K"
      adb shell "chmod 600 /tmp/k_open && $CS_CMD luksOpen --disable-locks --key-file /tmp/k_open $USERDATA_DEV $MAPPER; rm -f /tmp/k_open" < /dev/null
    fi
    echo ">>> Wiping Ubuntu Touch user/system/android data (keeping rootfs.img & android-rootfs.img)..."
    adb shell "mkdir -p /data; mountpoint -q /data 2>/dev/null || mount -t ext4 /dev/mapper/$MAPPER /data; rm -rf /data/user-data /data/system-data /data/android-data /cache/recovery && sync && umount /data && $CS_CMD luksClose --disable-locks $MAPPER && rm -rf /tmp/cs && sync" < /dev/null
    echo ">>> Factory reset complete! Tap 'Reboot -> System' in TWRP (or run 'adb reboot')."
    exit 0
    ;;

  --erase)
    push_cryptsetup
    if ! adb shell "$CS_CMD isLuks $USERDATA_DEV" < /dev/null; then
      echo "ERROR: $USERDATA_DEV is not LUKS-encrypted." >&2
      exit 1
    fi
    echo "========================================================================"
    echo " DANGER: CRYPTO-SHRED (cryptsetup luksErase)"
    echo " This IMMEDIATELY destroys ALL LUKS2 keyslots on $USERDATA_DEV."
    echo " ALL data on /data will become PERMANENTLY UNRECOVERABLE!"
    echo "========================================================================"
    read -r -p "Type ERASE to permanently destroy all encryption keys: " confirm
    if [ "$confirm" != "ERASE" ]; then
      echo "Aborted."
      exit 1
    fi
    adb shell "umount /tmp/r 2>/dev/null || true; umount /data 2>/dev/null || true; $CS_CMD luksClose --disable-locks $MAPPER 2>/dev/null || true; $CS_CMD luksErase --disable-locks -q $USERDATA_DEV && dd if=/dev/zero of=$USERDATA_DEV bs=1048576 count=16 2>/dev/null && sync" < /dev/null
    echo ">>> All LUKS2 keys, tokens, and headers permanently destroyed."
    echo "    Next steps to make the phone bootable again:"
    echo "      - Encrypted reinstall:   ./scripts/encrypt-userdata-twrp.sh it"
    echo "      - Unencrypted reinstall: ./scripts/install-a70-halium11.sh --install"
    exit 0
    ;;

  --install-offline)
    ensure_bundle
    echo ">>> Installing standalone /cache/a70-luks tool (usable in TWRP Terminal without a PC)..."
    adb shell "mount /cache 2>/dev/null || true; rm -rf /cache/a70-luks-bin && mkdir -p /cache/a70-luks-bin" < /dev/null
    adb push "$BUNDLE_DIR/lib" /cache/a70-luks-bin/lib >/dev/null
    adb push "$BUNDLE_DIR/usr/lib" /cache/a70-luks-bin/usrlib >/dev/null
    adb push "$BUNDLE_DIR/sbin/cryptsetup" /cache/a70-luks-bin/cryptsetup >/dev/null

    TMP_SCRIPT="$(mktemp)"
    cat > "$TMP_SCRIPT" << 'EOF'
#!/sbin/sh
set -eu
DEV="/dev/block/bootdevice/by-name/userdata"
MAPPER="ut_data"
OPEN_KEY="a70q-unlocked"
CS="/cache/a70-luks-bin/lib/ld-musl-aarch64.so.1 --library-path /cache/a70-luks-bin/lib:/cache/a70-luks-bin/usrlib /cache/a70-luks-bin/cryptsetup"
mkdir -p /run/cryptsetup

open_mapper() {
  if [ -b "/dev/mapper/$MAPPER" ]; then
    echo "Volume /dev/mapper/$MAPPER is already open."
  elif printf "%s" "$OPEN_KEY" | $CS luksOpen --disable-locks "$DEV" "$MAPPER" - 2>/dev/null; then
    echo "Auto-opened pre-encrypted volume (no passphrase set yet)."
  else
    $CS luksOpen --disable-locks "$DEV" "$MAPPER"
  fi
}

case "${1:-}" in
  open)
    open_mapper
    mkdir -p /data
    mountpoint -q /data 2>/dev/null || mount -t ext4 "/dev/mapper/$MAPPER" /data
    echo "Mounted encrypted /data."
    ;;
  close)
    sync
    umount /data 2>/dev/null || true
    $CS luksClose --disable-locks "$MAPPER"
    echo "Closed encrypted /data."
    ;;
  enable-encryption)
    if ! printf "%s" "$OPEN_KEY" | $CS luksOpen --test-passphrase --disable-locks "$DEV" - 2>/dev/null; then
      echo "Volume already has a custom passphrase. Use: /cache/a70-luks change-key"
      exit 0
    fi
    echo "Enabling Full-Disk Encryption in-place (ZERO data loss)..."
    printf "New passphrase: "
    stty -echo 2>/dev/null || true
    read -r p1
    stty echo 2>/dev/null || true
    echo ""
    printf "Confirm passphrase: "
    stty -echo 2>/dev/null || true
    read -r p2
    stty echo 2>/dev/null || true
    echo ""
    if [ -z "$p1" ] || [ "$p1" != "$p2" ]; then echo "Passphrases do not match."; exit 1; fi
    printf "%s" "$OPEN_KEY" > /tmp/.k_old
    printf "%s" "$p1" > /tmp/.k_new
    chmod 600 /tmp/.k_old /tmp/.k_new
    $CS luksAddKey --disable-locks --pbkdf argon2id --pbkdf-memory 131072 --pbkdf-parallel 4 --iter-time 1000 --key-file /tmp/.k_old "$DEV" /tmp/.k_new
    $CS luksRemoveKey --disable-locks "$DEV" /tmp/.k_old
    rm -f /tmp/.k_old /tmp/.k_new
    sync
    echo "Encryption ENABLED! All data preserved. You can reboot into System now."
    ;;
  disable-encryption)
    echo "Switching back to open default key (ZERO data loss)..."
    printf "Current passphrase: "
    stty -echo 2>/dev/null || true
    read -r p1
    stty echo 2>/dev/null || true
    echo ""
    printf "%s" "$p1" > /tmp/.k_old
    printf "%s" "$OPEN_KEY" > /tmp/.k_new
    chmod 600 /tmp/.k_old /tmp/.k_new
    $CS luksAddKey --disable-locks --pbkdf argon2id --pbkdf-memory 32768 --pbkdf-parallel 4 --iter-time 200 --key-file /tmp/.k_old "$DEV" /tmp/.k_new
    $CS luksRemoveKey --disable-locks "$DEV" /tmp/.k_old
    rm -f /tmp/.k_old /tmp/.k_new
    sync
    echo "Boot passphrase removed (transparent boot restored). You can reboot into System now."
    ;;
  change-key)
    if printf "%s" "$OPEN_KEY" | $CS luksOpen --test-passphrase --disable-locks "$DEV" - 2>/dev/null; then
      echo "Detected pre-encrypted volume (no custom passphrase set yet)."
      exec "$0" enable-encryption
    fi
    echo "Changing LUKS2 passphrase (data is preserved)..."
    $CS luksChangeKey --disable-locks "$DEV"
    echo "Passphrase changed successfully. You can reboot into System now."
    ;;
  factory-reset)
    echo "Safe offline factory reset: erases user/app data, KEEPS Ubuntu Touch OS."
    open_mapper
    mkdir -p /data
    mountpoint -q /data 2>/dev/null || mount -t ext4 "/dev/mapper/$MAPPER" /data
    rm -rf /data/user-data /data/system-data /data/android-data /cache/recovery
    sync
    umount /data
    $CS luksClose --disable-locks "$MAPPER"
    echo "Factory reset complete! You can reboot into System now."
    ;;
  erase)
    echo "WARNING: This permanently destroys ALL LUKS2 keys, tokens, and headers!"
    echo "         (Reinstalling Ubuntu Touch afterward requires a PC or SD backup.)"
    printf "Type ERASE to confirm: "
    read -r ans
    if [ "$ans" != "ERASE" ]; then echo "Aborted."; exit 1; fi
    umount /data 2>/dev/null || true
    $CS luksClose --disable-locks "$MAPPER" 2>/dev/null || true
    $CS luksErase --disable-locks -q "$DEV"
    dd if=/dev/zero of="$DEV" bs=1048576 count=16 2>/dev/null || true
    sync
    echo "All LUKS2 keys, tokens, and headers destroyed."
    ;;
  status)
    $CS luksDump "$DEV"
    ;;
  -h|--help|help)
    cat << 'HELP'
Usage: /cache/a70-luks <command>

Offline TWRP LUKS2 manager for Samsung Galaxy A70 (no PC required):
  open                Unlock LUKS2 userdata and mount /data
  close               Sync, unmount /data, and close LUKS2 mapper
  enable-encryption   Set a boot passphrase in-place (ZERO data loss)
  disable-encryption  Remove boot passphrase / silent boot (ZERO data loss)
  change-key          Change LUKS2 passphrase safely (ZERO data loss)
  factory-reset       Wipe user/app data only (keeps OS & encryption)
  erase               Destroy all LUKS2 keys + header (IRREVERSIBLE!)
  status              Inspect LUKS2 header (cryptsetup luksDump)
HELP
    ;;
  *)
    echo "Usage: /cache/a70-luks {open|close|enable-encryption|disable-encryption|change-key|factory-reset|erase|status|--help}"
    exit 1
    ;;
esac
EOF
    adb push "$TMP_SCRIPT" /cache/a70-luks >/dev/null 2>&1
    rm -f "$TMP_SCRIPT"
    adb shell "chmod 755 /cache/a70-luks /cache/a70-luks-bin/lib/ld-musl-aarch64.so.1 /cache/a70-luks-bin/cryptsetup && sync" < /dev/null
    echo ">>> Installed! In TWRP Terminal (no PC/USB needed), run:"
    echo "      /cache/a70-luks enable-encryption   # Enable passphrase protection (ZERO data loss)"
    echo "      /cache/a70-luks disable-encryption  # Remove boot passphrase (ZERO data loss)"
    echo "      /cache/a70-luks change-key          # Change passphrase safely"
    echo "      /cache/a70-luks factory-reset       # Safe factory reset (keeps OS & encryption)"
    echo "      /cache/a70-luks open                # Unlock & mount /data"
    echo "      /cache/a70-luks close               # Unmount & lock /data"
    echo "      /cache/a70-luks erase               # Destroy all keys + header (crypto-shred)"
    echo "      /cache/a70-luks status              # Inspect LUKS2 header"
    exit 0
    ;;

  "")
    ;;

  *)
    echo "Unknown option: $1 (use --close, --enable-encryption, --disable-encryption, --change-key, --factory-reset, --erase, or --install-offline)" >&2
    exit 1
    ;;
esac

push_cryptsetup

if ! adb shell "$CS_CMD isLuks $USERDATA_DEV" < /dev/null; then
  echo ">>> $USERDATA_DEV is NOT LUKS-encrypted (normal unencrypted /data)."
  exit 0
fi

if adb shell "[ -b /dev/mapper/$MAPPER ]" < /dev/null; then
  echo ">>> /dev/mapper/$MAPPER is already open."
elif adb shell "printf '%s' '$DEFAULT_OPEN_KEY' | $CS_CMD luksOpen --disable-locks $USERDATA_DEV $MAPPER -" < /dev/null 2>/dev/null; then
  echo ">>> Auto-opened pre-encrypted volume (no boot passphrase set yet)."
else
  read -r -s -p "Enter LUKS2 passphrase for Galaxy A70 userdata: " PASS
  echo ""
  if [ -z "$PASS" ]; then
    echo "ERROR: Empty passphrase." >&2
    exit 1
  fi
  TMP_K="$(mktemp)"
  trap 'rm -f "$TMP_K"; adb shell "rm -f /tmp/k_open" < /dev/null 2>/dev/null || true' EXIT
  chmod 600 "$TMP_K"
  printf "%s" "$PASS" > "$TMP_K"
  unset PASS
  adb push "$TMP_K" /tmp/k_open >/dev/null
  rm -f "$TMP_K"
  adb shell "chmod 600 /tmp/k_open && $CS_CMD luksOpen --disable-locks --key-file /tmp/k_open $USERDATA_DEV $MAPPER; rm -f /tmp/k_open" < /dev/null
fi

adb shell "mkdir -p /data; mountpoint -q /data 2>/dev/null || mount -t ext4 /dev/mapper/$MAPPER /data; ls -lh /data/rootfs.img /data/android-rootfs.img 2>/dev/null || ls -la /data/" < /dev/null
echo ">>> Encrypted /data is now unlocked and mounted at /data in TWRP!"
echo "    When done, run: ./scripts/twrp-luks-open.sh --close  (before rebooting)"
