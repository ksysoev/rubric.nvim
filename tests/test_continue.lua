-- List continuation: Enter, `o` and `O` on list items and block quotes, their <Plug> mappings,
-- the `keymaps` option and other mappings of the same keys (lua/rubric/continue.lua,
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

T["Enter"]["leaves a separate list after the end of the list alone"] = function()
  -- The lines after `1. a`, which end its list: they stay as they are.
  local ends = {
    { "", "  para", "", "5. b" },
    { "", " para", "", "5. b", "6. c" },
    { "text", "", "  para", "", "5. b" },
    { "  # H", "5. b" },
    { "  ---", "5. b" },
    { "  <div>", "5. b" },
    { "  <!-- c -->", "5. b" },
    { "", "  ```", "  code", "  ```", "5. b" },
    { "   - n", "", "  para", "", "5. b" },
    { "  - n", "", "  para", "", "5. b" },
  }
  for _, after in ipairs(ends) do
    open(vim.list_extend({ "1. a" }, after))
    child.type_keys("A", "<CR>", "<Esc>")
    eq(lines(), vim.list_extend({ "1. a", "2. " }, after))
  end

  local cases = {
    { { "> 1. a", "", "> 5. b" }, { "> 1. a", "> 2. ", "", "> 5. b" } },
    { { "> > 1. a", ">", "> > 5. b" }, { "> > 1. a", "> > 2. ", ">", "> > 5. b" } },
    -- The list ends after items that are renumbered.
    { { "1. a", "2. b", "", "  para", "", "5. c" }, { "1. a", "2. ", "3. b", "", "  para", "", "5. c" } },
    { { "> 1. a", "> 2. b", "", "> 5. c" }, { "> 1. a", "> 2. ", "> 3. b", "", "> 5. c" } },
    -- The lines of the last item are still moved.
    {
      { "8. a", "9. b", "   - n", "", "  para", "", "5. c" },
      { "8. a", "9. ", "10. b", "    - n", "", "  para", "", "5. c" },
    },
    -- These lists go on.
    { { "1. a", "", "   para", "", "2. b" }, { "1. a", "2. ", "", "   para", "", "3. b" } },
    { { "1. a", "2. b", "  lazy", "3. c" }, { "1. a", "2. ", "3. b", "  lazy", "4. c" } },
    { { "1. a", "2. b", "", "       code", "", "3. c" }, { "1. a", "2. ", "3. b", "", "       code", "", "4. c" } },
    { { "> 1. a", ">", "> 2. b" }, { "> 1. a", "> 2. ", ">", "> 3. b" } },
    { { "1. a", "2. b", "  <kbd>x</kbd> y", "3. c" }, { "1. a", "2. ", "3. b", "  <kbd>x</kbd> y", "4. c" } },
    { { "100. a", "101. b", "    # c", "102. d" }, { "100. a", "101. ", "102. b", "    # c", "103. d" } },
    -- A nested list with too little indentation is passed over, with its lines.
    { { "1. a", "  - n", "2. b" }, { "1. a", "2. ", "  - n", "3. b" } },
    { { "1. a", "  -", "  - n", "2. b" }, { "1. a", "2. ", "  -", "  - n", "3. b" } },
    {
      { "100. a", "101. b", "  - n", "", "    more", "", "102. c" },
      { "100. a", "101. ", "102. b", "  - n", "", "    more", "", "103. c" },
    },
    { { "8. a", "9. b", "  - n", "    - m", "10. c" }, { "8. a", "9. ", "10. b", "  - n", "    - m", "11. c" } },
  }
  for _, case in ipairs(cases) do
    open(case[1])
    child.type_keys("A", "<CR>", "<Esc>")
    eq({ case[1], lines() }, case)
  end
  eq(helpers.notifications(child), {})
end

T["Enter"]["keeps nested lines in an item whose number gets longer"] = function()
  -- Enter at the end of line 1 makes `9.` the tenth item. The lines after it, before and after.
  local cases = {
    { { "   - nested" }, { "    - nested" } },
    -- All the lines of the item move, blank ones and those not in it do not.
    {
      { "   text", "", "   - n", "     - deep", "  lazy", "", "10. c", "    - in c", "", "text", "   more" },
      { "    text", "", "    - n", "      - deep", "  lazy", "", "11. c", "    - in c", "", "text", "   more" },
    },
    { { "   ```make", "   a:", "   \tb", "   ```" }, { "    ```make", "    a:", "    \tb", "    ```" } },
    { { "   > quote" }, { "    > quote" } },
    -- Lines that are still in the item stay.
    { { "    - four", "        - deep" }, { "    - four", "        - deep" } },
    { { "    1. four", "       text" }, { "    1. four", "       text" } },
    { { "\t- tab", "\t\t- deep" }, { "\t- tab", "\t\t- deep" } },
    -- Indented code would become text.
    { { "", "       code" }, { "", "        code" } },
    { { "", "    text", "", "       code" }, { "", "     text", "", "        code" } },
    { { "    > - q", "", "       code" }, { "     > - q", "", "        code" } },
    { { "    10. n", "", "       code" }, { "     10. n", "", "        code" } },
    { { "", "       \tcode" }, { "", "       \tcode" } },
    -- A paragraph goes on without indentation, and the item with it. Other lines end the item.
    { { "text", "   - n" }, { "text", "    - n" } },
    { { "<https://example.com>", "   - n" }, { "<https://example.com>", "    - n" } },
    { { "# H", "   more" }, { "# H", "   more" } },
    { { "<div>", "   more" }, { "<div>", "   more" } },
    { { "10.", "   - n" }, { "10.", "   - n" } },
    { { "   # H", "text", "   - n" }, { "    # H", "text", "   - n" } },
    { { "   ```", "   x", "   ```", "text", "   - n" }, { "    ```", "    x", "    ```", "text", "   - n" } },
    { { "   - ", "text", "   - n" }, { "    - ", "text", "   - n" } },
    { { "text", "", "text", "   more" }, { "text", "", "text", "   more" } },
    { { "- x", "   more" }, { "- x", "   more" } },
    { { "", "  para", "", "   more" }, { "", "  para", "", "   more" } },
    { { "  - x", "    - y" }, { "  - x", "    - y" } },
    { { "   ```", "  text", "   more" }, { "    ```", "  text", "   more" } },
    -- A list marker in a code block is code.
    { { "   ~~~", "   - a", "  b" }, { "    ~~~", "    - a", "  b" } },
  }
  for _, case in ipairs(cases) do
    local before = vim.list_extend({ "8. a", "9. b" }, case[1])
    open(before)
    child.type_keys("A", "<CR>", "<Esc>")
    eq({ case[1], lines() }, { case[1], vim.list_extend({ "8. a", "9. ", "10. b" }, case[2]) })
    child.type_keys("u")
    eq(lines(), before)
  end

  local lists = {
    { { "8) a", "9) b", "   - n" }, { "8) a", "9) ", "10) b", "    - n" } },
    { { "8.  a", "9.  b", "    - n" }, { "8.  a", "9.  ", "10.  b", "     - n" } },
    -- The content of an item that starts with an empty line is one column after the marker.
    { { "8. a", "9.   ", "   - n" }, { "8. a", "9. ", "10.   ", "    - n" } },
    { { "> 8. a", "> 9. b", ">    - n", ">    > q" }, { "> 8. a", "> 9. ", "> 10. b", ">     - n", ">     > q" } },
    { { "98. a", "99. b", "    - n" }, { "98. a", "99. ", "100. b", "     - n" } },
    { { "08. a", "09. b", "    - n" }, { "08. a", "09. ", "10. b", "    - n" } },
    -- A list or a code block that starts on the line of the item moves with it.
    { { "8. a", "9. - b", "     - c" }, { "8. a", "9. ", "10. - b", "      - c" } },
    { { "8. a", "9. ```make", "   \tb", "   ```" }, { "8. a", "9. ", "10. ```make", "    \tb", "    ```" } },
    { { "8. a", "9. 1. b", "\t\t- c" }, { "8. a", "9. ", "10. 1. b", "\t\t - c" } },
    -- The lines of a list indented with tabs keep their levels.
    { { "98. a", "99. b", "\t10. n", "\t\t- m" }, { "98. a", "99. ", "100. b", "\t 10. n", "\t\t - m" } },
    -- The content stays at the tab stop, which is counted from the start of the line.
    { { "> 98. a", "> 99.\tb", ">       - n" }, { "> 98. a", "> 99. ", "> 100.\tb", ">       - n" } },
    { { "> 8. a", "> 9. b", ">\t - n" }, { "> 8. a", "> 9. ", "> 10. b", ">\t  - n" } },
    { { "> 8. a", "> 9. b", ">\t\t- n" }, { "> 8. a", "> 9. ", "> 10. b", ">\t\t- n" } },
    -- A blank line ends a quote.
    { { "> 8. a", "> 9. b", "", ">    - n" }, { "> 8. a", "> 9. ", "> 10. b", "", ">    - n" } },
    -- A list numbered lazily, and a number that gets shorter.
    { { "9. a", "1. b", "   - n" }, { "9. a", "10. ", "11. b", "    - n" } },
    { { "1. a", "10. b", "    - n" }, { "1. a", "2. ", "3. b", "    - n" } },
  }
  for _, case in ipairs(lists) do
    open(case[1])
    child.type_keys("A", "<CR>", "<Esc>")
    eq({ case[1], lines() }, case)
  end
  eq(helpers.notifications(child), {})
end

T["Enter"]["keeps the lines that a new item takes over in it"] = function()
  local before = { "9. one two", "   - n", "10. c", "    - m" }
  open(before)
  child.type_keys("A", "<CR>", "new", "<Esc>")
  eq(lines(), { "9. one two", "10. new", "    - n", "11. c", "    - m" })
  -- `- n` is an item of a list in the second item, as the parser reads it.
  eq(
    child.lua([[
      vim.treesitter.get_parser(0, "markdown"):parse(true)
      local node = vim.treesitter.get_node({ bufnr = 0, pos = { 2, 6 }, lang = "markdown" })
      local rows = {}
      while node do
        if node:type() == "list_item" then
          rows[#rows + 1] = (node:start())
        end
        node = node:parent()
      end
      return rows
    ]]),
    { 2, 1 }
  )
  child.type_keys("u")
  eq(lines(), before)

  -- The text of the new item is typed next: a line without indentation goes on it.
  open({ "9. a", "text", "   - n" })
  child.type_keys("A", "<CR>", "new", "<Esc>")
  eq(lines(), { "9. a", "10. new", "text", "    - n" })

  -- A split.
  open(before)
  child.api.nvim_win_set_cursor(0, { 1, 6 })
  child.type_keys("i", "<CR>", "<Esc>")
  eq(lines(), { "9. one", "10. two", "    - n", "11. c", "    - m" })

  -- An empty nested item that moves one level out.
  open({ "9. a", "   - ", "   - n" })
  child.type_keys("j", "A", "<CR>", "new", "<Esc>")
  eq(lines(), { "9. a", "10. new", "    - n" })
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

T["Enter"]["feeds no keys without an abbreviation before the cursor"] = function()
  child.cmd("iabbrev teh the")
  child.cmd("iabbrev #d define")
  -- The number of lines right after the call: 2 when the item was added in it.
  local function count_after_enter(text)
    open({ "- a" })
    -- An abbreviation is expanded in text that was typed.
    child.type_keys("A", text)
    eq(mode(), "i")
    local count = child.lua([[
      require("rubric.continue").enter()
      return vim.api.nvim_buf_line_count(0)
    ]])
    child.type_keys("<Esc>")
    return count
  end
  eq(count_after_enter(""), 2)
  eq(lines(), { "- a", "- " })
  eq(count_after_enter(" the tehx"), 2)
  -- An abbreviation is expanded first, by keys that are fed.
  eq(count_after_enter(" teh"), 1)
  eq(lines(), { "- a the", "- " })
  eq(count_after_enter(" #d"), 1)
  eq(lines(), { "- a define", "- " })
  eq(helpers.notifications(child), {})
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

T["Enter"]["after an abbreviation that reads the next key continues the list"] = function()
  child.cmd([[
    function! Eatchar(pat)
      let c = nr2char(getchar(0))
      return (c =~ a:pat) ? '' : c
    endfunction
    function! Eatcharstr(pat)
      let c = getcharstr(0)
      return (c =~ a:pat) ? '' : c
    endfunction
  ]])
  local cases = {
    [[iabbrev <silent> teh the<C-R>=Eatchar('\s')<CR>]],
    [[iabbrev <silent> teh the<C-R>=Eatcharstr('\s')<CR>]],
    -- The key is dropped, whatever it is.
    [[iabbrev <silent> teh the<C-R>=Eatchar('.')<CR>]],
    [[iabbrev <expr> teh 'the' .. Eatchar('\s')]],
  }
  for _, abbreviation in ipairs(cases) do
    child.cmd("iabclear")
    child.cmd(abbreviation)
    open({ "- a" })
    child.type_keys("A", " teh", "<CR>", "x", "<Esc>")
    eq({ abbreviation, lines() }, { abbreviation, { "- a the", "- x" } })
    -- With the next keys typed ahead, as in a macro.
    open({ "- a" })
    child.type_keys("A teh<CR>x teh<CR>y<Esc>")
    eq({ abbreviation, lines() }, { abbreviation, { "- a the", "- x the", "- y" } })
  end
  eq(helpers.notifications(child), {})
end

T["Enter"]["expands an abbreviation once"] = function()
  child.cmd("iabbrev teh the")
  child.cmd("iabbrev the THE")
  child.cmd("iabbrev foo foo foo")
  open({ "- a" })
  child.type_keys("A", " teh", "<CR>", "foo", "<CR>", "x", "<Esc>")
  eq(lines(), { "- a the", "- foo foo", "- x" })
end

T["Enter"]["expands an abbreviation that runs the event loop once"] = function()
  child.cmd([[iabbrev <expr> teh execute('sleep 20m')[1:] .. 'the']])
  child.cmd("iabbrev the THE")
  open({ "- a" })
  child.type_keys("A teh<CR>x<Esc>")
  -- The child answers during the sleep too.
  vim.wait(2000, function()
    return mode() == "n"
  end, 20)
  eq(lines(), { "- a the", "- x" })
end

T["Enter"]["after an abbreviation that ends Insert mode or changes the buffer runs no CTRL-]"] = function()
  child.cmd("iabbrev foo bar<Esc>")
  child.cmd("iabbrev teh the<Cmd>enew!<CR>")
  open({ "- a", "text" })
  -- In Normal mode CTRL-] would jump to a tag, and fail.
  child.type_keys("A foo<CR>")
  eq(mode(), "n")
  eq(lines(), { "- a bar", "text" })

  child.cmd("inoremap <C-]> mapped")
  open({ "- a" })
  child.bo.bufhidden = "hide"
  child.type_keys("A teh<CR>x<Esc>")
  eq(lines(), { "", "x" })
end

T["Enter"]["after an abbreviation leaves the mappings of CTRL-] as they were"] = function()
  child.cmd("iabbrev teh the")
  child.cmd([[iabbrev <expr> zz execute('throw "boom"')]])
  -- Without leftovers, no longer mapping makes a typed CTRL-] wait.
  local function mapped()
    return child.fn.mapcheck("<C-]><Plug>", "i") .. child.fn.mapcheck("<C-]><Plug>", "n")
  end
  open({ "- a" })
  child.type_keys("A", " teh", "<CR>")
  eq(mapped(), "")
  -- The error drops the keys that follow, and type_keys() throws it.
  pcall(child.type_keys, " zz", "<CR>")
  child.type_keys("<Esc>")
  eq(mapped(), "")

  open({ "- a" })
  child.cmd("inoremap <C-]> global")
  child.cmd("inoremap <buffer> <nowait> <C-]> local")
  child.type_keys("A", " teh", "<CR>", "<C-]>", "<Esc>")
  eq(lines(), { "- a the", "- local" })
  child.cmd("iunmap <buffer> <C-]>")
  eq(child.fn.maparg("<C-]>", "i"), "global")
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

