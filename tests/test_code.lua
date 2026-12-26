-- Code blocks: the band, the hidden fences, the language label, the alias table, nesting, the
-- two widths, the cursor line, the options and the regex syntax fallback
-- (lua/rubric/elements/code.lua, lua/rubric/languages.lua, lua/rubric/syntax.lua). The child has the parsers Neovim ships only (c, lua, markdown,
-- query, vim, vimdoc): a case that needs an installed parser uses one of those, and `python` is
-- a language with a Vim syntax file and no parser.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local CODE = "tests/fixtures/code.md"
local PLAIN = "tests/fixtures/code_plain.md"
local NESTED = "tests/fixtures/code_nested.md"
local INDENTED = "tests/fixtures/code_indent.md"
local SYNTAX = "tests/fixtures/code_syntax.md"

-- The priority of the marks of the regex syntax fallback (SYNTAX_PRIORITY in code.lua).
local SYNTAX_PRIORITY = 101

-- Open a fixture with the cursor on a blank line outside the blocks, which has nothing to
-- reveal. `lines` makes the screen tall enough for a longer fixture.
local function open(path, blank_line, lines)
  if lines then
    child.o.lines = lines
  end
  helpers.edit(child, path)
  child.cmd("normal! " .. blank_line .. "G")
end

local function setup(opts)
  child.lua([[require("rubric").setup(...)]], { opts })
end

-- A scratch Markdown buffer with `lines`, the cursor on its first line.
local function buffer(lines)
  child.lua(
    [[
      vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)
      vim.bo.filetype = "markdown"
      vim.treesitter.stop()
      vim.cmd("setlocal syntax=OFF")
    ]],
    { lines }
  )
end

-- The parts of the code block drawn on `row`: the band (where it starts, whether it runs to the
-- window's edge, its highlight and priority), what is hidden, the label and the padding. Not
-- the colors of the regex syntax fallback: colors() reads those.
local function parts(row)
  return child.lua(
    [[
      local row, syntax_priority = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      local out = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })) do
        local d = mark[4]
        if d.conceal then
          out.hidden = { mark[3], d.end_col }
        elseif d.virt_text and d.right_gravity == false then
          out.label = { col = mark[3], text = d.virt_text[1][1], hl = d.virt_text[1][2] }
        elseif d.virt_text then
          out.padding = { col = mark[3], chunks = d.virt_text }
        elseif d.hl_group and d.priority ~= syntax_priority then
          out.band = {
            col = mark[3],
            hl = d.hl_group,
            priority = d.priority,
            to_edge = d.hl_eol == true and d.end_row == row + 1,
            end_col = d.end_row == row and d.end_col or nil,
          }
        end
      end
      return out
    ]],
    { row, SYNTAX_PRIORITY }
  )
end

-- The colors the regex syntax fallback placed on `row`, in column order: { col, end_col, group }.
local function colors(row)
  return child.lua(
    [[
      local row, syntax_priority = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      local out = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })) do
        local d = mark[4]
        if d.hl_group and d.priority == syntax_priority then
          out[#out + 1] = { mark[3], d.end_col, d.hl_group }
        end
      end
      table.sort(out, function(a, b)
        return a[1] < b[1]
      end)
      return out
    ]],
    { row, SYNTAX_PRIORITY }
  )
end

-- Wait until the regex syntax fallback has placed (or, with `present` false, has no) color on
-- `row`.
local function wait_colors(row, present)
  helpers.wait(
    child,
    ([[(function()
      local ns = vim.api.nvim_get_namespaces().rubric
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { %d, 0 }, { %d, -1 }, { details = true })) do
        if mark[4].hl_group and mark[4].priority == %d then
          return true
        end
      end
      return false
    end)() == %s]]):format(row, row, SYNTAX_PRIORITY, tostring(present ~= false))
  )
end

local function wait_marks()
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
end

local function full_band(col, hl)
  return { col = col, hl = hl or "RubricCode", priority = 90, to_edge = true }
end

local LABEL_HL = { "RubricCode", "RubricCodeLabel" }

-- Wait until tree-sitter has a tree of `lang` over `row` of the current buffer. Neovim's parser is
-- parsed here, as its highlighter (off in these cases) does: rubric draws from a parser of its own.
local function wait_injected(lang, row)
  helpers.wait(
    child,
    ("(function() local parser = vim.treesitter.get_parser(0); parser:parse(true); return parser:language_for_range({ %d, 0, %d, 1 }):lang() end)() == %q"):format(
      row,
      row,
      lang
    )
  )
end

local function expect_no_errors()
  eq(helpers.notifications(child), {})
  eq(child.v.errmsg, "")
end

T["fenced blocks"] = MiniTest.new_set()

T["fenced blocks"]["show a band, the language as a label and no fences"] = function()
  open(CODE, 2)
  -- The opening fence: hidden, with the label in its place.
  eq(parts(2), {
    band = full_band(0),
    hidden = { 0, 6 },
    label = { col = 0, text = "lua", hl = LABEL_HL },
  })
  eq(parts(3), { band = full_band(0) })
  eq(parts(4), { band = full_band(0) })
  -- The closing fence: an empty row of the band.
  eq(parts(5), { band = full_band(0), hidden = { 0, 3 } })
  eq(parts(6), {})
  helpers.expect_screenshot(child)
end

T["fenced blocks"]["keep the colors of tree-sitter highlighting over the band"] = function()
  child.cmd("edit " .. CODE)
  child.lua("vim.treesitter.start()")
  child.cmd("normal! 2G")
  wait_injected("lua", 3)
  helpers.wait(child, "#vim.treesitter.get_captures_at_pos(0, 3, 0) > 0")
  local captures = child.lua([[
      local out = {}
      for _, capture in ipairs(vim.treesitter.get_captures_at_pos(0, 3, 0)) do
        out[#out + 1] = capture.lang .. ":" .. capture.capture
      end
      return out
    ]])
  eq(vim.tbl_contains(captures, "lua:keyword"), true)
  -- The band is below the highlighter's priority (100): `local` keeps its color.
  eq(parts(3), { band = full_band(0) })
  local rows = vim.split(helpers.screen_text(child), "\n")
  eq(vim.trim(rows[3]), "lua")
  eq(vim.trim(rows[4]), "local x = 1")
  eq(vim.trim(rows[6]), "")
end

T["fenced blocks"]["read the language of an info string that has more after it"] = function()
  open(CODE, 2)
  -- All of the info string is hidden with the fence.
  eq(parts(7), {
    band = full_band(0),
    hidden = { 0, 16 },
    label = { col = 0, text = "lua", hl = LABEL_HL },
  })
  wait_injected("lua", 8)
end

T["fenced blocks"]["show a band and no label without a language or with an unknown one"] = function()
  open(PLAIN, 2, 16)
  for _, row in ipairs({ 2, 6, 10 }) do
    local opening = parts(row)
    eq({ row, opening.band }, { row, full_band(0) })
    eq({ row, opening.label }, { row, nil })
    eq({ row, opening.hidden[1] }, { row, 0 })
    eq({ row, parts(row + 1) }, { row, { band = full_band(0) } })
  end
  expect_no_errors()
  helpers.expect_screenshot(child)
end

T["fenced blocks"]["render tilde fences, longer fences and blocks in lists and quotes"] = function()
  open(NESTED, 4, 27)
  -- A tilde fence.
  eq(parts(0).label, { col = 0, text = "lua", hl = LABEL_HL })
  eq(parts(2), { band = full_band(0), hidden = { 0, 3 } })
  -- A fence of four backticks holds a line of three: that line is code.
  eq(parts(4).hidden, { 0, 7 })
  eq(parts(5), { band = full_band(0) })
  eq(parts(6), { band = full_band(0), hidden = { 0, 4 } })
  -- In a list item the band starts after the item's indentation.
  eq(parts(10), { band = full_band(2), hidden = { 2, 8 }, label = { col = 2, text = "lua", hl = LABEL_HL } })
  eq(parts(11), { band = full_band(2) })
  -- A blank line there is shorter than the indentation: spaces without the band come first.
  eq(parts(12), { band = full_band(0), padding = { col = 0, chunks = { { "  " } } } })
  eq(parts(14).band, full_band(2))
  -- In a quote the band starts after the bar, on a line that has only the `>` too.
  eq(parts(16).label, { col = 2, text = "lua", hl = LABEL_HL })
  eq(parts(17).band, full_band(2))
  eq(parts(18).band, full_band(1))
  eq(parts(18).padding, { col = 1, chunks = { { " " } } })
  eq(parts(19).hidden, { 2, 5 })
  -- In a list in a quote.
  eq(parts(22), { band = full_band(4), hidden = { 4, 10 }, label = { col = 4, text = "lua", hl = LABEL_HL } })
  eq(parts(23).band, full_band(4))
  eq(parts(24).hidden, { 4, 7 })
  expect_no_errors()
  helpers.expect_screenshot(child)
  -- On the blank line the cursor is where typed text goes: at the line's start, before the spaces.
  child.cmd("normal! 13G")
  child.cmd("redraw")
  eq(child.fn.screencol(), 1)
end

T["fenced blocks"]["show the cursor line raw and keep its band"] = function()
  open(CODE, 2)
  local code_row = parts(3)
  -- On the opening fence: the fence and the language are text again.
  child.cmd("normal! 3G")
  eq(parts(2), { band = full_band(0) })
  helpers.expect_screenshot(child)
  -- On a line of code: it looks as it does without the cursor.
  child.cmd("normal! 4G")
  eq(parts(3), code_row)
  eq(parts(2).label.text, "lua")
  helpers.expect_screenshot(child)
  -- On the closing fence.
  child.cmd("normal! 6G")
  eq(parts(5), { band = full_band(0) })
  helpers.expect_screenshot(child)
end

T["fenced blocks"]["draw no error for an unclosed or an empty block"] = function()
  local cases = {
    { name = "unclosed at the end", lines = { "text", "", "```lua", "local x" }, rows = { 2, 3 } },
    { name = "unclosed and empty", lines = { "text", "", "```" }, rows = { 2 } },
    { name = "empty", lines = { "text", "", "```lua", "```", "" }, rows = { 2, 3 } },
    { name = "closed on the last line", lines = { "text", "", "~~~", "x", "~~~" }, rows = { 2, 3, 4 } },
    { name = "unclosed in a quote", lines = { "text", "", "> ```", "> x", ">", "", "end" }, rows = { 2, 3, 4 } },
  }
  for _, case in ipairs(cases) do
    buffer(case.lines)
    helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
    eq({ case.name, helpers.mark_rows(child) }, { case.name, case.rows })
    for _, row in ipairs(case.rows) do
      eq({ case.name, row, parts(row).band.hl }, { case.name, row, "RubricCode" })
    end
    child.cmd("enew!")
  end
  expect_no_errors()
end

T["fenced blocks"]["are drawn with a NUL byte in a line"] = function()
  buffer({ "text", "", "```lua", "local x = '\0'", "```", "", "```lua", "y = 1", "```" })
  wait_marks()
  local fence = { band = full_band(0), hidden = { 0, 6 }, label = { col = 0, text = "lua", hl = LABEL_HL } }
  eq(parts(2), fence)
  eq(parts(3), { band = full_band(0) })
  eq(parts(4), { band = full_band(0), hidden = { 0, 3 } })
  -- The other blocks too.
  eq(parts(6), fence)
  expect_no_errors()
end

T["fenced blocks"]["draw a very long block without a freeze when the cursor moves"] = function()
  -- A line of generated JSON has some 30 nodes in the tree: one for each punctuation mark.
  local lines = { "```json" }
  for i = 1, 10000 do
    lines[#lines + 1] = ('  { "id": %d, "name": "item-%d", "tags": ["a", "b"], "ok": true },'):format(i, i)
  end
  lines[#lines + 1] = "```"
  buffer(lines)
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0", 10000)
  -- The cursor goes off the opening fence and back: each move draws, and hides or shows the fence.
  local result = child.lua([[
    local ns = vim.api.nvim_get_namespaces().rubric
    local fastest, hidden = math.huge, {}
    for index = 1, 6 do
      vim.api.nvim_win_set_cursor(0, { index % 2 + 1, 0 })
      local start = vim.uv.hrtime()
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0 })
      fastest = math.min(fastest, (vim.uv.hrtime() - start) / 1e6)
      hidden[index] = false
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { 0, 0 }, { 0, -1 }, { details = true })) do
        hidden[index] = hidden[index] or mark[4].conceal ~= nil
      end
    end
    return { fastest = fastest, hidden = hidden }
  ]])
  eq(result.hidden, { true, false, true, false, true, false })
  -- Some 20 ms; more than 200 ms when every node of the block is visited.
  if result.fastest > 100 then
    error(("drawing took %.0f ms"):format(result.fastest), 0)
  end
  expect_no_errors()
