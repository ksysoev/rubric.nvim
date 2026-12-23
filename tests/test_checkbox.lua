-- The checkbox toggle: its key, its <Plug> mapping, :Rubric checkbox and the `keymaps` option
-- (lua/rubric/checkbox.lua, lua/rubric/keymaps.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local CHECKBOXES = "tests/fixtures/checkboxes.md"
local PLUG = "<Plug>(rubric-checkbox)"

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

-- The right side of the buffer-local mapping of `lhs` in `mode`, or nil when there is none.
local function buffer_map(lhs, mode)
  local map = child.fn.maparg(lhs, mode, false, true)
  if vim.tbl_isempty(map) or map.buffer ~= 1 then
    return nil
  end
  return map.rhs
end

-- Whether <Plug>(rubric-checkbox) is mapped in `mode`. Asked in the child: the mapping has a Lua
-- function, which cannot be sent here.
local function has_plug(mode)
  return child.lua_get("vim.fn.maparg(...) ~= ''", { PLUG, mode })
end

local function curswant()
  return child.fn.winsaveview().curswant
end

T["<C-Space>"] = MiniTest.new_set()

T["<C-Space>"]["flips a task item and leaves the cursor where it was"] = function()
  open({ "- [ ] todo", "- [X] big" })
  child.api.nvim_win_set_cursor(0, { 1, 7 })
  child.type_keys("<C-Space>")
  eq(lines(), { "- [x] todo", "- [X] big" })
  eq(cursor(), { 1, 7 })
  child.type_keys("<C-Space>")
  eq(lines(), { "- [ ] todo", "- [X] big" })
  eq(cursor(), { 1, 7 })
  -- `[X]` is checked too.
  child.type_keys("j", "<C-Space>")
  eq(lines(), { "- [ ] todo", "- [ ] big" })
  eq(helpers.notifications(child), {})
end

T["<C-Space>"]["leaves the cursor on the last column, and its column for the next line"] = function()
  open({ "- [ ] abc", "- [ ] abcdefghij" })
  child.type_keys("$", "<C-Space>")
  eq(lines()[1], "- [x] abc")
  eq(cursor(), { 1, 8 })
  -- `$` still holds: the cursor goes to the end of a longer line.
  child.type_keys("j")
  eq(cursor(), { 2, 15 })
  child.type_keys("0", "8l")
  local before = curswant()
  child.type_keys("<C-Space>")
  eq(lines()[2], "- [x] abcdefghij")
  eq(cursor(), { 2, 8 })
  eq(curswant(), before)
  -- Repeated with `.` too.
  child.type_keys("gg", "$", ".")
  eq(lines()[1], "- [ ] abc")
  eq(cursor(), { 1, 8 })
end

T["<C-Space>"]["keeps the end-of-line column of `$` when it adds a checkbox"] = function()
  open({ "- aaaa", "- b", "- [ ] cccccccc" })
  child.type_keys("$", "<C-Space>")
  eq(lines()[1], "- [ ] aaaa")
  eq(cursor(), { 1, 9 })
  child.type_keys("jj")
  eq(cursor(), { 3, 13 })
end

T["<C-Space>"]["does nothing on an empty line"] = function()
  open({ "", "- [ ] todo" })
  child.type_keys("<C-Space>")
  eq(lines(), { "", "- [ ] todo" })
  eq(cursor(), { 1, 0 })
  eq(child.v.errmsg, "")
  eq(helpers.notifications(child), {})
end

T["<C-Space>"]["updates the rendered checkbox"] = function()
  helpers.edit(child, CHECKBOXES)
  child.type_keys("<C-Space>")
  eq(lines()[1], "- [x] todo")
  -- The cursor row has no marks: move to the blank line.
  child.cmd("normal! 7G")
  helpers.wait(
    child,
    [[(function()
      local ns = vim.api.nvim_get_namespaces().rubric
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { 0, 0 }, { 0, -1 }, { details = true })) do
        local virt_text = mark[4].virt_text
        if virt_text and virt_text[1][1] == "☑" then
          return true
        end
      end
      return false
    end)()]]
  )
