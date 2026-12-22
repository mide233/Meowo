#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${MEOWO_STRESS_BUILD:-$ROOT/packages/meowo_core/native/build-release}"
BUILD_TYPE="${MEOWO_STRESS_BUILD_TYPE:-Release}"
MUPDF_ROOT="${MEOWO_MUPDF_ROOT:-$ROOT/.tools/mupdf/mupdf-1.26.3-source}"
if [ ! -d "$MUPDF_ROOT" ]; then
  echo "MuPDF root not found at $MUPDF_ROOT; run scripts/build_mupdf.sh or set MEOWO_MUPDF_ROOT." >&2
  exit 1
fi
# Always converge the build directory, including when an older stress binary
# already exists, so source changes are never silently skipped.
NATIVE_SRC="$ROOT/packages/meowo_core/native"
if [ -f "$BUILD/CMakeCache.txt" ] && ! grep -q "^CMAKE_HOME_DIRECTORY:INTERNAL=$NATIVE_SRC$" "$BUILD/CMakeCache.txt"; then
  rm -rf "$BUILD"
fi
cmake -S "$NATIVE_SRC" -B "$BUILD" -G Ninja \
  -DCMAKE_BUILD_TYPE="$BUILD_TYPE" \
  -DMEOWO_MUPDF_ROOT="$MUPDF_ROOT" >/dev/null
cmake --build "$BUILD" --target meowo_stress_large_pdf -j "${JOBS:-2}" >/dev/null
BIN="$BUILD/meowo_stress_large_pdf"
if [ ! -x "$BIN" ]; then
  echo "Stress binary not found after build: $BIN" >&2
  exit 1
fi
WORK="$(mktemp -d "${TMPDIR:-/tmp}/meowo-stress-XXXXXX")"
cleanup() {
  if [ "${KEEP_STRESS_FILES:-0}" = "1" ]; then
    echo "Kept stress files in $WORK"
  else
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT

run_case() {
  local label="$1" padding="$2"
  local pdf="$WORK/$label.pdf"
  local workspace="$WORK/$label-library"
  mkdir -p "$workspace"
  python3 "$ROOT/scripts/gen_padded_pdf.py" "$pdf" "$padding"
  echo "=== $label ==="
  "$BIN" "$pdf" "$workspace"
}

# 120 MiB stays inside the vector threshold, 329 MiB exercises PNG fallback.
run_case "pdf-120mib" $((120 * 1024 * 1024))
run_case "pdf-329mib" $((329 * 1024 * 1024))
