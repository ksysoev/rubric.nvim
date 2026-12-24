---@brief Mermaid diagrams as text: the source of a diagram in, the lines of a Unicode drawing
--- out. `render()` finds the diagram's type from its first word, parses it, lays it out and
--- draws it, all in Lua and at once, and remembers the result until the text changes. A diagram
--- of a type rubric does not draw, or one it cannot parse, gives a short reason instead, which
--- is logged once. A diagram type is a parser and a layout (see TYPES): of flowcharts
--- (lua/rubric/mermaid/flowchart.lua, layout.lua, with the model in graph.lua) and of sequence
--- diagrams (lua/rubric/mermaid/sequence.lua, sequence_layout.lua). The canvas
--- (lua/rubric/mermaid/canvas.lua) and the reading of labels (lua/rubric/mermaid/text.lua) are
--- shared.
--- Nothing here touches a buffer: lua/rubric/elements/mermaid.lua shows the drawing. See
--- |rubric-mermaid|.

local M = {}

---A diagram type rubric draws.
---@class rubric.mermaid.Type
---@field name string
---@field keywords string[] the words a diagram of the type starts with
---@field draw fun(lines: string[]): rubric.mermaid.Canvas|nil, string|nil the canvas, or nil and a reason

---A drawn diagram.
---@class rubric.mermaid.Diagram
---@field lines string[] its rows as text
---@field chunks rubric.mermaid.canvas.Chunk[][] its rows as runs of one kind, for highlighting
---@field width integer screen columns of its widest row
---@field height integer the number of rows

---What is remembered of a diagram's text: the drawing, or why there is none.
---@class rubric.mermaid.Entry
---@field diagram? rubric.mermaid.Diagram
---@field err? string

---The largest graph that is laid out. The layout is done at once, while the editor waits, and
---its time grows faster than the graph: the worst graphs of this size (long edges that cross
---many ranks) take well under a third of a second, graphs a few times larger take seconds.
M.MAX_NODES = 100
M.MAX_EDGES = 100
---The most subgraphs that are laid out. Each frame adds a border item on either side in every
---rank it spans, and nested frames are put in line round after round: hundreds of them around a
---few nodes take a third of a second and a canvas of over a thousand rows.
M.MAX_SUBGRAPHS = 50
---The largest sequence diagram that is drawn: its participants, its messages and notes together,
---its blocks, and how deep they are nested. Its layout takes a time that grows with the items
---times the participants, a few tens of milliseconds at these sizes, but its drawing grows with
---both too: a row or more for every item, a column of text for every participant, and four
---columns for every level of blocks.
M.MAX_PARTICIPANTS = 30
M.MAX_SEQUENCE_ITEMS = 200
M.MAX_BLOCKS = 50
M.MAX_BLOCK_DEPTH = 8
---The most rows of a sequence diagram that are drawn, as `sequence_rows()` counts them. The
---limits above bound neither the lines of a text (`<br>`) nor the parts of a block (`else`,
---`and`, `option`), and each is a row over all the participants: a diagram of tens of thousands
---of them takes seconds.
M.MAX_SEQUENCE_ROWS = 1000
---The most `activate` and `deactivate` statements of a sequence diagram: they take no row, so
---no other limit counts them.
M.MAX_ACTIVATIONS = 1000
---The most columns of a sequence diagram that are drawn. No other limit bounds the length of a
---text, and a drawing is made cell by cell: the widest one of the most rows, full of text, takes
---a few hundred milliseconds, one of tens of thousands of columns seconds.
M.MAX_SEQUENCE_COLUMNS = 700

---The ranks that the long links of `graph` add to the layout: a link of length n crosses n - 1
---ranks between its ends, each a point to place like a node. A link with text is at least two
---ranks long, as the layout puts its text on a rank of its own.
---@param graph rubric.mermaid.Graph
---@return integer
local function long_link_ranks(graph)
  local ranks = 0
  for _, edge in ipairs(graph.edges) do
    local length = edge.label and math.max(edge.length, 2) or edge.length
    ranks = ranks + length - 1
  end
  return ranks
end

