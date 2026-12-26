-- Table auto-align: on leaving insert mode, :Rubric table align and the `tables.auto_align`
-- option (lua/rubric/align.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

-- A table that is not aligned, and the same table aligned.
local RAW = { "| a | bbb |", "|:-|-:|", "| cccc | d |" }
local ALIGNED = { "| a    | bbb |", "|:-----|----:|", "| cccc |   d |" }

local function setup(opts)
  child.lua([[require("rubric").setup(...)]], { opts })
end

-- A new buffer with `lines` and the filetype `filetype` (default: markdown, which rubric renders).
local function open(lines, filetype)
  child.cmd("enew")
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  child.bo.filetype = filetype or "markdown"
end

local function lines()
  return child.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function cursor()
  return child.api.nvim_win_get_cursor(0)
end

local function mode()
  return child.api.nvim_get_mode().mode
end

local function changedtick()
  return child.api.nvim_buf_get_changedtick(0)
end

-- The number of the undo state the buffer is in: every undo step adds one.
local function undo_seq()
  return child.fn.undotree().seq_cur
end

local function topline()
  return child.fn.winsaveview().topline
end

local function error_note(msg)
  return { { msg = "[rubric] " .. msg, level = vim.log.levels.ERROR } }
end

-- The columns of the separators of `line`, every `|` that is not escaped, by the width of the text
-- alone: strdisplaywidth() goes by the window it is called in.
local function pipe_columns(line)
  local columns = {}
  local from = 1
  while true do
    local at = line:find("|", from, true)
    if not at then
      return columns
    end
    if line:sub(at - 1, at - 1) ~= "\\" then
      columns[#columns + 1] = vim.api.nvim_strwidth(line:sub(1, at - 1))
    end
    from = at + 1
  end
end

-- Expect the rows of a table to line up: each has a `|` at every screen column the delimiter row
-- (the second of `rows`) has one. A row may have more: a `|` that is text of a cell.
local function expect_lined_up(rows)
  local wanted = pipe_columns(rows[2])
  for _, row in ipairs(rows) do
    local has = {}
    for _, column in ipairs(pipe_columns(row)) do
      has[column] = true
    end
    for _, column in ipairs(wanted) do
      if not has[column] then
        error(("no separator at screen column %d of %q (delimiter row %q)"):format(column, row, rows[2]), 2)
      end
    end
  end
end

-- Align every table of the buffer, then expect that aligning again changes nothing.
local function align_all()
  child.cmd("%Rubric table align")
  local tick = changedtick()
  local aligned = lines()
  child.cmd("%Rubric table align")
  eq(lines(), aligned)
  eq(changedtick(), tick)
end

T["leaving insert mode"] = MiniTest.new_set()

T["leaving insert mode"]["aligns the table the cursor is in"] = function()
  open(RAW)
  child.api.nvim_win_set_cursor(0, { 3, 3 })
  child.type_keys("a", "XX", "<Esc>")
  eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| ccXXcc |   d |" })
  eq(mode(), "n")
  eq(helpers.notifications(child), {})
end

T["leaving insert mode"]["aligns when nothing was typed"] = function()
  open(RAW)
  child.type_keys("i", "<Esc>")
  eq(lines(), ALIGNED)
end

T["leaving insert mode"]["leaves an aligned table as it is, with no undo entry"] = function()
  open(ALIGNED)
  child.api.nvim_win_set_cursor(0, { 3, 3 })
  local tick, seq = changedtick(), undo_seq()
  child.type_keys("i", "<Esc>")
  eq(lines(), ALIGNED)
  eq(changedtick(), tick)
  eq(undo_seq(), seq)
  -- Typing that keeps the table aligned is one undo step: the typing.
  child.api.nvim_win_set_cursor(0, { 3, 4 })
  child.type_keys("R", "z", "<Esc>")
  eq(lines()[3], "| cczc |   d |")
  eq(undo_seq(), seq + 1)
  child.type_keys("u")
  eq(lines(), ALIGNED)
  eq(helpers.notifications(child), {})
end

T["leaving insert mode"]["does not align on <C-o>, only once Normal mode is reached"] = function()
  open(RAW)
  child.api.nvim_win_set_cursor(0, { 3, 3 })
  child.type_keys("a", "XX", "<C-o>0")
  eq(mode(), "i")
  eq(lines(), { "| a | bbb |", "|:-|-:|", "| ccXXcc | d |" })
  child.type_keys("<Esc>")
  eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| ccXXcc |   d |" })
end

T["leaving insert mode"]["aligns after Replace mode"] = function()
  open(RAW)
  child.api.nvim_win_set_cursor(0, { 3, 2 })
  -- Typed over the separator: the row has one cell less.
  child.type_keys("R", "XXXXXX", "<Esc>")
  eq(lines(), { "| a        | bbb |", "|:---------|----:|", "| XXXXXX d |     |" })
  -- Virtual Replace mode too.
  child.api.nvim_win_set_cursor(0, { 1, 2 })
  child.type_keys("gR", "yyyyyyyyy", "<Esc>")
  eq(lines(), { "| yyyyyyyyy | bbb |", "|:----------|----:|", "| XXXXXX d  |     |" })
  eq(helpers.notifications(child), {})
end

T["leaving insert mode"]["aligns after an insert from Visual block mode, on every line of the block"] = function()
  open({ "| a | bbb |", "|:-|-:|", "| cccc | d |", "| e | f |" })
  child.api.nvim_win_set_cursor(0, { 3, 2 })
  child.type_keys("<C-v>", "j", "I", "XX", "<Esc>")
  -- That alignment waits for Neovim to repeat the insert on the other lines of the block.
  helpers.wait(child, [[vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] ~= "| a | bbb |"]])
  eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| XXcccc |   d |", "| XXe    |   f |" })
  -- Its own undo step here too.
  child.type_keys("u")
  eq(lines(), { "| a | bbb |", "|:-|-:|", "| XXcccc | d |", "| XXe | f |" })
  eq(helpers.notifications(child), {})
end

T["leaving insert mode"]["aligns the table of a Visual block insert when the cursor has left it"] = function()
  open({ "| a | b |", "|-|-|", "| c | d |", "| e | f |", "", "text" })
  -- Typed ahead, as a macro does: the cursor is on the last line before the alignment is made.
  child.api.nvim_input("3G0l<C-v>jIXX<Esc>6G")
  helpers.wait(child, [[vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] ~= "| a | b |"]])
  eq(lines(), { "| a    | b |", "|------|---|", "| XX c | d |", "| XX e | f |", "", "text" })
  -- `6G` keeps the column: the alignment did not move the cursor.
  eq(cursor(), { 6, 1 })
  eq(helpers.notifications(child), {})
