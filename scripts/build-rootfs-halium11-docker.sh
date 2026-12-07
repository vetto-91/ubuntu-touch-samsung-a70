#!/bin/bash
set -euo pipefail

# Cross-platform Docker wrapper for scripts/build-rootfs-halium11.sh.
# Allows building the Ubuntu Touch 24.04-1.x ext4 rootfs.img on Linux, macOS,
# and Windows (via Docker Desktop) without needing host fakeroot/mke2fs.
#
# Usage:
#   ./scripts/build-rootfs-halium11-docker.sh [24.04-1.x]

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RELEASE="${1:-24.04-1.x}"

docker run --rm \
  -v "$REPO_ROOT:/work" \
  -w /work \
  ubuntu:24.04 \
  bash -euo pipefail -c "
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates curl e2fsprogs fakeroot gzip tar
/work/scripts/build-rootfs-halium11.sh '$RELEASE'
"
