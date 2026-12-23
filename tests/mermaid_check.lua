-- A reader of drawn flowcharts for the specs (tests/test_mermaid_layout.lua,
-- tests/test_mermaid_docs.lua): it reads the edges back from a drawing, and finds what is wrong
-- with the drawing of a graph. Not a spec itself.

local layout = require("rubric.mermaid.layout")

local M = {}

-- What a line glyph connects to, to read a drawing back: normal, thick and dotted lines.
local SIDES = {
  ["│"] = { "up", "down" },
  ["─"] = { "left", "right" },
  ["┌"] = { "down", "right" },
  ["┐"] = { "down", "left" },
  ["└"] = { "up", "right" },
  ["┘"] = { "up", "left" },
  ["├"] = { "up", "down", "right" },
  ["┤"] = { "up", "down", "left" },
  ["┬"] = { "down", "left", "right" },
  ["┴"] = { "up", "left", "right" },
  ["┼"] = { "up", "down", "left", "right" },
  ["┃"] = { "up", "down" },
  ["━"] = { "left", "right" },
  ["┏"] = { "down", "right" },
  ["┓"] = { "down", "left" },
  ["┗"] = { "up", "right" },
  ["┛"] = { "up", "left" },
  ["┣"] = { "up", "down", "right" },
  ["┫"] = { "up", "down", "left" },
  ["┳"] = { "down", "left", "right" },
  ["┻"] = { "up", "left", "right" },
  ["╋"] = { "up", "down", "left", "right" },
  ["┆"] = { "up", "down" },
  ["┄"] = { "left", "right" },
}
-- The style a glyph shows; corners and junctions of normal glyphs are also those of dotted lines.
local STYLES = { ["│"] = "normal", ["─"] = "normal", ["┆"] = "dotted", ["┄"] = "dotted" }
for _, glyph in ipairs({ "┃", "━", "┏", "┓", "┗", "┛", "┣", "┫", "┳", "┻", "╋" }) do
  STYLES[glyph] = "thick"
end
local ARROWS = { ["▲"] = "up", ["▼"] = "down", ["◄"] = "left", ["►"] = "right" }
local HEADS =
  { ["▲"] = "arrow", ["▼"] = "arrow", ["◄"] = "arrow", ["►"] = "arrow", ["○"] = "circle", ["×"] = "cross" }
local STEP = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
local BACK = { up = "down", down = "up", left = "right", right = "left" }

-- The glyph of the top left corner of each shape, and how far it is inset.
local CORNERS = {
  rect = { "┌", 0 },
  subroutine = { "┌", 0 },
  round = { "╭", 0 },
  stadium = { "╭", 0 },
  cylinder = { "╭", 0 },
  circle = { "╭", 1 },
  rhombus = { "╱", 0 },
  hexagon = { "╱", 1 },
}

local function connects(glyph, side)
  return SIDES[glyph] ~= nil and vim.tbl_contains(SIDES[glyph], side)
end

local function box_at(boxes, x, y)
  for _, box in ipairs(boxes) do
    if x >= box.x and x < box.x + box.width and y >= box.y and y < box.y + box.height then
      return box
    end
  end
  return nil
end

-- How an edge reads: "A>B" for an arrow from A to B, "A-oB" and "A-xB" for a circle and a cross
-- at B, "A-B" for no head, "A<>B", "Ao-oB" and "Ax-xB" for a head at both ends (whose nodes are
-- then in sorted order, as for no head), and " thick" or " dotted" after it for those lines.
function M.edge_key(from, to, tail, head, line)
  if (tail == nil) == (head == nil) and from > to then
    from, to = to, from
  end
  local mark
  if not tail then
    mark = ({ arrow = ">", circle = "-o", cross = "-x" })[head] or "-"
  else
    mark = ({ arrow = "<", circle = "o-", cross = "x-" })[tail] .. ({ arrow = ">", circle = "o", cross = "x" })[head]
  end
  local key = from .. mark .. to
  if line and line ~= "normal" then
    key = key .. " " .. line
  end
  return key
end