end

T["leaving insert mode"]["aligns when a <C-o> command ends the insert"] = function()
  open(RAW)
  child.type_keys("A", " ", "<C-o>:stopinsert<CR>")
  eq(mode(), "n")
  eq(lines(), ALIGNED)
  -- From Replace and Virtual Replace mode too.
  for _, key in ipairs({ "R", "gR" }) do
    open(RAW)
    child.api.nvim_win_set_cursor(0, { 3, 2 })
    child.type_keys(key, "x", "<C-o>:stopinsert<CR>")
    eq({ key, mode(), lines() }, { key, "n", { "| a    | bbb |", "|:-----|----:|", "| xccc |   d |" } })
  end
  -- An insert from Visual block mode ended that way is not remembered as one for the next insert.
  open({ "| a | bbb |", "|:-|-:|", "| cccc | d |", "| e | f |" })
  child.api.nvim_win_set_cursor(0, { 3, 2 })
  child.type_keys("<C-v>", "j", "I", "XX", "<C-o>:stopinsert<CR>")
  helpers.wait(child, [[vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] ~= "| a | bbb |"]])
  eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| XXcccc |   d |", "| XXe    |   f |" })
  child.api.nvim_win_set_cursor(0, { 4, 4 })
  child.type_keys("a", "YY", "<Esc>")
  eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| XXcccc |   d |", "| XXeYY  |   f |" })
  eq(helpers.notifications(child), {})
end

-- Each case: what an insert-mode mapping of <F2> runs. `:normal` goes to Normal mode and back
-- while the insert goes on.
local NORMAL_MAPPINGS = {
  ["a <Cmd> mapping"] = [[vim.keymap.set("i", "<F2>", "<Cmd>normal! l<CR>")]],
  ["a Lua mapping"] = [[vim.keymap.set("i", "<F2>", function() vim.cmd("normal! l") end)]],
}

for name, mapping in pairs(NORMAL_MAPPINGS) do
  T["leaving insert mode"]["does not align while " .. name .. " runs :normal"] = function()
    open(RAW)
    child.lua(mapping)
    child.api.nvim_win_set_cursor(0, { 3, 3 })
    local seq = undo_seq()
    child.type_keys("a", "X", "<F2>", "Y")
    eq(mode(), "i")
    local typed = { "| a | bbb |", "|:-|-:|", "| ccXcYc | d |" }
    eq(lines(), typed)
    child.type_keys("<Esc>")
    eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| ccXcYc |   d |" })
    -- What was typed is one undo step, the alignment another.
    eq(undo_seq(), seq + 2)
    child.type_keys("u")
    eq(lines(), typed)
    child.type_keys("u")
    eq(lines(), RAW)
    eq(helpers.notifications(child), {})
  end
end

T["leaving insert mode"]["does not align when a <C-o> command inserts and the insert goes on"] = function()
  open(RAW)
  child.api.nvim_win_set_cursor(0, { 3, 3 })
  child.type_keys("a", "X", "<C-o>:normal! ix<CR>", "Y")
  eq(mode(), "i")
  local typed = lines()
  eq({ typed[1], typed[2] }, { "| a | bbb |", "|:-|-:|" })
  eq(typed[3]:find("X", 1, true) ~= nil and typed[3]:find("x", 1, true) ~= nil, true)
  -- Nor once the command is over: the insert is not.
  child.lua("vim.wait(50)")
  eq(lines(), typed)
  child.type_keys("<Esc>")
  eq(vim.list_slice(lines(), 1, 2), { "| a       | bbb |", "|:--------|----:|" })
  child.type_keys("u")
  eq(lines(), typed)
  eq(helpers.notifications(child), {})
end

T["leaving insert mode"]["aligns before the rest of a mapping that starts with <Esc>"] = function()
  open(RAW)
  child.lua([[vim.keymap.set("i", "<F2>", "<Esc>:let g:seen = getline(1)<CR>")]])
  child.type_keys("i", "<F2>")
  eq(child.g.seen, ALIGNED[1])
  eq(lines(), ALIGNED)
end

T["leaving insert mode"]["leaves the tables the cursor is not in"] = function()
  local text = { "| a | bbb |", "|-|-|", "", "text", "", "| c |", "|-|", "| ddd |" }
  open(text)
  child.api.nvim_win_set_cursor(0, { 4, 0 })
  child.type_keys("A", " more", "<Esc>")
  text[4] = "text more"
  eq(lines(), text)
  child.api.nvim_win_set_cursor(0, { 8, 3 })
  child.type_keys("i", "<Esc>")
  eq(lines(), { "| a | bbb |", "|-|-|", "", "text more", "", "| c   |", "|-----|", "| ddd |" })
end

T["leaving insert mode"]["does nothing in a buffer rubric does not render"] = function()
  open(RAW, "text")
  child.type_keys("i", "<Esc>")
  eq(lines(), RAW)
  -- Nor after :Rubric disable.
  open(RAW)
  child.cmd("Rubric disable")
  child.type_keys("i", "<Esc>")
  eq(lines(), RAW)
  child.cmd("Rubric enable")
  child.type_keys("i", "<Esc>")
  eq(lines(), ALIGNED)
end

T["leaving insert mode"]["is silent on a broken table and in a buffer that is not modifiable"] = function()
  local broken = { "| e || f |", "|---|---|---|", "| ffff |" }
  open(broken)
  child.api.nvim_win_set_cursor(0, { 1, 2 })
  child.type_keys("i", "<Esc>")
  eq(lines(), broken)
  -- Neovim refuses to insert in such a buffer, so the mode is not left: ask as the event does.
  -- A write that is tried fails, which goes to the log: a fresh one stays empty.
  local log = child.lua([[
    vim.env.XDG_STATE_HOME = vim.fs.joinpath(vim.fn.tempname(), "state")
    package.loaded["rubric.log"] = nil
    return require("rubric.log").path()
  ]])
  open(RAW)
  child.bo.modifiable = false
  child.lua([[require("rubric.align").on_insert_leave(vim.api.nvim_get_current_buf())]])
  eq(lines(), RAW)
  eq(child.v.errmsg, "")
  eq(helpers.notifications(child), {})
  eq(child.lua_get("vim.uv.fs_stat(...) ~= nil and vim.fn.readfile(...) or {}", { log }), {})
