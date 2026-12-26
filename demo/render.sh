#!/bin/sh
# Render the demo clips from the VHS tapes in demo/ into demo/out/<clip>.gif (mise run demo):
#
#   sh demo/render.sh [<clip>...]   -- the named clips, or every demo/*.tape
#
# Needs vhs (brew install vhs: brings ttyd and ffmpeg), nvim (or the one $RUBRIC_NVIM_BIN names),
# git and the demo's font (mise run demo:font, once). The tapes start the editor with demo/nvim.sh,
# which keeps it apart from the user's own; its plugins are fetched at their pinned commits
# (demo/deps.sh) into .tests/demo/.
# A clip that fails stops the run with a message that names it (on GitHub Actions an error
# annotation too), and leaves no GIF: neither its own nor an older one.
set -eu

cd "$(dirname "$0")/.."
repo=$(pwd)

die() {
  echo "demo: $*" >&2
  [ "${GITHUB_ACTIONS:-}" = true ] && echo "::error title=demo::$*"
  exit 1
}

known=""
for tape in demo/*.tape; do
  known="$known $(basename "$tape" .tape)"
done
[ $# -gt 0 ] || eval "set -- $known"
for clip in "$@"; do
  case "$known " in
  *" $clip "*) ;;
  *) die "unknown clip '$clip' (the clips:$known)" ;;
  esac
done

nvim=${RUBRIC_NVIM_BIN:-nvim}
missing=""
for tool in vhs ttyd ffmpeg git "$nvim"; do
  command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done
[ -z "$missing" ] || die "missing:$missing (vhs, ttyd and ffmpeg: 'brew install vhs')"
sh demo/deps.sh font-check

# The Neovim binary itself: `nvim` may be a shim (mise's) that finds it through the XDG directories
# demo/nvim.sh changes.
mkdir -p .tests/demo
RUBRIC_DEMO_NVIM=$(NVIM_LOG_FILE="$repo/.tests/demo/nvim.log" \
  "$nvim" --clean --headless +'lua io.stdout:write(vim.v.progpath)' +qa)
# An AppImage's binary is gone with its process: start the AppImage itself.
[ -x "$RUBRIC_DEMO_NVIM" ] || RUBRIC_DEMO_NVIM=$(command -v "$nvim")
export RUBRIC_DEMO_NVIM
sh demo/deps.sh plugins "$repo/.tests/demo/pack/demo/opt"

mkdir -p demo/out
for clip in "$@"; do
  rm -f "demo/out/$clip.gif"
done
for clip in "$@"; do
  echo "demo: rendering $clip"
  gif="demo/out/$clip.gif"
  trap 'rm -f "$gif"; exit 130' INT TERM
  status=0
  vhs "demo/$clip.tape" || status=$?
  if [ "$status" -ne 0 ]; then
    rm -f "$gif"
    die "$clip: vhs failed (exit $status)"
  fi
  [ -s "$gif" ] || die "$clip: vhs wrote no $gif (the tape's Output)"
  trap - INT TERM
done
echo "demo: done, see demo/out/"
