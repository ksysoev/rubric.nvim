-- Horizontal rules: a line across the window that follows its width, and the options
-- (lua/rubric/elements/rules.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local RULES = "tests/fixtures/rules.md"

-- Open the fixture with the cursor on the blank line 2, which has nothing to reveal.
local function open_rules()
  helpers.edit(child, RULES)
  child.cmd("normal! 2G")
end

local function setup(opts)
  child.lua([[require("rubric").setup(...)]], { opts })
end

-- The rule on `row`: its column, how it is placed, and its text and highlight.
local function rule(row)
  return child.lua(
    [[
      local row = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })) do
        local d = mark[4]
        if d.virt_text_pos == "overlay" then
          return { col = mark[3], pos = d.virt_text_pos, text = d.virt_text[1][1], hl = d.virt_text[1][2] }
        end
      end
      return nil
    ]],
    { row }
  )
end

-- Wait until the rule on row 2 is `columns` glyphs long.
local function wait_for_width(columns)
  helpers.wait(
    child,
    (
      "vim.fn.strchars(vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, "
      .. "{2, 0}, {2, -1}, { details = true })[1][4].virt_text[1][1]) == %d"
    ):format(columns)
  )
end

T["draws a line over each kind of rule"] = function()
  open_rules()
  local line = ("─"):rep(helpers.COLUMNS)
  for row = 2, 4 do
    eq(rule(row), { col = 0, pos = "overlay", text = line, hl = "RubricRule" })
  end
  eq(helpers.mark_rows(child), { 2, 3, 4, 6, 7, 8 })
  helpers.expect_screenshot(child)
end

T["draws a rule inside a quote after the quote's bar"] = function()
  open_rules()
  local res = rule(8)
  eq(res.col, 2)
  eq(res.hl, "RubricRule")
end

T["hides the marks after the first, which the line stands on"] = function()
  open_rules()
  eq(helpers.marks_on(child, 2)[2], { col = 1, end_col = 3, conceal = "" })
  -- Inside a quote: the marks after the bar and the first one.
  local marks = helpers.marks_on(child, 8)
  eq(marks[#marks], { col = 3, end_col = 5, conceal = "" })
end

T["leaves no marks on the screen lines a long rule wraps to"] = function()
  open_rules()
  child.api.nvim_buf_set_lines(0, 2, 3, false, { ("-"):rep(70) })
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {2, 0}, {2, -1}, {}) == 2"
  )
  local rows = vim.split(helpers.screen_text(child), "\n")
  local line = ("─"):rep(helpers.COLUMNS)
  if child.fn.has("nvim-0.13") == 1 then
    -- Neovim wraps a line at the width it has once its marks are hidden: the rule takes one
    -- screen line, and the two rules after it follow.
    eq({ rows[3], rows[4], rows[5] }, { line, line, line })
    eq(vim.trim(rows[6]), "")
  else
    -- One line across the window; the rest of the rule's text takes a screen line, left blank.
    eq(rows[3], line)
    eq(rows[4], (" "):rep(helpers.COLUMNS))
    eq(rows[5], line)
    helpers.expect_screenshot(child)
  end
  child.wo.wrap = false
  rows = vim.split(helpers.screen_text(child), "\n")
  for row = 3, 5 do
    eq(rows[row], ("─"):rep(helpers.COLUMNS))
  end
end

T["reaches the edge of a window scrolled sideways"] = function()
  open_rules()
  child.wo.wrap = false
  child.api.nvim_buf_set_lines(0, 0, 1, false, { "a line to scroll along" })
  child.cmd("normal! 1G$3zl")
  eq(child.fn.winsaveview().leftcol, 3)
  local rows = vim.split(helpers.screen_text(child), "\n")
  for row = 3, 5 do
    eq(rows[row], ("─"):rep(helpers.COLUMNS))
  end
end

T["follows the width of the window"] = function()
  open_rules()
  child.o.columns = 70
  wait_for_width(70)
  helpers.expect_screenshot(child)
  child.o.columns = 30
  wait_for_width(30)
end

T["is as wide as the widest window of the buffer"] = function()
  open_rules()
  child.cmd("vsplit")
  -- Two windows of 25 and 24 columns: the line is cut at the edge of the narrower one.
  wait_for_width(25)
  child.cmd("only")
  wait_for_width(helpers.COLUMNS)
end

T["takes its glyph and highlight from the config"] = function()
  setup({ rules = { glyph = "=", highlight = "Error" } })
  open_rules()
  eq(rule(2), { col = 0, pos = "overlay", text = ("="):rep(helpers.COLUMNS), hl = "Error" })
end

T["fills the width with a glyph of two cells"] = function()
  setup({ rules = { glyph = "──" } })
  open_rules()
  eq(rule(2).text, ("──"):rep(helpers.COLUMNS / 2))
end

T["can be turned off"] = function()
  setup({ rules = { enabled = false } })
  open_rules()
  eq(helpers.mark_rows(child), { 6, 7, 8 })
  eq(rule(8), vim.NIL)
end

T["shows the cursor line raw"] = function()
  open_rules()
  child.cmd("normal! 3G")
  eq(helpers.marks_on(child, 2), {})
  eq(rule(3).hl, "RubricRule")
  helpers.expect_screenshot(child)
end

return T
