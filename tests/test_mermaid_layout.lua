-- The layout of flowcharts as text and the canvas it draws on (lua/rubric/mermaid/layout.lua,
-- lua/rubric/mermaid/canvas.lua), and the cache of drawn diagrams (lua/rubric/mermaid/init.lua):
-- the source of a diagram in, lines of text out. The modules touch no buffer: the cases run in
-- the runner, without a child Neovim, but for one that watches LuaJIT.

local MiniTest = require("mini.test")

local Canvas = require("rubric.mermaid.canvas")
local Graph = require("rubric.mermaid.graph")
local flowchart = require("rubric.mermaid.flowchart")
local layout = require("rubric.mermaid.layout")
local mermaid = require("rubric.mermaid")
local check = require("tests.mermaid_check")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

-- Parse and draw `source`, a string or a list of lines: the canvas, the boxes and the frames.
local function draw(source)
  local lines = type(source) == "table" and source or vim.split(source, "\n", { plain = true })
  local graph = assert(flowchart.parse(lines))
  local canvas, boxes, frames = layout.draw(graph)
  assert(canvas, boxes)
  ---@cast boxes rubric.mermaid.layout.Box[]
  return canvas, boxes, frames
end

local function expect_drawing(source, expected)
  eq(draw(source):lines(), expected)
end

T["boxes"] = MiniTest.new_set()

T["boxes"]["draws a node as a box around its label"] = function()
  expect_drawing("graph TD\nA[Alone]", {
    "┌───────┐",
    "│ Alone │",
    "└───────┘",
  })
end

T["boxes"]["puts nodes without edges side by side"] = function()
  expect_drawing("graph TD\nA\nB", {
    "┌───┐   ┌───┐",
    "│ A │   │ B │",
    "└───┘   └───┘",
  })
end

T["boxes"]["puts them below each other in a left-to-right diagram"] = function()
  expect_drawing("graph LR\nA\nB", {
    "┌───┐",
    "│ A │",
    "└───┘",
    "",
    "┌───┐",
    "│ B │",
    "└───┘",
  })
end

T["boxes"]["fits labels with spaces, wide characters and several lines"] = function()
  expect_drawing({
    "graph TD",
    "A[Read the file] --> B[日本語]",
    "B --> C[One<br>Two lines<br/>3]",
  }, {
    "┌───────────────┐",
    "│ Read the file │",
    "└───────┬───────┘",
    "        │",
    "        ▼",
    "    ┌────────┐",
    "    │ 日本語 │",
    "    └───┬────┘",
    "        │",
    "        ▼",
    "  ┌───────────┐",
    "  │    One    │",
    "  │ Two lines │",
    "  │     3     │",
    "  └───────────┘",
  })
end

T["boxes"]["centers boxes of different heights in a left-to-right rank"] = function()
  expect_drawing({
    "graph LR",
    "A[Read the file] --> B[日本語]",
    "B --> C[One<br>Two lines<br/>3]",
  }, {
    "                                 ┌───────────┐",
    "┌───────────────┐   ┌────────┐   │    One    │",
    "│ Read the file ├──►│ 日本語 ├──►│ Two lines │",
    "└───────────────┘   └────────┘   │     3     │",
    "                                 └───────────┘",
  })
end

T["boxes"]["centers boxes of different widths in a left-to-right rank"] = function()
  expect_drawing({
    "graph LR",
    "A --> B[A much longer label]",
    "A --> C",
    "B --> D",
    "C --> D",
  }, {
    "        ┌─────────────────────┐",
    "      ┌►│ A much longer label ├─┐",
    "┌───┐ │ └─────────────────────┘ │ ┌───┐",
    "│ A ├─┤                         ├►│ D │",
    "└───┘ │          ┌───┐          │ └───┘",
    "      └─────────►│ C ├──────────┘",
    "                 └───┘",
  })
end

T["boxes"]["centers boxes of different heights in a top-down rank"] = function()
  expect_drawing({
    "graph TD",
    "A --> B[Tall<br>box<br>here]",
    "A --> C",
    "B --> D",
    "C --> D",
  }, {
    "      ┌───┐",
    "      │ A │",
    "      └─┬─┘",
    "   ┌────┴────┐",
    "   ▼         │",
    "┌──────┐     ▼",
    "│ Tall │   ┌───┐",
    "│ box  │   │ C │",
    "│ here │   └─┬─┘",
    "└──┬───┘     │",
    "   └────┬────┘",
    "        ▼",
    "      ┌───┐",
    "      │ D │",
    "      └───┘",
  })
end

T["edges"] = MiniTest.new_set()

T["edges"]["draw a chain top-down"] = function()
  expect_drawing("graph TD\nA --> B --> C", {
    "┌───┐",
    "│ A │",
    "└─┬─┘",
    "  │",
    "  ▼",
    "┌───┐",
    "│ B │",
    "└─┬─┘",
    "  │",
    "  ▼",
    "┌───┐",
    "│ C │",
    "└───┘",
  })
end

T["edges"]["draw a chain left to right"] = function()
  expect_drawing("graph LR\nA --> B --> C", {
    "┌───┐   ┌───┐   ┌───┐",
    "│ A ├──►│ B ├──►│ C │",
    "└───┘   └───┘   └───┘",
  })
end

T["edges"]["fork to three nodes with one junction"] = function()
  expect_drawing({
    "graph TD",
    "A --> B",
    "A --> C",
    "A --> D",
  }, {
    "        ┌───┐",
    "        │ A │",
    "        └─┬─┘",
    "  ┌───────┼───────┐",
    "  ▼       ▼       ▼",
    "┌───┐   ┌───┐   ┌───┐",
    "│ B │   │ C │   │ D │",
    "└───┘   └───┘   └───┘",
  })
end

T["edges"]["pass a box in a place of their own when they span ranks"] = function()
  expect_drawing("graph TD\nA --> B --> C\nA --> C", {
    "┌───┐",
    "│ A │",
    "└─┬─┘",
    "  ├────┐",
    "  ▼    │",
    "┌───┐  │",
    "│ B │  │",
    "└─┬─┘  │",
    "  ├────┘",
    "  ▼",
    "┌───┐",
    "│ C │",
    "└───┘",
  })
end

T["edges"]["pass a box left to right"] = function()
  expect_drawing("graph LR\nA --> B --> C\nA --> C", {
    "┌───┐   ┌───┐   ┌───┐",
    "│ A ├─┬►│ B ├─┬►│ C │",
    "└───┘ │ └───┘ │ └───┘",
    "      │       │",
    "      └───────┘",
  })
end

T["edges"]["enter a box apart when they come from different forks"] = function()
  expect_drawing({
    "graph TD",
    "A --> C",
    "B --> C",
    "B --> D",
  }, {
    " ┌───┐   ┌───┐",
    " │ A │   │ B │",
    " └─┬─┘   └─┬─┘",
    "   │ ┌─────┴─────┐",
    "   ▼ ▼           ▼",
    "┌─────┐        ┌───┐",
    "│  C  │        │ D │",
    "└─────┘        └───┘",
  })
end

T["edges"]["enter a box apart left to right"] = function()
  expect_drawing({
    "graph LR",
    "A --> C",
    "B --> C",
    "B --> D",
  }, {
    "┌───┐   ┌───┐",
    "│ A ├──►│ C │",
    "└───┘ ┌►│   │",
    "      │ └───┘",
    "┌───┐ │",
    "│ B ├─┤",
    "└───┘ │",
    "      │ ┌───┐",
    "      └►│ D │",
    "        └───┘",
  })
end

T["edges"]["pass over the lines they cross"] = function()
  expect_drawing({
    "graph TD",
    "A --> B",
    "C --> D",
    "A --> D",
    "C --> B",
    "A --> E",
  }, {
    "         ┌───┐   ┌───┐",
    "         │ A │   │ C │",
    "         └─┬─┘   └─┬─┘",
    "           │ ┌─────┴─────┐",
    "  ┌────────┼─│─────────┐ │",
    "  ▼        ▼ ▼         ▼ ▼",
    "┌───┐   ┌─────┐     ┌─────┐",
    "│ E │   │  B  │     │  D  │",
    "└───┘   └─────┘     └─────┘",
  })
end

T["edges"]["bend twice when two forks would run into each other"] = function()
  expect_drawing({
    "graph TD",
    "A --> D",
    "B --> C",
    "A --> X",
    "B --> Y",
    "X --> C",
    "Y --> D",
  }, {
    "   ┌───┐   ┌───┐",
    "   │ A │   │ B │",
    "   └─┬─┘   └─┬─┘",
    "     └─┐     │",
    "     ┌─│─────┴────┐",
    "┌────│─┴─────┐    │",
    "│    ▼       ▼    │",
    "│  ┌───┐   ┌───┐  │",
    "│  │ Y │   │ X │  │",
    "│  └─┬─┘   └─┬─┘  │",
    "└────┤       ├────┘",
    "     ▼       ▼",
    "   ┌───┐   ┌───┐",
    "   │ D │   │ C │",
    "   └───┘   └───┘",
  })
end

T["branch and merge"] = MiniTest.new_set()

T["branch and merge"]["TD"] = function()
  expect_drawing({
    "graph TD",
    "A --> B",
    "A --> C",
    "B --> D",
    "C --> D",
  }, {
    "    ┌───┐",
    "    │ A │",
    "    └─┬─┘",
    "  ┌───┴───┐",
    "  ▼       ▼",
    "┌───┐   ┌───┐",
    "│ B │   │ C │",
    "└─┬─┘   └─┬─┘",
    "  └───┬───┘",
    "      ▼",
    "    ┌───┐",
    "    │ D │",
    "    └───┘",
  })
end

T["branch and merge"]["TB"] = function()
  expect_drawing({
    "graph TB",
    "A --> B",
    "A --> C",
    "B --> D",
    "C --> D",
  }, {
    "    ┌───┐",
    "    │ A │",
    "    └─┬─┘",
    "  ┌───┴───┐",
    "  ▼       ▼",
    "┌───┐   ┌───┐",
    "│ B │   │ C │",
    "└─┬─┘   └─┬─┘",
    "  └───┬───┘",
    "      ▼",
    "    ┌───┐",
    "    │ D │",
    "    └───┘",
  })
end

T["branch and merge"]["BT"] = function()
  expect_drawing({
    "graph BT",
    "A --> B",
    "A --> C",
    "B --> D",
    "C --> D",
  }, {
    "    ┌───┐",
    "    │ D │",
    "    └───┘",
    "      ▲",
    "  ┌───┴───┐",
    "┌─┴─┐   ┌─┴─┐",
    "│ B │   │ C │",
    "└───┘   └───┘",
    "  ▲       ▲",
    "  └───┬───┘",
    "    ┌─┴─┐",
    "    │ A │",
    "    └───┘",
  })
end

T["branch and merge"]["LR"] = function()
  expect_drawing({
    "graph LR",
    "A --> B",
    "A --> C",
    "B --> D",
    "C --> D",
  }, {
    "        ┌───┐",
    "      ┌►│ B ├─┐",
    "┌───┐ │ └───┘ │ ┌───┐",
    "│ A ├─┤       ├►│ D │",
    "└───┘ │ ┌───┐ │ └───┘",
    "      └►│ C ├─┘",
    "        └───┘",
  })
end

T["branch and merge"]["RL"] = function()
  expect_drawing({
    "graph RL",
    "A --> B",
    "A --> C",
    "B --> D",
    "C --> D",
  }, {
    "        ┌───┐",
    "      ┌─┤ B │◄┐",
    "┌───┐ │ └───┘ │ ┌───┐",
    "│ D │◄┤       ├─┤ A │",
    "└───┘ │ ┌───┐ │ └───┘",
    "      └─┤ C │◄┘",
    "        └───┘",
  })
end

T["cycles"] = MiniTest.new_set()

