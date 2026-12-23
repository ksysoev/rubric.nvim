-- The layout of flowcharts as text and the canvas it draws on (lua/rubric/mermaid/layout.lua,
-- lua/rubric/mermaid/canvas.lua), and the cache of drawn diagrams (lua/rubric/mermaid/init.lua):
-- the source of a diagram in, lines of text out. The modules touch no buffer: the cases run in
-- the runner, without a child Neovim.

local MiniTest = require("mini.test")

local Canvas = require("rubric.mermaid.canvas")
local Graph = require("rubric.mermaid.graph")
local flowchart = require("rubric.mermaid.flowchart")
local layout = require("rubric.mermaid.layout")
local mermaid = require("rubric.mermaid")

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

-- Parse and draw `source`, a string or a list of lines.
local function draw(source)
  local lines = type(source) == "table" and source or vim.split(source, "\n", { plain = true })
  local graph = assert(flowchart.parse(lines))
  return layout.draw(graph)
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

T["invariants"] = MiniTest.new_set()

-- What a line glyph connects to, to read a drawing back.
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
}
local ARROWS = { ["▲"] = "up", ["▼"] = "down", ["◄"] = "left", ["►"] = "right" }
local STEP = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
local BACK = { up = "down", down = "up", left = "right", right = "left" }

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

-- The edges a reader finds in a drawing, as a sorted list of "from>to". A line is followed from
-- each place it leaves the border of a box: along the line, through its junctions but never back
-- towards the side of the box it left, over the lines of other edges it crosses, to the boxes its
-- arrowheads point at. An end that is neither is reported as an edge to "?".
local function read_edges(canvas, boxes)
  local found = {}
  local function follow(x, y, side, out, seen, targets)
    local glyph, kind = canvas:get(x, y)
    if kind == "node" then
      -- The line of another box that joins this one.
      return
    end
    if ARROWS[glyph] then
      local step = STEP[ARROWS[glyph]]
      local box = box_at(boxes, x + step[1], y + step[2])
      targets[box and box.id or "?"] = true
      return
    end
    if not connects(glyph, BACK[side]) then
      if kind ~= "edge" then
        targets["?"] = true
        return
      end
      -- A line of another edge: this one passes over it.
      return follow(x + STEP[side][1], y + STEP[side][2], side, out, seen, targets)
    end
    if seen[x .. "," .. y] then
      return
    end
    seen[x .. "," .. y] = true
    for _, next_side in ipairs(SIDES[glyph]) do
      if next_side ~= BACK[side] and next_side ~= BACK[out] then
        follow(x + STEP[next_side][1], y + STEP[next_side][2], next_side, out, seen, targets)
      end
    end
  end
  for _, box in ipairs(boxes) do
    for y = box.y, box.y + box.height - 1 do
      for x = box.x, box.x + box.width - 1 do
        for side, step in pairs(STEP) do
          if not box_at(boxes, x + step[1], y + step[2]) and connects(canvas:get(x, y), side) then
            local targets = {}
            follow(x + step[1], y + step[2], side, side, {}, targets)
            for to in pairs(targets) do
              found[box.id .. ">" .. to] = true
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
local function printed(canvas)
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

