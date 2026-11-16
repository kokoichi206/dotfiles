#!/bin/bash
set -euo pipefail

if [ "$#" -eq 0 ]; then
    set -- codex claude-code
fi

npx --yes modern-web-guidance@latest install --global --agent "$@" --yes
