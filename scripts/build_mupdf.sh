#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MUPDF_VERSION="1.26.3"
MUPDF_DIR="${MEOWO_MUPDF_ROOT:-$ROOT/.tools/mupdf/mupdf-$MUPDF_VERSION-source}"
SKIP_ANDROID=0

usage() {
  cat >&2 <<'EOF'
Usage: scripts/build_mupdf.sh [--skip-android]
Builds MuPDF 1.26.3 for Linux and Android arm64 (requires Android SDK/NDK unless
--skip-android is given). Set MEOWO_MUPDF_ROOT to use a custom source directory.
EOF
}
while [ "$#" -gt 0 ]; do
  case "$1" in
    --skip-android) SKIP_ANDROID=1 ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage
      exit 2
      ;;
  esac
  shift
done

ANDROID_SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [ -z "$ANDROID_SDK" ] && [ -f "$ROOT/apps/meowo/android/local.properties" ]; then
  ANDROID_SDK="$(sed -n 's/^sdk.dir=//p' "$ROOT/apps/meowo/android/local.properties" | head -1 | tr -d '\r')"
fi
NDK="${ANDROID_NDK_HOME:-${ANDROID_SDK:+$ANDROID_SDK/ndk/28.2.13676358}}"
if [ "$SKIP_ANDROID" -eq 0 ]; then
  if [ -z "$NDK" ] || [ ! -d "$NDK" ] || [ ! -x "$NDK/ndk-build" ]; then
    echo "Android NDK not found (looked for ${NDK:-<unset>}); set ANDROID_NDK_HOME/ANDROID_HOME or pass --skip-android." >&2
    exit 1
  fi
fi

if [ ! -f "$MUPDF_DIR/Makefile" ]; then
  CACHE_DIR="${MEOWO_MUPDF_CACHE_DIR:-${TMPDIR:-/tmp}/meowo-mupdf}"
  ARCHIVE="${MEOWO_MUPDF_ARCHIVE:-$CACHE_DIR/mupdf-$MUPDF_VERSION-source.tar.gz}"
  mkdir -p "$(dirname "$ARCHIVE")"
  PART=""
  EXTRACT_TMP=""
  cleanup() {
    if [ -n "${PART:-}" ]; then rm -f "$PART"; fi
    if [ -n "${EXTRACT_TMP:-}" ]; then rm -rf "$EXTRACT_TMP"; fi
  }
  trap cleanup EXIT

  archive_valid() {
    tar -tzf "$1" >/dev/null 2>&1
  }
  if [ ! -s "$ARCHIVE" ] || ! archive_valid "$ARCHIVE"; then
    echo "Downloading MuPDF $MUPDF_VERSION source..."
    PART="$(mktemp "${ARCHIVE}.part.XXXXXX")"
    curl -fL --retry 3 --connect-timeout 30 -o "$PART" \
      "https://mupdf.com/downloads/archive/mupdf-$MUPDF_VERSION-source.tar.gz"
    if ! archive_valid "$PART"; then
      echo "Downloaded MuPDF archive failed integrity check: $PART" >&2
      exit 1
    fi
    if [ -n "${MEOWO_MUPDF_SHA256:-}" ]; then
      ACTUAL_SHA="$(sha256sum "$PART" | awk '{print $1}')"
      if [ "$ACTUAL_SHA" != "$MEOWO_MUPDF_SHA256" ]; then
        echo "MuPDF archive SHA256 mismatch: got $ACTUAL_SHA, expected $MEOWO_MUPDF_SHA256" >&2
        exit 1
      fi
    fi
    mv -f "$PART" "$ARCHIVE"
    PART=""
  fi

  mkdir -p "$(dirname "$MUPDF_DIR")"
  if [ -e "$MUPDF_DIR" ] && [ ! -f "$MUPDF_DIR/Makefile" ]; then
    echo "$MUPDF_DIR exists but does not look like a MuPDF source tree (missing Makefile)." >&2
    exit 1
  fi
  EXTRACT_TMP="$(mktemp -d "$(dirname "$MUPDF_DIR")/.mupdf-extract.XXXXXX")"
  tar -xzf "$ARCHIVE" -C "$EXTRACT_TMP" --strip-components=1
  if [ ! -f "$EXTRACT_TMP/Makefile" ]; then
    echo "Unexpected MuPDF archive layout: Makefile not found after extraction." >&2
    exit 1
  fi
  if [ ! -e "$MUPDF_DIR" ]; then
    mv "$EXTRACT_TMP" "$MUPDF_DIR"
    EXTRACT_TMP=""
  else
    echo "$MUPDF_DIR was created concurrently; using existing directory."
  fi
fi

cd "$MUPDF_DIR"
# `make generate` is idempotent and produces generated/resources/fonts plus ICC
# headers. Running it unconditionally avoids partially-extracted trees skipping
# generation just because one directory already exists.
make generate

# Keep PDF, EPUB, and SVG (used by embedded EPUB SVGs) while trimming unused
# document handlers, MuJS, Office/DOCX/ODT/OCR writers, and multi-10MB bundled
# Noto/CJK/SIL fallback fonts (resolved dynamically via mupdf_sysfont.cpp).
MUPDF_TRIM_CFLAGS="-ffunction-sections -fdata-sections \
  -DTOFU_NOTO -DTOFU_CJK -DTOFU_SIL \
  -DFZ_ENABLE_XPS=0 -DFZ_ENABLE_CBZ=0 -DFZ_ENABLE_IMG=0 -DFZ_ENABLE_HTML=0 \
  -DFZ_ENABLE_FB2=0 -DFZ_ENABLE_MOBI=0 -DFZ_ENABLE_OFFICE=0 -DFZ_ENABLE_TXT=0 \
  -DFZ_ENABLE_DOCX_OUTPUT=0 -DFZ_ENABLE_ODT_OUTPUT=0 -DFZ_ENABLE_OCR_OUTPUT=0 \
  -DFZ_ENABLE_JS=0 -DFZ_ENABLE_BARCODE=0"
MUPDF_TRIM_CXXFLAGS="-ffunction-sections -fdata-sections"

if [ "$SKIP_ANDROID" -eq 0 ]; then
  "$NDK/ndk-build" -j "${JOBS:-4}" \
    APP_BUILD_SCRIPT=platform/java/Android.mk \
    APP_PROJECT_PATH="$MUPDF_DIR/build/android" \
    APP_PLATFORM=android-31 APP_OPTIM=release APP_ABI=arm64-v8a \
    MUPDF_EXTRA_CFLAGS="$MUPDF_TRIM_CFLAGS" \
    MUPDF_EXTRA_CPPFLAGS="$MUPDF_TRIM_CXXFLAGS" \
    APP_MODULES="mupdf_core \
      mupdf_thirdparty_freetype mupdf_thirdparty_gumbo \
      mupdf_thirdparty_harfbuzz mupdf_thirdparty_jbig2dec \
      mupdf_thirdparty_lcms2 mupdf_thirdparty_libjpeg \
      mupdf_thirdparty_openjpeg mupdf_thirdparty_brotli"
fi
make -j "${JOBS:-4}" build=release mujs=no extract=no xps=no \
  XCFLAGS="-fPIC $MUPDF_TRIM_CFLAGS" \
  XCXXFLAGS="-fPIC $MUPDF_TRIM_CXXFLAGS" \
  libs
echo "MuPDF ready at $MUPDF_DIR"