end

T["width"] = MiniTest.new_set()

T["width"]["full reaches the right edge of every window"] = function()
  open(CODE, 2)
  -- No ruler: Neovim 0.13 puts it a cell further to the right. Off before the status lines are,
  -- as Neovim 0.11 leaves one that is on the last line there.
  child.o.ruler = false
  -- No status lines: Neovim versions shorten a long file name differently.
  child.o.laststatus = 0
  child.cmd("vsplit")
  child.cmd("setlocal number")
  -- Nothing depends on a window's width: the band is the same mark, and no line wraps.
  eq(parts(3), { band = full_band(0) })
  local rows = vim.split(helpers.screen_text(child), "\n")
  for line = 1, 10 do
    eq(rows[line]:sub(1, 4), ("%3d "):format(line))
  end
  helpers.expect_screenshot(child)
end

T["width"]["block ends at the longest line of the block"] = function()
  setup({ code = { width = "block" } })
  open(CODE, 2)
  local function band(end_col)
    return { col = 0, hl = "RubricCode", priority = 90, to_edge = false, end_col = end_col }
  end
  local function pad(col, count)
    return { col = col, chunks = { { (" "):rep(count), "RubricCode" } } }
  end
  -- `local x = 1` is the longest line, of 11 columns; the fence rows count as the label.
  eq(parts(2), {
    band = band(6),
    hidden = { 0, 6 },
    label = { col = 0, text = "lua", hl = LABEL_HL },
    padding = pad(6, 8),
  })
  eq(parts(3), { band = band(11) })
  eq(parts(4), { band = band(8), padding = pad(8, 3) })
  eq(parts(5), { band = band(3), hidden = { 0, 3 }, padding = pad(3, 11) })
  -- The second block has its own width.
  eq(parts(8), { band = band(8) })
  eq(parts(9).padding, pad(3, 8))
  helpers.expect_screenshot(child)
end

T["width"]["block counts a NUL byte as the two columns it is shown in"] = function()
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```", "a\0b", "123456", "```" })
  wait_marks()
  -- `a^@b` is 4 of the block's 6 columns.
  eq(parts(3).padding, { col = 3, chunks = { { "  ", "RubricCode" } } })
  eq(parts(4).padding, nil)
  expect_no_errors()
end

T["width"]["block pads the cursor line by its original text"] = function()
  setup({ code = { width = "block" } })
  open(CODE, 2)
  child.cmd("normal! 3G")
  -- "```lua" is 6 of the block's 11 columns.
  eq(parts(2).padding.chunks, { { (" "):rep(5), "RubricCode" } })
  eq(parts(2).hidden, nil)
end

T["width"]["block keeps typed text before the padding"] = function()
  setup({ code = { width = "block" } })
  open(CODE, 2)
  -- `$` stops on the last character, before the padding.
  child.cmd("normal! 5G$")
  child.cmd("redraw")
  eq(child.fn.screencol(), 8)
  child.type_keys("A", "!")
  child.cmd("redraw")
  -- The cursor is after the typed text, not after the padding.
  eq(child.fn.screencol(), 10)
  eq(child.api.nvim_get_current_line(), "print(x)!")
  eq(parts(4).padding.col, 9)
  child.type_keys("<Esc>")
  helpers.wait(
    child,
    "vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {4, 0}, {4, -1}, { details = true })[1][4].end_col == 9"
  )
  eq(parts(4).padding.chunks, { { (" "):rep(2), "RubricCode" } })
end

-- The number of padding columns on the row 3 (0-based) of `buf`, as an expression for the child.
local function padding_of(buf)
  return ([[(function()
    local ns = vim.api.nvim_get_namespaces().rubric
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(%d, ns, { 3, 0 }, { 3, -1 }, { details = true })) do
      if mark[4].virt_text then
        return #mark[4].virt_text[1][1]
      end
    end
    return 0
  end)()]]):format(buf)
end

T["width"]["block measures tabs by the buffer's own 'tabstop' when another buffer is current"] = function()
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```", "\tab", "123456", "```" })
  child.bo.tabstop = 2
  local buf = child.api.nvim_get_current_buf()
  -- The padding of "\tab": 2 columns to the 6 of the longest line with a 'tabstop' of 2. With
  -- the 8 of the new buffer the line would be the longest one, and have no padding.
  local padding = padding_of(buf)
  helpers.wait(child, padding .. " == 2")
  child.cmd("new")
  eq(child.bo.tabstop, 8)
  child.lua([[require("rubric.render").render(..., function() return true end)]], { buf })
  child.lua("vim.wait(200)")
  eq(child.lua_get(padding), 2)
end

T["width"]["block is measured again when an option that changes the width of its text is set"] = function()
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```", "\ta🇦", "1234567890123", "```" })
  local buf = child.api.nvim_get_current_buf()
  local padding = padding_of(buf)
  -- Another buffer is current from here on: no TextChanged comes for this one, and it is not
  -- drawn by anything but the options.
  child.cmd("new")
  -- Past the draw that the change of the text asked for.
  child.lua("vim.wait(300)")
  -- Neovim's Markdown filetype plugin sets a 'tabstop' of 4.
  eq(child.lua_get(padding), 6)
  child.lua("vim.bo[...].tabstop = 8", { buf })
  helpers.wait(child, padding .. " == 2")
  child.lua("vim.bo[...].vartabstop = '2'", { buf })
  helpers.wait(child, padding .. " == 8")
  child.o.emoji = false
  helpers.wait(child, padding .. " == 9")
  eq(child.api.nvim_get_current_buf() ~= buf, true)
  expect_no_errors()
end

T["width"]["block is measured again when 'tabstop' is set in the current buffer"] = function()
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```", "\tab", "1234567890123", "```" })
  local padding = padding_of(child.api.nvim_get_current_buf())
  -- Neovim fires a late TextChanged for the change of the text, which draws too: let it pass.
  child.type_keys("<Ignore>")
  child.lua("vim.wait(300)")
  eq(child.lua_get(padding), 7)
  child.cmd("set tabstop=8")
  helpers.wait(child, padding .. " == 3")
  expect_no_errors()
end