-- What is wrong with the drawing of `graph`, or nil: two boxes that overlap, a box whose border
-- is broken or that has a line through it, a label outside its box, a row wider than the width
-- the canvas reports, or edges other than the graph's. All of it is read from the drawing as it
-- is shown.
local function problem(graph)
  local drawn, boxes = layout.draw(graph)
  local canvas = printed(drawn)
  for index, box in ipairs(boxes) do
    for other = index + 1, #boxes do
      local b = boxes[other]
      if box.x < b.x + b.width and b.x < box.x + box.width and box.y < b.y + b.height and b.y < box.y + box.height then
        return ("%s and %s overlap"):format(box.id, b.id)
      end
    end
    for y = box.y, box.y + box.height - 1 do
      for x = box.x, box.x + box.width - 1 do
        local border = y == box.y or y == box.y + box.height - 1 or x == box.x or x == box.x + box.width - 1
        local _, kind = canvas:get(x, y)
        if border and kind ~= "node" then
          return ("the border of %s is broken"):format(box.id)
        elseif not border and kind ~= nil and kind ~= "text" then
          return ("a line runs through %s"):format(box.id)
        end
      end
    end
    local inside = {}
    for y = box.y + 1, box.y + box.height - 2 do
      local row = {}
      for x = box.x + 1, box.x + box.width - 2 do
        row[#row + 1] = canvas:get(x, y) or " "
      end
      inside[#inside + 1] = vim.trim(table.concat(row))
    end
    local label = table.concat(graph:node(box.id).label, "\n")
    if vim.trim(table.concat(inside, "\n")) ~= label then
      return ("the label of %s is not in its box"):format(box.id)
    end
  end
  for _, line in ipairs(drawn:lines()) do
    if vim.api.nvim_strwidth(line) > drawn:width() or line:find(" $") then
      return ("the row %q is wider than the canvas says, or ends in a space"):format(line)
    end
  end
  local edges = {}
  for index, edge in ipairs(graph.edges) do
    edges[index] = edge.from .. ">" .. edge.to
  end
  table.sort(edges)
  local read = read_edges(canvas, boxes)
  if not vim.deep_equal(read, edges) then
    return ("the drawing has the edges %s, the graph %s"):format(table.concat(read, " "), table.concat(edges, " "))
  end
  return nil
end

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
end

T["layout"] = MiniTest.new_set()

T["layout"]["draws the same lines for the same graph"] = function()
  local source = "graph TD\nA --> B\nA --> C\nB --> D\nC --> D\nD --> A\nC --> E[End<br>here]\nA --> E"
  local first = draw(source):lines()
  for _ = 1, 5 do
    eq(draw(source):lines(), first)
  end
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
  local canvas = layout.draw(graph)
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
  local source = "graph TD\nA -->|" .. vim.uv.hrtime() .. "| B"
  eq({ mermaid.render(source) }, { nil, "line 2: edge labels are not supported yet" })
  eq({ mermaid.render(source) }, { nil, "line 2: edge labels are not supported yet" })
  eq(mermaid.stats(), { hits = 1, misses = 1 })
  local lines = log_lines()
  eq(#lines, before + 1)
  eq(lines[#lines]:match("WARN  mermaid: line 2: edge labels are not supported yet$") ~= nil, true)
end

T["render()"]["does not draw another diagram type or an empty block"] = function()
  eq({ mermaid.render("sequenceDiagram\n  Alice->>Bob: Hi") }, { nil, '"sequenceDiagram" is not supported' })
  eq({ mermaid.render("") }, { nil, "the diagram is empty" })
end

-- The source of a chain of `nodes` nodes with long edges added until there are `edges` edges,
-- the longest first: forward, or `back` to the start of the chain, each closing a cycle. Long
-- edges cross many ranks, which is what a layout takes longest for.
local function long_edges(direction, nodes, edges, back)
  local lines = { "graph " .. direction }
  for index = 1, nodes - 1 do
    lines[#lines + 1] = ("N%d --> N%d"):format(index, index + 1)
  end
  local span = nodes - 1
  while #lines - 1 < edges do
    for index = 1, nodes - span do
      if #lines - 1 < edges then
        local from, to = index, index + span
        lines[#lines + 1] = ("N%d --> N%d"):format(back and to or from, back and from or to)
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
  eq({ mermaid.render(source) }, { nil, "too large to draw (30 nodes, 101 edges)" })
  eq({ mermaid.render(source) }, { nil, "too large to draw (30 nodes, 101 edges)" })
  -- Logged like any other reason: once for the text.
  eq(#log_lines(), before + 1)
end

T["render()"]["draws the largest graphs it accepts without a long pause"] = function()
  -- The slowest graphs found for the limits: about 170 ms each on a developer's machine. The
  -- bound leaves room for a slow CI runner, and still fails for a layout that takes seconds.
  local cases = {
    { "TD", 40, true },
    { "LR", 30, true },
    { "LR", 60, false },
    { "TD", mermaid.MAX_NODES, false },
  }
  for _, case in ipairs(cases) do
    local source = long_edges(case[1], case[2], mermaid.MAX_EDGES, case[3])
    local start = vim.uv.hrtime()
    local diagram, err = mermaid.render(source)
    local elapsed = (vim.uv.hrtime() - start) / 1e6
    assert(diagram, err)
    eq(#diagram.lines, diagram.height)
    if elapsed > 1000 then
      error(("drawing %d nodes and %d edges took %.0f ms"):format(case[2], mermaid.MAX_EDGES, elapsed), 0)
    end
  end
end

T["render()"]["lists the diagram types it draws"] = function()
  eq(#mermaid.TYPES, 1)
  eq(mermaid.TYPES[1].name, "flowchart")
  eq(mermaid.TYPES[1].keywords, { "flowchart", "graph" })
end

return T
