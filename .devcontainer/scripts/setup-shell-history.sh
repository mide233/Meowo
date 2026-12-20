#!/usr/bin/env bash
# Persists shell history in the repository across container rebuilds.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

mkdir -p "$REPO_ROOT/.devcontainer"

for shell_name in zsh bash; do
    history_path="$REPO_ROOT/.devcontainer/.${shell_name}_history"
    history_link="$HOME/.${shell_name}_history"

    touch "$history_path"
    rm -f "$history_link"
    ln -s "$history_path" "$history_link"
    printf 'Shell history symlinked: %s -> %s\n' "$history_link" "$history_path"
done
