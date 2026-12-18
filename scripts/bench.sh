#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${MEOWO_BENCH_BUILD:-$ROOT/packages/meowo_core/native/build-release}"
cmake -S "$ROOT/packages/meowo_core/native" -B "$BUILD" -G Ninja -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$BUILD" --target meowo_core_bench -j 2 >/dev/null
"$BUILD/meowo_core_bench"