end

T["<C-Space>"]["adds a checkbox to a list item that has none"] = function()
  open({ "- item", "1. first", "> - quoted", "  * nested", "- [link](url)", "+" })
  -- On the `i` of "item": the cursor stays on it.
  child.api.nvim_win_set_cursor(0, { 1, 2 })
  child.type_keys("<C-Space>")
  eq(lines()[1], "- [ ] item")
  eq(cursor(), { 1, 6 })
  for row = 2, 6 do
    child.api.nvim_win_set_cursor(0, { row, 0 })
    child.type_keys("<C-Space>")
    eq(cursor(), { row, 0 })
  end
  eq(lines(), { "- [ ] item", "1. [ ] first", "> - [ ] quoted", "  * [ ] nested", "- [ ] [link](url)", "+ [ ] " })
  eq(helpers.notifications(child), {})
end

T["<C-Space>"]["changes nothing on a line that is not a list item"] = function()
  local text =
    { "A paragraph.", "# Heading", "  continues an item", "-not a list", "---", "* * *", "**bold**", "[ ] bare" }
  open(text)
  for row = 1, #text do
    child.api.nvim_win_set_cursor(0, { row, 1 })
    child.type_keys("<C-Space>")
    eq(cursor(), { row, 1 })
  end
  eq(lines(), text)
  eq(child.bo.modified, true) -- from open(): the count of changes tells more
  eq(helpers.notifications(child), {})
end

T["<C-Space>"]["in Visual mode sets the task items of the selection to one state"] = function()
  open({ "- [ ] a", "text", "- [x] b", "- plain", "- [X] c", "- [ ] outside" })
  child.type_keys("V", "4j", "<C-Space>")
  -- One was unchecked: all checked. The other lines stay.
  eq(lines(), { "- [x] a", "text", "- [x] b", "- plain", "- [X] c", "- [ ] outside" })
  eq(child.fn.mode(), "n")
  -- All checked: all unchecked.
  child.type_keys("gv", "<C-Space>")
  eq(lines(), { "- [ ] a", "text", "- [ ] b", "- plain", "- [ ] c", "- [ ] outside" })
  -- A characterwise selection takes its lines whole.
  child.type_keys("gg", "$", "v", "2j", "<C-Space>")
  eq(lines(), { "- [x] a", "text", "- [x] b", "- plain", "- [ ] c", "- [ ] outside" })
end

T["<C-Space>"]["in Visual mode adds checkboxes when no task item is selected"] = function()
  open({ "- a", "text", "2) b", "- [x] outside" })
  child.type_keys("V", "2j", "<C-Space>")
  eq(lines(), { "- [ ] a", "text", "2) [ ] b", "- [x] outside" })
end

T["<C-Space>"]["is one undo step"] = function()
  local text = { "- [ ] a", "- [x] b", "- [ ] c" }
  open(text)
  child.type_keys("V", "G", "<C-Space>")
  eq(lines(), { "- [x] a", "- [x] b", "- [x] c" })
  child.type_keys("u")
  eq(lines(), text)
  child.type_keys("<C-r>")
  eq(lines(), { "- [x] a", "- [x] b", "- [x] c" })
end

T["<C-Space>"]["is repeated by ."] = function()
  open({ "- [ ] a", "- [ ] b", "- c", "- [ ] d", "- [x] e" })
  child.type_keys("<C-Space>", "j", ".")
  eq(lines(), { "- [x] a", "- [x] b", "- c", "- [ ] d", "- [x] e" })
  child.type_keys("j", ".")
  eq(lines(), { "- [x] a", "- [x] b", "- [ ] c", "- [ ] d", "- [x] e" })
  -- A Visual toggle is repeated on as many lines from the cursor.
  child.type_keys("gg", "V", "j", "<C-Space>", "4G", ".")
  eq(lines(), { "- [ ] a", "- [ ] b", "- [ ] c", "- [x] d", "- [x] e" })
end

