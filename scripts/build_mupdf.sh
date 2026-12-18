#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MUPDF_VERSION="1.26.3"
MUPDF_DIR="${MEOWO_MUPDF_ROOT:-$ROOT/.tools/mupdf/mupdf-$MUPDF_VERSION-source}"
ANDROID_SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [ -z "$ANDROID_SDK" ] && [ -f "$ROOT/apps/meowo/android/local.properties" ]; then
  ANDROID_SDK="$(sed -n 's/^sdk.dir=//p' "$ROOT/apps/meowo/android/local.properties" | head -1)"
fi
NDK="${ANDROID_NDK_HOME:-${ANDROID_SDK:+$ANDROID_SDK/ndk/28.2.13676358}}"

if [ ! -f "$MUPDF_DIR/Makefile" ]; then
  ARCHIVE="/tmp/opencode/mupdf-$MUPDF_VERSION-source.tar.gz"
  mkdir -p "$(dirname "$ARCHIVE")" "$(dirname "$MUPDF_DIR")"
  if [ ! -s "$ARCHIVE" ]; then
    curl -fL -o "$ARCHIVE" "https://mupdf.com/downloads/archive/mupdf-$MUPDF_VERSION-source.tar.gz"
  fi
  tar -xzf "$ARCHIVE" -C "$(dirname "$MUPDF_DIR")"
fi

cd "$MUPDF_DIR"
if [ ! -d "generated" ] && [ ! -d "resources" ]; then
  make generate
fi
if [ -n "$NDK" ] && [ -d "$NDK" ]; then
  "$NDK/ndk-build" -j "${JOBS:-4}" \
    APP_BUILD_SCRIPT=platform/java/Android.mk \
    APP_PROJECT_PATH="$MUPDF_DIR/build/android" \
    APP_PLATFORM=android-31 APP_OPTIM=release APP_ABI=arm64-v8a \
    APP_MODULES="mupdf_core \
      mupdf_thirdparty_freetype mupdf_thirdparty_gumbo \
      mupdf_thirdparty_harfbuzz mupdf_thirdparty_jbig2dec \
      mupdf_thirdparty_lcms2 mupdf_thirdparty_libjpeg \
      mupdf_thirdparty_mujs mupdf_thirdparty_openjpeg \
      mupdf_thirdparty_extract mupdf_thirdparty_brotli"
else
  echo "Android NDK not found; skipping arm64 MuPDF libraries." >&2
fi
make -j "${JOBS:-4}" build=release XCFLAGS=-fPIC libs
echo "MuPDF ready at $MUPDF_DIR"
