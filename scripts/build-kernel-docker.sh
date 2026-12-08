#!/bin/bash
set -euo pipefail

# Reproducible Docker build for the patched Galaxy A70 (a70q) Halium 9 kernel
# targeting Ubuntu Touch 24.04 (Noble).
#
# Usage:
#   ./scripts/build-kernel-docker.sh

case "${1:-}" in
  -h|--help)
    cat <<EOF
Usage: $0

LEGACY (Halium 9) reproducible Docker build for the Galaxy A70 (a70q) Halium 9
kernel targeting Ubuntu Touch 24.04.

Options:
  -h, --help  Show this help message and exit.

When to use:
  - ONLY for legacy Halium 9 builds.
  - For Halium 11 (recommended), use: ./scripts/build-kernel-halium11-docker.sh
EOF
    exit 0
    ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KERNEL_DIR="$REPO_ROOT/repos/android_kernel_samsung_a70q"
PATCH_FILE="$REPO_ROOT/patches/kernel/0001-a70q-ubuntu-touch-24.04-fixes.patch"

mkdir -p "$REPO_ROOT/repos" "$REPO_ROOT/build-24.04"

if [ ! -d "$KERNEL_DIR" ]; then
  echo ">>> Cloning ubports-a70q/android_kernel_samsung_a70q..."
  git clone --depth 20 https://github.com/ubports-a70q/android_kernel_samsung_a70q.git "$KERNEL_DIR"
fi

if git -C "$KERNEL_DIR" apply --check "$PATCH_FILE" 2>/dev/null; then
  echo ">>> Applying Ubuntu Touch 24.04 kernel fixes..."
  git -C "$KERNEL_DIR" apply "$PATCH_FILE"
else
  echo ">>> Kernel patch already applied (or workspace modified), continuing..."
fi

docker run --rm \
  -v "$REPO_ROOT:/work" \
  ubuntu:20.04 \
  bash -euo pipefail -c '
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
  bc bison build-essential ca-certificates curl flex kmod \
  libelf-dev libssl-dev libtinfo5 python2 python3 xz-utils
ln -sf /usr/bin/python2 /usr/bin/python

TC="/work/build-24.04/toolchain"
mkdir -p "$TC/gcc64" "$TC/clang-4691093"

if [ ! -x "$TC/gcc64/bin/aarch64-linux-android-gcc" ]; then
  echo ">>> Downloading aarch64-linux-android-4.9 (pie-gsi)..."
  curl -sSL "https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/+archive/pie-gsi.tar.gz" \
    | tar -xz -C "$TC/gcc64"
fi

if [ ! -x "$TC/clang-4691093/bin/clang" ]; then
  echo ">>> Downloading clang-4691093 (pie-gsi)..."
  curl -sSL "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/pie-gsi/clang-4691093.tar.gz" \
    | tar -xz -C "$TC/clang-4691093"
fi

for bin in "$TC/gcc64/bin/aarch64-linux-android-gcc" "$TC/clang-4691093/bin/clang"; do
  if [ -f "$bin" ] && head -n 1 "$bin" 2>/dev/null | grep -q "python"; then
    dir="$(dirname "$bin")"
    base="$(basename "$bin")"
    [ -f "$dir/${base}.real" ] && ln -sf "${base}.real" "$bin"
    [ -f "$dir/real-${base}" ] && ln -sf "real-${base}" "$bin"
  fi
done

export PATH="$TC/clang-4691093/bin:$TC/gcc64/bin:$PATH"
export ARCH=arm64
export SUBARCH=arm64
export CROSS_COMPILE=aarch64-linux-android-
export CLANG_TRIPLE=aarch64-linux-gnu-
export CC=clang

KSRC="/work/repos/android_kernel_samsung_a70q"
KOUT="/work/build-24.04/kernel-out"
mkdir -p "$KOUT"

make -C "$KSRC" O="$KOUT" a70q_halium_defconfig
make -C "$KSRC" O="$KOUT" -j"$(nproc)" \
  CC=clang \
  CLANG_TRIPLE=aarch64-linux-gnu- \
  CROSS_COMPILE=aarch64-linux-android- \
  Image.gz-dtb

ls -lh "$KOUT/arch/arm64/boot/Image.gz-dtb"
'
