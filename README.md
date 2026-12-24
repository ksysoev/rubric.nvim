# rubric.nvim

Render Markdown in Neovim, in place: the most complete Markdown support, with extensions such as Mermaid diagrams and
syntax-highlighted code blocks.

> Early development: it renders headings, lists, checkboxes, block quotes, callouts, horizontal rules, code blocks,
> simple Mermaid flowcharts and sequence diagrams, tables, emphasis, inline code, links and images so far. The design
> and roadmap are in [issue #1](https://github.com/ksysoev/rubric.nvim/issues/1).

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
  colors of Neovim's tree-sitter highlighting when the language has a parser; names such as `sh`, `js` and `c++` are
  mapped to their parsers by an alias table, and Pandoc's `{.python}` and `{#id .python}` are read as `python`. A block
  whose language has no parser is colored with Vim's regex syntax for the language (`syntax/python.vim`), so most
  languages are colored with no parser installed. Indented code blocks get the band too.
- A `mermaid` code block that holds a simple flowchart or a sequence diagram is drawn as a text diagram in its place
  (see [Mermaid diagrams](#mermaid-diagrams)).
- Tables show with borders and aligned columns, whatever the alignment of the source, with the delimiter row as the
  line under the header and its `:---`, `:---:` and `---:` applied. A column is as wide as its cells are shown: hidden
  markup is not counted, wide characters count as two. A table that would not fit a window with `wrap` on is left as
  text (its rows would wrap); with `nowrap` it is always drawn, and scrolls sideways.
- The glyphs are plain Unicode by default, so any font shows them. The `nerd` [preset](#presets) takes Nerd Font
  icons instead, and adds the language's icon to the label of a code block when mini.icons or nvim-web-devicons is
  available. Neither plugin is required.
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
- Enter in Insert mode, and `o` and `O` in Normal mode, continue the list item or block quote of the cursor line: the
  same indentation and marker, the next number for an ordered item, an empty `[ ]` for a task item. Enter in the
  text of an item splits it. The wrapped lines of an item count as part of it: `o` adds the new item below all of its
  text, `O` above it. Enter on an empty item ends the list, or moves a nested item one level out. The ordered
  items after a new one are renumbered. Where a number gets longer (`9.` to `10.`), the lines nested in the item are
  indented to stay in it. A continuation and its text are one undo step, and `.` repeats one made with `o` or `O`
  (not one made with Enter).
- Outside lists and quotes, and in fenced code blocks, the three keys do what they do without rubric. Enter still
  accepts the selected entry of the popup menu, and a global mapping another plugin has on Enter (autopairs) still
  runs where rubric has nothing to do. A buffer-local mapping of a key is used instead of rubric's. Turn the keys off
  with `keymaps = { list_enter = false, list_below = false, list_above = false }`, or map
  `<Plug>(rubric-list-enter)`, `<Plug>(rubric-list-below)` and `<Plug>(rubric-list-above)` yourself.
- Leaving insert mode in a pipe table aligns it in the source: every cell is padded to the width of its column, the
  delimiter row is widened and keeps its alignment colons, and missing pipes and cells are added. Wide characters
  (CJK, emoji) count as two columns. The cursor stays in its cell, and the alignment is an undo step of its own:
  `u` takes it back and keeps what was typed. `tables.auto_align = false` turns it off.
- `:Rubric table align` aligns the table under the cursor, and with a range every table in it:
  `:%Rubric table align`. It works in any buffer.
- Tab and Shift-Tab in a table, in Insert and Normal mode, move to the next and the previous cell and align the table.
  Tab in the last cell adds a row. A move that changes the text is one undo step. `:Rubric table next` and
  `:Rubric table prev` do the same.
- Outside tables, and in fenced code blocks, Tab and Shift-Tab do what they do without rubric. While a completion menu
  is open or a snippet is active, another plugin's mapping of Tab is used, in a table too. See
  `:h rubric-table-completion` for how to change that. Move or turn the keys off with
  `keymaps = { table_next = "<C-l>", table_prev = false }`, or map `<Plug>(rubric-table-next)` and
  `<Plug>(rubric-table-prev)` yourself.

Commands and window options:

- `:Rubric enable`, `:Rubric disable`, `:Rubric toggle`: switch rendering for the current buffer.
- rubric sets `conceallevel` (2) and `concealcursor` (`v`) on windows that show a rendered buffer, and puts the
  previous values back when rendering is disabled or the window shows another buffer. Neovim's own conceals
  of Markdown (code fence lines, backticks, emphasis markers, link URLs), from tree-sitter highlighting and from the
  bundled syntax file, are turned off in rendered buffers, so only what rubric renders itself is hidden; other buffers
  keep them, and `:Rubric disable` brings them back.

### Mermaid diagrams

rubric parses and lays out a flowchart or a sequence diagram itself, in Lua, and draws it with box-drawing characters:
no external tool, no image protocol.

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

and a label goes on the line of its link, `A{Ready?} -->|Yes| B[Ship]` and `A -- No --> C[Wait]` from left to right:

```text
                     ┌──────┐
           ┌─ Yes ──►│ Ship │
╱────────╲ │         └──────┘
< Ready? >─┤
╲────────╱ │         ┌──────┐
           └─ No ───►│ Wait │
                     └──────┘
```

and a subgraph is a frame around its boxes, which a link to or from the subgraph ends at: `subgraph S [Build]` holding
`B[Compile] --> C[Test]`, with `A[Start] --> S` and `S --> D[Ship]`, from left to right:

```text
            ┌─ Build ────────────────┐
            │                        │
┌───────┐   │ ┌─────────┐   ┌──────┐ │   ┌──────┐
│ Start ├──►│ │ Compile ├──►│ Test │ ├──►│ Ship │
└───────┘   │ └─────────┘   └──────┘ │   └──────┘
            │                        │
            └────────────────────────┘
```

A sequence diagram has a box and a lifeline for each participant, and its messages from top to bottom, each with its
text above its line:

````markdown
```mermaid
sequenceDiagram
  actor U as User
  participant S as Shop
  participant B as Bank
  U->>+S: Check out
  S->>S: Sum up
  S->>+B: Charge
  Note right of B: Asks the card
  alt Paid
    B-->>S: Receipt
    S-->>U: Thank you
  else Declined
    B-->>-S: Refused
    S--x-U: Try again
  end
```
````

shows as

```text
╭──────╮    ┌──────┐  ┌──────┐
│ User │    │ Shop │  │ Bank │
╰──┬───╯    └──┬───┘  └──┬───┘
   │           │         │
   │ Check out │         │
   │──────────►┃         │
   │           ┃ Sum up  │
   │           ┃───┐     │
   │           ┃◄──┘     │
   │           ┃ Charge  │
   │           ┃────────►┃
   │           ┃         ┃
   │           ┃         ┃ ┌───────────────┐
   │           ┃         ┃ │ Asks the card │
   │           ┃         ┃ └───────────────┘
   │           ┃         ┃
 ┌─ alt [Paid] ────────────┐
 │ │           ┃ Receipt ┃ │
 │ │           ┃◄┄┄┄┄┄┄┄┄┃ │
 │ │ Thank you ┃         ┃ │
 │ │◄┄┄┄┄┄┄┄┄┄┄┃         ┃ │
 ├┄ else [Declined] ┄┄┄┄┄┄┄┤
 │ │           ┃ Refused ┃ │
 │ │           ┃◄┄┄┄┄┄┄┄┄┃ │
 │ │ Try again ┃         │ │
 │ │×┄┄┄┄┄┄┄┄┄┄┃         │ │
 └─────────────────────────┘
   │           │         │
```

- Flowcharts, so far: `flowchart` and `graph` diagrams in the directions `TD`, `TB`, `BT`, `LR` and `RL`; nodes as
  rectangles (`A`, `A[Text]`), rounded boxes `A(Text)`, stadiums `A([Text])`, subroutines `A[[Text]]`, cylinders
  `A[(Text)]`, circles `A((Text))`, rhombi `A{Text}` and hexagons `A{{Text}}`, with quoted text (`A["a (b) | c"]`),
  entity codes (`#quot;`, `#9829;`) and `<br>` for a new line; links chained (`A --> B --> C`) or one per statement,
  cycles included, of each kind: `-->`, dotted `-.->` (`┆`), thick `==>` (`┃`), without a head (`---`, `-.-`, `===`),
  with a circle or a cross (`--o`, `--x`), with heads at both ends (`<-->`, `o--o`, `x--x`), and longer (`--->`,
  `-..->`), which span more ranks; labels on links (`-->|text|`, `-- text -->`, `-. text .->`, `== text ==>`), drawn
  on the line in a rank of their own, clear of the boxes and the other lines; `&` between nodes (`A & B --> C & D`);
  subgraphs (`subgraph id [Title]`, `subgraph "Title"`, … `end`), nested or not, drawn as titled frames around
  exactly their nodes, with links to and from them, which end at the frames; `;` between statements and `%%` comment lines. `style`, `classDef`, `class`, `linkStyle`, `click` and `:::class` are read and left out: colors are not
  applied.
- Sequence diagrams (`sequenceDiagram`), so far: `participant` and `actor` (a box with round corners), with
  `as` aliases, and participants that only a message, a note or an activation names, in the order of their
  declaration or first use; messages with each arrow: `->>` (`───►`), `-->>` (dotted, `┄┄┄►`), `->` and `-->`
  (without a head), `-x` and `--x` (`×`), `-)` and `--)` (an open head, `>`), with `<br>` and entity codes in their
  text, which is written above the line and moves the lifelines apart when it is long; messages of a participant to
  itself, as a loop beside its lifeline; `activate` and `deactivate`, and `+` and `-` after an arrow (`A->>+B`,
  `B-->>-A`): an active participant has a thick lifeline (`┃`); notes: `Note left of A`, `Note right of A`,
  `Note over A` and `Note over A,B`; the blocks `loop`, `alt` with `else`, `opt`, `par` with `and`, `critical` with
  `option` and `break`, each closed by `end`, nested or not, as frames titled with their kind and text, their parts
  divided by dotted lines; `autonumber` (also `autonumber 10 5` and `autonumber off`), which numbers the messages;
  `;` between statements, `%%` comment lines, and `#` comments, which end a line at a `#` that starts no entity code
  (`A->>B: Hi # not drawn`, but `#35;` and `#quot;` are text). Keywords are read in any case. `link`, `links`,
  `properties` and `details` draw nothing but the participant they name; `accTitle` and `accDescr` are read and left
  out.
- With the cursor anywhere in the block, the whole block shows its source, as a code block. The diagram is virtual
  text on the lines of the block (and below its last line, when the diagram is taller than the block): the buffer is
  not changed, and the diagram is not searched or yanked.
- Anything else stays a code block, with a short reason in place of the language label, such as
  `mermaid: line 3: invisible links are not supported yet`: other diagram types, `direction` (also in a subgraph),
  other node shapes (`A>Text]`, `A[/Text/]`, `A@{ … }`, …), invisible links (`~~~`), edge ids, markdown strings, front
  matter, self-loops, two links of different kinds between the same nodes, links between a subgraph and its own
  nodes or a link to a subgraph whose other end can only be beside its frame, empty subgraphs, and a block that does
  not parse. In a sequence diagram: `box`, `rect`, `create` and `destroy`, `title`, `par_over`, bidirectional arrows
  (`<<->>`), central connections (`A->>()B`, `A()->>B`), participant types (`A@{ … }`), a `deactivate` of a participant that is not active, and an `else`, `and`
  or `option` outside its block. The
  reason is written to the log too. Nothing is ever drawn from a part of a diagram.
- A diagram wider than the window stays a code block while the window wraps its lines; with `nowrap` it is drawn,
  and scrolls sideways with the text. Neovim wraps a line by its hidden text too, so with `wrap` each row of the
  diagram must fit the window together with the source line it stands on.
- Parts of a diagram larger than the window cannot be scrolled into view in place, because Neovim scrolls by the lines
  of the buffer and the cursor's line: the middle rows of a diagram much taller than the window, and with `nowrap` the
  columns further right than the length of the cursor's line lets the window scroll.
- `:Rubric mermaid` opens the diagram of the block under the cursor in a floating window, as text, where the cursor
  reaches all of it, and it can be searched and yanked. `q` closes the window. It also opens a diagram that stays a
  code block because it is too wide; for a block rubric cannot draw, it tells the reason. The window shows the diagram
  as it was when the command ran. There is no default key: set `keymaps.mermaid`, or map `<Plug>(rubric-mermaid)`
  yourself: `vim.keymap.set("n", "<leader>m", "<Plug>(rubric-mermaid)")`.
- A diagram of more than 100 nodes, 100 edges or 50 subgraphs, or whose long links (`---->`) together cross more than
  100 ranks, stays a code block (`mermaid: too large to draw (…)`): it is laid out while the editor waits. So does a
  sequence diagram of more than 30 participants, 200 messages and notes, 50 blocks or 1000 `activate` and
  `deactivate` statements, with blocks nested more than 8 deep, or whose drawing would be more than 1000 rows long
  (lines of text, parts of blocks) or more than 700 columns wide (long texts).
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
  preset = "unicode", -- the glyph set: "unicode" (any font) or "nerd" (a Nerd Font); see Presets below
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
    label_icon = false, -- show the language's icon before it; the "nerd" preset sets it to true
    highlight = "RubricCode", -- the band
    label_highlight = "RubricCodeLabel",
    syntax_fallback = true, -- color a block whose language has no parser with Vim's regex syntax
    -- Names written after a fence, with the tree-sitter parser that reads the block. Add your own; `false`
    -- removes one. They are registered with `vim.treesitter.language.register()`, unless the name is taken.
    aliases = {
      sh = "bash", shell = "bash", zsh = "bash", js = "javascript", jsx = "javascript", ts = "typescript",
      py = "python", rb = "ruby", rs = "rust", yml = "yaml", md = "markdown", golang = "go", cs = "c_sharp",
      csharp = "c_sharp", kt = "kotlin", viml = "vim", vimscript = "vim", jsonc = "json", docker = "dockerfile",
      ["c++"] = "cpp", ["c#"] = "c_sharp", ["f#"] = "fsharp",
    },
  },
  mermaid = {
    enabled = true, -- draw the diagrams in `mermaid` code blocks as text; false leaves them code blocks
    node_highlight = "RubricMermaidNode", -- the boxes
    text_highlight = "RubricMermaidText", -- the text in them
    edge_highlight = "RubricMermaidEdge", -- the lines and arrowheads
    hint_highlight = "RubricMermaidHint", -- the reason a diagram is not drawn
  },
  emphasis = { enabled = true, italic = "RubricItalic", bold = "RubricBold", strikethrough = "RubricStrikethrough" },
  inline_code = { enabled = true, highlight = "RubricInlineCode" },
  links = { enabled = true, glyph = "↗ ", highlight = "RubricLink" }, -- reference links and autolinks too
  images = { enabled = true, glyph = "▨ ", highlight = "RubricImage" },
  tables = {
    enabled = true,
    border = { -- each is one character; tables stay text while one is not one screen column wide
      top_left = "┌", top = "─", top_mid = "┬", top_right = "┐",
      left = "├", horizontal = "─", mid = "┼", right = "┤", -- the line under the header
      bottom_left = "└", bottom = "─", bottom_mid = "┴", bottom_right = "┘",
      vertical = "│",
    },
    highlight = "RubricTableBorder",
    header_highlight = "RubricTableHeader", -- the header's text
    auto_align = true, -- align the table under the cursor when insert mode is left
  },
  -- The keys of the editing helpers, set in rendered buffers: a key, or false for no key.
  keymaps = {
    checkbox = "<C-Space>", -- toggle the checkbox of a list item
    list_enter = "<CR>", -- Insert mode: continue the list item or quote
    list_below = "o", -- new list item or quote line below
    list_above = "O", -- new list item or quote line above
    table_next = "<Tab>", -- in a table: next cell, or a new row after the last one
    table_prev = "<S-Tab>", -- in a table: previous cell
    mermaid = false, -- open the Mermaid diagram under the cursor in a window of its own
  },
})
```

### Presets

`preset` picks the glyphs of every element at once. `unicode`, the default, has plain Unicode characters that any font
shows. `nerd` has icons of the [Nerd Fonts](https://www.nerdfonts.com) (version 3): they show only when the font of
your terminal or GUI is a Nerd Font.

| Option | `unicode` | `nerd` | Nerd Font icon |
| --- | --- | --- | --- |
| `headings.h1.glyph` | ◉ | 󰲡 | U+F0CA1 `nf-md-numeric_1_circle_outline` |
| `headings.h2.glyph` | ◎ | 󰲣 | U+F0CA3 `nf-md-numeric_2_circle_outline` |
| `headings.h3.glyph` | ○ | 󰲥 | U+F0CA5 `nf-md-numeric_3_circle_outline` |
| `headings.h4.glyph` | ◆ | 󰲧 | U+F0CA7 `nf-md-numeric_4_circle_outline` |
| `headings.h5.glyph` | ◇ | 󰲩 | U+F0CA9 `nf-md-numeric_5_circle_outline` |
| `headings.h6.glyph` | • | 󰲫 | U+F0CAB `nf-md-numeric_6_circle_outline` |
| `bullets.glyphs[1]` | • |  | U+F111 `nf-fa-circle` |
| `bullets.glyphs[2]` | ◦ |  | U+F10C `nf-fa-circle_o` |
| `bullets.glyphs[3]` | ▪ |  | U+F0C8 `nf-fa-square` |
| `bullets.glyphs[4]` | ▫ |  | U+F096 `nf-fa-square_o` |
| `checkboxes.unchecked.glyph` | ☐ | 󰄱 | U+F0131 `nf-md-checkbox_blank_outline` |
| `checkboxes.checked.glyph` | ☑ | 󰄵 | U+F0135 `nf-md-checkbox_marked_outline` |
| `checkboxes.custom["-"].glyph` | ⊟ | 󰛲 | U+F06F2 `nf-md-minus_box_outline` |
| `callouts.note.glyph` | ℹ | 󰋽 | U+F02FD `nf-md-information_outline` |
| `callouts.tip.glyph` | ✦ | 󰌶 | U+F0336 `nf-md-lightbulb_outline` |
| `callouts.important.glyph` | ❖ | 󰅾 | U+F017E `nf-md-comment_alert_outline` |
| `callouts.warning.glyph` | ⚠ | 󰀪 | U+F002A `nf-md-alert_outline` |
| `callouts.caution.glyph` | ✖ | 󰳦 | U+F0CE6 `nf-md-alert_octagon_outline` |
| `links.glyph` | ↗ | 󰌹 | U+F0339 `nf-md-link_variant` |
| `images.glyph` | ▨ | 󰥶 | U+F0976 `nf-md-image_outline` |
| `quotes.glyph`, `rules.glyph` | ┃, ─ | ┃, ─ | the same in both: box-drawing characters |
| `code.label_icon` | `false` | `true` | the language's icon, from an icon plugin |

The heading, callout, link and image glyphs have a space after them. A preset changes glyphs only: highlight groups,
callout titles and every other option stay the same.

A glyph set in the config wins over the preset: the order is the defaults, then the preset, then your options.

```lua
require("rubric").setup({
  preset = "nerd",
  headings = { h1 = { glyph = "# " } }, -- your own glyph for level 1; h2 to h6 keep the preset's
})
```

With `code.label_icon`, which the `nerd` preset turns on, the label of a code block starts with the icon of its
language, in the icon's own color. The icons come from [mini.icons](https://github.com/nvim-mini/mini.icons) when it
is set up (its `setup()` was called), else from [nvim-web-devicons](https://github.com/nvim-tree/nvim-web-devicons).
Neither is required: without one the label shows the language's name only. `:checkhealth rubric` shows the preset and
the icon plugin in use.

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
- `RubricTableBorder`: `@punctuation.special`. `RubricTableHeader`: `@markup.heading`.

See `:help rubric` for the details.

## Development

The tools are pinned with [mise](https://mise.jdx.dev): run `mise trust && mise install` once, then `mise run fmt`
and `mise run lint` (StyLua, selene and lua-language-server) before committing. `mise run test` runs the specs
(mini.test, in headless Neovim). [CONTRIBUTING.md](CONTRIBUTING.md) explains the tests, CI and the tooling.

## License

[MIT](LICENSE)