T["o and O"]["leave a separate list after the end of the list alone"] = function()
  open({ "1. a", "", "  para", "", "5. b" })
  child.type_keys("o", "<Esc>")
  eq(lines(), { "1. a", "2. ", "", "  para", "", "5. b" })
  open({ "> 1. a", "", "> 5. b" })
  child.type_keys("O", "<Esc>")
  eq(lines(), { "> 1. ", "> 2. a", "", "> 5. b" })
  eq(helpers.notifications(child), {})
end

T["o and O"]["keep nested lines in an item whose number gets longer"] = function()
  open({ "9. a", "   - n" })
  child.type_keys("o", "new", "<Esc>")
  eq(lines(), { "9. a", "10. new", "    - n" })
  child.type_keys("u")
  eq(lines(), { "9. a", "   - n" })
  child.type_keys("gg", "O", "new", "<Esc>")
  eq(lines(), { "9. new", "10. a", "    - n" })
  child.type_keys("u")
  eq(lines(), { "9. a", "   - n" })
  child.type_keys("gg", ".")
  eq(lines(), { "9. new", "10. a", "    - n" })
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
  -- Undo in a prompt buffer differs between Neovim versions: the keys run in a buffer of their
  -- own with the helpers on, then in another with them off.
  local function run()
    child.cmd("enew!")
    child.lua([[
      _G.submitted = nil
      vim.bo.buftype = "prompt"
      vim.fn.prompt_setprompt(0, "> ")
      vim.fn.prompt_setcallback(0, function(text)
        _G.submitted = text
      end)
      vim.bo.filetype = "markdown"
    ]])
    child.type_keys("A", "hello", "<CR>")
    eq(child.lua_get("_G.submitted"), "hello")
    child.type_keys("- item", "<CR>")
    eq(child.lua_get("_G.submitted"), "- item")
    child.type_keys("<Esc>", "k", "o", "<Esc>")
    return lines()
  end
  local with_keys = run()
  eq(buffer_map("<CR>", "i"), ENTER)
  -- A prompt buffer cannot be left like another one: the second run gets a new Neovim.
  child.setup()
  setup({ keymaps = OFF })
  local without = run()
  eq(buffer_map("<CR>", "i"), nil)
  eq(with_keys, without)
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

