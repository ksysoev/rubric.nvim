-- Config validation: valid, invalid and unknown options (lua/rubric/config.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

-- Call setup() in the child; return its results and the config after it.
local function setup(opts)
  return child.lua(
    [[
      local config = require("rubric.config")
      local ok, err = require("rubric").setup(...)
      return { ok = ok, err = err, log_level = config.get().log_level }
    ]],
    { opts }
  )
end

local function expect_contains(text, part)
  MiniTest.expect.no_equality(text:find(part, 1, true), nil)
end

T["setup()"] = MiniTest.new_set()

T["setup()"]["applies valid options"] = function()
  local res = setup({ log_level = "info" })
  eq(res.ok, true)
  eq(res.log_level, "info")
  eq(helpers.notifications(child), {})
end

T["setup()"]["accepts a vim.log.levels number"] = function()
  local res = setup({ log_level = vim.log.levels.ERROR })
  eq(res.ok, true)
  eq(res.log_level, vim.log.levels.ERROR)
  eq(helpers.notifications(child), {})
end

T["setup()"]["without options uses the defaults"] = function()
  local res = setup(nil)
  eq(res.ok, true)
  eq(res.log_level, "warn")
  eq(helpers.notifications(child), {})
end

T["setup()"]["rejects an invalid value and keeps the previous config"] = function()
  setup({ log_level = "debug" })
  local res = setup({ log_level = "loud" })
  eq(res.ok, nil)
  expect_contains(res.err, "log_level")
  eq(res.log_level, "debug")

  local notes = helpers.notifications(child)
  eq(#notes, 1)
  eq(notes[1].level, vim.log.levels.ERROR)
  expect_contains(notes[1].msg, "[rubric] invalid config: log_level")
end

T["setup()"]["rejects options that are not a table"] = function()
  local res = setup("info")
  eq(res.ok, nil)
  eq(res.err, "config: expected table, got string")
  eq(helpers.notifications(child)[1].level, vim.log.levels.ERROR)
end

T["setup()"]["warns once about unknown options"] = function()
  local res = setup({ log_level = "info", nope = 1, deep = { er = true } })
  eq(res.ok, true)
  eq(res.log_level, "info")
  eq(helpers.notifications(child), {
    { msg = "[rubric] unknown option(s): deep, nope", level = vim.log.levels.WARN },
  })
end

T["setup()"]["merges the rendering options"] = function()
  local config = child.lua([[
      require("rubric").setup({ enabled = false, filetypes = { "quarto" }, headings = { h3 = { glyph = "3 " } } })
      return require("rubric.config").get()
    ]])
  eq(config.enabled, false)
  eq(config.filetypes, { "quarto" })
  eq(config.headings.h3, { glyph = "3 ", highlight = "RubricH3" })
  eq(config.headings.h1, { glyph = "◉ ", highlight = "RubricH1" })
  eq(helpers.notifications(child), {})
end

T["setup()"]["defaults of the rendering options"] = function()
  local config = child.lua_get('require("rubric.config").get()')
  eq(config.enabled, true)
  eq(config.filetypes, { "markdown" })
  local glyphs = {}
  for level = 1, 6 do
    glyphs[level] = config.headings["h" .. level].glyph
    eq(config.headings["h" .. level].highlight, "RubricH" .. level)
  end
  eq(glyphs, { "◉ ", "◎ ", "○ ", "◆ ", "◇ ", "• " })
end

T["setup()"]["defaults of the list, quote, callout and rule options"] = function()
  local config = child.lua_get('require("rubric.config").get()')
  eq(config.bullets, { enabled = true, glyphs = { "•", "◦", "▪", "▫" }, highlight = "RubricBullet" })
  eq(config.checkboxes, {
    enabled = true,
    unchecked = { glyph = "☐", highlight = "RubricCheckboxUnchecked" },
    checked = { glyph = "☑", highlight = "RubricCheckboxChecked" },
    custom = { ["-"] = { glyph = "⊟", highlight = "RubricCheckboxCustom" } },
    cycle = { " ", "x" },
  })
  eq(config.quotes, { enabled = true, glyph = "┃", highlight = "RubricQuote", repeat_linebreak = false })
  eq(config.callouts.enabled, true)
  local titles = {}
  for _, name in ipairs({ "note", "tip", "important", "warning", "caution" }) do
    titles[#titles + 1] = config.callouts[name].glyph .. config.callouts[name].title
  end
  eq(titles, { "ℹ Note", "✦ Tip", "❖ Important", "⚠ Warning", "✖ Caution" })
  eq(config.rules, { enabled = true, glyph = "─", highlight = "RubricRule" })
end

T["setup()"]["merges the list, quote, callout and rule options"] = function()
  local config = child.lua([[
      require("rubric").setup({
        bullets = { glyphs = { "*" } },
        checkboxes = {
          checked = { text_highlight = "Comment" },
          custom = { ["-"] = false, ["a.b"] = { glyph = "!" } },
        },
        quotes = { repeat_linebreak = true },
        callouts = { tip = { title = "Hint" } },
        rules = { glyph = "=" },
      })
      return require("rubric.config").get()
    ]])
  -- A list replaces the default one.
  eq(config.bullets, { enabled = true, glyphs = { "*" }, highlight = "RubricBullet" })
  eq(config.checkboxes.checked, { glyph = "☑", highlight = "RubricCheckboxChecked", text_highlight = "Comment" })
  eq(config.checkboxes.unchecked, { glyph = "☐", highlight = "RubricCheckboxUnchecked" })
  -- Custom states are the user's keys: none is reported as unknown, a dot in one is no path.
  eq(config.checkboxes.custom, { ["-"] = false, ["a.b"] = { glyph = "!" } })
  eq(config.quotes.repeat_linebreak, true)
  eq(config.callouts.tip, { glyph = "✦ ", title = "Hint", highlight = "RubricCalloutTip" })
  eq(config.rules, { enabled = true, glyph = "=", highlight = "RubricRule" })
  eq(helpers.notifications(child), {})
end

T["setup()"]["merges the code block aliases by their lower-case names"] = function()
  local aliases = child.lua([[
      require("rubric").setup({ code = { aliases = { SH = false, JS = "tsx", Mine = "lua" } } })
      return require("rubric.config").get().code.aliases
    ]])
  -- A language is matched in any case, so a key in capitals is the default in lower case.
  eq(aliases.sh, false)
  eq(aliases.js, "tsx")
  eq(aliases.mine, "lua")
  eq({ aliases.SH, aliases.JS, aliases.Mine }, {})
  eq(aliases.zsh, "bash")
  -- What setup() was given is kept as it was (:checkhealth shows it).
  eq(child.lua_get('require("rubric.config").user_opts().code.aliases.JS'), "tsx")
  eq(helpers.notifications(child), {})
end

T["setup()"]["defaults of the code block options"] = function()
  local code = child.lua_get('require("rubric.config").get().code')
  local aliases = code.aliases
  code.aliases = nil
  eq(code, {
    enabled = true,
    width = "full",
    label = true,
    label_icon = false,
    highlight = "RubricCode",
    label_highlight = "RubricCodeLabel",
    syntax_fallback = true,
  })
  eq(aliases.sh, "bash")
  eq(aliases.js, "javascript")
  eq(aliases.yml, "yaml")
  -- No alias names itself: that would be no alias.
  for alias, parser in pairs(aliases) do
    MiniTest.expect.no_equality(alias, parser)
    eq({ alias, alias:match("^[%l%d_+#]+$") }, { alias, alias })
  end
end

T["setup()"]["merges the code block options"] = function()
  local config = child.lua([[
      require("rubric").setup({
        code = {
          width = "block",
          label = false,
          syntax_fallback = false,
          aliases = { sh = false, js = "typescript", mine = "lua" },
        },
      })
      return require("rubric.config").get()
    ]])
  eq(config.code.width, "block")
  eq(config.code.label, false)
  eq(config.code.syntax_fallback, false)
  eq(config.code.highlight, "RubricCode")
  -- The user's aliases are added to the defaults; false stays, and marks a removed one.
  eq(config.code.aliases.sh, false)
  eq(config.code.aliases.js, "typescript")
  eq(config.code.aliases.mine, "lua")
  eq(config.code.aliases.zsh, "bash")
  eq(helpers.notifications(child), {})
end

T["setup()"]["defaults of the Mermaid options"] = function()
  eq(child.lua_get('require("rubric.config").get().mermaid'), {
    enabled = true,
    node_highlight = "RubricMermaidNode",
    text_highlight = "RubricMermaidText",
    edge_highlight = "RubricMermaidEdge",
    hint_highlight = "RubricMermaidHint",
  })
end

T["setup()"]["merges the Mermaid options"] = function()
  local config = child.lua([[
      require("rubric").setup({ mermaid = { enabled = false, edge_highlight = "Comment" } })
      return require("rubric.config").get()
    ]])
  eq(config.mermaid, {
    enabled = false,
    node_highlight = "RubricMermaidNode",
    text_highlight = "RubricMermaidText",
    edge_highlight = "Comment",
    hint_highlight = "RubricMermaidHint",
  })
  eq(helpers.notifications(child), {})
end

T["setup()"]["rejects an alias whose name Neovim cannot look up"] = function()
  local res = setup({ code = { aliases = { ["{.python}"] = "python" } } })
  eq(res.ok, nil)
  expect_contains(res.err, "code.aliases")
  expect_contains(res.err, 'invalid alias "{.python}"')
  eq(helpers.notifications(child)[1].level, vim.log.levels.ERROR)
end

T["setup()"]["rejects a list where a table of options is expected and keeps the previous config"] = function()
  local cases = {
    { name = "headings", opts = { headings = { "x" } }, path = "headings" },
    { name = "headings.h1", opts = { headings = { h1 = { "x" } } }, path = "headings.h1" },
    { name = "headings.h6", opts = { headings = { h6 = { "x" } } }, path = "headings.h6" },
    { name = "bullets", opts = { bullets = { "x" } }, path = "bullets" },
    { name = "checkboxes", opts = { checkboxes = { "x" } }, path = "checkboxes" },
    { name = "checkboxes.unchecked", opts = { checkboxes = { unchecked = { "x" } } }, path = "checkboxes.unchecked" },
    { name = "checkboxes.checked", opts = { checkboxes = { checked = { "x" } } }, path = "checkboxes.checked" },
    { name = "checkboxes.custom", opts = { checkboxes = { custom = { "x" } } }, path = "checkboxes.custom" },
    {
      name = "a custom checkbox state",
      opts = { checkboxes = { custom = { ["!"] = { "x" } } } },
      path = "checkboxes.custom.!",
    },
    { name = "quotes", opts = { quotes = { "x" } }, path = "quotes" },
    { name = "callouts", opts = { callouts = { "x" } }, path = "callouts" },
    { name = "callouts.note", opts = { callouts = { note = { "x" } } }, path = "callouts.note" },
    { name = "callouts.caution", opts = { callouts = { caution = { "x" } } }, path = "callouts.caution" },
    { name = "rules", opts = { rules = { "x" } }, path = "rules" },
    { name = "code", opts = { code = { "x" } }, path = "code" },
    { name = "code.aliases", opts = { code = { aliases = { "bash" } } }, path = "code.aliases" },
    { name = "mermaid", opts = { mermaid = { "x" } }, path = "mermaid" },
    { name = "emphasis", opts = { emphasis = { "x" } }, path = "emphasis" },
    { name = "inline_code", opts = { inline_code = { "x" } }, path = "inline_code" },
    { name = "links", opts = { links = { "x" } }, path = "links" },
    { name = "images", opts = { images = { "x" } }, path = "images" },
    { name = "tables", opts = { tables = { "x" } }, path = "tables" },
    { name = "scroll", opts = { scroll = { "x" } }, path = "scroll" },
    { name = "tables.border", opts = { tables = { border = { "│" } } }, path = "tables.border" },
  }

  local previous = child.lua([[
      require("rubric").setup({ log_level = "debug", bullets = { glyphs = { "*" } } })
      return require("rubric.config").get()
    ]])
  for _, case in ipairs(cases) do
    local res = child.lua(
      [[
        local ok, err = require("rubric").setup(...)
        return { ok = ok, err = err, config = require("rubric.config").get() }
      ]],
      { case.opts }
    )
    eq({ case.name, res.ok }, { case.name, nil })
    expect_contains(res.err, case.path .. ": expected")
    expect_contains(res.err, "not a list")
    eq({ case.name, res.config }, { case.name, previous })
  end

  local notes = helpers.notifications(child)
  eq(#notes, #cases)
  for _, note in ipairs(notes) do
    eq(note.level, vim.log.levels.ERROR)
  end
end

T["setup()"]["defaults of the inline options"] = function()
  local config = child.lua_get('require("rubric.config").get()')
  eq(config.emphasis, {
    enabled = true,
    italic = "RubricItalic",
    bold = "RubricBold",
    strikethrough = "RubricStrikethrough",
  })
  eq(config.inline_code, { enabled = true, highlight = "RubricInlineCode" })
  eq(config.links, { enabled = true, glyph = "↗ ", highlight = "RubricLink" })
  eq(config.images, { enabled = true, glyph = "▨ ", highlight = "RubricImage" })
end

T["setup()"]["defaults and merge of the table options"] = function()
  local border = {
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
  }
  eq(child.lua_get('require("rubric.config").get()').tables, {
    enabled = true,
    auto_align = true,
    border = border,
    highlight = "RubricTableBorder",
    header_highlight = "RubricTableHeader",
  })
  -- Every part of the border has a schema entry and a default.
  local parts = child.lua_get('require("rubric.config").TABLE_BORDER_PARTS')
  table.sort(parts)
  local keys = vim.tbl_keys(border)
  table.sort(keys)
  eq(parts, keys)
  local config = child.lua([[
      require("rubric").setup({ tables = { border = { vertical = "┃" }, header_highlight = "Title" } })
      return require("rubric.config").get()
    ]])
  border.vertical = "┃"
  eq(config.tables, {
    enabled = true,
    auto_align = true,
    border = border,
    highlight = "RubricTableBorder",
    header_highlight = "Title",
  })
  eq(helpers.notifications(child), {})
end

T["setup()"]["merges the inline options"] = function()
  local config = child.lua([[
      require("rubric").setup({
        emphasis = { bold = "Error" },
        inline_code = { enabled = false },
        links = { glyph = "> " },
        images = { highlight = "Special" },
      })
      return require("rubric.config").get()
    ]])
  eq(
    config.emphasis,
    { enabled = true, italic = "RubricItalic", bold = "Error", strikethrough = "RubricStrikethrough" }
  )
  eq(config.inline_code, { enabled = false, highlight = "RubricInlineCode" })
  eq(config.links, { enabled = true, glyph = "> ", highlight = "RubricLink" })
  eq(config.images, { enabled = true, glyph = "▨ ", highlight = "Special" })
  eq(helpers.notifications(child), {})
end

T["setup()"]["defaults of the editing options"] = function()
  local config = child.lua_get('require("rubric.config").get()')
  eq(config.keymaps, {
    checkbox = "<C-Space>",
    list_enter = "<CR>",
    list_below = "o",
    list_above = "O",
    table_next = "<Tab>",
    table_prev = "<S-Tab>",
    scroll_left = "zh",
    scroll_right = "zl",
    mermaid = false,
  })
  eq(config.checkboxes.cycle, { " ", "x" })
end

T["setup()"]["merges the editing options"] = function()
  local config = child.lua([[
      require("rubric").setup({
        keymaps = { checkbox = false, list_enter = "<S-CR>", list_above = false, table_prev = false },
        checkboxes = { cycle = { " ", "x", "-" } },
      })
      return require("rubric.config").get()
    ]])
  eq(config.keymaps, {
    checkbox = false,
    list_enter = "<S-CR>",
    list_below = "o",
    list_above = false,
    table_next = "<Tab>",
    table_prev = false,
    scroll_left = "zh",
    scroll_right = "zl",
    mermaid = false,
  })
  -- A list replaces the default.
  eq(config.checkboxes.cycle, { " ", "x", "-" })
  eq(config.checkboxes.enabled, true)
  eq(helpers.notifications(child), {})
end

T["setup()"]["rejects a key that is not a string or false and keeps the previous config"] = function()
  setup({ log_level = "debug" })
  local res = setup({ keymaps = { checkbox = true } })
  eq(res.ok, nil)
  expect_contains(res.err, "keymaps.checkbox")
  expect_contains(res.err, "a key (as in a mapping's left side), or false for no key")
  eq(res.log_level, "debug")
  eq(child.lua_get('require("rubric.config").get().keymaps'), {
    checkbox = "<C-Space>",
    list_enter = "<CR>",
    list_below = "o",
    list_above = "O",
    table_next = "<Tab>",
    table_prev = "<S-Tab>",
    scroll_left = "zh",
    scroll_right = "zl",
    mermaid = false,
  })
  local notes = helpers.notifications(child)
  eq(#notes, 1)
  eq(notes[1].level, vim.log.levels.ERROR)
  expect_contains(notes[1].msg, "[rubric] invalid config: keymaps.checkbox")
end

T["validate()"] = MiniTest.new_set()

T["validate()"]["checks the editing options"] = function()
  local function validate(opts)
    return child.lua(
      [[
        local ok, err, unknown = require("rubric.config").validate(...)
        return { ok = ok, err = err, unknown = unknown }
      ]],
      { opts }
    )
  end

  local invalid = {
    { keymaps = true },
    { keymaps = { "<C-Space>" } },
    { keymaps = { checkbox = true } },
    { keymaps = { checkbox = "" } },
    { keymaps = { checkbox = 1 } },
    { keymaps = { checkbox = { "<C-Space>" } } },
    { keymaps = { list_enter = true } },
    { keymaps = { list_enter = "" } },
    { keymaps = { list_below = 1 } },
    { keymaps = { list_above = { "O" } } },
    { keymaps = { table_next = 1 } },
    { keymaps = { table_prev = true } },
    { keymaps = { scroll_left = 1 } },
    { keymaps = { scroll_right = true } },
    { keymaps = { mermaid = true } },
    { checkboxes = { cycle = {} } },
    { checkboxes = { cycle = "x" } },
    { checkboxes = { cycle = { " ", 1 } } },
    { checkboxes = { cycle = { " ", "" } } },
    { checkboxes = { cycle = { a = "x" } } },
    -- A state is the text between the brackets: no bracket, no line break.
    { checkboxes = { cycle = { " ", "[x]" } } },
    { checkboxes = { cycle = { " ", "x]" } } },
    { checkboxes = { cycle = { " ", "[" } } },
    { checkboxes = { cycle = { " ", "a\nb" } } },
    { checkboxes = { cycle = { " ", "a\rb" } } },
  }
  for _, opts in ipairs(invalid) do
    eq({ opts, validate(opts).ok }, { opts, false })
  end

  local valid = {
    { keymaps = {} },
    { keymaps = { checkbox = false } },
    { keymaps = { checkbox = "<leader>x" } },
    { keymaps = { list_enter = false, list_below = false, list_above = false } },
    { keymaps = { table_next = false, table_prev = "<C-h>" } },
    { keymaps = { scroll_left = "<S-Left>", scroll_right = false } },
    { keymaps = { mermaid = "<leader>m" } },
    { keymaps = { list_enter = "<S-CR>", list_below = "<leader>o", list_above = "<leader>O" } },
    { checkboxes = { cycle = { "x" } } },
    { checkboxes = { cycle = { " ", "x", "-", "wip" } } },
  }
  for _, opts in ipairs(valid) do
    eq({ opts, validate(opts) }, { opts, { ok = true, unknown = {} } })
  end

  eq(validate({ keymaps = { foo = "x", checkbox = false } }), { ok = true, unknown = { "keymaps.foo" } })
end

T["validate()"]["checks the list, quote, callout and rule options"] = function()
  local function validate(opts)
    return child.lua(
      [[
        local ok, err, unknown = require("rubric.config").validate(...)
        return { ok = ok, err = err, unknown = unknown }
      ]],
      { opts }
    )
  end

  local invalid = {
    { bullets = true },
    { bullets = { enabled = "no" } },
    { bullets = { glyphs = {} } },
    { bullets = { glyphs = "•" } },
    { bullets = { glyphs = { "•", 1 } } },
    { bullets = { highlight = 1 } },
    { checkboxes = { enabled = 1 } },
    { checkboxes = { unchecked = { glyph = 1 } } },
    { checkboxes = { checked = { highlight = false } } },
    { checkboxes = { checked = { text_highlight = 1 } } },
    { checkboxes = { custom = "x" } },
    { checkboxes = { custom = { ["!"] = "x" } } },
    -- Only `false` removes a state.
    { checkboxes = { custom = { ["!"] = true } } },
    { checkboxes = { custom = { ["!"] = { glyph = 1 } } } },
    { checkboxes = { custom = { ["!"] = { text_highlight = 1 } } } },
    { quotes = { enabled = 1 } },
    { quotes = { glyph = 1 } },
    { quotes = { highlight = 1 } },
    { quotes = { repeat_linebreak = "yes" } },
    { callouts = { enabled = 1 } },
    { callouts = { note = "x" } },
    { callouts = { note = { glyph = 1 } } },
    { callouts = { tip = { title = 1 } } },
    { callouts = { caution = { highlight = 1 } } },
    { rules = { enabled = 1 } },
    { rules = { glyph = "" } },
    { rules = { glyph = 1 } },
    { rules = { highlight = 1 } },
  }
  for _, opts in ipairs(invalid) do
    local res = validate(opts)
    eq({ opts, res.ok }, { opts, false })
    eq(res.unknown, {})
  end

  local valid = {
    { bullets = { enabled = false, glyphs = { "" }, highlight = "X" } },
    { checkboxes = { checked = { glyph = "v", highlight = "X", text_highlight = "Y" } } },
    { checkboxes = { custom = { ["-"] = false, ["!"] = { glyph = "‼", highlight = "X", text_highlight = "Y" } } } },
    { checkboxes = { custom = { ["a.b"] = { glyph = "!" } } } },
    { quotes = { enabled = false, glyph = "", highlight = "X", repeat_linebreak = true } },
    { callouts = { enabled = false, warning = { glyph = "", title = "", highlight = "X" } } },
    { rules = { enabled = false, glyph = "=", highlight = "X" } },
    -- An empty table is a table of options: it changes nothing.
    { bullets = {}, checkboxes = { custom = { ["!"] = {} } }, callouts = { note = {} }, rules = {} },
  }
  for _, opts in ipairs(valid) do
    eq({ opts, validate(opts) }, { opts, { ok = true, unknown = {} } })
  end

  -- A wrong key is unknown, in a custom state too; a callout type rubric does not know is one.
  eq(
    validate({
      bullets = { glyph = "•" },
      checkboxes = { custom = { ["!"] = { icon = "x" } }, partial = {} },
      callouts = { info = { glyph = "i" } },
      rules = { width = 3 },
    }).unknown,
    { "bullets.glyph", "callouts.info", "checkboxes.custom.!.icon", "checkboxes.partial", "rules.width" }
  )
end

T["validate()"]["checks the code block options"] = function()
  local function validate(opts)
    return child.lua(
      [[
        local ok, err, unknown = require("rubric.config").validate(...)
        return { ok = ok, err = err, unknown = unknown }
      ]],
      { opts }
    )
  end

  local invalid = {
    { code = true },
    { code = { enabled = 1 } },
    { code = { width = "wide" } },
    { code = { width = 80 } },
    { code = { label = "lua" } },
    { code = { label_icon = "lua" } },
    { code = { label_icon = 1 } },
    { code = { highlight = 1 } },
    { code = { label_highlight = false } },
    { code = { syntax_fallback = "yes" } },
    { code = { syntax_fallback = 1 } },
    { code = { aliases = "sh" } },
    { code = { aliases = { sh = 1 } } },
    { code = { aliases = { sh = "" } } },
    -- Only `false` removes an alias.
    { code = { aliases = { sh = true } } },
    { code = { aliases = { sh = { "bash" } } } },
    { code = { aliases = { [".python"] = "python" } } },
    { code = { aliases = { ["objective-c"] = "objc" } } },
    { code = { aliases = { [""] = "lua" } } },
  }
  for _, opts in ipairs(invalid) do
    local res = validate(opts)
    eq({ opts, res.ok }, { opts, false })
    eq(res.unknown, {})
  end

  local valid = {
    { code = { enabled = false, width = "block", label = false, highlight = "X", label_highlight = "Y" } },
    { code = { width = "full" } },
    { code = { label_icon = true } },
    { code = { label_icon = false } },
    { code = { syntax_fallback = false } },
    { code = { aliases = { sh = false, objective_c = "objc", F90 = "fortran" } } },
    { code = { aliases = { ["c++"] = "cpp", ["F#"] = false } } },
    { code = {} },
    { code = { aliases = {} } },
  }
  for _, opts in ipairs(valid) do
    eq({ opts, validate(opts) }, { opts, { ok = true, unknown = {} } })
  end

  eq(validate({ code = { icon = true, aliases = { sh = "bash" } } }).unknown, { "code.icon" })
end

T["validate()"]["checks the Mermaid options"] = function()
  local function validate(opts)
    return child.lua(
      [[
        local ok, err, unknown = require("rubric.config").validate(...)
        return { ok = ok, err = err, unknown = unknown }
      ]],
      { opts }
    )
  end

  local invalid = {
    { mermaid = true },
    { mermaid = { enabled = "yes" } },
    { mermaid = { node_highlight = 1 } },
    { mermaid = { text_highlight = false } },
    { mermaid = { edge_highlight = {} } },
    { mermaid = { hint_highlight = 0 } },
  }
  for _, opts in ipairs(invalid) do
    local res = validate(opts)
    eq({ opts, res.ok }, { opts, false })
    eq(res.unknown, {})
  end
  expect_contains(validate({ mermaid = { enabled = "yes" } }).err, "mermaid.enabled")

  local valid = {
    { mermaid = {} },
    { mermaid = { enabled = false } },
    { mermaid = { node_highlight = "A", text_highlight = "B", edge_highlight = "C", hint_highlight = "D" } },
  }
  for _, opts in ipairs(valid) do
    eq(validate(opts), { ok = true, unknown = {} })
  end
  eq(validate({ mermaid = { theme = "dark" } }).unknown, { "mermaid.theme" })
end

T["validate()"]["checks the options of the scroll view"] = function()
  local function validate(opts)
    return child.lua(
      [[
        local ok, err, unknown = require("rubric.config").validate(...)
        return { ok = ok, err = err, unknown = unknown }
      ]],
      { opts }
    )
  end

  local invalid = {
    { scroll = true },
    { scroll = { enabled = "yes" } },
    { scroll = { bar_highlight = 1 } },
    { scroll = { thumb_highlight = false } },
  }
  for _, opts in ipairs(invalid) do
    eq({ opts, validate(opts).ok }, { opts, false })
  end
  local valid = { scroll = { enabled = false, bar_highlight = "A", thumb_highlight = "B" } }
  eq(validate(valid), { ok = true, unknown = {} })
  eq(validate({ scroll = { step = 3 } }).unknown, { "scroll.step" })
end

T["validate()"]["returns ok, the first error and the unknown paths"] = function()
  local function validate(opts)
    return child.lua(
      [[
        local ok, err, unknown = require("rubric.config").validate(...)
        return { ok = ok, err = err, unknown = unknown }
      ]],
      { opts }
    )
  end

  eq(validate({ log_level = 2 }), { ok = true, unknown = {} })
  eq(validate({ log_level = 9 }).ok, false)
  eq(validate({ a = { b = 1 }, c = 2 }), { ok = true, unknown = { "a", "c" } })
  eq(validate({ enabled = "yes" }).ok, false)
  eq(validate({ filetypes = "markdown" }).ok, false)
  eq(validate({ filetypes = {} }).ok, false)
  eq(validate({ filetypes = { "markdown", 1 } }).ok, false)
  eq(validate({ headings = { h1 = { glyph = 1 } } }).ok, false)
  eq(validate({ headings = { h7 = { glyph = "7" }, h1 = { icon = "x" } } }), {
    ok = true,
    unknown = { "headings.h1.icon", "headings.h7" },
  })
  -- The inline options: wrong types, then unknown keys.
  eq(validate({ emphasis = false }).ok, false)
  eq(validate({ emphasis = { enabled = "no" } }).ok, false)
  eq(validate({ emphasis = { italic = 1 } }).ok, false)
  eq(validate({ emphasis = { bold = {} } }).ok, false)
  eq(validate({ emphasis = { strikethrough = true } }).ok, false)
  eq(validate({ inline_code = { enabled = 1 } }).ok, false)
  eq(validate({ inline_code = { highlight = 1 } }).ok, false)
  eq(validate({ links = { enabled = "yes" } }).ok, false)
  eq(validate({ links = { glyph = 1 } }).ok, false)
  eq(validate({ links = { highlight = false } }).ok, false)
  eq(validate({ images = "off" }).ok, false)
  eq(validate({ images = { glyph = {} } }).ok, false)
  eq(validate({ images = { highlight = 2 } }).ok, false)
  eq(
    validate({
      emphasis = { underline = "x" },
      inline_code = { glyph = "x" },
      links = { icon = "x" },
      images = { enabled = false, size = 1 },
    }),
    { ok = true, unknown = { "emphasis.underline", "images.size", "inline_code.glyph", "links.icon" } }
  )
  -- The table options: a part of the border is one character (its width on the screen is checked
  -- when a table is drawn).
  eq(validate({ tables = false }).ok, false)
  eq(validate({ tables = { enabled = 1 } }).ok, false)
  eq(validate({ tables = { auto_align = 1 } }).ok, false)
  eq(validate({ tables = { auto_align = "yes" } }).ok, false)
  eq(validate({ tables = { auto_align = false } }), { ok = true, unknown = {} })
  eq(validate({ tables = { highlight = {} } }).ok, false)
  eq(validate({ tables = { header_highlight = 1 } }).ok, false)
  eq(validate({ tables = { border = "single" } }).ok, false)
  for _, part in ipairs({ "", "--", 1 }) do
    local border = validate({ tables = { border = { top = part } } })
    eq({ part, border.ok }, { part, false })
    expect_contains(border.err, "tables.border.top: expected one character")
  end
  eq(validate({ tables = { border = { top = "═", mid = "╬", left = "漢" } } }), { ok = true, unknown = {} })
  eq(validate({ tables = { border = { diagonal = "x" }, width = 1 } }), {
    ok = true,
    unknown = { "tables.border.diagonal", "tables.width" },
  })
  -- Unknown options are reported even when another option is invalid.
  local res = validate({ log_level = "loud", x = 1 })
  eq(res.ok, false)
  expect_contains(res.err, "log_level")
  eq(res.unknown, { "x" })
end

-- The options that take a highlight group: those of the defaults, found by their value, and the
-- ones that have no default. Each is a list of keys.
local function highlight_options()
  local paths = {
    { "checkboxes", "unchecked", "text_highlight" },
    { "checkboxes", "checked", "text_highlight" },
    { "checkboxes", "custom", "!", "highlight" },
    { "checkboxes", "custom", "!", "text_highlight" },
  }
  local function walk(tbl, prefix)
    for key, value in pairs(tbl) do
      local path = vim.list_extend(vim.deepcopy(prefix), { key })
      if type(value) == "table" then
        walk(value, path)
      elseif type(value) == "string" and value:find("^Rubric") then
        paths[#paths + 1] = path
      end
    end
  end
  walk(child.lua_get('require("rubric.config").defaults'), {})
  return paths
end

T["highlight options"] = MiniTest.new_set()

T["highlight options"]["reject an invalid group name and keep the previous config"] = function()
  local previous = child.lua([[
      require("rubric").setup({ log_level = "debug" })
      return require("rubric.config").get()
    ]])
  local paths = highlight_options()
  -- The walk found the options of the defaults: 6 headings and the other elements'.
  eq(#paths > 25, true)
  for _, path in ipairs(paths) do
    local name = table.concat(path, ".")
    local opts = {}
    local tbl = opts
    for i = 1, #path - 1 do
      tbl[path[i]] = {}
      tbl = tbl[path[i]]
    end
    tbl[path[#path]] = "has space"
    local res = child.lua(
      [[
        local ok, err = require("rubric").setup(...)
        return { ok = ok, err = err, config = require("rubric.config").get() }
      ]],
      { opts }
    )
    eq({ name, res.ok }, { name, nil })
    expect_contains(res.err, name .. ": expected a highlight group name")
    eq({ name, res.config }, { name, previous })
  end
end

T["highlight options"]["accept the names Neovim accepts, and no other"] = function()
  local names = { "", "NONE", "1a", "@markup.list", "Foo-bar_1", "é", ("a"):rep(200), ("a"):rep(201) }
  for byte = 1, 127 do
    names[#names + 1] = "A" .. string.char(byte)
  end
  local res = child.lua(
    [[
      local buf = vim.api.nvim_create_buf(false, true)
      local ns = vim.api.nvim_create_namespace("test")
      local out = {}
      for i, name in ipairs(...) do
        -- An error in the name is raised only inside a :try.
        vim.g.test_name = name
        vim.g.test_ids = { buf, ns }
        local neovim = pcall(
          vim.cmd,
          "try | call nvim_buf_set_extmark(g:test_ids[0], g:test_ids[1], 0, 0, #{end_row: 0, hl_group: g:test_name})"
            .. " | catch | throw v:exception | endtry"
        )
        local rubric = require("rubric.config").validate({ links = { highlight = name } })
        out[i] = { neovim = neovim, rubric = rubric }
      end
      return out
    ]],
    { names }
  )
  local accepted = 0
  for i, name in ipairs(names) do
    eq({ name, res[i].rubric }, { name, res[i].neovim })
    accepted = accepted + (res[i].rubric and 1 or 0)
  end
  -- Letters, digits and `_.@-`, and all the names of the list but "é" and the one too long.
  eq(accepted, 26 * 2 + 10 + 4 + 6)
end

T["highlight options"]["leave a buffer rendered after an invalid group name"] = function()
  child.lua([[require("rubric").setup({ headings = { h1 = { highlight = "has space" } } })]])
  helpers.edit(child, "tests/fixtures/headings.md")
  eq(#helpers.mark_rows(child) > 0, true)
  local notes = helpers.notifications(child)
  eq(#notes, 1)
  expect_contains(notes[1].msg, "[rubric] invalid config: headings.h1.highlight")
end

T["preset"] = MiniTest.new_set()

-- Call setup() in the child and return the config after it.
local function config_after(opts)
  return child.lua(
    [[
      require("rubric").setup(...)
      return require("rubric.config").get()
    ]],
    { opts }
  )
end

-- The glyphs of a config, by option: every glyph a preset may change, and the two it may not.
local function glyphs_of(config)
  local out = {}
  for level = 1, 6 do
    out["headings.h" .. level] = config.headings["h" .. level].glyph
  end
  for index, glyph in ipairs(config.bullets.glyphs) do
    out["bullets." .. index] = glyph
  end
  out["checkboxes.unchecked"] = config.checkboxes.unchecked.glyph
  out["checkboxes.checked"] = config.checkboxes.checked.glyph
  out["checkboxes.custom.-"] = config.checkboxes.custom["-"].glyph
  for _, name in ipairs({ "note", "tip", "important", "warning", "caution" }) do
    out["callouts." .. name] = config.callouts[name].glyph
  end
  out.links = config.links.glyph
  out.images = config.images.glyph
  out.quotes = config.quotes.glyph
  out.rules = config.rules.glyph
  return out
end

-- The strings of `value`, at any depth, that have a character of a Private Use Area: the
-- codepoints a Nerd Font draws its icons at.
local function private_use_strings(value, found)
  found = found or {}
  if type(value) == "table" then
    for _, item in pairs(value) do
      private_use_strings(item, found)
    end
  elseif type(value) == "string" then
    for _, codepoint in ipairs(vim.fn.str2list(value)) do
      if (codepoint >= 0xE000 and codepoint <= 0xF8FF) or codepoint >= 0xF0000 then
        found[#found + 1] = value
        break
      end
    end
  end
  return found
end

T["preset"]["is unicode by default, with no glyph that needs a Nerd Font"] = function()
  local config = child.lua_get('require("rubric.config").get()')
  eq(config.preset, "unicode")
  eq(config.code.label_icon, false)
  eq(private_use_strings(config), {})
  eq(private_use_strings(child.lua_get('require("rubric.config").defaults')), {})
  -- The same after a setup() with no preset, and with the default one named.
  eq(config_after({}), config)
  eq(config_after({ preset = "unicode" }), config)
  eq(helpers.notifications(child), {})
end

T["preset"]["nerd changes the glyphs and nothing else"] = function()
  local unicode = child.lua_get('require("rubric.config").get()')
  local nerd = config_after({ preset = "nerd" })
  eq(nerd.preset, "nerd")
  eq(nerd.code.label_icon, true)

  local char = vim.fn.nr2char
  local before, after = glyphs_of(unicode), glyphs_of(nerd)
  eq(after, {
    ["headings.h1"] = char(0xF0CA1) .. " ",
    ["headings.h2"] = char(0xF0CA3) .. " ",
    ["headings.h3"] = char(0xF0CA5) .. " ",
    ["headings.h4"] = char(0xF0CA7) .. " ",
    ["headings.h5"] = char(0xF0CA9) .. " ",
    ["headings.h6"] = char(0xF0CAB) .. " ",
    ["bullets.1"] = char(0xF111),
    ["bullets.2"] = char(0xF10C),
    ["bullets.3"] = char(0xF0C8),
    ["bullets.4"] = char(0xF096),
    ["checkboxes.unchecked"] = char(0xF0131),
    ["checkboxes.checked"] = char(0xF0135),
    ["checkboxes.custom.-"] = char(0xF06F2),
    ["callouts.note"] = char(0xF02FD) .. " ",
    ["callouts.tip"] = char(0xF0336) .. " ",
    ["callouts.important"] = char(0xF017E) .. " ",
    ["callouts.warning"] = char(0xF002A) .. " ",
    ["callouts.caution"] = char(0xF0CE6) .. " ",
    links = char(0xF0339) .. " ",
    images = char(0xF0976) .. " ",
    -- Box-drawing characters in both presets.
    quotes = "┃",
    rules = "─",
  })
  for option, glyph in pairs(after) do
    if option ~= "quotes" and option ~= "rules" then
      MiniTest.expect.no_equality({ option, glyph }, { option, before[option] })
      -- An icon takes one cell, like the glyph it stands for.
      eq({ option, vim.fn.strdisplaywidth(glyph) }, { option, vim.fn.strdisplaywidth(before[option]) })
    end
  end

  -- Without the glyphs, the preset's name and the icon option, the two configs are the same:
  -- highlights, titles and every other option.
  local function without_glyphs(config)
    config = vim.deepcopy(config)
    config.preset, config.code.label_icon = nil, nil
    for level = 1, 6 do
      config.headings["h" .. level].glyph = nil
    end
    config.bullets.glyphs = nil
    config.checkboxes.unchecked.glyph, config.checkboxes.checked.glyph = nil, nil
    config.checkboxes.custom["-"].glyph = nil
    for _, name in ipairs({ "note", "tip", "important", "warning", "caution" }) do
      config.callouts[name].glyph = nil
    end
    config.links.glyph, config.images.glyph = nil, nil
    return config
  end
  eq(without_glyphs(nerd), without_glyphs(unicode))
  eq(helpers.notifications(child), {})
end

T["preset"]["gives way to a glyph set in the config"] = function()
  local char = vim.fn.nr2char
  local config = config_after({
    preset = "nerd",
    headings = { h2 = { glyph = "## " } },
    bullets = { glyphs = { "*", "+" } },
    checkboxes = { checked = { glyph = "X" }, custom = { ["-"] = false, ["!"] = { glyph = "!" } } },
    callouts = { tip = { glyph = "T " } },
    code = { label_icon = false },
    links = { glyph = "> " },
  })
  eq(config.preset, "nerd")
  eq(config.headings.h2, { glyph = "## ", highlight = "RubricH2" })
  eq(config.bullets.glyphs, { "*", "+" })
  eq(config.checkboxes.checked.glyph, "X")
  -- false removes the state of the preset too.
  eq(config.checkboxes.custom, { ["-"] = false, ["!"] = { glyph = "!" } })
  eq(config.callouts.tip, { glyph = "T ", title = "Tip", highlight = "RubricCalloutTip" })
  eq(config.code.label_icon, false)
  eq(config.links.glyph, "> ")
  -- What the config leaves alone is the preset's.
  eq(config.headings.h1.glyph, char(0xF0CA1) .. " ")
  eq(config.checkboxes.unchecked.glyph, char(0xF0131))
  eq(config.callouts.note.glyph, char(0xF02FD) .. " ")
  eq(config.images.glyph, char(0xF0976) .. " ")
  eq(helpers.notifications(child), {})
end

T["preset"]["takes the language icon with code.label_icon alone"] = function()
  local config = config_after({ code = { label_icon = true } })
  eq(config.preset, "unicode")
  eq(config.code.label_icon, true)
  eq(private_use_strings(config), {})
end

T["preset"]["does not stay after a setup() without it"] = function()
  local defaults = child.lua_get('require("rubric.config").get()')
  MiniTest.expect.no_equality(private_use_strings(config_after({ preset = "nerd" })), {})
  eq(config_after({}), defaults)
  -- Nor does a preset change the defaults or the preset table.
  config_after({ preset = "nerd", headings = { h1 = { glyph = "1 " } } })
  eq(config_after({ preset = "nerd" }).headings.h1.glyph, vim.fn.nr2char(0xF0CA1) .. " ")
  eq(child.lua_get('require("rubric.config").defaults.headings.h1.glyph'), "◉ ")
end

T["preset"]["rejects an unknown name and keeps the previous config"] = function()
  local previous = config_after({ preset = "nerd", log_level = "debug" })
  local invalid = { "fancy", "Nerd", "", 1, true, { "nerd" } }
  for _, preset in ipairs(invalid) do
    local res = child.lua(
      [[
        local ok, err = require("rubric").setup({ preset = ... })
        return { ok = ok, err = err, config = require("rubric.config").get() }
      ]],
      { preset }
    )
    eq({ preset, res.ok }, { preset, nil })
    expect_contains(res.err, 'preset: expected one of "unicode", "nerd", got ')
    eq({ preset, res.config }, { preset, previous })
  end
  local notes = helpers.notifications(child)
  eq(#notes, #invalid)
  eq(notes[1].level, vim.log.levels.ERROR)
  expect_contains(notes[1].msg, '[rubric] invalid config: preset: expected one of "unicode", "nerd", got fancy')
end

T["preset"]["rejects a code.label_icon that is not a boolean"] = function()
  local previous = config_after({ preset = "nerd" })
  local res = setup({ code = { label_icon = "always" } })
  eq(res.ok, nil)
  expect_contains(res.err, "code.label_icon: expected boolean, got string")
  eq(child.lua_get('require("rubric.config").get()'), previous)
end

return T
