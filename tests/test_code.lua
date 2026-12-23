-- Code blocks: the band, the hidden fences, the language label, the alias table, nesting, the
-- two widths, the cursor line and the options (lua/rubric/elements/code.lua,
-- lua/rubric/languages.lua). The child has the parsers Neovim ships only (c, lua, markdown,
-- query, vim, vimdoc): a case that needs an installed parser uses one of those.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local CODE = "tests/fixtures/code.md"
local PLAIN = "tests/fixtures/code_plain.md"
local NESTED = "tests/fixtures/code_nested.md"
local INDENTED = "tests/fixtures/code_indent.md"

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
-- window's edge, its highlight and priority), what is hidden, the label and the padding.
local function parts(row)
  return child.lua(
    [[
      local row = ...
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
        elseif d.hl_group then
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
    { row }
  )
end

local function full_band(col, hl)
  return { col = col, hl = hl or "RubricCode", priority = 90, to_edge = true }
end

local LABEL_HL = { "RubricCode", "RubricCodeLabel" }

-- Wait until tree-sitter has a tree of `lang` over `row` of the current buffer.
local function wait_injected(lang, row)
  helpers.wait(
    child,
    ("vim.treesitter.get_parser(0):language_for_range({ %d, 0, %d, 1 }):lang() == %q"):format(row, row, lang)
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

T["width"] = MiniTest.new_set()

T["width"]["full reaches the right edge of every window"] = function()
  open(CODE, 2)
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

T["width"]["block measures tabs by the buffer's own 'tabstop' when another buffer is current"] = function()
  setup({ code = { width = "block" } })
  buffer({ "text", "", "```", "\tab", "123456", "```" })
  child.bo.tabstop = 2
  local buf = child.api.nvim_get_current_buf()
  -- The padding of "\tab": 2 columns to the 6 of the longest line with a 'tabstop' of 2. With
  -- the 8 of the new buffer the line would be the longest one, and have no padding.
  local padding = ([[(function()
    local ns = vim.api.nvim_get_namespaces().rubric
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(%d, ns, { 3, 0 }, { 3, -1 }, { details = true })) do
      if mark[4].virt_text then
        return #mark[4].virt_text[1][1]
      end
    end
    return 0
  end)()]]):format(buf)
  helpers.wait(child, padding .. " == 2")
  child.cmd("new")
  eq(child.bo.tabstop, 8)
  child.lua([[require("rubric.render").render(..., function() return true end)]], { buf })
  child.lua("vim.wait(200)")
  eq(child.lua_get(padding), 2)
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
  buffer({ "text", "", "```c++", "int x;", "```", "", "```{.lua}", "local x", "```" })
  child.cmd("normal! 2G")
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
  eq(parts(2), { band = full_band(0), hidden = { 0, 6 } })
  eq(parts(6), { band = full_band(0), hidden = { 0, 9 } })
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

return T
