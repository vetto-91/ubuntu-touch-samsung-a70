#!/bin/bash
set -euo pipefail

# Builds build-halium11/audio.hidl_compat_v3.default.so from
# scripts/audio-hidl-compat-v3.c (Android Bionic aarch64 shared library).
#
# Upgrades Halium 11 GSI's audio.hidl_compat.default.so from API v2.0 to v3.0
# by wiring create_audio_patch / release_audio_patch to DeviceHalInterface,
# enabling 3.5 mm headphones and earpiece routing on Samsung Android 11 Audio HAL 6.0.

case "${1:-}" in
  -h|--help)
    cat <<EOF
Usage: $0 [OUT_DIR]

Cross-compiles scripts/audio-hidl-compat-v3.c into
<OUT_DIR>/audio.hidl_compat_v3.default.so (Android Bionic aarch64 .so).

Arguments:
  OUT_DIR     Output directory (default: build-halium11).

Options:
  -h, --help  Show this help message and exit.

When to use:
  - Normally invoked automatically by install-a70-halium11.sh before building rootfs.img.
  - Run manually if you modify scripts/audio-hidl-compat-v3.c.
EOF
    exit 0
    ;;
esac

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$REPO_ROOT/build-halium11}"
OUT_SO="$OUT_DIR/audio.hidl_compat_v3.default.so"
SRC="$REPO_ROOT/scripts/audio-hidl-compat-v3.c"

mkdir -p "$OUT_DIR"

CLANG="$REPO_ROOT/build-halium11/toolchain/clang-r383902/bin/clang"
LD_BIN="$REPO_ROOT/build-halium11/toolchain/gcc64/bin/aarch64-linux-android-ld"

build_with_local_toolchain() {
  local tmpdir
  tmpdir="$(mktemp -d)"
  trap 'rm -rf "$tmpdir"' RETURN

  cat > "$tmpdir/libdl.map" <<'EOF'
LIBC { global: dlopen; dlsym; local: *; };
EOF
  cat > "$tmpdir/liblog.map" <<'EOF'
LIBLOG { global: __android_log_print; local: *; };
EOF
  echo 'void dlopen(void){} void dlsym(void){}' | \
    "$CLANG" --target=aarch64-linux-android30 -x c - -c -fPIC -o "$tmpdir/dl.o"
  "$LD_BIN" -shared -soname libdl.so --version-script="$tmpdir/libdl.map" \
    "$tmpdir/dl.o" -o "$tmpdir/libdl.so"

  echo 'int __android_log_print(int p, const char *t, const char *f, ...){return 0;}' | \
    "$CLANG" --target=aarch64-linux-android30 -x c - -c -fPIC -o "$tmpdir/log.o"
  "$LD_BIN" -shared -soname liblog.so --version-script="$tmpdir/liblog.map" \
    "$tmpdir/log.o" -o "$tmpdir/liblog.so"

  "$CLANG" --target=aarch64-linux-android30 -c -O2 -ffreestanding -fPIC -fno-stack-protector \
    "$SRC" -o "$tmpdir/v3.o"
  "$LD_BIN" -shared -soname audio.primary.default.so -z max-page-size=4096 \
    "$tmpdir/v3.o" "$tmpdir/libdl.so" "$tmpdir/liblog.so" \
    -o "$OUT_SO"
}

if [ -x "$CLANG" ] && [ -x "$LD_BIN" ]; then
  echo ">>> Building audio.hidl_compat_v3.default.so with local Android toolchain..."
  build_with_local_toolchain
else
  echo ">>> Building audio.hidl_compat_v3.default.so in Docker (ubuntu:24.04)..."
  docker run --rm \
    -v "$REPO_ROOT:/work" \
    -v "$OUT_DIR:/out" \
    ubuntu:24.04 \
    bash -euo pipefail -c '
      export DEBIAN_FRONTEND=noninteractive
      apt-get update -qq
      apt-get install -y -qq --no-install-recommends gcc-aarch64-linux-gnu
      TMP="$(mktemp -d)"
      printf "LIBC { global: dlopen; dlsym; local: *; };\n" > "$TMP/libdl.map"
      printf "LIBLOG { global: __android_log_print; local: *; };\n" > "$TMP/liblog.map"
      echo "void dlopen(void){} void dlsym(void){}" | aarch64-linux-gnu-gcc -x c - -shared -fPIC -nostdlib -Wl,-soname,libdl.so -Wl,--version-script="$TMP/libdl.map" -o "$TMP/libdl.so"
      echo "int __android_log_print(int p, const char *t, const char *f, ...){return 0;}" | aarch64-linux-gnu-gcc -x c - -shared -fPIC -nostdlib -Wl,-soname,liblog.so -Wl,--version-script="$TMP/liblog.map" -o "$TMP/liblog.so"
      aarch64-linux-gnu-gcc -O2 -ffreestanding -shared -fPIC -nostdlib -fno-stack-protector \
        /work/scripts/audio-hidl-compat-v3.c "$TMP/libdl.so" "$TMP/liblog.so" \
        -Wl,-soname,audio.primary.default.so -Wl,-z,max-page-size=4096 -Wl,--no-as-needed \
        -o /out/audio.hidl_compat_v3.default.so
    '
fi

chmod 0755 "$OUT_SO"
ls -lh "$OUT_SO"
