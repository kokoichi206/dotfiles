#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"

create_symlink() {
    local source="$1"
    local target="$2"

    if [ -L "$target" ]; then
        echo "Symlink already exists: $target"
        return 0
    fi

    if [ -e "$target" ]; then
        echo "Backing up existing: $target"
        mv "$target" "$target.backup"
    fi

    ln -sf "$source" "$target"
    echo "Created symlink: $target -> $source"
}

if ! command -v codex &> /dev/null; then
    echo "Codex CLI not found. Please install it first." >&2
    exit 1
fi

mkdir -p "$CODEX_DIR"
create_symlink "$SCRIPT_DIR/dot_codex/AGENTS.md" "$CODEX_DIR/AGENTS.md"
create_symlink "$SCRIPT_DIR/dot_codex/skills" "$CODEX_DIR/skills"

# 認証情報とマシン固有の設定を残すため、共通設定だけをマージする。
uv run --script "$SCRIPT_DIR/dot_codex/apply_config.py" --target "$CODEX_DIR/config.toml"

"$SCRIPT_DIR/setup-agent-skills.sh" codex

echo "Codex setup complete. Restart Codex to apply the configuration."