end

T[":Rubric table align"] = MiniTest.new_set()

T[":Rubric table align"]["aligns the table under the cursor only"] = function()
  open({ "| a | bbb |", "|-|-|", "", "| c |", "|-|", "| ddd |" })
  child.api.nvim_win_set_cursor(0, { 6, 0 })
  child.cmd("Rubric table align")
  eq(lines(), { "| a | bbb |", "|-|-|", "", "| c   |", "|-----|", "| ddd |" })
  -- From any row of the table: here the delimiter row.
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.cmd("Rubric table align")
  eq(lines(), { "| a | bbb |", "|---|-----|", "", "| c   |", "|-----|", "| ddd |" })
  eq(helpers.notifications(child), {})
end

T[":Rubric table align"]["aligns every table that has a row in the range"] = function()
  local text = { "| a | bbb |", "|-|-|", "", "| c |", "|-|", "| ddd |", "", "| e |", "|-|", "| fff |" }
  local first = { "| a | bbb |", "|---|-----|" }
  local second = { "| c   |", "|-----|", "| ddd |" }
  local third = { "| e   |", "|-----|", "| fff |" }
  open(text)
  child.cmd("%Rubric table align")
  eq(lines(), vim.iter({ first, "", second, "", third }):flatten():totable())
  -- A part of a table in the range is enough: the last row of the first, the header of the second.
  open(text)
  child.cmd("2,4Rubric table align")
  eq(lines(), vim.iter({ first, "", second, "", vim.list_slice(text, 8) }):flatten():totable())
  eq(helpers.notifications(child), {})
end

