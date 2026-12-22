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

-- The bars on `row`: the column, glyph and highlight of the virtual text on each `>`, left to
-- right.
local function bars(row)
  return child.lua(
    [[
      local row = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      local line = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
      local out = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })) do
        local d = mark[4]
        if d.virt_text and line:sub(mark[3] + 1, mark[3] + 1) == ">" then
          out[#out + 1] = { col = mark[3], glyph = d.virt_text[1][1], hl = d.virt_text[1][2] }
        end
      end
      return out
    ]],
    { row }
  )
end

-- The marks on `row` that are not on a `>`: a callout's header.
local function header(row)
  local line = child.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
  return vim.tbl_filter(function(mark)
    return line:sub(mark.col + 1, mark.col + 1) ~= ">"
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

T["quotes"]["hide the `>` and show the bar in its place"] = function()
  open(QUOTES, 4)
  eq(helpers.marks_on(child, 0), {
    { col = 0, end_col = 1, conceal = "" },
    { col = 0, virt_text = { { "┃", "RubricQuote" } } },
  })
end

T["quotes"]["scroll sideways with their line"] = function()
  open(QUOTES, 4)
  child.wo.wrap = false
  -- Three columns to the right, with the cursor on the last line of the nested quote.
  child.cmd("normal! 7G$3zl")
  eq(child.fn.winsaveview().leftcol, 3)
  local rows = vim.split(helpers.screen_text(child), "\n")
  -- No bar over the text: the outer bar and its space are left of the window.
  eq(vim.trim(rows[1]), "quote")
  eq(vim.trim(rows[5]), "outer")
  eq(vim.trim(rows[6]), "┃ inner")
  helpers.expect_screenshot(child)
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

-- How each mark on `row` is placed: a hidden range ("conceal"), or the position of its virtual
-- text, with "+repeat" when it is repeated on the screen lines the row wraps to.
local function placing(row)
  return child.lua(
    [[
      local row = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      local out = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })) do
        local d = mark[4]
        out[#out + 1] = d.conceal and "conceal" or (d.virt_text_pos .. (d.virt_text_repeat_linebreak and "+repeat" or ""))
      end
      table.sort(out)
      return out
    ]],
    { row }
  )
end

T["quotes"]["leave wrapped screen lines without a bar by default"] = function()
  open(WRAP, 2)
  eq(placing(2), { "conceal", "inline" })
end

T["quotes"]["repeat the bar on wrapped screen lines with repeat_linebreak"] = function()
  setup({ quotes = { repeat_linebreak = true } })
  open(WRAP, 2)
  -- Drawn over the `>`, which is not hidden.
  eq(placing(2), { "overlay+repeat" })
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

T["callouts"]["leave a marker indented as code as text"] = function()
  open(TITLES, 3)
  -- Three columns of indentation after the `>` and its space are still a paragraph; one more
  -- makes an indented code block.
  child.api.nvim_buf_set_lines(0, 3, 5, false, { ">    [!NOTE]", "> text", "", ">      [!NOTE]", "> text" })
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {6, 0}, {6, -1}, {}) > 0"
  )
  eq(header(3)[2], { col = 5, virt_text = { { "ℹ Note", "RubricCalloutNote" } } })
  eq(bars(4), { bar(0, "RubricCalloutNote") })
  -- No header there: only the band of the code block, after the bar.
  eq(header(6), { { col = 2, end_col = 0, hl_group = "RubricCode" } })
  eq(bars(6), { bar(0) })
  eq(bars(7), { bar(0) })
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
