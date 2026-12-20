#!/usr/bin/env bash
# Installs/aligns the agent CLI inside the container with the host version.
set -eu

manifest_path="/workspaces/Meowo/.devcontainer/.generated/host-tools.manifest"

if [ ! -f "$manifest_path" ]; then
    printf 'Warning: host tools manifest not found at %s\n' "$manifest_path" >&2
    exit 0
fi

if ! command -v npm >/dev/null 2>&1; then
    printf 'Warning: npm is not available in the container, skipping tool bootstrap.\n' >&2
    exit 0
fi

manifest_line=$(grep -m 1 -E '^opencode=' "$manifest_path" 2>/dev/null || true)
version=${manifest_line#*=}

if ! printf '%s' "$version" | grep -Eq '^(v)?[0-9]+([.][0-9]+)*([-.][0-9A-Za-z]+)*$'; then
    printf 'Warning: host opencode version is not parseable (%s), keeping container version.\n' "$version" >&2
    exit 0
fi

version=${version#v}
current=""
if command -v opencode >/dev/null 2>&1; then
    current=$(opencode --version 2>/dev/null | awk '{print $NF}' | sed -E 's/^v//' || true)
fi

if [ "$current" = "$version" ]; then
    printf 'OpenCode already matches host: %s\n' "$version"
    exit 0
fi

printf 'Installing OpenCode %s (container has %s)...\n' "$version" "${current:-none}"
sudo npm install -g "@opencode/cli@$version"
printf 'OpenCode installed: %s\n' "$(opencode --version 2>/dev/null || echo unknown)"
