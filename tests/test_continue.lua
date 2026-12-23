-- List continuation: Enter, `o` and `O` on list items and block quotes, their <Plug> mappings,
-- the `keymaps` option and the mappings they are set over (lua/rubric/continue.lua,
-- lua/rubric/keymaps.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local ENTER = "<Plug>(rubric-list-enter)"
local BELOW = "<Plug>(rubric-list-below)"
local ABOVE = "<Plug>(rubric-list-above)"
local OFF = { list_enter = false, list_below = false, list_above = false }

local function setup(opts)
  child.lua([[require("rubric").setup(...)]], { opts })
end

-- A new buffer with `lines` and the filetype `filetype` (default: markdown, which rubric renders).
local function open(lines, filetype)
  child.cmd("enew!")
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  child.bo.filetype = filetype or "markdown"
  -- The lines are not part of the first change: an undo stops at them.
  child.lua("vim.bo.undolevels = vim.bo.undolevels")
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

-- The right side of the buffer-local mapping of `lhs` in `mode`, or nil when there is none.
local function buffer_map(lhs, mode_)
  local map = child.fn.maparg(lhs, mode_, false, true)
  if vim.tbl_isempty(map) or map.buffer ~= 1 then
    return nil
  end
  return map.rhs
end

-- The lines after typing `keys` on line `row` of a buffer with `before`.
local function typed(before, row, keys)
  open(before)
  child.api.nvim_win_set_cursor(0, { row, 0 })
  child.type_keys(unpack(keys))
  local after = lines()
  child.type_keys("<Esc>")
  return after
end

-- Expect `keys`, typed on line `row` of a buffer with `before`, to do what they do with the
-- keys of the list continuation off.
local function expect_default(before, row, keys)
  local with = typed(before, row, keys)
  setup({ keymaps = OFF })
  local without = typed(before, row, keys)
  setup({})
  eq({ before, keys, with }, { before, keys, without })
  eq(helpers.notifications(child), {})
end

T["Enter"] = MiniTest.new_set()

T["Enter"]["at the end of an item starts the next one"] = function()
  local cases = {
    { "- item", "- " },
    { "* item", "* " },
    { "+ item", "+ " },
    { "1. item", "2. " },
    { "1) item", "2) " },
    { "9. item", "10. " },
    { "- [x] item", "- [ ] " },
    { "- [ ] item", "- [ ] " },
    { "3. [-] item", "4. [ ] " },
    { "  - item", "  - " },
    { "\t* item", "\t* " },
    { "   2. item", "   3. " },
    { "-   wide", "-   " },
    { "> - item", "> - " },
    { "> > 1. item", "> > 2. " },
    { ">   - [x] item", ">   - [ ] " },
    { "- [link](url)", "- " },
    { "- [x]item", "- " },
  }
  for _, case in ipairs(cases) do
    open({ case[1] })
    child.type_keys("A", "<CR>")
    eq({ case[1], lines() }, { case[1], { case[1], case[2] } })
    eq(cursor(), { 2, #case[2] })
    eq(mode(), "i")
    child.type_keys("new", "<Esc>")
    eq(lines(), { case[1], case[2] .. "new" })
  end
  eq(helpers.notifications(child), {})
end

T["Enter"]["is mapped in Insert mode in rendered buffers only"] = function()
  open({ "- item" })
  eq(buffer_map("<CR>", "i"), ENTER)
  eq(buffer_map("o", "n"), BELOW)
  eq(buffer_map("O", "n"), ABOVE)
  eq(buffer_map("<CR>", "n"), nil)
  open({ "- item" }, "text")
  eq(buffer_map("<CR>", "i"), nil)
  eq(buffer_map("o", "n"), nil)
  eq(buffer_map("O", "n"), nil)
  child.type_keys("A", "<CR>", "x", "<Esc>", "o", "y", "<Esc>")
  eq(lines(), { "- item", "x", "y" })
end

T["Enter"]["in the middle of an item splits it"] = function()
  open({ "- one two", "- three" })
  child.api.nvim_win_set_cursor(0, { 1, 5 })
  child.type_keys("i", "<CR>")
  eq(lines(), { "- one", "- two", "- three" })
  eq(cursor(), { 2, 2 })
  eq(mode(), "i")
  child.type_keys("<Esc>")

  -- The text of a task item moves to a new, open one.
  open({ "  1. [x] done and more" })
  child.api.nvim_win_set_cursor(0, { 1, 13 })
  child.type_keys("a", "<CR>")
  eq(lines(), { "  1. [x] done ", "  2. [ ] and more" })
  eq(cursor(), { 2, 9 })
  child.type_keys("<Esc>")

  -- At the start of the text: an empty item stays behind.
  open({ "- text" })
  child.api.nvim_win_set_cursor(0, { 1, 2 })
  child.type_keys("i", "<CR>")
  eq(lines(), { "- ", "- text" })
  eq(cursor(), { 2, 2 })
end

T["Enter"]["on an empty item ends the list"] = function()
  local cases = {
    { { "- a", "- " }, { "- a", "" } },
    { { "1. a", "2. " }, { "1. a", "" } },
    { { "- [ ] a", "- [ ] " }, { "- [ ] a", "" } },
    { { "- [ ] a", "- [x]" }, { "- [ ] a", "" } },
    -- Indented, but in no other list.
    { { "  - a", "  - " }, { "  - a", "" } },
    { { "> - a", "> - " }, { "> - a", "> " } },
  }
  for _, case in ipairs(cases) do
    open(case[1])
    child.type_keys("G", "A", "<CR>")
    eq({ case[1], lines() }, case)
    eq(cursor(), { 2, #case[2][2] })
    eq(mode(), "i")
    child.type_keys("<Esc>")
  end
  eq(helpers.notifications(child), {})
end

T["Enter"]["on an empty nested item moves it one level out"] = function()
  local cases = {
    { { "- a", "  - b", "  - " }, { "- a", "  - b", "- " } },
    { { "* a", "", "    + b", "", "    + " }, { "* a", "", "    + b", "", "* " } },
    { { "1. a", "   - b", "   - ", "2. c" }, { "1. a", "   - b", "2. ", "3. c" } },
    { { "- a", "  - [x] b", "  - [ ] " }, { "- a", "  - [x] b", "- [ ] " } },
    { { "- a", "  - b", "    1. c", "    2. " }, { "- a", "  - b", "    1. c", "  - " } },
    { { "> 1) a", ">    - b", ">    - " }, { "> 1) a", ">    - b", "> 2) " } },
    -- The line above with less indentation is no item: the list is in no other.
    { { "text", "  - a", "  - " }, { "text", "  - a", "" } },
  }
  for _, case in ipairs(cases) do
    open(case[1])
    local row = case[1][#case[1]]:find("c$") and #case[1] - 1 or #case[1]
    child.api.nvim_win_set_cursor(0, { row, 0 })
    child.type_keys("A", "<CR>")
    eq({ case[1], lines() }, case)
    eq(cursor(), { row, #case[2][row] })
    eq(mode(), "i")
    child.type_keys("<Esc>")
  end
  eq(helpers.notifications(child), {})
end

T["Enter"]["renumbers the items after the new one, in that list only"] = function()
  local cases = {
    { { "1. a", "2. b", "3. c" }, { "1. a", "2. ", "3. b", "4. c" } },
    -- A list numbered lazily is numbered on from the new item.
    { { "1. a", "1. b", "1. c" }, { "1. a", "2. ", "3. b", "4. c" } },
    { { "8. a", "9. b", "10. c" }, { "8. a", "9. ", "10. b", "11. c" } },
    -- Nested lists and the list after a paragraph keep their numbers.
    {
      { "1. a", "   1. n", "   2. m", "2. b", "", "3. c", "text", "1. other" },
      { "1. a", "2. ", "   1. n", "   2. m", "3. b", "", "4. c", "text", "1. other" },
    },
    { { "1. a", "2. b", "1) c", "2) d" }, { "1. a", "2. ", "3. b", "1) c", "2) d" } },
    { { "1. a", "2. b", "- c", "3. d" }, { "1. a", "2. ", "3. b", "- c", "3. d" } },
    { { "> 1. a", "> 2. b", "2. c" }, { "> 1. a", "> 2. ", "> 3. b", "2. c" } },
    { { "- x", "  1. a", "  2. b", "- y", "  2. c" }, { "- x", "  1. a", "  2. ", "  3. b", "- y", "  2. c" } },
  }
  for _, case in ipairs(cases) do
    open(case[1])
    child.api.nvim_win_set_cursor(0, { case[1][1] == "- x" and 2 or 1, 0 })
    child.type_keys("A", "<CR>")
    eq({ case[1], lines() }, case)
    child.type_keys("<Esc>")
  end

  -- A split renumbers too.
  open({ "1. one two", "2. b" })
  child.api.nvim_win_set_cursor(0, { 1, 6 })
  child.type_keys("i", "<CR>", "<Esc>")
  eq(lines(), { "1. one", "2. two", "3. b" })
  eq(helpers.notifications(child), {})
end

T["Enter"]["continues a block quote"] = function()
  local cases = {
    { "> text", "> " },
    { "> > text", "> > " },
    { ">text", ">" },
    { "  > text", "  > " },
    { "> [!NOTE]", "> " },
    { "> ---", "> " },
  }
  for _, case in ipairs(cases) do
    open({ case[1] })
    child.type_keys("A", "<CR>", "more", "<Esc>")
    eq({ case[1], lines() }, { case[1], { case[1], case[2] .. "more" } })
  end

  open({ "> one two" })
  child.api.nvim_win_set_cursor(0, { 1, 5 })
  child.type_keys("i", "<CR>")
  eq(lines(), { "> one", "> two" })
  eq(cursor(), { 2, 2 })
  eq(helpers.notifications(child), {})
end

T["Enter"]["on an empty line of a quote removes one level"] = function()
  local cases = {
    { { "> text", "> " }, { "> text", "" } },
    { { "> text", ">" }, { "> text", "" } },
    { { "> > text", "> > " }, { "> > text", "> " } },
    { { "  > text", "  > " }, { "  > text", "" } },
  }
  for _, case in ipairs(cases) do
    open(case[1])
    child.type_keys("G", "A", "<CR>")
    eq({ case[1], lines() }, case)
    eq(cursor(), { 2, #case[2][2] })
    eq(mode(), "i")
    child.type_keys("<Esc>")
  end
  eq(helpers.notifications(child), {})
end

T["Enter"]["expands an abbreviation, in a list and outside"] = function()
  child.cmd("iabbrev teh the")
  open({ "- a", "text" })
  child.type_keys("A", " teh", "<CR>", "teh", "<Esc>")
  eq(lines(), { "- a the", "- the", "text" })
  child.type_keys("G", "A", " teh", "<CR>", "x", "<Esc>")
  eq(lines(), { "- a the", "- the", "text the", "x" })
end

T["Enter"]["after an abbreviation that fails works the next time"] = function()
  child.cmd([[iabbrev <expr> zz execute('throw "boom"')]])
  child.cmd("iabbrev teh the")
  open({ "- a" })
  -- The error drops the keys that follow, and type_keys() throws it.
  pcall(child.type_keys, "A", " zz", "<CR>")
  child.type_keys("<Esc>")
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "- a" })
  child.type_keys("A", " teh", "<CR>", "teh", "<Esc>")
  eq(lines(), { "- a the", "- the" })
end

T["Enter"]["continues the list during a completion without a popup menu"] = function()
  child.o.completeopt = "menu"
  open({ "uniqueword", "- uniq" })
  child.type_keys("G", "A", "<C-n>")
  eq(mode(), "ic")
  eq(child.fn.pumvisible(), 0)
  child.type_keys("<CR>", "x", "<Esc>")
  eq(lines(), { "uniqueword", "- uniqueword", "- x" })
  eq(helpers.notifications(child), {})
end

T["Enter"]["takes a number of up to 9 digits"] = function()
  open({ "999999998. a", "5. b" })
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "999999998. a", "999999999. ", "1000000000. b" })
  open({ "999999999. a" })
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "999999999. a", "1000000000. " })

  -- A longer number is no marker of a list.
  expect_default({ "1234567890. a" }, 1, { "A", "<CR>", "x" })
  expect_default({ "999999999999999. a" }, 1, { "A", "<CR>", "x" })
  expect_default({ "1234567890) a" }, 1, { "o", "x" })
end

T["Enter"]["continues the list with the popup menu open and no entry selected"] = function()
  child.o.completeopt = "menuone,noselect"
  open({ "- foobar", "- foobaz", "- foo" })
  child.type_keys("G", "A", "<C-n>")
  eq(child.fn.pumvisible(), 1)
  eq(child.fn.complete_info({ "selected" }).selected, -1)
  child.type_keys("<CR>")
  eq(child.fn.pumvisible(), 0)
  eq(mode(), "i")
  child.type_keys("x", "<Esc>")
  eq(lines(), { "- foobar", "- foobaz", "- foo", "- x" })
  -- One undo step, as without the menu.
  child.type_keys("u")
  eq(lines(), { "- foobar", "- foobaz", "- foo" })

  -- Outside a list the key is the one without rubric.
  expect_default({ "foobar", "foobaz", "foo" }, 3, { "A", "<C-n>", "<CR>", "x" })
  eq(helpers.notifications(child), {})
end

T["Enter"]["keeps the zeros before a number"] = function()
  open({ "01. a", "02. b", "3. c" })
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "01. a", "02. ", "03. b", "04. c" })
  open({ "08. a", "09. b" })
  child.type_keys("G", "o", "<Esc>", "gg", "O", "<Esc>")
  eq(lines(), { "08. ", "09. a", "10. b", "11. " })
  open({ "007) a" })
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "007) a", "008) " })
  -- A lone zero is a number, not padding.
  open({ "0. a", "1. b" })
  child.type_keys("G", "A", "<CR>", "<Esc>")
  eq(lines(), { "0. a", "1. b", "2. " })
  eq(helpers.notifications(child), {})
