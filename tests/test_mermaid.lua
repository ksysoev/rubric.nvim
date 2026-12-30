-- Mermaid blocks in a buffer: the diagram in place of the block, the whole block as source under
-- the cursor, the code block with a hint when the diagram cannot be drawn, the width rule and
-- the options (lua/rubric/elements/mermaid.lua, and its part of lua/rubric/elements/code.lua,
-- lua/rubric/render.lua and lua/rubric/attach.lua), and the scroll view of a diagram that does not
-- fit (lua/rubric/scroll.lua; its specs with tables are in tests/test_scroll.lua). What stands between
-- them and the package that draws has specs of its own (tests/test_mermaid_package.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local TD = "tests/fixtures/mermaid.md"
local LR = "tests/fixtures/mermaid_lr.md"
local FALLBACK = "tests/fixtures/mermaid_fallback.md"
local WIDE = "tests/fixtures/mermaid_wide.md"
local NESTED = "tests/fixtures/mermaid_nested.md"
local FULL = "tests/fixtures/mermaid_full.md"
local SEQUENCE = "tests/fixtures/mermaid_sequence.md"
local CLASS = "tests/fixtures/mermaid_class.md"
local STATE = "tests/fixtures/mermaid_state.md"
local GANTT = "tests/fixtures/mermaid_gantt.md"

-- The priority of the marks of the regex syntax fallback (SYNTAX_PRIORITY in code.lua).
local SYNTAX_PRIORITY = 101

-- Open a fixture on a screen of `lines` rows, with the cursor on `line`.
local function open(path, line, lines)
  child.o.lines = lines or 20
  helpers.edit(child, path)
  child.cmd("normal! " .. line .. "G")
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

-- What rubric drew on `row`: `hidden` (the columns of concealed text), `hidden_line` (the whole
-- line is concealed), `inline` (the virtual text in place of the line's text: a row of a
-- diagram, or a label), `below` (the virtual lines under the row), `band` (a code block's
-- background) and `padding`. Not the colors of the regex syntax fallback, which a `mermaid` block
-- shown as code gets like any block whose language has a syntax file and no parser: syntax()
-- tells those.
local function parts(row)
  return child.lua(
    [[
      local row, SYNTAX_PRIORITY = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      local out = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })) do
        local d = mark[4]
        if d.conceal_lines then
          out.hidden_line = true
        elseif d.conceal then
          out.hidden = { mark[3], d.end_col }
        elseif d.virt_lines then
          out.below = d.virt_lines
          out.overflow = d.virt_lines_overflow
        elseif d.virt_text and d.right_gravity == false then
          out.inline = { col = mark[3], chunks = d.virt_text, pos = d.virt_text_pos }
        elseif d.virt_text then
          out.padding = true
        elseif d.hl_group and d.priority ~= SYNTAX_PRIORITY then
          out.band = { col = mark[3], hl = d.hl_group }
        end
      end
      return out
    ]],
    { row, SYNTAX_PRIORITY }
  )
end

-- The highlight groups the regex syntax fallback colors `row` with, in column order.
local function syntax(row)
  return child.lua(
    [[
      local row, SYNTAX_PRIORITY = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      local groups = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })) do
        if mark[4].hl_group and mark[4].priority == SYNTAX_PRIORITY then
          groups[#groups + 1] = mark[4].hl_group
        end
      end
      return groups
    ]],
    { row, SYNTAX_PRIORITY }
  )
end

-- The text of a row of virtual text.
local function text_of(chunks)
  local text = {}
  for index, chunk in ipairs(chunks) do
    text[index] = chunk[1]
  end
  return table.concat(text)
end

