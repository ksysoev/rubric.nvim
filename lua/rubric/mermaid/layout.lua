---@brief The layout of a rubric.mermaid.Graph as a text diagram: boxes in ranks, joined by lines
--- with arrowheads. A layered layout: edges that close a cycle are turned around, every node
--- gets a rank (the longest path that leads to it), an edge over several ranks gets a place of
--- its own in each rank it passes, the ranks are ordered to cross few edges, and the lines are
--- routed in the gaps between the ranks. All of it is worked out on two abstract axes, `m` (the
--- main one, along which the ranks follow each other) and `c` (the cross one, along a rank), and
--- mapped to the canvas at the end, so the four directions share every step.
---
--- Lines are read as flows that never turn back: a line leaves a box, may fork and may join
--- others, and ends in an arrowhead. For that reading to be right, the edges between two ranks are
--- grouped into nets, a net being a set of boxes that all point at the same boxes. A net is one
--- connected set of lines with a single place (a port) on each of its boxes, and two nets never
--- share a line: they only cross, one passing over the other, so a `┼` is always a junction.
--- The edges of a net look alike: the same line (normal, dotted or thick) and the same heads.
--- An edge without a head at an end joins the box there, as a line leaving it does; one with a
--- head at both ends has none of its ends joined.
---
--- The label of an edge is a vertex of its own, in a rank in the middle of the edge, which is made
--- at least two ranks long for it: the edge's line passes through the label's text, and the rank
--- keeps room around it as for a box, so a label is never on a box, another label or a line of
--- another edge.
---
--- A subgraph is a cluster: its vertices are next to each other in every rank it spans, inside
--- those of the cluster it is nested in, and the clusters nested in one parent keep one order
--- across the ranks. A cluster has a border item at either end of its vertices in each of its
--- ranks, which keeps room for the sides of its frame, and the border items of a side are put in
--- line; the ranks where a cluster starts or ends have a band for the top or the bottom of its
--- frame. So a frame holds its own boxes, and no box, label or point of an edge between other
--- nodes. The frames are drawn first, and lines pass over their borders. An edge to or from a
--- subgraph is laid out as one to or from a node in it, and its line is cut where it meets the
--- frame, so it ends at the frame; one whose other end is in a rank the subgraph spans, beside the
--- frame, is not drawn.