end

T["Enter"]["reads a checkbox as the checkbox toggle does"] = function()
  -- Brackets with something else between them are text.
  open({ "1. [A] Smith" })
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "1. [A] Smith", "2. " })
  open({ "- [A] " })
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "- [A] ", "- " })

  -- A state of the options is a checkbox, also a longer one.
  setup({ checkboxes = { cycle = { " ", "wip", "x" } } })
  open({ "- [wip] a" })
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "- [wip] a", "- [ ] " })
  child.type_keys("k", "o", "<Esc>")
  eq(lines(), { "- [wip] a", "- [ ] ", "- [ ] " })
  eq(helpers.notifications(child), {})
end

T["Enter"]["passes over a quote in an item"] = function()
  open({ "- parent", "  > note", "  - child", "  - " })
  child.type_keys("G", "A", "<CR>", "<Esc>")
  eq(lines(), { "- parent", "  > note", "  - child", "- " })

  open({ "1. a", "   > note", "2. b", "> 3. c" })
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "1. a", "2. ", "   > note", "3. b", "> 3. c" })

  -- A quote that is not in the item ends the list, and an item in it is no parent.
  open({ "- a", "> - q", "  - b", "  - " })
  child.type_keys("G", "A", "<CR>", "<Esc>")
  eq(lines(), { "- a", "> - q", "  - b", "" })
  eq(helpers.notifications(child), {})
