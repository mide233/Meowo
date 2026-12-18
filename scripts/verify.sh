#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/test_all.sh"
if [ "${1:-}" = "--bench" ]; then
  "$ROOT/scripts/bench.sh"
fi
