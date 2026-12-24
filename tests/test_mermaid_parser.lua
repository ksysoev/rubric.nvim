-- The parser of Mermaid flowcharts and the diagram model it fills
-- (lua/rubric/mermaid/flowchart.lua, lua/rubric/mermaid/graph.lua). The modules touch no buffer:
-- the cases run in the runner, without a child Neovim.

local MiniTest = require("mini.test")

local flowchart = require("rubric.mermaid.flowchart")
local Graph = require("rubric.mermaid.graph")

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

-- What an edge looks like where it is not a `-->` link: "line=thick head=none tail=circle
-- length=2 label=yes", only the fields that differ, a label with its lines joined by "|"; "" for
-- a `-->` link.
local function look(edge)
  local parts = {}
  if edge.line ~= "normal" then
    parts[#parts + 1] = "line=" .. edge.line
  end
  if edge.head ~= "arrow" then
    parts[#parts + 1] = "head=" .. (edge.head or "none")
  end
  if edge.tail then
    parts[#parts + 1] = "tail=" .. edge.tail
  end
  if edge.length ~= 1 then
    parts[#parts + 1] = "length=" .. edge.length
  end
  if edge.label then
    parts[#parts + 1] = "label=" .. table.concat(edge.label, "|")
  end
  return table.concat(parts, " ")
end

-- Parse `source` (its lines joined by "\n") and return the graph as plain data: a node as
-- "id=label" with its lines joined by "|" and its shape after it when it is not a rectangle
-- ("id=label (round)"), an edge as "from>to" and how it looks (see look()) after it when it is no
-- `-->` link, and, when there are subgraphs, a subgraph as "id=title: members", with "<parent"
-- after the id of a nested one ("inner<outer=Inner: b c").
local function parse(source)
  local graph, err = flowchart.parse(vim.split(source, "\n", { plain = true }))
  if not graph then
    return { err = err }
  end
  local nodes, edges = {}, {}
  for index, node in ipairs(graph.nodes) do
    nodes[index] = node.id .. "=" .. table.concat(node.label, "|")
    if node.shape ~= "rect" then
      nodes[index] = nodes[index] .. " (" .. node.shape .. ")"
    end
  end
  for index, edge in ipairs(graph.edges) do
    local kind = look(edge)
    edges[index] = edge.from .. ">" .. edge.to .. (kind ~= "" and " " .. kind or "")
  end
  if #graph.subgraphs == 0 then
    return { direction = graph.direction, nodes = nodes, edges = edges }
  end
  local subgraphs = {}
  for index, subgraph in ipairs(graph.subgraphs) do
    subgraphs[index] = ("%s%s=%s: %s"):format(
      subgraph.id,
      subgraph.parent and "<" .. subgraph.parent.id or "",
      table.concat(subgraph.title, "|"),
      table.concat(subgraph.nodes, " ")
    )
  end
  return { direction = graph.direction, nodes = nodes, edges = edges, subgraphs = subgraphs }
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

T["nodes"]["have a shape by their brackets"] = function()
  eq(
    parse(
      "graph TD\na[rect]\nb(round)\nc([stadium])\nd[[subroutine]]\ne[(cylinder)]\nf((circle))\ng{rhombus}\nh{{hexagon}}"
    ).nodes,
    {
      "a=rect",
      "b=round (round)",
      "c=stadium (stadium)",
      "d=subroutine (subroutine)",
      "e=cylinder (cylinder)",
      "f=circle (circle)",
      "g=rhombus (rhombus)",
      "h=hexagon (hexagon)",
    }
  )
end

T["nodes"]["take the last shape given"] = function()
  eq(parse("graph TD\nA(One) --> B\nA{Two}\nA").nodes, { "A=Two (rhombus)", "B=B" })
end

T["nodes"]["have quoted text with brackets, bars and quotes of another kind in any shape"] = function()
  eq(parse('graph TD\nA["a (b) | c"] --> B("x [y] {z}")\nC{"it\'s"}\nD(("(1)"))').nodes, {
    "A=a (b) | c",
    "B=x [y] {z} (round)",
    "C=it's (rhombus)",
    "D=(1) (circle)",
  })
end

T["nodes"]["have no brackets in unquoted text"] = function()
  eq(err_of("graph TD\nA[a (b) c]"), 'line 2: cannot parse "[a (b) c]"')
  eq(err_of("graph TD\nA(a [b] c)"), 'line 2: cannot parse "(a [b] c)"')
  eq(err_of("graph TD\nA(open"), 'line 2: cannot parse "(open"')
  eq(err_of("graph TD\nA[(open]"), 'line 2: cannot parse "[(open]"')
  eq(err_of('graph TD\nA["open]'), 'line 2: cannot parse "["open]"')
  eq(err_of('graph TD\nA["a"b]'), 'line 2: cannot parse "["a"b]"')
  eq(err_of("graph TD\nA(())"), "line 2: a node has an empty label")
end

T["nodes"]["turn entity codes into characters"] = function()
  eq(parse('graph TD\nA["A double quote:#quot;"] --> B["A dec char:#9829;"]').nodes, {
    'A=A double quote:"',
    "B=A dec char:♥",
  })
  eq(parse("graph TD\nA[#amp; #lt;b#gt; #35;1 #apos;x#apos; a#nbsp;b]").nodes, { "A=& <b> #1 'x' a b" })
  -- Read after the lines are split: `#lt;br>` is text.
  eq(parse("graph TD\nA[a #lt;br> b]").nodes, { "A=a <br> b" })
end

T["nodes"]["keep codes that stand for no character as written"] = function()
  eq(parse("graph TD\nA[#unknown; #0; #10; #55296; #1114112; # ; #;]").nodes, {
    "A=#unknown; #0; #10; #55296; #1114112; # ; #;",
  })
end

T["nodes"]["skip a class after them"] = function()
  eq(parse("graph TD\nA:::warn --> B(b):::ok-2 & C:::x_y"), {
    direction = "TB",
    nodes = { "A=A", "B=b (round)", "C=C" },
    edges = { "A>B", "A>C" },
  })
  eq(err_of("graph TD\nA::: --> B"), 'line 2: cannot parse "::: --> B"')
end

T["nodes"]["skip a class right before a link, leaving the link its dashes"] = function()
  eq(parse("graph TD\nA:::foo-->B").edges, { "A>B" })
  eq(parse("graph TD\nA[x]:::foo-.->B").edges, { "A>B line=dotted" })
  eq(parse("graph TD\nA:::my-class---B").edges, { "A>B head=none" })
  eq(parse("graph TD\nA:::foo==>B:::bar-2--xC").edges, { "A>B line=thick", "B>C head=cross" })
  eq(parse("graph TD\nA:::foo-- text -->B").edges, { "A>B label=text" })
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

T["edges"]["have a line, heads and a length by the way they are written"] = function()
  local links = {
    { "-->", "A>B" },
    { "---", "A>B head=none" },
    { "-.->", "A>B line=dotted" },
    { "-.-", "A>B line=dotted head=none" },
    { "==>", "A>B line=thick" },
    { "===", "A>B line=thick head=none" },
    { "--o", "A>B head=circle" },
    { "--x", "A>B head=cross" },
    { "-.-o", "A>B line=dotted head=circle" },
    { "==x", "A>B line=thick head=cross" },
    { "<-->", "A>B tail=arrow" },
    { "o--o", "A>B head=circle tail=circle" },
    { "x--x", "A>B head=cross tail=cross" },
    { "<-.->", "A>B line=dotted tail=arrow" },
    { "<==>", "A>B line=thick tail=arrow" },
    { "--->", "A>B length=2" },
    { "---->", "A>B length=3" },
    { "----", "A>B head=none length=2" },
    { "-..->", "A>B line=dotted length=2" },
    { "-..-", "A>B line=dotted head=none length=2" },
    { "-...-", "A>B line=dotted head=none length=3" },
    { "===>", "A>B line=thick length=2" },
    { "====", "A>B line=thick head=none length=2" },
    { "<---->", "A>B tail=arrow length=3" },
  }
  for _, case in ipairs(links) do
    eq({ case[1], parse("graph TD\nA " .. case[1] .. " B").edges }, { case[1], { case[2] } })
    -- Without spaces too, but for a head of `o` or `x` at the start: that would be part of the id.
    if not case[1]:match("^[ox]") then
      eq({ case[1], parse("graph TD\nA" .. case[1] .. "B").edges }, { case[1], { case[2] } })
    end
  end
end

T["edges"]["have no text after a dotted line of two dots"] = function()
  eq(parse("graph TD\nA -..- B -.-> C").edges, { "A>B line=dotted head=none length=2", "B>C line=dotted" })
end

T["edges"]["take o and x before a line as a node when a space follows"] = function()
  eq(parse("graph TD\no --> x\nx --o o").edges, { "o>x", "x>o head=circle" })
end

T["edges"]["need the same head at both ends, or one at the end only"] = function()
  eq(err_of("graph TD\nA <-- B"), 'line 2: cannot parse "<-- B"')
  eq(err_of("graph TD\nA <--o B"), 'line 2: cannot parse "<--o B"')
  eq(err_of("graph TD\nA o--x B"), 'line 2: cannot parse "o--x B"')
  eq(err_of("graph TD\nA o-- B"), 'line 2: cannot parse "o-- B"')
end

T["edges"]["are no other dashes or signs"] = function()
  eq(err_of("graph TD\nA - B"), 'line 2: cannot parse "- B"')
  eq(err_of("graph TD\nA -> B"), 'line 2: cannot parse "-> B"')
  eq(err_of("graph TD\nA => B"), 'line 2: cannot parse "=> B"')
  eq(err_of("graph TD\nA -.. B"), 'line 2: cannot parse "-.. B"')
end

T["edges"]["join every node of a group with & to every node of the next"] = function()
  eq(parse("graph TB\nA & B--> C & D"), {
    direction = "TB",
    nodes = { "A=A", "B=B", "C=C", "D=D" },
    edges = { "A>C", "A>D", "B>C", "B>D" },
  })
  eq(parse("graph LR\na --> b & c--> d").edges, { "a>b", "a>c", "b>d", "c>d" })
  eq(parse("graph LR\nA[a] & B(b) ==> C").edges, { "A>C line=thick", "B>C line=thick" })
  eq(parse("graph LR\nA & B").nodes, { "A=A", "B=B" })
  eq(err_of("graph LR\nA & --> B"), 'line 2: cannot parse "--> B"')
  eq(err_of("graph LR\nA --> B &"), "line 2: `&` has no node after it")
  eq(err_of("graph LR\nA & B --> B"), "line 2: self-loops are not supported yet")
end

T["edges"]["are one between two nodes"] = function()
  eq(parse("graph TD\nA --- B\nA --- B\nB ==> A").edges, { "A>B head=none", "B>A line=thick" })
  eq(err_of("graph TD\nA --> B\nA --- B"), "line 3: parallel edges are not supported yet")
  eq(err_of("graph TD\nA --> B\nA ---> B"), "line 3: parallel edges are not supported yet")
  eq(err_of("graph TD\nA & B --> C\nB -.-> C"), "line 3: parallel edges are not supported yet")
end

T["edges"]["have a label in bars after the link, or inside it"] = function()
  local links = {
    { "-->|yes|", "A>B label=yes" },
    { "--> |yes|", "A>B label=yes" },
    { '-->|"a | b"|', "A>B label=a | b" },
    { "-->|One<br>Two  lines|", "A>B label=One|Two lines" },
    { "---|yes|", "A>B head=none label=yes" },
    { "-.->|yes|", "A>B line=dotted label=yes" },
    { "==>|yes|", "A>B line=thick label=yes" },
    { "<-->|yes|", "A>B tail=arrow label=yes" },
    { "---->|No|", "A>B length=3 label=No" },
    { "-- yes -->", "A>B label=yes" },
    { '-- "a -- b" -->', "A>B label=a -- b" },
    { "-- This is the text! ---", "A>B head=none label=This is the text!" },
    { "-- No ---->", "A>B length=3 label=No" },
    { "-- yes --o", "A>B head=circle label=yes" },
    { "-. yes .->", "A>B line=dotted label=yes" },
    { "-. yes .-", "A>B line=dotted head=none label=yes" },
    { "== yes ==>", "A>B line=thick label=yes" },
    { "== yes ===", "A>B line=thick head=none label=yes" },
    { "-- #quot;yes#quot; -->", 'A>B label="yes"' },
  }
  for _, case in ipairs(links) do
    eq({ case[1], parse("graph TD\nA " .. case[1] .. " B").edges }, { case[1], { case[2] } })
  end
  eq(parse("graph LR\nA-- text -->B").edges, { "A>B label=text" })
  eq(parse("graph LR\nA---|This is the text|B").edges, { "A>B head=none label=This is the text" })
end

T["edges"]["have labels in a chain and from a group"] = function()
  eq(parse("graph LR\nA -- text --> B -- text2 --> C").edges, { "A>B label=text", "B>C label=text2" })
  eq(parse("graph TD\nA --> B -- yes --> C").edges, { "A>B", "B>C label=yes" })
  eq(parse("graph TD\nA & B -->|go| C").edges, { "A>C label=go", "B>C label=go" })
  eq(err_of("graph TD\nA -->|yes| B\nA -->|no| B"), "line 3: parallel edges are not supported yet")
  eq(err_of("graph TD\nA -->|| B"), 'line 2: cannot parse "-->|| B"')
end

T["edges"]["need a node on both ends"] = function()
  eq(err_of("graph TD\nA -->"), "line 2: a link has no node after it")
  eq(err_of("graph TD\n--> B"), 'line 2: cannot parse "--> B"')
end

T["edges"]["stop the parse at an edge past the limit"] = function()
  local froms, tos = {}, {}
  for index = 1, 1000 do
    froms[index] = "A" .. index
    tos[index] = "B" .. index
  end
  local lines = { "graph TD", table.concat(froms, " & ") .. " --> " .. table.concat(tos, " & ") }
  local start = vim.uv.hrtime()
  eq({ flowchart.parse(lines, 100) }, { nil, "too large to draw (more than 100 edges)" })
  -- A million pairs would take a second.
  eq((vim.uv.hrtime() - start) / 1e6 < 100, true)
  local chain = { "graph TD", "a --> b & c & d" }
  eq(#assert(flowchart.parse(chain, 3)).edges, 3)
  eq({ flowchart.parse(chain, 2) }, { nil, "too large to draw (more than 2 edges)" })
  -- A node named twice in a group is linked once.
  eq(#assert(flowchart.parse({ "graph TD", "a & a & a --> b & b" }, 1)).edges, 1)
end

T["styles"] = MiniTest.new_set()

T["styles"]["are read and left out, up to the end of their statement"] = function()
  local source = table.concat({
    "graph LR",
    "id1(Start)-->id2(Stop)",
    "style id1 fill:#f9f,stroke:#333,stroke-width:4px",
    "style id2 fill:#bbf,stroke:#f66,stroke-width:2px,color:#fff,stroke-dasharray: 5 5",
    "classDef someclass fill:#f96;",
    "classDef foo,bar stroke:#f00",
    "class id1,id2 someclass",
    "linkStyle 0 stroke:#ff3,stroke-width:4px,color:red;",
    "linkStyle default interpolate cardinal",
    'click id1 callback "Tooltip for a callback"',
    'click id2 href "https://www.github.com" "Open this in a new tab" _blank',
    "A --> B; style A fill:#f00; B --> C",
    'click C href "https://example.com/?a=1;b=2" "A; tooltip"; C --> D',
    "classDef",
  }, "\n")
  eq(parse(source), {
    direction = "LR",
    nodes = { "id1=Start (round)", "id2=Stop (round)", "A=A", "B=B", "C=C", "D=D" },
    edges = { "id1>id2", "A>B", "B>C", "C>D" },
  })
end

T["styles"]["add the node a style is for"] = function()
  eq(parse("graph TD\nA --> B\nstyle C fill:#f00").nodes, { "A=A", "B=B", "C=C" })
  eq(parse("graph TD\nstyle C fill:#f00\nA --> C").nodes, { "C=C", "A=A" })
  -- Not in the subgraph it is written in, and not for the id of a subgraph.
  eq(parse("graph TD\nsubgraph one\n  a\n  style c fill:#f00\nend").subgraphs, { "one=one: a" })
  eq(parse("graph TD\nsubgraph one\n  a\nend\nstyle one fill:#f00").nodes, { "a=a" })
  eq(parse("graph TD\nstyle one fill:#f00\nsubgraph one\n  a\nend").nodes, { "a=a" })
end

T["subgraphs"] = MiniTest.new_set()

T["subgraphs"]["are named by an id, an id and a title, a quoted title or words"] = function()
  local source = table.concat({
    "graph TD",
    "subgraph one",
    "  a",
    "end",
    "subgraph two [Second one]",
    "  b",
    "end",
    "subgraph three[Third]",
    "  c",
    "end",
    'subgraph four["A (quoted) [title]"]',
    "  d",
    "end",
    'subgraph "Quoted only"',
    "  e",
    "end",
    "subgraph Title with  spaces",
    "  f",
    "end",
    "subgraph six [one<br>two #amp; more]",
    "  g",
    "end",
  }, "\n")
  eq(parse(source).subgraphs, {
    "one=one: a",
    "two=Second one: b",
    "three=Third: c",
    "four=A (quoted) [title]: d",
    "Quoted only=Quoted only: e",
    "Title with spaces=Title with spaces: f",
    "six=one|two & more: g",
  })
end

T["subgraphs"]["end their header at a semicolon, and statements may follow it"] = function()
  eq(parse("graph TB; subgraph one; a1-->a2; end").subgraphs, { "one=one: a1 a2" })
  eq(parse("graph TB\nsubgraph one [Title] ; a1\nend").subgraphs, { "one=Title: a1" })
  eq(parse('graph TB\nsubgraph "Quoted";a1;end').subgraphs, { "Quoted=Quoted: a1" })
  eq(parse("graph TB\nsubgraph Title with spaces ;a1\nend").subgraphs, { "Title with spaces=Title with spaces: a1" })
end

T["subgraphs"]["nest, and a node is a member of the first one to end that names it"] = function()
  local source = table.concat({
    "graph TD",
    "x --> b",
    "subgraph outer [Outer]",
    "  a --> b",
    "  subgraph inner [Inner]",
    "    b --> c",
    "  end",
    "  c --> d",
    "end",
    "subgraph other",
    "  d & x",
    "end",
  }, "\n")
  eq(parse(source), {
    direction = "TB",
    nodes = { "x=x", "b=b", "a=a", "c=c", "d=d" },
    edges = { "x>b", "a>b", "b>c", "c>d" },
    subgraphs = { "outer=Outer: a d", "inner<outer=Inner: b c", "other=other: x" },
  })
end

T["subgraphs"]["take the nodes named on either end of a link and in a group"] = function()
  local source = "graph LR\nsubgraph s\n  a & b --> c:::k\n  d[Text] ; e\nend\nf --> a"
  eq(parse(source).subgraphs, { "s=s: a b c d e" })
end

T["subgraphs"]["are ends of links, also written before them"] = function()
  local source = table.concat({
    "flowchart TB",
    "  c1-->a2",
    "  one --> two",
    "  subgraph one",
    "  a1-->a2",
    "  end",
    "  subgraph two",
    "  b1-->b2",
    "  end",
    "  two -.-> c1",
    "  one & c1 --- z",
  }, "\n")
  eq(parse(source), {
    direction = "TB",
    nodes = { "c1=c1", "a2=a2", "a1=a1", "b1=b1", "b2=b2", "z=z" },
    edges = {
      "c1>a2",
      "one>two",
      "a1>a2",
      "b1>b2",
      "two>c1 line=dotted",
      "one>z head=none",
      "c1>z head=none",
    },
    subgraphs = { "one=one: a1 a2", "two=two: b1 b2" },
  })
  -- Not a parallel edge: the error is the one of two different links between the same ends.
  eq(err_of(source .. "\n  two --> c1"), "line 12: parallel edges are not supported yet")
end

T["subgraphs"]["nest a subgraph at the top in the first later one to end that names it"] = function()
  eq(parse("graph TD\nsubgraph one\n  a\nend\nsubgraph two\n  one\nend").subgraphs, { "two=two: ", "one<two=one: a" })
  -- A subgraph comes after the one it is in, also when it was written before it, and is in the
  -- first to end that names it.
  eq(
    parse("graph TD\nsubgraph one\n  a\nend\nsubgraph two\n  one --> b\nend\nsubgraph three\n  one\n  c\nend").subgraphs,
    {
      "two=two: b",
      "one<two=one: a",
      "three=three: c",
    }
  )
  -- Named before it is written, too; and not in a subgraph it is in itself.
  eq(parse("graph TD\nsubgraph two\n  one\n  b\nend\nsubgraph one\n  a\nend").subgraphs, {
    "two=two: b",
    "one<two=one: a",
  })
  eq(parse("graph TD\nsubgraph one\n  two\n  a\nend\nsubgraph two\n  one\n  b\nend").subgraphs, {
    "one=one: a",
    "two<one=two: b",
  })
  eq(parse("graph TD\nsubgraph x\n  subgraph y\n    x\n    a\n  end\nend").subgraphs, { "x=x: ", "y<x=y: a" })
  -- One nested this way is in the subgraph for the links to it.
  eq(
    err_of("graph TD\nsubgraph one\n  a\nend\nsubgraph two\n  one\nend\ntwo --> a"),
    "line 8: links between a subgraph and its own nodes are not supported yet"
  )
end

T["subgraphs"]["may be named like a node that a link names as a word"] = function()
  eq(parse("graph TD\nsubgraph x\nend --> b\nend").nodes, { "end=end", "b=b" })
  eq(parse("graph TD\nsubgraph --> b").nodes, { "subgraph=subgraph", "b=b" })
end

-- { what, source after the header, error }
local SUBGRAPH_ERRORS = {
  { "a subgraph without end", "subgraph one\na", "line 2: a subgraph is not closed" },
  { "an inner subgraph without end", "subgraph one\nsubgraph two\na\nend", "line 2: a subgraph is not closed" },
  { "an end without subgraph", "a\nend", "line 3: `end` without a subgraph" },
  { "an empty subgraph", "a\nsubgraph one\nend", "line 3: a subgraph is empty" },
  { "an empty subgraph in an empty one", "subgraph one\nsubgraph two\nend\nend", "line 2: a subgraph is empty" },
  { "a subgraph without a name", "subgraph\na\nend", "line 2: a subgraph has no name" },
  { "a subgraph with an empty title", "subgraph one[ ]\na\nend", "line 2: a subgraph has an empty title" },
  { "text after the title", "subgraph one[T] x\na\nend", 'line 2: cannot parse "x"' },
  { "brackets in a title of words", "subgraph one two(x)\na\nend", 'line 2: cannot parse "(x)"' },
  { "a markdown title", 'subgraph one["`**b**`"]\na\nend', "line 2: markdown strings are not supported yet" },
  {
    "two subgraphs of one name",
    "subgraph one\na\nend\nsubgraph one\nb\nend",
    'line 5: two subgraphs are named "one"',
  },
  {
    "a node with text named like a subgraph",
    "one[Text]\nsubgraph one\na\nend",
    'line 3: "one" names a node and a subgraph',
  },
  {
    "a subgraph named like a node with text",
    "subgraph one\na\nend\none(Text)",
    'line 5: "one" names a node and a subgraph',
  },
  {
    "a direction in a subgraph",
    "subgraph one\ndirection LR\na\nend",
    "line 3: direction statements are not supported yet",
  },
  {
    "a link to its own node",
    "subgraph one\na\nend\na --> one",
    "line 5: links between a subgraph and its own nodes are not supported yet",
  },
  {
    "a link from its own node",
    "subgraph one\na --> one\nend",
    "line 3: links between a subgraph and its own nodes are not supported yet",
  },
  {
    "a link to a nested subgraph",
    "subgraph one\nsubgraph two\na\nend\nend\none --> two",
    "line 7: links between a subgraph and its own nodes are not supported yet",
  },
  {
    "a link to a node of a nested subgraph",
    "subgraph one\nsubgraph two\na\nend\nend\na -.- one",
    "line 7: links between a subgraph and its own nodes are not supported yet",
  },
  { "a self-loop of a subgraph", "subgraph one\na\nend\none --> one", "line 5: self-loops are not supported yet" },
}

for _, case in ipairs(SUBGRAPH_ERRORS) do
  T["subgraphs"]["reject " .. case[1]] = function()
    eq(err_of("graph TD\n" .. case[2]), case[3])
  end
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
  { "a double circle", "A(((text)))", "line 2: node shapes are not supported yet" },
  { "an ellipse", "A(-text-)", "line 2: node shapes are not supported yet" },
  { "a parallelogram", "A[/text/]", "line 2: node shapes are not supported yet" },
  { "a trapezoid", "A[\\text/]", "line 2: node shapes are not supported yet" },
  { "a flag", "A>text]", "line 2: node shapes are not supported yet" },
  { "a shape object", "A@{ shape: rect }", "line 2: node shapes are not supported yet" },
  { "a shape after a link", "A --> B[/text/]", "line 2: node shapes are not supported yet" },
  { "a markdown string", 'A["`**bold**`"]', "line 2: markdown strings are not supported yet" },
  { "a label without the end of its link", "A -- yes B", 'line 2: cannot parse "-- yes B"' },
  { "a label in bars without the closing bar", "A -->|yes B", 'line 2: cannot parse "-->|yes B"' },
  { "an invisible link", "A ~~~ B", "line 2: invisible links are not supported yet" },
  { "an edge id", "A e1@--> B", "line 2: edge ids are not supported yet" },
  { "a direction statement", "direction LR", "line 2: direction statements are not supported yet" },
  { "a self-loop", "A --> A", "line 2: self-loops are not supported yet" },
  { "a self-loop of another kind", "A o--o A", "line 2: self-loops are not supported yet" },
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
  eq(err_of("graph TD\nA --> B\n\n%% comment\nB ~~~ C"), "line 5: invisible links are not supported yet")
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
  eq(graph:add_edge("a", "b"), true)
  eq(graph:add_edge("a", "b"), true)
  graph:add_node("a", { "First", "node" })
  eq(graph.direction, "LR")
  eq(graph.nodes, {
    { id = "a", label = { "First", "node" }, shape = "rect" },
    { id = "b", label = { "b" }, shape = "rect" },
  })
  eq(graph.edges, { { from = "a", to = "b", line = "normal", head = "arrow", length = 1 } })
  eq(graph:node("b"), { id = "b", label = { "b" }, shape = "rect" })
  eq(graph:node("c"), nil)
end

T["graph"]["gives a node a new label or shape and keeps the other"] = function()
  local graph = Graph.new()
  graph:add_node("a", nil, "circle")
  graph:add_node("a", { "A" })
  eq(graph:node("a"), { id = "a", label = { "A" }, shape = "circle" })
  graph:add_node("a", nil, "hexagon")
  eq(graph:node("a"), { id = "a", label = { "A" }, shape = "hexagon" })
end

T["graph"]["adds an edge as it looks, and no other one between the same nodes"] = function()
  local graph = Graph.new()
  eq(graph:add_edge("a", "b", { line = "thick", tail = "circle", head = "circle", length = 2 }), true)
  -- Options without a head: an end without one.
  eq(graph:add_edge("b", "c", {}), true)
  eq(graph.edges, {
    { from = "a", to = "b", line = "thick", head = "circle", tail = "circle", length = 2 },
    { from = "b", to = "c", line = "normal", length = 1 },
  })
  eq(graph:add_edge("a", "b", { line = "thick", tail = "circle", head = "circle", length = 2 }), true)
  eq({ graph:add_edge("a", "b") }, { nil, "parallel edges are not supported yet" })
  eq({ graph:add_edge("b", "c", { label = { "x" } }) }, { nil, "parallel edges are not supported yet" })
  -- The other way round is another edge.
  eq(graph:add_edge("b", "a"), true)
  eq(#graph.edges, 3)
end

T["graph"]["is top-down by default"] = function()
  eq(Graph.new().direction, "TB")
end

T["graph"]["nests subgraphs and keeps a node in one of them"] = function()
  local graph = Graph.new()
  local outer = assert(graph:add_subgraph("outer", { "Outer" }))
  local inner = assert(graph:add_subgraph("inner", nil, outer))
  eq({ graph:add_subgraph("outer") }, { nil, 'two subgraphs are named "outer"' })
  graph:add_node("a")
  graph:add_node("b")
  eq({ graph:add_subgraph("a") }, { nil, '"a" names a node and a subgraph' })
  eq(graph:add_member(inner, "a"), true)
  eq(graph:add_member(outer, "a"), false)
  eq(graph:add_member(outer, "missing"), false)
  eq(graph:add_member(outer, "b"), true)
  eq(graph:subgraph_of("a"), inner)
  eq(graph:subgraph_of("c"), nil)
  eq(graph:subgraph("inner"), inner)
  eq({ inner.id, inner.title, inner.parent, inner.nodes }, { "inner", { "inner" }, outer, { "a" } })
  eq({ outer.title, outer.children[1] == inner, outer.nodes }, { { "Outer" }, true, { "b" } })
  eq({ Graph.within(inner, outer), Graph.within(outer, inner), Graph.within(nil, outer) }, { true, false, false })
  eq(#graph.subgraphs, 2)
end

T["graph"]["takes an id of a subgraph in an edge as the subgraph, and removes a node"] = function()
  local graph = Graph.new()
  local one = assert(graph:add_subgraph("one"))
  graph:add_node("a")
  graph:add_member(one, "a")
  eq(graph:add_edge("x", "one"), true)
  eq(#graph.nodes, 2)
  eq(graph:node("one"), nil)
  graph:remove_node("a")
  eq({ #graph.nodes, one.nodes, graph:subgraph_of("a") }, { 1, {}, nil })
  -- Its edges stay.
  eq(#graph.edges, 1)
end

return T
