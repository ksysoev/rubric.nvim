---@brief Configuration: defaults, schema validation, merge and access.
--- Every option has an entry in `schema` (the source of truth for allowed keys) and, when it
--- has one, a default in `defaults`. Read options with `get()` at call time rather than caching
--- them. See |rubric-config|.

local presets = require("rubric.presets")

local M = {}

---@class rubric.config.Heading
---@field glyph string shown in place of the `#` marks of an ATX heading
---@field highlight string highlight group of the heading line

---@class rubric.config.Headings
---@field h1 rubric.config.Heading
---@field h2 rubric.config.Heading
---@field h3 rubric.config.Heading
---@field h4 rubric.config.Heading
---@field h5 rubric.config.Heading
---@field h6 rubric.config.Heading

---@class rubric.config.Bullets
---@field enabled boolean
---@field glyphs string[] per nesting level, shown in place of `-`, `*` and `+`; they repeat
---@field highlight string highlight group of the glyph

---@class rubric.config.CheckboxState
---@field glyph string shown in place of the `[ ]`
---@field highlight string highlight group of the glyph
---@field text_highlight? string highlight group of the item's text

---A state added by the user may leave fields out; `false` removes a default state.
---@class rubric.config.CustomCheckboxState
---@field glyph? string
---@field highlight? string
---@field text_highlight? string

---@class rubric.config.Checkboxes
---@field enabled boolean
---@field unchecked rubric.config.CheckboxState `[ ]`
---@field checked rubric.config.CheckboxState `[x]`
---@field custom table<string, rubric.config.CustomCheckboxState|false> by the text between the brackets
---@field cycle string[] the states the checkbox toggle goes through, in order: each the text between the brackets

---@class rubric.config.Quotes
---@field enabled boolean
---@field glyph string the bar, shown in place of each `>`
---@field highlight string highlight group of the bar
---@field repeat_linebreak boolean repeat the bar on the screen lines of a wrapped line

---@class rubric.config.Callout
---@field glyph string shown in place of the `[!TYPE]` marker, before the title
---@field title string shown when the line has no title of its own
---@field highlight string highlight group of the glyph, the title and the quote bar

---@class rubric.config.Callouts
---@field enabled boolean
---@field note rubric.config.Callout
---@field tip rubric.config.Callout
---@field important rubric.config.Callout
---@field warning rubric.config.Callout
---@field caution rubric.config.Callout

---@class rubric.config.Rules
---@field enabled boolean
---@field glyph string repeated across the window
---@field highlight string highlight group of the line

---@class rubric.config.Code
---@field enabled boolean
---@field width "full"|"block" how far the band reaches: the window's right edge, or the block's longest line
---@field label boolean show the language on the opening fence's line
---@field label_icon boolean show the language's icon before the label, when an icon plugin is installed
---@field highlight string highlight group of the band
---@field label_highlight string highlight group of the language label
---@field syntax_fallback boolean color a block whose language has no parser with Vim's regex syntax
---@field aliases table<string, string|false> info-string language to tree-sitter parser; false removes a default

---@class rubric.config.Mermaid
---@field enabled boolean draw Mermaid diagrams as text
---@field node_highlight string highlight group of the boxes
---@field text_highlight string highlight group of the text in the boxes
---@field edge_highlight string highlight group of the lines and arrowheads
---@field hint_highlight string highlight group of the reason a diagram is not drawn

---@class rubric.config.Emphasis
---@field enabled boolean render emphasis
---@field italic string highlight group of `*text*` and `_text_`
---@field bold string highlight group of `**text**` and `__text__`
---@field strikethrough string highlight group of `~~text~~`

---@class rubric.config.InlineCode
---@field enabled boolean render inline code
---@field highlight string highlight group of the code, without its backticks

---@class rubric.config.Links
---@field enabled boolean render links, reference links and autolinks
---@field glyph string shown before the link's text
---@field highlight string highlight group of the glyph and the link's text

---@class rubric.config.Images
---@field enabled boolean render images
---@field glyph string shown before the image's alt text
---@field highlight string highlight group of the glyph and the alt text