T[":Rubric table align"]["reports that there is no table"] = function()
  open({ "text | with a pipe", "", "| a |", "|-|" })
  child.cmd("Rubric table align")
  eq(helpers.notifications(child), error_note("no table to align"))
  eq(lines(), { "text | with a pipe", "", "| a |", "|-|" })
  child.cmd("1,2Rubric table align")
  eq(#helpers.notifications(child), 2)
end

T[":Rubric table align"]["leaves a broken table alone"] = function()
  -- An empty cell without a space between two others in the header: tree-sitter does not read it.
  local broken = { "| e || f |", "|---|---|---|", "| ffff |" }
  open(broken)
  child.cmd("%Rubric table align")
  eq(lines(), broken)
  eq(helpers.notifications(child), error_note("no table to align"))
  -- A table next to it is aligned.
  open({ "| a |", "|-|", "| bbb |", "", "| e || f |", "|---|---|---|", "| ffff |" })
  child.cmd("%Rubric table align")
  eq(lines(), { "| a   |", "|-----|", "| bbb |", "", "| e || f |", "|---|---|---|", "| ffff |" })
  eq(#helpers.notifications(child), 1)
end

T[":Rubric table align"]["aligns tables with rows tree-sitter cannot read"] = function()
  local cases = {
    -- A row of empty cells after the first body row.
    {
      { "| a | b |", "|-|-|", "| 1 | 22 |", "| | |", "| 3 | 4 |" },
      {
        "| a | b  |",
        "|---|----|",
        "| 1 | 22 |",
        "|   |    |",
        "| 3 | 4  |",
      },
    },
    -- A body row of dashes.
    {
      { "> | a | b |", "> |-|-|", "> | 1 | 22 |", "> |-|-|" },
      {
        "> | a | b  |",
        "> |---|----|",
        "> | 1 | 22 |",
        "> | - | -  |",
      },
    },
    -- An empty cell without a space.
    {
      { "|| b |", "|-|-|", "| 1 ||", "| x || z |" },
      {
        "|   | b |   |",
        "|---|---|---|",
        "| 1 |   |   |",
        "| x |   | z |",
      },
    },
  }
  for _, case in ipairs(cases) do
    for _, filetype in ipairs({ "markdown", "text" }) do
      open(case[1], filetype)
      align_all()
      eq(lines(), case[2])
    end
    open(case[1])
    child.api.nvim_win_set_cursor(0, { 3, 5 })
    child.type_keys("i", "<Esc>")
    eq(lines(), case[2])
  end
  eq(helpers.notifications(child), {})
end

T[":Rubric table align"]["writes nothing into text that only looks like such rows"] = function()
  local texts = {
    -- A delimiter row that is none.
    { "| a | b |", "|---|---||", "| 1 | 2 |" },
    { "| a | b |", "|---||---|", "| 1 | 2 |" },
    -- Code with two pipes.
    { "| op | m |", "|---|---|", "| `a || b` | or |" },
  }
  for _, text in ipairs(texts) do
    open(text)
    child.cmd("%Rubric table align")
    eq(lines(), text)
  end
  eq(#helpers.notifications(child), #texts)
  -- A row of dashes with another number of cells than the line above it starts no table.
  open({ "a | b", "|---|", "| c | d |", "|---|---|", "| 1 | 22 |" })
  align_all()
  eq(lines(), { "a | b", "|---|", "| c | d  |", "|---|----|", "| 1 | 22 |" })
end

T[":Rubric table align"]["reads a line with a NUL byte as one line"] = function()
  open({ "a\0b", "", "| a |", "|-|", "| bb |", "| |" }, "text")
  align_all()
  eq(lines(), { "a\0b", "", "| a  |", "|----|", "| bb |", "|    |" })
end

T[":Rubric table align"]["writes nothing when the table is aligned"] = function()
  open(ALIGNED)
  local tick, seq = changedtick(), undo_seq()
  child.cmd("Rubric table align")
  eq(lines(), ALIGNED)
  eq(changedtick(), tick)
  eq(undo_seq(), seq)
  eq(helpers.notifications(child), {})
end

T[":Rubric table align"]["needs an action"] = function()
  open(RAW)
  local usage = error_note("usage: :Rubric table align|next|prev")[1]
  child.cmd("Rubric table")
  child.cmd("Rubric table foo")
  child.cmd("Rubric table align now")
  eq(helpers.notifications(child), { usage, usage, usage })
  eq(lines(), RAW)
end

T[":Rubric table align"]["is completed"] = function()
  eq(child.fn.getcompletion("Rubric t", "cmdline"), { "table", "toggle" })
  eq(child.fn.getcompletion("Rubric table ", "cmdline"), { "align", "next", "prev" })
  eq(child.fn.getcompletion("Rubric table a", "cmdline"), { "align" })
  eq(child.fn.getcompletion("Rubric table x", "cmdline"), {})
  eq(child.fn.getcompletion("Rubric table align ", "cmdline"), {})
  eq(child.fn.getcompletion("%Rubric table ", "cmdline"), { "align", "next", "prev" })
end

T[":Rubric table align"]["works in a buffer rubric does not render"] = function()
  open(RAW, "text")
  eq(child.lua_get("require('rubric.attach').is_enabled(0)"), false)
  child.cmd("Rubric table align")
  eq(lines(), ALIGNED)
  -- The text of the buffer is read, not a tree of an earlier text.
  child.api.nvim_buf_set_lines(0, 2, 3, false, { "| cccccc | d |" })
  child.cmd("Rubric table align")
  eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| cccccc |   d |" })
  eq(helpers.notifications(child), {})
end

T[":Rubric table align"]["reports a buffer that is not modifiable"] = function()
  open(RAW)
  child.bo.modifiable = false
  child.cmd("Rubric table align")
  eq(lines(), RAW)
  eq(helpers.notifications(child), error_note("buffer is not modifiable"))
end

T["format"] = MiniTest.new_set()

T["format"]["keeps the alignment colons and pads the cells by them"] = function()
  open({ "| n | l | r | c |", "|---|:--|--:|:-:|", "| xxxx | xxxx | xxxx | xxxx |", "|a|b|c|d|" })
  align_all()
  eq(lines(), {
    "| n    | l    |    r |  c   |",
    "|------|:-----|-----:|:----:|",
    "| xxxx | xxxx | xxxx | xxxx |",
    "| a    | b    |    c |  d   |",
  })
  -- A column is one character wide at least: the narrowest delimiter cells.
  open({ "|a|b|c|d|", "|-|:-|-:|:-:|" })
  align_all()
  eq(lines(), { "| a | b | c | d |", "|---|:--|--:|:-:|" })
  -- Spaces in the delimiter row, and colons around many dashes.
  open({ "| left | right |", "| :--------- | ----: |", "| a | b |" })
  align_all()
  eq(lines(), { "| left | right |", "|:-----|------:|", "| a    |     b |" })
end

T["format"]["adds the missing pipes"] = function()
  open({ "a | b", "--|:-:", "cc | d", "| e | f", "g | h |  " })
  align_all()
  eq(lines(), { "| a  | b |", "|----|:-:|", "| cc | d |", "| e  | f |", "| g  | h |" })
end

T["format"]["fills the rows that have too few cells"] = function()
  open({ "| a | b | c |", "|-|-|-|", "| d |", "| e | f |", "g" })
  align_all()
  eq(lines(), { "| a | b | c |", "|---|---|---|", "| d |   |   |", "| e | f |   |", "| g |   |   |" })
  -- Empty cells that are written are padded like the others.
  open({ "| a |  | ccc |", "|-|-|-|", "| |    | d |" })
  align_all()
  eq(lines(), { "| a |   | ccc |", "|---|---|-----|", "|   |   | d   |" })
end

T["format"]["widens the header and the delimiter row for a longer body row"] = function()
  open({ "| a | b |", "|:-|-:|", "| c | d | eee | f |" })
  align_all()
  eq(lines(), { "| a | b |     |   |", "|:--|--:|-----|---|", "| c | d | eee | f |" })
end

T["format"]["drops the whitespace around the cells, and after the row"] = function()
  open({ "|   a   |b|  ", "|  -  | - |", "|\tc\t| d |" })
  align_all()
  eq(lines(), { "| a | b |", "|---|---|", "| c | d |" })
end

T["format"]["keeps the carriage return a row ends with"] = function()
  -- The text of a file with CRLF line ends, read with 'fileformat' "unix".
  open({ "| a | b |\r", "|-|-|\r", "| ccc | d |  \r", "e | f\r" })
  align_all()
  eq(lines(), { "| a   | b |\r", "|-----|---|\r", "| ccc | d |\r", "| e   | f |\r" })
end

T["format"]["measures cells by their display width"] = function()
  local cases = {
    ["an escaped pipe"] = { "| a \\| b | c |", "|-|-|", "| d | e \\| f \\| g |" },
    -- As in GFM, a pipe in inline code separates two cells unless it is escaped.
    ["a pipe in inline code"] = { "| x | c |", "|-|-|", "| `a|b` | e |" },
    ["an escaped pipe in inline code"] = { "| `a\\|b` | c |", "|-|-|", "| d | `e\\|f` |" },
    ["links"] = { "| [link](https://example.com) | c |", "|-|-|", "| d | ![img](a.png) and [b][ref] |" },
    ["CJK text"] = { "| 漢字 | c |", "|-|:-:|", "| d | 日本語のテキスト |", "| ｶﾅ | 한국어 |" },
    ["emoji"] = { "| 😀 | c |", "|-|-:|", "| dd | 🎉🎉 |", "| é | ñandú |" },
  }
  for name, text in pairs(cases) do
    open(text)
    align_all()
    local ok, err = pcall(expect_lined_up, lines())
    eq({ name, ok, err }, { name, true, nil })
  end

  -- The text of the cells is kept as written, whatever is in it.
  open(cases["an escaped pipe"])
  align_all()
  eq(lines(), { "| a \\| b | c           |", "|--------|-------------|", "| d      | e \\| f \\| g |" })
  open(cases["a pipe in inline code"])
  align_all()
  eq(lines(), { "| x  | c  |   |", "|----|----|---|", "| `a | b` | e |" })
  open(cases["an escaped pipe in inline code"])
  align_all()
  eq(lines(), { "| `a\\|b` | c      |", "|--------|--------|", "| d      | `e\\|f` |" })
  open(cases["CJK text"])
  align_all()
  eq(lines(), {
    "| 漢字 |        c         |",
    "|------|:----------------:|",
    "| d    | 日本語のテキスト |",
    "| ｶﾅ   |      한국어      |",
  })
  open(cases["emoji"])
  align_all()
  eq(lines(), { "| 😀 |     c |", "|----|------:|", "| dd |  🎉🎉 |", "| é  | ñandú |" })
  open(cases["links"])
  align_all()
  eq(lines(), {
    "| [link](https://example.com) | c                          |",
    "|-----------------------------|----------------------------|",
    "| d                           | ![img](a.png) and [b][ref] |",
  })
end

T["format"]["does not depend on the window when a cell is wider than it"] = function()
  local cases = {
    -- 'showbreak' takes columns on every screen line the cell goes on to.
    { cell = ("w"):rep(200), showbreak = ">>> ", last_pipe = 207 },
    -- A wide character that does not fit at the window's edge leaves a column free.
    { cell = ("a漢"):rep(60), showbreak = "", last_pipe = 187 },
  }
  child.o.columns = 80
  child.o.wrap = true
  for _, case in ipairs(cases) do
    child.o.showbreak = case.showbreak
    open({ "| a | b |", "|---|---|", "| " .. case.cell .. " | c |", "| d | e |" })
    align_all()
    local columns = {}
    for index, line in ipairs(lines()) do
      columns[index] = pipe_columns(line)
    end
    local wanted = { 0, case.last_pipe - 4, case.last_pipe }
    eq(columns, { wanted, wanted, wanted, wanted })
  end
  eq(helpers.notifications(child), {})
end

T["format"]["aligns the fixtures, and aligning again changes nothing"] = function()
  for _, name in ipairs({ "tables", "tables_align", "tables_nest", "tables_text", "tables_bad" }) do
    open(vim.fn.readfile("tests/fixtures/" .. name .. ".md"))
    align_all()
    -- The readable tables line up, in the model's reading of the aligned text.
    local misaligned = child.lua([[
      local align, tables = require("rubric.align"), require("rubric.tables")
      local root = vim.treesitter.get_parser(0, "markdown"):parse()[1]:root()
      local found = {}
      for _, tbl in ipairs(tables.find(root, 0, 0, vim.api.nvim_buf_line_count(0))) do
        if not tbl.broken then
          local text = {}
          for index, row in ipairs(tbl.rows) do
            text[index] = vim.api.nvim_buf_get_lines(0, row.row, row.row + 1, false)[1]
          end
          if not vim.deep_equal(align.format(tbl, text), text) then
            found[#found + 1] = tbl.first
          end
        end
      end
      return found
    ]])
    eq({ name, misaligned }, { name, {} })
  end
  eq(helpers.notifications(child), {})
end

T["nesting"] = MiniTest.new_set()

T["nesting"]["aligns the tables of quotes and list items, keeping their prefix"] = function()
  open(vim.fn.readfile("tests/fixtures/tables_nest.md"))
  align_all()
  eq(lines(), {
    "Nested:",
    "",
    "> | A   | B |",
    "> |-----|--:|",
    "> | one | 2 |",
    "",
    "- item",
    "",
    "  | C | D  |",
    "  |---|----|",
    "  | x | yy |",
    "",
    "1. > | Name | Qty |",
    "   > |------|-----|",
    "   > | pear | 3   |",
    "",
    "end",
  })
  eq(helpers.notifications(child), {})
end

T["nesting"]["aligns a table that starts right after a list marker"] = function()
  open({ "- | a | b |", "  |-|-|", "  | ccc | d |", "", "10. | e | f |", "    |-|-|", "    | g | hhh |" })
  align_all()
  eq(lines(), {
    "- | a   | b |",
    "  |-----|---|",
    "  | ccc | d |",
    "",
    "10. | e | f   |",
    "    |---|-----|",
    "    | g | hhh |",
  })
end

T["nesting"]["keeps an uneven quote prefix byte for byte"] = function()
  open({ "> | a | b |", ">|-|-|", ">   | ccc | d |", "", "> - | ccc | d |", ">   |-|-|", ">   | e | f |" })
  align_all()
  eq(lines(), {
    "> | a   | b |",
    ">|-----|---|",
    ">   | ccc | d |",
    "",
    "> - | ccc | d |",
    ">   |-----|---|",
    ">   | e   | f |",
  })
end

T["nesting"]["aligns a nested table when insert mode is left"] = function()
  open({ "> - | a | b |", ">   |-|-|", ">   | ccc | d |" })
  child.api.nvim_win_set_cursor(0, { 3, 8 })
  child.type_keys("a", "X", "<Esc>")
  eq(lines(), { "> - | a    | b |", ">   |------|---|", ">   | cccX | d |" })
  eq(cursor(), { 3, 9 })
end

T["cursor"] = MiniTest.new_set()

-- Each case: the cursor before (line, byte column), and where it is after the alignment.
local function expect_cursors(text, aligned, cases)
  for _, case in ipairs(cases) do
    open(text)
    child.api.nvim_win_set_cursor(0, case[1])
    child.cmd("Rubric table align")
    eq(lines(), aligned)
    eq({ case[1], cursor() }, { case[1], case[2] })
  end
end

T["cursor"]["stays in its cell, at the same offset in the text"] = function()
  expect_cursors(
    { "| ab |  c|", "|:-|-:|", "|long text|   |" },
    { "| ab        | c |", "|:----------|--:|", "| long text |   |" },
    {
      -- In the text of a cell.
      { { 1, 2 }, { 1, 2 } },
      { { 1, 3 }, { 1, 3 } },
      { { 1, 8 }, { 1, 14 } },
      { { 3, 1 }, { 3, 2 } },
      { { 3, 5 }, { 3, 6 } },
      { { 3, 9 }, { 3, 10 } },
      -- In the padding of a cell: the start of its text.
      { { 1, 1 }, { 1, 2 } },
      { { 1, 4 }, { 1, 2 } },
      { { 1, 6 }, { 1, 14 } },
      -- In an empty cell: where its text would start.
      { { 3, 12 }, { 3, 14 } },
      -- On a separator: that separator.
      { { 1, 0 }, { 1, 0 } },
      { { 1, 5 }, { 1, 12 } },
      { { 1, 9 }, { 1, 16 } },
      { { 3, 10 }, { 3, 12 } },
      { { 3, 14 }, { 3, 16 } },
      -- On the delimiter row: the same cell, the offset as far as the cell goes.
      { { 2, 1 }, { 2, 1 } },
      { { 2, 2 }, { 2, 2 } },
      { { 2, 3 }, { 2, 12 } },
      { { 2, 5 }, { 2, 14 } },
      { { 2, 6 }, { 2, 16 } },
    }
  )
end

T["cursor"]["stays in its cell when the delimiter row gets shorter"] = function()
  expect_cursors({ "| a | b |", "|----------|--------:|", "| c | d |" }, { "| a | b |", "|---|--:|", "| c | d |" }, {
    { { 2, 1 }, { 2, 1 } },
    { { 2, 9 }, { 2, 3 } },
    { { 2, 12 }, { 2, 5 } },
    { { 2, 19 }, { 2, 7 } },
    { { 2, 20 }, { 2, 7 } },
    { { 2, 21 }, { 2, 8 } },
  })
end

T["cursor"]["follows its cell in a row that gets its pipes"] = function()
  expect_cursors({ "ab | c", "---|---", "long | d  " }, { "| ab   | c |", "|------|---|", "| long | d |" }, {
    { { 1, 0 }, { 1, 2 } },
    { { 1, 1 }, { 1, 3 } },
    { { 1, 3 }, { 1, 7 } },
    { { 1, 5 }, { 1, 9 } },
    { { 3, 3 }, { 3, 5 } },
    { { 3, 7 }, { 3, 9 } },
    -- After the row: the end of the line.
    { { 3, 9 }, { 3, 11 } },
  })
end

T["cursor"]["keeps its place in a nested table, and before the row"] = function()
  expect_cursors(
    { "> | A | B |", "> |---|--:|", "> | one | 2 |" },
    { "> | A   | B |", "> |-----|--:|", "> | one | 2 |" },
    {
      { { 1, 0 }, { 1, 0 } },
      { { 1, 1 }, { 1, 1 } },
      { { 1, 4 }, { 1, 4 } },
      { { 1, 8 }, { 1, 10 } },
      { { 2, 8 }, { 2, 10 } },
    }
  )
  expect_cursors({ "- item", "", "  | C | D |", "  |-|-|", "  | xxx | yy |" }, {
    "- item",
    "",
    "  | C   | D  |",
    "  |-----|----|",
    "  | xxx | yy |",
  }, {
    { { 3, 1 }, { 3, 1 } },
    { { 3, 8 }, { 3, 10 } },
  })
end

T["cursor"]["stays on the typed text when insert mode is left"] = function()
  open(RAW)
  child.api.nvim_win_set_cursor(0, { 3, 3 })
  child.type_keys("a", "XX", "<Esc>")
  eq(lines()[3], "| ccXXcc |   d |")
  eq(cursor(), { 3, 5 })
  -- In a right-aligned cell the text moves: the cursor moves with it.
  child.api.nvim_win_set_cursor(0, { 1, 13 })
  child.type_keys("a", "zz", "<Esc>")
  eq(lines(), { "| a      | bbbzz |", "|:-------|------:|", "| ccXXcc |     d |" })
  eq(cursor(), { 1, 15 })
  child.api.nvim_win_set_cursor(0, { 3, 15 })
  child.type_keys("i", "12345", "<Esc>")
  eq(lines(), { "| a      |  bbbzz |", "|:-------|-------:|", "| ccXXcc | 12345d |" })
  eq(cursor(), { 3, 15 })
end

T["cursor"]["keeps the cursors of the other rows of a range"] = function()
  open({ "text", "", "| a | bbb |", "|-|-|", "| cccc | d |" })
  child.api.nvim_win_set_cursor(0, { 1, 2 })
  child.cmd("%Rubric table align")
  eq(lines(), { "text", "", "| a    | bbb |", "|------|-----|", "| cccc | d   |" })
  eq(cursor(), { 1, 2 })
end

T["undo"] = MiniTest.new_set()

T["undo"]["takes the command back in one step"] = function()
  local text = { "| a | bbb |", "|-|-|", "", "c | d", ":-:|--", "eeeee | f | g" }
  open(text)
  local seq = undo_seq()
  child.cmd("%Rubric table align")
  eq(lines(), {
    "| a | bbb |",
    "|---|-----|",
    "",
    "|   c   | d |   |",
    "|:-----:|---|---|",
    "| eeeee | f | g |",
  })
  eq(undo_seq(), seq + 1)
  child.type_keys("u")
  eq(lines(), text)
  child.type_keys("<C-r>")
  eq(lines()[4], "|   c   | d |   |")
end

T["undo"]["takes the alignment back first, then what was typed"] = function()
  open(RAW)
  child.api.nvim_win_set_cursor(0, { 3, 3 })
  local seq = undo_seq()
  child.type_keys("a", "XX", "<Esc>")
  eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| ccXXcc |   d |" })
  eq(undo_seq(), seq + 2)
  child.type_keys("u")
  eq(lines(), { "| a | bbb |", "|:-|-:|", "| ccXXcc | d |" })
  child.type_keys("u")
  eq(lines(), RAW)
  child.type_keys("<C-r>", "<C-r>")
  eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| ccXXcc |   d |" })
  -- 'undolevels' of the buffer is still not set: the global value holds.
  eq(child.bo.undolevels, -123456)
end

T["undo"]["repeats an insert with `.`"] = function()
  open(RAW)
  child.api.nvim_win_set_cursor(0, { 3, 3 })
  child.type_keys("a", "X", "<Esc>")
  child.api.nvim_win_set_cursor(0, { 1, 2 })
  child.type_keys(".")
  eq(lines(), { "| aX    | bbb |", "|:------|----:|", "| ccXcc |   d |" })
end

T["long table"] = MiniTest.new_set()

-- A table with `count` body rows, all of which change when it is aligned.
local function long_table(count)
  local text = { "| name | n |", "|:-|-:|" }
  for index = 1, count do
    text[index + 2] = ("| row %d | %d |"):format(index, index)
  end
  return text
end

-- Every edit costs time for each cell of the buffer (its syntax trees), and again in an undo: so a
-- long table is one edit, whatever its number of rows.
T["long table"]["is one edit, also for undo and redo"] = function()
  local raw = long_table(200)
  vim.list_extend(raw, { "", "end" })
  open(raw)
  child.lua([[
    _G.edits = 0
    vim.api.nvim_buf_attach(0, false, { on_bytes = function() _G.edits = _G.edits + 1 end })
  ]])
  local function edits()
    return child.lua("local n = _G.edits; _G.edits = 0; return n")
  end
  child.api.nvim_win_set_cursor(0, { 5, 3 })
  local seq = undo_seq()
  child.cmd("Rubric table align")
  eq(edits(), 1)
  eq(undo_seq(), seq + 1)
  local aligned = lines()
  eq({ aligned[1], aligned[2], aligned[3], aligned[202] }, {
    "| name    |   n |",
    "|:--------|----:|",
    "| row 1   |   1 |",
    "| row 200 | 200 |",
  })
  eq({ aligned[203], aligned[204] }, { "", "end" })
  eq(cursor(), { 5, 3 })
  child.type_keys("u")
  eq(edits(), 1)
  eq(lines(), raw)
  child.type_keys("<C-r>")
  eq(edits(), 1)
  eq(lines(), aligned)
end

T["long table"]["is one edit when insert mode is left, and in a cell move"] = function()
  open(long_table(100))
  child.cmd("Rubric table align")
  child.lua([[
    _G.edits = 0
    vim.api.nvim_buf_attach(0, false, { on_bytes = function() _G.edits = _G.edits + 1 end })
  ]])
  child.api.nvim_win_set_cursor(0, { 3, 2 })
  child.type_keys("i", "longer ")
  child.lua("_G.edits = 0")
  child.type_keys("<Esc>")
  eq(child.lua_get("_G.edits"), 1)
  eq(lines()[4], "| row 2        |   2 |")
  eq(cursor(), { 3, 8 })

  open(long_table(100))
  child.api.nvim_win_set_cursor(0, { 102, 13 })
  child.lua([[
    _G.edits = 0
    vim.api.nvim_buf_attach(0, false, { on_bytes = function() _G.edits = _G.edits + 1 end })
  ]])
  child.type_keys("<Tab>")
  -- The new row, and the table.
  eq(child.lua_get("_G.edits"), 2)
  eq(lines()[103], "|         |     |")
  eq(cursor(), { 103, 2 })
end

-- The text the marks of the namespace `test` are on, by id.
local function marked_text()
  return child.lua([[
    local found = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, _G.ns, 0, -1, { details = true })) do
      local text = vim.api.nvim_buf_get_text(0, mark[2], mark[3], mark[4].end_row, mark[4].end_col, {})
      found[tostring(mark[1])] = { mark[2], table.concat(text, "/") }
    end
    return found
  ]])
end

T["long table"]["keeps the marks on their text"] = function()
  local raw = long_table(100)
  table.insert(raw, 1, "")
  table.insert(raw, 1, "top")
  open(raw)
  child.lua([[
    _G.ns = vim.api.nvim_create_namespace("test")
    local function mark(id, row, col, end_row, end_col, opts)
      opts = vim.tbl_extend("error", { id = id, end_row = end_row, end_col = end_col }, opts or {})
      vim.api.nvim_buf_set_extmark(0, _G.ns, row, col, opts)
    end
    -- "5" of row 5; "row 6"; from the text above the table into it.
    mark(1, 8, 10, 8, 11, { hl_group = "Error", priority = 7 })
    mark(2, 9, 2, 9, 7, { virt_text = { { "note", "Comment" } }, virt_text_win_col = 30, sign_text = "Y" })
    mark(3, 0, 0, 8, 7, { sign_text = "X" })
    vim.fn.sign_define("TestSign", { text = "S" })
    vim.fn.sign_place(4, "group", "TestSign", vim.api.nvim_get_current_buf(), { lnum = 10, priority = 12 })
    vim.fn.sign_place(5, "", "TestSign", vim.api.nvim_get_current_buf(), { lnum = 11 })
  ]])
  local function details()
    return child.lua([[
      local found = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, _G.ns, 0, -1, { details = true })) do
        mark[4].end_col = nil
        found[#found + 1] = mark[4]
      end
      return found
    ]])
  end
  local function signs()
    local buf = child.api.nvim_get_current_buf()
    return {
      child.fn.sign_getplaced(buf, { group = "group" })[1].signs[1],
      child.fn.sign_getplaced(buf, { group = "" })[1].signs[1],
    }
  end
  local marks, options, placed = marked_text(), details(), signs()
  eq({ marks["1"], marks["2"] }, { { 8, "5" }, { 9, "row 6" } })
  eq({ placed[1].lnum, placed[2].lnum }, { 10, 11 })

  child.cmd("4Rubric table align")
  eq(lines()[9], "| row 5   |   5 |")
  local after = marked_text()
  eq({ after["1"], after["2"], after["3"][1] }, { { 8, "5" }, { 9, "row 6" }, 0 })
  eq(vim.endswith(after["3"][2], "/| row 5"), true)
  eq(details(), options)
  eq(signs(), placed)

  child.cmd("undo")
  eq(marked_text(), marks)
end

T["long table"]["keeps the marks of its lines"] = function()
  open(long_table(100))
  child.api.nvim_win_set_cursor(0, { 9, 3 })
  child.type_keys("ma", "Vj", "<Esc>")
  child.api.nvim_win_set_cursor(0, { 12, 3 })
  child.type_keys("i", "x", "<Esc>")
  -- The table was aligned when insert mode was left.
  eq(lines()[13], "| row 11  |  11 |")
  local function rows()
    return child.lua([[
      return vim.tbl_map(function(name) return vim.fn.getpos(name)[2] end, { "'a", "'<", "'>", "'^" })
    ]])
  end
  eq(rows(), { 9, 9, 10, 12 })
  local changes = child.lua("return vim.tbl_map(function(c) return c.lnum end, vim.fn.getchangelist()[1])")
  eq(vim.list_contains(changes, 12), true)
  child.type_keys("u")
  eq(rows(), { 9, 9, 10, 12 })
end

T["long table"]["does not bring back the marks a plugin deletes when the text changes"] = function()
  open(long_table(100))
  child.lua([[
    _G.ns = vim.api.nvim_create_namespace("test")
    vim.api.nvim_buf_set_extmark(0, _G.ns, 8, 2, { end_row = 8, end_col = 5, hl_group = "Error" })
    vim.api.nvim_buf_attach(0, false, {
      on_lines = function(_, buf) vim.api.nvim_buf_clear_namespace(buf, _G.ns, 0, -1) end,
    })
  ]])
  child.cmd("Rubric table align")
  eq(marked_text(), {})
end

T["long table"]["keeps the marks that go when their text is replaced"] = function()
  open(long_table(100))
  child.lua([[
    _G.ns = vim.api.nvim_create_namespace("test")
    local opts = { id = 1, end_row = 8, end_col = 7, hl_group = "Error", invalidate = true, undo_restore = false }
    vim.api.nvim_buf_set_extmark(0, _G.ns, 8, 2, opts)
  ]])
  child.cmd("Rubric table align")
  eq(marked_text(), { ["1"] = { 8, "row 7" } })
  eq(child.lua_get("vim.api.nvim_buf_get_extmark_by_id(0, _G.ns, 1, { details = true })[3].undo_restore"), false)
end

T["long table"]["leaves the marks a plugin sets when the text changes"] = function()
  open(long_table(100))
  child.lua([[
    _G.ns = vim.api.nvim_create_namespace("test")
    vim.fn.sign_define("TestSign", { text = "S" })
    local function set(buf, row, text)
      -- The first mark moves, the second one shows another text at the same place.
      vim.api.nvim_buf_set_extmark(buf, _G.ns, row, 0, { id = 1, virt_text = { { "same" } } })
      vim.api.nvim_buf_set_extmark(buf, _G.ns, 30, 0, { id = 2, virt_text = { { text } } })
      vim.fn.sign_place(3, "", "TestSign", buf, { lnum = row })
    end
    set(vim.api.nvim_get_current_buf(), 20, "old")
    vim.api.nvim_buf_attach(0, false, { on_lines = function(_, buf) set(buf, 25, "new") end })
  ]])
  child.cmd("Rubric table align")
  local found = child.lua([[
    local found = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, _G.ns, 0, -1, { details = true })) do
      found[mark[1] ] = { mark[2], mark[4].virt_text[1][1] }
    end
    found[3] = vim.fn.sign_getplaced(0, { group = "" })[1].signs[1].lnum
    return found
  ]])
  eq(found, { { 25, "same" }, { 30, "new" }, 25 })
