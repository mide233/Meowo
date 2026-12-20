#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ANDROID_SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [ -z "$ANDROID_SDK" ] && [ -f "$ROOT/apps/meowo/android/local.properties" ]; then
  ANDROID_SDK="$(sed -n 's/^sdk.dir=//p' "$ROOT/apps/meowo/android/local.properties" | head -1 | tr -d '\r')"
fi
if [ -z "$ANDROID_SDK" ]; then
  echo "ANDROID_HOME (or sdk.dir in apps/meowo/android/local.properties) is required." >&2
  exit 1
fi
NDK="${ANDROID_NDK_HOME:-$ANDROID_SDK/ndk/28.2.13676358}"
if [ ! -d "$NDK" ] || [ ! -x "$NDK/ndk-build" ]; then
  echo "Android NDK not found at $NDK; set ANDROID_NDK_HOME." >&2
  exit 1
fi
MUPDF_ROOT="${MEOWO_MUPDF_ROOT:-$ROOT/.tools/mupdf/mupdf-1.26.3-source}"
if [ ! -d "$MUPDF_ROOT" ]; then
  echo "MuPDF root not found at $MUPDF_ROOT; run scripts/build_mupdf.sh or set MEOWO_MUPDF_ROOT." >&2
  exit 1
fi
NATIVE_SRC="$ROOT/packages/meowo_core/native"
BUILD_DIR="$NATIVE_SRC/build-android"
if [ -f "$BUILD_DIR/CMakeCache.txt" ] && ! grep -q "^CMAKE_HOME_DIRECTORY:INTERNAL=$NATIVE_SRC$" "$BUILD_DIR/CMakeCache.txt"; then
  rm -rf "$BUILD_DIR"
fi
cmake -S "$NATIVE_SRC" \
  -B "$BUILD_DIR" -G Ninja \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-31 \
  -DCMAKE_BUILD_TYPE=Release \
  -DMEOWO_MUPDF_ROOT="$MUPDF_ROOT"
cmake --build "$BUILD_DIR" -j "${JOBS:-2}"

# NDK r25+ prebuilt host tag: linux-x86_64, linux-aarch64, darwin-x86_64, ...
HOST_OS="$(uname -s)"
HOST_ARCH="$(uname -m)"
NDK_HOST_TAG=""
case "$HOST_OS:$HOST_ARCH" in
  Linux:x86_64|Linux:amd64) NDK_HOST_TAG="linux-x86_64" ;;
  Linux:aarch64|Linux:arm64) NDK_HOST_TAG="linux-aarch64" ;;
  Darwin:x86_64) NDK_HOST_TAG="darwin-x86_64" ;;
  Darwin:arm64) NDK_HOST_TAG="darwin-arm64" ;;
esac
if [ -n "$NDK_HOST_TAG" ] && [ -x "$NDK/toolchains/llvm/prebuilt/$NDK_HOST_TAG/bin/llvm-strip" ]; then
  STRIP="$NDK/toolchains/llvm/prebuilt/$NDK_HOST_TAG/bin/llvm-strip"
else
  STRIP="$(find "$NDK/toolchains/llvm/prebuilt" -maxdepth 3 -type f -name llvm-strip 2>/dev/null | head -1 || true)"
fi
if [ -z "$STRIP" ] || [ ! -x "$STRIP" ]; then
  echo "llvm-strip not found under $NDK/toolchains/llvm/prebuilt; check the NDK installation." >&2
  exit 1
fi
"$STRIP" --strip-unneeded "$ROOT/packages/meowo_core/native/build-android/libmeowo_core.so"
mkdir -p "$ROOT/apps/meowo/android/app/src/main/jniLibs/arm64-v8a"
cp "$ROOT/packages/meowo_core/native/build-android/libmeowo_core.so" \
   "$ROOT/apps/meowo/android/app/src/main/jniLibs/arm64-v8a/"
