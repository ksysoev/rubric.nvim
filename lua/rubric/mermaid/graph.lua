---@brief The model of a diagram made of nodes and edges: what a parser builds and a layout draws.
--- Nodes keep the order they were first named in, an edge is kept once, and nothing here knows
--- the syntax the diagram was written in or how it will be drawn.

local M = {}

---@alias rubric.mermaid.Direction "TB"|"BT"|"LR"|"RL"

---The outline of a node: a rectangle, one with rounded corners, a stadium (round ends), a
---subroutine (double sides), a cylinder (a database), a circle, a rhombus (a decision) or a
---hexagon.
---@alias rubric.mermaid.Shape "rect"|"round"|"stadium"|"subroutine"|"cylinder"|"circle"|"rhombus"|"hexagon"

---How the line of an edge is drawn.
---@alias rubric.mermaid.Line "normal"|"dotted"|"thick"

---What an end of an edge has on it: an arrowhead, a circle or a cross.
---@alias rubric.mermaid.Head "arrow"|"circle"|"cross"

---@class rubric.mermaid.Node
---@field id string
---@field label string[] the lines of the node's text; its id until it gets a label
---@field shape rubric.mermaid.Shape "rect" until it gets another one

---@class rubric.mermaid.Edge
---@field from string id of the node the edge leaves
---@field to string id of the node the edge points at
---@field line rubric.mermaid.Line
---@field head? rubric.mermaid.Head what the end at `to` has; nil for none
---@field tail? rubric.mermaid.Head what the end at `from` has; nil for none
---@field length integer the least number of ranks the edge spans, from 1
---@field label? string[] the lines of the edge's text

---What an edge looks like, for `add_edge()`. A field left out is the one of a `-->` link,
---except the heads: with options, an end without a head has none.
---@class rubric.mermaid.EdgeOptions
---@field line? rubric.mermaid.Line default "normal"
---@field head? rubric.mermaid.Head
---@field tail? rubric.mermaid.Head
---@field length? integer default 1
---@field label? string[]

---@class rubric.mermaid.Graph
---@field direction rubric.mermaid.Direction where the edges point: top to bottom, left to right, or the reverse of either
---@field nodes rubric.mermaid.Node[] in the order they were first named
---@field edges rubric.mermaid.Edge[] in the order they were first written
---@field private by_id table<string, rubric.mermaid.Node>
---@field private seen table<string, rubric.mermaid.Edge> the edges added, by "from\0to"
local Graph = {}
Graph.__index = Graph

---An empty graph.
---@param direction? rubric.mermaid.Direction default "TB"
---@return rubric.mermaid.Graph
function M.new(direction)
  return setmetatable({ direction = direction or "TB", nodes = {}, edges = {}, by_id = {}, seen = {} }, Graph)
end

---Add the node `id`, or give the node a new label or shape when it exists.
---@param id string
---@param label? string[] the lines of its text; nil keeps the label it has
---@param shape? rubric.mermaid.Shape nil keeps the shape it has
---@return rubric.mermaid.Node
function Graph:add_node(id, label, shape)
  local node = self.by_id[id]
  if not node then
    node = { id = id, label = { id }, shape = "rect" }
    self.by_id[id] = node
    self.nodes[#self.nodes + 1] = node
  end
  if label then
    node.label = label
  end
  if shape then
    node.shape = shape
  end
  return node
end

---The node `id`, if the graph has it.
---@param id string
---@return rubric.mermaid.Node|nil
function Graph:node(id)
  return self.by_id[id]
end

---Whether two edges between the same nodes look the same.
---@param a rubric.mermaid.Edge
---@param b rubric.mermaid.Edge
---@return boolean
local function same_look(a, b)
  return a.line == b.line
    and a.head == b.head
    and a.tail == b.tail
    and a.length == b.length
    and vim.deep_equal(a.label, b.label)
end

---Add an edge between two nodes, which are added when they are missing. An edge the graph has
---already is not added again; another edge from and to the same nodes that looks different is an
---error, as a layout draws one line between them.
---@param from string
---@param to string
---@param opts? rubric.mermaid.EdgeOptions what the edge looks like; nil for a `-->` link
---@return true|nil ok
---@return string|nil err
function Graph:add_edge(from, to, opts)
  self:add_node(from)
  self:add_node(to)
  ---@type rubric.mermaid.Edge
  local edge
  if opts then
    edge = {
      from = from,
      to = to,
      line = opts.line or "normal",
      head = opts.head,
      tail = opts.tail,
      length = opts.length or 1,
      label = opts.label,
    }
  else
    edge = { from = from, to = to, line = "normal", head = "arrow", length = 1 }
  end
  local key = from .. "\0" .. to
  local seen = self.seen[key]
  if seen then
    if not same_look(seen, edge) then
      return nil, "parallel edges are not supported yet"
    end
    return true
  end
  self.seen[key] = edge
  self.edges[#self.edges + 1] = edge
  return true
end

return M