T["cycles"]["draw two nodes that point at each other"] = function()
  expect_drawing("graph TD\nA --> B --> A", {
    "┌─────┐",
    "│  A  │",
    "└──┬──┘",
    "   │ ▲",
    "   ▼ │",
    "┌────┴┐",
    "│  B  │",
    "└─────┘",
  })
end

T["cycles"]["draw them left to right"] = function()
  expect_drawing("graph LR\nA --> B --> A", {
    "┌───┐   ┌───┐",
    "│ A ├──►│ B │",
    "│   │◄──┤   │",
    "└───┘   └───┘",
  })
end

T["cycles"]["draw a cycle of three top-down"] = function()
  expect_drawing("graph TD\nA --> B --> C --> A", {
    "┌─────┐",
    "│  A  │",
    "└──┬──┘",
    "   │ ▲",
    "   │ └──┐",
    "   ▼    │",
    " ┌───┐  │",
    " │ B │  │",
    " └─┬─┘  │",
    "   │    │",
    "   │ ┌──┘",
    "   ▼ │",
    "┌────┴┐",
    "│  C  │",
    "└─────┘",
  })
end

T["cycles"]["draw a cycle of three bottom-up"] = function()
  expect_drawing("graph BT\nA --> B --> C --> A", {
    "┌─────┐",
    "│  C  │",
    "└────┬┘",
    "   ▲ │",
    "   │ └──┐",
    "   │    │",
    " ┌─┴─┐  │",
    " │ B │  │",
    " └───┘  │",
    "   ▲    │",
    "   │ ┌──┘",
    "   │ ▼",
    "┌──┴──┐",
    "│  A  │",
    "└─────┘",
  })
end

T["cycles"]["draw a cycle of three left to right"] = function()
  expect_drawing("graph LR\nA --> B --> C --> A", {
    "┌───┐   ┌───┐   ┌───┐",
    "│ A ├──►│ B ├──►│ C │",
    "│   │◄┐ └───┘ ┌─┤   │",
    "└───┘ │       │ └───┘",
    "      └───────┘",
  })
end

T["cycles"]["draw a cycle of three right to left"] = function()
  expect_drawing("graph RL\nA --> B --> C --> A", {
    "┌───┐   ┌───┐   ┌───┐",
    "│ C │◄──┤ B │◄──┤ A │",
    "│   ├─┐ └───┘ ┌►│   │",
    "└───┘ │       │ └───┘",
    "      └───────┘",
  })
end

T["cycles"]["draw a flowchart with a loop back"] = function()
  expect_drawing({
    "flowchart TD",
    "Start --> Check[Check input]",
    "Check --> Ok[Valid]",
    "Check --> Bad[Invalid]",
    "Bad --> Fix[Fix it]",
    "Fix --> Check",
    "Ok --> Done",
  }, {
    "      ┌───────┐",
    "      │ Start │",
    "      └───┬───┘",
    "          │",
    "          ▼",
    "   ┌─────────────┐",
    "   │ Check input │",
    "   └──────┬──────┘",
    "          │ ▲",
    "          │ └────────────┐",
    "    ┌─────┴──────┐       │",
    "    ▼            ▼       │",
    "┌───────┐   ┌─────────┐  │",
    "│ Valid │   │ Invalid │  │",
    "└───┬───┘   └────┬────┘  │",
    "    │            │       │",
    "    │            │ ┌─────┘",
    "    ▼            ▼ │",
    " ┌──────┐    ┌─────┴──┐",
    " │ Done │    │ Fix it │",
    " └──────┘    └────────┘",
  })
end

T["shapes"] = MiniTest.new_set()

T["shapes"]["draws each shape top-down, with its edges joining its straight sides"] = function()
  expect_drawing({
    "graph TD",
    "A(round) --> B([stadium]) --> C[[subroutine]] --> D[(cylinder)]",
    "D --> E((circle)) --> F{rhombus} --> G{{hexagon}}",
  }, {
    "   ╭───────╮",
    "   │ round │",
    "   ╰───┬───╯",
    "       │",
    "       ▼",
    "  ╭─────────╮",
    "  ( stadium )",
    "  ╰────┬────╯",
    "       │",
    "       ▼",
    "┌┬────────────┬┐",
    "││ subroutine ││",
    "└┴─────┬──────┴┘",
    "       │",
    "       ▼",
    "  ╭──────────╮",
    "  ├──────────┤",
    "  │ cylinder │",
    "  ╰────┬─────╯",
    "       │",
    "       ▼",
    "    ╭──────╮",
    "   ( circle )",
    "    ╰──┬───╯",
    "       │",
    "       ▼",
    "  ╱─────────╲",
    "  < rhombus >",
    "  ╲────┬────╱",
    "       │",
    "       ▼",
    "   ╱───────╲",
    "  < hexagon >",
    "   ╲───────╱",
  })
end

T["shapes"]["draws each shape left to right, with its edges ending on its sides"] = function()
  expect_drawing({
    "graph LR",
    "A(round) --> B([stadium]) --> C[[subroutine]] --> D[(cylinder)]",
    "D --> E((circle)) --> F{rhombus} --> G{{hexagon}}",
  }, {
    "                                             ╭──────────╮",
    "╭───────╮   ╭─────────╮   ┌┬────────────┬┐   ├──────────┤    ╭──────╮    ╱─────────╲    ╱───────╲",
    "│ round ├──►( stadium )──►││ subroutine │├──►│ cylinder ├──►( circle )──►< rhombus >──►< hexagon >",
    "╰───────╯   ╰─────────╯   └┴────────────┴┘   │          │    ╰──────╯    ╲─────────╱    ╲───────╱",
    "                                             ╰──────────╯",
  })
end

T["shapes"]["point a rhombus and a hexagon in their middle row, and round a circle on every row"] = function()
  expect_drawing({
    "graph TD",
    "A{one<br>two<br>three} --> B{{one<br>two<br>three}} --> C((one<br>two<br>three))",
  }, {
    "╱───────╲",
    "│  one  │",
    "<  two  >",
    "│ three │",
    "╲───┬───╱",
    "    │",
    "    ▼",
    " ╱─────╲",
    "│  one  │",
    "<  two  >",
    "│ three │",
    " ╲──┬──╱",
    "    │",
    "    ▼",
    " ╭─────╮",
    "(  one  )",
    "(  two  )",
    "( three )",
    " ╰─────╯",
  })
end

T["shapes"]["point them left to right"] = function()
  expect_drawing({
    "graph LR",
    "A{one<br>two<br>three} --> B{{one<br>two<br>three}} --> C((one<br>two<br>three))",
  }, {
    "╱───────╲    ╱─────╲     ╭─────╮",
    "│  one  │   │  one  │   (  one  )",
    "<  two  >──►<  two  >──►(  two  )",
    "│ three │   │ three │   ( three )",
    "╲───────╱    ╲─────╱     ╰─────╯",
  })
end

T["shapes"]["keep the ports of a circle off its corners"] = function()
  expect_drawing({
    "graph TD",
    "A((A)) --> B",
    "A --> C",
    "A --> D",
    "E --> F((F))",
    "G --> F",
  }, {
    "         ╭─╮        ┌───┐   ┌───┐",
    "        ( A )       │ E │   │ G │",
    "         ╰┬╯        └─┬─┘   └─┬─┘",
    "  ┌───────┼───────┐   └───┬───┘",
    "  ▼       ▼       ▼       ▼",
    "┌───┐   ┌───┐   ┌───┐    ╭─╮",
    "│ B │   │ C │   │ D │   ( F )",
    "└───┘   └───┘   └───┘    ╰─╯",
  })
end

T["shapes"]["keep the ports of a cylinder and a subroutine off their inner lines"] = function()
  expect_drawing({
    "graph LR",
    "A[(DB)] --> B",
    "A --> C",
    "A --> D",
    "C[[sub]] --> E",
    "D[[sub]] --> E",
  }, {
    "           ┌───┐",
    "       ┌──►│ B │",
    "       │   └───┘",
    "╭────╮ │",
    "├────┤ │ ┌┬─────┬┐",
    "│ DB ├─┼►││ sub │├─┐",
    "│    │ │ └┴─────┴┘ │ ┌───┐",
    "╰────╯ │           ├►│ E │",
    "       │ ┌┬─────┬┐ │ └───┘",
    "       └►││ sub │├─┘",
    "         └┴─────┴┘",
  })
end

T["links"] = MiniTest.new_set()

T["links"]["draw thick and dotted lines"] = function()
  expect_drawing({
    "graph TD",
    "A ==> B",
    "A -.-> C",
    "B ==> D",
    "C -.-> D",
  }, {
    "┌─────┐",
    "│  A  │",
    "└──┬─┬┘",
    "   ┃ └┄┄┄┄┄┐",
    "   ▼       ▼",
    " ┌───┐   ┌───┐",
    " │ B │   │ C │",
    " └─┬─┘   └─┬─┘",
    "   ┗━━┓ ┌┄┄┘",
    "      ▼ ▼",
    "   ┌─────┐",
    "   │  D  │",
    "   └─────┘",
  })
end

T["links"]["draw thick and dotted lines left to right"] = function()
  expect_drawing({
    "graph LR",
    "A ==> B",
    "A -.-> C",
    "B ==> D",
    "C -.-> D",
  }, {
    "┌───┐   ┌───┐",
    "│ A ├━━►│ B ├━┓  ┌───┐",
    "│   ├┄┐ └───┘ ┗━►│ D │",
    "└───┘ ┆        ┌►│   │",
    "      ┆ ┌───┐  ┆ └───┘",
    "      └►│ C ├┄┄┘",
    "        └───┘",
  })
end

T["links"]["join both boxes without heads"] = function()
  expect_drawing({
    "graph TD",
    "A --- B",
    "A === C",
    "A -.- D",
  }, {
    "       ┌─────┐",
    "       │  A  │",
    "       └┬─┬─┬┘",
    "  ┌─────┘ ┃ └┄┄┄┄┄┐",
    "  │       ┃       ┆",
    "┌─┴─┐   ┌─┴─┐   ┌─┴─┐",
    "│ B │   │ C │   │ D │",
    "└───┘   └───┘   └───┘",
  })
end

T["links"]["join both boxes without heads left to right"] = function()
  expect_drawing({
    "graph LR",
    "A --- B --- C",
  }, {
    "┌───┐   ┌───┐   ┌───┐",
    "│ A ├───┤ B ├───┤ C │",
    "└───┘   └───┘   └───┘",
  })
end

T["links"]["end in circles and crosses"] = function()
  expect_drawing({
    "graph TD",
    "A --o B",
    "A --x C",
    "A ==o D",
  }, {
    "       ┌─────┐",
    "       │  A  │",
    "       └┬─┬─┬┘",
    "  ┌─────┘ │ ┗━━━━━┓",
    "  ○       ×       ○",
    "┌───┐   ┌───┐   ┌───┐",
    "│ B │   │ C │   │ D │",
    "└───┘   └───┘   └───┘",
  })
end

T["links"]["have heads at both ends, a line between them"] = function()
  expect_drawing({
    "graph TD",
    "A <--> B",
    "B o--o C",
    "C x--x D",
  }, {
    "┌───┐",
    "│ A │",
    "└───┘",
    "  ▲",
    "  │",
    "  ▼",
    "┌───┐",
    "│ B │",
    "└───┘",
    "  ○",
    "  │",
    "  ○",
    "┌───┐",
    "│ C │",
    "└───┘",
    "  ×",
    "  │",
    "  ×",
    "┌───┐",
    "│ D │",
    "└───┘",
  })
end

T["links"]["have heads at both ends left to right"] = function()
  expect_drawing({
    "graph LR",
    "A <--> B",
    "B o--o C",
    "C x==x D",
  }, {
    "┌───┐   ┌───┐   ┌───┐   ┌───┐",
    "│ A │◄─►│ B │○─○│ C │×━×│ D │",
    "└───┘   └───┘   └───┘   └───┘",
  })
end

