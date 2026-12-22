-- Lists: bullet glyphs per nesting level, checkboxes and their custom states, and the options
-- of both (lua/rubric/elements/lists.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local LISTS = "tests/fixtures/lists.md"
local CHECKBOXES = "tests/fixtures/checkboxes.md"

-- Both fixtures have a blank line to park the cursor on, which has nothing to reveal.
local function open_lists()
  helpers.edit(child, LISTS)
  child.cmd("normal! 8G")
end

local function open_checkboxes()
  helpers.edit(child, CHECKBOXES)
  child.cmd("normal! 7G")
end

local function setup(opts)
  child.lua([[require("rubric").setup(...)]], { opts })
end

-- The marks on `row` that are not on a `>`: some fixture rows are inside a quote, whose bar is
-- another element's.
local function list_marks(row)
  local line = child.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
  return vim.tbl_filter(function(mark)
    return line:sub(mark.col + 1, mark.col + 1) ~= ">"
  end, helpers.marks_on(child, row))
end

-- What a bullet draws: its mark hidden, the glyph in its place.
local function bullet(col, glyph, highlight)
  return {
    { col = col, end_col = col + 1, conceal = "" },
    { col = col, virt_text = { { glyph, highlight or "RubricBullet" } } },
  }
end

T["bullets"] = MiniTest.new_set()

T["bullets"]["show the glyph of their nesting level"] = function()
  open_lists()
  eq(list_marks(0), bullet(0, "•"))
  eq(list_marks(1), bullet(2, "◦"))
  -- `*` and `+` are bullets as `-` is.
  eq(list_marks(2), bullet(4, "▪"))
  eq(list_marks(3), bullet(6, "▫"))
  -- Past the last glyph the first comes again.
  eq(list_marks(4), bullet(8, "•"))
  helpers.expect_screenshot(child)
end

T["bullets"]["count an ordered list as a level and leave its numbers"] = function()
  open_lists()
  eq(list_marks(5), {})
  eq(list_marks(6), bullet(3, "◦"))
end

T["bullets"]["are drawn in a list inside a quote"] = function()
  open_lists()
  eq(list_marks(8), bullet(2, "•"))
  eq(list_marks(9), bullet(4, "◦"))
end

T["bullets"]["take their glyphs and highlight from the config"] = function()
  setup({ bullets = { glyphs = { "a", "b" }, highlight = "Error" } })
  open_lists()
  eq(list_marks(0), bullet(0, "a", "Error"))
  eq(list_marks(1), bullet(2, "b", "Error"))
  -- The list replaces the default one: two glyphs repeat.
  eq(list_marks(2), bullet(4, "a", "Error"))
end

T["bullets"]["can be turned off"] = function()
  setup({ bullets = { enabled = false } })
  open_lists()
  for row = 0, 6 do
    eq(list_marks(row), {})
  end
  -- Checkboxes are still drawn.
  open_checkboxes()
  eq(#list_marks(0), 3)
  -- An item with no checkbox keeps its mark.
  eq(list_marks(4), {})
end

T["bullets"]["show the cursor line raw"] = function()
  open_lists()
  child.cmd("normal! 2G")
  eq(helpers.marks_on(child, 1), {})
  eq(list_marks(0), bullet(0, "•"))
  helpers.expect_screenshot(child)
  child.cmd("normal! 8G")
  eq(list_marks(1), bullet(2, "◦"))
end

-- What a task item of a bullet list draws: the bullet and its space hidden, the brackets
-- hidden, the glyph in their place.
local function checkbox(glyph, highlight)
  return {
    { col = 0, end_col = 2, conceal = "" },
    { col = 2, end_col = 5, conceal = "" },
    { col = 2, virt_text = { { glyph, highlight } } },
  }
end

T["checkboxes"] = MiniTest.new_set()

T["checkboxes"]["show a glyph for unchecked and checked items and hide the bullet"] = function()
  open_checkboxes()
  eq(list_marks(0), checkbox("☐", "RubricCheckboxUnchecked"))
  eq(list_marks(1), checkbox("☑", "RubricCheckboxChecked"))
  eq(list_marks(2), checkbox("☑", "RubricCheckboxChecked"))
  helpers.expect_screenshot(child)
end

T["checkboxes"]["keep the number of an ordered item"] = function()
  open_checkboxes()
  eq(list_marks(5), {
    { col = 3, end_col = 6, conceal = "" },
    { col = 3, virt_text = { { "☐", "RubricCheckboxUnchecked" } } },
  })
end

T["checkboxes"]["are drawn in a list inside a quote"] = function()
  open_checkboxes()
  eq(list_marks(9), {
    { col = 2, end_col = 4, conceal = "" },
    { col = 4, end_col = 7, conceal = "" },
    { col = 4, virt_text = { { "☐", "RubricCheckboxUnchecked" } } },
  })
end

T["checkboxes"]["show the default custom state [-]"] = function()
  open_checkboxes()
  eq(list_marks(3), checkbox("⊟", "RubricCheckboxCustom"))
  -- `[!]` is no state by default: a bullet with its text.
  eq(list_marks(4), bullet(0, "•"))
end

T["checkboxes"]["show a custom state added in the config"] = function()
  setup({ checkboxes = { custom = { ["!"] = { glyph = "‼", highlight = "Error" } } } })
  open_checkboxes()
  eq(list_marks(4), checkbox("‼", "Error"))
  -- The default state stays.
  eq(list_marks(3), checkbox("⊟", "RubricCheckboxCustom"))
end

T["checkboxes"]["give a custom state without a highlight the default group"] = function()
  setup({ checkboxes = { custom = { ["!"] = { glyph = "‼" } } } })
  open_checkboxes()
  eq(list_marks(4), checkbox("‼", "RubricCheckboxCustom"))
end

T["checkboxes"]["drop a custom state set to false"] = function()
  setup({ checkboxes = { custom = { ["-"] = false } } })
  open_checkboxes()
  eq(list_marks(3), bullet(0, "•"))
  eq(helpers.notifications(child), {})
end

T["checkboxes"]["need a space and text after a custom state"] = function()
  open_checkboxes()
  -- As `[ ]` and `[x]` do for the parser: alone on its line, a state is the item's text.
  child.api.nvim_buf_set_lines(0, 0, 5, false, { "- [ ]", "- [x] ", "- [-]", "- [-] ", "- [-]text" })
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {4, 0}, {4, -1}, {}) == 2"
  )
  for row = 0, 4 do
    eq(list_marks(row), bullet(0, "•"))
  end
