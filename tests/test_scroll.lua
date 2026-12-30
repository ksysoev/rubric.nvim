-- The scroll view (lua/rubric/scroll.lua, lua/rubric/cut.lua): tables wider than a window that wraps
-- its lines, drawn cut to it with a scroll bar, `:Rubric scroll`, and scrolling the window past them.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local FIXTURE = "tests/fixtures/scroll.md"

local USAGE = "[rubric] usage: :Rubric scroll left|right [number]"
local NOTHING = "[rubric] scroll: nothing wider than the window is in sight"

-- 59 columns as drawn, in a window of 50: 9 to scroll by.
local WIDE = {
  "| Column one | Column two | Column three | Four |",
  "|---|---|---|---|",
  "| some longer text | more text here | and more | end |",
}
local LEFT = {
  "┌──────────────────┬────────────────┬────────────…",
  "│ Column one       │ Column two     │ Column thre…",
  "├──────────────────┼────────────────┼────────────…",
  "│ some longer text │ more text here │ and more   …",
  "└──────────────────┴────────────────┴────────────…",
  "◂" .. ("━"):rep(40) .. ("─"):rep(8) .. "▸",
}
local RIGHT = {
  "…─────────┬────────────────┬──────────────┬──────┐",
  "…ne       │ Column two     │ Column three │ Four │",
  "…─────────┼────────────────┼──────────────┼──────┤",
  "…ger text │ more text here │ and more     │ end  │",
  "…─────────┴────────────────┴──────────────┴──────┘",
  "◂" .. ("─"):rep(8) .. ("━"):rep(40) .. "▸",
}

local function setup(opts)
  child.lua([[require("rubric").setup(...)]], { opts })
end

local function list(...)
  local out = {}
  for _, item in ipairs({ ... }) do
    vim.list_extend(out, type(item) == "table" and item or { item })
  end
  return out
end

local function numbered(text, count)
  local out = {}
  for i = 1, count do
    out[i] = text .. i
  end
  return out
end

