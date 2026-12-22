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

T["validate()"] = MiniTest.new_set()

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
  -- Unknown options are reported even when another option is invalid.
  local res = validate({ log_level = "loud", x = 1 })
  eq(res.ok, false)
  expect_contains(res.err, "log_level")
  eq(res.unknown, { "x" })
end

return T