-- The diagram drawn in place of the block that starts at `row`, as lines of text: the rows that
-- stand on lines of the block, then the virtual lines below them. nil when there is none.
local function diagram_at(row)
  local lines = {}
  local last = child.api.nvim_buf_line_count(0) - 1
  while row <= last do
    local drawn = parts(row)
    if drawn.band or not (drawn.inline or drawn.hidden_line) then
      break
    end
    -- A hidden line may still have the bar of its quote.
    if drawn.inline and not drawn.hidden_line then
      lines[#lines + 1] = text_of(drawn.inline.chunks)
    end
    for _, chunks in ipairs(drawn.below or {}) do
      lines[#lines + 1] = text_of(chunks)
    end
    row = row + 1
  end
  return #lines > 0 and lines or nil
end

local BAND = { col = 0, hl = "RubricCode" }
local HINT_HL = { "RubricCode", "RubricMermaidHint" }
-- The label of a `mermaid` block that is shown as a code block for no reason worth a hint.
local LABEL = { col = 0, pos = "inline", chunks = { { "mermaid", { "RubricCode", "RubricCodeLabel" } } } }

-- Give the child a log file of its own, and return a function that reads its Mermaid lines.
local function fresh_log()
  local path = child.lua([[
    vim.env.XDG_STATE_HOME = vim.fn.tempname()
    package.loaded["rubric.log"] = nil
    return require("rubric.log").path()
  ]])
  return function()
    local lines = child.lua(
      [[
        local path = ...
        return vim.uv.fs_stat(path) and vim.fn.readfile(path) or {}
      ]],
      { path }
    )
    local reasons = {}
    for _, line in ipairs(lines) do
      reasons[#reasons + 1] = line:match("WARN  (mermaid: .*)$")
    end
    return reasons
  end
end

local function expect_no_errors()
  eq(helpers.notifications(child), {})
  eq(child.v.errmsg, "")
end

local TD_LINES = {
  "     ┌───────┐",
  "     │ Start │",
  "     └───┬───┘",
  "   ┌─────┴─────┐",
  "   ▼           ▼",
  "┌──────┐   ┌───────┐",
  "│ Left │   │ Right │",
  "└──┬───┘   └───┬───┘",
  "   └─────┬─────┘",
  "         ▼",
  "      ┌─────┐",
  "      │ End │",
  "      └─────┘",
}

T["diagram"] = MiniTest.new_set()

T["diagram"]["is drawn for a block with the Pandoc class .mermaid"] = function()
  buffer({ "text", "", "```{.mermaid}", "flowchart TD", "  A --> B", "```" })
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
  eq(parts(2).hidden, { 0, 13 })
  eq(diagram_at(2) ~= nil, true)
end

T["diagram"]["is drawn for a block with the class .mermaid after an id"] = function()
  buffer({ "text", "", "```{#fig .mermaid}", "flowchart TD", "  A --> B", "```" })
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
  eq(diagram_at(2) ~= nil, true)
end

T["diagram"]["takes the place of the block as virtual text"] = function()
  open(TD, 1)
  -- The first rows of the diagram stand on the lines of the block, whose text is hidden.
  eq(parts(2), {
    hidden = { 0, 10 },
    inline = {
      col = 0,
      pos = "inline",
      chunks = { { "     " }, { "┌───────┐", "RubricMermaidNode" } },
    },
  })
  local start = parts(3)
  eq(start.hidden, { 0, 12 })
  eq(start.inline.chunks, {
    { "     " },
    { "│", "RubricMermaidNode" },
    { " " },
    { "Start", "RubricMermaidText" },
    { " " },
    { "│", "RubricMermaidNode" },
  })
  eq(parts(5).inline.chunks, { { "   " }, { "┌─────┴─────┐", "RubricMermaidEdge" } })
  eq(
    parts(6).inline.chunks,
    { { "   " }, { "▼", "RubricMermaidEdge" }, { "           " }, { "▼", "RubricMermaidEdge" } }
  )
  for row = 2, 7 do
    eq(parts(row).below, nil)
    eq(parts(row).hidden_line, nil)
    eq(parts(row).band, nil)
  end
  -- The rows the block has no line for are virtual lines below its last line, which scroll
  -- sideways with the window.
  local last = parts(8)
  eq(last.hidden, { 0, 3 })
  eq(text_of(last.inline.chunks), "│ Left │   │ Right │")
  eq(#last.below, 6)
  eq(last.overflow, "scroll")
  eq(last.below[6], { { "      " }, { "└─────┘", "RubricMermaidNode" } })
  eq(parts(1), {})
  eq(parts(9), {})
  eq(diagram_at(2), TD_LINES)
  expect_no_errors()
  helpers.expect_screenshot(child)
end

T["diagram"]["is drawn left to right when the source says so"] = function()
  -- Wide enough for every row of the diagram next to the hidden text of the line it stands on.
  child.o.columns = 60
  open(LR, 1)
  eq(diagram_at(2), {
    "                         ┌──────┐",
    "                      ┌─►│ Done │",
    "┌───────┐   ┌───────┐ │  └──────┘",
    "│ Fetch ├──►│ Parse ├─┤",
    "│       │◄┐ │ input │ │  ┌───────┐",
    "└───────┘ │ └───────┘ └─►│ Retry │",
    "          │            ┌─┤       │",
    "          └────────────┘ └───────┘",
  })
  helpers.expect_screenshot(child)
end

T["diagram"]["draws shapes, labels, kinds of links and a subgraph in its frame"] = function()
  -- Tall enough for the whole diagram and the lines around its block.
  open(FULL, 1, 32)
  eq(diagram_at(2), {
    "   ╭──────╮",
    "   ( Push )",
    "   ╰──┬───╯",
    "      │",
    "      ▼",
    "  ╱────────╲",
    "  < Tests? >",
    "  ╲───┬─┬──╱",
    "      │ └┄┄┄┄┄┄┄┄┄┄┐",
    "      │            ┆",
    "     pass         fail",
    "      │            └┄┄┄┄┐",
    "      ▼                 ┆",
    "┌─────── Deploy ─┐      ┆",
    "│                │      ▼",
    "│ ╭───────╮      │   ┌─────┐",
    "│ ├───────┤      │   │ Fix │",
    "│ │ Build │      │   └─────┘",
    "│ ╰───┬───╯      │",
    "│     ┃          │",
    "│     ▼          │",
    "│   ╭────╮       │",
    "│  ( Ship )      │",
    "│   ╰────╯       │",
    "│                │",
    "└────────────────┘",
  })
  -- The border of the frame is drawn like a box, its title like text: on a virtual line below the
  -- block, whose 9 lines hold the first 9 rows.
  eq(parts(10).below[5], {
    { "┌───────", "RubricMermaidNode" },
    { " Deploy ", "RubricMermaidText" },
    { "─┐", "RubricMermaidNode" },
    { "      " },
    { "┆", "RubricMermaidEdge" },
  })
  expect_no_errors()
  helpers.expect_screenshot(child)
end

T["diagram"]["shows a NUL byte of a label as the buffer does"] = function()
  buffer({ "text", "", "```mermaid", "flowchart TD", "  A[x\0y]", "```" })
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
  eq(diagram_at(2), { "┌──────┐", "│ x^@y │", "└──────┘" })
  expect_no_errors()
end

T["diagram"]["leaves the text of the buffer as it is"] = function()
  open(TD, 1)
  local source = vim.fn.readfile(TD)
  eq(child.api.nvim_buf_get_lines(0, 0, -1, false), source)
  eq(child.bo.modified, false)
  eq(child.api.nvim_buf_line_count(0), 11)
  -- A yank takes the source, not the drawing.
  child.cmd("%yank")
  eq(child.fn.getreg('"'), table.concat(source, "\n") .. "\n")
end

T["diagram"]["takes no part in search"] = function()
  open(TD, 1)
  eq(child.fn.search("┌"), 0)
  eq(child.fn.search("│ Start │"), 0)
  -- The source is found, in the line it is written in.
  eq(child.fn.search("Start"), 5)
end

T["diagram"]["has no line numbers of its own"] = function()
  child.o.number = true
  open(TD, 1)
  local rows = vim.split(helpers.screen_text(child), "\n")
  eq(rows[1], "  1 Top-down" .. (" "):rep(38))
  -- The lines of the block keep their numbers, the rows below them have none.
  eq(vim.trim(rows[3]), "3      ┌───────┐")
  eq(vim.trim(rows[4]), "4      │ Start │")
  eq(vim.trim(rows[9]), "9 │ Left │   │ Right │")
  eq(vim.trim(rows[10]), "└──┬───┘   └───┬───┘")
  eq(vim.trim(rows[15]), "└─────┘")
  eq(vim.trim(rows[16]), "10")
  eq(vim.trim(rows[17]), "11 After")
end

T["diagram"]["scrolls sideways with the window when lines do not wrap"] = function()
  child.o.wrap = false
  local lines = vim.fn.readfile(WIDE)
  -- A cursor line long enough to scroll along.
  lines[1] = ("wide "):rep(20)
  buffer(lines)
  eq(
    diagram_at(2)[2],
    "│ The first of three boxes ├──►│ The second of them ├──►│ The last one │"
  )
  child.cmd("normal! 30zl")
  eq(child.fn.winsaveview().leftcol, 30)
  local rows = vim.split(helpers.screen_text(child), "\n")
  -- The rows of the diagram move together, whatever the length of the lines they stand on.
  eq(
    vim.trim(rows[3]),
    "┌────────────────────┐   ┌──────────────┐"
  )
  eq(vim.trim(rows[4]), "►│ The second of them ├──►│ The last one │")
  eq(
    vim.trim(rows[5]),
    "└────────────────────┘   └──────────────┘"
  )
end

T["diagram"]["is found in a block whose language is written in another case"] = function()
  buffer({ "Text", "", "```Mermaid", "graph LR", "A --> B", "```" })
  eq(
    diagram_at(2),
    { "┌───┐   ┌───┐", "│ A ├──►│ B │", "└───┘   └───┘" }
  )
end

T["diagram"]["is drawn for a block without a closing fence"] = function()
  buffer({ "Text", "", "```mermaid", "graph LR", "A --> B" })
  eq(
    diagram_at(2),
    { "┌───┐   ┌───┐", "│ A ├──►│ B │", "└───┘   └───┘" }
  )
  eq(parts(4).inline ~= nil, true)
end

T["diagram"]["is indented with its block in a list and in a quote"] = function()
  open(NESTED, 1)
  -- In a list item: the diagram starts at the block's column, on every row. Its three rows
  -- stand on the three shortest of the block's four lines; the longest, the fence, is hidden.
  eq(parts(2), { hidden_line = true })
  local item = parts(3)
  eq(item.hidden, { 2, 10 })
  eq(item.inline, {
    col = 2,
    pos = "inline",
    chunks = { { "┌───┐", "RubricMermaidNode" }, { "   " }, { "┌───┐", "RubricMermaidNode" } },
  })
  eq(parts(4).hidden, { 2, 11 })
  eq(parts(4).inline.col, 2)
  eq(text_of(parts(4).inline.chunks), "│ A ├──►│ B │")
  eq(parts(5).hidden, { 2, 5 })
  eq(text_of(parts(5).inline.chunks), "└───┘   └───┘")
  -- In a quote: the marks before each line are not part of the source, and stay.
  eq(parts(7).hidden_line, true)
  local quote = parts(8)
  eq(quote.hidden, { 2, 10 })
  eq(quote.inline.col, 2)
  eq(text_of(parts(9).inline.chunks), "│ C ├──►│ D │")
  eq(text_of(parts(10).inline.chunks), "└───┘   └───┘")
  local rows = vim.split(helpers.screen_text(child), "\n")
  eq(vim.trim(rows[3]), "┌───┐   ┌───┐")
  eq(vim.trim(rows[4]), "│ A ├──►│ B │")
  eq(vim.trim(rows[5]), "└───┘   └───┘")
  eq(rows[4]:find("│ A", 1, true), 3)
  expect_no_errors()
end

-- A flowchart of 8 rows, each line of its block after `prefix`.
local function tall_block(prefix)
  local lines = {}
  for index, line in ipairs({ "```mermaid", "graph TD", "A --> B", "```" }) do
    lines[index] = prefix .. line
  end
  return lines
end

local QUOTED = "tests/fixtures/mermaid_bars.md"

-- Open a buffer with `lines`, the cursor below them, and wait until it is drawn.
local function drawn_buffer(lines)
  buffer(vim.list_extend(vim.deepcopy(lines), { "", "After" }))
  child.cmd("normal! G")
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
end

T["diagram"]["keeps the bars of a quote on the rows below its block"] = function()
  open(QUOTED, 1, 32)
  -- A flowchart in a quote.
  local below = parts(5).below
  eq(#below, 4)
  for _, chunks in ipairs(below) do
    eq({ chunks[1], chunks[2] }, { { "┃", "RubricQuote" }, { " " } })
  end
  eq(text_of(below[4]), "┃ └───┘")
  -- A sequence diagram in a list item of a nested quote: a bar for each level.
  local last = parts(10)
  eq(#last.below > 0, true)
  for _, chunks in ipairs(last.below) do
    eq(
      { chunks[1], chunks[2], chunks[3], chunks[4] },
      { { "┃", "RubricQuote" }, { " " }, { "┃", "RubricQuote" }, { "   " } }
    )
  end
  expect_no_errors()
  helpers.expect_screenshot(child)
end

T["diagram"]["gives the bars below its block the color of a callout"] = function()
  drawn_buffer(vim.list_extend({ "> [!WARNING]" }, tall_block("> ")))
  eq(parts(4).below[1][1], { "┃", "RubricCalloutWarning" })
end

T["diagram"]["keeps the bars of a quote in a list item on the rows below its block"] = function()
  drawn_buffer(vim.list_extend({ "- item", "" }, tall_block("  > ")))
  local first = parts(5).below[1]
  eq({ first[1], first[2], first[3] }, { { "  " }, { "┃", "RubricQuote" }, { " " } })
end

T["diagram"]["lines up below its block with a quote glyph of any width"] = function()
  for _, case in ipairs({
    { quotes = { glyph = "▌▌" }, column = 3 },
    { quotes = { glyph = "" }, column = 1 },
    { quotes = { glyph = "▌▌", repeat_linebreak = true }, column = 2 },
    { quotes = { repeat_linebreak = true }, column = 2 },
    -- A tab after the `>` ends at the same column whatever the glyph.
    { quotes = {}, mark = ">\t", column = 4 },
    { quotes = { glyph = "▌▌" }, mark = ">\t", column = 4 },
    { quotes = { glyph = "" }, mark = ">\t", column = 4 },
  }) do
    child.setup()
    setup({ quotes = case.quotes })
    child.o.tabstop = 4
    drawn_buffer(tall_block(case.mark or "> "))
    child.cmd("redraw")
    eq(#parts(3).below, 4)
    -- The top and bottom of both boxes: the first on lines of the block, the second below it.
    local columns = {}
    for _, line in ipairs(vim.split(helpers.screen_text(child), "\n")) do
      local at = vim.fn.match(line, "[┌└]")
      if at >= 0 then
        columns[#columns + 1] = vim.fn.strdisplaywidth(line:sub(1, at))
      end
    end
    eq(columns, { case.column, case.column, case.column, case.column })
  end
end

T["diagram"]["keeps the bars below its block when another range holds the block's last row"] = function()
  child.o.lines = 30
  local lines = { "Top", "", "> ```mermaid", "> graph TD" }
  for index = 1, 30 do
    lines[#lines + 1] = ("> N%d --> N%d"):format(index, index + 1)
  end
  lines[#lines + 1] = "> ```"
  for index = 1, 30 do
    lines[#lines + 1] = "After " .. index
  end
  -- Without the margin around a window, the two windows are drawn as two ranges of rows.
  child.lua([[require("rubric.render").MARGIN = 0]])
  buffer(lines)
  child.cmd("split")
  child.cmd("wincmd j")
  child.cmd("normal! 20Gzt")
  child.cmd("wincmd k")
  child.cmd("normal! gg")
  helpers.wait(child, "#require('rubric.render').ranges(vim.api.nvim_get_current_buf()) == 2")
  local below = parts(34).below
  eq(#below > 0, true)
  for _, chunks in ipairs(below) do
    eq({ chunks[1], chunks[2] }, { { "┃", "RubricQuote" }, { " " } })
  end
end

T["diagram"]["keeps the bars below a closing fence that is indented more than its block"] = function()
  drawn_buffer({ "> > ```mermaid", "> > graph TD", "> > A --> B", ">    > ```" })
  local below = parts(3).below
  eq(#below, 4)
  eq(text_of(below[4]), "┃ ┃ └───┘")
end

T["diagram"]["fits a window with the bars before the rows below its block"] = function()
  -- The widest rows are below the block.
  local lines = { "> ```mermaid", "> graph TD", "> A-->B-->C" }
  for _, id in ipairs({ "D", "E", "F", "G", "H", "I", "J" }) do
    lines[#lines + 1] = "> C-->" .. id
  end
  lines[#lines + 1] = "> ```"
  setup({ quotes = { glyph = "▌▌" } })
  child.o.columns = 60
  drawn_buffer(lines)
  local width = 0
  for _, chunks in ipairs(parts(10).below) do
    width = math.max(width, vim.fn.strdisplaywidth(text_of(chunks)))
  end
  child.o.columns = width
  child.cmd("redraw")
  local drawn = parts(10).below
  child.o.columns = width - 1
  child.cmd("redraw")
  eq(parts(10).below, nil)
  -- In the narrowest window that has room for them, they are drawn.
  eq(drawn ~= nil, true)
end

T["diagram"]["has no bars below its block with quotes.enabled = false"] = function()
  setup({ quotes = { enabled = false } })
  drawn_buffer(tall_block("> "))
  eq(parts(3).below[4], { { "  " }, { "└───┘", "RubricMermaidNode" } })
end

T["diagram"]["keeps the marker of the list item its block opens"] = function()
  child.o.columns = 80
  buffer({
    "1. one",
    "2. ```mermaid",
    "   graph LR",
    "   A --> B",
    "   ```",
    "",
    "- ```mermaid",
    "  graph LR",
    "  C --> D",
    "  ```",
    "",
    "After",
  })
  child.cmd("normal! G")
  -- Three rows of diagram on four lines: the fence is the longest line, and is drawn all the
  -- same, as the line has the item's marker.
  eq(parts(1).hidden_line, nil)
  eq(parts(1).hidden, { 3, 13 })
  eq(parts(1).inline.col, 3)
  eq(text_of(parts(1).inline.chunks), "┌───┐   ┌───┐")
  eq(parts(2), { hidden_line = true })
  eq(text_of(parts(3).inline.chunks), "│ A ├──►│ B │")
  eq(text_of(parts(4).inline.chunks), "└───┘   └───┘")
  eq(parts(6).hidden_line, nil)
  eq(parts(7), { hidden_line = true })
  eq(parts(8).inline ~= nil, true)
  eq(parts(9).inline ~= nil, true)
  local rows = vim.split(helpers.screen_text(child), "\n")
  eq(vim.trim(rows[1]), "1. one")
  eq(vim.trim(rows[2]), "2. ┌───┐   ┌───┐")
  eq(vim.trim(rows[3]), "│ A ├──►│ B │")
  eq(rows[3]:find("│ A", 1, true), 4)
  eq(vim.trim(rows[4]), "└───┘   └───┘")
  -- The bullet of the second item, as rubric draws it, before the diagram.
  eq(rows[6]:match("^%S+ ┌───┐   ┌───┐%s*$") ~= nil, true)
  eq(vim.trim(rows[7]), "│ C ├──►│ D │")
  expect_no_errors()
end

T["diagram"]["is drawn once when two windows show parts of its block"] = function()
  child.o.lines = 30
  local lines = { "Top", "", "```mermaid", "graph TD" }
  for index = 1, 30 do
    lines[#lines + 1] = ("N%d --> N%d"):format(index, index + 1)
  end
  lines[#lines + 1] = "```"
  for index = 1, 30 do
    lines[#lines + 1] = "After " .. index
  end
  -- Without the margin around a window, the two windows are drawn as two ranges of rows.
  child.lua([[require("rubric.render").MARGIN = 0]])
  buffer(lines)
  child.cmd("split")
  child.cmd("wincmd j")
  child.cmd("normal! 20Gzt")
  child.cmd("wincmd k")
  child.cmd("normal! gg")
  helpers.wait(child, "#require('rubric.render').ranges(vim.api.nvim_get_current_buf()) == 2")
  local ranges = child.lua_get("require('rubric.render').ranges(vim.api.nvim_get_current_buf())")
  -- Both ranges hold rows of the block (rows 2 to 34).
  eq(ranges[1][2] > 2 and ranges[1][2] < 19, true)
  eq(ranges[2][1], 19)
  local counts = child.lua([[
    local ns = vim.api.nvim_get_namespaces().rubric
    local counts = { inline = 0, below = 0, hidden_lines = 0 }
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
      local d = mark[4]
      counts.inline = counts.inline + (d.virt_text and 1 or 0)
      counts.below = counts.below + (d.virt_lines and 1 or 0)
      counts.hidden_lines = counts.hidden_lines + (d.conceal_lines and 1 or 0)
    end
    return counts
  ]])
  -- 61 rows of diagram on the 33 lines of the block.
  eq(counts, { inline = 33, below = 1, hidden_lines = 0 })
  -- The second range does not take the block for a code block: no band on its rows.
  for row = 2, 34 do
    eq(parts(row).band, nil)
  end
end

-- A buffer of 28 lines with a Mermaid block of 7 lines at lines 9 to 15, in a window of 22
-- rows. Returns what the window shows from top to bottom when it shows everything: the lines
-- around the block, with the diagram in its place.
local function scrolled(source)
  child.o.lines = 24
  local lines, shown = {}, {}
  for index = 1, 28 do
    lines[index] = "Line " .. index
  end
  local block = { "```mermaid" }
  vim.list_extend(block, source)
  block[#block + 1] = "```"
  eq(#block, 7)
  for index, line in ipairs(block) do
    lines[8 + index] = line
  end
  buffer(lines)
  eq(child.api.nvim_win_get_height(0), 22)
  local diagram = assert(require("rubric.mermaid").render(table.concat(source, "\n"), 80))
  vim.list_extend(shown, lines, 1, 8)
  vim.list_extend(shown, diagram.lines)
  vim.list_extend(shown, lines, 16, 28)
  return shown
end

-- The rows of the window, without the blanks after their text.
local function window_rows()
  local rows = vim.split(helpers.screen_text(child), "\n")
  for index, row in ipairs(rows) do
    rows[index] = row:gsub("%s+$", "")
  end
  return vim.list_slice(rows, 1, child.api.nvim_win_get_height(0))
end

T["diagram"]["leaves a full window after a jump to the end of the buffer"] = function()
  -- 13 rows of diagram: more than the block has lines.
  local shown = scrolled({ "graph TD", "A --> B", "B --> C", "%% One.", "%% Two." })
  eq(#shown, 34)
  child.type_keys("G")
  eq(child.fn.line("."), 28)
  eq(window_rows(), vim.list_slice(shown, 13, 34))
  -- And back up, a line at a time: no row is left out.
  child.type_keys("12<C-y>")
  eq(window_rows(), vim.list_slice(shown, 1, 22))
end

T["diagram"]["leaves no line out when the window scrolls by pages"] = function()
  -- 8 rows of diagram on the 7 lines of the block.
  local shown = scrolled({ "graph TD", "A --> B", "%% One.", "%% Two.", "%% Three." })
  eq(#shown, 29)
  eq(window_rows(), vim.list_slice(shown, 1, 22))
  -- A page forward keeps the last two rows of the page before.
  child.type_keys("<C-f>")
  local rows = window_rows()
  eq(vim.list_slice(rows, 1, 9), vim.list_slice(shown, 21, 29))
  eq(rows[10], "~")
  child.type_keys("<C-b>")
  eq(window_rows(), vim.list_slice(shown, 1, 22))
  -- Half a page, and back.
  child.type_keys("<C-d>")
  eq(window_rows(), vim.list_slice(shown, 8, 29))
  child.type_keys("<C-u>")
  eq(window_rows(), vim.list_slice(shown, 1, 22))
end

T["reveal"] = MiniTest.new_set()

T["reveal"]["shows the whole block as source with the cursor in it"] = function()
  -- On the opening fence, on a line of the diagram and on the closing fence.
  open(TD, 1)
  for _, line in ipairs({ 3, 9, 5 }) do
    child.cmd("normal! " .. line .. "G")
    for row = 2, 8 do
      -- A code block's band on every row; nothing hidden, no label, no diagram.
      eq(parts(row), { band = BAND })
    end
    eq(parts(1), {})
    eq(parts(9), {})
  end
  expect_no_errors()
  helpers.expect_screenshot(child)
end

T["reveal"]["draws the diagram again when the cursor leaves the block"] = function()
  open(TD, 1)
  eq(diagram_at(2), TD_LINES)
  child.cmd("normal! 6G")
  eq(diagram_at(2), nil)
  eq(parts(5), { band = BAND })
  child.cmd("normal! 11G")
  eq(diagram_at(2), TD_LINES)
  eq(parts(5).band, nil)
  child.cmd("normal! 3G")
  eq(diagram_at(2), nil)
  child.cmd("normal! 1G")
  eq(diagram_at(2), TD_LINES)
end

T["reveal"]["stays when an option of another window is set"] = function()
  open(TD, 5)
  local function revealed()
    for row = 2, 8 do
      eq(parts(row), { band = BAND })
    end
  end
  revealed()
  -- A window on another buffer: Neovim makes it the current one while its option is set.
  child.cmd("botright new")
  local other = child.api.nvim_get_current_win()
  child.cmd("wincmd p")
  for option, value in pairs({ wrap = false, number = true, signcolumn = "yes", list = true }) do
    child.lua([[vim.wo[select(1, ...)][select(2, ...)] = select(3, ...)]], { other, option, value })
    revealed()
  end
  -- A second window on the buffer itself, with its cursor outside the block.
  child.cmd("split")
  other = child.api.nvim_get_current_win()
  child.cmd("normal! gg")
  eq(#diagram_at(2), 13)
  child.cmd("wincmd p")
  revealed()
  child.lua([[vim.wo[...].number = true]], { other })
  revealed()
  child.lua([[vim.wo[...].wrap = false]], { other })
  revealed()
  expect_no_errors()
end

T["reveal"]["shows the source in insert mode too"] = function()
  open(TD, 1)
  child.cmd("normal! 6G")
  child.type_keys("A", " ")
  eq(diagram_at(2), nil)
  eq(parts(5), { band = BAND })
  child.type_keys("<Esc>")
  eq(diagram_at(2), nil)
end

T["reveal"]["draws the changed diagram after an edit"] = function()
  open(TD, 1)
  eq(#diagram_at(2), 13)
  child.api.nvim_buf_set_lines(0, 4, 8, false, { "  A[Start] --> B[End]" })
  -- The buffer is drawn again a moment after the change.
  helpers.wait(
    child,
    [[(function()
      local ns = vim.api.nvim_get_namespaces().rubric
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { 5, 0 }, { 5, -1 }, { details = true })) do
        if mark[4].virt_lines then
          return #mark[4].virt_lines == 4
        end
      end
      return false
    end)()]]
  )
  eq(diagram_at(2), {
    "┌───────┐",
    "│ Start │",
    "└───┬───┘",
    "    │",
    "    ▼",
    " ┌─────┐",
    " │ End │",
    " └─────┘",
  })
  eq(parts(6), {})
end

T["fallback"] = MiniTest.new_set()

T["fallback"]["keeps a type the package does not know a code block, with a hint at its fence"] = function()
  -- Wide enough for the hints: like any label, a hint is wrapped with the line of its fence.
  child.o.columns = 70
  open(FALLBACK, 1)
  local fence = parts(2)
  eq(fence.hidden, { 0, 10 })
  eq(fence.band, BAND)
  eq(fence.inline, {
    col = 0,
    pos = "inline",
    chunks = { { 'mermaid: "flowchart-elk" is not supported', HINT_HL } },
  })
  eq(fence.below, nil)
  -- The source shows as in any code block.
  eq(parts(3), { band = BAND })
  eq(parts(4), { band = BAND })
  eq(parts(5), { band = BAND, hidden = { 0, 3 } })
  expect_no_errors()
  helpers.expect_screenshot(child)
end

T["fallback"]["keeps flowchart syntax that is not drawn yet a code block"] = function()
  open(FALLBACK, 1)
  local fence = parts(9)
  eq(fence.inline.chunks, { { "mermaid: line 2: invisible links are not supported yet", HINT_HL } })
  eq(fence.below, nil)
  eq(parts(10), { band = BAND })
  eq(parts(11), { band = BAND })
end

T["fallback"]["keeps a block that does not parse a code block"] = function()
  buffer({ "Text", "", "```mermaid", "graph TD", "A ?", "```", "", "```mermaid", "```" })
  eq(parts(2).inline.chunks, { { 'mermaid: line 2: cannot parse "?"', HINT_HL } })
  eq(parts(3), { band = BAND })
  eq(parts(7).inline.chunks, { { "mermaid: the diagram is empty", HINT_HL } })
end

T["fallback"]["draws a block that does not parse with a NUL byte in it"] = function()
  buffer({ "text", "", "```mermaid", "flowchart TD", "  A\0 --> B", "```" })
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
  eq(parts(2).band, BAND)
  eq(parts(2).inline.chunks[1][1], 'mermaid: line 2: cannot parse "^@ --> B"')
  expect_no_errors()
end

T["fallback"]["shows the hint whatever code.label says"] = function()
  setup({ code = { label = false } })
  open(FALLBACK, 1)
  eq(parts(2).inline.chunks, { { 'mermaid: "flowchart-elk" is not supported', HINT_HL } })
end

T["fallback"]["gives way to the source on the cursor line"] = function()
  open(FALLBACK, 3)
  -- The cursor is in the block: all of it is source, as for a block that is drawn.
  eq(parts(2), { band = BAND })
  eq(parts(5), { band = BAND })
  -- The other block keeps its hint.
  eq(parts(9).inline ~= nil, true)
end

T["fallback"]["draws no diagram where box-drawing characters are two cells wide"] = function()
  local reasons = fresh_log()
  child.o.ambiwidth = "double"
  open(TD, 1)
  local hint = { { "mermaid: needs single-width box characters", HINT_HL } }
  eq(parts(2).inline.chunks, hint)
  eq(parts(2).band, BAND)
  eq(parts(3), { band = BAND })
  -- Logged once, however many blocks there are and however often they are drawn.
  open(LR, 1)
  eq(parts(2).inline.chunks, hint)
  for _, line in ipairs({ 5, 12, 1 }) do
    child.cmd("normal! " .. line .. "G")
  end
  eq(reasons(), { "mermaid: needs single-width box characters (see 'ambiwidth' and setcellwidths())" })
  -- Checked again when the option is set.
  child.o.columns = 60
  child.cmd("set ambiwidth=single")
  eq(#diagram_at(2), 8)
  child.cmd("set ambiwidth=double")
  eq(parts(2).inline.chunks, hint)
  expect_no_errors()
end

T["fallback"]["draws no diagram where setcellwidths() widens a glyph it needs"] = function()
  -- The arrowheads only.
  child.fn.setcellwidths({ { 0x25ba, 0x25ba, 2 } })
  open(TD, 1)
  eq(parts(2).inline.chunks, { { "mermaid: needs single-width box characters", HINT_HL } })
  eq(parts(3), { band = BAND })
end

T["fallback"]["keeps a diagram that is too large a code block"] = function()
  local reasons = fresh_log()
  local lines = { "Text", "", "```mermaid", "graph TD" }
  for index = 1, 101 do
    lines[#lines + 1] = "N" .. index
  end
  lines[#lines + 1] = "```"
  buffer(lines)
  eq(parts(2).inline.chunks, { { "mermaid: too large to draw (101 nodes, 0 edges)", HINT_HL } })
  eq(parts(3), { band = BAND })
  child.cmd("normal! 4G")
  child.cmd("normal! 1G")
  eq(reasons(), { "mermaid: too large to draw (101 nodes, 0 edges)" })
end

T["fallback"]["colors the source like any code block, and a diagram not"] = function()
  child.o.columns = 70
  -- A drawn diagram: no color of the regex syntax on the lines it stands on, and no label.
  open(TD, 1)
  for row = 2, 8 do
    eq(syntax(row), {})
  end
  -- With the cursor in the block, its source has the colors of a code block, and no label.
  child.cmd("normal! 5G")
  eq(parts(2), { band = BAND })
  eq(syntax(3)[1], "mermaidKeyword")
  eq(#syntax(4) > 0, true)
  -- A block that is not drawn: the colors, and the reason in place of the label.
  open(FALLBACK, 1)
  eq(parts(2).inline.chunks, { { 'mermaid: "flowchart-elk" is not supported', HINT_HL } })
  eq(syntax(3)[1], "mermaidKeyword")
  expect_no_errors()
end

T["fallback"]["shows the reason without the regex syntax too"] = function()
  setup({ code = { syntax_fallback = false }, scroll = { enabled = false } })
  child.o.columns = 70
  open(FALLBACK, 1)
  eq(syntax(3), {})
  eq(parts(2).inline.chunks, { { 'mermaid: "flowchart-elk" is not supported', HINT_HL } })
  -- A block left as code for its width has no label then: nothing colors it.
  child.o.columns = 50
  open(WIDE, 1)
  eq(parts(2), { band = BAND, hidden = { 0, 10 } })
  expect_no_errors()
end

-- The floating windows of LSP hover and of diagnostics: Markdown scratch buffers whose height was
-- made for their lines (as for tables, tests/test_tables.lua).
T["fallback"]["draws no diagram in a special buffer that a floating window shows"] = function()
  child.lua([[
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Text", "", "```mermaid", "graph LR", "A --> B", "```", "" })
    vim.api.nvim_open_win(buf, true, { relative = "editor", row = 0, col = 0, width = 40, height = 8 })
    vim.bo[buf].filetype = "markdown"
  ]])
  eq(child.bo.buftype, "nofile")
  eq(child.lua_get("require('rubric.attach').is_enabled(vim.api.nvim_get_current_buf())"), true)
  -- A code block, without a reason: no line is hidden, none is added.
  eq(diagram_at(2), nil)
  eq(parts(2), { band = BAND, hidden = { 0, 10 }, inline = LABEL })
  eq(parts(3), { band = BAND })
  child.cmd("Rubric enable")
  eq(#diagram_at(2), 3)
  expect_no_errors()
end

T["special buffers"] = MiniTest.new_set()

local PAGE = { "Text", "", "```mermaid", "graph LR", "A --> B", "```", "" }

-- Show PAGE in a scratch buffer in a normal window, as a plugin does: no :Rubric command.
T["special buffers"]["get their diagrams in a normal window"] = MiniTest.new_set({
  parametrize = { { "filetype first" }, { "window first" } },
}, {
  test = function(order)
    child.lua(
      [[
        local lines, order = ...
        local buf = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
        vim.bo[buf].modifiable = false
        if order == "filetype first" then
          vim.bo[buf].filetype = "markdown"
        end
        vim.cmd("vsplit")
        vim.api.nvim_win_set_buf(0, buf)
        if order == "window first" then
          vim.bo[buf].filetype = "markdown"
        end
      ]],
      { PAGE, order }
    )
    eq(child.bo.buftype, "nofile")
    eq(#diagram_at(2), 3)
    -- Another text, put there by the plugin.
    child.lua([[
      vim.bo.modifiable = true
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "New", "", "", "```mermaid", "graph LR", "C --> D", "```" })
      vim.bo.modifiable = false
      vim.wait(200)
    ]])
    eq(#diagram_at(3), 3)
    child.cmd("Rubric disable")
    eq(diagram_at(3), nil)
    expect_no_errors()
  end,
})

T["fallback"]["logs the reason once for each text"] = function()
  local reasons = fresh_log()
  open(FALLBACK, 1)
  -- Draw again, several times.
  for _, line in ipairs({ 4, 7, 11, 1, 15 }) do
    child.cmd("normal! " .. line .. "G")
  end
  eq(reasons(), {
    'mermaid: "flowchart-elk" is not supported',
    "mermaid: line 2: invisible links are not supported yet",
  })
end

-- With the scroll view off: what it does with these blocks is in "scroll view" below.
T["width"] = MiniTest.new_set()

T["width"]["leaves a diagram wider than the window a code block with the scroll view off"] = function()
  setup({ scroll = { enabled = false } })
  local reasons = fresh_log()
  open(WIDE, 1)
  eq(child.wo.wrap, true)
  -- A code block without a hint: nothing is wrong with the diagram. With the label of any block
  -- whose language is colored (`mermaid` has a regex syntax).
  eq(parts(2), { band = BAND, hidden = { 0, 10 }, inline = LABEL })
  eq(parts(3), { band = BAND })
  eq(parts(4), { band = BAND })
  eq(reasons(), {})
end

T["width"]["draws it when lines do not wrap"] = function()
  child.o.wrap = false
  open(WIDE, 1)
  eq(#diagram_at(2), 3)
  -- The longest line of the block shows no row of the diagram.
  eq(parts(4), { hidden_line = true })
end

T["width"]["checks again when 'wrap' is set"] = function()
  setup({ scroll = { enabled = false } })
  open(WIDE, 1)
  eq(diagram_at(2), nil)
  child.cmd("set nowrap")
  eq(#diagram_at(2), 3)
  child.cmd("set wrap")
  eq(diagram_at(2), nil)
  eq(parts(3), { band = BAND })
  child.cmd("setlocal nowrap")
  eq(#diagram_at(2), 3)
end

T["width"]["checks again when the window is resized"] = function()
  setup({ scroll = { enabled = false } })
  open(WIDE, 1)
  eq(diagram_at(2), nil)
  -- The diagram is 72 columns wide, and the fence its first row stands on 10.
  child.o.columns = 82
  helpers.wait(child, "vim.api.nvim_win_get_width(0) == 82")
  child.cmd("redraw")
  eq(#diagram_at(2), 3)
  child.o.columns = 81
  child.cmd("redraw")
  eq(diagram_at(2), nil)
end

T["width"]["counts the hidden text of the lines the diagram stands on"] = function()
  setup({ scroll = { enabled = false } })
  -- Neovim wraps a line by all of its text, the hidden part too: a row of the diagram that is
  -- too long with it would be followed by an empty screen line.
  buffer({ "Text", "", "```mermaid", "flowchart LR", "A[aaaaaaa] --> B[bbbbbbb] --> C[ccccccc]", "```", "", "After" })
  eq(child.wo.wrap, true)
  local diagram = {
    "┌─────────┐   ┌─────────┐   ┌─────────┐",
    "│ aaaaaaa ├──►│ bbbbbbb ├──►│ ccccccc │",
    "└─────────┘   └─────────┘   └─────────┘",
  }
  -- The diagram is 39 columns wide; its rows stand on the three shortest lines of the block, the
  -- longest of which (`flowchart LR`) is 12 wide.
  for columns = 39, 53 do
    child.o.columns = columns
    child.cmd("redraw")
    local rows = vim.split(helpers.screen_text(child), "\n")
    for index, row in ipairs(rows) do
      rows[index] = row:gsub("%s+$", "")
    end
    if columns >= 51 then
      eq(diagram_at(2), diagram)
      eq(vim.list_slice(rows, 1, 7), { "Text", "", diagram[1], diagram[2], diagram[3], "", "After" })
    else
      -- A code block, as when the diagram itself is too wide.
      eq(diagram_at(2), nil)
      eq(parts(3), { band = BAND })
    end
  end
end

T["width"]["counts the virtual text other elements put on the lines"] = function()
  setup({ scroll = { enabled = false } })
  -- The bar of a quote is inline virtual text in place of the hidden `>`: Neovim lays the line
  -- out with both.
  buffer({ "Text", "", "> ```mermaid", "> flowchart LR", ">   A --> B", "> ```", "", "After" })
  eq(child.wo.wrap, true)
  local diagram =
    { "┌───┐   ┌───┐", "│ A ├──►│ B │", "└───┘   └───┘" }
  -- 13 columns of diagram, on the lines of 5, 11 and 12 columns, each with a bar of 1.
  for columns = 22, 28 do
    child.o.columns = columns
    child.cmd("redraw")
    local rows = vim.split(helpers.screen_text(child), "\n")
    if columns >= 26 then
      eq(diagram_at(2), diagram)
      for index, row in ipairs(diagram) do
        eq(rows[2 + index]:find(row, 1, true) ~= nil, true)
      end
      -- No empty screen line in or after the diagram but the buffer's own.
      eq(vim.trim(rows[6]), "")
      eq(vim.trim(rows[7]), "After")
    else
      eq(diagram_at(2), nil)
      eq(parts(3).band ~= nil, true)
    end
  end
end

T["width"]["checks again when the columns beside the text change"] = function()
  setup({ scroll = { enabled = false } })
  -- 13 columns of diagram, and 8 of `graph LR` on the line its first row stands on.
  child.o.columns = 26
  buffer({ "Text", "", "```mermaid", "graph LR", "A --> B", "```", "", "After" })
  eq(#diagram_at(2), 3)
  -- Without a move of the cursor or a change of the text.
  child.cmd("set number numberwidth=6")
  eq(diagram_at(2), nil)
  eq(parts(3), { band = BAND })
  child.cmd("set nonumber")
  eq(#diagram_at(2), 3)
  child.cmd("set signcolumn=yes:3")
  eq(diagram_at(2), nil)
  child.cmd("set signcolumn=no foldcolumn=6")
  eq(diagram_at(2), nil)
  child.cmd("set foldcolumn=0 relativenumber")
  eq(diagram_at(2), nil)
  child.cmd("set norelativenumber")
  eq(#diagram_at(2), 3)
  child.cmd("set statuscolumn=%l\\ \\ \\ \\ \\ \\ ")
  child.cmd("set number")
  eq(diagram_at(2), nil)
end

T["width"]["lays the diagram out again after setcellwidths()"] = function()
  buffer({ "Text", "", "```mermaid", "graph LR", "A[±±]", "```", "", "After" })
  eq(diagram_at(2), { "┌────┐", "│ ±± │", "└────┘" })
  child.fn.setcellwidths({ { 0xb1, 0xb1, 2 } })
  child.cmd("redraw")
  eq(diagram_at(2), { "┌──────┐", "│ ±± │", "└──────┘" })
  expect_no_errors()
end

T["width"]["draws once for the options set at a time"] = function()
  setup({ scroll = { enabled = false } })
  child.o.columns = 26
  buffer({ "Text", "", "```mermaid", "graph LR", "A --> B", "```", "", "After" })
  eq(#diagram_at(2), 3)
  child.lua([[
    local render = require("rubric.render")
    local original = render.render
    _G.draws = 0
    render.render = function(...)
      _G.draws = _G.draws + 1
      return original(...)
    end
  ]])
  child.cmd("set number numberwidth=6 signcolumn=yes list")
  eq(diagram_at(2), nil)
  eq(child.lua_get("_G.draws"), 1)
  -- An option of a window that shows no rendered buffer draws nothing.
  child.cmd("botright new")
  child.lua([[_G.draws = 0]])
  child.cmd("setlocal number nowrap")
  child.cmd("redraw")
  eq(child.lua_get("_G.draws"), 0)
  -- But for an option that is not a window's own.
  child.cmd("set ambiwidth=single")
  child.cmd("redraw")
  eq(child.lua_get("_G.draws"), 1)
end

T["width"]["leaves a cell for the end of line that 'list' shows"] = function()
  setup({ scroll = { enabled = false } })
  -- 13 columns of diagram, and 8 of `graph LR` on the line its first row stands on.
  child.o.columns = 21
  buffer({ "Text", "", "```mermaid", "graph LR", "A --> B", "```", "", "After" })
  local diagram =
    { "┌───┐   ┌───┐", "│ A ├──►│ B │", "└───┘   └───┘" }
  eq(diagram_at(2), diagram)
  -- The `$` after the line would be the cell that wraps it.
  child.cmd("set list listchars=eol:$")
  eq(diagram_at(2), nil)
  eq(parts(3), { band = BAND })
  child.o.columns = 22
  child.cmd("redraw")
  eq(diagram_at(2), diagram)
  local rows = vim.split(helpers.screen_text(child), "\n")
  eq(vim.trim(rows[2]), "$")
  eq(vim.trim(rows[3]), diagram[1] .. "$")
  eq(vim.trim(rows[4]), diagram[2] .. "$")
  eq(vim.trim(rows[5]), diagram[3] .. "$")
  eq(vim.trim(rows[6]), "$")
  eq(vim.trim(rows[7]), "After$")
  -- Other 'listchars' take no cell at the end.
  child.o.columns = 21
  child.cmd("set listchars=tab:>-")
  eq(diagram_at(2), diagram)
  child.cmd("setlocal listchars=eol:$")
  eq(diagram_at(2), nil)
  child.cmd("set nolist")
  eq(diagram_at(2), diagram)
end

T["width"]["is that of the windows of the current tab page"] = function()
  child.o.columns = 26
  buffer({ "Text", "", "```mermaid", "graph LR", "A --> B", "```", "", "After" })
  eq(#diagram_at(2), 3)
  -- A narrow window on the buffer in another tab page: there, the diagram does not fit.
  child.cmd("tab split")
  child.cmd("vsplit")
  child.cmd("vertical resize 10")
  child.cmd("redraw")
  eq(child.wo.wrap, true)
  eq(diagram_at(2), nil)
  -- Back in the first tab page, it does.
  child.cmd("tabprevious")
  child.cmd("redraw")
  eq(#diagram_at(2), 3)
  expect_no_errors()
end

T["width"]["counts the indentation of a block in a list"] = function()
  -- 13 columns of diagram after the 2 of indentation and the 9 of `  A --> B`.
  child.o.columns = 24
  open(NESTED, 1)
  eq(#diagram_at(2), 3)
  child.o.columns = 23
  child.cmd("redraw")
  eq(diagram_at(2), nil)
end

T["options"] = MiniTest.new_set()

T["options"]["mermaid.enabled = false leaves the block a code block"] = function()
  setup({ mermaid = { enabled = false } })
  local reasons = fresh_log()
  open(TD, 1)
  -- With the label and the colors of any block whose language has a regex syntax and no parser.
  eq(parts(2), { band = BAND, hidden = { 0, 10 }, inline = LABEL })
  for row = 3, 7 do
    eq(parts(row), { band = BAND })
  end
  eq(syntax(3)[1], "mermaidKeyword")
  eq(parts(8), { band = BAND, hidden = { 0, 3 } })
  -- Nothing is parsed: a block that could not be drawn has no hint, and nothing is logged.
  open(FALLBACK, 1)
  eq(parts(2), { band = BAND, hidden = { 0, 10 }, inline = LABEL })
  eq(reasons(), {})
end

T["options"]["code.enabled = false still draws diagrams"] = function()
  setup({ code = { enabled = false } })
  local reasons = fresh_log()
  open(TD, 1)
  eq(diagram_at(2), TD_LINES)
  -- With the cursor in the block, the source shows without a band.
  child.cmd("normal! 5G")
  eq(helpers.mark_rows(child), {})
  -- A block that cannot be drawn is plain text; the reason is still logged.
  open(FALLBACK, 1)
  eq(helpers.mark_rows(child), {})
  eq(#reasons(), 2)
end

T["options"]["set the highlight groups of the diagram and of the hint"] = function()
  setup({
    mermaid = {
      node_highlight = "Special",
      text_highlight = "String",
      edge_highlight = "Comment",
      hint_highlight = "ErrorMsg",
    },
  })
  open(TD, 1)
  local fence = parts(2)
  eq(fence.inline.chunks, { { "     " }, { "┌───────┐", "Special" } })
  eq(parts(3).inline.chunks[4], { "Start", "String" })
  eq(parts(5).inline.chunks[2], { "┌─────┴─────┐", "Comment" })
  open(FALLBACK, 1)
  eq(parts(2).inline.chunks[1][2], { "RubricCode", "ErrorMsg" })
end

local GROUPS = { "RubricMermaidNode", "RubricMermaidText", "RubricMermaidEdge", "RubricMermaidHint" }

T["options"]["link the Rubric groups to standard ones by default"] = function()
  open(TD, 1)
  local links = {}
  for _, group in ipairs(GROUPS) do
    links[group] = child.api.nvim_get_hl(0, { name = group }).link
  end
  -- The text in a box has no attributes of its own: it is the buffer's text.
  eq(links, {
    RubricMermaidNode = "Delimiter",
    RubricMermaidEdge = "@punctuation.special",
    RubricMermaidHint = "DiagnosticHint",
  })
  local text = child.api.nvim_get_hl(0, { name = "RubricMermaidText" })
  eq({ text.link, text.fg, text.bg }, {})
end

T["options"]["give a diagram no background of its own by default"] = function()
  open(TD, 1)
  -- The default colorscheme gives Normal a background: a group that links to it, or to a group
  -- of floating windows, would draw strips of that color where the window has another.
  eq(child.api.nvim_get_hl(0, { name = "Normal" }).bg ~= nil, true)
  for _, group in ipairs(GROUPS) do
    eq(child.api.nvim_get_hl(0, { name = group, link = false }).bg, nil)
  end
  -- The groups are defined again after a colorscheme cleared them.
  child.cmd("highlight clear")
  child.cmd("doautocmd ColorScheme")
  eq(child.api.nvim_get_hl(0, { name = "RubricMermaidNode" }).link, "Delimiter")
  eq(child.fn.hlexists("RubricMermaidText"), 1)
  -- They give way to a user's or a colorscheme's definition.
  child.cmd("highlight RubricMermaidText guifg=#ff0000")
  child.lua([[require("rubric.highlights").setup()]])
  eq(child.api.nvim_get_hl(0, { name = "RubricMermaidText" }).fg, 0xff0000)
end

T["sequence diagram"] = MiniTest.new_set()

-- The rows of the block of SEQUENCE: its fences and the lines between them.
local SEQUENCE_FIRST, SEQUENCE_LAST = 2, 27

T["sequence diagram"]["is drawn in place of its block"] = function()
  -- Tall enough for the whole diagram and the lines around its block, and wide enough for each
  -- row of it together with the source line it stands on.
  child.o.columns = 110
  open(SEQUENCE, 1, 46)
  eq(diagram_at(SEQUENCE_FIRST), {
    "╭──────╮          ┌─────────┐           ┌──────┐       ┌──────────┐",
    "│ User │          │ Web app │           │ Auth │       │ Database │",
    "╰──┬───╯          └────┬────┘           └──┬───┘       └────┬─────┘",
    "   │                   │                   │                │",
    "   │    1. Sign in     │                   │                │",
    "   │──────────────────►┃                   │                │",
    "   │                   ┃ 2. Check password │                │",
    "   │                   ┃──────────────────►┃                │",
    "   │                   ┃                   ┃  3. Find user  │",
    "   │                   ┃                   ┃───────────────►│",
    "   │                   ┃                   ┃    4. User     │",
    "   │                   ┃                   ┃◄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄│",
    "   │                   ┃                   ┃ 5. Verify hash │",
    "   │                   ┃                   ┃───┐            │",
    "   │                   ┃                   ┃◄──┘            │",
    "   │                   ┃                   ┃                │",
    " ┌─ alt [Password matches] ──────────────────┐              │",
    " │ │                   ┃     6. Token      ┃ │              │",
    " │ │                   ┃◄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┃ │              │",
    " │ │    7. Welcome     ┃                   ┃ │              │",
    " │ │◄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┃                   ┃ │              │",
    " ├┄ else [Wrong password] ┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┤              │",
    " │ │                   ┃     8. Denied     ┃ │              │",
    " │ │                   ┃◄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┃ │              │",
    " │ │   9. Try again    ┃                   ┃ │              │",
    " │ │×┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┃                   ┃ │              │",
    " └───────────────────────────────────────────┘              │",
    "   │                   │                   │                │",
    " ┌─┴───────────────────┴─┐                 │                │",
    " │ Session lasts an hour │                 │                │",
    " └─┬───────────────────┬─┘                 │                │",
    "   │                   │                   │                │",
    "   │                 ┌─ loop [Every minute] ─┐              │",
    "   │                 │ │    10. Refresh    │ │              │",
    "   │                 │ │──────────────────>│ │              │",
    "   │                 └───────────────────────┘              │",
    "   │                   │                   │                │",
  })
  -- The boxes are drawn like nodes, the lifelines and the lines of the messages like edges.
  eq(parts(2).inline.chunks[1], { "╭──────╮", "RubricMermaidNode" })
  eq(parts(3).inline.chunks[3], { "User", "RubricMermaidText" })
  eq(
    parts(7).inline.chunks[2],
    { "│──────────────────►┃", "RubricMermaidEdge" }
  )
  eq(parts(18).inline.chunks[2], { "┌─", "RubricMermaidNode" })
  eq(parts(18).inline.chunks[3], { " alt [Password matches] ", "RubricMermaidText" })
  eq(parts(1), {})
  eq(parts(SEQUENCE_LAST + 1), {})
  expect_no_errors()
  helpers.expect_screenshot(child)
end

T["sequence diagram"]["shows the whole block as source with the cursor in it"] = function()
  child.o.columns = 110
  open(SEQUENCE, 1, 46)
  eq(#diagram_at(SEQUENCE_FIRST), 37)
  -- On the opening fence, on a message and on the closing fence.
  for _, line in ipairs({ 3, 10, 28 }) do
    child.cmd("normal! " .. line .. "G")
    eq(diagram_at(SEQUENCE_FIRST), nil)
    for row = SEQUENCE_FIRST, SEQUENCE_LAST do
      eq(parts(row), { band = BAND })
    end
  end
  child.cmd("normal! 30G")
  eq(#diagram_at(SEQUENCE_FIRST), 37)
  expect_no_errors()
end

T["sequence diagram"]["stays a code block in a window too narrow for it with the scroll view off"] = function()
  setup({ scroll = { enabled = false } })
  local reasons = fresh_log()
  -- 50 columns for a diagram of 69.
  open(SEQUENCE, 1)
  eq(child.wo.wrap, true)
  eq(parts(SEQUENCE_FIRST), { band = BAND, hidden = { 0, 10 }, inline = LABEL })
  eq(parts(SEQUENCE_FIRST + 1), { band = BAND })
  eq(reasons(), {})
  child.cmd("set nowrap")
  eq(#diagram_at(SEQUENCE_FIRST), 37)
  child.cmd("set wrap")
  eq(diagram_at(SEQUENCE_FIRST), nil)
  child.o.columns = 110
  eq(#diagram_at(SEQUENCE_FIRST), 37)
  expect_no_errors()
end

T["sequence diagram"]["is laid out once, and again after an edit"] = function()
  child.o.columns = 110
  open(SEQUENCE, 1, 46)
  local function stats()
    return child.lua_get([[require("rubric.mermaid").stats()]])
  end
  eq(stats().misses, 1)
  -- Into the block and out of it: drawn again from the cache.
  child.cmd("normal! 10G")
  child.cmd("normal! 1G")
  eq(#diagram_at(SEQUENCE_FIRST), 37)
  eq(stats().misses, 1)
  eq(stats().hits > 0, true)
  child.api.nvim_buf_set_lines(0, 9, 10, false, { "  U->>+W: Log in" })
  -- The buffer is drawn again a moment after the change.
  helpers.wait(child, [[require("rubric.mermaid").stats().misses == 2]])
  eq(diagram_at(SEQUENCE_FIRST)[5], "   │     1. Log in     │                   │                │")
end

T["sequence diagram"]["stays a code block with mermaid.enabled = false"] = function()
  setup({ mermaid = { enabled = false } })
  child.o.columns = 110
  open(SEQUENCE, 1, 46)
  eq(diagram_at(SEQUENCE_FIRST), nil)
  eq(parts(SEQUENCE_FIRST), { band = BAND, hidden = { 0, 10 }, inline = LABEL })
  for row = SEQUENCE_FIRST + 1, SEQUENCE_LAST - 1 do
    eq(parts(row), { band = BAND })
  end
  eq(child.lua_get([[require("rubric.mermaid").stats()]]), { hits = 0, misses = 0 })
end

T["sequence diagram"]["stays a code block with the reason when a statement is not drawn"] = function()
  local reasons = fresh_log()
  child.o.columns = 70
  buffer({ "Text", "", "```mermaid", "sequenceDiagram", "  box Aqua Team", "  A->>B: Hi", "  end", "```" })
  local hint = "mermaid: line 2: participant boxes are not supported yet"
  eq(parts(2).inline.chunks, { { hint, HINT_HL } })
  eq(parts(2).below, nil)
  for row = 3, 6 do
    eq(parts(row), { band = BAND })
  end
  eq(reasons(), { hint })
end

T["sequence diagram"]["stays a code block when it is too large"] = function()
  local lines = { "Text", "", "```mermaid", "sequenceDiagram" }
  for index = 1, 31 do
    lines[#lines + 1] = "participant P" .. index
  end
  lines[#lines + 1] = "```"
  child.o.columns = 80
  buffer(lines)
  eq(parts(2).inline.chunks, {
    { "mermaid: too large to draw (31 participants, 0 messages and notes)", HINT_HL },
  })
  eq(parts(3), { band = BAND })
end

T["other types"] = MiniTest.new_set()

-- Open the fixture `path` where all of its drawing shows, and compare the screen.
local function expect_drawn(path)
  child.o.columns = 80
  open(path, 1, 40)
  eq(diagram_at(2) ~= nil, true)
  -- Nothing of the drawing is above or below its block, and nothing of the source shows.
  eq(helpers.screen_text(child):find("```", 1, true), nil)
  expect_no_errors()
  helpers.expect_screenshot(child)
end

T["other types"]["draws a class diagram"] = function()
  expect_drawn(CLASS)
end

T["other types"]["draws a state diagram"] = function()
  expect_drawn(STATE)
end

T["other types"]["draws a gantt chart"] = function()
  expect_drawn(GANTT)
end

-- Types that fill the width they are asked for: a pie chart takes all of it.
T["chart"] = MiniTest.new_set()

local PIE = { "```mermaid", "pie title Pets", '  "Dogs" : 386', '  "Cats" : 85', '  "Rats" : 15', "```" }
-- The longest line of PIE.
local PIE_SOURCE = 14

local function prefixed(first, rest)
  local lines = {}
  for index, line in ipairs(PIE) do
    lines[index] = (index == 1 and first or rest) .. line
  end
  return lines
end

-- The width of the diagram drawn at `row`, without the bars and the indentation before it.
local function width_at(row, indent)
  local width = 0
  for index, line in ipairs(diagram_at(row) or {}) do
    -- The rows below the block have the indentation as virtual text.
    local below = index > #PIE
    width = math.max(width, vim.api.nvim_strwidth(line) - (below and indent or 0))
  end
  return width
end

-- The rows of the screen from the one with the title of the chart to the one before "After".
local function chart_on_screen()
  child.cmd("redraw")
  local rows, inside = {}, false
  for _, row in ipairs(vim.split(helpers.screen_text(child), "\n")) do
    inside = (inside or row:find("Pets", 1, true) ~= nil) and row:find("After", 1, true) == nil
    if inside then
      rows[#rows + 1] = vim.trim(row)
    end
  end
  return rows
end

-- No row of the chart is wrapped: the screen has its rows, and the blank line after the block.
local function expect_unwrapped(row)
  local rows = chart_on_screen()
  eq(#rows, #diagram_at(row) + 1)
  eq(rows[#rows], "")
  for index = 1, #rows - 1 do
    eq({ index, rows[index] == "" }, { index, false })
  end
end

T["chart"]["fills the room beside its source where lines wrap, at most 80 columns"] = function()
  child.o.columns = 60
  drawn_buffer(PIE)
  eq(child.wo.wrap, true)
  eq(width_at(0, 0), 60 - PIE_SOURCE)
  expect_unwrapped(0)
  child.o.columns = 200
  child.cmd("redraw")
  eq(width_at(0, 0), 80)
  expect_unwrapped(0)
  expect_no_errors()
end

T["chart"]["is 80 columns wide where lines do not wrap"] = function()
  child.o.wrap = false
  child.o.columns = 60
  drawn_buffer(PIE)
  eq(width_at(0, 0), 80)
end

T["chart"]["leaves room for the indentation and the bars around its block"] = function()
  for _, case in ipairs({
    { first = "- ", rest = "  ", indent = 2 },
    { first = "> ", rest = "> ", indent = 2 },
    { first = "> - ", rest = ">   ", indent = 4 },
    { first = "> > ", rest = "> > ", indent = 4 },
  }) do
    child.setup()
    child.o.lines = 20
    child.o.columns = 60
    drawn_buffer(prefixed(case.first, case.rest))
    local width = width_at(0, case.indent)
    -- The bars and the glyph of the item are laid out besides the text they stand for.
    eq({ case.first, width <= 60 - PIE_SOURCE - case.indent }, { case.first, true })
    eq({ case.first, width >= 60 - PIE_SOURCE - 2 * case.indent }, { case.first, true })
    expect_unwrapped(0)
    child.o.columns = 200
    child.cmd("redraw")
    eq({ case.first, width_at(0, case.indent) }, { case.first, 80 })
    expect_unwrapped(0)
    expect_no_errors()
  end
end

T["chart"]["is drawn again for another width of the window, not for the same room"] = function()
  local function misses()
    return child.lua_get([[require("rubric.mermaid").stats().misses]])
  end
  child.o.columns = 60
  drawn_buffer(PIE)
  child.o.columns = 70
  child.cmd("redraw")
  eq(width_at(0, 0), 70 - PIE_SOURCE)
  eq(misses(), 2)
  child.o.columns = 80 + PIE_SOURCE
  child.cmd("redraw")
  eq(width_at(0, 0), 80)
  eq(misses(), 3)
  for _, columns in ipairs({ 120, 100 }) do
    child.o.columns = columns
    child.cmd("redraw")
    eq(width_at(0, 0), 80)
  end
  eq(misses(), 3)
end

T["chart"]["has the width of its own window in each of two buffers"] = function()
  child.o.columns = 101
  drawn_buffer(PIE)
  child.cmd("vsplit")
  child.cmd("enew")
  drawn_buffer(PIE)
  child.cmd("vertical resize 40")
  child.cmd("redraw")
  eq(width_at(0, 0), 40 - PIE_SOURCE)
  child.cmd("wincmd p")
  eq(child.api.nvim_win_get_width(0), 60)
  eq(width_at(0, 0), 60 - PIE_SOURCE)
  -- Drawn again, each is still its own.
  child.cmd("normal! gg")
  child.cmd("normal! G")
  eq(width_at(0, 0), 60 - PIE_SOURCE)
  child.cmd("wincmd p")
  eq(width_at(0, 0), 40 - PIE_SOURCE)
end

T["chart"]["is one drawing when two ranges of rows reach into its block"] = function()
  local lines = { "Top", "", "```mermaid", "pie" }
  for index = 1, 30 do
    lines[#lines + 1] = ('  "Slice %d" : %d'):format(index, index)
  end
  vim.list_extend(lines, { "```", "", "After" })
  child.o.lines = 30
  child.o.columns = 60
  child.lua([[require("rubric.render").MARGIN = 0]])
  buffer(lines)
  child.cmd("split")
  child.cmd("wincmd j")
  child.cmd("normal! G")
  child.cmd("wincmd k")
  child.cmd("normal! gg")
  -- The windows are scrolled past the drawing: two ranges that both have rows of the block.
  child.lua([[
    local render = require("rubric.render")
    render.ranges = function() return { { 0, 10 }, { 20, 37 } } end
    require("rubric.mermaid").reset()
    vim.cmd("normal! j")
  ]])
  eq(child.lua_get([[require("rubric.mermaid").stats()]]), { hits = 0, misses = 1 })
  eq(#diagram_at(2) >= 30, true)
  expect_no_errors()
end

T["chart"]["stays a code block with the reason in a window too narrow for it with the scroll view off"] = function()
  setup({ scroll = { enabled = false } })
  local reasons = fresh_log()
  local packet = { "```mermaid", "packet", '0-15: "Source"', '16-31: "Target"', "```" }
  child.o.columns = 47
  drawn_buffer(packet)
  local hint = "mermaid: too large to draw (32 bits in a row need a width of 33)"
  eq(parts(0).inline.chunks, { { hint, HINT_HL } })
  eq(parts(1), { band = BAND })
  -- Narrower still: the reason is the same, and logged once.
  child.o.columns = 40
  child.cmd("redraw")
  eq(parts(0).inline.chunks, { { hint, HINT_HL } })
  eq(reasons(), { hint })
  -- The editor is wide enough for a window of its own.
  child.cmd("normal! 2G")
  child.cmd("Rubric mermaid")
  eq(child.api.nvim_win_get_config(0).relative, "editor")
  child.type_keys("q")
  child.cmd("normal! G")
  child.o.columns = 48
  child.cmd("redraw")
  eq(width_at(0, 0), 33)
  expect_no_errors()
end

-- A diagram that does not fit a window that wraps its lines, drawn by the scroll view.
T["scroll view"] = MiniTest.new_set()

-- 72 columns as drawn, in a window of 50: 22 to scroll by.
local WIDE_SOURCE = {
  "graph LR",
  "  A[The first of three boxes] --> B[The second of them] --> C[The last one]",
}
local WIDE_LEFT = {
  "┌──────────────────────────┐   ┌─────────────────…",
  "│ The first of three boxes ├──►│ The second of th…",
  "└──────────────────────────┘   └─────────────────…",
  "◂━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━───────────────▸",
}
local WIDE_STEP = {
  "…────────────────────┐   ┌────────────────────┐  …",
  "…irst of three boxes ├──►│ The second of them ├──…",
  "…────────────────────┘   └────────────────────┘  …",
  "◂────━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━───────────▸",
}
local WIDE_RIGHT = {
  "…────┐   ┌────────────────────┐   ┌──────────────┐",
  "…xes ├──►│ The second of them ├──►│ The last one │",
  "…────┘   └────────────────────┘   └──────────────┘",
  "◂───────────────━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━▸",
}

-- One list of lines of the given lines and lists of lines.
local function list(...)
  local out = {}
  for _, item in ipairs({ ... }) do
    vim.list_extend(out, type(item) == "table" and item or { item })
  end
  return out
end

-- A Mermaid block with `source`, each line after `rest`, the first one after `first`.
local function fenced(source, first, rest)
  local out = { (first or "") .. "```mermaid" }
  for _, line in ipairs(source) do
    out[#out + 1] = (rest or "") .. line
  end
  out[#out + 1] = (rest or "") .. "```"
  return out
end

-- The rows of the screen up to the last one with text, without their trailing spaces and the lines
-- after the buffer.
local function screen()
  child.cmd("redraw")
  local rows = {}
  for index, row in ipairs(vim.split(helpers.screen_text(child), "\n")) do
    row = row:gsub("%s+$", "")
    if index > child.o.lines - 2 or row == "~" then
      break
    end
    rows[index] = row
  end
  while rows[#rows] == "" do
    rows[#rows] = nil
  end
  return rows
end

T["scroll view"]["draws a flowchart wider than the window cut to it, with a scroll bar"] = function()
  open(WIDE, 1)
  helpers.expect_screenshot(child)
  child.cmd("Rubric scroll right")
  helpers.expect_screenshot(child)
  child.cmd("Rubric scroll right 9")
  helpers.expect_screenshot(child)
  expect_no_errors()
end

T["scroll view"]["scrolls the diagram up to its last column and back, from the text near it"] = function()
  buffer(list("Text", fenced(WIDE_SOURCE), "After"))
  eq(screen(), list("Text", WIDE_LEFT, "After"))
  child.cmd("Rubric scroll right")
  eq(screen(), list("Text", WIDE_STEP, "After"))
  child.cmd("normal! G")
  child.cmd("Rubric scroll right 3")
  eq(screen(), list("Text", WIDE_RIGHT, "After"))
  child.cmd("Rubric scroll right")
  eq(screen(), list("Text", WIDE_RIGHT, "After"))
  child.cmd("Rubric scroll left 9")
  eq(screen(), list("Text", WIDE_LEFT, "After"))
  expect_no_errors()
end

T["scroll view"]["scrolls the one of a table and a diagram that is nearest to the cursor"] = function()
  child.o.lines = 20
  local header = "| Column one | Column two | Column three | Four |"
  buffer(
    list(
      "Text",
      "",
      header,
      "|---|---|---|---|",
      "| some longer text | more text here | and more | end |",
      "",
      fenced(WIDE_SOURCE),
      "After"
    )
  )
  local left, right =
    "│ Column one       │ Column two     │ Column thre…",
    "…ne       │ Column two     │ Column three │ Four │"
  local function shown()
    local rows = screen()
    return { rows[4], rows[11] }
  end
  eq(shown(), { left, WIDE_LEFT[2] })
  child.cmd("Rubric scroll right 9")
  eq(shown(), { right, WIDE_LEFT[2] })
  child.cmd("normal! G")
  child.cmd("Rubric scroll right")
  eq(shown(), { right, WIDE_STEP[2] })
  child.cmd("normal! gg")
  child.cmd("Rubric scroll left 9")
  eq(shown(), { left, WIDE_STEP[2] })
  expect_no_errors()
end

T["scroll view"]["shows the whole source with the cursor in the block, and is back at its position after"] = function()
  buffer(list("Text", fenced(WIDE_SOURCE), "After"))
  child.cmd("Rubric scroll right")
  local source =
    { "Text", "```mermaid", "graph LR", (WIDE_SOURCE[2]:sub(1, 49)), WIDE_SOURCE[2]:sub(51), "```", "After" }
  for line = 2, 5 do
    child.cmd("normal! " .. line .. "G")
    eq({ line, screen() }, { line, source })
    -- Nothing is there to scroll.
    child.cmd("Rubric scroll right")
    eq({ line, #helpers.notifications(child) }, { line, line - 1 })
  end
  child.cmd("normal! G")
  eq(screen(), list("Text", WIDE_STEP, "After"))
  child.cmd("normal! k")
  eq(screen(), source)
  child.cmd("normal! gg")
  eq(screen(), list("Text", WIDE_STEP, "After"))
end

T["scroll view"]["keeps its position when the block is edited or all lines are replaced under the cursor"] = function()
  child.o.lines = 20
  local other = { "graph LR", "  X[The first of the other boxes] --> Y[The second of them] --> Z[The last one]" }
  local lines = list("Text", fenced(WIDE_SOURCE), "Between", fenced(other), "After")
  buffer(lines)
  child.cmd("normal! G")
  child.cmd("Rubric scroll right 2")
  child.cmd("normal! gg")
  child.cmd("Rubric scroll right")
  local before = screen()
  eq(vim.list_slice(before, 2, 5), WIDE_STEP)
  -- As a formatter does, with the cursor in the first block.
  child.cmd("normal! 3G")
  child.cmd("%!cat")
  child.cmd("normal! gg")
  eq(screen(), before)
  child.cmd("normal! 3G")
  child.api.nvim_buf_set_lines(0, 0, -1, false, list("New", lines))
  child.cmd("redraw")
  child.cmd("normal! gg")
  eq(screen(), list("New", before))
  -- An edit in the block.
  child.cmd("normal! 5G")
  child.cmd("s/first/other/")
  child.cmd("normal! gg")
  eq(screen()[4], (WIDE_STEP[2]:gsub("irst", "ther")))
end

T["scroll view"]["draws a diagram that fits in full, without a bar, when its source lines are long"] = function()
  local text = "%% " .. ("a comment "):rep(8)
  local source = { "graph LR", text, "A[one] --> B[two] --> C[three]", text }
  local drawing = {
    "┌─────┐   ┌─────┐   ┌───────┐",
    "│ one ├──►│ two ├──►│ three │",
    "└─────┘   └─────┘   └───────┘",
  }
  child.o.columns = 35
  buffer(list("Text", fenced(source), "After"))
  eq(screen(), list("Text", drawing, "After"))
  child.cmd("Rubric scroll right")
  eq(helpers.notifications(child)[1].msg, "[rubric] scroll: nothing wider than the window is in sight")
  -- One column less than it needs.
  child.o.columns = 28
  eq(screen()[3], "│ one ├──►│ two ├──►│ three…")
  child.o.columns = 29
  eq(screen(), list("Text", drawing, "After"))
end

T["scroll view"]["keeps the bullet, the indentation and the quote bars in place"] = function()
  for _, case in ipairs({
    { first = "- ", rest = "  ", shown = "• ", shown_rest = "  " },
    { first = "> ", rest = "> ", shown = "┃ ", shown_rest = "┃ " },
    { first = "> - ", rest = ">   ", shown = "┃ • ", shown_rest = "┃   " },
    { first = "> > ", rest = "> > ", shown = "┃ ┃ ", shown_rest = "┃ ┃ " },
  }) do
    child.setup()
    child.o.columns = 50 + #case.first
    buffer(list("Text", "", fenced(WIDE_SOURCE, case.first, case.rest), "", "After"))
    local function expect(rows)
      local drawn = {}
      for index, row in ipairs(rows) do
        drawn[index] = (index == 1 and case.shown or case.shown_rest) .. row
      end
      eq({ case.first, screen() }, { case.first, list("Text", "", drawn, "", "After") })
    end
    expect(WIDE_LEFT)
    child.cmd("Rubric scroll right")
    expect(WIDE_STEP)
    child.cmd("Rubric scroll right 9")
    expect(WIDE_RIGHT)
    expect_no_errors()
  end
end

T["scroll view"]["draws a chart as wide as the window when its source leaves it too little room"] = function()
  local reasons = fresh_log()
  local packet = { "packet", '0-15: "Source"', '16-31: "Target"' }
  local hint = "mermaid: too large to draw (32 bits in a row need a width of 33)"
  child.o.columns = 47
  buffer(list("Text", fenced(packet), "After"))
  eq(screen(), {
    "Text",
    " 0            15 16           31",
    "┌───────────────┬───────────────┐",
    "│    Source     │    Target     │",
    "└───────────────┴───────────────┘",
    "After",
  })
  -- It is drawn: no reason is logged.
  eq(reasons(), {})
  child.o.columns = 33
  eq(#screen(), 6)
  -- Too narrow for it as well.
  child.o.columns = 32
  child.cmd("redraw")
  eq(parts(1).inline.chunks, { { hint, HINT_HL } })
  eq(parts(2), { band = BAND })
  eq(reasons(), { hint })
  expect_no_errors()
end

T["scroll view"]["asks for a chart of 80 columns at most"] = function()
  child.o.columns = 120
  buffer(list("Text", fenced({ "packet", ('0-31: "%s"'):format(("long "):rep(20)) }), "After"))
  eq(vim.api.nvim_strwidth(screen()[3]) <= 80, true)
  eq(vim.api.nvim_strwidth(screen()[3]) > 33, true)
  expect_no_errors()
end

T["scroll view"]["leaves a block that cannot be drawn a code block with its reason"] = function()
  local reasons = fresh_log()
  local hint = "mermaid: line 2: invisible links are not supported yet"
  buffer(list("Text", fenced({ "graph LR", "A ~~~ B", "%% " .. ("long "):rep(20) }), "After"))
  eq(parts(1).inline.chunks, { { hint, HINT_HL } })
  eq(parts(2), { band = BAND })
  eq(reasons(), { hint })
end

T["scroll view"]["changes nothing where lines do not wrap"] = function()
  child.o.wrap = false
  open(WIDE, 1)
  eq(#diagram_at(2), 3)
  child.cmd("Rubric scroll right")
  eq(helpers.notifications(child)[1].msg, "[rubric] scroll: nothing wider than the window is in sight")
end

T["scroll view"]["leaves a code block in a window that cannot show it"] = function()
  child.o.columns = 14
  buffer(list("Text", fenced(WIDE_SOURCE, "> - ", ">   "), "", "After"))
  eq(parts(1).hidden_line, true)
  child.o.columns = 13
  child.cmd("redraw")
  eq(parts(1).hidden_line, nil)
  eq(parts(1).band ~= nil, true)
  child.o.columns = 50
  child.cmd("redraw")
  eq(parts(1).hidden_line, true)
  child.cmd("2,5fold")
  helpers.wait(child, "vim.fn.foldclosed(2) == 2")
  child.cmd("redraw")
  helpers.wait(child, "vim.fn.screenstring(2, 1) == '+'")
  child.cmd("normal! zR")
  child.cmd("redraw")
  helpers.wait(child, "vim.fn.screenstring(5, 5) == '◂'")
  expect_no_errors()
end

T["scroll view"]["draws a diagram that is the whole buffer, also when another window is the current one"] = function()
  child.o.lines = 24
  buffer(fenced(WIDE_SOURCE))
  child.cmd("new")
  child.cmd("redraw")
  local rows = vim.split(helpers.screen_text(child), "\n")
  local at = child.fn.win_screenpos(2)[1]
  for index, row in ipairs(WIDE_LEFT) do
    eq(vim.trim(rows[at + index - 1]), row)
  end
  child.cmd("wincmd j")
  eq(vim.split(helpers.screen_text(child), "\n")[at]:match("^```mermaid") ~= nil, true)
  expect_no_errors()
end

T["scroll view"]["is not opened by the cursor of a window that is not the current one"] = function()
  child.o.lines = 30
  buffer(list("Text", fenced(WIDE_SOURCE), "After"))
  child.cmd("split")
  child.cmd("normal! 4G")
  child.cmd("wincmd j")
  child.cmd("redraw")
  local rows = vim.split(helpers.screen_text(child), "\n")
  eq(vim.trim(rows[3]), WIDE_LEFT[2])
  eq(vim.trim(rows[child.fn.win_screenpos(0)[1] + 2]), WIDE_LEFT[2])
  expect_no_errors()
end

T["scroll view"]["scrolls line by line past a diagram taller than the window"] = function()
  local text = " with a very long text that is wider than the window"
  local source = { "graph TD" }
  for index = 1, 8 do
    source[#source + 1] = ("A%d[Box %d%s] --> A%d"):format(index, index, text, index + 1)
  end
  local after = {}
  for index = 1, 20 do
    after[index] = "after " .. index
  end
  child.o.lines = 14
  buffer(list("Text", "Before", fenced(source), after))
  child.type_keys("G")
  child.type_keys("10<C-y>")
  -- Up to the first line after the diagram, then through its last lines.
  local rows = screen()
  for _ = 1, 8 do
    child.type_keys("<C-y>")
    local up = screen()
    eq(vim.list_slice(up, 2), vim.list_slice(rows, 1, #rows - 1))
    rows = up
  end
  for _ = 1, 8 do
    child.type_keys("<C-e>")
    local down = screen()
    eq(vim.list_slice(down, 1, #down - 1), vim.list_slice(rows, 2))
    rows = down
  end
  expect_no_errors()
end

T["scroll view"]["does not keep ':Rubric mermaid' from opening the diagram"] = function()
  buffer(list("Text", fenced(WIDE_SOURCE), "After"))
  child.cmd("Rubric scroll right")
  child.cmd("normal! 4G")
  child.cmd("Rubric mermaid")
  eq(child.api.nvim_win_get_config(0).relative, "editor")
  eq(
    child.api.nvim_buf_get_lines(0, 1, 2, false)[1],
    "│ The first of three boxes ├──►│ The second of them ├──►│ The last one │"
  )
  child.type_keys("q")
  child.cmd("normal! gg")
  eq(screen(), list("Text", WIDE_STEP, "After"))
  expect_no_errors()
end

T["scroll view"]["leaves the positions of the blocks below a new one without its end alone"] = function()
  child.o.lines = 24
  local wide = {
    "| Column one | Column two | Column three | Four |",
    "|---|---|---|---|",
    "| some longer text | more text here | and more | end |",
  }
  buffer(list("Text", "", wide, "", wide, "", "After"))
  child.cmd("Rubric scroll right")
  child.cmd("normal! G")
  child.cmd("Rubric scroll right 9")
  local before = screen()
  -- The new block reaches to the end of the buffer.
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.api.nvim_buf_set_lines(0, 1, 2, false, { "```mermaid" })
  child.lua([[require("rubric.attach").redraw(vim.api.nvim_get_current_buf())]])
  eq(screen()[2], "```mermaid")
  eq(screen()[3], wide[1])
  child.api.nvim_buf_set_lines(0, 1, 2, false, { "" })
  child.lua([[require("rubric.attach").redraw(vim.api.nvim_get_current_buf())]])
  child.cmd("normal! gg")
  eq(screen(), before)
  expect_no_errors()
end

T["scroll view"]["keeps the positions of equal diagrams when all lines are replaced with the cursor in the second"] = function()
  child.o.lines = 24
  buffer(list("Text", fenced(WIDE_SOURCE), "Between", fenced(WIDE_SOURCE), "After"))
  child.cmd("Rubric scroll right")
  child.cmd("normal! G")
  child.cmd("Rubric scroll right 9")
  local before = screen()
  eq(before, list("Text", WIDE_STEP, "Between", WIDE_RIGHT, "After"))
  child.api.nvim_win_set_cursor(0, { 8, 0 })
  child.cmd("redraw")
  child.api.nvim_buf_set_lines(0, 0, -1, false, child.api.nvim_buf_get_lines(0, 0, -1, false))
  child.api.nvim_win_set_cursor(0, { 8, 0 })
  child.lua([[require("rubric.attach").redraw(vim.api.nvim_get_current_buf())]])
  child.cmd("normal! G")
  eq(screen(), before)
end

T["scroll view"]["gives the reason that holds in the whole window for a chart it cannot draw"] = function()
  local reasons = fresh_log()
  -- Beside its source the chart lacks the width, and in the whole window it has too many rows.
  local source = { "gantt", "dateFormat YYYY-MM-DD" }
  for index = 1, 60 do
    source[#source + 1] = ("%d%s : 2024-01-01, 1d"):format(index, (" long"):rep(100))
  end
  child.o.columns = 60
  buffer(list("Text", fenced(source), "After"))
  local hint = parts(1).inline.chunks[1][1]
  eq({ hint, hint:find("too large to draw %(%d+ rows%)") ~= nil }, { hint, true })
  eq(reasons(), { hint })
end

T["scroll view"]["scrolls the window line by line where a table or a diagram that fits is right above"] = function()
  child.o.lines = 16
  for name, above in pairs({
    diagram = fenced({ "graph TD", "A --> B" }),
    table = { "", "| a | b |", "|---|---|", "| c | d |" },
  }) do
    local before, after = {}, {}
    for index = 1, 30 do
      before[index], after[index] = "before " .. index, "after " .. index
    end
    child.cmd("enew!")
    buffer(list(before, above, fenced(WIDE_SOURCE), after))
    child.type_keys("G")
    child.type_keys("18<C-y>")
    local rows = screen()
    for step = 1, 9 do
      child.type_keys("<C-y>")
      local up = screen()
      eq({ name, step, vim.list_slice(up, 2) }, { name, step, vim.list_slice(rows, 1, #rows - 1) })
      rows = up
    end
  end
  expect_no_errors()
end

T["scroll view"]["keeps a window at its line of a tall diagram when another one is entered"] = function()
  child.o.lines = 26
  local source = { "graph TD" }
  for index = 1, 8 do
    source[#source + 1] = ("A%d[Box %d<br>w] --> A%d"):format(index, index, index + 1)
  end
  source[#source + 1] = "A9[" .. ("The last one "):rep(5) .. "]"
  local after = {}
  for index = 1, 20 do
    after[index] = "after " .. index
  end
  buffer(list("Text", fenced(source), after))
  child.cmd("split")
  child.cmd("normal! 8Gzt")
  child.cmd("wincmd j")
  child.cmd("normal! G")
  child.cmd("redraw")
  local rows = vim.split(helpers.screen_text(child), "\n")
  -- In the middle, not at the first box; each row is one of the drawing.
  for index = 1, 8 do
    eq({ index, rows[index]:find("Box 1", 1, true) }, { index, nil })
    eq({ index, rows[index]:find("…", 1, true) ~= nil }, { index, true })
  end
  expect_no_errors()
end

T["scroll view"]["leaves no line of the table right above on the screen when that is folded"] = function()
  child.o.lines = 20
  local fitting = { "| a | b |", "|---|---|", "| c | d |" }
  buffer(list("Text", "", fitting, fenced(WIDE_SOURCE), "After"))
  local unfolded = screen()
  eq(vim.list_slice(unfolded, 7), list("└───┴───┘", WIDE_LEFT, "After"))
  child.cmd("3,5fold")
  child.cmd("redraw")
  helpers.wait(child, "vim.fn.screenstring(4, 1) == '┌'")
  eq(vim.list_slice(screen(), 4), list(WIDE_LEFT, "After"))
  child.cmd("normal! zRgg")
  child.cmd("redraw")
  helpers.wait(child, "vim.fn.screenstring(7, 1) == '└'")
  eq(screen(), unfolded)
  expect_no_errors()
end

T["scroll view"]["shows the table right below a diagram that fits when the cursor goes to its header"] = function()
  child.o.lines = 14
  local source = { "graph TD", "A --> B --> C --> D --> E --> F --> G" }
  local wide = {
    "| Column one | Column two | Column three | Four |",
    "|---|---|---|---|",
    "| some longer text | more text here | and more | end |",
  }
  local after = {}
  for index = 1, 14 do
    after[index] = "after " .. index
  end
  buffer(list("Text", "", fenced(source), wide, "", after))
  child.type_keys("G")
  child.type_keys("7G")
  local rows = table.concat(screen(), "\n")
  eq(rows:find(wide[1], 1, true) ~= nil, true)
  -- With its scroll bar.
  eq(rows:find("◂", 1, true) ~= nil, true)
  expect_no_errors()
end

-- A diagram taller than each of two windows, with a tab before the lines of its source.
local function tall_in_two_windows()
  child.o.lines = 26
  local source = { "graph TD" }
  for index = 1, 8 do
    source[#source + 1] = ("\tA%d[Box %d<br>w] --> A%d"):format(index, index, index + 1)
  end
  source[#source + 1] = "A9[" .. ("The last one "):rep(5) .. "]"
  local after = {}
  for index = 1, 20 do
    after[index] = "after " .. index
  end
  buffer(list("Text", fenced(source), after))
  child.cmd("split")
end

T["scroll view"]["goes by the 'tabstop' of the buffer when another one is entered"] = function()
  tall_in_two_windows()
  child.cmd("setlocal tabstop=30")
  child.cmd("wincmd j")
  child.cmd("enew!")
  child.cmd("setlocal tabstop=2")
  child.cmd("wincmd k")
  child.cmd("normal! 8Gzt")
  child.cmd("wincmd j")
  child.cmd("redraw")
  local rows = vim.split(helpers.screen_text(child), "\n")
  for index = 1, 8 do
    eq({ index, vim.trim(rows[index]) == "" }, { index, false })
  end
  expect_no_errors()
end

T["scroll view"]["shifts no line in a window that is scrolled sideways"] = function()
  tall_in_two_windows()
  child.cmd("setlocal nowrap")
  child.cmd("normal! 8Gzt")
  child.cmd("normal! 12zl")
  child.cmd("wincmd j")
  child.cmd("redraw")
  eq(
    child.lua_get([[#vim.tbl_filter(function(mark)
      return mark[4].virt_text_win_col ~= nil
    end, vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, { details = true }))]]),
    0
  )
  expect_no_errors()
end

T["scroll view"]["covers a short line under the cursor of a window, whatever another window has"] = function()
  child.o.lines = 40
  -- Several lines of the source for each one of the drawing.
  local source = vim.list_slice(WIDE_SOURCE)
  for index = 1, 12 do
    source[#source + 1] = "%% c"
    source[#source + 1] = "%% " .. ("long "):rep(12) .. index
  end
  buffer(list(fenced(source), "After"))
  child.cmd("split")
  child.cmd("split")
  local function covered(first, second)
    child.cmd("1wincmd w")
    child.cmd("resize 3")
    child.cmd("normal! " .. first .. "Gzt")
    child.cmd("2wincmd w")
    child.cmd("resize 3")
    child.cmd("normal! " .. second .. "Gzt")
    child.cmd("3wincmd w")
    child.cmd("normal! G")
    child.cmd("redraw")
    return child.lua([[
      local rows = {}
      local ns = vim.api.nvim_get_namespaces().rubric
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
        if mark[4].virt_text_win_col then
          rows[#rows + 1] = mark[2] + 1
        end
      end
      return rows
    ]])
  end
  -- Lines 19 (long) and 20 (short) stand for the same line of the drawing.
  eq(child.fn.getline(20), "%% c")
  eq(covered(19, 20), { 20 })
  eq(covered(20, 19), { 20 })
  expect_no_errors()
end

return T