-- A table of `count` body rows, 59 columns as drawn, with text in the source that makes a row wrap.
local function tall(count)
  local out = { WIDE[1], WIDE[2] }
  for i = 1, count do
    out[#out + 1] = ("| row %d | more text here, and here | and more | [end](https://example.com/page) |"):format(i)
  end
  return out
end

-- Open a Markdown file made of `lines`, with the cursor on `line` (default: the first one).
local function open_lines(lines, line)
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.fn.writefile(lines, path)
  helpers.edit(child, path)
  child.api.nvim_win_set_cursor(0, { line or 1, 0 })
end

local function open_fixture(line)
  child.o.lines = 34
  helpers.edit(child, FIXTURE)
  child.cmd("normal! " .. line .. "G")
end

-- The rows of the screen from `first` to `last` (1-based), without their trailing spaces.
local function screen_rows(first, last)
  local rows = vim.split(helpers.screen_text(child), "\n")
  local out = {}
  for i = first, last do
    out[#out + 1] = (rows[i]:gsub("%s+$", ""))
  end
  return out
end

local function scroll(args)
  child.cmd("Rubric scroll " .. args)
end

-- What the rows of a tall table show: the text of the first cell of each screen line that is a row.
local function rows_in_sight()
  local out = {}
  for _, row in ipairs(screen_rows(1, child.o.lines - 2)) do
    out[#out + 1] = row:match("^│ (row %d+)") or row:match("^| (row %d+)")
  end
  return out
end

local function expect_no_errors()
  eq(helpers.notifications(child), {})
  eq(child.v.errmsg, "")
end

T["drawing"] = MiniTest.new_set()

T["drawing"]["shows a wide table at the left end, in the middle and at the right end"] = function()
  open_fixture(1)
  helpers.expect_screenshot(child)
  scroll("right")
  helpers.expect_screenshot(child)
  scroll("right 99")
  helpers.expect_screenshot(child)
  expect_no_errors()
end

T["drawing"]["shows the source of the cursor's row in its place, at the same position"] = function()
  open_fixture(1)
  scroll("right 2")
  child.cmd("normal! 7G")
  helpers.expect_screenshot(child)
  -- Through the table and out of it: as if the cursor had never been there.
  local before = {}
  child.cmd("normal! 1G")
  before.top = helpers.screen_text(child)
  child.cmd("normal! 4G")
  before.below = helpers.screen_text(child)
  for _ = 1, 5 do
    child.type_keys("j")
  end
  for _ = 1, 5 do
    child.type_keys("k")
  end
  eq(helpers.screen_text(child), before.below)
  child.cmd("normal! 1G")
  eq(helpers.screen_text(child), before.top)
  expect_no_errors()
end

T["drawing"]["puts no blank screen lines between the rows, and leaves the text around in place"] = function()
  open_lines(list("before", WIDE, "", "after"))
  eq(screen_rows(1, 9), list("before", LEFT, "", "after"))
  scroll("right 2")
  eq(screen_rows(1, 9), list("before", RIGHT, "", "after"))
  expect_no_errors()
end

T["drawing"]["draws tables on the first and on the last line, and two with one blank line between"] = function()
  child.o.lines = 24
  open_lines(list(WIDE, "", WIDE), 4)
  child.cmd("normal! zb")
  eq(screen_rows(1, 13), list(LEFT, "", LEFT))
  -- With the cursor on the last line, and on the first one.
  child.cmd("normal! G")
  eq(screen_rows(8, 13), { LEFT[1], LEFT[2], LEFT[3], WIDE[3]:sub(1, 50), WIDE[3]:sub(51), LEFT[5] })
  child.cmd("normal! gg")
  eq(screen_rows(1, 6), { LEFT[1], WIDE[1], LEFT[3], LEFT[4], LEFT[5], LEFT[6] })
  expect_no_errors()
end

T["drawing"]["draws a table that is the whole buffer, also when another window is the current one"] = function()
  child.o.lines = 24
  open_lines(WIDE, 3)
  eq(screen_rows(1, 7), { LEFT[1], LEFT[2], LEFT[3], WIDE[3]:sub(1, 50), WIDE[3]:sub(51), LEFT[5], LEFT[6] })
  child.cmd("below new")
  local screen = screen_rows(1, 7)
  eq({ screen[1], screen[2], screen[3] }, { LEFT[1], LEFT[2], LEFT[3] })
  eq({ screen[6], screen[7] }, { LEFT[5], LEFT[6] })
  expect_no_errors()
end

T["drawing"]["draws tables with no line between them"] = function()
  child.o.lines = 24
  local lines = { "- " .. WIDE[1], "  " .. WIDE[2], "  " .. WIDE[3], "- " .. WIDE[1], "  " .. WIDE[2], "  " .. WIDE[3] }
  open_lines(list("", lines, "", "after"))
  local screen = screen_rows(1, 15)
  eq({ screen[1], screen[14], screen[15] }, { "", "", "after" })
  for _, first in ipairs({ 2, 8 }) do
    eq(screen[first]:sub(1, 5), "  ┌")
    eq(screen[first + 1]:find("• │ Column one", 1, true), 1)
    eq(screen[first + 5]:sub(1, 5), "  ◂")
  end
  -- The cursor in the second one.
  child.cmd("normal! 6G")
  screen = screen_rows(1, 15)
  eq({ screen[2]:sub(1, 5), screen[7]:sub(1, 5), screen[8]:sub(1, 5) }, { "  ┌", "  ◂", "  ┌" })
  eq(screen[10], "  " .. WIDE[2])
  -- Above a table that fits, whose top border is a virtual line of the same row.
  open_lines(list("", "- " .. WIDE[1], "  " .. WIDE[2], "  " .. WIDE[3], "- | a |", "  |---|", "  | b |", ""))
  screen = screen_rows(1, 12)
  eq(
    { screen[2]:sub(1, 5), screen[7]:sub(1, 5), screen[8], screen[9] },
    { "  ┌", "  ◂", "  ┌───┐", "• │ a │" }
  )
  expect_no_errors()
end

T["drawing"]["draws a table above a Mermaid diagram that hides its first lines"] = function()
  child.o.lines = 24
  open_lines(list("", WIDE, "```mermaid", "flowchart LR", "  %% a comment that is long", "  a", "```", "after"))
  eq(screen_rows(2, 7), LEFT)
  expect_no_errors()
end

T["drawing"]["draws a table with long hidden text in full, without a bar, when it fits as drawn"] = function()
  open_lines({
    "",
    "| Name | Link |",
    "|---|---|",
    "| doc | [here](https://example.com/a/long/path/page) |",
    "",
    "after",
  })
  eq(screen_rows(1, 7), {
    "",
    "┌──────┬────────┐",
    "│ Name │ Link   │",
    "├──────┼────────┤",
    "│ doc  │ ↗ here │",
    "└──────┴────────┘",
    "",
  })
  scroll("right")
  eq(helpers.notifications(child), { { msg = NOTHING, level = vim.log.levels.ERROR } })
end

T["drawing"]["does not move a row where an edge cuts a wide character in half"] = function()
  child.o.columns = 20
  open_lines({ "", "| 漢字の列の名前 | abcdefghij |", "|---|---|", "| a漢字の列の名 | 0123456789 |" })
  eq(screen_rows(2, 5), {
    "┌────────────────┬─…",
    "│ 漢字の列の名前 │ …",
    "├────────────────┼─…",
    "│ a漢字の列の名  │ …",
  })
  scroll("right")
  eq(screen_rows(2, 5), {
    "…──────────┬───────…",
    "… 列の名前 │ abcdef…",
    "…──────────┼───────…",
    "…の列の名  │ 012345…",
  })
  expect_no_errors()
end

T["drawing"]["keeps the bullet, the indentation and the quote bars in place"] = function()
  setup({ quotes = { glyph = "▌ " } })
  local bare = "| Column one | Column two | Column three | Four | Five |"
  open_lines({ "", "> - " .. bare, ">   |---|---|---|---|---|", ">   | a | b | c | d | e |", "" })
  local before = { "▌    ", "▌  • ", "▌    ", "▌    ", "▌    ", "▌    " }
  for _, args in ipairs({ "left", "right", "right" }) do
    scroll(args)
    for index, row in ipairs(screen_rows(2, 7)) do
      eq({ args, row:sub(1, #before[index]) }, { args, before[index] })
      eq({ args, vim.api.nvim_strwidth(row) }, { args, 50 })
    end
  end
  -- The bars as overlays look the same with a glyph of one column.
  setup({ quotes = { repeat_linebreak = true } })
  for _, row in ipairs(screen_rows(2, 7)) do
    eq(row:sub(1, #"┃ "), "┃ ")
  end
  expect_no_errors()
end

T["drawing"]["leaves a table as text in a window with no room for a useful part of it"] = function()
  child.o.columns = 14
  open_lines(list(
    "",
    vim.tbl_map(function(line)
      return "  - " .. line
    end, { WIDE[1] }),
    "    " .. WIDE[2],
    "    " .. WIDE[3],
    ""
  ))
  eq(helpers.screen_text(child):find("…", 1, true) ~= nil, true)
  child.o.columns = 13
  child.cmd("redraw")
  helpers.wait(child, "vim.fn.screenstring(3, 5) ~= '┌' and vim.fn.screenstring(2, 5) ~= '┌'")
  eq(helpers.screen_text(child):find("…", 1, true), nil)
  expect_no_errors()
end

T["drawing"]["shows ASCII signs while the others are not one column wide"] = function()
  child.o.ambiwidth = "double"
  local border = {}
  for _, part in ipairs(child.lua_get([[require("rubric.config").TABLE_BORDER_PARTS]])) do
    border[part] = "+"
  end
  setup({ tables = { border = border } })
  open_lines(list("before", WIDE, ""))
  scroll("right")
  local screen = screen_rows(2, 7)
  eq({ screen[2]:sub(1, 1), screen[2]:sub(-1) }, { "<", ">" })
  eq(screen[6]:find("^<%-+=+%-+>$") ~= nil, true)
  expect_no_errors()
end

T["drawing"]["gives inline code the color of Neovim's highlighting, when that is on"] = function()
  open_lines(list("", "| `code` | " .. ("wide "):rep(10) .. " |", "|---|---|", "| a | b |", ""))
  local function groups()
    return child.lua([[
      local ns = vim.api.nvim_get_namespaces().rubric
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
        for _, line in ipairs(mark[4].virt_lines or {}) do
          for _, chunk in ipairs(line) do
            if chunk[1] == "code" then
              return chunk[2]
            end
          end
        end
      end
    ]])
  end
  child.cmd("Rubric disable")
  child.cmd("Rubric enable")
  eq(groups(), { "RubricTableHeader", "RubricInlineCode" })
  child.lua([[vim.treesitter.start(0, "markdown")]])
  scroll("right")
  scroll("left")
  eq(groups(), { "RubricTableHeader", "@markup.raw.markdown_inline", "RubricInlineCode" })
end

T["drawing"]["leaves a table as text while a closed fold holds its end or the line after it"] = function()
  child.o.lines = 24
  open_lines(list("before", WIDE, "", "after"))
  child.wo.foldmethod = "manual"
  for _, range in ipairs({ "2,4", "1,2", "2,5", "4,5", "5,6", "1,6" }) do
    child.cmd(range .. "fold")
    child.cmd("redraw")
    helpers.wait(child, "vim.fn.screenstring(2, 1) ~= '┌'")
    local screen = helpers.screen_text(child)
    eq({ range, screen:find("lines:", 1, true) ~= nil, screen:find("┌", 1, true) }, { range, true, nil })
    child.cmd("normal! zE")
    child.cmd("redraw")
    helpers.wait(child, "vim.fn.screenstring(2, 1) == '┌'")
    eq(screen_rows(2, 7), LEFT)
  end
  expect_no_errors()
end

T["drawing"]["leaves a table at the end of the buffer as text while a closed fold ends before it"] = function()
  open_lines(list("top", "a", "b", "", WIDE))
  child.wo.foldmethod = "manual"
  child.cmd("2,4fold")
  child.cmd("redraw")
  helpers.wait(child, "vim.fn.screenstring(3, 1) == '|'")
  expect_no_errors()
end

T["drawing"]["shows no row for the cursor of a window in another tab page"] = function()
  open_lines(list("before", "", tall(40), "", "after"), 30)
  child.type_keys("zz")
  local before = screen_rows(1, 10)
  child.cmd("tab split")
  child.type_keys("10k")
  local raw = 0
  for _, row in ipairs(screen_rows(2, 11)) do
    raw = raw + (row:find("^| row") and 1 or 0)
  end
  eq(raw, 1)
  child.cmd("tabclose")
  eq(screen_rows(1, 10), before)
  expect_no_errors()
end

T["drawing"]["does not fail where a Mermaid diagram right below hides its first lines"] = function()
  child.o.lines = 14
  open_lines(list("before", tall(20), "```mermaid", "flowchart LR", "  a", "", "```", "after"), 23)
  child.type_keys("zz", "j", "j", "k", "k")
  expect_no_errors()
end

T["drawing"]["leaves a table as text in a window that shows differences"] = function()
  open_lines(list("before", WIDE, "", "after"))
  child.o.diffopt = child.o.diffopt .. ",followwrap"
  child.cmd("diffthis")
  child.cmd("redraw")
  helpers.wait(child, "vim.fn.screenstring(2, 1) ~= '┌'")
  eq(helpers.screen_text(child):find("┌", 1, true), nil)
  child.cmd("diffoff")
  child.cmd("redraw")
  helpers.wait(child, "vim.fn.screenstring(2, 1) == '┌'")
  expect_no_errors()
end

T["drawing"]["leaves a table as text in a window that does not hide lines"] = function()
  open_lines(list("before", WIDE, "", "after"))
  child.cmd("setlocal conceallevel=0")
  helpers.wait(child, "vim.fn.screenstring(2, 1) == '|'")
  eq(helpers.screen_text(child):find("┌", 1, true), nil)
  child.cmd("setlocal conceallevel=2")
  helpers.wait(child, "vim.fn.screenstring(2, 1) == '┌'")
  eq(screen_rows(2, 7), LEFT)
  expect_no_errors()
end

T["options"] = MiniTest.new_set()

T["options"]["leave the table as text when the scroll view is off, and change nothing without 'wrap'"] = function()
  open_lines(list("", WIDE, ""))
  eq(screen_rows(2, 7), LEFT)
  child.cmd("set nowrap")
  eq(screen_rows(3, 3)[1]:find("│ Column one       │ Column two", 1, true), 1)
  eq(helpers.screen_text(child):find("…", 1, true), nil)
  child.cmd("set wrap")
  setup({ scroll = { enabled = false } })
  eq(helpers.mark_rows(child), {})
  eq(screen_rows(2, 2), { WIDE[1] })
  expect_no_errors()
end

T["options"]["name the highlight groups of the bar"] = function()
  open_lines(list("", WIDE, ""))
  eq(child.lua_get([[vim.api.nvim_get_hl(0, { name = "RubricScrollBar" }).link]]), "NonText")
  eq(child.lua_get([[vim.api.nvim_get_hl(0, { name = "RubricScrollThumb" }).link]]), "Special")
  setup({ scroll = { bar_highlight = "Comment", thumb_highlight = "Title" } })
  local bar = child.lua([[
    local ns = vim.api.nvim_get_namespaces().rubric
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
      if mark[4].virt_lines then
        return mark[4].virt_lines[#mark[4].virt_lines]
      end
    end
  ]])
  eq({ bar[1][2], bar[2][2], bar[3][2] }, { "Comment", "Title", "Comment" })
end

T[":Rubric scroll"] = MiniTest.new_set()

T[":Rubric scroll"]["moves by 6 columns, times the number, and stops at the ends without a message"] = function()
  child.o.columns = 30
  open_lines(list("", "| Name | 0123456789012345678901234567890123456789012345678 |", "|---|---|", "| a | b |", ""))
  -- The digit after the `…`: the text of the second column is 9 columns from the left.
  local function first_digit()
    return screen_rows(3, 3)[1]:match("^…(%d)")
  end
  scroll("right 3")
  eq(first_digit(), "0")
  scroll("right")
  eq(first_digit(), "6")
  scroll("left 3")
  scroll("left")
  eq(screen_rows(3, 3)[1]:find("│ Name │ 0123", 1, true), 1)
  scroll("left")
  scroll("left 5")
  eq(screen_rows(3, 3)[1]:find("│ Name │ 0123", 1, true), 1)
  scroll("right 1000000")
  eq(screen_rows(3, 3)[1]:find("345678 │", 1, true) ~= nil, true)
  local at_end = helpers.screen_text(child)
  scroll("right")
  eq(helpers.screen_text(child), at_end)
  scroll("left")
  eq(helpers.screen_text(child) ~= at_end, true)
  expect_no_errors()
end

T[":Rubric scroll"]["acts on the table under the cursor, else on the nearest one in sight"] = function()
  child.o.lines = 30
  open_lines(list("", WIDE, "", "text", "", "", "", WIDE, ""), 3)
  local function moved()
    local out = {}
    for _, row in ipairs(screen_rows(1, 28)) do
      if row:find("◂", 1, true) then
        out[#out + 1] = row:find("◂─", 1, true) == 1
      end
    end
    return out
  end
  scroll("right")
  eq(moved(), { true, false })
  child.cmd("normal! 6G")
  scroll("left")
  eq(moved(), { false, false })
  child.cmd("normal! 9G")
  scroll("right")
  eq(moved(), { false, true })
  expect_no_errors()
end

T[":Rubric scroll"]["passes over a nearer table that is out of sight, and says so when none is in sight"] = function()
  open_lines(list(WIDE, "", numbered("text ", 8), "", WIDE, "", numbered("more ", 20)), 11)
  -- The window starts right below the first table; the second one is at its bottom.
  child.fn.winrestview({ topline = 5, lnum = 5 })
  eq(screen_rows(1, 1), { "text 1" })
  scroll("right 2")
  child.fn.winrestview({ topline = 1, lnum = 4 })
  eq(screen_rows(1, 1), { LEFT[1] })
  child.cmd("normal! G")
  local before = helpers.screen_text(child)
  scroll("right")
  eq(helpers.notifications(child), { { msg = NOTHING, level = vim.log.levels.ERROR } })
  eq(helpers.screen_text(child), before)
  child.cmd("normal! 13Gzt")
  eq(screen_rows(2, 2), { RIGHT[1] })
end

T[":Rubric scroll"]["finds a table of which only the bar, or only the top border, is in sight"] = function()
  open_lines(list("before", WIDE, "", numbered("after ", 30)), 6)
  child.fn.winrestview({ topline = 5, topfill = 1, lnum = 6 })
  eq(screen_rows(1, 3), { LEFT[6], "", "after 1" })
  scroll("right 2")
  eq(screen_rows(1, 3), { RIGHT[6], "", "after 1" })
  child.fn.winrestview({ topline = 5, topfill = 0, lnum = 6 })
  scroll("left")
  eq(#helpers.notifications(child), 1)
  open_lines(list(numbered("before ", 9), WIDE, ""))
  eq(screen_rows(9, 10), { "before 9", LEFT[1] })
  scroll("right 2")
  eq(screen_rows(9, 10), { "before 9", RIGHT[1] })
  eq(#helpers.notifications(child), 1)
  child.o.lines = 11
  scroll("left")
  eq(#helpers.notifications(child), 2)
end

T[":Rubric scroll"]["reports a wrong direction or number with its usage"] = function()
  open_lines(list("", WIDE, ""))
  local wrong = { "", "up", "right 0", "right -1", "right 1.5", "right x", "left 1 2", "3 right" }
  for index, args in ipairs(wrong) do
    scroll(args)
    local notifications = helpers.notifications(child)
    eq({ args, #notifications }, { args, index })
    eq(notifications[index], { msg = USAGE, level = vim.log.levels.ERROR })
  end
  eq(screen_rows(2, 7), LEFT)
end

T[":Rubric scroll"]["is completed"] = function()
  eq(child.fn.getcompletion("Rubric s", "cmdline"), { "scroll" })
  eq(child.fn.getcompletion("Rubric scroll ", "cmdline"), { "left", "right" })
  eq(child.fn.getcompletion("Rubric scroll r", "cmdline"), { "right" })
  eq(child.fn.getcompletion("Rubric scroll right ", "cmdline"), {})
end

-- The keys `zh` and `zl`, and their <Plug> mappings.
T["keys"] = MiniTest.new_set()

-- 111 columns as drawn, in a window of 50: 61 to scroll by.
local DIGITS = ""
for i = 0, 49 do
  DIGITS = DIGITS .. ("%02d"):format(i)
end
local WIDER = { "| Name | " .. DIGITS .. " |", "|---|---|", "| a | b |" }

-- How many columns the table WIDER, with its first row on the screen row `row`, is scrolled by.
local function offset(row)
  local text = screen_rows(row, row)[1]
  local drawn = "│ Name │ " .. DIGITS .. " │"
  -- Without the first column, which is a `…` when the table is scrolled.
  local seen = vim.fn.strcharpart(text, 1, 40)
  for at = 0, 70 do
    if vim.fn.strcharpart(drawn, at + 1, 40) == seen then
      return at
    end
  end
  return -1
end

local function leftcol()
  return child.fn.winsaveview().leftcol
end

T["keys"]["scroll a wide table by 6 columns, times the count, and stop at its ends"] = function()
  open_lines(list("", WIDER, ""))
  eq(offset(3), 0)
  child.type_keys("zh")
  eq(offset(3), 0)
  child.type_keys("zl")
  eq(offset(3), 6)
  child.type_keys("zl")
  eq(offset(3), 12)
  child.type_keys("zh")
  eq(offset(3), 6)
  child.type_keys("zh")
  child.type_keys("5zl")
  eq(offset(3), 30)
  child.type_keys("4zh")
  eq(offset(3), 6)
  child.type_keys("1000zl")
  local at_end = helpers.screen_text(child)
  eq(screen_rows(3, 3)[1]:find("4849 │", 1, true) ~= nil, true)
  child.type_keys("zl")
  eq(helpers.screen_text(child), at_end)
  child.type_keys("1000zh")
  eq(offset(3), 0)
  -- A count goes to the key alone.
  child.type_keys("5zl", "j")
  eq(child.fn.line("."), 2)
  local by_key = helpers.screen_text(child)
  child.cmd("Rubric scroll left 1000")
  child.cmd("Rubric scroll right 5")
  eq(helpers.screen_text(child), by_key)
  expect_no_errors()
end

T["keys"]["scroll the table under the cursor, else the nearest one in sight"] = function()
  child.o.lines = 30
  open_lines(list("", WIDE, "", "text", "", "", "", WIDE, ""), 3)
  local function moved()
    local out = {}
    for _, row in ipairs(screen_rows(1, 28)) do
      if row:find("◂", 1, true) then
        out[#out + 1] = row:find("◂─", 1, true) == 1
      end
    end
    return out
  end
  child.type_keys("zl")
  eq(moved(), { true, false })
  child.cmd("normal! 9G")
  child.type_keys("zl")
  eq(moved(), { true, true })
  child.cmd("normal! 6G")
  child.type_keys("zh")
  eq(moved(), { false, true })
  expect_no_errors()
end

T["keys"]["scroll a Mermaid diagram"] = function()
  open_lines({ "", "```mermaid", "flowchart LR", "A[Check out the code] --> B[Run the specs] --> C[Release it]", "```" })
  local start = helpers.screen_text(child)
  eq(start:find("▸", 1, true) ~= nil, true)
  child.type_keys("zl")
  eq(helpers.screen_text(child) ~= start, true)
  child.type_keys("zh")
  eq(helpers.screen_text(child), start)
  expect_no_errors()
end

T["keys"]["scroll the window where it does not wrap, with their count"] = function()
  open_lines(list(("x"):rep(200), "", WIDE, ""))
  child.cmd("set nowrap sidescroll=1")
  child.cmd("normal! 100|")
  child.fn.winrestview({ leftcol = 70 })
  child.type_keys("zl")
  eq(leftcol(), 71)
  child.type_keys("5zl")
  eq(leftcol(), 76)
  child.type_keys("3zh")
  eq(leftcol(), 73)
  child.type_keys("zh")
  eq(leftcol(), 72)
  expect_no_errors()
end

T["keys"]["scroll a window that does not wrap, and not the table that another window shows cut"] = function()
  child.o.lines = 34
  open_lines(list(("x"):rep(200), "", WIDE, ""))
  child.cmd("split")
  child.cmd("setlocal nowrap")
  child.cmd("normal! 100|")
  child.fn.winrestview({ leftcol = 70 })
  local function bar()
    return helpers.screen_text(child):match("◂[━─]+▸")
  end
  local before = bar()
  eq(type(before), "string")
  child.type_keys("2zl")
  eq(leftcol(), 72)
  eq(bar(), before)
  child.cmd("wincmd j")
  child.type_keys("2zl")
  eq(bar() ~= before, true)
end

T["keys"]["do nothing to a table that is out of sight, or while the scroll view is off"] = function()
  open_lines(list(WIDE, "", numbered("text ", 30)), 34)
  local before = helpers.screen_text(child)
  child.type_keys("2zl")
  eq(helpers.screen_text(child), before)
  child.cmd("normal! gg5G")
  eq(helpers.screen_text(child):find(LEFT[6], 1, true) ~= nil, true)

  setup({ scroll = { enabled = false } })
  before = helpers.screen_text(child)
  child.type_keys("2zl")
  eq(helpers.screen_text(child), before)
  -- The built-in keys: they scroll the window once it can.
  child.cmd("set nowrap")
  child.type_keys("3zl")
  eq(leftcol(), 3)
  child.type_keys("2zh")
  eq(leftcol(), 1)
  expect_no_errors()
end

T["keys"]["run a global mapping where there is nothing to scroll"] = function()
  child.cmd("nnoremap zl <Cmd>let g:ran = v:count<CR>")
  open_lines(list("", WIDE, ""))
  child.type_keys("2zl")
  eq(screen_rows(2, 7), RIGHT)
  eq(child.fn.exists("g:ran"), 0)
  child.cmd("set nowrap")
  child.type_keys("4zl")
  eq(child.g.ran, 4)
end

T["keys"]["are <Plug> mappings too, in every buffer"] = function()
  setup({ keymaps = { scroll_left = false, scroll_right = false } })
  child.cmd("nmap <Left> <Plug>(rubric-scroll-left)")
  child.cmd("nmap <Right> <Plug>(rubric-scroll-right)")
  open_lines(list("", WIDE, ""))
  eq(child.fn.maparg("zh", "n") .. child.fn.maparg("zl", "n"), "")
  child.type_keys("2<Right>")
  eq(screen_rows(2, 7), RIGHT)
  child.type_keys("2<Left>")
  eq(screen_rows(2, 7), LEFT)
  child.cmd("enew")
  child.cmd("set nowrap")
  child.api.nvim_buf_set_lines(0, 0, -1, false, { ("x"):rep(200) })
  child.cmd("normal! 40|")
  child.type_keys("4<Right>")
  eq(leftcol(), 4)
  child.type_keys("3<Left>")
  eq(leftcol(), 1)
  expect_no_errors()
end

T["keys"]["move with the `keymaps` option, and scroll the window under their new keys too"] = function()
  setup({ keymaps = { scroll_left = "<S-Left>", scroll_right = "<S-Right>" } })
  open_lines(list("", WIDE, ""))
  eq(child.fn.maparg("zh", "n") .. child.fn.maparg("zl", "n"), "")
  child.type_keys("2<S-Right>")
  eq(screen_rows(2, 7), RIGHT)
  child.type_keys("2<S-Left>")
  eq(screen_rows(2, 7), LEFT)
  child.cmd("set nowrap")
  child.cmd("normal! 3G40|")
  child.type_keys("3<S-Right>")
  eq(leftcol(), 3)
  child.type_keys("<S-Left>")
  eq(leftcol(), 2)
  expect_no_errors()
end

T["keys"]["are set in Normal mode only, and go with :Rubric disable"] = function()
  open_lines(list("", WIDE, ""))
  for _, key in ipairs({ "zh", "zl" }) do
    eq(child.fn.maparg(key, "n", false, true).buffer, 1)
    for _, mode in ipairs({ "x", "s", "o", "i", "c", "t" }) do
      eq({ key, mode, child.fn.maparg(key, mode) }, { key, mode, "" })
    end
  end
  child.cmd("Rubric disable")
  eq(child.fn.maparg("zh", "n") .. child.fn.maparg("zl", "n"), "")
end

T["keys"]["leave a mapping of the buffer alone"] = function()
  child.cmd("autocmd FileType markdown nnoremap <buffer> zl <Cmd>let g:ran = 1<CR>")
  open_lines(list("", WIDE, ""))
  setup({})
  child.type_keys("zl")
  eq(child.g.ran, 1)
  eq(screen_rows(2, 7), LEFT)
  child.cmd("Rubric disable")
  eq(child.fn.maparg("zl", "n"), "<Cmd>let g:ran = 1<CR>")
  eq(child.fn.maparg("zh", "n"), "")
end

T["position"] = MiniTest.new_set()

T["position"]["is kept when the text around the table and the table itself are edited"] = function()
  child.o.lines = 24
  open_lines(list("before", "", WIDE, "", "after"))
  scroll("right 2")
  local function wait_for(first)
    helpers.wait(
      child,
      ("vim.fn.screenstring(%d, 1) == '…' and vim.fn.screenstring(%d, 1) ~= '…'"):format(first, first - 1)
    )
    eq(screen_rows(first, first + 5), RIGHT)
  end
  child.type_keys("O", "new", "<Esc>")
  wait_for(4)
  child.type_keys("2G", "dd")
  wait_for(3)
  child.type_keys("gg", "dd")
  wait_for(2)
  child.api.nvim_buf_set_lines(0, 0, 0, false, { "a", "b" })
  wait_for(4)
  -- Text typed into a cell: leaving insert mode aligns the source.
  child.type_keys("4G", "fna", "x", "<Esc>", "gg")
  helpers.wait(child, "vim.fn.screenstring(5, 1) == '…'")
  eq(screen_rows(4, 4)[1]:sub(1, 3), "…")
  child.type_keys("u", "gg")
  helpers.wait(child, "vim.fn.screenstring(5, 1) == '…'")
  -- Deleted and brought back.
  child.type_keys("4G", "3dd", "gg")
  helpers.wait(child, "vim.fn.screenstring(4, 1) ~= '…'")
  child.type_keys("u", "gg")
  helpers.wait(child, "vim.fn.screenstring(5, 1) == '…'")
  expect_no_errors()
end

T["position"]["is kept when all lines are replaced"] = function()
  open_lines(list("before", WIDE, "", "after"))
  scroll("right 2")
  local lines = child.api.nvim_buf_get_lines(0, 0, -1, false)
  lines[4] = lines[4]:gsub("end", "END")
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  vim.uv.sleep(200)
  eq(screen_rows(5, 5), { (RIGHT[4]:gsub("end", "END")) })
  eq(screen_rows(2, 2), { RIGHT[1] })
  expect_no_errors()
end

T["position"]["does not pass to a table drawn for the first time after another one was deleted"] = function()
  open_lines(list("before", WIDE, "", numbered("text ", 200), "", WIDE, "", "after"))
  scroll("right 2")
  child.type_keys("2G", "3dd")
  vim.uv.sleep(200)
  child.type_keys("G")
  local rows = table.concat(screen_rows(1, 10), "\n")
  eq({ rows:find(LEFT[2], 1, true) ~= nil, rows:find(RIGHT[2], 1, true) }, { true, nil })
  expect_no_errors()
end

T["position"]["does not pass from a deleted table to the one after it"] = function()
  open_lines(list("before", WIDE, "", WIDE, "", "after"))
  scroll("right 2")
  child.type_keys("2G", "4dd", "gg")
  helpers.wait(
    child,
    "vim.fn.screenstring(3, 1) == '│' and vim.fn.screenstring(8, 1) == 'a' or vim.fn.screenstring(9, 1) == 'a'"
  )
  eq(screen_rows(2, 7), LEFT)
  expect_no_errors()
end

T["position"]["is in range after a resize, which cuts the table anew or draws it without a bar"] = function()
  open_lines(list("before", WIDE, "", "after"))
  scroll("right 2")
  eq(screen_rows(2, 7), RIGHT)
  child.o.columns = 55
  helpers.wait(child, "vim.fn.screenstring(3, 55) == '│'")
  eq(screen_rows(7, 7), { "◂" .. ("─"):rep(4) .. ("━"):rep(49) .. "▸" })
  child.o.columns = 60
  helpers.wait(child, "vim.fn.screenstring(3, 1) == '│'")
  local screen = screen_rows(2, 8)
  eq({ screen[1]:sub(1, 3), screen[6], screen[7] }, { "┌", "", "after" })
  child.o.columns = 50
  helpers.wait(child, "vim.fn.screenstring(7, 1) == '◂'")
  eq(screen_rows(2, 7), RIGHT)
  expect_no_errors()
end

T["position"]["is the same in two windows, cut to the narrower one"] = function()
  child.o.columns = 81
  open_lines(list("before", WIDE, "", "after"))
  child.cmd("vsplit | vertical resize 30")
  helpers.wait(child, "vim.fn.screenstring(3, 30) == '…'")
  scroll("right")
  for _, row in ipairs(screen_rows(2, 7)) do
    local text = vim.fn.split(row, [[\zs]])
    local narrow, wide = table.concat(text, "", 1, 30), table.concat(text, "", 32)
    eq(narrow, wide)
    eq(vim.api.nvim_strwidth(narrow), 30)
  end
  expect_no_errors()
end

T["position"]["is dropped with the buffer's rendering"] = function()
  open_lines(list("before", WIDE, "", "after"))
  scroll("right 2")
  child.cmd("Rubric disable")
  eq(child.lua_get([[#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces()["rubric.scroll"], 0, -1, {})]]), 0)
  child.cmd("Rubric enable")
  eq(screen_rows(2, 7), LEFT)
  expect_no_errors()
end

T["scrolling the window"] = MiniTest.new_set()

-- The number of the row of a tall table() that is the first in sight.
local function first_row()
  return tonumber((rows_in_sight()[1] or "row 0"):match("%d+"))
end

local WHEEL_DOWN, WHEEL_UP = "<ScrollWheelDown><0,0>", "<ScrollWheelUp><0,0>"

T["scrolling the window"]["moves by the lines asked for in a table taller than it"] = function()
  child.o.mouse = "a"
  open_lines(list("before", "", tall(60), "", numbered("after ", 20)), 14)
  child.type_keys("zt")
  local moves = {
    { "<C-e>", 1 },
    { "<C-e>", 1 },
    { "3<C-e>", 3 },
    { WHEEL_DOWN, 3 },
    { WHEEL_DOWN, 3 },
    { "<C-d>", child.wo.scroll },
    { "<C-d>", child.wo.scroll },
    { "<C-f>", child.api.nvim_win_get_height(0) - 2 },
    { "<C-b>", 2 - child.api.nvim_win_get_height(0) },
    { "<C-u>", -child.wo.scroll },
    { WHEEL_UP, -3 },
    { WHEEL_UP, -3 },
    { "3<C-y>", -3 },
    { "<C-y>", -1 },
  }
  local top = first_row()
  for index, move in ipairs(moves) do
    child.type_keys(move[1])
    top = top + move[2]
    eq({ index, move[1], first_row() }, { index, move[1], top })
    local line, height = child.fn.winline(), child.api.nvim_win_get_height(0)
    eq({ index, line >= 1 and line <= height }, { index, true })
  end
  expect_no_errors()
end

T["scrolling the window"]["goes into a table taller than it from the text above, line by line"] = function()
  child.o.mouse = "a"
  -- With text after the table, and at the end of the buffer.
  for _, after in ipairs({ { "", "after" }, {} }) do
    for keys, first in pairs({
      ["3<C-e>"] = 1,
      [WHEEL_DOWN] = 1,
      ["8<C-e>"] = 4,
      ["<C-f>"] = 4,
      ["<S-Down>"] = 4,
      ["i<PageDown>"] = 4,
    }) do
      open_lines(list("intro", "", tall(60), after))
      child.type_keys(keys)
      eq({ #after, keys, first_row() }, { #after, keys, first })
      child.type_keys("<Esc>")
    end
  end
  expect_no_errors()
end

T["scrolling the window"]["moves the cursor no further than it must"] = function()
  open_lines(list(numbered("before ", 6), tall(60), "", "after"), 12)
  child.fn.winrestview({ topline = 6 })
  child.type_keys("10<C-e>")
  eq(child.fn.winline(), 1)
  local height = child.api.nvim_win_get_height(0)
  child.type_keys("4j", "<C-d>")
  eq(child.fn.winline(), 5)
  child.type_keys("<C-u>")
  eq(child.fn.winline(), 5)
  eq(height, child.api.nvim_win_get_height(0))
  expect_no_errors()
end

T["scrolling the window"]["goes on at both edges of a table taller than it with 'scrolloff'"] = function()
  child.o.mouse = "a"
  child.o.lines = 24
  local table_lines = tall(40)
  for _, case in ipairs({
    -- What follows the table, 'scrolloff', the first keys, the key, how often, the lines by key.
    { { "", "after" }, 0, "gg", "<C-d>", 3, 11 },
    { { "", "after" }, 5, "gg", "<C-d>", 3, 11 },
    { {}, 5, "gg", "<C-d>", 3, 11 },
    { {}, 5, "10G", WHEEL_DOWN, 9, 3 },
    { {}, 3, "10G", "<C-e>", 20, 1 },
    { {}, 5, "G", WHEEL_UP, 9, -3 },
    { {}, 3, "G", "<C-y>", 20, -1 },
    { list("", numbered("after ", 8)), 0, "G", "<C-b>", 2, -20 },
    { list("", numbered("after ", 8)), 5, "G", "<C-b>", 2, -20 },
    { {}, 0, "G", "<C-b>", 2, -20 },
    { list("", numbered("after ", 30)), 0, "G", "<C-u>", 6, -11 },
  }) do
    local after, scrolloff, start, key, times, lines = unpack(case)
    local source = list(numbered("before ", 12), "", table_lines, after)
    child.o.scrolloff = scrolloff
    open_lines(source)
    child.type_keys(start)
    -- The lines above the top of the window, as they are drawn: the rows are numbered.
    local function above()
      local rows = vim.split(helpers.screen_text(child), "\n")
      for index = 1, 22 do
        local row = tonumber(rows[index]:match("^[│|]+ row (%d+)") or rows[index]:match("^│ row (%d+)"))
        local before, behind = rows[index]:match("^before (%d+)"), rows[index]:match("^after (%d+)")
        -- Nothing that takes two lines, the row of the cursor, comes before it.
        if row or before or behind then
          local at = row and 15 + row or before and before - 1 or 58 + behind
          local cursor = child.fn.winline()
          local wrapped = cursor < index and #child.api.nvim_get_current_line() > 50 and 1 or 0
          return at - index + 1 + wrapped
        end
      end
    end
    local top = above()
    for step = 1, times do
      child.type_keys(key)
      top = math.max(top + lines, 0)
      eq({ case, step, above() }, { case, step, top })
    end
  end
  expect_no_errors()
end

T["scrolling the window"]["takes no part of another command for a key that scrolls"] = function()
  child.o.lines = 24
  open_lines(list("before MLH mlh gz", "", tall(30), "", "after"))
  for _, case in ipairs({ { "fM", 7 }, { "0fL", 8 }, { "0tH", 8 }, { "0rM", 0 }, { "0mM", 0 }, { "yL", 0 } }) do
    child.type_keys(case[1])
    vim.uv.sleep(10)
    eq({ case[1], child.api.nvim_win_get_cursor(0) }, { case[1], { 1, case[2] } })
  end
  -- A character that starts a command, but is the one of `f` or typed as text.
  open_lines(list(numbered("before ", 6), tall(60), "", "after"), 30)
  child.type_keys("zz", "0fg")
  local top = first_row()
  child.type_keys("<C-d>")
  eq(first_row(), top + 11)
  child.type_keys("i", "g", "<PageDown>")
  eq(first_row(), top + 31)
  child.type_keys("<Esc>")
  expect_no_errors()
end

T["scrolling the window"]["works right after a change of the text"] = function()
  child.o.lines = 24
  open_lines(list(numbered("before ", 6), tall(60), "", "after"), 30)
  child.type_keys("zz", "fh")
  for keys, lines in pairs({ ["rx<C-e>"] = 1, ["ry<C-d>"] = 11, ["rz<C-u>"] = -11 }) do
    local top = first_row()
    child.type_keys(keys)
    eq({ keys, first_row() - top }, { keys, lines })
    vim.uv.sleep(200)
    eq({ keys, first_row() - top }, { keys, lines })
  end
  expect_no_errors()
end

T["scrolling the window"]["does not happen when the window gets another height or shows the buffer again"] = function()
  child.o.lines = 18
  open_lines(list(numbered("before ", 6), tall(30), "", "after"), 20)
  child.type_keys("zz")
  local top = first_row()
  for _, commands in ipairs({ { "help", "close" }, { "botright 3new", "close" }, { "enew", "buffer #" } }) do
    for _, command in ipairs(commands) do
      child.cmd(command)
      child.cmd("redraw")
    end
    eq({ commands[1], first_row() }, { commands[1], top })
  end
  child.o.lines = 10
  child.cmd("redraw")
  child.o.lines = 18
  child.cmd("redraw")
  eq(first_row(), top)
  expect_no_errors()
end

T["scrolling the window"]["does not happen when the table becomes text or fits"] = function()
  child.o.lines = 18
  local lines = list(numbered("before ", 6), tall(30), "", "after")
  for command, undo in pairs({ ["set nowrap"] = "set wrap", ["set columns=140"] = "set columns=50" }) do
    open_lines(lines, 20)
    child.type_keys("zz")
    local top = first_row()
    child.cmd(command)
    child.cmd("redraw")
    vim.uv.sleep(50)
    eq({ command, first_row() }, { command, top })
    child.cmd(undo)
  end
  expect_no_errors()
end

T["scrolling the window"]["goes by 'window' for a page when there is one window"] = function()
  child.o.lines = 18
  child.o.window = 6
  open_lines(list(numbered("before ", 6), tall(60), "", "after"), 30)
  child.type_keys("zt")
  local top = first_row()
  child.type_keys("<C-f>")
  eq(first_row(), top + 4)
  child.type_keys("<C-b>")
  eq(first_row(), top)
  expect_no_errors()
end

T["scrolling the window"]["does not happen with H, M and L"] = function()
  open_lines(list(numbered("before ", 6), tall(60), "", "after"), 30)
  child.type_keys("zz")
  local top, height = first_row(), child.api.nvim_win_get_height(0)
  child.type_keys("L")
  eq({ first_row() - top <= 1, child.fn.winline() >= height - 1 }, { true, true })
  top = first_row()
  child.type_keys("H")
  eq({ first_row(), child.fn.winline() }, { top, 1 })
  child.type_keys("3H")
  eq({ first_row(), child.fn.winline() }, { top, 3 })
  child.type_keys("M")
  eq({ first_row(), math.abs(child.fn.winline() - height / 2) <= 1 }, { top, true })
  -- With the table only partly in the window: the text of the last row in sight takes two lines.
  child.type_keys("gg", "L")
  eq({ screen_rows(1, 1)[1], child.fn.winline() }, { "before 2", height - 1 })
  expect_no_errors()
end

T["scrolling the window"]["enters and leaves a table taller than it with the wheel, both ways"] = function()
  child.o.mouse = "a"
  open_lines(list(numbered("before ", 6), "", tall(30), "", numbered("after ", 30)))
  local seen = {}
  for _ = 1, 16 do
    child.type_keys(WHEEL_DOWN)
    seen[#seen + 1] = first_row()
  end
  eq(seen, { 1, 1, 1, 3, 6, 9, 12, 15, 18, 21, 24, 27, 30, 0, 0, 0 })
  seen = {}
  for _ = 1, 17 do
    child.type_keys(WHEEL_UP)
    seen[#seen + 1] = first_row()
  end
  for index = 5, 12 do
    eq({ index, seen[index - 1] - seen[index] }, { index, 3 })
  end
  eq({ seen[13], screen_rows(1, 1)[1] }, { 1, "before 1" })
  expect_no_errors()
end

T["scrolling the window"]["does not happen when another window is entered or its cursor moves"] = function()
  child.o.lines = 14
  child.o.columns = 101
  open_lines(list("before", "", tall(40), "", "after"), 20)
  child.cmd("vsplit")
  child.cmd("normal! 30Gzz")
  child.cmd("wincmd l")
  child.cmd("normal! 30Gzz")
  -- What the left window shows, without the row of its cursor, which may show its text.
  local function left()
    local out = {}
    for _, row in ipairs(screen_rows(1, 11)) do
      out[#out + 1] = vim.fn.strcharpart(row, 0, 50):match("row %d+") or ""
    end
    return out
  end
  child.cmd("wincmd h")
  local before = left()
  eq(before[1] ~= "", true)
  child.lua([[_G.float = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), true,
    { relative = "editor", row = 2, col = 70, width = 5, height = 2 })]])
  eq(left(), before)
  child.lua([[vim.api.nvim_win_close(_G.float, true)]])
  eq(left(), before)
  child.cmd("wincmd l")
  eq(left(), before)
  for _ = 1, 8 do
    child.type_keys("j")
  end
  eq(left(), before)
  child.cmd("wincmd h")
  eq(left(), before)
  expect_no_errors()
end

T["scrolling the window"]["does not happen when the text changes"] = function()
  open_lines(list(numbered("before ", 9), "", tall(40), "", "after"), 40)
  child.type_keys("zz")
  local top = first_row()
  eq(top > 5, true)
  -- Above the table, in it (which aligns its source), and undone.
  child.api.nvim_buf_set_lines(0, 0, 5, false, {})
  vim.uv.sleep(200)
  eq({ first_row(), child.api.nvim_win_get_cursor(0)[1] }, { top, 35 })
  child.api.nvim_buf_set_lines(0, 0, 0, false, { "one", "two" })
  vim.uv.sleep(200)
  eq(first_row(), top)
  child.type_keys("0fha", "xxxxxxxx", "<Esc>")
  vim.uv.sleep(200)
  eq(first_row(), top)
  child.type_keys("u")
  vim.uv.sleep(200)
  eq(first_row(), top)
  -- All lines replaced, as a formatter may do.
  local lines = child.api.nvim_buf_get_lines(0, 0, -1, false)
  scroll("right")
  local before = screen_rows(1, 1)
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  vim.uv.sleep(200)
  eq(screen_rows(1, 1), before)
  expect_no_errors()
end

T["scrolling the window"]["goes line by line past a table with CTRL-E and CTRL-Y"] = function()
  child.o.lines = 30
  open_lines(list(numbered("before ", 4), WIDE, "", numbered("after ", 30)), 8)
  child.fn.winrestview({ topline = 8, topfill = 0, lnum = 8 })
  local shown = list(numbered("before ", 4), LEFT, "")
  eq(screen_rows(1, 1), { "" })
  for line = 10, 2, -1 do
    child.type_keys("<C-y>")
    eq({ line, screen_rows(1, 1)[1] }, { line, shown[line] })
  end
  child.fn.winrestview({ topline = 1, lnum = 8 })
  eq(screen_rows(1, 1), { "before 1" })
  for line = 2, 11 do
    child.type_keys("<C-e>")
    eq({ line, screen_rows(1, 1)[1] }, { line, shown[line] })
  end
  expect_no_errors()
end

T["scrolling the window"]["goes through a table taller than it, up and down"] = function()
  open_lines(list("before", "", tall(30), "", numbered("after ", 20)))
  local function cursor_in_sight()
    local line, height = child.fn.winline(), child.api.nvim_win_get_height(0)
    eq({ line >= 1, line <= height }, { true, true })
  end
  -- Every row is seen on the way down, and the one of the cursor always.
  child.type_keys("4G")
  for row = 1, 30 do
    child.type_keys("j")
    eq(vim.list_contains(rows_in_sight(), "row " .. row), true)
    cursor_in_sight()
  end
  -- On the way up the window stays where it is until the cursor reaches its top.
  local top = rows_in_sight()[1]
  child.type_keys("k")
  child.type_keys("k")
  eq(rows_in_sight()[1], top)
  -- CTRL-Y never sticks, nor leaves the cursor out of sight, and passes no row over.
  local last = tonumber(top:match("%d+"))
  for _ = 1, 80 do
    child.type_keys("<C-y>")
    cursor_in_sight()
    local first = tonumber((rows_in_sight()[1] or "row 1"):match("%d+"))
    eq(first <= last and first >= last - 1, true)
    last = first
  end
  eq(screen_rows(1, 1), { "before" })
  expect_no_errors()
end

return T
