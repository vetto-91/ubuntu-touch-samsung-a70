#!/bin/bash
set -euo pipefail

# Reproducible Docker build for the patched Galaxy A70 (a70q / sm6150) Halium 11 kernel
# (LineageOS/android_kernel_samsung_sm6150, lineage-21, Linux 4.14.190)
# targeting Ubuntu Touch 24.04 (Noble).
#
# Usage:
#   ./scripts/build-kernel-halium11-docker.sh

case "${1:-}" in
  -h|--help)
    cat <<EOF
Usage: $0

Reproducible Docker build (ubuntu:20.04) for the patched Samsung Galaxy A70
(a70q / sm6150) Halium 11 kernel (LineageOS lineage-21, Linux 4.14.190)
targeting Ubuntu Touch 24.04.

Options:
  -h, --help  Show this help message and exit.

Output:
  build-halium11/kernel-out/arch/arm64/boot/Image.gz-dtb

When to use:
  - Normally invoked automatically by install-a70-halium11.sh on first build.
  - Run manually if you modified patches/kernel-halium11/ and want to recompile
    the kernel without re-running the full installer.
EOF
    exit 0
    ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KERNEL_DIR="$REPO_ROOT/build-halium11/kernel-sm6150"
PATCH_DIR="$REPO_ROOT/patches/kernel-halium11"

mkdir -p "$REPO_ROOT/build-halium11"

if [ ! -d "$KERNEL_DIR" ]; then
  echo ">>> Cloning LineageOS/android_kernel_samsung_sm6150 (lineage-21)..."
  git clone --depth 1 -b lineage-21 https://github.com/LineageOS/android_kernel_samsung_sm6150.git "$KERNEL_DIR"
fi

for PATCH_FILE in "$PATCH_DIR"/*.patch; do
  if git -C "$KERNEL_DIR" apply --check "$PATCH_FILE" 2>/dev/null; then
    echo ">>> Applying $(basename "$PATCH_FILE")..."
    git -C "$KERNEL_DIR" apply "$PATCH_FILE"
  else
    echo ">>> $(basename "$PATCH_FILE") already applied (or workspace modified), continuing..."
  fi
done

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

TC="/work/build-halium11/toolchain"
mkdir -p "$TC/gcc64" "$TC/clang-r383902"

if [ ! -x "$TC/gcc64/bin/aarch64-linux-android-gcc" ]; then
  echo ">>> Downloading aarch64-linux-android-4.9 (pie-gsi)..."
  curl -sSL "https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/+archive/pie-gsi.tar.gz" \
    | tar -xz -C "$TC/gcc64"
fi

if [ ! -x "$TC/clang-r383902/bin/clang" ]; then
  echo ">>> Downloading clang-r383902 (android11-gsi)..."
  curl -sSL "https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/android11-gsi/clang-r383902.tar.gz" \
    | tar -xz -C "$TC/clang-r383902"
fi

for bin in "$TC/gcc64/bin/aarch64-linux-android-gcc" "$TC/clang-r383902/bin/clang"; do
  if [ -f "$bin" ] && head -n 1 "$bin" 2>/dev/null | grep -q "python"; then
    dir="$(dirname "$bin")"
    base="$(basename "$bin")"
    [ -f "$dir/${base}.real" ] && ln -sf "${base}.real" "$bin"
    [ -f "$dir/real-${base}" ] && ln -sf "real-${base}" "$bin"
  fi
done

export PATH="$TC/clang-r383902/bin:$TC/gcc64/bin:$PATH"
export ARCH=arm64
export SUBARCH=arm64
export CROSS_COMPILE=aarch64-linux-android-
export CLANG_TRIPLE=aarch64-linux-gnu-
export CC=clang

KSRC="/work/build-halium11/kernel-sm6150"
KOUT="/work/build-halium11/kernel-out"
mkdir -p "$KOUT"

echo ">>> Configuring a70q_defconfig + Halium 11 / Ubuntu 24.04 options..."
make -C "$KSRC" O="$KOUT" a70q_defconfig

"$KSRC/scripts/config" --file "$KOUT/.config" \
  -e SYSVIPC \
  -e NAMESPACES \
  -e UTS_NS \
  -e IPC_NS \
  -e USER_NS \
  -e PID_NS \
  -e NET_NS \
  -e CGROUPS \
  -e CGROUP_PIDS \
  -e CGROUP_DEVICE \
  -e CGROUP_FREEZER \
  -e CGROUP_BPF \
  -e BPF_SYSCALL \
  -e MEMCG \
  -e DEVTMPFS \
  -e DEVTMPFS_MOUNT \
  -e TMPFS_POSIX_ACL \
  -e TMPFS_XATTR \
  -e FANOTIFY \
  -e FANOTIFY_ACCESS_PERMISSIONS \
  -e FHANDLE \
  -e VT \
  -e VT_CONSOLE \
  -e OVERLAY_FS \
  -e SQUASHFS \
  -e ANDROID_BINDERFS \
  -e BT_RFCOMM \
  -e BT_RFCOMM_TTY \
  -e BT_HCIVHCI \
  -e USB_CONFIGFS_RNDIS \
  -e USB_CONFIGFS_ECM \
  -e POSIX_MQUEUE \
  -e CRYPTO_USER_API_HASH \
  -e SECURITY_APPARMOR \
  -e SECURITY_APPARMOR_HASH \
  -e SECURITY_APPARMOR_HASH_DEFAULT \
  -e DEFAULT_SECURITY_APPARMOR \
  -d DEFAULT_SECURITY_SELINUX \
  --set-val SECURITY_APPARMOR_BOOTPARAM_VALUE 1 \
  --set-str DEFAULT_SECURITY "apparmor" \
  --set-str ANDROID_BINDER_DEVICES "binder,hwbinder,vndbinder,anbox-binder,anbox-hwbinder,anbox-vndbinder"

make -C "$KSRC" O="$KOUT" olddefconfig

echo ">>> Building Image.gz-dtb with -j$(nproc)..."
make -C "$KSRC" O="$KOUT" -j"$(nproc)" \
  CC=clang \
  CLANG_TRIPLE=aarch64-linux-gnu- \
  CROSS_COMPILE=aarch64-linux-android- \
  Image.gz-dtb

ls -lh "$KOUT/arch/arm64/boot/Image.gz-dtb"
'
