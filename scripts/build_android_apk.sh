#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${ANDROID_HOME:-}" ]; then
  if [ -n "${ANDROID_SDK_ROOT:-}" ]; then
    export ANDROID_HOME="$ANDROID_SDK_ROOT"
  elif [ -f "$ROOT/apps/meowo/android/local.properties" ]; then
    export ANDROID_HOME="$(sed -n 's/^sdk.dir=//p' "$ROOT/apps/meowo/android/local.properties" | head -1)"
  fi
fi
if [ -z "${ANDROID_HOME:-}" ]; then
  echo "Set ANDROID_HOME (Android SDK) or configure apps/meowo/android/local.properties." >&2
  exit 1
fi
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
if ! command -v java >/dev/null 2>&1 && [ -z "${JAVA_HOME:-}" ]; then
  echo "Set JAVA_HOME to a JDK 17+ installation (java is not on PATH)." >&2
  exit 1
fi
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
"$ROOT/scripts/build_android_core.sh"
cd "$ROOT/apps/meowo"
"$FLUTTER" build apk --release --target-platform android-arm64