end

T["long table"]["is aligned when a sign on it is defined no more"] = function()
  open(long_table(100))
  child.lua([[
    vim.fn.sign_define("TestSign", { text = "S" })
    vim.fn.sign_place(4, "", "TestSign", vim.api.nvim_get_current_buf(), { lnum = 10 })
    vim.fn.sign_undefine("TestSign")
  ]])
  child.api.nvim_win_set_cursor(0, { 7, 10 })
  child.cmd("Rubric table align")
  eq(lines()[7], "| row 5   |   5 |")
  eq(cursor(), { 7, 14 })
end

T["long table"]["keeps the cursors of the other windows in their cells"] = function()
  open(long_table(100))
  child.api.nvim_win_set_cursor(0, { 7, 10 })
  child.cmd("split")
  child.api.nvim_win_set_cursor(0, { 8, 2 })
  child.cmd("Rubric table align")
  eq(lines()[7], "| row 5   |   5 |")
  eq(cursor(), { 8, 2 })
  child.cmd("wincmd p")
  eq(cursor(), { 7, 14 })
end

T["long table"]["leaves what is between two tables"] = function()
  local raw = long_table(100)
  vim.list_extend(raw, { "", "between |", "" })
  vim.list_extend(raw, RAW)
  open(raw)
  child.cmd("%Rubric table align")
  local aligned = lines()
  eq(aligned[102], "| row 100 | 100 |")
  eq(vim.list_slice(aligned, 103, 105), { "", "between |", "" })
  eq(vim.list_slice(aligned, 106, 108), ALIGNED)