T["<C-Space>"]["works with the rendering of checkboxes and bullets off"] = function()
  setup({ checkboxes = { enabled = false }, bullets = { enabled = false } })
  open({ "- [ ] todo", "- item" })
  child.type_keys("<C-Space>", "j", "<C-Space>")
  eq(lines(), { "- [x] todo", "- [ ] item" })
end

T["<C-Space>"]["shows an error in a buffer that is not modifiable, as the command does"] = function()
  open({ "- [ ] todo" })
  child.bo.modifiable = false
  child.type_keys("<C-Space>")
  eq(lines(), { "- [ ] todo" })
  eq(helpers.notifications(child), { { msg = "[rubric] buffer is not modifiable", level = vim.log.levels.ERROR } })
end

T["<C-Space>"]["toggles the cursor line only on a closed fold, and so does ."] = function()
  open({ "- [ ] a", "- [ ] b", "- [ ] c", "- [ ] d", "- [ ] e" })
  child.cmd("2,4fold")
  -- The cursor can be anywhere on a line of the fold: the toggle takes that line, not the fold.
  child.api.nvim_win_set_cursor(0, { 3, 3 })
  eq(child.fn.foldclosed(3), 2)
  child.type_keys("<C-Space>")
  eq(lines(), { "- [ ] a", "- [ ] b", "- [x] c", "- [ ] d", "- [ ] e" })
  eq(cursor(), { 3, 3 })
  eq(child.fn.foldclosed(3), 2)
  child.api.nvim_win_set_cursor(0, { 4, 3 })
  child.type_keys(".")
  eq(lines(), { "- [ ] a", "- [ ] b", "- [x] c", "- [x] d", "- [ ] e" })
  eq(cursor(), { 4, 3 })
  -- The same as the command with no range.
  child.api.nvim_win_set_cursor(0, { 2, 3 })
  child.cmd("Rubric checkbox")
  eq(lines(), { "- [ ] a", "- [x] b", "- [x] c", "- [x] d", "- [ ] e" })
  -- A count is ignored.
  child.cmd("normal! zR")
  child.type_keys("gg", "3<C-Space>")
  eq(lines(), { "- [x] a", "- [x] b", "- [x] c", "- [x] d", "- [ ] e" })
  eq(helpers.notifications(child), {})
end

T["<C-Space>"]["takes the last marker of a line that has several"] = function()
  open({ "- - [ ] nested", "- - plain", "1. - [x] mixed", "- -text" })
  for row = 1, 4 do
    child.api.nvim_win_set_cursor(0, { row, 0 })
    child.type_keys("<C-Space>")
  end
  eq(lines(), { "- - [x] nested", "- - [ ] plain", "1. - [ ] mixed", "- [ ] -text" })
end

T["<C-Space>"]["leaves thematic breaks alone, and takes an item that only looks like one"] = function()
  local text = { "- - -", "* * *", "---", "> ---", "_ _ _", "- -->" }
  open(text)
  for row = 1, #text do
    child.api.nvim_win_set_cursor(0, { row, 0 })
    child.type_keys("<C-Space>")
  end
  -- `>` is skipped as a quote prefix only: in the item's text it counts.
  text[6] = "- [ ] -->"
  eq(lines(), text)
end

T["<C-Space>"]["adds a checkbox in front of brackets that are no state"] = function()
  open({ "- [zz] text", "- [] text" })
  child.type_keys("<C-Space>", "j", "<C-Space>")
  eq(lines(), { "- [ ] [zz] text", "- [ ] [] text" })
end

T["<C-Space>"]["toggles an item in a quote and one with a `1)` marker"] = function()
  open({ "> - [ ] a", "> > * [x] b", "1) [ ] c", "10) [x] d" })
  for row = 1, 4 do
    child.api.nvim_win_set_cursor(0, { row, 0 })
    child.type_keys("<C-Space>")
  end
  eq(lines(), { "> - [x] a", "> > * [ ] b", "1) [x] c", "10) [ ] d" })
end

