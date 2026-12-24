---@brief The model of a diagram made of nodes and edges: what a parser builds and a layout draws.
--- Nodes keep the order they were first named in, an edge is kept once, and nothing here knows
--- the syntax the diagram was written in or how it will be drawn. Nodes may be grouped in
--- subgraphs, which nest: a node is a member of one subgraph at most, and an end of an edge may be
--- a subgraph instead of a node.

-- Interpreted on macOS arm64, not compiled by LuaJIT: see lua/rubric/mermaid/layout.lua.
if jit and jit.os == "OSX" and jit.arch == "arm64" then
  jit.off(true, true)
end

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
---@field from string id of the node the edge leaves, or of a subgraph
---@field to string id of the node the edge points at, or of a subgraph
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

---A group of nodes drawn in a frame with a title. Its own nodes are its direct members; the nodes
---of the subgraphs nested in it are inside its frame too.
---@class rubric.mermaid.Subgraph
---@field id string
---@field title string[] the lines of its title; its id until it gets one
---@field parent? rubric.mermaid.Subgraph the subgraph it is nested in; nil for one at the top
---@field children rubric.mermaid.Subgraph[] the subgraphs nested directly in it, in the order they were added
---@field nodes string[] the ids of its direct members, in the order they were added

---@class rubric.mermaid.Graph
---@field direction rubric.mermaid.Direction where the edges point: top to bottom, left to right, or the reverse of either
---@field nodes rubric.mermaid.Node[] in the order they were first named
---@field edges rubric.mermaid.Edge[] in the order they were first written
---@field subgraphs rubric.mermaid.Subgraph[] in the order they were added, but a subgraph after the one it is nested in
---@field private by_id table<string, rubric.mermaid.Node>
---@field private seen table<string, rubric.mermaid.Edge> the edges added, by "from\0to"
---@field private subgraph_by_id table<string, rubric.mermaid.Subgraph>
---@field private member_of table<string, rubric.mermaid.Subgraph> the subgraph of each member node, by its id
local Graph = {}
Graph.__index = Graph

---An empty graph.
---@param direction? rubric.mermaid.Direction default "TB"
---@return rubric.mermaid.Graph
function M.new(direction)
  return setmetatable({
    direction = direction or "TB",
    nodes = {},
    edges = {},
    subgraphs = {},
    by_id = {},
    seen = {},
    subgraph_by_id = {},
    member_of = {},
  }, Graph)
end

---Add the node `id`, or give the node a new label or shape when it exists. The id must not be
---the one of a subgraph.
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

---Add an edge between two nodes, which are added when they are missing, or between a node and a
---subgraph or two subgraphs: an id that names a subgraph is that subgraph. An edge the graph has
---already is not added again; another edge from and to the same ends that looks different is an
---error, as a layout draws one line between them.
---@param from string
---@param to string
---@param opts? rubric.mermaid.EdgeOptions what the edge looks like; nil for a `-->` link
---@return true|nil ok
---@return string|nil err
function Graph:add_edge(from, to, opts)
  for _, id in ipairs({ from, to }) do
    if not self.subgraph_by_id[id] then
      self:add_node(id)
    end
  end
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

---Take the node `id` out of the graph, with its membership: a parser that added a node for an id
---that turns out to name a subgraph. Its edges stay, their end now being the subgraph.
---@param id string
function Graph:remove_node(id)
  local node = self.by_id[id]
  if not node then
    return
  end
  self.by_id[id] = nil
  for index, other in ipairs(self.nodes) do
    if other == node then
      table.remove(self.nodes, index)
      break
    end
  end
  local subgraph = self.member_of[id]
  if subgraph then
    self.member_of[id] = nil
    for index, member in ipairs(subgraph.nodes) do
      if member == id then
        table.remove(subgraph.nodes, index)
        break
      end
    end
  end
end

---Add the subgraph `id`, nested in `parent` or at the top.
---@param id string
---@param title? string[] the lines of its title; nil for its id
---@param parent? rubric.mermaid.Subgraph
---@return rubric.mermaid.Subgraph|nil subgraph nil when the graph has a subgraph or a node of that id
---@return string|nil err
function Graph:add_subgraph(id, title, parent)
  if self.subgraph_by_id[id] then
    return nil, ('two subgraphs are named "%s"'):format(id)
  end
  if self.by_id[id] then
    return nil, ('"%s" names a node and a subgraph'):format(id)
  end
  ---@type rubric.mermaid.Subgraph
  local subgraph = { id = id, title = title or { id }, parent = parent, children = {}, nodes = {} }
  self.subgraph_by_id[id] = subgraph
  self.subgraphs[#self.subgraphs + 1] = subgraph
  if parent then
    parent.children[#parent.children + 1] = subgraph
  end
  return subgraph
end

---Nest `subgraph`, which is at the top, in `parent`, with the subgraphs in it: a parser that
---learns only after both were added that one is in the other. `parent` must not be in `subgraph`.
---@param subgraph rubric.mermaid.Subgraph
---@param parent rubric.mermaid.Subgraph
function Graph:nest(subgraph, parent)
  subgraph.parent = parent
  parent.children[#parent.children + 1] = subgraph
  -- Keep each subgraph after the one it is in: the subgraphs at the top in their order, each
  -- followed by the ones in it.
  local ordered = {}
  ---@param list rubric.mermaid.Subgraph[]
  local function add(list)
    for _, each in ipairs(list) do
      ordered[#ordered + 1] = each
      add(each.children)
    end
  end
  local top = vim.tbl_filter(function(each)
    return each.parent == nil
  end, self.subgraphs)
  add(top)
  self.subgraphs = ordered
end

---Make the node `id` a direct member of `subgraph`. A node is a member of one subgraph at most:
---one that is a member already stays where it is.
---@param subgraph rubric.mermaid.Subgraph
---@param id string a node of the graph
---@return boolean added
function Graph:add_member(subgraph, id)
  if self.member_of[id] or not self.by_id[id] then
    return false
  end
  self.member_of[id] = subgraph
  subgraph.nodes[#subgraph.nodes + 1] = id
  return true
end

---The subgraph `id`, if the graph has it.
---@param id string
---@return rubric.mermaid.Subgraph|nil
function Graph:subgraph(id)
  return self.subgraph_by_id[id]
end

---The subgraph the node `id` is a direct member of, or nil for a node at the top.
---@param id string
---@return rubric.mermaid.Subgraph|nil
function Graph:subgraph_of(id)
  return self.member_of[id]
end

---Whether `inner` is `outer` or nested in it, at any depth.
---@param inner rubric.mermaid.Subgraph|nil
---@param outer rubric.mermaid.Subgraph
---@return boolean
function M.within(inner, outer)
  while inner do
    if inner == outer then
      return true
    end
    inner = inner.parent
  end
  return false
end

return M
