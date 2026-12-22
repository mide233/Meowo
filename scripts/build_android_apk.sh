#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

usage() {
  cat >&2 <<'EOF'
Usage:
  scripts/build_android_apk.sh
  scripts/build_android_apk.sh --verify-only <apk>
EOF
}

VERIFY_ONLY=""
if [ "$#" -gt 0 ]; then
  case "$1" in
    --verify-only)
      if [ "$#" -ne 2 ] || [ -z "${2:-}" ]; then
        usage
        exit 2
      fi
      VERIFY_ONLY="$2"
      shift 2
      ;;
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
fi
if [ "$#" -gt 0 ]; then
  echo "Unexpected extra arguments: $*" >&2
  usage
  exit 2
fi

if [ -z "${ANDROID_HOME:-}" ]; then
  if [ -n "${ANDROID_SDK_ROOT:-}" ]; then
    export ANDROID_HOME="$ANDROID_SDK_ROOT"
  elif [ -f "$ROOT/apps/meowo/android/local.properties" ]; then
    export ANDROID_HOME="$(sed -n 's/^sdk.dir=//p' "$ROOT/apps/meowo/android/local.properties" | head -1 | tr -d '\r')"
  fi
fi
if [ -z "${ANDROID_HOME:-}" ]; then
  echo "Set ANDROID_HOME (Android SDK) or configure apps/meowo/android/local.properties." >&2
  exit 1
fi
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"

verify_apk() {
  local apk="$1"
  if [ ! -f "$apk" ]; then
    echo "APK not found: $apk" >&2
    exit 1
  fi
  if ! command -v unzip >/dev/null 2>&1; then
    echo "unzip is required to statically verify the APK." >&2
    exit 1
  fi
  local aapt
  aapt="$(find "$ANDROID_HOME/build-tools" -type f -name aapt 2>/dev/null | sort -V | tail -1 || true)"
  if [ -z "$aapt" ] || [ ! -x "$aapt" ]; then
    echo "aapt not found under $ANDROID_HOME/build-tools; install Android build-tools." >&2
    exit 1
  fi

  local version_line expected_name expected_code
  version_line="$(sed -n 's/^version:[[:space:]]*//p' "$ROOT/apps/meowo/pubspec.yaml" | head -1 | tr -d '\r')"
  if [[ "$version_line" != *+* ]]; then
    echo "pubspec.yaml version must include a +build number: '$version_line'" >&2
    exit 1
  fi
  expected_name="${version_line%%+*}"
  expected_code="${version_line##*+}"

  local badging
  badging="$("$aapt" dump badging "$apk")"
  if ! grep -Fq "package: name='app.meowo' versionCode='$expected_code' versionName='$expected_name'" <<<"$badging"; then
    echo "APK package/version mismatch; expected app.meowo versionCode=$expected_code versionName=$expected_name" >&2
    echo "$badging" | head -1 >&2
    exit 1
  fi
  if grep -q "native-code:.*\(armeabi\|x86\|mips\)" <<<"$badging"; then
    echo "APK advertises a non-arm64 ABI:" >&2
    grep "native-code:" <<<"$badging" >&2
    exit 1
  fi
  if ! grep -Fq "native-code: 'arm64-v8a'" <<<"$badging"; then
    echo "APK is missing native-code: 'arm64-v8a'." >&2
    grep "native-code:" <<<"$badging" >&2 || true
    exit 1
  fi

  local lib_entries=()
  mapfile -t lib_entries < <(unzip -Z1 "$apk" | grep '^lib/' || true)
  if [ "${#lib_entries[@]}" -eq 0 ]; then
    echo "APK contains no native libraries." >&2
    exit 1
  fi
  local entry
  for entry in "${lib_entries[@]}"; do
    case "$entry" in
      lib/arm64-v8a/*) ;;
      *)
        echo "Unexpected non-arm64 native entry in APK: $entry" >&2
        exit 1
        ;;
    esac
  done

  local so_entries=()
  mapfile -t so_entries < <(printf '%s\n' "${lib_entries[@]}" | sed -n 's#^lib/arm64-v8a/##p' | grep '\.so$' | sort || true)
  local expected_so=$'libapp.so\nlibdartjni.so\nlibflutter.so\nlibmeowo_core.so'
  if [ "$(printf '%s\n' "${so_entries[@]}")" != "$expected_so" ]; then
    echo "APK arm64 native library set mismatch." >&2
    echo "Expected:" >&2
    printf '%s\n' "$expected_so" >&2
    echo "Actual:" >&2
    printf '%s\n' "${so_entries[@]}" >&2
    exit 1
  fi
  echo "Verified APK: $apk (arm64-v8a, $expected_name+$expected_code)"
}

if [ -n "$VERIFY_ONLY" ]; then
  verify_apk "$VERIFY_ONLY"
  exit 0
fi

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
mkdir -p "$ROOT/dist/android-symbols"
cd "$ROOT/apps/meowo"
"$FLUTTER" build apk --release --target-platform android-arm64 \
  --split-debug-info="$ROOT/dist/android-symbols"
verify_apk "$ROOT/apps/meowo/build/app/outputs/flutter-apk/app-release.apk"
