#!/bin/bash
set -euo pipefail

# Builds a complete, ready-to-flash Ubuntu Touch 24.04 ext4 rootfs.img for
# Samsung Galaxy A70 (SM-A705FN / a70q) on Halium 11 + Linux 4.14.190.
# Uses fakeroot + mke2fs (no root/sudo required).
#
# Prerequisites in build-halium11/:
#   - vndservicemanager.patched  (from scripts/patch-vndservicemanager.py)
#   - gps.conf.patched           (from scripts/patch-gps-conf.sh)
#
# Usage:
#   fakeroot ./scripts/build-rootfs-halium11.sh [24.04-1.x|24.04-2.x]

case "${1:-}" in
  -h|--help)
    cat <<EOF
Usage: $0 [RELEASE]

Builds a ready-to-flash Ubuntu Touch ext4 rootfs.img for Samsung Galaxy A70
(SM-A705FN / a70q) on Halium 11 + Linux 4.14.190 using fakeroot + mke2fs
(no root/sudo required).

Arguments:
  RELEASE     UBports rootfs channel (default: 24.04-1.x; tested/recommended).

Options:
  -h, --help  Show this help message and exit.

Prerequisites in build-halium11/:
  - vndservicemanager.patched  (from scripts/patch-vndservicemanager.py)
  - gps.conf.patched           (from scripts/patch-gps-conf.sh)

When to use:
  - Normally invoked automatically by install-a70-halium11.sh.
  - Run manually on Linux to rebuild build-<RELEASE>/rootfs.img after editing overlay/.
  - On macOS/Windows (or without host fakeroot/mke2fs), use build-rootfs-halium11-docker.sh.
EOF
    exit 0
    ;;
esac

if [ "$(id -u)" -ne 0 ]; then
  exec fakeroot -- "$0" "$@"
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RELEASE="${1:-24.04-1.x}"
BUILD="$REPO_ROOT/build-${RELEASE}"
H11_BUILD="$REPO_ROOT/build-halium11"
TARBALL="$BUILD/ubuntu-touch-android9plus-rootfs-arm64.tar.gz"
ROOTFS_DIR="$BUILD/rootfs-tree"
OUT_IMG="$BUILD/rootfs.img"
URL="https://ci.ubports.com/job/ubuntu-touch-rootfs/job/ubports%252F${RELEASE}/lastSuccessfulBuild/artifact/ubuntu-touch-android9plus-rootfs-arm64.tar.gz"

mkdir -p "$BUILD"

if [ ! -f "$TARBALL" ]; then
  echo ">>> Downloading Ubuntu Touch ${RELEASE} arm64 rootfs..."
  curl -fSL -o "$TARBALL" "$URL"
fi

rm -rf "$ROOTFS_DIR" "$OUT_IMG"
mkdir -p "$ROOTFS_DIR"

echo ">>> Extracting rootfs..."
tar --numeric-owner -xzf "$TARBALL" -C "$ROOTFS_DIR"

echo ">>> Applying Galaxy A70 (a70q) /etc and /usr overlays..."
cp -a "$REPO_ROOT/overlay/etc/." "$ROOTFS_DIR/etc/"
cp -a "$REPO_ROOT/overlay/usr/." "$ROOTFS_DIR/usr/"

echo ">>> Configuring Global Privacy Switches (Mic & Camera GSettings + user daemon)..."
chmod 0440 "$ROOTFS_DIR/etc/sudoers.d/a70-privacy"
chmod 0755 "$ROOTFS_DIR/usr/local/bin/a70-privacy-camera-ctl" \
           "$ROOTFS_DIR/usr/local/bin/a70-privacy-daemon" \
           "$ROOTFS_DIR/usr/local/bin/a70-privacy-toggle"
mkdir -p "$ROOTFS_DIR/etc/systemd/user/default.target.wants"
ln -sf /usr/lib/systemd/user/a70-privacy-daemon.service \
  "$ROOTFS_DIR/etc/systemd/user/default.target.wants/a70-privacy-daemon.service"