---The characters of a table's border: each is one character, which must take one screen column
---(a table is left as text while one does not).
---@class rubric.config.TableBorder
---@field top_left string
---@field top string the top border
---@field top_mid string where the top border meets a column border
---@field top_right string
---@field left string where the line under the header meets the left border
---@field horizontal string the line under the header
---@field mid string where the line under the header crosses a column border
---@field right string where the line under the header meets the right border
---@field bottom_left string
---@field bottom string the bottom border
---@field bottom_mid string where the bottom border meets a column border
---@field bottom_right string
---@field vertical string the left and right borders, and the ones between columns

---@class rubric.config.Tables
---@field enabled boolean render tables
---@field auto_align boolean align the table under the cursor when insert mode is left (lua/rubric/align.lua)
---@field border rubric.config.TableBorder
---@field highlight string highlight group of the border
---@field header_highlight string highlight group of the header cells' text

---@class rubric.config.Scroll
---@field enabled boolean draw a table or a Mermaid diagram that does not fit a window that wraps its lines, cut to it with a scroll bar when it is wider
---@field bar_highlight string highlight group of the bar, its arrows and the `…` at a cut edge
---@field thumb_highlight string highlight group of the bar's thumb

---The key of each editing helper: the left side of a mapping, or `false` for no key.
---@class rubric.config.Keymaps
---@field checkbox string|false toggle the checkbox of a list item
---@field list_enter string|false in Insert mode, continue the list item or quote of the cursor line
---@field list_below string|false start a new list item or quote line below the cursor line
---@field list_above string|false start a new list item or quote line above the cursor line
---@field table_next string|false in a table, move to the next cell; adds a row after the last one
---@field table_prev string|false in a table, move to the previous cell
---@field scroll_left string|false scroll a table or a diagram wider than the window to the left
---@field scroll_right string|false scroll it to the right
---@field mermaid string|false open the Mermaid diagram under the cursor in a window of its own

---@class rubric.Config
---@field log_level string|integer log level name or vim.log.levels number
---@field enabled boolean render buffers of the listed filetypes when they open
---@field filetypes string[] filetypes whose buffers are rendered
---@field preset "unicode"|"nerd" the glyph set; a glyph set in the config wins over it
---@field headings rubric.config.Headings per level: glyph and highlight
---@field bullets rubric.config.Bullets bullet glyphs of unordered lists
---@field checkboxes rubric.config.Checkboxes task list items
---@field quotes rubric.config.Quotes block quote bars
---@field callouts rubric.config.Callouts GitHub callouts (`> [!NOTE]`)
---@field rules rubric.config.Rules horizontal rules
---@field code rubric.config.Code fenced and indented code blocks
---@field mermaid rubric.config.Mermaid Mermaid diagrams, drawn as text
---@field emphasis rubric.config.Emphasis italic, bold and strikethrough text
---@field inline_code rubric.config.InlineCode inline code
---@field links rubric.config.Links links, reference links and autolinks
---@field images rubric.config.Images images, shown as their alt text
---@field tables rubric.config.Tables pipe tables
---@field scroll rubric.config.Scroll what is wider than the window, cut to it with a scroll bar
---@field keymaps rubric.config.Keymaps keys of the editing helpers, set in rendered buffers

