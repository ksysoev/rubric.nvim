-- The window of a Mermaid diagram: :Rubric mermaid, its <Plug> mapping and `keymaps.mermaid`
-- (lua/rubric/mermaid_view.lua). The drawing in place has its specs in tests/test_mermaid.lua.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local TD = "tests/fixtures/mermaid.md"
local FULL = "tests/fixtures/mermaid_full.md"
local NESTED = "tests/fixtures/mermaid_nested.md"
local SEQUENCE = "tests/fixtures/mermaid_sequence.md"
local PLUG = "<Plug>(rubric-mermaid)"

local AB = { "┌───┐   ┌───┐", "│ A ├──►│ B │", "└───┘   └───┘" }
local NO_BLOCK = "[rubric] no Mermaid block under the cursor"

local function setup(opts)
  child.lua([[require("rubric").setup(...)]], { opts })
end

-- A scratch buffer with `lines`, the cursor on line `line`.
local function buffer(lines, line, filetype)
  child.lua(
    [[
      local lines, line, filetype = ...
      vim.cmd("enew")
      vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
      vim.bo.filetype = filetype
      vim.bo.modified = false
      vim.api.nvim_win_set_cursor(0, { line, 0 })
    ]],
    { lines, line or 1, filetype or "markdown" }
  )
end

local function screen(lines, columns)
  child.o.lines = lines
  child.o.columns = columns
end

local function floating()
  return child.api.nvim_win_get_config(0).relative ~= ""
end

local function lines()
  return child.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function messages()
  return vim.tbl_map(function(note)
    return note.msg
  end, helpers.notifications(child))
end

