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

The specs use [mini.test](https://github.com/nvim-mini/mini.test) in headless Neovim, and
[mermaid-text.lua](https://github.com/ksysoev/mermaid-text.lua), the package rubric draws Mermaid diagrams with. Neither
is vendored: `scripts/test.sh` clones them into `.tests/` (git-ignored) on the first run. mini.test is not a dependency
of rubric, mermaid-text.lua is.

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
  `tests/minit.lua` (rubric and mermaid-text.lua on 'runtimepath', rubric's plugin file loaded), a 12x50 screen, and `vim.notify` replaced by a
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

A newer push to a pull request cancels its run. A run on `main` is never cancelled, so every commit pushed to `main`
gets the result a [release](#releasing) needs.

Dependabot (`.github/dependabot.yml`) proposes updates of the workflows' actions weekly, in one pull request, a week
after a version is released.

## Releasing

A tag is a release, and the tag is the only version: no file in the repository holds one (the rockspec is generated,
and `lua/rubric/version.lua` reads the install path). `.github/workflows/release.yml` runs on a pushed `v*` tag.

- **Cut a release**: tag a commit of `main` whose CI ran, and push the tag. CI runs on the last commit of each push to
  `main` only, so tag one of those.

  ```sh
  git tag vX.Y.Z <commit>
  git push origin vX.Y.Z
  ```

  This publishes the rock `rubric.nvim X.Y.Z` to luarocks.org, with
  [luarocks-tag-release](https://github.com/lumen-oss/luarocks-tag-release): `lua/` as its modules, and Neovim's
  runtime directories (`plugin`, `doc`, `queries`). Then it creates a GitHub Release with generated notes.
- **Cut a pre-release**: a tag `vX.Y.Z-<pre>`, such as `v1.2.0-rc.1`, makes a GitHub pre-release only, no rock.
- **The gate** is the job Check, which runs `scripts/release.sh` (tested by `tests/test_release.lua`). Nothing is
  published unless the tag is one of the two forms above (SemVer), its commit is on `main`, and CI succeeded for that
  commit on `main`. While that CI is running, the gate waits, an hour at most. It catches mistakes, not abuse: a tag
  runs the workflow and the script of its own commit, and tags are not protected. To run a check by hand:

  ```sh
  export GH_REPO=ksysoev/rubric.nvim
  sh scripts/release.sh classify vX.Y.Z
  sh scripts/release.sh on-main <commit>
  sh scripts/release.sh ci <full commit SHA>
  ```

- **Re-run a failed release** from the run's page ("Re-run failed jobs") or with `gh run rerun <run-id> --failed`. It
  is safe at any point: a version luarocks.org has and a GitHub Release that exists are skipped. When the gate stopped
  because CI failed for a reason other than the commit, re-run CI first.
- **A published rock cannot be replaced.** Fix a mistake with the next patch version. Don't move the tag.
- **The secret** `LUX_API_KEY`, a luarocks.org API key of the rock's owner, is in the GitHub environment `luarocks`,
  which allows only `v*` tags. Only the job LuaRocks, which uploads the rock, uses that environment.
  The workflow's actions are pinned by commit, but luarocks-tag-release itself calls two actions by version tag
  (`luarocks/gh-actions-lua`, `lumen-oss/gh-actions-lux`): if one of them is compromised, replace the key.
- **The rock's description** is `.github/extra.rockspec`. luarocks.org fills the module's page from the first upload
  only: a later change reaches https://luarocks.org/modules/ksysoev/rubric.nvim by hand, pasted into the module's Edit
  form.
- **Pull requests** that change the workflow, the script, the description or anything the rock ships run the job Rock
  (test mode): it builds the rock as version 0.0.0 and installs it locally, with no upload and no secret. Its step
  "Generate rockspec" prints the rockspec. Lux drops a description it cannot read without failing, so read it there
  after a change.

## The site

The manual on the web, https://ksysoev.github.io/rubric.nvim/, is generated from `doc/rubric.txt`, one page per
numbered section. Its start page, the landing page, is generated from `README.md`. To change the site's text, change
the help file or the README.

```sh
mise run site   # builds into .site/ (git-ignored): open .site/index.html
```

`scripts/site.lua` reads and writes, and the modules in `scripts/site/` do the work: `vimdoc.lua` parses the help file,
`tags.lua` resolves the links, `html.lua` writes the pages and `search.lua` the search index; `readme.lua` parses the
README and `landing.lua` lays out the landing page. `tests/test_site.lua` tests them, and builds the real site.

The build fails, naming the lines, and writes nothing on:

- a `|tag|` or `'option'` that neither the manual nor Neovim's help has. Neovim's tags come from the runtime of the
  Neovim that builds, and link to neovim.io;
- a duplicate tag or anchor;
- a code span not closed on its line: keep the text between two backticks on one line;
- in the README: a link to a page or anchor the site does not have, a missing tagline or hero clip, or something the
  landing page cannot render, such as a table, a block quote or an HTML tag it does not know.

A page shows the text without its `|` and backticks, as `:help` does. So pad the columns of a table by what is shown,
not by what is typed.

The `Site` workflow (`.github/workflows/site.yml`) runs on pull requests that change the help file, the README, the
generator, the plugin's code, the demo, the tools' pins or the workflow. It builds the site, renders the [demo
clips](#demo-clips) and deploys nothing. On pushes to `main` that change them, and on a manual run on `main`, it also
deploys both to GitHub Pages. Its actions are pinned by commit SHA and it uses no cache, which a pull request's run
could poison for `main`.

### The landing page

The landing page shows the README in the README's order: the title, the tagline (the bold line), the introduction, the
hero clip (the first `<img>`) with its caption (the `<sub>` line), a block per `###` feature with the clip of its
`<details>`, and the `##` sections. The buttons, the list of the manual's sections and the footer are its own, in
`scripts/site/landing.lua`; the Install button needs a `## Install` section. A link to the online manual becomes a
relative link, and one to a file of the repository goes to GitHub. Write a bare URL as `<https://...>`.

To leave a part of the README out of it, such as the badges or the pointer to this guide, put it between two comments,
each with a blank line around it:

```markdown
<!-- landing: skip -->

Only on GitHub.

<!-- landing: end -->
```

## Demo clips

The clips are [VHS](https://github.com/charmbracelet/vhs) tapes in `demo/`: a tape types into a real Neovim and records
the screen.

- `hero`: a Markdown page turns from raw text into rendered text, and the cursor walks down through its elements.
- `mermaid`: a flowchart and a sequence diagram drawn in place; the flowchart shows its source under the cursor, a line
  added there adds a node, and `:Rubric mermaid` opens the sequence diagram in a window of its own.
- `lists`: Ctrl-Space toggles a checkbox, then several in a Visual selection; Enter and `o` continue a bullet, a numbered
  and a task item, and the numbers after a new item are updated.
- `tables`: text typed into a cell makes the table uneven and leaving Insert mode aligns it; Tab and Shift-Tab move
  between the cells, and Tab in the last cell adds a row.

```sh
mise run demo        # renders every clip into demo/out/<clip>.gif (git-ignored)
mise run demo hero   # only the clips named
```

It needs, besides Neovim and git:

- `vhs`, `ttyd` and `ffmpeg`: on macOS `brew install vhs` brings all three;
- the font, JetBrainsMono Nerd Font: `mise run demo:font` once. It goes into `~/Library/Fonts` on macOS and
  `$XDG_DATA_HOME/fonts` (by default `~/.local/share/fonts`) on Linux.

A missing one stops the task with its name. The editor of the clips has a config of its own, `demo/init.lua`: this
checkout of rubric with the `nerd` preset, mermaid-text.lua, Tokyo Night, lualine and nvim-web-devicons. `demo/nvim.sh` starts it with its
config, data, state and cache directories in `.tests/demo/`, so a render neither reads nor changes your own Neovim
setup. The plugins' commits and the font's release and checksum are pinned in `demo/deps.sh`.

To change a clip, edit its tape and its document (`demo/hero.tape`, `demo/hero/trail-map.md`), render it and watch the
GIF. To add one, add `demo/<clip>.tape` with `Output demo/out/<clip>.gif` and the settings of `demo/hero.tape`, and a
document in `demo/<clip>/`: the task and the workflow render every tape there is. In a tape:

- After each step, wait for the text it brings to the screen (`Wait+Screen@5s /regex/`), not for a guessed time. A text
  that never appears fails the task, which names the clip and leaves no GIF. So wait for each feature's rendered form
  (its glyph, its frame), which the raw Markdown does not match, or a broken feature gives a wrong clip. Use `Sleep`
  for the viewer's reading time only.
- Let the viewer see which key was pressed: Ctrl-Space, Enter and Tab leave no trace on the screen, so the clip's
  document names them.
- Keep it under 30 seconds and at 1280x720, and the file small: people load it with a page.

The GIFs are not committed. The `Site` workflow renders them with `mise run demo:ci`, which is `mise run demo` with `vhs`
and `ttyd` pinned (Linux only). A pull request has them as the artifact `demo-gifs` of its run: download it and look at
them when your change alters what they show. On `main` they are published with the site, at
`https://ksysoev.github.io/rubric.nvim/demo/<clip>.gif`. When a clip fails to render, nothing is deployed and the site
keeps its last good version. `mise run site` alone does not render them.

## Tooling internals

### selene's Neovim std

selene checks the `vim` global against a standard library: `vim.yml`, kept by hand, which extends `nvim.yml`.
`nvim.yml` is generated from a running Neovim by `scripts/selene_std.lua` (`mise run std`): do not edit it. Names
the generator misses go in `vim.yml`, each with a comment saying why.

The generated std depends on the Neovim version only, so the script refuses another version than its `PIN`. The
`PIN` equals the Neovim of CI's lint job, and `tests/test_tooling.lua` checks that they, and the default test matrix,
agree. To bump the pinned Neovim:

1. Change `PIN` in `scripts/selene_std.lua`, the lint job's `version` in `.github/workflows/ci.yml`, the render and
   build jobs' in `.github/workflows/site.yml`, and the matching entry of the test matrix (both the default and the `ci:full` lists).
2. Run `mise run std` with that Neovim (`RUBRIC_NVIM_BIN` when it is not your `nvim`), then `mise run lint` and fix
   what the new std reports.

### Type check

`mise run typecheck` (part of `mise run lint`) runs lua-language-server over the repository, `tests/` included, at
Hint level with the opt-in diagnostic groups on (`.luarc.json`). `.luarc.json` loads the Neovim runtime from
`$VIMRUNTIME`, which the task takes from the Neovim it uses, so the result follows that Neovim's annotations: CI
checks with v0.12.6. lua-language-server writes its logs to `.luals/` (git-ignored). `.tests/` is not checked, so
mini.test's values are untyped in the specs. The types of mermaid-text.lua are read from there, as a library: the task
fetches it first.

### mini.test and mermaid-text.lua

`scripts/deps.sh` pins both to a tag (`MINI_TEST_REF`, `MERMAID_TEXT_REF`) and clones each into `.tests/` when it is not
there at that tag, so after a bump the next run fetches the new one. CI caches them, keyed on that script.

### The dependency on mermaid-text.lua

Users get the package with rubric through `lazy.lua` in the root, which lazy.nvim reads, and through the rock's
`dependencies` in `.github/workflows/release.yml` (both jobs). `tests/test_tooling.lua` checks that they ask for the same
version. There is no upper limit, so a new minor version of the package, which may break its API before 1.0.0, reaches
rubric's users at once: run the specs with it before it is released. When rubric needs a newer version, raise it in both
places, in the requirements and the `vim.pack` snippets of the README and the manual, and in the pins of
`scripts/deps.sh` and `demo/deps.sh`.
