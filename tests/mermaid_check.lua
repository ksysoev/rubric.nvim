-- A reader of drawn flowcharts for the specs (tests/test_mermaid_layout.lua,
-- tests/test_mermaid_docs.lua): it reads the edges back from a drawing, and finds what is wrong
-- with the drawing of a graph. Not a spec itself.

local Graph = require("rubric.mermaid.graph")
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

-- Whether `x`, `y` is on the border of `frame`.
local function on_border(frame, x, y)
  local right, bottom = frame.x + frame.width - 1, frame.y + frame.height - 1
  local inside = x >= frame.x and x <= right and y >= frame.y and y <= bottom
  return inside and (x == frame.x or x == right or y == frame.y or y == bottom)
end

-- The box at `x`, `y`, or the frame whose border is there: what a line may end at.
local function end_at(boxes, frames, x, y)
  local box = box_at(boxes, x, y)
  if box then
    return box
  end
  for _, frame in ipairs(frames or {}) do
    if on_border(frame, x, y) then
      return frame
    end
  end
  return nil
end

-- How an edge reads: "A>B" for an arrow from A to B, "A-oB" and "A-xB" for a circle and a cross
-- at B, "A-B" for no head, "A<>B", "Ao-oB" and "Ax-xB" for a head at both ends (whose nodes are
-- then in sorted order, as for no head), " thick" or " dotted" after it for those lines, and its
-- label in quotes after that, its lines joined by "<br>": 'A>B "yes"'.
function M.edge_key(from, to, tail, head, line, label)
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
  if label then
    key = key .. (' "%s"'):format(type(label) == "table" and table.concat(label, "<br>") or label)
  end
  return key
end

