-- The mouse on what is wider than the window (lua/rubric/mouse.lua): the horizontal wheel over a table
-- or a diagram that is cut, clicks and drags on its scroll bar, and events anywhere else.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.setup()
      child.o.mouse = "a"
    end,
    post_once = child.stop,
  },
})

-- 59 columns as drawn, in a window of 50: 9 to scroll by. Its bar has a thumb of 40 columns, and 8 free.
local WIDE = {
  "| Column one | Column two | Column three | Four |",
  "|---|---|---|---|",
  "| some longer text | more text here | and more | end |",
}

-- A table of `columns` columns of 20, 21 as drawn, and 1 more.
local function wide(columns)
  local cells, line = {}, {}
  for i = 1, columns do
    cells[i] = ("column %02d is this one"):format(i):sub(1, 18)
    line[i] = "---"
  end
  return { "| " .. table.concat(cells, " | ") .. " |", "|" .. table.concat(line, "|") .. "|", "| x |" }
end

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

-- Let the child do what it scheduled, and what that scheduled. It handles keys it got before a request.
local function settle()
  child.lua([[
    for _ = 1, 3 do
      vim.cmd.redraw()
      local done = false
      vim.schedule(function() done = true end)
      vim.wait(1000, function() return done end, 1)
    end
  ]])
end

-- Open a Markdown file made of `lines`, with the cursor on `line` (default: the first one).
local function open_lines(lines, line)
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.fn.writefile(lines, path)
  helpers.edit(child, path)
  child.api.nvim_win_set_cursor(0, { line or 1, 0 })
  child.cmd("redraw")
  settle()
end

-- The rows of the screen, without their trailing spaces.
local function screen_rows()
  local out = {}
  for i, row in ipairs(vim.split(helpers.screen_text(child), "\n")) do
    out[i] = (row:gsub("%s+$", ""))
  end
  return out
end

