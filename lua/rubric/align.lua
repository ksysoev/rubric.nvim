---@brief Table auto-align: rewrite the source of a pipe table so that its pipes line up. Every
--- cell is padded to the display width of its column, the delimiter row is widened to match and
--- keeps its alignment colons, missing pipes and cells are added. It runs when insert mode is left
--- with the cursor in a table (the `tables.auto_align` option) and from :Rubric table align.
--- The tables are read with the model (lua/rubric/tables.lua), from a tree parsed now. Only the
--- text between the cells is written, so the cells keep their marks; a long table is written as a
--- whole, and its marks are put back. See |rubric-table-align|.

local M = {}

---A piece of a line to replace.
---@class rubric.align.Edit
---@field col integer first column replaced, 0-based, in bytes
---@field end_col integer column after the last one replaced
---@field text string

---Where a cell is in the aligned text of its row.
---@class rubric.align.Cell
---@field col integer byte column its text starts at
---@field len integer bytes of its text

---The aligned text of a row, and how to get there from the text it has.
---@class rubric.align.Layout
---@field text string the aligned text of the row
---@field edits rubric.align.Edit[] what to replace in the row's text, from left to right; empty when it is aligned
---@field pipes integer[] byte column of each separator in the aligned text: the leading one, then the one after each cell
---@field cells rubric.align.Cell[] per column

---The cell of the delimiter row for a column `width` wide: dashes over the column and the space
---on each side of it, with the colons of its alignment.
---@param align rubric.tables.Align
---@param width integer
---@return string
local function delimiter_cell(align, width)
  if align == "left" then
    return ":" .. ("-"):rep(width + 1)
  elseif align == "right" then
    return ("-"):rep(width + 1) .. ":"
  elseif align == "center" then
    return ":" .. ("-"):rep(width) .. ":"
  end
  return ("-"):rep(width + 2)
end

