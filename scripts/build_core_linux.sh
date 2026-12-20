#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MUPDF_ROOT="${MEOWO_MUPDF_ROOT:-$ROOT/.tools/mupdf/mupdf-1.26.3-source}"
if [ ! -d "$MUPDF_ROOT" ]; then
  echo "MuPDF root not found at $MUPDF_ROOT; run scripts/build_mupdf.sh or set MEOWO_MUPDF_ROOT." >&2
  exit 1
fi
NATIVE_SRC="$ROOT/packages/meowo_core/native"
BUILD_DIR="$NATIVE_SRC/build"
if [ -f "$BUILD_DIR/CMakeCache.txt" ] && ! grep -q "^CMAKE_HOME_DIRECTORY:INTERNAL=$NATIVE_SRC$" "$BUILD_DIR/CMakeCache.txt"; then
  rm -rf "$BUILD_DIR"
fi
cmake -S "$NATIVE_SRC" \
  -B "$BUILD_DIR" -G Ninja \
  -DCMAKE_BUILD_TYPE="${1:-Debug}" \
  -DMEOWO_MUPDF_ROOT="$MUPDF_ROOT"
cmake --build "$BUILD_DIR" -j "${JOBS:-2}"