-- Everything rubric has drawn in `buf`, without the ids of the marks.
local function drawn(buf)
  return child.lua(
    [[
      local buf = ...
      local out = {}
      local ns = vim.api.nvim_get_namespaces().rubric
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
        out[#out + 1] = vim.inspect({ mark[2], mark[3], mark[4] })
      end
      table.sort(out)
      return out
    ]],
    { buf }
  )
end

-- Expect `buf` to have the marks a fresh draw gives it.
local function expect_fresh(buf)
  local before = drawn(buf)
  child.lua(
    [[
      local buf = ...
      _G.fresh = false
      require("rubric.render").render(buf, function() return true end, function() _G.fresh = true end)
    ]],
    { buf }
  )
  helpers.wait(child, "_G.fresh")
  eq(before, drawn(buf))
end

-- Let the draws pass that the change of the text and its late TextChanged ask for.
local function settle()
  child.type_keys("<Ignore>")
  child.lua("vim.wait(300)")
  child.cmd("redraw")
  child.lua("vim.wait(50)")
end

-- Count the draws from here on in `_G.draws`.
local function count_draws()
  child.lua([[
    local render = require("rubric.render")
    local original = render.render
    _G.draws = 0
    render.render = function(...)
      _G.draws = _G.draws + 1
      return original(...)
    end
  ]])
end

-- Neovim has no OptionSet event for an option set in an autocommand that is not `nested`.
T["width"]["without an OptionSet event"] = MiniTest.new_set()

T["width"]["without an OptionSet event"]["is measured again for an option a User autocommand sets"] = MiniTest.new_set({
  parametrize = {
    { "tabstop", 8, 2, true },
    { "tabstop", 8, 2, false },
    { "vartabstop", "2", 8, true },
    { "vartabstop", "2", 8, false },
    { "emoji", false, 7, true },
    { "emoji", false, 7, false },
  },
}, {
  test = function(option, value, columns, current)
    setup({ code = { width = "block" } })
    buffer({ "text", "", "```", "\ta🇦", "1234567890123", "```" })
    local buf = child.api.nvim_get_current_buf()
    if not current then
      child.cmd("new")
    end
    settle()
    local padding = padding_of(buf)
    eq(child.lua_get(padding), 6)
    child.lua(
      [[
        local buf, option, value = ...
        _G.option_sets = 0
        vim.api.nvim_create_autocmd("OptionSet", { callback = function() _G.option_sets = _G.option_sets + 1 end })
        vim.api.nvim_create_autocmd("User", {
          pattern = "Widths",
          callback = function()
            if option == "emoji" then
              vim.o.emoji = value
            else
              vim.bo[buf][option] = value
            end
          end,
        })
      ]],
      { buf, option, value }
    )
    count_draws()
    child.cmd("doautocmd User Widths")
    child.cmd("redraw")
    helpers.wait(child, ("%s == %d"):format(padding, columns))
    settle()
    eq(child.lua_get("{ _G.option_sets, _G.draws }"), { 0, 1 })
    expect_fresh(buf)
    expect_no_errors()
  end,
})

T["width"]["without an OptionSet event"]["is measured again when a FileType autocommand sets 'tabstop'"] = function()
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```", "\tab", "1234567890123", "```" })
  settle()
  local buf = child.api.nvim_get_current_buf()
  eq(child.lua_get(padding_of(buf)), 7)
  child.cmd("autocmd FileType markdown setlocal tabstop=8")
  child.cmd("set ft=markdown")
  -- Neovim's Markdown filetype plugin leaves an E31 there when it is loaded again.
  child.v.errmsg = ""
  child.cmd("redraw")
  helpers.wait(child, padding_of(buf) .. " == 3")
  expect_fresh(buf)
  expect_no_errors()
end

T["width"]["without an OptionSet event"]["is measured again when a BufEnter autocommand sets 'tabstop'"] = function()
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```", "\tab", "1234567890123", "```" })
  local buf = child.api.nvim_get_current_buf()
  child.cmd("new")
  settle()
  eq(child.lua_get(padding_of(buf)), 7)
  child.cmd(("autocmd BufEnter <buffer=%d> setlocal tabstop=8"):format(buf))
  child.cmd("wincmd p")
  eq(child.api.nvim_get_current_buf(), buf)
  child.cmd("redraw")
  helpers.wait(child, padding_of(buf) .. " == 3")
  expect_fresh(buf)
  expect_no_errors()
end

T["width"]["without an OptionSet event"]["is measured again when an autocommand sets 'ambiwidth'"] = function()
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```", "±±", "123456", "```" })
  settle()
  local buf = child.api.nvim_get_current_buf()
  eq(child.lua_get(padding_of(buf)), 4)
  child.cmd("autocmd User Widths set ambiwidth=double")
  child.cmd("doautocmd User Widths")
  child.cmd("redraw")
  helpers.wait(child, padding_of(buf) .. " == 2")
  expect_fresh(buf)
  expect_no_errors()
end

T["width"]["without an OptionSet event"]["is drawn again for 'ambiwidth' with the default options"] = function()
  -- The band runs to the window's edge, but a diagram's glyphs do not fit their cells any more.
  buffer({ "text", "", "```", "±±", "```", "", "```mermaid", "graph LR", "A --> B", "```" })
  settle()
  local buf = child.api.nvim_get_current_buf()
  local before = drawn(buf)
  count_draws()
  child.cmd("autocmd User Widths set ambiwidth=double")
  child.cmd("doautocmd User Widths")
  child.cmd("redraw")
  helpers.wait(child, "_G.draws == 1")
  eq(vim.deep_equal(before, drawn(buf)), false)
  expect_fresh(buf)
  expect_no_errors()
end

T["width"]["without an OptionSet event"]["is measured again after setcellwidths()"] = MiniTest.new_set({
  parametrize = { { "call setcellwidths([[0xb1, 0xb1, 2]])" }, { "doautocmd User Widths" } },
}, {
  test = function(command)
    setup({ code = { width = "block" } })
    buffer({ "text", "", "```", "±±", "123456", "```" })
    settle()
    local buf = child.api.nvim_get_current_buf()
    eq(child.lua_get(padding_of(buf)), 4)
    child.cmd("autocmd User Widths call setcellwidths([[0xb1, 0xb1, 2]])")
    child.cmd(command)
    child.cmd("redraw")
    helpers.wait(child, padding_of(buf) .. " == 2")
    expect_fresh(buf)
    expect_no_errors()
  end,
})

T["width"]["draws once for an option set, and not for a redraw with the same widths"] = function()
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```", "\tab", "1234567890123", "```" })
  settle()
  local padding = padding_of(child.api.nvim_get_current_buf())
  count_draws()
  child.cmd("redraw!")
  child.lua("vim.wait(50)")
  child.cmd("redraw!")
  child.lua("vim.wait(50)")
  eq(child.lua_get("_G.draws"), 0)
  -- The window is drawn before the draw OptionSet asked for is made: still one.
  child.cmd("set tabstop=8 | redraw")
  helpers.wait(child, padding .. " == 3")
  settle()
  eq(child.lua_get("_G.draws"), 1)
  child.cmd("set ambiwidth=double | redraw")
  settle()
  eq(child.lua_get("_G.draws"), 2)
  expect_no_errors()
end

T["width"]["block is no wider than a window that wraps"] = function()
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```", ("x"):rep(70), "short", "```" })
  child.cmd("normal! 2G")
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {4, 0}, {4, -1}, {}) == 2"
  )
  -- Padding past the window's width would wrap, and give the row a second screen line.
  eq(parts(4).padding.chunks, { { (" "):rep(helpers.COLUMNS - 5), "RubricCode" } })
  child.wo.wrap = false
  child.cmd("normal! 1G")
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {4, 0}, {4, -1}, { details = true })[2][4].virt_text[1][1] == 65"
  )
end

T["width"]["block leaves a fence row on one screen line in a window that wraps"] = function()
  child.o.columns = 40
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```lua", ("x"):rep(50), "```", "", "```lua", ("x"):rep(38), "```" })
  child.cmd("normal! 2G")
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {8, 0}, {8, -1}, {}) >= 2"
  )
  eq(child.wo.wrap, true)
  -- Neovim wraps by the hidden fence and info string too: the padding leaves room for them.
  for _, row in ipairs({ 2, 4, 6, 8 }) do
    eq({ row, child.api.nvim_win_text_height(0, { start_row = row, end_row = row }).all }, { row, 1 })
  end
  -- The opening row: "```lua" and the label are 9 of the 40 columns.
  eq(parts(2).padding.chunks, { { (" "):rep(31), "RubricCode" } })
  eq(parts(6).padding.chunks, { { (" "):rep(31), "RubricCode" } })
  eq(parts(8).padding.chunks, { { (" "):rep(37), "RubricCode" } })
end

T["options"] = MiniTest.new_set()

T["options"]["take the highlights from the config"] = function()
  setup({ code = { highlight = "Visual", label_highlight = "Error" } })
  open(CODE, 2)
  eq(parts(2).band, full_band(0, "Visual"))
  eq(parts(2).label, { col = 0, text = "lua", hl = { "Visual", "Error" } })
  eq(parts(3), { band = full_band(0, "Visual") })
end

T["options"]["leave the label out with label = false"] = function()
  setup({ code = { label = false } })
  open(CODE, 2)
  eq(parts(2), { band = full_band(0), hidden = { 0, 6 } })
end

T["options"]["can be turned off"] = function()
  setup({ code = { enabled = false } })
  open(CODE, 2)
  eq(helpers.mark_rows(child), {})
  -- The aliases are not registered either, and are taken back when it is turned off later.
  eq(child.lua_get([[vim.treesitter.language.get_lang("sh")]]), "sh")
  setup({})
  eq(child.lua_get([[vim.treesitter.language.get_lang("sh")]]), "bash")
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
  eq(helpers.mark_rows(child), { 2, 3, 4, 5, 7, 8, 9 })
  setup({ code = { enabled = false } })
  eq(child.lua_get([[vim.treesitter.language.get_lang("sh")]]), "sh")
end

T["options"]["link the highlight groups by default"] = function()
  open(CODE, 2)
  eq(child.api.nvim_get_hl(0, { name = "RubricCode" }).link, "ColorColumn")
  eq(child.api.nvim_get_hl(0, { name = "RubricCodeLabel" }).link, "@label")
end

T["indented blocks"] = MiniTest.new_set()

T["indented blocks"]["get the band, without the blank lines after them"] = function()
  open(INDENTED, 2, 16)
  eq(parts(2), { band = full_band(0) })
  eq(parts(3), { band = full_band(0) })
  eq(parts(4), {})
  eq(parts(5), {})
  -- In a list item, from the item's indentation.
  eq(parts(10), { band = full_band(2) })
  eq(helpers.mark_rows(child), { 2, 3, 8, 10 })
  helpers.expect_screenshot(child)
end

T["indented blocks"]["keep the band on the cursor line"] = function()
  open(INDENTED, 2, 16)
  child.cmd("normal! 4G")
  eq(parts(3), { band = full_band(0) })
end

T["aliases"] = MiniTest.new_set()

local function get_lang(name)
  return child.lua_get(("vim.treesitter.language.get_lang(%q)"):format(name))
end

T["aliases"]["map the default names to parsers once a buffer is rendered"] = function()
  eq(get_lang("sh"), "sh")
  open(CODE, 2)
  local expected = {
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
  }
  for alias, parser in pairs(expected) do
    eq({ alias, get_lang(alias) }, { alias, parser })
  end
  -- Registered under the names that queries/markdown/injections.scm rewrites these to.
  eq({ get_lang("c_plus_plus"), get_lang("c_hash"), get_lang("f_hash") }, { "cpp", "c_sharp", "fsharp" })
  expected["c++"], expected["c#"], expected["f#"] = "cpp", "c_sharp", "fsharp"
  eq(child.lua_get([[require("rubric.config").get().code.aliases]]), expected)
end

T["aliases"]["label and inject a block tagged with a default alias"] = function()
  buffer({ "text", "", "```viml", "let x = 1", "```", "", "```VimL", "let y = 2", "```" })
  child.cmd("normal! 2G")
  wait_injected("vim", 3)
  -- The label is the language as written; the name is matched in any case.
  eq(parts(2).label, { col = 0, text = "viml", hl = LABEL_HL })
  eq(parts(6).label, { col = 0, text = "VimL", hl = LABEL_HL })
  wait_injected("vim", 7)
end

T["aliases"]["take the user's aliases from the config"] = function()
  setup({ code = { aliases = { mylua = "lua" } } })
  buffer({ "text", "", "```mylua", "local x = 1", "```" })
  child.cmd("normal! 2G")
  wait_injected("lua", 3)
  eq(parts(2).label, { col = 0, text = "mylua", hl = LABEL_HL })
  eq(get_lang("mylua"), "lua")
  -- The defaults are still there.
  eq(get_lang("sh"), "bash")
end

T["aliases"]["drop a default alias set to false"] = function()
  setup({ code = { aliases = { sh = false } } })
  open(CODE, 2)
  eq(get_lang("sh"), "sh")
  eq(get_lang("zsh"), "bash")
end

T["aliases"]["match a name of the config in any case"] = function()
  setup({ code = { aliases = { VIMSCRIPT = false, MyLua = "lua" } } })
  buffer({ "text", "", "```mylua", "local x = 1", "```" })
  child.cmd("normal! 2G")
  wait_injected("lua", 3)
  eq(get_lang("vimscript"), "vimscript")
  eq(get_lang("viml"), "vim")
  eq(get_lang("mylua"), "lua")
end

T["aliases"]["give a name back once a parser of that name is installed"] = function()
  open(CODE, 2)
  eq(get_lang("zsh"), "bash")
  -- A parser file is enough: it is looked up, not loaded.
  child.lua([[
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir .. "/parser", "p")
      vim.fn.writefile({}, dir .. "/parser/zsh.so")
      vim.opt.runtimepath:append(dir)
    ]])
  setup({})
  eq(get_lang("zsh"), "zsh")
  eq(get_lang("sh"), "bash")
  -- And it stays the parser's.
  setup({})
  eq(get_lang("zsh"), "zsh")
  expect_no_errors()