---@type rubric.Config
M.defaults = {
  log_level = "warn",
  enabled = true,
  filetypes = { "markdown" },
  preset = presets.DEFAULT,
  -- Plain Unicode glyphs, so any font shows them: the "unicode" preset. The other presets are in
  -- lua/rubric/presets.lua.
  headings = {
    h1 = { glyph = "◉ ", highlight = "RubricH1" },
    h2 = { glyph = "◎ ", highlight = "RubricH2" },
    h3 = { glyph = "○ ", highlight = "RubricH3" },
    h4 = { glyph = "◆ ", highlight = "RubricH4" },
    h5 = { glyph = "◇ ", highlight = "RubricH5" },
    h6 = { glyph = "• ", highlight = "RubricH6" },
  },
  bullets = { enabled = true, glyphs = { "•", "◦", "▪", "▫" }, highlight = "RubricBullet" },
  checkboxes = {
    enabled = true,
    unchecked = { glyph = "☐", highlight = "RubricCheckboxUnchecked" },
    checked = { glyph = "☑", highlight = "RubricCheckboxChecked" },
    custom = { ["-"] = { glyph = "⊟", highlight = "RubricCheckboxCustom" } },
    cycle = { " ", "x" },
  },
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
    width = "full",
    label = true,
    label_icon = false,
    highlight = "RubricCode",
    label_highlight = "RubricCodeLabel",
    syntax_fallback = true,
    -- Names people write after a fence that are not the name of the parser. The parsers are named
    -- as nvim-treesitter names them.
    aliases = {
      sh = "bash",
      shell = "bash",
      zsh = "bash",
      js = "javascript",
      jsx = "javascript",
      ts = "typescript",
      py = "python",
      rb = "ruby",
      rs = "rust",
      yml = "yaml",
      md = "markdown",
      golang = "go",
      cs = "c_sharp",
      csharp = "c_sharp",
      kt = "kotlin",
      viml = "vim",
      vimscript = "vim",
      jsonc = "json",
      docker = "dockerfile",
      ["c++"] = "cpp",
      ["c#"] = "c_sharp",
      ["f#"] = "fsharp",
    },
  },
  mermaid = {
    enabled = true,
    node_highlight = "RubricMermaidNode",
    text_highlight = "RubricMermaidText",
    edge_highlight = "RubricMermaidEdge",
    hint_highlight = "RubricMermaidHint",
  },
  emphasis = {
    enabled = true,
    italic = "RubricItalic",
    bold = "RubricBold",
    strikethrough = "RubricStrikethrough",
  },
  inline_code = { enabled = true, highlight = "RubricInlineCode" },
  links = { enabled = true, glyph = "↗ ", highlight = "RubricLink" },
  images = { enabled = true, glyph = "▨ ", highlight = "RubricImage" },
  tables = {
    enabled = true,
    auto_align = true,
    border = {
      top_left = "┌",
      top = "─",
      top_mid = "┬",
      top_right = "┐",
      left = "├",
      horizontal = "─",
      mid = "┼",
      right = "┤",
      bottom_left = "└",
      bottom = "─",
      bottom_mid = "┴",
      bottom_right = "┘",
      vertical = "│",
    },
    highlight = "RubricTableBorder",
    header_highlight = "RubricTableHeader",
  },
  scroll = { enabled = true, bar_highlight = "RubricScrollBar", thumb_highlight = "RubricScrollThumb" },
  keymaps = {
    checkbox = "<C-Space>",
    list_enter = "<CR>",
    list_below = "o",
    list_above = "O",
    table_next = "<Tab>",
    table_prev = "<S-Tab>",
    scroll_left = "zh",
    scroll_right = "zl",
    mermaid = false,
  },
}

---The callout types, in the order GitHub documents them. Each is a key of `callouts`.
M.CALLOUT_TYPES = { "note", "tip", "important", "warning", "caution" }

---The parts of a table's border. Each is a key of `tables.border`.
M.TABLE_BORDER_PARTS = {
  "top_left",
  "top",
  "top_mid",
  "top_right",
  "left",
  "horizontal",
  "mid",
  "right",
  "bottom_left",
  "bottom",
  "bottom_mid",
  "bottom_right",
  "vertical",
}

---@alias rubric.config.Validator string|string[]|fun(v: any): boolean, string?

---@class rubric.config.SchemaEntry
---@field type rubric.config.Validator passed to vim.validate
---@field optional? boolean the value may be nil (the option has no default)
---@field open? boolean keys below this path are user-defined and not reported as unknown
---@field desc? string|fun(): string what the option takes, for the validation error; a function is called when the error needs it

local function validate_level(v)
  return require("rubric.log").parse_level(v) ~= nil
end

