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
"$ROOT/scripts/build_core_linux.sh" Debug
ctest --test-dir "$ROOT/packages/meowo_core/native/build" --output-on-failure
cd "$ROOT/apps/meowo"
"$FLUTTER" gen-l10n
"$FLUTTER" analyze
MEOWO_CORE_LIB="$ROOT/packages/meowo_core/native/build/libmeowo_core.so" "$FLUTTER" test