T["links"]["keep their looks apart: one port for each"] = function()
  expect_drawing({
    "graph TD",
    "A --> B",
    "A ==> C",
    "A -.-> D",
    "B --- E",
    "C === E",
    "D -.- E",
  }, {
    "       ┌─────┐",
    "       │  A  │",
    "       └┬─┬─┬┘",
    "  ┌─────┘ ┃ └┄┄┄┄┄┐",
    "  ▼       ▼       ▼",
    "┌───┐   ┌───┐   ┌───┐",
    "│ B │   │ C │   │ D │",
    "└─┬─┘   └─┬─┘   └─┬─┘",
    "  └─────┐ ┃ ┌┄┄┄┄┄┘",
    "        │ ┃ ┆",
    "       ┌┴─┴─┴┐",
    "       │  E  │",
    "       └─────┘",
  })
end

T["links"]["span more ranks when they are longer"] = function()
  expect_drawing({
    "graph TD",
    "A ---> B",
    "C --> D",
  }, {
    "┌───┐   ┌───┐",
    "│ A │   │ C │",
    "└─┬─┘   └─┬─┘",
    "  │       │",
    "  │       ▼",
    "  │     ┌───┐",
    "  │     │ D │",
    "  │     └───┘",
    "  │",
    "  ▼",
    "┌───┐",
    "│ B │",
    "└───┘",
  })
end

T["links"]["span more ranks left to right"] = function()
  expect_drawing({
    "graph LR",
    "A --> B ---> C",
    "A ----> C",
  }, {
    "┌───┐   ┌───┐",
    "│ A ├─┬►│ B ├─────┐ ┌───┐",
    "└───┘ │ └───┘     ├►│ C │",
    "      │           │ └───┘",
    "      └───────────┘",
  })
end

T["links"]["draw a head at the start of a cycle's edge"] = function()
  expect_drawing({
    "graph TD",
    "A --> B ==> C --o A",
  }, {
    "┌─────┐",
    "│  A  │",
    "└──┬──┘",
    "   │ ○",
    "   │ └──┐",
    "   ▼    │",
    " ┌───┐  │",
    " │ B │  │",
    " └─┬─┘  │",
    "   ┃    │",
    "   ┃ ┌──┘",
    "   ▼ │",
    "┌────┴┐",
    "│  C  │",
    "└─────┘",
  })
end

T["links"]["join each of a group to each of the next with &"] = function()
  expect_drawing({
    "graph TD",
    "A & B --> C & D",
  }, {
    "┌───┐   ┌───┐",
    "│ A │   │ B │",
    "└─┬─┘   └─┬─┘",
    "  ├───────┤",
    "  ▼       ▼",
    "┌───┐   ┌───┐",
    "│ C │   │ D │",
    "└───┘   └───┘",
  })
end

T["labels"] = MiniTest.new_set()

T["labels"]["put a label on its edge's line, in a rank of its own"] = function()
  expect_drawing({
    "graph TD",
    "A -->|yes| B",
  }, {
    "┌───┐",
    "│ A │",
    "└─┬─┘",
    "  │",
    "  │",
    " yes",
    "  │",
    "  ▼",
    "┌───┐",
    "│ B │",
    "└───┘",
  })
end

T["labels"]["put a label on the line left to right, with a space on either side"] = function()
  expect_drawing({
    "graph LR",
    "A -- yes --> B",
  }, {
    "┌───┐           ┌───┐",
    "│ A ├─── yes ──►│ B │",
    "└───┘           └───┘",
  })
end

T["labels"]["put two labels from one node side by side"] = function()
  expect_drawing({
    "graph TD",
    "A -->|yes| B",
    "A -->|no| C",
  }, {
    "    ┌───┐",
    "    │ A │",
    "    └─┬─┘",
    "  ┌───┴───┐",
    "  │       │",
    " yes      no",
    "  │       │",
    "  ▼       ▼",
    "┌───┐   ┌───┐",
    "│ B │   │ C │",
    "└───┘   └───┘",
  })
end

T["labels"]["put two labels from one node below each other left to right"] = function()
  expect_drawing({
    "graph LR",
    "A -->|yes| B",
    "A -->|no| C",
  }, {
    "                ┌───┐",
    "      ┌─ yes ──►│ B │",
    "┌───┐ │         └───┘",
    "│ A ├─┤",
    "└───┘ │         ┌───┐",
    "      └─ no ───►│ C │",
    "                └───┘",
  })
end

T["labels"]["put the label of a longer edge in its middle rank"] = function()
  expect_drawing({
    "graph TD",
    "A -- No ----> E",
    "A --> B --> C --> E",
  }, {
    "┌───┐",
    "│ A │",
    "└─┬─┘",
    "  ├─────┐",
    "  ▼     │",
    "┌───┐   │",
    "│ B │   No",
    "└─┬─┘   │",
    "  │     │",
    "  ▼     │",
    "┌───┐   │",
    "│ C │   │",
    "└─┬─┘   │",
    "  ├─────┘",
    "  ▼",
    "┌───┐",
    "│ E │",
    "└───┘",
  })
end

T["labels"]["put the label of a longer edge in its middle rank left to right"] = function()
  expect_drawing({
    "graph LR",
    "A -- No ----> E",
    "A --> B --> C --> E",
  }, {
    "┌───┐   ┌───┐   ┌───┐   ┌───┐",
    "│ A ├─┬►│ B ├──►│ C ├─┬►│ E │",
    "└───┘ │ └───┘   └───┘ │ └───┘",
    "      │               │",
    "      └─ No ──────────┘",
  })
end

T["labels"]["put the label of an edge that closes a cycle on the line led back"] = function()
  expect_drawing({
    "graph TD",
    "A --> B --> C",
    "C -- back --> A",
  }, {
    "┌─────┐",
    "│  A  │",
    "└──┬──┘",
    "   │ ▲",
    "   │ └────┐",
    "   ▼      │",
    " ┌───┐    │",
    " │ B │   back",
    " └─┬─┘    │",
    "   │      │",
    "   │ ┌────┘",
    "   ▼ │",
    "┌────┴┐",
    "│  C  │",
    "└─────┘",
  })
end

T["labels"]["put the label of an edge that closes a cycle left to right"] = function()
  expect_drawing({
    "graph LR",
    "A --> B --> C",
    "C -- back --> A",
  }, {
    "┌───┐   ┌───┐    ┌───┐",
    "│ A ├──►│ B ├───►│ C │",
    "│   │◄┐ └───┘  ┌─┤   │",
    "└───┘ │        │ └───┘",
    "      └─ back ─┘",
  })
end

T["labels"]["put the lines of a label below each other"] = function()
  expect_drawing({
    "graph TD",
    "A -->|One<br>Two lines| B",
  }, {
    "   ┌───┐",
    "   │ A │",
    "   └─┬─┘",
    "     │",
    "     │",
    "    One",
    " Two lines",
    "     │",
    "     ▼",
    "   ┌───┐",
    "   │ B │",
    "   └───┘",
  })
end

T["labels"]["put the lines of a label below each other left to right, the line through the middle one"] = function()
  expect_drawing({
    "graph LR",
    "A -->|One<br>Two lines<br>3| B",
  }, {
    "┌───┐       One       ┌───┐",
    "│ A ├─── Two lines ──►│ B │",
    "└───┘        3        └───┘",
  })
end

T["labels"]["draw dotted and thick lines through their labels"] = function()
  expect_drawing({
    "graph TD",
    "A -. maybe .-> B",
    "B == sure ==> C",
  }, {
    " ┌───┐",
    " │ A │",
    " └─┬─┘",
    "   ┆",
    "   ┆",
    " maybe",
    "   ┆",
    "   ▼",
    " ┌───┐",
    " │ B │",
    " └─┬─┘",
    "   ┃",
    "   ┃",
    "  sure",
    "   ┃",
    "   ▼",
    " ┌───┐",
    " │ C │",
    " └───┘",
  })
end

T["labels"]["draw dotted and thick lines through their labels left to right"] = function()
  expect_drawing({
    "graph LR",
    "A -. maybe .-> B",
    "B == sure ==> C",
  }, {
    "┌───┐             ┌───┐            ┌───┐",
    "│ A ├┄┄┄ maybe ┄┄►│ B ├━━━ sure ━━►│ C │",
    "└───┘             └───┘            └───┘",
  })
end

T["labels"]["keep the lines of a label in reading order bottom-up"] = function()
  expect_drawing({
    "graph BT",
    "A -->|One<br>Two lines| B",
    "A --> C",
  }, {
    "          ┌───┐",
    "          │ B │",
    "          └───┘",
    "            ▲",
    "            │",
    "┌───┐       │",
    "│ C │      One",
    "└───┘   Two lines",
    "  ▲         │",
    "  ├─────────┘",
    "┌─┴─┐",
    "│ A │",
    "└───┘",
  })
end

T["labels"]["keep the lines of a label in reading order right to left"] = function()
  expect_drawing({
    "graph RL",
    "A -->|One<br>Two lines<br>3| B",
    "A --> C",
  }, {
    "           ┌───┐      ┌───┐",
    "           │ C │◄───┬─┤ A │",
    "           └───┘    │ └───┘",
    "                    │",
    "┌───┐       One     │",
    "│ B │◄── Two lines ─┘",
    "└───┘        3",
  })
end

T["labels"]["put labels on lines with heads at both ends"] = function()
  expect_drawing({
    "graph TD",
    "A -->|yes| B",
    "C --> B",
    "A <-->|both| C",
  }, {
    "┌─────┐",
    "│  A  │",
    "└──┬──┘",
    "   │ ▲",
    "   │ └────┐",
    "   │      │",
    "  yes    both",
    "   │      │",
    "   │      │",
    "   │      ▼",
    "   │    ┌───┐",
    "   │    │ C │",
    "   │    └─┬─┘",
    "   └──────┤",
    "          ▼",
    "        ┌───┐",
    "        │ B │",
    "        └───┘",
  })
end

T["labels"]["are drawn alike in bars and inside the link"] = function()
  for _, direction in ipairs({ "TB", "LR" }) do
    local header = "graph " .. direction .. "\n"
    eq(draw(header .. "A -- yes --> B"):lines(), draw(header .. "A -->|yes| B"):lines())
    eq(draw(header .. "A -. yes .-> B"):lines(), draw(header .. "A -.->|yes| B"):lines())
    eq(draw(header .. "A == yes ==> B"):lines(), draw(header .. "A ==>|yes| B"):lines())
  end
end

T["labels"]["are text, and their lines edges"] = function()
  local chunks = draw("graph LR\nA -->|yes| B"):chunks()
  eq(chunks[2], {
    { "│", "node" },
    { " " },
    { "A", "text" },
    { " " },
    { "├", "node" },
    { "───", "edge" },
    { " yes ", "text" },
    { "──►", "edge" },
    { "│", "node" },
    { " " },
    { "B", "text" },
    { " " },
    { "│", "node" },
  })
end

T["subgraphs"] = MiniTest.new_set()

T["subgraphs"]["frames the boxes of a subgraph, its title after the line that crosses its top"] = function()
  expect_drawing({
    "graph TD",
    "  A --> B",
    "  subgraph S [Sub]",
    "    B --> C",
    "  end",
    "  C --> D",
  }, {
    "  ┌───┐",
    "  │ A │",
    "  └─┬─┘",
    "    │",
    "    │",
    "┌───│─ Sub ─┐",
    "│   ▼       │",
    "│ ┌───┐     │",
    "│ │ B │     │",
    "│ └─┬─┘     │",
    "│   │       │",
    "│   ▼       │",
    "│ ┌───┐     │",
    "│ │ C │     │",
    "│ └─┬─┘     │",
    "│   │       │",
    "└───│───────┘",
    "    │",
    "    ▼",
    "  ┌───┐",
    "  │ D │",
    "  └───┘",
  })
end