T["default"]["ends where the code block of a quote ends, and not at a fence in a quote"] = function()
  -- A fence in a quote closes no block that was opened outside it.
  open({ "```markdown", "> ```", "> code", "```", "", "- item" })
  child.type_keys("G", "A", "<CR>", "<Esc>")
  eq(lines()[7], "- ")
  expect_default({ "```markdown", "> ```", "> - code" }, 3, { "A", "<CR>", "x" })
  -- A block opened in a quote ends with the quote.
  open({ "> ```", "> code", "", "- item" })
  child.type_keys("G", "A", "<CR>", "<Esc>")
  eq(lines()[5], "- ")
  open({ "> > ```", "> > code", "> - item" })
  child.type_keys("G", "o", "<Esc>")
  eq(lines()[4], "> - ")
  -- In the block a deeper quote is code, and so is a fence in it.
  expect_default({ "> ```", "> > ```", "> - code" }, 3, { "A", "<CR>", "x" })
  eq(helpers.notifications(child), {})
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

T["other mappings"]["a buffer-local mapping set before rubric's stays and runs everywhere"] = function()
  open({ "text", "- item" }, "text")
  -- Like the mapping of a completion plugin: an expression, in Lua.
  child.lua([[
    _G.calls = 0
    vim.keymap.set("i", "<CR>", function()
      _G.calls = _G.calls + 1
      return "<CR>!"
    end, { buffer = true, expr = true, desc = "theirs" })
  ]])
  child.cmd("nnoremap <buffer> o ox<Esc>")
  child.cmd("Rubric enable")
  -- rubric does not set its key on theirs. A key the buffer has no mapping on gets rubric's.
  eq(child.lua_get([[vim.fn.maparg("<CR>", "i", false, true).desc]]), "theirs")
  eq(buffer_map("o", "n"), "ox<Esc>")
  eq(buffer_map("O", "n"), ABOVE)

  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "text", "!", "- item" })
  -- In a list too.
  child.type_keys("G", "A", "<CR>", "<Esc>")
  eq(lines(), { "text", "!", "- item", "!" })
  eq(child.lua_get("_G.calls"), 2)
  child.type_keys("3G", "o")
  eq(lines(), { "text", "!", "- item", "x", "!" })
  eq(mode(), "n")
  child.type_keys("3G", "O", "<Esc>")
  eq(lines(), { "text", "!", "- ", "- item", "x", "!" })

  -- They are there when rubric stops rendering, as they were.
  child.cmd("Rubric disable")
  local map = child.lua([[
    local map = vim.fn.maparg("<CR>", "i", false, true)
    return { buffer = map.buffer, expr = map.expr, desc = map.desc, callback = type(map.callback) }
  ]])
  eq(map, { buffer = 1, expr = 1, desc = "theirs", callback = "function" })
  eq(buffer_map("o", "n"), "ox<Esc>")
  eq(buffer_map("O", "n"), nil)
  eq(helpers.notifications(child), {})
end

T["other mappings"]["a buffer-local mapping is kept over setup() and a change of the key"] = function()
  open({ "text" }, "text")
  child.cmd("inoremap <buffer> <CR> <CR>!")
  child.cmd("Rubric enable")
  eq(buffer_map("<CR>", "i"), "<CR>!")
  setup({})
  eq(buffer_map("<CR>", "i"), "<CR>!")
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

T["other mappings"]["a buffer-local mapping set after rubric's replaces it"] = function()
  open({ "- item" })
  child.cmd("inoremap <buffer> <CR> <CR>!")
  child.type_keys("A", "<CR>", "<Esc>")
  eq(lines(), { "- item", "!" })
  child.cmd("Rubric disable")
  eq(buffer_map("<CR>", "i"), "<CR>!")
  eq(buffer_map("o", "n"), nil)
  eq(helpers.notifications(child), {})
end

-- The mapping of |rubric-list-continuation|: its own Enter with the popup menu, else rubric's.
local function map_plug()
  child.lua([[
    vim.keymap.set("i", "<CR>", function()
      if vim.fn.pumvisible() == 1 then
        return "<C-y>"
      end
      return "<Plug>(rubric-list-enter)"
    end, { buffer = true, expr = true, remap = true })
  ]])
end

