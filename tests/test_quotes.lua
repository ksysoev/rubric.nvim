-- Block quotes and callouts: a bar per `>`, on every row and nesting level, the callout header
-- and its color, wrapped lines, and the options (lua/rubric/elements/quotes.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local QUOTES = "tests/fixtures/quotes.md"
local CALLOUTS = "tests/fixtures/callouts.md"
local TITLES = "tests/fixtures/titles.md"
local WRAP = "tests/fixtures/quote_wrap.md"

-- Open a fixture with the cursor on a blank line, which has nothing to reveal.
local function open(path, blank_line)
  helpers.edit(child, path)
  child.cmd("normal! " .. blank_line .. "G")
end

local function setup(opts)
  child.lua([[require("rubric").setup(...)]], { opts })
end

-- The bars on `row`: the column, glyph and highlight of each overlay mark, left to right.
local function bars(row)
  return child.lua(
    [[
      local row = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      local out = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })) do
        local d = mark[4]
        if d.virt_text_pos == "overlay" then
          out[#out + 1] = { col = mark[3], glyph = d.virt_text[1][1], hl = d.virt_text[1][2] }
        end
      end
      return out
    ]],
    { row }
  )
end

-- The marks on `row` that are not bars: a callout's header.
local function header(row)
  return vim.tbl_filter(function(mark)
    return not (mark.virt_text and mark.virt_text[1][1] == "┃")
  end, helpers.marks_on(child, row))
end

local function bar(col, hl)
  return { col = col, glyph = "┃", hl = hl or "RubricQuote" }
end

T["quotes"] = MiniTest.new_set()

T["quotes"]["show a bar on every row"] = function()
  open(QUOTES, 4)
  eq(bars(0), { bar(0) })
  eq(bars(1), { bar(0) })
  -- A lazy continuation line has no `>`, and no bar.
  eq(helpers.marks_on(child, 2), {})
  helpers.expect_screenshot(child)
end

T["quotes"]["show a bar for every nesting level"] = function()
  open(QUOTES, 4)
  eq(bars(4), { bar(0) })
  eq(bars(5), { bar(0), bar(2) })
  eq(bars(6), { bar(0), bar(2) })
end

T["quotes"]["show a bar in a quote inside a list"] = function()
  open(QUOTES, 4)
  eq(bars(9), { bar(2) })
end

T["quotes"]["only draw over the `>` itself"] = function()
  open(QUOTES, 4)
  -- An overlay with no conceal: the text keeps its columns.
  eq(helpers.marks_on(child, 0), { { col = 0, virt_text = { { "┃", "RubricQuote" } } } })
end

T["quotes"]["take their glyph and highlight from the config"] = function()
  setup({ quotes = { glyph = "|", highlight = "Error" } })
  open(QUOTES, 4)
  eq(bars(5), { { col = 0, glyph = "|", hl = "Error" }, { col = 2, glyph = "|", hl = "Error" } })
end

T["quotes"]["can be turned off"] = function()
  setup({ quotes = { enabled = false } })
  open(QUOTES, 4)
  for row = 0, 7 do
    eq(helpers.marks_on(child, row), {})
  end
  -- Callout headers are still drawn, without a bar.
  open(CALLOUTS, 3)
  eq(bars(0), {})
  eq(header(0)[2].virt_text, { { "ℹ Note", "RubricCalloutNote" } })
end

T["quotes"]["show the cursor line raw"] = function()
  open(QUOTES, 4)
  child.cmd("normal! 6G")
  eq(helpers.marks_on(child, 5), {})
  eq(bars(6), { bar(0), bar(2) })
  helpers.expect_screenshot(child)
end

-- Whether every bar on `row` is repeated on the screen lines the row wraps to.
local function repeats(row)
  return child.lua(
    [[
      local row = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      local out = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })) do
        out[#out + 1] = mark[4].virt_text_repeat_linebreak == true
      end
      return out
    ]],
    { row }
  )
end

T["quotes"]["leave wrapped screen lines without a bar by default"] = function()
  open(WRAP, 2)
  eq(repeats(2), { false })
end

T["quotes"]["repeat the bar on wrapped screen lines with repeat_linebreak"] = function()
  setup({ quotes = { repeat_linebreak = true } })
  open(WRAP, 2)
  eq(repeats(2), { true })
  -- Indenting the wrapped screen lines makes room for the bar: without it the bar is drawn
  -- over the text.
  child.wo.breakindent = true
  child.wo.breakindentopt = "shift:2"
  helpers.expect_screenshot(child)
