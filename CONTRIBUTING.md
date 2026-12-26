# Contributing to rubric.nvim

## Setup

The tools (StyLua, selene, lua-language-server) are pinned in `mise.toml` and `mise.lock`. Install
[mise](https://mise.jdx.dev), then run once in the repository:

```sh
mise trust && mise install
```

Neovim is not pinned: the tasks use the `nvim` on `PATH`, or the one `$RUBRIC_NVIM_BIN` names. rubric needs Neovim 0.11
or later.

Before committing:

```sh
mise run fmt    # format with StyLua
mise run lint   # StyLua check, selene, and the lua-language-server type check
mise run test   # the specs
```

## Tests

The specs use [mini.test](https://github.com/nvim-mini/mini.test) in headless Neovim. mini.test is not vendored and
is not a dependency of rubric: `scripts/test.sh` clones it into `.tests/` (git-ignored) on the first run.

```sh
mise run test                                # every tests/**/test_*.lua
mise run test tests/test_config.lua          # one spec file (or several)
RUBRIC_NVIM_BIN=/path/to/nvim mise run test  # another Neovim, e.g. 0.11
```

The task exits non-zero when a case fails. Neovim's state directories point into `.tests/xdg/` during a run, so the
specs do not write to your own (rubric's log among them).

### Writing specs

A spec file is `tests/test_<topic>.lua` and returns a mini.test set. Each case runs in a child Neovim, so module state
(the config, registries) starts fresh in every case. `tests/helpers.lua` provides:

- `helpers.new_child()`: a child Neovim (`:h MiniTest-child-neovim`) whose `setup()` restarts it with
  `tests/minit.lua` (rubric on 'runtimepath', its plugin file loaded), a 12x50 screen, and `vim.notify` replaced by a
  recorder.
- `helpers.notifications(child)`: the recorded notifications, `{ msg = ..., level = ... }`, oldest first.
- `helpers.edit(child, path)`: edit a file with Neovim's own Markdown highlighting off (see Screenshots).
- `helpers.expect_screenshot(child)`: compare the child's screen with its reference screenshot.
- `helpers.screen_text(child)`: the text on the child's screen, rows joined with newlines, for cases that run with
  Neovim's own highlighting on (its colors differ between Neovim versions, the text does not).
- `helpers.mark_rows(child, buf?)`: the rows (0-based) that have rubric extmarks; `helpers.marks_on(child, row)`: the
  details of the marks on a row, in placing order.
- `helpers.wait(child, cond, timeout?)`: wait in the child until a Lua condition holds (parsing a large file is
  asynchronous).

```lua
local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

T[":Rubric version"] = function()
  child.cmd("Rubric version")
  eq(helpers.notifications(child), { { msg = "[rubric] version dev", level = vim.log.levels.INFO } })
end

return T
```

Run code in the child with `child.lua(code, args)` and return plain data (tables with string keys rather than lists
with `nil` holes). Specs that need no Neovim state, like `tests/test_tooling.lua`, run in the runner itself.

### Screenshots

A screenshot spec opens a Markdown buffer in the child and compares the screen, text and highlight attributes, with a
reference in `tests/screenshots/`, named after the case (`tests/test_screenshot.lua` is the example). A missing
reference is written on the first run, and the case passes with a note.

After a change that alters the screen on purpose, rewrite the references and review them before committing:

```sh
mise run test:screenshots                           # every spec
mise run test:screenshots tests/test_screenshot.lua # one file
git diff tests/screenshots/
```

The references must hold on every Neovim the tests run on. `helpers.edit()` therefore turns off Neovim's own Markdown
highlighting (tree-sitter on 0.12, the syntax file on 0.11), which differs between versions, so that a reference
shows rubric's highlights only. A reference of a renamed or removed case is not deleted: remove it by hand.

## CI

`.github/workflows/ci.yml` runs on pull requests and on pushes to `main`:

- `lint`: `mise run lint` on Neovim v0.12.6 (Linux).
- `test`: `mise run test` on Neovim v0.11.7 (the minimum) and v0.12.6 (Linux).

The `ci:full` label on a pull request runs the full test matrix instead: v0.11.7, v0.12.6, stable and nightly, on
Linux and macOS. Adding the label starts a run. A nightly failure is reported but does not fail the run.

## The site

The manual on the web, https://ksysoev.github.io/rubric.nvim/, is generated from `doc/rubric.txt`: one page per
numbered section and a start page that lists them. To change the site's text, change the help file.

```sh
mise run site   # builds into .site/ (git-ignored): open .site/index.html
```

`scripts/site.lua` reads and writes, and the modules in `scripts/site/` do the work: `vimdoc.lua` parses the help file,
`tags.lua` resolves the links, `html.lua` writes the pages and `search.lua` the search index. `tests/test_site.lua`
tests them, and builds the real manual.

The build fails, naming the lines, and writes nothing on:

- a `|tag|` or `'option'` that neither the manual nor Neovim's help has. Neovim's tags come from the runtime of the
  Neovim that builds, and link to neovim.io;
- a duplicate tag or anchor;
- a code span not closed on its line: keep the text between two backticks on one line.

A page shows the text without its `|` and backticks, as `:help` does. So pad the columns of a table by what is shown,
not by what is typed.

The `Site` workflow (`.github/workflows/site.yml`) builds the site on pull requests that change the help file, the
generator, the tools' pins or the workflow, and deploys nothing. On pushes to `main` that change them, and on a manual
run on `main`, it also deploys to GitHub Pages. Its actions are pinned by commit SHA and it uses no cache, which a
pull request's run could poison for `main`.

## Tooling internals

### selene's Neovim std

selene checks the `vim` global against a standard library: `vim.yml`, kept by hand, which extends `nvim.yml`.
`nvim.yml` is generated from a running Neovim by `scripts/selene_std.lua` (`mise run std`): do not edit it. Names
the generator misses go in `vim.yml`, each with a comment saying why.

The generated std depends on the Neovim version only, so the script refuses another version than its `PIN`. The
`PIN` equals the Neovim of CI's lint job, and `tests/test_tooling.lua` checks that they, and the default test matrix,
agree. To bump the pinned Neovim:

1. Change `PIN` in `scripts/selene_std.lua`, the lint job's `version` in `.github/workflows/ci.yml`, the build job's in
   `.github/workflows/site.yml`, and the matching entry of the test matrix (both the default and the `ci:full` lists).
2. Run `mise run std` with that Neovim (`RUBRIC_NVIM_BIN` when it is not your `nvim`), then `mise run lint` and fix
   what the new std reports.

### Type check

`mise run typecheck` (part of `mise run lint`) runs lua-language-server over the repository, `tests/` included, at
Hint level with the opt-in diagnostic groups on (`.luarc.json`). `.luarc.json` loads the Neovim runtime from
`$VIMRUNTIME`, which the task takes from the Neovim it uses, so the result follows that Neovim's annotations: CI
checks with v0.12.6. lua-language-server writes its logs to `.luals/` (git-ignored). `.tests/` is not checked, so
mini.test's values are untyped in the specs.

### mini.test

`scripts/test.sh` pins mini.test to a tag (`MINI_TEST_REF`) and clones it only when `.tests/mini.test` is missing.
After a bump, run `rm -rf .tests` to fetch the new tag. CI caches `.tests/mini.test`, keyed on `scripts/test.sh`.
