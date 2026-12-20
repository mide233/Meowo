#!/usr/bin/env bash
# Runs inside the container after creation: creates runtime dirs, copies the
# host gitconfig to a writable path, and prints a capability report.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

mkdir -p \
    "$HOME/.config" \
    "$HOME/.local/share" \
    "$HOME/.local/state" \
    "$HOME/.cache"
mkdir -p /tmp/runtime-ubuntu
chmod 700 /tmp/runtime-ubuntu

# The host gitconfig is mounted read-only at ~/.gitconfig.host. Copy it to a
# writable ~/.gitconfig so the Dev Containers CLI can add its credential helper
# (writing directly to the read-only bind mount fails with EBUSY).
if [ -f "$HOME/.gitconfig.host" ]; then
    cp -f "$HOME/.gitconfig.host" "$HOME/.gitconfig"
fi

first_line() {
    head -1 2>/dev/null || true
}

android_local_props="$REPO_ROOT/apps/meowo/android/local.properties"
android_local_props_state="missing"
if [ -f "$android_local_props" ]; then
    if grep -q '^flutter.sdk=/opt/flutter$' "$android_local_props" 2>/dev/null; then
        android_local_props_state="container paths"
    else
        android_local_props_state="host paths (run generate-local-override.sh before starting)"
    fi
fi

mupdf_root="${MEOWO_MUPDF_ROOT:-}"
mupdf_state="missing"
if [ -n "$mupdf_root" ] && \
    [ -f "$mupdf_root/build/release/libmupdf.a" ] && \
    [ -f "$mupdf_root/build/release/libmupdf-third.a" ] && \
    [ -f "$mupdf_root/build/android/obj/local/arm64-v8a/libmupdf_core.a" ]; then
    mupdf_state="linux + android arm64 libs ready"
fi

android_state="missing"
if [ -n "${ANDROID_HOME:-}" ] && [ -x "$ANDROID_HOME/platform-tools/adb" ]; then
    android_state="sdk=$ANDROID_HOME"
fi

ndk_state="missing"
if [ -n "${ANDROID_NDK_HOME:-}" ] && [ -x "$ANDROID_NDK_HOME/ndk-build" ]; then
    ndk_state="ndk-build ready ($ANDROID_NDK_HOME)"
fi

printf '\n=== Meowo container capability report ===\n'
printf 'workspace:    %s\n' "$REPO_ROOT"
printf 'user:         %s (%s)\n' "$(id -un 2>/dev/null || echo unknown)" "$(id -u 2>/dev/null || echo '?')"
printf 'zsh:          %s\n' "$(zsh --version 2>/dev/null | first_line || echo missing)"
printf 'oh-my-zsh:    %s\n' "$(test -d "$HOME/.oh-my-zsh" && echo 'installed (theme=af-magic)' || echo missing)"
printf 'flutter:      %s\n' "$("${FLUTTER:-flutter}" --version 2>/dev/null | first_line || echo missing)"
printf 'dart:         %s\n' "$(dart --version 2>&1 | first_line || echo missing)"
printf 'cmake:        %s\n' "$(cmake --version 2>/dev/null | first_line || echo missing)"
printf 'ninja:        %s\n' "$(ninja --version 2>/dev/null || echo missing)"
printf 'gcc/g++:      %s\n' "$(g++ --version 2>/dev/null | first_line || echo missing)"
printf 'clang:        %s\n' "$(clang --version 2>/dev/null | first_line || echo missing)"
printf 'java:         %s\n' "$(java -version 2>&1 | first_line || echo missing)"
printf 'python:       %s\n' "$(python --version 2>&1 | first_line || echo missing)"
printf 'git:          %s\n' "$(git --version 2>/dev/null || echo missing)"
printf 'node:         %s\n' "$(node --version 2>/dev/null || echo missing)"
printf 'npm:          %s\n' "$(npm --version 2>/dev/null || echo missing)"
printf 'opencode:     %s\n' "$(opencode --version 2>/dev/null || echo missing)"
printf 'android sdk:  %s\n' "$android_state"
printf 'android ndk:  %s\n' "$ndk_state"
printf 'adb:          %s\n' "$(adb version 2>/dev/null | first_line || echo missing)"
printf 'mupdf:        %s\n' "$mupdf_state"
printf 'android local.properties: %s\n' "$android_local_props_state"

printf 'X11:          '
if DISPLAY="${DISPLAY:-:0}" xdpyinfo >/dev/null 2>&1; then
    echo "ok (DISPLAY=${DISPLAY:-:0})"
else
    echo "not reachable (DISPLAY=${DISPLAY:-:0}); use xvfb-run for headless GUI runs"
fi
printf '==========================================\n\n'
