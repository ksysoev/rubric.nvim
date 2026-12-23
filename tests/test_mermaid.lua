-- Mermaid blocks in a buffer: the diagram in place of the block, the whole block as source under
-- the cursor, the code block with a hint when the diagram cannot be drawn, the width rule and
-- the options (lua/rubric/elements/mermaid.lua, and its part of lua/rubric/elements/code.lua,
-- lua/rubric/render.lua and lua/rubric/attach.lua). The parser and the layout have specs of
-- their own (tests/test_mermaid_parser.lua, tests/test_mermaid_layout.lua).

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
-- line is concealed), `inline` (the virtual text in place of the fence: the first row of a
-- diagram, or a label), `below` (the virtual lines under the row), `band` (a code block's
-- background) and `padding`.
local function parts(row)
  return child.lua(
    [[
      local row = ...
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
        elseif d.hl_group then
          out.band = { col = mark[3], hl = d.hl_group }
        end
      end
      return out
    ]],
    { row }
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

-- The diagram drawn at `row`, as lines of text; nil when there is none.
local function diagram_at(row)
  local drawn = parts(row)
  if not drawn.below then
    return nil
  end
  local lines = { text_of(drawn.inline.chunks) }
  for _, chunks in ipairs(drawn.below) do
    lines[#lines + 1] = text_of(chunks)
  end
  return lines
end

local BAND = { col = 0, hl = "RubricCode" }
local HINT_HL = { "RubricCode", "RubricMermaidHint" }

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

T["diagram"]["takes the place of the block as virtual text"] = function()
  open(TD, 1)
  local fence = parts(2)
  -- The first row of the diagram stands on the line of the opening fence, whose text is hidden.
  eq(fence.hidden, { 0, 10 })
  eq(fence.inline, {
    col = 0,
    pos = "inline",
    chunks = { { "     " }, { "┌───────┐", "RubricMermaidNode" } },
  })
  -- The other rows are virtual lines below it, which scroll sideways with the window.
  eq(#fence.below, 12)
  eq(fence.overflow, "scroll")
  eq(fence.below[1], {
    { "     " },
    { "│", "RubricMermaidNode" },
    { " " },
    { "Start", "RubricMermaidText" },
    { " " },
    { "│", "RubricMermaidNode" },
  })
  eq(fence.below[3], { { "   " }, { "┌─────┴─────┐", "RubricMermaidEdge" } })
  eq(fence.below[4], { { "   " }, { "▼", "RubricMermaidEdge" }, { "           " }, { "▼", "RubricMermaidEdge" } })
  eq(fence.band, nil)
  -- The other lines of the block take no room on the screen.
  for row = 3, 8 do
    eq(parts(row), { hidden_line = true })
  end
  eq(parts(1), {})
  eq(parts(9), {})
  eq(diagram_at(2), TD_LINES)
  expect_no_errors()
  helpers.expect_screenshot(child)
end

T["diagram"]["is drawn left to right when the source says so"] = function()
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
  -- The line of the opening fence has its number, the rows below it have none.
  eq(vim.trim(rows[3]), "3      ┌───────┐")
  eq(vim.trim(rows[4]), "│ Start │")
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
  -- The line of the fence and the virtual lines below it move together.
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
  eq(parts(3), { hidden_line = true })
  eq(parts(4), { hidden_line = true })
end

T["diagram"]["is indented with its block in a list and in a quote"] = function()
  open(NESTED, 1)
  -- In a list item: the diagram starts at the block's column, on every row.
  local item = parts(2)
  eq(item.hidden, { 2, 12 })
  eq(item.inline, {
    col = 2,
    pos = "inline",
    chunks = { { "┌───┐", "RubricMermaidNode" }, { "   " }, { "┌───┐", "RubricMermaidNode" } },
  })
  eq(text_of(item.below[1]), "  │ A ├──►│ B │")
  eq(text_of(item.below[2]), "  └───┘   └───┘")
  -- In a quote: the marks before each line are not part of the source.
  local quote = parts(7)
  eq(quote.hidden, { 2, 12 })
  eq(quote.inline.col, 2)
  eq(text_of(quote.below[1]), "  │ C ├──►│ D │")
  for _, row in ipairs({ 3, 4, 5, 8, 9, 10 }) do
    eq(parts(row).hidden_line, true)
  end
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
  eq(counts, { inline = 1, below = 1, hidden_lines = 32 })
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
  eq(parts(5), { hidden_line = true })
  child.cmd("normal! 3G")
  eq(diagram_at(2), nil)
  child.cmd("normal! 1G")
  eq(diagram_at(2), TD_LINES)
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
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { 2, 0 }, { 2, -1 }, { details = true })) do
        if mark[4].virt_lines then
          return #mark[4].virt_lines == 7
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
  eq(parts(3), { hidden_line = true })
  eq(parts(4), { hidden_line = true })
  eq(parts(5), { hidden_line = true })
  eq(parts(6), {})
end

T["fallback"] = MiniTest.new_set()

T["fallback"]["keeps another diagram type a code block, with a hint at its fence"] = function()
  -- Wide enough for the hints: like any label, a hint is wrapped with the line of its fence.
  child.o.columns = 70
  open(FALLBACK, 1)
  local fence = parts(2)
  eq(fence.hidden, { 0, 10 })
  eq(fence.band, BAND)
  eq(fence.inline, {
    col = 0,
    pos = "inline",
    chunks = { { 'mermaid: "sequenceDiagram" is not supported', HINT_HL } },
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
  eq(fence.inline.chunks, { { "mermaid: line 2: edge labels are not supported yet", HINT_HL } })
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

T["fallback"]["shows the hint whatever code.label says"] = function()
  setup({ code = { label = false } })
  open(FALLBACK, 1)
  eq(parts(2).inline.chunks, { { 'mermaid: "sequenceDiagram" is not supported', HINT_HL } })
end

T["fallback"]["gives way to the source on the cursor line"] = function()
  open(FALLBACK, 3)
  -- The cursor is in the block: all of it is source, as for a block that is drawn.
  eq(parts(2), { band = BAND })
  eq(parts(5), { band = BAND })
  -- The other block keeps its hint.
  eq(parts(9).inline ~= nil, true)
end

T["fallback"]["logs the reason once for each text"] = function()
  local reasons = fresh_log()
  open(FALLBACK, 1)
  -- Draw again, several times.
  for _, line in ipairs({ 4, 7, 11, 1, 15 }) do
    child.cmd("normal! " .. line .. "G")
  end
  eq(reasons(), {
    'mermaid: "sequenceDiagram" is not supported',
    "mermaid: line 2: edge labels are not supported yet",
  })
end

T["width"] = MiniTest.new_set()

T["width"]["leaves a diagram wider than the window a code block when lines wrap"] = function()
  local reasons = fresh_log()
  open(WIDE, 1)
  eq(child.wo.wrap, true)
  -- A code block without a hint: nothing is wrong with the diagram.
  eq(parts(2), { band = BAND, hidden = { 0, 10 } })
  eq(parts(3), { band = BAND })
  eq(parts(4), { band = BAND })
  eq(reasons(), {})
end

T["width"]["draws it when lines do not wrap"] = function()
  child.o.wrap = false
  open(WIDE, 1)
  eq(#diagram_at(2), 3)
  eq(parts(3), { hidden_line = true })
end

T["width"]["checks again when 'wrap' is set"] = function()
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
  open(WIDE, 1)
  eq(diagram_at(2), nil)
  -- The diagram is 72 columns wide.
  child.o.columns = 72
  helpers.wait(child, "vim.api.nvim_win_get_width(0) == 72")
  child.cmd("redraw")
  eq(#diagram_at(2), 3)
  child.o.columns = 71
  child.cmd("redraw")
  eq(diagram_at(2), nil)
end

T["width"]["counts the indentation of a block in a list"] = function()
  -- 13 columns of diagram after 2 of indentation.
  child.o.columns = 15
  open(NESTED, 1)
  eq(#diagram_at(2), 3)
  child.o.columns = 14
  child.cmd("redraw")
  eq(diagram_at(2), nil)
end

T["options"] = MiniTest.new_set()

T["options"]["mermaid.enabled = false leaves the block a code block"] = function()
  setup({ mermaid = { enabled = false } })
  local reasons = fresh_log()
  open(TD, 1)
  eq(parts(2), { band = BAND, hidden = { 0, 10 } })
  for row = 3, 7 do
    eq(parts(row), { band = BAND })
  end
  eq(parts(8), { band = BAND, hidden = { 0, 3 } })
  -- Nothing is parsed: a block that could not be drawn has no hint, and nothing is logged.
  open(FALLBACK, 1)
  eq(parts(2), { band = BAND, hidden = { 0, 10 } })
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
  eq(fence.below[1][4], { "Start", "String" })
  eq(fence.below[3][2], { "┌─────┴─────┐", "Comment" })
  open(FALLBACK, 1)
  eq(parts(2).inline.chunks[1][2], { "RubricCode", "ErrorMsg" })
end

T["options"]["link the Rubric groups to standard ones by default"] = function()
  open(TD, 1)
  local links = {}
  for _, group in ipairs({ "RubricMermaidNode", "RubricMermaidText", "RubricMermaidEdge", "RubricMermaidHint" }) do
    links[group] = child.api.nvim_get_hl(0, { name = group }).link
  end
  eq(links, {
    RubricMermaidNode = "FloatBorder",
    RubricMermaidText = "Normal",
    RubricMermaidEdge = "@punctuation.special",
    RubricMermaidHint = "DiagnosticHint",
  })
end

return T
