#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FLUTTER="${FLUTTER:-}"
if [ -z "$FLUTTER" ]; then
  if [ -x "$ROOT/.tools/flutter/bin/flutter" ]; then
    FLUTTER="$ROOT/.tools/flutter/bin/flutter"
  else
    FLUTTER="$(command -v flutter || true)"
  fi
fi
if [ -z "$FLUTTER" ]; then
  echo "Flutter not found. Set FLUTTER=/path/to/flutter or install Flutter on PATH." >&2
  exit 1
fi
export PATH="$(dirname "$FLUTTER"):$PATH"

MUPDF_ROOT="${MEOWO_MUPDF_ROOT:-$ROOT/.tools/mupdf/mupdf-1.26.3-source}"
if [ ! -d "$MUPDF_ROOT" ]; then
  echo "MuPDF root not found at $MUPDF_ROOT; run scripts/build_mupdf.sh or set MEOWO_MUPDF_ROOT." >&2
  exit 1
fi
# Flutter's Linux CMake project builds the native core in packages/meowo_core/
# native/build. Seed the cache so MEOWO_MUPDF_ROOT is honoured there too.
cmake -S "$ROOT/packages/meowo_core/native" \
  -B "$ROOT/packages/meowo_core/native/build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DMEOWO_MUPDF_ROOT="$MUPDF_ROOT" >/dev/null

cd "$ROOT/apps/meowo"
"$FLUTTER" build linux --release
BUNDLE_CORE="$ROOT/apps/meowo/build/linux/x64/release/bundle/lib/libmeowo_core.so"
if [ -f "$BUNDLE_CORE" ] && command -v strip >/dev/null 2>&1; then
  strip --strip-unneeded "$BUNDLE_CORE"
fi
"$ROOT/scripts/package_linux_bundle.sh"
