#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MUPDF_ROOT="${MEOWO_MUPDF_ROOT:-$ROOT/.tools/mupdf/mupdf-1.26.3-source}"
if [ ! -d "$MUPDF_ROOT" ]; then
  echo "MuPDF root not found at $MUPDF_ROOT; run scripts/build_mupdf.sh or set MEOWO_MUPDF_ROOT." >&2
  exit 1
fi
cmake -S "$ROOT/packages/meowo_core/native" \
  -B "$ROOT/packages/meowo_core/native/build" -G Ninja \
  -DCMAKE_BUILD_TYPE="${1:-Debug}" \
  -DMEOWO_MUPDF_ROOT="$MUPDF_ROOT"
cmake --build "$ROOT/packages/meowo_core/native/build" -j "${JOBS:-2}"
