---@brief A drawing canvas for text diagrams: a grid of cells that boxes, lines, arrowheads and
--- text are drawn on, and that is read back as lines of text. A line is not stored as glyphs but
--- as the directions each of its cells connects to, so lines that meet, cross or leave a box
--- become the right corner or junction (`┌ ┬ ┼ …`) whatever the order they were drawn in. Lines
--- can be told apart by a group: a line drawn across a line of another group does not join it but
--- passes over it, so a `┼` always is a junction. Every cell has a kind ("node", "text" or
--- "edge"), which the editor side maps to a highlight group.
--- Coordinates are 0-based, x to the right and y down. No diagram type is known here: any text
--- diagram can draw on a canvas.

local M = {}

---What a cell belongs to: the border of a box, the text in one, or a line between boxes.
---@alias rubric.mermaid.canvas.Kind "node"|"text"|"edge"

---A side of a cell, as the bit that stands for it in a cell's mask.
---@alias rubric.mermaid.canvas.Side 1|2|4|8

M.UP = 1
M.DOWN = 2
M.LEFT = 4
M.RIGHT = 8

---The glyph of a line cell, by the sides it connects to. A cell with one side is the end of a
---line, drawn as the line itself.
---@type table<integer, string>
local LINE_GLYPHS = {
  [1] = "│",
  [2] = "│",
  [3] = "│",
  [4] = "─",
  [8] = "─",
  [12] = "─",
  [10] = "┌",
  [6] = "┐",
  [9] = "└",
  [5] = "┘",
  [11] = "├",
  [7] = "┤",
  [14] = "┬",
  [13] = "┴",
  [15] = "┼",
}

---@type table<string, string>
local ARROW_GLYPHS = { up = "▲", down = "▼", left = "◄", right = "►" }

---Whether every glyph a canvas draws lines, corners and arrowheads with takes one screen cell.
---They take two with 'ambiwidth' set to "double", and may with |setcellwidths()|: a drawing made
---of them would be torn apart.
---@return boolean
function M.single_width()
  for _, glyphs in ipairs({ LINE_GLYPHS, ARROW_GLYPHS }) do
    for _, glyph in pairs(glyphs) do
      if vim.api.nvim_strwidth(glyph) ~= 1 then
        return false
      end
    end
  end
  return true
end

---@class rubric.mermaid.canvas.Cell
---@field kind rubric.mermaid.canvas.Kind
---@field mask integer the sides a line cell connects to, a sum of UP, DOWN, LEFT and RIGHT
---@field group? integer the group of the line drawn there last
---@field glyph? string a fixed glyph: text or an arrowhead; "" for the second cell of a wide character

---A run of cells of one kind on a row; the kind is nil for blank cells.
---@alias rubric.mermaid.canvas.Chunk { [1]: string, [2]: rubric.mermaid.canvas.Kind? }

---@class rubric.mermaid.Canvas
---@field private rows table<integer, table<integer, rubric.mermaid.canvas.Cell>> by y, then x
---@field private ends table<integer, integer> by y: the x of the row's last cell
---@field private last_row integer the y of the last row with a cell, -1 when there is none
local Canvas = {}
Canvas.__index = Canvas

---An empty canvas.
---@return rubric.mermaid.Canvas
function M.new()
  return setmetatable({ rows = {}, ends = {}, last_row = -1 }, Canvas)
end

---The cell at `x`, `y`, created when it is missing. A cell that exists keeps its kind: a line
---that starts on the border of a box is part of the box there.
---@private
---@param x integer
---@param y integer
---@param kind rubric.mermaid.canvas.Kind
---@return rubric.mermaid.canvas.Cell
function Canvas:cell(x, y, kind)
  local row = self.rows[y]
  if not row then
    row = {}
    self.rows[y] = row
    self.last_row = math.max(self.last_row, y)
  end
  local cell = row[x]
  if not cell then
    cell = { kind = kind, mask = 0 }
    row[x] = cell
    self.ends[y] = math.max(self.ends[y] or -1, x)
  end
  return cell
end

---Connect the cell at `x`, `y` to its neighbour on `side`.
---@private
---@param x integer
---@param y integer
---@param side rubric.mermaid.canvas.Side
---@param kind rubric.mermaid.canvas.Kind
---@param group? integer
function Canvas:connect(x, y, side, kind, group)
  local cell = self:cell(x, y, kind)
  if group and cell.group and cell.group ~= group then
    -- A line of another group is there: this one passes over it.
    cell.mask = 0
  end
  cell.group = group or cell.group
  -- The sides are bits: add the bit unless the mask has it.
  if cell.mask % (side * 2) < side then
    cell.mask = cell.mask + side
  end
end