-- The cells of the label that has a cell at `x`, `y`: the cells of kind "text" that touch it, or
-- touch one that does, also at a corner. The lines of a label are next to each other, and two
-- labels never are.
local function label_cells(canvas, x, y)
  local cells, queue = {}, { { x, y } }
  cells[x .. "," .. y] = { x, y }
  while #queue > 0 do
    local cell = table.remove(queue)
    for dx = -1, 1 do
      for dy = -1, 1 do
        local nx, ny = cell[1] + dx, cell[2] + dy
        local key = nx .. "," .. ny
        if not cells[key] and select(2, canvas:get(nx, ny)) == "text" then
          cells[key] = { nx, ny }
          queue[#queue + 1] = { nx, ny }
        end
      end
    end
  end
  return cells
end

-- The text of a label as its cells show it: its rows, top to bottom, each trimmed, joined by "<br>".
local function label_text(canvas, cells)
  local rows = {}
  for _, cell in pairs(cells) do
    local row = rows[cell[2]] or { first = cell[1], last = cell[1] }
    row.first, row.last = math.min(row.first, cell[1]), math.max(row.last, cell[1])
    rows[cell[2]] = row
  end
  local ys = vim.tbl_keys(rows)
  table.sort(ys)
  local lines = {}
  for index, y in ipairs(ys) do
    local glyphs = {}
    for x = rows[y].first, rows[y].last do
      glyphs[#glyphs + 1] = canvas:get(x, y) or " "
    end
    lines[index] = vim.trim(table.concat(glyphs))
  end
  return table.concat(lines, "<br>")
end

-- The edges a reader finds in a drawing, as a sorted list of edge keys (see edge_key()). A line
-- is followed from each place it leaves the border of a box, and from each head next to a box:
-- along the line, through its junctions but never back towards the side of the box it left,
-- over the lines of other edges it crosses, through the text of a label it runs into, to the
-- heads it ends in and the borders of the boxes it joins. The style is that of the glyphs passed:
-- "corners" for a line that is only corners and junctions. The label is the one the way to an end
-- passed through. An end that is neither a head nor a border is reported as an edge to "?", and
-- so is a way through two labels. The frames of subgraphs (`frames`, optional) are ends too: a
-- line that joins the border of a frame, or a head next to it that points at it, is an edge to
-- or from the subgraph; a line that crosses a border passes over it.
function M.read_edges(canvas, boxes, frames)
  local found = {}
  local function follow(x, y, side, out, walk, label)
    local glyph, kind = canvas:get(x, y)
    if kind == "node" then
      -- The border of the box, or of the frame, at the other end of a line without a head there.
      local box = end_at(boxes, frames, x, y)
      walk.ends[#walk.ends + 1] = { box and box.id or "?", nil, label }
      return
    end
    if kind == "text" then
      if label then
        walk.ends[#walk.ends + 1] = { "?", nil, label }
        return
      end
      -- A label on the line: the line goes on after its text, on the same row or column.
      local text = label_text(canvas, label_cells(canvas, x, y))
      repeat
        x, y = x + STEP[side][1], y + STEP[side][2]
      until select(2, canvas:get(x, y)) ~= "text"
      return follow(x, y, side, out, walk, text)
    end
    if HEADS[glyph] then
      local box = end_at(boxes, frames, x + STEP[side][1], y + STEP[side][2])
      if ARROWS[glyph] and ARROWS[glyph] ~= side then
        box = nil
      end
      walk.ends[#walk.ends + 1] = { box and box.id or "?", HEADS[glyph], label }
      return
    end
    if not connects(glyph, BACK[side]) then
      if kind ~= "edge" then
        walk.ends[#walk.ends + 1] = { "?", nil, label }
        return
      end
      -- A line of another edge: this one passes over it.
      return follow(x + STEP[side][1], y + STEP[side][2], side, out, walk, label)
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
        follow(x + STEP[next_side][1], y + STEP[next_side][2], next_side, out, walk, label)
      end
    end
  end
  -- Follow the line that starts next to `box` on `side` and record what it leads to; `tail` is the
  -- head the line has at `box`.
  local function walk_from(box, x, y, side, tail)
    local walk = { ends = {}, seen = {}, styles = {} }
    follow(x, y, side, side, walk)
    local styles = vim.tbl_keys(walk.styles)
    -- A line of corners only: normal or dotted, as there are no dotted corners.
    local line = #styles == 0 and "corners" or #styles == 1 and styles[1] or "mixed"
    for _, item in ipairs(walk.ends) do
      local to, head, label = item[1], item[2], item[3]
      if to == "?" then
        found[box.id .. ">?"] = true
      elseif tail then
        -- From a head: what joins the box at the other end points at this one.
        local key = head and M.edge_key(box.id, to, tail, head, line, label)
          or M.edge_key(to, box.id, nil, tail, line, label)
        found[key] = true
      else
        found[M.edge_key(box.id, to, nil, head, line, label)] = true
      end
    end
  end
  for _, frame in ipairs(frames or {}) do
    local right, bottom = frame.x + frame.width - 1, frame.y + frame.height - 1
    for y = frame.y, bottom do
      for x = frame.x, right do
        -- The side of the border the cell is on, which faces out of the frame; not a corner.
        local side = (y == frame.y and x > frame.x and x < right) and "up"
          or (y == bottom and x > frame.x and x < right) and "down"
          or (x == frame.x and y > frame.y and y < bottom) and "left"
          or (x == right and y > frame.y and y < bottom) and "right"
          or nil
        local glyph, kind = canvas:get(x, y)
        if side and kind == "node" then
          local nx, ny = x + STEP[side][1], y + STEP[side][2]
          local next_glyph = canvas:get(nx, ny)
          if connects(glyph, side) then
            walk_from(frame, nx, ny, side, nil)
          elseif HEADS[next_glyph] and (not ARROWS[next_glyph] or ARROWS[next_glyph] == BACK[side]) then
            walk_from(frame, nx + STEP[side][1], ny + STEP[side][2], side, HEADS[next_glyph])
          end
        end
      end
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

-- The labels of edges in a drawing: the text outside the boxes and off the borders of the frames,
-- each label as label_text() reads it, with a cell of it, `{ text, x, y }`, sorted by text.
local function edge_labels(canvas, boxes, frames, width, height)
  local labels, seen = {}, {}
  for y = 0, height - 1 do
    for x = 0, width - 1 do
      local text = select(2, canvas:get(x, y)) == "text"
      if not seen[x .. "," .. y] and text and not box_at(boxes, x, y) and not end_at({}, frames, x, y) then
        local cells = label_cells(canvas, x, y)
        for key in pairs(cells) do
          seen[key] = true
        end
        labels[#labels + 1] = { label_text(canvas, cells), x, y }
      end
    end
  end
  table.sort(labels, function(a, b)
    return a[1] < b[1]
  end)
  return labels
end

-- What is wrong with the frames of the subgraphs of `graph`, or nil: a frame whose border is
-- broken or has not its title on its top side, a box inside a frame it is not in or outside one it
-- is in, or on a frame's border or next to it; a frame that is not inside the frame of the
-- subgraph it is nested in, or that overlaps another one; the label of an edge inside a frame
-- that does not hold both ends of the edge, or outside one that does.
local function frame_problem(graph, canvas, boxes, frames, labels)
  local by_id = {}
  for _, frame in ipairs(frames) do
    by_id[frame.id] = frame
  end
  -- Whether `a` holds `b` with a blank cell at least between their borders.
  local function holds(a, b)
    return b.x >= a.x + 2
      and b.y >= a.y + 2
      and b.x + b.width <= a.x + a.width - 2
      and b.y + b.height <= a.y + a.height - 2
  end
  local function apart(a, b)
    return a.x + a.width <= b.x or b.x + b.width <= a.x or a.y + a.height <= b.y or b.y + b.height <= a.y
  end
  for _, subgraph in ipairs(graph.subgraphs) do
    local frame = by_id[subgraph.id]
    if not frame then
      return ("the subgraph %s has no frame"):format(subgraph.id)
    end
    local right, bottom = frame.x + frame.width - 1, frame.y + frame.height - 1
    local corners = { [frame.x .. "," .. frame.y] = "┌", [right .. "," .. frame.y] = "┐" }
    corners[frame.x .. "," .. bottom], corners[right .. "," .. bottom] = "└", "┘"
    local top = {}
    for y = frame.y, bottom do
      for x = frame.x, right do
        if on_border(frame, x, y) then
          local glyph, kind = canvas:get(x, y)
          local corner = corners[x .. "," .. y]
          if corner and (glyph ~= corner or kind ~= "node") then
            return ("the corner of the frame of %s is %s"):format(subgraph.id, glyph)
          elseif y == frame.y then
            top[#top + 1] = glyph or " "
          end
          if kind == nil or (kind == "text" and y ~= frame.y) then
            return ("the border of the frame of %s is broken"):format(subgraph.id)
          end
        end
      end
    end
    local title = table.concat(subgraph.title, " ")
    if not table.concat(top):find("─ " .. vim.pesc(title) .. " ─") then
      return ("the frame of %s has the top %s"):format(subgraph.id, table.concat(top))
    end
    for _, box in ipairs(boxes) do
      local member = Graph.within(graph:subgraph_of(box.id), subgraph)
      if member and not holds(frame, box) then
        return ("%s is not inside the frame of %s"):format(box.id, subgraph.id)
      elseif not member and not apart(frame, box) then
        return ("%s is on the frame of %s"):format(box.id, subgraph.id)
      end
    end
    for _, other in ipairs(graph.subgraphs) do
      local other_frame = by_id[other.id]
      if other ~= subgraph and Graph.within(other, subgraph) then
        if not holds(frame, other_frame) then
          return ("the frame of %s is not inside the frame of %s"):format(other.id, subgraph.id)
        end
      elseif other ~= subgraph and not Graph.within(subgraph, other) and not apart(frame, other_frame) then
        return ("the frames of %s and %s overlap"):format(subgraph.id, other.id)
      end
    end
    -- An end inside the frame: a node in the subgraph, or a subgraph nested in it.
    local function within(id)
      local nested = graph:subgraph(id)
      if nested then
        return nested ~= subgraph and Graph.within(nested, subgraph)
      end
      return Graph.within(graph:subgraph_of(id), subgraph)
    end
    local expected, drawn = {}, {}
    for _, edge in ipairs(graph.edges) do
      if edge.label and within(edge.from) and within(edge.to) then
        expected[#expected + 1] = table.concat(edge.label, "<br>")
      end
    end
    for _, label in ipairs(labels) do
      if label[2] > frame.x and label[2] < right and label[3] > frame.y and label[3] < bottom then
        drawn[#drawn + 1] = label[1]
      end
    end
    table.sort(expected)
    if not vim.deep_equal(drawn, expected) then
      return ("the frame of %s holds the labels %s, not %s"):format(
        subgraph.id,
        vim.inspect(drawn),
        vim.inspect(expected)
      )
    end
  end
  return nil
end

-- The keys an edge of `graph` to or from a subgraph may be read as, by the key it has: with the
-- subgraph, or one of its nodes, at that end.
local function subgraph_readings(graph)
  local function ends(id)
    local subgraph = graph:subgraph(id)
    local ids = { id }
    for _, node in ipairs(subgraph and graph.nodes or {}) do
      if Graph.within(graph:subgraph_of(node.id), subgraph) then
        ids[#ids + 1] = node.id
      end
    end
    return ids
  end
  local readings = {}
  for _, edge in ipairs(graph.edges) do
    if graph:subgraph(edge.from) or graph:subgraph(edge.to) then
      local key = M.edge_key(edge.from, edge.to, edge.tail, edge.head, edge.line, edge.label)
      readings[key] = {}
      for _, from in ipairs(ends(edge.from)) do
        for _, to in ipairs(ends(edge.to)) do
          table.insert(readings[key], M.edge_key(from, to, edge.tail, edge.head, edge.line, edge.label))
        end
      end
    end
  end
  return readings
end

-- Take the edges to or from a subgraph that `known` (the keys read, a set) does not have as they
-- are as read the way of one of their other readings (see subgraph_readings()) left over, not
-- one of the graph's own keys (`seen`): each gets one, a matching found by augmenting paths.
local function match_readings(graph, known, seen)
  local others = subgraph_readings(graph)
  local wanted = {}
  for key in pairs(others) do
    if not known[key] then
      wanted[#wanted + 1] = key
    end
  end
  table.sort(wanted)
  local owner = {}
  local function assign(key, visited)
    for _, other in ipairs(others[key]) do
      if known[other] and not seen[other] and not visited[other] then
        visited[other] = true
        if not owner[other] or assign(owner[other], visited) then
          owner[other] = key
          return true
        end
      end
    end
    return false
  end
  for _, key in ipairs(wanted) do
    assign(key, {})
  end
  for other, key in pairs(owner) do
    known[other], known[key] = nil, true
  end
end

-- What is wrong with the drawing of `graph`, or nil: two boxes that overlap, a box whose border
-- is broken, not of its shape, or that has a line through it, a label outside its box, a row
-- wider than the width the canvas reports, text outside the boxes other than the labels of the
-- edges (a label on a box or on another label), edges other than the graph's, with other heads,
-- lines or labels, or a frame of a subgraph that is wrong (see frame_problem()). An edge to or
-- from a subgraph may be read as one to or from a node in it, when its line goes on into the
-- frame. All of it is read from the drawing as it is shown.
function M.problem(graph)
  local drawn, boxes, frames = layout.draw(graph)
  if not drawn then
    return ("the graph is not drawn: %s"):format(boxes)
  end
  ---@cast boxes rubric.mermaid.layout.Box[]
  frames = frames or {}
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
  local edges, seen, labels = {}, {}, {}
  for _, edge in ipairs(graph.edges) do
    local key = M.edge_key(edge.from, edge.to, edge.tail, edge.head, edge.line, edge.label)
    if not seen[key] then
      seen[key] = true
      edges[#edges + 1] = key
    end
    if edge.label then
      labels[#labels + 1] = table.concat(edge.label, "<br>")
    end
  end
  table.sort(edges)
  table.sort(labels)
  local drawn_labels = edge_labels(canvas, boxes, frames, drawn:width(), drawn:height())
  local texts = {}
  for index, label in ipairs(drawn_labels) do
    texts[index] = label[1]
  end
  if not vim.deep_equal(texts, labels) then
    return ("the text outside the boxes is %s, the labels of the graph %s"):format(
      vim.inspect(texts),
      vim.inspect(labels)
    )
  end
  local frame_err = frame_problem(graph, canvas, boxes, frames, drawn_labels)
  if frame_err then
    return frame_err
  end
  local read = M.read_edges(canvas, boxes, frames)
  local known = {}
  for _, key in ipairs(read) do
    local base, rest = key:match("^(%S+) corners(.*)$")
    if base then
      key = seen[base .. " dotted" .. rest] and base .. " dotted" .. rest or base .. rest
    end
    known[key] = true
  end
  match_readings(graph, known, seen)
  read = vim.tbl_keys(known)
  table.sort(read)
  if not vim.deep_equal(read, edges) then
    return ("the drawing has the edges %s, the graph %s"):format(table.concat(read, " "), table.concat(edges, " "))
  end
  return nil
end

return M
