-- The flowchart examples of Mermaid's documentation (https://mermaid.js.org/syntax/flowchart.html,
-- MIT) that use only syntax rubric draws: each must be drawn, not left as its source, and its
-- drawing must hold the invariants of tests/mermaid_check.lua. They are copied as they are on the
-- page, numbered in the page's order, without the indentation of the page's code block. The
-- modules touch no buffer: the cases run in the runner, without a child Neovim.

local MiniTest = require("mini.test")

local check = require("tests.mermaid_check")
local flowchart = require("rubric.mermaid.flowchart")
local mermaid = require("rubric.mermaid")

local eq = MiniTest.expect.equality

local T = MiniTest.new_set({ hooks = { pre_case = mermaid.reset } })

-- { number on the page, lines }
local EXAMPLES = {
  {
    1,
    {
      "flowchart LR",
      "    draft[Write a draft] --> review{Approved?}",
      "    review -->|Yes| publish[Publish]",
      "    review -->|No| revise[Revise]",
    },
  },
  {
    2,
    {
      "flowchart LR",
      "    id",
    },
  },
  {
    3,
    {
      "flowchart LR",
      "    A[Draft] --> B[Publish]",
    },
  },
  {
    4,
    {
      "flowchart LR",
      '    id["This ❤ Unicode"]',
    },
  },
  {
    6,
    {
      "flowchart TD",
      "    Start --> Stop",
    },
  },
  {
    7,
    {
      "flowchart LR",
      "    Start --> Stop",
    },
  },
  {
    8,
    {
      "flowchart LR",
      "    A[Hard edge] -->|Link text| B(Round edge)",
      "    B --> C{Decision}",
      "    C -->|One| D[Result one]",
      "    C -->|Two| E[Result two]",
    },
  },
  {
    9,
    {
      "flowchart LR",
      "    id1(This is the text in the box)",
    },
  },
  {
    10,
    {
      "flowchart LR",
      "    id1([This is the text in the box])",
    },
  },
  {
    11,
    {
      "flowchart LR",
      "    id1[[This is the text in the box]]",
    },
  },
  {
    12,
    {
      "flowchart LR",
      "    id1[(Database)]",
    },
  },
  {
    13,
    {
      "flowchart LR",
      "    id1((This is the text in the circle))",
    },
  },
  {
    15,
    {
      "flowchart LR",
      "    id1{This is the text in the box}",
    },
  },
  {
    16,
    {
      "flowchart LR",
      "    id1{{This is the text in the box}}",
    },
  },
  {
    72,
    {
      "flowchart LR",
      "    A-->B",
    },
  },
  {
    73,
    {
      "flowchart LR",
      "    A --- B",
    },
  },
  {
    74,
    {
      "flowchart LR",
      "    A-- This is the text! ---B",
    },
  },
  {
    75,
    {
      "flowchart LR",
      "    A---|This is the text|B",
    },
  },
  {
    76,
    {
      "flowchart LR",
      "    A-->|text|B",
    },
  },
  {
    77,
    {
      "flowchart LR",
      "    A-- text -->B",
    },
  },
  {
    78,
    {
      "flowchart LR",
      "   A-.->B;",
    },
  },
  {
    79,
    {
      "flowchart LR",
      "   A-. text .-> B",
    },
  },
  {
    80,
    {
      "flowchart LR",
      "   A ==> B",
    },
  },
  {
    81,
    {
      "flowchart LR",
      "   A == text ==> B",
    },
  },
  {
    83,
    {
      "flowchart LR",
      "   A -- text --> B -- text2 --> C",
    },
  },
  {
    84,
    {
      "flowchart LR",
      "   a --> b & c--> d",
    },
  },
  {
    85,
    {
      "flowchart TB",
      "    A & B--> C & D",
    },
  },
  {
    88,
    {
      "flowchart LR",
      "    A --o B",
    },
  },
  {
    89,
    {
      "flowchart LR",
      "    A --x B",
    },
  },
  {
    90,
    {
      "flowchart LR",
      "    A o--o B",
      "    B <--> C",
      "    C x--x D",
    },
  },
  {
    91,
    {
      "flowchart TD",
      "    A[Start] --> B{Is it?}",
      "    B -->|Yes| C[OK]",
      "    C --> D[Rethink]",
      "    D --> B",
      "    B ---->|No| E[End]",
    },
  },
  {
    92,
    {
      "flowchart TD",
      "    A[Start] --> B{Is it?}",
      "    B -- Yes --> C[OK]",
      "    C --> D[Rethink]",
      "    D --> B",
      "    B -- No ----> E[End]",
    },
  },
  {
    93,
    {
      "flowchart LR",
      '    id1["This is the (text) in the box"]',
    },
  },
  {
    94,
    {
      "flowchart LR",
      '    A["A double quote:#quot;"] --> B["A dec char:#9829;"]',
    },
  },
  {
    96,
    {
      "flowchart TB",
      "    c1-->a2",
      "    subgraph one",
      "    a1-->a2",
      "    end",
      "    subgraph two",
      "    b1-->b2",
      "    end",
      "    subgraph three",
      "    c1-->c2",
      "    end",
    },
  },
  {
    97,
    {
      "flowchart TB",
      "    c1-->a2",
      "    subgraph ide1 [one]",
      "    a1-->a2",
      "    end",
    },
  },
  {
    98,
    {
      "flowchart TB",
      "    c1-->a2",
      "    subgraph one",
      "    a1-->a2",
      "    end",
      "    subgraph two",
      "    b1-->b2",
      "    end",
      "    subgraph three",
      "    c1-->c2",
      "    end",
      "    one --> two",
      "    three --> two",
      "    two --> c2",
    },
  },
  {
    106,
    {
      "flowchart LR",
      "    A-->B",
      "    B-->C",
      "    C-->D",
      '    click A callback "Tooltip for a callback"',
      '    click B "https://www.github.com" "This is a tooltip for a link"',
      '    click C call callback() "Tooltip for a callback"',
      '    click D href "https://www.github.com" "This is a tooltip for a link"',
    },
  },
  {
    107,
    {
      "flowchart LR",
      "    A-->B",
      "    B-->C",
      "    C-->D",
      "    D-->E",
      '    click A "https://www.github.com" _blank',
      '    click B "https://www.github.com" "Open this in a new tab" _blank',
      '    click C href "https://www.github.com" _blank',
      '    click D href "https://www.github.com" "Open this in a new tab" _blank',
    },
  },
  {
    112,
    {
      "flowchart LR",
      "    id1(Start)-->id2(Stop)",
      "    style id1 fill:#f9f,stroke:#333,stroke-width:4px",
      "    style id2 fill:#bbf,stroke:#f66,stroke-width:2px,color:#fff,stroke-dasharray: 5 5",
    },
  },
  {
    117,
    {
      "flowchart LR",
      "    A:::someclass --> B",
      "    classDef someclass fill:#f96",
    },
  },
  {
    118,
    {
      "flowchart LR",
      "    A:::foo & B:::bar --> C:::foobar",
      "    classDef foo stroke:#f00",
      "    classDef bar stroke:#0f0",
      "    classDef foobar stroke:#00f",
    },
  },
  {
    119,
    {
      "flowchart LR",
      "    A:::myStyle --> B",
      "    classDef myStyle fill:#ff0000,stroke:#ffff00,stroke-width:4px",
    },
  },
}