end

-- Two Markdown buffers in two windows, highlighted and parsed before rubric renders either (a
-- lazy-loaded plugin): each has a block tagged `viml`. Returns the buffers.
local function parsed_buffers()
  return child.lua([[
      local bufs = {}
      for index = 1, 2 do
        if index == 2 then
          vim.cmd("new")
        end
        local buf = vim.api.nvim_get_current_buf()
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "text", "", "```viml", "let x = 1", "```" })
        -- No FileType event: rubric does not see the buffer.
        vim.cmd("noautocmd setlocal filetype=markdown")
        vim.treesitter.start(buf, "markdown")
        vim.treesitter.get_parser(buf):parse(true)
        bufs[index] = buf
      end
      return bufs
    ]])
end

-- Wait until the block of `buf` has a tree of `lang`.
local function wait_injected_in(buf, lang)
  helpers.wait(
    child,
    ("(function() local parser = vim.treesitter.get_parser(%d); parser:parse(true); return parser:language_for_range({ 3, 0, 3, 1 }):lang() end)() == %q"):format(
      buf,
      lang
    )
  )
end

T["aliases"]["apply to every buffer parsed before they were registered"] = function()
  local bufs = parsed_buffers()
  eq(get_lang("viml"), "viml")
  for _, buf in ipairs(bufs) do
    eq(
      child.lua_get(("vim.treesitter.get_parser(%d):language_for_range({ 3, 0, 3, 1 }):lang()"):format(buf)),
      "markdown"
    )
  end
  for _, buf in ipairs(bufs) do
    child.lua([[require("rubric.attach").enable(...)]], { buf })
  end
  eq(get_lang("viml"), "vim")
  -- Not only the buffer rendered first, whose rendering registered the aliases.
  wait_injected_in(bufs[1], "vim")
  wait_injected_in(bufs[2], "vim")
  expect_no_errors()
end

T["aliases"]["apply to a buffer rendered again after setup() changed them"] = function()
  buffer({ "text", "", "```mylua", "local x = 1", "```" })
  child.cmd("normal! 2G")
  local buf = child.api.nvim_get_current_buf()
  child.lua("vim.treesitter.start()")
  child.lua("vim.treesitter.get_parser():parse(true)")
  child.cmd("Rubric disable")
  setup({ code = { aliases = { mylua = "lua" } } })
  child.cmd("Rubric enable")
  wait_injected_in(buf, "lua")
  expect_no_errors()
end

T["aliases"]["leave a name alone that is a parser or is registered already"] = function()
  child.lua([[vim.treesitter.language.register("vim", "sh")]])
  setup({ code = { aliases = { c = "lua", sh = "bash" } } })
  buffer({ "text", "", "```c", "int x;", "```" })
  child.cmd("normal! 2G")
  wait_injected("c", 3)
  -- `c` is a parser Neovim ships; `sh` was registered before rubric came.
  eq(get_lang("c"), "c")
  eq(get_lang("sh"), "vim")
  expect_no_errors()
end

T["aliases"]["apply to rendered buffers when setup() changes them"] = function()
  buffer({ "text", "", "```mylua", "local x = 1", "```" })
  child.cmd("normal! 2G")
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
  eq(parts(2).label, nil)
  -- An alias added later: the block, parsed without it, is injected and labelled.
  setup({ code = { aliases = { mylua = "lua" } } })
  wait_injected("lua", 3)
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {2, 0}, {2, -1}, {}) == 3"
  )
  eq(parts(2).label, { col = 0, text = "mylua", hl = LABEL_HL })
  -- And taken back when it is removed.
  setup({ code = { aliases = { sh = false } } })
  eq(get_lang("mylua"), "mylua")
  eq(get_lang("sh"), "sh")
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {2, 0}, {2, -1}, {}) == 2"
  )
  eq(parts(2).label, nil)
end

T["aliases"]["show no label for a name Neovim cannot look up"] = function()
  buffer({ "text", "", "```a.lua", "int x;", "```", "", "```{=lua}", "local x", "```" })
  child.cmd("normal! 2G")
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
  eq(parts(2), { band = full_band(0), hidden = { 0, 8 } })
  eq(parts(6), { band = full_band(0), hidden = { 0, 9 } })
  expect_no_errors()
end

T["aliases"]["map names with + and # to parsers"] = function()
  -- The parsers of the defaults are not installed in the child: aliases to ones that are.
  setup({ code = { aliases = { ["C++"] = "c", ["f#"] = "lua", ["objective_c++"] = "c" } } })
  buffer({ "text", "", "```c++", "int x;", "```", "", "```F# x=1", "local x = 1", "```", "", "```objective-c++" })
  child.api.nvim_buf_set_lines(0, -1, -1, false, { "int y;", "```" })
  child.cmd("normal! 2G")
  wait_injected("c", 3)
  wait_injected("lua", 7)
  wait_injected("c", 11)
  eq(parts(2).label, { col = 0, text = "c++", hl = LABEL_HL })
  eq(parts(6).label, { col = 0, text = "F#", hl = LABEL_HL })
  eq(parts(10).label, { col = 0, text = "objective-c++", hl = LABEL_HL })
  -- `false` removes one, a default included.
  setup({ code = { aliases = { ["c++"] = false } } })
  wait_injected("markdown", 3)
  helpers.wait(child, [[require("rubric.languages").resolve("c++") == nil]])
  eq(child.lua_get([[require("rubric.languages").syntax("c++")]]), vim.NIL)
  expect_no_errors()
end

T["aliases"]["read a Pandoc class as the language"] = function()
  buffer({
    "text",
    "",
    "```{.lua}",
    "local x = 1",
    "```",
    "",
    "~~~{.viml #id key=val}",
    "let x = 1",
    "~~~",
    "",
    "> ```{.lua .numberLines}",
    "> local x = 1",
    "> ```",
  })
  child.cmd("normal! 2G")
  wait_injected("lua", 3)
  wait_injected("vim", 7)
  eq(child.lua_get([[vim.treesitter.get_parser(0):language_for_range({ 11, 2, 11, 3 }):lang()]]), "lua")
  -- The label is the name, without the dot.
  eq(parts(2).label, { col = 0, text = "lua", hl = LABEL_HL })
  eq(parts(6).label, { col = 0, text = "viml", hl = LABEL_HL })
  eq(parts(10).label, { col = 2, text = "lua", hl = LABEL_HL })
  expect_no_errors()
end

