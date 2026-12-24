-- Table cell navigation: Tab and Shift-Tab, their `<Plug>` mappings and :Rubric table next / prev
-- (lua/rubric/navigate.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

-- A table that is not aligned, and the same table aligned.
local RAW = { "| a | bbb |", "|:-|-:|", "| cccc | d |" }
local ALIGNED = { "| a    | bbb |", "|:-----|----:|", "| cccc |   d |" }
local NEW_ROW = "|      |     |"

local function setup(opts)
  child.lua([[require("rubric").setup(...)]], { opts })
end

local function open(lines, filetype)
  child.cmd("enew")
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  -- What is undone below starts here.
  child.lua("vim.bo.undolevels = vim.bo.undolevels")
  child.bo.filetype = filetype or "markdown"
end

local function lines()
  return child.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function cursor()
  return child.api.nvim_win_get_cursor(0)
end

local function put_cursor(row, col)
  child.api.nvim_win_set_cursor(0, { row, col })
end

local function mode()
  return child.api.nvim_get_mode().mode
end

local function with(list, ...)
  return vim.list_extend(vim.list_slice(list), { ... })
end

-- A global mapping of `lhs` in Insert mode that counts its runs in `_G.runs` and types nothing.
local function map_global(lhs, map_mode)
  child.lua(
    [[
      local lhs, mode = ...
      _G.runs = 0
      vim.keymap.set(mode, lhs, function() _G.runs = _G.runs + 1 end)
    ]],
    { lhs, map_mode or "i" }
  )
end

local function runs()
  return child.lua_get("_G.runs")
end

T["moving"] = MiniTest.new_set({ parametrize = { { "n" }, { "i" } } })

T["moving"]["goes on cell by cell across rows, past the delimiter row"] = function(in_mode)
  open(with(ALIGNED, "| e    |   f |"))
  put_cursor(1, 2)
  if in_mode == "i" then
    child.type_keys("i")
  end
  local seen = {}
  for _ = 1, 5 do
    child.type_keys("<Tab>")
    seen[#seen + 1] = cursor()
  end
  eq(seen, { { 1, 9 }, { 3, 2 }, { 3, 11 }, { 4, 2 }, { 4, 11 } })
  eq(mode(), in_mode)
  seen = {}
  for _ = 1, 5 do
    child.type_keys("<S-Tab>")
    seen[#seen + 1] = cursor()
  end
  eq(seen, { { 4, 2 }, { 3, 11 }, { 3, 2 }, { 1, 9 }, { 1, 2 } })
  eq(lines(), with(ALIGNED, "| e    |   f |"))
  eq(helpers.notifications(child), {})
end

T["moving"]["aligns the table, the cursor being in the target cell"] = function(in_mode)
  open(RAW)
  put_cursor(1, 2)
  child.type_keys(in_mode == "i" and "i" or "", "<Tab>")
  eq(lines(), ALIGNED)
  eq(cursor(), { 1, 9 })
end

T["moving"]["adds a row of empty cells after the last cell, and goes on in it"] = function(in_mode)
  open(with(RAW, "", "text"))
  put_cursor(3, 9)
  child.type_keys(in_mode == "i" and "i" or "", "<Tab>")
  eq(lines(), with(ALIGNED, NEW_ROW, "", "text"))
  eq(cursor(), { 4, 2 })
  -- tree-sitter cannot read a table with such a row: the moves work, and it is drawn whole.
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, { 2, 0 }, { 2, -1 }, {}) > 0"
  )
  eq(vim.tbl_contains(helpers.mark_rows(child), 0), true)
  child.type_keys("<Tab>")
  eq(cursor(), { 4, 9 })
  child.type_keys("<Tab>")
  eq(lines(), with(ALIGNED, NEW_ROW, NEW_ROW, "", "text"))
  eq(cursor(), { 5, 2 })
  child.type_keys("<S-Tab>", "<S-Tab>", "<S-Tab>")
  eq(cursor(), { 3, 11 })
end

T["moving"]["back from the first cell of the header does nothing"] = function(in_mode)
  open(RAW)
  put_cursor(1, 2)
  child.type_keys(in_mode == "i" and "i" or "", "<S-Tab>")
  eq(lines(), RAW)
  eq(cursor(), { 1, 2 })
  eq(mode(), in_mode)
end

T["cells"] = MiniTest.new_set()

T["cells"]["the delimiter row leads to the body and to the header"] = function()
  open(ALIGNED)
  put_cursor(2, 9)
  child.type_keys("<Tab>")
  eq(cursor(), { 3, 2 })
  put_cursor(2, 9)
  child.type_keys("<S-Tab>")
  eq(cursor(), { 1, 9 })
end

T["cells"]["a table without body rows gets its first one"] = function()
  open({ "| a | b |", "|---|---|" })
  put_cursor(2, 0)
  child.type_keys("<Tab>")
  eq(lines(), { "| a | b |", "|---|---|", "|   |   |" })
  eq(cursor(), { 3, 2 })
end

T["cells"]["the leading pipe is before the first cell, the end of a row in its last one"] = function()
  open(ALIGNED)
  put_cursor(3, 0)
  child.type_keys("<Tab>")
  eq(cursor(), { 3, 2 })
  put_cursor(3, 0)
  child.type_keys("<S-Tab>")
  eq(cursor(), { 1, 9 })
  child.type_keys("A", "<Tab>")
  eq(cursor(), { 3, 2 })
end

T["cells"]["a short row gets the cells it lacks"] = function()
  open(with(ALIGNED, "| e |"))
  put_cursor(4, 2)
  child.type_keys("<Tab>")
  eq(lines(), with(ALIGNED, "| e    |     |"))
  eq(cursor(), { 4, 9 })
end

T["cells"]["wide characters and escaped pipes are text"] = function()
  open({ "| 日本 | b |", "|--|--|", "| x \\| y | z |" })
  put_cursor(3, 2)
  child.type_keys("<Tab>")
  eq(lines(), { "| 日本   | b |", "|--------|---|", "| x \\| y | z |" })
  eq(cursor(), { 3, 11 })
end

T["cells"]["rows of empty cells anywhere are rows"] = function()
  open({ "| a | b |", "|---|---|", "| 1 | 2 |", "|||", "| | |", "| 3 | 4 |" })
  put_cursor(3, 6)
  child.type_keys("<Tab>")
  eq(lines(), { "| a | b |", "|---|---|", "| 1 | 2 |", "|   |   |", "|   |   |", "| 3 | 4 |" })
  eq(cursor(), { 4, 2 })
  child.type_keys("<Tab>", "<Tab>", "<Tab>", "<Tab>")
  eq(cursor(), { 6, 2 })
end

T["cells"]["a header of empty cells is one"] = function()
  open({ "||||", "|---|---|---|" })
  put_cursor(1, 0)
  child.type_keys("<Tab>")
  eq(lines(), { "|   |   |   |", "|---|---|---|" })
  eq(cursor(), { 1, 2 })
end

T["cells"]["a new row keeps the marks of a quote and the indentation of a list"] = function()
  open({ "> | a |", "> |---|", "> | b |" })
  put_cursor(3, 4)
  child.type_keys("<Tab>", "<Tab>")
  eq(lines(), { "> | a |", "> |---|", "> | b |", "> |   |", "> |   |" })
  eq(cursor(), { 5, 4 })
  open({ "- | a |", "  |---|", "  | b |" })
  put_cursor(3, 4)
  child.type_keys("<Tab>", "<Tab>")
  eq(lines(), { "- | a |", "  |---|", "  | b |", "  |   |", "  |   |" })
end

T["cells"]["a new row ends in the carriage return the others end in"] = function()
  open({ "| a |\r", "|---|\r", "| b |\r" })
  put_cursor(3, 2)
  child.type_keys("<Tab>")
  eq(lines(), { "| a |\r", "|---|\r", "| b |\r", "|   |\r" })
end

T["cells"]["rows of dashes are rows, in every table of the buffer"] = function()
  open(with({ "- | a |", "  |---|", "- | b |", "  |---|", "" }, "| a | b |", "|:-:|---|", "| 1 | 2 |"))
  put_cursor(8, 6)
  child.type_keys("i", "<Tab>", "-", "<Tab>", "-", "<Tab>", "-")
  eq(vim.list_slice(lines(), 6), {
    "| a | b |",
    "|:-:|---|",
    "| 1 | 2 |",
    "| - | - |",
    "| -  |   |",
  })
  child.type_keys("<Esc>")
  put_cursor(4, 4)
  child.type_keys("<S-Tab>")
  eq(cursor(), { 3, 4 })
end

T["cells"]["a table right after a list item or a heading is one of its own"] = function()
  local tbl = { "| c | d |", "|---|---|", "| 1 | 2 |" }
  open(vim.list_extend({ "- | a |", "  |---|", "  | b |" }, tbl))
  put_cursor(6, 2)
  child.type_keys("<Tab>")
  eq(cursor(), { 6, 6 })
  open(vim.list_extend(with(tbl, "# h | i"), tbl))
  put_cursor(7, 2)
  child.type_keys("<Tab>")
  eq(cursor(), { 7, 6 })
end

T["cells"]["a body row may have no pipe"] = function()
  open({ "| a |", "|---|", "| b |", "foo" })
  put_cursor(4, 1)
  child.type_keys("i", "<Tab>")
  eq(lines(), { "| a   |", "|-----|", "| b   |", "| foo |", "|     |" })
  eq(cursor(), { 5, 2 })
end

T["undo"] = MiniTest.new_set()

T["undo"]["takes back a move and its new row in one step"] = function()
  open(RAW)
  put_cursor(3, 9)
  child.type_keys("<Tab>")
  eq(lines(), with(ALIGNED, NEW_ROW))
  child.type_keys("u")
  eq(lines(), RAW)
  child.type_keys("<C-r>")
  eq(lines(), with(ALIGNED, NEW_ROW))
end

T["undo"]["in Insert mode, keeps a move apart from the text typed before and after it"] = function()
  open(RAW)
  put_cursor(3, 9)
  child.type_keys("i", "X", "<Tab>", "new")
  child.type_keys("<Esc>")
  local typed = { "| a | bbb |", "|:-|-:|", "| cccc | Xd |" }
  local moved = { "| a    | bbb |", "|:-----|----:|", "| cccc |  Xd |", NEW_ROW }
  local steps = {}
  for _ = 1, 10 do
    child.type_keys("u")
    local now = lines()
    if not vim.deep_equal(now, steps[#steps]) then
      steps[#steps + 1] = now
    end
  end
  -- The first `u` may take back the alignment on <Esc> only.
  -- The last one is the empty buffer.
  eq({ steps[#steps - 3], steps[#steps - 2], steps[#steps - 1] }, { moved, typed, RAW })
end

T["undo"]["text typed after a move that changed nothing can be undone"] = function()
  open(ALIGNED)
  put_cursor(1, 9)
  child.type_keys("i", "<Tab>", "Z", "<Esc>")
  eq(lines()[3], "| Zcccc |   d |")
  child.type_keys("u", "u")
  eq(lines(), ALIGNED)
end

T["elsewhere"] = MiniTest.new_set()

T["elsewhere"]["Tab in Insert mode inserts a tab: in text, in code, in text with a pipe"] = function()
  open(with({ "text", "```", "| a | b |", "|---|---|", "```", "" }, "a | b"))
  child.bo.expandtab = false
  for _, row in ipairs({ 1, 3, 7 }) do
    local before = lines()[row]
    put_cursor(row, 0)
    child.type_keys("i", "<Tab>", "<Esc>")
    eq(lines()[row], "\t" .. before)
  end
end

T["elsewhere"]["Tab in Normal mode goes on in the jump list, with a count too"] = function()
  open({ "one", "two", "three", "four" })
  child.type_keys("2G", "3G", "4G", "3<C-o>")
  eq(cursor()[1], 1)
  child.type_keys("<Tab>")
  eq(cursor()[1], 2)
  child.type_keys("2<Tab>")
  eq(cursor()[1], 4)
end

T["elsewhere"]["runs a global mapping of the key, in each mode"] = function()
  for _, map_mode in ipairs({ "i", "n" }) do
    for _, key in ipairs({ "<Tab>", "<S-Tab>" }) do
      map_global(key, map_mode)
      open({ "text" })
      child.type_keys(map_mode == "i" and "i" or "", key)
      eq(runs(), 1)
      -- In a table the key moves.
      child.type_keys("<Esc>")
      open(ALIGNED)
      put_cursor(3, 2)
      child.type_keys(map_mode == "i" and "i" or "", key)
      eq(runs(), 1)
      eq(cursor(), key == "<Tab>" and { 3, 11 } or { 1, 9 })
      child.type_keys("<Esc>")
    end
  end
end

T["elsewhere"]["a recursive expression mapping that returns its key runs once"] = function()
  child.cmd([[
    function! Expr(keys)
      let g:runs = get(g:, 'runs', 0) + 1
      return a:keys
    endfunction
    imap <expr> <Tab> Expr("\<Tab>")
    imap <expr> <S-Tab> Expr("\<S-Tab>x")
  ]])
  open({ "text" })
  child.bo.expandtab = false
  child.type_keys("i", "<Tab>", "<S-Tab>")
  eq({ lines()[1], child.g.runs }, { "\t\txtext", 2 })
  child.lua([[
    vim.keymap.set("i", "<Tab>", function()
      vim.g.runs = vim.g.runs + 1
      return "<Tab>"
    end, { expr = true, remap = true })
  ]])
  child.type_keys("<Tab>")
  eq({ lines()[1], child.g.runs }, { "\t\tx\ttext", 3 })
end

T["elsewhere"]["an insert from Visual block mode has no moves"] = function()
  open({ "| a | b |", "|---|---|", "| c | d |", "| e | f |" })
  child.bo.expandtab = false
  put_cursor(3, 2)
  child.type_keys("<C-v>", "j", "I", "xy", "<Tab>", "Q", "<Esc>")
  eq(vim.list_slice(lines(), 3), { "| xy\tQc | d |", "| xy\tQe | f |" })
end

T["elsewhere"]["a buffer-local mapping is used instead of rubric's"] = function()
  child.cmd("autocmd FileType markdown inoremap <buffer> <Tab> mine")
  open(ALIGNED)
  put_cursor(3, 2)
  child.type_keys("i", "<Tab>")
  eq(lines()[3], "| minecccc |   d |")
end

T["elsewhere"]["the moves are back after a block insert left with CTRL-C"] = function()
  open({ "| a | b |", "|---|---|", "| c | d |", "| e | f |" })
  put_cursor(3, 2)
  child.type_keys("<C-v>", "j", "I", "x", "<C-c>")
  put_cursor(3, 2)
  child.type_keys("i", "<Tab>")
  eq(cursor(), { 3, 7 })
end

T["elsewhere"]["Replace mode and a buffer that is not modifiable have no moves"] = function()
  open(ALIGNED)
  child.bo.expandtab = false
  put_cursor(3, 2)
  child.type_keys("R", "<Tab>")
  eq(lines()[3], "| \tccc |   d |")
  child.type_keys("<Esc>")
  open(ALIGNED)
  child.bo.modifiable = false
  child.type_keys("<Tab>")
  eq(cursor(), { 1, 0 })
end

T["other plugins"] = MiniTest.new_set()

-- The popup menu open in a cell, with no entry selected.
local function open_menu()
  child.o.completeopt = "menu,menuone,noselect"
  open(with(ALIGNED, "", "ccccd"))
  put_cursor(3, 6)
  child.type_keys("i", "<C-n>")
  eq(child.fn.pumvisible(), 1)
end

T["other plugins"]["a global mapping gets the key while the popup menu is open"] = function()
  map_global("<Tab>")
  open_menu()
  child.type_keys("<Tab>")
  eq(runs(), 1)
  eq(cursor(), { 3, 6 })
end

T["other plugins"]["without one, Tab closes the popup menu and moves"] = function()
  open_menu()
  child.type_keys("<Tab>")
  eq(child.fn.pumvisible(), 0)
  eq(cursor(), { 3, 11 })
  eq(lines(), with(ALIGNED, "", "ccccd"))
end

T["other plugins"]["Tab does not insert an entry that is only selected"] = function()
  child.o.completeopt = "menu,menuone,noinsert"
  open(with(ALIGNED, "", "ccccd"))
  put_cursor(3, 6)
  child.type_keys("i", "<C-n>")
  eq(child.fn.complete_info({ "selected" }).selected, 0)
  child.type_keys("<Tab>")
  eq(cursor(), { 3, 11 })
  eq(lines(), with(ALIGNED, "", "ccccd"))
end

T["other plugins"]["Tab keeps an entry that was inserted"] = function()
  child.o.completeopt = "menu,menuone"
  open(with(ALIGNED, "", "ccccd"))
  put_cursor(3, 6)
  child.type_keys("i", "<C-n>", "<Tab>")
  eq(lines()[3], "| ccccd |   d |")
  eq(cursor(), { 3, 12 })
end

T["other plugins"]["Tab ends a completion that shows no menu"] = function()
  child.o.completeopt = "menu"
  for _, word in ipairs({ "ccccd", "zzz" }) do
    open(with(ALIGNED, "", word))
    put_cursor(3, 6)
    child.type_keys("i", "<C-n>")
    eq({ mode(), child.fn.pumvisible() }, { "ic", 0 })
    child.type_keys("<Tab>")
    eq(mode(), "i")
    local moved = lines()[3]
    child.type_keys("<C-e>")
    -- CTRL-E inserts what is below the cursor again, and is no longer the completion's.
    eq(#lines()[3] - #moved <= 1, true)
    eq(#lines(), 5)
    child.type_keys("<Esc>")
  end
end

T["other plugins"]["a global mapping gets the key while the menu of nvim-cmp or blink.cmp is open"] = function()
  map_global("<Tab>")
  for index, plugin in ipairs({ { "cmp", "visible" }, { "blink.cmp", "is_visible" } }) do
    child.lua(
      [[
      local name, method = ...
      _G.shown = true
      package.loaded[name] = { [method] = function() return _G.shown end }
    ]],
      plugin
    )
    open(ALIGNED)
    put_cursor(3, 2)
    child.type_keys("i", "<Tab>")
    eq(runs(), index)
    child.lua("_G.shown = false")
    child.type_keys("<Tab>")
    eq(runs(), index)
    eq(cursor(), { 3, 11 })
    child.type_keys("<Esc>")
  end
end

T["other plugins"]["an active snippet of Neovim gets the key, with its own mapping"] = function()
  open(ALIGNED)
  put_cursor(3, 2)
  child.type_keys("i")
  child.lua([[vim.snippet.expand("${1:x}-${2:y}")]])
  child.type_keys("<Tab>")
  eq(child.lua_get("vim.snippet.active({ direction = -1 })"), true)
  eq(cursor()[1], 3)
  eq(lines()[3], "| x-ycccc |   d |")
end

T["other plugins"]["an active snippet of LuaSnip gets the key, in the direction it can jump"] = function()
  map_global("<Tab>")
  child.lua([[package.loaded.luasnip = { locally_jumpable = function(dir) return dir == 1 end }]])
  open(ALIGNED)
  put_cursor(3, 2)
  child.type_keys("i", "<Tab>")
  eq(runs(), 1)
  child.type_keys("<S-Tab>")
  eq(cursor(), { 1, 9 })
end

T["other plugins"]["an active snippet of LuaSnip does not stop the moves when no mapping handles it"] = function()
  child.lua([[package.loaded.luasnip = { locally_jumpable = function() return true end }]])
  open(ALIGNED)
  put_cursor(3, 2)
  child.type_keys("i", "<Tab>")
  eq(cursor(), { 3, 11 })
end

T["abbreviation"] = function()
  child.cmd("iabbrev teh the")
  open(ALIGNED)
  put_cursor(3, 2)
  child.type_keys("i", "teh ", "teh", "<Tab>")
  eq(lines()[3], "| the thecccc |   d |")
end

T["abbreviation that reads the next key"] = function()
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
  local moved = { "| a     | b |", "|-------|---|", "| c the | d |" }
  for _, abbreviation in ipairs(cases) do
    child.cmd("iabclear")
    child.cmd(abbreviation)
    for key, target in pairs({ ["<Tab>"] = { 3, 10 }, ["<S-Tab>"] = { 1, 10 } }) do
      open({ "| a | b |", "| --- | --- |", "| c | d |" })
      put_cursor(3, 3)
      child.type_keys("i", " teh", key)
      eq({ abbreviation, key, lines(), cursor(), mode() }, { abbreviation, key, moved, target, "i" })
      child.type_keys("<Esc>")
    end
    -- With the next keys typed ahead, as in a macro, Enter in a list among them.
    open({ "| a | b |", "| --- | --- |", "| c | d |", "", "- a" })
    put_cursor(3, 3)
    child.type_keys("i teh<Tab>teh <Tab>x<Esc>GA teh<CR>y<Esc>")
    eq({ abbreviation, lines()[3]:match("^| c the |") }, { abbreviation, "| c the |" })
    eq({ abbreviation, vim.list_slice(lines(), #lines() - 1) }, { abbreviation, { "- a the", "- y" } })
  end
  eq(helpers.notifications(child), {})
end

T["abbreviation expands once and leaves no mapping of CTRL-]"] = function()
  child.cmd("iabbrev teh the")
  child.cmd("iabbrev the THE")
  open(ALIGNED)
  put_cursor(3, 2)
  child.type_keys("i", "teh", "<Tab>")
  eq(lines()[3], "| thecccc |   d |")
  eq(child.fn.mapcheck("<C-]><Plug>", "i") .. child.fn.mapcheck("<C-]><Plug>", "n"), "")
end

T["abbreviation that presses the key of another helper"] = function()
  -- Mapped by the user, so that the text of an abbreviation can use them.
  child.cmd("imap <Tab> <Plug>(rubric-table-next)")
  child.cmd("imap <S-Tab> <Plug>(rubric-table-prev)")
  child.cmd("imap <CR> <Plug>(rubric-list-enter)")
  child.cmd("iabbrev foo foo<CR>bar")
  open({ "> | a | b |", "> | --- | --- |", "> | c | d |" })
  put_cursor(3, 5)
  child.type_keys("i", " foo", "<Tab>", "X")
  eq(lines()[4], "> | bar   | Xd |")
  child.type_keys("<Esc>")

  child.cmd("iabbrev foo foo<S-Tab>")
  open({ "| a | b |", "| --- | --- |", "| c | d |" })
  put_cursor(3, 3)
  child.type_keys("i", " foo", "<Tab>", "X", "<Esc>")
  -- One cell back, and one on.
  eq(lines()[3], "| Xc foo | d |")
  eq(child.fn.mapcheck("<C-]><Plug>", "i"), "")
end

T["keymaps"] = MiniTest.new_set()

T["keymaps"]["move the keys; outside a table the new key does its own action"] = function()
  setup({ keymaps = { table_next = "<C-l>", table_prev = "<leader>p" } })
  open(ALIGNED)
  child.type_keys("<C-l>")
  eq(cursor(), { 1, 2 })
  child.type_keys("<C-l>", "\\p")
  eq(cursor(), { 1, 2 })
  eq(child.fn.maparg("<Tab>", "n"), "")
  setup({ keymaps = { table_next = "x" } })
  open({ "text" })
  child.type_keys("x")
  eq(lines(), { "ext" })
end

T["keymaps"]["a key that types text is set in Normal mode only"] = function()
  child.g.mapleader = " "
  setup({ keymaps = { table_next = "<leader>n" } })
  open(ALIGNED)
  put_cursor(3, 2)
  child.type_keys(" n")
  eq(cursor(), { 3, 11 })
  put_cursor(3, 2)
  child.type_keys("i", "a new ")
  eq(lines()[3], "| a new cccc |   d |")
end

T["keymaps"]["= false turns a key off; the <Plug> mappings stay"] = function()
  setup({ keymaps = { table_next = false, table_prev = false } })
  open(ALIGNED)
  eq(child.fn.maparg("<Tab>", "n"), "")
  eq(child.fn.maparg("<S-Tab>", "n"), "")
  child.cmd([[nmap gn <Plug>(rubric-table-next)]])
  child.cmd([[nmap gp <Plug>(rubric-table-prev)]])
  child.type_keys("gn", "gn")
  eq(cursor(), { 1, 9 })
  child.type_keys("gp")
  eq(cursor(), { 1, 2 })
end

T["keymaps"]["go with :Rubric disable"] = function()
  open(ALIGNED)
  child.cmd("Rubric disable")
  eq(child.fn.maparg("<Tab>", "n"), "")
end

T[":Rubric table"] = MiniTest.new_set()

T[":Rubric table"]["next and prev move, in any buffer and with auto_align off"] = function()
  setup({ tables = { auto_align = false } })
  open(RAW, "text")
  put_cursor(3, 9)
  child.cmd("Rubric table next")
  eq(lines(), with(ALIGNED, NEW_ROW))
  eq(cursor(), { 4, 2 })
  child.cmd("Rubric table prev")
  eq(cursor(), { 3, 11 })
  eq(helpers.notifications(child), {})
end

T[":Rubric table"]["reports that there is no table, and the usage"] = function()
  open({ "text" })
  child.cmd("Rubric table next")
  child.cmd("Rubric table foo")
  child.cmd("Rubric table")
  child.cmd("Rubric table next 2")
  local usage = { msg = "[rubric] usage: :Rubric table align|next|prev", level = vim.log.levels.ERROR }
  eq(helpers.notifications(child), {
    { msg = "[rubric] no table under the cursor", level = vim.log.levels.ERROR },
    usage,
    usage,
    usage,
  })
  eq(child.fn.getcompletion("Rubric table ", "cmdline"), { "align", "next", "prev" })
end

return T
