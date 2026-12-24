---@brief Tables. A pipe table shows as a drawn one: a border around it and between its columns,
--- the delimiter row as the line under the header, and every cell padded to its column's width
--- and aligned as the delimiter row says. A column is as wide as its widest cell as it is shown:
--- markup the inline elements hide is not counted, the glyphs they add are. The cursor line shows
--- its original text. A table that would not fit a window that wraps its lines is left as text.
--- The model of a table is lua/rubric/tables.lua. A table is read and measured once, and again
--- when its buffer's text, the options or the parsed part of its cells change; a draw lays out
--- only the rows in range.

local M = {}

---One row as it will be drawn: its marks, and the screen columns they add to its line.
---@class rubric.elements.tables.Layout
---@field row integer
---@field marks { [1]: integer, [2]: vim.api.keyset.set_extmark }[] column and options, in placing order
---@field added integer screen columns of the inline virtual text of the marks

---What the other elements show on one row, as a recorder noted it.
---@class rubric.elements.tables.Shown
---@field hidden { col: integer, end_col: integer, char: string }[] concealed ranges, each with what shows in its place
---@field glyphs { col: integer, width: integer }[] inline virtual text
---@field added integer screen columns of all the glyphs

-- The elements that draw on the rows of a table: the bullet of a list item and the bars of a
-- quote before it, the inline elements in its cells.
local ON_ROWS = { "rubric.elements.lists", "rubric.elements.quotes", "rubric.elements.inline" }