T["<C-Space>"]["takes the lines of a blockwise and of a characterwise selection whole"] = function()
  open({ "- [ ] a", "- [ ] b", "- [ ] c", "- [ ] d" })
  child.type_keys("$", "<C-v>", "j", "<C-Space>")
  eq(lines(), { "- [x] a", "- [x] b", "- [ ] c", "- [ ] d" })
  eq(child.fn.mode(), "n")
  child.type_keys("3G", "$", "v", "j", "0", "<C-Space>")
  eq(lines(), { "- [x] a", "- [x] b", "- [x] c", "- [x] d" })
  eq(child.fn.mode(), "n")
end

T["<C-Space>"]["in Visual mode is repeated by . on as many lines"] = function()
  open({ "- [ ] a", "- [ ] b", "- [ ] c", "- [ ] d", "- [ ] e" })
  child.type_keys("V", "j", "<C-Space>", "3G", ".")
  eq(lines(), { "- [x] a", "- [x] b", "- [x] c", "- [x] d", "- [ ] e" })
  -- Then a toggle in Normal mode, and its repeat, take one line again.
  child.type_keys("gg", "<C-Space>", "j", ".")
  eq(lines(), { "- [ ] a", "- [ ] b", "- [x] c", "- [x] d", "- [ ] e" })
end

T["checkboxes.cycle"] = MiniTest.new_set()

T["checkboxes.cycle"]["sends a state that is not in the default cycle to the first one"] = function()
  open({ "- [-] dropped" })
  child.type_keys("<C-Space>")
  eq(lines(), { "- [ ] dropped" })
  child.type_keys("<C-Space>")
  eq(lines(), { "- [x] dropped" })
end

