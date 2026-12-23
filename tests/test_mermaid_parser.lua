-- The parser of Mermaid flowcharts and the diagram model it fills
-- (lua/rubric/mermaid/flowchart.lua, lua/rubric/mermaid/graph.lua). The modules touch no buffer:
-- the cases run in the runner, without a child Neovim.

local MiniTest = require("mini.test")

local flowchart = require("rubric.mermaid.flowchart")
local Graph = require("rubric.mermaid.graph")

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

-- Parse `source` (its lines joined by "\n") and return the graph as plain data.
local function parse(source)
  local graph, err = flowchart.parse(vim.split(source, "\n", { plain = true }))
  if not graph then
    return { err = err }
  end
  local nodes, edges = {}, {}
  for index, node in ipairs(graph.nodes) do
    nodes[index] = node.id .. "=" .. table.concat(node.label, "|")
  end
  for index, edge in ipairs(graph.edges) do
    edges[index] = edge.from .. ">" .. edge.to
  end
  return { direction = graph.direction, nodes = nodes, edges = edges }
end

local function err_of(source)
  return parse(source).err
end

T["header"] = MiniTest.new_set()

T["header"]["reads flowchart and graph with each direction"] = function()
  local directions = { TD = "TB", TB = "TB", BT = "BT", LR = "LR", RL = "RL" }
  for _, keyword in ipairs({ "flowchart", "graph" }) do
    for written, direction in pairs(directions) do
      eq(parse(keyword .. " " .. written .. "\nA"), { direction = direction, nodes = { "A=A" }, edges = {} })
    end
  end
end

T["header"]["draws top-down without a direction"] = function()
  eq(parse("graph\nA --> B").direction, "TB")
  eq(parse("flowchart;A --> B").direction, "TB")
end

T["header"]["may end with a semicolon and be followed by statements"] = function()
  eq(parse("graph LR;"), { err = "the diagram has no nodes" })
  eq(parse("graph LR; A --> B"), { direction = "LR", nodes = { "A=A", "B=B" }, edges = { "A>B" } })
end

T["header"]["comes after blank lines and comments"] = function()
  eq(parse("\n%% a comment\n  graph RL\nA").direction, "RL")
end

T["header"]["rejects an unknown direction"] = function()
  eq(err_of("graph XX\nA"), 'line 1: unknown direction "XX"')
  eq(err_of("graph td\nA"), 'line 1: unknown direction "td"')
  eq(err_of("graph TD A --> B"), 'line 1: cannot parse "A --> B"')
end

T["nodes"] = MiniTest.new_set()

T["nodes"]["show their id until they get a label"] = function()
  eq(parse("graph TD\nA\nB[Second]").nodes, { "A=A", "B=Second" })
end

T["nodes"]["keep the order they were first named in"] = function()
  eq(parse("graph TD\nC --> A\nB --> C\nA").nodes, { "C=C", "A=A", "B=B" })
end

T["nodes"]["take the last label given"] = function()
  eq(parse("graph TD\nA[One] --> B\nA[Two]\nB").nodes, { "A=Two", "B=B" })
end

T["nodes"]["have labels with spaces, punctuation and other scripts"] = function()
  eq(parse("graph TD\nA[  Read the  file, then: stop!  ]").nodes, { "A=Read the file, then: stop!" })
  eq(parse("graph TD\nя --> ж[Привет мир]"), {
    direction = "TB",
    nodes = { "я=я", "ж=Привет мир" },
    edges = { "я>ж" },
  })
  eq(parse("graph TD\nnode_1[日本語]").nodes, { "node_1=日本語" })
end

T["nodes"]["have quoted labels, which may hold a bracket"] = function()
  eq(parse('graph TD\nA["a [b] c"] --> B["x"]').nodes, { "A=a [b] c", "B=x" })
end

T["nodes"]["split their label at <br>"] = function()
  eq(parse("graph TD\nA[one<br>two<br/>three<br />four<BR>five]").nodes, { "A=one|two|three|four|five" })
  eq(parse("graph TD\nA[ one <br> two ]").nodes, { "A=one|two" })