end

T["o and O"] = MiniTest.new_set()

T["o and O"]["start a new item below or above"] = function()
  local cases = {
    { "- item", "- ", "- " },
    { "* item", "* ", "* " },
    { "1. item", "2. ", "1. " },
    { "4) item", "5) ", "4) " },
    { "- [x] item", "- [ ] ", "- [ ] " },
    { "  + item", "  + ", "  + " },
    { "> - item", "> - ", "> - " },
    { "> text", "> ", "> " },
    { "> > text", "> > ", "> > " },
    -- An empty item is one too.
    { "- ", "- ", "- " },
  }
  for _, case in ipairs(cases) do
    local item, below, above = case[1], case[2], case[3]
    open({ item })
    child.type_keys("o")
    eq({ item, lines() }, { item, { item, below } })
    eq(cursor(), { 2, #below })
    eq(mode(), "i")
    child.type_keys("new", "<Esc>")
    eq(lines(), { item, below .. "new" })

    open({ item })
    child.type_keys("O")
    -- An ordered item below the new one gets the next number.
    local moved = item:gsub("^1%.", "2."):gsub("^4%)", "5)")
    eq({ item, lines() }, { item, { above, moved } })
    eq(cursor(), { 1, #above })
    eq(mode(), "i")
    child.type_keys("new", "<Esc>")
    eq(lines(), { above .. "new", moved })
  end
  eq(helpers.notifications(child), {})
end

T["o and O"]["renumber the items after the new one"] = function()
  open({ "1. a", "2. b", "3. c", "", "text", "1. other" })
  child.type_keys("o", "<Esc>")
  eq(lines(), { "1. a", "2. ", "3. b", "4. c", "", "text", "1. other" })
  child.type_keys("G", "O", "<Esc>")
  eq(lines(), { "1. a", "2. ", "3. b", "4. c", "", "text", "1. ", "2. other" })
  child.type_keys("3G", "O", "<Esc>")
  eq(lines(), { "1. a", "2. ", "3. ", "4. b", "5. c", "", "text", "1. ", "2. other" })
  eq(helpers.notifications(child), {})
end

T["o and O"]["after CTRL-O in Insert mode start a new item"] = function()
  open({ "- a" })
  child.type_keys("A", "<C-o>", "o")
  eq(lines(), { "- a", "- " })
  eq(cursor(), { 2, 2 })
  eq(mode(), "i")
  child.type_keys("new", "<Esc>")
  eq(lines(), { "- a", "- new" })
  -- The new item and its text are one undo step.
  child.type_keys("u")
  eq(lines(), { "- a" })

  open({ "1. a", "2. b" })
  child.type_keys("A", "<C-o>", "O", "new", "<Esc>")
  eq(lines(), { "1. new", "2. a", "3. b" })
  child.type_keys("j", "0", "i", "<C-o>", "o", "more", "<Esc>")
  eq(lines(), { "1. new", "2. a", "3. more", "4. b" })

  -- Outside a list, and with a count, the keys are the ones without rubric.
  open({ "plain" })
  child.type_keys("A", "<C-o>", "o", "new", "<Esc>")
  eq(lines(), { "plain", "new" })
  expect_default({ "plain" }, 1, { "A", "<C-o>", "o", "new", "<Esc>" })
  expect_default({ "plain" }, 1, { "A", "<C-o>", "O", "new", "<Esc>" })
  expect_default({ "plain" }, 1, { "A", "<C-o>", "2o", "new", "<Esc>" })
  expect_default({ "- a" }, 1, { "A", "<C-o>", "2o", "new", "<Esc>" })
  expect_default({ "- a" }, 1, { "i", "<C-o>", "3O", "new", "<Esc>" })
  -- So is a mapping of the key.
  child.cmd("nnoremap o ox<Esc>")
  expect_default({ "plain" }, 1, { "A", "<C-o>", "o" })
  expect_default({ "plain" }, 1, { "A", "<C-o>", "2o" })
  eq(lines(), { "plain", "x", "x" })
  eq(helpers.notifications(child), {})
end

T["o and O"]["with a count do what they do without rubric"] = function()
  expect_default({ "- item", "- more" }, 1, { "2o", "x", "<Esc>" })
  expect_default({ "- item", "- more" }, 2, { "3O", "x", "<Esc>" })
end

T["default"] = MiniTest.new_set()

T["default"]["is kept outside lists and quotes"] = function()
  local buffers = {
    { "plain text", "more" },
    { "# Heading" },
    { "", "" },
    { "  indented text" },
    -- Thematic breaks, and text that only looks like a marker.
    { "- - -" },
    { "***" },
    { "___" },
    { "---" },
    { "**bold** text" },
    { "-->" },
    { "1.5 is a number" },
    { "2024" },
    { "-item" },
    -- The text of an item on a line of its own.
    { "- item", "  its text" },
  }
  for _, buffer in ipairs(buffers) do
    local row = #buffer
    expect_default(buffer, row, { "A", "<CR>", "x" })
    expect_default(buffer, row, { "o", "x" })
    expect_default(buffer, row, { "O", "x" })
  end
end

T["default"]["is kept with 'autoindent' and in Replace mode"] = function()
  child.o.autoindent = true
  expect_default({ "  indented text" }, 1, { "A", "<CR>", "x" })
  expect_default({ "  indented text" }, 1, { "o", "x" })
  expect_default({ "- item" }, 1, { "$", "R", "<CR>", "x" })
  expect_default({ "plain" }, 1, { "R", "<CR>", "x" })
end

T["default"]["is kept in fenced code blocks"] = function()
  local buffers = {
    { "```", "- item", "```" },
    { "~~~sh", "1. item", "> quote", "~~~" },
    { "````", "```", "- item", "````" },
    { "", "  ```", "  - item", "  ```" },
    { "> ```", "> - item", "> ```" },
    -- A block that is not closed runs to the end.
    { "```lua", "- item" },
  }
  for _, buffer in ipairs(buffers) do
    for row = 1, #buffer do
      expect_default(buffer, row, { "A", "<CR>", "x" })
      expect_default(buffer, row, { "o", "x" })
      expect_default(buffer, row, { "O", "x" })
    end
  end
end

T["default"]["is kept for a marker that ends the line"] = function()
  local buffers = {
    { "The war ended in", "1945." },
    { "Heading", "-" },
    { "1. a", "2." },
    { "- a", "  *" },
    { "7)" },
  }
  for _, buffer in ipairs(buffers) do
    local row = #buffer
    expect_default(buffer, row, { "A", "<CR>", "x" })
    expect_default(buffer, row, { "o", "x" })
    expect_default(buffer, row, { "O", "x" })
  end
  open({ "The war ended in", "1945." })
  child.type_keys("G", "A", "<CR>", "<Esc>")
  eq(lines(), { "The war ended in", "1945.", "" })

  -- In a quote the line is text of the quote.
  open({ "> -" })
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "> -", "> " })
  -- The empty item rubric starts ends the list.
  open({ "- a" })
  child.type_keys("A", "<CR>", "<CR>", "<Esc>")
  eq(lines(), { "- a", "" })
  eq(helpers.notifications(child), {})
end

T["default"]["is kept in a prompt buffer"] = function()
  child.cmd("enew!")
  child.lua([[
    vim.bo.buftype = "prompt"
    vim.fn.prompt_setprompt(0, "> ")
    vim.fn.prompt_setcallback(0, function(text)
      _G.submitted = text
    end)
    vim.bo.filetype = "markdown"
  ]])
  eq(buffer_map("<CR>", "i"), ENTER)
  child.type_keys("A", "hello", "<CR>")
  eq(child.lua_get("_G.submitted"), "hello")
  child.type_keys("- item", "<CR>")
  eq(child.lua_get("_G.submitted"), "- item")
  child.type_keys("<Esc>")
  local before = lines()
  child.type_keys("k", "o", "<Esc>")
  setup({ keymaps = OFF })
  local after = lines()
  child.cmd("undo")
  eq(lines(), before)
  child.type_keys("o", "<Esc>")
  eq(lines(), after)
end

T["default"]["is kept in a code block that starts on the line of an item"] = function()
  local block = { "- ```lua", "  - in code", "  ```", "- next" }
  for row = 1, 3 do
    expect_default(block, row, { "A", "<CR>", "x" })
    expect_default(block, row, { "o", "x" })
    expect_default(block, row, { "O", "x" })
  end
  -- The block ends at its closing fence.
  open(block)
  child.type_keys("G", "A", "<CR>", "<Esc>")
  eq(lines(), { "- ```lua", "  - in code", "  ```", "- next", "- " })

  open({ "1. - ~~~", "     - in code", "     ~~~", "2. next", "> - ```", ">   1. in code" })
  child.type_keys("4G", "o", "<Esc>")
  eq(lines()[5], "3. ")
  expect_default({ "1. - ~~~", "     - in code" }, 2, { "A", "<CR>", "x" })
  expect_default({ "> - ```", ">   1. in code" }, 2, { "A", "<CR>", "x" })
  -- A fence after a marker closes no block.
  expect_default({ "```", "- ```", "- in code" }, 3, { "A", "<CR>", "x" })
  eq(helpers.notifications(child), {})
end

T["default"]["ends where the code block ends"] = function()
  open({ "```", "- code", "```", "- item", "~~~", "```", "~~~", "- last", "`code` ```", "1. one" })
  child.type_keys("4G", "A", "<CR>", "<Esc>")
  eq(lines()[5], "- ")
  child.type_keys("9G", "o", "<Esc>")
  eq(lines()[10], "- ")
  child.type_keys("G", "o", "<Esc>")
  eq(lines()[13], "2. ")
end

T["default"]["is kept with the cursor before the text of an item"] = function()
  local keys = {
    { "I", "<CR>", "x" },
    { "0", "i", "<CR>", "x" },
    { "0", "a", "<CR>", "x" },
  }
  for _, case in ipairs(keys) do
    expect_default({ "  - item" }, 1, case)
    expect_default({ "12. [ ] item" }, 1, case)
    expect_default({ "> quote" }, 1, { "0", "i", "<CR>", "x" })
  end
  -- In the checkbox.
  expect_default({ "- [ ] item" }, 1, { "0", "3l", "i", "<CR>", "x" })
end

T["default"]["is kept after CTRL-X"] = function()
  for _, buffer in ipairs({ { "plain" }, { "- item" } }) do
    expect_default(buffer, 1, { "A", "<C-x>", "<CR>", "x" })
  end
  eq(child.v.errmsg, "")
end

T["default"]["is kept in a buffer that is not modifiable"] = function()
  open({ "- item" })
  child.bo.modifiable = false
  -- The keys fail as they do without rubric: E21.
  eq(pcall(child.type_keys, "A", "<CR>"), false)
  child.type_keys("<Esc>")
  eq(pcall(child.type_keys, "o"), false)
  eq(pcall(child.type_keys, "O"), false)
  eq(lines(), { "- item" })
end

T["other mappings"] = MiniTest.new_set()

-- <F5> starts a completion with two entries at the cursor.
local function map_complete()
  child.lua([[
    vim.keymap.set("i", "<F5>", function()
      vim.fn.complete(vim.fn.col("."), { "alpha", "beta" })
    end)
  ]])
end

T["other mappings"]["Enter accepts an entry of the popup menu"] = function()
  map_complete()
  child.o.completeopt = "menu,menuone,noselect"
  open({ "- " })
  child.type_keys("A", "<F5>")
  eq(child.fn.pumvisible(), 1)
  -- An entry chosen with the arrow keys is accepted, and no line is added.
  child.type_keys("<Down>", "<Down>", "<CR>")
  eq(child.fn.pumvisible(), 0)
  eq(lines(), { "- beta" })
  eq(mode(), "i")
  -- The menu is gone: Enter continues the list.
  child.type_keys("<CR>", "<Esc>")
  eq(lines(), { "- beta", "- " })

  for _, buffer in ipairs({ { "- " }, { "text" } }) do
    expect_default(buffer, 1, { "A", "<F5>", "<C-n>", "<CR>", "x" })
    expect_default(buffer, 1, { "A", "<F5>", "<Down>", "<CR>", "x" })
  end
end

T["other mappings"]["a buffer-local mapping set before rubric's runs where rubric has nothing to do"] = function()
  open({ "text", "- item" }, "text")
  -- Like the mapping of an autopairs plugin: an expression, in Lua.
  child.lua([[
    _G.calls = 0
    vim.keymap.set("i", "<CR>", function()
      _G.calls = _G.calls + 1
      return "<CR>!"
    end, { buffer = true, expr = true, desc = "theirs" })
  ]])
  child.cmd("nnoremap <buffer> o ox<Esc>")
  child.cmd("Rubric enable")
  eq(buffer_map("<CR>", "i"), ENTER)
  eq(buffer_map("o", "n"), BELOW)

  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "text", "!", "- item" })
  eq(child.lua_get("_G.calls"), 1)
  child.type_keys("o")
  eq(lines(), { "text", "!", "x", "- item" })
  eq(mode(), "n")
  child.type_keys("2o")
  eq(lines(), { "text", "!", "x", "x", "x", "- item" })

  -- In a list rubric's keys work.
  child.type_keys("G", "A", "<CR>", "<Esc>", "o", "<Esc>")
  eq(lines(), { "text", "!", "x", "x", "x", "- item", "- ", "- " })
  eq(child.lua_get("_G.calls"), 1)

  -- The mappings are back when rubric stops rendering, as they were.
  child.cmd("Rubric disable")
  local map = child.lua([[
    local map = vim.fn.maparg("<CR>", "i", false, true)
    return { buffer = map.buffer, expr = map.expr, desc = map.desc, callback = type(map.callback) }
  ]])
  eq(map, { buffer = 1, expr = 1, desc = "theirs", callback = "function" })
  eq(buffer_map("o", "n"), "ox<Esc>")
  eq(child.fn.maparg("<Plug>(rubric-fallback-list_enter)", "i"), "")
  eq(child.fn.maparg("<Plug>(rubric-fallback-list_below)", "n"), "")
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines()[8], "- ")
  eq(lines()[9], "!")
  eq(child.lua_get("_G.calls"), 2)
  eq(helpers.notifications(child), {})