---Draw a straight line between two cells, both included. Its two end cells connect inward only,
---so a line that ends on another line joins it. Where it meets a line of its own group, or one
---without a group, the two join; a line of another group it passes over, which shows as a gap
---in that line.
---@param x1 integer
---@param y1 integer
---@param x2 integer
---@param y2 integer either equal to `y1` (a horizontal line), or `x2` equals `x1` (a vertical one)
---@param kind rubric.mermaid.canvas.Kind
---@param group? integer the lines this one joins where it meets them
function Canvas:line(x1, y1, x2, y2, kind, group)
  if y1 == y2 then
    for x = math.min(x1, x2), math.max(x1, x2) - 1 do
      self:connect(x, y1, M.RIGHT, kind, group)
      self:connect(x + 1, y1, M.LEFT, kind, group)
    end
  elseif x1 == x2 then
    for y = math.min(y1, y2), math.max(y1, y2) - 1 do
      self:connect(x1, y, M.DOWN, kind, group)
      self:connect(x1, y + 1, M.UP, kind, group)
    end
  end
end

---Draw the border of a box whose top left corner is at `x`, `y`.
---@param x integer
---@param y integer
---@param width integer in cells, the border included; at least 2
---@param height integer in cells, the border included; at least 2
function Canvas:box(x, y, width, height)
  local right, bottom = x + width - 1, y + height - 1
  self:line(x, y, right, y, "node")
  self:line(x, bottom, right, bottom, "node")
  self:line(x, y, x, bottom, "node")
  self:line(right, y, right, bottom, "node")
end

---Write `text` from `x`, `y` to the right. A character two cells wide takes two cells.
---@param x integer
---@param y integer
---@param text string one line
---@param kind rubric.mermaid.canvas.Kind
function Canvas:text(x, y, text, kind)
  for _, char in ipairs(vim.fn.split(text, [[\zs]])) do
    local width = vim.api.nvim_strwidth(char)
    if width > 0 then
      local cell = self:cell(x, y, kind)
      cell.kind, cell.glyph = kind, char
      for filler = 1, width - 1 do
        local next_cell = self:cell(x + filler, y, kind)
        next_cell.kind, next_cell.glyph = kind, ""
      end
      x = x + width
    elseif x > 0 and self.rows[y] and self.rows[y][x - 1] and self.rows[y][x - 1].glyph then
      -- A combining character belongs to the cell before it.
      local before = self.rows[y][x - 1]
      before.glyph = before.glyph .. char
    end
  end
end

---Draw an arrowhead at `x`, `y`, over the line that ends there.
---@param x integer
---@param y integer
---@param direction "up"|"down"|"left"|"right" where the arrow points
function Canvas:arrow(x, y, direction)
  local cell = self:cell(x, y, "edge")
  cell.kind, cell.glyph = "edge", ARROW_GLYPHS[direction]
end

---What the cell at `x`, `y` shows.
---@param x integer
---@param y integer
---@return string|nil glyph nil for a blank cell, "" for the second cell of a wide character
---@return rubric.mermaid.canvas.Kind|nil kind
function Canvas:get(x, y)
  local cell = self.rows[y] and self.rows[y][x]
  if not cell then
    return nil, nil
  end
  return cell.glyph or LINE_GLYPHS[cell.mask] or " ", cell.kind
end

---The rows of the canvas as runs of cells of one kind, for highlighting. A row has no run after
---its last cell, so no trailing spaces.
---@return rubric.mermaid.canvas.Chunk[][]
function Canvas:chunks()
  local rows = {}
  for y = 0, self.last_row do
    local cells = self.rows[y] or {}
    ---@type rubric.mermaid.canvas.Chunk[]
    local chunks = {}
    -- The glyphs of the run being read, joined once when it ends: a row of a large diagram has
    -- hundreds of cells.
    ---@type string[]
    local glyphs = {}
    ---@type rubric.mermaid.canvas.Kind|nil
    local kind
    for x = 0, self.ends[y] or -1 do
      local cell = cells[x]
      local cell_kind = cell and cell.kind or nil
      if #glyphs > 0 and cell_kind ~= kind then
        chunks[#chunks + 1] = { table.concat(glyphs), kind }
        glyphs = {}
      end
      kind = cell_kind
      glyphs[#glyphs + 1] = cell and (cell.glyph or LINE_GLYPHS[cell.mask]) or " "
    end
    if #glyphs > 0 then
      chunks[#chunks + 1] = { table.concat(glyphs), kind }
    end
    rows[y + 1] = chunks
  end
  return rows
end

---The rows of the canvas as text, without trailing spaces.
---@param chunks? rubric.mermaid.canvas.Chunk[][] what `chunks()` returned, when the caller has it
---@return string[]
function Canvas:lines(chunks)
  local lines = {}
  for y, row in ipairs(chunks or self:chunks()) do
    local parts = {}
    for index, chunk in ipairs(row) do
      parts[index] = chunk[1]
    end
    lines[y] = table.concat(parts)
  end
  return lines
end

---The number of screen columns of the widest row.
---@return integer
function Canvas:width()
  local width = 0
  for _, cells in pairs(self.ends) do
    width = math.max(width, cells + 1)
  end
  return width
end

---The number of rows.
---@return integer
function Canvas:height()
  return self.last_row + 1
end

return M