end

T["checkboxes"]["take their glyphs and highlights from the config"] = function()
  setup({ checkboxes = { unchecked = { glyph = "[_]" }, checked = { glyph = "[v]", highlight = "Error" } } })
  open_checkboxes()
  eq(list_marks(0), checkbox("[_]", "RubricCheckboxUnchecked"))
  eq(list_marks(1), checkbox("[v]", "Error"))
end

T["checkboxes"]["highlight the text of a state with text_highlight"] = function()
  setup({ checkboxes = { checked = { text_highlight = "Comment" } } })
  open_checkboxes()
  -- After the checkbox and its space, to the line end.
  eq(list_marks(1)[4], { col = 6, end_col = 10, hl_group = "Comment" })
  -- Every row of the item's paragraph, without its indentation.
  eq(list_marks(7)[4], { col = 6, end_col = 14, hl_group = "Comment" })
  eq(list_marks(8), { { col = 2, end_col = 15, hl_group = "Comment" } })
  -- The other states have none.
  eq(#list_marks(0), 3)
  helpers.expect_screenshot(child)
end

T["checkboxes"]["highlight the text of a custom state"] = function()
  setup({ checkboxes = { custom = { ["-"] = { text_highlight = "Comment" } } } })
  open_checkboxes()
  eq(list_marks(3)[4], { col = 6, end_col = 13, hl_group = "Comment" })
end

T["checkboxes"]["can be turned off"] = function()
  setup({ checkboxes = { enabled = false } })
  open_checkboxes()
  -- The item is a plain bullet item, its brackets text.
  eq(list_marks(0), bullet(0, "•"))
  eq(list_marks(3), bullet(0, "•"))
  eq(list_marks(5), {})
end

T["checkboxes"]["show the cursor line raw"] = function()
  open_checkboxes()
  child.cmd("normal! 2G")
  eq(helpers.marks_on(child, 1), {})
  helpers.expect_screenshot(child)
end

T["draws an item that reaches into two drawn ranges once"] = function()
  local margin = child.lua_get('require("rubric.render").MARGIN')
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  -- One top-level item whose sub-list is longer than the gap between two windows' ranges.
  local lines = { "- top" }
  for i = 1, 4 * margin do
    lines[#lines + 1] = "  - sub " .. i
  end
  child.fn.writefile(lines, path)
  child.cmd("edit " .. path)
  child.cmd("split")
  child.cmd("normal! G")
  -- The row above the cursor's, which is raw.
  local near_end = 4 * margin - 1
  helpers.wait(
    child,
    ("#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {%d, 0}, {%d, -1}, {}) > 0"):format(
      near_end,
      near_end
    )
  )
  -- The rows between the two windows are not drawn, so there are two ranges, and the top item
  -- is in both.
  eq(helpers.marks_on(child, 2 * margin), {})
  eq(helpers.marks_on(child, 0), bullet(0, "•"))
end

T["draws nothing with bullets and checkboxes off"] = function()
  setup({ bullets = { enabled = false }, checkboxes = { enabled = false } })
  open_checkboxes()
  for row = 0, 8 do
    eq(helpers.marks_on(child, row), {})
  end
end

T["links the highlight groups to standard groups"] = function()
  open_lists()
  local links = {
    RubricBullet = "@markup.list",
    RubricCheckboxUnchecked = "@markup.list.unchecked",
    RubricCheckboxChecked = "@markup.list.checked",
    RubricCheckboxCustom = "@markup.list",
    RubricQuote = "@markup.quote",
    RubricRule = "@punctuation.special",
    RubricCalloutNote = "DiagnosticInfo",
    RubricCalloutTip = "DiagnosticOk",
    RubricCalloutImportant = "DiagnosticHint",
    RubricCalloutWarning = "DiagnosticWarn",
    RubricCalloutCaution = "DiagnosticError",
  }
  for group, link in pairs(links) do
    eq(child.lua_get("vim.api.nvim_get_hl(0, { name = ... })", { group }).link, link)
  end
end

return T