end

T["other mappings"]["a buffer-local mapping is kept over setup() and a change of the key"] = function()
  open({ "text" }, "text")
  child.cmd("inoremap <buffer> <CR> <CR>!")
  child.cmd("Rubric enable")
  setup({})
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "text", "!" })
  setup({ keymaps = { list_enter = "<C-j>" } })
  eq(buffer_map("<CR>", "i"), "<CR>!")
  eq(buffer_map("<C-J>", "i"), ENTER)
  setup({ keymaps = { list_enter = false } })
  eq(buffer_map("<CR>", "i"), "<CR>!")
  eq(buffer_map("<C-J>", "i"), nil)
  eq(helpers.notifications(child), {})
end

T["other mappings"]["a buffer-local mapping set over rubric's is left alone"] = function()
  open({ "- item" })
  child.cmd("inoremap <buffer> <CR> <CR>!")
  child.cmd("Rubric disable")
  eq(buffer_map("<CR>", "i"), "<CR>!")
  eq(buffer_map("o", "n"), nil)
end

T["other mappings"]["a global mapping runs where rubric has nothing to do, also one set later"] = function()
  open({ "text", "- item" })
  child.lua([[
    _G.calls = 0
    vim.keymap.set("i", "<CR>", function()
      _G.calls = _G.calls + 1
      return "<CR>?"
    end, { expr = true })
  ]])
  child.cmd("nnoremap O Oy<Esc>")
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "text", "?", "- item" })
  eq(child.lua_get("_G.calls"), 1)
  child.type_keys("O")
  eq(lines(), { "text", "y", "?", "- item" })
  child.type_keys("G", "A", "<CR>", "<Esc>", "O", "<Esc>")
  eq(lines(), { "text", "y", "?", "- item", "- ", "- " })
  eq(child.lua_get("_G.calls"), 1)

  -- Without the global mapping the key is the built-in one again.
  child.cmd("iunmap <CR>")
  child.type_keys("gg", "A", "<CR>", "<Esc>")
  eq(lines(), { "text", "", "y", "?", "- item", "- ", "- " })
  eq(helpers.notifications(child), {})