-- A non-empty list of strings. An empty table would merge as a dictionary and keep the default.
local function validate_string_list(v)
  if type(v) ~= "table" or next(v) == nil or not vim.islist(v) then
    return false
  end
  for _, item in ipairs(v) do
    if type(item) ~= "string" then
      return false
    end
  end
  return true
end

local function validate_nonempty_string(v)
  return type(v) == "string" and v ~= ""
end

-- A non-empty list of non-empty strings.
local function validate_nonempty_string_list(v)
  return validate_string_list(v) and not vim.tbl_contains(v, "")
end

-- The states of the checkbox toggle: a non-empty list of texts that can stand between brackets.
local function validate_cycle(v)
  if not validate_nonempty_string_list(v) then
    return false
  end
  for _, state in ipairs(v) do
    if state:find("[%[%]\r\n]") then
      return false
    end
  end
  return true
end

-- The key of an editing helper: the left side of a mapping, or false for no key.
local function validate_key(v)
  return validate_nonempty_string(v) or v == false
end

local KEY_DESC = "a key (as in a mapping's left side), or false for no key"

-- A table of options. A non-empty list is not one: it would replace the default table whole
-- instead of merging into it.
local function validate_options(v)
  return type(v) == "table" and (next(v) == nil or not vim.islist(v))
end

local OPTIONS_DESC = "a table of options, not a list"

-- A custom checkbox state: its table of options, or false to remove a default one.
local function validate_custom_state(v)
  return validate_options(v) or v == false
end

-- The name of a glyph preset (lua/rubric/presets.lua).
local function validate_preset(v)
  return type(v) == "string" and vim.tbl_contains(presets.NAMES, v)
end

local PRESET_DESC = "one of "
  .. table.concat(
    vim.tbl_map(function(name)
      return ("%q"):format(name)
    end, presets.NAMES),
    ", "
  )

local function validate_code_width(v)
  return v == "full" or v == "block"
end

-- The alias table of code blocks. Its keys are the user's, and Neovim only looks up a language
-- name made of letters, digits and `_`, which rubric adds `+` and `#` to
-- (queries/markdown/injections.scm): any other key could never match.
local function validate_aliases(v)
  if not validate_options(v) then
    return false
  end
  for key in pairs(v) do
    if type(key) ~= "string" or not key:match("^[%w_+#]+$") then
      return false, ("invalid alias %q"):format(tostring(key))
    end
  end
  return true
end

-- The parser of an alias, or false to remove a default alias.
local function validate_alias(v)
  return validate_nonempty_string(v) or v == false
end

-- A part of a table's border: one character (a separator is concealed with its part, which
-- Neovim takes one character for). It must also take one screen column, which is not checked
-- here: that depends on 'ambiwidth' and setcellwidths(), which may be set after setup(). A table
-- is left as text while a part is wider (lua/rubric/elements/tables.lua).
local function validate_border_part(v)
  return type(v) == "string" and vim.fn.strcharlen(v) == 1
end

