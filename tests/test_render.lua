-- Rendering: headings, the cursor-line reveal in each mode, two windows, the visible range,
-- re-rendering after edits and a missing parser (lua/rubric/render.lua, lua/rubric/elements/).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local HEADINGS = "tests/fixtures/headings.md"

-- Rows of tests/fixtures/headings.md (0-based) with marks: ATX h1..h6, then setext h1 and h2.
local ALL_ROWS = { 0, 1, 2, 3, 4, 5, 7, 8, 10, 11 }

local function without(rows, row)
  return vim.tbl_filter(function(r)
    return r ~= row
  end, rows)
end

-- Open the fixture with the cursor on the blank line 7, which has nothing to reveal.
local function open_headings()
  helpers.edit(child, HEADINGS)
  child.cmd("normal! 7G")
end

T["renders headings without setup()"] = function()
  open_headings()
  eq(helpers.mark_rows(child), ALL_ROWS)
  helpers.expect_screenshot(child)
end

T["draws an ATX heading as glyph, conceal and highlight"] = function()
  open_headings()
  eq(helpers.marks_on(child, 1), {
    { col = 0, end_col = 3, conceal = "", hl_group = nil, virt_text = nil },
    { col = 0, end_col = nil, conceal = nil, hl_group = nil, virt_text = { { "◎ ", "RubricH2" } } },
    { col = 0, end_col = 6, conceal = nil, hl_group = "RubricH2", virt_text = nil },
  })
end

