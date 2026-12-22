---@brief Tables. A pipe table shows as a drawn one: a border around it and between its columns,
--- the delimiter row as the line under the header, and every cell padded to its column's width
--- and aligned as the delimiter row says. A column is as wide as its widest cell as it is shown:
--- markup the inline elements hide is not counted, the glyphs they add are. The cursor line shows
--- its original text. A table that would not fit a window that wraps its lines is left as text.
--- The model of a table is lua/rubric/tables.lua.

local M = {}

---One row as it will be drawn: its marks, and the screen columns they add to its line.
---@class rubric.elements.tables.Layout
---@field row integer
---@field marks { [1]: integer, [2]: vim.api.keyset.set_extmark }[] column and options, in placing order
---@field added integer screen columns of the inline virtual text of the marks

---What the inline elements show on one row, as a recorder noted it.
---@class rubric.elements.tables.Shown
---@field hidden { col: integer, end_col: integer, char: string }[] concealed ranges, each with what shows in its place
---@field glyphs { col: integer, width: integer }[] inline virtual text
---@field added integer screen columns of all the glyphs

---What the inline elements would show on the rows of `tbl`, by row, were none of them the
---cursor's. Rows without an inline tree (far from every window) have nothing.
---@param ctx rubric.render.Context
---@param tbl rubric.tables.Table
---@return table<integer, rubric.elements.tables.Shown>
local function shown_inline(ctx, tbl)
  local recorder = ctx:recorder(tbl.first, tbl.last + 1)
  require("rubric.elements.inline").render(recorder)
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
    return vim.fn.strdisplaywidth(cell.text)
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
  width = width + vim.fn.strdisplaywidth(table.concat(visible))
  for _, glyph in ipairs(shown.glyphs) do
    if glyph.col >= cell.col and glyph.col < cell.end_col then
      width = width + glyph.width
    end
  end
  return width
end

---The spaces left and right of a cell's content that has `extra` columns to spare.
---@param align rubric.tables.Align
---@param extra integer
---@return integer left
---@return integer right
local function padding(align, extra)
  if align == "right" then
    return extra, 0
  elseif align == "center" then
    local left = math.floor(extra / 2)
    return left, extra - left
  end
  return 0, extra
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
      local left, right = padding(tbl.aligns[column], widths[column] - cell_width(row, cell))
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

---Draw `tbl`, or leave it as text: when it is malformed in a way that cannot be drawn straight,
---or would not fit a window that wraps.
---@param ctx rubric.render.Context
---@param tbl rubric.tables.Table
---@param limit integer|nil screen columns of the narrowest window that wraps the buffer's lines
local function render_table(ctx, tbl, limit)
  local config = ctx.config.tables
  local lines = vim.api.nvim_buf_get_lines(ctx.buf, tbl.first, tbl.last + 1, false)
  ---@param row rubric.tables.Row
  ---@return string
  local function line_of(row)
    return lines[row.row - tbl.first + 1] or ""
  end

  -- Every row must start at the screen column the header does: the borders are drawn from there.
  local indent = vim.fn.strdisplaywidth(line_of(tbl.rows[1]):sub(1, tbl.rows[1].col))
  for _, row in ipairs(tbl.rows) do
    if vim.fn.strdisplaywidth(line_of(row):sub(1, row.col)) ~= indent then
      return
    end
  end

  local shown = shown_inline(ctx, tbl)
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

  ---@type rubric.elements.tables.Layout[]
  local layouts = {}
  for index, row in ipairs(tbl.rows) do
    if row.kind == "delimiter" then
      layouts[index] = layout_delimiter(config, row, line_of(row), widths)
    else
      layouts[index] = layout_row(config, tbl, row, line_of(row), widths, cell_width)
    end
  end

  if limit then
    if width > limit then
      return
    end
    -- Neovim wraps a line by all of its text, the hidden parts included, and by the inline
    -- virtual text: a row whose text with what is added to it is wider than the window would
    -- take a second screen line, though the row as drawn fits.
    for index, row in ipairs(tbl.rows) do
      local on_row = shown[row.row]
      local flow = vim.fn.strdisplaywidth(line_of(row)) + layouts[index].added + (on_row and on_row.added or 0)
      if flow > limit then
        return
      end
    end
  end

  for _, layout in ipairs(layouts) do
    for _, mark in ipairs(layout.marks) do
      ctx:mark(layout.row, mark[1], mark[2])
    end
  end

  -- The top and bottom borders are lines of their own: they hide nothing, so they stay when the
  -- cursor is on the first or last row. They scroll sideways with the text of a window that
  -- does not wrap.
  local border = config.border
  local pad = { (" "):rep(indent) }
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

---Draw the tables that have a row between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
local function draw(ctx)
  local found = require("rubric.tables").find(ctx.root, ctx.buf, ctx.first, ctx.last)
  if #found == 0 then
    return
  end
  local limit = require("rubric.util").wrap_width(ctx.buf)
  for _, tbl in ipairs(found) do
    if not tbl.broken then
      render_table(ctx, tbl, limit)
    end
  end
end

---Draw the tables that have a row between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
function M.render(ctx)
  if not ctx.config.tables.enabled then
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

return M