---What the other elements would show on the rows a recorder is for, by row, were none of them
---the cursor's. Cells without an inline tree (see signature_of()) have nothing.
---@param recorder rubric.render.Recorder
---@return table<integer, rubric.elements.tables.Shown>
local function shown_on(recorder)
  for _, name in ipairs(ON_ROWS) do
    require(name).render(recorder)
  end
  ---@type table<integer, rubric.elements.tables.Shown>
  local shown = {}
  for _, mark in ipairs(recorder.marks) do
    local on_row = shown[mark.row]
    if not on_row then
      on_row = { hidden = {}, glyphs = {}, added = 0 }
      shown[mark.row] = on_row
    end
    local opts = mark.opts
    if opts.conceal and opts.end_col then
      on_row.hidden[#on_row.hidden + 1] = { col = mark.col, end_col = opts.end_col, char = opts.conceal }
    elseif opts.virt_text and opts.virt_text_pos == "inline" then
      local width = 0
      for _, chunk in ipairs(opts.virt_text) do
        width = width + vim.fn.strdisplaywidth(chunk[1])
      end
      on_row.glyphs[#on_row.glyphs + 1] = { col = mark.col, width = width }
      on_row.added = on_row.added + width
    end
  end
  return shown
end

---The screen columns `cell` takes as it is shown: its text without what is hidden, with the
---glyphs added to it.
---@param line string the text of the cell's row
---@param cell rubric.tables.Cell
---@param shown rubric.elements.tables.Shown|nil what the inline elements show on the row
---@return integer
local function displayed_width(line, cell, shown)
  if not shown or cell.col == cell.end_col then
    return require("rubric.util").display_width(cell.text)
  end
  local width = 0
  ---@type table<integer, boolean> by byte column
  local hidden = {}
  for _, range in ipairs(shown.hidden) do
    local from, to = math.max(range.col, cell.col), math.min(range.end_col, cell.end_col)
    if to > from then
      for col = from, to - 1 do
        hidden[col] = true
      end
      width = width + vim.fn.strdisplaywidth(range.char)
    end
  end
  local visible = {}
  local from = cell.col
  for col = cell.col, cell.end_col do
    if col == cell.end_col or hidden[col] then
      if col > from then
        visible[#visible + 1] = line:sub(from + 1, col)
      end
      from = col + 1
    end
  end
  width = width + require("rubric.util").display_width(table.concat(visible))
  for _, glyph in ipairs(shown.glyphs) do
    if glyph.col >= cell.col and glyph.col < cell.end_col then
      width = width + glyph.width
    end
  end
  return width
end

---A horizontal line of the table: the top or bottom border, or the line under the header.
---@param widths integer[]
---@param left string
---@param fill string
---@param mid string
---@param right string
---@return string
local function horizontal(widths, left, fill, mid, right)
  local parts = {}
  for column, width in ipairs(widths) do
    parts[column] = fill:rep(width + 2)
  end
  return left .. table.concat(parts, mid) .. right
end

---Lay out the header or a body row: a border in place of each separator (and where the row has
---none at its ends), each cell padded to its column's width, and empty cells for the columns the
---row lacks. The spaces written around a cell are its padding as far as they go: only the ones
---too many are hidden and the missing ones added, so a table aligned in the source gets nothing
---but its borders, and the row grows by no more than it needs (Neovim wraps a row by its text,
---hidden or not, and what is added to it).
---@param config rubric.config.Tables
---@param tbl rubric.tables.Table
---@param row rubric.tables.Row
---@param line string the text of the row
---@param widths integer[]
---@param cell_width fun(row: rubric.tables.Row, cell: rubric.tables.Cell): integer
---@return rubric.elements.tables.Layout
local function layout_row(config, tbl, row, line, widths, cell_width)
  ---@type rubric.elements.tables.Layout
  local layout = { row = row.row, marks = {}, added = 0 }
  local marks = layout.marks
  local vertical = { config.border.vertical, config.highlight }

  -- Inline virtual text, by column: what is added at one column is one mark, in adding order.
  ---@type { col: integer, chunks: [string, string?][] }|nil
  local last
  ---@param col integer
  ---@param chunk [string, string?]
  local function add(col, chunk)
    if not last or last.col ~= col then
      last = { col = col, chunks = {} }
      -- Left gravity, and placed before the inline elements' marks: the padding comes before the
      -- glyph of a link the cell starts with (`|[a](b)|`), which is at the same column.
      marks[#marks + 1] = { col, { virt_text = last.chunks, virt_text_pos = "inline", right_gravity = false } }
    end
    last.chunks[#last.chunks + 1] = chunk
    layout.added = layout.added + vim.fn.strdisplaywidth(chunk[1])
  end
  ---Show `count` spaces for the whitespace between the columns `from` and `to`.
  ---@param from integer
  ---@param to integer
  ---@param count integer
  local function pad(from, to, count)
    -- Whitespace other than spaces (a tab) is as wide as its place makes it: all of it is hidden.
    local kept = line:sub(from + 1, to):find("[^ ]") and 0 or math.min(to - from, count)
    if to - kept > from then
      marks[#marks + 1] = { from, { end_col = to - kept, conceal = "" } }
    end
    if count > kept then
      add(from, { (" "):rep(count - kept) })
    end
  end

  if not row.leading then
    add(row.col, vertical)
  end
  for column, cell in ipairs(row.cells) do
    if cell.col == cell.end_col then
      pad(cell.from, cell.to, widths[column] + 2)
    else
      local extra = widths[column] - cell_width(row, cell)
      local left, right = require("rubric.tables").padding(tbl.aligns[column], extra)
      pad(cell.from, cell.col, left + 1)
      if row.kind == "header" then
        marks[#marks + 1] = { cell.col, { end_col = cell.end_col, hl_group = config.header_highlight } }
      end
      pad(cell.end_col, cell.to, right + 1)
    end
  end
  -- A separator shows the border as the character it is concealed with, not as virtual text over
  -- it: an overlay does not follow its text when a window that does not wrap is scrolled sideways.
  for _, pipe in ipairs(row.pipes) do
    marks[#marks + 1] = { pipe, { end_col = pipe + 1, conceal = config.border.vertical, hl_group = config.highlight } }
  end
  if not row.trailing then
    add(row.end_col, vertical)
  end
  for column = #row.cells + 1, tbl.columns do
    add(row.end_col, { (" "):rep(widths[column] + 2) })
    add(row.end_col, vertical)
  end
  return layout
end

---The characters of `text`, each with the byte column it starts at.
---@param text string
---@return { col: integer, char: string }[]
local function characters(text)
  local chars = {}
  local positions = vim.str_utf_pos(text)
  for index, start in ipairs(positions) do
    local stop = (positions[index + 1] or #text + 1) - 1
    chars[index] = { col = start - 1, char = text:sub(start, stop) }
  end
  return chars
end

---Lay out the delimiter row: the line under the header in place of its text. Each character of
---the row is concealed with one of the line, which so adds nothing to the row's width (Neovim
---wraps a row by its text and what is added to it) and scrolls sideways with it; what the row
---has more is hidden, what the line has more is added after the row.
---@param config rubric.config.Tables
---@param row rubric.tables.Row
---@param line string the text of the row
---@param widths integer[]
---@return rubric.elements.tables.Layout
local function layout_delimiter(config, row, line, widths)
  local border = config.border
  local drawn = characters(horizontal(widths, border.left, border.horizontal, border.mid, border.right))
  local written = characters(line:sub(row.col + 1))
  ---@type rubric.elements.tables.Layout
  local layout = { row = row.row, marks = {}, added = 0 }
  local marks = layout.marks
  for index = 1, math.min(#drawn, #written) do
    local col = row.col + written[index].col
    local end_col = written[index + 1] and row.col + written[index + 1].col or #line
    marks[#marks + 1] = { col, { end_col = end_col, conceal = drawn[index].char, hl_group = config.highlight } }
  end
  if #written > #drawn then
    marks[#marks + 1] = { row.col + written[#drawn + 1].col, { end_col = #line, conceal = "" } }
  elseif #drawn > #written then
    local rest = {}
    for index = #written + 1, #drawn do
      rest[#rest + 1] = drawn[index].char
    end
    marks[#marks + 1] = {
      #line,
      { virt_text = { { table.concat(rest), config.highlight } }, virt_text_pos = "inline", right_gravity = false },
    }
    layout.added = #rest
  end
  return layout
end

---What is kept of a table from one draw to the next: the table as read, and what measuring it
---gave. Reading and measuring take every row of the table, drawing only the rows in range.
---@class rubric.elements.tables.Measured
---@field signature string the inline trees the cells were measured with
---@field tbl rubric.tables.Table
---@field drawable boolean false: the table is left as text, whatever the window
---@field shown table<integer, rubric.elements.tables.Shown> what the other elements show, by row
---@field widths integer[] the width of each column
---@field indent integer screen columns before the table
---@field width integer screen columns of the table as drawn, its indentation included
---@field flow integer the most screen columns Neovim wraps a row of the table by: its text and what is added to it

---The tables measured in a buffer. All are dropped when anything they were measured with
---changes: the text, the options, or what strdisplaywidth() goes by.
---@class rubric.elements.tables.Kept
---@field tick integer the buffer's `changedtick`
---@field config rubric.Config
---@field env string see measure_env()
---@field tables table<string, rubric.elements.tables.Measured> by the row and column the table's node starts at

---@type table<integer, rubric.elements.tables.Kept>
local kept = {}

---The options strdisplaywidth() measures the current buffer's text by, as one string.
---@return string
local function measure_env()
  return table.concat({
    vim.bo.tabstop,
    vim.bo.vartabstop,
    vim.o.ambiwidth,
    tostring(vim.o.emoji),
    vim.json.encode(vim.fn.getcellwidths()),
  }, "|")
end

---The tables measured in the context's buffer that still hold. Called with that buffer current.
---@param ctx rubric.render.Context
---@return table<string, rubric.elements.tables.Measured>
local function kept_tables(ctx)
  local tick, env = vim.api.nvim_buf_get_changedtick(ctx.buf), measure_env()
  local of_buf = kept[ctx.buf]
  if not of_buf or of_buf.tick ~= tick or of_buf.config ~= ctx.config or of_buf.env ~= env then
    of_buf = { tick = tick, config = ctx.config, env = env, tables = {} }
    kept[ctx.buf] = of_buf
  end
  return of_buf.tables
end

---Which inline trees a recorder has. All cells of a table are parsed before it is drawn, unless
---that takes longer than 'redrawtime' (render.lua): the cells left are measured as written then,
---and again once they are parsed.
---@param recorder rubric.render.Recorder
---@return string
local function signature_of(recorder)
  local parts = {}
  for index, node in ipairs(recorder.inline) do
    local row, col = node:range()
    parts[index] = row .. ":" .. col
  end
  return table.concat(parts, " ")
end

---Measure `tbl`: whether it can be drawn at all, how wide its columns are, and how wide it and
---its rows get.
---@param ctx rubric.render.Context
---@param tbl rubric.tables.Table
---@param recorder rubric.render.Recorder for the rows of `tbl`
---@return rubric.elements.tables.Measured
local function measure(ctx, tbl, recorder)
  ---@type rubric.elements.tables.Measured
  local measured =
    { signature = "", tbl = tbl, drawable = false, shown = {}, widths = {}, indent = 0, width = 0, flow = 0 }
  if tbl.broken then
    return measured
  end
  local config = ctx.config.tables
  local lines = vim.api.nvim_buf_get_lines(ctx.buf, tbl.first, tbl.last + 1, false)
  ---@param row rubric.tables.Row
  ---@return string
  local function line_of(row)
    return lines[row.row - tbl.first + 1] or ""
  end

  local shown = shown_on(recorder)
  ---The screen columns before `row` as they are shown: with the bar of a quote and the bullet of
  ---a list item, which may be wider or narrower than the marks they stand for.
  ---@param row rubric.tables.Row
  ---@return integer
  local function indent_of(row)
    local line = line_of(row)
    local before = { from = 0, to = row.col, col = 0, end_col = row.col, text = line:sub(1, row.col) }
    return displayed_width(line, before, shown[row.row])
  end

  -- Every row must start at the screen column the header does: the borders are drawn from there.
  local indent = indent_of(tbl.rows[1])
  for _, row in ipairs(tbl.rows) do
    if indent_of(row) ~= indent then
      return measured
    end
    -- A tab in a cell's text is as wide as its place on the screen makes it, and the padding
    -- moves it: the cell has no width to pad to.
    for _, cell in ipairs(row.cells) do
      if cell.text:find("\t", 1, true) then
        return measured
      end
    end
  end

  ---@param row rubric.tables.Row
  ---@param cell rubric.tables.Cell
  ---@return integer
  local function cell_width(row, cell)
    return displayed_width(line_of(row), cell, shown[row.row])
  end
  local widths = require("rubric.tables").widths(tbl, cell_width)

  local width = indent + tbl.columns + 1
  for _, column_width in ipairs(widths) do
    width = width + column_width + 2
  end

  -- Neovim wraps a line by all of its text, the hidden parts included, and by the inline virtual
  -- text: a row whose text with what is added to it is wider than the window would take a second
  -- screen line, though the row as drawn fits.
  local flow = 0
  for _, row in ipairs(tbl.rows) do
    local line = line_of(row)
    local layout = row.kind == "delimiter" and layout_delimiter(config, row, line, widths)
      or layout_row(config, tbl, row, line, widths, cell_width)
    local on_row = shown[row.row]
    flow = math.max(flow, require("rubric.util").display_width(line) + layout.added + (on_row and on_row.added or 0))
  end

  measured.drawable = true
  measured.shown, measured.widths, measured.indent, measured.width, measured.flow = shown, widths, indent, width, flow
  return measured
end

---The table of `node` as measured: as kept from an earlier draw while that holds.
---@param ctx rubric.render.Context
---@param tables_kept table<string, rubric.elements.tables.Measured>
---@param node TSNode a pipe_table
---@return rubric.elements.tables.Measured
local function measured_of(ctx, tables_kept, node)
  local start_row, start_col = node:range()
  local key = start_row .. ":" .. start_col
  local measured = tables_kept[key]
  local tbl = measured and measured.tbl or require("rubric.tables").read(ctx.buf, node)
  local recorder = ctx:recorder(tbl.first, tbl.last + 1)
  local signature = signature_of(recorder)
  if not measured or measured.signature ~= signature then
    measured = measure(ctx, tbl, recorder)
    measured.signature = signature
    tables_kept[key] = measured
  end
  return measured
end

---Draw the rows of a table that are the context's, or leave the table as text: when it is
---malformed in a way that cannot be drawn straight, or would not fit a window that wraps.
---@param ctx rubric.render.Context
---@param measured rubric.elements.tables.Measured
---@param limit integer|nil screen columns of the narrowest window that wraps the buffer's lines
local function render_table(ctx, measured, limit)
  if not measured.drawable or (limit and (measured.width > limit or measured.flow > limit)) then
    return
  end
  local config = ctx.config.tables
  local tbl, widths, shown = measured.tbl, measured.widths, measured.shown

  for _, row in ipairs(tbl.rows) do
    if ctx:in_range(row.row) and row.row ~= ctx.reveal then
      local line = ctx:line(row.row)
      local layout = row.kind == "delimiter" and layout_delimiter(config, row, line, widths)
        or layout_row(config, tbl, row, line, widths, function(_, cell)
          return displayed_width(line, cell, shown[row.row])
        end)
      for _, mark in ipairs(layout.marks) do
        ctx:mark(layout.row, mark[1], mark[2])
      end
    end
  end

  -- The top and bottom borders are lines of their own: they hide nothing, so they stay when the
  -- cursor is on the first or last row. They scroll sideways with the text of a window that
  -- does not wrap.
  local border = config.border
  local pad = { (" "):rep(measured.indent) }
  local top = horizontal(widths, border.top_left, border.top, border.top_mid, border.top_right)
  local bottom = horizontal(widths, border.bottom_left, border.bottom, border.bottom_mid, border.bottom_right)
  ctx:decorate(tbl.first, 0, {
    virt_lines = { { pad, { top, config.highlight } } },
    virt_lines_above = true,
    virt_lines_overflow = "scroll",
  })
  ctx:decorate(tbl.last, 0, {
    virt_lines = { { pad, { bottom, config.highlight } } },
    virt_lines_overflow = "scroll",
  })
end

---Whether every part of `border` takes one screen column now: the columns are laid out so. With
---'ambiwidth' "double", or after setcellwidths(), a box-drawing character may take two.
---@param border rubric.config.TableBorder
---@return boolean
local function border_fits(border)
  -- The parts by name: the table may hold other keys, which setup() only warns of.
  for _, name in ipairs(require("rubric.config").TABLE_BORDER_PARTS) do
    if vim.fn.strdisplaywidth(border[name]) ~= 1 then
      return false
    end
  end
  return true
end

---Draw the tables that have a row between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
local function draw(ctx)
  local nodes = require("rubric.tables").nodes(ctx.root, ctx.buf, ctx.first, ctx.last)
  if #nodes == 0 or not border_fits(ctx.config.tables.border) then
    return
  end
  local limit = require("rubric.util").wrap_width(ctx.buf)
  local tables_kept = kept_tables(ctx)
  for _, node in ipairs(nodes) do
    local measured = measured_of(ctx, tables_kept, node)
    if measured.tbl.first < ctx.last and measured.tbl.last >= ctx.first then
      render_table(ctx, measured, limit)
    end
  end
end

---The rows whose inline elements must be parsed to draw the rows `first` to `last` (exclusive):
---these, and all rows of each table that reaches into them. The width of a column goes by the
---cells of every row, however far from the windows.
---@param root TSNode root of the `markdown` tree of `buf`
---@param buf integer
---@param first integer 0-based
---@param last integer 0-based, exclusive
---@return integer first
---@return integer last exclusive
function M.widen(root, buf, first, last)
  local from, to = first, last
  for _, node in ipairs(require("rubric.tables").nodes(root, buf, first, last)) do
    local start_row, _, end_row, end_col = node:range()
    from = math.min(from, start_row)
    to = math.max(to, end_col > 0 and end_row + 1 or end_row)
  end
  return from, to
end

---Draw the tables that have a row between `ctx.first` and `ctx.last`. None in a buffer that
---keeps the conceals of Neovim's own Markdown highlighting (the floating windows of LSP hover and
---of diagnostics): the cells are measured without those conceals, and such a window is as high
---as its lines, with no room for the border lines.
---@param ctx rubric.render.Context
function M.render(ctx)
  if not ctx.config.tables.enabled or ctx.keeps_conceals then
    return
  end
  if vim.api.nvim_get_current_buf() == ctx.buf then
    draw(ctx)
  else
    -- The widths are measured with strdisplaywidth(), which takes 'tabstop' from the current
    -- buffer: a buffer drawn while another one is current is measured as itself.
    vim.api.nvim_buf_call(ctx.buf, function()
      draw(ctx)
    end)
  end
end

---Forget what was measured in `buf`: it is no longer rendered.
---@param buf integer
function M.forget(buf)
  kept[buf] = nil
end

return M