-- The edges a reader finds in a drawing, as a sorted list of edge keys (see edge_key()). A line
-- is followed from each place it leaves the border of a box, and from each head next to a box:
-- along the line, through its junctions but never back towards the side of the box it left,
-- over the lines of other edges it crosses, to the heads it ends in and the borders of the boxes
-- it joins. The style is that of the glyphs passed: "corners" for a line that is only corners and
-- junctions. An end that is neither is reported as an edge to "?".
function M.read_edges(canvas, boxes)
  local found = {}
  local function follow(x, y, side, out, walk)
    local glyph, kind = canvas:get(x, y)
    if kind == "node" then
      -- The border of the box at the other end of a line without a head there.
      local box = box_at(boxes, x, y)
      walk.joins[box and box.id or "?"] = true
      return
    end
    if HEADS[glyph] then
      local box = box_at(boxes, x + STEP[side][1], y + STEP[side][2])
      if ARROWS[glyph] and ARROWS[glyph] ~= side then
        box = nil
      end
      walk.heads[box and box.id or "?"] = HEADS[glyph]
      return
    end
    if not connects(glyph, BACK[side]) then
      if kind ~= "edge" then
        walk.joins["?"] = true
        return
      end
      -- A line of another edge: this one passes over it.
      return follow(x + STEP[side][1], y + STEP[side][2], side, out, walk)
    end
    if walk.seen[x .. "," .. y] then
      return
    end
    walk.seen[x .. "," .. y] = true
    if STYLES[glyph] then
      walk.styles[STYLES[glyph]] = true
    end
    for _, next_side in ipairs(SIDES[glyph]) do
      if next_side ~= BACK[side] and next_side ~= BACK[out] then
        follow(x + STEP[next_side][1], y + STEP[next_side][2], next_side, out, walk)
      end
    end
  end
  -- Follow the line that starts next to `box` on `side` and record what it leads to; `tail` is the
  -- head the line has at `box`.
  local function walk_from(box, x, y, side, tail)
    local walk = { joins = {}, heads = {}, seen = {}, styles = {} }
    follow(x, y, side, side, walk)
    local styles = vim.tbl_keys(walk.styles)
    -- A line of corners only: normal or dotted, as there are no dotted corners.
    local line = #styles == 0 and "corners" or #styles == 1 and styles[1] or "mixed"
    local function add(to, head)
      if to == "?" then
        found[box.id .. ">?"] = true
      elseif tail then
        -- From a head: what joins the box at the other end points at this one.
        found[head and M.edge_key(box.id, to, tail, head, line) or M.edge_key(to, box.id, nil, tail, line)] = true
      else
        found[M.edge_key(box.id, to, nil, head, line)] = true
      end
    end
    for to in pairs(walk.joins) do
      add(to, nil)
    end
    for to, head in pairs(walk.heads) do
      add(to, head)
    end
  end
  for _, box in ipairs(boxes) do
    for y = box.y, box.y + box.height - 1 do
      for x = box.x, box.x + box.width - 1 do
        local glyph = canvas:get(x, y)
        for side, step in pairs(STEP) do
          local nx, ny = x + step[1], y + step[2]
          if not box_at(boxes, nx, ny) then
            local next_glyph = canvas:get(nx, ny)
            -- A line leaves from a straight part of the border, which it joins, or from a fixed
            -- part of a shape, which it ends on.
            local leaves = connects(glyph, side) or (glyph and not SIDES[glyph] and connects(next_glyph, BACK[side]))
            if leaves then
              walk_from(box, nx, ny, side, nil)
            elseif HEADS[next_glyph] and (not ARROWS[next_glyph] or ARROWS[next_glyph] == BACK[side]) then
              -- A head that points at the box: follow its line away from it.
              local beyond = STEP[side]
              walk_from(box, nx + beyond[1], ny + beyond[2], side, HEADS[next_glyph])
            end
          end
        end
      end
    end
  end
  local edges = vim.tbl_keys(found)
  table.sort(edges)
  return edges
end

-- The drawing of `canvas` as it is shown: its cells read back from the rows it gives out, not
-- from the cells the layout drew. A cell the rows leave out (one drawn before the first row or
-- column) is not there.
function M.printed(canvas)
  local grid = {}
  for y, chunks in ipairs(canvas:chunks()) do
    local row, x = {}, 0
    for _, chunk in ipairs(chunks) do
      for _, glyph in ipairs(vim.fn.split(chunk[1], "\\zs")) do
        if chunk[2] then
          row[x] = { glyph, chunk[2] }
        end
        x = x + 1
        if vim.api.nvim_strwidth(glyph) == 2 then
          row[x] = { "", chunk[2] }
          x = x + 1
        end
      end
    end
    grid[y - 1] = row
  end
  return {
    get = function(_, x, y)
      local cell = grid[y] and grid[y][x]
      if cell then
        return cell[1], cell[2]
      end
      return nil, nil
    end,
  }
