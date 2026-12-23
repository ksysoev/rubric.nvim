# rubric.nvim

Render Markdown in Neovim, in place: the most complete Markdown support, with extensions such as Mermaid diagrams and
syntax-highlighted code blocks.

> Early development: it renders headings, lists, checkboxes, block quotes, callouts, horizontal rules, code blocks,
> simple Mermaid flowcharts, emphasis, inline code, links and images so far. The design and roadmap are in
> [issue #1](https://github.com/ksysoev/rubric.nvim/issues/1).

Requires Neovim 0.11 or later, with its bundled `markdown` and `markdown_inline` tree-sitter parsers.

## Usage

Markdown buffers are rendered when they open, with no `setup()` call. The line under the cursor shows its original
text, in every mode. Rendering only adds extmarks: the text is never changed.

- Headings show a level glyph in place of their `#` marks and a level highlight; setext headings are highlighted.
- Bullets (`-`, `*`, `+`) show a glyph per nesting level. Ordered list numbers stay as written.
- Task items show a checkbox glyph for `[ ]` and `[x]`, in place of the bullet. Custom states such as `[-]` are set in
  the config, and each state can highlight its item's text.
- Block quotes show a bar for every `>`, on each line and nesting level.
- GitHub callouts (`> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`) show their glyph and title in
  their own color, which the quote's bars take too. A title written after the marker is kept.
- Horizontal rules (`---`, `***`, `___`) show a line across the window.
- Code blocks show on a background band, with their fences hidden and their language as a label. The code keeps the
  colors of Neovim's tree-sitter highlighting, which needs a parser for the language; names such as `sh`, `js` and
  `yml` are mapped to their parsers by an alias table. Indented code blocks get the band too.
- A `mermaid` code block that holds a simple flowchart is drawn as a text diagram in its place (see
  [Mermaid diagrams](#mermaid-diagrams)).
- Inline elements hide their markers:

  | Markdown                                              | Shown as                                         |
  | ----------------------------------------------------- | ------------------------------------------------ |
  | `*a*`, `_a_`, `**a**`, `__a__`, `~~a~~`, also nested  | the text in italic, bold or struck through       |
  | `` `code` ``                                          | the code on a background                         |
  | `[text](url)`, `<url>`                                | `↗ text`; the URL is hidden                      |
  | `[text][ref]`, `[text][]`, `[text]`                   | `↗ text`, when the buffer defines the label      |
  | `![alt](src)`, `![alt][ref]` (label defined)          | `▨ alt` (the image itself is not shown)          |

Editing:

- `<C-Space>` toggles the checkbox of the list item under the cursor, or of the selected lines in Visual mode. A list
  item with no checkbox gets the first state of `checkboxes.cycle`, `[ ]` by default. In a selection, all task items
  are checked when one of them is unchecked, else unchecked. A toggle is one undo step, and `.` repeats it.
- `:Rubric checkbox` does the same from the command line, with a range: `:'<,'>Rubric checkbox`.
- The key is set in rendered buffers only. Change it or turn it off with the `keymaps` option, or map
  `<Plug>(rubric-checkbox)` yourself: `vim.keymap.set({ "n", "x" }, "<leader>x", "<Plug>(rubric-checkbox)")`.
- Some terminals and tmux setups do not pass Ctrl-Space through to Neovim. When the key does nothing, map another
  one.

Commands and window options:

- `:Rubric enable`, `:Rubric disable`, `:Rubric toggle`: switch rendering for the current buffer.
- rubric sets `conceallevel` (2) and `concealcursor` (`v`) on windows that show a rendered buffer, and puts the
  previous values back when rendering is disabled or the window shows another buffer. Neovim's own tree-sitter
  conceals of Markdown (code fence lines, backticks, emphasis markers, link URLs) are turned off in rendered buffers,
  so only what rubric renders itself is hidden; other buffers keep them, and `:Rubric disable` brings them back.

### Mermaid diagrams

rubric parses and lays out a flowchart itself, in Lua, and draws it with box-drawing characters: no external tool, no
image protocol.

````markdown
```mermaid
flowchart TD
  A[Start] --> B[Left]
  A --> C[Right]
  B --> D[End]
  C --> D
```
````

shows as

```text
     ┌───────┐
     │ Start │
     └───┬───┘
   ┌─────┴─────┐
   ▼           ▼
┌──────┐   ┌───────┐
│ Left │   │ Right │
└──┬───┘   └───┬───┘
   └─────┬─────┘
         ▼
      ┌─────┐
      │ End │
      └─────┘
```

- Supported so far: `flowchart` and `graph` diagrams in the directions `TD`, `TB`, `BT`, `LR` and `RL`; rectangular
  nodes (`A`, `A[Text]`, `A["Text"]`, with `<br>` for a new line); `-->` links, chained (`A --> B --> C`) or one per
  statement, cycles included; `;` between statements and `%%` comment lines.
- With the cursor anywhere in the block, the whole block shows its source, as a code block. The diagram is virtual
  text on the lines of the block (and below its last line, when the diagram is taller than the block): the buffer is
  not changed, and the diagram is not searched or yanked.
- Anything else stays a code block, with a short reason in place of the language label, such as
  `mermaid: line 3: edge labels are not supported yet`: other diagram types, other node shapes, edge labels, other
  kinds of link, subgraphs, styles, `&`, self-loops, and a block that does not parse. The reason is written to the
  log too. Nothing is ever drawn from a part of a diagram.
- A diagram wider than the window stays a code block while the window wraps its lines; with `nowrap` it is drawn,
  and scrolls sideways with the text. Neovim wraps a line by its hidden text too, so with `wrap` each row of the
  diagram must fit the window together with the source line it stands on.
- A diagram of more than 100 nodes or 100 edges stays a code block (`mermaid: too large to draw (…)`): it is laid
  out while the editor waits.
- Diagrams need box-drawing characters that are one cell wide: with `ambiwidth=double` (or a `setcellwidths()` that
  widens them) the blocks stay code blocks, with the reason `mermaid: needs single-width box characters`.
- Where two lines cross, one passes over the other (`─│─`); a `┼` is a junction of one line.
- `:checkhealth rubric` lists the supported diagram types. `mermaid = { enabled = false }` leaves the blocks as code
  blocks.

## Configuration

`setup()` is optional. The defaults:

```lua
require("rubric").setup({
  log_level = "warn",
  enabled = true, -- render the `filetypes` when they open; `:Rubric enable` works either way
  filetypes = { "markdown" },
  headings = { -- h1 to h6; tables merge, so one level can be changed alone
    h1 = { glyph = "◉ ", highlight = "RubricH1" },
    h2 = { glyph = "◎ ", highlight = "RubricH2" },
    h3 = { glyph = "○ ", highlight = "RubricH3" },
    h4 = { glyph = "◆ ", highlight = "RubricH4" },
    h5 = { glyph = "◇ ", highlight = "RubricH5" },
    h6 = { glyph = "• ", highlight = "RubricH6" },
  },
  -- Each element below has `enabled`: false leaves it as text.
  bullets = { enabled = true, glyphs = { "•", "◦", "▪", "▫" }, highlight = "RubricBullet" }, -- a glyph per level
  checkboxes = {
    enabled = true,
    -- A state may also have `text_highlight`, for the item's text: checked = { text_highlight = "Comment" }
    unchecked = { glyph = "☐", highlight = "RubricCheckboxUnchecked" },
    checked = { glyph = "☑", highlight = "RubricCheckboxChecked" },
    -- Custom states, by the text between the brackets. Add your own; `false` removes one.
    custom = { ["-"] = { glyph = "⊟", highlight = "RubricCheckboxCustom" } },
    -- The states the checkbox toggle goes through, in order. Add a custom one: { " ", "x", "-" }
    cycle = { " ", "x" },
  },
  -- repeat_linebreak: also draw the bar on the screen lines a long line wraps to. It is drawn over the text
  -- unless the wrapped lines are indented, e.g. `set breakindent breakindentopt=shift:2`.
  quotes = { enabled = true, glyph = "┃", highlight = "RubricQuote", repeat_linebreak = false },
  callouts = {
    enabled = true,
    note = { glyph = "ℹ ", title = "Note", highlight = "RubricCalloutNote" },
    tip = { glyph = "✦ ", title = "Tip", highlight = "RubricCalloutTip" },
    important = { glyph = "❖ ", title = "Important", highlight = "RubricCalloutImportant" },
    warning = { glyph = "⚠ ", title = "Warning", highlight = "RubricCalloutWarning" },
    caution = { glyph = "✖ ", title = "Caution", highlight = "RubricCalloutCaution" },
  },
  rules = { enabled = true, glyph = "─", highlight = "RubricRule" },
  code = {
    enabled = true,
    width = "full", -- the band reaches the window's right edge; "block": the end of the block's longest line
    label = true, -- show the language on the opening line
    highlight = "RubricCode", -- the band
    label_highlight = "RubricCodeLabel",
    -- Names written after a fence, with the tree-sitter parser that reads the block. Add your own; `false`
    -- removes one. They are registered with `vim.treesitter.language.register()`, unless the name is taken.
    aliases = {
      sh = "bash", shell = "bash", zsh = "bash", js = "javascript", jsx = "javascript", ts = "typescript",
      py = "python", rb = "ruby", rs = "rust", yml = "yaml", md = "markdown", golang = "go", cs = "c_sharp",
      csharp = "c_sharp", kt = "kotlin", viml = "vim", vimscript = "vim", jsonc = "json", docker = "dockerfile",
    },
  },
  mermaid = {
    enabled = true, -- draw the flowcharts in `mermaid` code blocks as text; false leaves them code blocks
    node_highlight = "RubricMermaidNode", -- the boxes
    text_highlight = "RubricMermaidText", -- the text in them
    edge_highlight = "RubricMermaidEdge", -- the lines and arrowheads
    hint_highlight = "RubricMermaidHint", -- the reason a diagram is not drawn
  },
  emphasis = { enabled = true, italic = "RubricItalic", bold = "RubricBold", strikethrough = "RubricStrikethrough" },
  inline_code = { enabled = true, highlight = "RubricInlineCode" },
  links = { enabled = true, glyph = "↗ ", highlight = "RubricLink" }, -- reference links and autolinks too
  images = { enabled = true, glyph = "▨ ", highlight = "RubricImage" },
  -- The keys of the editing helpers, set in rendered buffers: a key, or false for no key.
  keymaps = { checkbox = "<C-Space>" },
})
```

Highlight groups, each linked to a standard group by default, so colorschemes apply:

- `RubricH1` to `RubricH6`: `@markup.heading.1.markdown` to `@markup.heading.6.markdown` (which fall back to
  `@markup.heading`).
- `RubricBullet`, `RubricCheckboxUnchecked`, `RubricCheckboxChecked`, `RubricCheckboxCustom`, `RubricQuote`,
  `RubricRule`.
- `RubricCalloutNote`, `RubricCalloutTip`, `RubricCalloutImportant`, `RubricCalloutWarning`, `RubricCalloutCaution`:
  the `Diagnostic*` groups.
- `RubricCode`: `ColorColumn`, for the band of a code block. `RubricCodeLabel`: `@label`.
- `RubricMermaidNode`: `Delimiter`, `RubricMermaidEdge`: `@punctuation.special`, `RubricMermaidHint`:
  `DiagnosticHint`, for the boxes and lines of a diagram and the reason one is not drawn. `RubricMermaidText`, the
  text in the boxes, has no attributes by default: it looks like the buffer's text.
- `RubricItalic`, `RubricBold`, `RubricStrikethrough`: `@markup.italic`, `@markup.strong`, `@markup.strikethrough`.
- `RubricInlineCode`: `ColorColumn`, for its background.
- `RubricLink`, `RubricImage`: `@markup.link.label`.

See `:help rubric` for the details.

## Development

The tools are pinned with [mise](https://mise.jdx.dev): run `mise trust && mise install` once, then `mise run fmt`
and `mise run lint` (StyLua, selene and lua-language-server) before committing. `mise run test` runs the specs
(mini.test, in headless Neovim). [CONTRIBUTING.md](CONTRIBUTING.md) explains the tests, CI and the tooling.

## License

[MIT](LICENSE)
