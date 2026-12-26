---@brief The model of a pipe table: its rows, cells, column alignment and column widths, read
--- from the `markdown` tree. It draws nothing and knows nothing of extmarks: the renderer
--- (lua/rubric/elements/tables.lua) and anything that edits a table read the same model.

local M = {}

local QUERY = "(pipe_table) @table"

-- What may stand right before or after a table and shows that tree-sitter did not read all of it:
-- another table, a parse error, a row outside any table.
local AROUND_QUERY = "(pipe_table) @table (pipe_table_row) @row (ERROR) @error"

---@type table<string, rubric.tables.RowKind>
local ROW_KINDS = {
  pipe_table_header = "header",
  pipe_table_delimiter_row = "delimiter",
  pipe_table_row = "row",
}

---@alias rubric.tables.RowKind "header"|"delimiter"|"row"
---@alias rubric.tables.Align "left"|"center"|"right"|"none"

---A cell: the text between two separators, without the whitespace around it.
---@class rubric.tables.Cell
---@field from integer byte column after the separator before the cell (the row's start without one)
---@field to integer byte column of the separator after the cell (the row's end without one)
---@field col integer byte column the content starts at (`from` for an empty cell)
---@field end_col integer byte column after the content (`col` for an empty cell)
---@field text string the content

---@class rubric.tables.Row
---@field row integer buffer row, 0-based
---@field kind rubric.tables.RowKind
---@field col integer byte column the row starts at: its first non-blank character, after the indentation of a list and the marks of a quote
---@field end_col integer byte column after the row's last non-blank character
---@field pipes integer[] byte columns of the `|` separators, as tree-sitter reads them (`\|` is not one)
---@field cells rubric.tables.Cell[]
---@field leading boolean the row starts with a separator
---@field trailing boolean the row ends with a separator

---@class rubric.tables.Table
---@field first integer first row, 0-based
---@field last integer last row, inclusive
---@field rows rubric.tables.Row[] the header, the delimiter row, then the body rows
---@field aligns rubric.tables.Align[] per column, from the delimiter row
---@field columns integer the largest number of cells of any row
---@field broken boolean the table has a parse error, lacks its header or delimiter row, or is not all of the table as it is written (see read())

---@type vim.treesitter.Query|nil
local query

local function get_query()
  if not query then
    query = vim.treesitter.query.parse("markdown", QUERY)
  end
  return query
end

---@type vim.treesitter.Query|nil
local around_query

local function get_around_query()
  if not around_query then
    around_query = vim.treesitter.query.parse("markdown", AROUND_QUERY)
  end
  return around_query
end

---The row of the last row node of a `pipe_table` node, or nil when it has none. Not the node's
---end: the node ends where the next block starts.
---@param node TSNode a pipe_table
---@return integer|nil
local function last_row_of(node)
  local last
  for child in node:iter_children() do
    if ROW_KINDS[child:type()] then
      last = (child:range())
    end
  end
  return last
end

---Whether the rows `first` to `last` are not all of the table of `node` as it is written: its
---next row is one tree-sitter could not read into it, or another table starts or ends right at
---it. A row of empty cells after the first body row ends the table in a parse error, and a body
---row of dashes (`| - | - |`) is read as the delimiter row of a second table, with the row before
---it as its header.
---@param buf integer
---@param node TSNode a pipe_table
---@param first integer
---@param last integer
---@return boolean
local function is_cut(buf, node, first, last)
  local captures = get_around_query().captures
  local root = node:tree():root()
  for id, other in get_around_query():iter_captures(root, buf, math.max(first - 1, 0), last + 2) do
    local kind, start_row = captures[id], (other:range())
    if kind == "error" then
      if start_row == last + 1 then
        return true
      end
    elseif kind == "row" then
      local parent = other:parent()
      if start_row == last + 1 and not (parent and parent:type() == "pipe_table") then
        return true
      end
    elseif not other:equal(node) and (start_row == last + 1 or last_row_of(other) == first - 1) then
      -- Tables next to each other in different containers (two list items, a quote and the text
      -- after it) are whole tables.
      local parent, other_parent = node:parent(), other:parent()
      if not (parent and other_parent) or parent:equal(other_parent) then
        return true
      end
    end
  end
  return false
end

---The cell between the byte columns `from` and `to` of `line`.
---@param line string
---@param from integer
---@param to integer
---@return rubric.tables.Cell
local function read_cell(line, from, to)
  to = math.max(from, to)
  local region = line:sub(from + 1, to)
  local text = vim.trim(region)
  if text == "" then
    return { from = from, to = to, col = from, end_col = from, text = "" }
  end
  local col = from + #region:match("^%s*")
  return { from = from, to = to, col = col, end_col = col + #text, text = text }
end

---The byte columns of the `|` separators of `text`. An escaped pipe (`\\|`) is not one.
---@param text string
---@return integer[]
local function separators(text)
  local pipes = {}
  for pipe in text:gsub("\\%p", "xx"):gmatch("()|") do
    pipes[#pipes + 1] = pipe - 1
  end
  return pipes
end

---`text` with `char` in place of the byte at the byte column `col`.
---@param text string
---@param col integer
---@param char string
---@return string
local function put_char(text, col, char)
  return text:sub(1, col) .. char .. text:sub(col + 2)
end

---The number of cells of a row.
---@param text string the row
---@return integer
local function count_cells(text)
  local pipes = separators(text)
  local leading = text:find("^%s*|") and 1 or 0
  local trailing = #pipes > leading and not text:find("%S", pipes[#pipes] + 2) and 1 or 0
  return #pipes + 1 - leading - trailing
end

---Whether a code span of `text` has two pipes next to each other (`a || b`). They separate cells, as
---any pipe does, but are most likely meant as code: such a row is not made readable, so that
---aligning its table does not write into the code.
---@param text string
---@return boolean
local function has_pipes_in_code(text)
  for _, code in text:gmatch("(`+)(.-)%1") do
    if code:find("||", 1, true) then
      return true
    end
  end
  return false
end

---A body row without separators right next to each other: a space stands for all but the first of
---them. It has fewer cells then, which tree-sitter allows in a body row.
---@param text string the row
---@return string
local function split_pipes(text)
  local pipes = separators(text)
  for index = 2, #pipes do
    if pipes[index] == pipes[index - 1] + 1 then
      text = put_char(text, pipes[index], " ")
    end
  end
  return text
end

---A header with text in its first and its last cell, when these are written `||`. It keeps the
---number of its cells, which must be that of the delimiter row.
---@param text string the header
---@return string
local function fill_ends(text)
  if text:find("^||") then
    text = put_char(text, 0, "x")
  end
  local pipes = separators(text)
  local last = pipes[#pipes]
  if last and pipes[#pipes - 1] == last - 1 and not text:find("%S", last + 2) then
    text = put_char(text, last, "x")
  end
  return text
end

---Whether `line` may be a delimiter row: it has dashes, and else only colons and separators.
---@param line string|nil
---@return boolean
local function is_dashes(line)
  return line ~= nil and line:find("^[%s>]*[|:%s]*%-[|:%-%s]*$") ~= nil
end

---What stands before the text of a line: its indentation, the marks of quotes and list markers.
---@param line string
---@return string before
---@return integer quotes the number of quote marks
---@return integer marked bytes up to the end of the last list marker; 0 without one
local function read_prefix(line)
  local col, quotes, marked = #line:match("^%s*"), 0, 0
  while true do
    local quote = line:match("^>%s*", col + 1)
    local marker = line:match("^[-*+]%s+", col + 1) or line:match("^%d+[.)]%s+", col + 1)
    if quote then
      col, quotes = col + #quote, quotes + 1
    elseif marker then
      col = col + #marker
      marked = col
    else
      return line:sub(1, col), quotes, marked
    end
  end
end

---Whether `text`, a line without a pipe right below a row of a table, is a row of it too: it is not
---blank and starts no other block.
---@param text string the line without its prefix
---@return boolean
local function is_plain_row(text)
  return text:find("%S") ~= nil
    and not text:find("^#+%s")
    and not text:find("^```")
    and not text:find("^~~~")
    and not text:find("^<")
    and not text:find("^[-*_%s]+$")
end

---The lines of a buffer with other text in the table rows tree-sitter cannot read: a row of empty
---cells after the first body row is a parse error, a row of dashes (`| - | - |`) is read as the
---delimiter row of another table, and an empty cell needs a space (`| a ||`). A tree of the lines
---returned has all rows of the table, and the text of the cells keeps its place, so the nodes are
---where they would be in the buffer (only a row of empty cells changes its length). Read the table from the buffer with
---find(): it takes the cells from the buffer's lines.
---@param lines string[]
---@return string[]|nil filled nil when there is no such row
function M.fill_rows(lines)
  local filled
  -- The lines with a pipe right above, in the same quote and list item: how many, and whether a
  -- delimiter row is among them. `indent` is where the text of the list item starts, if any.
  -- `cells` is the number of cells of the line right above.
  local above, delimiter, depth, indent, cells = 0, false, 0, 0, 0
  for index, line in ipairs(lines) do
    local before, quotes, marked = read_prefix(line)
    local row = line:sub(#before + 1)
    local inside = marked == 0 and quotes == depth and #before >= indent
    if not row:find("|", 1, true) and delimiter and inside and is_plain_row(row) then
      cells = 1
    elseif not row:find("|", 1, true) or row:find("^#+%s") then
      -- What follows is no row of a table above it.
      above, delimiter, indent = 0, false, 0
    else
      if not inside then
        above, delimiter = 0, false
        indent = marked
      elseif above == 0 and quotes == 0 and #before > 1 then
        -- The table may be in a list item that starts above it: its text is indented by 2 at least.
        indent = 2
      end
      local new = row
      if row:find("^|[|%s]*$") then
        local _, pipes = row:gsub("|", "")
        new = "|" .. ("x|"):rep(math.max(pipes - 1, 1))
      elseif delimiter and is_dashes(row) then
        new = row:gsub("[:%-]", "x")
      end
      -- The first row of dashes with as many cells as the line above it is the delimiter row.
      local body = delimiter
      delimiter = delimiter or (above > 0 and is_dashes(row) and count_cells(row) == cells)
      cells = count_cells(row)
      if new:find("||", 1, true) and not has_pipes_in_code(new) then
        if body then
          new = split_pipes(new)
        elseif is_dashes(lines[index + 1]) then
          new = fill_ends(new)
        end
      end
      if new ~= row then
        filled = filled or vim.list_slice(lines)
        filled[index] = before .. new
      end
      above = above + 1
    end
    depth = quotes
  end
  return filled
end

---The text of the lines of a buffer, for a string parser. A NUL byte is a line break in a line
---Neovim returns: it is made one again, or the rows after it would be off.
---@param lines string[]
---@return string
function M.source(lines)
  local text = {}
  for index, line in ipairs(lines) do
    text[index] = line:gsub("\n", "\0")
  end
  return table.concat(text, "\n") .. "\n"
end

---Whether `node` and the next node are two tables with no line between them: rows of one table, of
---which tree-sitter read a row of dashes as another delimiter row.
---@param buf integer
---@param node TSNode|nil
---@param next TSNode|nil
---@return boolean
local function is_split(buf, node, next)
  if not node or not next or node:type() ~= "pipe_table" or next:type() ~= "pipe_table" then
    return false
  end
  local row = next:range()
  local line = vim.api.nvim_buf_get_lines(buf, math.max(row - 1, 0), row, false)[1] or ""
  return line:find("[^%s>]") ~= nil
end

---Whether the tables of `buf` between the rows `first` and `last` (exclusive) may have rows that
---can only be read from the text of fill_rows(). A parse error counts wherever it is: what follows it
---may be misread with no error of its own (a code fence that closes is taken for one that opens).
---@param root TSNode root of the `markdown` tree of `buf`
---@param buf integer
---@param first integer 0-based
---@param last integer 0-based, exclusive
---@return boolean
function M.needs_filling(root, buf, first, last)
  if root:has_error() then
    return true
  end
  for _, node in ipairs(M.nodes(root, buf, first, last)) do
    if is_split(buf, node:prev_named_sibling(), node) or is_split(buf, node, node:next_named_sibling()) then
      return true
    end
  end
  return false
end

---Read a row node. The cells are the text between the separators tree-sitter found, taken from
---the line: the range of a cell node holds some of the whitespace around the content.
---@param node TSNode a pipe_table_header, pipe_table_delimiter_row or pipe_table_row
---@param kind rubric.tables.RowKind
---@param line string the text of the row
---@return rubric.tables.Row
local function read_row(node, kind, line)
  local row, start_col = node:range()
  local end_col = #line - #line:match("%s*$")
  local col = math.min((line:find("%S", start_col + 1) or #line + 1) - 1, end_col)

  local pipes = {}
  for child in node:iter_children() do
    if not child:named() and child:type() == "|" then
      local _, pipe_col = child:range()
      pipes[#pipes + 1] = pipe_col
    end
  end
  -- The tree may be one of other text for such a row (fill_rows()): it lacks some separators.
  if line:find("||", col + 1, true) or line:find("^|[|%s]*$", col + 1) then
    pipes = separators(line)
  end

  local leading = pipes[1] == col
  -- A row that is one separator and nothing else (`|`) has it as its leading one.
  local trailing = #pipes > 0 and pipes[#pipes] + 1 == end_col and not (leading and #pipes == 1)
  local cells = {}
  local from = col
  for index, pipe in ipairs(pipes) do
    if not (index == 1 and leading) then
      cells[#cells + 1] = read_cell(line, from, pipe)
    end
    from = pipe + 1
  end
  if not trailing then
    cells[#cells + 1] = read_cell(line, from, end_col)
  end

  ---@type rubric.tables.Row
  return {
    row = row,
    kind = kind,
    col = col,
    end_col = end_col,
    pipes = pipes,
    cells = cells,
    leading = leading,
    trailing = trailing,
  }
end

---`read`, a row read before, as the row `row`: itself when it is still there, else a copy which
---shares its cells.
---@param read rubric.tables.Row
---@param row integer 0-based
---@return rubric.tables.Row
local function at_row(read, row)
  if read.row == row then
    return read
  end
  ---@type rubric.tables.Row
  return {
    row = row,
    kind = read.kind,
    col = read.col,
    end_col = read.end_col,
    pipes = read.pipes,
    cells = read.cells,
    leading = read.leading,
    trailing = read.trailing,
  }
end

---The alignment of each column, from the cells of a delimiter row (`:--`, `:-:`, `--:`, `---`).
---@param node TSNode a pipe_table_delimiter_row
---@return rubric.tables.Align[]
local function read_aligns(node)
  local aligns = {}
  for cell in node:iter_children() do
    if cell:type() == "pipe_table_delimiter_cell" then
      local left, right = false, false
      for part in cell:iter_children() do
        left = left or part:type() == "pipe_table_align_left"
        right = right or part:type() == "pipe_table_align_right"
      end
      aligns[#aligns + 1] = (left and right and "center") or (left and "left") or (right and "right") or "none"
    end
  end
  return aligns
end

---Read the table of a `pipe_table` node of `buf`. It is `broken` when tree-sitter read only a
---part of the table as written into the node: when a parse error or a row outside any table
---starts on the row after its last one, and when another table starts on that row or ends on the
---row before its first one (GFM has no table right after another: the second one's header and
---delimiter row are body rows of the first).
---@param buf integer
---@param node TSNode a pipe_table
---@param known? fun(kind: rubric.tables.RowKind, line: string): rubric.tables.Row|nil a row of this kind and text read before, from a table in the same quotes and list items: it is not read again
---@return rubric.tables.Table
function M.read(buf, node, known)
  local start_row, _, end_row = node:range()
  local lines = vim.api.nvim_buf_get_lines(buf, start_row, end_row + 1, false)
  ---@type rubric.tables.Table
  local tbl = {
    first = start_row,
    last = start_row,
    rows = {},
    aligns = {},
    columns = 0,
    broken = node:has_error(),
  }
  -- The rows, and not the node's range: the node ends where the next block starts. Between the
  -- rows of a table in a list or a quote are block_continuation nodes.
  for child in node:iter_children() do
    local kind = ROW_KINDS[child:type()]
    if kind then
      local at = child:range()
      local line = lines[at - start_row + 1] or ""
      local read = known and known(kind, line)
      local row = read and at_row(read, at) or read_row(child, kind, line)
      tbl.rows[#tbl.rows + 1] = row
      tbl.columns = math.max(tbl.columns, #row.cells)
      if kind == "delimiter" then
        tbl.aligns = read_aligns(child)
      end
    end
  end
  local header, delimiter = tbl.rows[1], tbl.rows[2]
  if not (header and header.kind == "header" and delimiter and delimiter.kind == "delimiter") then
    tbl.broken = true
  end
  if header then
    tbl.first = header.row
    tbl.last = tbl.rows[#tbl.rows].row
  end
  tbl.broken = tbl.broken or is_cut(buf, node, tbl.first, tbl.last)
  for column = #tbl.aligns + 1, tbl.columns do
    tbl.aligns[column] = "none"
  end
  return tbl
end

---The `pipe_table` nodes of `buf` between the rows `first` and `last` (exclusive), in buffer
---order: each is read with read(). A node may reach past its table's last row, so the table of
---one may have no row in the range (find() leaves those out).
---@param root TSNode root of the `markdown` tree of `buf`
---@param buf integer
---@param first integer 0-based
---@param last integer 0-based, exclusive
---@return TSNode[]
function M.nodes(root, buf, first, last)
  local nodes = {}
  for _, node in get_query():iter_captures(root, buf, first, last) do
    nodes[#nodes + 1] = node
  end
  return nodes
end

---The tables of `buf` that have a row between the rows `first` and `last` (exclusive), in buffer
---order.
---@param root TSNode root of the `markdown` tree of `buf`
---@param buf integer
---@param first integer 0-based
---@param last integer 0-based, exclusive
---@return rubric.tables.Table[]
function M.find(root, buf, first, last)
  local found = {}
  for _, node in ipairs(M.nodes(root, buf, first, last)) do
    local tbl = M.read(buf, node)
    if tbl.first < last and tbl.last >= first then
      found[#found + 1] = tbl
    end
  end
  return found
end

---The width of each column of `tbl`: that of its widest cell in the header and the body rows
---(the delimiter row is not content), and 1 at least.
---@param tbl rubric.tables.Table
---@param measure? fun(row: rubric.tables.Row, cell: rubric.tables.Cell, column: integer): integer the width of a cell; default: the display width of its text
---@return integer[]
function M.widths(tbl, measure)
  measure = measure or function(_, cell)
    return require("rubric.util").display_width(cell.text)
  end
  local widths = {}
  for column = 1, tbl.columns do
    widths[column] = 1
  end
  for _, row in ipairs(tbl.rows) do
    if row.kind ~= "delimiter" then
      for column, cell in ipairs(row.cells) do
        widths[column] = math.max(widths[column], measure(row, cell, column))
      end
    end
  end
  return widths
end

---The spaces left and right of a cell's content that has `extra` columns to spare. The renderer
---and the aligner (lua/rubric/align.lua) both pad with it, so a table aligned in the source is
---drawn as it is written.
---@param align rubric.tables.Align
---@param extra integer
---@return integer left
---@return integer right
function M.padding(align, extra)
  if align == "right" then
    return extra, 0
  elseif align == "center" then
    local left = math.floor(extra / 2)
    return left, extra - left
  end
  return 0, extra
end

return M
