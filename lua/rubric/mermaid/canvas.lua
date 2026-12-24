---@brief A drawing canvas for text diagrams: a grid of cells that boxes, lines, arrowheads and
--- text are drawn on, and that is read back as lines of text. A line is not stored as glyphs but
--- as the directions each of its cells connects to, so lines that meet, cross or leave a box
--- become the right corner or junction (`┌ ┬ ┼ …`) whatever the order they were drawn in. Lines
--- can be told apart by a group: a line drawn across a line of another group does not join it but
--- passes over it, so a `┼` always is a junction. A line is normal (`─`), dotted (`┄`) or thick
--- (`━`). Boxes come in shapes: their straight sides are lines, so a line that leaves a box joins
--- its border, and their rounded or slanted parts fixed glyphs. A frame around a group of boxes
--- is a rectangle of a group of its own, with a title on its top side, which lines pass over.
--- Every cell has a kind ("node", "text" or "edge"), which the editor side maps to a highlight
--- group.
--- Coordinates are 0-based, x to the right and y down. No diagram type is known here: any text
--- diagram can draw on a canvas.

-- Interpreted on macOS arm64, not compiled by LuaJIT: see lua/rubric/mermaid/layout.lua.
if jit and jit.os == "OSX" and jit.arch == "arm64" then
  jit.off(true, true)
end

local M = {}

---What a cell belongs to: the border of a box, the text in one, or a line between boxes.
---@alias rubric.mermaid.canvas.Kind "node"|"text"|"edge"

---How a line is drawn: as a normal, dotted or thick line.
---@alias rubric.mermaid.canvas.Style "normal"|"dotted"|"thick"

---What an end of a line has on it: an arrowhead, a circle, a cross or an open arrowhead.
---@alias rubric.mermaid.canvas.Head "arrow"|"circle"|"cross"|"open"

---The outline of a box (see rubric.mermaid.Shape).
---@alias rubric.mermaid.canvas.Shape "rect"|"round"|"stadium"|"subroutine"|"cylinder"|"circle"|"rhombus"|"hexagon"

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

---The glyph of a cell of a thick line, by the sides it connects to.
---@type table<integer, string>
local THICK_GLYPHS = {
  [1] = "┃",
  [2] = "┃",
  [3] = "┃",
  [4] = "━",
  [8] = "━",
  [12] = "━",
  [10] = "┏",
  [6] = "┓",
  [9] = "┗",
  [5] = "┛",
  [11] = "┣",
  [7] = "┫",
  [14] = "┳",
  [13] = "┻",
  [15] = "╋",
}

---The glyph of a straight cell of a dotted line; its corners and junctions are the ones of a
---normal line, as there are no dotted ones.
---@type table<integer, string>
local DOTTED_GLYPHS = {
  [1] = "┆",
  [2] = "┆",
  [3] = "┆",
  [4] = "┄",
  [8] = "┄",
  [12] = "┄",
}

---@type table<string, string>
local ARROW_GLYPHS = { up = "▲", down = "▼", left = "◄", right = "►" }

---The glyphs of an open arrowhead: ASCII, so one cell wide everywhere.
---@type table<string, string>
local OPEN_GLYPHS = { up = "^", down = "v", left = "<", right = ">" }

---The glyphs of the heads that look the same whichever way they point.
---@type table<rubric.mermaid.canvas.Head, string>
local HEAD_GLYPHS = { circle = "○", cross = "×" }

---The fixed glyphs of the shapes of boxes: rounded corners, round and pointed sides, slants.
---@type table<string, string>
local SHAPE_GLYPHS = {
  top_left = "╭",
  top_right = "╮",
  bottom_left = "╰",
  bottom_right = "╯",
  round_left = "(",
  round_right = ")",
  point_left = "<",
  point_right = ">",
  rise = "╱",
  fall = "╲",
}