T["other mappings"]["a mapping that calls the <Plug> continues lists, set before rubric's or after"] = function()
  local after = { "texta", "b", "c", "- itemx", "- y", "- z" }
  -- Before: rubric finds the mapping on the key when it starts rendering the buffer.
  open({ "text", "- item" }, "text")
  map_plug()
  child.cmd("Rubric enable")
  -- One call: the keys are in the typeahead together.
  child.type_keys("Aa<CR>b<CR>c<Esc>")
  child.type_keys("GAx<CR>y<CR>z<Esc>")
  eq(lines(), after)

  open({ "text", "- item" })
  eq(buffer_map("<CR>", "i"), ENTER)
  map_plug()
  child.type_keys("Aa<CR>b<CR>c<Esc>")
  child.type_keys("GAx<CR>y<CR>z<Esc>")
  eq(lines(), after)

  -- A mapping that changes the buffer first, and one that does so in Lua.
  open({ "text" }, "text")
  child.cmd("imap <buffer> <CR> !" .. ENTER)
  child.cmd("Rubric enable")
  child.type_keys("Aa<CR>b<CR>c<Esc>")
  eq(lines(), { "texta!", "b!", "c" })

  open({ "- item" }, "text")
  child.lua([[
    _G.calls = 0
    vim.keymap.set("i", "<CR>", function()
      _G.calls = _G.calls + 1
      vim.api.nvim_buf_set_lines(0, -1, -1, false, { "!" })
      vim.api.nvim_feedkeys(vim.keycode("<Plug>(rubric-list-enter)"), "im", false)
    end, { buffer = true })
  ]])
  child.cmd("Rubric enable")
  child.type_keys("Aa<CR>b<CR>c<Esc>")
  eq(lines(), { "- itema", "- b", "- c", "!", "!" })
  eq(child.lua_get("_G.calls"), 2)

  -- A global mapping to the <Plug> itself.
  child.cmd("imap <CR> " .. ENTER)
  open({ "text", "- item" })
  eq(buffer_map("<CR>", "i"), ENTER)
  child.type_keys("Aa<CR>b<Esc>")
  child.type_keys("GAx<CR>y<Esc>")
  eq(lines(), { "texta", "b", "- itemx", "- y" })
  eq(helpers.notifications(child), {})
end

T["other mappings"]["a global mapping runs where rubric has nothing to do, set before or later"] = function()
  child.cmd("nnoremap O Oy<Esc>")
  open({ "text", "- item" })
  eq(buffer_map("O", "n"), ABOVE)
  child.lua([[
    _G.calls = 0
    vim.keymap.set("i", "<CR>", function()
      _G.calls = _G.calls + 1
      return "<CR>?"
    end, { expr = true })
  ]])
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

T["other mappings"]["a global mapping runs for each key typed ahead"] = function()
  child.cmd("inoremap <CR> <X><CR>")
  open({ "" })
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

  -- Also a mapping that changes nothing in the buffer.
  open({ "text" })
  child.g.n = 0
  child.cmd("nnoremap o <Cmd>let g:n += 1<CR>")
  child.type_keys("ooo")
  eq(child.g.n, 3)
  eq(lines(), { "text" })
  eq(mode(), "n")
  eq(helpers.notifications(child), {})
end

T["other mappings"]["a global mapping that starts with its own key gets the built-in key there"] = function()
  -- Vim does not map the key again at the start of its own right side.
  child.cmd("imap <CR> <CR>!")
  open({ "text", "- item" })
  child.type_keys("Aa<CR>b<CR>c<CR>d<Esc>")
  eq(lines(), { "texta", "!b", "!c", "!d", "- item" })
  child.type_keys("GA<CR>x<Esc>")
  eq(lines(), { "texta", "!b", "!c", "!d", "- item", "- x" })
  child.cmd("iunmap <CR>")

  child.cmd("nmap O O!<Esc>")
  local function macro(keymaps)
    setup({ keymaps = keymaps })
    open({ "text" })
    child.fn.setreg("q", "O")
    child.type_keys("3@q")
    return lines()
  end
  eq(macro(), macro(OFF))
  eq(lines(), { "!", "!", "!", "text" })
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
  child.cmd("nnoremap o <Cmd>let g:c = getcharstr()<CR>")
  open({ "plain" })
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

T["wrapped items"] = MiniTest.new_set()

-- Expect each case, { before, row, keys, after }, to end with the lines `after`, and an undo to
-- bring back `before` in one step.
local function expect_cases(cases)
  for _, case in ipairs(cases) do
    local before, row, keys, after = case[1], case[2], case[3], case[4]
    open(before)
    child.api.nvim_win_set_cursor(0, { row, 0 })
    child.type_keys(unpack(keys))
    child.type_keys("<Esc>")
    eq({ before, row, keys, lines() }, { before, row, keys, after })
    child.type_keys("u")
    eq({ before, row, keys, lines() }, { before, row, keys, before })
  end
  eq(helpers.notifications(child), {})
end

T["wrapped items"]["Enter continues an item that 'textwidth' wrapped"] = function()
  open({ "- aaaa bbbb cccc" })
  child.bo.textwidth = 20
  child.type_keys("A", " dddd eeee", "<CR>", "ffff", "<Esc>")
  eq(lines(), { "- aaaa bbbb cccc", "  dddd eeee", "- ffff" })
end

T["wrapped items"]["Enter moves the rest of the item into the next one"] = function()
  expect_cases({
    { { "- aaaa", "  bbbb" }, 2, { "A", "<CR>", "x" }, { "- aaaa", "  bbbb", "- x" } },
    { { "- aaaa", "  bbbb", "  cccc" }, 2, { "4|", "a", "<CR>" }, { "- aaaa", "  bb", "- bb", "  cccc" } },
    { { "- aaaa", "  bbbb", "- c" }, 1, { "4|", "a", "<CR>" }, { "- aa", "- aa", "  bbbb", "- c" } },
    -- At the start of the text no line with only indentation is left.
    { { "- aaaa", "  bbbb", "  cccc" }, 2, { "I", "<CR>", "x" }, { "- aaaa", "- xbbbb", "  cccc" } },
    { { "> - aaaa", ">   bbbb" }, 2, { "5|", "i", "<CR>" }, { "> - aaaa", "> - bbbb" } },
    { { "1. aaaa", "   bbbb", "2. c" }, 2, { "I", "<CR>" }, { "1. aaaa", "2. bbbb", "3. c" } },
    -- The lines that move stay in an item whose number gets longer.
    { { "9. aaaa", "   bbbb", "   - n" }, 2, { "A", "<CR>", "x" }, { "9. aaaa", "   bbbb", "10. x", "    - n" } },
    -- An empty item with its text on the next line.
    { { "- ", "  bbbb" }, 2, { "A", "<CR>", "x" }, { "- ", "  bbbb", "- x" } },
  })
end

