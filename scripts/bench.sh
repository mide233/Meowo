#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${MEOWO_BENCH_BUILD:-$ROOT/packages/meowo_core/native/build-release}"
MUPDF_ROOT="${MEOWO_MUPDF_ROOT:-$ROOT/.tools/mupdf/mupdf-1.26.3-source}"
if [ ! -d "$MUPDF_ROOT" ]; then
  echo "MuPDF root not found at $MUPDF_ROOT; run scripts/build_mupdf.sh or set MEOWO_MUPDF_ROOT." >&2
  exit 1
fi
NATIVE_SRC="$ROOT/packages/meowo_core/native"
if [ -f "$BUILD/CMakeCache.txt" ] && ! grep -q "^CMAKE_HOME_DIRECTORY:INTERNAL=$NATIVE_SRC$" "$BUILD/CMakeCache.txt"; then
  rm -rf "$BUILD"
fi
cmake -S "$NATIVE_SRC" -B "$BUILD" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DMEOWO_MUPDF_ROOT="$MUPDF_ROOT" >/dev/null
cmake --build "$BUILD" --target meowo_core_bench -j "${JOBS:-2}" >/dev/null
"$BUILD/meowo_core_bench"