T["subgraphs"]["frames them left to right"] = function()
  expect_drawing({
    "graph LR",
    "  A --> B",
    "  subgraph S [Sub]",
    "    B --> C",
    "  end",
    "  C --> D",
  }, {
    "        ┌─ Sub ─────────┐",
    "        │               │",
    "┌───┐   │ ┌───┐   ┌───┐ │   ┌───┐",
    "│ A ├────►│ B ├──►│ C ├────►│ D │",
    "└───┘   │ └───┘   └───┘ │   └───┘",
    "        │               │",
    "        └───────────────┘",
  })
end

T["subgraphs"]["nests a frame inside the frame of its parent"] = function()
  expect_drawing({
    "graph TD",
    "  subgraph outer [Outer]",
    "    a --> b",
    "    subgraph inner [Inner]",
    "      b --> c",
    "    end",
    "  end",
    "  x --> a",
    "  c --> y",
  }, {
    "    ┌───┐",
    "    │ x │",
    "    └─┬─┘",
    "      │",
    "      │",
    "┌─────│─ Outer ───┐",
    "│     ▼           │",
    "│   ┌───┐         │",
    "│   │ a │         │",
    "│   └─┬─┘         │",
    "│     │           │",
    "│     │           │",
    "│ ┌───│─ Inner ─┐ │",
    "│ │   ▼         │ │",
    "│ │ ┌───┐       │ │",
    "│ │ │ b │       │ │",
    "│ │ └─┬─┘       │ │",
    "│ │   │         │ │",
    "│ │   ▼         │ │",
    "│ │ ┌───┐       │ │",
    "│ │ │ c │       │ │",
    "│ │ └─┬─┘       │ │",
    "│ │   │         │ │",
    "│ └───│─────────┘ │",
    "│     │           │",
    "└─────│───────────┘",
    "      │",
    "      ▼",
    "    ┌───┐",
    "    │ y │",
    "    └───┘",
  })
end

T["subgraphs"]["nests a frame left to right"] = function()
  expect_drawing({
    "graph LR",
    "  subgraph outer [Outer]",
    "    a --> b",
    "    subgraph inner [Inner]",
    "      b --> c",
    "    end",
    "  end",
    "  x --> a",
    "  c --> y",
  }, {
    "        ┌─ Outer ───────────────────┐",
    "        │                           │",
    "        │         ┌─ Inner ───────┐ │",
    "        │         │               │ │",
    "┌───┐   │ ┌───┐   │ ┌───┐   ┌───┐ │ │   ┌───┐",
    "│ x ├────►│ a ├────►│ b ├──►│ c ├──────►│ y │",
    "└───┘   │ └───┘   │ └───┘   └───┘ │ │   └───┘",
    "        │         │               │ │",
    "        │         └───────────────┘ │",
    "        │                           │",
    "        └───────────────────────────┘",
  })
end

T["subgraphs"]["puts the frames of two subgraphs side by side, lines passing over their borders"] = function()
  expect_drawing({
    "graph TD",
    "  subgraph one",
    "    a1 --> a2",
    "  end",
    "  subgraph two",
    "    b1 --> b2",
    "  end",
    "  a1 --> b1",
  }, {
    "┌─ one ────────┐",
    "│              │",
    "│       ┌────┐ │",
    "│       │ a1 │ │",
    "│       └─┬──┘ │",
    "│   ┌─────┴────────────┐",
    "│   │          │       │",
    "│   │          │   ┌───│─ two ─┐",
    "│   ▼          │   │   ▼       │",
    "│ ┌────┐       │   │ ┌────┐    │",
    "│ │ a2 │       │   │ │ b1 │    │",
    "│ └────┘       │   │ └─┬──┘    │",
    "│              │   │   │       │",
    "└──────────────┘   │   │       │",
    "                   │   │       │",
    "                   │   ▼       │",
    "                   │ ┌────┐    │",
    "                   │ │ b2 │    │",
    "                   │ └────┘    │",
    "                   │           │",
    "                   └───────────┘",
  })
end

T["subgraphs"]["ends a link to or from a subgraph at its frame, also between two subgraphs"] = function()
  expect_drawing({
    "graph TD",
    "  x --> one",
    "  subgraph one",
    "    a1 --> a2",
    "  end",
    "  subgraph two",
    "    b1 --> b2",
    "  end",
    "  one --> two",
    "  two -.- y",
  }, {
    "  ┌───┐",
    "  │ x │",
    "  └─┬─┘",
    "    │",
    "    ▼",
    "┌───── one ─┐",
    "│           │",
    "│ ┌────┐    │",
    "│ │ a1 │    │",
    "│ └─┬──┘    │",
    "│   │       │",
    "│   ▼       │",
    "│ ┌────┐    │",
    "│ │ a2 │    │",
    "│ └────┘    │",
    "│           │",
    "└───┬───────┘",
    "    │",
    "    ▼",
    "┌───── two ─┐",
    "│           │",
    "│ ┌────┐    │",
    "│ │ b1 │    │",
    "│ └─┬──┘    │",
    "│   │       │",
    "│   ▼       │",
    "│ ┌────┐    │",
    "│ │ b2 │    │",
    "│ └────┘    │",
    "│           │",
    "└───┬───────┘",
    "    ┆",
    "    ┆",
    "  ┌─┴─┐",
    "  │ y │",
    "  └───┘",
  })
end

T["subgraphs"]["ends links to and from subgraphs left to right"] = function()
  expect_drawing({
    "graph LR",
    "  x --> one",
    "  subgraph one",
    "    a1 --> a2",
    "  end",
    "  subgraph two",
    "    b1 --> b2",
    "  end",
    "  one --> two",
    "  two -.- y",
  }, {
    "        ┌─ one ───────────┐   ┌─ two ───────────┐",
    "        │                 │   │                 │",
    "┌───┐   │ ┌────┐   ┌────┐ │   │ ┌────┐   ┌────┐ │   ┌───┐",
    "│ x ├──►│ │ a1 ├──►│ a2 │ ├──►│ │ b1 ├──►│ b2 │ ├┄┄┄┤ y │",
    "└───┘   │ └────┘   └────┘ │   │ └────┘   └────┘ │   └───┘",
    "        │                 │   │                 │",
    "        └─────────────────┘   └─────────────────┘",
  })
end

T["subgraphs"]["keeps the labels of a subgraph's edges inside its frame, and the others outside"] = function()
  expect_drawing({
    "graph TD",
    "  subgraph S [Checks]",
    "    A{Ok?} -->|yes| B[Go]",
    "    A -- no --> C[Stop]",
    "  end",
    "  D[Start] -->|run| A",
  }, {
    "     ┌───────┐",
    "     │ Start │",
    "     └───┬───┘",
    "         │",
    "         │",
    "        run",
    "         │",
    "         │",
    "┌────────│─ Checks ─┐",
    "│        ▼          │",
    "│     ╱─────╲       │",
    "│     < Ok? >       │",
    "│     ╲──┬──╱       │",
    "│   ┌────┴────┐     │",
    "│   │         │     │",
    "│  yes        no    │",
    "│   │         │     │",
    "│   ▼         ▼     │",
    "│ ┌────┐   ┌──────┐ │",
    "│ │ Go │   │ Stop │ │",
    "│ └────┘   └──────┘ │",
    "│                   │",
    "└───────────────────┘",
  })
end

T["subgraphs"]["frames the boxes bottom-up"] = function()
  expect_drawing({
    "graph BT",
    "  A --> B",
    "  subgraph S [Sub]",
    "    B --> C",
    "  end",
    "  C --> D",
  }, {
    "  ┌───┐",
    "  │ D │",
    "  └───┘",
    "    ▲",
    "    │",
    "┌───│─ Sub ─┐",
    "│   │       │",
    "│ ┌─┴─┐     │",
    "│ │ C │     │",
    "│ └───┘     │",
    "│   ▲       │",
    "│   │       │",
    "│ ┌─┴─┐     │",
    "│ │ B │     │",
    "│ └───┘     │",
    "│   ▲       │",
    "└───│───────┘",
    "    │",
    "    │",
    "  ┌─┴─┐",
    "  │ A │",
    "  └───┘",
  })
end

T["subgraphs"]["frames the boxes right to left"] = function()
  expect_drawing({
    "graph RL",
    "  A --> B",
    "  subgraph S [Sub]",
    "    B --> C",
    "  end",
    "  C --> D",
  }, {
    "        ┌─ Sub ─────────┐",
    "        │               │",
    "┌───┐   │ ┌───┐   ┌───┐ │   ┌───┐",
    "│ D │◄────┤ C │◄──┤ B │◄────┤ A │",
    "└───┘   │ └───┘   └───┘ │   └───┘",
    "        │               │",
    "        └───────────────┘",
  })
end

T["subgraphs"]["makes a frame as wide as its title"] = function()
  expect_drawing({
    "graph TD",
    "  subgraph S [A rather long title]",
    "    A",
    "  end",
  }, {
    "┌─ A rather long title ─┐",
    "│                       │",
    "│ ┌───┐                 │",
    "│ │ A │                 │",
    "│ └───┘                 │",
    "│                       │",
    "└───────────────────────┘",
  })
end

T["subgraphs"]["makes a frame as long as its title left to right"] = function()
  expect_drawing({
    "graph LR",
    "  subgraph S [A rather long title]",
    "    A --> B",
    "  end",
  }, {
    "┌─ A rather long title ─┐",
    "│                       │",
    "│ ┌───┐   ┌───┐         │",
    "│ │ A ├──►│ B │         │",
    "│ └───┘   └───┘         │",
    "│                       │",
    "└───────────────────────┘",
  })
end

T["subgraphs"]["puts the title after a head that points at the top of a frame"] = function()
  expect_drawing({
    "graph TD",
    "  subgraph S [Go]",
    "    A --> B",
    "  end",
    "  X --> S",
  }, {
    "  ┌───┐",
    "  │ X │",
    "  └─┬─┘",
    "    │",
    "    ▼",
    "┌───── Go ─┐",
    "│          │",
    "│ ┌───┐    │",
    "│ │ A │    │",
    "│ └─┬─┘    │",
    "│   │      │",
    "│   ▼      │",
    "│ ┌───┐    │",
    "│ │ B │    │",
    "│ └───┘    │",
    "│          │",
    "└──────────┘",
  })
end

T["subgraphs"]["lets a link to a subgraph share a line with the other links of a node"] = function()
  expect_drawing({
    "graph TD",
    "  A --> S",
    "  subgraph S [Sub]",
    "    B",
    "  end",
    "  S --> C",
    "  A --> C",
  }, {
    "  ┌───┐",
    "  │ A │",
    "  └─┬─┘",
    "    ├──────────┐",
    "    ▼          │",
    "┌───── Sub ─┐  │",
    "│           │  │",
    "│ ┌───┐     │  │",
    "│ │ B │     │  │",
    "│ └───┘     │  │",
    "│           │  │",
    "└───┬───────┘  │",
    "    ├──────────┘",
    "    ▼",
    "  ┌───┐",
    "  │ C │",
    "  └───┘",
  })
end

T["subgraphs"]["joins a line without a head to the frame bottom-up"] = function()
  expect_drawing({
    "graph BT",
    "  A --> S",
    "  subgraph S [Sub]",
    "    B",
    "  end",
    "  S --- C",
  }, {
    "  ┌───┐",
    "  │ C │",
    "  └─┬─┘",
    "    │",
    "    │",
    "┌───┴─ Sub ─┐",
    "│           │",
    "│ ┌───┐     │",
    "│ │ B │     │",
    "│ └───┘     │",
    "│           │",
    "└───────────┘",
    "    ▲",
    "    │",
    "  ┌─┴─┐",
    "  │ A │",
    "  └───┘",
  })
end

