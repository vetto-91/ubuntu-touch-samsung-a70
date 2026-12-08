#!/bin/bash
set -euo pipefail

# Downloads the latest Halium dynparts initrd and forces init=/sbin/init
# so the Samsung A70 bootloader's appended `init=/init` does not trigger
# UBports' initramfs-less jumpercable script on Ubuntu Touch 24.04.

case "${1:-}" in
  -h|--help)
    cat <<EOF
Usage: $0 [OUT_DIR]

Downloads the Halium dynparts arm64 initrd and patches /init to force
init=/sbin/init (preventing Samsung's bootloader 'init=/init' from triggering
UBports' initramfs-less jumpercable script on Ubuntu Touch 24.04).

Arguments:
  OUT_DIR     Output directory for initrd-24.04-fixed.img (default: build-24.04).

Options:
  -h, --help  Show this help message and exit.

When to use:
  - Normally invoked automatically by install-a70-halium11.sh / patch-initrd-luks.sh.
  - Run manually when rebuilding the base (non-LUKS) Halium initrd.
EOF
    exit 0
    ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$REPO_ROOT/build-24.04}"
RAMDISK_URL="https://github.com/halium/initramfs-tools-halium/releases/download/dynparts/initrd.img-touch-arm64"

mkdir -p "$OUT_DIR"
RAW_INITRD="$OUT_DIR/initrd.img-touch-arm64"
FIXED_INITRD="$OUT_DIR/initrd-24.04-fixed.img"

if [ ! -f "$RAW_INITRD" ]; then
  echo ">>> Downloading Halium arm64 initrd..."
  curl -sSL "$RAMDISK_URL" -o "$RAW_INITRD"
fi

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

(cd "$WORKDIR" && gzip -dc "$RAW_INITRD" | cpio -id 2>/dev/null)

python3 - "$WORKDIR/init" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
needle = "validate_init() {"
inject = (
    "# Force systemd (/sbin/init) instead of Samsung bootloader init=/init (jumpercable)\n"
    "init=/sbin/init\n\n"
    + needle
)
assert needle in s, "Expected validate_init() in initrd init"
s = s.replace(needle, inject, 1)
open(p, "w").write(s)
PY

fakeroot sh -c "cd '$WORKDIR' && find . | cpio -o -H newc 2>/dev/null | gzip -9 > '$FIXED_INITRD'"
ls -lh "$FIXED_INITRD"
