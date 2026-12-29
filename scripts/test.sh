#!/usr/bin/env bash
# Run the mini.test specs in headless Neovim (mise run test [file...]).
#
#   scripts/test.sh                          -- every tests/**/test_*.lua
#   scripts/test.sh tests/test_config.lua    -- only the given spec files
#
# mini.test and mermaid-text.lua are fetched into .tests/ on the first run, at the tags
# scripts/deps.sh pins. $RUBRIC_NVIM_BIN selects the Neovim (default: `nvim` on PATH); each spec's
# child Neovim runs the same binary. RUBRIC_UPDATE_SCREENSHOTS=1 rewrites the
# reference screenshots (mise run test:screenshots). Exits non-zero when a spec fails.
set -euo pipefail

NVIM_BIN=${RUBRIC_NVIM_BIN:-nvim}

cd "$(dirname "$0")/.."

scripts/deps.sh

files=""
for file in "$@"; do
  if [ ! -f "$file" ]; then
    echo "test: no such spec file: $file" >&2
    exit 2
  fi
  files="$files$file"$'\n'
done
export RUBRIC_TEST_FILES="$files"

# Keep Neovim's state (rubric's log among it) out of the user's directories.
export XDG_STATE_HOME="$PWD/.tests/xdg/state"
export XDG_DATA_HOME="$PWD/.tests/xdg/data"
export XDG_CACHE_HOME="$PWD/.tests/xdg/cache"
# Neovim creates stdpath("log") only when its parent exists: create them, so the log is written.
mkdir -p "$XDG_STATE_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME"

exec "$NVIM_BIN" --headless --clean -u tests/minit.lua -c "luafile tests/run.lua"