end

T["nodes"]["need text in their label"] = function()
  eq(err_of("graph TD\nA[]"), "line 2: a node has an empty label")
  eq(err_of("graph TD\nA[ <br> ]"), "line 2: a node has an empty label")
  eq(err_of("graph TD\nA[open"), 'line 2: cannot parse "[open"')
end

T["nodes"]["may be named like a keyword when a link follows"] = function()
  eq(parse("graph TD\nstyle --> B").edges, { "style>B" })
  eq(parse("graph TD\nending --> classy").nodes, { "ending=ending", "classy=classy" })
end

T["edges"] = MiniTest.new_set()

T["edges"]["join two nodes, with or without spaces"] = function()
  eq(parse("graph TD\nA --> B\nC-->D\nE[e]-->F[f]").edges, { "A>B", "C>D", "E>F" })
end

T["edges"]["chain"] = function()
  eq(parse("graph TD\nA --> B --> C[Last] --> A"), {
    direction = "TB",
    nodes = { "A=A", "B=B", "C=Last" },
    edges = { "A>B", "B>C", "C>A" },
  })
end

T["edges"]["are separated by lines or semicolons"] = function()
  eq(parse("graph TD\nA --> B; B --> C;\n;C --> D").edges, { "A>B", "B>C", "C>D" })
end

T["edges"]["are kept once"] = function()
  eq(parse("graph TD\nA --> B\nA --> B\nB --> A\nA --> B").edges, { "A>B", "B>A" })
end

T["edges"]["need a node on both ends"] = function()
  eq(err_of("graph TD\nA -->"), "line 2: a link has no node after it")
  eq(err_of("graph TD\n--> B"), 'line 2: cannot parse "--> B"')
end

T["comments"] = MiniTest.new_set()

T["comments"]["are whole lines that start with %%"] = function()
  eq(parse("%% first\ngraph TD\n  %% indented\nA --> B\n%%{init: {}}%%").edges, { "A>B" })
end

T["comments"]["do not end a line"] = function()
  eq(err_of("graph TD\nA --> B %% not a comment"), 'line 2: cannot parse "%% not a comment"')
end

T["unsupported syntax"] = MiniTest.new_set()

-- Every construct rubric does not draw yet is an error that names its line, never a guess.
local UNSUPPORTED = {
  { "a round node", "A(text)", "line 2: node shapes are not supported yet" },
  { "a circle", "A((text))", "line 2: node shapes are not supported yet" },
  { "a rhombus", "A{text}", "line 2: node shapes are not supported yet" },
  { "a subroutine", "A[[text]]", "line 2: node shapes are not supported yet" },
  { "a cylinder", "A[(text)]", "line 2: node shapes are not supported yet" },
  { "a parallelogram", "A[/text/]", "line 2: node shapes are not supported yet" },
  { "a trapezoid", "A[\\text/]", "line 2: node shapes are not supported yet" },
  { "a flag", "A>text]", "line 2: node shapes are not supported yet" },
  { "a shape object", "A@{ shape: rect }", "line 2: node shapes are not supported yet" },
  { "a shape after a link", "A --> B{text}", "line 2: node shapes are not supported yet" },
  { "a label in bars", "A -->|yes| B", "line 2: edge labels are not supported yet" },
  { "a label in the link", "A -- yes --> B", "line 2: edge labels are not supported yet" },
  { "a label in a dotted link", "A -. yes .-> B", "line 2: edge labels are not supported yet" },
  { "a label in a thick link", "A == yes ==> B", "line 2: edge labels are not supported yet" },
  { "a label on an open link", "A ---|yes| B", "line 2: edge labels are not supported yet" },
  { "an open link", "A --- B", "line 2: only `-->` links are supported" },
  { "a dotted link", "A -.-> B", "line 2: only `-->` links are supported" },
  { "a thick link", "A ==> B", "line 2: only `-->` links are supported" },
  { "a circle end", "A --o B", "line 2: only `-->` links are supported" },
  { "a cross end", "A --x B", "line 2: only `-->` links are supported" },
  { "two arrowheads", "A <--> B", "line 2: only `-->` links are supported" },
  { "a longer link", "A ---> B", "line 2: only `-->` links are supported" },
  { "an invisible link", "A ~~~ B", "line 2: only `-->` links are supported" },
  { "a list of sources", "A & B --> C", "line 2: `&` is not supported yet" },
  { "a list of targets", "A --> B & C", "line 2: `&` is not supported yet" },
  { "a class on a node", "A:::warn --> B", "line 2: styles are not supported yet" },
  { "a subgraph", "subgraph one", "line 2: subgraphs are not supported yet" },
  { "the end of a subgraph", "end", "line 2: subgraphs are not supported yet" },
  { "a direction statement", "direction LR", "line 2: direction statements are not supported yet" },
  { "a style", "style A fill:#f9f", "line 2: styles are not supported yet" },
  { "a class definition", "classDef warn fill:#f9f", "line 2: styles are not supported yet" },
  { "a class", "class A warn", "line 2: styles are not supported yet" },
  { "a link style", "linkStyle 0 stroke:red", "line 2: styles are not supported yet" },
  { "a click action", "click A callback", "line 2: click actions are not supported yet" },
  { "a self-loop", "A --> A", "line 2: self-loops are not supported yet" },
  { "text after a node", "A B", 'line 2: cannot parse "B"' },
  { "text after a label", "A[a]b", 'line 2: cannot parse "b"' },
  { "other text", "?", 'line 2: cannot parse "?"' },
}