T["highlights setext headings"] = function()
  open_headings()
  for row, group in pairs({ [7] = "RubricH1", [8] = "RubricH1", [10] = "RubricH2", [11] = "RubricH2" }) do
    local marks = helpers.marks_on(child, row)
    eq(#marks, 1)
    eq(marks[1].hl_group, group)
  end
end

T["highlights a setext heading up to its underline"] = MiniTest.new_set({
  parametrize = {
    { "in a quote", { "> Quote", "> ---", "> more text" }, "RubricH2", { 0, 1 } },
    { "in a list item", { "- Item", "  ===", "  next para" }, "RubricH1", { 0, 1 } },
    { "in a nested quote", { "> > Quote", "> > ===", "> next" }, "RubricH1", { 0, 1 } },
    { "in a list in a quote", { "> - Two", ">   lines", ">   ---", ">   next" }, "RubricH2", { 0, 1, 2 } },
    { "in a quote at the end of the file", { "> Quote", "> ---" }, "RubricH2", { 0, 1 } },
    { "outside a container", { "Text", "===", "next" }, "RubricH1", { 0, 1 } },
  },
})

T["highlights a setext heading up to its underline"]["when it is"] = function(_, lines, group, expected)
  -- The cursor stays on a blank line above the text, so that no line of it is shown raw.
  child.api.nvim_buf_set_lines(0, 1, -1, false, lines)
  child.cmd("set filetype=markdown")
  local rows = {}
  for row = 0, #lines - 1 do
    for _, mark in ipairs(helpers.marks_on(child, row + 1)) do
      if mark.hl_group == group then
        rows[#rows + 1] = row
      end
    end
  end
  eq(rows, expected)
end

T["links the highlight groups to the heading groups"] = function()
  open_headings()
  for level = 1, 6 do
    local hl = child.lua_get(('vim.api.nvim_get_hl(0, { name = "RubricH%d" })'):format(level))
    eq(hl.link, ("@markup.heading.%d.markdown"):format(level))
  end
end

T["reveal"] = MiniTest.new_set()

T["reveal"]["shows the cursor line raw in normal mode"] = function()
  open_headings()
  child.cmd("normal! 2G")
  eq(helpers.mark_rows(child), without(ALL_ROWS, 1))
  helpers.expect_screenshot(child)
  -- Moving away renders it again.
  child.cmd("normal! 3G")
  eq(helpers.mark_rows(child), without(ALL_ROWS, 2))
end

T["reveal"]["shows the cursor line raw in insert mode"] = function()
  open_headings()
  child.cmd("normal! 1G")
  child.type_keys("i", "<Down>")
  eq(child.fn.mode(), "i")
  eq(helpers.mark_rows(child), without(ALL_ROWS, 1))
  helpers.expect_screenshot(child)
end

T["reveal"]["shows the cursor line raw in visual mode"] = function()
  open_headings()
  -- With a block cursor, Neovim before 0.13 leaves the cell under it without the Visual highlight.
  child.o.guicursor = "v:ver25"
  child.cmd("normal! 1G")
  child.type_keys("V", "j")
  eq(child.fn.mode(), "V")
  -- Only the cursor line, not the whole selection.
  eq(helpers.mark_rows(child), without(ALL_ROWS, 1))
  helpers.expect_screenshot(child)
end

T["reveal"]["follows the current window of a buffer in two windows"] = function()
  open_headings()
  child.cmd("normal! 1G")
  child.cmd("split")
  child.cmd("normal! 3G")
  -- The current (top) window reveals row 2; the other one shows its cursor row 0 rendered.
  eq(helpers.mark_rows(child), without(ALL_ROWS, 2))
  child.cmd("wincmd w")
  eq(child.fn.line("."), 1)
  eq(helpers.mark_rows(child), without(ALL_ROWS, 0))
  helpers.expect_screenshot(child)
end

-- Type `keys` that end in a command showing a buffer in the window, and wait for that command.
-- Typed, unlike child.cmd(): Neovim then fires CursorMoved for the motion before the command, as
-- it does for a user. Not child.type_keys(): it fails on the `v:errmsg` that the undo of
-- Neovim's Markdown filetype plugin leaves on a reload.
local function type_and_wait(keys)
  child.lua([[
    _G.shown = false
    vim.api.nvim_create_autocmd("BufWinEnter", { once = true, callback = function() _G.shown = true end })
  ]])
  child.api.nvim_input(keys)
  helpers.wait(child, [[_G.shown and vim.fn.mode() == "n"]])
end

-- Neovim puts the cursor back on its line only after the events of a reload, and that fires no
-- CursorMoved: line 1, where the cursor was meanwhile, must not stay raw. The window shows the
-- whole buffer, so that it does not scroll either (WinScrolled draws again).
T["reveal"]["is the cursor line after :edit loads the buffer again"] = function()
  child.o.lines = 24
  open_headings()
  type_and_wait("7G:edit<CR>")
  eq(child.fn.line("."), 7)
  eq(helpers.mark_rows(child), ALL_ROWS)
  type_and_wait("2G:edit<CR>")
  eq(child.fn.line("."), 2)
  eq(helpers.mark_rows(child), without(ALL_ROWS, 1))
end

-- The same when a hidden buffer comes back to a window whose cursor was at the same position in
-- the buffer it showed before: no CursorMoved either.
T["reveal"]["is the cursor line after the buffer comes back to its window"] = function()
  child.o.lines = 24
  open_headings()
  child.cmd("edit tests/fixtures/basic.md")
  type_and_wait("7G:buffer #<CR>")
  eq(child.fn.bufname(), HEADINGS)
  eq(child.fn.line("."), 7)
  eq(helpers.mark_rows(child), ALL_ROWS)
end

-- Two rendered files, each in a window: `win` is the current one with the cursor on row 2, `other`
-- is not and has its cursor on row 4. Rows 0, 2 and 4 are headings.
---@return { win: integer, buf: integer, other: integer, other_buf: integer }
local function open_two_files()
  local ids = child.lua([[
    local function edit(row)
      local path = vim.fn.tempname() .. ".md"
      vim.fn.writefile({ "# One", "", "## Two", "", "### Three" }, path)
      vim.cmd.edit(path)
      vim.api.nvim_win_set_cursor(0, { row + 1, 0 })
      return vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    end
    local other, other_buf = edit(4)
    vim.cmd.new()
    local win, buf = edit(2)
    return { win = win, buf = buf, other = other, other_buf = other_buf }
  ]])
  child.lua("vim.wait(50)")
  eq(helpers.mark_rows(child, ids.buf), { 0, 4 })
  eq(helpers.mark_rows(child, ids.other_buf), { 0, 2, 4 })
  return ids
end

-- Only the cursor line of the current window is raw, once the scheduled look at it ran.
local function expect_revealed_in_current(ids)
  child.lua("vim.wait(50)")
  eq(child.api.nvim_get_current_win(), ids.win)
  eq(child.api.nvim_win_get_cursor(ids.other)[1], 5)
  eq(helpers.mark_rows(child, ids.buf), { 0, 4 })
  eq(helpers.mark_rows(child, ids.other_buf), { 0, 2, 4 })
end

-- Count the draws of each buffer from now on, in _G.draws (keys are strings).
local function count_draws()
  child.lua([[
    _G.draws = {}
    local render = require("rubric.render")
    local draw = render.render
    render.render = function(buf, ...)
      local key = tostring(buf)
      _G.draws[key] = (_G.draws[key] or 0) + 1
      return draw(buf, ...)
    end
  ]])
end

-- Neovim makes the window the current one while the events of these run.
T["reveal"]["stays in the current window"] = MiniTest.new_set()

T["reveal"]["stays in the current window"]["when another window gets a buffer"] = function()
  local ids = open_two_files()
  child.api.nvim_win_set_buf(ids.other, child.api.nvim_create_buf(true, false))
  child.lua("vim.wait(50)")
  eq(helpers.mark_rows(child, ids.buf), { 0, 4 })
  child.api.nvim_win_set_buf(ids.other, ids.other_buf)
  expect_revealed_in_current(ids)
end

T["reveal"]["stays in the current window"]["when another window's buffer is"] = MiniTest.new_set({
  parametrize = {
    { "loaded again", "nvim_buf_call()", "vim.api.nvim_buf_call(ids.other_buf, function() vim.cmd('edit!') end)" },
    { "loaded again", "nvim_win_call()", "vim.api.nvim_win_call(ids.other, function() vim.cmd('edit!') end)" },
    { "loaded again", "win_execute()", "vim.fn.win_execute(ids.other, 'edit!')" },
    {
      "enabled",
      "nvim_buf_call()",
      "vim.api.nvim_buf_call(ids.other_buf, function() vim.cmd('Rubric disable') vim.cmd('Rubric enable') end)",
    },
    {
      "enabled",
      "nvim_win_call()",
      "vim.api.nvim_win_call(ids.other, function() vim.cmd('Rubric disable') vim.cmd('Rubric enable') end)",
    },
  },
})

T["reveal"]["stays in the current window"]["when another window's buffer is"]["changed by"] = function(_, _, code)
  local ids = open_two_files()
  child.lua("local ids = ...; " .. code, { ids })
  expect_revealed_in_current(ids)
end

-- The scheduled look at the revealed lines runs during the wait, in the other window.
T["reveal"]["stays in the current window"]["when a call waits after the other buffer is"] = MiniTest.new_set({
  parametrize = {
    { "loaded again", "vim.cmd('edit!') vim.wait(50)" },
    { "enabled", "vim.cmd('Rubric disable') vim.cmd('Rubric enable') vim.wait(50)" },
    -- Longer than the debounce: the draw is made during the wait.
    { "changed", "vim.api.nvim_buf_set_lines(0, 3, 4, false, { 'text' }) vim.wait(250)" },
  },
})

T["reveal"]["stays in the current window"]["when a call waits after the other buffer is"]["in"] = MiniTest.new_set({
  parametrize = {
    { "nvim_win_call()", "n" },
    { "nvim_win_call()", "i" },
    { "nvim_buf_call()", "n" },
    { "nvim_buf_call()", "i" },
  },
})

T["reveal"]["stays in the current window"]["when a call waits after the other buffer is"]["in"]["mode"] = function(
  _,
  code,
  call,
  mode
)
  local ids = open_two_files()
  if mode == "i" then
    child.type_keys("i")
  end
  local target = call == "nvim_win_call()" and "vim.api.nvim_win_call(ids.other"
    or "vim.api.nvim_buf_call(ids.other_buf"
  -- The rows with marks at the end of the call: the draw was made in the other window.
  local during = child.lua(
    ([[
      local ids = ...
      local rows = {}
      %s, function()
        %s
        local ns = vim.api.nvim_get_namespaces().rubric
        rows = vim.tbl_map(function(mark) return mark[2] end, vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, {}))
      end)
      return rows
    ]]):format(target, code),
    { ids }
  )
  eq(vim.tbl_contains(during, 2), true)
  eq(vim.tbl_contains(during, 4), false)
  -- Neovim must become idle: a vim.wait() in the child would not let it.
  vim.uv.sleep(50)
  eq(child.fn.mode(), mode)
  expect_revealed_in_current(ids)
end

-- Neovim has a SafeState event while the prompt waits for a key, in the other window.
T["reveal"]["stays in the current window"]["when a call asks for input after a draw"] = function()
  -- The windows show the whole files, so that they do not scroll (WinScrolled draws again).
  child.o.lines = 40
  local ids = open_two_files()
  child.lua_notify(
    "vim.api.nvim_win_call(..., function() vim.cmd('edit!') _G.answer = vim.fn.input('Name: ') end)",
    { ids.other }
  )
  vim.uv.sleep(100)
  eq(child.api.nvim_get_mode().mode, "c")
  eq(child.api.nvim_get_current_win(), ids.other)
  -- One key at a time, each with a SafeState of its own.
  for _, key in ipairs({ "x", "y", "<CR>" }) do
    child.api.nvim_input(key)
    vim.uv.sleep(50)
  end
  eq(child.lua_get("_G.answer"), "xy")
  expect_revealed_in_current(ids)