---Whether every glyph a canvas draws lines, corners and arrowheads with takes one screen cell.
---They take two with 'ambiwidth' set to "double", and may with |setcellwidths()|: a drawing made
---of them would be torn apart.
---@return boolean
function M.single_width()
  local sets = { LINE_GLYPHS, THICK_GLYPHS, DOTTED_GLYPHS, ARROW_GLYPHS, OPEN_GLYPHS, HEAD_GLYPHS, SHAPE_GLYPHS }
  for _, glyphs in ipairs(sets) do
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
---@field style? rubric.mermaid.canvas.Style the style of the line drawn there last; nil for a normal one
---@field glyph? string a fixed glyph: text, a head or a part of a shape; "" for the second cell of a wide character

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
---@param style? rubric.mermaid.canvas.Style
function Canvas:connect(x, y, side, kind, group, style)
  local cell = self:cell(x, y, kind)
  if group and cell.group and cell.group ~= group then
    -- A line of another group is there: this one passes over it.
    cell.mask = 0
    cell.kind = kind
  end
  cell.group = group or cell.group
  cell.style = style ~= "normal" and style or nil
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
---@param style? rubric.mermaid.canvas.Style default "normal"; a cell of kind "node" is always drawn normal
function Canvas:line(x1, y1, x2, y2, kind, group, style)
  if y1 == y2 then
    for x = math.min(x1, x2), math.max(x1, x2) - 1 do
      self:connect(x, y1, M.RIGHT, kind, group, style)
      self:connect(x + 1, y1, M.LEFT, kind, group, style)
    end
  elseif x1 == x2 then
    for y = math.min(y1, y2), math.max(y1, y2) - 1 do
      self:connect(x1, y, M.DOWN, kind, group, style)
      self:connect(x1, y + 1, M.UP, kind, group, style)
    end
  end
end

---Join the cell at `x1`, `y1` to its neighbour at `x2`, `y2`, whatever their groups: a line
---that ends next to a line of another group, such as the border of a frame, and joins it there.
---@param x1 integer
---@param y1 integer
---@param x2 integer
---@param y2 integer a neighbour of the first cell
function Canvas:join(x1, y1, x2, y2)
  local side = x2 > x1 and M.RIGHT or x2 < x1 and M.LEFT or y2 > y1 and M.DOWN or M.UP
  local back = ({ [M.RIGHT] = M.LEFT, [M.LEFT] = M.RIGHT, [M.DOWN] = M.UP, [M.UP] = M.DOWN })[side]
  for _, item in ipairs({ { x1, y1, side }, { x2, y2, back } }) do
    local cell = self:cell(item[1], item[2], "edge")
    if cell.mask % (item[3] * 2) < item[3] then
      cell.mask = cell.mask + item[3]
    end
  end
end

---Draw the frame of a group of boxes: a rectangle whose top left corner is at `x`, `y`, with
---`title` on its top side (`┌─ Title ───┐`). Its sides are lines of `group`, so a line of another
---group passes over them. The title is text, and so are the spaces around it.
---@param x integer
---@param y integer
---@param width integer in cells, the border included; at least the title's width and 6
---@param height integer in cells, the border included; at least 2
---@param title string one line
---@param group integer
---@param at? integer the x of the space before the title; default `x + 2`
function Canvas:frame(x, y, width, height, title, group, at)
  local right, bottom = x + width - 1, y + height - 1
  self:line(x, y, right, y, "node", group)
  self:line(x, bottom, right, bottom, "node", group)
  self:line(x, y, x, bottom, "node", group)
  self:line(right, y, right, bottom, "node", group)
  self:text(at or x + 2, y, " " .. title .. " ", "text")
end

---Put the fixed glyph of a shape at `x`, `y`: a part of a box's border that no line changes.
---@private
---@param x integer
---@param y integer
---@param name string a key of SHAPE_GLYPHS
function Canvas:fixed(x, y, name)
  local cell = self:cell(x, y, "node")
  cell.kind, cell.glyph = "node", SHAPE_GLYPHS[name]
end