T["checkboxes.cycle"]["is the order of the states"] = function()
  setup({ checkboxes = { cycle = { " ", "x", "-" } } })
  open({ "- [ ] task" })
  local seen = {}
  for _ = 1, 3 do
    child.type_keys("<C-Space>")
    seen[#seen + 1] = lines()[1]
  end
  eq(seen, { "- [x] task", "- [-] task", "- [ ] task" })
end

T["checkboxes.cycle"]["takes custom states, also longer ones, and keeps the cursor on its character"] = function()
  setup({ checkboxes = { custom = { ["!"] = { glyph = "‼" } }, cycle = { " ", "!", "wip", "x" } } })
  open({ "- [ ] task", "- [?] unknown state", "- item" })
  child.api.nvim_win_set_cursor(0, { 1, 6 })
  local seen = {}
  for _ = 1, 4 do
    child.type_keys("<C-Space>")
    seen[#seen + 1] = { lines()[1], cursor()[2] }
  end
  eq(seen, { { "- [!] task", 6 }, { "- [wip] task", 8 }, { "- [x] task", 6 }, { "- [ ] task", 6 } })
  -- `[?]` is no state here: the item is one without a checkbox.
  child.type_keys("j", "<C-Space>")
  eq(lines()[2], "- [ ] [?] unknown state")
end

T["checkboxes.cycle"]["moves a selection on from its earliest state"] = function()
  setup({ checkboxes = { cycle = { " ", "x", "-" } } })
  open({ "- [x] a", "- [-] b", "- [?] c" })
  child.type_keys("V", "G", "<C-Space>")
  eq(lines(), { "- [-] a", "- [-] b", "- [?] c" })
  child.type_keys("gv", "<C-Space>")
  eq(lines(), { "- [ ] a", "- [ ] b", "- [?] c" })
end

T["keymaps"] = MiniTest.new_set()

T["keymaps"]["maps <C-Space> in rendered buffers only"] = function()
  open({ "- [ ] todo" })
  eq(buffer_map("<C-Space>", "n"), PLUG)
  eq(buffer_map("<C-Space>", "x"), PLUG)
  eq(buffer_map("<C-Space>", "i"), nil)

  open({ "- [ ] todo" }, "text")
  eq(buffer_map("<C-Space>", "n"), nil)
  eq(child.fn.maparg("<C-Space>", "n"), "")
  -- The <Plug> mapping is global.
  eq(has_plug("n"), true)
  eq(has_plug("x"), true)
end

T["keymaps"]["are removed by :Rubric disable and set again by :Rubric enable"] = function()
  open({ "- [ ] todo" })
  child.cmd("Rubric disable")
  eq(buffer_map("<C-Space>", "n"), nil)
  eq(buffer_map("<C-Space>", "x"), nil)
  child.type_keys("<C-Space>")
  eq(lines(), { "- [ ] todo" })

  child.cmd("Rubric enable")
  eq(buffer_map("<C-Space>", "n"), PLUG)
  child.type_keys("<C-Space>")
  eq(lines(), { "- [x] todo" })

  -- :Rubric enable maps the key in a buffer of any filetype.
  open({ "- [ ] todo" }, "text")
  child.cmd("Rubric enable")
  eq(buffer_map("<C-Space>", "n"), PLUG)
end

T["keymaps"]["checkbox remaps the key"] = function()
  child.g.mapleader = ","
  setup({ keymaps = { checkbox = "<leader>x" } })
  open({ "- [ ] todo", "- [ ] more" })
  eq(buffer_map("<C-Space>", "n"), nil)
  eq(buffer_map(",x", "n"), PLUG)
  eq(buffer_map(",x", "x"), PLUG)
  child.type_keys(",x")
  eq(lines(), { "- [x] todo", "- [ ] more" })
  child.type_keys("<C-Space>")
  eq(lines(), { "- [x] todo", "- [ ] more" })
  eq(has_plug("n"), true)
  eq(helpers.notifications(child), {})
end

T["keymaps"]["with <leader> are removed after a change of mapleader"] = function()
  child.g.mapleader = ","
  setup({ keymaps = { checkbox = "<leader>x" } })
  open({ "- [ ] todo" })
  eq(buffer_map(",x", "n"), PLUG)
  eq(buffer_map(",x", "x"), PLUG)
  child.g.mapleader = ";"
  child.cmd("Rubric disable")
  eq(buffer_map(",x", "n"), nil)
  eq(buffer_map(",x", "x"), nil)
  eq(helpers.notifications(child), {})
end

T["keymaps"]["checkbox = false maps no key and keeps the <Plug> mapping"] = function()
  setup({ keymaps = { checkbox = false } })
  open({ "- [ ] todo" })
  eq(buffer_map("<C-Space>", "n"), nil)
  eq(buffer_map("<C-Space>", "x"), nil)
  eq(has_plug("n"), true)
  eq(has_plug("x"), true)
  eq(helpers.notifications(child), {})

  -- A mapping of the user's to <Plug>(rubric-checkbox) toggles.
  child.cmd("nmap gX " .. PLUG)
  child.type_keys("gX")
  eq(lines(), { "- [x] todo" })
end

T["keymaps"]["of a later setup() apply to the buffers rendered already"] = function()
  open({ "- [ ] todo" })
  eq(buffer_map("<C-Space>", "n"), PLUG)
  setup({ keymaps = { checkbox = "gX" } })
  eq(buffer_map("<C-Space>", "n"), nil)
  eq(buffer_map("gX", "n"), PLUG)
  setup({ keymaps = { checkbox = false } })
  eq(buffer_map("gX", "n"), nil)
  setup({})
  eq(buffer_map("<C-Space>", "n"), PLUG)
end

T["keymaps"]["leave a buffer-local mapping of the user's that was there before"] = function()
  open({ "- [ ] todo" }, "text")
  child.cmd("nnoremap <buffer> <C-Space> ix<Esc>")
  child.cmd("Rubric enable")
  eq(buffer_map("<C-Space>", "n"), "ix<Esc>")
  eq(buffer_map("<C-Space>", "x"), PLUG)
  child.cmd("Rubric disable")
  eq(buffer_map("<C-Space>", "n"), "ix<Esc>")
  eq(buffer_map("<C-Space>", "x"), nil)
  eq(helpers.notifications(child), {})
end

T["keymaps"]["leave a buffer-local mapping of the user's that replaced rubric's"] = function()
  open({ "- [ ] todo" })
  eq(buffer_map("<C-Space>", "n"), PLUG)
  child.cmd("nnoremap <buffer> <C-Space> ix<Esc>")
  setup({ keymaps = { checkbox = "gX" } })
  eq(buffer_map("<C-Space>", "n"), "ix<Esc>")
  eq(buffer_map("<C-Space>", "x"), nil)
  eq(buffer_map("gX", "n"), PLUG)
  setup({})
  eq(buffer_map("<C-Space>", "n"), "ix<Esc>")
  eq(buffer_map("<C-Space>", "x"), PLUG)
  eq(buffer_map("gX", "n"), nil)
  child.cmd("Rubric disable")
  eq(buffer_map("<C-Space>", "n"), "ix<Esc>")
  eq(buffer_map("<C-Space>", "x"), nil)
  eq(helpers.notifications(child), {})
end

T["keymaps"]["report a key that cannot be mapped once, and the buffer is still rendered"] = function()
  -- A mapping's left side can have 50 keys.
  local key = ("a"):rep(61)
  setup({ keymaps = { checkbox = key } })
  helpers.edit(child, CHECKBOXES)
  child.cmd("normal! 7G")
  helpers.wait(child, [[#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0]])
  eq(buffer_map(key, "n"), nil)
  open({ "- [ ] todo" })
  local notes = helpers.notifications(child)
  eq(#notes, 1)
  eq(notes[1].level, vim.log.levels.ERROR)
  eq(notes[1].msg:find('[rubric] keymaps.checkbox: cannot map "' .. key .. '": ', 1, true), 1)
end

T[":Rubric checkbox"] = MiniTest.new_set()

T[":Rubric checkbox"]["toggles the cursor line"] = function()
  open({ "- [ ] a", "- [ ] b" })
  child.cmd("normal! 2G")
  child.cmd("Rubric checkbox")
  eq(lines(), { "- [ ] a", "- [x] b" })
  eq(helpers.notifications(child), {})
end

T[":Rubric checkbox"]["toggles the lines of a range"] = function()
  open({ "- [ ] a", "- [ ] b", "- [x] c", "- [ ] d", "- [ ] e" })
  child.cmd("2,4Rubric checkbox")
  eq(lines(), { "- [ ] a", "- [x] b", "- [x] c", "- [x] d", "- [ ] e" })
  child.cmd("3Rubric checkbox")
  eq(lines(), { "- [ ] a", "- [x] b", "- [ ] c", "- [x] d", "- [ ] e" })
  child.cmd("%Rubric checkbox")
  eq(lines(), { "- [x] a", "- [x] b", "- [x] c", "- [x] d", "- [x] e" })
end

T[":Rubric checkbox"]["toggles the last Visual selection with '<,'>"] = function()
  open({ "- [ ] a", "- [ ] b", "- [ ] c" })
  child.type_keys("j", "V", "j", "<Esc>")
  child.cmd("'<,'>Rubric checkbox")
  eq(lines(), { "- [ ] a", "- [x] b", "- [x] c" })
end

T[":Rubric checkbox"]["works in a buffer that is not rendered"] = function()
  open({ "- [ ] todo" }, "text")
  child.cmd("Rubric checkbox")
  eq(lines(), { "- [x] todo" })
end

T[":Rubric checkbox"]["shows a message in a buffer that is not modifiable"] = function()
  open({ "- [ ] todo" })
  child.bo.modifiable = false
  child.cmd("Rubric checkbox")
  eq(lines(), { "- [ ] todo" })
  eq(helpers.notifications(child), { { msg = "[rubric] buffer is not modifiable", level = vim.log.levels.ERROR } })
end

T[":Rubric checkbox"]["leaves the other subcommands working with a range"] = function()
  open({ "- [ ] a", "- [ ] b" })
  child.cmd("1,2Rubric version")
  eq(helpers.notifications(child), { { msg = "[rubric] version dev", level = vim.log.levels.INFO } })
  eq(child.fn.getcompletion("'<,'>Rubric c", "cmdline"), { "checkbox" })
end

return T