end

T["other mappings"]["a mapping that calls the <Plug> back does not loop"] = function()
  open({ "text", "- item" })
  -- As a completion plugin does: its own Enter, then the mapping it found on the key.
  child.lua([[
    _G.calls = 0
    vim.keymap.set("i", "<CR>", function()
      _G.calls = _G.calls + 1
      vim.api.nvim_feedkeys(vim.keycode("<Plug>(rubric-list-enter)"), "m", false)
    end, { buffer = true })
  ]])
  child.type_keys("A", "<CR>", "a", "<Esc>")
  eq(lines(), { "text", "a", "- item" })
  eq(child.lua_get("_G.calls"), 1)

  -- rubric sets its key over that mapping, and falls back to it.
  setup({})
  eq(buffer_map("<CR>", "i"), ENTER)
  child.type_keys("A", "<CR>", "b", "<CR>", "c", "<Esc>")
  eq(lines(), { "text", "a", "b", "c", "- item" })
  eq(child.lua_get("_G.calls"), 3)
  child.type_keys("G", "A", "<CR>", "<Esc>")
  eq(lines(), { "text", "a", "b", "c", "- item", "- " })
  eq(child.lua_get("_G.calls"), 3)

  -- A global mapping to the <Plug> itself.
  setup({ keymaps = { list_enter = false } })
  child.cmd("iunmap <buffer> <CR>")
  child.cmd("imap <CR> " .. ENTER)
  setup({})
  child.type_keys("gg", "A", "<CR>", "d", "<Esc>")
  eq(lines(), { "text", "d", "a", "b", "c", "- item", "- " })
  eq(helpers.notifications(child), {})
