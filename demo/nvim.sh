#!/bin/sh
# Start the demo's editor: `demo/nvim.sh <file>`, typed by the tapes. It has the config demo/init.lua
# and XDG directories of its own in .tests/demo/, so the user's Neovim config, data and state are
# neither read nor changed. They are set here, for Neovim only: VHS's browser finds the font through
# the user's.
# $RUBRIC_DEMO_NVIM is the Neovim binary (demo/render.sh sets it).
set -eu

demo=$(cd "$(dirname "$0")" && pwd)
home=$(dirname "$demo")/.tests/demo

export XDG_CONFIG_HOME="$home/xdg/config"
export XDG_DATA_HOME="$home/xdg/data"
export XDG_STATE_HOME="$home/xdg/state"
export XDG_CACHE_HOME="$home/xdg/cache"
# The system-wide configs and plugins too: directories that do not exist.
export XDG_CONFIG_DIRS="$home/xdg/none"
export XDG_DATA_DIRS="$home/xdg/none"
unset NVIM_APPNAME NVIM_LOG_FILE
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"

# -n, -i NONE: no swap file, no shada, so each take starts the same.
exec "${RUBRIC_DEMO_NVIM:-nvim}" -n -i NONE -u "$demo/init.lua" "$@"