---Draw the border of a box whose top left corner is at `x`, `y`. Its straight sides are lines, so
---a line that starts or ends on one joins it (`┬`); its corners and its sides that are not
---straight are fixed glyphs, which a line that ends on them leaves as they are:
---
---    rect      round     stadium   subroutine  cylinder  circle    rhombus   hexagon
---    ┌───┐     ╭───╮     ╭───╮     ┌┬───┬┐     ╭───╮      ╭─╮      ╱───╲      ╱─╲
---    │ A │     │ A │     ( A )     ││ A ││     ├───┤     ( A )     < A >     < A >
---    └───┘     ╰───╯     ╰───╯     └┴───┴┘     │ A │      ╰─╯      ╲───╱      ╲─╱
---                                              ╰───╯
---
---A circle and a hexagon leave their four corner cells blank. A rhombus and a hexagon have their
---points on the middle row, or the two middle rows, and straight sides above and below them.
---@param x integer
---@param y integer
---@param width integer in cells, the border included; at least 2, at least 5 for a circle or a hexagon
---@param height integer in cells, the border included; at least 2, at least 3 for a cylinder
---@param shape? rubric.mermaid.canvas.Shape default "rect"
function Canvas:box(x, y, width, height, shape)
  local right, bottom = x + width - 1, y + height - 1
  shape = shape or "rect"
  if shape == "rect" or shape == "subroutine" then
    self:line(x, y, right, y, "node")
    self:line(x, bottom, right, bottom, "node")
    self:line(x, y, x, bottom, "node")
    self:line(right, y, right, bottom, "node")
    if shape == "subroutine" then
      self:line(x + 1, y, x + 1, bottom, "node")
      self:line(right - 1, y, right - 1, bottom, "node")
    end
    return
  end
  -- Corners inset by a cell for a circle and a hexagon, whose sides then start a row lower.
  local inset = (shape == "circle" or shape == "hexagon") and 1 or 0
  local slanted = shape == "rhombus" or shape == "hexagon"
  local round_sides = shape == "stadium" or shape == "circle"
  self:line(x + inset, y, right - inset, y, "node")
  self:line(x + inset, bottom, right - inset, bottom, "node")
  if not round_sides then
    self:line(x, y + inset, x, bottom - inset, "node")
    self:line(right, y + inset, right, bottom - inset, "node")
  end
  if shape == "cylinder" then
    self:line(x, y + 1, right, y + 1, "node")
  end
  self:fixed(x + inset, y, slanted and "rise" or "top_left")
  self:fixed(right - inset, y, slanted and "fall" or "top_right")
  self:fixed(x + inset, bottom, slanted and "fall" or "bottom_left")
  self:fixed(right - inset, bottom, slanted and "rise" or "bottom_right")
  local middle_first, middle_last = math.floor((height - 1) / 2), math.ceil((height - 1) / 2)
  for row = 1, height - 2 do
    if round_sides then
      self:fixed(x, y + row, "round_left")
      self:fixed(right, y + row, "round_right")
    elseif slanted and (row == middle_first or row == middle_last) then
      self:fixed(x, y + row, "point_left")
      self:fixed(right, y + row, "point_right")
    end
  end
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

---Draw a head at `x`, `y`, over the line that ends there.
---@param x integer
---@param y integer
---@param direction "up"|"down"|"left"|"right" where the head points; a circle and a cross look the same either way
---@param head? rubric.mermaid.canvas.Head default "arrow"; "open" is an arrowhead of two strokes (`>`)
function Canvas:arrow(x, y, direction, head)
  local cell = self:cell(x, y, "edge")
  cell.kind = "edge"
  cell.glyph = HEAD_GLYPHS[head] or (head == "open" and OPEN_GLYPHS or ARROW_GLYPHS)[direction]
end

---The glyph of a cell drawn as a line.
---@param cell rubric.mermaid.canvas.Cell
---@return string|nil
local function line_glyph(cell)
  if cell.kind ~= "node" then
    if cell.style == "thick" then
      return THICK_GLYPHS[cell.mask]
    elseif cell.style == "dotted" and DOTTED_GLYPHS[cell.mask] then
      return DOTTED_GLYPHS[cell.mask]
    end
  end
  return LINE_GLYPHS[cell.mask]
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
  return cell.glyph or line_glyph(cell) or " ", cell.kind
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
      glyphs[#glyphs + 1] = cell and (cell.glyph or line_glyph(cell) or " ") or " "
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