end

T["other mappings"]["run for each key typed ahead"] = function()
  open({ "" }, "text")
  child.cmd("inoremap <buffer> <CR> <X><CR>")
  child.cmd("Rubric enable")
  eq(buffer_map("<CR>", "i"), ENTER)
  -- One call: the keys are in the typeahead together, as those of a macro.
  child.type_keys("ia<CR>b<CR>c<CR>d<CR>e<Esc>")
  eq(lines(), { "a<X>", "b<X>", "c<X>", "d<X>", "e" })

  open({ "text" })
  child.cmd("nnoremap o ox<Esc>")
  child.type_keys("ooo")
  eq(lines(), { "text", "x", "x", "x" })
  child.cmd("normal ooo")
  eq(lines(), { "text", "x", "x", "x", "x", "x", "x" })
  eq(helpers.notifications(child), {})
end

T["other mappings"]["a mapping that feeds the <Plug> back after the typeahead does not loop"] = function()
  open({ "" }, "text")
  child.lua([[
    _G.calls = 0
    vim.keymap.set("i", "<CR>", function()
      _G.calls = _G.calls + 1
      vim.api.nvim_feedkeys(vim.keycode("<Plug>(rubric-list-enter)"), "m", false)
    end, { buffer = true })
  ]])
  child.cmd("Rubric enable")
  eq(buffer_map("<CR>", "i"), ENTER)
  -- The mapping runs for each Enter. Its keys come after the ones typed ahead.
  child.type_keys("ia<CR>b<CR>c")
  child.type_keys("<Esc>")
  eq(lines(), { "abc", "", "" })
  -- The first <Plug> it fed comes after the `c`: it reads as a key typed ahead, and runs the
  -- mapping once more.
  eq(child.lua_get("_G.calls"), 3)

  -- A mapping that feeds the <Plug> twice gets the built-in key twice.
  open({ "" }, "text")
  child.lua([[
    _G.calls = 0
    vim.keymap.set("i", "<CR>", function()
      _G.calls = _G.calls + 1
      vim.api.nvim_feedkeys(vim.keycode("<Plug>(rubric-list-enter)<Plug>(rubric-list-enter)"), "m", false)
    end, { buffer = true })
  ]])
  child.cmd("Rubric enable")
  child.type_keys("i", "<CR>", "<Esc>")
  eq(lines(), { "", "", "" })
  eq(child.lua_get("_G.calls"), 1)
  eq(helpers.notifications(child), {})