-- The longest name of a highlight group, in bytes (Neovim's MAX_SYN_NAME).
local MAX_HIGHLIGHT_NAME = 200

-- The name of a highlight group, as Neovim takes it: with any other one (E5248, E669, E1249)
-- every draw would fail. The group need not exist, as it may be defined after setup(). An empty
-- name is no highlight.
local function validate_highlight(v)
  return type(v) == "string" and #v <= MAX_HIGHLIGHT_NAME and not v:find("[^%w_.@-]")
end

local HIGHLIGHT_DESC = ("a highlight group name (letters, digits, _, ., @ and -, at most %d characters)"):format(
  MAX_HIGHLIGHT_NAME
)

---Schema keyed by dotted path. A `*` segment matches any key, e.g. "filetypes.*".
---@type table<string, rubric.config.SchemaEntry>
M.schema = {
  log_level = {
    type = validate_level,
    desc = 'one of "trace", "debug", "info", "warn", "error", "off", or a vim.log.levels number',
  },
  enabled = { type = "boolean" },
  filetypes = {
    type = validate_string_list,
    desc = "a non-empty list of filetype names (set enabled = false to render none)",
  },
  preset = { type = validate_preset, desc = PRESET_DESC },
  headings = { type = validate_options, desc = OPTIONS_DESC },
}

for level = 1, 6 do -- headings.h1 .. headings.h6
  local prefix = "headings.h" .. level
  M.schema[prefix] = { type = validate_options, desc = OPTIONS_DESC }
  M.schema[prefix .. ".glyph"] = { type = "string" }
  M.schema[prefix .. ".highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
end

M.schema.bullets = { type = validate_options, desc = OPTIONS_DESC }
M.schema["bullets.enabled"] = { type = "boolean" }
M.schema["bullets.glyphs"] = {
  type = validate_string_list,
  desc = "a non-empty list of glyphs, one per nesting level (set enabled = false to show the marks)",
}
M.schema["bullets.highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }

M.schema.checkboxes = { type = validate_options, desc = OPTIONS_DESC }
M.schema["checkboxes.enabled"] = { type = "boolean" }
M.schema["checkboxes.custom"] = { type = validate_options, desc = OPTIONS_DESC }
-- The keys of `custom` are the user's: `*` matches each. They are not "open": a misspelled
-- field of a state is still reported as unknown.
M.schema["checkboxes.custom.*"] = {
  type = validate_custom_state,
  desc = "a table of options (glyph, highlight, text_highlight), not a list, or false to remove the state",
}
M.schema["checkboxes.cycle"] = {
  type = validate_cycle,
  desc = 'a non-empty list of states, each the text between the brackets, e.g. { " ", "x" },'
    .. " with no bracket and no line break in it",
}
for _, prefix in ipairs({ "checkboxes.unchecked", "checkboxes.checked", "checkboxes.custom.*" }) do
  M.schema[prefix] = M.schema[prefix] or { type = validate_options, desc = OPTIONS_DESC }
  M.schema[prefix .. ".glyph"] = { type = "string" }
  M.schema[prefix .. ".highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
  M.schema[prefix .. ".text_highlight"] = { type = validate_highlight, optional = true, desc = HIGHLIGHT_DESC }
end

M.schema.quotes = { type = validate_options, desc = OPTIONS_DESC }
M.schema["quotes.enabled"] = { type = "boolean" }
M.schema["quotes.glyph"] = { type = "string" }
M.schema["quotes.highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
M.schema["quotes.repeat_linebreak"] = { type = "boolean" }

M.schema.callouts = { type = validate_options, desc = OPTIONS_DESC }
M.schema["callouts.enabled"] = { type = "boolean" }
for _, name in ipairs(M.CALLOUT_TYPES) do
  local prefix = "callouts." .. name
  M.schema[prefix] = { type = validate_options, desc = OPTIONS_DESC }
  M.schema[prefix .. ".glyph"] = { type = "string" }
  M.schema[prefix .. ".title"] = { type = "string" }
  M.schema[prefix .. ".highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
end

M.schema.rules = { type = validate_options, desc = OPTIONS_DESC }
M.schema["rules.enabled"] = { type = "boolean" }
-- The glyph is repeated to the window's width: an empty one cannot fill it.
M.schema["rules.glyph"] = { type = validate_nonempty_string, desc = "a non-empty string" }
M.schema["rules.highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }

M.schema.code = { type = validate_options, desc = OPTIONS_DESC }
M.schema["code.enabled"] = { type = "boolean" }
M.schema["code.width"] = { type = validate_code_width, desc = '"full" or "block"' }
M.schema["code.label"] = { type = "boolean" }
M.schema["code.label_icon"] = { type = "boolean" }
M.schema["code.highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
M.schema["code.label_highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
M.schema["code.syntax_fallback"] = { type = "boolean" }
M.schema["code.aliases"] = {
  type = validate_aliases,
  desc = "a table of aliases, not a list, whose keys are made of letters, digits, _, + and #",
}
M.schema["code.aliases.*"] = {
  type = validate_alias,
  desc = "the name of a tree-sitter parser, or false to remove the alias",
}

M.schema.mermaid = { type = validate_options, desc = OPTIONS_DESC }
M.schema["mermaid.enabled"] = { type = "boolean" }
M.schema["mermaid.node_highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
M.schema["mermaid.text_highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
M.schema["mermaid.edge_highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
M.schema["mermaid.hint_highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }

M.schema.emphasis = { type = validate_options, desc = OPTIONS_DESC }
M.schema["emphasis.enabled"] = { type = "boolean" }
M.schema["emphasis.italic"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
M.schema["emphasis.bold"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
M.schema["emphasis.strikethrough"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }

M.schema.inline_code = { type = validate_options, desc = OPTIONS_DESC }
M.schema["inline_code.enabled"] = { type = "boolean" }
M.schema["inline_code.highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }

M.schema.links = { type = validate_options, desc = OPTIONS_DESC }
M.schema["links.enabled"] = { type = "boolean" }
M.schema["links.glyph"] = { type = "string" }
M.schema["links.highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }

M.schema.images = { type = validate_options, desc = OPTIONS_DESC }
M.schema["images.enabled"] = { type = "boolean" }
M.schema["images.glyph"] = { type = "string" }
M.schema["images.highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }

M.schema.tables = { type = validate_options, desc = OPTIONS_DESC }
M.schema["tables.enabled"] = { type = "boolean" }
M.schema["tables.auto_align"] = { type = "boolean" }
M.schema["tables.border"] = { type = validate_options, desc = OPTIONS_DESC }
for _, part in ipairs(M.TABLE_BORDER_PARTS) do
  M.schema["tables.border." .. part] = {
    type = validate_border_part,
    desc = "one character",
  }
end
M.schema["tables.highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
M.schema["tables.header_highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }

M.schema.scroll = { type = validate_options, desc = OPTIONS_DESC }
M.schema["scroll.enabled"] = { type = "boolean" }
M.schema["scroll.bar_highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }
M.schema["scroll.thumb_highlight"] = { type = validate_highlight, desc = HIGHLIGHT_DESC }

-- One key per editing helper (lua/rubric/keymaps.lua).
M.schema.keymaps = { type = validate_options, desc = OPTIONS_DESC }
M.schema["keymaps.checkbox"] = { type = validate_key, desc = KEY_DESC }
M.schema["keymaps.list_enter"] = { type = validate_key, desc = KEY_DESC }
M.schema["keymaps.list_below"] = { type = validate_key, desc = KEY_DESC }
M.schema["keymaps.list_above"] = { type = validate_key, desc = KEY_DESC }
M.schema["keymaps.table_next"] = { type = validate_key, desc = KEY_DESC }
M.schema["keymaps.table_prev"] = { type = validate_key, desc = KEY_DESC }
M.schema["keymaps.scroll_left"] = { type = validate_key, desc = KEY_DESC }
M.schema["keymaps.scroll_right"] = { type = validate_key, desc = KEY_DESC }
M.schema["keymaps.mermaid"] = { type = validate_key, desc = KEY_DESC }

---@type rubric.Config|nil
local current
---@type table|nil
local last_user_opts

-- A non-empty list is a leaf value: it replaces, and its indexes are not option keys.
local function is_list(t)
  return type(t) == "table" and next(t) ~= nil and vim.islist(t)
end

local function is_dict(t)
  return type(t) == "table" and not is_list(t)
end

---Find the schema entry for an option path, trying exact keys before wildcards. The path is
---a list of segments rather than a dotted string, because user keys may contain dots.
---@param schema table<string, rubric.config.SchemaEntry>
---@param segments string[]
---@return rubric.config.SchemaEntry|nil
local function lookup(schema, segments)
  local exact = schema[table.concat(segments, ".")]
  if exact then
    return exact
  end
  for key, entry in pairs(schema) do
    local pattern = vim.split(key, ".", { plain = true })
    if #pattern == #segments then
      local match = true
      for i, seg in ipairs(pattern) do
        if seg ~= "*" and seg ~= segments[i] then
          match = false
          break
        end
      end
      if match then
        return entry
      end
    end
  end
  return nil
end

local function sorted_keys(t)
  local keys = vim.tbl_keys(t)
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  return keys
end

---Validate user options against a schema without changing any state.
---@param opts any user options
---@param schema? table<string, rubric.config.SchemaEntry> defaults to `M.schema`
---@return boolean ok
---@return string|nil err first validation error, prefixed with the dotted option path
---@return string[] unknown dotted paths of unknown options, sorted
function M.validate(opts, schema)
  schema = schema or M.schema
  local unknown = {}
  if type(opts) ~= "table" then
    return false, ("config: expected table, got %s"):format(type(opts)), unknown
  end

  local err
  local function walk(tbl, prefix, open)
    for _, key in ipairs(sorted_keys(tbl)) do
      local value = tbl[key]
      local segments = vim.list_extend(vim.deepcopy(prefix), { tostring(key) })
      local path = table.concat(segments, ".")
      local entry = lookup(schema, segments)
      if entry then
        local desc = entry.desc
        if type(desc) == "function" then
          desc = desc()
        end
        local ok, msg = pcall(vim.validate, path, value, entry.type, entry.optional, desc)
        if not ok then
          err = err or msg
        end
      elseif not open then
        unknown[#unknown + 1] = path
      end
      if is_dict(value) and (entry or open) then
        walk(value, segments, open or (entry ~= nil and entry.open == true))
      end
    end
  end
  walk(opts, {}, false)

  if err then
    return false, err, unknown
  end
  return true, nil, unknown
end

---Merge `src` into `dst` in place: dictionaries merge deeply, lists and scalars replace.
---@param dst table
---@param src table
---@return table dst
local function merge(dst, src)
  for key, value in pairs(src) do
    if is_dict(value) and is_dict(dst[key]) then
      merge(dst[key], value)
    else
      dst[key] = vim.deepcopy(value)
    end
  end
  return dst
end

---`opts` with the keys of its code block aliases in lower case, as the names of the defaults are
---and as a language name is matched: `SH = false` then removes the default `sh`. Of two keys
---that differ in case only, the lower-case one is kept.
---@param opts table valid options
---@return table
local function lower_alias_keys(opts)
  local aliases = type(opts.code) == "table" and opts.code.aliases
  if type(aliases) ~= "table" then
    return opts
  end
  local lowered = {}
  for _, key in ipairs(sorted_keys(aliases)) do
    lowered[key:lower()] = aliases[key]
  end
  opts = vim.deepcopy(opts)
  opts.code.aliases = lowered
  return opts
end

---Validate and apply user options over the defaults. Each call starts from the defaults
---again, so calling it twice does not stack. The glyphs of the preset go between the two: an
---option set by the user wins over the preset. On a validation error the previous config is
---kept and an error is shown. Unknown options produce one warning.
---@param opts? table user options
---@return boolean|nil ok
---@return string|nil err
function M.setup(opts)
  local util = require("rubric.util")
  if opts == nil then
    opts = {}
  end
  last_user_opts = vim.deepcopy(opts)
  local ok, err, unknown = M.validate(opts)
  if not ok then
    util.notify("invalid config: " .. err, vim.log.levels.ERROR)
    return nil, err
  end
  if #unknown > 0 then
    util.notify("unknown option(s): " .. table.concat(unknown, ", "), vim.log.levels.WARN)
  end
  local preset = presets.glyphs[opts.preset or presets.DEFAULT]
  current = merge(merge(vim.deepcopy(M.defaults), preset), lower_alias_keys(opts))
  return true
end

---Current configuration. Read-only by contract; returns the defaults if setup() never ran.
---@return rubric.Config
function M.get()
  if not current then
    current = vim.deepcopy(M.defaults)
  end
  return current
end

---The options last passed to setup(), valid or not, or nil. Used by :checkhealth.
---@return table|nil
function M.user_opts()
  return last_user_opts
end

return M
