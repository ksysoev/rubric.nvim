# rubric.nvim

<!-- landing: skip -->

[![CI](https://github.com/ksysoev/rubric.nvim/actions/workflows/ci.yml/badge.svg?branch=main&event=push)](https://github.com/ksysoev/rubric.nvim/actions/workflows/ci.yml?query=branch%3Amain)
[![LuaRocks](https://img.shields.io/luarocks/v/ksysoev/rubric.nvim?logo=lua&color=purple)](https://luarocks.org/modules/ksysoev/rubric.nvim)
[![Release](https://img.shields.io/github/v/release/ksysoev/rubric.nvim?sort=semver)](https://github.com/ksysoev/rubric.nvim/releases)
[![Neovim](https://img.shields.io/badge/Neovim-0.11%2B-57A143?logo=neovim&logoColor=white)](https://neovim.io)
[![License: MIT](https://img.shields.io/github/license/ksysoev/rubric.nvim)](LICENSE)

<!-- landing: end -->

**Read and edit Markdown in Neovim, rendered in place: headings, lists, tables, code blocks and Mermaid diagrams.**

<img width="1280" height="720" alt="rubric: a Markdown page turns from raw text into rendered text, with heading icons, checkboxes, a callout, a bordered table, a highlighted code block and a Mermaid flowchart; the cursor moves down through it and each line it is on shows its source" src="https://ksysoev.github.io/rubric.nvim/demo/hero.gif" />

<sub>The clips are rendered on CI and show the `nerd` preset, which needs a Nerd Font. The default preset, `unicode`, needs no special font.</sub>

<!-- landing: skip -->

> **Early development.** Expect breaking changes.

**Documentation:** the manual is online at [ksysoev.github.io/rubric.nvim](https://ksysoev.github.io/rubric.nvim/), and
in Neovim as `:help rubric`.

<!-- landing: end -->

rubric renders Markdown in the buffer you edit, not in a preview beside it. It only draws over the text and never
changes it, and the line under the cursor shows its source. It works as soon as it is installed, without a `setup()`
call.

## Features

### Rendering

Headings, lists, checkboxes, block quotes, tables, code blocks, emphasis, links and images are drawn in place when a
Markdown file opens. Move the cursor onto a line to see and edit its source, and away to render it again.
`:Rubric toggle` switches the buffer between rendered and plain.
[More in the manual](https://ksysoev.github.io/rubric.nvim/rendering.html#rubric-rendering)

### Mermaid diagrams

Diagrams in `mermaid` code blocks are drawn as text, with box-drawing characters: flowcharts, sequence, class, state and
ER diagrams, gantt and pie charts, mindmaps, git graphs and
[every other type of Mermaid](https://ksysoev.github.io/rubric.nvim/mermaid.html#rubric-mermaid-types). The package
[mermaid-text.lua](https://github.com/ksysoev/mermaid-text.lua) draws them, in pure Lua: no external tool and no image
protocol.
With the cursor in the block you see its source, and `:Rubric mermaid` opens the diagram in a window of its own, to
scroll, search and yank. A diagram wider than the window is cut to it, with a scroll bar under it, and `zl`, `zh` and
the mouse scroll it, like a wide table.
[More in the manual](https://ksysoev.github.io/rubric.nvim/mermaid.html#rubric-mermaid)

<details><summary>Watch the demo</summary>

<img width="1280" height="720" alt="rubric: a Mermaid flowchart and a sequence diagram drawn in place; the flowchart shows its source under the cursor, a line added there adds a node, and the sequence diagram opens in a window of its own" src="https://ksysoev.github.io/rubric.nvim/demo/mermaid.gif" />

</details>

### Lists and checkboxes

`<C-Space>` toggles the checkbox of a list item, or of every selected line. Enter, `o` and `O` continue a list or a
block quote with the right marker, and the numbers after a new item are updated. Enter on an empty item ends the list.
[More in the manual](https://ksysoev.github.io/rubric.nvim/editing.html#rubric-checkbox-toggle)

<details><summary>Watch the demo</summary>

<img width="1280" height="720" alt="rubric: Ctrl-Space toggles a checkbox, then several in a selection; Enter and o continue a bullet, a numbered and a task item, and the numbers after the new item are updated" src="https://ksysoev.github.io/rubric.nvim/demo/lists.gif" />

</details>

### Tables

Tables show with borders and aligned columns, however uneven the source is. Leaving Insert mode in a table aligns the
source too. Tab and Shift-Tab move between the cells, and Tab in the last cell adds a row. A table wider than the window
is cut to it, with a scroll bar under it: `zl` shows the rest, and `zh` goes back. So do the horizontal mouse wheel, and
clicks and drags on the bar.
[More in the manual](https://ksysoev.github.io/rubric.nvim/editing.html#rubric-table-align)

<details><summary>Watch the demo</summary>

<img width="1280" height="720" alt="rubric: text typed into a table cell makes the columns uneven and leaving Insert mode aligns them; Tab and Shift-Tab move between the cells, and Tab in the last cell adds a row" src="https://ksysoev.github.io/rubric.nvim/demo/tables.gif" />

</details>

### And more

- **Callouts.** `> [!NOTE]` and GitHub's four other types show their icon and title in their own color.
  [Callouts](https://ksysoev.github.io/rubric.nvim/rendering.html#rubric-callouts)
- **Presets and icons.** Plain Unicode glyphs by default, Nerd Font icons with `preset = "nerd"`, and every glyph is an
  option. [Presets](https://ksysoev.github.io/rubric.nvim/config.html#rubric-presets)
- **Code highlighting without a parser.** A code block whose language has no tree-sitter parser gets its colors from
  Vim's syntax file. [Code blocks](https://ksysoev.github.io/rubric.nvim/code.html#rubric-code-syntax)
- **Your colorscheme.** Every color is a highlight group linked to a standard one.
  [Highlight groups](https://ksysoev.github.io/rubric.nvim/highlights.html#rubric-highlights)

## Requirements

- Neovim 0.11 or later, with the `markdown` and `markdown_inline` tree-sitter parsers it ships
- [mermaid-text.lua](https://github.com/ksysoev/mermaid-text.lua) 0.1.0 or later, which draws the Mermaid diagrams.
  lazy.nvim and rocks.nvim install it with rubric
- Optional: a [Nerd Font](https://www.nerdfonts.com) (version 3), for the `nerd` preset, and
  [mini.icons](https://github.com/nvim-mini/mini.icons) or
  [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons), for its language icons

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  "ksysoev/rubric.nvim",
  lazy = false,
  opts = {},
}
```

It installs mermaid-text.lua too, as a dependency.

With `vim.pack`, the plugin manager of Neovim 0.12 and later, in your `init.lua`:

```lua
vim.pack.add({
  "https://github.com/ksysoev/rubric.nvim",
  {
    src = "https://github.com/ksysoev/mermaid-text.lua",
    version = vim.version.range(">=0.1.0"),
  },
})
```

With [rocks.nvim](https://github.com/lumen-oss/rocks.nvim), from [LuaRocks](https://luarocks.org):

```vim
:Rocks install rubric.nvim
```

With another plugin manager, or by hand, install both plugins:
[Installation](https://ksysoev.github.io/rubric.nvim/installation.html#rubric-installation) in the manual.

Then restart Neovim and run `:checkhealth rubric`.

## Quick start

1. Open a Markdown file: it is rendered. Move the cursor to see the source of a line.
2. Press `<C-Space>` on a list item to toggle its checkbox, and `o` to add an item below it.
3. Press Tab in a table to go to the next cell.
4. Run `:Rubric mermaid` in a `mermaid` block to open its diagram, and `q` to close it.

To change an option, call `setup()`, or with lazy.nvim put the same table in `opts`:

```lua
require("rubric").setup({
  preset = "nerd", -- Nerd Font icons
  code = { width = "block" }, -- a code block's background ends with its longest line
})
```

[Getting started](https://ksysoev.github.io/rubric.nvim/getting-started.html) (`:help rubric-getting-started`) walks you
through a first session, and [Configuration](https://ksysoev.github.io/rubric.nvim/config.html#rubric-config)
(`:help rubric-config`) has every option.

<!-- landing: skip -->

## Documentation

`:help rubric` covers every element, option, command, key and highlight group. The same manual is on the web, one page
per chapter, with search: https://ksysoev.github.io/rubric.nvim/

To work on rubric itself, see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)

<!-- landing: end -->
