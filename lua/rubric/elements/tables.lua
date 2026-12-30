---@brief Tables. A pipe table shows as a drawn one: a border around it and between its columns,
--- the delimiter row as the line under the header, and every cell padded to its column's width
--- and aligned as the delimiter row says. A column is as wide as its widest cell as it is shown:
--- markup the inline elements hide is not counted, the glyphs they add are. The cursor line shows
--- its original text. A table that would not fit a window that wraps its lines is drawn by the scroll
--- view (lua/rubric/scroll.lua), cut to the window when it is wider; with that off it is left as text.
--- The model of a table is lua/rubric/tables.lua. A row is read and measured once, however often
--- the table is drawn: again only when its text, the options or, for a row with links, the link
--- definitions change. A change of the text elsewhere costs a table no more than going through its
--- rows, and a scroll step or a move of the cursor not even that. Only the rows in range are laid
--- out, but for a table in the scroll view, which shows as a whole.

local M = {}

---A mark of a row as it will be drawn: column and options.
---@alias rubric.elements.tables.Mark { [1]: integer, [2]: vim.api.keyset.set_extmark }

---What the other elements show on one row, as a recorder noted it.
---@class rubric.elements.tables.Shown
---@field hidden { col: integer, end_col: integer, char: string }[] concealed ranges, each with what shows in its place
---@field glyphs { col: integer, width: integer }[] inline virtual text
---@field added integer screen columns of all the glyphs
---@field marks rubric.elements.tables.Mark[] all marks, in placing order

-- The elements that draw on the rows of a table: the bullet of a list item and the bars of a
-- quote before it, the inline elements in its cells.
local ON_ROWS = { "rubric.elements.lists", "rubric.elements.quotes", "rubric.elements.inline" }