T["subgraphs"]["forks a line to two frames left to right"] = function()
  expect_drawing({
    "graph LR",
    "  subgraph one",
    "    a1 --> a2",
    "  end",
    "  subgraph two",
    "    b1 --> b2",
    "  end",
    "  subgraph three",
    "    c1",
    "  end",
    "  one --> two",
    "  one --> three",
  }, {
    "                      ┌─ two ──────────────┐",
    "                      │                    │",
    "                      │ ┌────┐      ┌────┐ │",
    "                    ┌►│ │ b1 ├─────►│ b2 │ │",
    "┌─ one ───────────┐ │ │ └────┘      └────┘ │",
    "│                 │ │ │                    │",
    "│ ┌────┐   ┌────┐ │ │ └────────────────────┘",
    "│ │ a1 ├──►│ a2 │ ├─┤",
    "│ └────┘   └────┘ │ │ ┌─ three ─┐",
    "│                 │ │ │         │",
    "└─────────────────┘ │ │ ┌────┐  │",
    "                    └►│ │ c1 │  │",
    "                      │ └────┘  │",
    "                      │         │",
    "                      └─────────┘",
  })
end

T["subgraphs"]["leads a line out of one frame into another"] = function()
  expect_drawing({
    "graph TD",
    "  subgraph one",
    "    a1 --> a2",
    "  end",
    "  subgraph two",
    "    b1 --> b2",
    "  end",
    "  a1 --> b2",
  }, {
    "┌─ one ──────┐   ┌─ two ──┐",
    "│            │   │        │",
    "│     ┌────┐ │   │ ┌────┐ │",
    "│     │ a1 │ │   │ │ b1 │ │",
    "│     └─┬──┘ │   │ └─┬──┘ │",
    "│       │    │   │   └─┐  │",
    "│   ┌───┴────────────┐ │  │",
    "│   ▼        │   │   ▼ ▼  │",
    "│ ┌────┐     │   │ ┌────┐ │",
    "│ │ a2 │     │   │ │ b2 │ │",
    "│ └────┘     │   │ └────┘ │",
    "│            │   │        │",
    "└────────────┘   └────────┘",
  })
end
T["subgraphs"]["are reported as the frames drawn, in the order of the subgraphs"] = function()
  local graph =
    assert(flowchart.parse({ "graph LR", "subgraph one", "  a", "end", "subgraph two [Two]", "  b", "end" }))
  local _, boxes, frames = layout.draw(graph)
  eq(frames, {
    { id = "one", x = 0, y = 0, width = 9, height = 7 },
    { id = "two", x = 0, y = 8, width = 9, height = 7 },
  })
  eq(boxes[1], { id = "a", x = 2, y = 2, width = 5, height = 3 })
end

T["subgraphs"]["are not drawn when a link to one would be drawn on another link"] = function()
  -- Both nodes of `one` are joined to `x` already, and `x` is in a rank of `one`, between `a` and
  -- `b`: the line of the link to `one` cannot reach the frame from outside its ranks, and would
  -- go on into the frame, on the line of another link.
  local source = "graph TD\nsubgraph one\n  a\n  b\nend\na --> x --> b\nx --> one"
  local graph = assert(flowchart.parse(vim.split(source, "\n", { plain = true })))
  eq({ layout.draw(graph) }, { nil, "a link to a subgraph would not end at its frame" })
  eq({ mermaid.render(source) }, { nil, "a link to a subgraph would not end at its frame" })
end

-- Check `source` drawn in each direction: `{direction}` in it is replaced.
local function each_direction(source, check_one)
  for _, direction in ipairs({ "TD", "BT", "LR", "RL" }) do
    check_one(direction, (source:gsub("{direction}", direction)))
  end
end

T["subgraphs"]["draw one that a later subgraph names inside that one's frame"] = function()
  local source = "flowchart {direction}\nsubgraph one\n  a\nend\nsubgraph two [Two]\n  one --> b\nend"
  expect_drawing((source:gsub("{direction}", "TD")), {
    "┌─ Two ─────┐",
    "│           │",
    "│ ┌─ one ─┐ │",
    "│ │       │ │",
    "│ │ ┌───┐ │ │",
    "│ │ │ a │ │ │",
    "│ │ └───┘ │ │",
    "│ │       │ │",
    "│ └───┬───┘ │",
    "│     │     │",
    "│     ▼     │",
    "│   ┌───┐   │",
    "│   │ b │   │",
    "│   └───┘   │",
    "│           │",
    "└───────────┘",
  })
  each_direction(source, function(direction, text)
    local graph = assert(flowchart.parse(vim.split(text, "\n", { plain = true })))
    eq({ direction, check.problem(graph) }, { direction, nil })
  end)
end

T["subgraphs"]["cut a long or turned link at the frame, not at the node it is laid out from"] = function()
  -- `c --> S` closes a cycle and is laid out from `a`, in the first rank of `S`: its line is cut
  -- where it meets the bottom of the frame, and does not go on to `a`.
  local source = "flowchart {direction}\nsubgraph S\n  a --> b\nend\nS --> c\nc --> S"
  expect_drawing((source:gsub("{direction}", "TD")), {
    "┌─ S ──────┐",
    "│          │",
    "│ ┌───┐    │",
    "│ │ a │    │",
    "│ └─┬─┘    │",
    "│   │      │",
    "│   ▼      │",
    "│ ┌───┐    │",
    "│ │ b │    │",
    "│ └───┘    │",
    "│          │",
    "└───┬──────┘",
    "    │    ▲",
    "    │ ┌──┘",
    "    ▼ │",
    " ┌────┴┐",
    " │  c  │",
    " └─────┘",
  })
  expect_drawing((source:gsub("{direction}", "LR")), {
    "┌─ S ───────────┐",
    "│               │",
    "│ ┌───┐   ┌───┐ │   ┌───┐",
    "│ │ a ├──►│ b │ ├──►│ c │",
    "│ └───┘   └───┘ │ ┌─┤   │",
    "│               │ │ └───┘",
    "│               │◄┘",
    "│               │",
    "└───────────────┘",
  })
  each_direction(source, function(direction, text)
    local graph = assert(flowchart.parse(vim.split(text, "\n", { plain = true })))
    eq({ direction, check.problem(graph) }, { direction, nil })
  end)
end

T["subgraphs"]["put a node that a subgraph links to and that links into it before the frame"] = function()
  -- `c` is after `S` for `S --> c` and before `b` for `c --> b`: it goes before the frame, and
  -- `S --> c` points back at it from the top of the frame.
  local source = "flowchart {direction}\nsubgraph S\n  a --> b\nend\nS --> c\nc --> b"
  expect_drawing((source:gsub("{direction}", "TD")), {
    " ┌─────┐",
    " │  c  │",
    " └────┬┘",
    "    ▲ │",
    "    │ └──────┐",
    "    │        │",
    "┌───┴─ S ─┐  │",
    "│         │  │",
    "│ ┌───┐   │  │",
    "│ │ a │   │  │",
    "│ └─┬─┘   │  │",
    "│   ├────────┘",
    "│   ▼     │",
    "│ ┌───┐   │",
    "│ │ b │   │",
    "│ └───┘   │",
    "│         │",
    "└─────────┘",
  })
  each_direction(source, function(direction, text)
    local graph = assert(flowchart.parse(vim.split(text, "\n", { plain = true })))
    eq({ direction, check.problem(graph) }, { direction, nil })
  end)
end

T["subgraphs"]["are not drawn when a link to one must end beside its frame"] = function()
  -- `x` is after `a` and before `b`, so in a rank of `S`: no line from it meets the frame from
  -- outside its ranks.
  local source = "flowchart {direction}\nsubgraph S\n  a\n  b\nend\na --> x --> b\n{link}"
  for _, link in ipairs({ "x --> S", "S --> x", "x -- text --> S" }) do
    each_direction((source:gsub("{link}", link)), function(direction, text)
      eq({ direction, link, mermaid.render(text) }, {
        direction,
        link,
        nil,
        "a link to a subgraph would not end at its frame",
      })
    end)
  end
end

T["canvas"] = MiniTest.new_set()

T["canvas"]["reads its rows as runs of one kind, and as text from them"] = function()
  local canvas = Canvas.new()
  canvas:box(0, 0, 5, 3)
  canvas:text(2, 1, "A", "text")
  canvas:arrow(7, 1, "right")
  local chunks = canvas:chunks()
  eq(chunks, {
    { { "┌───┐", "node" } },
    { { "│", "node" }, { " " }, { "A", "text" }, { " " }, { "│", "node" }, { "  " }, { "►", "edge" } },
    { { "└───┘", "node" } },
  })
  -- The text is read from the runs a caller has, without reading the cells again.
  eq(canvas:lines(chunks), { "┌───┐", "│ A │  ►", "└───┘" })
  eq(canvas:lines(), canvas:lines(chunks))
  eq(canvas:lines({ { { "x", "text" }, { "y" } } }), { "xy" })
end

T["canvas"]["draws corners, junctions and crossings by the lines that meet"] = function()
  local canvas = Canvas.new()
  canvas:box(0, 0, 5, 3)
  -- Lines that leave the box from each side, and two lines that meet in the box's middle.
  canvas:line(2, 0, 2, 2, "edge")
  canvas:line(0, 1, 4, 1, "edge")
  eq(canvas:lines(), {
    "┌─┬─┐",
    "├─┼─┤",
    "└─┴─┘",
  })
  eq(canvas:width(), 5)
  eq(canvas:height(), 3)
end

T["canvas"]["joins the lines of one group and passes over a line of another"] = function()
  local canvas = Canvas.new()
  canvas:line(0, 1, 4, 1, "edge", 1)
  canvas:line(1, 0, 1, 2, "edge", 1)
  canvas:line(3, 0, 3, 2, "edge", 2)
  eq(canvas:lines(), {
    " │ │",
    "─┼─│─",
    " │ │",
  })
end

T["canvas"]["ends a line as the line itself and joins a line that ends on another"] = function()
  local canvas = Canvas.new()
  canvas:line(0, 0, 3, 0, "edge")
  canvas:line(3, 0, 3, 2, "edge")
  canvas:line(1, 2, 3, 2, "edge")
  canvas:line(1, 1, 1, 2, "edge")
  eq(canvas:lines(), {
    "───┐",
    " │ │",
    " └─┘",
  })
end

T["canvas"]["draws arrowheads over the end of a line"] = function()
  local canvas = Canvas.new()
  canvas:line(0, 1, 4, 1, "edge")
  canvas:line(2, 0, 2, 2, "edge")
  canvas:arrow(0, 1, "left")
  canvas:arrow(4, 1, "right")
  canvas:arrow(2, 0, "up")
  canvas:arrow(2, 2, "down")
  eq(canvas:lines(), {
    "  ▲",
    "◄─┼─►",
    "  ▼",
  })
end

T["canvas"]["gives a wide character two cells"] = function()
  local canvas = Canvas.new()
  canvas:box(0, 0, 8, 3)
  canvas:text(2, 1, "日本", "text")
  eq(canvas:lines(), {
    "┌──────┐",
    "│ 日本 │",
    "└──────┘",
  })
  eq(canvas:width(), 8)
  eq({ canvas:get(2, 1) }, { "日", "text" })
  eq({ canvas:get(3, 1) }, { "", "text" })
  eq({ canvas:get(1, 1) }, {})
  eq({ canvas:get(0, 0) }, { "┌", "node" })
end

T["canvas"]["returns rows as runs of one kind, without trailing spaces"] = function()
  local canvas = Canvas.new()
  canvas:box(1, 0, 5, 3)
  canvas:text(3, 1, "A", "text")
  canvas:line(3, 2, 3, 3, "edge")
  canvas:arrow(3, 3, "down")
  eq(canvas:chunks(), {
    { { " " }, { "┌───┐", "node" } },
    { { " " }, { "│", "node" }, { " " }, { "A", "text" }, { " " }, { "│", "node" } },
    -- The line starts on the border: that cell stays part of the box.
    { { " " }, { "└─┬─┘", "node" } },
    { { "   " }, { "▼", "edge" } },
  })
  eq(canvas:lines(), { " ┌───┐", " │ A │", " └─┬─┘", "   ▼" })
end

