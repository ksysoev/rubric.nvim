-- Tables: the borders, the padding and alignment of the cells, the width of cells with inline
-- elements and wide characters, the cursor line, the 'wrap' rule, nesting, malformed tables and
-- the options (lua/rubric/elements/tables.lua), and the model (lua/rubric/tables.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local TABLES = "tests/fixtures/tables.md"
local ALIGN = "tests/fixtures/tables_align.md"
local INLINE = "tests/fixtures/tables_text.md"
local NESTED = "tests/fixtures/tables_nest.md"
local MALFORMED = "tests/fixtures/tables_bad.md"

local BORDER = "RubricTableBorder"

-- Open a fixture with the cursor on `line`: one outside the tables, unless the case is about the
-- cursor line. `lines` makes the screen tall enough for a longer fixture.
local function open(path, line, lines)
  if lines then
    child.o.lines = lines
  end
  helpers.edit(child, path)
  child.cmd("normal! " .. line .. "G")
end

-- Open a Markdown file made of `lines` plus a blank last line, with the cursor on that line.
local function open_lines(lines)
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.fn.writefile(vim.list_extend(vim.deepcopy(lines), { "" }), path)
  helpers.edit(child, path)
  child.cmd("normal! G")
end

local function setup(opts)
  child.lua([[require("rubric").setup(...)]], { opts })
end

-- The marks on `row` (0-based) in placing order, one string each: "1-2 conceal" (hidden columns,
-- end exclusive), "0-1 conceal [│] RubricTableBorder" (shown as a border character),
-- "2-6 RubricTableHeader" (a highlight), "6 text [   ][│]RubricTableBorder" (inline virtual
-- text: its chunks, each with its highlight), "above [  ][┌───┐]RubricTableBorder" and
-- "below ..." (the border lines).
local function marks(row)
  return child.lua(
    [[
      local row = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      local found = vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })
      table.sort(found, function(a, b)
        return a[1] < b[1]
      end)
      local function text(chunks)
        local parts = {}
        for _, chunk in ipairs(chunks) do
          parts[#parts + 1] = "[" .. chunk[1] .. "]" .. (chunk[2] or "")
        end
        return table.concat(parts)
      end
      local out = {}
      for _, mark in ipairs(found) do
        local d = mark[4]
        if d.virt_lines then
          out[#out + 1] = (d.virt_lines_above and "above " or "below ") .. text(d.virt_lines[1])
        elseif d.virt_text then
          out[#out + 1] = ("%d text %s"):format(mark[3], text(d.virt_text))
        elseif d.conceal and d.conceal ~= "" then
          out[#out + 1] = ("%d-%d conceal [%s] %s"):format(mark[3], d.end_col, d.conceal, d.hl_group)
        elseif d.conceal then
          out[#out + 1] = ("%d-%d conceal"):format(mark[3], d.end_col)
        else
          out[#out + 1] = ("%d-%d %s"):format(mark[3], d.end_col, d.hl_group)
        end
      end
      return out
    ]],
    { row }
  )
end

-- The inline virtual text on `row`, of the marks() strings: the padding of its cells and the
-- borders added to it.
local function texts(row)
  local out = {}
  for _, mark in ipairs(marks(row)) do
    if mark:find("^%d+ text ") then
      out[#out + 1] = mark
    end
  end
  return out
end

-- Every rubric mark of the buffer, without the ids: equal after two draws that show the same.
local function all_marks()
  return child.lua([[
      local ns = vim.api.nvim_get_namespaces().rubric
      local out = {}
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
        mark[4].ns_id = nil
        out[#out + 1] = vim.inspect({ mark[2], mark[3], mark[4] })
      end
      table.sort(out)
      return out
    ]])
end

-- The rows of the screen from `first` to `last` (1-based), without their trailing spaces.
local function screen_rows(first, last)
  local rows = vim.split(helpers.screen_text(child), "\n")
  local out = {}
  for i = first, last do
    out[#out + 1] = (rows[i]:gsub("%s+$", ""))
  end
  return out
end

local function expect_no_errors()
  eq(helpers.notifications(child), {})
  eq(child.v.errmsg, "")
end

T["borders"] = MiniTest.new_set()

T["borders"]["draw a table of unaligned source with aligned columns and every border"] = function()
  open(TABLES, 8)
  -- The header: its text highlighted, the first cell padded to its column (the one space
  -- written after it is kept), each separator shown as a border, and the top border above.
  eq(marks(2), {
    "2-6 RubricTableHeader",
    "6 text [      ]",
    "9-12 RubricTableHeader",
    "15-20 RubricTableHeader",
    "0-1 conceal [│] " .. BORDER,
    "7-8 conceal [│] " .. BORDER,
    "13-14 conceal [│] " .. BORDER,
    "21-22 conceal [│] " .. BORDER,
    "above [][┌────────────┬─────┬───────┐]" .. BORDER,
  })
  -- The delimiter row: each of its characters shown as one of the line under the header, and
  -- the rest of the line after it.
  local delimiter = { "0-1 conceal [├] " .. BORDER }
  for col = 1, 12 do
    delimiter[#delimiter + 1] = ("%d-%d conceal [─] %s"):format(col, col + 1, BORDER)
  end
  delimiter[#delimiter + 1] = "13 text [┼─────┼───────┤]" .. BORDER
  eq(marks(3), delimiter)
  -- `| apple | 1 | 0.5 |`: a body row has no highlight of its own.
  eq(marks(4), {
    "7 text [     ]",
    "11 text [  ]",
    "17 text [  ]",
    "0-1 conceal [│] " .. BORDER,
    "8-9 conceal [│] " .. BORDER,
    "12-13 conceal [│] " .. BORDER,
    "18-19 conceal [│] " .. BORDER,
  })
  -- The widest row needs its borders only.
  eq(marks(5), {
    "0-1 conceal [│] " .. BORDER,
    "13-14 conceal [│] " .. BORDER,
    "19-20 conceal [│] " .. BORDER,
    "27-28 conceal [│] " .. BORDER,
    "below [][└────────────┴─────┴───────┘]" .. BORDER,
  })
  eq(marks(6), {})
  helpers.expect_screenshot(child)
  expect_no_errors()
end

T["borders"]["hide the spaces a cell has too many and add the ones it lacks"] = function()
  open_lines({ "text", "", "| x | y |", "|-|-|", "|a|   b    |", "| long |c|" })
  -- `|a|   b    |`: no space around `a`, three and four around `b`, which needs one on each side.
  eq(marks(4), {
    "1 text [ ]",
    "2 text [    ]",
    "3-5 conceal",
    "7-10 conceal",
    "0-1 conceal [│] " .. BORDER,
    "2-3 conceal [│] " .. BORDER,
    "11-12 conceal [│] " .. BORDER,
  })
  eq(texts(5), { "8 text [ ]", "9 text [ ]" })
  eq(screen_rows(3, 8), {
    "┌──────┬───┐",
    "│ x    │ y │",
    "├──────┼───┤",
    "│ a    │ b │",
    "│ long │ c │",
    "└──────┴───┘",
  })
end

T["borders"]["hide the part of a delimiter row that is longer than the line"] = function()
  open_lines({ "text", "", "| a | b |", "|:----------|----------:|", "| c | d |" })
  local row = marks(3)
  -- The line is 9 columns: `├───┼───┤`.
  eq(#row, 10)
  eq(row[1], "0-1 conceal [├] " .. BORDER)
  eq(row[5], "4-5 conceal [┼] " .. BORDER)
  eq(row[9], "8-9 conceal [┤] " .. BORDER)
  eq(row[10], "9-25 conceal")
  eq(screen_rows(3, 7), {
    "┌───┬───┐",
    "│ a │ b │",
    "├───┼───┤",
    "│ c │ d │",
    "└───┴───┘",
  })
end

T["borders"]["scroll sideways with the table in a window that does not wrap"] = function()
  open_lines({ "some text here", "", "| a | b |", "|---|---|", "| c | d |" })
  child.cmd("set nowrap")
  child.cmd("normal! gg$")
  child.cmd("normal! 3zl")
  eq(child.fn.winsaveview().leftcol, 3)
  eq(
    screen_rows(3, 7),
    { "─┬───┐", " │ b │", "─┼───┤", " │ d │", "─┴───┘" }
  )
end

T["alignment"] = MiniTest.new_set()

T["alignment"]["pads left, center, right and unaligned columns as the delimiter row says"] = function()
  open(ALIGN, 1)
  -- `| a | b | c | d |` in columns 9, 10, 5 and 5 wide: the room is after a left-aligned or
  -- unaligned cell, before a right-aligned one, and on both sides of a centered one.
  eq(texts(4), { "3 text [        ]", "5 text [    ]", "7 text [     ]", "9 text [    ]", "15 text [    ]" })
  -- `| x | odd | 1 | y |`, an odd number of columns to spare: the smaller half is before the cell.
  eq(texts(6), { "3 text [        ]", "5 text [   ]", "9 text [    ]", "11 text [    ]", "17 text [    ]" })
  helpers.expect_screenshot(child)
end

T["width"] = MiniTest.new_set()

T["width"]["counts what a cell shows: hidden markup not, added glyphs and wide characters as two"] = function()
  open(INLINE, 1)
  -- `| *em* and **bold** | `code` |`: 11 and 4 columns shown, in columns 11 and 6 wide (the
  -- second one centered).
  eq(texts(4), { "21 text [ ]", "28 text [ ]" })
  -- `| [link](a.md) | a \| b |`: the glyph of the link counts, its URL does not; the backslash
  -- of the escaped pipe stays, and counts.
  eq(texts(5), { "14 text [     ]", "2 text [↗ ]RubricLink" })
  -- `| 🎉 party | ~~gone~~ |`: the emoji takes two columns.
  eq(texts(7), { "12 text [   ]", "14 text [ ]", "23 text [ ]" })
  helpers.expect_screenshot(child)
  expect_no_errors()
end

T["width"]["puts the padding of a cell before the glyph of a link it starts with"] = function()
  open(INLINE, 1)
  -- `|[first](b.md)| 漢字 |`: the padding and the glyph are both at column 1. The padding is
  -- placed first, and shows first.
  eq(texts(6), { "1 text [ ]", "14 text [     ]", "15 text [ ]", "22 text [ ]", "1 text [↗ ]RubricLink" })
  eq(screen_rows(8, 8), { "│ ↗ first     │  漢字  │" })
end

T["width"]["counts a NUL byte before the table as the two columns it is shown in"] = function()
  child.api.nvim_buf_set_lines(0, 0, -1, false, { "\0 | a | b |", "   |---|---|", "", "text" })
  child.api.nvim_win_set_cursor(0, { 4, 0 })
  child.bo.filetype = "markdown"
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 0")
  -- The table starts at column 3 of the screen: after `^@ `.
  eq(vim.tbl_contains(marks(0), "above [   ][┌───┬───┐]" .. BORDER), true)
  eq(helpers.notifications(child), {})
end

T["width"]["does not change with the cursor's row"] = function()
  open(INLINE, 1)
  local header = marks(2)
  -- The widest row of the first column shows its original text, longer than the cell as shown.
  child.cmd("normal! 5G")
  eq(marks(4), {})
  eq(marks(2), header)
  child.cmd("normal! 6G")
  eq(marks(5), {})
  eq(marks(2), header)
end

T["cursor line"] = MiniTest.new_set()

T["cursor line"]["shows its original text, the rest of the table staying drawn"] = function()
  open(TABLES, 8)
  local header, delimiter, body, last = marks(2), marks(3), marks(4), marks(5)
  -- The header: the top border, a line of its own, stays.
  child.cmd("normal! 3G")
  eq(
    marks(2),
    { "above [][┌────────────┬─────┬───────┐]" .. BORDER }
  )
  eq({ marks(3), marks(4), marks(5) }, { delimiter, body, last })
  helpers.expect_screenshot(child)
  -- The delimiter row.
  child.cmd("normal! 4G")
  eq(marks(3), {})
  eq({ marks(2), marks(4), marks(5) }, { header, body, last })
  helpers.expect_screenshot(child)
  -- A body row.
  child.cmd("normal! 5G")
  eq(marks(4), {})
  eq({ marks(2), marks(3), marks(5) }, { header, delimiter, last })
  helpers.expect_screenshot(child)
  -- The last row: the bottom border stays.
  child.cmd("normal! 6G")
  eq(
    marks(5),
    { "below [][└────────────┴─────┴───────┘]" .. BORDER }
  )
  eq({ marks(2), marks(3), marks(4) }, { header, delimiter, body })
  helpers.expect_screenshot(child)
end

T["cursor line"]["leaves nothing behind when the cursor moves through the table"] = function()
  open(TABLES, 8)
  local fresh = all_marks()
  child.cmd("normal! gg")
  for _ = 1, 7 do
    child.cmd("normal! j")
  end
  eq(child.fn.line("."), 8)
  eq(all_marks(), fresh)
  for _ = 1, 7 do
    child.cmd("normal! k")
  end
  child.cmd("normal! 8G")
  eq(all_marks(), fresh)
  helpers.expect_screenshot(child)
  expect_no_errors()
end

-- With the scroll view off: tests/test_scroll.lua has the cases of the one that is on.
T["wrap"] = MiniTest.new_set()

local WIDE = {
  "| Column one | Column two | Column three | Four |",
  "|---|---|---|---|",
  "| some longer text | more text here | and more | end |",
}

T["wrap"]["leaves a table wider than the window as text when 'wrap' is on, and draws it when off"] = function()
  setup({ scroll = { enabled = false } })
  -- 59 columns as drawn, in a window of 50.
  open_lines(WIDE)
  eq(child.wo.wrap, true)
  eq(helpers.mark_rows(child), {})
  -- Setting the option draws again.
  child.cmd("set nowrap")
  eq(helpers.mark_rows(child), { 0, 1, 2 })
  child.cmd("set wrap")
  eq(helpers.mark_rows(child), {})
  expect_no_errors()
end

T["wrap"]["decides again when the window is resized"] = function()
  setup({ scroll = { enabled = false } })
  open_lines(WIDE)
  eq(helpers.mark_rows(child), {})
  local count = "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {})"
  child.o.columns = 59
  helpers.wait(child, count .. " > 0")
  eq(helpers.mark_rows(child), { 0, 1, 2 })
  child.o.columns = 58
  helpers.wait(child, count .. " == 0")
  expect_no_errors()
end

T["wrap"]["leaves a table as text when a row's own text would wrap, though the table fits"] = function()
  setup({ scroll = { enabled = false } })
  -- The table is 16 columns as drawn; the text of its last row is 54 columns, and Neovim wraps
  -- a line by its text, the hidden URL included.
  open_lines({ "| Name | Link |", "|---|---|", "| doc | [here](https://example.com/a/long/path/page) |" })
  eq(marks(0), {})
  eq(marks(1), {})
  -- The link is still drawn.
  eq(marks(2), { "8-9 conceal", "8 text [↗ ]RubricLink", "9-13 RubricLink", "13-52 conceal" })
  child.cmd("set nowrap")
  eq(helpers.mark_rows(child), { 0, 1, 2 })
  eq(
    screen_rows(1, 3),
    { "│ Name │ Link   │", "├──────┼────────┤", "│ doc  │ ↗ here │" }
  )
end

T["wrap"]["counts what is added to a row: text and padding wider than the window would wrap"] = function()
  setup({ scroll = { enabled = false } })
  -- 27 columns as drawn. `| [b](https://example.com/page) | c |` is 37 columns of text, and
  -- gets 16 of padding after the link and the 2 of its glyph: 55.
  local lines = { "| A | B |", "|---|---|", "| [b](https://example.com/page) | c |", "| a cell that is long | d |" }
  child.o.columns = 54
  open_lines(lines)
  eq(helpers.mark_rows(child), { 2 })
  child.o.columns = 55
  helpers.wait(child, "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {}) > 4")
  eq(helpers.mark_rows(child), { 0, 1, 2, 3 })
  -- Nothing wraps. (The top border of a table on the buffer's first line is above the window.)
  eq(screen_rows(1, 7), {
    "│ A                   │ B │",
    "├─────────────────────┼───┤",
    "│ ↗ b                 │ c │",
    "│ a cell that is long │ d │",
    "└─────────────────────┴───┘",
    "",
    "~",
  })
end

T["nesting"] = MiniTest.new_set()

T["nesting"]["draws tables in block quotes and list items"] = function()
  open(NESTED, 17, 26)
  -- In a quote: the table starts after the quote mark, and the bar stays.
  eq(texts(2), { "0 text [┃]RubricQuote", "5 text [  ]" })
  eq(marks(2)[#marks(2)], "above [  ][┌─────┬───┐]" .. BORDER)
  -- In a list item: after the item's indentation.
  eq(marks(8)[#marks(8)], "above [  ][┌───┬────┐]" .. BORDER)
  eq(marks(10)[#marks(10)], "below [  ][└───┴────┘]" .. BORDER)
  -- In a quote in a list item, without pipes at the ends of the rows: the borders are added.
  eq(texts(14), {
    "3 text [┃]RubricQuote",
    "5 text [│]" .. BORDER .. "[ ]",
    "13 text [   ][│]" .. BORDER,
  })
  helpers.expect_screenshot(child)
  expect_no_errors()
end

T["malformed"] = MiniTest.new_set()

T["malformed"]["draws empty cells for a short row and every cell of a long one"] = function()
  open(MALFORMED, 15, 22)
  -- `| short |` in a table of four columns: three empty cells after its last pipe.
  eq(texts(4), { "9 text [   ][│]" .. BORDER .. "[   ][│]" .. BORDER .. "[   ][│]" .. BORDER })
  -- The header and the delimiter row have three cells: the fourth column is drawn for them too.
  eq(texts(2), { "3 text [    ]", "13 text [   ][│]" .. BORDER })
  eq(marks(5)[#marks(5)], "below [][└───────┴───┴───┴───┘]" .. BORDER)
  -- Rows without pipes at their ends get the borders.
  eq(texts(9), { "0 text [│]" .. BORDER .. "[ ]", "1 text [   ]", "3 text [    ]", "5 text [ ][│]" .. BORDER })
  -- Without a delimiter row it is no table: it stays text.
  eq(marks(11), {})
  eq(marks(12), {})
  helpers.expect_screenshot(child)
  expect_no_errors()
end

T["malformed"]["leaves a table whose rows start at different columns as text"] = function()
  open_lines({ "text", "", "| a | b |", "|---|---|", "  | c | d |" })
  eq(helpers.mark_rows(child), {})
  -- With every row at the same column it is drawn there.
  open_lines({ "text", "", "  | a | b |", "  |---|---|", "  | c | d |" })
  eq(helpers.mark_rows(child), { 2, 3, 4 })
  eq(screen_rows(3, 7), {
    "  ┌───┬───┐",
    "  │ a │ b │",
    "  ├───┼───┤",
    "  │ c │ d │",
    "  └───┴───┘",
  })
end

T["malformed"]["leaves a table with a parse error as text"] = function()
  -- A header needs a space in an empty cell between two others: tree-sitter counts its cells.
  open_lines({ "text", "", "| a || b |", "|---|---|---|", "| c | d | e |" })
  eq(helpers.mark_rows(child), {})
  expect_no_errors()
end

T["options"] = MiniTest.new_set()

T["options"]["set the border characters and the highlights"] = function()
  setup({
    tables = {
      border = {
        top_left = "+",
        top = "=",
        top_mid = "+",
        top_right = "+",
        left = "+",
        horizontal = "-",
        mid = "+",
        right = "+",
        bottom_left = "+",
        bottom = "=",
        bottom_mid = "+",
        bottom_right = "+",
        vertical = "!",
      },
      highlight = "Error",
      header_highlight = "Title",
    },
  })
  open(TABLES, 8)
  local header = marks(2)
  eq(header[1], "2-6 Title")
  eq(header[5], "0-1 conceal [!] Error")
  eq(header[#header], "above [][+============+=====+=======+]Error")
  eq(marks(3)[1], "0-1 conceal [+] Error")
  eq(marks(3)[2], "1-2 conceal [-] Error")
  eq(marks(5)[#marks(5)], "below [][+============+=====+=======+]Error")
  eq(screen_rows(3, 8), {
    "+============+=====+=======+",
    "! Name       ! Qty ! Price !",
    "+------------+-----+-------+",
    "! apple      ! 1   ! 0.5   !",
    "! watermelon ! 120 ! 12.25 !",
    "+============+=====+=======+",
  })
  expect_no_errors()
end

T["options"]["merge one border character into the defaults"] = function()
  setup({ tables = { border = { vertical = "┃" } } })
  open(TABLES, 8)
  eq(screen_rows(3, 5), {
    "┌────────────┬─────┬───────┐",
    "┃ Name       ┃ Qty ┃ Price ┃",
    "├────────────┼─────┼───────┤",
  })
end

T["options"]["turn tables off"] = function()
  setup({ tables = { enabled = false } })
  open(INLINE, 1)
  eq(marks(2), {})
  eq(marks(3), {})
  -- The inline elements of the cells are still drawn.
  eq(marks(5), { "2-3 conceal", "2 text [↗ ]RubricLink", "3-7 RubricLink", "7-14 conceal" })
  eq(screen_rows(3, 4), { "| Kind | Shown |", "|---|:-:|" })
  expect_no_errors()
end

T["options"]["reject a border that is not one character"] = function()
  for _, value in ipairs({ "", "||", 1 }) do
    local res = child.lua(
      [[
        local ok, err = require("rubric").setup({ tables = { border = { vertical = ... } } })
        return { ok = ok, err = err, vertical = require("rubric.config").get().tables.border.vertical }
      ]],
      { value }
    )
    eq({ value, res.ok }, { value, nil })
    eq(res.err:find("tables.border.vertical: expected one character", 1, true) ~= nil, true)
    eq(res.vertical, "│")
  end
end

T["options"]["link the highlight groups to standard groups"] = function()
  open(TABLES, 8)
  local links = { RubricTableBorder = "@punctuation.special", RubricTableHeader = "@markup.heading" }
  for group, link in pairs(links) do
    eq({ group, child.lua_get(("vim.api.nvim_get_hl(0, { name = %q })"):format(group)).link }, { group, link })
  end
end

T["wrap"]["counts the bar of a quote and the bullet of a list item in a row's width"] = function()
  setup({ scroll = { enabled = false } })
  -- The table is 22 columns as drawn, its indentation included. Its header is 16 columns of text
  -- and gets 6 of padding, and the bar or the bullet, whose `>` or `-` is hidden but counts for
  -- wrapping: 23.
  local nested = {
    { "> | Name | Qty |", "> |---|---|", "> | watermelon | 120 |" },
    { "- | Name | Qty |", "  |---|---|", "  | watermelon | 120 |" },
  }
  local as_text = { { "┃ | Name | Qty |", "┃ |---|---|" }, { "• | Name | Qty |", "  |---|---|" } }
  for index, rows in ipairs(nested) do
    -- In a window of 22 columns the table is left as text: drawn, its header would take a second
    -- screen line.
    child.o.columns = 22
    open_lines(vim.list_extend({ "Nested:", "" }, rows))
    eq(screen_rows(3, 4), as_text[index])
    child.o.columns = 23
    helpers.wait(
      child,
      "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, { 3, 0 }, { 3, -1 }, {}) > 2"
    )
    local screen = screen_rows(3, 9)
    eq(
      { rows[1], screen[1]:sub(-#"┌────────────┬─────┐") },
      { rows[1], "┌────────────┬─────┐" }
    )
    eq({ rows[1], screen[2]:sub(-#"│ Name       │ Qty │") }, { rows[1], "│ Name       │ Qty │" })
    eq(
      { rows[1], screen[5]:sub(-#"└────────────┴─────┘") },
      { rows[1], "└────────────┴─────┘" }
    )
    eq({ screen[6], screen[7] }, { "", "~" })
  end
  expect_no_errors()
end

T["wrap"]["keeps the cursor line as text when 'wrap' is set in another window"] = function()
  open(TABLES, 5)
  local drawn = marks(2)
  eq(#drawn > 0, true)
  eq(marks(4), {})
  -- A window on another buffer: Neovim makes it the current one while its option is set.
  local other = child.lua([[
      vim.cmd("new")
      local win = vim.api.nvim_get_current_win()
      vim.cmd("wincmd p")
      return win
    ]])
  child.lua("vim.wo[...].wrap = false", { other })
  eq(marks(4), {})
  eq(marks(2), drawn)
  -- A second window on the table's buffer.
  child.api.nvim_win_close(other, true)
  local second = child.lua([[
      vim.cmd("split")
      local win = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_cursor(win, { 1, 0 })
      vim.cmd("wincmd p")
      return win
    ]])
  eq(marks(4), {})
  child.lua("vim.wo[...].wrap = false", { second })
  eq(marks(4), {})
  eq(marks(2), drawn)
  expect_no_errors()
end

T["malformed"]["leaves a table with a tab in a cell as text"] = function()
  -- A tab is as wide as its place on the screen makes it, which the padding moves.
  open_lines({ "| a\tb | c |", "|---|---|", "| d | e |", "", "| a b | c |", "|---|---|", "| d | e |" })
  eq(helpers.mark_rows(child), { 4, 5, 6 })
  -- Tabs around a cell's text are padding: they are hidden.
  open_lines({ "|\ta b\t| c |", "|---|---|", "| d | e |" })
  eq(helpers.mark_rows(child), { 0, 1, 2 })
  eq(screen_rows(1, 3), { "│ a b │ c │", "├─────┼───┤", "│ d   │ e │" })
  expect_no_errors()
end

T["options"]["leave tables as text while a border character is not one screen column wide"] = function()
  -- With 'ambiwidth' "double" the default border characters are two columns wide.
  child.o.ambiwidth = "double"
  -- They are still valid options: the width of a character may change after setup().
  local border = child.lua_get('require("rubric.config").defaults.tables.border')
  eq(child.lua([[return { require("rubric").setup({ tables = { border = ... } }) }]], { border }), { true })
  open(INLINE, 1)
  eq(marks(2), {})
  eq(marks(3), {})
  -- The inline elements of the cells are still drawn.
  eq(marks(5), { "2-3 conceal", "2 text [↗ ]RubricLink", "3-7 RubricLink", "7-14 conceal" })
  for _, mark in ipairs(all_marks()) do
    eq(mark:find("virt_lines", 1, true), nil)
  end
  -- Characters of one column are drawn.
  setup({ tables = { border = { vertical = "|", top = "-", bottom = "-", horizontal = "-" } } })
  eq(marks(2), {})
  local ascii = {}
  for _, part in ipairs(child.lua_get('require("rubric.config").TABLE_BORDER_PARTS')) do
    ascii[part] = (part == "vertical" and "|") or (part:find("_") or part == "mid") and "+" or "-"
  end
  ascii.left, ascii.right = "+", "+"
  setup({ tables = { border = ascii } })
  eq(screen_rows(3, 5), { "+-------------+--------+", "| Kind        | Shown  |", "+-------------+--------+" })
  -- The width is asked for at every draw.
  setup({})
  eq(marks(2), {})
  child.o.ambiwidth = "single"
  child.cmd("normal! 9G")
  eq(#marks(2) > 0, true)
  expect_no_errors()
end

-- Open a table of 300 rows, lines 0 to 301, with the cursor below it.
local function open_tall_table()
  local lines = { "| Name | Qty |", "|---|---|" }
  for row = 1, 300 do
    lines[#lines + 1] = "| n" .. row .. " | " .. row .. " |"
  end
  open_lines(lines)
end

-- The rows the tables element wants parsed to draw rows 0 to 9 of the current buffer, with no row
-- of its tables measured yet: `{ first, last }`, 0-based, end exclusive.
local function widened(keeps_conceals)
  return child.lua(
    [[
      local tables = require("rubric.elements.tables")
      local buf = vim.api.nvim_get_current_buf()
      tables.forget(buf)
      local root = vim.treesitter.get_parser(buf, "markdown"):parse()[1]:root()
      return { tables.widen(root, buf, 0, 10, ...) }
    ]],
    { keeps_conceals or false }
  )
end

T["options"]["ask for no row of a long table while a border character is not one screen column wide"] = function()
  child.o.ambiwidth = "double"
  open_tall_table()
  eq(widened(), { 0, 10 })
  -- The whole table once its border fits.
  child.o.ambiwidth = "single"
  eq(widened(), { 0, 302 })
  expect_no_errors()
end

T["options"]["ask for no row of a long table with tables off"] = function()
  setup({ tables = { enabled = false } })
  open_tall_table()
  eq(widened(), { 0, 10 })
  setup({ tables = { enabled = true } })
  eq(widened(), { 0, 302 })
  expect_no_errors()
end

T["special buffers"] = MiniTest.new_set()

T["special buffers"]["ask for no row of a long table when they keep Neovim's conceals"] = function()
  open_tall_table()
  eq(widened(true), { 0, 10 })
  eq(widened(false), { 0, 302 })
  expect_no_errors()
end

-- The floating windows of LSP hover and of diagnostics: Markdown scratch buffers that keep Neovim's
-- own conceals, and whose height was made for their lines.
T["special buffers"]["get no tables in a floating window, and get them from :Rubric enable"] = function()
  child.lua([[
      local buf = vim.api.nvim_create_buf(false, true)
      local lines = { "Text", "", "| Name | Qty |", "|---|---|", "| [pear](p.md) | 3 |", "" }
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      vim.api.nvim_open_win(buf, true, { relative = "editor", row = 0, col = 0, width = 40, height = 8 })
      vim.bo[buf].filetype = "markdown"
    ]])
  eq(child.bo.buftype, "nofile")
  eq(child.lua_get("require('rubric.attach').is_enabled(vim.api.nvim_get_current_buf())"), true)
  eq(marks(2), {})
  eq(marks(3), {})
  -- The other elements are drawn.
  eq(marks(4), { "2-3 conceal", "2 text [↗ ]RubricLink", "3-7 RubricLink", "7-14 conceal" })
  for _, mark in ipairs(all_marks()) do
    eq(mark:find("virt_lines", 1, true), nil)
  end
  child.cmd("Rubric enable")
  eq(vim.tbl_contains(marks(2), "above [][┌────────┬─────┐]RubricTableBorder"), true)
  eq(vim.tbl_contains(marks(4), "below [][└────────┴─────┘]RubricTableBorder"), true)
  eq(#marks(3) > 0, true)
  expect_no_errors()
end

T["special buffers"]["get their tables in a normal window"] = MiniTest.new_set({
  parametrize = { { "filetype first" }, { "window first" } },
}, {
  test = function(order)
    child.lua(
      [[
        local buf = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Text", "", "| Name | Qty |", "|---|---|", "| pear | 3 |", "" })
        vim.bo[buf].modifiable = false
        if ... == "filetype first" then
          vim.bo[buf].filetype = "markdown"
          vim.api.nvim_set_current_buf(buf)
        else
          vim.api.nvim_set_current_buf(buf)
          vim.bo[buf].filetype = "markdown"
        end
      ]],
      { order }
    )
    eq(child.bo.buftype, "nofile")
    eq(vim.tbl_contains(marks(2), "above [][┌──────┬─────┐]RubricTableBorder"), true)
    eq(vim.tbl_contains(marks(4), "below [][└──────┴─────┘]RubricTableBorder"), true)
    -- Another text, put there by the plugin.
    child.lua([[
      vim.bo.modifiable = true
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "New", "", "", "| A | B |", "|---|---|", "| 1 | 2 |" })
      vim.bo.modifiable = false
      vim.wait(200)
    ]])
    eq(vim.tbl_contains(marks(3), "above [][┌───┬───┐]RubricTableBorder"), true)
    expect_no_errors()
  end,
})

-- How many marks of the current buffer are a table's: its border lines, and what has one of its
-- highlight groups.
local function table_marks()
  local count = 0
  for _, mark in ipairs(all_marks()) do
    if mark:find("virt_lines", 1, true) or mark:find("RubricTable", 1, true) then
      count = count + 1
    end
  end
  return count
end

T["cache"] = MiniTest.new_set()

-- Draw the current buffer now, as after an edit (which is drawn after a delay).
local function draw()
  child.lua([[require("rubric.render").render(vim.api.nvim_get_current_buf(), function() return true end)]])
end

T["cache"]["follows an edit, a change of the options and the cursor"] = function()
  open(INLINE, 1)
  eq(screen_rows(3, 5), {
    "┌─────────────┬────────┐",
    "│ Kind        │ Shown  │",
    "├─────────────┼────────┤",
  })
  -- An edit: a longer cell, then a row less.
  child.api.nvim_buf_set_lines(0, 5, 6, false, { "| [link](a.md) and more | a \\| b |" })
  draw()
  eq(screen_rows(3, 5), {
    "┌─────────────────┬────────┐",
    "│ Kind            │ Shown  │",
    "├─────────────────┼────────┤",
  })
  child.api.nvim_buf_set_lines(0, 5, 6, false, {})
  draw()
  eq(screen_rows(3, 5), {
    "┌─────────────┬───────┐",
    "│ Kind        │ Shown │",
    "├─────────────┼───────┤",
  })
  eq(#marks(6) > 0, true)
  eq(marks(7)[1], nil)
  -- The options: a wider glyph for links makes `[first](b.md)` the widest cell.
  setup({ links = { glyph = "a link to: " } })
  eq(screen_rows(3, 5), {
    "┌──────────────────┬───────┐",
    "│ Kind             │ Shown │",
    "├──────────────────┼───────┤",
  })
  -- The cursor: its row is text, the others keep their marks, whichever rows were drawn before.
  local header, row = marks(2), marks(5)
  child.cmd("normal! 6G")
  eq(marks(5), {})
  eq(marks(2), header)
  child.cmd("normal! 3G")
  eq(texts(2), {})
  eq(#marks(2), 1)
  eq(marks(5), row)
  child.cmd("normal! 1G")
  eq(marks(2), header)
  expect_no_errors()
end

T["cache"]["does not read and measure a table again while nothing it was measured with changes"] = function()
  open(INLINE, 1)
  child.lua([[
      local tables = require("rubric.tables")
      local read, widths = tables.read, tables.widths
      _G.calls = { read = 0, widths = 0 }
      tables.read = function(...)
        _G.calls.read = _G.calls.read + 1
        return read(...)
      end
      tables.widths = function(...)
        _G.calls.widths = _G.calls.widths + 1
        return widths(...)
      end
    ]])
  local header = marks(2)
  for _, line in ipairs({ 4, 5, 6, 1 }) do
    child.cmd("normal! " .. line .. "G")
  end
  draw()
  eq(marks(2), header)
  eq(child.lua_get("_G.calls"), { read = 0, widths = 0 })
  -- Once after a change of the text; and from the start in a buffer that is rendered anew.
  child.api.nvim_buf_set_lines(0, 5, 6, false, {})
  draw()
  draw()
  eq(child.lua_get("_G.calls"), { read = 1, widths = 1 })
  child.cmd("Rubric disable")
  child.cmd("Rubric enable")
  eq(child.lua_get("_G.calls"), { read = 2, widths = 2 })
  eq(#marks(2) > 0, true)
  expect_no_errors()
end

-- The lines of a table of 300 rows with two links far down, one in each column: each is 31 columns
-- wide as written, and narrower than the column as shown.
local function long_table()
  local lines = { "| Name | Qty |", "|---|---|" }
  for index = 3, 300 do
    lines[index] = ("| n%d | %d |"):format(index, index)
  end
  lines[258] = "| [n](https://example.com/a/page) | 0 |"
  lines[259] = "| n | [0](https://example.com/a/page) |"
  return lines
end

local WAIT_MARKS =
  "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, { %d, 0 }, { %d, -1 }, {}) > 0"

-- Open the long table with the cursor at its top.
local function open_long_table()
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.fn.writefile(long_table(), path)
  helpers.edit(child, path)
end

T["width"]["of a long table does not change with the rows the window shows"] = function()
  child.o.wrap = false
  open_long_table()
  helpers.wait(child, WAIT_MARKS:format(3, 3))
  local top = marks(3)
  eq(#top > 0, true)
  child.cmd("normal! G")
  helpers.wait(child, WAIT_MARKS:format(297, 297))
  -- Only the rows near the window are drawn.
  eq(marks(3), {})
  child.cmd("normal! gg")
  helpers.wait(child, WAIT_MARKS:format(3, 3))
  eq(marks(3), top)
  -- `n4` is padded to `Name` or `n100`, not to the link as written.
  eq(texts(3)[1], "4 text [  ]")
  expect_no_errors()
end

T["wrap"]["draws a long table that fits, wherever the window is"] = function()
  -- With the links as written the table is 69 columns wide, more than the 50 of the window.
  child.o.wrap = true
  open_long_table()
  for _, move in ipairs({ { "gg", 3 }, { "G", 297 }, { "gg", 3 } }) do
    child.cmd("normal! " .. move[1])
    helpers.wait(child, WAIT_MARKS:format(move[2], move[2]))
    eq(#marks(move[2]) > 0, true)
  end
  expect_no_errors()
end

T["cache"]["draws a table that takes too long to parse, and measures it again once it is parsed"] = function()
  child.o.wrap = false
  -- Parsing more than the rows near the window fails, as past 'redrawtime'.
  child.lua([[
    local LanguageTree = require("vim.treesitter.languagetree")
    _G.parse = LanguageTree.parse
    LanguageTree.parse = function(self, range, on_parse)
      if on_parse and type(range) == "table" and type(range[2]) == "number" and range[2] > 200 then
        return on_parse("TIMEOUT")
      end
      return _G.parse(self, range, on_parse)
    end
  ]])
  open_long_table()
  helpers.wait(child, WAIT_MARKS:format(3, 3))
  -- Row 258 counts as written.
  eq(texts(3)[1], ("4 text [%s]"):format((" "):rep(#"[n](https://example.com/a/page)" - #"n4")))
  child.lua([[require("vim.treesitter.languagetree").parse = _G.parse]])
  child.cmd("normal! 2G")
  helpers.wait(child, WAIT_MARKS:format(0, 0))
  eq(texts(3)[1], "4 text [  ]")
  expect_no_errors()
end

-- Note the rows a table is measured over from now on, `{ first, last }` (0-based, inclusive) of each
-- time, and the last row parsed.
local function note_measured()
  child.lua([[
    _G.measured, _G.parsed_to = {}, 0
    local inline = require("rubric.elements.inline")
    local render = inline.render
    inline.render = function(ctx)
      -- Only a recorder notes marks.
      if ctx.marks then
        table.insert(_G.measured, { ctx.first, ctx.last - 1 })
      end
      return render(ctx)
    end
    local LanguageTree = require("vim.treesitter.languagetree")
    local parse = LanguageTree.parse
    LanguageTree.parse = function(self, range, on_parse)
      if on_parse and type(range) == "table" and type(range[2]) == "number" then
        _G.parsed_to = math.max(_G.parsed_to, range[2])
      end
      return parse(self, range, on_parse)
    end
  ]])
end

-- What was noted since the last call.
local function take_measured()
  return child.lua([[
    local noted = { rows = _G.measured, parsed_to = _G.parsed_to }
    _G.measured, _G.parsed_to = {}, 0
    return noted
  ]])
end

-- Draw the current buffer now, and wait until it is drawn.
local function draw_and_wait()
  child.lua([[
    _G.drawn = false
    require("rubric.render").render(vim.api.nvim_get_current_buf(), function()
      return true
    end, function()
      _G.drawn = true
    end)
  ]])
  helpers.wait(child, "_G.drawn")
end

T["cache"]["measures only the rows of a long table that an edit changes"] = function()
  child.o.wrap = false
  open_long_table()
  helpers.wait(child, WAIT_MARKS:format(3, 3))
  note_measured()
  local function edit(first, last, lines)
    child.api.nvim_buf_set_lines(0, first, last, false, lines)
    draw_and_wait()
    return take_measured()
  end
  -- A row changed: the others, the links far down included, are neither measured nor parsed.
  local noted = edit(9, 10, { "| *ten* | 10 |" })
  eq(noted.rows, { { 9, 9 } })
  eq(noted.parsed_to < 200, true)
  eq(texts(3)[1], "4 text [  ]")
  -- It makes its column wider, and narrower again.
  eq(edit(9, 10, { "| *longer* | 10 |" }).rows, { { 9, 9 } })
  eq(texts(3)[1], "4 text [    ]")
  eq(edit(9, 10, { "| *ten* | 10 |" }).rows, { { 9, 9 } })
  eq(texts(3)[1], "4 text [  ]")
  -- Rows added, removed and moved.
  eq(edit(20, 20, { "| `x` | 1 |", "| y | 2 |" }).rows, { { 20, 21 } })
  eq(edit(5, 7, {}).rows, {})
  noted = edit(0, 0, { "Text", "" })
  eq(noted.rows, {})
  eq(noted.parsed_to < 200, true)
  eq(texts(5)[1], "4 text [  ]")
  -- The header.
  eq(edit(2, 3, { "| **Name** | Qty |" }).rows, { { 2, 2 } })
  -- A change of the options measures every row again.
  setup({ links = { glyph = "to: " } })
  draw_and_wait()
  eq(take_measured().rows, { { 2, 301 } })
  expect_no_errors()
end

T["cache"]["measures nothing when the window scrolls or the cursor moves in a long table"] = function()
  child.o.wrap = false
  open_long_table()
  helpers.wait(child, WAIT_MARKS:format(3, 3))
  note_measured()
  for _, move in ipairs({ "5G", "150Gzt", "151Gzt", "G", "gg" }) do
    child.cmd("normal! " .. move)
    draw_and_wait()
  end
  eq(take_measured().rows, {})
  eq(texts(3)[1], "4 text [  ]")
  expect_no_errors()
end

T["cache"]["measures the rows with links again when the link definitions change"] = function()
  child.o.wrap = false
  open_lines({ "| A | B |", "|---|---|", "| [name][ref] | x |", "| y | z |", "", "text" })
  local as_written = texts(3)
  child.api.nvim_buf_set_lines(0, 5, 6, false, { "[ref]: http://a.b" })
  draw_and_wait()
  local as_link = texts(3)
  eq(vim.deep_equal(as_link, as_written), false)
  child.api.nvim_buf_set_lines(0, 5, 6, false, { "[other]: http://a.b" })
  draw_and_wait()
  eq(texts(3), as_written)
  child.api.nvim_buf_set_lines(0, 5, 6, false, { "[ref]: http://a.b" })
  draw_and_wait()
  eq(texts(3), as_link)
  expect_no_errors()
end

T["cache"]["does not keep the size of a row with a cell that has no tree"] = function()
  child.o.wrap = false
  child.lua([[
    local tables = require("rubric.elements.tables")
    local render = tables.render
    tables.render = function(ctx)
      _G.inline_parser = ctx.inline_parser
      return render(ctx)
    end
  ]])
  open_lines({ "| A | B |", "|---|---|", "| [n](http://a.b/c) | x |", "| *y* | z |", "", "text" })
  local drawn = texts(3)
  -- As after a parse that threw before it got to the link.
  child.lua([[
    for index, region in pairs(_G.inline_parser:included_regions()) do
      if region[1][1] == 2 and region[1][2] == 2 then
        _G.inline_parser:trees()[index] = nil
      end
    end
    require("rubric.elements.tables").forget(vim.api.nvim_get_current_buf())
  ]])
  draw_and_wait()
  -- The link is measured as written, until it has a tree.
  eq(vim.deep_equal(texts(3), drawn), false)
  child.lua("_G.inline_parser:invalidate(true)")
  child.api.nvim_buf_set_lines(0, 5, 6, false, { "other" })
  draw_and_wait()
  eq(texts(3), drawn)
  expect_no_errors()
end

T["cache"]["does not keep the size of a row measured after a parse that threw"] = function()
  child.o.wrap = false
  child.lua([[
    local tables = require("rubric.elements.tables")
    local render = tables.render
    tables.render = function(ctx)
      _G.inline_parser = ctx.inline_parser
      return render(ctx)
    end
  ]])
  open_lines({ "| A | B |", "|---|---|", "| x*y*zzzzzzzzzz | c |", "| w | z |", "", "text" })
  -- The cell keeps the tree of its old text while the parse of the new one throws.
  child.lua([[
    local parser = _G.inline_parser
    local parse_regions = parser._parse_regions
    parser._parse_regions = function()
      _G.thrown = (_G.thrown or 0) + 1
      error("no parse")
    end
    _G.repair = function()
      parser._parse_regions = parse_regions
    end
  ]])
  child.api.nvim_buf_set_lines(0, 2, 3, false, { "| [n](http://abc.de) | c |" })
  draw_and_wait()
  eq(child.lua_get("_G.thrown > 0"), true)
  child.lua("_G.repair()")
  child.api.nvim_buf_set_lines(0, 5, 6, false, { "other" })
  draw_and_wait()
  -- The column is as wide as `↗ n`.
  eq(screen_rows(2, 4), { "├─────┼───┤", "│ ↗ n │ c │", "│ w   │ z │" })
  expect_no_errors()
end

T["wrap"]["does not count 'showbreak' in a row wider than the window it was measured in"] = function()
  setup({ scroll = { enabled = false } })
  child.o.columns = 60
  child.o.showbreak = ">>>>>>>>"
  open_lines({ "| a | b |", "|---|---|", "| [link](http://" .. ("x"):rep(80) .. ") | c |", "", "text" })
  eq(table_marks(), 0)
  child.o.columns = 107
  draw_and_wait()
  eq(table_marks() > 0, true)
  expect_no_errors()
end

T["cache"]["draws after any edit what it draws from the start"] = function()
  child.o.wrap = false
  child.o.columns = 80
  setup({ quotes = { glyph = "▌ ", repeat_linebreak = false }, bullets = { glyphs = { "*", "🔹" } } })
  open_lines({ "text" })
  local result = child.lua([[
    local render = require("rubric.render")
    local tables = require("rubric.elements.tables")
    local buf = vim.api.nvim_get_current_buf()
    -- Only the draws asked for below: the one rubric starts itself after an edit would take the
    -- place of one that still parses, which then never reports that it is done.
    require("rubric.attach").DEBOUNCE_MS = 3600000
    -- The Park-Miller generator: the same edits on every Neovim.
    local seed = 50
    local function random(n)
      seed = seed * 16807 % 2147483647
      return seed % n + 1
    end
    local LINES = {
      "| a | b |", "|---|---|", "|:-:|--:|", "| *it* | `code` |", "| [l](u) | 漢字 |", "| [x][r] | [r] |",
      "a | b", "| a |", "| a | b | c |", "| a\\|b |  |", "|  x|y  |", "| a	b | c |", "|	a | b |",
      "- | a | b |", "  | a | b |", "  |---|---|", "  | **b** | c |", "- - | a | b |", "    | a | b |", "    |---|---|",
      "> | a | b |", "> |---|---|", "> | [x][r] | d |", "> - | a | b |", ">   |---|---|", ">   | e | f |",
      "- [x] | a | b |", "- [-] | a | b |", "", "", "text", "# H", "[r]: http://a.b", "[R x]: http://a.b", "|  |  |",
      "| - | - |", "| *a* ||", "|| b |", "  | - | - |", "> |  |  |",
    }
    local STARTS = {
      { "| a | b |", "|---|---|", "| *c* | [x][r] |" },
      { "> | a | b |", "> |---|---|", "> | [x][r] | d |" },
      { "- | a | b |", "  |---|---|", "  | **b** | c |" },
      { "- x", "  - | a | b |", "    |---|---|", "    | a | b |" },
      { "", "[r]: http://a.b", "" },
    }
    local function drawn_marks()
      local done = false
      render.render(buf, function() return true end, function() done = true end)
      if not vim.wait(5000, function() return done end, 1) then
        error("not drawn")
      end
      return vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, { details = true })
    end
    -- The ids of the marks differ from one draw to the next.
    local function plain(marks)
      return vim.tbl_map(function(mark)
        return { mark[2], mark[3], mark[4] }
      end, marks)
    end
    local with_borders = 0
    for step = 1, 600 do
      local count = vim.api.nvim_buf_line_count(buf)
      local at = random(count) - 1
      local kind = random(6)
      if count > 60 then
        vim.api.nvim_buf_set_lines(buf, at, math.min(at + 20, count), false, {})
      elseif kind == 1 then
        vim.api.nvim_buf_set_lines(buf, at, at + 1, false, {})
      elseif kind == 2 then
        local start = vim.list_extend({ "" }, STARTS[random(#STARTS)])
        vim.api.nvim_buf_set_lines(buf, at, at, false, start)
      elseif kind == 3 then
        vim.api.nvim_buf_set_lines(buf, at, at, false, { LINES[random(#LINES)] })
      else
        vim.api.nvim_buf_set_lines(buf, at, at + 1, false, { LINES[random(#LINES)] })
      end
      local after_edit = plain(drawn_marks())
      for _, mark in ipairs(after_edit) do
        with_borders = with_borders + (mark[3].virt_lines and 1 or 0)
      end
      -- Not at every step: what is kept lives on for some edits.
      if step % 4 == 0 then
        tables.forget(buf)
        if not vim.deep_equal(after_edit, plain(drawn_marks())) then
          return { step = step, lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false) }
        end
      end
    end
    return { step = "all", borders = with_borders > 500 }
  ]])
  eq(result, { step = "all", borders = true })
  expect_no_errors()
end

T["distant windows"] = MiniTest.new_set()

-- Open `lines` in two windows, the current one at the end and the other one at the top, and draw them
-- with nothing parsed or measured before. Returns the row ranges of the windows, and those of the
-- parses of inline elements asked for. A parse of more than `limit` rows at once fails, as past
-- 'redrawtime'.
local function draw_distant_windows(lines, limit)
  child.o.wrap = false
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.fn.writefile(lines, path)
  helpers.edit(child, path)
  child.cmd("split")
  child.cmd("normal! G")
  child.cmd("Rubric disable")
  child.lua(
    [[
      local limit = ...
      require("rubric.render").forget(vim.api.nvim_get_current_buf())
      local LanguageTree = require("vim.treesitter.languagetree")
      local parse = LanguageTree.parse
      _G.asked = {}
      LanguageTree.parse = function(self, range, on_parse)
        local ranges = on_parse and range and (type(range[1]) == "table" and range or { range }) or {}
        vim.list_extend(_G.asked, ranges)
        for _, rows in ipairs(ranges) do
          if rows[2] - rows[1] > limit then
            return on_parse("TIMEOUT")
          end
        end
        return parse(self, range, on_parse)
      end
    ]],
    { limit or math.huge }
  )
  -- Only the render below draws.
  child.o.eventignore = "all"
  draw_and_wait()
  return child.lua_get([[require("rubric.render").ranges(vim.api.nvim_get_current_buf())]]), child.lua_get("_G.asked")
end

-- `count` lines of text, each a paragraph's.
local function text_lines(count)
  local lines = {}
  for index = 1, count do
    lines[index] = index % 2 == 1 and "some **bold** text" or ""
  end
  return lines
end

-- Text, and a table on the rows 400 to 699 that reaches out of a window at its end. The link of row 419,
-- out of that window, is 31 columns wide as written and one as shown. Row 689 has one letter.
local function text_and_table()
  local rows = { "| Name | Qty |", "|---|---|" }
  for index = 3, 300 do
    rows[index] = ("| n%d | %d |"):format(index, index)
  end
  rows[20] = "| [n](https://example.com/a/page) | 0 |"
  rows[290] = "| n | 1 |"
  return vim.list_extend(text_lines(400), rows)
end

T["distant windows"]["have a long table that reaches out of one of them measured whole"] = function()
  local windows, asked = draw_distant_windows(text_and_table())
  eq(#windows, 2)
  eq(windows[2][1] > 400, true)
  eq(asked, { windows[1], { 400, 700 } })
  -- `n` is padded to `Name`, not to the link as written.
  eq(texts(689)[1], "3 text [   ]")
  eq(#marks(0) > 0, true)
  expect_no_errors()
end

T["distant windows"]["have a long table that joins them parsed once"] = function()
  local windows, asked = draw_distant_windows(long_table())
  eq(#windows, 2)
  eq(asked, { { 0, 300 } })
  eq(texts(3)[1], "4 text [  ]")
  expect_no_errors()
end

T["distant windows"]["are drawn when a table that reaches out of one takes too long to parse"] = function()
  local windows, asked = draw_distant_windows(text_and_table(), 250)
  eq(#windows, 2)
  eq(vim.list_contains(vim.tbl_map(vim.inspect, asked), vim.inspect({ 400, 700 })), true)
  eq({ asked[#asked - 1], asked[#asked] }, windows)
  eq(#marks(0) > 0, true)
  -- The link counts as written.
  eq(texts(689)[1], ("3 text [%s]"):format((" "):rep(#"[n](https://example.com/a/page)" - 1)))
  expect_no_errors()
end

T["distant windows"]["are drawn when one takes too long to parse after a table of the other one"] = function()
  -- The first parse of inline elements that reaches the last row stops past 'redrawtime', once, in the
  -- draw of draw_distant_windows().
  child.o.redrawtime = 500
  child.lua([[
    local LanguageTree = require("vim.treesitter.languagetree")
    local parse_regions = LanguageTree._parse_regions
    LanguageTree._parse_regions = function(self, range, state)
      local last = type(range) == "table" and (type(range[1]) == "table" and range[#range] or range)
      if vim.o.eventignore == "all" and self:lang() == "markdown_inline" and last and last[2] == 700 then
        LanguageTree._parse_regions = parse_regions
        _G.stopped = true
        vim.uv.sleep(vim.o.redrawtime + 100)
        coroutine.yield(self:trees(), false)
      end
      return parse_regions(self, range, state)
    end
  ]])
  local windows = draw_distant_windows(vim.list_extend(long_table(), text_lines(400)))
  eq(#windows, 2)
  eq(child.lua_get("_G.stopped"), true)
  eq(#marks(3) > 0, true)
  eq(#marks(690) > 0, true)
  expect_no_errors()
end

T["distant windows"]["are drawn from trees of their own text when a table's parse stops in a cell"] = function()
  -- A table on the rows 400 to 699: its first cell, out of the window at the end, is long.
  local rows = { "| " .. ("*a* `b` "):rep(200) .. " | b |", "|---|---|" }
  for index = 3, 300 do
    rows[index] = "| xx **bold** | 1 |"
  end
  -- The first parse of that cell is suspended in it, past 'redrawtime', once, in the draw of
  -- draw_distant_windows().
  child.o.redrawtime = 500
  child.lua([[
    local LanguageTree = require("vim.treesitter.languagetree")
    local parse_regions = LanguageTree._parse_regions
    LanguageTree._parse_regions = function(self, range, state)
      local last = type(range) == "table" and (type(range[1]) == "table" and range[#range] or range)
      if vim.o.eventignore == "all" and self:lang() == "markdown_inline" and last and last[2] == 700 then
        LanguageTree._parse_regions = parse_regions
        -- The text before the table is parsed: the cell is next.
        state.timeout = nil
        parse_regions(self, { 0, 400 }, state)
        vim.uv.sleep(vim.o.redrawtime + 100)
        -- 1 us: Neovim 0.11 counts in ms, 0.12 in ns.
        state.timeout = vim.fn.has("nvim-0.12") == 1 and 1000 or 0.001
        _G.stopped = true
      end
      return parse_regions(self, range, state)
    end
    -- The rows the trees of the last drawn range start on: that of the window at the end.
    local inline = require("rubric.elements.inline")
    local render = inline.render
    inline.render = function(ctx)
      if not ctx.marks then
        _G.tree_rows = vim.tbl_map(function(root)
          return (root:start())
        end, ctx.inline)
      end
      return render(ctx)
    end
  ]])
  local windows = draw_distant_windows(vim.list_extend(text_lines(400), rows))
  eq(#windows, 2)
  eq(child.lua_get("_G.stopped"), true)
  local tree_rows = child.lua_get("_G.tree_rows")
  eq(#tree_rows > 0, true)
  eq(math.min(unpack(tree_rows)) >= windows[2][1], true)
  for row = windows[2][1], 698 do
    eq(vim.list_contains(marks(row), "5-13 RubricBold"), true)
  end
  expect_no_errors()
end

T["options"]["parse only the rows near the window with tables off"] = function()
  child.lua([[
    local LanguageTree = require("vim.treesitter.languagetree")
    local parse = LanguageTree.parse
    _G.last = 0
    LanguageTree.parse = function(self, range, on_parse)
      if on_parse and type(range) == "table" and type(range[2]) == "number" then
        _G.last = math.max(_G.last, range[2])
      end
      return parse(self, range, on_parse)
    end
  ]])
  setup({ tables = { enabled = false } })
  open_long_table()
  helpers.wait(child, "_G.last > 0")
  eq(child.lua_get("_G.last") < 200, true)
  setup({ tables = { enabled = true } })
  helpers.wait(child, "_G.last >= 300")
  expect_no_errors()
end

T["options"]["parse only the rows near the window while a border character is not one screen column wide"] = function()
  note_measured()
  child.o.ambiwidth = "double"
  open_long_table()
  helpers.wait(child, "_G.parsed_to > 0")
  eq(child.lua_get("_G.parsed_to") < 200, true)
  -- The whole table once its border fits.
  child.o.ambiwidth = "single"
  child.cmd("normal! j")
  helpers.wait(child, "_G.parsed_to >= 300")
  expect_no_errors()
end

T["special buffers"]["have only the rows near the window parsed while they keep Neovim's conceals"] = function()
  note_measured()
  child.lua(
    [[
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, ...)
      vim.api.nvim_open_win(buf, true, { relative = "editor", row = 0, col = 0, width = 40, height = 8 })
      vim.bo[buf].filetype = "markdown"
    ]],
    { long_table() }
  )
  helpers.wait(child, "_G.parsed_to > 0")
  eq(child.lua_get("_G.parsed_to") < 200, true)
  -- The whole table once tables are drawn in it.
  child.cmd("Rubric enable")
  helpers.wait(child, "_G.parsed_to >= 300")
  expect_no_errors()
end

T["unread rows"] = MiniTest.new_set()

-- The number of border lines above and below tables: two for each table drawn.
local function border_lines()
  local count = 0
  for _, mark in ipairs(all_marks()) do
    count = count + (mark:find("virt_lines =", 1, true) and 1 or 0)
  end
  return count
end

T["unread rows"]["of empty cells are drawn, and all that follows them"] = function()
  -- Tree-sitter ends the table before the first body row, and reads the rest of the buffer, the
  -- heading included, as an error.
  local rows = { "| a | b |", "|---|---|", "| 1 | 2 |", "|   |   |", "| *it* | 4 |" }
  open_lines(vim.list_extend(vim.deepcopy(rows), { "", "# Title" }))
  eq(screen_rows(1, 8), {
    "│ a  │ b │",
    "├────┼───┤",
    "│ 1  │ 2 │",
    "│    │   │",
    "│ it │ 4 │",
    "└────┴───┘",
    "",
    "◉ Title",
  })
  for _, prefixes in ipairs({ { "> ", "> " }, { "- ", "  " } }) do
    local nested = {}
    for index, row in ipairs(rows) do
      nested[index] = prefixes[index == 1 and 1 or 2] .. row
    end
    open_lines(nested)
    eq(helpers.mark_rows(child), { 0, 1, 2, 3, 4 })
    eq({ border_lines(), table.concat(marks(4), "\n"):find("below ", 1, true) ~= nil }, { 2, true })
  end
  -- However the empty cells are written, and as the last row.
  open_lines({ "| a | b |", "|---|---|", "| 1 | 2 |", "||", "|", "| | |" })
  eq(screen_rows(4, 7), { "│   │   │", "│   │   │", "│   │   │", "└───┴───┘" })
  expect_no_errors()
end

T["unread rows"]["of dashes are drawn as rows of one table"] = function()
  -- Tree-sitter reads `| - | - |` as the delimiter row of a second table, whose header is the
  -- row before it.
  open_lines({ "| a | b |", "|---|---|", "| 1 | 2 |", "| - | - |", "| *3* | 4 |", "|---|:-:|" })
  eq(screen_rows(1, 7), {
    "│ a   │ b   │",
    "├─────┼─────┤",
    "│ 1   │ 2   │",
    "│ -   │ -   │",
    "│ 3   │ 4   │",
    "│ --- │ :-: │",
    "└─────┴─────┘",
  })
  open_lines({ "> | a | b |", "> |---|---|", "> | 1 | 2 |", "> | - | - |", "> | 3 | 4 |" })
  eq(border_lines(), 2)
  -- Two tables with a line between them are two tables.
  open_lines({ "| a | b |", "|---|---|", "| 1 | 2 |", "", "| 1 | 2 |", "| - | - |", "| 3 | 4 |" })
  eq({ helpers.mark_rows(child), border_lines() }, { { 0, 1, 2, 4, 5, 6 }, 4 })
  -- So are tables on consecutive rows of two list items, and of a quote and the text after it.
  open_lines({ "- | a | b |", "  | - | - |", "  | 1 | 2 |", "- | c | d |", "  | - | - |", "  | 3 | 4 |" })
  eq({ helpers.mark_rows(child), border_lines() }, { { 0, 1, 2, 3, 4, 5 }, 4 })
  open_lines({ "> | a | b |", "> | - | - |", "> | 1 | 2 |", "| c | d |", "| - | - |", "| 3 | 4 |" })
  eq({ helpers.mark_rows(child), border_lines() }, { { 0, 1, 2, 3, 4, 5 }, 4 })
  expect_no_errors()
end

T["unread rows"]["with an empty cell without a space are drawn"] = function()
  open_lines({ "|| b |", "|---|---|", "| *c* ||", "|| *d* |", "| e || `f` |", "| x\\|| y |" })
  eq(screen_rows(1, 7), {
    "│     │ b │   │",
    "├─────┼───┼───┤",
    "│ c   │   │   │",
    "│     │ d │   │",
    "│ e   │   │ f │",
    "│ x\\| │ y │   │",
    "└─────┴───┴───┘",
  })
  open_lines({ "| a ||", "|---|---|", "| 1 | 2 |" })
  eq(
    screen_rows(1, 4),
    { "│ a │   │", "├───┼───┤", "│ 1 │ 2 │", "└───┴───┘" }
  )
  expect_no_errors()
end

T["unread rows"]["far below the window do not keep the table from being drawn"] = function()
  local rows = { "Text", "", "| a | b |", "|---|---|" }
  for index = 1, 400 do
    rows[#rows + 1] = ("| r%d | %d |"):format(index, index)
  end
  open_lines(vim.list_extend(rows, { "|   |   |", "| x | y |" }))
  child.cmd("normal! gg")
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, { 2, 0 }, { 2, -1 }, {}) > 0"
  )
  eq(screen_rows(3, 5), {
    "┌──────┬─────┐",
    "│ a    │ b   │",
    "├──────┼─────┤",
  })
  child.cmd("normal! G")
  helpers.wait(
    child,
    "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, { 405, 0 }, { 405, -1 }, {}) > 0"
  )
  eq(border_lines(), 1)
  expect_no_errors()
end

T["unread rows"]["are read in nested blocks, and around rows with one pipe or none"] = function()
  for _, lines in ipairs({
    { "- - | a | b |", "    |---|---|", "    | 1 | 2 |", "    | - | - |", "    | 3 ||" },
    { "- > | a | b |", "  > |---|---|", "  > | 1 | 2 |", "  > | - | - |", "  > |   |   |" },
    { "a |", "|---|", "| 1 |", "| - |", "| 2 |" },
    { "| a | b |", "|---|---|", "| 1 | 2 |", "foo", "| - | - |", "| 3 ||" },
  }) do
    open_lines(lines)
    local rows = {}
    for row = 0, #lines - 1 do
      rows[#rows + 1] = row
    end
    eq({ lines[1], helpers.mark_rows(child), border_lines() }, { lines[1], rows, 2 })
  end
  expect_no_errors()
end

T["unread rows"]["far above the window do not change what is drawn there"] = function()
  local rows = { "| a | b |", "|---|---|", "| 1 | 2 |", "| | |", "| c | d |", "" }
  vim.list_extend(rows, { "```", "| x | y |", "|---|---|", "| 1 | 2 |", "```" })
  for index = 1, 200 do
    vim.list_extend(rows, { "", "# Title " .. index })
  end
  open_lines(vim.list_extend(rows, { "", "see [foo][bar]", "", "[bar]: http://a.b" }))
  child.cmd("normal! gg")
  child.cmd("redraw")
  draw_and_wait()
  child.cmd("normal! G")
  child.cmd("redraw")
  draw_and_wait()
  local screen = helpers.screen_text(child)
  eq({ screen:find("◉ Title 200", 1, true) ~= nil, screen:find("[bar]\n", 1, true) }, { true, nil })
  eq(#helpers.marks_on(child, #rows - 3) > 0, true)
  expect_no_errors()
end

T["unread rows"]["are measured once, and follow an edit made while they are parsed"] = function()
  local rows = { "| a | b |", "|---|---|" }
  for index = 1, 400 do
    rows[#rows + 1] = ("| *r%d* | %d |"):format(index, index)
  end
  rows[#rows + 1] = "|   |   |"
  open_lines(vim.list_extend(rows, { "", "# Title" }))
  local result = child.lua([[
    local render, tables = require("rubric.render"), require("rubric.tables")
    local buf = vim.api.nvim_get_current_buf()
    local function draw(meanwhile)
      local done = false
      render.render(buf, function() return true end, function() done = true end)
      if meanwhile then
        meanwhile()
      end
      if not vim.wait(5000, function() return done end, 1) then
        error("not drawn")
      end
    end
    local function drawn()
      return vim.tbl_map(function(mark)
        return { mark[2], mark[3], mark[4] }
      end, vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, { details = true }))
    end
    draw()
    -- The same text again: nothing is read anew.
    local reads, fill_rows = 0, tables.fill_rows
    tables.fill_rows = function(...)
      reads = reads + 1
      return fill_rows(...)
    end
    draw()
    local again = reads
    draw(function()
      vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "Text", "" })
    end)
    local meanwhile = drawn()
    draw()
    return { again = again, same = #meanwhile > 0 and vim.deep_equal(meanwhile, drawn()) }
  ]])
  eq(result, { again = 0, same = true })
  expect_no_errors()
end

T["options"]["draw tables whatever else the border option holds"] = function()
  -- An unknown option is warned of, and kept in the options: it is no border character.
  local warning = { { msg = "[rubric] unknown option(s): tables.border.style", level = vim.log.levels.WARN } }
  setup({ tables = { border = { style = "rounded" } } })
  eq(helpers.notifications(child), warning)
  open(INLINE, 1)
  eq(screen_rows(3, 5), {
    "┌─────────────┬────────┐",
    "│ Kind        │ Shown  │",
    "├─────────────┼────────┤",
  })
  -- One that is no string.
  setup({ tables = { border = { corners = { "+" } } } })
  eq(#marks(2) > 0, true)
  eq(#helpers.notifications(child), 2)
  eq(child.v.errmsg, "")
end

T["wrap"]["decides again when the text of the window gets narrower or wider without a resize"] = function()
  setup({ scroll = { enabled = false } })
  -- 39 columns as drawn, in a window of 40.
  local count = "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {})"
  child.o.columns = 40
  open_lines({ "| Column one | Column two | Column 3 |", "|---|---|---|", "| some longer | more text | and more |" })
  eq(helpers.mark_rows(child), { 0, 1, 2 })
  -- The line numbers take 4 columns of the window.
  child.cmd("set number")
  child.cmd("redraw")
  helpers.wait(child, count .. " == 0")
  child.cmd("set nonumber")
  child.cmd("redraw")
  helpers.wait(child, count .. " > 0")
  eq(helpers.mark_rows(child), { 0, 1, 2 })
  child.cmd("set signcolumn=yes")
  child.cmd("redraw")
  helpers.wait(child, count .. " == 0")
  expect_no_errors()
end

T["wrap"]["leaves one column for the end of the line that 'list' shows"] = function()
  setup({ scroll = { enabled = false } })
  -- 39 columns as drawn, in a window of 39: with the character of 'listchars' for the end of a
  -- line after it, a row would take a second screen line.
  local count = "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, 0, -1, {})"
  child.o.columns = 39
  open_lines({ "| Column one | Column two | Column 3 |", "|---|---|---|", "| some longer | more text | and more |" })
  eq(helpers.mark_rows(child), { 0, 1, 2 })
  child.cmd("set list listchars=tab:>-,eol:$")
  child.cmd("redraw")
  helpers.wait(child, count .. " == 0")
  -- Without an `eol` the line ends where its text does.
  child.cmd("set listchars=tab:>-,trail:.")
  child.cmd("redraw")
  helpers.wait(child, count .. " > 0")
  child.o.columns = 40
  child.cmd("set listchars=eol:$")
  child.cmd("redraw")
  helpers.wait(child, count .. " > 0")
  eq(screen_rows(1, 5), {
    "│ Column one  │ Column two │ Column 3 │$",
    "├─────────────┼────────────┼──────────┤$",
    "│ some longer │ more text  │ and more │$",
    "└─────────────┴────────────┴──────────┘",
    "$",
  })
  expect_no_errors()
end

T["nesting"]["draws the borders where the rows start, however wide the bar of a quote is"] = function()
  -- The bar is two columns wide and stands for the one of `>`: the rows start a column further
  -- right than their text does.
  setup({ quotes = { glyph = "▌ ", repeat_linebreak = false } })
  open_lines({ "Quoted:", "", "> | Name | Qty |", "> |---|---|", "> | pear | 3 |" })
  eq(screen_rows(3, 7), {
    "   ┌──────┬─────┐",
    "▌  │ Name │ Qty │",
    "▌  ├──────┼─────┤",
    "▌  │ pear │ 3   │",
    "   └──────┴─────┘",
  })
  expect_no_errors()
end

T["nesting"]["leaves a table as text when a bullet moves its first row out of line"] = function()
  -- The bullet is two columns wide in place of the one of `-`: the header starts a column
  -- further right than the rows under it.
  setup({ bullets = { glyphs = { "🔹" } } })
  open_lines({ "- | a | b |", "  |---|---|", "  | c | d |" })
  eq(table_marks(), 0)
  -- A bullet as wide as its mark leaves the rows in line.
  setup({ bullets = { glyphs = { "*" } } })
  eq(table_marks() > 0, true)
  eq(
    screen_rows(1, 4),
    { "* │ a │ b │", "  ├───┼───┤", "  │ c │ d │", "  └───┴───┘" }
  )
  expect_no_errors()
end

T["model"] = MiniTest.new_set()

-- The tables of the current buffer that have a row between `first` and `last` (exclusive,
-- default: all), as rubric.tables reads them.
local function read_tables(first, last)
  return child.lua(
    [[
      local first, last = ...
      local parser = vim.treesitter.get_parser(0, "markdown")
      parser:parse(true)
      local root = parser:trees()[1]:root()
      return require("rubric.tables").find(root, 0, first or 0, last or vim.api.nvim_buf_line_count(0))
    ]],
    { first, last }
  )
end

T["model"]["reads the rows, cells and alignment of a table"] = function()
  open_lines({ "text", "", "| Name |Qty|  Price  |", "|:--|:-:|--:|", "| a \\| b |  | 1 |" })
  local tables = read_tables()
  eq(#tables, 1)
  local tbl = tables[1]
  eq({ tbl.first, tbl.last, tbl.columns, tbl.broken }, { 2, 4, 3, false })
  eq(tbl.aligns, { "left", "center", "right" })
  eq(
    vim.tbl_map(function(row)
      return { row.row, row.kind, row.col, row.end_col, row.leading, row.trailing }
    end, tbl.rows),
    {
      { 2, "header", 0, 22, true, true },
      { 3, "delimiter", 0, 13, true, true },
      { 4, "row", 0, 17, true, true },
    }
  )
  eq(tbl.rows[1].pipes, { 0, 7, 11, 21 })
  -- A cell: the columns between its separators, and its content without the whitespace.
  eq(tbl.rows[1].cells, {
    { from = 1, to = 7, col = 2, end_col = 6, text = "Name" },
    { from = 8, to = 11, col = 8, end_col = 11, text = "Qty" },
    { from = 12, to = 21, col = 14, end_col = 19, text = "Price" },
  })
  -- An escaped pipe is no separator; an empty cell has no content.
  eq(tbl.rows[3].pipes, { 0, 9, 12, 16 })
  eq(tbl.rows[3].cells, {
    { from = 1, to = 9, col = 2, end_col = 8, text = "a \\| b" },
    { from = 10, to = 12, col = 10, end_col = 10, text = "" },
    { from = 13, to = 16, col = 14, end_col = 15, text = "1" },
  })
end

T["model"]["reads rows without pipes at their ends, and rows of other lengths"] = function()
  open_lines({ "text", "", "Left | Right", "-----|-----:", "a | b | c", "| d |" })
  local tbl = read_tables()[1]
  eq({ tbl.columns, tbl.broken }, { 3, false })
  -- A column the delimiter row lacks has no alignment.
  eq(tbl.aligns, { "none", "right", "none" })
  eq({ tbl.rows[1].leading, tbl.rows[1].trailing, tbl.rows[1].pipes }, { false, false, { 5 } })
  eq(tbl.rows[1].cells, {
    { from = 0, to = 5, col = 0, end_col = 4, text = "Left" },
    { from = 6, to = 12, col = 7, end_col = 12, text = "Right" },
  })
  eq(#tbl.rows[3].cells, 3)
  eq(tbl.rows[4].cells, { { from = 1, to = 4, col = 2, end_col = 3, text = "d" } })
end

T["model"]["measures the columns by the text of their cells, or by a given measure"] = function()
  open_lines({ "text", "", "| A | B |", "|----------|---|", "| [link](a.md) | 漢字 |", "| | 🎉 |" })
  local widths = child.lua([[
      local parser = vim.treesitter.get_parser(0, "markdown")
      parser:parse(true)
      local tables = require("rubric.tables")
      local tbl = tables.find(parser:trees()[1]:root(), 0, 0, 6)[1]
      return {
        text = tables.widths(tbl),
        measured = tables.widths(tbl, function(row, cell)
          return row.kind == "header" and 7 or #cell.text
        end),
      }
    ]])
  -- The text as written, wide characters as two columns; the delimiter row does not count.
  eq(widths.text, { 12, 4 })
  eq(widths.measured, { 12, 7 })
  -- A column of empty cells is one column wide.
  open_lines({ "text", "", "| | B |", "|---|---|", "| | c |" })
  eq(
    child.lua([[
      local parser = vim.treesitter.get_parser(0, "markdown")
      parser:parse(true)
      local tables = require("rubric.tables")
      return tables.widths(tables.find(parser:trees()[1]:root(), 0, 0, 5)[1])
    ]]),
    { 1, 1 }
  )
end

T["model"]["finds the tables that have a row in a range, and marks a broken one"] = function()
  open_lines({ "| a |", "|---|", "| b |", "", "text", "", "| c |", "|---|", "", "| e || f |", "|---|---|---|", "| g |" })
  eq(#read_tables(), 3)
  local function firsts(first, last)
    return vim.tbl_map(function(tbl)
      return tbl.first
    end, read_tables(first, last))
  end
  eq(firsts(0, 1), { 0 })
  eq(firsts(2, 7), { 0, 6 })
  -- The row after a table is not the table's, though its node ends there.
  eq(firsts(3, 6), {})
  eq(firsts(8, 9), {})
  local broken = read_tables(9, 12)
  eq(#broken, 1)
  eq(broken[1].broken, true)
end

T["a recorder notes the marks an element asks for and places none"] = function()
  open(INLINE, 1)
  local before = all_marks()
  local recorded = child.lua([[
      local captured
      local tables = require("rubric.elements.tables")
      local original = tables.render
      tables.render = function(ctx)
        -- A recorder has its own rows and no revealed row, whatever the context's.
        local recorder = ctx:recorder(5, 6)
        require("rubric.elements.inline").render(recorder)
        captured = { reveal = tostring(recorder.reveal), first = recorder.first, last = recorder.last, marks = {} }
        for _, mark in ipairs(recorder.marks) do
          local opts = mark.opts
          local what = opts.conceal and "conceal" or opts.hl_group or opts.virt_text[1][1]
          captured.marks[#captured.marks + 1] = ("%d:%d-%s %s"):format(mark.row, mark.col, opts.end_col or "", what)
        end
        original(ctx)
      end
      local function draw(line)
        vim.api.nvim_win_set_cursor(0, { line, 0 })
        require("rubric.render").render(vim.api.nvim_get_current_buf(), function()
          return true
        end)
      end
      draw(6)
      tables.render = original
      draw(1)
      return captured
    ]])
  eq({ recorded.first, recorded.last, recorded.reveal }, { 5, 6, "nil" })
  -- `| [link](a.md) | a \| b |`, drawn with the cursor on it: its link is noted all the same.
  eq(recorded.marks, { "5:2-3 conceal", "5:2- ↗ ", "5:3-7 RubricLink", "5:7-14 conceal" })
  eq(all_marks(), before)
end

return T