---Lay out a row of `tbl`: `<prefix>| cell | cell |`, with each cell padded to the width of its
---column by the column's alignment, and an empty cell for each column the row lacks. The prefix
---(indentation, the marks of a quote, a list marker) is kept as it is; whitespace after the row
---is dropped, but for a carriage return that ends the line (the text of a file with CRLF line
---ends, read as one with LF). The text of the cells stays in place: the edits replace what is between them, so a
---row that is aligned has none. The delimiter row has no text to keep, and is one edit.
---@param tbl rubric.tables.Table
---@param row rubric.tables.Row
---@param line string the text of the row
---@param widths integer[] the width of each column
---@return rubric.align.Layout
local function lay_out(tbl, row, line, widths)
  local tables = require("rubric.tables")
  ---@type rubric.align.Layout
  local layout = { text = "", edits = {}, pipes = {}, cells = {} }
  local parts = { line:sub(1, row.col) }
  -- Bytes of the aligned text so far.
  local length = row.col
  -- Where the line ends, before the carriage return it may end with.
  local stop = #line - (line:sub(-1) == "\r" and 1 or 0)

  ---@param text string
  local function keep(text)
    parts[#parts + 1] = text
    length = length + #text
  end
  ---The text between the columns `from` and `to` of the line becomes `text`.
  ---@param from integer
  ---@param to integer
  ---@param text string
  local function put(from, to, text)
    if line:sub(from + 1, to) ~= text then
      layout.edits[#layout.edits + 1] = { col = from, end_col = to, text = text }
    end
    keep(text)
  end

  if row.kind == "delimiter" then
    local text = "|"
    layout.pipes[1] = length
    for column = 1, tbl.columns do
      local cell = delimiter_cell(tbl.aligns[column], widths[column])
      layout.cells[column] = { col = length + #text, len = #cell }
      text = text .. cell .. "|"
      layout.pipes[column + 1] = length + #text - 1
    end
    put(row.col, stop, text)
    keep(line:sub(stop + 1))
    layout.text = table.concat(parts)
    return layout
  end

  -- What stands between the text of the last cell and that of the next one: the padding of
  -- both, and the separator.
  local gap = "|"
  layout.pipes[1] = length
  -- The column after the text of the last cell: where the gap starts in the line.
  local from = row.col
  for column = 1, tbl.columns do
    local cell = row.cells[column]
    local text = cell and cell.text or ""
    local width = widths[column]
    local left, right = 0, width
    -- An empty cell has no text to place: its column is all padding.
    if text ~= "" then
      left, right = tables.padding(tbl.aligns[column], width - vim.fn.strdisplaywidth(text))
    end
    gap = gap .. " " .. (" "):rep(left)
    -- An empty cell is part of the gap between the texts around it.
    if cell and text ~= "" then
      put(from, cell.col, gap)
      layout.cells[column] = { col = length, len = #text }
      keep(text)
      from = cell.end_col
      gap = ""
    else
      layout.cells[column] = { col = length + #gap, len = 0 }
    end
    gap = gap .. (" "):rep(right) .. " |"
    layout.pipes[column + 1] = length + #gap - 1
  end
  put(from, stop, gap)
  keep(line:sub(stop + 1))
  layout.text = table.concat(parts)
  return layout
end

---The layout of each row of `tbl`.
---@param tbl rubric.tables.Table
---@param lines string[] the text of each row of `tbl.rows`, in their order
---@return rubric.align.Layout[]
local function lay_out_rows(tbl, lines)
  local widths = require("rubric.tables").widths(tbl)
  local layouts = {}
  for index, row in ipairs(tbl.rows) do
    layouts[index] = lay_out(tbl, row, lines[index] or "", widths)
  end
  return layouts
end

---The aligned text of each row of `tbl`. A column is as wide as the widest of its cells in the
---header and the body rows, by the display width of the cell's text as it is written (a CJK
---character or an emoji is two columns), and one column at least.
---@param tbl rubric.tables.Table
---@param lines string[] the text of each row of `tbl.rows`, in their order
---@return string[] aligned the new text of each row, in the same order
function M.format(tbl, lines)
  local aligned = {}
  for index, layout in ipairs(lay_out_rows(tbl, lines)) do
    aligned[index] = layout.text
  end
  return aligned
end

---The column in the aligned text of a row for the cursor at the byte column `col` of the text
---it had. In the text of a cell: the same cell, at the same offset in its text. In the padding
---of a cell, or in an empty cell: where the text of the cell starts. On a separator: on it.
---Before the row (indentation, the marks of a quote, a list marker): unchanged. After the row:
---the end of the line.
---@param row rubric.tables.Row the row as it was read
---@param layout rubric.align.Layout
---@param col integer
---@return integer
local function cursor_col(row, layout, col)
  if col < row.col then
    return col
  end
  if col >= row.end_col then
    return #layout.text
  end
  for index, pipe in ipairs(row.pipes) do
    if pipe == col then
      -- The aligned row always has its leading separator.
      return layout.pipes[row.leading and index or index + 1]
    end
  end
  for column, cell in ipairs(row.cells) do
    if col >= cell.from and col < cell.to then
      local new = layout.cells[column]
      if col >= cell.col and col < cell.end_col then
        -- The text of a delimiter cell is written anew, and may be shorter.
        return new.col + math.min(col - cell.col, math.max(new.len - 1, 0))
      end
      return new.col
    end
  end
  return col
end

---@type vim.treesitter.Query|nil
local table_query

---Whether the rows of `tbl` are still one table that can be read whole once they have the text
---of `layouts`. The aligned rows are parsed as a text of their own, without what stands before each
---row, and with other text in the rows tree-sitter cannot read.
---@param tbl rubric.tables.Table
---@param layouts rubric.align.Layout[] of the rows of `tbl`, in their order
---@return boolean
local function stays_readable(tbl, layouts)
  local text = {}
  for index, row in ipairs(tbl.rows) do
    text[index] = layouts[index].text:sub(row.col + 1)
  end
  local tables = require("rubric.tables")
  local source = tables.source(tables.fill_rows(text) or text)
  local parsed, trees = pcall(function()
    return vim.treesitter.get_string_parser(source, "markdown"):parse()
  end)
  if not parsed or type(trees) ~= "table" or not trees[1] then
    return false
  end
  local root = trees[1]:root()
  if root:has_error() then
    return false
  end
  table_query = table_query or vim.treesitter.query.parse("markdown", "(pipe_table) @table")
  ---@type TSNode|nil
  local found
  for _, node in table_query:iter_captures(root, source) do
    if found then
      return false
    end
    found = node
  end
  if not found then
    return false
  end
  -- The same rows, in the same order: a row read as text, or as the start of another table, is
  -- not among them.
  local kinds = { pipe_table_header = "header", pipe_table_delimiter_row = "delimiter", pipe_table_row = "row" }
  local index = 0
  for child in found:iter_children() do
    local kind = kinds[child:type()]
    if kind then
      index = index + 1
      if not tbl.rows[index] or tbl.rows[index].kind ~= kind then
        return false
      end
    end
  end
  return index == #tbl.rows
end

---A row to align.
---@class rubric.align.Change
---@field row rubric.tables.Row the row as it was read
---@field layout rubric.align.Layout

---The root of a `markdown` tree of `buf` that is up to date with its text. When the buffer has
---table rows tree-sitter cannot read, the tree is that of a text with other ones in their place
---(tables.fill_rows()). A buffer rubric renders has a parser, which only parses what changed. Any other buffer is parsed from its text:
---a buffer parser made for it here would stay with the buffer, with nothing to drop it.
---@param buf integer
---@return TSNode|nil root
---@return string|nil err
function M.root(buf)
  local render, tables = require("rubric.render"), require("rubric.tables")
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local filled = tables.fill_rows(lines)
  if not filled and require("rubric.attach").is_enabled(buf) then
    local root = render.root(buf)
    if root then
      return root
    end
  end
  local ok, err = render.parsers_ok()
  if not ok then
    return nil, err
  end
  local text = tables.source(filled or lines)
  local parsed, trees = pcall(function()
    return vim.treesitter.get_string_parser(text, "markdown"):parse()
  end)
  if not parsed or type(trees) ~= "table" or not trees[1] then
    require("rubric.log").warn("align: parsing buffer %d failed: %s", buf, tostring(trees))
    return nil, "cannot parse the buffer"
  end
  return trees[1]:root()
end

---The layout of each row of `tbl`, with the text the rows have in `buf`, and the rows whose text
---changes.
---@param buf integer
---@param tbl rubric.tables.Table
---@return rubric.align.Layout[] layouts
---@return rubric.align.Change[] changed
local function lay_out_table(buf, tbl)
  local lines = {}
  for index, row in ipairs(tbl.rows) do
    lines[index] = vim.api.nvim_buf_get_lines(buf, row.row, row.row + 1, false)[1] or ""
  end
  local layouts = lay_out_rows(tbl, lines)
  local changed = {}
  for index, layout in ipairs(layouts) do
    if #layout.edits > 0 then
      changed[#changed + 1] = { row = tbl.rows[index], layout = layout }
    end
  end
  return layouts, changed
end

---The rows to align of the tables of `buf` that have a row between the rows `first` and `last`
---(exclusive). A table tree-sitter could not read whole (`broken`) is left alone: its rows are
---not all known. So is one that could not be read whole once aligned (stays_readable()).
---@param buf integer
---@param first integer 0-based
---@param last integer 0-based, exclusive
---@return rubric.align.Change[][]|nil changes the rows whose text changes, by table; nil with `err`
---@return string|nil err
local function find_changes(buf, first, last)
  local root, err = M.root(buf)
  if not root then
    return nil, err or "cannot parse the buffer"
  end
  local changes = {}
  local readable = false
  for _, tbl in ipairs(require("rubric.tables").find(root, buf, first, last)) do
    if not tbl.broken then
      readable = true
      local layouts, changed = lay_out_table(buf, tbl)
      if #changed > 0 and stays_readable(tbl, layouts) then
        changes[#changes + 1] = changed
      end
    end
  end
  if not readable then
    return nil, "no table to align"
  end
  return changes
end

---The most edits made one by one. Neovim passes each edit to every syntax tree of the buffer, and a
---table has one for each cell: with 3000 cells an edit takes about 2 ms, and as long again when it is
---undone. More edits than this are made as one for each table.
local MAX_EDITS = 50

---The column the byte column `col` of a row has once `edits` are made. In replaced text: the end of
---the new text.
---@param edits rubric.align.Edit[]
---@param col integer
---@param stay? boolean stay before text that is inserted at `col`
---@return integer
local function moved_col(edits, col, stay)
  local delta = 0
  for _, edit in ipairs(edits) do
    if col < edit.col or (col == edit.col and (stay or edit.end_col > col)) then
      break
    elseif col < edit.end_col then
      return edit.col + delta + #edit.text
    end
    delta = delta + #edit.text - (edit.end_col - edit.col)
  end
  return col + delta
end

---Make the edits of the row of `change` one by one. Neovim moves the marks on the text between them.
---@param buf integer
---@param change rubric.align.Change
local function write_row(buf, change)
  -- From right to left: the columns of the edits still to make stay as they were read.
  local row, edits = change.row.row, change.layout.edits
  for index = #edits, 1, -1 do
    local edit = edits[index]
    vim.api.nvim_buf_set_text(buf, row, edit.col, row, edit.end_col, { edit.text })
  end
end

---Set an extmark again from its details, as nvim_buf_get_extmarks() gives them. Of several highlight
---groups they have one only.
---@param buf integer
---@param id integer
---@param row integer
---@param col integer
---@param details table
---@param changes? table<string, any> other values for some of them
local function set_extmark(buf, id, row, col, details, changes)
  local opts = vim.tbl_extend("force", details, { id = id, strict = false }, changes or {})
  opts.ns_id = nil
  if opts.virt_text_pos == "win_col" then
    -- The column (`virt_text_win_col`) says it.
    opts.virt_text_pos = nil
  end
  vim.api.nvim_buf_set_extmark(buf, details.ns_id, row, col, opts)
end

---Whether an extmark is not one to put back. An invalid mark is not shown: its text is gone. A sign
---of sign_place() is no extmark to the API.
---@param details table
---@return boolean
local function is_left_out(details)
  return details.invalid or details.sign_name ~= nil
end

---Keep an extmark that Neovim deletes when its text is replaced: it is then told from one its plugin
---deletes. put_back_extmark() sets it as it was.
---@param buf integer
---@param mark table the extmark, as nvim_buf_get_extmarks() gives it, with its details
local function hold_extmark(buf, mark)
  local details = mark[4]
  if details.invalidate and details.undo_restore == false and not is_left_out(details) then
    set_extmark(buf, mark[1], mark[2], mark[3], details, { undo_restore = true })
  end
end

---What an extmark shows: its details without its place, and without what hold_extmark() and the edit
---change.
---@param details table
---@return table
local function shown(details)
  local rest = vim.tbl_extend("force", {}, details)
  rest.end_row, rest.end_col, rest.invalid, rest.undo_restore = nil, nil, nil, nil
  return rest
end

---Put an extmark back on its text, after the rows it is on were replaced. One that its plugin deleted
---or set anew when it was told of the edit is left as it is.
---@param buf integer
---@param mark table the extmark before that, as nvim_buf_get_extmarks() gives it, with its details
---@param edits table<integer, rubric.align.Edit[]> what changed in the rows, by row
---@param places integer[][] where the edit moves the extmarks in the rows: their start and their end
local function put_back_extmark(buf, mark, edits, places)
  local id, row, col, details = mark[1], mark[2], mark[3], mark[4]
  if is_left_out(details) then
    return
  end
  local now = vim.api.nvim_buf_get_extmark_by_id(buf, details.ns_id, id, { details = true })
  local place = { now[1], now[2] }
  local moved = vim.deep_equal(place, places[1]) or vim.deep_equal(place, places[2])
  if not (moved or vim.deep_equal(place, { row, col })) or not vim.deep_equal(shown(now[3]), shown(details)) then
    return
  end
  local end_col = details.end_col
  if details.end_row and end_col then
    end_col = moved_col(edits[details.end_row] or {}, end_col, not details.end_right_gravity)
  end
  col = moved_col(edits[row] or {}, col, details.right_gravity == false)
  set_extmark(buf, id, row, col, details, { end_col = end_col })
end

---The edit write_locked() makes: the arguments of nvim_buf_set_text().
---@type table|nil
local locked_edit

---Make the edit of write_block(). It is run by a command, which can have the modifier |:lockmarks|.
function M.write_locked()
  local edit = locked_edit
  locked_edit = nil
  if edit then
    vim.api.nvim_buf_set_text(unpack(edit))
  end
end

---Write the rows of `changes`, all of one table, as one edit, from the first of them to the last.
---The marks that have a line (a-z, `'^`, `'<`, the change list) stay as they are. The extmarks and signs
---of all plugins in these rows are moved away from their text, or deleted, and are put back where it
---is now. That cannot be done for an undo or a redo. Undo puts them back by itself, but for signs of
---sign_place() and extmarks made not to be (`undo_restore`); redo puts back none.
---@param buf integer
---@param changes rubric.align.Change[] in the order of their rows
local function write_block(buf, changes)
  local api = vim.api
  local first, last = changes[1].row.row, changes[#changes].row.row
  local lines = api.nvim_buf_get_lines(buf, first, last + 1, false)
  local last_len = #lines[#lines]
  ---@type table<integer, rubric.align.Edit[]>
  local edits = {}
  for _, change in ipairs(changes) do
    edits[change.row.row] = change.layout.edits
    lines[change.row.row - first + 1] = change.layout.text
  end

  local extmarks = api.nvim_buf_get_extmarks(
    buf,
    -1,
    { first, 0 },
    { last, last_len },
    { details = true, overlap = true }
  )
  local signs = vim.fn.sign_getplaced(buf, { group = "*" })[1].signs

  -- A mark that cannot be set again must not keep the others, and the cursor, from their place.
  ---@param what string
  ---@param set fun(...)
  ---@param ... any
  local function try(what, set, ...)
    local ok, err = pcall(set, ...)
    if not ok then
      require("rubric.log").debug("align: buffer %d: %s not set again: %s", buf, what, err)
    end
  end
  for _, mark in ipairs(extmarks) do
    try("extmark", hold_extmark, buf, mark)
  end

  -- The number of lines stays, so the marks need no moving: Neovim would drop those of replaced lines.
  locked_edit = { buf, first, 0, last, last_len, lines }
  api.nvim_cmd({ cmd = "lua", args = { "require('rubric.align').write_locked()" }, mods = { lockmarks = true } }, {})

  ---The edit deletes the signs: one that is there was placed again by its plugin.
  ---@param sign table
  ---@return boolean
  local function is_placed(sign)
    return #vim.fn.sign_getplaced(buf, { group = sign.group, id = sign.id })[1].signs > 0
  end
  local places = { { first, 0 }, { last, #lines[#lines] } }
  for _, mark in ipairs(extmarks) do
    try("extmark", put_back_extmark, buf, mark, edits, places)
  end
  for _, sign in ipairs(signs) do
    -- The sign of an extmark has no name.
    if sign.name ~= "" and sign.lnum > first and sign.lnum <= last + 1 and not is_placed(sign) then
      local opts = { lnum = sign.lnum, priority = sign.priority }
      -- It fails when the sign is defined no more.
      try("sign", vim.fn.sign_place, sign.id, sign.group, sign.name, buf, opts)
    end
  end
end

---Write `changes` to `buf`, as one change, and keep the cursor of each window in its cell (see
---cursor_col()). The number of lines stays, so no window scrolls.
---@param buf integer
---@param changes rubric.align.Change[][] by table
local function apply(buf, changes)
  local count = 0
  ---@type table<integer, rubric.align.Change>
  local by_row = {}
  for _, changed in ipairs(changes) do
    for _, change in ipairs(changed) do
      count = count + #change.layout.edits
      by_row[change.row.row] = change
    end
  end
  local as_block = count > MAX_EDITS

  -- Edits made one by one also move the cursors of the other windows.
  local current = vim.api.nvim_get_current_win()
  ---@type table<integer, integer[]>
  local cursors = {}
  for _, win in ipairs(as_block and vim.fn.win_findbuf(buf) or { current }) do
    if vim.api.nvim_win_get_buf(win) == buf then
      local cursor = vim.api.nvim_win_get_cursor(win)
      local change = by_row[cursor[1] - 1]
      if change then
        cursors[win] = { cursor[1], cursor_col(change.row, change.layout, cursor[2]) }
      end
    end
  end

  for _, changed in ipairs(changes) do
    if as_block and #changed > 0 then
      write_block(buf, changed)
    else
      for _, change in ipairs(changed) do
        write_row(buf, change)
      end
    end
  end

  for win, cursor in pairs(cursors) do
    -- A column past the end of the line is the last one in Normal mode.
    vim.api.nvim_win_set_cursor(win, cursor)
  end
end

---Align `tbl`, as it was read from `buf` just now, whatever tree-sitter makes of the result. The
---cursor of the current window stays in its cell.
---@param buf integer
---@param tbl rubric.tables.Table
---@return rubric.align.Layout[] layouts the layout of each of its rows
function M.align_table(buf, tbl)
  local layouts, changed = lay_out_table(buf, tbl)
  apply(buf, { changed })
  return layouts
end

---Align the tables of `buf` that have a row in the lines `first` to `last`, as one change (one
---undo step). A table that is aligned already is not written, and a table tree-sitter could not
---read whole is left alone. The cursor of the current window stays in its cell, at the same
---offset in the cell's text.
---@param buf integer 0 for the current buffer
---@param first integer first line, 1-based
---@param last integer last line, inclusive
---@return integer|nil count the number of tables that changed; nil with `err`
---@return string|nil err
function M.align(buf, first, last)
  if buf == 0 then
    buf = vim.api.nvim_get_current_buf()
  end
  if not vim.bo[buf].modifiable then
    return nil, "buffer is not modifiable"
  end
  local changes, err = find_changes(buf, first - 1, last)
  if not changes then
    return nil, err
  end
  apply(buf, changes)
  return #changes
end

---Align the table that has the row `row` of `buf`, if there is one and it is not aligned yet.
---@param buf integer the current buffer
---@param row? integer 0-based; default: the cursor's row
local function align_at(buf, row)
  local win = vim.api.nvim_get_current_win()
  if not vim.bo[buf].modifiable or vim.api.nvim_win_get_buf(win) ~= buf then
    return
  end
  row = row or vim.api.nvim_win_get_cursor(win)[1] - 1
  -- A row given by the caller may be gone by now: it then has no line, and so no pipe.
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  -- Every row of a pipe table has a pipe: most lines are done here, before anything is parsed.
  if not line:find("|", 1, true) then
    return
  end
  local changes, err = find_changes(buf, row, row + 1)
  if not changes then
    require("rubric.log").debug("align: buffer %d, line %d: %s", buf, row + 1, err)
    return
  end
  if #changes == 0 then
    return
  end
  -- Setting 'undolevels', to the value it has, closes the undo block (`:h undo-break`): what was
  -- typed and the alignment are then two undo steps. Without it `u` would take both, and an
  -- automatic rewrite could not be undone without losing the typed text. The buffer's value is
  -- read and written as it is, so one that is not set stays so.
  vim.bo[buf].undolevels = vim.bo[buf].undolevels
  apply(buf, changes)
end

---Insert (or Replace) mode was left for Normal mode in `buf`, the current buffer: align the table
---the cursor is in, when `tables.auto_align` is set. With `row`, the table that has that row:
---for a caller that aligns later, when the cursor may have left the table. It never reports an
---error: a failure goes to the log.
---@param buf integer
---@param row? integer 0-based; default: the cursor's row
function M.on_insert_leave(buf, row)
  if not require("rubric.config").get().tables.auto_align then
    return
  end
  local ok, err = pcall(align_at, buf, row)
  if not ok then
    require("rubric.log").error("align: buffer %d: %s", buf, tostring(err))
  end
end

return M
