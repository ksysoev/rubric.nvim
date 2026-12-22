# rubric.nvim

Render Markdown in Neovim, in place: the most complete Markdown support, with extensions such as Mermaid diagrams and
syntax-highlighted code blocks.

> Early development: it renders headings, emphasis, inline code, links and images so far. The design and roadmap are
> in [issue #1](https://github.com/ksysoev/rubric.nvim/issues/1).

Requires Neovim 0.11 or later, with its bundled `markdown` and `markdown_inline` tree-sitter parsers.

## Usage

Markdown buffers are rendered when they open, with no `setup()` call. Headings show a level glyph in place of their
`#` marks and a level highlight; setext headings are highlighted. Inline elements hide their markers:

| Markdown                                              | Shown as                                         |
| ----------------------------------------------------- | ------------------------------------------------ |
| `*a*`, `_a_`, `**a**`, `__a__`, `~~a~~`, also nested  | the text in italic, bold or struck through       |
| `` `code` ``                                          | the code on a background                         |
| `[text](url)`, `[text][ref]`, `[text][]`, `<url>`     | `↗ text`; the URL and the label are hidden       |
| `[text]`, with `[text]: url` defined in the buffer    | `↗ text`                                         |
| `![alt](src)`                                         | `▨ alt` (the image itself is not shown)          |

The line under the cursor shows its original text, in every mode. Rendering only adds extmarks: the text is never
changed.

- `:Rubric enable`, `:Rubric disable`, `:Rubric toggle`: switch rendering for the current buffer.
- rubric sets `conceallevel` (2) and `concealcursor` (`v`) on windows that show a rendered buffer, and puts the
  previous values back when rendering is disabled or the window shows another buffer. Neovim's own tree-sitter
  conceals of Markdown (code fence lines, backticks, emphasis markers, link URLs) are turned off in rendered buffers,
  so only what rubric renders itself is hidden; other buffers keep them, and `:Rubric disable` brings them back.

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
  -- Each inline kind can be turned off alone: `links = { enabled = false }`.
  emphasis = { enabled = true, italic = "RubricItalic", bold = "RubricBold", strikethrough = "RubricStrikethrough" },
  inline_code = { enabled = true, highlight = "RubricInlineCode" },
  links = { enabled = true, glyph = "↗ ", highlight = "RubricLink" }, -- reference links and autolinks too
  images = { enabled = true, glyph = "▨ ", highlight = "RubricImage" },
})
```

Highlight groups, each linked to a standard group by default, so colorschemes apply:

- `RubricH1` to `RubricH6`: `@markup.heading.1.markdown` to `@markup.heading.6.markdown` (which fall back to
  `@markup.heading`).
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