for _, case in ipairs(UNSUPPORTED) do
  T["unsupported syntax"]["rejects " .. case[1]] = function()
    eq(err_of("graph TD\n" .. case[2]), case[3])
  end
end

T["unsupported syntax"]["names the line of the construct"] = function()
  eq(err_of("graph TD\nA --> B\n\n%% comment\nB -->|no| C"), "line 5: edge labels are not supported yet")
end

T["unsupported syntax"]["rejects front matter"] = function()
  eq(err_of("---\ntitle: One\n---\ngraph TD\nA"), "line 1: front matter is not supported yet")
end

T["unsupported syntax"]["quotes only the start of a long piece of text"] = function()
  eq(err_of("graph TD\nA ? and then a lot more text follows"), 'line 2: cannot parse "? and then a lot mor…"')
end

T["other diagrams"] = MiniTest.new_set()

T["other diagrams"]["are not flowcharts"] = function()
  eq(err_of("sequenceDiagram\n  Alice->>Bob: Hi"), '"sequenceDiagram" is not supported')
  eq(err_of("stateDiagram-v2\n  [*] --> A"), '"stateDiagram-v2" is not supported')
  eq(err_of("pie title Pets"), '"pie" is not supported')
  eq(err_of("GRAPH TD\nA"), '"GRAPH" is not supported')
end

T["other diagrams"]["have no nodes when they are empty"] = function()
  eq(err_of(""), "the diagram is empty")
  eq(err_of("\n%% only a comment\n"), "the diagram is empty")
  eq(err_of("flowchart TD"), "the diagram has no nodes")
  eq(err_of("graph LR\n%% nothing\n;"), "the diagram has no nodes")
end

T["graph"] = MiniTest.new_set()

T["graph"]["adds the nodes of an edge and keeps an edge once"] = function()
  local graph = Graph.new("LR")
  graph:add_edge("a", "b")
  graph:add_edge("a", "b")
  graph:add_node("a", { "First", "node" })
  eq(graph.direction, "LR")
  eq(graph.nodes, { { id = "a", label = { "First", "node" } }, { id = "b", label = { "b" } } })
  eq(graph.edges, { { from = "a", to = "b" } })
  eq(graph:node("b"), { id = "b", label = { "b" } })
  eq(graph:node("c"), nil)
end

T["graph"]["is top-down by default"] = function()
  eq(Graph.new().direction, "TB")
end

return T