T["canvas"]["draws thick and dotted lines, dotted ones with normal corners"] = function()
  local canvas = Canvas.new()
  canvas:line(0, 0, 4, 0, "edge", 1, "thick")
  canvas:line(2, 0, 2, 2, "edge", 1, "thick")
  canvas:line(0, 3, 4, 3, "edge", 2, "dotted")
  canvas:line(4, 3, 4, 5, "edge", 2, "dotted")
  eq(canvas:lines(), {
    "━━┳━━",
    "  ┃",
    "  ┃",
    "┄┄┄┄┐",
    "    ┆",
    "    ┆",
  })
end

T["canvas"]["draws a line that passes over another in its own style"] = function()
  local canvas = Canvas.new()
  canvas:line(0, 1, 4, 1, "edge", 1)
  canvas:line(1, 0, 1, 2, "edge", 2, "thick")
  canvas:line(3, 0, 3, 2, "edge", 3, "dotted")
  eq(canvas:lines(), {
    " ┃ ┆",
    "─┃─┆─",
    " ┃ ┆",
  })
end

T["canvas"]["draws a line that starts on a box in the box's style"] = function()
  local canvas = Canvas.new()
  canvas:box(0, 0, 5, 3)
  canvas:line(2, 2, 2, 4, "edge", 1, "thick")
  eq(canvas:lines(), { "┌───┐", "│   │", "└─┬─┘", "  ┃", "  ┃" })
  eq({ canvas:get(2, 2) }, { "┬", "node" })
  eq({ canvas:get(2, 3) }, { "┃", "edge" })
end

T["canvas"]["draws circles and crosses, which point no way"] = function()
  local canvas = Canvas.new()
  canvas:line(0, 0, 4, 0, "edge")
  canvas:arrow(0, 0, "left", "circle")
  canvas:arrow(4, 0, "right", "cross")
  canvas:arrow(2, 0, "up", "arrow")
  eq(canvas:lines(), { "○─▲─×" })
  eq({ canvas:get(0, 0) }, { "○", "edge" })
end

T["canvas"]["draws the shapes of boxes"] = function()
  local canvas = Canvas.new()
  local shapes = { "rect", "round", "stadium", "subroutine", "cylinder", "circle", "rhombus", "hexagon" }
  for index, shape in ipairs(shapes) do
    canvas:box((index - 1) * 8, 0, 7, 5, shape)
  end
  eq(canvas:lines(), {
    "┌─────┐ ╭─────╮ ╭─────╮ ┌┬───┬┐ ╭─────╮  ╭───╮  ╱─────╲  ╱───╲",
    "│     │ │     │ (     ) ││   ││ ├─────┤ (     ) │     │ │     │",
    "│     │ │     │ (     ) ││   ││ │     │ (     ) <     > <     >",
    "│     │ │     │ (     ) ││   ││ │     │ (     ) │     │ │     │",
    "└─────┘ ╰─────╯ ╰─────╯ └┴───┴┘ ╰─────╯  ╰───╯  ╲─────╱  ╲───╱",
  })
  -- The fixed glyphs are part of the box.
  eq({ canvas:get(48, 2) }, { "<", "node" })
  eq({ canvas:get(41, 0) }, { "╭", "node" })
  eq({ canvas:get(40, 0) }, {})
end

T["canvas"]["joins a line to the straight sides of a shape and keeps its fixed glyphs"] = function()
  local canvas = Canvas.new()
  canvas:box(0, 0, 5, 3, "rhombus")
  canvas:line(2, 2, 2, 3, "edge")
  canvas:line(4, 1, 6, 1, "edge")
  eq(canvas:lines(), { "╱───╲", "<   >──", "╲─┬─╱", "  │" })
end

T["canvas"]["draws a frame with its title, which lines of other groups pass over"] = function()
  local canvas = Canvas.new()
  canvas:frame(0, 0, 12, 4, "Title", -1)
  canvas:frame(14, 0, 12, 4, "Title", -2, 17)
  -- A line that crosses a side, and one that ends next to the bottom and joins it.
  canvas:line(10, 2, 15, 2, "edge", 1)
  canvas:line(3, 5, 3, 4, "edge", 2)
  canvas:join(3, 4, 3, 3)
  eq(canvas:lines(), {
    "┌─ Title ──┐  ┌── Title ─┐",
    "│          │  │          │",
    "│         ──────         │",
    "└──┬───────┘  └──────────┘",
    "   │",
    "   │",
  })
  eq(canvas:chunks()[1][2], { " Title ", "text" })
end

T["canvas"]["is empty until something is drawn"] = function()
  local canvas = Canvas.new()
  eq(canvas:lines(), {})
  eq(canvas:width(), 0)
  eq(canvas:height(), 0)
end

T["kinds"] = MiniTest.new_set()

T["kinds"]["tell boxes, text and edges apart"] = function()
  local canvas = draw("graph LR\nA --> B")
  eq(canvas:chunks()[2], {
    { "│", "node" },
    { " " },
    { "A", "text" },
    { " " },
    -- The edge leaves from the border, and ends in an arrowhead before the next box.
    { "├", "node" },
    { "──►", "edge" },
    { "│", "node" },
    { " " },
    { "B", "text" },
    { " " },
    { "│", "node" },
  })
end

T["kinds"]["count the fixed glyphs of a shape as the box's"] = function()
  local canvas = draw("graph LR\nA((A)) --> B")
  eq(canvas:chunks()[2], {
    { "(", "node" },
    { " " },
    { "A", "text" },
    { " " },
    { ")", "node" },
    { "──►", "edge" },
    { "│", "node" },
    { " " },
    { "B", "text" },
    { " " },
    { "│", "node" },
  })
end

T["kinds"]["count the border of a frame as a box's, its title as text and a line over it as an edge"] = function()
  local canvas = draw("graph TD\nX --> A\nsubgraph S [T]\nA\nend")
  local rows = canvas:chunks()
  eq(
    rows[6],
    { { "┌───", "node" }, { "│", "edge" }, { "─", "node" }, { " T ", "text" }, { "─┐", "node" } }
  )
  eq(rows[8][1], { "│", "node" })
end

T["invariants"] = MiniTest.new_set()

local read_edges, problem = check.read_edges, check.problem

-- A graph of up to 10 nodes with edges picked by `random`, some labels long, wide or of two lines.
local function random_graph(random, direction)
  local graph = Graph.new(direction)
  local count = random(2, 10)
  local labels = { { "A longer label" }, { "日本語", "two" }, { "x", "y", "z" } }
  for index = 1, count do
    graph:add_node("N" .. index, labels[random(1, 8)])
  end
  for _ = 1, random(1, 2 * count) do
    local from, to = random(1, count), random(1, count)
    if from ~= to then
      graph:add_edge("N" .. from, "N" .. to)
    end
  end
  return graph
end