for _, example in ipairs(EXAMPLES) do
  T["draws example " .. example[1]] = function()
    local source = table.concat(example[2], "\n")
    local diagram, err = mermaid.render(source)
    eq(err, nil)
    eq(diagram ~= nil, true)
    local graph = assert(flowchart.parse(example[2]))
    eq(check.problem(graph), nil)
  end
end

-- Examples of the page rubric does not draw yet, written after them, each with its reason: they
-- stay code blocks. { numbers on the page, lines, reason }
local FALLBACKS = {
  {
    "5, 102",
    { "flowchart LR", '    markdown["`This **is** _Markdown_`"]', "    markdown --> other" },
    "line 2: markdown strings are not supported yet",
  },
  { "14", { "flowchart LR", "    id1>This is the text in the box]" }, "line 2: node shapes are not supported yet" },
  { "17", { "flowchart TD", "    id1[/This is the text in the box/]" }, "line 2: node shapes are not supported yet" },
  { "18", { "flowchart TD", "    id1[\\This is the text in the box\\]" }, "line 2: node shapes are not supported yet" },
  { "19", { "flowchart TD", "    A[/Christmas\\]" }, "line 2: node shapes are not supported yet" },
  { "20", { "flowchart TD", "    B[\\Go shopping/]" }, "line 2: node shapes are not supported yet" },
  {
    "21",
    { "flowchart TD", "    id1(((This is the text in the circle)))" },
    "line 2: node shapes are not supported yet",
  },
  { "22", { "flowchart TD", "    id1(-This is the text in the box-)" }, "line 2: node shapes are not supported yet" },
  {
    "23-71",
    { "flowchart RL", '    A@{ shape: manual-file, label: "File Handling"}' },
    "line 2: node shapes are not supported yet",
  },
  { "82", { "flowchart LR", "    A ~~~ B" }, "line 2: invisible links are not supported yet" },
  { "86", { "flowchart LR", "    A e1@--> B" }, "line 2: edge ids are not supported yet" },
  {
    "87",
    { "---", "title: Node", "---", "flowchart LR", "    id" },
    "line 1: front matter is not supported yet",
  },
  {
    "99, 100",
    { "flowchart LR", "    subgraph TOP", "        direction TB", "        top1[top] --> top2[bottom]", "    end" },
    "line 3: direction statements are not supported yet",
  },
  { "101", { "flowchart LR", "    one@{ view: collapsed }" }, "line 2: node shapes are not supported yet" },
  { "123", { "flowchart LR", "    A --> B %% a comment" }, 'line 2: cannot parse "%% a comment"' },
}

for _, example in ipairs(FALLBACKS) do
  T["leaves example " .. example[1] .. " as its source"] = function()
    eq({ mermaid.render(table.concat(example[2], "\n")) }, { nil, example[3] })
  end
end

return T
