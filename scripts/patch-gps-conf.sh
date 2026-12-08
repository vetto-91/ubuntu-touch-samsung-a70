#!/bin/bash
set -euo pipefail

# Patch stock Samsung Android 11 /vendor/etc/gps.conf for standalone offline GNSS
# under Halium 11 (Ubuntu Touch 24.04) without SUPL/NFW Android framework dependencies.
#
# Usage:
#   ./scripts/patch-gps-conf.sh <in-vendor-gps.conf> <out-gps.conf>

case "${1:-}" in
  -h|--help)
    cat <<EOF
Usage: $0 <in-vendor-gps.conf> <out-gps.conf>

Patches stock Samsung Android 11 /vendor/etc/gps.conf for standalone offline
GNSS under Halium 11 (Ubuntu Touch 24.04) without SUPL/NFW Android dependencies.

Arguments:
  in-vendor-gps.conf  Path to stock /vendor/etc/gps.conf pulled from the phone.
  out-gps.conf        Output path for the patched gps.conf.

Options:
  -h, --help          Show this help message and exit.

When to use:
  - Normally invoked automatically by install-a70-halium11.sh.
  - Run manually when building build-halium11/gps.conf.patched for a custom rootfs.
EOF
    exit 0
    ;;
esac

if [ "$#" -ne 2 ]; then
  echo "Usage: $0 <in-vendor-gps.conf> <out-gps.conf>" >&2
  exit 1
fi

IN="$1"
OUT="$2"

sed \
  -e 's/^SUPL_MODE=.*/SUPL_MODE=0/' \
  -e 's/^INTERMEDIATE_POS=.*/INTERMEDIATE_POS=1/' \
  -e 's/^PROXY_APP_PACKAGE_NAME.*/# PROXY_APP_PACKAGE_NAME disabled for Halium/' \
  "$IN" > "$OUT"

printf "\n# Halium standalone GNSS\nGPS_LOCK = NONE\n" >> "$OUT"
echo "Wrote standalone GNSS config -> $OUT"