-- The rows of the screen that are a scroll bar, 1-based.
local function bars()
  local out = {}
  for i, row in ipairs(screen_rows()) do
    if row:find("◂", 1, true) then
      out[#out + 1] = i
    end
  end
  return out
end

-- How far each block of `buf` is scrolled (default: the current buffer's), from top to bottom.
local function offsets(buf)
  return child.lua(
    [[
      local kept = {}
      for i = 1, 60 do
        local name, value = debug.getupvalue(require("rubric.scroll").is_cut, i)
        if name == "kept" then kept = value break end
      end
      local buf = ... or vim.api.nvim_get_current_buf()
      return vim.tbl_map(function(drawn) return drawn.offset end, kept[buf] and kept[buf].drawn or {})
    ]],
    { buf }
  )
end

-- Send a mouse event at a place of the screen (1-based).
local function mouse(button, action, row, column)
  child.api.nvim_input_mouse(button, action, "", 0, row - 1, column - 1)
  settle()
end

local function click(row, column)
  -- So that it is no double click.
  child.o.mousetime = 1
  vim.uv.sleep(5)
  mouse("left", "press", row, column)
  mouse("left", "release", row, column)
end

-- What an event of the mouse may change besides a block.
local function place()
  return {
    win = child.api.nvim_get_current_win(),
    cursor = child.api.nvim_win_get_cursor(0),
    mode = child.fn.mode(1),
    view = child.fn.winsaveview(),
  }
end

local function expect_no_errors()
  eq(helpers.notifications(child), {})
  eq(child.v.errmsg, "")
end

local BEFORE = { "one", "two", "three" }

T["wheel"] = MiniTest.new_set()

T["wheel"]["scrolls the table under the pointer by 6 columns, on each of its rows and on its bar"] = function()
  open_lines(list(BEFORE, WIDE, "", "after"))
  local before, bar = place(), bars()[1]
  eq(bar, 9)
  for row = 4, bar do
    mouse("wheel", "right", row, 20)
    eq({ row, offsets() }, { row, { 6 } })
    mouse("wheel", "left", row, 20)
    eq({ row, offsets() }, { row, { 0 } })
  end
  for _, row in ipairs({ 3, bar + 1, bar + 2 }) do
    mouse("wheel", "right", row, 20)
    eq({ row, offsets() }, { row, { 0 } })
  end
  mouse("wheel", "right", bar, 20)
  mouse("wheel", "right", bar, 20)
  mouse("wheel", "right", bar, 20)
  eq(offsets(), { 9 })
  eq(screen_rows()[5], "…ne       │ Column two     │ Column three │ Four │")
  eq(place(), before)
  expect_no_errors()
end

T["wheel"]["scrolls the table under the pointer, not that of the cursor or a nearer one"] = function()
  child.o.lines = 24
  open_lines(list(WIDE, "", WIDE, "", "after"), 1)
  local second = bars()[2]
  for row = second - 1, second do
    mouse("wheel", "right", row, 3)
  end
  eq(offsets(), { 0, 9 })
  -- Tables with no line between them hang on the same row.
  open_lines(list("one", WIDE, "text", "", WIDE, "```mermaid", "graph LR", "A[" .. ("a"):rep(70) .. "]", "```"))
  local all = bars()
  eq(#all, 3)
  mouse("wheel", "right", all[2], 3)
  eq(offsets(), { 0, 6, 0 })
  mouse("wheel", "right", all[2] + 1, 3)
  eq(offsets(), { 0, 6, 6 })
  expect_no_errors()
end

T["wheel"]["scrolls a table on the row that shows its text, and one that ends the buffer"] = function()
  open_lines(list(BEFORE, WIDE), 6)
  local row = child.fn.screenpos(0, 6, 1).row
  mouse("wheel", "right", row, 3)
  eq(offsets(), { 6 })
  -- The text wraps.
  mouse("wheel", "right", row + 1, 3)
  eq(offsets(), { 9 })
  click(bars()[1], 1)
  eq(offsets(), { 3 })
  child.api.nvim_win_set_cursor(0, { 1, 0 })
  settle()
  click(bars()[1], 50)
  eq(offsets(), { 9 })
  eq(child.api.nvim_win_get_cursor(0), { 1, 0 })
  mouse("wheel", "left", bars()[1] + 1, 3)
  eq(offsets(), { 9 })
  expect_no_errors()
end

T["wheel"]["works in every mode"] = function()
  for keys, mode in pairs({ i = "i", v = "v", V = "V", ["gh"] = "s", R = "R" }) do
    open_lines(list(BEFORE, WIDE, "", "after"), 2)
    child.type_keys(keys)
    mouse("wheel", "right", 6, 20)
    click(bars()[1], 50)
    eq({ keys, offsets(), child.fn.mode(), child.fn.line(".") }, { keys, { 9 }, mode, 2 })
    child.type_keys("<Esc>")
  end
  -- An operator is given up.
  open_lines(list(BEFORE, WIDE, "", "after"), 2)
  child.type_keys("d")
  click(bars()[1], 50)
  eq({ offsets(), child.fn.mode(1), child.fn.getline(2) }, { { 6 }, "n", "two" })
  eq(child.fn.line("$"), 8)
  expect_no_errors()
end

T["wheel"]["scrolls a Mermaid diagram, whose bar may cover a row"] = function()
  child.o.lines = 24
  local source = { "```mermaid", "graph LR", "A[" .. ("a"):rep(40) .. "] --> B[" .. ("b"):rep(40) .. "]", "```" }
  open_lines(list("one", source, "", "after"))
  mouse("wheel", "right", bars()[1] - 2, 20)
  eq(offsets(), { 6 })
  click(bars()[1], 1)
  eq(offsets(), { 0 })
  -- The cursor of a window that is not the current one is on its last row, which the bar covers.
  open_lines(source, 4)
  local buf = child.api.nvim_get_current_buf()
  child.cmd("new")
  settle()
  local bar = bars()[1]
  eq(child.fn.screenpos(child.fn.bufwinid(buf), 4, 1).row, bar)
  click(bar, 50)
  eq(offsets(buf), { 6 })
  mouse("wheel", "right", bar, 20)
  eq(offsets(buf), { 12 })
  mouse("wheel", "left", bar - 1, 20)
  eq(offsets(buf), { 6 })
  expect_no_errors()
end

T["wheel"]["goes by the lines on the screen, whatever takes some"] = function()
  local cases = {
    winbar = "vim.wo.winbar = 'the bar'",
    numbers = "vim.wo.number = true vim.wo.signcolumn = 'yes'",
    folds = "vim.cmd('1,2fold')",
    ["scrolled into it"] = "vim.fn.winrestview({ topline = 7, topfill = 3, lnum = 8 })",
    ["lines of another plugin"] = [[
      local ns = vim.api.nvim_create_namespace("other")
      local lines = { { { "virtual" } }, { { "virtual" } } }
      vim.api.nvim_buf_set_extmark(0, ns, 6, 0, { virt_lines = lines, virt_lines_above = true })
      vim.api.nvim_buf_set_extmark(0, ns, 0, 0, { virt_lines = lines })
    ]],
    smoothscroll = [[
      vim.wo.smoothscroll = true
      vim.api.nvim_buf_set_lines(0, 0, 1, true, { ("word "):rep(40) })
      vim.cmd("normal! \5")
    ]],
    split = "vim.cmd('leftabove vnew') vim.cmd('wincmd p')",
    float = [[
      vim.api.nvim_open_win(0, true, { relative = "editor", row = 3, col = 4, width = 40, height = 14, border = "single" })
      vim.wo.winbar = "the bar"
      vim.wo.wrap = true
    ]],
  }
  for name, code in pairs(cases) do
    child.setup()
    child.o.mouse = "a"
    child.o.lines = 24
    open_lines(list(BEFORE, WIDE, "", "after", "last"))
    child.lua(code)
    child.cmd("redraw")
    settle()
    local rows, bar, column = screen_rows(), nil, nil
    for i, row in ipairs(rows) do
      local at = row:find("◂", 1, true)
      -- That of the float is the last one it covers.
      if at and (not bar or name == "float" and at > 4) then
        bar, column = i, vim.api.nvim_strwidth(row:sub(1, at - 1)) + 1
      end
    end
    eq({ name, bar ~= nil }, { name, true })
    local right = vim.api.nvim_strwidth(rows[bar]:match("^(.*)▸"))
    mouse("wheel", "right", bar + 1, column + 3)
    eq({ name, offsets() }, { name, { 0 } })
    click(bar, right + 1)
    eq({ name, offsets() }, { name, { 6 } })
    click(bar, column)
    eq({ name, offsets() }, { name, { 0 } })
    mouse("wheel", "right", bar - 1, column + 3)
    eq({ name, offsets() }, { name, { 6 } })
    expect_no_errors()
  end
  expect_no_errors()
end

T["wheel"]["scrolls a table that ends the buffer in a window that starts with it"] = function()
  child.o.lines = 16
  open_lines(list("one", "", "two", "", "three", "", WIDE))
  child.type_keys("G")
  child.cmd("new")
  settle()
  local win = child.fn.win_getid(2)
  local view = child.lua("return vim.api.nvim_win_call(..., vim.fn.winsaveview)", { win })
  -- The row its lines hang below, the sixth, is above the window.
  eq({ view.topline > 6, view.topfill }, { true, 6 })
  local buf, before = child.api.nvim_win_get_buf(win), place()
  local bar = bars()[1]
  for row = bar - 5, bar do
    mouse("wheel", "right", row, 9)
    eq({ row, offsets(buf) }, { row, { 6 } })
    mouse("wheel", "left", row, 9)
    eq({ row, offsets(buf) }, { row, { 0 } })
  end
  click(bar, 50)
  eq(offsets(buf), { 6 })
  eq(place(), before)
  expect_no_errors()
end

T["wheel"]["goes by the screen when 'smoothscroll' left columns to skip in a row without them"] = function()
  child.o.lines = 24
  -- An empty row, and one that wraps: Neovim shows one line of either.
  for _, case in ipairs({ { "", 50 }, { ("b"):rep(70), 100 } }) do
    open_lines(list(("a"):rep(120), case[1], "", WIDE, "", "after", vim.split(("x\n"):rep(30), "\n")), 10)
    child.wo.smoothscroll = true
    child.fn.winrestview({ topline = 2, skipcol = case[2] })
    settle()
    local bar = bars()[1]
    eq({ case, bar }, { case, 8 })
    click(bar, 50)
    eq({ case, child.fn.winsaveview().skipcol, offsets() }, { case, case[2], { 6 } })
    mouse("wheel", "left", bar + 1, 9)
    eq({ case, offsets() }, { case, { 6 } })
  end
  expect_no_errors()
end

T["scroll bar"] = MiniTest.new_set()

T["scroll bar"]["scrolls by 6 columns with a click on an arrow, also a double one"] = function()
  open_lines(list(BEFORE, wide(10), "", "after"), 2)
  local before, bar = place(), bars()[1]
  click(bar, 50)
  eq(offsets(), { 6 })
  click(bar, 50)
  eq(offsets(), { 12 })
  click(bar, 1)
  eq(offsets(), { 6 })
  eq(place(), before)
  child.o.mousetime = 5000
  for count = 1, 5 do
    mouse("left", "press", bar, 50)
    mouse("left", "release", bar, 50)
    eq(offsets(), { 6 + 6 * count })
  end
  eq(place(), before)
  expect_no_errors()
end

T["scroll bar"]["scrolls by the width with a click on the track, towards it"] = function()
  open_lines(list(BEFORE, wide(10), "", "after"), 2)
  local before, bar = place(), bars()[1]
  click(bar, 49)
  eq(offsets(), { 50 })
  click(bar, 49)
  eq(offsets(), { 100 })
  click(bar, 2)
  eq(offsets(), { 50 })
  click(bar, 2)
  click(bar, 2)
  eq(offsets(), { 0 })
  -- On the thumb nothing happens.
  click(bar, 2)
  eq(offsets(), { 0 })
  eq(place(), before)
  expect_no_errors()
end

T["scroll bar"]["moves with the pointer while its thumb is dragged, up to both ends"] = function()
  child.lua(
    "_G.modes = {} vim.api.nvim_create_autocmd('ModeChanged', { callback = function() table.insert(_G.modes, vim.v.event) end })"
  )
  open_lines(list(BEFORE, wide(10), "", "after"), 2)
  local before, bar = place(), bars()[1]
  local function thumb()
    local row = screen_rows()[bar]
    return vim.api.nvim_strwidth(row:sub(1, row:find("━", 1, true) - 1)) + 1
  end
  eq(thumb(), 2)
  mouse("left", "press", bar, 5)
  eq(offsets(), { 0 })
  mouse("left", "drag", bar, 15)
  eq(thumb(), 12)
  -- Off the bar.
  mouse("left", "drag", 1, 25)
  eq(thumb(), 22)
  local there = offsets()
  mouse("left", "drag", bar + 1, 50)
  local furthest = offsets()[1]
  mouse("left", "drag", 12, 25)
  eq(offsets(), there)
  mouse("left", "drag", bar, 1)
  eq(offsets(), { 0 })
  mouse("left", "drag", bar, 25)
  mouse("left", "release", 2, 25)
  eq(offsets(), there)
  -- It is over.
  mouse("left", "drag", bar, 40)
  eq(offsets(), there)
  eq(place(), before)
  eq(child.lua_get("#_G.modes"), 0)
  child.cmd("Rubric scroll right 99")
  eq(offsets(), { furthest })
  -- Nothing moves until the pointer does, and nothing with a drag from an arrow.
  child.cmd("Rubric scroll left 7")
  mouse("left", "press", bar, thumb() + 1)
  mouse("left", "drag", bar + 1, thumb() + 1)
  eq(offsets(), { furthest - 42 })
  mouse("left", "release", bar + 1, thumb() + 1)
  child.cmd("Rubric scroll left 99")
  mouse("left", "press", bar, 50)
  mouse("left", "drag", bar - 2, 20)
  mouse("left", "drag", 1, 3)
  mouse("left", "release", 1, 3)
  eq(offsets(), { 6 })
  eq(place(), before)
  expect_no_errors()
end

T["scroll bar"]["does not start at the indentation"] = function()
  open_lines(list(
    "one",
    vim.tbl_map(function(line)
      return "> " .. line
    end, WIDE),
    "",
    "after"
  ))
  local bar = bars()[1]
  local row = screen_rows()[bar]
  eq(vim.api.nvim_strwidth(row:sub(1, row:find("◂", 1, true) - 1)), 2)
  click(bar, 50)
  eq(offsets(), { 6 })
  click(bar, 3)
  eq(offsets(), { 0 })
  eq(child.fn.line("."), 1)
  -- Beside it is a click as any other.
  click(bar, 2)
  eq(offsets(), { 0 })
  eq(child.fn.line("."), 5)
  expect_no_errors()
end

T["elsewhere"] = MiniTest.new_set()

-- What a series of events does with rubric rendering the buffer and with the mouse left to Neovim.
local function same_as_neovim(run)
  local results = {}
  for _, mode in ipairs({ "rubric", "neovim" }) do
    child.setup()
    child.o.mouse = "a"
    if mode == "neovim" then
      child.lua([[require("rubric.mouse").update = function() end]])
    end
    results[mode] = run()
    eq(#child.lua_get([[vim.fn.maparg("<LeftMouse>", "n")]]) > 0, mode == "rubric")
    expect_no_errors()
  end
  eq(results.rubric, results.neovim)
  return results.rubric
end

T["elsewhere"]["clicks, drags and the wheel do what they do in Neovim"] = function()
  local result = same_as_neovim(function()
    local out = {}
    local function note()
      out[#out + 1] = { place(), child.fn.getpos("v"), vim.list_slice(screen_rows(), 1, 10) }
    end
    open_lines(list("one line of text", "two words here", "three", WIDE, "", "after it"))
    click(2, 5)
    note()
    -- On a row of the table, not the bar.
    click(6, 5)
    note()
    child.type_keys("gg")
    settle()
    mouse("left", "press", 1, 2)
    mouse("left", "drag", 2, 7)
    note()
    mouse("left", "release", 2, 7)
    note()
    child.type_keys("<Esc>")
    child.o.mousetime = 5000
    for _ = 1, 4 do
      mouse("left", "press", 2, 6)
      mouse("left", "release", 2, 6)
      note()
    end
    child.type_keys("<Esc>i")
    mouse("left", "press", 1, 4)
    mouse("left", "release", 1, 4)
    child.type_keys("X")
    note()
    child.type_keys("<Esc>")
    mouse("wheel", "right", 1, 4)
    mouse("wheel", "left", 1, 4)
    note()
    -- The status line drags the height of the window.
    child.cmd("new | wincmd p")
    settle()
    local line = child.api.nvim_win_get_height(child.fn.win_getid(1)) + 1
    mouse("left", "press", line, 9)
    mouse("left", "drag", line - 2, 9)
    mouse("left", "release", line - 2, 9)
    out[#out + 1] = child.api.nvim_win_get_height(child.fn.win_getid(1))
    return out
  end)
  eq(result[1][1].cursor, { 2, 4 })
  eq(result[3][1].mode, "v")
  eq(result[6][1].mode, "v")
  eq(result[7][1].mode, "V")
end

T["elsewhere"]["a window that does not wrap scrolls itself, also beside one that shows the table cut"] = function()
  child.o.columns = 100
  open_lines(list(("long "):rep(40), WIDE, "", "after"))
  child.cmd("vsplit | setlocal nowrap")
  child.cmd("wincmd p | setlocal wrap")
  child.cmd("redraw")
  settle()
  eq(offsets(), { 0 })
  local current = place()
  local nowrap = child.fn.win_getid(1)
  mouse("wheel", "right", 1, 5)
  local function leftcol()
    return child.lua("return vim.api.nvim_win_call(..., vim.fn.winsaveview).leftcol", { nowrap })
  end
  eq(leftcol(), 6)
  mouse("wheel", "right", 4, 5)
  eq(leftcol(), 12)
  eq(offsets(), { 0 })
  eq(place(), current)
  expect_no_errors()
end

T["elsewhere"]["nothing is mapped with nothing to scroll, or while the scroll view is off"] = function()
  local function maps()
    return child.lua([[
      local out = {}
      for _, mode in ipairs({ "n", "x", "s", "o", "i", "t" }) do
        for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, mode)) do
          if map.lhs:find("Left") or map.lhs:find("Right") then out[#out + 1] = map.lhs end
        end
      end
      return #out
    ]])
  end
  open_lines({ "| a |", "|---|", "| b |" })
  eq(maps(), 0)
  open_lines(list("one", WIDE, "", "after"))
  eq(maps(), 14 * 6)
  child.wo.wrap = false
  settle()
  eq(maps(), 0)
  child.wo.wrap = true
  settle()
  eq(maps(), 14 * 6)
  -- At once.
  child.cmd("Rubric disable")
  eq(maps(), 0)
  settle()
  eq(maps(), 0)
  child.cmd("Rubric enable")
  settle()
  eq(maps(), 14 * 6)
  setup({ scroll = { enabled = false } })
  settle()
  eq(maps(), 0)
  expect_no_errors()
end

T["other windows"] = MiniTest.new_set()

T["other windows"]["scroll under the pointer and are not entered"] = function()
  child.o.lines = 24
  open_lines(list("one", WIDE, "", "after"))
  local buf = child.api.nvim_get_current_buf()
  child.cmd("new")
  child.api.nvim_buf_set_lines(0, 0, -1, true, { "plain", "text" })
  settle()
  local before, bar = place(), bars()[1]
  mouse("wheel", "right", bar - 2, 9)
  eq(offsets(buf), { 6 })
  click(bar, 1)
  eq(offsets(buf), { 0 })
  mouse("left", "press", bar, 9)
  mouse("left", "drag", 1, 49)
  mouse("left", "release", 1, 49)
  eq(offsets(buf), { 9 })
  eq(place(), before)
  -- Another buffer in the window: the mappings go with it, and with the window of the table.
  local first = child.api.nvim_get_current_buf()
  child.cmd("enew!")
  settle()
  mouse("wheel", "left", bar, 9)
  eq(offsets(buf), { 3 })
  eq(child.lua("return #vim.api.nvim_buf_get_keymap(..., 'n')", { first }), 0)
  -- Elsewhere a click enters the window.
  click(bar - 6, 2)
  eq(child.api.nvim_get_current_buf(), buf)
  expect_no_errors()
end

T["other windows"]["scroll while a terminal is the current one, in its mode"] = function()
  child.o.lines = 24
  open_lines(list("one", WIDE, "", "after"))
  local buf = child.api.nvim_get_current_buf()
  child.cmd("new")
  child.fn[child.fn.has("nvim-0.11") == 1 and "jobstart" or "termopen"]({ "cat" }, { term = true })
  child.cmd("startinsert")
  settle()
  eq(child.fn.mode(), "t")
  mouse("wheel", "right", bars()[1], 9)
  click(bars()[1], 50)
  eq({ offsets(buf), child.fn.mode() }, { { 9 }, "t" })
  click(bars()[1] + 1, 2)
  eq(child.api.nvim_get_current_buf(), buf)
  expect_no_errors()
end

T["mappings"] = MiniTest.new_set()

T["mappings"]["of the user run away from wide blocks"] = function()
  child.lua([[
    _G.ran = {}
    for _, key in ipairs({ "ScrollWheelRight", "LeftMouse", "LeftDrag", "LeftRelease", "2-LeftMouse" }) do
      vim.keymap.set({ "n", "i" }, "<" .. key .. ">", function() table.insert(_G.ran, key) end)
    end
    vim.keymap.set("n", "<ScrollWheelLeft>", "<Nop>")
    vim.keymap.set("n", "<3-LeftMouse>", "<3-LeftMouse>y", { remap = true })
    vim.keymap.set("n", "<4-LeftMouse>", "'ix'", { expr = true })
  ]])
  open_lines(list("one two", "two", WIDE, "", "after"))
  child.o.mousetime = 5000
  local bar = bars()[1]
  mouse("wheel", "right", 1, 2)
  mouse("wheel", "left", 1, 2)
  mouse("left", "press", 1, 2)
  mouse("left", "drag", 1, 3)
  mouse("left", "release", 1, 3)
  eq(child.lua_get("_G.ran"), { "ScrollWheelRight", "LeftMouse", "LeftDrag", "LeftRelease" })
  -- On the block and the bar, rubric's do.
  mouse("wheel", "right", bar - 1, 2)
  mouse("left", "press", bar, 1)
  mouse("left", "release", bar, 1)
  eq(offsets(), { 0 })
  eq(#child.lua_get("_G.ran"), 4)
  child.type_keys("<3-LeftMouse><0,0>")
  settle()
  eq(child.fn.getreg('"'), "one two\n")
  child.type_keys("i<ScrollWheelRight><0,0>")
  settle()
  eq(#child.lua_get("_G.ran"), 5)
  child.type_keys("<Esc><4-LeftMouse><0,0>")
  settle()
  eq(child.fn.mode(), "i")
  expect_no_errors()
end

T["mappings"]["of the buffer are not replaced or removed"] = function()
  child.lua([[
    _G.ran = 0
    vim.api.nvim_create_autocmd("FileType", { callback = function(args)
      vim.keymap.set("n", "<ScrollWheelRight>", function() _G.ran = _G.ran + 1 end, { buffer = args.buf })
    end })
  ]])
  open_lines(list("one", WIDE, "", "after"))
  mouse("wheel", "right", 3, 9)
  eq({ child.lua_get("_G.ran"), offsets() }, { 1, { 0 } })
  click(bars()[1], 50)
  eq(offsets(), { 6 })
  -- One set later replaces rubric's.
  child.lua([[vim.keymap.set("n", "<ScrollWheelLeft>", function() _G.ran = 10 end, { buffer = 0 })]])
  mouse("wheel", "left", 3, 9)
  eq({ child.lua_get("_G.ran"), offsets() }, { 10, { 6 } })
  child.cmd("Rubric disable")
  eq(
    child.lua_get(
      [[#vim.tbl_filter(function(map) return map.lhs:find("Wheel") or map.lhs:find("Mouse") end, vim.api.nvim_buf_get_keymap(0, "n"))]]
    ),
    2
  )
  expect_no_errors()
end

return T
