#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${MEOWO_STRESS_BUILD:-$ROOT/packages/meowo_core/native/build}"
BIN="$BUILD/meowo_stress_large_pdf"
if [ ! -x "$BIN" ]; then
  "$ROOT/scripts/build_core_linux.sh" "${MEOWO_STRESS_BUILD_TYPE:-Debug}" >/dev/null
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