end

-- Neovim has no SafeState event in Terminal mode.
T["reveal"]["is in no window after a call that waits in Terminal mode"] = MiniTest.new_set({
  parametrize = {
    { "vim.cmd('edit!') vim.wait(50)" },
    { "vim.api.nvim_buf_set_lines(0, 3, 4, false, { 'text' }) vim.wait(250)" },
  },
})

T["reveal"]["is in no window after a call that waits in Terminal mode"]["with"] = function(code)
  -- The windows show the whole files, so that they do not scroll (WinScrolled draws again).
  child.o.lines = 40
  local ids = open_two_files()
  child.cmd("new")
  child.cmd("terminal cat")
  child.cmd("startinsert")
  vim.uv.sleep(100)
  eq(child.api.nvim_get_mode().mode, "t")
  child.lua(("vim.api.nvim_win_call(..., function() %s end)"):format(code), { ids.other })
  vim.uv.sleep(200)
  eq(child.api.nvim_get_mode().mode, "t")
  eq(helpers.mark_rows(child, ids.buf), { 0, 2, 4 })
  eq(helpers.mark_rows(child, ids.other_buf), { 0, 2, 4 })
end

T["reveal"]["stays in the current window"]["when setup() runs in another window"] = function()
  local ids = open_two_files()
  child.lua("vim.api.nvim_win_call(..., function() require('rubric').setup({}) end)", { ids.other })
  expect_revealed_in_current(ids)
end

T["reveal"]["is not drawn again when it did not change"] = function()
  local ids = open_two_files()
  count_draws()
  -- Entering a window draws both buffers once: the look at the revealed lines adds no draw.
  child.api.nvim_set_current_win(ids.other)
  child.lua("vim.wait(50)")
  -- Neither does the one when Neovim is idle.
  vim.uv.sleep(50)
  eq(child.lua_get("_G.draws"), { [tostring(ids.buf)] = 1, [tostring(ids.other_buf)] = 1 })
  eq(helpers.mark_rows(child, ids.buf), { 0, 2, 4 })
  eq(helpers.mark_rows(child, ids.other_buf), { 0, 2 })
end

T["re-renders after an edit"] = function()
  open_headings()
  -- A change off the cursor line, drawn after the debounce.
  child.api.nvim_buf_set_lines(0, 12, 12, false, { "#### Added" })
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {12, 0}, {12, -1}, {}) > 0"
  )
  eq(helpers.marks_on(child, 12)[2].virt_text, { { "◆ ", "RubricH4" } })
  -- Typing a heading on the cursor line shows it raw until the cursor leaves the line.
  child.type_keys("o", "## Typed", "<Esc>")
  -- Past the debounce: still raw.
  child.lua("vim.wait(300)")
  eq(vim.tbl_contains(helpers.mark_rows(child), 7), false)
  child.type_keys("k")
  eq(vim.tbl_contains(helpers.mark_rows(child), 7), true)
end

-- Show the fixture in a window that is not the current one: the current window gets an empty
-- buffer. TextChanged does not fire for the fixture's buffer from here.
---@return integer buf the fixture's buffer
local function open_headings_aside()
  open_headings()
  local buf = child.api.nvim_get_current_buf()
  child.cmd("new")
  eq(child.api.nvim_get_current_buf() ~= buf, true)
  eq(helpers.mark_rows(child, buf), ALL_ROWS)
  return buf
end

-- A condition for helpers.wait(): `buf` has rubric marks on `row` (0-based).
local function has_marks_on(buf, row)
  return ("#vim.api.nvim_buf_get_extmarks(%d, vim.api.nvim_get_namespaces().rubric, {%d, 0}, {%d, -1}, {}) > 0"):format(
    buf,
    row,
    row
  )
end

-- `rows`, each moved down by `count`.
local function shifted(rows, count)
  return vim.tbl_map(function(row)
    return row + count
  end, rows)
end

T["re-renders a buffer changed from another window"] = function()
  local buf = open_headings_aside()
  -- A heading at the end: the window does not scroll (that would draw too), and none is entered.
  child.api.nvim_buf_set_lines(buf, 12, 12, false, { "#### Added" })
  helpers.wait(child, has_marks_on(buf, 12))
  eq(child.api.nvim_get_current_buf() ~= buf, true)
  local rows = vim.list_extend(vim.deepcopy(ALL_ROWS), { 12 })
  eq(helpers.mark_rows(child, buf), rows)
  -- A heading that stops being one loses its marks.
  child.api.nvim_buf_set_lines(buf, 2, 3, false, { "plain text" })
  helpers.wait(child, "not (" .. has_marks_on(buf, 2) .. ")")
  eq(helpers.mark_rows(child, buf), without(rows, 2))
end

-- A Markdown file of its own, shown in a window that is not the current one.
---@return integer buf
---@return string path
local function open_file_aside()
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.lua("vim.fn.writefile({ '# One', '', 'text', '', '## Two' }, ...)", { path })
  child.cmd("edit " .. vim.fn.fnameescape(path))
  local buf = child.api.nvim_get_current_buf()
  child.cmd("new")
  eq(helpers.mark_rows(child, buf), { 0, 4 })
  return buf, path
end

-- The file's new text: other headings on other lines, and another size, so that Neovim sees the
-- change whatever the resolution of the file's time stamp.
local function rewrite(path)
  child.lua("vim.fn.writefile({ 'text', '', '# One', '', 'more', '', '## Two', '### Three' }, ...)", { path })
end

T["re-renders a buffer reloaded while not current"] = MiniTest.new_set()

-- 'autoread' reads the file again without unloading the buffer: it stays rendered, and its lines
-- are not reported as changed.
T["re-renders a buffer reloaded while not current"]["by :checktime"] = function()
  child.o.autoread = true
  local buf, path = open_file_aside()
  rewrite(path)
  child.cmd("checktime")
  eq(child.api.nvim_buf_get_lines(buf, 0, 1, false), { "text" })
  helpers.wait(child, has_marks_on(buf, 7))
  eq(helpers.mark_rows(child, buf), { 2, 6, 7 })
  -- The buffer is still watched after the reload.
  child.api.nvim_buf_set_lines(buf, 0, 1, false, { "# Zero" })
  helpers.wait(child, has_marks_on(buf, 0))
  eq(helpers.mark_rows(child, buf), { 0, 2, 6, 7 })