T["wrapped items"]["o and O go below and above the whole item, from any of its lines"] = function()
  -- { the lines, the first and the last row of the item, the lines after `o`, after `O` }
  local items = {
    {
      { "- aaaa", "  bbbb", "  cccc" },
      { 1, 3 },
      { "- aaaa", "  bbbb", "  cccc", "- x" },
      { "- x", "- aaaa", "  bbbb", "  cccc" },
    },
    {
      { "1. a", "2. b", "   bb", "3. c" },
      { 2, 3 },
      { "1. a", "2. b", "   bb", "3. x", "4. c" },
      { "1. a", "2. x", "3. b", "   bb", "4. c" },
    },
    {
      { "9. a", "   aa" },
      { 1, 2 },
      { "9. a", "   aa", "10. x" },
      { "9. x", "10. a", "    aa" },
    },
    {
      { "- [x] a", "  aa", "", "  para" },
      { 1, 2 },
      { "- [x] a", "  aa", "- [ ] x", "", "  para" },
      { "- [ ] x", "- [x] a", "  aa", "", "  para" },
    },
    {
      { "- a", "  aa", "  - b", "    bb", "  - c", "- d" },
      { 3, 4 },
      { "- a", "  aa", "  - b", "    bb", "  - x", "  - c", "- d" },
      { "- a", "  aa", "  - x", "  - b", "    bb", "  - c", "- d" },
    },
    -- Nested items are below the text.
    {
      { "- a", "  aa", "  - b" },
      { 1, 2 },
      { "- a", "  aa", "- x", "  - b" },
      { "- x", "- a", "  aa", "  - b" },
    },
    {
      { "> - aaaa", ">   bbbb", "> text" },
      { 1, 2 },
      { "> - aaaa", ">   bbbb", "> - x", "> text" },
      { "> - x", "> - aaaa", ">   bbbb", "> text" },
    },
    -- Any indentation deeper than the marker, and a number that ends a sentence.
    {
      { "* a", " in", "  1945.", "\tb", "text" },
      { 1, 4 },
      { "* a", " in", "  1945.", "\tb", "* x", "text" },
      { "* x", "* a", " in", "  1945.", "\tb", "text" },
    },
    -- Right after text only `1.` starts a list.
    {
      { "1. a", "   1984. was", "   d", "2. e" },
      { 1, 3 },
      { "1. a", "   1984. was", "   d", "2. x", "3. e" },
      { "1. x", "2. a", "   1984. was", "   d", "3. e" },
    },
    -- With less indentation than the text, `---` is a thematic break and `===` is text.
    {
      { "- a", "  b", " ---" },
      { 1, 2 },
      { "- a", "  b", "- x", " ---" },
      { "- x", "- a", "  b", " ---" },
    },
    {
      { "- a", " ===" },
      { 1, 2 },
      { "- a", " ===", "- x" },
      { "- x", "- a", " ===" },
    },
    {
      { "- 1. a", "     b", "  ---" },
      { 1, 2 },
      { "- 1. a", "     b", "- x", "  ---" },
      { "- x", "- 1. a", "     b", "  ---" },
    },
    -- The text may start below the marker or a heading.
    {
      { "- ", "  bbbb", "  1984. was" },
      { 1, 3 },
      { "- ", "  bbbb", "  1984. was", "- x" },
      { "- x", "- ", "  bbbb", "  1984. was" },
    },
    -- A formula on one line is text.
    {
      { "- $$x$$ is", "  $$y$$ holds", "  for z" },
      { 1, 3 },
      { "- $$x$$ is", "  $$y$$ holds", "  for z", "- x" },
      { "- x", "- $$x$$ is", "  $$y$$ holds", "  for z" },
    },
    -- A number that does start an item: one of a list, and one with too little indentation.
    {
      { "- a", "  1. b", "  2. c", "     cc" },
      { 3, 4 },
      { "- a", "  1. b", "  2. c", "     cc", "  3. x" },
      { "- a", "  1. b", "  2. x", "  3. c", "     cc" },
    },
    {
      { "- 1. a", "  2. b" },
      { 2, 2 },
      { "- 1. a", "  2. b", "  3. x" },
      { "- 1. a", "  2. x", "  3. b" },
    },
    {
      { "1. a", " 2. b" },
      { 2, 2 },
      { "1. a", " 2. b", " 3. x" },
      { "1. a", " 2. x", " 3. b" },
    },
  }
  local cases = {}
  for _, item in ipairs(items) do
    for row = item[2][1], item[2][2] do
      cases[#cases + 1] = { item[1], row, { "o", "x" }, item[3] }
      cases[#cases + 1] = { item[1], row, { "O", "x" }, item[4] }
    end
  end
  expect_cases(cases)
end

T["wrapped items"]["end at a line of another kind"] = function()
  for _, block in ipairs({ "# H", "```", "| a |", "> q", "- n", "***", "<div>", "$$", "" }) do
    local after = block == "" and "" or "  " .. block
    expect_cases({ { { "- a", "  b", after }, 1, { "o", "x" }, { "- a", "  b", "- x", after } } })
  end
  -- A table without pipes at the edges: its header is no text of the item.
  local tbl = { "- a", "  b", "  h | i", "  --|--" }
  expect_cases({ { tbl, 2, { "o", "x" }, { "- a", "  b", "- x", "  h | i", "  --|--" } } })
end

T["wrapped items"]["a line that is no wrapped line keeps the default"] = function()
  -- The last line of each.
  local buffers = {
    { "- aaaa", "bbbb" },
    { "- aaaa", "bbbb", "  cccc" },
    { "  - aaaa", "  bbbb" },
    { "- aaaa", "", "  para" },
    { "- aaaa", "", "  para", "  more" },
    { "- aaaa", "  ```", "  code" },
    { "- aaaa", "  ```", "  code", "  ```" },
    { "- aaaa", "  # Heading" },
    { "- aaaa", "  Heading", "  ===" },
    { "- aaaa", "  | a | b |" },
    { "- aaaa", "  | a | b |", "  |---|---|" },
    { "- aaaa", "  a | b", "  --|--", "  1 | 2" },
    { "- | a | b |", "  |---|---|", "  | 1 | 2 |" },
    { "- <div>", "  text" },
    { "- a", "  <div>", "  text" },
    { "- a", "  $$", "  x = 1" },
    { "- $$", "  x = 1", "  $$" },
    { "> - aaaa", "  bbbb" },
    { "text", "  more" },
  }
  for _, buffer in ipairs(buffers) do
    expect_default(buffer, #buffer, { "A", "<CR>", "x" })
    expect_default(buffer, #buffer, { "o", "x" })
    expect_default(buffer, #buffer, { "O", "x" })
  end
  -- The text of an underlined heading, and the header of a table.
  expect_default({ "- a", "  Heading", "  ---" }, 2, { "A", "<CR>", "x" })
  expect_default({ "- a", "  h | i", "  --|--" }, 2, { "o", "x" })
end

T["wrapped items"]["a line of a quote that is in no item continues the quote"] = function()
  expect_cases({
    { { "> - a", "> b" }, 2, { "o", "x" }, { "> - a", "> b", "> x" } },
    { { "> - a", ">", ">   b" }, 3, { "A", "<CR>", "x" }, { "> - a", ">", ">   b", ">   x" } },
    { { "- a", "  > b" }, 2, { "o", "x" }, { "- a", "  > b", "  > x" } },
  })
end

T["wrapped items"]["the other rules of the keys hold on a wrapped line"] = function()
  local item = { "- aaaa", "  bbbb", "  cccc" }
  expect_default(item, 2, { "2o", "x", "<Esc>" })
  expect_default(item, 2, { "3O", "x", "<Esc>" })
  expect_default(item, 2, { "0", "i", "<CR>", "x" })
  expect_default(item, 2, { "0", "a", "<CR>", "x" })
  expect_default(item, 2, { "$", "R", "<CR>", "x" })
  expect_default(item, 2, { "A", "<C-x>", "<CR>", "x" })
  expect_default(item, 2, { "zfj", "o", "x" })

  -- Enter accepts the selected entry of the popup menu.
  map_complete()
  child.o.completeopt = "menu,menuone,noselect"
  expect_default(item, 2, { "A", " ", "<F5>", "<Down>", "<CR>", "x" })

  -- `.` works from the line it is used on.
  open({ "- a", "", "1. aaaa", "   bbbb", "   cccc" })
  child.type_keys("o", "x", "<Esc>", "5G", ".")
  eq(lines(), { "- a", "- x", "", "1. aaaa", "   bbbb", "   cccc", "2. x" })
  -- Where InsertEnter is ignored the line is added in another way.
  child.o.eventignore = "InsertEnter"
  child.type_keys("5G", "O", "y", "<Esc>")
  eq(lines(), { "- a", "- x", "", "1. y", "2. aaaa", "   bbbb", "   cccc", "3. x" })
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

-- Every edit costs time for each syntax tree of the buffer, and again in an undo: so the changes of a
-- long list are one edit. The writer has its own specs (tests/test_write.lua, tests/test_align.lua).
T["long list"] = MiniTest.new_set()

-- The items `<n>. item <n>`, numbered from `first`.
local function items(first, count)
  local list = {}
  for number = first, first + count - 1 do
    list[#list + 1] = ("%d. item %d"):format(number, number)
  end
  return list
end

-- The items as they are after a new one above them: the numbers are one more, the text is the same.
local function moved_items(first, count)
  local list = {}
  for number = first, first + count - 1 do
    list[#list + 1] = ("%d. item %d"):format(number + 1, number)
  end
  return list
end

local function joined(...)
  local all = {}
  for _, list in ipairs({ ... }) do
    vim.list_extend(all, list)
  end
  return all
end

local function count_edits()
  child.lua([[
    _G.edits = 0
    vim.api.nvim_buf_attach(0, false, { on_bytes = function() _G.edits = _G.edits + 1 end })
  ]])
end

-- The number of edits since the last call.
local function edits()
  return child.lua("local n = _G.edits; _G.edits = 0; return n")
end

T["long list"]["is numbered in one edit, also for undo and redo"] = function()
  local before = items(1, 1000)
  open(before)
  count_edits()
  child.type_keys("o")
  -- The new line, and the numbers.
  eq(edits(), 2)
  eq(cursor(), { 2, 3 })
  child.type_keys("x", "<Esc>")
  local after = joined({ "1. item 1", "2. x" }, moved_items(2, 999))
  eq(lines(), after)
  edits()
  child.type_keys("u")
  eq(edits() <= 3, true)
  eq(lines(), before)
  child.type_keys("<C-r>")
  eq(edits() <= 3, true)
  eq(lines(), after)
  eq(helpers.notifications(child), {})
end

T["long list"]["is numbered in one edit by O and Enter too"] = function()
  local before = items(1, 60)
  open(before)
  count_edits()
  child.type_keys("O")
  eq(edits(), 2)
  child.type_keys("<Esc>")
  eq(lines(), joined({ "1. " }, moved_items(1, 60)))

  open(before)
  count_edits()
  child.type_keys("A", "<CR>")
  eq(edits(), 2)
  eq(cursor(), { 2, 3 })
  child.type_keys("x", "<Esc>")
  eq(lines(), joined({ "1. item 1", "2. x" }, moved_items(2, 59)))
  child.type_keys("u")
  eq(lines(), before)
end

T["long list"]["with up to 50 changes is numbered line by line"] = function()
  for _, case in ipairs({ { 51, 50 }, { 52, 1 } }) do
    local count, expected = case[1], case[2]
    open(items(1, count))
    count_edits()
    child.type_keys("o")
    eq({ count, edits() }, { count, expected + 1 })
    child.type_keys("<Esc>")
    eq(lines(), joined({ "1. item 1", "2. " }, moved_items(2, count - 1)))
  end
end

T["long list"]["keeps nested lines in the items, and ends at another list"] = function()
  local function nested(number, text, indent)
    local pad = (" "):rep(indent)
    return { ("%d. item %d"):format(number, text), pad .. "- nested", "", pad .. "text" }
  end
  local before, after = { "1. item 1" }, { "1. item 1", "2. " }
  for number = 2, 99 do
    vim.list_extend(before, nested(number, number, number < 10 and 3 or 4))
    -- The lines of the items 9 and 99 follow their text, which moves right.
    vim.list_extend(after, nested(number + 1, number, number + 1 < 10 and 3 or number + 1 < 100 and 4 or 5))
  end
  -- The list ends at the paragraph, at a line of the item that is not indented enough.
  local rest = joined({ "", "paragraph", "" }, items(1, 3))
  open(joined(before, rest))
  count_edits()
  child.type_keys("o")
  eq(edits(), 2)
  child.type_keys("<Esc>")
  eq(lines(), joined(after, rest))

  -- The scan stops at an item of another list, after a line that ended this one.
  local quote = vim.tbl_map(function(line)
    return "> " .. line
  end, items(1, 60))
  local moved = vim.tbl_map(function(line)
    return "> " .. line
  end, moved_items(2, 59))
  rest = joined({ "", "paragraph", "" }, { "> 1. other", "> 2. other" })
  open(joined(quote, rest))
  count_edits()
  child.type_keys("o")
  eq(edits(), 2)
  child.type_keys("<Esc>")
  eq(lines(), joined({ "> 1. item 1", "> 2. " }, moved, rest))

  local lazy = { "", "  paragraph", "61. other", "62. other" }
  open(joined(items(1, 60), lazy))
  count_edits()
  child.type_keys("o")
  eq(edits(), 2)
  child.type_keys("<Esc>")
  eq(lines(), joined({ "1. item 1", "2. " }, moved_items(2, 59), lazy))
end

T["long list"]["is one undo step, and . repeats it"] = function()
  local before = items(1, 100)
  open(before)
  child.type_keys("o", "x", "<Esc>", ".")
  local twice = { "1. item 1", "2. x", "3. x" }
  for number = 2, 100 do
    twice[#twice + 1] = ("%d. item %d"):format(number + 2, number)
  end
  eq(lines(), twice)
  eq(cursor(), { 3, 3 })
  child.type_keys("u")
  eq(lines(), joined({ "1. item 1", "2. x" }, moved_items(2, 99)))
  child.type_keys("u")
  eq(lines(), before)
end

T["long list"]["keeps marks, extmarks and signs on their text"] = function()
  local before = items(1, 100)
  -- A line that does not change, among the ones that do.
  table.insert(before, 31, "    nested")
  open(before)
  child.lua([[
    _G.ns = vim.api.nvim_create_namespace("test")
    local function mark(id, row, col, end_row, end_col)
      local opts = { id = id, end_row = end_row, end_col = end_col, hl_group = "Error" }
      vim.api.nvim_buf_set_extmark(0, _G.ns, row, col, opts)
    end
    -- "item 9", whose number gets longer; "item 20"; "nested"; from "item 40" to "item" two lines below.
    mark(1, 8, 3, 8, 9)
    mark(2, 19, 4, 19, 11)
    mark(3, 30, 4, 30, 10)
    mark(4, 40, 4, 42, 8)
    vim.fn.sign_define("TestSign", { text = "S" })
    vim.fn.sign_place(5, "", "TestSign", vim.api.nvim_get_current_buf(), { lnum = 20 })
    vim.api.nvim_buf_set_mark(0, "a", 20, 0, {})
  ]])
  local function marked()
    return child.lua([[
      local found = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, _G.ns, 0, -1, { details = true })) do
        local text = vim.api.nvim_buf_get_text(0, mark[2], mark[3], mark[4].end_row, mark[4].end_col, {})
        found[mark[1] ] = { mark[2], table.concat(text, "/") }
      end
      return found
    ]])
  end
  local placed = marked()
  eq(placed, { { 8, "item 9" }, { 19, "item 20" }, { 30, "nested" }, { 40, "item 40/41. item 41/42. item" } })
  child.type_keys("o", "<Esc>")
  eq(lines()[10], "10. item 9")
  eq(marked(), { { 9, "item 9" }, { 20, "item 20" }, { 31, "nested" }, { 41, "item 40/42. item 41/43. item" } })
  eq(child.lua_get([[vim.fn.sign_getplaced("", { group = "" })[1].signs[1].lnum]]), 21)
  eq(child.api.nvim_buf_get_mark(0, "a"), { 21, 0 })
  child.type_keys("u")
  eq(marked(), placed)
end

-- With line by line edits Neovim moves the cursors itself: the short list tells where to.
T["long list"]["keeps the cursors of other windows as a short one does"] = function()
  local function cursors(count)
    local before = items(1, count)
    table.insert(before, 31, "    nested")
    -- Its number gets shorter.
    before[25] = "1000. item"
    local found = {}
    -- The first and the last digit, the delimiter and the text; in 9, whose number gets longer, too.
    local places = { { 20, 0 }, { 20, 1 }, { 20, 2 }, { 20, 5 }, { 9, 0 }, { 9, 1 }, { 9, 4 }, { 31, 6 } }
    for _, at in ipairs(vim.list_extend(places, { { 25, 1 }, { 25, 3 }, { 25, 7 } })) do
      child.cmd("silent! only")
      open(before)
      child.api.nvim_win_set_cursor(0, at)
      child.cmd("split")
      child.api.nvim_win_set_cursor(0, { 1, 0 })
      count_edits()
      child.type_keys("o")
      eq(edits(), count > 51 and 2 or count)
      eq(cursor(), { 2, 3 })
      child.type_keys("<Esc>")
      child.cmd("wincmd p")
      found[#found + 1] = cursor()
    end
    return found
  end
  local short = cursors(40)
  eq({ short[4], short[7], short[8] }, { { 21, 5 }, { 10, 5 }, { 32, 6 } })
  eq(cursors(100), short)
end

T["dot-repeat"] = MiniTest.new_set()

T["dot-repeat"]["starts a new item again, as the line it is used on asks for"] = function()
  local cases = {
    { { "- a", "- b" }, { "o", "foo", "<Esc>", "G", "." }, { "- a", "- foo", "- b", "- foo" } },
    { { "- a", "- b" }, { "O", "foo", "<Esc>", "G", "." }, { "- foo", "- a", "- foo", "- b" } },
    { { "1. a", "2. b" }, { "o", "x", "<Esc>", ".", "." }, { "1. a", "2. x", "3. x", "4. x", "5. b" } },
    { { "1. a", "2. b" }, { "O", "x", "<Esc>", "G", "." }, { "1. x", "2. a", "3. x", "4. b" } },
    { { "- a", "", "> - [x] b" }, { "o", "x", "<Esc>", "G", "." }, { "- a", "- x", "", "> - [x] b", "> - [ ] x" } },
    { { "> a", "", "* b" }, { "o", "x", "<Esc>", "G", "0", "." }, { "> a", "> x", "", "* b", "* x" } },
    { { "- a" }, { "A", "<C-o>", "o", "x", "<Esc>", "." }, { "- a", "- x", "- x" } },
    -- Text with a control character, and none.
    { { "- a" }, { "o", "x", "<C-v>", "<Tab>", "y", "<Esc>", "." }, { "- a", "- x\ty", "- x\ty" } },
    { { "- a" }, { "o", "<Esc>", "." }, { "- a", "- ", "- " } },
    -- A count adds one item.
    { { "- a" }, { "o", "x", "<Esc>", "3." }, { "- a", "- x", "- x" } },
  }
  for _, case in ipairs(cases) do
    open(case[1])
    child.type_keys(unpack(case[2]))
    eq({ case[2], lines() }, { case[2], case[3] })
    eq(mode(), "n")
  end
  eq(helpers.notifications(child), {})
end

T["dot-repeat"]["is one undo step and leaves registers and the last selection alone"] = function()
  open({ "1. one", "2. two" })
  child.fn.setreg('"', "kept")
  child.type_keys("w", "v", "l", "<Esc>")
  local selection = { child.fn.getpos("'<"), child.fn.getpos("'>") }
  child.type_keys("o", "x", "<Esc>", ".")
  eq(lines(), { "1. one", "2. x", "3. x", "4. two" })
  eq(cursor(), { 3, 3 })
  eq(child.fn.getreg('"'), "kept")
  eq({ child.fn.getpos("'<"), child.fn.getpos("'>") }, selection)
  child.type_keys("u")
  eq(lines(), { "1. one", "2. x", "3. two" })
  child.type_keys("u")
  eq(lines(), { "1. one", "2. two" })
end

T["dot-repeat"]["adds a plain line where there is no item"] = function()
  open({ "- a", "", "    text", "```", "- code", "```" })
  child.o.autoindent = true
  child.type_keys("o", "x", "<Esc>", "4G", ".", "7G", ".")
  eq(lines(), { "- a", "- x", "", "    text", "    x", "```", "- code", "x", "```" })
  child.o.autoindent = false
  child.type_keys("4G", ".")
  eq(lines()[5], "x")
  eq(helpers.notifications(child), {})
end

T["dot-repeat"]["keeps a closed fold whole"] = function()
  for key, expected in pairs({
    o = { "- a", "- x", "- b", "- c", "- d", "x", "- e" },
    O = { "- x", "- a", "x", "- b", "- c", "- d", "- e" },
  }) do
    open({ "- a", "- b", "- c", "- d", "- e" })
    child.type_keys(key, "x", "<Esc>")
    child.wo.foldmethod = "manual"
    child.cmd("3,5fold")
    -- In the fold, not on its first line and not in the first column.
    child.api.nvim_win_set_cursor(0, { 4, 2 })
    child.type_keys(".")
    eq({ key, lines() }, { key, expected })
    eq(child.wo.foldenable, true)
    -- The fold is still closed, one line further down when the new one is above it.
    local first = key == "O" and 4 or 3
    eq({ child.fn.foldclosed(first), child.fn.foldclosedend(first) }, { first, first + 2 })
  end
end

T["dot-repeat"]["works where InsertEnter is ignored or 'cpoptions' has E"] = function()
  local cases = { "set cpoptions+=E", "set eventignore=InsertEnter", "set eventignore=all" }
  if child.fn.exists("+eventignorewin") == 1 then
    vim.list_extend(cases, { "setlocal eventignorewin=InsertEnter", "setlocal eventignorewin=all" })
  end
  for _, command in ipairs(cases) do
    for _, selection in ipairs({ "inclusive", "exclusive" }) do
      child.setup()
      child.o.selection = selection
      open({ "1. a", "2. b" })
      child.fn.setreg('"', "kept")
      child.cmd(command)
      child.type_keys("o", "x", "<Esc>", ".")
      eq({ command, lines() }, { command, { "1. a", "2. x", "3. x", "4. b" } })
      eq(child.fn.getreg('"'), "kept")
      child.type_keys("u")
      eq({ command, lines() }, { command, { "1. a", "2. x", "3. b" } })
      child.type_keys("u")
      eq({ command, lines() }, { command, { "1. a", "2. b" } })
    end
  end
end

T["dot-repeat"]["runs no autocommands under :noautocmd, and keeps 'virtualedit'"] = function()
  child.cmd("set virtualedit=block")
  child.cmd("let g:n = 0 | autocmd InsertEnter * let g:n += 1")
  open({ "- a" })
  child.cmd([[execute "noautocmd normal ox\<Esc>"]])
  child.cmd("noautocmd normal .")
  eq(lines(), { "- a", "- x", "- x" })
  eq(child.g.n, 0)
  child.type_keys("o", "y", "<Esc>")
  eq(lines(), { "- a", "- x", "- x", "- y" })
  eq(child.g.n, 1)
  eq(child.go.virtualedit, "block")
  eq(child.lua_get([[vim.api.nvim_get_option_value("virtualedit", { scope = "local" })]]), "")
end

T["dot-repeat"]["is the built-in key in a buffer without the helpers"] = function()
  for key, expected in pairs({
    o = { { "if (x) {", "\tfoo", "}" }, { "1. x", "foo", "2. y" } },
    O = { { "foo", "if (x) {", "}" }, { "foo", "1. x", "2. y" } },
  }) do
    open({ "- a" })
    child.type_keys(key, "foo", "<Esc>")
    open({ "if (x) {", "}" }, "text")
    child.cmd("setlocal cindent shiftwidth=8 noexpandtab")
    child.type_keys(".")
    eq({ key, lines() }, { key, expected[1] })
    child.type_keys("u")
    eq({ key, lines() }, { key, { "if (x) {", "}" } })
    open({ "1. x", "2. y" }, "text")
    child.type_keys(".")
    eq({ key, lines() }, { key, expected[2] })
    -- Another rendered buffer has them.
    open({ "* b" })
    child.type_keys(".")
    eq({ key, lines() }, { key, key == "o" and { "* b", "* foo" } or { "* foo", "* b" } })
  end
  eq(helpers.notifications(child), {})
end

T["dot-repeat"]["that fails keeps the text and adds no line later"] = function()
  open({ "- a" })
  child.type_keys("o", "x", "<Esc>")
  child.bo.modifiable = false
  pcall(child.type_keys, ".")
  eq(mode(), "n")
  eq(child.v.errmsg:match("E21"), "E21")
  child.bo.modifiable = true
  child.type_keys(".")
  eq(lines(), { "- a", "- x", "- x" })
  child.type_keys("A", "y", "<Esc>")
  eq(lines(), { "- a", "- x", "- xy" })

  -- The motion ran, but no Insert mode followed.
  child.lua([[require("rubric.continue").motion(false)]])
  child.type_keys("A", "z", "<Esc>")
  eq(lines(), { "- a", "- x", "- xyz" })
end

T["dot-repeat"]["works from an autocommand"] = function()
  child.lua([[
    vim.api.nvim_create_autocmd("User", { pattern = "Keys", callback = function()
      vim.cmd("normal ox\27")
      vim.cmd("normal .")
      vim.cmd("normal Oy\27")
    end })
  ]])
  open({ "1. a", "2. b" })
  child.cmd("doautocmd User Keys")
  eq(lines(), { "1. a", "2. x", "3. y", "4. x", "5. b" })
  -- Nothing is left for the next insert.
  child.type_keys("G", "A", "z", "<Esc>")
  eq(lines(), { "1. a", "2. x", "3. y", "4. x", "5. bz" })
end

T["dot-repeat"]["keeps a repeated Backspace in the new line"] = function()
  for _, keys in ipairs({ { "<BS>", "<BS>" }, { "<C-u>" }, { "<C-w>", "<C-w>", "<C-w>" } }) do
    for _, event in ipairs({ "", "InsertLeave" }) do
      child.o.eventignore = ""
      child.o.backspace = "indent,eol,start"
      open({ "- a", "", "hello" })
      child.type_keys("o", unpack(keys))
      child.type_keys("foo", "<Esc>")
      child.o.eventignore = event
      child.type_keys("G", ".")
      local after = lines()
      eq({ keys, after[#after - 1], after[#after] }, { keys, "hello", "foo" })
      eq(child.o.backspace, "indent,eol,start")
    end
  end
  -- On an item with a shorter marker too.
  child.o.eventignore = ""
  open({ "> - a", "", "- b" })
  child.type_keys("o", "<BS>", "<BS>", "<BS>", "<BS>", "foo", "<Esc>", "G", ".")
  eq(lines(), { "> - a", "foo", "", "- b", "foo" })
  -- A typed one may join the lines.
  open({ "- a" })
  child.type_keys("o", "<BS>", "<BS>", "<BS>", "b", "<Esc>")
  eq(lines(), { "- ab" })
end

T["dot-repeat"]["follows the buffer rubric renders and the mappings of the <Plug>"] = function()
  open({ "- a" })
  child.type_keys("o", "x", "<Esc>")
  child.cmd("Rubric disable")
  child.type_keys(".")
  eq(lines(), { "- a", "- x", "x" })

  -- A mapping that calls the <Plug> from a function, in two buffers.
  local function map()
    child.lua([[
      vim.keymap.set("n", "o", function()
        return "<Plug>(rubric-list-below)"
      end, { buffer = true, expr = true, remap = true })
    ]])
  end
  open({ "- a" })
  map()
  child.type_keys("o", "q", "<Esc>")
  open({ "- b" })
  map()
  child.type_keys(".")
  eq(lines(), { "- b", "- q" })
  -- In a buffer rubric does not render it holds for the buffer the key was used in.
  open({ "- c" }, "text")
  map()
  child.type_keys("o", "r", "<Esc>", ".")
  eq(lines(), { "- c", "- r", "- r" })
  eq(helpers.notifications(child), {})
end

T["dot-repeat"]["on a plain line keeps the last selection and leaves no indentation"] = function()
  child.o.autoindent = true
  for _, key in ipairs({ "v", "V", "<C-v>" }) do
    open({ "- a", "", "some text", "more text", "", "    foo" })
    child.type_keys("o", "x", "<Esc>", "4G", "0", "l", key, "j", "l", "<Esc>", "gg", "2j", ".")
    eq(lines(), { "- a", "- x", "", "x", "some text", "more text", "", "    foo" })
    eq(cursor(), { 4, 0 })
    -- The selected text moved down one line, and is selected again in the same way.
    child.type_keys("gv")
    eq(mode(), vim.keycode(key))
    eq({ child.fn.line("v"), child.fn.line(".") }, { 5, 6 })
    -- A linewise selection has no columns.
    if key ~= "V" then
      eq({ child.fn.col("v"), child.fn.col(".") }, { 2, 3 })
    end
    child.type_keys("<Esc>")
  end

  open({ "- a", "", "    foo" })
  child.type_keys("o", "<Esc>", "G", ".")
  eq(lines(), { "- a", "- ", "", "    foo", "" })
  child.type_keys("u")
  eq(lines(), { "- a", "- ", "", "    foo" })
end

T["dot-repeat"]["after Enter repeats only the text"] = function()
  open({ "- a", "- b" })
  child.type_keys("A", "<CR>", "foo", "<Esc>", "G", ".")
  eq(lines(), { "- a", "- foo", "- bfoo" })

  -- In an insert that `o` started too.
  open({ "- a" })
  child.type_keys("o", "x", "<CR>", "y", "<Esc>", ".")
  eq(lines(), { "- a", "- x", "- y", "- xy" })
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
  -- Outside a list the new key does what Enter does.
  child.type_keys("G", "A", "<C-j>", "g", "<Esc>")
  eq(lines(), { "1. item", "2. a", "3. c", "d", "f", "e", "4. b", "text", "g" })
  eq(helpers.notifications(child), {})
end

T["keymaps"]["a helper on another key does the built-in key outside lists"] = function()
  child.g.mapleader = " "
  local function below(keymaps, key)
    setup({ keymaps = keymaps })
    open({ "one", "two" })
    -- At the end of the line, where a space that is not part of the key moves to the next one.
    child.type_keys("$", key, "x", "<Esc>")
    return lines()
  end
  eq(below({ list_below = "<leader>o" }, " o"), below(OFF, "o"))
  eq(lines(), { "one", "x", "two" })
  -- A global mapping of the key the helper is on runs, not one of the built-in key.
  child.cmd("nnoremap o oy<Esc>")
  child.cmd("nnoremap <leader>o oz<Esc>")
  child.type_keys("gg", " o")
  eq(lines(), { "one", "z", "x", "two" })
  eq(helpers.notifications(child), {})
end

T["keymaps"]["are set when Neovim has started"] = function()
  -- A plugin set up at startup that looks for a mapping of Enter finds none of rubric's.
  local at_enter = "autocmd VimEnter * let g:at_enter = maparg('<CR>', 'i')"
  child.restart({ "-u", "tests/minit.lua", "--cmd", at_enter, "tests/fixtures/lists.md" })
  helpers.wait(child, [[vim.fn.maparg("<CR>", "i") ~= ""]])
  eq(child.g.at_enter, "")
  eq(buffer_map("<CR>", "i"), ENTER)
  eq(buffer_map("o", "n"), BELOW)
  eq(buffer_map("O", "n"), ABOVE)

  -- A buffer that is no longer rendered by then gets no keys.
  local disable = "autocmd VimEnter * Rubric disable"
  -- Set after the callback that rubric schedules at VimEnter.
  local done = "autocmd VimEnter * lua vim.schedule(function() vim.schedule(function() vim.g.done = true end) end)"
  child.restart({ "-u", "tests/minit.lua", "--cmd", disable, "--cmd", done, "tests/fixtures/lists.md" })
  helpers.wait(child, "vim.g.done")
  eq(buffer_map("<CR>", "i"), nil)
  eq(buffer_map("o", "n"), nil)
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