-- Nothing was opened, and `msg` was shown as an error.
local function expect_message(msg)
  eq(#child.api.nvim_list_wins(), 1)
  eq(helpers.notifications(child), { { msg = msg, level = vim.log.levels.ERROR } })
  child.lua("_G.notifications = {}")
end

-- The rows of the diagram drawn in place in the current buffer, as `{ text, group }` runs.
local function in_place()
  return child.lua([[
    local ns = vim.api.nvim_get_namespaces().rubric
    local rows, below = {}, {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
      local d = mark[4]
      if d.virt_lines then
        below = d.virt_lines
      elseif d.virt_text and d.right_gravity == false then
        rows[#rows + 1] = d.virt_text
      end
    end
    return vim.list_extend(rows, below)
  ]])
end

-- The rows of the current buffer as `{ text, group }` runs, by the marks of the view.
local function in_float()
  return child.lua([[
    local ns = vim.api.nvim_get_namespaces()["rubric.mermaid_view"]
    local rows = {}
    for index, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
      local runs, col = {}, 0
      local marks = vim.api.nvim_buf_get_extmarks(0, ns, { index - 1, 0 }, { index - 1, -1 }, { details = true })
      for _, mark in ipairs(marks) do
        if mark[3] > col then
          runs[#runs + 1] = { line:sub(col + 1, mark[3]) }
        end
        col = mark[4].end_col
        runs[#runs + 1] = { line:sub(mark[3] + 1, col), mark[4].hl_group }
      end
      if col < #line or #runs == 0 then
        runs[#runs + 1] = { line:sub(col + 1) }
      end
      rows[index] = runs
    end
    return rows
  ]])
end

-- The float with its border lies within the editor, above the command line.
local function expect_in_editor()
  local box = child.lua([[
    local config = vim.api.nvim_win_get_config(0)
    return { config.row, config.col, config.row + config.height + 2, config.col + config.width + 2 }
  ]])
  eq(box[1] >= 0 and box[2] >= 0, true)
  eq(box[3] <= child.o.lines - child.o.cmdheight, true)
  eq(box[4] <= child.o.columns, true)
end

-- The lines and the columns of the current window that were on screen at some point while `key`
-- was typed `count` times.
local function seen(key, count)
  return child.lua(
    [[
      local key, count = ...
      local rows, columns = {}, {}
      for step = 0, count do
        if step > 0 then
          vim.cmd("normal! " .. key)
        end
        vim.cmd("redraw")
        for row = vim.fn.line("w0"), vim.fn.line("w$") do
          rows[row] = true
        end
        local left = vim.fn.winsaveview().leftcol
        for column = left + 1, left + vim.api.nvim_win_get_width(0) do
          columns[column] = true
        end
      end
      return { rows = #vim.tbl_keys(rows), columns = #vim.tbl_keys(columns) }
    ]],
    { key, count }
  )
end

T["window"] = MiniTest.new_set()

T["window"]["shows the diagram as in place, with its highlights"] = function()
  child.o.lines = 60
  child.o.columns = 160
  for _, path in ipairs({ TD, FULL, SEQUENCE }) do
    helpers.edit(child, path)
    child.cmd("normal! gg")
    helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
    local drawn = in_place()
    eq(#drawn > 5, true)
    child.fn.search("```mermaid")
    child.cmd("Rubric mermaid")
    eq(floating(), true)
    eq({ path, in_float() }, { path, drawn })
    child.type_keys("q")
  end
  eq(messages(), {})
end

T["window"]["opens from every line of the block, fences included"] = function()
  local text = { "Text", "```mermaid", "graph LR", "A --> B", "```", "Text" }
  for line = 2, 5 do
    buffer(text, line)
    child.cmd("Rubric mermaid")
    eq({ line, floating(), lines() }, { line, true, AB })
    child.type_keys("q")
  end
  eq(messages(), {})
end

T["window"]["is as large as the diagram, with a screenshot"] = function()
  child.o.lines = 20
  -- No ruler: Neovim 0.13 puts it a cell further to the right.
  child.o.ruler = false
  helpers.edit(child, TD)
  child.cmd("normal! 4G")
  child.cmd("Rubric mermaid")
  eq(child.api.nvim_win_get_width(0), 20)
  eq(child.api.nvim_win_get_height(0), #lines())
  expect_in_editor()
  helpers.expect_screenshot(child)
end

T["window"]["reaches every row of a diagram taller than the editor"] = function()
  screen(22, 80)
  local chain = "flowchart TD; N1"
  for index = 2, 12 do
    chain = chain .. " --> N" .. index
  end
  buffer({ "# Tall", "", "```mermaid", chain, "```" }, 4)
  child.cmd("Rubric mermaid")
  eq(#lines(), 58)
  expect_in_editor()
  eq(seen("j", 57).rows, 58)
end

T["window"]["reaches every column of a diagram wider than the editor, with wrap on or off"] = function()
  screen(22, 60)
  for _, wrap in ipairs({ true, false }) do
    child.o.wrap = wrap
    buffer({
      "# Wide",
      "",
      "```mermaid",
      "graph LR",
      "A[The first of the four boxes]",
      "A --> B[The second one of them]",
      "B --> C[The third one]",
      "C --> D[The last one]",
      "```",
    }, 4)
    child.cmd("Rubric mermaid")
    local width = child.fn.strdisplaywidth(lines()[2])
    eq(width > 90, true)
    eq(child.wo.wrap, false)
    expect_in_editor()
    child.cmd("normal! j0")
    eq(seen("l", width - 1).columns, width)
    eq(helpers.screen_text(child):find("The last one │", 1, true) ~= nil, true)
    child.type_keys("q")
  end
end

T["window"]["shows a chart as wide as the editor allows"] = function()
  local text = { "```mermaid", "pie", '"Dogs" : 386', '"Cats" : 85', "```" }
  local function width()
    return math.max(unpack(vim.tbl_map(vim.api.nvim_strwidth, lines())))
  end
  -- The last one is wider than any drawing of the package.
  for columns, expected in pairs({ [60] = 58, [200] = 198, [710] = 700 }) do
    screen(22, columns)
    buffer(text, 2)
    child.cmd("Rubric mermaid")
    eq({ width(), child.api.nvim_win_get_width(0) }, { expected, expected })
    expect_in_editor()
    child.type_keys("q")
  end
  eq(messages(), {})
end

T["window"]["leaves out the indentation and the quote bars around the block"] = function()
  helpers.edit(child, NESTED)
  child.cmd("normal! 4G")
  child.cmd("Rubric mermaid")
  eq(lines(), AB)
  child.type_keys("q")
  child.cmd("normal! 9G")
  child.cmd("Rubric mermaid")
  eq(
    lines(),
    { "┌───┐   ┌───┐", "│ C ├──►│ D │", "└───┘   └───┘" }
  )
end

T["window"]["has a buffer that cannot be modified and is wiped when it closes"] = function()
  buffer({ "```mermaid", "graph LR", "A --> B", "```" })
  child.cmd("Rubric mermaid")
  local buf = child.api.nvim_get_current_buf()
  eq(child.bo.modifiable, false)
  eq(child.bo.buftype, "nofile")
  child.type_keys("q")
  eq(child.api.nvim_buf_is_valid(buf), false)
end

T["window"]["closes with q, back at the cursor in the source"] = function()
  buffer({ "Text", "```mermaid", "graph LR", "A --> B", "```" })
  child.cmd("vsplit")
  child.cmd("wincmd l")
  local win = child.api.nvim_get_current_win()
  child.api.nvim_win_set_cursor(win, { 4, 5 })
  child.cmd("Rubric mermaid")
  child.type_keys("jj$")
  child.type_keys("q")
  eq(#child.api.nvim_list_wins(), 2)
  eq(child.api.nvim_get_current_win(), win)
  eq(child.api.nvim_win_get_cursor(win), { 4, 5 })
end

T["window"]["shows every row with folds set for all windows"] = function()
  buffer({ "```mermaid", "graph TD", "Start --> A", "Start --> B", "```" })
  child.cmd("set foldmethod=indent foldlevel=0 shiftwidth=2")
  child.cmd("Rubric mermaid")
  for row = 1, #lines() do
    eq(child.fn.foldclosed(row), -1)
  end
end

T["window"]["leaves the cursor of the source alone with windows bound to each other"] = function()
  local text = { "```mermaid", "graph TD", "A --> B --> C --> D", "```" }
  for index = 1, 40 do
    text[#text + 1] = "Line " .. index
  end
  buffer(text, 3)
  child.cmd("set scrollbind cursorbind")
  local win = child.api.nvim_get_current_win()
  child.cmd("Rubric mermaid")
  child.type_keys("15j")
  eq(child.api.nvim_win_get_cursor(0)[1], 16)
  eq(child.api.nvim_win_get_cursor(win), { 3, 0 })
  child.type_keys("q")
  eq(child.api.nvim_win_get_cursor(win), { 3, 0 })
end

T["window"]["opens in Normal mode from Insert mode"] = function()
  buffer({ "```mermaid", "graph LR", "A --> B", "```" }, 3)
  child.cmd("nmap gM " .. PLUG)
  child.type_keys("A", "<C-o>", "gM")
  eq(child.api.nvim_get_mode().mode, "n")
  eq(lines(), AB)
  child.type_keys("q")
  eq(floating(), false)
  eq(child.fn.line("."), 3)
end

T["window"]["tells that it cannot close when it is the last one"] = function()
  buffer({ "```mermaid", "graph LR", "A --> B", "```" })
  child.cmd("Rubric mermaid")
  child.cmd("wincmd H")
  child.cmd("only")
  child.type_keys("q")
  eq(lines(), AB)
  expect_message("[rubric] E444: Cannot close last window")
end

T["window"]["stays within the editor when it is resized"] = function()
  screen(30, 80)
  helpers.edit(child, TD)
  child.cmd("normal! 4G")
  child.cmd("Rubric mermaid")
  local height = child.api.nvim_win_get_height(0)
  screen(10, 18)
  expect_in_editor()
  screen(30, 80)
  eq({ child.api.nvim_win_get_width(0), child.api.nvim_win_get_height(0) }, { 20, height })
  expect_in_editor()
  -- Nothing is left to do once it is closed.
  child.type_keys("q")
  screen(20, 60)
  eq(child.lua_get([[#vim.api.nvim_get_autocmds({ event = "VimResized" })]]), 0)
end

T["window"]["shows the diagram of the text now, not the one drawn last"] = function()
  buffer({ "```mermaid", "graph LR", "A --> X", "```" }, 3)
  child.lua([[
    vim.api.nvim_buf_set_lines(0, 2, 3, false, { "A --> B" })
    vim.cmd("Rubric mermaid")
  ]])
  eq(lines(), AB)
end

T["window"]["opens where nothing is rendered"] = function()
  local text = { "```mermaid", "graph LR", "A --> B", "```" }
  setup({ enabled = false, mermaid = { enabled = false } })
  for _, filetype in ipairs({ "markdown", "text" }) do
    buffer(text, 2, filetype)
    child.cmd("Rubric mermaid")
    eq(lines(), AB)
    -- The highlight groups are defined without a rendered buffer too.
    eq(in_float()[1][1], { "┌───┐", "RubricMermaidNode" })
    eq(child.api.nvim_get_hl(0, { name = "RubricMermaidNode" }).link, "Delimiter")
    child.type_keys("q")
  end
end

T["window"]["takes the highlight groups of the options"] = function()
  setup({ mermaid = { node_highlight = "Special", text_highlight = "", edge_highlight = "Comment" } })
  buffer({ "```mermaid", "graph LR", "A --> B", "```" })
  child.cmd("Rubric mermaid")
  eq(in_float()[2], {
    { "│", "Special" },
    { " A " },
    { "├", "Special" },
    { "──►", "Comment" },
    { "│", "Special" },
    { " B " },
    { "│", "Special" },
  })
end

T["message"] = MiniTest.new_set()

T["message"]["gives the reason a block has no diagram"] = function()
  local cases = {
    { { "flowchart-elk TD", "A --> B" }, '[rubric] mermaid: "flowchart-elk" is not supported' },
    { { "graph LR", "A ~~~ B" }, "[rubric] mermaid: line 2: invisible links are not supported yet" },
    { { "graph LR", "A --> [" }, "[rubric] mermaid: line 2: " },
  }
  local many = { "graph LR" }
  for index = 1, 101 do
    many[#many + 1] = "N" .. index
  end
  cases[#cases + 1] = { many, "[rubric] mermaid: too large to draw (101 nodes, 0 edges)" }
  for _, case in ipairs(cases) do
    local text = vim.list_extend({ "```mermaid" }, case[1])
    text[#text + 1] = "```"
    buffer(text, 2)
    child.cmd("Rubric mermaid")
    local msg = messages()[1]
    eq(msg:sub(1, #case[2]), case[2])
    expect_message(msg)
  end
end

T["message"]["tells that box characters are two cells wide"] = function()
  child.cmd("set listchars= fillchars= ambiwidth=double")
  buffer({ "```mermaid", "graph LR", "A --> B", "```" })
  child.cmd("Rubric mermaid")
  expect_message("[rubric] mermaid: needs single-width box characters")
end

T["message"]["tells that the cursor is in no Mermaid block"] = function()
  local text = { "Text", "```mermaid", "graph LR", "A --> B", "```", "Text", "```lua", "x = 1", "```" }
  for _, line in ipairs({ 1, 6, 8 }) do
    buffer(text, line)
    child.cmd("Rubric mermaid")
    expect_message(NO_BLOCK)
  end
end

T["keymaps"] = MiniTest.new_set()

T["keymaps"]["have a <Plug> mapping and no key by default"] = function()
  buffer({ "```mermaid", "graph LR", "A --> B", "```", "", "Text" })
  eq(child.lua_get(("vim.fn.hasmapto(%q, 'n')"):format(PLUG)), 0)
  child.cmd("nmap gM " .. PLUG)
  child.type_keys("gM")
  eq(lines(), AB)
  child.type_keys("q", "G", "gM")
  expect_message(NO_BLOCK)
end

T["keymaps"]["mermaid sets a key in rendered buffers"] = function()
  setup({ keymaps = { mermaid = "gm" } })
  local text = { "```mermaid", "graph LR", "A --> B", "```" }
  buffer(text, 1, "text")
  eq(child.fn.maparg("gm", "n"), "")
  buffer(text)
  eq(child.fn.maparg("gm", "n"), PLUG)
  child.type_keys("gm")
  eq(lines(), AB)
  child.type_keys("q")
  child.cmd("Rubric disable")
  eq(child.fn.maparg("gm", "n"), "")
end

return T