end

T["other mappings"]["a mapping that calls the <Plug> back by another mapping ends"] = function()
  open({ "" }, "text")
  -- The <Plug> comes after the key typed ahead, which runs the mapping again. Nothing happens
  -- before the <Plug> that this one feeds: that ends it.
  child.lua([[
    _G.calls = 0
    vim.keymap.set("i", "<Plug>(later)", function()
      vim.api.nvim_feedkeys(vim.keycode("<Plug>(rubric-list-enter)"), "m", false)
    end)
    vim.keymap.set("i", "<CR>", function()
      _G.calls = _G.calls + 1
      vim.api.nvim_feedkeys(vim.keycode("<Plug>(later)"), "m", false)
    end, { buffer = true })
  ]])
  child.cmd("Rubric enable")
  child.type_keys("ia<CR>b")
  child.type_keys("<Esc>")
  eq(lines(), { "ab", "" })
  eq(child.lua_get("_G.calls"), 2)
  -- The next key runs the mapping again, once.
  child.type_keys("o", "<CR>", "<Esc>")
  eq(lines(), { "ab", "", "", "" })
  eq(child.lua_get("_G.calls"), 3)
  eq(helpers.notifications(child), {})
end

T["other mappings"]["a mapping that edits the buffer before it calls the <Plug> does not loop"] = function()
  open({ "text" }, "text")
  child.cmd("imap <buffer> <CR> !" .. ENTER)
  child.cmd("Rubric enable")
  eq(buffer_map("<CR>", "i"), ENTER)
  child.type_keys("Aa<CR>b<CR>c<Esc>")
  eq(lines(), { "texta!", "b!", "c" })

  open({ "text" })
  child.cmd("imap <CR> ?" .. ENTER .. "?" .. ENTER)
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "text?", "?", "" })
  eq(helpers.notifications(child), {})
end

-- The lines, the cursor and the mode after typing each of `batches` at once, with the keys of
-- the list continuation on (the default) or off.
local function batched(before, batches, keymaps)
  setup({ keymaps = keymaps })
  open(before)
  for _, batch in ipairs(batches) do
    child.type_keys(batch)
  end
  local state = { lines = lines(), cursor = cursor(), mode = mode() }
  child.type_keys("<Esc>")
  return state
end

T["other mappings"]["leave the keys typed ahead to a command that waits for one"] = function()
  -- CTRL-R takes the name of its register from the keys that follow the mapping's.
  child.cmd("inoremap <CR> <CR>")
  child.fn.setreg("a", "pasted")
  eq(batched({ "plain" }, { "A<CR><C-r>", "a" }), batched({ "plain" }, { "A<CR><C-r>", "a" }, OFF))
  eq(lines(), { "plain", "pasted" })
  child.cmd("iunmap <CR>")

  -- So does `f`.
  child.cmd("nnoremap o ox<Esc>")
  eq(batched({ "plain x" }, { "o0f", "x" }), batched({ "plain x" }, { "o0f", "x" }, OFF))
  eq(lines(), { "plain x", "x" })
  eq(cursor(), { 2, 0 })
  child.cmd("nunmap o")
  eq(batched({ "a x", "- b x" }, { "o0f", "x" }), batched({ "a x", "- b x" }, { "o0f", "x" }, OFF))

  -- And a mapping that reads a key itself.
  setup({})
  open({ "plain" }, "text")
  child.cmd("nnoremap <buffer> o <Cmd>let g:c = getcharstr()<CR>")
  child.cmd("Rubric enable")
  eq(buffer_map("o", "n"), BELOW)
  child.type_keys("oz")
  eq(child.g.c, "z")
  eq(lines(), { "plain" })
  eq(mode(), "n")
  eq(helpers.notifications(child), {})
end

T["other mappings"]["run for each run of a macro"] = function()
  open({ "" })
  child.cmd("inoremap <CR> !<CR>")
  child.type_keys("qq", "A", "x", "<CR>", "<Esc>", "q")
  child.type_keys("249@q")
  local expected = {}
  for index = 1, 250 do
    expected[index] = "x!"
  end
  expected[251] = ""
  eq(lines(), expected)
  eq(helpers.notifications(child), {})
end

T["undo"] = MiniTest.new_set()

T["undo"]["takes back a continuation and its text in one step"] = function()
  local cases = {
    { { "- a", "- b" }, 1, { "A", "<CR>", "text", "<Esc>" }, { "- a", "- text", "- b" } },
    { { "1. a", "2. b", "3. c" }, 1, { "A", "<CR>", "text", "<Esc>" }, { "1. a", "2. text", "3. b", "4. c" } },
    { { "- one two" }, 1, { "4l", "i", "<CR>", "x", "<Esc>" }, { "- on", "- xe two" } },
    { { "- a", "  - " }, 2, { "A", "<CR>", "text", "<Esc>" }, { "- a", "- text" } },
    { { "- a", "- " }, 2, { "A", "<CR>", "text", "<Esc>" }, { "- a", "text" } },
    { { "> a", "> " }, 2, { "A", "<CR>", "text", "<Esc>" }, { "> a", "text" } },
    { { "- [x] a" }, 1, { "o", "text", "<Esc>" }, { "- [x] a", "- [ ] text" } },
    { { "1. a", "2. b" }, 1, { "o", "text", "<Esc>" }, { "1. a", "2. text", "3. b" } },
    { { "1. a", "2. b" }, 1, { "O", "text", "<Esc>" }, { "1. text", "2. a", "3. b" } },
    { { "> a" }, 1, { "O", "text", "<Esc>" }, { "> text", "> a" } },
  }
  for _, case in ipairs(cases) do
    local before, row, keys, after = case[1], case[2], case[3], case[4]
    open(before)
    child.api.nvim_win_set_cursor(0, { row, 0 })
    child.type_keys(unpack(keys))
    eq({ before, lines() }, { before, after })
    child.type_keys("u")
    eq({ keys, lines() }, { keys, before })
    child.type_keys("<C-r>")
    eq({ keys, lines() }, { keys, after })
  end
  eq(helpers.notifications(child), {})