local function describe(graph)
  local edges = {}
  for index, edge in ipairs(graph.edges) do
    edges[index] = edge.from .. " --> " .. edge.to
  end
  return ("%s with %d nodes: %s"):format(graph.direction, #graph.nodes, table.concat(edges, "; "))
end

for _, direction in ipairs({ "TB", "BT", "LR", "RL" }) do
  T["invariants"]["hold for generated graphs drawn " .. direction] = function()
    -- A generator of its own, so the graphs are the same on every run.
    local seed = 20260101
    local function random(low, high)
      seed = (seed * 1103515245 + 12345) % 2147483648
      return low + math.floor(seed / 65536) % (high - low + 1)
    end
    for _ = 1, 150 do
      local graph = random_graph(random, direction)
      local found = problem(graph)
      if found then
        error(("%s (%s)\n%s"):format(found, describe(graph), table.concat(layout.draw(graph):lines(), "\n")), 0)
      end
    end
  end
end

-- A small graph with about as many edges as pairs of nodes: most of them close a cycle.
local function cyclic_graph(random, direction)
  local graph = Graph.new(direction)
  local count = random(5, 8)
  for index = 1, count do
    graph:add_node("N" .. index)
  end
  for _ = 1, random(count, 2 * count) do
    local from, to = random(1, count), random(1, count)
    if from ~= to then
      graph:add_edge("N" .. from, "N" .. to)
    end
  end
  return graph
end

for _, direction in ipairs({ "LR", "RL" }) do
  T["invariants"]["hold for many small graphs with cycles drawn " .. direction] = function()
    -- A line of a cycle that is led around the others must stay on the canvas: about one such
    -- graph in a hundred once had it cut off at the top.
    local seed = 20261224
    local function random(low, high)
      seed = (seed * 1103515245 + 12345) % 2147483648
      return low + math.floor(seed / 65536) % (high - low + 1)
    end
    for _ = 1, 600 do
      local graph = cyclic_graph(random, direction)
      local found = problem(graph)
      if found then
        error(("%s (%s)\n%s"):format(found, describe(graph), table.concat(layout.draw(graph):lines(), "\n")), 0)
      end
    end
  end
end

local SHAPES = { "rect", "round", "stadium", "subroutine", "cylinder", "circle", "rhombus", "hexagon" }
local LOOKS = {
  { line = "normal", head = "arrow" },
  { line = "thick", head = "arrow" },
  { line = "dotted", head = "arrow" },
  { line = "normal" },
  { line = "thick" },
  { line = "dotted" },
  { line = "normal", head = "circle" },
  { line = "dotted", head = "cross" },
  { line = "normal", head = "arrow", tail = "arrow" },
  { line = "thick", head = "circle", tail = "circle" },
  { line = "dotted", head = "cross", tail = "cross" },
}

local EDGE_LABELS =
  { { "yes" }, { "No" }, { "a longer label" }, { "two", "lines" }, { "日本" }, { "a", "wider one", "c" } }

-- A graph like random_graph()'s with nodes of every shape and edges of every look, some longer;
-- with `labeled`, about half of the edges have a label.
local function styled_graph(random, direction, labeled)
  local graph = Graph.new(direction)
  local count = random(2, 10)
  local labels = { { "A longer label" }, { "日本語", "two" }, { "x", "y", "z" } }
  for index = 1, count do
    graph:add_node("N" .. index, labels[random(1, 8)], SHAPES[random(1, #SHAPES)])
  end
  for _ = 1, random(1, 2 * count) do
    local from, to = random(1, count), random(1, count)
    if from ~= to then
      local look = LOOKS[random(1, #LOOKS)]
      local length = random(1, 4) == 1 and random(2, 3) or 1
      local label = labeled and random(1, 2) == 1 and EDGE_LABELS[random(1, #EDGE_LABELS)] or nil
      -- Another look between the same two nodes is not added.
      graph:add_edge(
        "N" .. from,
        "N" .. to,
        { line = look.line, head = look.head, tail = look.tail, length = length, label = label }
      )
    end
  end
  return graph
end

local function describe_styled(graph)
  local edges = {}
  for index, edge in ipairs(graph.edges) do
    edges[index] = ("%s %s%s-%s(%d)%s %s"):format(
      edge.from,
      edge.tail or "",
      edge.line,
      edge.head or "",
      edge.length,
      edge.label and ("|" .. table.concat(edge.label, "<br>") .. "|") or "",
      edge.to
    )
  end
  local shapes = {}
  for index, node in ipairs(graph.nodes) do
    shapes[index] = node.shape
  end
  return ("%s with nodes %s: %s"):format(graph.direction, table.concat(shapes, " "), table.concat(edges, "; "))
end

for _, direction in ipairs({ "TB", "BT", "LR", "RL" }) do
  T["invariants"]["hold for generated graphs of every shape and link drawn " .. direction] = function()
    local seed = 20261225
    local function random(low, high)
      seed = (seed * 1103515245 + 12345) % 2147483648
      return low + math.floor(seed / 65536) % (high - low + 1)
    end
    for _ = 1, 150 do
      local graph = styled_graph(random, direction)
      local found = problem(graph)
      if found then
        error(("%s (%s)\n%s"):format(found, describe_styled(graph), table.concat(layout.draw(graph):lines(), "\n")), 0)
      end
    end
  end
end

for _, direction in ipairs({ "TB", "BT", "LR", "RL" }) do
  T["invariants"]["hold for generated graphs with labels drawn " .. direction] = function()
    local seed = 20261226
    local function random(low, high)
      seed = (seed * 1103515245 + 12345) % 2147483648
      return low + math.floor(seed / 65536) % (high - low + 1)
    end
    for _ = 1, 150 do
      local graph = styled_graph(random, direction, true)
      local found = problem(graph)
      if found then
        error(("%s (%s)\n%s"):format(found, describe_styled(graph), table.concat(layout.draw(graph):lines(), "\n")), 0)
      end
    end
  end
end

local TITLES = { { "one" }, { "A longer title" }, { "t" }, { "日本" } }

-- A graph like styled_graph()'s with labels, and up to three subgraphs, some nested in another,
-- that take a random part of the nodes; some edges are to or from a subgraph.
local function clustered_graph(random, direction)
  local graph = Graph.new(direction)
  local subgraphs = {}
  for index = 1, random(1, 3) do
    local parent = #subgraphs > 0 and random(1, 2) == 1 and subgraphs[random(1, #subgraphs)] or nil
    subgraphs[index] = assert(graph:add_subgraph("S" .. index, TITLES[random(1, #TITLES)], parent))
  end
  local count = random(2, 10)
  local labels = { { "A longer label" }, { "日本語", "two" }, { "x", "y", "z" } }
  for index = 1, count do
    graph:add_node("N" .. index, labels[random(1, 8)], SHAPES[random(1, #SHAPES)])
    local member = random(0, #subgraphs)
    if member > 0 then
      graph:add_member(subgraphs[member], "N" .. index)
    end
  end
  -- A subgraph with no node in it gets one.
  for index = #subgraphs, 1, -1 do
    local subgraph = subgraphs[index]
    local empty = #subgraph.nodes == 0
    for _, child in ipairs(subgraph.children) do
      empty = empty and #child.nodes == 0 and #child.children == 0
    end
    if empty then
      graph:add_node("M" .. index)
      graph:add_member(subgraph, "M" .. index)
    end
  end
  local ids = {}
  for _, node in ipairs(graph.nodes) do
    ids[#ids + 1] = node.id
  end
  for _, subgraph in ipairs(subgraphs) do
    ids[#ids + 1] = subgraph.id
  end
  for _ = 1, random(1, 2 * count) do
    local from, to = ids[random(1, #ids)], ids[random(1, #ids)]
    local from_subgraph, to_subgraph = graph:subgraph(from), graph:subgraph(to)
    -- Not between a subgraph and what is inside it.
    local inner = (from_subgraph and Graph.within(graph:subgraph(to) or graph:subgraph_of(to), from_subgraph))
      or (to_subgraph and Graph.within(graph:subgraph(from) or graph:subgraph_of(from), to_subgraph))
    if from ~= to and not inner then
      local look = LOOKS[random(1, #LOOKS)]
      local length = random(1, 4) == 1 and 2 or 1
      local label = random(1, 3) == 1 and EDGE_LABELS[random(1, #EDGE_LABELS)] or nil
      graph:add_edge(from, to, { line = look.line, head = look.head, tail = look.tail, length = length, label = label })
    end
  end
  return graph
end

local function describe_clustered(graph)
  local subgraphs = {}
  for index, subgraph in ipairs(graph.subgraphs) do
    subgraphs[index] = ("%s%s: %s"):format(
      subgraph.id,
      subgraph.parent and " in " .. subgraph.parent.id or "",
      table.concat(subgraph.nodes, " ")
    )
  end
  return describe_styled(graph) .. "; subgraphs " .. table.concat(subgraphs, ", ")
end

for _, direction in ipairs({ "TB", "BT", "LR", "RL" }) do
  T["invariants"]["hold for generated graphs with subgraphs drawn " .. direction] = function()
    local seed = 20261227
    local function random(low, high)
      seed = (seed * 1103515245 + 12345) % 2147483648
      return low + math.floor(seed / 65536) % (high - low + 1)
    end
    local drawn = 0
    for _ = 1, 150 do
      local graph = clustered_graph(random, direction)
      local found = problem(graph)
      -- The graphs the layout gives up on (see "subgraphs"): a link to a subgraph whose other end
      -- must be beside the frame, as for `S --> c` with `a --> c --> b`, `a` and `b` in `S`.
      if found ~= "the graph is not drawn: a link to a subgraph would not end at its frame" then
        drawn = drawn + 1
        if found then
          local canvas = layout.draw(graph)
          local lines = canvas and table.concat(canvas:lines(), "\n") or ""
          error(("%s (%s)\n%s"):format(found, describe_clustered(graph), lines), 0)
        end
      end
    end
    eq(drawn > 140, true)
  end
end

T["invariants"]["hold for a line that is led around the others"] = function()
  local source = "flowchart LR\nN1 --> N5\nN1 --> N4\nN4 --> N5\nN3 --> N1\nN5 --> N3\nN2 --> N4"
  for _, direction in ipairs({ "LR", "RL", "TB", "BT" }) do
    local graph = assert(flowchart.parse(vim.split(source:gsub("LR", direction), "\n", { plain = true })))
    eq(problem(graph), nil)
  end
  -- Nothing is drawn above the first row: the link between the two halves of a line stays below.
  local canvas, boxes = draw(source)
  local top = math.huge
  for _, box in ipairs(boxes) do
    top = math.min(top, box.y)
  end
  eq(canvas:lines()[1], "       ┌──────────┐")
  eq(top, 1)
end

T["invariants"]["hold for the diagrams of the other cases"] = function()
  local sources = {
    "graph TD\nA --> B\nA --> C\nB --> D\nC --> D",
    "graph LR\nA --> B --> C --> A",
    "graph BT\nA --> B --> C\nA --> C",
    "graph RL\nA --> D\nB --> C\nA --> X\nB --> Y\nX --> C\nY --> D",
    "graph TD\nA --> B\nC --> D\nA --> D\nC --> B\nA --> E",
    "graph TD\nA(round) --> B([stadium]) --> C[[subroutine]] --> D[(cylinder)]\nD --> E((c)) --> F{r} --> G{{h}}",
    "graph LR\nA(round) --> B([stadium]) --> C[[subroutine]] --> D[(cylinder)]\nD --> E((c)) --> F{r} --> G{{h}}",
    "graph TD\nA --> B\nA ==> C\nA -.-> D\nB --- E\nC === E\nD -.- E",
    "graph LR\nA <--> B\nB o--o C\nC x==x D\nD --o A",
    "graph RL\nA --> B ---> C\nA ----> C",
    "graph BT\nA & B --> C & D",
    "graph TD\nA -->|yes| B\nA -->|no| C\nB -- back --> A",
    "graph LR\nA -->|yes| B\nA -->|no| C\nB -- back --> A",
    "graph BT\nA -- No ----> E\nA --> B --> C --> E",
    "graph RL\nA -. two<br>lines .-> B\nB == x ==> C\nC <-->|both| A",
    "graph TD\nsubgraph S\nA --> B\nend\nX --> S\nS -.- Y\nX -->|go| B",
    "graph LR\nsubgraph S\nA --> B\nsubgraph T [Inner]\nC\nend\nend\nS <--> D\nT --o D\nA --> C",
    "graph BT\nsubgraph one\na1 --> a2\nend\nsubgraph two\nb1 --> b2\nend\none ==> two\na1 -- x --> b1",
    "graph RL\nsubgraph one [A long title]\na1 --> a2\nend\nb --> one\na2 --> b",
  }
  for _, source in ipairs(sources) do
    local graph = assert(flowchart.parse(vim.split(source, "\n", { plain = true })))
    eq(problem(graph), nil)
  end
end

T["invariants"]["read the edges from the drawing itself"] = function()
  -- The cases above rest on the reader of edges: it must find what is drawn, not what was asked.
  local canvas, boxes = draw("graph TD\nA --> B\nA --> C")
  eq(read_edges(canvas, boxes), { "A>B", "A>C" })
  canvas, boxes = draw("graph LR\nA --> B --> A")
  eq(read_edges(canvas, boxes), { "A>B", "B>A" })
  -- The same drawing with the names of its boxes swapped reads the other way round.
  canvas, boxes = draw("graph TD\nA --> B")
  boxes[1].id, boxes[2].id = "B", "A"
  eq(read_edges(canvas, boxes), { "B>A" })
  -- A line without an arrowhead leads nowhere.
  canvas = Canvas.new()
  canvas:box(0, 0, 5, 3)
  canvas:line(2, 2, 2, 4, "edge")
  eq(read_edges(canvas, { { id = "A", x = 0, y = 0, width = 5, height = 3 } }), { "A>?" })
  -- Lines without heads, heads at both ends, circles and crosses, and the style of each line.
  canvas, boxes = draw("graph TD\nA --- B\nA <==> C\nA -.-o D\nE x--x A")
  eq(read_edges(canvas, boxes), { "A-B", "A-oD dotted", "A<>C thick", "Ax-xE" })
  -- From and to shapes whose sides are fixed glyphs.
  canvas, boxes = draw("graph LR\nA([a]) --- B((b)) --> C{c}")
  eq(read_edges(canvas, boxes), { "A-B", "B>C" })
  -- Through labels, each for the edge whose line passes through it, also a line led back.
  for _, direction in ipairs({ "TD", "LR" }) do
    canvas, boxes = draw("graph " .. direction .. "\nA -->|yes| B\nA -. two<br>lines .- C\nB -- back --> A")
    eq(read_edges(canvas, boxes), { 'A-C dotted "two<br>lines"', 'A>B "yes"', 'B>A "back"' })
  end
  -- A line through two labels leads nowhere, read from either end.
  canvas = Canvas.new()
  canvas:box(0, 0, 5, 3)
  canvas:box(0, 8, 5, 3)
  canvas:line(2, 2, 2, 7, "edge")
  canvas:text(2, 4, "a", "text")
  canvas:text(2, 6, "b", "text")
  canvas:arrow(2, 7, "down")
  local two = { { id = "A", x = 0, y = 0, width = 5, height = 3 }, { id = "B", x = 0, y = 8, width = 5, height = 3 } }
  eq(read_edges(canvas, two), { "A>?", "B>?" })
  -- Over the borders of frames, and to and from frames: their heads and the lines that join them.
  local frames
  canvas, boxes, frames = draw("graph TD\nsubgraph S\nA\nend\nX --> S\nS --- Y\nX --> A\nZ ==> A")
  eq(read_edges(canvas, boxes, frames), { "S-Y", "X>A", "X>S", "Z>A thick" })
  -- Without the frames, the lines to them lead nowhere.
  eq(read_edges(canvas, boxes), { "X>?", "X>A", "Y>?", "Z>A thick" })
end

T["layout"] = MiniTest.new_set()

T["layout"]["draws the same lines for the same graph"] = function()
  local source = "graph TD\nA --> B\nA --> C\nB --> D\nC --> D\nD --> A\nC --> E[End<br>here]\nA --> E"
  local first = draw(source):lines()
  for _ = 1, 5 do
    eq(draw(source):lines(), first)
  end
end

T["layout"]["is not compiled by LuaJIT on macOS arm64"] = function()
  -- Compiled, the layout garbled a diagram now and then on Neovim 0.11.7 (issue #72). In a child:
  -- what LuaJIT compiles depends on what ran before.
  local child = helpers.new_child()
  child.setup()
  local compiled = child.lua([[
    if not (jit and jit.os == "OSX" and jit.arch == "arm64") then
      return {}
    end
    local compiled = {}
    jit.attach(function(what, _, func)
      local source = what == "stop" and debug.getinfo(func, "S").source
      if source and source:find("rubric/mermaid/", 1, true) and not source:find("init.lua", 1, true) then
        compiled[vim.fs.basename(source)] = true
      end
    end, "trace")
    local mermaid = require("rubric.mermaid")
    for _ = 1, 100 do
      mermaid.reset()
      assert(mermaid.render("graph TD\nsubgraph S\nA --> B\nend\nA -->|yes| C\nB --> D\nC --> D\nD --> A"))
      assert(mermaid.render("sequenceDiagram\nA->>+B: x\nNote over A,B: n\nalt a\nB-->>-A: y\nelse b\nA->>A: z\nend"))
    end
    return vim.tbl_keys(compiled)
  ]])
  child.stop()
  table.sort(compiled)
  eq(compiled, {})
end

T["layout"]["reports the boxes it drew, in the order of the nodes"] = function()
  local _, boxes = draw("graph LR\nA[First] --> B")
  eq(boxes, {
    { id = "A", x = 0, y = 0, width = 9, height = 3 },
    { id = "B", x = 12, y = 0, width = 5, height = 3 },
  })
end

T["layout"]["draws a graph of 50 nodes at once"] = function()
  local graph = Graph.new("TB")
  for index = 2, 50 do
    -- A tree, with edges across it and one back to its root.
    graph:add_edge("N" .. math.floor(index / 2), "N" .. index)
  end
  for index = 1, 20 do
    graph:add_edge("N" .. (index + 5), "N" .. (index * 2 + 9))
  end
  graph:add_edge("N50", "N1")
  eq(#graph.nodes, 50)
  layout.draw(graph)
  local start = vim.uv.hrtime()
  local canvas = assert(layout.draw(graph))
  local elapsed = (vim.uv.hrtime() - start) / 1e6
  eq(canvas:height() > 0, true)
  -- A few milliseconds on a developer's machine; the bound leaves room for a slow CI runner.
  if elapsed > 200 then
    error(("drawing 50 nodes took %.0f ms"):format(elapsed), 0)
  end
end

T["render()"] = MiniTest.new_set({ hooks = { pre_case = mermaid.reset } })

-- The lines of rubric's log that mention Mermaid.
local function log_lines()
  local path = require("rubric.log").path()
  if not vim.uv.fs_stat(path) then
    return {}
  end
  return vim.tbl_filter(function(line)
    return line:find("mermaid: ", 1, true) ~= nil
  end, vim.fn.readfile(path))
end

T["render()"]["draws a flowchart"] = function()
  local diagram, err = mermaid.render("graph LR\nA --> B")
  eq(err, nil)
  assert(diagram, err)
  eq(diagram.lines, {
    "┌───┐   ┌───┐",
    "│ A ├──►│ B │",
    "└───┘   └───┘",
  })
  eq(diagram.width, 13)
  eq(diagram.height, 3)
  eq(diagram.chunks[1], { { "┌───┐", "node" }, { "   " }, { "┌───┐", "node" } })
end

T["render()"]["keeps a diagram until its text changes"] = function()
  local first = mermaid.render("graph LR\nA --> B")
  eq(mermaid.stats(), { hits = 0, misses = 1 })
  -- The same table: nothing was parsed or laid out again.
  eq(rawequal(mermaid.render("graph LR\nA --> B"), first), true)
  eq(mermaid.stats(), { hits = 1, misses = 1 })
  eq(rawequal(mermaid.render("graph LR\nA --> C"), first), false)
  eq(mermaid.stats(), { hits = 1, misses = 2 })
end

T["render()"]["forgets its diagrams when there are too many"] = function()
  for index = 1, mermaid.CACHE_SIZE do
    mermaid.render("graph LR\nA --> B" .. index)
  end
  mermaid.render("graph LR\nA --> B1")
  eq(mermaid.stats(), { hits = 1, misses = mermaid.CACHE_SIZE })
  -- One more text empties the cache: the first one is drawn again.
  mermaid.render("graph LR\nA --> C")
  mermaid.render("graph LR\nA --> B1")
  eq(mermaid.stats(), { hits = 1, misses = mermaid.CACHE_SIZE + 2 })
end

T["render()"]["gives the reason a text is not drawn, and logs it once"] = function()
  local before = #log_lines()
  local source = ("graph TD\nA%d ~~~ B"):format(vim.uv.hrtime())
  eq({ mermaid.render(source) }, { nil, "line 2: invisible links are not supported yet" })
  eq({ mermaid.render(source) }, { nil, "line 2: invisible links are not supported yet" })
  eq(mermaid.stats(), { hits = 1, misses = 1 })
  local lines = log_lines()
  eq(#lines, before + 1)
  eq(lines[#lines]:match("WARN  mermaid: line 2: invisible links are not supported yet$") ~= nil, true)
end

T["render()"]["does not draw another diagram type or an empty block"] = function()
  eq({ mermaid.render("classDiagram\n  Animal <|-- Duck") }, { nil, '"classDiagram" is not supported' })
  eq({ mermaid.render("") }, { nil, "the diagram is empty" })
end

-- The source of a chain of `nodes` nodes with long edges added until there are `edges` edges,
-- the longest first: forward, or `back` to the start of the chain, each closing a cycle; with
-- `labeled`, every edge has a label, which makes it two ranks long at least. Long edges cross many
-- ranks, which is what a layout takes longest for.
local function long_edges(direction, nodes, edges, back, labeled)
  local lines = { "graph " .. direction }
  local function link(from, to)
    return ("N%d %s N%d"):format(from, labeled and ("-->|e%d|"):format(#lines) or "-->", to)
  end
  for index = 1, nodes - 1 do
    lines[#lines + 1] = link(index, index + 1)
  end
  local span = nodes - 1
  while #lines - 1 < edges do
    for index = 1, nodes - span do
      if #lines - 1 < edges then
        local from, to = index, index + span
        lines[#lines + 1] = link(back and to or from, back and from or to)
      end
    end
    span = span - 1
  end
  return table.concat(lines, "\n")
end

T["render()"]["does not draw a graph with too many nodes or edges"] = function()
  eq(mermaid.MAX_NODES, 100)
  eq(mermaid.MAX_EDGES, 100)
  local nodes = { "graph TD" }
  for index = 1, mermaid.MAX_NODES do
    nodes[#nodes + 1] = "N" .. index
  end
  local diagram = mermaid.render(table.concat(nodes, "\n"))
  eq(diagram ~= nil, true)
  nodes[#nodes + 1] = "Last"
  eq({ mermaid.render(table.concat(nodes, "\n")) }, { nil, "too large to draw (101 nodes, 0 edges)" })
  -- 30 nodes: enough pairs for more than 100 edges.
  eq(mermaid.render(long_edges("LR", 30, mermaid.MAX_EDGES)) ~= nil, true)
  local before = #log_lines()
  local source = long_edges("LR", 30, mermaid.MAX_EDGES + 1)
  -- The parse stops at the edge past the limit.
  eq({ mermaid.render(source) }, { nil, "too large to draw (more than 100 edges)" })
  eq({ mermaid.render(source) }, { nil, "too large to draw (more than 100 edges)" })
  -- Logged like any other reason: once for the text.
  eq(#log_lines(), before + 1)
end

T["render()"]["does not draw a graph with too many subgraphs"] = function()
  eq(mermaid.MAX_SUBGRAPHS, 50)
  -- Nested around one link: each frame adds its sides to every rank it spans.
  local function nested(count)
    local lines = { "graph TD" }
    for index = 1, count do
      lines[#lines + 1] = "subgraph S" .. index
    end
    lines[#lines + 1] = "a --> b"
    for _ = 1, count do
      lines[#lines + 1] = "end"
    end
    return table.concat(lines, "\n")
  end
  local diagram, err = mermaid.render(nested(mermaid.MAX_SUBGRAPHS))
  assert(diagram, err)
  eq({ mermaid.render(nested(mermaid.MAX_SUBGRAPHS + 1)) }, { nil, "too large to draw (51 subgraphs)" })
  eq({ mermaid.render(nested(400)) }, { nil, "too large to draw (400 subgraphs)" })
end

T["render()"]["does not draw a graph whose links cross too many ranks"] = function()
  -- A link of n dashes and a head is n - 1 ranks long and crosses n - 2 ranks; one with text
  -- crosses at least one, for its text.
  local function source(dashes)
    return ("graph TD\nA -->|text| B\nB %s> C"):format(("-"):rep(dashes))
  end
  local diagram, err = mermaid.render(source(mermaid.MAX_NODES + 1))
  assert(diagram, err)
  eq({ mermaid.render(source(mermaid.MAX_NODES + 2)) }, {
    nil,
    "too large to draw (links 101 ranks longer than the shortest)",
  })
  -- A few links of a thousand dashes would each take seconds to lay out.
  local lines = { "graph LR" }
  for index = 1, 20 do
    lines[#lines + 1] = ("N%d %s> N%d"):format(index, ("-"):rep(1000), index + 1)
  end
  eq({ mermaid.render(table.concat(lines, "\n")) }, {
    nil,
    "too large to draw (links 19960 ranks longer than the shortest)",
  })
end

T["render()"]["draws the largest graphs it accepts without a long pause"] = function()
  -- The slowest graphs found for the limits: about 170 ms each on a developer's machine, and
  -- about 320 ms with labels. The bound of 3 seconds leaves room for a slow CI runner, and still
  -- fails for a layout that takes longer than that.
  local cases = {
    { "TD", 40, true },
    { "LR", 30, true },
    { "LR", 60, false },
    { "TD", mermaid.MAX_NODES, false },
    { "TD", 40, true, true },
    { "LR", 60, false, true },
  }
  for _, case in ipairs(cases) do
    local source = long_edges(case[1], case[2], mermaid.MAX_EDGES, case[3], case[4])
    local start = vim.uv.hrtime()
    local diagram, err = mermaid.render(source)
    local elapsed = (vim.uv.hrtime() - start) / 1e6
    assert(diagram, err)
    eq(#diagram.lines, diagram.height)
    if elapsed > 3000 then
      error(("drawing %d nodes and %d edges took %.0f ms"):format(case[2], mermaid.MAX_EDGES, elapsed), 0)
    end
  end
end

T["render()"]["draws the largest graphs with subgraphs it accepts without a long pause"] = function()
  -- Chains of nodes in subgraphs of five, two of them in a subgraph each, with long edges across
  -- them: about 250 ms each on a developer's machine, and up to 560 ms with labels. The bound is
  -- the same as above.
  local function source(direction, nodes, labeled)
    local lines = vim.split(long_edges(direction, nodes, mermaid.MAX_EDGES, false, labeled), "\n", { plain = true })
    local header = table.remove(lines, 1)
    local groups = { header }
    for group = 0, math.ceil(nodes / 5) - 1 do
      if group % 2 == 0 then
        groups[#groups + 1] = ("subgraph G%d [Group %d]"):format(group, group)
      end
      groups[#groups + 1] = ("subgraph S%d [Part %d]"):format(group, group)
      for index = group * 5 + 1, math.min(nodes, group * 5 + 5) do
        groups[#groups + 1] = "N" .. index
      end
      groups[#groups + 1] = "end"
      if group % 2 == 1 or (group + 1) * 5 >= nodes then
        groups[#groups + 1] = "end"
      end
    end
    return table.concat(vim.list_extend(groups, lines), "\n")
  end
  local cases =
    { { "TD", mermaid.MAX_NODES }, { "LR", 60 }, { "TD", 40, true }, { "LR", 30, true }, { "BT", 50, true } }
  for _, case in ipairs(cases) do
    local start = vim.uv.hrtime()
    local diagram, err = mermaid.render(source(case[1], case[2], case[3]))
    local elapsed = (vim.uv.hrtime() - start) / 1e6
    assert(diagram, err)
    if elapsed > 3000 then
      error(("drawing %d nodes in subgraphs took %.0f ms"):format(case[2], elapsed), 0)
    end
  end
end

T["render()"]["lists the diagram types it draws"] = function()
  -- The sequence diagrams are in tests/test_mermaid_sequence.lua.
  eq(#mermaid.TYPES, 2)
  eq(mermaid.TYPES[1].name, "flowchart")
  eq(mermaid.TYPES[1].keywords, { "flowchart", "graph" })
end

return T