end

T["callouts"] = MiniTest.new_set()

T["callouts"]["show the glyph and title of each type in its color"] = function()
  open(CALLOUTS, 3)
  local expected = {
    [0] = { "ℹ Note", "RubricCalloutNote", 7 },
    [3] = { "✦ Tip", "RubricCalloutTip", 6 },
    [5] = { "❖ Important", "RubricCalloutImportant", 12 },
    [7] = { "⚠ Warning", "RubricCalloutWarning", 10 },
    [9] = { "✖ Caution", "RubricCalloutCaution", 10 },
  }
  for row, callout in pairs(expected) do
    local text, hl, marker_len = callout[1], callout[2], callout[3]
    -- The `[!TYPE]` marker is hidden, the glyph and title are in its place.
    eq(header(row), {
      { col = 2, end_col = 2 + marker_len, conceal = "" },
      { col = 2, virt_text = { { text, hl } } },
    })
    -- The bar takes the callout's color.
    eq(bars(row), { bar(0, hl) })
  end
  helpers.expect_screenshot(child)
end

T["callouts"]["color the bar of every row"] = function()
  open(CALLOUTS, 3)
  eq(bars(1), { bar(0, "RubricCalloutNote") })
  eq(header(1), {})
end

T["callouts"]["match the type in any case and keep a custom title"] = function()
  open(TITLES, 3)
  eq(header(0), {
    -- The marker and the space before the title are hidden: the glyph brings its own.
    { col = 2, end_col = 13, conceal = "" },
    { col = 2, virt_text = { { "⚠ ", "RubricCalloutWarning" } } },
    { col = 13, end_col = 25, hl_group = "RubricCalloutWarning" },
  })
  eq(bars(0), { bar(0, "RubricCalloutWarning") })
  eq(bars(1), { bar(0, "RubricCalloutWarning") })
  helpers.expect_screenshot(child)
end

T["callouts"]["leave an unknown type as text in a plain quote"] = function()
  open(TITLES, 3)
  eq(header(3), {})
  eq(bars(3), { bar(0) })
  eq(bars(4), { bar(0) })
end

T["callouts"]["color only the bars of their own quote when nested"] = function()
  open(TITLES, 3)
  eq(bars(6), { bar(0) })
  eq(header(7), {
    { col = 4, end_col = 10, conceal = "" },
    { col = 4, virt_text = { { "✦ Tip", "RubricCalloutTip" } } },
  })
  eq(bars(7), { bar(0), bar(2, "RubricCalloutTip") })
  eq(bars(8), { bar(0), bar(2, "RubricCalloutTip") })
end

T["callouts"]["need the marker at the start of the quote's first line"] = function()
  open(TITLES, 3)
  child.api.nvim_buf_set_lines(0, 3, 5, false, { "> text [!NOTE]", "> [!NOTE]", "", "> [!NOTE]text" })
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {6, 0}, {6, -1}, {}) > 0"
  )
  for _, row in ipairs({ 3, 4, 6 }) do
    eq(header(row), {})
    eq(bars(row), { bar(0) })
  end
end

T["callouts"]["take their glyph, title and highlight from the config"] = function()
  setup({ callouts = { note = { glyph = "N: ", title = "Nota bene", highlight = "Error" } } })
  open(CALLOUTS, 3)
  eq(header(0)[2].virt_text, { { "N: Nota bene", "Error" } })
  eq(bars(1), { bar(0, "Error") })
  -- The other types keep their defaults.
  eq(header(3)[2].virt_text, { { "✦ Tip", "RubricCalloutTip" } })
end

T["callouts"]["can be turned off"] = function()
  setup({ callouts = { enabled = false } })
  open(CALLOUTS, 3)
  -- A plain quote, its marker text.
  eq(header(0), {})
  eq(bars(0), { bar(0) })
  eq(bars(1), { bar(0) })
end

T["callouts"]["show the cursor line raw"] = function()
  open(CALLOUTS, 3)
  child.cmd("normal! 1G")
  eq(helpers.marks_on(child, 0), {})
  -- The other rows of the callout keep its color.
  eq(bars(1), { bar(0, "RubricCalloutNote") })
  helpers.expect_screenshot(child)
end

return T