end

T["view"] = MiniTest.new_set()

T["view"]["does not scroll the window"] = function()
  local text = {}
  for index = 1, 40 do
    text[index] = "line " .. index
  end
  vim.list_extend(text, { "", "| a | bbb |", "|:-|-:|", "| cccc | d |", "", "end" })
  open(text)
  child.api.nvim_win_set_cursor(0, { 44, 3 })
  -- The whole table is in the window, below its first line: undo, which goes to the first line
  -- it changes, has no reason to scroll either.
  child.type_keys("zb")
  local top = topline()
  eq(top > 1 and top < 42, true)
  child.cmd("Rubric table align")
  eq(vim.list_slice(lines(), 42, 44), ALIGNED)
  eq(topline(), top)
  child.type_keys("u")
  eq(topline(), top)
  child.api.nvim_win_set_cursor(0, { 44, 3 })
  child.type_keys("a", "XX", "<Esc>")
  eq(lines()[44], "| ccXXcc |   d |")
  eq(topline(), top)
end

T["view"]["draws the aligned table"] = function()
  open(RAW)
  child.api.nvim_win_set_cursor(0, { 3, 3 })
  child.type_keys("a", "XX", "<Esc>")
  eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| ccXXcc |   d |" })
  -- The table is drawn again, and has nothing left to pad: no cell gets virtual text.
  helpers.wait(
    child,
    [[(function()
      local ns = vim.api.nvim_get_namespaces().rubric
      local separators = 0
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { 0, 0 }, { 0, -1 }, { details = true })) do
        if mark[4].virt_text_pos == "inline" then
          return false
        end
        if mark[4].conceal == "│" then
          separators = separators + 1
        end
      end
      return separators == 3
    end)()]]
  )
  -- The separators of the header are borders where the aligned text has them.
  local columns = {}
  for _, mark in ipairs(helpers.marks_on(child, 0)) do
    if mark.conceal == "│" then
      columns[#columns + 1] = mark.col
    end
  end
  eq(columns, { 0, 9, 15 })
end

T["tables.auto_align"] = MiniTest.new_set()

T["tables.auto_align"]["= false leaves the table when insert mode is left; the command still aligns"] = function()
  setup({ tables = { auto_align = false } })
  open(RAW)
  child.api.nvim_win_set_cursor(0, { 3, 3 })
  child.type_keys("a", "XX", "<Esc>")
  eq(lines(), { "| a | bbb |", "|:-|-:|", "| ccXXcc | d |" })
  child.cmd("Rubric table align")
  eq(lines(), { "| a      | bbb |", "|:-------|----:|", "| ccXXcc |   d |" })
  eq(helpers.notifications(child), {})
end

T["tables.auto_align"]["is read when insert mode is left"] = function()
  open(RAW)
  setup({ tables = { auto_align = false } })
  child.type_keys("i", "<Esc>")
  eq(lines(), RAW)
  setup({ tables = { auto_align = true } })
  child.type_keys("i", "<Esc>")
  eq(lines(), ALIGNED)
end

T["tables.auto_align"]["does not depend on tables being rendered"] = function()
  setup({ tables = { enabled = false } })
  open(RAW)
  child.type_keys("i", "<Esc>")
  eq(lines(), ALIGNED)
end

T["tables.auto_align"]["must be a boolean"] = function()
  eq(child.lua_get('require("rubric.config").get().tables.auto_align'), true)
  setup({ tables = { auto_align = "no" } })
  local notes = helpers.notifications(child)
  eq(#notes, 1)
  eq(notes[1].msg:find("tables.auto_align", 1, true) ~= nil, true)
  eq(child.lua_get('require("rubric.config").get().tables.auto_align'), true)
end

return T
