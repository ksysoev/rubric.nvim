#!/usr/bin/env bash
# Fetch what the specs and the type check need into .tests/, each at the tag pinned here:
#
#   scripts/deps.sh   -- mini.test, which runs the specs, and mermaid-text.lua, which rubric draws
#                        Mermaid diagrams with (its types are read by the type check too)
#
# scripts/test.sh and `mise run typecheck` run it. One that is there at its tag is kept; after a bump
# the new tag is fetched. CI caches both directories, keyed on this file.
set -euo pipefail

MINI_TEST_REF=v0.19.0
MERMAID_TEXT_REF=v0.1.0

cd "$(dirname "$0")/.."

# fetch <name> <url> <tag>: clone <url> at <tag> into .tests/<name>.
fetch() {
  local dir=".tests/$1"
  # --git-dir: in a directory that is no clone, git would answer for the repository around it.
  if [ "$(git --git-dir="$dir/.git" describe --tags --exact-match 2>/dev/null || true)" = "$3" ]; then
    return
  fi
  rm -rf "$dir"
  mkdir -p .tests
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$3" "$2" "$dir"
}

fetch mini.test https://github.com/nvim-mini/mini.test "$MINI_TEST_REF"
fetch mermaid-text.lua https://github.com/ksysoev/mermaid-text.lua "$MERMAID_TEXT_REF"