-- On macOS arm64, run this module in LuaJIT's interpreter, not compiled. The layout branches so
-- much that LuaJIT compiles, drops and recompiles its code without end, and there that code is now
-- and then wrong: drawings came out garbled on Neovim 0.11.7 (issue #72), and drawing a few
-- thousand diagrams in a row crashed one Neovim in four, 0.11.7 and 0.12.6 alike. It was not seen
-- on other platforms, which keep the compiler: it draws the largest diagrams faster. The other
-- modules a diagram goes through do the same.
if jit and jit.os == "OSX" and jit.arch == "arm64" then
  jit.off(true, true)
end

local Canvas = require("rubric.mermaid.canvas")
local Graph = require("rubric.mermaid.graph")

local M = {}

---A place in a rank: a node's box, or a point an edge over several ranks passes through, which
---may hold the edge's label.
---@class rubric.mermaid.layout.Vertex
---@field id integer its index in the list of vertices
---@field node? rubric.mermaid.Node nil for a point of a long edge
---@field line? rubric.mermaid.Line the line of the edge a point is on
---@field label? string[] the lines of the label a point holds
---@field label_m? integer where the label's text starts on the main axis
---@field label_msize? integer the size of the label's text along the main axis
---@field rank integer from 1
---@field order integer its position in its rank, from 1
---@field up rubric.mermaid.layout.Port[] the ports on the side that faces the rank before
---@field down rubric.mermaid.layout.Port[] the ports on the side that faces the rank after
---@field csize integer its size along the cross axis
---@field msize integer its size along the main axis
---@field c integer where it starts on the cross axis
---@field m integer where it starts on the main axis
---@field cluster? rubric.mermaid.layout.Cluster the cluster a node is a member of, or a point is inside; nil at the top
---@field border? rubric.mermaid.layout.Cluster the cluster a border item is a side of
---@field side? "left"|"right" the side of its cluster's block a border item is on
---@field cut? boolean a point inside the frame a line is cut short at, which is not drawn (see split_edges())

---A subgraph as it is laid out.
---@class rubric.mermaid.layout.Cluster
---@field subgraph rubric.mermaid.Subgraph
---@field index integer its position in the graph's list of subgraphs
---@field parent? rubric.mermaid.layout.Cluster
---@field children rubric.mermaid.layout.Cluster[]
---@field depth integer 1 for a cluster at the top, one more for each level of nesting
---@field title string its title on one line
---@field title_width integer
---@field first integer the first rank it spans
---@field last integer the last rank it spans
---@field lefts rubric.mermaid.layout.Vertex[] its left border items, one per rank
---@field rights rubric.mermaid.layout.Vertex[] its right border items
---@field crossers rubric.mermaid.layout.Vertex[] its vertices in the rank whose band holds the top side of its frame on the canvas
---@field top_side "up"|"down" the side of those vertices whose lines cross the top side of its frame on the canvas
---@field top integer where its frame starts on the main axis
---@field bottom integer where its frame ends on the main axis
---@field crossed? integer right to left: where the rank after the last gap whose lines cross the top side of its frame starts on the main axis

---An edge as it is laid out: from the lower rank to the higher one.
---@class rubric.mermaid.layout.Edge
---@field from integer id of the vertex in the lower rank
---@field to integer id of the vertex in the higher rank
---@field reversed boolean the edge points from `to` to `from`
---@field line rubric.mermaid.Line
---@field upper_head? rubric.mermaid.Head the head at `from`
---@field lower_head? rubric.mermaid.Head the head at `to`
---@field length integer the least number of ranks between `from` and `to`
---@field label? string[] the lines of the edge's label
---@field upper_clip? rubric.mermaid.layout.Cluster the cluster `from` stands for, when the edge's end there is a subgraph
---@field lower_clip? rubric.mermaid.layout.Cluster the cluster `to` stands for

---The part of an edge between two neighbouring ranks.
---@class rubric.mermaid.layout.Segment
---@field upper rubric.mermaid.layout.Vertex the end in the lower rank
---@field lower rubric.mermaid.layout.Vertex the end in the higher rank
---@field reversed boolean it points at `upper`
---@field line rubric.mermaid.Line
---@field upper_head? rubric.mermaid.Head the head of its edge at the upper end, drawn when that end is a node or a frame
---@field lower_head? rubric.mermaid.Head the head of its edge at the lower end, drawn when that end is a node or a frame
---@field upper_clip? rubric.mermaid.layout.Cluster the cluster whose frame the line ends at instead of its upper vertex
---@field lower_clip? rubric.mermaid.layout.Cluster the cluster whose frame the line ends at instead of its lower vertex

---The lines between two neighbouring ranks that join every vertex of `uppers` to every vertex of
---`lowers`.
---@class rubric.mermaid.layout.Net
---@field index integer its position among the nets of its gap
---@field group integer its number among all the nets: the canvas group of its lines
---@field reversed boolean its edges point at the upper ends
---@field line rubric.mermaid.Line
---@field upper_head? rubric.mermaid.Head the head at its upper ends that are nodes or frames
---@field lower_head? rubric.mermaid.Head the head at its lower ends that are nodes or frames
---@field uppers rubric.mermaid.layout.Port[]
---@field lowers rubric.mermaid.layout.Port[]

---Where a net touches a vertex.
---@class rubric.mermaid.layout.Port
---@field vertex rubric.mermaid.layout.Vertex
---@field net rubric.mermaid.layout.Net
---@field key number the mean order of the vertices at the net's other end
---@field offset integer along the cross axis, from the start of the vertex
---@field clip? rubric.mermaid.layout.Cluster the cluster whose frame its line ends at, short of the vertex

---A piece of a net that takes one track of its gap: stubs to the ports of the upper rank,
---stubs to the ports of the lower rank, and the line along the track that joins them. A net is
---one part, or two joined by a link when its stubs would run over another net's.
---@class rubric.mermaid.layout.Part
---@field net rubric.mermaid.layout.Net
---@field ups rubric.mermaid.layout.Port[]
---@field downs rubric.mermaid.layout.Port[]
---@field link? integer cross position of the line that joins the two parts of a net
---@field before? rubric.mermaid.layout.Part the part that must be on an earlier track (the other part of the net)
---@field track? integer from 1; nil for a part that is one straight line

---The numbers that differ between top-down and left-to-right diagrams.
---@class rubric.mermaid.layout.Metrics
---@field horizontal boolean the ranks follow each other along x
---@field port_step integer the distance between two ports of a box's side
---@field node_gap integer the room between two boxes of a rank
---@field line_gap integer the room between a line and its neighbour in a rank
---@field min_gap integer the least room between two ranks
---@field lead integer rows of a gap kept free before its tracks

---A box as it was drawn.
---@class rubric.mermaid.layout.Box
---@field id string the node's id
---@field x integer
---@field y integer
---@field width integer
---@field height integer

---The frame of a subgraph as it was drawn.
---@class rubric.mermaid.layout.Frame
---@field id string the subgraph's id
---@field x integer
---@field y integer
---@field width integer
---@field height integer

-- How many times the ranks are ordered and placed again, down and up.
local ORDER_ROUNDS = 6
local PLACE_ROUNDS = 8
-- How many times the border items of the frames may be put in line before the layout gives up:
-- far more than any diagram needs, so a layout that would not settle fails instead of hanging.
local ALIGN_ROUNDS = 200
-- The blank cells between the side of a frame and what it holds.
local FRAME_PAD = 1

---What a shape adds to a box: cells across and down for its extra lines, and how far from the
---ends of a side a port must stay, on the top and bottom sides and on the left and right ones,
---so it does not land on a corner or a part of the border that is no straight line.
---@class rubric.mermaid.layout.ShapeMetrics
---@field width integer
---@field height integer
---@field across integer the margin on the top and the bottom side
---@field down integer the margin on the left and the right side

---@type table<rubric.mermaid.Shape, rubric.mermaid.layout.ShapeMetrics>
local SHAPES = {
  rect = { width = 0, height = 0, across = 1, down = 1 },
  round = { width = 0, height = 0, across = 1, down = 1 },
  stadium = { width = 0, height = 0, across = 1, down = 1 },
  rhombus = { width = 0, height = 0, across = 1, down = 1 },
  -- The inner sides of a subroutine, and the line under the top of a cylinder.
  subroutine = { width = 2, height = 0, across = 2, down = 1 },
  cylinder = { width = 0, height = 1, across = 1, down = 2 },
  -- The corners are inset by a cell.
  circle = { width = 0, height = 0, across = 2, down = 1 },
  hexagon = { width = 0, height = 0, across = 2, down = 1 },
}

---@type rubric.mermaid.layout.Metrics
local VERTICAL = { horizontal = false, port_step = 2, node_gap = 3, line_gap = 2, min_gap = 2, lead = 0 }
---@type rubric.mermaid.layout.Metrics
local HORIZONTAL = { horizontal = true, port_step = 1, node_gap = 1, line_gap = 1, min_gap = 3, lead = 1 }

---@param node? rubric.mermaid.Node
---@param id integer
---@return rubric.mermaid.layout.Vertex
local function new_vertex(node, id)
  return { id = id, node = node, rank = 1, order = 0, up = {}, down = {}, csize = 1, msize = 0, c = 0, m = 0 }
end

---The clusters of the subgraphs of `graph`, in the graph's order, and the cluster of each subgraph.
---@param graph rubric.mermaid.Graph
---@return rubric.mermaid.layout.Cluster[]
---@return table<rubric.mermaid.Subgraph, rubric.mermaid.layout.Cluster>
local function make_clusters(graph)
  ---@type rubric.mermaid.layout.Cluster[]
  local clusters = {}
  ---@type table<rubric.mermaid.Subgraph, rubric.mermaid.layout.Cluster>
  local by_subgraph = {}
  for index, subgraph in ipairs(graph.subgraphs) do
    local title = table.concat(subgraph.title, " ")
    ---@type rubric.mermaid.layout.Cluster
    local cluster = {
      subgraph = subgraph,
      index = index,
      children = {},
      depth = 1,
      title = title,
      title_width = vim.api.nvim_strwidth(title),
      first = math.huge,
      last = -math.huge,
      lefts = {},
      rights = {},
      crossers = {},
      top_side = "up",
      top = 0,
      bottom = 0,
    }
    clusters[index] = cluster
    by_subgraph[subgraph] = cluster
  end
  -- A subgraph comes after its parent: the parent's depth is known.
  for _, cluster in ipairs(clusters) do
    local parent = cluster.subgraph.parent and by_subgraph[cluster.subgraph.parent]
    if parent then
      cluster.parent = parent
      cluster.depth = parent.depth + 1
      parent.children[#parent.children + 1] = cluster
    end
  end
  return clusters, by_subgraph
end

---Whether `inner` is `outer` or nested in it.
---@param inner rubric.mermaid.layout.Cluster|nil
---@param outer rubric.mermaid.layout.Cluster
---@return boolean
local function inside(inner, outer)
  while inner do
    if inner == outer then
      return true
    end
    inner = inner.parent
  end
  return false
end

---The nodes an edge to or from the subgraph `subgraph` may be laid out to or from, by vertex id:
---its members at any depth in the graph's order, first those that no other member points at
---(for an edge to it, `way` "in") or that point at no other member (for one from it, "out").
---@param graph rubric.mermaid.Graph
---@param ids table<string, integer> the vertex id of each node
---@param subgraph rubric.mermaid.Subgraph
---@param way "in"|"out"
---@return integer[]
local function stand_ins(graph, ids, subgraph, way)
  ---@type table<string, boolean>
  local members = {}
  for _, node in ipairs(graph.nodes) do
    members[node.id] = Graph.within(graph:subgraph_of(node.id), subgraph)
  end
  ---@type table<string, boolean>
  local linked = {}
  for _, edge in ipairs(graph.edges) do
    if members[edge.from] and members[edge.to] then
      linked[way == "in" and edge.to or edge.from] = true
    end
  end
  local first, rest = {}, {}
  for _, node in ipairs(graph.nodes) do
    if members[node.id] then
      table.insert(linked[node.id] and rest or first, ids[node.id])
    end
  end
  return vim.list_extend(first, rest)
end

---Turn `edge` around: its ends change places, and it points the other way.
---@param edge rubric.mermaid.layout.Edge
local function turn(edge)
  edge.reversed = not edge.reversed
  edge.from, edge.to = edge.to, edge.from
  edge.upper_head, edge.lower_head = edge.lower_head, edge.upper_head
  edge.upper_clip, edge.lower_clip = edge.lower_clip, edge.upper_clip
end

---The edges of `graph` between vertex ids, the ones that close a cycle turned around: found
---as the edges that lead back to a node still being visited, walking from the nodes in source
---order. An end that is a subgraph is laid out as one of its nodes (see stand_ins()), one that no
---other edge joins to the other end; the edge keeps the cluster to end its line at.
---@param graph rubric.mermaid.Graph
---@param by_subgraph table<rubric.mermaid.Subgraph, rubric.mermaid.layout.Cluster>
---@return rubric.mermaid.layout.Vertex[] vertices one per node, in source order
---@return rubric.mermaid.layout.Edge[]
local function orient(graph, by_subgraph)
  ---@type rubric.mermaid.layout.Vertex[]
  local vertices = {}
  ---@type table<string, integer>
  local ids = {}
  for index, node in ipairs(graph.nodes) do
    vertices[index] = new_vertex(node, index)
    local subgraph = graph:subgraph_of(node.id)
    vertices[index].cluster = subgraph and by_subgraph[subgraph]
    ids[node.id] = index
  end
  -- The pairs of vertices an edge joins already: an edge to a subgraph takes another pair when it
  -- can. Its line is cut short at the frame (see split_edges()), so it is still told apart from
  -- the other edge's.
  ---@type table<string, boolean>
  local joined = {}
  local function pair(a, b)
    return math.min(a, b) .. "," .. math.max(a, b)
  end
  for _, edge in ipairs(graph.edges) do
    if ids[edge.from] and ids[edge.to] then
      joined[pair(ids[edge.from], ids[edge.to])] = true
    end
  end
  ---@type rubric.mermaid.layout.Edge[]
  local edges = {}
  ---@type table<integer, rubric.mermaid.layout.Edge[]>
  local leaving = {}
  for index, edge in ipairs(graph.edges) do
    local from, to = ids[edge.from], ids[edge.to]
    local from_subgraph, to_subgraph = graph:subgraph(edge.from), graph:subgraph(edge.to)
    if from_subgraph or to_subgraph then
      local froms = from_subgraph and stand_ins(graph, ids, from_subgraph, "out") or { from }
      local tos = to_subgraph and stand_ins(graph, ids, to_subgraph, "in") or { to }
      from, to = froms[1], tos[1]
      local found = false
      for _, a in ipairs(froms) do
        for _, b in ipairs(tos) do
          if not found and not joined[pair(a, b)] then
            from, to, found = a, b, true
          end
        end
      end
      joined[pair(from, to)] = true
    end
    edges[index] = {
      from = from,
      to = to,
      reversed = false,
      line = edge.line,
      upper_head = edge.tail,
      lower_head = edge.head,
      -- A label needs a rank of its own between the two nodes.
      length = edge.label and math.max(edge.length, 2) or edge.length,
      label = edge.label,
      upper_clip = from_subgraph and by_subgraph[from_subgraph],
      lower_clip = to_subgraph and by_subgraph[to_subgraph],
    }
    leaving[from] = leaving[from] or {}
    table.insert(leaving[from], edges[index])
  end
  ---@type table<integer, "open"|"done">
  local state = {}
  local function visit(id)
    state[id] = "open"
    for _, edge in ipairs(leaving[id] or {}) do
      if state[edge.to] == "open" then
        edge.reversed = true
      elseif not state[edge.to] then
        visit(edge.to)
      end
    end
    state[id] = "done"
  end
  for id = 1, #vertices do
    if not state[id] then
      visit(id)
    end
  end
  for _, edge in ipairs(edges) do
    if edge.reversed then
      edge.reversed = false
      turn(edge)
    end
  end
  return vertices, edges
end

---Give every vertex its rank: the highest rank that points at it plus the length of that edge,
---one for most edges. A vertex nothing points at then moves next to the first one it points at,
---so its edges are short.
---
---An edge to or from a subgraph keeps its other end out of the ranks the subgraph spans: after
---all of the subgraph's nodes for an edge from it, before them for one to it, so that its line can
---be cut at the frame (see split_edges()). It does so through two gates of the subgraph's
---cluster, ranked like vertices: one that every node in it points at (its exit) and one that
---points at every node in it (its entry), both at no distance. These edges are taken after the
---others, in source order: one that would close a cycle through a gate is turned around when
---that closes none, as a frame can only be after or before the other end, not both. One that
---closes a cycle either way keeps only the rank of its own vertices, and the layout gives up on it.
---@param vertices rubric.mermaid.layout.Vertex[] the vertices of the nodes
---@param edges rubric.mermaid.layout.Edge[] without cycles; an edge to or from a subgraph may be turned around
local function assign_ranks(vertices, edges)
  local count = #vertices
  local ranks, waiting, entering = {}, {}, {}
  ---@type table<integer, { to: integer, length: integer }[]>
  local leaving = {}
  for id = 1, count do
    ranks[id], waiting[id], leaving[id], entering[id] = 1, 0, {}, 0
  end
  local function link(from, to, length)
    waiting[to] = waiting[to] + 1
    entering[to] = entering[to] + 1
    table.insert(leaving[from], { to = to, length = length })
  end
  for _, edge in ipairs(edges) do
    if not edge.upper_clip and not edge.lower_clip then
      link(edge.from, edge.to, edge.length)
    end
  end
  ---@type table<rubric.mermaid.layout.Cluster, table<"exit"|"entry", integer>>
  local gates = {}
  ---@param cluster rubric.mermaid.layout.Cluster
  ---@param way "exit"|"entry"
  ---@return integer
  local function gate(cluster, way)
    gates[cluster] = gates[cluster] or {}
    if not gates[cluster][way] then
      count = count + 1
      ranks[count], waiting[count], leaving[count], entering[count] = 1, 0, {}, 0
      gates[cluster][way] = count
      for id, vertex in ipairs(vertices) do
        if inside(vertex.cluster, cluster) then
          if way == "exit" then
            link(id, count, 0)
          else
            link(count, id, 0)
          end
        end
      end
    end
    return gates[cluster][way]
  end
  ---Whether a path leads from `from` to `to`.
  local function reaches(from, to)
    local seen, stack = { [from] = true }, { from }
    while #stack > 0 do
      local id = table.remove(stack)
      if id == to then
        return true
      end
      for _, next in ipairs(leaving[id]) do
        if not seen[next.to] then
          seen[next.to] = true
          stack[#stack + 1] = next.to
        end
      end
    end
    return false
  end
  ---Link the ends of `edge` through the gates of its clusters, unless that closes a cycle.
  ---@param edge rubric.mermaid.layout.Edge
  ---@return boolean linked
  local function link_gates(edge)
    local from = edge.upper_clip and gate(edge.upper_clip, "exit") or edge.from
    local to = edge.lower_clip and gate(edge.lower_clip, "entry") or edge.to
    if reaches(to, from) then
      return false
    end
    link(from, to, edge.length)
    return true
  end
  for _, edge in ipairs(edges) do
    if edge.upper_clip or edge.lower_clip then
      if not link_gates(edge) then
        turn(edge)
        if not link_gates(edge) then
          -- The other edges hold no cycle, so one way at least closes none.
          if reaches(edge.to, edge.from) then
            turn(edge)
          end
          link(edge.from, edge.to, edge.length)
        end
      end
    end
  end
  local ready = {}
  for id = 1, count do
    if waiting[id] == 0 then
      ready[#ready + 1] = id
    end
  end
  local done = 0
  while done < #ready do
    done = done + 1
    local id = ready[done]
    for _, next in ipairs(leaving[id]) do
      local to = next.to
      ranks[to] = math.max(ranks[to], ranks[id] + next.length)
      waiting[to] = waiting[to] - 1
      if waiting[to] == 0 then
        ready[#ready + 1] = to
      end
    end
  end
  for id = 1, #vertices do
    if entering[id] == 0 and #leaving[id] > 0 then
      local nearest = math.huge
      for _, next in ipairs(leaving[id]) do
        nearest = math.min(nearest, ranks[next.to] - next.length)
      end
      ranks[id] = nearest
    end
    vertices[id].rank = ranks[id]
  end
end

---Give every cluster the ranks it spans: those of its nodes and of the nodes nested in it.
---@param vertices rubric.mermaid.layout.Vertex[] the vertices of the nodes, ranked
local function span_clusters(vertices)
  for _, vertex in ipairs(vertices) do
    local cluster = vertex.cluster
    while cluster do
      cluster.first = math.min(cluster.first, vertex.rank)
      cluster.last = math.max(cluster.last, vertex.rank)
      cluster = cluster.parent
    end
  end
end

---The innermost cluster that holds both `a` and `b`, or nil for the top.
---@param a rubric.mermaid.layout.Cluster|nil
---@param b rubric.mermaid.layout.Cluster|nil
---@return rubric.mermaid.layout.Cluster|nil
local function common_cluster(a, b)
  while a and not inside(b, a) do
    a = a.parent
  end
  return a
end

---Cut every edge into segments between neighbouring ranks, with a new vertex in each rank the
---edge passes. The label of an edge is on the vertex in its middle rank. The points of an edge
---are inside the innermost cluster that holds both its ends.
---
---An end that stands for a subgraph is laid out at one of its nodes, but its line must read as
---ending at the frame: it is cut where it first meets the frame on its way from the other end.
---So the line only covers the ranks after the last one the subgraph spans (before the first, at
---the lower end), and starts from the node there or, when the node is in an earlier rank, from a
---point of the subgraph's own in its last rank, which is not drawn: only the segment that leaves
---it is, from one cell outside the frame. When the other end is in a rank the subgraph spans, the
---line cannot meet the frame from outside its ranks, and the edge cannot be drawn.
---@param vertices rubric.mermaid.layout.Vertex[] the new vertices are added to it
---@param edges rubric.mermaid.layout.Edge[]
---@return rubric.mermaid.layout.Segment[][]|nil gaps the segments after each rank, by rank; nil for an edge that cannot be drawn
---@return string|nil err
local function split_edges(vertices, edges)
  local last_rank = 1
  for _, vertex in ipairs(vertices) do
    last_rank = math.max(last_rank, vertex.rank)
  end
  ---@type rubric.mermaid.layout.Segment[][]
  local gaps = {}
  for rank = 1, last_rank - 1 do
    gaps[rank] = {}
  end
  ---A point of `edge` in `rank`, inside `cluster`.
  ---@param edge rubric.mermaid.layout.Edge
  ---@param rank integer
  ---@param cluster rubric.mermaid.layout.Cluster|nil
  ---@return rubric.mermaid.layout.Vertex
  local function new_point(edge, rank, cluster)
    local point = new_vertex(nil, #vertices + 1)
    point.rank = rank
    point.line = edge.line
    point.cluster = cluster
    vertices[#vertices + 1] = point
    return point
  end
  for _, edge in ipairs(edges) do
    local first, last = vertices[edge.from], vertices[edge.to]
    local upper_clip, lower_clip = edge.upper_clip, edge.lower_clip
    -- The ranks the line is drawn over, from the frames at its ends.
    local top = upper_clip and upper_clip.last or first.rank
    local bottom = lower_clip and lower_clip.first or last.rank
    -- The ranking keeps a rank between the two for a label when it can (see assign_ranks()).
    if top >= bottom or (edge.label and bottom - top < 2) then
      return nil, "a link to a subgraph would not end at its frame"
    end
    local middle = math.floor((top + bottom) / 2)
    local head, tail = first, last
    if top > first.rank then
      head = new_point(edge, top, upper_clip)
      head.cut = true
    end
    if bottom < last.rank then
      tail = new_point(edge, bottom, lower_clip)
      tail.cut = true
    end
    local cluster = common_cluster(first.cluster, last.cluster)
    local upper = head
    ---@param lower rubric.mermaid.layout.Vertex
    local function add(lower)
      table.insert(gaps[lower.rank - 1], {
        upper = upper,
        lower = lower,
        reversed = edge.reversed,
        line = edge.line,
        upper_head = edge.upper_head,
        lower_head = edge.lower_head,
        upper_clip = upper == head and upper_clip or nil,
        lower_clip = lower == tail and lower_clip or nil,
      })
      upper = lower
    end
    for rank = top + 1, bottom - 1 do
      local point = new_point(edge, rank, cluster)
      point.label = rank == middle and edge.label or nil
      add(point)
    end
    add(tail)
  end
  return gaps
end

---Add the border items of every cluster: one on either side in each rank it spans.
---@param vertices rubric.mermaid.layout.Vertex[] the new vertices are added to it
---@param clusters rubric.mermaid.layout.Cluster[]
local function add_borders(vertices, clusters)
  for _, cluster in ipairs(clusters) do
    for rank = cluster.first, cluster.last do
      for _, side in ipairs({ "left", "right" }) do
        local border = new_vertex(nil, #vertices + 1)
        border.rank = rank
        border.border = cluster
        border.side = side
        vertices[#vertices + 1] = border
        table.insert(side == "left" and cluster.lefts or cluster.rights, border)
      end
    end
  end
end

---The vertices of each rank, in the order they were made: the nodes in source order, then the
---points of long edges, then the border items.
---@param vertices rubric.mermaid.layout.Vertex[]
---@return rubric.mermaid.layout.Vertex[][]
local function rank_lists(vertices)
  ---@type rubric.mermaid.layout.Vertex[][]
  local ranks = {}
  for _, vertex in ipairs(vertices) do
    ranks[vertex.rank] = ranks[vertex.rank] or {}
    table.insert(ranks[vertex.rank], vertex)
    vertex.order = #ranks[vertex.rank]
  end
  return ranks
end

---The number of pairs of segments that cross, over all gaps.
---@param gaps rubric.mermaid.layout.Segment[][]
---@return integer
local function count_crossings(gaps)
  local count = 0
  for _, segments in ipairs(gaps) do
    for first = 1, #segments - 1 do
      local a = segments[first]
      for second = first + 1, #segments do
        local b = segments[second]
        if (a.upper.order - b.upper.order) * (a.lower.order - b.lower.order) < 0 then
          count = count + 1
        end
      end
    end
  end
  return count
end

---The cluster whose block holds `vertex` in its rank: the one of a node or a point, or the one a
---border item is a side of.
---@param vertex rubric.mermaid.layout.Vertex
---@return rubric.mermaid.layout.Cluster|nil
local function home(vertex)
  return vertex.border or vertex.cluster
end

---A thing to sort in the block of a cluster: a vertex, or the block of a cluster nested in it.
---@class rubric.mermaid.layout.Item
---@field key number
---@field order integer the order of its first vertex, which breaks ties
---@field vertex? rubric.mermaid.layout.Vertex
---@field cluster? rubric.mermaid.layout.Cluster
---@field members? rubric.mermaid.layout.Vertex[] the vertices of a nested block, in their order

---Sort a rank by `keys`, keeping the vertices of each cluster next to each other, nested as the
---clusters are, with its border items at either end: the vertices and the nested blocks of a
---block are sorted by key, a nested block by the mean key of its vertices.
---@param rank rubric.mermaid.layout.Vertex[]
---@param keys table<integer, number> by vertex id
---@param places? table<rubric.mermaid.layout.Cluster, integer> an order the nested blocks of each block must be in, which they take in the places the sorting gave the blocks
local function arrange(rank, keys, places)
  ---@param cluster rubric.mermaid.layout.Cluster|nil
  ---@param members rubric.mermaid.layout.Vertex[]
  ---@param out rubric.mermaid.layout.Vertex[]
  local function block(cluster, members, out)
    ---@type rubric.mermaid.layout.Item[]
    local items = {}
    ---@type table<rubric.mermaid.layout.Cluster, rubric.mermaid.layout.Item>
    local nested = {}
    local left, right
    for _, vertex in ipairs(members) do
      local own = home(vertex)
      if cluster and vertex.border == cluster then
        if vertex.side == "left" then
          left = vertex
        else
          right = vertex
        end
      elseif own == cluster then
        items[#items + 1] = { key = keys[vertex.id], order = vertex.order, vertex = vertex }
      else
        -- The cluster nested directly in this one on the way to the vertex's own.
        local child = own --[[@as rubric.mermaid.layout.Cluster]]
        while child.parent ~= cluster do
          child = child.parent --[[@as rubric.mermaid.layout.Cluster]]
        end
        local item = nested[child]
        if not item then
          item = { key = 0, order = vertex.order, cluster = child, members = {} }
          nested[child] = item
          items[#items + 1] = item
        end
        table.insert(item.members, vertex)
      end
    end
    for _, item in ipairs(items) do
      if item.members then
        -- By the vertices that have a place to go, unless the block has border items only.
        local sum, count, all = 0, 0, 0
        for _, vertex in ipairs(item.members) do
          all = all + keys[vertex.id]
          if not vertex.border then
            sum, count = sum + keys[vertex.id], count + 1
          end
        end
        item.key = count > 0 and sum / count or all / #item.members
      end
    end
    table.sort(items, function(a, b)
      if a.key ~= b.key then
        return a.key < b.key
      end
      return a.order < b.order
    end)
    if places then
      local slots, blocks = {}, {}
      for index, item in ipairs(items) do
        if item.cluster then
          slots[#slots + 1], blocks[#blocks + 1] = index, item
        end
      end
      table.sort(blocks, function(a, b)
        return places[a.cluster] < places[b.cluster]
      end)
      for index, slot in ipairs(slots) do
        items[slot] = blocks[index]
      end
    end
    if left then
      out[#out + 1] = left
    end
    for _, item in ipairs(items) do
      if item.vertex then
        out[#out + 1] = item.vertex
      else
        block(item.cluster, item.members --[[@as rubric.mermaid.layout.Vertex[] ]], out)
      end
    end
    if right then
      out[#out + 1] = right
    end
  end
  ---@type rubric.mermaid.layout.Vertex[]
  local out = {}
  block(nil, rank, out)
  for order, vertex in ipairs(out) do
    rank[order] = vertex
    vertex.order = order
  end
end

---Put the nested blocks of each cluster, and the blocks at the top, in one order in every rank:
---by where they are in the ranks they span, on average. Two clusters that changed places from one
---rank to the next would have frames that cross.
---@param ranks rubric.mermaid.layout.Vertex[][]
---@param clusters rubric.mermaid.layout.Cluster[]
local function settle_clusters(ranks, clusters)
  ---@type table<rubric.mermaid.layout.Cluster, number>
  local sums = {}
  ---@type table<rubric.mermaid.layout.Cluster, integer>
  local counts = {}
  for _, rank in ipairs(ranks) do
    ---@type table<rubric.mermaid.layout.Cluster, boolean>
    local seen = {}
    for index, vertex in ipairs(rank) do
      local cluster = home(vertex)
      -- Where its block starts: its first vertex, and the first of every cluster it is in.
      while cluster and not seen[cluster] do
        seen[cluster] = true
        sums[cluster] = (sums[cluster] or 0) + index / #rank
        counts[cluster] = (counts[cluster] or 0) + 1
        cluster = cluster.parent
      end
    end
  end
  ---@type table<rubric.mermaid.layout.Cluster, integer>
  local places = {}
  ---@param siblings rubric.mermaid.layout.Cluster[]
  local function order(siblings)
    local sorted = { unpack(siblings) }
    table.sort(sorted, function(a, b)
      local mean_a, mean_b = sums[a] / counts[a], sums[b] / counts[b]
      if mean_a ~= mean_b then
        return mean_a < mean_b
      end
      return a.index < b.index
    end)
    for place, cluster in ipairs(sorted) do
      places[cluster] = place
    end
  end
  local tops = {}
  for _, cluster in ipairs(clusters) do
    if not cluster.parent then
      tops[#tops + 1] = cluster
    end
    order(cluster.children)
  end
  order(tops)
  for _, rank in ipairs(ranks) do
    local keys = {}
    for _, vertex in ipairs(rank) do
      keys[vertex.id] = vertex.order
    end
    arrange(rank, keys, places)
  end
end

---Sort a rank by the mean order of each vertex's neighbours in the rank next to it. A vertex
---without neighbours there keeps its place; equal vertices keep their order. With clusters, the
---blocks of each stay whole (see arrange()).
---@param rank rubric.mermaid.layout.Vertex[]
---@param segments rubric.mermaid.layout.Segment[] the gap between the two ranks
---@param own "upper"|"lower" the end of a segment that is in `rank`
---@param other "upper"|"lower"
---@param clustered boolean
local function sort_rank(rank, segments, own, other, clustered)
  local sums, counts = {}, {}
  for _, segment in ipairs(segments) do
    local id = segment[own].id
    sums[id] = (sums[id] or 0) + segment[other].order
    counts[id] = (counts[id] or 0) + 1
  end
  local keys = {}
  for _, vertex in ipairs(rank) do
    keys[vertex.id] = counts[vertex.id] and sums[vertex.id] / counts[vertex.id] or vertex.order
  end
  if clustered then
    arrange(rank, keys)
    return
  end
  table.sort(rank, function(a, b)
    if keys[a.id] ~= keys[b.id] then
      return keys[a.id] < keys[b.id]
    end
    return a.order < b.order
  end)
  for order, vertex in ipairs(rank) do
    vertex.order = order
  end
end

---Order the vertices of each rank so that few segments cross: sweeps down and up the ranks, each
---sorting a rank by its neighbours, keeping the best order found. With clusters, an order is kept
---only once their blocks are in one order in every rank.
---@param ranks rubric.mermaid.layout.Vertex[][]
---@param gaps rubric.mermaid.layout.Segment[][]
---@param clusters rubric.mermaid.layout.Cluster[]
local function order_ranks(ranks, gaps, clusters)
  local clustered = #clusters > 0
  ---@type rubric.mermaid.layout.Vertex[][]
  local best
  local fewest = math.huge
  local function keep()
    if clustered then
      settle_clusters(ranks, clusters)
    end
    local crossings = count_crossings(gaps)
    if crossings < fewest then
      fewest = crossings
      best = {}
      for index, rank in ipairs(ranks) do
        best[index] = { unpack(rank) }
      end
    end
  end
  keep()
  for _ = 1, ORDER_ROUNDS do
    if fewest == 0 then
      break
    end
    for index = 2, #ranks do
      sort_rank(ranks[index], gaps[index - 1], "lower", "upper", clustered)
    end
    keep()
    for index = #ranks - 1, 1, -1 do
      sort_rank(ranks[index], gaps[index], "upper", "lower", clustered)
    end
    keep()
  end
  for index, rank in ipairs(best) do
    ranks[index] = rank
    for order, vertex in ipairs(rank) do
      vertex.order = order
    end
  end
end

---What the edges of a segment look like, as a key: the segments of a net all have the same.
---@param segment rubric.mermaid.layout.Segment
---@return string
local function look(segment)
  return ("%s,%s,%s"):format(segment.line, segment.upper_head or "", segment.lower_head or "")
end

---An end of a segment: its vertex, and the cluster whose frame its line ends at, if any.
---@class rubric.mermaid.layout.End
---@field vertex rubric.mermaid.layout.Vertex
---@field clip? rubric.mermaid.layout.Cluster

---What an end stands for, as a key: a line cut short at a frame is another end than one that
---reaches the vertex.
---@param item rubric.mermaid.layout.End
---@return string
local function end_key(item)
  return item.clip and ("%d/%d"):format(item.vertex.id, item.clip.index) or tostring(item.vertex.id)
end

---A start of the flows of a gap: a vertex and the look of the segments that leave it.
---@class rubric.mermaid.layout.Start
---@field vertex rubric.mermaid.layout.Vertex
---@field clip? rubric.mermaid.layout.Cluster
---@field segment rubric.mermaid.layout.Segment the first of its segments, for its look
---@field ends rubric.mermaid.layout.End[]

---Group the segments of a gap that point one way into nets. The segments are grouped by the
---vertex their flow starts at and by their look, and groups of one look that end at the same
---vertices are one net: a net joins each of its starts to each of its ends, and every start is in
---one net only.
---@param segments rubric.mermaid.layout.Segment[]
---@param reversed boolean which segments to group
---@param nets rubric.mermaid.layout.Net[] the nets are added to it
local function group_segments(segments, reversed, nets)
  local from, to = reversed and "lower" or "upper", reversed and "upper" or "lower"
  local from_clip, to_clip = from .. "_clip", to .. "_clip"
  ---@type rubric.mermaid.layout.Start[]
  local starts = {}
  ---@type table<string, rubric.mermaid.layout.Start>
  local by_start = {}
  for _, segment in ipairs(segments) do
    if segment.reversed == reversed then
      local clip = segment[from_clip]
      local key = end_key({ vertex = segment[from], clip = clip }) .. ";" .. look(segment)
      local start = by_start[key]
      if not start then
        start = { vertex = segment[from], clip = clip, segment = segment, ends = {} }
        by_start[key] = start
        starts[#starts + 1] = start
      end
      table.insert(start.ends, { vertex = segment[to], clip = segment[to_clip] })
    end
  end
  ---@type table<string, rubric.mermaid.layout.Net>
  local by_ends = {}
  for _, start in ipairs(starts) do
    local ids = {}
    for index, item in ipairs(start.ends) do
      ids[index] = end_key(item)
    end
    table.sort(ids)
    local key = table.concat(ids, ",") .. ";" .. look(start.segment)
    local net = by_ends[key]
    if not net then
      local segment = start.segment
      net = {
        index = #nets + 1,
        group = 0,
        reversed = reversed,
        line = segment.line,
        upper_head = segment.upper_head,
        lower_head = segment.lower_head,
        uppers = {},
        lowers = {},
      }
      by_ends[key] = net
      nets[#nets + 1] = net
      for _, item in ipairs(start.ends) do
        table.insert(
          reversed and net.uppers or net.lowers,
          { vertex = item.vertex, net = net, key = 0, offset = 0, clip = item.clip }
        )
      end
    end
    table.insert(
      reversed and net.lowers or net.uppers,
      { vertex = start.vertex, net = net, key = 0, offset = 0, clip = start.clip }
    )
  end
end

---The mean order of the vertices of `ports`.
---@param ports rubric.mermaid.layout.Port[]
---@return number
local function mean_order(ports)
  local sum = 0
  for _, port in ipairs(ports) do
    sum = sum + port.vertex.order
  end
  return sum / #ports
end

---Order the ports of one side of a vertex by where their nets lead, so that the nets do not
---cross on their way out.
---@param ports rubric.mermaid.layout.Port[]
local function sort_ports(ports)
  table.sort(ports, function(a, b)
    if a.key ~= b.key then
      return a.key < b.key
    end
    if a.net.reversed ~= b.net.reversed then
      return b.net.reversed
    end
    return a.net.index < b.net.index
  end)
end

---The nets of every gap, each with its ports, which are also listed on their vertices.
---@param ranks rubric.mermaid.layout.Vertex[][]
---@param gaps rubric.mermaid.layout.Segment[][]
---@return rubric.mermaid.layout.Net[][] by gap
local function build_nets(ranks, gaps)
  ---@type rubric.mermaid.layout.Net[][]
  local all = {}
  local count = 0
  for index, segments in ipairs(gaps) do
    ---@type rubric.mermaid.layout.Net[]
    local nets = {}
    group_segments(segments, false, nets)
    group_segments(segments, true, nets)
    for _, net in ipairs(nets) do
      count = count + 1
      net.group = count
      for _, port in ipairs(net.uppers) do
        port.key = mean_order(net.lowers)
        table.insert(port.vertex.down, port)
      end
      for _, port in ipairs(net.lowers) do
        port.key = mean_order(net.uppers)
        table.insert(port.vertex.up, port)
      end
    end
    all[index] = nets
  end
  for _, rank in ipairs(ranks) do
    for _, vertex in ipairs(rank) do
      sort_ports(vertex.up)
      sort_ports(vertex.down)
    end
  end
  return all
end

---Where the first of `count` ports is on a side `csize` long: the ports are `step` apart, around
---the middle of the side, a single port in the middle.
---@param csize integer
---@param count integer
---@param step integer
---@return integer
local function first_port(csize, count, step)
  return math.floor((csize - 1) / 2) - step * math.floor((count - 1) / 2)
end

---Give every vertex its size and its ports their place. A box is its label with a space on
---either side and a border, and the extra lines of its shape; it grows when its ports need more
---room than that. The label of an edge is its text with a space on either side, the line
---passing through its middle.
---@param vertices rubric.mermaid.layout.Vertex[]
---@param metrics rubric.mermaid.layout.Metrics
local function size_vertices(vertices, metrics)
  for _, vertex in ipairs(vertices) do
    local count = math.max(#vertex.up, #vertex.down)
    if vertex.node then
      local shape = SHAPES[vertex.node.shape] or SHAPES.rect
      local width = 0
      for _, line in ipairs(vertex.node.label) do
        width = math.max(width, vim.api.nvim_strwidth(line))
      end
      width = width + 4 + shape.width
      local height = #vertex.node.label + 2 + shape.height
      vertex.csize = metrics.horizontal and height or width
      vertex.msize = metrics.horizontal and width or height
      -- No port on a corner, or on a part of the border that is no straight line.
      local margin = metrics.horizontal and shape.down or shape.across
      while count > 0 do
        local first = first_port(vertex.csize, count, metrics.port_step)
        if first >= margin and first + metrics.port_step * (count - 1) <= vertex.csize - 1 - margin then
          break
        end
        -- Two cells at a time, so the label stays in the middle.
        vertex.csize = vertex.csize + metrics.port_step
      end
    elseif vertex.label then
      local width = 0
      for _, line in ipairs(vertex.label) do
        width = math.max(width, vim.api.nvim_strwidth(line))
      end
      vertex.csize = metrics.horizontal and #vertex.label or width + 2
      vertex.msize = metrics.horizontal and width + 2 or #vertex.label
    end
    for _, side in ipairs({ vertex.up, vertex.down }) do
      local sized = vertex.node or vertex.label
      local first = sized and first_port(vertex.csize, #side, metrics.port_step) or 0
      for index, port in ipairs(side) do
        port.offset = first + (index - 1) * metrics.port_step
      end
    end
  end
end

---The room between two neighbours of a rank. The side of a frame keeps a blank cell to what the
---frame holds, and the room of a box to what is outside it.
---@param a rubric.mermaid.layout.Vertex
---@param b rubric.mermaid.layout.Vertex
---@param metrics rubric.mermaid.layout.Metrics
---@return integer
local function room(a, b, metrics)
  if a.border or b.border then
    local opens = a.side == "left" and inside(home(b), a.border)
    local closes = b.side == "right" and inside(home(a), b.border)
    if opens or closes then
      return FRAME_PAD
    end
    return (a.node or a.border) and (b.node or b.border) and metrics.node_gap or metrics.line_gap
  end
  return a.node and b.node and metrics.node_gap or metrics.line_gap
end

---A cross position and how much it counts; `port` is the port it is the position of.
---@class rubric.mermaid.layout.Place
---@field place integer
---@field weight integer
---@field port? rubric.mermaid.layout.Port
---@field net? rubric.mermaid.layout.Net the net that asks for the position

---The middle of `places`, each counted `weight` times: the place half of the weight is not
---after, or the mean of the two middle places when the weight is split evenly between them.
---@param places rubric.mermaid.layout.Place[] not empty; sorted by place on return
---@return integer middle
---@return rubric.mermaid.layout.Place first the middle place, or the first of the two
---@return rubric.mermaid.layout.Place|nil second the second of the two
local function middle_place(places)
  table.sort(places, function(a, b)
    return a.place < b.place
  end)
  local total = 0
  for _, item in ipairs(places) do
    total = total + item.weight
  end
  local seen = 0
  for index, item in ipairs(places) do
    seen = seen + item.weight
    if seen * 2 == total then
      local after = places[index + 1]
      return math.floor((item.place + after.place) / 2), item, after
    elseif seen * 2 > total then
      return item.place, item, nil
    end
  end
  return places[#places].place, places[#places], nil
end

---The cross position of a port.
---@param port rubric.mermaid.layout.Port
---@return integer
local function column(port)
  return port.vertex.c + port.offset
end

---The middle cross position of `ports`, a box counting twice as much as the point of a long
---edge: a line between two boxes is the one to keep straight.
---@param ports rubric.mermaid.layout.Port[]
---@return integer middle
---@return rubric.mermaid.layout.Port first the middle port, or the first of the two
---@return rubric.mermaid.layout.Port|nil second the second of the two
local function middle_port(ports)
  ---@type rubric.mermaid.layout.Place[]
  local places = {}
  for index, port in ipairs(ports) do
    places[index] = { place = column(port), weight = port.vertex.node and 2 or 1, port = port }
  end
  local middle, first, second = middle_place(places)
  return middle,
    first.port, --[[@as rubric.mermaid.layout.Port]]
    second and second.port
end

---What middle_port() returned for the ports of a net on one rank, by the list of the ports: it is
---asked once for each of them, while no vertex moves.
---@alias rubric.mermaid.layout.Middles table<rubric.mermaid.layout.Port[], { middle: integer, first: rubric.mermaid.layout.Port, second?: rubric.mermaid.layout.Port }>

---middle_port(), remembered in `middles`.
---@param ports rubric.mermaid.layout.Port[]
---@param middles rubric.mermaid.layout.Middles
---@return integer middle
---@return rubric.mermaid.layout.Port first
---@return rubric.mermaid.layout.Port|nil second
local function known_middle(ports, middles)
  if #ports == 1 then
    return column(ports[1]), ports[1], nil
  end
  local known = middles[ports]
  if not known then
    local middle, first, second = middle_port(ports)
    known = { middle = middle, first = first, second = second }
    middles[ports] = known
  end
  return known.middle, known.first, known.second
end

---What the placing of a rank goes by, each by vertex id.
---@class rubric.mermaid.layout.Wishes
---@field wanted table<integer, integer> where the vertex would be; for one with a leader, how far after its leader
---@field weights table<integer, integer> how much holds the vertex there; 0 for one that only follows or stays
---@field leaders table<integer, rubric.mermaid.layout.Vertex> the vertex it keeps its distance to

---The ports a net has on the rank of `port`, and the ones on the other rank.
---@param port rubric.mermaid.layout.Port
---@param side "up"|"down" the side of its vertex the port is on
---@return rubric.mermaid.layout.Port[] own
---@return rubric.mermaid.layout.Port[] others
local function net_ports(port, side)
  if side == "up" then
    return port.net.lowers, port.net.uppers
  end
  return port.net.uppers, port.net.lowers
end

---The vertex `vertex` keeps its distance to: the middle one of a net on `side` in which it is
---not the middle itself.
---@param vertex rubric.mermaid.layout.Vertex
---@param side "up"|"down"
---@param middles rubric.mermaid.layout.Middles
---@return rubric.mermaid.layout.Vertex|nil
local function leader_of(vertex, side, middles)
  for _, port in ipairs(vertex[side]) do
    local own = net_ports(port, side)
    local _, first, second = known_middle(own, middles)
    if first ~= port and second ~= port then
      return first.vertex
    end
  end
  return nil
end

---Where the nets of `vertex` on `side` ask it to be, each net in which it is the middle one.
---@param vertex rubric.mermaid.layout.Vertex
---@param side "up"|"down"
---@param middles rubric.mermaid.layout.Middles
---@return rubric.mermaid.layout.Place[]
local function asked_places(vertex, side, middles)
  ---@type rubric.mermaid.layout.Place[]
  local places = {}
  for _, port in ipairs(vertex[side]) do
    local own, others = net_ports(port, side)
    local own_middle, first, second = known_middle(own, middles)
    if first == port or second == port then
      local target, other = known_middle(others, middles)
      -- A long edge passing by weighs less than a line between two boxes or along a long edge.
      local weight = (vertex.node == nil) == (other.vertex.node == nil) and 2 or 1
      places[#places + 1] = { place = vertex.c + target - own_middle, weight = weight, net = port.net }
    end
  end
  return places
end

---Where each vertex of `rank` would be if its nets were in line with the rank next to it. Of the
---ports a net has on one rank, the middle one wants to be in line with the middle port on the
---other rank, and the others keep their distance to it. So a box is in the middle of the boxes
---it points at, the boxes of a fork or a merge stay as far apart as they are, and one line at
---least of a net is straight. A vertex with several nets there takes the middle one of what
---they ask. One without nets there keeps its distance to the vertex it follows on its other
---side, or stays where it is.
---@param rank rubric.mermaid.layout.Vertex[]
---@param side "up"|"down" the side of the vertices that faces the other rank
---@return rubric.mermaid.layout.Wishes
local function wishes_of(rank, side)
  ---@type rubric.mermaid.layout.Wishes
  local wishes = { wanted = {}, weights = {}, leaders = {} }
  ---@type rubric.mermaid.layout.Middles
  local middles = {}
  for _, vertex in ipairs(rank) do
    local places = asked_places(vertex, side, middles)
    local total = 0
    for _, place in ipairs(places) do
      total = total + place.weight
    end
    wishes.weights[vertex.id] = total
    local leader = leader_of(vertex, side, middles) or leader_of(vertex, side == "up" and "down" or "up", middles)
    if #places > 0 then
      -- Between two nets, one is straight: the mean would bend both. The same one on either
      -- rank (a forward net, the first one), or the two ranks would pull each other along for
      -- ever.
      local _, first, second = middle_place(places)
      if second then
        local same_way = first.net.reversed == second.net.reversed
        local earlier = same_way and second.net.group < first.net.group
        if earlier or (first.net.reversed and not second.net.reversed) then
          first = second
        end
      end
      wishes.wanted[vertex.id] = first.place
    elseif leader then
      wishes.wanted[vertex.id] = vertex.c - leader.c
      wishes.leaders[vertex.id] = leader
    else
      wishes.wanted[vertex.id] = vertex.c
    end
  end
  return wishes
end

---The middle of `values`: the mean of the two middle ones when their number is even.
---@param values number[] sorted
---@return number
local function median(values)
  local half = math.floor((#values + 1) / 2)
  return #values % 2 == 1 and values[half] or (values[half] + values[half + 1]) / 2
end

---The numbers nearest to `values` (by the sum of what each is off) among those where none is
---less than the one before it: a run of values that are out of order all become the middle one
---of them, so most of them get what they ask.
---@param values number[]
---@return number[]
local function in_order(values)
  ---@type { values: number[], middle: number }[]
  local runs = {}
  for _, value in ipairs(values) do
    runs[#runs + 1] = { values = { value }, middle = value }
    while #runs > 1 and runs[#runs - 1].middle > runs[#runs].middle do
      local last = table.remove(runs)
      local run = runs[#runs]
      vim.list_extend(run.values, last.values)
      table.sort(run.values)
      run.middle = median(run.values)
    end
  end
  local result = {}
  for _, run in ipairs(runs) do
    for _ = 1, #run.values do
      result[#result + 1] = run.middle
    end
  end
  return result
end

---Move the vertices of `rank` as near to where they would be as their order and the room
---between them allow. The vertices that weigh most are placed first, and the others around them;
---vertices of one weight that are in each other's way share what they are off.
---@param rank rubric.mermaid.layout.Vertex[]
---@param wishes rubric.mermaid.layout.Wishes
---@param metrics rubric.mermaid.layout.Metrics
local function place_rank(rank, wishes, metrics)
  -- Where each vertex is when the rank is packed. A vertex is placed by its shift from there:
  -- the order and the room are kept as long as no shift is less than the one before it.
  local packed, levels, seen = { 0 }, {}, {}
  for index, vertex in ipairs(rank) do
    local before = rank[index - 1]
    if before then
      packed[index] = packed[index - 1] + before.csize + room(before, vertex, metrics)
    end
    local weight = wishes.weights[vertex.id]
    if not seen[weight] then
      seen[weight] = true
      levels[#levels + 1] = weight
    end
  end
  table.sort(levels, function(a, b)
    return a > b
  end)
  ---@type table<integer, integer>
  local shifts = {}
  for _, level in ipairs(levels) do
    local members, values = {}, {}
    for index, vertex in ipairs(rank) do
      if wishes.weights[vertex.id] == level then
        local place = wishes.wanted[vertex.id]
        local leader = wishes.leaders[vertex.id]
        if leader then
          -- After the leader's new place when it has one: it may be placed with this vertex.
          place = (shifts[leader.order] and packed[leader.order] + shifts[leader.order] or leader.c) + place
        end
        members[#members + 1] = index
        values[#values + 1] = place - packed[index]
      end
    end
    local placed = in_order(values)
    -- Between the vertices placed before: the nearest one on either side is the limit.
    local low, high = {}, {}
    local limit = -math.huge
    for index = 1, #rank do
      limit = shifts[index] or limit
      low[index] = limit
    end
    limit = math.huge
    for index = #rank, 1, -1 do
      limit = shifts[index] or limit
      high[index] = limit
    end
    for position, index in ipairs(members) do
      shifts[index] = math.min(math.max(math.floor(placed[position] + 0.5), low[index]), high[index])
    end
  end
  for index, vertex in ipairs(rank) do
    vertex.c = packed[index] + shifts[index]
  end
end

---Place the vertices along the cross axis: packed at first, then pulled towards their neighbours
---in the ranks before and after, in turns.
---@param ranks rubric.mermaid.layout.Vertex[][]
---@param metrics rubric.mermaid.layout.Metrics
local function place_cross(ranks, metrics)
  for _, rank in ipairs(ranks) do
    local place = 0
    for index, vertex in ipairs(rank) do
      vertex.c = place
      place = place + vertex.csize + (rank[index + 1] and room(vertex, rank[index + 1], metrics) or 0)
    end
  end
  for _ = 1, PLACE_ROUNDS do
    for index = 2, #ranks do
      place_rank(ranks[index], wishes_of(ranks[index], "up"), metrics)
    end
    for index = #ranks - 1, 1, -1 do
      place_rank(ranks[index], wishes_of(ranks[index], "down"), metrics)
    end
  end
end

---Where the title of a frame on its top side starts (the space before it) and the least cross
---position of the frame's right side, in a top-down or bottom-up diagram, where the lines into
---the frame's first rank (top-down; its last bottom-up) cross that side: before them when it fits
---there, else after them.
---@param cluster rubric.mermaid.layout.Cluster
---@param left integer the cross position of the frame's left side
---@return integer at
---@return integer right
local function title_place(cluster, left)
  local first, last = math.huge, -math.huge
  for _, vertex in ipairs(cluster.crossers) do
    for _, port in ipairs(vertex[cluster.top_side]) do
      first, last = math.min(first, vertex.c + port.offset), math.max(last, vertex.c + port.offset)
    end
  end
  local at = left + 2
  -- A line of the border between a line that crosses it and the title.
  if first <= at + cluster.title_width + 2 then
    at = last + 2
  end
  return at, at + cluster.title_width + 3
end

---Put the sides of each frame as close to what it holds as the ranks allow: the left border items
---at the place of the one that can be furthest to the right, unless an item before one of them is
---in the way; the right ones at the place of the one that must be furthest to the right. Inner
---frames first, as an outer one goes around them. The placing of the ranks left the border items,
---which nothing pulls, where they were packed.
---@param ranks rubric.mermaid.layout.Vertex[][]
---@param clusters rubric.mermaid.layout.Cluster[]
---@param metrics rubric.mermaid.layout.Metrics
local function fit_frames(ranks, clusters, metrics)
  local inner_first = { unpack(clusters) }
  table.sort(inner_first, function(a, b)
    if a.depth ~= b.depth then
      return a.depth > b.depth
    end
    return a.index < b.index
  end)
  for _, cluster in ipairs(inner_first) do
    -- A rank where the frame holds nothing does not count: its two border items are where they
    -- were packed.
    local tight, least, packed = math.huge, -math.huge, -math.huge
    for _, border in ipairs(cluster.lefts) do
      local rank = ranks[border.rank]
      local after, before = rank[border.order + 1], rank[border.order - 1]
      if after.border ~= cluster then
        tight = math.min(tight, after.c - room(border, after, metrics) - border.csize)
      end
      if before then
        least = math.max(least, before.c + before.csize + room(before, border, metrics))
      end
      packed = math.max(packed, border.c)
    end
    local left = math.max(tight < math.huge and tight or packed, least)
    local right = left + 1 + FRAME_PAD
    for index, border in ipairs(cluster.lefts) do
      border.c = left
      local before = ranks[border.rank][cluster.rights[index].order - 1]
      if before ~= border then
        right = math.max(right, before.c + before.csize + room(before, cluster.rights[index], metrics))
      end
    end
    for _, border in ipairs(cluster.rights) do
      border.c = right
    end
  end
end

---Put the border items of each frame in line, the left ones and the right ones, and move what
---follows them in a rank out of their way, until nothing moves. A frame is at least as wide as its
---title needs, in a top-down or bottom-up diagram. Everything only moves along the cross axis
---towards its end, so the order and the room in each rank stay.
---@param ranks rubric.mermaid.layout.Vertex[][]
---@param clusters rubric.mermaid.layout.Cluster[]
---@param metrics rubric.mermaid.layout.Metrics
---@return boolean|nil ok nil when it does not settle
---@return string|nil err
local function align_frames(ranks, clusters, metrics)
  for _ = 1, ALIGN_ROUNDS do
    local moved = false
    ---@param vertex rubric.mermaid.layout.Vertex
    ---@param c integer
    local function push(vertex, c)
      if vertex.c < c then
        vertex.c = c
        moved = true
      end
    end
    for _, cluster in ipairs(clusters) do
      local left, right = -math.huge, -math.huge
      for index, border in ipairs(cluster.lefts) do
        left, right = math.max(left, border.c), math.max(right, cluster.rights[index].c)
      end
      if not metrics.horizontal then
        right = math.max(right, select(2, title_place(cluster, left)))
      end
      for index, border in ipairs(cluster.lefts) do
        push(border, left)
        push(cluster.rights[index], right)
      end
    end
    for _, rank in ipairs(ranks) do
      for index = 2, #rank do
        local before = rank[index - 1]
        push(rank[index], before.c + before.csize + room(before, rank[index], metrics))
      end
    end
    if not moved then
      return true
    end
  end
  return nil, "cannot draw the frames of the subgraphs"
end

---The first and the last cross position a part reaches.
---@param part rubric.mermaid.layout.Part
---@return integer first
---@return integer last
local function span(part)
  local first, last = math.huge, -math.huge
  for _, ports in ipairs({ part.ups, part.downs }) do
    for _, port in ipairs(ports) do
      first, last = math.min(first, column(port)), math.max(last, column(port))
    end
  end
  if part.link then
    first, last = math.min(first, part.link), math.max(last, part.link)
  end
  return first, last
end

---Take out the room that nothing needs along the cross axis: where no vertex is and no net
---passes, in any rank, the room of a gap between two boxes is enough. Parts of the diagram that
---are not joined would else stay as far apart as the placing left them. The diagram then starts
---at 0.
---@param ranks rubric.mermaid.layout.Vertex[][]
---@param nets rubric.mermaid.layout.Net[][]
---@param metrics rubric.mermaid.layout.Metrics
---@param clusters rubric.mermaid.layout.Cluster[] the title of a frame on the cross axis keeps its room
local function close_gaps(ranks, nets, metrics, clusters)
  ---@type { [1]: integer, [2]: integer }[]
  local taken = {}
  if not metrics.horizontal then
    for _, cluster in ipairs(clusters) do
      local at = title_place(cluster, cluster.lefts[1].c)
      -- The title, the spaces around it and a line of the border on either side.
      taken[#taken + 1] = { at - 1, at + cluster.title_width + 2 }
    end
  end
  for _, rank in ipairs(ranks) do
    for _, vertex in ipairs(rank) do
      taken[#taken + 1] = { vertex.c, vertex.c + vertex.csize - 1 }
    end
  end
  for _, gap in ipairs(nets) do
    for _, net in ipairs(gap) do
      taken[#taken + 1] = { span({ net = net, ups = net.uppers, downs = net.lowers }) }
    end
  end
  table.sort(taken, function(a, b)
    return a[1] < b[1]
  end)
  -- From each cross position in `starts` on, everything moves back by the shift of that index.
  local starts, shifts = { taken[1][1] }, { taken[1][1] }
  local last = taken[1][2]
  for _, range in ipairs(taken) do
    local spare = range[1] - last - 1 - metrics.node_gap
    if spare > 0 then
      starts[#starts + 1] = range[1]
      shifts[#shifts + 1] = shifts[#shifts] + spare
    end
    last = math.max(last, range[2])
  end
  for _, rank in ipairs(ranks) do
    for _, vertex in ipairs(rank) do
      local shift = 0
      for index, start in ipairs(starts) do
        shift = vertex.c >= start and shifts[index] or shift
      end
      vertex.c = vertex.c - shift
    end
  end
end

---Cut `part` in two: one that holds its upper stubs and one that holds its lower stubs, joined
---by a link at a cross position that no port of the gap uses.
---@param part rubric.mermaid.layout.Part
---@param taken table<integer, boolean> the cross positions in use; the link's is added
---@return rubric.mermaid.layout.Part upper
---@return rubric.mermaid.layout.Part lower
local function split_part(part, taken)
  local first, last = span(part)
  local middle = math.floor((first + last) / 2)
  -- Never before the first cross position: the drawing starts there, and a line before it would
  -- be outside the canvas.
  local function free(place)
    return place >= 0 and not taken[place]
  end
  -- Next to no stub either, when there is such a place: two lines side by side are hard to tell
  -- apart.
  local function roomy(place)
    return free(place) and not taken[place - 1] and not taken[place + 1]
  end
  local link
  for step = 0, last - first do
    link = link or (roomy(middle + step) and middle + step) or (roomy(middle - step) and middle - step)
  end
  local step = 0
  while not link do
    link = (free(middle + step) and middle + step) or (free(middle - step) and middle - step) or nil
    step = step + 1
  end
  taken[link] = true
  ---@type rubric.mermaid.layout.Part
  local upper = { net = part.net, ups = part.ups, downs = {}, link = link }
  ---@type rubric.mermaid.layout.Part
  local lower = { net = part.net, ups = {}, downs = part.downs, link = link, before = upper }
  return upper, lower
end

---The parts that must be on an earlier track than each part: a part whose stub from the upper
---rank is at the cross position of another part's stub to the lower rank has to turn away
---before that one arrives, or the two would be one line.
---@param parts rubric.mermaid.layout.Part[]
---@return table<rubric.mermaid.layout.Part, rubric.mermaid.layout.Part[]>
local function earlier_parts(parts)
  ---@type table<integer, rubric.mermaid.layout.Part>
  local arriving = {}
  for _, part in ipairs(parts) do
    for _, port in ipairs(part.downs) do
      arriving[column(port)] = part
    end
  end
  ---@type table<rubric.mermaid.layout.Part, rubric.mermaid.layout.Part[]>
  local earlier = {}
  for _, part in ipairs(parts) do
    earlier[part] = { part.before }
  end
  for _, part in ipairs(parts) do
    for _, port in ipairs(part.ups) do
      local other = arriving[column(port)]
      if other and other ~= part then
        table.insert(earlier[other], part)
      end
    end
  end
  return earlier
end

---How many times the lines of two parts cross when `upper` is on an earlier track than `lower`:
---the stubs of `lower` to the upper rank pass the track of `upper`, and the stubs of `upper` to
---the lower rank pass the track of `lower`.
---@param upper rubric.mermaid.layout.Part
---@param lower rubric.mermaid.layout.Part
---@return integer
local function crossings(upper, lower)
  local count = 0
  local first, last = span(upper)
  for _, port in ipairs(lower.ups) do
    count = count + ((column(port) >= first and column(port) <= last) and 1 or 0)
  end
  first, last = span(lower)
  for _, port in ipairs(upper.downs) do
    count = count + ((column(port) >= first and column(port) <= last) and 1 or 0)
  end
  return count
end

---Sort `parts` so that each comes after the parts that must be on an earlier track. Of the parts
---that may come next, the one whose lines cross the least when it is before the others does.
---@param parts rubric.mermaid.layout.Part[]
---@param earlier table<rubric.mermaid.layout.Part, rubric.mermaid.layout.Part[]>
---@return rubric.mermaid.layout.Part[] sorted
---@return rubric.mermaid.layout.Part|nil stuck a part of a circle of such demands, when there is one
local function sort_parts(parts, earlier)
  local sorted, placed = {}, {}
  -- What each part gains by coming before all the others left, kept up to date as parts are
  -- placed: counting the crossings of every pair again for each place takes far longer.
  ---@type table<rubric.mermaid.layout.Part, integer>
  local gains = {}
  for _, part in ipairs(parts) do
    gains[part] = 0
  end
  for index, part in ipairs(parts) do
    for second = index + 1, #parts do
      local other = parts[second]
      local gain = crossings(other, part) - crossings(part, other)
      gains[part] = gains[part] + gain
      gains[other] = gains[other] - gain
    end
  end
  while #sorted < #parts do
    ---@type rubric.mermaid.layout.Part|nil
    local best
    local best_gain = -math.huge
    for _, part in ipairs(parts) do
      local free = not placed[part]
      for _, other in ipairs(earlier[part]) do
        free = free and placed[other] == true
      end
      if free and gains[part] > best_gain then
        best, best_gain = part, gains[part]
      end
    end
    if not best then
      break
    end
    placed[best] = true
    sorted[#sorted + 1] = best
    for _, part in ipairs(parts) do
      if not placed[part] then
        gains[part] = gains[part] - (crossings(best, part) - crossings(part, best))
      end
    end
  end
  for _, part in ipairs(parts) do
    -- Only a part with stubs on both sides can be in a circle, and cutting it breaks the circle.
    if not placed[part] and #part.ups > 0 and #part.downs > 0 then
      return sorted, part
    end
  end
  return sorted, nil
end

---The parts of a gap that need a track, in the order of their tracks. A circle of parts that
---each must come before the next is broken by cutting one of them in two.
---@param nets rubric.mermaid.layout.Net[]
---@param blocked integer[] cross positions no link may use: the sides of the frames the gap passes
---@return rubric.mermaid.layout.Part[] sorted the parts with a track, each after those it must follow
---@return table<rubric.mermaid.layout.Part, rubric.mermaid.layout.Part[]> earlier
---@return rubric.mermaid.layout.Part[] straight the parts that are one straight line
local function gap_parts(nets, blocked)
  ---@type rubric.mermaid.layout.Part[]
  local parts, straight = {}, {}
  ---@type table<integer, boolean>
  local taken = {}
  for _, c in ipairs(blocked) do
    taken[c] = true
  end
  for _, net in ipairs(nets) do
    ---@type rubric.mermaid.layout.Part
    local part = { net = net, ups = net.uppers, downs = net.lowers }
    local first, last = span(part)
    for _, ports in ipairs({ net.uppers, net.lowers }) do
      for _, port in ipairs(ports) do
        taken[column(port)] = true
      end
    end
    table.insert(first == last and straight or parts, part)
  end
  while true do
    local earlier = earlier_parts(parts)
    local sorted, stuck = sort_parts(parts, earlier)
    if not stuck then
      return sorted, earlier, straight
    end
    local upper, lower = split_part(stuck, taken)
    for index, part in ipairs(parts) do
      if part == stuck then
        parts[index] = upper
        table.insert(parts, index + 1, lower)
        break
      end
    end
  end
end

---Give the parts of a gap their tracks: each on the first track after the ones it must follow
---where the line along the track meets no other part's.
---@param nets rubric.mermaid.layout.Net[]
---@param blocked integer[] see gap_parts()
---@return rubric.mermaid.layout.Part[] parts all the parts of the gap
---@return integer tracks the number of tracks used
local function assign_tracks(nets, blocked)
  local sorted, earlier, straight = gap_parts(nets, blocked)
  ---@type { [1]: integer, [2]: integer }[][]
  local tracks = {}
  for _, part in ipairs(sorted) do
    local track = 1
    for _, other in ipairs(earlier[part]) do
      track = math.max(track, other.track + 1)
    end
    local first, last = span(part)
    local function taken()
      for _, used in ipairs(tracks[track] or {}) do
        if first <= used[2] + 1 and last >= used[1] - 1 then
          return true
        end
      end
      return false
    end
    while taken() do
      track = track + 1
    end
    part.track = track
    for index = #tracks + 1, track do
      tracks[index] = {}
    end
    table.insert(tracks[track], { first, last })
  end
  for _, part in ipairs(straight) do
    sorted[#sorted + 1] = part
  end
  return sorted, #tracks
end

---A gap as it is drawn.
---@class rubric.mermaid.layout.Gap
---@field parts rubric.mermaid.layout.Part[]
---@field first_track integer main position of its first track

---How many frames start in `rank` one inside the other, `cluster` the outermost of them.
---@param cluster rubric.mermaid.layout.Cluster
---@param rank integer
---@return integer
local function opening_depth(cluster, rank)
  local depth = 0
  for _, child in ipairs(cluster.children) do
    if child.first == rank then
      depth = math.max(depth, opening_depth(child, rank))
    end
  end
  return depth + 1
end

---The cross positions of the sides of the frames the gap after `rank` passes.
---@param clusters rubric.mermaid.layout.Cluster[]
---@param rank integer
---@return integer[]
local function blocked_columns(clusters, rank)
  ---@type integer[]
  local blocked = {}
  for _, cluster in ipairs(clusters) do
    if cluster.first <= rank and cluster.last > rank then
      blocked[#blocked + 1] = cluster.lefts[1].c
      blocked[#blocked + 1] = cluster.rights[1].c
    end
  end
  return blocked
end

---The frames whose left side on the cross axis (their top on the canvas, left to right and right
---to left) a line along a track of the gap after `rank` crosses.
---@param parts rubric.mermaid.layout.Part[] the parts of the gap
---@param clusters rubric.mermaid.layout.Cluster[]
---@param rank integer
---@return rubric.mermaid.layout.Cluster[]
local function crossed_frames(parts, clusters, rank)
  ---@type rubric.mermaid.layout.Cluster[]
  local crossed = {}
  for _, cluster in ipairs(clusters) do
    local left = cluster.lefts[1].c
    for _, part in ipairs(cluster.first <= rank and cluster.last > rank and parts or {}) do
      local first, last = span(part)
      if part.track and first < left and last > left then
        crossed[#crossed + 1] = cluster
        break
      end
    end
  end
  return crossed
end

---Give the frames that start in `rank` their tops, in the band before its boxes, and return where
---the boxes start.
---@param opening rubric.mermaid.layout.Cluster[] the clusters whose first rank it is
---@param rank integer
---@param start integer where the rank starts on the main axis
---@return integer
local function open_frames(opening, rank, start)
  local band = 0
  local depths = {}
  for _, cluster in ipairs(opening) do
    depths[cluster] = opening_depth(cluster, rank)
    band = math.max(band, 2 * depths[cluster])
  end
  for _, cluster in ipairs(opening) do
    cluster.top = start + band - 2 * depths[cluster]
  end
  return start + band
end

---Give a frame that ends in `rank` its bottom, after those nested in it that end there, and long
---enough for its title left to right and right to left (see place_main()).
---@param cluster rubric.mermaid.layout.Cluster
---@param rank integer
---@param after integer where the boxes of the rank end on the main axis
---@param direction rubric.mermaid.Direction
---@return integer bottom
local function close_frame(cluster, rank, after, direction)
  local bottom = after + 1
  for _, child in ipairs(cluster.children) do
    if child.last == rank then
      bottom = math.max(bottom, child.bottom + 2)
    end
  end
  if direction == "LR" or direction == "RL" then
    bottom = math.max(bottom, cluster.top + cluster.title_width + 5)
  end
  if direction == "RL" and cluster.crossed then
    bottom = math.max(bottom, cluster.crossed + cluster.title_width + 4)
  end
  cluster.bottom = bottom
  return bottom
end

---Place the ranks and the gaps between them along the main axis. A rank is as long as its
---longest box or label, and a shorter one sits in its middle; a gap has a row for each of its
---tracks, and one after them for the arrowheads. A rank where frames start has a band before its
---boxes for their tops, two rows for each frame nested in the next (its border and a blank row);
---one where frames end has a band after them for their bottoms. Left to right and right to left,
---the title of a frame runs along the main axis, from the start of its frame on the canvas: the
---frame is as long as its title needs, and the gaps whose lines cross the top side of the frame
---(on the canvas) are kept clear of the title.
---@param ranks rubric.mermaid.layout.Vertex[][]
---@param nets rubric.mermaid.layout.Net[][]
---@param metrics rubric.mermaid.layout.Metrics
---@param clusters rubric.mermaid.layout.Cluster[]
---@param direction rubric.mermaid.Direction
---@return rubric.mermaid.layout.Gap[] gaps
---@return integer extent the length of the diagram along the main axis
local function place_main(ranks, nets, metrics, clusters, direction)
  ---@type table<integer, rubric.mermaid.layout.Cluster[]>
  local opening, closing = {}, {}
  for _, cluster in ipairs(clusters) do
    opening[cluster.first] = opening[cluster.first] or {}
    table.insert(opening[cluster.first], cluster)
    closing[cluster.last] = closing[cluster.last] or {}
    table.insert(closing[cluster.last], cluster)
  end
  for _, list in pairs(closing) do
    -- The inner frames first: an outer one ends after them.
    table.sort(list, function(a, b)
      if a.depth ~= b.depth then
        return a.depth > b.depth
      end
      return a.index < b.index
    end)
  end
  ---@type rubric.mermaid.layout.Gap[]
  local gaps = {}
  local start = 0
  for index, rank in ipairs(ranks) do
    ---@type rubric.mermaid.layout.Part[], integer
    local parts, tracks = {}, 0
    ---@type rubric.mermaid.layout.Cluster[]
    local crossed = {}
    if nets[index] then
      parts, tracks = assign_tracks(nets[index], blocked_columns(clusters, index))
      crossed = metrics.horizontal and crossed_frames(parts, clusters, index) or {}
    end
    local size = 0
    for _, vertex in ipairs(rank) do
      size = math.max(size, vertex.msize)
    end
    -- A rank that only long edges pass, which a longer link makes: a cell of each of their lines.
    size = math.max(size, 1)
    local boxes = open_frames(opening[index] or {}, index, start)
    local finish = boxes + size
    for _, cluster in ipairs(direction == "LR" and crossed or {}) do
      -- The title ends before the gap; its frame started in this rank or before.
      finish = math.max(finish, cluster.top + cluster.title_width + 5)
    end
    for _, cluster in ipairs(closing[index] or {}) do
      finish = math.max(finish, close_frame(cluster, index, boxes + size, direction) + 1)
    end
    for _, vertex in ipairs(rank) do
      if vertex.label then
        vertex.label_m = boxes + math.floor((size - vertex.msize) / 2)
        vertex.label_msize = vertex.msize
      end
      -- The point of a long edge is a line through the whole rank, under its label if it has one.
      if vertex.node then
        vertex.m = boxes + math.floor((size - vertex.msize) / 2)
      else
        vertex.msize = finish - start
        vertex.m = start
      end
    end
    start = finish
    if nets[index] then
      local lead = metrics.lead
      -- A line with a head at both ends needs a cell between them, on a track or not.
      local least = tracks
      for _, net in ipairs(nets[index]) do
        -- A head next to the upper rank takes the first row.
        lead = net.upper_head and 1 or lead
        least = (net.upper_head and net.lower_head) and math.max(least, 1) or least
      end
      gaps[index] = { parts = parts, first_track = start + lead }
      start = start + math.max(metrics.min_gap, lead + least + 1)
    end
    for _, cluster in ipairs(direction == "RL" and crossed or {}) do
      cluster.crossed = start
    end
  end
  return gaps, start
end

---Draws on the canvas at positions given on the layout's two axes.
---@class rubric.mermaid.layout.Pen
---@field canvas rubric.mermaid.Canvas
---@field direction rubric.mermaid.Direction
---@field extent integer the length of the diagram along the main axis
local Pen = {}
Pen.__index = Pen

---The arrowhead of a forward edge and of a reversed one, by direction.
---@type table<rubric.mermaid.Direction, { [1]: string, [2]: string }>
local ARROWS = {
  TB = { "down", "up" },
  BT = { "up", "down" },
  LR = { "right", "left" },
  RL = { "left", "right" },
}

---The canvas cell of a position: the main axis is y for a top-down diagram and x for a
---left-to-right one, counted from the far end for the two reverse directions.
---@param m integer
---@param c integer
---@return integer x
---@return integer y
function Pen:cell(m, c)
  if self.direction == "TB" then
    return c, m
  elseif self.direction == "BT" then
    return c, self.extent - 1 - m
  elseif self.direction == "LR" then
    return m, c
  end
  return self.extent - 1 - m, c
end

---@param m1 integer
---@param c1 integer
---@param m2 integer
---@param c2 integer
---@param net? rubric.mermaid.layout.Net the net the line is part of; nil for the point of a long edge
---@param line? rubric.mermaid.Line the line of the point of a long edge; a net's lines are drawn with its own
function Pen:line(m1, c1, m2, c2, net, line)
  local x1, y1 = self:cell(m1, c1)
  local x2, y2 = self:cell(m2, c2)
  self.canvas:line(x1, y1, x2, y2, "edge", net and net.group, net and net.line or line)
end

---@param m integer
---@param c integer
---@param upward boolean the head points at the upper rank
---@param head rubric.mermaid.Head
function Pen:arrow(m, c, upward, head)
  local x, y = self:cell(m, c)
  self.canvas:arrow(x, y, ARROWS[self.direction][upward and 2 or 1], head)
end

---Draw the box of `vertex` with its label, each line in the middle of the room its shape leaves.
---@param vertex rubric.mermaid.layout.Vertex
---@return rubric.mermaid.layout.Box
function Pen:box(vertex)
  local x1, y1 = self:cell(vertex.m, vertex.c)
  local x2, y2 = self:cell(vertex.m + vertex.msize - 1, vertex.c + vertex.csize - 1)
  local x, y = math.min(x1, x2), math.min(y1, y2)
  local width, height = math.abs(x2 - x1) + 1, math.abs(y2 - y1) + 1
  local shape = vertex.node.shape
  self.canvas:box(x, y, width, height, shape)
  local extra = SHAPES[shape] or SHAPES.rect
  -- The extra lines of a shape are on its top and on its sides.
  local inner_x, inner_y = x + 1 + math.floor(extra.width / 2), y + 1 + extra.height
  local inner_width, inner_height = width - 2 - extra.width, height - 2 - extra.height
  local label = vertex.node.label
  local top = inner_y + math.floor((inner_height - #label) / 2)
  for index, line in ipairs(label) do
    local left = inner_x + math.floor((inner_width - vim.api.nvim_strwidth(line)) / 2)
    self.canvas:text(left, top + index - 1, line, "text")
  end
  return { id = vertex.node.id, x = x, y = y, width = width, height = height }
end

---Write the label of `vertex` over the line through it, each line of text in the middle of the
---label's room. In a left-to-right diagram the line runs along a line of the text: the spaces on
---either side of that one are written too, so the line stops a cell before the text.
---@param vertex rubric.mermaid.layout.Vertex with a label
function Pen:label(vertex)
  local label = vertex.label --[[@as string[] ]]
  local label_m = vertex.label_m --[[@as integer]]
  local x1, y1 = self:cell(label_m, vertex.c)
  local x2, y2 = self:cell(label_m + vertex.label_msize - 1, vertex.c + vertex.csize - 1)
  local x, y = math.min(x1, x2), math.min(y1, y2)
  local width = math.abs(x2 - x1) + 1
  local horizontal = self.direction == "LR" or self.direction == "RL"
  -- The row the line runs along, left to right: the one of the label's port.
  local _, line_row = self:cell(label_m, column(vertex.up[1]))
  for index, line in ipairs(label) do
    local row = y + index - 1
    if horizontal and row == line_row then
      self.canvas:text(x, row, (" "):rep(width), "text")
    end
    local left = x + 1 + math.floor((width - 2 - vim.api.nvim_strwidth(line)) / 2)
    self.canvas:text(left, row, line, "text")
  end
end

---Where the stub of an upper port starts on the main axis: on the border of its box, which the
---line joins, or next to the box when the stub ends in a head. A line cut short at a frame starts
---next to the frame, which it joins when it has no head.
---@param port rubric.mermaid.layout.Port
---@return integer
local function upper_end(port)
  if port.clip then
    return port.clip.bottom + 1
  end
  local vertex = port.vertex
  local head = port.net.upper_head ~= nil and vertex.node ~= nil
  return vertex.m + vertex.msize - (head and 0 or 1)
end

---Where the stub of a lower port ends on the main axis.
---@param port rubric.mermaid.layout.Port
---@return integer
local function lower_end(port)
  if port.clip then
    return port.clip.top - 1
  end
  local vertex = port.vertex
  local head = port.net.lower_head ~= nil and vertex.node ~= nil
  return vertex.m - (head and 1 or 0)
end

---Draw the line along the track of a part.
---@param part rubric.mermaid.layout.Part
---@param gap rubric.mermaid.layout.Gap
function Pen:track(part, gap)
  if part.track then
    local track = gap.first_track + part.track - 1
    local first, last = span(part)
    self:line(track, first, track, last, part.net)
  end
end

---Draw the stubs of a part, and the link to its other part. They are drawn after the lines
---along the tracks: where a stub crosses another net's track, it passes over it.
---@param part rubric.mermaid.layout.Part
---@param gap rubric.mermaid.layout.Gap
function Pen:stubs(part, gap)
  if not part.track then
    local upper, lower = part.ups[1], part.downs[1]
    self:line(upper_end(upper), column(upper), lower_end(lower), column(lower), part.net)
    return
  end
  local track = gap.first_track + part.track - 1
  for _, port in ipairs(part.ups) do
    self:line(upper_end(port), column(port), track, column(port), part.net)
  end
  for _, port in ipairs(part.downs) do
    self:line(track, column(port), lower_end(port), column(port), part.net)
  end
  if part.before then
    self:line(gap.first_track + part.before.track - 1, part.link, track, part.link, part.net)
  end
end

---Join the lines of a net that end at a frame without a head to the frame's border.
---@param net rubric.mermaid.layout.Net
function Pen:joins(net)
  for _, port in ipairs(net.upper_head and {} or net.uppers) do
    if port.clip then
      local x1, y1 = self:cell(upper_end(port), column(port))
      local x2, y2 = self:cell(port.clip.bottom, column(port))
      self.canvas:join(x1, y1, x2, y2)
    end
  end
  for _, port in ipairs(net.lower_head and {} or net.lowers) do
    if port.clip then
      local x1, y1 = self:cell(lower_end(port), column(port))
      local x2, y2 = self:cell(port.clip.top, column(port))
      self.canvas:join(x1, y1, x2, y2)
    end
  end
end

---Draw the frame of a cluster, with its own canvas group, and its title on the top side of the
---frame on the canvas: from the start of that side, or, top-down and bottom-up, after the lines
---that cross it when they leave no room before them (see title_place()).
---@param cluster rubric.mermaid.layout.Cluster
---@return rubric.mermaid.layout.Frame
function Pen:frame(cluster)
  local left, right = cluster.lefts[1].c, cluster.rights[1].c
  local x1, y1 = self:cell(cluster.top, left)
  local x2, y2 = self:cell(cluster.bottom, right)
  local x, y = math.min(x1, x2), math.min(y1, y2)
  local width, height = math.abs(x2 - x1) + 1, math.abs(y2 - y1) + 1
  local at = nil
  if self.direction == "TB" or self.direction == "BT" then
    -- The cross axis is x.
    at = title_place(cluster, left)
  end
  self.canvas:frame(x, y, width, height, cluster.title, -cluster.index, at)
  return { id = cluster.subgraph.id, x = x, y = y, width = width, height = height }
end

---Draw the heads of a net: next to the boxes and the frames at its ends that have one.
---@param net rubric.mermaid.layout.Net
function Pen:arrows(net)
  for _, port in ipairs(net.upper_head and net.uppers or {}) do
    if port.vertex.node or port.clip then
      self:arrow(upper_end(port), column(port), true, net.upper_head)
    end
  end
  for _, port in ipairs(net.lower_head and net.lowers or {}) do
    if port.vertex.node or port.clip then
      self:arrow(lower_end(port), column(port), false, net.lower_head)
    end
  end
end

---The vertices of each cluster in the rank whose band holds the top side of its frame on the
---canvas, whose lines cross that side: the first rank top-down, the last bottom-up.
---@param ranks rubric.mermaid.layout.Vertex[][]
---@param clusters rubric.mermaid.layout.Cluster[]
---@param direction rubric.mermaid.Direction
local function find_crossers(ranks, clusters, direction)
  for _, cluster in ipairs(clusters) do
    cluster.top_side = direction == "BT" and "down" or "up"
    local rank = ranks[direction == "BT" and cluster.last or cluster.first]
    for _, vertex in ipairs(rank) do
      if not vertex.border and inside(vertex.cluster, cluster) then
        cluster.crossers[#cluster.crossers + 1] = vertex
      end
    end
  end
end

---Draw `graph` as a text diagram.
---@param graph rubric.mermaid.Graph with at least one node
---@return rubric.mermaid.Canvas|nil canvas nil when the graph cannot be laid out
---@return rubric.mermaid.layout.Box[]|string boxes the boxes drawn, in the order of the graph's nodes; the reason when there is no canvas
---@return rubric.mermaid.layout.Frame[]|nil frames the frames of the subgraphs, in the order of the graph's subgraphs
function M.draw(graph)
  local metrics = (graph.direction == "LR" or graph.direction == "RL") and HORIZONTAL or VERTICAL
  local clusters, by_subgraph = make_clusters(graph)
  local vertices, edges = orient(graph, by_subgraph)
  assign_ranks(vertices, edges)
  span_clusters(vertices)
  local segments, err = split_edges(vertices, edges)
  if not segments then
    return nil, err or "cannot draw the diagram"
  end
  add_borders(vertices, clusters)
  local ranks = rank_lists(vertices)
  order_ranks(ranks, segments, clusters)
  local nets = build_nets(ranks, segments)
  size_vertices(vertices, metrics)
  place_cross(ranks, metrics)
  if #clusters > 0 then
    find_crossers(ranks, clusters, graph.direction)
    fit_frames(ranks, clusters, metrics)
    local ok, align_err = align_frames(ranks, clusters, metrics)
    if not ok then
      return nil, align_err or "cannot draw the diagram"
    end
  end
  close_gaps(ranks, nets, metrics, clusters)
  local gaps, extent = place_main(ranks, nets, metrics, clusters, graph.direction)

  ---@type rubric.mermaid.layout.Pen
  local pen = setmetatable({ canvas = Canvas.new(), direction = graph.direction, extent = extent }, Pen)
  -- The frames first, the outer ones before the ones nested in them: the lines pass over them.
  ---@type rubric.mermaid.layout.Frame[]
  local frames = {}
  local outer_first = { unpack(clusters) }
  table.sort(outer_first, function(a, b)
    if a.depth ~= b.depth then
      return a.depth < b.depth
    end
    return a.index < b.index
  end)
  for _, cluster in ipairs(outer_first) do
    frames[cluster.index] = pen:frame(cluster)
  end
  ---@type rubric.mermaid.layout.Box[]
  local boxes = {}
  for _, vertex in ipairs(vertices) do
    if vertex.node then
      boxes[#boxes + 1] = pen:box(vertex)
    elseif not vertex.border and not vertex.cut then
      -- Through the port of the point, which is in the middle of a label.
      local c = column(vertex.up[1])
      pen:line(vertex.m, c, vertex.m + vertex.msize - 1, c, nil, vertex.line)
    end
  end
  for _, gap in ipairs(gaps) do
    for _, part in ipairs(gap.parts) do
      pen:track(part, gap)
    end
  end
  for index, gap in ipairs(gaps) do
    for _, part in ipairs(gap.parts) do
      pen:stubs(part, gap)
    end
    for _, net in ipairs(nets[index]) do
      pen:arrows(net)
      pen:joins(net)
    end
  end
  -- The labels last: the lines that end at a label or pass through it are under its text.
  for _, vertex in ipairs(vertices) do
    if vertex.label then
      pen:label(vertex)
    end
  end
  return pen.canvas, boxes, frames
end

return M