---What the other elements would show on the rows a recorder is for, by row, were none of them
---the cursor's. Cells without an inline tree (see Reading) have nothing.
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
      on_row = { hidden = {}, glyphs = {}, added = 0, marks = {} }
      shown[mark.row] = on_row
    end
    local opts = mark.opts
    on_row.marks[#on_row.marks + 1] = { mark.col, opts }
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

---A row as read and measured: all that drawing its table needs of it. It depends on nothing but
---the row's text, the quotes and list items around the table, the options, and the link definitions
---when `linked`; not on where the row is.
---@class rubric.elements.tables.Size
---@field row rubric.tables.Row the row as read, where it was then
---@field indent integer screen columns before the row, as shown: with the bar of a quote and the bullet of a list item, which may be wider or narrower than the marks they stand for
---@field flow integer screen columns Neovim wraps the row by before the table adds to it: all of its text, the hidden parts included, and the glyphs of the other elements
---@field widths integer[] of each cell, as shown
---@field before integer[] of each cell: the spaces before its content that can be its padding (of an empty cell, all its spaces)
---@field after integer[] of each cell: the spaces after its content that can be its padding
---@field marks rubric.elements.tables.Mark[] what the inline elements show in the cells, in placing order
---@field tabbed boolean a cell has a tab in its text
---@field linked boolean the row may have a reference link
---@field lasting boolean the size holds for the next text too: not with a control character in the row, whose width goes by the current window

---The spaces of `line` between two columns that can be the padding of a cell. Whitespace other
---than spaces (a tab) is as wide as its place makes it: none of it can.
---@param line string
---@param from integer
---@param to integer
---@return integer
local function spaces_between(line, from, to)
  return line:sub(from + 1, to):find("[^ ]") and 0 or to - from
end

---Measure one row.
---@param row rubric.tables.Row
---@param line string the text of the row
---@param shown rubric.elements.tables.Shown|nil what the other elements show on the row
---@return rubric.elements.tables.Size
local function size_of(row, line, shown)
  local before_row = { from = 0, to = row.col, col = 0, end_col = row.col, text = line:sub(1, row.col) }
  ---@type rubric.elements.tables.Size
  local size = {
    row = row,
    indent = displayed_width(line, before_row, shown),
    flow = require("rubric.util").display_width(line) + (shown and shown.added or 0),
    widths = {},
    before = {},
    after = {},
    marks = vim.tbl_filter(function(mark)
      -- Not the bullet and the quote bars before the row: their color may change with the text around.
      return mark[1] >= row.col
    end, shown and shown.marks or {}),
    tabbed = false,
    linked = line:find("[", 1, true) ~= nil,
    lasting = not line:find("%c"),
  }
  for column, cell in ipairs(row.cells) do
    size.widths[column] = displayed_width(line, cell, shown)
    if cell.col == cell.end_col then
      size.before[column], size.after[column] = spaces_between(line, cell.from, cell.to), 0
    else
      size.before[column] = spaces_between(line, cell.from, cell.col)
      size.after[column] = spaces_between(line, cell.end_col, cell.to)
    end
    size.tabbed = size.tabbed or cell.text:find("\t", 1, true) ~= nil
  end
  return size
end

---The spaces a cell is drawn with before and after its content. An empty cell has all of them
---before.
---@param tbl rubric.tables.Table
---@param size rubric.elements.tables.Size of the cell's row
---@param column integer
---@param widths integer[] the width of each column
---@return integer before
---@return integer after
local function padding_of(tbl, size, column, widths)
  local cell = size.row.cells[column]
  if cell.col == cell.end_col then
    return widths[column] + 2, 0
  end
  local left, right = require("rubric.tables").padding(tbl.aligns[column], widths[column] - size.widths[column])
  return left + 1, right + 1
end

---The screen columns layout_row() adds to a row: the borders the row has no separator for and
---the padding it lacks.
---@param tbl rubric.tables.Table
---@param size rubric.elements.tables.Size
---@param widths integer[]
---@return integer
local function added_to(tbl, size, widths)
  local row = size.row
  local added = (row.leading and 0 or 1) + (row.trailing and 0 or 1)
  for column = 1, #row.cells do
    local before, after = padding_of(tbl, size, column, widths)
    added = added + math.max(before - size.before[column], 0) + math.max(after - size.after[column], 0)
  end
  for column = #row.cells + 1, tbl.columns do
    added = added + widths[column] + 3
  end
  return added
end

---Lay out the header or a body row: a border in place of each separator (and where the row has
---none at its ends), each cell padded to its column's width, and empty cells for the columns the
---row lacks. The spaces written around a cell are its padding as far as they go: only the ones
---too many are hidden and the missing ones added, so a table aligned in the source gets nothing
---but its borders, and the row grows by no more than it needs (Neovim wraps a row by its text,
---hidden or not, and what is added to it: added_to() counts the latter).
---@param config rubric.config.Tables
---@param tbl rubric.tables.Table
---@param size rubric.elements.tables.Size
---@param widths integer[]
---@return rubric.elements.tables.Mark[] in placing order
local function layout_row(config, tbl, size, widths)
  local row = size.row
  ---@type rubric.elements.tables.Mark[]
  local marks = {}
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
  end
  ---Show `count` spaces for the whitespace between the columns `from` and `to`, of which `usable`
  ---can stay.
  ---@param from integer
  ---@param to integer
  ---@param count integer
  ---@param usable integer
  local function pad(from, to, count, usable)
    local stay = math.min(usable, count)
    if to - stay > from then
      marks[#marks + 1] = { from, { end_col = to - stay, conceal = "" } }
    end
    if count > stay then
      add(from, { (" "):rep(count - stay) })
    end
  end

  if not row.leading then
    add(row.col, vertical)
  end
  for column, cell in ipairs(row.cells) do
    local before, after = padding_of(tbl, size, column, widths)
    if cell.col == cell.end_col then
      pad(cell.from, cell.to, before, size.before[column])
    else
      pad(cell.from, cell.col, before, size.before[column])
      if row.kind == "header" then
        marks[#marks + 1] = { cell.col, { end_col = cell.end_col, hl_group = config.header_highlight } }
      end
      pad(cell.end_col, cell.to, after, size.after[column])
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
  return marks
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
---@return rubric.elements.tables.Mark[] in placing order
---@return integer added screen columns the marks add to the row
local function layout_delimiter(config, row, line, widths)
  local border = config.border
  local drawn = characters(horizontal(widths, border.left, border.horizontal, border.mid, border.right))
  local written = characters(line:sub(row.col + 1))
  ---@type rubric.elements.tables.Mark[]
  local marks = {}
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
  end
  return marks, math.max(#drawn - #written, 0)
end

---What measuring all rows of a table gave.
---@class rubric.elements.tables.Measured
---@field drawable boolean false: the table is left as text, whatever the window
---@field sizes table<integer, rubric.elements.tables.Size> by buffer row
---@field widths integer[] the width of each column
---@field indent integer screen columns before the table
---@field width integer screen columns of the table as drawn, its indentation included
---@field flow integer the most screen columns Neovim wraps a row of the table by: its text and what is added to it

---A table at one `changedtick`: as read, with the sizes of the rows that are known. All cells of the
---other rows are parsed before the table is drawn, unless that takes longer than 'redrawtime' or
---fails (render.lua). A cell without a tree is measured as written, and again once
---there are more trees: the size of its row is not known until then.
---@class rubric.elements.tables.Reading
---@field tbl rubric.tables.Table
---@field group string what the sizes of its rows are kept under, see group_of()
---@field sizes table<integer, rubric.elements.tables.Size> by buffer row: the known ones
---@field from integer|nil the first row without a known size; nil when there is none
---@field to integer|nil the last one
---@field measured rubric.elements.tables.Measured|nil
---@field trees integer|nil the number of inline trees `measured` was made with
---@field complete boolean|nil the `complete` of the context `measured` was made for
---@field block rubric.elements.tables.Block|nil the table for the scroll view, as last made

---The sizes of rows, by group and kind (see sizes_key()) and by text.
---@alias rubric.elements.tables.Sizes table<string, table<string, rubric.elements.tables.Size>>

---What is kept of a buffer's tables. All is dropped when the options change, or what
---the width of text depends on. When the text changes the tables are read again, with the sizes the
---rows had at the last text the tables were drawn for: older ones are dropped, so no more is kept
---than two texts have rows.
---@class rubric.elements.tables.Kept
---@field tick integer the buffer's `changedtick`
---@field config rubric.Config
---@field env string see util.width_env()
---@field tables table<string, rubric.elements.tables.Reading> by the row and column the table's node starts at
---@field sizes rubric.elements.tables.Sizes of the rows seen at `tick`
---@field labels table<string, boolean>|nil the link labels defined at `tick`; nil until a row with links asks
---@field old_sizes rubric.elements.tables.Sizes of the rows seen at the tick before
---@field old_labels table<string, boolean>|nil the link labels `old_sizes` were measured with
---@field old_labels_hold boolean|nil whether these are the ones defined now; nil until asked

---@type table<integer, rubric.elements.tables.Kept>
local kept = {}

---What is kept of the tables of `buf` that still holds.
---@param buf integer
---@param config rubric.Config
---@return rubric.elements.tables.Kept
local function kept_of(buf, config)
  local tick, env = vim.api.nvim_buf_get_changedtick(buf), require("rubric.util").width_env(buf)
  local of_buf = kept[buf]
  if of_buf and of_buf.tick == tick and of_buf.config == config and of_buf.env == env then
    return of_buf
  end
  local holds = of_buf and of_buf.config == config and of_buf.env == env
  of_buf = {
    tick = tick,
    config = config,
    env = env,
    tables = {},
    sizes = {},
    old_sizes = holds and of_buf.sizes or {},
    old_labels = holds and of_buf.labels or nil,
  }
  kept[buf] = of_buf
  return of_buf
end

---What the sizes of a table's rows depend on besides their text: the quotes and list items around
---the table.
---@param node TSNode a pipe_table
---@return string
local function group_of(node)
  local parts = {}
  local parent = node:parent()
  while parent do
    local kind = parent:type()
    if kind == "block_quote" or kind == "list" or kind == "list_item" then
      parts[#parts + 1] = kind
    end
    parent = parent:parent()
  end
  return table.concat(parts, " ")
end

---@param group string
---@param kind rubric.tables.RowKind
---@return string
local function sizes_key(group, kind)
  return group .. ":" .. kind
end

---Keep the size of a row with the text `line` for the next tick.
---@param of_buf rubric.elements.tables.Kept
---@param key string see sizes_key()
---@param line string
---@param size rubric.elements.tables.Size
local function keep_size(of_buf, key, line, size)
  local sizes = of_buf.sizes[key]
  if not sizes then
    sizes = {}
    of_buf.sizes[key] = sizes
  end
  sizes[line] = size
end

---The buffer a table is in, and the root of its `markdown` tree: a context, or less.
---@alias rubric.elements.tables.Source { buf: integer, root: TSNode }

---The kept size of a row with the text `line`, if it still holds.
---@param source rubric.elements.tables.Source
---@param of_buf rubric.elements.tables.Kept
---@param key string see sizes_key()
---@param line string
---@return rubric.elements.tables.Size|nil
local function known_size(source, of_buf, key, line)
  local size = of_buf.sizes[key] and of_buf.sizes[key][line]
  if size then
    return size
  end
  size = of_buf.old_sizes[key] and of_buf.old_sizes[key][line]
  if not size then
    return nil
  end
  if size.linked then
    if of_buf.old_labels_hold == nil then
      of_buf.labels = require("rubric.elements.inline").defined_labels(source)
      of_buf.old_labels_hold = vim.deep_equal(of_buf.labels, of_buf.old_labels)
    end
    if not of_buf.old_labels_hold then
      return nil
    end
  end
  keep_size(of_buf, key, line, size)
  return size
end

---The table of `node`, read once per tick.
---@param source rubric.elements.tables.Source
---@param of_buf rubric.elements.tables.Kept
---@param node TSNode a pipe_table
---@return rubric.elements.tables.Reading
local function reading_of(source, of_buf, node)
  local start_row, start_col = node:range()
  local place = start_row .. ":" .. start_col
  local reading = of_buf.tables[place]
  if reading then
    return reading
  end
  local group = group_of(node)
  -- By buffer row: read() asks for the rows in order.
  ---@type (rubric.elements.tables.Size|false)[]
  local found = {}
  local tbl = require("rubric.tables").read(source.buf, node, function(kind, line)
    local size = known_size(source, of_buf, sizes_key(group, kind), line)
    found[#found + 1] = size or false
    return size and size.row
  end)
  reading = { tbl = tbl, group = group, sizes = {} }
  -- A broken table is left as text: its rows need no sizes.
  if not tbl.broken then
    for index, row in ipairs(tbl.rows) do
      if found[index] then
        reading.sizes[row.row] = found[index]
      else
        reading.from = reading.from or row.row
        reading.to = row.row
      end
    end
  end
  of_buf.tables[place] = reading
  return reading
end

---Whether every cell of `row` with content has an inline tree. The delimiter row has none.
---@param row rubric.tables.Row
---@param columns integer[]|nil the columns the trees on the row start at, in order
---@return boolean
local function is_parsed(row, columns)
  if row.kind == "delimiter" then
    return true
  end
  local index = 1
  for _, cell in ipairs(row.cells) do
    if cell.col < cell.end_col then
      while columns and columns[index] and columns[index] < cell.from do
        index = index + 1
      end
      -- The tree of a cell may start in the whitespace before its content.
      if not columns or not columns[index] or columns[index] > cell.col then
        return false
      end
    end
  end
  return true
end

---The size of each row of a table, by buffer row: the known ones, and the others measured now.
---Those with all their cells parsed are known from then on.
---@param ctx rubric.render.Context
---@param of_buf rubric.elements.tables.Kept
---@param reading rubric.elements.tables.Reading not one of a broken table
---@param recorder rubric.render.Recorder|nil for the rows `reading.from` to `reading.to`, if any
---@return table<integer, rubric.elements.tables.Size>
local function sizes_of(ctx, of_buf, reading, recorder)
  local from, to = reading.from, reading.to
  if not recorder or not from or not to then
    return reading.sizes
  end
  local lines = vim.api.nvim_buf_get_lines(ctx.buf, from, to + 1, false)
  local shown = shown_on(recorder)
  ---@type table<integer, rubric.elements.tables.Size>
  local passing = {}
  reading.from, reading.to = nil, nil
  for _, row in ipairs(reading.tbl.rows) do
    if not reading.sizes[row.row] then
      local line = lines[row.row - from + 1] or ""
      local size = size_of(row, line, shown[row.row])
      if ctx.complete and is_parsed(row, recorder.inline_columns[row.row]) then
        reading.sizes[row.row] = size
        if size.linked and not of_buf.labels then
          of_buf.labels = require("rubric.elements.inline").defined_labels(ctx)
        end
        if size.lasting then
          keep_size(of_buf, sizes_key(reading.group, row.kind), line, size)
        end
      else
        passing[row.row] = size
        reading.from = reading.from or row.row
        reading.to = row.row
      end
    end
  end
  if not reading.from then
    return reading.sizes
  end
  return vim.tbl_extend("error", passing, reading.sizes)
end

---Measure a table from the sizes of its rows: whether it can be drawn at all, how wide its columns
---are, and how wide it and its rows get.
---@param ctx rubric.render.Context
---@param tbl rubric.tables.Table
---@param sizes table<integer, rubric.elements.tables.Size> by buffer row; of a broken table, none
---@return rubric.elements.tables.Measured
local function measure(ctx, tbl, sizes)
  ---@type rubric.elements.tables.Measured
  local measured = { drawable = false, sizes = sizes, widths = {}, indent = 0, width = 0, flow = 0 }
  if tbl.broken then
    return measured
  end

  -- Every row must start at the screen column the header does: the borders are drawn from there.
  -- A tab in a cell's text is as wide as its place on the screen makes it, and the padding moves
  -- it: the cell has no width to pad to.
  local indent = sizes[tbl.first].indent
  for _, row in ipairs(tbl.rows) do
    local size = sizes[row.row]
    if size.indent ~= indent or size.tabbed then
      return measured
    end
  end

  local widths = require("rubric.tables").widths(tbl, function(row, _, column)
    return sizes[row.row].widths[column]
  end)

  local width = indent + tbl.columns + 1
  for _, column_width in ipairs(widths) do
    width = width + column_width + 2
  end

  -- Neovim wraps a line by all of its text, the hidden parts included, and by the inline virtual
  -- text: a row whose text with what is added to it is wider than the window would take a second
  -- screen line, though the row as drawn fits.
  local flow = 0
  for _, row in ipairs(tbl.rows) do
    local size = sizes[row.row]
    local added
    if row.kind == "delimiter" then
      added = select(2, layout_delimiter(ctx.config.tables, row, ctx:line(row.row), widths))
    else
      added = added_to(tbl, size, widths)
    end
    flow = math.max(flow, size.flow + added)
  end

  measured.drawable = true
  measured.widths, measured.indent, measured.width, measured.flow = widths, indent, width, flow
  return measured
end

---The table of a reading as measured: as kept from an earlier draw while that holds.
---@param ctx rubric.render.Context
---@param of_buf rubric.elements.tables.Kept
---@param reading rubric.elements.tables.Reading
---@return rubric.elements.tables.Measured
local function measured_of(ctx, of_buf, reading)
  local measured = reading.measured
  if measured and not reading.from then
    return measured
  end
  local recorder = reading.from and reading.to and ctx:recorder(reading.from, reading.to + 1) or nil
  local trees = recorder and #recorder.inline
  if not measured or reading.complete ~= ctx.complete or reading.trees ~= trees then
    measured = measure(ctx, reading.tbl, sizes_of(ctx, of_buf, reading, recorder))
    if reading.from and reading.to and trees then
      -- The next draw counts the trees of the rows that are left.
      trees = #ctx:recorder(reading.from, reading.to + 1).inline
    end
    reading.measured, reading.trees, reading.complete = measured, trees, ctx.complete
  end
  return measured
end

---The lines of a table for the scroll view, and what they were made from.
---@class rubric.elements.tables.Block
---@field measured rubric.elements.tables.Measured
---@field colored boolean Neovim's tree-sitter highlighting is on in the buffer
---@field lines rubric.scroll.Line[]

---The top and the bottom border of a table.
---@param border rubric.config.TableBorder
---@param widths integer[]
---@return string top
---@return string bottom
local function outer_borders(border, widths)
  return horizontal(widths, border.top_left, border.top, border.top_mid, border.top_right),
    horizontal(widths, border.bottom_left, border.bottom, border.bottom_mid, border.bottom_right)
end

---What stands before the rows of a table, by row: the indentation of a list item with its bullet and
---the bars of a quote, as virtual text. And before a border line: the bars only.
---@param ctx rubric.render.Context
---@param tbl rubric.tables.Table
---@param indent integer screen columns before the table
---@return table<integer, rubric.cut.Chunk[]> rows
---@return rubric.cut.Chunk[] border
local function chunks_before(ctx, tbl, indent)
  ---@type table<integer, rubric.cut.Chunk[]>
  local rows = {}
  if indent == 0 then
    return rows, {}
  end
  local cut = require("rubric.cut")
  local recorder = ctx:recorder(tbl.first, tbl.last + 1)
  require("rubric.elements.lists").render(recorder)
  local of_lists = #recorder.marks
  require("rubric.elements.quotes").render(recorder)
  ---@type table<integer, rubric.elements.tables.Mark[]>
  local marks = {}
  -- Those of the first row with blanks for the bullet.
  ---@type rubric.elements.tables.Mark[]
  local bars = {}
  for index, mark in ipairs(recorder.marks) do
    local opts = mark.opts
    marks[mark.row] = marks[mark.row] or {}
    table.insert(marks[mark.row], { mark.col, opts })
    if mark.row == tbl.first then
      if index <= of_lists and opts.virt_text then
        local blank = (" "):rep(cut.width(opts.virt_text --[[@as rubric.cut.Chunk[] ]]))
        opts = vim.tbl_extend("force", opts, { virt_text = { { blank } } })
      end
      bars[#bars + 1] = { mark.col, opts }
    end
  end
  for _, row in ipairs(tbl.rows) do
    -- Up to the separator the row starts with: what is inline at its column is the row's.
    local chunks = cut.compose(ctx:line(row.row), 0, row.col, marks[row.row] or {})
    rows[row.row] = cut.slice(chunks, 0, indent)
  end
  local header = tbl.rows[1]
  local blank = ctx:line(tbl.first):sub(1, header.col):gsub("[^%s>]", " ")
  return rows, cut.slice(cut.compose(blank, 0, header.col, bars), 0, indent)
end

---The marks the inline elements have in the cells of a row, for virtual text: Neovim's own colors
---are not under it. Of what the elements show, only inline code has a group that leaves the color of
---the text to them.
---@param ctx rubric.render.Context
---@param marks rubric.elements.tables.Mark[]
---@param colored boolean Neovim's tree-sitter highlighting is on in the buffer
---@return rubric.elements.tables.Mark[]
local function with_code_color(ctx, marks, colored)
  if not colored then
    return marks
  end
  local out = {}
  for _, mark in ipairs(marks) do
    if mark[2].hl_group and mark[2].hl_group == ctx.config.inline_code.highlight then
      out[#out + 1] = { mark[1], { end_col = mark[2].end_col, hl_group = "@markup.raw.markdown_inline" } }
    end
    out[#out + 1] = mark
  end
  return out
end

---The lines of a table for the scroll view, its borders included.
---@param ctx rubric.render.Context
---@param tbl rubric.tables.Table
---@param measured rubric.elements.tables.Measured of `tbl`
---@param colored boolean Neovim's tree-sitter highlighting is on in the buffer
---@return rubric.scroll.Line[]
local function lines_of(ctx, tbl, measured, colored)
  local config, widths = ctx.config.tables, measured.widths
  local compose = require("rubric.cut").compose
  local before, before_border = chunks_before(ctx, tbl, measured.indent)
  local top, bottom = outer_borders(config.border, widths)
  local buf_lines = vim.api.nvim_buf_get_lines(ctx.buf, tbl.first, tbl.last + 1, false)
  ---@type rubric.scroll.Line[]
  local lines = { { before = before_border, chunks = { { top, config.highlight } } } }
  for _, row in ipairs(tbl.rows) do
    ---@type rubric.cut.Chunk[]
    local chunks
    if row.kind == "delimiter" then
      local border = config.border
      chunks = { { horizontal(widths, border.left, border.horizontal, border.mid, border.right), config.highlight } }
    else
      local size = measured.sizes[row.row]
      local marks = layout_row(config, tbl, size, widths)
      vim.list_extend(marks, with_code_color(ctx, size.marks, colored))
      chunks = compose(buf_lines[row.row - tbl.first + 1], row.col, row.end_col, marks)
    end
    lines[#lines + 1] = { row = row.row, before = before[row.row] or {}, chunks = chunks }
  end
  lines[#lines + 1] = { before = before_border, chunks = { { bottom, config.highlight } } }
  return lines
end

---Give a table that does not fit a window that wraps its lines to the scroll view, or leave it as
---text: when that is off, or there is no room for a useful part of the table.
---@param ctx rubric.render.Context
---@param reading rubric.elements.tables.Reading
---@param measured rubric.elements.tables.Measured of its table
---@param limit integer screen columns of the narrowest window that wraps the buffer's lines
local function scroll_table(ctx, reading, measured, limit)
  local total, room = measured.width - measured.indent, limit - measured.indent
  if not ctx.config.scroll.enabled or room < math.min(total, require("rubric.scroll").MIN_WIDTH) then
    return
  end
  local tbl = reading.tbl
  -- A table that reaches into two contexts is shown as a whole, once.
  ctx:shared("table:" .. tbl.first, function()
    if not ctx:can_scroll(tbl.first, tbl.last) then
      return false
    end
    local colored = vim.treesitter.highlighter.active[ctx.buf] ~= nil
    local block = reading.block
    if not block or block.measured ~= measured or block.colored ~= colored then
      block = { measured = measured, colored = colored, lines = lines_of(ctx, tbl, measured, colored) }
      reading.block = block
    end
    ctx:scroll({ first = tbl.first, last = tbl.last, lines = block.lines, total = total, width = room })
    return true
  end)
end

---Draw the rows of a table that are the context's. One that would not fit a window that wraps goes to
---the scroll view, and one that is malformed in a way that cannot be drawn straight is left as text.
---@param ctx rubric.render.Context
---@param reading rubric.elements.tables.Reading
---@param measured rubric.elements.tables.Measured of its table
---@param limit integer|nil screen columns of the narrowest window that wraps the buffer's lines
local function render_table(ctx, reading, measured, limit)
  if not measured.drawable then
    return
  end
  if limit and (measured.width > limit or measured.flow > limit) then
    scroll_table(ctx, reading, measured, limit)
    return
  end
  local tbl = reading.tbl
  local config = ctx.config.tables
  local widths = measured.widths

  for _, row in ipairs(tbl.rows) do
    if ctx:in_range(row.row) and row.row ~= ctx.reveal then
      local marks
      if row.kind == "delimiter" then
        marks = layout_delimiter(config, row, ctx:line(row.row), widths)
      else
        marks = layout_row(config, tbl, measured.sizes[row.row], widths)
      end
      for _, mark in ipairs(marks) do
        ctx:mark(row.row, mark[1], mark[2])
      end
    end
  end

  -- The top and bottom borders are lines of their own: they hide nothing, so they stay when the
  -- cursor is on the first or last row. They scroll sideways with the text of a window that
  -- does not wrap.
  local pad = { (" "):rep(measured.indent) }
  local top, bottom = outer_borders(config.border, widths)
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

---Whether tables are drawn in a buffer now: they are enabled, the buffer does not keep the conceals
---of Neovim's own Markdown highlighting (see `M.render()`), and the border fits. The one place
---that decides it, for the drawing and for the rows to parse.
---@param config rubric.Config
---@param keeps_conceals boolean|nil
---@return boolean
local function draws_tables(config, keeps_conceals)
  return config.tables.enabled and not keeps_conceals and border_fits(config.tables.border)
end

---Whether `tbl` has a row between `first` and `last` (exclusive). Its node may reach further.
---@param tbl rubric.tables.Table
---@param first integer
---@param last integer
---@return boolean
local function has_row_in(tbl, first, last)
  return tbl.first < last and tbl.last >= first
end

---Draw the tables that have a row between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
local function draw(ctx)
  local nodes = require("rubric.tables").nodes(ctx.root, ctx.buf, ctx.first, ctx.last)
  if #nodes == 0 then
    return
  end
  local limit = require("rubric.util").wrap_width(ctx.buf)
  local of_buf = kept_of(ctx.buf, ctx.config)
  for _, node in ipairs(nodes) do
    local reading = reading_of(ctx, of_buf, node)
    if has_row_in(reading.tbl, ctx.first, ctx.last) then
      render_table(ctx, reading, measured_of(ctx, of_buf, reading), limit)
    end
  end
end

---The rows whose inline elements must be parsed to draw the rows `first` to `last` (exclusive):
---these, and the rows not measured yet of each table that reaches into them. The width of a column
---goes by the cells of every row, however far from the windows. `first` and `last` as given while
---no table is drawn in `buf`: no row is measured then.
---@param root TSNode root of the `markdown` tree of `buf`
---@param buf integer
---@param first integer 0-based
---@param last integer 0-based, exclusive
---@param keeps_conceals boolean|nil the buffer keeps the conceals of Neovim's own Markdown highlighting
---@return integer first
---@return integer last exclusive
function M.widen(root, buf, first, last, keeps_conceals)
  local from, to = first, last
  local config = require("rubric.config").get()
  if not draws_tables(config, keeps_conceals) then
    return from, to
  end
  local nodes = require("rubric.tables").nodes(root, buf, first, last)
  if #nodes == 0 then
    return from, to
  end
  local of_buf = kept_of(buf, config)
  for _, node in ipairs(nodes) do
    local reading = reading_of({ buf = buf, root = root }, of_buf, node)
    if reading.from and reading.to and has_row_in(reading.tbl, first, last) then
      from, to = math.min(from, reading.from), math.max(to, reading.to + 1)
    end
  end
  return from, to
end

---Draw the tables that have a row between `ctx.first` and `ctx.last`. None in a buffer that
---keeps the conceals of Neovim's own Markdown highlighting (one that only floating windows show, as
---those of LSP hover and of diagnostics): the cells are measured without those conceals, and such a
---window is as high as its lines, with no room for the border lines.
---@param ctx rubric.render.Context
function M.render(ctx)
  if not draws_tables(ctx.config, ctx.keeps_conceals) then
    return
  end
  if vim.api.nvim_get_current_buf() == ctx.buf then
    draw(ctx)
  else
    -- The width of a tab is measured with strdisplaywidth(), which takes 'tabstop' from the current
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