---@param lines string[]
---@return rubric.mermaid.Canvas|nil
---@return string|nil err
local function draw_flowchart(lines)
  local graph, err = require("rubric.mermaid.flowchart").parse(lines, M.MAX_EDGES)
  if not graph then
    return nil, err
  end
  if #graph.nodes > M.MAX_NODES or #graph.edges > M.MAX_EDGES then
    return nil, ("too large to draw (%d nodes, %d edges)"):format(#graph.nodes, #graph.edges)
  end
  if #graph.subgraphs > M.MAX_SUBGRAPHS then
    return nil, ("too large to draw (%d subgraphs)"):format(#graph.subgraphs)
  end
  -- Each rank a long link crosses is laid out like a node: a few links of a thousand dashes
  -- would take seconds under the limits above.
  local ranks = long_link_ranks(graph)
  if ranks > M.MAX_NODES then
    return nil, ("too large to draw (links %d ranks longer than the shortest)"):format(ranks)
  end
  local canvas, boxes = require("rubric.mermaid.layout").draw(graph)
  if not canvas then
    return nil, boxes --[[@as string]]
  end
  return canvas
end

---The rows that `items` take at most, as the layout places them
---(lua/rubric/mermaid/sequence_layout.lua): a row for each line of a text, one or two for the
---line of a message, the borders of a note and of a block, a line for each part of a block, and
---a blank row above a note, a block and a message without text, which the layout leaves out
---where there is one already.
---@param items rubric.mermaid.sequence.Item[]
---@return integer
local function item_rows(items)
  local rows = 0
  for _, item in ipairs(items) do
    if item.kind == "message" then
      rows = rows + math.max(#item.text, 1) + (item.from == item.to and 2 or 1)
    elseif item.kind == "note" then
      rows = rows + #item.text + 3
    elseif item.kind == "block" then
      rows = rows + 2
      for _, section in ipairs(item.sections) do
        rows = rows + 1 + math.max(item_rows(section.items), 1)
      end
    end
  end
  return rows
end

---The rows the drawing of `sequence` has at most: the boxes of its participants, a blank row
---below them, its items, and the row the lifelines end on.
---@param sequence rubric.mermaid.Sequence
---@return integer
local function sequence_rows(sequence)
  local box = 0
  for _, participant in ipairs(sequence.participants) do
    box = math.max(box, #participant.label + 2)
  end
  return box + 1 + item_rows(sequence.items) + 1
end

---@param lines string[]
---@return rubric.mermaid.Canvas|nil
---@return string|nil err
local function draw_sequence(lines)
  local sequence, err = require("rubric.mermaid.sequence").parse(lines)
  if not sequence then
    return nil, err
  end
  local counts = sequence.counts
  if #sequence.participants > M.MAX_PARTICIPANTS or counts.items > M.MAX_SEQUENCE_ITEMS then
    local reason = "too large to draw (%d participants, %d messages and notes)"
    return nil, reason:format(#sequence.participants, counts.items)
  end
  if counts.blocks > M.MAX_BLOCKS then
    return nil, ("too large to draw (%d blocks)"):format(counts.blocks)
  end
  if counts.depth > M.MAX_BLOCK_DEPTH then
    return nil, ("too large to draw (blocks nested %d deep)"):format(counts.depth)
  end
  if counts.activations > M.MAX_ACTIVATIONS then
    return nil, ("too large to draw (%d activations)"):format(counts.activations)
  end
  local rows = sequence_rows(sequence)
  if rows > M.MAX_SEQUENCE_ROWS then
    return nil, ("too large to draw (%d rows)"):format(rows)
  end
  return require("rubric.mermaid.sequence_layout").draw(sequence, M.MAX_SEQUENCE_COLUMNS)
end

---The diagram types rubric draws. The first one also gets a text that is of none of them: its
---parser words the reason.
---@type rubric.mermaid.Type[]
M.TYPES = {
  { name = "flowchart", keywords = { "flowchart", "graph" }, draw = draw_flowchart },
  { name = "sequence", keywords = { "sequenceDiagram" }, draw = draw_sequence },
}

---Texts remembered before the cache is emptied. An edited diagram is a new text on every
---redraw, so the cache must not grow with them.
M.CACHE_SIZE = 64

---@type table<string, rubric.mermaid.Entry>
local cache = {}
local cached = 0
---What the width of the text in the cached drawings depended on (`util.cell_env()`).
---@type string|nil
local cached_env
local stats = { hits = 0, misses = 0 }

---Why nothing is drawn while a box-drawing character takes two screen cells.
local WIDTH_REASON = "needs single-width box characters"
---Whether that reason is in the log already: it is logged once per session.
local width_logged = false

---The first word of a diagram, which names its type: of the first line that is not blank and
---not a `%%` comment. No-break spaces around a line are white space, as they are to the parser
---of sequence diagrams.
---@param lines string[]
---@return string|nil
local function keyword(lines)
  for _, line in ipairs(lines) do
    local text = require("rubric.mermaid.text").trim(line)
    if text ~= "" and not vim.startswith(text, "%%") then
      return text:match("^[^%s;]+")
    end
  end
  return nil
end

---@param lines string[]
---@return rubric.mermaid.Type|nil
local function type_of(lines)
  local word = keyword(lines)
  for _, kind in ipairs(M.TYPES) do
    if vim.tbl_contains(kind.keywords, word) then
      return kind
    end
  end
  return nil
end

---Draw the diagram `text`, without the cache.
---@param text string
---@return rubric.mermaid.Entry
local function build(text)
  local lines = vim.split(text, "\n", { plain = true })
  -- A text that is no flowchart goes to the flowchart parser too: it words the reason.
  local kind = type_of(lines) or M.TYPES[1]
  -- A layout that fails must not take the rest of the buffer's rendering with it.
  local ok, canvas, err = pcall(kind.draw, lines)
  if not ok then
    require("rubric.log").error("mermaid: drawing a %s failed: %s", kind.name, canvas)
    return { err = "cannot draw the diagram" }
  end
  if not canvas then
    return { err = err or "cannot draw the diagram" }
  end
  local chunks = canvas:chunks()
  return {
    diagram = { lines = canvas:lines(chunks), chunks = chunks, width = canvas:width(), height = canvas:height() },
  }
end

---Why no diagram can be drawn at all now, or nil when one can: the glyphs of a drawing must take
---one screen cell each. Asked on every call, as the answer changes with an option; logged once.
---@return string|nil
local function unfit()
  if require("rubric.mermaid.canvas").single_width() then
    return nil
  end
  if not width_logged then
    width_logged = true
    require("rubric.log").warn("mermaid: %s (see 'ambiwidth' and setcellwidths())", WIDTH_REASON)
  end
  return WIDTH_REASON
end

---Draw a Mermaid diagram as text. The result is cached by `text`; the reason a text cannot be
---drawn is logged when it enters the cache, so once per text. The cache is dropped when the widths
---of characters change ('emoji', setcellwidths()): a drawing is laid out by them. No diagram is drawn while the
---box-drawing characters are not one screen cell wide: that reason is logged once per session.
---@param text string the diagram's source, its lines joined by "\n"
---@return rubric.mermaid.Diagram|nil diagram the same table for the same text, while it is cached
---@return string|nil err a short reason when there is no diagram
function M.render(text)
  local reason = unfit()
  if reason then
    return nil, reason
  end
  local env = require("rubric.util").cell_env()
  if env ~= cached_env then
    cache, cached, cached_env = {}, 0, env
  end
  local entry = cache[text]
  if entry then
    stats.hits = stats.hits + 1
  else
    stats.misses = stats.misses + 1
    if cached >= M.CACHE_SIZE then
      cache, cached = {}, 0
    end
    entry = build(text)
    cache[text] = entry
    cached = cached + 1
    if entry.err then
      require("rubric.log").warn("mermaid: %s", entry.err)
    end
  end
  return entry.diagram, entry.err
end

---How often `render()` found its text in the cache, and how often it did not, since `reset()`.
---@return { hits: integer, misses: integer }
function M.stats()
  return { hits = stats.hits, misses = stats.misses }
end

---Forget every cached diagram and the counts of `stats()`.
function M.reset()
  cache, cached = {}, 0
  stats = { hits = 0, misses = 0 }
end

---The Mermaid section of :checkhealth rubric.
function M.health()
  if require("rubric.config").get().mermaid.enabled then
    vim.health.ok("Mermaid diagrams are rendered as text (`mermaid.enabled`)")
  else
    vim.health.info("Mermaid diagrams are not rendered: `mermaid.enabled` is false")
  end
  local types = {}
  for index, kind in ipairs(M.TYPES) do
    types[index] = ("%s (%s)"):format(kind.name, table.concat(kind.keywords, ", "))
  end
  vim.health.info("supported diagram types: " .. table.concat(types, "; "))
  vim.health.info("anything else in a mermaid block stays a code block, with the reason in the log")
end

return M