T["aliases"]["find a Pandoc class after spaces, an id and other attributes"] = function()
  setup({ code = { aliases = { ["c++"] = "c" } } })
  -- The info string, the language of its label and the injected one; false: none.
  local cases = {
    { "{ .lua }", "lua", "lua" },
    { "{  .lua .numberLines}", "lua", "lua" },
    { "{#id .lua}", "lua", "lua" },
    { '{#id .lua .numberLines startFrom="100"}', "lua", "lua" },
    { "{ #id .viml }", "viml", "vim" },
    { "{#id .c++}", "c++", "c" },
    { "{key=val .lua}", "lua", "lua" },
    { [[{#id a="x .vim" b='y .vim' c.d=e.f .lua}]], "lua", "lua" },
    { "{.lua #id}", "lua", "lua" },
    -- Not Pandoc's, but the Markdown grammar ends a name at a comma.
    { "{.lua, .vim}", "lua", "lua" },
    { "{ .lua, .vim}", "lua", "lua" },
    -- The name comes first here, and the class is not the language.
    { "{lua .vim}", "lua", "lua" },
    { "lua { .vim }", "lua", "lua" },
    { "{#id}", false, false },
    { "{ #lua }", false, false },
    { "{#id.lua}", false, false },
    { "{#id .a.lua}", false, false },
    { "{ =lua }", false, false },
    { "{ lua }", false, false },
    { "{ .lua } x", false, false },
    { "{ }", false, false },
  }
  for _, case in ipairs(cases) do
    local info, label, lang = unpack(case)
    child.cmd("enew!")
    buffer({ "text", "", "```" .. info, "x", "```" })
    wait_marks()
    local regions = child.lua([[
        local parser = vim.treesitter.get_parser(0)
        parser:parse(true)
        local found = {}
        for name, tree in pairs(parser:children()) do
          for _ = 1, name == "markdown_inline" and 0 or #tree:included_regions() do
            found[#found + 1] = name
          end
        end
        return found
      ]])
    eq({ info, regions }, { info, lang and { lang } or {} })
    eq({ info, (parts(2).label or {}).text }, { info, label or nil })
  end
  expect_no_errors()
end

T["aliases"]["read a very long info string without a freeze"] = function()
  local word = ("a"):rep(50000)
  for _, info in ipairs({ word, "{" .. word, "{ ." .. word, "{ #" .. word, "{ " .. word .. "=" }) do
    local ms = child.lua(
      [[
        local info = ...
        local text = "```" .. info .. "\nx\n```\n"
        local start = vim.uv.hrtime()
        require("rubric.languages").pandoc_class(info)
        vim.treesitter.get_string_parser(text, "markdown"):parse(true)
        return (vim.uv.hrtime() - start) / 1e6
      ]],
      { info }
    )
    -- A few milliseconds; more than ten seconds when the time grows with the square of the length.
    eq({ info:sub(1, 3), ms < 2000 }, { info:sub(1, 3), true })
  end
end

T["aliases"]["inject a block once whose name the injection query rewrites"] = function()
  setup({ code = { aliases = { ["c++"] = "c" } } })
  buffer({ "```c++", "int x;", "```", "", "```{.c}", "int y;", "```", "", "```c", "int z;", "```" })
  wait_injected("c", 9)
  local count = child.lua([[
      local parser = vim.treesitter.get_parser(0)
      parser:parse(true)
      return #parser:children().c:included_regions()
    ]])
  eq(count, 3)
end

T["aliases"]["map names with + in a buffer parsed before rubric was on 'runtimepath'"] = function()
  child.lua([[
      local rtp = vim.opt.runtimepath:get()
      local root = table.remove(rtp, 1)
      vim.opt.runtimepath = rtp
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "text", "", "```c++", "int x;", "```", "", "```{.lua}", "x()", "```" })
      vim.cmd("noautocmd setlocal filetype=markdown")
      vim.treesitter.start(0, "markdown")
      vim.treesitter.get_parser(0):parse(true)
      -- No OptionSet event, as in an autocommand: Neovim keeps the query it has read.
      vim.cmd("noautocmd let &runtimepath = " .. vim.fn.string(root .. "," .. vim.o.runtimepath))
    ]])
  wait_injected("markdown", 7)
  setup({ code = { aliases = { ["c++"] = "c" } } })
  child.cmd("Rubric enable")
  local buf = child.api.nvim_get_current_buf()
  wait_injected_in(buf, "c")
  wait_injected("lua", 7)
  expect_no_errors()
end

T["syntax fallback"] = MiniTest.new_set()

local PYTHON = { "text", "", "```python", "def f():", '    return "s"', "```" }

T["syntax fallback"]["colors and labels a block of a language with a syntax file and no parser"] = function()
  open(SYNTAX, 2)
  eq(child.lua_get([[require("rubric.languages").resolve("python")]]), vim.NIL)
  eq(colors(3), { { 0, 3, "pythonStatement" }, { 4, 5, "pythonFunction" } })
  local second = colors(4)
  eq(second[1], { 4, 10, "pythonStatement" })
  eq(second[#second], { 19, 25, "pythonComment" })
  -- The fences have no colors; the band and the label are those of a block with a parser.
  eq(colors(2), {})
  eq(colors(5), {})
  eq(parts(2), {
    band = full_band(0),
    hidden = { 0, 9 },
    label = { col = 0, text = "python", hl = LABEL_HL },
  })
  eq(parts(3), { band = full_band(0) })
  eq(parts(5), { band = full_band(0), hidden = { 0, 3 } })
  expect_no_errors()
  helpers.expect_screenshot(child)
end

T["syntax fallback"]["places nothing for a language with a parser"] = function()
  open(CODE, 2)
  eq(child.lua_get([[require("rubric.languages").resolve("lua")]]), "lua")
  for row = 2, 9 do
    eq({ row, colors(row) }, { row, {} })
  end
  eq(child.lua_get([[require("rubric.syntax").stats().evaluated]]), 0)
end

T["syntax fallback"]["stops when a parser appears"] = function()
  open(CODE, 2)
  eq(colors(3), {})
  -- As if Neovim had no lua parser: setup() looks the languages up again.
  child.lua([[
    _G.language_add = vim.treesitter.language.add
    vim.treesitter.language.add = function(lang, ...)
      if lang == "lua" then
        return nil, "no parser for lua"
      end
      return _G.language_add(lang, ...)
    end
  ]])
  setup({})
  wait_colors(3)
  eq(colors(3)[1], { 0, 5, "luaStatement" })
  eq(parts(2).label, { col = 0, text = "lua", hl = LABEL_HL })
  -- The parser is installed.
  child.lua([[vim.treesitter.language.add = _G.language_add]])
  setup({})
  wait_colors(3, false)
  for row = 2, 9 do
    eq({ row, colors(row) }, { row, {} })
  end
  eq(parts(2).label, { col = 0, text = "lua", hl = LABEL_HL })
  expect_no_errors()
end

T["syntax fallback"]["leaves a language with neither a parser nor a syntax file uncolored"] = function()
  open(SYNTAX, 2)
  eq(child.lua_get([[require("rubric.languages").syntax("nolang")]]), vim.NIL)
  eq(parts(7), { band = full_band(0), hidden = { 0, 9 } })
  eq(parts(8), { band = full_band(0) })
  for row = 7, 9 do
    eq({ row, colors(row) }, { row, {} })
  end
  expect_no_errors()
end

T["syntax fallback"]["finds no syntax for a name that is no language"] = function()
  local names = { "nolang", "a.python", "{=python}", "syntax", "nosyntax", "hitest", "2html", "manual", "synload", "" }
  for _, name in ipairs(names) do
    eq({ name, child.lua_get([[require("rubric.languages").syntax(...)]], { name }) }, { name, vim.NIL })
  end
  eq(child.lua_get([[require("rubric.languages").syntax("Python")]]), "python")
  -- Sourcing syntax/nosyntax.vim would turn syntax highlighting off.
  buffer({ "text", "", "```nosyntax", "x", "```", "", "```python", "def f():", "```" })
  wait_colors(7)
  eq(child.g.syntax_on, 1)
  eq(parts(2).label, nil)
  expect_no_errors()
end

T["syntax fallback"]["keeps the buffer's own 'syntax' and 'filetype'"] = function()
  -- What Neovim itself leaves on a Markdown buffer, read while the buffer is empty and the fallback has
  -- nothing to color: the legacy syntax on 0.11 ("markdown" in both), tree-sitter and so neither on 0.12.
  child.lua([[vim.bo.filetype = "markdown"]])
  local syntax, current_syntax = child.bo.syntax, child.lua_get("vim.b.current_syntax")
  child.api.nvim_buf_set_lines(0, 0, -1, false, PYTHON)
  wait_colors(3)
  eq(child.bo.syntax, syntax)
  eq(child.bo.filetype, "markdown")
  eq(child.lua_get("vim.b.current_syntax"), current_syntax)
  eq(current_syntax ~= "python", true)
  -- The syntax is evaluated in a buffer of its own, which is not listed.
  eq(#child.lua_get("vim.fn.getbufinfo({ buflisted = 1 })"), 1)
  -- And with the buffer's syntax set by hand.
  child.cmd("setlocal syntax=OFF")
  child.cmd("normal! 2G")
  wait_colors(3)
  eq(child.bo.syntax, "OFF")
  expect_no_errors()
end

T["syntax fallback"]["colors a block tagged with an alias"] = function()
  buffer({ "text", "", "```py", "def f():", "```", "", "```rs", "fn main() {}", "```", "", "```yml", "a: 1", "```" })
  wait_colors(3)
  eq(get_lang("py"), "python")
  eq(colors(3)[1], { 0, 3, "pythonStatement" })
  -- The label is the name as written.
  eq(parts(2).label, { col = 0, text = "py", hl = LABEL_HL })
  -- Names with no syntax file of their own: the syntax is the one of the alias's parser.
  eq(child.lua_get([[require("rubric.languages").syntax("rs")]]), "rust")
  eq(colors(7)[1], { 0, 2, "rustKeyword" })
  eq(parts(6).label, { col = 0, text = "rs", hl = LABEL_HL })
  eq(child.lua_get([[require("rubric.languages").syntax("yml")]]), "yaml")
  eq(colors(11)[1][3]:match("^yaml") ~= nil, true)
  expect_no_errors()
end

T["syntax fallback"]["can be turned off with syntax_fallback = false"] = function()
  setup({ code = { syntax_fallback = false } })
  open(SYNTAX, 2)
  eq(parts(2), { band = full_band(0), hidden = { 0, 9 } })
  for row = 2, 5 do
    eq({ row, colors(row) }, { row, {} })
  end
  eq(child.lua_get([[require("rubric.syntax").stats().evaluated]]), 0)
  -- And on again.
  setup({})
  wait_colors(3)
  eq(parts(2).label, { col = 0, text = "python", hl = LABEL_HL })
  expect_no_errors()
end

T["syntax fallback"]["evaluates nothing with :syntax off"] = function()
  eq(child.lua_get([[require("rubric.syntax").available()]]), true)
  -- Before a Markdown buffer is opened: Neovim's tree-sitter highlighting, which 0.12 starts for
  -- Markdown, loads the syntax machinery again.
  child.cmd("syntax off")
  eq(child.lua_get([[require("rubric.syntax").available()]]), false)
  eq(child.lua_get([[require("rubric.syntax").spans("python", { "def f():" }, 1, 1)]]), vim.NIL)
  eq(child.lua_get([[require("rubric.syntax").stats().evaluated]]), 0)
  child.cmd("syntax on")
  eq(child.lua_get([[require("rubric.syntax").spans("python", { "def f():" }, 1, 1)[1][1].hl]]), "pythonStatement")
  expect_no_errors()
end

T["syntax fallback"]["recolors a block after an edit inside it"] = function()
  buffer({ "text", "", "```python", "x = 1", "y = 2", "```" })
  wait_marks()
  eq(colors(4), { { 4, 5, "pythonNumber" } })
  child.api.nvim_buf_set_lines(0, 4, 5, false, { "def f(): pass" })
  wait_colors(4)
  helpers.wait(child, "require('rubric.syntax').stats().evaluated >= 3")
  eq(colors(4), { { 0, 3, "pythonStatement" }, { 4, 5, "pythonFunction" }, { 9, 13, "pythonStatement" } })
  -- A string opened on one line colors the lines after it.
  child.api.nvim_buf_set_lines(0, 3, 4, false, { 'x = """' })
  helpers.wait(child, "require('rubric.syntax').stats().evaluated >= 5")
  eq(colors(4), { { 0, 13, "pythonString" } })
  expect_no_errors()
end

T["syntax fallback"]["evaluates only the edited block of a buffer with 100 blocks"] = function()
  local lines = { "text", "" }
  for index = 1, 100 do
    vim.list_extend(lines, { "```python", ("x%d = %d"):format(index, index), "def f():", "    return x", "```", "" })
  end
  child.o.lines = 40
  buffer(lines)
  wait_colors(3)
  local function evaluated()
    return child.lua_get([[require("rubric.syntax").stats().evaluated]])
  end
  local first_draw = evaluated()
  -- Only the blocks near the window are drawn.
  eq(first_draw >= 3 and first_draw <= 300, true)
  -- A redraw evaluates nothing.
  child.cmd("normal! 10G")
  child.cmd("normal! 2G")
  child.lua("vim.wait(200)")
  eq(evaluated(), first_draw)
  -- An edit in one block evaluates the rows of that block only.
  child.api.nvim_buf_set_lines(0, 9, 10, false, { "y = 'edited'" })
  helpers.wait(child, ("require('rubric.syntax').stats().evaluated > %d"):format(first_draw))
  child.lua("vim.wait(200)")
  eq(evaluated(), first_draw + 3)
  eq(colors(9), { { 4, 5, "pythonQuotes" }, { 5, 11, "pythonString" }, { 11, 12, "pythonQuotes" } })
  expect_no_errors()
end

T["syntax fallback"]["colors a block in a list or a quote at its columns"] = function()
  buffer({
    "text",
    "",
    "- item",
    "",
    "  ```python",
    "  def f():",
    "",
    "      return 1",
    "  ```",
    "",
    "> ```python",
    "> def g():",
    ">",
    "> ```",
    "",
    "  ```python",
    "  def h():",
    "def i():",
    "  ```",
  })
  wait_colors(5)
  eq(colors(5), { { 2, 5, "pythonStatement" }, { 6, 7, "pythonFunction" } })
  eq(colors(6), {})
  eq(colors(7), { { 6, 12, "pythonStatement" }, { 13, 14, "pythonNumber" } })
  eq(colors(11), { { 2, 5, "pythonStatement" }, { 6, 7, "pythonFunction" } })
  eq(colors(12), {})
  -- A fence indented at the top level: its lines lose that indentation, when they have it.
  eq(colors(16), { { 2, 5, "pythonStatement" }, { 6, 7, "pythonFunction" } })
  eq(colors(17), { { 0, 3, "pythonStatement" }, { 4, 5, "pythonFunction" } })
  expect_no_errors()
end

T["syntax fallback"]["colors a line with a NUL byte at its columns"] = function()
  buffer({ "text", "", "> ```python", "> s = '\0' # hi", "> ```" })
  wait_colors(3)
  local found = colors(3)
  -- The comment, after the NUL: `> s = '\0' ` is 10 bytes.
  eq(found[#found], { 10, 14, "pythonComment" })
  eq(parts(3).band, full_band(2))
  expect_no_errors()
end

T["syntax fallback"]["colors an unclosed block to its last line"] = function()
  buffer({ "text", "", "```python", "def f():", "    return 1" })
  wait_colors(4)
  eq(colors(3), { { 0, 3, "pythonStatement" }, { 4, 5, "pythonFunction" } })
  eq(colors(4), { { 4, 10, "pythonStatement" }, { 11, 12, "pythonNumber" } })
  expect_no_errors()
end

T["syntax fallback"]["keeps the colors of the cursor line"] = function()
  open(SYNTAX, 2)
  local code_row = colors(3)
  eq(#code_row, 2)
  child.cmd("normal! 4G")
  eq(colors(3), code_row)
  eq(parts(3), { band = full_band(0) })
  -- The opening fence shows as text, without colors.
  child.cmd("normal! 3G")
  eq(colors(2), {})
  eq(parts(2), { band = full_band(0) })
  eq(colors(3), code_row)
end

T["syntax fallback"]["draws the band when a syntax cannot be evaluated"] = function()
  child.lua([[
    vim.fn.synID = function()
      error("no synID")
    end
  ]])
  open(SYNTAX, 2)
  eq(parts(2).label, { col = 0, text = "python", hl = LABEL_HL })
  eq(parts(3), { band = full_band(0) })
  eq(colors(3), {})
  expect_no_errors()
  eq(child.lua_get([[require("rubric.syntax").spans("python", { "def f():" }, 1, 1)]]), vim.NIL)
  -- reset() makes it be tried again.
  child.lua([[
    vim.fn.synID = nil
    require("rubric.syntax").reset()
  ]])
  eq(child.lua_get([[require("rubric.syntax").spans("python", { "def f():" }, 1, 1)[1][1].hl]]), "pythonStatement")
end

T["syntax fallback"]["colors again after an error that passes"] = function()
  -- As under a text lock (E565): the lines of the block cannot be loaded, once.
  child.lua([[
    _G.set_lines = vim.api.nvim_buf_set_lines
    _G.thrown = 0
    vim.api.nvim_buf_set_lines = function(...)
      if _G.thrown == 0 then
        _G.thrown = 1
        error("E565: Not allowed to change text or change window")
      end
      return _G.set_lines(...)
    end
  ]])
  eq(child.lua_get([[require("rubric.syntax").spans("python", { "def f():" }, 1, 1)]]), vim.NIL)
  eq(child.lua_get("_G.thrown"), 1)
  eq(child.lua_get([[require("rubric.syntax").stats().evaluated]]), 0)
  eq(child.lua_get([[require("rubric.syntax").usable("python")]]), true)
  -- The same lines once more: nothing was kept of the call that failed.
  eq(child.lua_get([[require("rubric.syntax").spans("python", { "def f():" }, 1, 1)[1][1].hl]]), "pythonStatement")
  child.lua([[vim.api.nvim_buf_set_lines = _G.set_lines]])
  open(SYNTAX, 2)
  eq(colors(3), { { 0, 3, "pythonStatement" }, { 4, 5, "pythonFunction" } })
  expect_no_errors()
end

T["syntax fallback"]["shows no label for a syntax that fails to load, until setup()"] = function()
  child.lua([[
    _G.cmd = vim.cmd
    _G.loads = 0
    vim.cmd = setmetatable({}, {
      __index = _G.cmd,
      __call = function(_, command)
        if command == "setlocal syntax=python" then
          _G.loads = _G.loads + 1
          error("E484: Can't open file syntax/python.vim")
        end
        return _G.cmd(command)
      end,
    })
    -- Every label placed, also one a later draw takes away.
    _G.set_extmark = vim.api.nvim_buf_set_extmark
    _G.labels = 0
    vim.api.nvim_buf_set_extmark = function(buf, ns, row, col, opts)
      if opts.virt_text and opts.virt_text[1][1] == "python" then
        _G.labels = _G.labels + 1
      end
      return _G.set_extmark(buf, ns, row, col, opts)
    end
  ]])
  open(SYNTAX, 2)
  -- From the first draw: a block that is not colored is a band with no label.
  eq(child.lua_get("_G.labels"), 0)
  eq(child.lua_get("_G.loads"), 1)
  eq(child.lua_get([[require("rubric.syntax").usable("python")]]), false)
  eq(parts(2), { band = full_band(0), hidden = { 0, 9 } })
  eq(colors(3), {})
  -- Not tried again on a redraw.
  local loads = child.lua_get("_G.loads")
  child.cmd("normal! 7G")
  child.cmd("normal! 2G")
  child.lua("vim.wait(200)")
  eq(child.lua_get("_G.loads"), loads)
  expect_no_errors()
  -- setup() tries the syntax again.
  child.lua([[
    vim.cmd = _G.cmd
    vim.api.nvim_buf_set_extmark = _G.set_extmark
  ]])
  setup({})
  wait_colors(3)
  eq(colors(3), { { 0, 3, "pythonStatement" }, { 4, 5, "pythonFunction" } })
  eq(parts(2).label, { col = 0, text = "python", hl = LABEL_HL })
  expect_no_errors()
end

T["syntax fallback"]["shows no label with :syntax off"] = function()
  child.cmd("syntax off")
  buffer(PYTHON)
  wait_marks()
  -- Neovim's tree-sitter highlighting, which 0.12 starts for Markdown, may turn syntax on again.
  child.cmd("syntax off")
  child.cmd("normal! 2G")
  child.cmd("normal! 1G")
  child.lua("vim.wait(200)")
  eq(child.lua_get([[require("rubric.syntax").available()]]), false)
  eq(parts(2), { band = full_band(0), hidden = { 0, 9 } })
  eq(colors(3), {})
  expect_no_errors()
end

T["syntax fallback"]["evaluates and caches nothing while the Syntax event is ignored"] = function()
  local spans = [[require("rubric.syntax").spans("python", { "def f():" }, 1, 1)]]
  for _, value in ipairs({ "all", "Syntax", "BufEnter,syntax", "ALL" }) do
    child.o.eventignore = value
    eq({ value, child.lua_get(spans) }, { value, vim.NIL })
  end
  eq(child.lua_get([[require("rubric.syntax").stats().evaluated]]), 0)
  child.o.eventignore = "BufEnter"
  eq(child.lua_get(spans .. "[1][1].hl"), "pythonStatement")
  -- What is cached is still given.
  child.o.eventignore = "all"
  eq(child.lua_get(spans .. "[1][1].hl"), "pythonStatement")
  eq(child.lua_get([[require("rubric.syntax").spans("python", { "x = 1" }, 1, 1)]]), vim.NIL)
  child.o.eventignore = ""
  eq(child.lua_get([[require("rubric.syntax").spans("python", { "x = 1" }, 1, 1)[1][1].hl]]), "pythonNumber")
  expect_no_errors()
end

T["syntax fallback"]["finds the syntax of a name whose syntax file has another name"] = function()
  eq(child.lua_get([[require("rubric.languages").syntax("tsx")]]), "typescriptreact")
  -- The default aliases, registered when a buffer is enabled.
  buffer({ "text" })
  local expected = { cs = "cs", sh = "sh", py = "python", rs = "rust", yml = "yaml", python = "python" }
  expected["c++"], expected["c#"], expected[".python"], expected[".py"] = "cpp", "cs", "python", "python"
  for name, syntax in pairs(expected) do
    eq({ name, child.lua_get([[require("rubric.languages").syntax(...)]], { name }) }, { name, syntax })
  end
  for _, name in ipairs({ "nolang", "a.python", "{=python}" }) do
    eq({ name, child.lua_get([[require("rubric.languages").syntax(...)]], { name }) }, { name, vim.NIL })
  end
  expect_no_errors()
end

T["syntax fallback"]["colors and labels blocks tagged c++, c# and {.python}"] = function()
  buffer({
    "text",
    "",
    "```c++",
    "class A;",
    "```",
    "",
    "```c#",
    "class A {}",
    "```",
    "",
    "```{.python}",
    "import os",
    "```",
  })
  child.cmd("normal! 2G")
  wait_colors(11)
  eq(colors(3)[1], { 0, 5, "cppStructure" })
  eq(#colors(7) > 0, true)
  eq(colors(11)[1], { 0, 6, "pythonInclude" })
  eq(parts(2).label, { col = 0, text = "c++", hl = LABEL_HL })
  eq(parts(6).label, { col = 0, text = "c#", hl = LABEL_HL })
  eq(parts(10).label, { col = 0, text = "python", hl = LABEL_HL })
  -- An alias of the user's own picks the syntax.
  setup({ code = { aliases = { ["c++"] = "python" } } })
  eq(child.lua_get([[require("rubric.languages").syntax("c++")]]), "python")
  expect_no_errors()
end

T["syntax fallback"]["colors and labels blocks tagged { .python } and {#id .python}"] = function()
  buffer({ "text", "", "```{ .python }", "import os", "```", "", "```{#id .python}", "import os", "```" })
  child.cmd("normal! 2G")
  wait_colors(7)
  for _, row in ipairs({ 2, 6 }) do
    eq(colors(row + 1)[1], { 0, 6, "pythonInclude" })
    eq(parts(row).label, { col = 0, text = "python", hl = LABEL_HL })
  end
  expect_no_errors()
end

T["syntax fallback"]["prefers the syntax file of the name to the one of a default alias"] = function()
  buffer({ "text" })
  -- The default aliases give these names the parser of another language (json, bash).
  eq(get_lang("jsonc"), "json")
  eq(get_lang("zsh"), "bash")
  for _, name in ipairs({ "jsonc", "zsh" }) do
    eq({ name, child.lua_get([[require("rubric.languages").syntax(...)]], { name }) }, { name, name })
  end
  -- A default alias written again in the config is still a default.
  setup({ code = { aliases = { jsonc = "json" } } })
  eq(child.lua_get([[require("rubric.languages").syntax("jsonc")]]), "jsonc")
  -- An alias of the user's own comes before the name.
  setup({ code = { aliases = { jsonc = "javascript" } } })
  eq(child.lua_get([[require("rubric.languages").syntax("jsonc")]]), "javascript")
  expect_no_errors()
end

T["syntax fallback"]["gives no syntax to a name that is only a file extension"] = function()
  buffer({ "text" })
  -- Neovim detects lifelines, st and modsim3 for files with these extensions.
  for _, name in ipairs({ "ll", "cls", "mod" }) do
    eq(child.lua_get(([[#vim.api.nvim_get_runtime_file("syntax/%s.*", false)]]):format(name)), 0)
    eq({ name, child.lua_get([[require("rubric.languages").syntax(...)]], { name }) }, { name, vim.NIL })
  end
  eq(child.lua_get([[require("rubric.languages").syntax("tsx")]]), "typescriptreact")
  expect_no_errors()
end

T["syntax fallback"]["keeps the scratch buffers and the colors when another buffer is enabled"] = function()
  open(SYNTAX, 2)
  local first = child.api.nvim_get_current_buf()
  local before = child.api.nvim_list_bufs()
  local evaluated = child.lua_get([[require("rubric.syntax").stats().evaluated]])
  eq(evaluated > 0, true)
  child.cmd("enew")
  local second = child.api.nvim_get_current_buf()
  buffer({ "text", "", "```lua", "local x = 1", "```" })
  wait_marks()
  -- The first buffer, drawn again.
  child.api.nvim_set_current_buf(first)
  child.cmd("normal! 7G")
  child.cmd("normal! 2G")
  child.lua("vim.wait(200)")
  eq(colors(3), { { 0, 3, "pythonStatement" }, { 4, 5, "pythonFunction" } })
  eq(child.lua_get([[require("rubric.syntax").stats().evaluated]]), evaluated)
  local after = vim.tbl_filter(function(buf)
    return buf ~= second
  end, child.api.nvim_list_bufs())
  eq(after, before)
  expect_no_errors()
end

-- The buffers that have the regex syntax of python: rubric's scratch buffer for it.
local function python_scratches()
  return child.lua([[
    return vim.tbl_filter(function(buf)
      return vim.b[buf].current_syntax == "python"
    end, vim.api.nvim_list_bufs())
  ]])
end

-- Draw a python block, then `:%bdelete`, which unloads the scratch buffer too. Gives that buffer.
local function delete_all(lines)
  buffer(lines)
  wait_colors(3)
  local scratches = python_scratches()
  eq(#scratches, 1)
  child.cmd("%bdelete!")
  eq(child.api.nvim_buf_is_loaded(scratches[1]), false)
  return scratches[1]
end

T["syntax fallback"]["colors the rows not drawn before :%bdelete"] = function()
  local lines = { "text", "", "```python" }
  for index = 1, 400 do
    lines[#lines + 1] = ("x = %d"):format(index)
  end
  lines[#lines + 1] = "```"
  local old = delete_all(lines)
  buffer(lines)
  wait_colors(3)
  child.cmd("normal! 350G")
  wait_colors(349)
  eq(colors(349), { { 4, 7, "pythonNumber" } })
  eq(child.api.nvim_buf_is_valid(old), false)
  eq(#python_scratches(), 1)
  expect_no_errors()
end

T["syntax fallback"]["leaves no modified buffer when another block is drawn after :%bdelete"] = function()
  local old = delete_all(PYTHON)
  buffer({ "text", "", "```python", "x = 1", "```" })
  wait_colors(3)
  eq(colors(3), { { 4, 5, "pythonNumber" } })
  eq(child.api.nvim_buf_is_valid(old), false)
  local scratches = python_scratches()
  eq(#scratches, 1)
  eq(child.api.nvim_get_option_value("buftype", { buf = scratches[1] }), "nofile")
  eq(child.api.nvim_get_option_value("modified", { buf = scratches[1] }), false)
  -- The Markdown buffer has the text set above: every other buffer is unmodified.
  child.bo.modified = false
  local modified = vim.tbl_filter(function(info)
    return info.changed == 1
  end, child.fn.getbufinfo())
  eq(modified, {})
  expect_no_errors()
end

T["syntax fallback"]["lets an alias override a syntax file that has the name"] = function()
  -- syntax/tf.vim is TinyFugue's.
  buffer({ "text", "", "```tf", 'resource "a" "b" {}', "```" })
  wait_marks()
  eq(child.lua_get([[require("rubric.languages").syntax("tf")]]), "tf")
  setup({ code = { aliases = { tf = "terraform" } } })
  eq(get_lang("tf"), "terraform")
  eq(child.lua_get([[require("rubric.languages").syntax("tf")]]), "terraform")
  helpers.wait(
    child,
    [[(function()
      local ns = vim.api.nvim_get_namespaces().rubric
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { 3, 0 }, { 3, -1 }, { details = true })) do
        if mark[4].hl_group == "hclBlockType" then
          return true
        end
      end
      return false
    end)()]]
  )
  eq(colors(3)[1], { 0, 8, "hclBlockType" })
  eq(parts(2).label, { col = 0, text = "tf", hl = LABEL_HL })
  expect_no_errors()
end

T["language icons"] = MiniTest.new_set()

-- Icon plugins in the child. `plugins.mini` and `plugins.devicons` are each: a table of the
-- plugin's icons, `{ <filetype> = { <icon>, <highlight group> } }`; "throws", for a plugin whose
-- lookup fails; or nil, for a plugin that is not installed: its module then fails to load,
-- whatever is installed on this machine. mini.icons is set up (the `MiniIcons` global, which its
-- `setup()` defines) unless `plugins.mini_set_up` is false. The lookups are recorded in
-- `_G.icon_lookups`, the failed loads of a module that is not installed in `_G.icon_load_failures`.
local function icon_plugins(plugins)
  child.lua(
    [[
      local plugins = ...
      _G.icon_lookups = {}
      _G.icon_load_failures = 0
      _G.MiniIcons = plugins.mini ~= nil and plugins.mini_set_up ~= false and {} or nil
      local function find(plugin, icons, filetype)
        table.insert(_G.icon_lookups, plugin .. ":" .. filetype)
        if icons == "throws" then
          error("the icon plugin failed")
        end
        return icons[filetype]
      end
      local function preload(name, icons, module)
        package.preload[name] = function()
          if icons == nil then
            _G.icon_load_failures = _G.icon_load_failures + 1
            -- As for a module no loader is found for: nothing is left of the attempt, where a
            -- loader that fails leaves a mark that makes the next require() fail without it.
            package.loaded[name] = nil
            error("module '" .. name .. "' not found")
          end
          return module
        end
      end
      preload("mini.icons", plugins.mini, {
        -- As MiniIcons.get(): the icon, its highlight group, and whether it is the default one.
        get = function(category, name)
          assert(category == "filetype")
          local found = find("mini", plugins.mini, name)
          if found then
            return found[1], found[2], false
          end
          return "?", "MiniIconsGrey", true
        end,
      })
      preload("nvim-web-devicons", plugins.devicons, {
        -- As get_icon_by_filetype(): the icon and its highlight group, or nothing.
        get_icon_by_filetype = function(filetype, opts)
          local found = find("devicons", plugins.devicons, filetype)
          if found then
            return found[1], found[2]
          end
          if not opts or opts.default ~= false then
            return "?", "DevIconDefault"
          end
          return nil
        end,
      })
    ]],
    { plugins }
  )
end

local MINI = { lua = { "M", "MiniIconsAzure" } }
local DEVICONS = { lua = { "D", "DevIconLua" } }

-- The chunks of the label on `row`.
local function label_chunks(row)
  return child.lua(
    [[
      local row = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })) do
        if mark[4].virt_text and mark[4].right_gravity == false then
          return mark[4].virt_text
        end
      end
      return {}
    ]],
    { row }
  )
end

local NAME_ONLY = { { "lua", LABEL_HL } }

T["language icons"]["come from mini.icons with the nerd preset"] = function()
  icon_plugins({ mini = MINI })
  setup({ preset = "nerd" })
  open(CODE, 2)
  -- The icon in the plugin's color, on the band; the language as without an icon.
  eq(label_chunks(2), { { "M ", { "RubricCode", "MiniIconsAzure" } }, { "lua", LABEL_HL } })
  eq(label_chunks(7), { { "M ", { "RubricCode", "MiniIconsAzure" } }, { "lua", LABEL_HL } })
  -- The fence is hidden as without an icon, and the other rows have no label.
  eq(parts(2).hidden, { 0, 6 })
  eq(label_chunks(3), {})
  eq(label_chunks(5), {})
  expect_no_errors()
  -- On the screen: the icon, a space and the language, in place of the fence.
  local rows = vim.split(helpers.screen_text(child), "\n")
  eq({ vim.trim(rows[3]), vim.trim(rows[4]) }, { "M lua", "local x = 1" })
end

T["language icons"]["come from nvim-web-devicons without mini.icons"] = function()
  icon_plugins({ devicons = DEVICONS })
  setup({ preset = "nerd" })
  open(CODE, 2)
  eq(label_chunks(2), { { "D ", { "RubricCode", "DevIconLua" } }, { "lua", LABEL_HL } })
  expect_no_errors()
end

T["language icons"]["are left out, with no error, when no icon plugin is installed"] = function()
  icon_plugins({})
  setup({ preset = "nerd" })
  open(CODE, 2)
  eq(parts(2), {
    band = full_band(0),
    hidden = { 0, 6 },
    label = { col = 0, text = "lua", hl = LABEL_HL },
  })
  eq(label_chunks(2), NAME_ONLY)
  eq(child.lua_get("_G.icon_lookups"), {})
  expect_no_errors()
end

T["language icons"]["come from mini.icons when both plugins are installed"] = function()
  icon_plugins({ mini = MINI, devicons = DEVICONS })
  setup({ preset = "nerd" })
  buffer({ "text", "", "```lua", "local x = 1", "```", "", "```vim", "let x = 1", "```" })
  child.cmd("normal! 2G")
  eq(label_chunks(2), { { "M ", { "RubricCode", "MiniIconsAzure" } }, { "lua", LABEL_HL } })
  -- nvim-web-devicons is not asked, also for a language mini.icons has no icon for.
  eq(label_chunks(6), { { "vim", LABEL_HL } })
  for _, lookup in ipairs(child.lua_get("_G.icon_lookups")) do
    eq(vim.startswith(lookup, "mini:"), true)
  end
end

T["language icons"]["come from nvim-web-devicons when mini.icons is not set up"] = function()
  icon_plugins({ mini = MINI, mini_set_up = false, devicons = DEVICONS })
  setup({ preset = "nerd" })
  open(CODE, 2)
  eq(label_chunks(2), { { "D ", { "RubricCode", "DevIconLua" } }, { "lua", LABEL_HL } })
  eq(child.lua_get("_G.icon_lookups[1]"), "devicons:lua")
  expect_no_errors()
end

T["language icons"]["are left out when mini.icons is not set up and it is the only plugin"] = function()
  icon_plugins({ mini = MINI, mini_set_up = false })
  setup({ preset = "nerd" })
  open(CODE, 2)
  eq(label_chunks(2), NAME_ONLY)
  eq(child.lua_get("_G.icon_lookups"), {})
  -- Its setup() running later is seen at the next drawing.
  child.lua("_G.MiniIcons = {}")
  setup({ preset = "nerd" })
  eq(label_chunks(2), { { "M ", { "RubricCode", "MiniIconsAzure" } }, { "lua", LABEL_HL } })
  expect_no_errors()
end

T["language icons"]["are shown once a plugin reaches the runtimepath after the first drawing"] = function()
  icon_plugins({})
  setup({ preset = "nerd" })
  open(CODE, 2)
  eq(label_chunks(2), NAME_ONLY)
  -- As a plugin manager that adds the plugin later does.
  icon_plugins({ devicons = DEVICONS })
  child.lua([[vim.opt.runtimepath:append(vim.fn.tempname())]])
  setup({ preset = "nerd" })
  eq(label_chunks(2), { { "D ", { "RubricCode", "DevIconLua" } }, { "lua", LABEL_HL } })
  expect_no_errors()
end

T["language icons"]["are shown once a plugin is loaded, with the runtimepath unchanged"] = function()
  icon_plugins({})
  setup({ preset = "nerd" })
  open(CODE, 2)
  eq(label_chunks(2), NAME_ONLY)
  icon_plugins({ devicons = DEVICONS })
  child.lua([[require("nvim-web-devicons")]])
  setup({ preset = "nerd" })
  eq(label_chunks(2), { { "D ", { "RubricCode", "DevIconLua" } }, { "lua", LABEL_HL } })
  expect_no_errors()
end

T["language icons"]["do not look for a plugin again while the runtimepath is unchanged"] = function()
  icon_plugins({})
  setup({ preset = "nerd" })
  open(CODE, 2)
  eq(label_chunks(2), NAME_ONLY)
  -- One attempt for each plugin, at the first drawing.
  eq(child.lua_get("_G.icon_load_failures"), 2)
  setup({ preset = "nerd" })
  child.cmd("normal! 4G")
  child.cmd("redraw")
  child.cmd("normal! 2G")
  child.cmd("redraw")
  eq(label_chunks(2), NAME_ONLY)
  eq(child.lua_get("_G.icon_load_failures"), 2)
  -- And one more for each when the runtimepath changed.
  child.lua([[vim.opt.runtimepath:append(vim.fn.tempname())]])
  setup({ preset = "nerd" })
  eq(label_chunks(2), NAME_ONLY)
  eq(child.lua_get("_G.icon_load_failures"), 4)
  expect_no_errors()
end

T["language icons"]["are left out for a language the plugin has no icon of its own for"] = function()
  for _, plugins in ipairs({ { mini = {} }, { devicons = {} } }) do
    child.setup()
    icon_plugins(plugins)
    setup({ preset = "nerd" })
    open(CODE, 2)
    -- Not the plugin's default icon: that one says nothing about the language.
    eq(label_chunks(2), NAME_ONLY)
    MiniTest.expect.no_equality(child.lua_get("_G.icon_lookups"), {})
    expect_no_errors()
  end
end

T["language icons"]["are left out, with no error, when the plugin fails"] = function()
  for _, plugins in ipairs({ { mini = "throws" }, { devicons = "throws" } }) do
    child.setup()
    icon_plugins(plugins)
    setup({ preset = "nerd" })
    open(CODE, 2)
    eq(label_chunks(2), NAME_ONLY)
    eq(parts(3), { band = full_band(0) })
    MiniTest.expect.no_equality(child.lua_get("_G.icon_lookups"), {})
    expect_no_errors()
  end
end

T["language icons"]["are left out when the plugin gives something that is no icon"] = function()
  icon_plugins({ mini = { lua = { "", "MiniIconsAzure" } } })
  setup({ preset = "nerd" })
  open(CODE, 2)
  eq(label_chunks(2), NAME_ONLY)
  expect_no_errors()
end

T["language icons"]["are shown without a highlight group of their own when the plugin gives none"] = function()
  icon_plugins({ devicons = { lua = { "D" } } })
  setup({ preset = "nerd" })
  open(CODE, 2)
  eq(label_chunks(2), { { "D ", "RubricCode" }, { "lua", LABEL_HL } })
  expect_no_errors()
end

T["language icons"]["are off with the unicode preset"] = function()
  icon_plugins({ mini = MINI, devicons = DEVICONS })
  open(CODE, 2)
  eq(label_chunks(2), NAME_ONLY)
  setup({ preset = "unicode" })
  eq(label_chunks(2), NAME_ONLY)
  -- The icon plugin is not even looked for.
  eq(child.lua_get("_G.icon_lookups"), {})
  eq(child.lua_get([[package.loaded["mini.icons"] == nil and package.loaded["nvim-web-devicons"] == nil]]), true)
end

T["language icons"]["follow code.label_icon over the preset"] = function()
  icon_plugins({ mini = MINI })
  setup({ code = { label_icon = true } })
  open(CODE, 2)
  eq(label_chunks(2), { { "M ", { "RubricCode", "MiniIconsAzure" } }, { "lua", LABEL_HL } })
  setup({ preset = "nerd", code = { label_icon = false } })
  eq(label_chunks(2), NAME_ONLY)
end

T["language icons"]["are left out with the label, with label = false"] = function()
  icon_plugins({ mini = MINI })
  setup({ preset = "nerd", code = { label = false } })
  open(CODE, 2)
  eq(parts(2), { band = full_band(0), hidden = { 0, 6 } })
  eq(label_chunks(2), {})
end

T["language icons"]["are not shown on the cursor line, which shows the fence"] = function()
  icon_plugins({ mini = MINI })
  setup({ preset = "nerd" })
  open(CODE, 3)
  eq(label_chunks(2), {})
  eq(parts(2), { band = full_band(0) })
end

T["language icons"]["are looked up by the name as written, the parser and its filetypes"] = function()
  -- `viml` is an alias of the parser `vim`; `mylua` has an icon under its own name only.
  icon_plugins({ mini = { vim = { "V", "MiniIconsGreen" }, mylua = { "U", "MiniIconsBlue" } } })
  setup({ preset = "nerd", code = { aliases = { mylua = "lua" } } })
  buffer({ "text", "", "```VimL", "let x = 1", "```", "", "```MyLua", "local x = 1", "```" })
  child.cmd("normal! 2G")
  eq(label_chunks(2), { { "V ", { "RubricCode", "MiniIconsGreen" } }, { "VimL", LABEL_HL } })
  eq(label_chunks(6), { { "U ", { "RubricCode", "MiniIconsBlue" } }, { "MyLua", LABEL_HL } })
  -- The name as written is asked first, in lower case, then the parser's name.
  eq(vim.list_slice(child.lua_get("_G.icon_lookups"), 1, 2), { "mini:viml", "mini:vim" })
end

T["language icons"]["are the ones of the name as written over the ones of its parser"] = function()
  -- `zsh` and `py` are aliases of the parsers `bash` and `python`.
  icon_plugins({
    mini = {
      zsh = { "Z", "MiniIconsGreen" },
      bash = { "B", "MiniIconsGrey" },
      python = { "P", "MiniIconsYellow" },
    },
  })
  -- The parsers need not be installed for a label: a name the language registry knows is enough.
  child.lua([[
    local resolve = require("rubric.languages").resolve
    require("rubric.languages").resolve = function(name)
      return ({ zsh = "bash", py = "python" })[name] or resolve(name)
    end
  ]])
  setup({ preset = "nerd" })
  buffer({ "text", "", "```zsh", "echo", "```", "", "```py", "x = 1", "```" })
  child.cmd("normal! 2G")
  eq(label_chunks(2), { { "Z ", { "RubricCode", "MiniIconsGreen" } }, { "zsh", LABEL_HL } })
  -- A name with no icon of its own gets the one of its parser.
  eq(label_chunks(6), { { "P ", { "RubricCode", "MiniIconsYellow" } }, { "py", LABEL_HL } })
  expect_no_errors()
end

T["language icons"]["come from mini.icons once it is set up after nvim-web-devicons was found"] = function()
  icon_plugins({ mini = MINI, mini_set_up = false, devicons = DEVICONS })
  setup({ preset = "nerd" })
  open(CODE, 2)
  eq(label_chunks(2), { { "D ", { "RubricCode", "DevIconLua" } }, { "lua", LABEL_HL } })
  -- The global alone is not enough: with the module not loaded, it is not required again.
  child.lua([[
    package.loaded["mini.icons"] = nil
    _G.MiniIcons = {}
  ]])
  setup({ preset = "nerd" })
  eq(label_chunks(2), { { "D ", { "RubricCode", "DevIconLua" } }, { "lua", LABEL_HL } })
  eq(child.lua_get([[package.loaded["mini.icons"] == nil]]), true)
  -- As its setup() does: the module is loaded and the global defined.
  child.lua([[require("mini.icons")]])
  setup({ preset = "nerd" })
  eq(label_chunks(2), { { "M ", { "RubricCode", "MiniIconsAzure" } }, { "lua", LABEL_HL } })
  -- mini.icons, once found, stays.
  child.lua([[_G.MiniIcons = nil]])
  setup({ preset = "nerd" })
  eq(label_chunks(2), { { "M ", { "RubricCode", "MiniIconsAzure" } }, { "lua", LABEL_HL } })
  expect_no_errors()
end

T["language icons"]["count in the width of a block"] = function()
  -- An icon of two cells: the label takes 2 + 1 + 3 columns, and is the longest row.
  icon_plugins({ mini = { lua = { "月", "MiniIconsAzure" } } })
  setup({ preset = "nerd", code = { width = "block" } })
  buffer({ "", "```lua", "x", "```" })
  local function band(end_col)
    return { col = 0, hl = "RubricCode", priority = 90, to_edge = false, end_col = end_col }
  end
  local function pad(col, count)
    return { col = col, chunks = { { (" "):rep(count), "RubricCode" } } }
  end
  eq(label_chunks(1), { { "月 ", { "RubricCode", "MiniIconsAzure" } }, { "lua", LABEL_HL } })
  -- The fence row is as wide as the block: no padding. The other rows are padded to it.
  eq(parts(1).padding, nil)
  eq(parts(2), { band = band(1), padding = pad(1, 5) })
  eq(parts(3), { band = band(3), hidden = { 0, 3 }, padding = pad(3, 6) })
  -- Without the icon the block is three columns narrower.
  setup({ preset = "nerd", code = { width = "block", label_icon = false } })
  eq(parts(2), { band = band(1), padding = pad(1, 2) })
end

T["language icons"]["leave a fence row on one screen line in a window that wraps"] = function()
  icon_plugins({ mini = MINI })
  setup({ preset = "nerd", code = { width = "block" } })
  child.o.columns = 20
  child.o.wrap = true
  buffer({ "", "```lua", ("x"):rep(30), "```", "end" })
  -- The label and its padding fill the window's width and no more: the next row follows.
  local rows = vim.split(helpers.screen_text(child), "\n")
  eq(vim.trim(rows[2]), "M lua")
  eq(rows[3], ("x"):rep(20))
end

T["language icons"]["are shown for a block colored by the regex syntax fallback"] = function()
  -- `python` has a Vim syntax file and no parser: the icon is looked up by the name as written.
  icon_plugins({ mini = { python = { "P", "MiniIconsYellow" } } })
  setup({ code = { label_icon = true } })
  buffer({ "text", "", "```python", "def f():", "```", "", "```py", "x = 1", "```" })
  child.cmd("normal! 2G")
  wait_colors(3)
  eq(child.lua_get([[require("rubric.languages").resolve("python")]]), vim.NIL)
  eq(label_chunks(2), { { "P ", { "RubricCode", "MiniIconsYellow" } }, { "python", LABEL_HL } })
  eq(colors(3)[1], { 0, 3, "pythonStatement" })
  -- A name with no icon of its own gets the one of its syntax.
  eq(label_chunks(6), { { "P ", { "RubricCode", "MiniIconsYellow" } }, { "py", LABEL_HL } })
  eq(vim.list_slice(child.lua_get("_G.icon_lookups"), 1, 1), { "mini:python" })
  expect_no_errors()
end

return T
