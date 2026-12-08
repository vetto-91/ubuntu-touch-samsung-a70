#!/bin/bash
set -euo pipefail

# Builds an ext4 Ubuntu Touch 24.04-2.x rootfs.img for Samsung Galaxy A70 (a70q)
# using fakeroot + mke2fs (no root/sudo required).
#
# Usage:
#   fakeroot ./scripts/build-rootfs.sh [24.04-2.x|24.04-1.x]

case "${1:-}" in
  -h|--help)
    cat <<EOF
Usage: $0 [RELEASE]

LEGACY (Halium 9) ext4 rootfs.img builder for Samsung Galaxy A70 (a70q) using
fakeroot + mke2fs (no root/sudo required).

Arguments:
  RELEASE     UBports rootfs channel (default: 24.04-2.x).

Options:
  -h, --help  Show this help message and exit.

When to use:
  - ONLY for legacy Halium 9 builds.
  - For Halium 11 (recommended, 24.04-1.x), use:
      ./scripts/build-rootfs-halium11.sh --help
EOF
    exit 0
    ;;
esac

if [ "$(id -u)" -ne 0 ]; then
  exec fakeroot -- "$0" "$@"
fi

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RELEASE="${1:-24.04-2.x}"
BUILD="$REPO_ROOT/build-24.04"
TARBALL="$BUILD/ubuntu-touch-android9plus-rootfs-arm64.tar.gz"
ROOTFS_DIR="$BUILD/rootfs-tree"
OUT_IMG="$BUILD/rootfs.img"
URL="https://ci.ubports.com/job/ubuntu-touch-rootfs/job/ubports%252F${RELEASE}/lastSuccessfulBuild/artifact/ubuntu-touch-android9plus-rootfs-arm64.tar.gz"

mkdir -p "$BUILD"

if [ ! -f "$TARBALL" ]; then
  echo ">>> Downloading Ubuntu Touch ${RELEASE} arm64 rootfs..."
  curl -L -o "$TARBALL" "$URL"
fi

rm -rf "$ROOTFS_DIR" "$OUT_IMG"
mkdir -p "$ROOTFS_DIR"

echo ">>> Extracting rootfs..."
tar --numeric-owner -xzf "$TARBALL" -C "$ROOTFS_DIR"

echo ">>> Applying Galaxy A70 (a70q) overlays..."
cp -a "$REPO_ROOT/overlay/." "$ROOTFS_DIR/"

echo ">>> Creating 4096M ext4 rootfs.img..."
/sbin/mke2fs -t ext4 -O ^metadata_csum -d "$ROOTFS_DIR" "$OUT_IMG" 4096M

rm -rf "$ROOTFS_DIR"
ls -lh "$OUT_IMG"