if command -v glib-compile-schemas >/dev/null 2>&1; then
  glib-compile-schemas "$ROOTFS_DIR/usr/share/glib-2.0/schemas"
fi

echo ">>> Installing Halium 11 Cellular (ofono binder.conf)..."
mkdir -p "$ROOTFS_DIR/etc/ofono"
install -m 0644 "$REPO_ROOT/overlay/halium11/binder.conf" "$ROOTFS_DIR/etc/ofono/binder.conf"

echo ">>> Installing Halium 11 Audio (audio.hidl_compat_v3 wrapper + hidl_compat service)..."
mkdir -p "$ROOTFS_DIR/etc/systemd/system/multi-user.target.wants" "$ROOTFS_DIR/usr/lib/a70-audio"
if [ -f "$H11_BUILD/audio.hidl_compat_v3.default.so" ]; then
  install -m 0755 "$H11_BUILD/audio.hidl_compat_v3.default.so" \
    "$ROOTFS_DIR/usr/lib/a70-audio/audio.hidl_compat_v3.default.so"
else
  echo "WARNING: $H11_BUILD/audio.hidl_compat_v3.default.so not found (run scripts/build-audio-hidl-compat.sh first)!" >&2
fi
install -m 0644 "$REPO_ROOT/overlay/halium11/a70-audio-hidl-compat.service" \
  "$ROOTFS_DIR/etc/systemd/system/a70-audio-hidl-compat.service"
ln -sf /etc/systemd/system/a70-audio-hidl-compat.service \
  "$ROOTFS_DIR/etc/systemd/system/multi-user.target.wants/a70-audio-hidl-compat.service"

echo ">>> Installing Halium 11 LXC Android overrides..."
mkdir -p "$ROOTFS_DIR/var/lib/lxc/android/overrides"
install -m 0644 "$REPO_ROOT/overlay/halium11/init.disabled.rc" \
  "$ROOTFS_DIR/var/lib/lxc/android/overrides/init.disabled.rc"

if [ -f "$H11_BUILD/vndservicemanager.patched" ]; then
  install -m 0755 "$H11_BUILD/vndservicemanager.patched" \
    "$ROOTFS_DIR/var/lib/lxc/android/overrides/vndservicemanager"
else
  echo "WARNING: $H11_BUILD/vndservicemanager.patched not found!" >&2
fi

if [ -f "$H11_BUILD/gps.conf.patched" ]; then
  install -m 0644 "$H11_BUILD/gps.conf.patched" \
    "$ROOTFS_DIR/var/lib/lxc/android/overrides/gps.conf"
else
  echo "WARNING: $H11_BUILD/gps.conf.patched not found!" >&2
fi

if ! grep -q "init.qcom.usb.rc" "$ROOTFS_DIR/var/lib/lxc/android/config"; then
  printf '\n' >> "$ROOTFS_DIR/var/lib/lxc/android/config"
  cat "$REPO_ROOT/overlay/halium11/lxc-android-config.append" >> "$ROOTFS_DIR/var/lib/lxc/android/config"
fi

echo ">>> Configuring repowerd auto-brightness device configs..."
REPOWERD_DIR="$ROOTFS_DIR/usr/share/repowerd/device-configs"
mkdir -p "$REPOWERD_DIR"
cp -f "$REPOWERD_DIR/config-a70q.xml" "$REPOWERD_DIR/config-default.xml"
ln -sf config-a70q.xml "$REPOWERD_DIR/config-halium_arm64.xml"

echo ">>> Creating 4096M ext4 rootfs.img..."
/sbin/mke2fs -t ext4 -O ^metadata_csum -d "$ROOTFS_DIR" "$OUT_IMG" 4096M

rm -rf "$ROOTFS_DIR"
ls -lh "$OUT_IMG"