end

-- What a cell of `box` drawn as `shape` is: "border" (a cell of its outline), "blank" (a corner a
-- circle or a hexagon leaves out) or "inside"; and the rectangle its label is in.
local function outline(box, shape)
  local right, bottom = box.x + box.width - 1, box.y + box.height - 1
  local extra_x = shape == "subroutine" and 1 or 0
  local extra_y = shape == "cylinder" and 1 or 0
  local function cell(x, y)
    local inset = shape == "circle" or shape == "hexagon"
    if inset and (x == box.x or x == right) and (y == box.y or y == bottom) then
      return "blank"
    end
    if y == box.y or y == bottom or x == box.x or x == right then
      return "border"
    end
    if x == box.x + extra_x or x == right - extra_x or y == box.y + extra_y then
      return "border"
    end
    return "inside"
  end
  return cell, { box.x + 1 + extra_x, box.y + 1 + extra_y, right - 1 - extra_x, bottom - 1 }
end

-- What is wrong with the drawing of `graph`, or nil: two boxes that overlap, a box whose border
-- is broken, not of its shape, or that has a line through it, a label outside its box, a row
-- wider than the width the canvas reports, or edges other than the graph's, with other heads or
-- lines. All of it is read from the drawing as it is shown.
function M.problem(graph)
  local drawn, boxes = layout.draw(graph)
  local canvas = M.printed(drawn)
  for index, box in ipairs(boxes) do
    for other = index + 1, #boxes do
      local b = boxes[other]
      if box.x < b.x + b.width and b.x < box.x + box.width and box.y < b.y + b.height and b.y < box.y + box.height then
        return ("%s and %s overlap"):format(box.id, b.id)
      end
    end
    local node = graph:node(box.id)
    local cell, area = outline(box, node.shape)
    for y = box.y, box.y + box.height - 1 do
      for x = box.x, box.x + box.width - 1 do
        local part = cell(x, y)
        local _, kind = canvas:get(x, y)
        if part == "border" and kind ~= "node" then
          return ("the border of %s is broken"):format(box.id)
        elseif part == "blank" and kind ~= nil then
          return ("the corner of %s is not blank"):format(box.id)
        elseif part == "inside" and kind ~= nil and kind ~= "text" then
          return ("a line runs through %s"):format(box.id)
        end
      end
    end
    local corner = CORNERS[node.shape]
    if canvas:get(box.x + corner[2], box.y) ~= corner[1] then
      return ("%s is not drawn as a %s"):format(box.id, node.shape)
    end
    local inside = {}
    for y = area[2], area[4] do
      local row = {}
      for x = area[1], area[3] do
        row[#row + 1] = canvas:get(x, y) or " "
      end
      inside[#inside + 1] = vim.trim(table.concat(row))
    end
    local label = table.concat(node.label, "\n")
    if vim.trim(table.concat(inside, "\n")) ~= label then
      return ("the label of %s is not in its box"):format(box.id)
    end
  end
  for _, line in ipairs(drawn:lines()) do
    if vim.api.nvim_strwidth(line) > drawn:width() or line:find(" $") then
      return ("the row %q is wider than the canvas says, or ends in a space"):format(line)
    end
  end
  local edges, seen = {}, {}
  for _, edge in ipairs(graph.edges) do
    local key = M.edge_key(edge.from, edge.to, edge.tail, edge.head, edge.line)
    if not seen[key] then
      seen[key] = true
      edges[#edges + 1] = key
    end
  end
  table.sort(edges)
  local read = M.read_edges(canvas, boxes)
  local known = {}
  for _, key in ipairs(read) do
    local base = key:match("^(.*) corners$")
    if base then
      key = seen[base .. " dotted"] and base .. " dotted" or base
    end
    known[key] = true
  end
  read = vim.tbl_keys(known)
  table.sort(read)
  if not vim.deep_equal(read, edges) then
    return ("the drawing has the edges %s, the graph %s"):format(table.concat(read, " "), table.concat(edges, " "))
  end
  return nil
end

return M