end

T["keymaps"] = MiniTest.new_set()

T["keymaps"]["false turns each key off"] = function()
  setup({ keymaps = { list_enter = false } })
  open({ "- item" })
  eq(buffer_map("<CR>", "i"), nil)
  eq(buffer_map("o", "n"), BELOW)
  eq(buffer_map("O", "n"), ABOVE)
  child.type_keys("A", "<CR>", "x", "<Esc>")
  eq(lines(), { "- item", "x" })

  setup({ keymaps = { list_below = false } })
  eq(buffer_map("<CR>", "i"), ENTER)
  eq(buffer_map("o", "n"), nil)
  eq(buffer_map("O", "n"), ABOVE)
  child.type_keys("gg", "o", "y", "<Esc>")
  eq(lines(), { "- item", "y", "x" })

  setup({ keymaps = { list_above = false } })
  eq(buffer_map("<CR>", "i"), ENTER)
  eq(buffer_map("o", "n"), BELOW)
  eq(buffer_map("O", "n"), nil)
  child.type_keys("gg", "O", "z", "<Esc>")
  eq(lines(), { "z", "- item", "y", "x" })

  setup({ keymaps = OFF })
  eq(buffer_map("<CR>", "i"), nil)
  eq(buffer_map("o", "n"), nil)
  eq(buffer_map("O", "n"), nil)
  -- The <Plug> mappings stay.
  eq(child.lua_get("vim.fn.maparg(...) ~= ''", { ENTER, "i" }), true)
  eq(child.lua_get("vim.fn.maparg(...) ~= ''", { BELOW, "n" }), true)
  eq(child.lua_get("vim.fn.maparg(...) ~= ''", { ABOVE, "n" }), true)
  eq(helpers.notifications(child), {})
end

T["keymaps"]["move the helpers to other keys"] = function()
  child.g.mapleader = ","
  setup({ keymaps = { list_enter = "<C-j>", list_below = "<leader>o", list_above = "<leader>O" } })
  open({ "1. item", "text" })
  eq(buffer_map("<CR>", "i"), nil)
  eq(buffer_map("o", "n"), nil)
  eq(buffer_map("O", "n"), nil)
  eq(buffer_map("<C-J>", "i"), ENTER)
  eq(buffer_map(",o", "n"), BELOW)
  eq(buffer_map(",O", "n"), ABOVE)

  child.type_keys("A", "<C-j>", "a", "<Esc>", ",o", "b", "<Esc>", ",O", "c", "<Esc>")
  eq(lines(), { "1. item", "2. a", "3. c", "4. b", "text" })
  -- The built-in keys are the built-in ones.
  child.type_keys("A", "<CR>", "d", "<Esc>", "o", "e", "<Esc>", "O", "f", "<Esc>")
  eq(lines(), { "1. item", "2. a", "3. c", "d", "f", "e", "4. b", "text" })
  -- Outside a list the new key does what it does when it is not mapped: CTRL-J starts a line.
  child.type_keys("G", "A", "<C-j>", "g", "<Esc>")
  eq(lines(), { "1. item", "2. a", "3. c", "d", "f", "e", "4. b", "text", "g" })
  eq(helpers.notifications(child), {})
end

T["keymaps"]["are removed by :Rubric disable and set again by :Rubric enable"] = function()
  open({ "- item" })
  child.cmd("Rubric disable")
  eq(buffer_map("<CR>", "i"), nil)
  eq(buffer_map("o", "n"), nil)
  eq(buffer_map("O", "n"), nil)
  child.type_keys("A", "<CR>", "x", "<Esc>", "o", "y", "<Esc>", "O", "z", "<Esc>")
  eq(lines(), { "- item", "x", "z", "y" })
  child.cmd("Rubric enable")
  eq(buffer_map("<CR>", "i"), ENTER)
  eq(buffer_map("o", "n"), BELOW)
  eq(buffer_map("O", "n"), ABOVE)
  eq(helpers.notifications(child), {})
end

T["<Plug>"] = MiniTest.new_set()

T["<Plug>"]["mappings work when mapped by hand, in any buffer"] = function()
  setup({ keymaps = OFF })
  child.cmd("imap <C-j> " .. ENTER)
  child.cmd("nmap gl " .. BELOW)
  child.cmd("nmap gL " .. ABOVE)
  for _, filetype in ipairs({ "markdown", "text" }) do
    open({ "1. item", "text" }, filetype)
    child.type_keys("A", "<C-j>", "a", "<Esc>", "gl", "b", "<Esc>", "gL", "c", "<Esc>")
    eq(lines(), { "1. item", "2. a", "3. c", "4. b", "text" })
    -- Outside a list they do what Enter, `o` and `O` do.
    child.type_keys("G", "A", "<C-j>", "d", "<Esc>", "gl", "e", "<Esc>", "gL", "f", "<Esc>")
    eq(lines(), { "1. item", "2. a", "3. c", "4. b", "text", "d", "f", "e" })
    child.type_keys("2gl", "g", "<Esc>")
    eq(lines(), { "1. item", "2. a", "3. c", "4. b", "text", "d", "f", "g", "g", "e" })
  end
  eq(helpers.notifications(child), {})
end

return T
