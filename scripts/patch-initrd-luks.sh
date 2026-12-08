#!/bin/bash
set -euo pipefail

# Builds a Halium 11 initrd with LUKS2 (AES-256-XTS / Argon2id) full-disk
# encryption unlock via unl0kr (on-screen touch keyboard, Italian layout by
# default) + drm-prime (Qualcomm sm6150 DSI CRTC primer).
#
# Retrocompatible: if userdata is NOT LUKS-encrypted, boots normally with zero
# prompt; if userdata IS LUKS2-encrypted, prompts on-screen until unlocked.
#
# Usage:
#   ./scripts/patch-initrd-luks.sh [OUT_DIR] [KEYBOARD_LAYOUT]
# Example:
#   ./scripts/patch-initrd-luks.sh build-halium11 it

case "${1:-}" in
  -h|--help)
    cat <<EOF
Usage: $0 [OUT_DIR] [KEYBOARD_LAYOUT]

Builds a Halium 11 initrd (initrd-24.04-luks.img) with LUKS2 full-disk
encryption unlock via unl0kr (on-screen touch keyboard) + drm-prime
(Qualcomm sm6150 DSI CRTC primer) + cryptsetup.

Arguments:
  OUT_DIR          Output/cache directory (default: build-halium11).
  KEYBOARD_LAYOUT  unl0kr touch keyboard layout (default: it; e.g. it, us, de, fr).

Options:
  -h, --help       Show this help message and exit.

When to use:
  - Normally invoked automatically by install-a70-halium11.sh / encrypt-userdata-twrp.sh.
  - Run manually if you want to rebuild initrd-24.04-luks.img with a different
    keyboard layout or customize unl0kr before repacking boot.img.
EOF
    exit 0
    ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$REPO_ROOT/build-halium11}"
KB_LAYOUT="${2:-it}"

mkdir -p "$OUT_DIR"

BASE_INITRD="$OUT_DIR/initrd-24.04-fixed.img"
LUKS_INITRD="$OUT_DIR/initrd-24.04-luks.img"
BUNDLE_DIR="$OUT_DIR/unl0kr-bundle"
DRM_PRIME="$OUT_DIR/drm-prime"

if [ ! -f "$BASE_INITRD" ]; then
  "$REPO_ROOT/scripts/patch-initrd.sh" "$OUT_DIR"
fi

if [ ! -x "$DRM_PRIME" ]; then
  echo ">>> Cross-compiling static aarch64 drm-prime in Docker..."
  docker run --rm \
    -v "$REPO_ROOT:/work" \
    -v "$OUT_DIR:/out" \
    ubuntu:24.04 \
    bash -euo pipefail -c '
      export DEBIAN_FRONTEND=noninteractive
      apt-get update -qq
      apt-get install -y -qq --no-install-recommends gcc-aarch64-linux-gnu linux-libc-dev-arm64-cross libc6-dev-arm64-cross
      aarch64-linux-gnu-gcc -O2 -static /work/scripts/drm-prime.c -o /out/drm-prime
    '
fi

if [ ! -x "$BUNDLE_DIR/usr/bin/unl0kr" ] || [ ! -x "$BUNDLE_DIR/sbin/cryptsetup" ]; then
  echo ">>> Fetching aarch64 unl0kr + cryptsetup musl bundle via Alpine apk..."
  rm -rf "$BUNDLE_DIR"
  mkdir -p "$BUNDLE_DIR"
  docker run --rm \
    -v "$BUNDLE_DIR:/out" \
    alpine:edge \
    sh -eu -c '
      apk --arch aarch64 --root /out --initdb --no-scripts --allow-untrusted \
        -X https://dl-cdn.alpinelinux.org/alpine/edge/main \
        -X https://dl-cdn.alpinelinux.org/alpine/edge/community \
        -X https://mirror.postmarketos.org/postmarketos/master \
        add unl0kr cryptsetup
      chmod -R a+rX /out/lib /out/usr/lib /out/usr/bin /out/sbin /out/usr/share
    '
fi

echo ">>> Assembling LUKS2 initrd (layout=${KB_LAYOUT})..."
fakeroot bash -euo pipefail -c '
  WORKDIR="$(mktemp -d)"
  trap "rm -rf \"$WORKDIR\"" EXIT

  (cd "$WORKDIR" && gzip -dc "$1" | cpio -id 2>/dev/null)

  mkdir -p "$WORKDIR/opt/unl0kr/usr/bin" "$WORKDIR/opt/unl0kr/sbin" "$WORKDIR/usr/share/X11" "$WORKDIR/etc"
  cp -a "$2/lib" "$WORKDIR/opt/unl0kr/lib"
  cp -a "$2/usr/lib" "$WORKDIR/opt/unl0kr/usr/lib"
  cp -a "$2/usr/bin/unl0kr" "$WORKDIR/opt/unl0kr/usr/bin/unl0kr"
  cp -a "$2/sbin/cryptsetup" "$WORKDIR/opt/unl0kr/sbin/cryptsetup"
  cp -a "$3" "$WORKDIR/opt/unl0kr/usr/bin/drm-prime"
  cp -a "$2/usr/share/X11/xkb" "$WORKDIR/usr/share/X11/xkb"
  ln -sf X11/xkb "$WORKDIR/usr/share/xkeyboard-config-2"
  cp -a "$2/usr/share/libinput" "$WORKDIR/usr/share/libinput"
  rm -rf "$WORKDIR/opt/unl0kr/lib/apk"
  chmod 0755 \
    "$WORKDIR/opt/unl0kr/lib/ld-musl-aarch64.so.1" \
    "$WORKDIR/opt/unl0kr/usr/bin/unl0kr" \
    "$WORKDIR/opt/unl0kr/sbin/cryptsetup" \
    "$WORKDIR/opt/unl0kr/usr/bin/drm-prime"
  ln -sf /opt/unl0kr/lib/ld-musl-aarch64.so.1 "$WORKDIR/lib/ld-musl-aarch64.so.1"

  cat > "$WORKDIR/lib/udev/rules.d/60-a70q-input.rules" << "EOF"
SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="sec_touchscreen", ENV{ID_INPUT}="1", ENV{ID_INPUT_TOUCHSCREEN}="1"
SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="gpio-keys", ENV{ID_INPUT}="1", ENV{ID_INPUT_KEY}="1"
SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="qpnp_pon", ENV{ID_INPUT}="1", ENV{ID_INPUT_KEY}="1"
EOF

  cat > "$WORKDIR/etc/unl0kr.conf" << EOF
[general]
animations=true
backend=drm
timeout=300

[keyboard]
autohide=false
layout=$4
popovers=true
haptic_feedback=false

[textarea]
obscured=true

[theme]
default=breezy-dark
alternate=breezy-light

[input]
keyboard=true
pointer=true
touchscreen=true
EOF

  cat > "$WORKDIR/scripts/a70q-luks-unlock" << "EOF"
#!/bin/sh
DEV="$1"
MAPPER="${2:-ut_data}"
export LD_LIBRARY_PATH=/opt/unl0kr/lib:/opt/unl0kr/usr/lib

mkdir -p /run/cryptsetup

# Transparent pre-encryption: if userdata still uses the open default key,
# unlock silently without showing the keyboard (user can enable real
# passphrase protection anytime later with zero data loss).
if printf "a70q-unlocked" | /opt/unl0kr/sbin/cryptsetup luksOpen --disable-locks "$DEV" "$MAPPER" - 2>/dev/null; then
  exit 0
fi

udevadm trigger --action=add --subsystem-match=input 2>/dev/null || true
udevadm settle --timeout=5 2>/dev/null || true

if [ -w /sys/class/backlight/panel0-backlight/brightness ]; then
  echo 220 > /sys/class/backlight/panel0-backlight/brightness 2>/dev/null || true
fi

/opt/unl0kr/usr/bin/drm-prime 2>/dev/null &
DPID=$!
sleep 1

UNLOCKED=0
while [ "$UNLOCKED" -eq 0 ]; do
  PASS=$(/opt/unl0kr/usr/bin/unl0kr -C /etc/unl0kr.conf 2>/dev/null || true)
  if [ -n "$PASS" ]; then
    if printf "%s" "$PASS" | /opt/unl0kr/sbin/cryptsetup luksOpen --disable-locks "$DEV" "$MAPPER" - 2>/dev/null; then
      UNLOCKED=1
    fi
  fi
  unset PASS
done

kill "$DPID" 2>/dev/null || true
wait "$DPID" 2>/dev/null || true
exit 0
EOF
  chmod 0755 "$WORKDIR/scripts/a70q-luks-unlock"

  python3 - "$WORKDIR/scripts/halium" << "PY"
import sys
p = sys.argv[1]
s = open(p).read()
needle = "\tif [ -z \"$path\" ]; then\n\t\thalium_panic \"Couldn\x27t find data partition.\"\n\tfi\n"
inject = needle + """
\t# Galaxy A70 (a70q): unlock LUKS2 userdata if encrypted (retrocompatible)
\tif [ -x /opt/unl0kr/sbin/cryptsetup ] && \\
\t   LD_LIBRARY_PATH=/opt/unl0kr/lib:/opt/unl0kr/usr/lib /opt/unl0kr/sbin/cryptsetup isLuks "$path" 2>/dev/null; then
\t\ttell_kmsg "LUKS2 encrypted userdata detected on $path; launching unl0kr"
\t\t/scripts/a70q-luks-unlock "$path" ut_data || halium_panic "Failed to unlock LUKS2 userdata."
\t\tpath="/dev/mapper/ut_data"
\tfi
"""
assert needle in s, "Expected userdata check block in /scripts/halium"
s = s.replace(needle, inject, 1)
open(p, "w").write(s)
PY

  (cd "$WORKDIR" && find . | cpio -o -H newc 2>/dev/null | gzip -9 > "$5")
' _ "$BASE_INITRD" "$BUNDLE_DIR" "$DRM_PRIME" "$KB_LAYOUT" "$LUKS_INITRD"

ls -lh "$LUKS_INITRD"