end

-- `:edit!` unloads the buffer and loads it again: it is rendered anew, and watched anew.
T["re-renders a buffer reloaded while not current"]["by :edit!"] = function()
  local buf, path = open_file_aside()
  rewrite(path)
  child.lua("vim.api.nvim_buf_call(..., function() vim.cmd('edit!') end)", { buf })
  eq(child.api.nvim_buf_get_lines(buf, 0, 1, false), { "text" })
  helpers.wait(child, has_marks_on(buf, 7))
  eq(helpers.mark_rows(child, buf), { 2, 6, 7 })
  child.api.nvim_buf_set_lines(buf, 0, 1, false, { "# Zero" })
  helpers.wait(child, has_marks_on(buf, 0))
  eq(helpers.mark_rows(child, buf), { 0, 2, 6, 7 })
end

-- Without a BufUnload event the buffer stays rendered, but Neovim stops reporting its changes: the
-- next FileType event has it watched again.
T["re-renders a buffer reloaded while not current"]["by :noautocmd edit!"] = function()
  local buf, path = open_file_aside()
  rewrite(path)
  child.lua("vim.api.nvim_buf_call(..., function() vim.cmd('noautocmd edit!') end)", { buf })
  eq(child.api.nvim_buf_get_lines(buf, 0, 1, false), { "text" })
  child.lua("vim.bo[...].filetype = 'markdown'", { buf })
  helpers.wait(child, has_marks_on(buf, 7))
  eq(helpers.mark_rows(child, buf), { 2, 6, 7 })
  child.api.nvim_buf_set_lines(buf, 0, 1, false, { "# Zero" })
  helpers.wait(child, has_marks_on(buf, 0))
  eq(helpers.mark_rows(child, buf), { 0, 2, 6, 7 })
end

-- Unloaded without a BufUnload event, the buffer is still taken for rendered: a FileType event
-- must not draw it (Neovim 0.11 has no parser for a buffer that is not loaded), and it is watched
-- again once it is loaded.
T["re-renders a buffer reloaded while not current"]["after :noautocmd bunload!"] = function()
  local buf = open_file_aside()
  child.cmd("noautocmd bunload! " .. buf)
  eq(child.api.nvim_buf_is_loaded(buf), false)
  child.lua("vim.bo[...].filetype = 'markdown'", { buf })
  eq(child.cmd_capture("messages"):find("Error"), nil)
  child.cmd("sbuffer " .. buf)
  child.cmd("wincmd p")
  helpers.wait(child, has_marks_on(buf, 4))
  local last = child.api.nvim_buf_line_count(buf)
  child.api.nvim_buf_set_lines(buf, last, last, false, { "### Three" })
  helpers.wait(child, has_marks_on(buf, last))
end

