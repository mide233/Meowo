#!/usr/bin/env bash
set -euo pipefail

# Flutter's Linux runner is linked against libmeowo_core.so. When the local
# MuPDF build is shared (instead of the vendored static libraries), the bundle
# must also contain MuPDF's runtime libraries and a launcher that points the
# dynamic loader at the bundle's lib directory.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE="${1:-$ROOT/apps/meowo/build/linux/x64/release/bundle}"
CORE="$BUNDLE/lib/libmeowo_core.so"
if [ ! -f "$CORE" ]; then
  echo "Missing native core in bundle: $CORE" >&2
  exit 1
fi
if ! command -v readelf >/dev/null 2>&1; then
  echo "readelf is required to package the Linux bundle." >&2
  exit 1
fi

mapfile -t RUNPATHS < <(readelf -d "$CORE" 2>/dev/null |
  sed -n 's/.*RUNPATH.*\[\(.*\)\].*/\1/p' | tr ':' '\n')
SEARCH_DIRS=("$BUNDLE/lib")
for dir in "${RUNPATHS[@]}"; do
  [ -n "$dir" ] && [ -d "$dir" ] && SEARCH_DIRS+=("$dir")
done
if [ -n "${LD_LIBRARY_PATH:-}" ]; then
  IFS=':' read -r -a LD_DIRS <<<"$LD_LIBRARY_PATH"
  for dir in "${LD_DIRS[@]}"; do
    [ -n "$dir" ] && [ -d "$dir" ] && SEARCH_DIRS+=("$dir")
  done
fi

copy_dep() {
  local name="$1"
  if [ -e "$BUNDLE/lib/$name" ]; then
    return 0
  fi
  for dir in "${SEARCH_DIRS[@]}"; do
    if [ -e "$dir/$name" ]; then
      cp -Lf "$dir/$name" "$BUNDLE/lib/$name"
      return 0
    fi
  done
  return 1
}

is_system_dep() {
  case "$1" in
    libc.so*|libm.so*|libdl.so*|libpthread.so*|librt.so*|libstdc++.so*|libgcc_s.so*|ld-linux*|linux-vdso*|libsqlite3.so*|libz.so*|liblog.so*)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

# Copy non-system NEEDED libraries recursively from the core and its copied
# dependencies. Missing non-system dependencies fail loudly instead of
# producing a bundle that only crashes at launch.
mapfile -t INITIAL_NEEDED < <(readelf -d "$CORE" 2>/dev/null |
  sed -n 's/.*NEEDED.*\[\(.*\)\].*/\1/p')
declare -a PENDING=("${INITIAL_NEEDED[@]}")
declare -A SEEN=()
while [ "${#PENDING[@]}" -gt 0 ]; do
  name="${PENDING[0]}"
  PENDING=("${PENDING[@]:1}")
  if [ -n "${SEEN[$name]:-}" ]; then
    continue
  fi
  SEEN["$name"]=1
  if is_system_dep "$name"; then
    continue
  fi
  if ! copy_dep "$name"; then
    echo "Missing runtime dependency for libmeowo_core.so: $name" >&2
    exit 1
  fi
  mapfile -t SUB_NEEDED < <(readelf -d "$BUNDLE/lib/$name" 2>/dev/null |
    sed -n 's/.*NEEDED.*\[\(.*\)\].*/\1/p')
  for sub in "${SUB_NEEDED[@]}"; do
    PENDING+=("$sub")
  done
done

if command -v ldd >/dev/null 2>&1; then
  MISSING="$(LD_LIBRARY_PATH="$BUNDLE/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
    ldd "$CORE" 2>&1 | grep 'not found' || true)"
  if [ -n "$MISSING" ]; then
    echo "Unresolved bundle dependencies:" >&2
    echo "$MISSING" >&2
    exit 1
  fi
fi

if [ -f "$BUNDLE/meowo" ] && file "$BUNDLE/meowo" | grep -q 'ELF'; then
  mv -f "$BUNDLE/meowo" "$BUNDLE/meowo.bin"
fi
if [ ! -f "$BUNDLE/meowo.bin" ]; then
  echo "Missing runner executable: $BUNDLE/meowo.bin" >&2
  exit 1
fi
WRAPPER_TMP="$(mktemp "$BUNDLE/.meowo-wrapper.XXXXXX")"
cat >"$WRAPPER_TMP" <<'EOF'
#!/bin/sh
# MEOWO_BUNDLE_WRAPPER
DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
export LD_LIBRARY_PATH="$DIR/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$DIR/meowo.bin" "$@"
EOF
chmod +x "$WRAPPER_TMP"
mv -f "$WRAPPER_TMP" "$BUNDLE/meowo"
