#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

usage() {
  cat >&2 <<'EOF'
Usage: scripts/verify.sh [--bench]
EOF
}

RUN_BENCH=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --bench) RUN_BENCH=1 ;;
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

if command -v python3 >/dev/null 2>&1; then
  python3 "$ROOT/scripts/check_android_bridge.py"
else
  echo "python3 is required for scripts/check_android_bridge.py." >&2
  exit 1
fi
"$ROOT/scripts/test_all.sh"
if [ "$RUN_BENCH" -eq 1 ]; then
  "$ROOT/scripts/bench.sh"
fi