T["does not draw a disabled buffer that is changed"] = function()
  local buf = open_headings_aside()
  child.lua(
    [[
      _G.draws = 0
      local render = require("rubric.render")
      local draw = render.render
      render.render = function(...)
        _G.draws = _G.draws + 1
        return draw(...)
      end
      require("rubric.attach").disable(...)
    ]],
    { buf }
  )
  eq(helpers.mark_rows(child, buf), {})
  child.api.nvim_buf_set_lines(buf, 0, 0, false, { "#### Added", "" })
  -- Past the debounce.
  child.lua("vim.wait(300)")
  eq(helpers.mark_rows(child, buf), {})
  eq(child.lua_get("_G.draws"), 0)
  -- Enabled, disabled and enabled again: one draw for a change, not one for each time it was
  -- enabled.
  child.lua(
    [[
      local attach = require("rubric.attach")
      attach.enable(...)
      attach.disable(...)
      attach.enable(...)
      _G.draws = 0
    ]],
    { buf }
  )
  -- At the end, so that the window does not scroll: that draws too.
  local last = child.api.nvim_buf_line_count(buf)
  child.api.nvim_buf_set_lines(buf, last, last, false, { "##### Again" })
  helpers.wait(child, has_marks_on(buf, last))
  child.lua("vim.wait(300)")
  eq(child.lua_get("_G.draws"), 1)
  local rows = { 0 }
  vim.list_extend(rows, shifted(ALL_ROWS, 2))
  rows[#rows + 1] = last
  eq(helpers.mark_rows(child, buf), rows)
end

T["never changes the text"] = function()
  local original = table.concat(vim.fn.readfile(HEADINGS, "b"), "\n")
  local out = child.lua_get("vim.fn.tempname()")
  open_headings()
  child.cmd("normal! 2G")
  child.cmd("write " .. out)
  eq(table.concat(vim.fn.readfile(out, "b"), "\n"), original)
  eq(child.bo.modified, false)
  child.cmd("Rubric disable")
  child.cmd("write! " .. out)
  eq(table.concat(vim.fn.readfile(out, "b"), "\n"), original)
end

T["renders only near the visible range of a large file"] = function()
  local margin = child.lua_get('require("rubric.render").MARGIN')
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.lua(
    [[
      local lines = {}
      for i = 1, 50000 do
        lines[i] = i % 10 == 1 and ("## Heading " .. i) or ("text " .. i)
      end
      vim.fn.writefile(lines, ...)
    ]],
    { path }
  )
  child.cmd("edit " .. path)

  local function expect_near_visible()
    local top, bot = child.fn.line("w0") - 1, child.fn.line("w$")
    local rows = helpers.mark_rows(child)
    MiniTest.expect.no_equality(#rows, 0)
    eq(rows[1] >= top - margin, true)
    eq(rows[#rows] < bot + margin, true)
  end

  local has_marks = "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, { %d, 0 }, -1, {}) > 0"
  helpers.wait(child, has_marks:format(0), 5000)
  expect_near_visible()
  -- Scrolling draws the new range.
  child.cmd("normal! G")
  helpers.wait(child, has_marks:format(49000), 5000)
  expect_near_visible()
  child.cmd("normal! 25000Gzz")
  helpers.wait(
    child,
    has_marks:format(24000)
      .. " and #vim.api.nvim_buf_get_extmarks(0, "
      .. "vim.api.nvim_get_namespaces().rubric, 0, { 24000, 0 }, {}) == 0",
    5000
  )
  expect_near_visible()
end

-- Hold every parse of inline elements from now on, as if it took long: _G.release() runs the ones
-- held, and holds no more.
local function hold_parses()
  child.lua([[
    local LanguageTree = require("vim.treesitter.languagetree")
    local parse, held = LanguageTree.parse, {}
    LanguageTree.parse = function(self, range, on_parse)
      if on_parse and type(range) == "table" and type(range[1]) == "number" then
        held[#held + 1] = function()
          parse(self, range, on_parse)
        end
        return
      end
      return parse(self, range, on_parse)
    end
    _G.release = function()
      LanguageTree.parse = parse
      for _, run in ipairs(held) do
        run()
      end
      return #held
    end
  ]])
end

T["draws once for the renders asked for while it parses"] = function()
  open_headings()
  hold_parses()
  child.lua([[
    local headings = require("rubric.elements.headings")
    local render = headings.render
    _G.draws, _G.done = 0, {}
    headings.render = function(ctx)
      _G.draws = _G.draws + 1
      render(ctx)
    end
    for index = 1, 3 do
      require("rubric.render").render(vim.api.nvim_get_current_buf(), function()
        return true
      end, function()
        table.insert(_G.done, index)
      end)
    end
  ]])
  eq(child.lua_get("_G.draws"), 0)
  -- The later ones wait for the parse of the first.
  eq(child.lua_get("_G.release()"), 1)
  helpers.wait(child, "#_G.done > 0")
  eq(child.lua_get("_G.draws"), 1)
  eq(child.lua_get("_G.done"), { 3 })
  eq(helpers.mark_rows(child), ALL_ROWS)
end

T["draws the rows the window shows when it moved during the parse"] = function()
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  local lines = {}
  for index = 1, 600 do
    lines[index] = "some **bold** text"
  end
  child.fn.writefile(lines, path)
  helpers.edit(child, path)
  -- No event tells of the move, so no other render draws the new rows.
  child.o.eventignore = "all"
  hold_parses()
  child.lua([[
    require("rubric.render").render(vim.api.nvim_get_current_buf(), function()
      return true
    end, function()
      _G.done = true
    end)
    vim.cmd("normal! G")
    vim.cmd("redraw")
    _G.release()
  ]])
  helpers.wait(child, "_G.done")
  eq(#helpers.marks_on(child, 590) > 0, true)
end

-- A file of 1000 rows with marks all over it, in two windows: the current one at its end, the other one
-- at its top.
local function open_distant_windows()
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  local lines = {}
  for index = 1, 991, 10 do
    vim.list_extend(lines, {
      "## Heading " .. index,
      "",
      "- some **bold** `code`",
      "- [link](https://example.com/" .. index .. ")",
      "",
      "| *a* | b |",
      "|---|---|",
      "| 1 | **2** |",
      "",
      "",
    })
  end
  child.fn.writefile(lines, path)
  helpers.edit(child, path)
  child.cmd("split")
  child.cmd("normal! G")
end

-- Draw the current buffer now, and wait until it is drawn.
local function draw_and_wait()
  child.lua([[
    _G.drawn = false
    require("rubric.render").render(vim.api.nvim_get_current_buf(), function()
      return true
    end, function()
      _G.drawn = true
    end)
  ]])
  helpers.wait(child, "_G.drawn")
end

-- The rubric marks of the current buffer by row, those of a row in placing order, without their ids.
local function plain_marks()
  return child.lua([[
    local marks = vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, { details = true })
    table.sort(marks, function(a, b)
      if a[2] ~= b[2] then
        return a[2] < b[2]
      end
      return a[1] < b[1]
    end)
    return vim.tbl_map(function(mark)
      return { mark[2], mark[3], mark[4] }
    end, marks)
  ]])
end

T["distant windows"] = MiniTest.new_set()

T["distant windows"]["get the marks each would get alone"] = function()
  open_distant_windows()
  draw_and_wait()
  local both = plain_marks()
  local ranges = child.lua_get([[require("rubric.render").ranges(vim.api.nvim_get_current_buf())]])
  eq(#ranges, 2)
  eq({ ranges[1][1], ranges[2][2] }, { 0, 1000 })
  for _, row in ipairs(helpers.mark_rows(child)) do
    eq(row < ranges[1][2] or row >= ranges[2][1], true)
  end
  for _, row in ipairs({ 2, 992 }) do
    local groups = {}
    for _, mark in ipairs(helpers.marks_on(child, row)) do
      groups[#groups + 1] = mark.hl_group
    end
    eq(vim.list_contains(groups, "RubricBold"), true)
    eq(vim.list_contains(groups, "RubricInlineCode"), true)
  end

  -- One window, taller than the two were, at the top and then at the end.
  local alone = {}
  child.cmd("only")
  -- Row 9 is blank, as the last one is: the cursor hides no mark.
  for index, move in ipairs({ "gg10G", "G" }) do
    child.cmd("normal! " .. move)
    child.cmd("redraw")
    draw_and_wait()
    local first, last = unpack(ranges[index])
    for _, mark in ipairs(plain_marks()) do
      if mark[1] >= first and mark[1] < last then
        alone[#alone + 1] = mark
      end
    end
  end
  eq(both, alone)
end

-- Note the parses asked for from now on in _G.asked: the list of row ranges of each parse of inline
-- elements, or "blocks". Each takes a while; `before`, Lua code, runs before one starts (`ranges`: what
-- was noted for it).
local function note_parses(before)
  child.lua(([[
    local LanguageTree = require("vim.treesitter.languagetree")
    local parse = LanguageTree.parse
    _G.asked, _G.running, _G.most = {}, 0, 0
    LanguageTree.parse = function(self, range, on_parse)
      if not on_parse then
        return parse(self, range)
      end
      local ranges = range and (type(range[1]) == "table" and range or { range }) or "blocks"
      table.insert(_G.asked, ranges)
      _G.running = _G.running + 1
      _G.most = math.max(_G.most, _G.running)
      vim.defer_fn(function()
        local function ended(...)
          _G.running = _G.running - 1
          on_parse(...)
        end
        %s
        parse(self, range, ended)
      end, 20)
    end
  ]]):format(before or ""))
end

-- The row ranges of every parse of inline elements noted, in order.
local function inline_asked()
  local ranges = {}
  for _, asked in ipairs(child.lua_get("_G.asked")) do
    if asked ~= "blocks" then
      vim.list_extend(ranges, asked)
    end
  end
  return ranges
end

T["distant windows"]["have the rows between them left out of every parse"] = function()
  open_distant_windows()
  note_parses()
  draw_and_wait()
  local ranges = child.lua_get([[require("rubric.render").ranges(vim.api.nvim_get_current_buf())]])
  eq(#ranges, 2)
  eq(inline_asked(), ranges)
  eq(child.lua_get("_G.most"), 1)
end

T["distant windows"]["are not parsed further after an error"] = function()
  open_distant_windows()
  draw_and_wait()
  local before = plain_marks()
  note_parses([[
    if ranges ~= "blocks" then
      return ended("TIMEOUT")
    end
  ]])
  draw_and_wait()
  eq(#child.lua_get("_G.asked"), 2)
  eq(plain_marks(), before)
end

T["distant windows"]["are not parsed further for a render that another one replaced"] = function()
  open_distant_windows()
  note_parses([[
    if ranges ~= "blocks" and not _G.replaced then
      _G.replaced = true
      _G.render_again()
    end
  ]])
  child.lua([[
    _G.done = {}
    local function render(index)
      require("rubric.render").render(vim.api.nvim_get_current_buf(), function()
        return true
      end, function()
        table.insert(_G.done, index)
      end)
    end
    _G.render_again = function()
      render(2)
    end
    render(1)
  ]])
  helpers.wait(child, "#_G.done > 0")
  eq(child.lua_get("_G.done"), { 2 })
  eq(child.lua_get("_G.most"), 1)
  -- The first parse of inline elements is the last one of the first render.
  local asked = child.lua_get("_G.asked")
  eq({ asked[1], type(asked[2]), asked[3] }, { "blocks", "table", "blocks" })
end

T["distant windows"]["are all drawn when the text of one changes while the other one is parsed"] = function()
  open_distant_windows()
  -- No event tells of the edit, and the draw after it is far off: no other render draws the new text.
  child.o.eventignore = "all"
  child.lua([[require("rubric.attach").DEBOUNCE_MS = 60000]])
  note_parses([[
    if ranges ~= "blocks" and ranges[#ranges][2] == 1000 and not _G.edited then
      _G.edited = true
      vim.api.nvim_buf_set_lines(0, 2, 3, false, { "- now `code` **bold**" })
    end
  ]])
  draw_and_wait()
  local columns = {}
  for _, mark in ipairs(helpers.marks_on(child, 2)) do
    if mark.hl_group == "RubricBold" then
      columns[#columns + 1] = { mark.col, mark.end_col }
    end
  end
  eq(#columns, 1)
  eq(#helpers.marks_on(child, 992) > 0, true)
  eq(child.lua_get("_G.most"), 1)
end

T["stopped parse"] = MiniTest.new_set()

-- Open `first` followed by 600 rows of `xx **bold**`, a paragraph each, with nothing parsed before and
-- no event that draws. The first parse of the inline elements of the rows from the top to `limit` at
-- most is suspended in the first of them, past 'redrawtime'; a parse of more rows fails before it
-- starts. `on_stop`, Lua code, runs while it is suspended.
local function open_with_stop(first, limit, on_stop)
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  local lines = vim.list_extend({}, first)
  for _ = 1, 300 do
    vim.list_extend(lines, { "", "xx **bold**" })
  end
  child.fn.writefile(lines, path)
  child.o.wrap = false
  helpers.edit(child, path)
  child.cmd("Rubric disable")
  child.o.eventignore = "all"
  child.o.redrawtime = 200
  child.lua(
    ([[
      local limit = ...
      require("rubric.render").forget(vim.api.nvim_get_current_buf())
      local LanguageTree = require("vim.treesitter.languagetree")
      local parse, parse_regions = LanguageTree.parse, LanguageTree._parse_regions
      LanguageTree.parse = function(self, range, on_parse)
        if on_parse and range and range[2] - range[1] > limit then
          return on_parse("TIMEOUT")
        end
        return parse(self, range, on_parse)
      end
      LanguageTree._parse_regions = function(self, range, state)
        if self:lang() == "markdown_inline" and range then
          LanguageTree._parse_regions = parse_regions
          vim.uv.sleep(vim.o.redrawtime + 100)
          -- 1 us: Neovim 0.11 counts in ms, 0.12 in ns.
          state.timeout = vim.fn.has("nvim-0.12") == 1 and 1000 or 0.001
          _G.stopped = true
          %s
        end
        return parse_regions(self, range, state)
      end
    ]]):format(on_stop or ""),
    { limit or math.huge }
  )
end

-- The rows drawn for the window, at the end of the buffer, without the marks of their own text. Those
-- above the window are drawn too: the first of them is parsed first.
local function rows_with_marks_of_other_text()
  local rows = {}
  local top = child.lua_get([[require("rubric.render").ranges(vim.api.nvim_get_current_buf())]])[1][1]
  -- The cursor is on the last row, which shows its text as written.
  for row = top, child.fn.line("$") - 2 do
    if child.fn.getline(row + 1) ~= "" then
      local bold = {}
      for _, mark in ipairs(helpers.marks_on(child, row)) do
        if mark.hl_group then
          bold[#bold + 1] = { mark.col, mark.end_col, mark.hl_group }
        end
      end
      if not vim.deep_equal(bold, { { 3, 11, "RubricBold" } }) then
        rows[#rows + 1] = { row, bold }
      end
    end
  end
  return rows
end

-- Where the parse stops, a span is open: one that goes on in another row ends the span there.
local LONG_TEXT = ("word **bold and [link](x) here** "):rep(200)

T["stopped parse"]["of the window's rows leaves the rows scrolled to their own marks"] = function()
  open_with_stop({ LONG_TEXT })
  draw_and_wait()
  eq(child.lua_get("_G.stopped"), true)
  child.cmd("normal! G")
  draw_and_wait()
  eq(rows_with_marks_of_other_text(), {})
end

T["stopped parse"]["after a table's timeout leaves the rows scrolled to their own marks"] = function()
  local rows = { "| " .. LONG_TEXT .. " | b |", "|---|---|" }
  for index = 3, 300 do
    rows[index] = "| x | 1 |"
  end
  open_with_stop(rows, 200)
  draw_and_wait()
  eq(child.lua_get("_G.stopped"), true)
  child.cmd("normal! G")
  draw_and_wait()
  eq(rows_with_marks_of_other_text(), {})
end

T["stopped parse"]["of a render that another one replaced leaves that one its own marks"] = function()
  open_with_stop(
    { LONG_TEXT },
    nil,
    [[
      vim.cmd("normal! G")
      require("rubric.render").render(vim.api.nvim_get_current_buf(), function()
        return true
      end, function()
        _G.drawn = true
      end)
    ]]
  )
  draw_and_wait()
  eq(child.lua_get("_G.stopped"), true)
  eq(rows_with_marks_of_other_text(), {})
end

T["stopped parse"]["of a long paragraph goes on at the next draw of the same rows"] = function()
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.fn.writefile({ LONG_TEXT:rep(4), "", "end" }, path)
  child.o.wrap = false
  helpers.edit(child, path)
  child.cmd("Rubric disable")
  child.o.eventignore = "all"
  child.cmd("normal! G")
  child.lua([[
    local render, buf = require("rubric.render"), vim.api.nvim_get_current_buf()
    render.forget(buf)
    render.root(buf)
  ]])
  -- Each draw ends after one step of the parse, a few milliseconds.
  child.o.redrawtime = 1
  draw_and_wait()
  eq(helpers.mark_rows(child), {})
  local draws = 1
  while #helpers.mark_rows(child) == 0 and draws < 300 do
    draw_and_wait()
    draws = draws + 1
  end
  eq(helpers.mark_rows(child), { 0 })
end

T["stopped parse"]["of the blocks goes on at the next draw"] = function()
  -- One long block, and few inline elements: only the parse of the blocks takes long.
  local lines = { "some **bold** text", "", "```" }
  for index = 4, 100000 do
    lines[index] = "code"
  end
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.fn.writefile(lines, path)
  helpers.edit(child, path)
  child.cmd("Rubric disable")
  child.o.eventignore = "all"
  -- Each draw ends after one step of the parse, a few milliseconds.
  child.o.redrawtime = 1
  child.lua([[require("rubric.render").forget(vim.api.nvim_get_current_buf())]])
  child.cmd("normal! 3G")
  draw_and_wait()
  eq(helpers.mark_rows(child), {})
  local draws = 1
  while #helpers.mark_rows(child) == 0 and draws < 300 do
    draw_and_wait()
    draws = draws + 1
  end
  eq(#helpers.marks_on(child, 0) > 0, true)
end

-- 600 rows, each a list item with a link after text long enough for a parse to stop in the middle of
-- it; Neovim's own highlighting, which parses too, is off.
local function open_links()
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  local lines = {}
  for index = 1, 600 do
    -- Another text at the end: a parse that went on in the wrong line would not go unnoticed.
    local text = (index <= 300 and "**bold** `code` " or "`co` **bolder** "):rep(12)
    lines[index] = "- " .. text .. ("[link %d](https://example.com/%d)"):format(index, index)
  end
  child.fn.writefile(lines, path)
  child.o.wrap = false
  helpers.edit(child, path)
  helpers.wait(child, has_marks_on(0, 1))
end

-- The rows from `first` to `last` (0-based, inclusive) that lack marks of a line of
-- open_links(): the highlights of its 24 spans and the glyph of its link.
local function rows_with_other_marks(first, last)
  local rows = {}
  for row = first, last do
    local glyph, spans = 0, 0
    for _, mark in ipairs(helpers.marks_on(child, row)) do
      if mark.virt_text and mark.virt_text[1][2] == "RubricLink" then
        glyph = glyph + 1
      elseif mark.hl_group == "RubricBold" or mark.hl_group == "RubricInlineCode" then
        spans = spans + 1
      end
    end
    if glyph ~= 1 or spans ~= 24 then
      rows[#rows + 1] = row
    end
  end
  return rows
end

T["draws every row when Neovim's parser is suspended in a parse"] = function()
  open_links()
  for steps = 1, 6 do
    -- As Neovim's highlighter parses: stopped in the middle of a line, for the draw of other rows.
    child.lua(
      [[
        local parser = vim.treesitter.get_parser(0, "markdown")
        parser:parse({ 0, 100 })
        parser:children().markdown_inline:invalidate(true)
        _G.resume = coroutine.wrap(function()
          parser:_parse({ 0, 100 }, { timeout = 1 })
          return true
        end)
        for _ = 1, ... do
          _G.resume()
        end
      ]],
      { steps }
    )
    child.cmd("normal! G")
    helpers.wait(child, has_marks_on(0, 590))
    eq(rows_with_other_marks(490, 598), {})
    child.lua("while _G.resume() ~= true do end")
    child.cmd("normal! gg")
    helpers.wait(child, has_marks_on(0, 1))
    eq(rows_with_other_marks(1, 100), {})
  end
end

T["runs one parse at a time"] = function()
  open_links()
  -- Every parse takes a while: count those that run at once.
  child.lua([[
    local LanguageTree = require("vim.treesitter.languagetree")
    local parse = LanguageTree.parse
    _G.running, _G.most, _G.parses = 0, 0, 0
    LanguageTree.parse = function(self, range, on_parse)
      if not on_parse then
        return parse(self, range)
      end
      _G.running, _G.parses = _G.running + 1, _G.parses + 1
      _G.most = math.max(_G.most, _G.running)
      vim.defer_fn(function()
        parse(self, range, function(...)
          _G.running = _G.running - 1
          on_parse(...)
        end)
      end, 20)
    end
  ]])
  child.type_keys("j", "j", "G")
  helpers.wait(child, has_marks_on(0, 590))
  eq(rows_with_other_marks(490, 598), {})
  eq(child.lua_get("_G.most"), 1)
end

T["draws a file whose code block language is broken"] = function()
  -- As a query that does not match the parser of its language.
  child.lua([[
    local LanguageTree = require("vim.treesitter.languagetree")
    local new = LanguageTree.new
    LanguageTree.new = function(source, lang, opts)
      if lang == "lua" then
        error("broken query")
      end
      return new(source, lang, opts)
    end
  ]])
  local lines = { "```lua", "local x = 1", "```" }
  for index = 1, 900 do
    lines[index + 3] = "## some **bold** text"
  end
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.fn.writefile(lines, path)
  helpers.edit(child, path)
  child.cmd("normal! G")
  helpers.wait(child, has_marks_on(0, 895))
  eq(helpers.notifications(child), {})
end

T["draws again after an error in a later step of a parse"] = function()
  open_links()
  -- The next parse of inline elements stops once, and throws when it goes on.
  child.lua([[
    local LanguageTree = require("vim.treesitter.languagetree")
    local parse_regions = LanguageTree._parse_regions
    LanguageTree._parse_regions = function(self, range, state)
      if self:lang() ~= "markdown_inline" or not range then
        return parse_regions(self, range, state)
      end
      LanguageTree._parse_regions = parse_regions
      coroutine.yield(self:trees(), false)
      _G.thrown = true
      error("broken")
    end
  ]])
  child.cmd("normal! G")
  helpers.wait(child, "_G.thrown")
  child.cmd("normal! k")
  helpers.wait(child, has_marks_on(0, 590))
  eq(rows_with_other_marks(490, 597), {})
end

T["applies per-level glyphs and highlights"] = function()
  child.lua([[require("rubric").setup({ headings = { h2 = { glyph = "II ", highlight = "Error" } } })]])
  open_headings()
  eq(helpers.marks_on(child, 1)[2].virt_text, { { "II ", "Error" } })
  eq(helpers.marks_on(child, 1)[3].hl_group, "Error")
  -- The other levels keep their defaults.
  eq(helpers.marks_on(child, 0)[2].virt_text, { { "◉ ", "RubricH1" } })
end

T["keeps the parser of a buffer of another language"] = function()
  local path = child.lua_get("vim.fn.tempname() .. '.lua'")
  child.lua("vim.fn.writefile({ '-- # not a heading', 'local x = 1', '' }, ...)", { path })
  child.cmd("edit " .. path)
  child.lua("_G.lua_parser = vim.treesitter.get_parser(0)")
  child.cmd("Rubric enable")
  eq(child.lua_get("vim.treesitter.get_parser(0) == _G.lua_parser"), true)
  eq(child.lua_get("vim.treesitter.get_parser(0):lang()"), "lua")
  -- rubric's own markdown parser follows the edits.
  child.api.nvim_buf_set_lines(0, 2, 3, false, { "# Heading" })
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {2, 0}, {2, -1}, {}) > 0"
  )
  eq(helpers.marks_on(child, 2)[2].virt_text, { { "◉ ", "RubricH1" } })
  eq(child.lua_get("vim.treesitter.get_parser(0) == _G.lua_parser"), true)
end

T["keeps its marks when parsing fails"] = function()
  open_headings()
  -- Every parse fails from now on, as past 'redrawtime' ("TIMEOUT").
  child.lua([[
    _G.parses = 0
    local LanguageTree = require("vim.treesitter.languagetree")
    LanguageTree.parse = function(_, _, on_parse)
      _G.parses = _G.parses + 1
      if on_parse then
        on_parse("TIMEOUT")
      end
    end
  ]])
  child.cmd("normal! 2G")
  eq(child.lua_get("_G.parses"), 1)
  -- Moving on the same line does not parse again.
  child.type_keys("l", "l", "l")
  eq(child.lua_get("_G.parses"), 1)
  -- The marks drawn before stay.
  eq(helpers.mark_rows(child), ALL_ROWS)
  eq(helpers.notifications(child), {})
end

-- Make the headings element throw "boom" from now on; _G.headings_render keeps the real one.
local function break_headings()
  child.lua([[
    local headings = require("rubric.elements.headings")
    _G.headings_render = _G.headings_render or headings.render
    headings.render = function()
      error("boom", 0)
    end
  ]])
end

local DRAW_WARNING = { msg = "[rubric] render: cannot draw headings: boom", level = vim.log.levels.WARN }

T["draws again after an element fails"] = function()
  open_headings()
  eq(helpers.mark_rows(child), ALL_ROWS)
  -- A log file of this case's own (as in tests/test_log.lua).
  local log_path = child.lua([[
    vim.env.XDG_STATE_HOME = vim.fn.tempname()
    package.loaded["rubric.log"] = nil
    return require("rubric.log").path()
  ]])
  break_headings()
  -- The error does not reach the autocommand: child.cmd() would fail.
  child.cmd("normal! 2G")
  eq(helpers.mark_rows(child), {})
  eq(helpers.notifications(child), { DRAW_WARNING })
  -- The same error on later renders is not reported again.
  child.cmd("normal! 3G")
  child.cmd("normal! 4G")
  eq(helpers.notifications(child), { DRAW_WARNING })
  local logged = vim.tbl_filter(function(line)
    return line:find("WARN  render: cannot draw headings: boom", 1, true) ~= nil
  end, child.fn.readfile(log_path))
  eq(#logged, 1)
  -- Once the element works again, the next render draws all marks: no line count change needed.
  child.lua([[require("rubric.elements.headings").render = _G.headings_render]])
  child.cmd("normal! 7G")
  eq(helpers.mark_rows(child), ALL_ROWS)
  eq(helpers.notifications(child), { DRAW_WARNING })
end

T["reports an element whose error changes once"] = function()
  open_headings()
  child.lua([[
    _G.failures = 0
    require("rubric.elements.headings").render = function()
      _G.failures = _G.failures + 1
      error("boom " .. _G.failures, 0)
    end
  ]])
  child.cmd("normal! 2G")
  child.cmd("normal! 3G")
  child.cmd("normal! 4G")
  eq(child.lua_get("_G.failures > 1"), true)
  eq(helpers.notifications(child), {
    { msg = "[rubric] render: cannot draw headings: boom 1", level = vim.log.levels.WARN },
  })
end

T["draws the other elements when one fails"] = function()
  break_headings()
  -- A heading on row 0, list items on rows 4 and 5; the cursor on the blank line 2.
  helpers.edit(child, "tests/fixtures/basic.md")
  child.cmd("normal! 2G")
  local rows = helpers.mark_rows(child)
  eq(vim.tbl_contains(rows, 0), false)
  eq(vim.tbl_contains(rows, 4), true)
  eq(vim.tbl_contains(rows, 5), true)
  eq(helpers.notifications(child), { DRAW_WARNING })
end

T["reports a drawing error as done"] = function()
  open_headings()
  local render = [[
    _G.done = nil
    require("rubric.render").render(vim.api.nvim_get_current_buf(), function()
      return true
    end, function(reveal)
      _G.done = { reveal = reveal }
    end)
  ]]
  -- An element fails.
  break_headings()
  child.lua(render)
  helpers.wait(child, "_G.done ~= nil")
  eq(child.lua_get("_G.done"), { reveal = 6 })
  -- Drawing fails before any element runs.
  child.lua([[
    local config = require("rubric.config")
    _G.config_get = config.get
    config.get = function()
      error("no config", 0)
    end
  ]])
  child.lua(render)
  helpers.wait(child, "_G.done ~= nil")
  child.lua([[require("rubric.config").get = _G.config_get]])
  eq(child.lua_get("_G.done"), { reveal = 6 })
  eq(helpers.notifications(child), {
    DRAW_WARNING,
    { msg = "[rubric] render: cannot draw the buffer: no config", level = vim.log.levels.WARN },
  })
end

T["leaves the buffer raw without a parser"] = function()
  -- As if Neovim had no markdown_inline parser.
  child.lua([[
    local add = vim.treesitter.language.add
    vim.treesitter.language.add = function(lang, ...)
      if lang == "markdown_inline" then
        return nil, "no parser for markdown_inline"
      end
      return add(lang, ...)
    end
  ]])
  open_headings()
  eq(helpers.mark_rows(child), {})
  eq(child.wo.conceallevel, 0)
  child.cmd("edit tests/fixtures/basic.md")
  eq(helpers.mark_rows(child), {})
  eq(helpers.notifications(child), {
    {
      msg = "[rubric] tree-sitter parser markdown_inline not found: Markdown is not rendered",
      level = vim.log.levels.WARN,
    },
  })
end

return T
