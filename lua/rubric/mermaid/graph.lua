---@brief The model of a diagram made of nodes and edges: what a parser builds and a layout draws.
--- Nodes keep the order they were first named in, an edge is kept once, and nothing here knows
--- the syntax the diagram was written in or how it will be drawn.

local M = {}

---@alias rubric.mermaid.Direction "TB"|"BT"|"LR"|"RL"

---@class rubric.mermaid.Node
---@field id string
---@field label string[] the lines of the node's text; its id until it gets a label

---@class rubric.mermaid.Edge
---@field from string id of the node the edge leaves
---@field to string id of the node the edge points at

---@class rubric.mermaid.Graph
---@field direction rubric.mermaid.Direction where the edges point: top to bottom, left to right, or the reverse of either
---@field nodes rubric.mermaid.Node[] in the order they were first named
---@field edges rubric.mermaid.Edge[] in the order they were first written
---@field private by_id table<string, rubric.mermaid.Node>
---@field private seen table<string, boolean> the edges added, by "from\0to"
local Graph = {}
Graph.__index = Graph

---An empty graph.
---@param direction? rubric.mermaid.Direction default "TB"
---@return rubric.mermaid.Graph
function M.new(direction)
  return setmetatable({ direction = direction or "TB", nodes = {}, edges = {}, by_id = {}, seen = {} }, Graph)
end

---Add the node `id`, or give the node a new label when it exists.
---@param id string
---@param label? string[] the lines of its text; nil keeps the label it has
---@return rubric.mermaid.Node
function Graph:add_node(id, label)
  local node = self.by_id[id]
  if not node then
    node = { id = id, label = { id } }
    self.by_id[id] = node
    self.nodes[#self.nodes + 1] = node
  end
  if label then
    node.label = label
  end
  return node
end

---The node `id`, if the graph has it.
---@param id string
---@return rubric.mermaid.Node|nil
function Graph:node(id)
  return self.by_id[id]
end

---Add an edge between two nodes, which are added when they are missing. An edge the graph has
---already is not added again.
---@param from string
---@param to string
function Graph:add_edge(from, to)
  self:add_node(from)
  self:add_node(to)
  local key = from .. "\0" .. to
  if not self.seen[key] then
    self.seen[key] = true
    self.edges[#self.edges + 1] = { from = from, to = to }
  end
end

return M
