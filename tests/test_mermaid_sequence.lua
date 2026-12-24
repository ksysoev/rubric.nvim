-- Mermaid sequence diagrams: their parser (lua/rubric/mermaid/sequence.lua), their layout as
-- text (lua/rubric/mermaid/sequence_layout.lua), and their part of render()
-- (lua/rubric/mermaid/init.lua): the source of a diagram in, a model, lines of text or a reason
-- out. The modules touch no buffer: the cases run in the runner, without a child Neovim. The
-- blocks in a buffer are in tests/test_mermaid.lua.

local MiniTest = require("mini.test")

local layout = require("rubric.mermaid.sequence_layout")
local mermaid = require("rubric.mermaid")
local sequence = require("rubric.mermaid.sequence")

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

-- The lines of `source`, a string or a list of lines.
local function lines_of(source)
  return type(source) == "table" and source or vim.split(source, "\n", { plain = true })
end

-- Parse the statements `body` of a sequence diagram, a string or a list of lines: the model.
local function parse(body)
  local lines = { "sequenceDiagram" }
  return assert(sequence.parse(vim.list_extend(lines, lines_of(body))))
end

-- The reason the statements `body` of a sequence diagram are not parsed. They start on line 2.
local function err_of(body)
  local lines = { "sequenceDiagram" }
  local parsed, err = sequence.parse(vim.list_extend(lines, lines_of(body)))
  eq(parsed, nil)
  return err
end

-- The ids of the participants of a model, in order.
local function ids(model)
  return vim.tbl_map(function(participant)
    return participant.id
  end, model.participants)
end

-- A message as the parser gives it, with the defaults of the fields `fields` leaves out.
local function message(from, to, text, fields)
  return vim.tbl_extend("force", {
    kind = "message",
    from = from,
    to = to,
    text = text,
    style = "normal",
    head = "arrow",
    activate = false,
    deactivate = false,
  }, fields or {})
end

-- Parse and draw `source`, a whole diagram: the rows of the drawing.
local function draw(source)
  local model = assert(sequence.parse(lines_of(source)))
  return assert(layout.draw(model)):lines()
end

local function expect_drawing(source, expected)
  eq(draw(source), expected)
end

T["header"] = MiniTest.new_set()

T["header"]["reads a diagram that starts with sequenceDiagram"] = function()
  local model = assert(sequence.parse({ "sequenceDiagram", "  Alice->>Bob: Hi" }))
  eq(ids(model), { "Alice", "Bob" })
  eq(model.items, { message("Alice", "Bob", { "Hi" }) })
end

T["header"]["skips blank lines and comment lines"] = function()
  local model = assert(sequence.parse({ "", "%% a comment", "sequenceDiagram", "", "  %% another", "A->>B: Hi" }))
  eq(#model.items, 1)
end

T["header"]["separates statements at `;`, but not in an entity code"] = function()
  local model = assert(sequence.parse({ "sequenceDiagram; participant A; A->>B: a#59; b; B->>A: c;" }))
  eq(ids(model), { "A", "B" })
  eq(model.items, { message("A", "B", { "a; b" }), message("B", "A", { "c" }) })
end

T["header"]["names the line of an error"] = function()
  eq({ sequence.parse({ "sequenceDiagram", "", "A->>B: Hi", "A ? B" }) }, { nil, 'line 4: cannot parse "A ? B"' })
end

T["header"]["does not read another diagram, front matter or text after the keyword"] = function()
  eq({ sequence.parse({ "classDiagram", "A <|-- B" }) }, { nil, '"classDiagram" is not supported' })
  eq({ sequence.parse({ "---", "title: T", "---", "sequenceDiagram" }) }, {
    nil,
    "line 1: front matter is not supported yet",
  })
  eq({ sequence.parse({ "sequenceDiagram LR" }) }, { nil, 'line 1: cannot parse "sequenceDiagram LR"' })
end

T["header"]["calls a diagram without participants empty"] = function()
  eq({ sequence.parse({}) }, { nil, "the diagram is empty" })
  eq({ sequence.parse({ "sequenceDiagram" }) }, { nil, "the diagram is empty" })
  eq({ sequence.parse({ "sequenceDiagram", "autonumber", "loop x", "end" }) }, { nil, "the diagram is empty" })
end

T["header"]["returns a reason for any text, and throws for none"] = function()
  local odd = {
    ":",
    "->>",
    "A->>",
    "->>B: x",
    "A->>B",
    "A->>+: x",
    "A->>->>B: x",
    "Note",
    "note over",
    "note over : x",
    "participant",
    "participant A,B",
    "activate",
    "end end",
    "autonumber x",
    "A-xB-xC",
    "A\nB",
    "A-|\\B: half",
    "#;",
    ";;;",
  }
  for _, statement in ipairs(odd) do
    local ok, parsed, err = pcall(sequence.parse, { "sequenceDiagram", statement })
    eq(ok, true)
    eq({ statement, parsed, type(err) }, { statement, nil, "string" })
  end
end

T["participant"] = MiniTest.new_set()

T["participant"]["keeps the order of the declarations"] = function()
  local model = parse({ "participant Bob", "participant Alice", "Alice->>Bob: Hi" })
  eq(model.participants, {
    { id = "Bob", label = { "Bob" }, actor = false },
    { id = "Alice", label = { "Alice" }, actor = false },
  })
end

T["participant"]["adds the ones a statement names, in the order of their first use"] = function()
  local model = parse({ "participant C", "B->>A: Hi", "Note over D: x", "activate E", "A->>C: Hi" })
  eq(ids(model), { "C", "B", "A", "D", "E" })
end

T["participant"]["shows an alias as its text, with `<br>` and entity codes"] = function()
  local model =
    parse({ "participant A as Alice", "actor B as Bob<br>the #quot;builder#quot;", "Participant C AS Carol" })
  eq(model.participants, {
    { id = "A", label = { "Alice" }, actor = false },
    { id = "B", label = { "Bob", 'the "builder"' }, actor = true },
    { id = "C", label = { "Carol" }, actor = false },
  })
end

T["participant"]["reads `actor`"] = function()
  eq(parse("actor User").participants, { { id = "User", label = { "User" }, actor = true } })
end

T["participant"]["keeps the column of one named before, and takes a later alias"] = function()
  local model = parse({ "A->>B: Hi", "participant B", "actor A as Alice" })
  eq(model.participants, {
    { id = "A", label = { "Alice" }, actor = true },
    { id = "B", label = { "B" }, actor = false },
  })
end

T["participant"]["reads names with spaces and dashes"] = function()
  local model = parse({ "participant Web app", "Web app->>auth-service: Hi", "auth-service-->>Web app: Ok" })
  eq(ids(model), { "Web app", "auth-service" })
  eq(model.items[2], message("auth-service", "Web app", { "Ok" }, { style = "dotted" }))
end

T["participant"]["does not read a participant type or a missing name"] = function()
  eq(err_of('participant A@{ "type": "boundary" }'), 'line 2: cannot parse "participant A@{ "typ…"')
  eq(err_of("participant"), 'line 2: cannot parse "participant"')
  eq(err_of("actor A, B"), 'line 2: cannot parse "actor A, B"')
end

T["message"] = MiniTest.new_set()

T["message"]["reads each arrow as a line and a head"] = function()
  local arrows = {
    { "->>", "normal", "arrow" },
    { "-->>", "dotted", "arrow" },
    { "->", "normal", "none" },
    { "-->", "dotted", "none" },
    { "-x", "normal", "cross" },
    { "--x", "dotted", "cross" },
    { "-)", "normal", "open" },
    { "--)", "dotted", "open" },
  }
  for _, arrow in ipairs(arrows) do
    eq(
      { arrow[1], parse("A" .. arrow[1] .. "B: Text").items },
      { arrow[1], { message("A", "B", { "Text" }, { style = arrow[2], head = arrow[3] }) } }
    )
    -- With spaces around the arrow too.
    eq(parse("A " .. arrow[1] .. " B : Text").items[1].head, arrow[3])
  end
end

T["message"]["reads a message of a participant to itself"] = function()
  local model = parse("A->>A: Think")
  eq(ids(model), { "A" })
  eq(model.items, { message("A", "A", { "Think" }) })
end

T["message"]["reads its text: lines, entity codes, colons, or none"] = function()
  eq(parse("A->>B: One<br/>two #9829;").items[1].text, { "One", "two ♥" })
  eq(parse("A->>B: GET /a: now").items[1].text, { "GET /a: now" })
  eq(parse("A->>B:").items[1].text, {})
  eq(parse("A->>B:   ").items[1].text, {})
  -- How Mermaid is to break the text is not part of it.
  eq(parse("A->>B:wrap: Long").items[1].text, { "Long" })
  eq(parse("A->>B: nowrap: Long").items[1].text, { "Long" })
end

T["message"]["keeps a `Wrap:` that is not in lower case in its text, as Mermaid does"] = function()
  eq(parse("A->>B: Wrap: on").items[1].text, { "Wrap: on" })
  eq(parse("A->>B: NoWrap: off").items[1].text, { "NoWrap: off" })
  eq(parse("Note over A: WRAP: on").items[1].text, { "WRAP: on" })
end

T["message"]["takes the first arrow from the left, and a dash before it as part of a name"] = function()
  eq(parse("A-B->>C-D: x->y").items, { message("A-B", "C-D", { "x->y" }) })
end

T["message"]["does not read one with another arrow after its first one"] = function()
  -- Mermaid ends a name at `-x` and `-)`: these are no messages of `linux` and of `A`.
  eq(err_of("linux-x86-)Server: hi"), 'line 2: cannot parse "linux-x86-)Server: h…"')
  eq(err_of("A-xB-xC: lost"), 'line 2: cannot parse "A-xB-xC: lost"')
  eq(err_of("A->>+B-)C: x"), 'line 2: cannot parse "A->>+B-)C: x"')
end

T["message"]["takes no-break spaces around a statement and its names as spaces"] = function()
  local nbsp = "\194\160"
  local model = parse({
    nbsp .. nbsp .. "A->>B: One",
    "A" .. nbsp .. "->>" .. nbsp .. "B" .. nbsp .. ": Two",
    " " .. nbsp .. "participant C" .. nbsp .. " as Carol" .. nbsp,
    "Note over A" .. nbsp .. "," .. nbsp .. "B: Both",
    "activate " .. nbsp .. "A;" .. nbsp .. "deactivate A" .. nbsp,
    nbsp .. "%% a comment",
    nbsp,
  })
  eq(ids(model), { "A", "B", "C" })
  eq(model.items[1], message("A", "B", { "One" }))
  eq(model.items[2], message("A", "B", { "Two" }))
  eq(model.items[3].actors, { "A", "B" })
  eq(model.items[4], { kind = "activate", actor = "A" })
  eq(model.items[5], { kind = "deactivate", actor = "A" })
end

T["message"]["reads + and - after the arrow as activations"] = function()
  local model = parse({ "A->>+B: Ask", "B-->>-A: Answer" })
  eq(model.items, {
    message("A", "B", { "Ask" }, { activate = true }),
    message("B", "A", { "Answer" }, { style = "dotted", deactivate = true }),
  })
end

T["message"]["takes a keyword with an arrow after it as a name"] = function()
  eq(parse("loop->>Note: x").items, { message("loop", "Note", { "x" }) })
  eq(parse("link ->> B: x").items, { message("link", "B", { "x" }) })
end

T["message"]["does not read one without a `:`, a name or a known arrow"] = function()
  eq(err_of("A->>B"), 'line 2: cannot parse "A->>B"')
  eq(err_of("->>B: x"), 'line 2: cannot parse "->>B: x"')
  eq(err_of("A->>: x"), 'line 2: cannot parse "A->>: x"')
  eq(err_of("A=>>B: x"), 'line 2: cannot parse "A=>>B: x"')
  eq(err_of("A->>B,C: x"), 'line 2: cannot parse "A->>B,C: x"')
  eq(err_of("A<<->>B: x"), "line 2: bidirectional arrows are not supported yet")
  eq(err_of("A<<-->>B: x"), "line 2: bidirectional arrows are not supported yet")
end

T["activation"] = MiniTest.new_set()

T["activation"]["reads `activate` and `deactivate`"] = function()
  local model = parse({ "A->>B: Ask", "activate B", "B-->>A: Answer", "Deactivate B" })
  eq(model.items[2], { kind = "activate", actor = "B" })
  eq(model.items[4], { kind = "deactivate", actor = "B" })
end

T["activation"]["counts the activations of a participant"] = function()
  local model = parse({ "A->>+B: One", "activate B", "deactivate B", "B-->>-A: Two" })
  eq(#model.items, 4)
  eq(err_of({ "A->>+B: One", "deactivate B", "deactivate B" }), 'line 4: "B" is not active')
end

T["activation"]["does not end an activation that has not started"] = function()
  eq(err_of("deactivate A"), 'line 2: "A" is not active')
  eq(err_of("A->>-B: x"), 'line 2: "A" is not active')
  -- The `-` is for the sender, the `+` for the receiver.
  eq(err_of({ "A->>+B: x", "A->>-B: y" }), 'line 3: "A" is not active')
  eq(err_of("activate"), 'line 2: cannot parse "activate"')
  eq(err_of("activate A, B"), 'line 2: cannot parse "activate A, B"')
end

T["note"] = MiniTest.new_set()

T["note"]["reads each place"] = function()
  local model = parse({
    "Note left of A: Left",
    "Note right of A: Right",
    "Note over A: Over",
    "Note over A,B: Both",
    "Note over B, A: Back",
  })
  eq(model.items, {
    { kind = "note", place = "left", actors = { "A" }, text = { "Left" } },
    { kind = "note", place = "right", actors = { "A" }, text = { "Right" } },
    { kind = "note", place = "over", actors = { "A" }, text = { "Over" } },
    { kind = "note", place = "over", actors = { "A", "B" }, text = { "Both" } },
    { kind = "note", place = "over", actors = { "B", "A" }, text = { "Back" } },
  })
  eq(ids(model), { "A", "B" })
end

T["note"]["reads its keywords in any case, and its text as lines"] = function()
  local model = parse({ "note Right Of A: One<br>two", "NOTE OVER A,A: #lt;x#gt;", "note over A:" })
  eq(model.items, {
    { kind = "note", place = "right", actors = { "A" }, text = { "One", "two" } },
    { kind = "note", place = "over", actors = { "A" }, text = { "<x>" } },
    { kind = "note", place = "over", actors = { "A" }, text = { "" } },
  })
end

T["note"]["does not read another place, a list where one name goes, or one without a `:`"] = function()
  eq(err_of("Note below A: x"), 'line 2: cannot parse "Note below A: x"')
  eq(err_of("Note left of A,B: x"), 'line 2: cannot parse "Note left of A,B: x"')
  eq(err_of("Note over A,B,C: x"), 'line 2: cannot parse "Note over A,B,C: x"')
  eq(err_of("Note over A"), 'line 2: cannot parse "Note over A"')
  eq(err_of("Note over : x"), 'line 2: cannot parse "Note over : x"')
end

T["block"] = MiniTest.new_set()

T["block"]["reads each kind, with its text"] = function()
  for _, kind in ipairs({ "loop", "alt", "opt", "par", "critical", "break" }) do
    local model = parse({ kind .. " Some #amp; text", "A->>B: Hi", "end" })
    eq(model.items, {
      {
        kind = "block",
        type = kind,
        sections = { { label = "Some & text", items = { message("A", "B", { "Hi" }) } } },
      },
    })
  end
  eq(parse({ "LOOP", "A->>B: Hi", "End" }).items[1].sections[1].label, "")
end

T["block"]["reads the parts of an alt, a par and a critical"] = function()
  local parts = { alt = "else", par = "and", critical = "option" }
  for kind, word in pairs(parts) do
    local model = parse({ kind .. " One", "A->>B: 1", word .. " Two", "B->>A: 2", word, "end" })
    eq({ kind, model.items[1].sections }, {
      kind,
      {
        { label = "One", items = { message("A", "B", { "1" }) } },
        { label = "Two", items = { message("B", "A", { "2" }) } },
        { label = "", items = {} },
      },
    })
  end
end

T["block"]["reads a block in a block, and what follows them"] = function()
  local model = parse({ "loop Outer", "opt Inner", "A->>B: In", "end", "Note over A: Mid", "end", "A->>B: Out" })
  local outer = model.items[1]
  eq(#model.items, 2)
  eq(#outer.sections[1].items, 2)
  eq(outer.sections[1].items[1].type, "opt")
  eq(outer.sections[1].items[1].sections[1].items, { message("A", "B", { "In" }) })
  eq(outer.sections[1].items[2].kind, "note")
  eq(model.items[2], message("A", "B", { "Out" }))
end

T["block"]["counts the messages and notes, the activations, the blocks and their depth"] = function()
  local model = parse({ "A->>B: 1", "loop", "alt", "A->>B: 2", "Note over A: n", "end", "end", "opt", "end" })
  eq(model.counts, { items = 3, activations = 0, blocks = 3, depth = 2 })
  eq(parse({ "A->>+B: 1", "activate A", "deactivate A", "deactivate B" }).counts.activations, 3)
end

T["block"]["takes a part only in its own kind of block"] = function()
  eq(err_of({ "A->>B: x", "else" }), "line 3: `else` without `alt`")
  eq(err_of({ "loop", "A->>B: x", "else y", "end" }), "line 4: `else` without `alt`")
  eq(err_of({ "alt", "A->>B: x", "and", "end" }), "line 4: `and` without `par`")
  eq(err_of({ "par", "A->>B: x", "option", "end" }), "line 4: `option` without `critical`")
  -- Of the innermost block.
  eq(err_of({ "alt", "loop", "else", "end", "end" }), "line 4: `else` without `alt`")
end

T["block"]["needs an `end` for each block, and a block for each `end`"] = function()
  eq(err_of({ "A->>B: x", "end" }), "line 3: `end` without a block")
  eq(err_of({ "loop a", "A->>B: x" }), "line 2: a block is not closed")
  eq(err_of({ "loop a", "opt b", "A->>B: x", "end" }), "line 2: a block is not closed")
  eq(err_of({ "loop a", "A->>B: x", "end now" }), 'line 4: cannot parse "end now"')
end

T["autonumber statement"] = MiniTest.new_set()

-- The first line of the text of each message of a model.
local function texts(model)
  return vim.tbl_map(function(item)
    return item.text[1]
  end, model.items)
end

T["autonumber statement"]["puts the number of a message before its text"] = function()
  eq(texts(parse({ "autonumber", "A->>B: One", "B->>A: Two<br>lines", "A->>A:" })), { "1. One", "2. Two", "3." })
  eq(parse({ "autonumber", "A->>B: Two<br>lines" }).items[1].text, { "1. Two", "lines" })
  eq(texts(parse({ "A->>B: One" })), { "One" })
end

T["autonumber statement"]["starts at a number, and counts by a step"] = function()
  eq(texts(parse({ "autonumber 10", "A->>B: One", "B->>A: Two" })), { "10. One", "11. Two" })
  eq(texts(parse({ "autonumber 10 5", "A->>B: One", "B->>A: Two" })), { "10. One", "15. Two" })
end

T["autonumber statement"]["counts by 1 again after a start without a step"] = function()
  local model = parse({ "autonumber 10 5", "A->>B: One", "autonumber 20", "B->>A: Two", "A->>B: Three" })
  eq(texts(model), { "10. One", "20. Two", "21. Three" })
  -- `autonumber` alone keeps the step.
  eq(texts(parse({ "autonumber 10 5", "A->>B: One", "autonumber", "B->>A: Two" })), { "10. One", "15. Two" })
end

T["autonumber statement"]["stops at `autonumber off`, and goes on counting"] = function()
  local model = parse({ "autonumber", "A->>B: One", "Autonumber OFF", "B->>A: Two", "autonumber", "A->>B: Three" })
  eq(texts(model), { "1. One", "Two", "3. Three" })
  -- As in Mermaid, the messages before it count too.
  eq(texts(parse({ "A->>B: One", "autonumber", "B->>A: Two" })), { "One", "2. Two" })
end

T["autonumber statement"]["numbers the messages in blocks in the order of the source"] = function()
  local model = parse({ "autonumber", "A->>B: One", "loop", "B->>A: Two", "end", "A->>B: Three" })
  eq(model.items[2].sections[1].items[1].text, { "2. Two" })
  eq(model.items[3].text, { "3. Three" })
end

T["autonumber statement"]["does not read anything but numbers and `off`"] = function()
  eq(err_of("autonumber on"), 'line 2: cannot parse "autonumber on"')
  eq(err_of("autonumber 1 2 3"), 'line 2: cannot parse "autonumber 1 2 3"')
  eq(err_of("autonumber 1.5"), 'line 2: cannot parse "autonumber 1.5"')
end

T["other statements"] = MiniTest.new_set()

T["other statements"]["gives the reason for each statement that is not drawn"] = function()
  local reasons = {
    ["box Aqua Group"] = "participant boxes are",
    ["rect rgb(191, 223, 255)"] = "background highlights (`rect`) are",
    ["create participant C"] = "created participants are",
    ["destroy B"] = "destroyed participants are",
    ["title Checkout"] = "titles are",
    ["title: Checkout"] = "titles are",
    ["par_over Both"] = "`par_over` blocks are",
    ["accDescr {"] = "descriptions of several lines are",
  }
  for statement, reason in pairs(reasons) do
    eq({ statement, err_of({ "A->>B: Hi", statement }) }, { statement, "line 3: " .. reason .. " not supported yet" })
  end
end

T["other statements"]["leaves out the statements that draw nothing"] = function()
  local plain = parse({ "participant A", "A->>B: Hi" })
  local ignored = {
    "link A: Dashboard @ https://example.com/a?b=1",
    'links A: {"Repo": "https://example.com"}',
    'properties A: {"class": "internal"}',
    "details A: more",
    "accTitle: A title",
    "accDescr: A description",
  }
  for _, statement in ipairs(ignored) do
    eq({ statement, parse({ "participant A", statement, "A->>B: Hi" }) }, { statement, plain })
  end
end

T["other statements"]["adds the participant a link, links, properties or details statement names"] = function()
  local model = parse("link linux-x86: Docs @ https://example.com")
  eq(ids(model), { "linux-x86" })
  eq(model.items, {})
  eq(ids(parse({ "link Alice: Docs @ https://example.com", "Bob->>Alice: hi" })), { "Alice", "Bob" })
  for _, word in ipairs({ "link", "links", "properties", "details" }) do
    local named = parse({ word .. " web-x: a -) b", "A->>B: Hi" })
    eq({ word, ids(named) }, { word, { "web-x", "A", "B" } })
    eq({ word, #named.items }, { word, 1 })
  end
  -- The texts for screen readers name no participant.
  eq(ids(parse({ "accTitle: Alice", "accDescr: Bob", "A->>B: Hi" })), { "A", "B" })
end

T["other statements"]["does not read a link, links, properties or details statement without a name"] = function()
  eq(err_of("link Alice"), 'line 2: cannot parse "link Alice"')
  eq(err_of("link: Docs @ x"), 'line 2: cannot parse "link: Docs @ x"')
  eq(err_of("links"), 'line 2: cannot parse "links"')
  eq(err_of("properties A,B: {}"), 'line 2: cannot parse "properties A,B: {}"')
  eq(err_of("details : more"), 'line 2: cannot parse "details : more"')
end

T["other statements"]["ends a statement at a `#` that starts no entity code"] = function()
  local declared = parse({ "participant A # the client", "actor B as Bob#the other", "A->>B: Hi" })
  eq(ids(declared), { "A", "B" })
  eq(declared.participants[2].label, { "Bob" })
  eq(parse("A->>B: see issue #42 now").items, { message("A", "B", { "see issue" }) })
  eq(parse({ "loop retry #3", "A->>B: x", "end # of the loop" }).items[1].sections[1].label, "retry")
  eq(parse({ "A->>B: x", "Note over A: careful # really", "# a whole line" }).items[2].text, { "careful" })
  -- The comment lasts to the end of the line, over a `;` too.
  eq(#parse("A->>B: one # two; B->>A: three").items, 1)
  eq(#parse("A->>B: one #59; B->>A: two").items, 1)
  -- A message cut before its `:` is no message.
  eq(err_of("A->>B # nothing: x"), 'line 2: cannot parse "A->>B"')
  local model = assert(sequence.parse({ "sequenceDiagram # a comment", "A->>B: Hi" }))
  eq(#model.items, 1)
end

T["other statements"]["keeps the entity codes of a text with a comment after it"] = function()
  eq(parse("A->>B: a#59;b #quot;c#quot; #9829; # the rest").items, { message("A", "B", { 'a;b "c" ♥' }) })
  eq(parse("A->>B: #35;1 # one").items, { message("A", "B", { "#1" }) })
  eq(parse("participant A as #quot;A#quot;#x").participants[1].label, { '"A"' })
end

T["other statements"]["does not draw central connections"] = function()
  local reason = "line 2: central connections are not supported yet"
  eq(err_of("Alice->>()John: Hello John"), reason)
  eq(err_of("Alice()->>John: How are you?"), reason)
  eq(err_of("John()->>()Alice: Great!"), reason)
  eq(err_of("Alice ()-->> + () John: x"), reason)
end

T["other statements"]["takes a no-break space between the words of a statement as a space"] = function()
  local nbsp = "\194\160"
  local declared = parse("participant A" .. nbsp .. "as" .. nbsp .. "Alice")
  eq(ids(declared), { "A" })
  eq(declared.participants[1].label, { "Alice" })
  eq(parse("actor" .. nbsp .. "B").participants[1], { id = "B", label = { "B" }, actor = true })
  local model = parse({
    "Note" .. nbsp .. "over A: x",
    "Note left" .. nbsp .. "of" .. nbsp .. "A: y",
    "loop" .. nbsp .. "retry",
    "autonumber" .. nbsp .. "10" .. nbsp .. "5",
    "A->>" .. nbsp .. "+B: one",
    "deactivate" .. nbsp .. "B",
    "end",
    "autonumber" .. nbsp .. "off",
    "link" .. nbsp .. "C: Docs @ x",
  })
  eq(ids(model), { "A", "B", "C" })
  eq(model.items[1], { kind = "note", place = "over", actors = { "A" }, text = { "x" } })
  eq(model.items[2], { kind = "note", place = "left", actors = { "A" }, text = { "y" } })
  eq(model.items[3].type, "loop")
  eq(model.items[3].sections[1].label, "retry")
  eq(model.items[3].sections[1].items[1], message("A", "B", { "10. one" }, { activate = true }))
  -- The text after the `:` keeps its characters.
  eq(parse("A->>B: one" .. nbsp .. "two").items[1].text, { "one" .. nbsp .. "two" })
end

T["participants"] = MiniTest.new_set()

T["participants"]["draws a box and a lifeline for each, in the order of the source"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant B as Bob",
    "participant A as Alice",
    "B->>A: Hi",
  }, {
    "┌─────┐  ┌───────┐",
    "│ Bob │  │ Alice │",
    "└──┬──┘  └───┬───┘",
    "   │         │",
    "   │   Hi    │",
    "   │────────►│",
    "   │         │",
  })
end

T["participants"]["draws an actor with round corners"] = function()
  expect_drawing({
    "sequenceDiagram",
    "actor U as User",
    "participant S as Shop",
    "U->>S: Buy",
  }, {
    "╭──────╮  ┌──────┐",
    "│ User │  │ Shop │",
    "╰──┬───╯  └──┬───┘",
    "   │         │",
    "   │   Buy   │",
    "   │────────►│",
    "   │         │",
  })
end

T["participants"]["draws one without messages"] = function()
  expect_drawing("sequenceDiagram\nparticipant Alice", {
    "┌───────┐",
    "│ Alice │",
    "└───┬───┘",
    "    │",
  })
end

T["participants"]["gives every box the height of the tallest label"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A as Order<br>service",
    "participant B",
    "A->>B: Go",
  }, {
    "┌─────────┐  ┌───┐",
    "│  Order  │  │ B │",
    "│ service │  │   │",
    "└────┬────┘  └─┬─┘",
    "     │         │",
    "     │   Go    │",
    "     │────────►│",
    "     │         │",
  })
end

T["participants"]["counts wide characters as two cells"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A as 日本語",
    "participant B",
    "A->>B: 你好",
    "Note over A: 注",
  }, {
    "┌────────┐  ┌───┐",
    "│ 日本語 │  │ B │",
    "└───┬────┘  └─┬─┘",
    "    │         │",
    "    │  你好   │",
    "    │────────►│",
    "    │         │",
    "  ┌─┴──┐      │",
    "  │ 注 │      │",
    "  └─┬──┘      │",
    "    │         │",
  })
end

T["messages"] = MiniTest.new_set()

T["messages"]["draws a solid line with a filled head for ->>"] = function()
  expect_drawing("sequenceDiagram\nA->>B: Text", {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │ Text │",
    "  │─────►│",
    "  │      │",
  })
end

T["messages"]["draws a dotted line with a filled head for -->>"] = function()
  expect_drawing("sequenceDiagram\nA-->>B: Text", {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │ Text │",
    "  │┄┄┄┄┄►│",
    "  │      │",
  })
end

T["messages"]["draws a solid line without a head for ->"] = function()
  expect_drawing("sequenceDiagram\nA->B: Text", {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │ Text │",
    "  │──────│",
    "  │      │",
  })
end

T["messages"]["draws a dotted line without a head for -->"] = function()
  expect_drawing("sequenceDiagram\nA-->B: Text", {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │ Text │",
    "  │┄┄┄┄┄┄│",
    "  │      │",
  })
end

T["messages"]["draws a solid line with a cross for -x"] = function()
  expect_drawing("sequenceDiagram\nA-xB: Text", {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │ Text │",
    "  │─────×│",
    "  │      │",
  })
end

T["messages"]["draws a dotted line with a cross for --x"] = function()
  expect_drawing("sequenceDiagram\nA--xB: Text", {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │ Text │",
    "  │┄┄┄┄┄×│",
    "  │      │",
  })
end

T["messages"]["draws a solid line with an open head for -)"] = function()
  expect_drawing("sequenceDiagram\nA-)B: Text", {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │ Text │",
    "  │─────>│",
    "  │      │",
  })
end

T["messages"]["draws a dotted line with an open head for --)"] = function()
  expect_drawing("sequenceDiagram\nA--)B: Text", {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │ Text │",
    "  │┄┄┄┄┄>│",
    "  │      │",
  })
end

T["messages"]["points each head to the left for a message to the left"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "B->>A: One",
    "B--)A: Two",
    "B-xA: Three",
    "B-->A: Four",
  }, {
    "┌───┐   ┌───┐",
    "│ A │   │ B │",
    "└─┬─┘   └─┬─┘",
    "  │       │",
    "  │  One  │",
    "  │◄──────│",
    "  │  Two  │",
    "  │<┄┄┄┄┄┄│",
    "  │ Three │",
    "  │×──────│",
    "  │ Four  │",
    "  │┄┄┄┄┄┄┄│",
    "  │       │",
  })
end

T["messages"]["moves the lifelines apart for a long text"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>B: Hi",
    "A->>B: A much longer message text",
  }, {
    "┌───┐                        ┌───┐",
    "│ A │                        │ B │",
    "└─┬─┘                        └─┬─┘",
    "  │                            │",
    "  │             Hi             │",
    "  │───────────────────────────►│",
    "  │ A much longer message text │",
    "  │───────────────────────────►│",
    "  │                            │",
  })
end

T["messages"]["puts each line of a text on a row above the line"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>B: First line<br>second",
    "B-->>A: Ok",
  }, {
    "┌───┐        ┌───┐",
    "│ A │        │ B │",
    "└─┬─┘        └─┬─┘",
    "  │            │",
    "  │ First line │",
    "  │   second   │",
    "  │───────────►│",
    "  │     Ok     │",
    "  │◄┄┄┄┄┄┄┄┄┄┄┄│",
    "  │            │",
  })
end

T["messages"]["leaves a blank row above a message without text"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>B: One",
    "A->>B:",
    "B-->>A:",
  }, {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │ One  │",
    "  │─────►│",
    "  │      │",
    "  │─────►│",
    "  │      │",
    "  │◄┄┄┄┄┄│",
    "  │      │",
  })
end

T["messages"]["passes over the lifelines between its ends, with its text from the sender on"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "participant C",
    "A->>C: x",
    "C-->>A: ok",
    "A->>C: A long message over B",
    "B->>C: Near",
  }, {
    "┌───┐  ┌───┐            ┌───┐",
    "│ A │  │ B │            │ C │",
    "└─┬─┘  └─┬─┘            └─┬─┘",
    "  │      │                │",
    "  │ x    │                │",
    "  │──────────────────────►│",
    "  │      │             ok │",
    "  │◄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄│",
    "  │ A long message over B │",
    "  │──────────────────────►│",
    "  │      │      Near      │",
    "  │      │───────────────►│",
    "  │      │                │",
  })
end

T["messages"]["keeps a text off a lifeline it ends beside, between the ends of its message"] = function()
  -- "optional" would fill the cells between A and B, which "unknown" has set apart.
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "participant C",
    "B->>A: unknown",
    "A->>C: optional",
  }, {
    "┌───┐      ┌───┐  ┌───┐",
    "│ A │      │ B │  │ C │",
    "└─┬─┘      └─┬─┘  └─┬─┘",
    "  │          │      │",
    "  │ unknown  │      │",
    "  │◄─────────│      │",
    "  │ optional │      │",
    "  │────────────────►│",
    "  │          │      │",
  })
  -- To the left, a text ends at the sender: each of its lines stays off the lifeline before it.
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "participant C",
    "B->>C: unknown",
    "C->>A: optional<br>x",
  }, {
    "┌───┐  ┌───┐      ┌───┐",
    "│ A │  │ B │      │ C │",
    "└─┬─┘  └─┬─┘      └─┬─┘",
    "  │      │          │",
    "  │      │ unknown  │",
    "  │      │─────────►│",
    "  │      │ optional │",
    "  │      │        x │",
    "  │◄────────────────│",
    "  │      │          │",
  })
end

T["self messages"] = MiniTest.new_set()

T["self messages"]["draws a loop to the right of the lifeline, below the text"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "A->>A: Think",
    "A->>B: Done",
  }, {
    "┌───┐   ┌───┐",
    "│ A │   │ B │",
    "└─┬─┘   └─┬─┘",
    "  │       │",
    "  │ Think │",
    "  │───┐   │",
    "  │◄──┘   │",
    "  │ Done  │",
    "  │──────►│",
    "  │       │",
  })
end

T["self messages"]["draws each line and head"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A-->>A: Dream<br>twice",
    "A-xA:",
    "A-)A: Open",
    "A->A: None",
  }, {
    "┌───┐",
    "│ A │",
    "└─┬─┘",
    "  │",
    "  │ Dream",
    "  │ twice",
    "  │┄┄┄┐",
    "  │◄┄┄┘",
    "  │",
    "  │───┐",
    "  │×──┘",
    "  │ Open",
    "  │───┐",
    "  │<──┘",
    "  │ None",
    "  │───┐",
    "  │───┘",
    "  │",
  })
end

T["self messages"]["moves the next lifeline right of the text"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "A->>A: A long thought of A",
    "B->>B: B too",
  }, {
    "┌───┐                 ┌───┐",
    "│ A │                 │ B │",
    "└─┬─┘                 └─┬─┘",
    "  │                     │",
    "  │ A long thought of A │",
    "  │───┐                 │",
    "  │◄──┘                 │",
    "  │                     │ B too",
    "  │                     │───┐",
    "  │                     │◄──┘",
    "  │                     │",
  })
end

T["activations"] = MiniTest.new_set()

T["activations"]["draws a thick lifeline from the message before `activate` to the one before `deactivate`"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>B: Request",
    "activate B",
    "B->>C: Query",
    "C-->>B: Rows",
    "B-->>A: Reply",
    "deactivate B",
    "A->>B: Again",
  }, {
    "┌───┐     ┌───┐   ┌───┐",
    "│ A │     │ B │   │ C │",
    "└─┬─┘     └─┬─┘   └─┬─┘",
    "  │         │       │",
    "  │ Request │       │",
    "  │────────►┃       │",
    "  │         ┃ Query │",
    "  │         ┃──────►│",
    "  │         ┃ Rows  │",
    "  │         ┃◄┄┄┄┄┄┄│",
    "  │  Reply  ┃       │",
    "  │◄┄┄┄┄┄┄┄┄┃       │",
    "  │  Again  │       │",
    "  │────────►│       │",
    "  │         │       │",
  })
end

T["activations"]["starts at a message with + and ends at one with -"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>+B: Request",
    "B-->>-A: Reply",
    "A->>B: Again",
  }, {
    "┌───┐     ┌───┐",
    "│ A │     │ B │",
    "└─┬─┘     └─┬─┘",
    "  │         │",
    "  │ Request │",
    "  │────────►┃",
    "  │  Reply  ┃",
    "  │◄┄┄┄┄┄┄┄┄┃",
    "  │  Again  │",
    "  │────────►│",
    "  │         │",
  })
end

T["activations"]["stays thick until the last of nested activations ends"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>+B: One",
    "A->>+B: Two",
    "B-->>-A: Two",
    "B-->>-A: One",
    "A->>B: After",
  }, {
    "┌───┐   ┌───┐",
    "│ A │   │ B │",
    "└─┬─┘   └─┬─┘",
    "  │       │",
    "  │  One  │",
    "  │──────►┃",
    "  │  Two  ┃",
    "  │──────►┃",
    "  │  Two  ┃",
    "  │◄┄┄┄┄┄┄┃",
    "  │  One  ┃",
    "  │◄┄┄┄┄┄┄┃",
    "  │ After │",
    "  │──────►│",
    "  │       │",
  })
end

T["activations"]["lasts to the end of the lifeline when it is not ended"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>+B: Request",
    "B->>B: Work",
  }, {
    "┌───┐     ┌───┐",
    "│ A │     │ B │",
    "└─┬─┘     └─┬─┘",
    "  │         │",
    "  │ Request │",
    "  │────────►┃",
    "  │         ┃ Work",
    "  │         ┃───┐",
    "  │         ┃◄──┘",
    "  │         ┃",
  })
end

T["activations"]["activates the sender of a message to itself"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>+A: Start",
    "A->>-A: Stop",
    "A->>A: After",
  }, {
    "┌───┐",
    "│ A │",
    "└─┬─┘",
    "  │",
    "  │ Start",
    "  │───┐",
    "  ┃◄──┘",
    "  ┃ Stop",
    "  ┃───┐",
    "  ┃◄──┘",
    "  │ After",
    "  │───┐",
    "  │◄──┘",
    "  │",
  })
end

T["activations"]["starts below a note that comes before `activate`"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "participant C",
    "Note right of B: wide right note of B",
    "activate B",
    "Note over B: n",
    "B-xC: lost",
  }, {
    "┌───┐  ┌───┐                      ┌───┐",
    "│ A │  │ B │                      │ C │",
    "└─┬─┘  └─┬─┘                      └─┬─┘",
    "  │      │                          │",
    "  │      │ ┌──────────────────────┐ │",
    "  │      │ │ wide right note of B │ │",
    "  │      │ └──────────────────────┘ │",
    "  │      ┃                          │",
    "  │    ┌─┴─┐                        │",
    "  │    │ n │                        │",
    "  │    └─┬─┘                        │",
    "  │      ┃           lost           │",
    "  │      ┃─────────────────────────×│",
    "  │      ┃                          │",
  })
end

T["notes"] = MiniTest.new_set()

T["notes"]["draws a note right of a lifeline"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "Note right of A: Right",
    "A->>B: Go",
  }, {
    "┌───┐       ┌───┐",
    "│ A │       │ B │",
    "└─┬─┘       └─┬─┘",
    "  │           │",
    "  │ ┌───────┐ │",
    "  │ │ Right │ │",
    "  │ └───────┘ │",
    "  │    Go     │",
    "  │──────────►│",
    "  │           │",
  })
end

T["notes"]["draws a note left of a lifeline"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "Note left of B: Left",
    "Note left of A: Outside",
    "A->>B: Go",
  }, {
    "          ┌───┐      ┌───┐",
    "          │ A │      │ B │",
    "          └─┬─┘      └─┬─┘",
    "            │          │",
    "            │ ┌──────┐ │",
    "            │ │ Left │ │",
    "            │ └──────┘ │",
    "            │          │",
    "┌─────────┐ │          │",
    "│ Outside │ │          │",
    "└─────────┘ │          │",
    "            │    Go    │",
    "            │─────────►│",
    "            │          │",
  })
end

T["notes"]["draws a note over a lifeline, which ends at it"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "A->>B: Go",
    "Note over B: Over",
    "Note over A: A longer note over A",
  }, {
    "         ┌───┐         ┌───┐",
    "         │ A │         │ B │",
    "         └─┬─┘         └─┬─┘",
    "           │             │",
    "           │     Go      │",
    "           │────────────►│",
    "           │             │",
    "           │          ┌──┴───┐",
    "           │          │ Over │",
    "           │          └──┬───┘",
    "           │             │",
    "┌──────────┴───────────┐ │",
    "│ A longer note over A │ │",
    "└──────────┬───────────┘ │",
    "           │             │",
  })
end

T["notes"]["draws a note over two lifelines, and those between them"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "participant C",
    "Note over A,B: Both",
    "Note over C,A: All three",
    "Note over A,B: A text wider than the two lifelines are apart",
  }, {
    "┌───┐                                       ┌───┐  ┌───┐",
    "│ A │                                       │ B │  │ C │",
    "└─┬─┘                                       └─┬─┘  └─┬─┘",
    "  │                                           │      │",
    "┌─┴───────────────────────────────────────────┴─┐    │",
    "│                     Both                      │    │",
    "└─┬───────────────────────────────────────────┬─┘    │",
    "  │                                           │      │",
    "┌─┴───────────────────────────────────────────┴──────┴─┐",
    "│                      All three                       │",
    "└─┬───────────────────────────────────────────┬──────┬─┘",
    "  │                                           │      │",
    "┌─┴───────────────────────────────────────────┴─┐    │",
    "│ A text wider than the two lifelines are apart │    │",
    "└─┬───────────────────────────────────────────┬─┘    │",
    "  │                                           │      │",
  })
end

T["notes"]["draws the lines of a note and a note right of the last lifeline"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>B: Go",
    "Note right of B: Two<br>lines of it",
  }, {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │  Go  │",
    "  │─────►│",
    "  │      │",
    "  │      │ ┌─────────────┐",
    "  │      │ │     Two     │",
    "  │      │ │ lines of it │",
    "  │      │ └─────────────┘",
    "  │      │",
  })
end

T["blocks"] = MiniTest.new_set()

T["blocks"]["draws a loop as a frame titled with its text"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>B: Start",
    "loop Every minute",
    "A->>B: Ping",
    "B-->>A: Pong",
    "end",
    "A->>B: Stop",
  }, {
    "┌───┐   ┌───┐",
    "│ A │   │ B │",
    "└─┬─┘   └─┬─┘",
    "  │       │",
    "  │ Start │",
    "  │──────►│",
    "  │       │",
    "┌─ loop [Every minute] ─┐",
    "│ │ Ping  │             │",
    "│ │──────►│             │",
    "│ │ Pong  │             │",
    "│ │◄┄┄┄┄┄┄│             │",
    "└───────────────────────┘",
    "  │ Stop  │",
    "  │──────►│",
    "  │       │",
  })
end

T["blocks"]["divides the parts of an alt with a dotted line"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>B: Login",
    "alt Valid",
    "B-->>A: Welcome",
    "else Invalid",
    "B-->>A: Denied",
    "else",
    "B-->>A: Error",
    "end",
  }, {
    "┌───┐     ┌───┐",
    "│ A │     │ B │",
    "└─┬─┘     └─┬─┘",
    "  │         │",
    "  │  Login  │",
    "  │────────►│",
    "  │         │",
    "┌─ alt [Valid] ────┐",
    "│ │ Welcome │      │",
    "│ │◄┄┄┄┄┄┄┄┄│      │",
    "├┄ else [Invalid] ┄┤",
    "│ │ Denied  │      │",
    "│ │◄┄┄┄┄┄┄┄┄│      │",
    "├┄ else ┄┄┄┄┄┄┄┄┄┄┄┤",
    "│ │  Error  │      │",
    "│ │◄┄┄┄┄┄┄┄┄│      │",
    "└──────────────────┘",
    "  │         │",
  })
end

T["blocks"]["draws an opt, also without text"] = function()
  expect_drawing({
    "sequenceDiagram",
    "opt Cached",
    "A->>B: Read",
    "end",
    "opt",
    "B->>A: Maybe",
    "end",
  }, {
    "┌───┐   ┌───┐",
    "│ A │   │ B │",
    "└─┬─┘   └─┬─┘",
    "  │       │",
    "┌─ opt [Cached] ─┐",
    "│ │ Read  │      │",
    "│ │──────►│      │",
    "└────────────────┘",
    "  │       │",
    "┌─ opt ─────┐",
    "│ │ Maybe │ │",
    "│ │◄──────│ │",
    "└───────────┘",
    "  │       │",
  })
end

T["blocks"]["divides the parts of a par"] = function()
  expect_drawing({
    "sequenceDiagram",
    "par To Bob",
    "A->>B: One",
    "and To Carol",
    "A->>C: Two",
    "end",
  }, {
    "┌───┐  ┌───┐  ┌───┐",
    "│ A │  │ B │  │ C │",
    "└─┬─┘  └─┬─┘  └─┬─┘",
    "  │      │      │",
    "┌─ par [To Bob] ───┐",
    "│ │ One  │      │  │",
    "│ │─────►│      │  │",
    "├┄ and [To Carol] ┄┤",
    "│ │ Two  │      │  │",
    "│ │────────────►│  │",
    "└──────────────────┘",
    "  │      │      │",
  })
end

T["blocks"]["divides the parts of a critical"] = function()
  expect_drawing({
    "sequenceDiagram",
    "critical Connect",
    "A->>B: Open",
    "option Timeout",
    "A->>A: Log",
    "end",
  }, {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "┌─ critical [Connect] ─┐",
    "│ │ Open │             │",
    "│ │─────►│             │",
    "├┄ option [Timeout] ┄┄┄┤",
    "│ │ Log  │             │",
    "│ │───┐  │             │",
    "│ │◄──┘  │             │",
    "└──────────────────────┘",
    "  │      │",
  })
end

T["blocks"]["draws a break"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>B: Ask",
    "break When it fails",
    "B-->>A: Stop",
    "end",
  }, {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "  │ Ask  │",
    "  │─────►│",
    "  │      │",
    "┌─ break [When it fails] ─┐",
    "│ │ Stop │                │",
    "│ │◄┄┄┄┄┄│                │",
    "└─────────────────────────┘",
    "  │      │",
  })
end

T["blocks"]["draws a block in a block, inside its frame"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "participant C",
    "loop Outer",
    "alt Inner",
    "A->>B: One",
    "else",
    "B->>C: Two",
    "end",
    "Note over C: Done",
    "end",
  }, {
    "  ┌───┐  ┌───┐  ┌───┐",
    "  │ A │  │ B │  │ C │",
    "  └─┬─┘  └─┬─┘  └─┬─┘",
    "    │      │      │",
    "┌─ loop [Outer] ────────┐",
    "│   │      │      │     │",
    "│ ┌─ alt [Inner] ───┐   │",
    "│ │ │ One  │      │ │   │",
    "│ │ │─────►│      │ │   │",
    "│ ├┄ else ┄┄┄┄┄┄┄┄┄┄┤   │",
    "│ │ │      │ Two  │ │   │",
    "│ │ │      │─────►│ │   │",
    "│ └─────────────────┘   │",
    "│   │      │      │     │",
    "│   │      │   ┌──┴───┐ │",
    "│   │      │   │ Done │ │",
    "│   │      │   └──┬───┘ │",
    "└───────────────────────┘",
    "    │      │      │",
  })
end

T["blocks"]["frames the lifelines its items use, and is as wide as its title"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "participant C",
    "loop Only B and C, with a long title",
    "B->>C: x",
    "end",
    "opt",
    "A->>B: y",
    "end",
  }, {
    "┌───┐  ┌───┐  ┌───┐",
    "│ A │  │ B │  │ C │",
    "└─┬─┘  └─┬─┘  └─┬─┘",
    "  │      │      │",
    "  │    ┌─ loop [Only B and C, with a long title] ─┐",
    "  │    │ │  x   │                                 │",
    "  │    │ │─────►│                                 │",
    "  │    └──────────────────────────────────────────┘",
    "  │      │      │",
    "┌─ opt ────┐    │",
    "│ │  y   │ │    │",
    "│ │─────►│ │    │",
    "└──────────┘    │",
    "  │      │      │",
  })
end

T["blocks"]["frames notes and messages of a participant to itself"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "par",
    "Note left of A: Left",
    "and Second",
    "B->>B: The last one thinks",
    "end",
  }, {
    "         ┌───┐  ┌───┐",
    "         │ A │  │ B │",
    "         └─┬─┘  └─┬─┘",
    "           │      │",
    "┌─ par ─────────────────────────────────┐",
    "│          │      │                     │",
    "│ ┌──────┐ │      │                     │",
    "│ │ Left │ │      │                     │",
    "│ └──────┘ │      │                     │",
    "├┄ and [Second] ┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┤",
    "│          │      │ The last one thinks │",
    "│          │      │───┐                 │",
    "│          │      │◄──┘                 │",
    "└───────────────────────────────────────┘",
    "           │      │",
  })
end

T["blocks"]["draws a block without items around every lifeline"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "opt Empty",
    "end",
    "alt One",
    "else Two",
    "end",
  }, {
    "┌───┐  ┌───┐",
    "│ A │  │ B │",
    "└─┬─┘  └─┬─┘",
    "  │      │",
    "┌─ opt [Empty] ─┐",
    "│ │      │      │",
    "└───────────────┘",
    "  │      │",
    "┌─ alt [One] ──┐",
    "│ │      │     │",
    "├┄ else [Two] ┄┤",
    "│ │      │     │",
    "└──────────────┘",
    "  │      │",
  })
end

T["blocks"]["keeps its sides off the lifelines it does not use"] = function()
  expect_drawing({
    "sequenceDiagram",
    "participant A",
    "participant B",
    "participant C",
    "participant D",
    "loop Wait",
    "A->>B: x",
    "end",
    "loop Poll",
    "C->>D: y",
    "end",
    "opt 1234",
    "C->>D: z",
    "end",
  }, {
    "┌───┐  ┌───┐  ┌───┐  ┌───┐",
    "│ A │  │ B │  │ C │  │ D │",
    "└─┬─┘  └─┬─┘  └─┬─┘  └─┬─┘",
    "  │      │      │      │",
    "┌─ loop [Wait] ───┐    │",
    "│ │  x   │      │ │    │",
    "│ │─────►│      │ │    │",
    "└─────────────────┘    │",
    "  │      │      │      │",
    "  │      │    ┌─ loop [Poll] ─┐",
    "  │      │    │ │  y   │      │",
    "  │      │    │ │─────►│      │",
    "  │      │    └───────────────┘",
    "  │      │      │      │",
    "  │      │    ┌─ opt [1234] ─┐",
    "  │      │    │ │  z   │     │",
    "  │      │    │ │─────►│     │",
    "  │      │    └──────────────┘",
    "  │      │      │      │",
  })
end

T["blocks"]["passes its border over a thick lifeline"] = function()
  expect_drawing({
    "sequenceDiagram",
    "A->>+B: Request",
    "loop Retry",
    "B->>B: Work",
    "end",
    "B-->>-A: Reply",
  }, {
    "┌───┐     ┌───┐",
    "│ A │     │ B │",
    "└─┬─┘     └─┬─┘",
    "  │         │",
    "  │ Request │",
    "  │────────►┃",
    "  │         ┃",
    "  │       ┌─ loop [Retry] ─┐",
    "  │       │ ┃ Work         │",
    "  │       │ ┃───┐          │",
    "  │       │ ┃◄──┘          │",
    "  │       └────────────────┘",
    "  │  Reply  ┃",
    "  │◄┄┄┄┄┄┄┄┄┃",
    "  │         │",
  })
end

T["autonumber"] = MiniTest.new_set()

T["autonumber"]["numbers the messages"] = function()
  expect_drawing({
    "sequenceDiagram",
    "autonumber",
    "A->>B: Hello",
    "B-->>A: Hi",
    "A->>A: Think",
  }, {
    "┌───┐      ┌───┐",
    "│ A │      │ B │",
    "└─┬─┘      └─┬─┘",
    "  │          │",
    "  │ 1. Hello │",
    "  │─────────►│",
    "  │  2. Hi   │",
    "  │◄┄┄┄┄┄┄┄┄┄│",
    "  │ 3. Think │",
    "  │───┐      │",
    "  │◄──┘      │",
    "  │          │",
  })
end

T["autonumber"]["starts at a number and counts by a step"] = function()
  expect_drawing({
    "sequenceDiagram",
    "autonumber 10 5",
    "A->>B: Hello",
    "B-->>A: Hi",
    "autonumber off",
    "A->>B: Bye",
  }, {
    "┌───┐       ┌───┐",
    "│ A │       │ B │",
    "└─┬─┘       └─┬─┘",
    "  │           │",
    "  │ 10. Hello │",
    "  │──────────►│",
    "  │  15. Hi   │",
    "  │◄┄┄┄┄┄┄┄┄┄┄│",
    "  │    Bye    │",
    "  │──────────►│",
    "  │           │",
  })
end

T["layout"] = MiniTest.new_set()

T["layout"]["draws the same lines for the same diagram"] = function()
  local source = "sequenceDiagram\nA->>+B: x\nNote over A,B: n\nalt a\nB-->>-A: y\nelse b\nA->>A: z\nend"
  local first = draw(source)
  for _ = 1, 5 do
    eq(draw(source), first)
  end
end

T["layout"]["tells the kinds of the cells apart, for their highlights"] = function()
  local model = assert(sequence.parse({ "sequenceDiagram", "loop L", "A->>B: Hi", "end", "Note over A: N" }))
  local chunks = assert(layout.draw(model)):chunks()
  -- The boxes of the participants and of the notes are drawn like nodes, with their text.
  eq(chunks[1], { { "┌───┐", "node" }, { "  " }, { "┌───┐", "node" } })
  eq(chunks[2][3], { "A", "text" })
  eq(chunks[10], { { "┌─┴─┐", "node" }, { "    " }, { "│", "edge" } })
  eq(chunks[11][3], { "N", "text" })
  -- The lifelines and the lines of the messages like edges, the text of a message like text.
  eq(chunks[4], { { "  " }, { "│", "edge" }, { "      " }, { "│", "edge" } })
  eq(chunks[6][5], { "Hi", "text" })
  eq(chunks[7][3], { "│─────►│", "edge" })
  -- A frame like a node, also where it passes over a lifeline, and its title like text.
  eq(chunks[5], { { "┌─", "node" }, { " loop [L] ", "text" }, { "─┐", "node" } })
  eq(chunks[8], { { "└────────────┘", "node" } })
end

T["layout"]["draws the example of the README and of the help"] = function()
  expect_drawing({
    "sequenceDiagram",
    "  actor U as User",
    "  participant S as Shop",
    "  participant B as Bank",
    "  U->>+S: Check out",
    "  S->>S: Sum up",
    "  S->>+B: Charge",
    "  Note right of B: Asks the card",
    "  alt Paid",
    "    B-->>S: Receipt",
    "    S-->>U: Thank you",
    "  else Declined",
    "    B-->>-S: Refused",
    "    S--x-U: Try again",
    "  end",
  }, {
    "╭──────╮    ┌──────┐  ┌──────┐",
    "│ User │    │ Shop │  │ Bank │",
    "╰──┬───╯    └──┬───┘  └──┬───┘",
    "   │           │         │",
    "   │ Check out │         │",
    "   │──────────►┃         │",
    "   │           ┃ Sum up  │",
    "   │           ┃───┐     │",
    "   │           ┃◄──┘     │",
    "   │           ┃ Charge  │",
    "   │           ┃────────►┃",
    "   │           ┃         ┃",
    "   │           ┃         ┃ ┌───────────────┐",
    "   │           ┃         ┃ │ Asks the card │",
    "   │           ┃         ┃ └───────────────┘",
    "   │           ┃         ┃",
    " ┌─ alt [Paid] ────────────┐",
    " │ │           ┃ Receipt ┃ │",
    " │ │           ┃◄┄┄┄┄┄┄┄┄┃ │",
    " │ │ Thank you ┃         ┃ │",
    " │ │◄┄┄┄┄┄┄┄┄┄┄┃         ┃ │",
    " ├┄ else [Declined] ┄┄┄┄┄┄┄┤",
    " │ │           ┃ Refused ┃ │",
    " │ │           ┃◄┄┄┄┄┄┄┄┄┃ │",
    " │ │ Try again ┃         │ │",
    " │ │×┄┄┄┄┄┄┄┄┄┄┃         │ │",
    " └─────────────────────────┘",
    "   │           │         │",
  })
end

T["layout"]["does not draw a diagram without participants"] = function()
  eq(
    { layout.draw({ participants = {}, items = {}, counts = { items = 0, activations = 0, blocks = 0, depth = 0 } }) },
    {
      nil,
      "the diagram is empty",
    }
  )
end

T["render()"] = MiniTest.new_set({ hooks = { pre_case = mermaid.reset } })

T["render()"]["draws a sequence diagram, and keeps it until its text changes"] = function()
  local source = "sequenceDiagram\n  Alice->>Bob: Hi"
  local diagram = assert(mermaid.render(source))
  eq(diagram.lines, {
    "┌───────┐  ┌─────┐",
    "│ Alice │  │ Bob │",
    "└───┬───┘  └──┬──┘",
    "    │         │",
    "    │   Hi    │",
    "    │────────►│",
    "    │         │",
  })
  eq({ diagram.width, diagram.height }, { 18, 7 })
  eq(rawequal(mermaid.render(source), diagram), true)
  eq(mermaid.stats(), { hits = 1, misses = 1 })
  mermaid.render(source .. "!")
  eq(mermaid.stats(), { hits = 1, misses = 2 })
end

T["render()"]["gives the reason a sequence diagram is not drawn"] = function()
  eq({ mermaid.render("sequenceDiagram\n  box Aqua\n  A->>B: Hi\n  end") }, {
    nil,
    "line 2: participant boxes are not supported yet",
  })
  eq({ mermaid.render("%% first\nsequenceDiagram\n  A->>B") }, { nil, 'line 3: cannot parse "A->>B"' })
  eq({ mermaid.render("sequenceDiagram") }, { nil, "the diagram is empty" })
end

T["render()"]["lists sequence diagrams among the types it draws"] = function()
  eq(mermaid.TYPES[2].name, "sequence")
  eq(mermaid.TYPES[2].keywords, { "sequenceDiagram" })
end

T["render()"]["knows a sequence diagram by a header indented with no-break spaces"] = function()
  local nbsp = "\194\160"
  local plain = assert(mermaid.render("sequenceDiagram\nA->>B: x")).lines
  eq(assert(mermaid.render(nbsp .. " " .. nbsp .. "sequenceDiagram" .. nbsp .. "\nA->>B: x")).lines, plain)
  -- Before the header, a line of them is a blank one, and a `%%` line after them a comment.
  local source = { nbsp .. nbsp, nbsp .. "%% a comment", " " .. nbsp .. "sequenceDiagram", "A->>B: x" }
  eq(assert(mermaid.render(table.concat(source, "\n"))).lines, plain)
end

-- The source of a diagram of `participants` participants and `messages` messages, each from a
-- participant to the one `span` columns on.
local function large(participants, messages, span)
  local lines = { "sequenceDiagram" }
  for index = 1, participants do
    lines[#lines + 1] = "participant P" .. index
  end
  for index = 1, messages do
    local from = (index - 1) % participants + 1
    local to = (from + span - 1) % participants + 1
    lines[#lines + 1] = ("P%d->>P%d: Message %d"):format(from, to, index)
  end
  return table.concat(lines, "\n")
end

T["render()"]["does not draw a diagram of too many participants, messages or notes"] = function()
  eq({ mermaid.render(large(mermaid.MAX_PARTICIPANTS + 1, 1, 1)) }, {
    nil,
    "too large to draw (31 participants, 1 messages and notes)",
  })
  local source = large(2, mermaid.MAX_SEQUENCE_ITEMS, 1)
  eq(mermaid.render(source) ~= nil, true)
  eq({ mermaid.render(source .. "\nNote over P1: One more") }, {
    nil,
    "too large to draw (2 participants, 201 messages and notes)",
  })
end

T["render()"]["does not draw a diagram of too many blocks, or of blocks nested too deep"] = function()
  local lines = { "sequenceDiagram" }
  for _ = 1, mermaid.MAX_BLOCKS + 1 do
    vim.list_extend(lines, { "opt", "A->>B: x", "end" })
  end
  eq({ mermaid.render(table.concat(lines, "\n")) }, { nil, "too large to draw (51 blocks)" })
  local function nested(depth)
    return "sequenceDiagram\n" .. ("loop\n"):rep(depth) .. "A->>B: x\n" .. ("end\n"):rep(depth)
  end
  eq(mermaid.render(nested(mermaid.MAX_BLOCK_DEPTH)) ~= nil, true)
  eq({ mermaid.render(nested(mermaid.MAX_BLOCK_DEPTH + 1)) }, { nil, "too large to draw (blocks nested 9 deep)" })
end

-- Render `source` and give what render() returns, or fail when it took longer than a second.
local function render_in_time(source)
  local start = vim.uv.hrtime()
  local diagram, err = mermaid.render(source)
  local elapsed = (vim.uv.hrtime() - start) / 1e6
  if elapsed > 1000 then
    error(("rendering took %.0f ms"):format(elapsed), 0)
  end
  return diagram, err
end

T["render()"]["does not draw a diagram of too many rows"] = function()
  -- The parts of a block, the lines of a text and the activations are counted by no other limit.
  local parts = "sequenceDiagram\nalt\nA->>B: x\n" .. ("else\n"):rep(5000) .. "end"
  eq({ render_in_time(parts) }, { nil, "too large to draw (10010 rows)" })
  local text = "sequenceDiagram\nA->>B: x" .. ("<br>x"):rep(5000)
  eq({ render_in_time(text) }, { nil, "too large to draw (5007 rows)" })
  local messages = "sequenceDiagram" .. ("\nA->>B: x" .. ("<br>x"):rep(500)):rep(mermaid.MAX_SEQUENCE_ITEMS)
  eq({ render_in_time(messages) }, { nil, "too large to draw (100405 rows)" })
  local notes = "sequenceDiagram\nNote over A: x" .. ("<br>x"):rep(5000)
  eq({ render_in_time(notes) }, { nil, "too large to draw (5009 rows)" })
  local labels = "sequenceDiagram\nparticipant A as x" .. ("<br>x"):rep(5000)
  eq({ render_in_time(labels) }, { nil, "too large to draw (5005 rows)" })
  local activations = "sequenceDiagram" .. ("\nactivate A"):rep(100000)
  eq({ render_in_time(activations) }, { nil, "too large to draw (100000 activations)" })
end

T["render()"]["does not draw a diagram of too many columns"] = function()
  -- A message between two participants: their boxes, and three cells more than its text.
  local function wide(columns)
    return "sequenceDiagram\nA->>B: " .. ("x"):rep(columns - 8)
  end
  local limit = mermaid.MAX_SEQUENCE_COLUMNS
  eq(assert(render_in_time(wide(limit))).width, limit)
  eq({ render_in_time(wide(limit + 1)) }, { nil, ("too large to draw (%d columns)"):format(limit + 1) })
  eq({ render_in_time(wide(60008)) }, { nil, "too large to draw (60008 columns)" })
  -- The text of a participant, of a note, of a message to itself and of a block.
  local label = ("x"):rep(2000)
  local sources = {
    ("sequenceDiagram\nparticipant A as %s\nparticipant B as %s"):format(label, label),
    "sequenceDiagram\nNote left of A: " .. label,
    "sequenceDiagram\nNote right of A: " .. label,
    "sequenceDiagram\nNote over A: " .. label,
    "sequenceDiagram\nA->>A: " .. label,
    "sequenceDiagram\nloop " .. label .. "\nA->>B: x\nend",
    "sequenceDiagram\nalt\nA->>B: x\nelse " .. label .. "\nend",
  }
  for _, source in ipairs(sources) do
    local diagram, err = render_in_time(source)
    eq({ source:sub(1, 40), diagram, (err or ""):match("^too large to draw %(%d+ columns%)$") ~= nil }, {
      source:sub(1, 40),
      nil,
      true,
    })
  end
  -- As many rows as are drawn, each as wide as a diagram may be.
  local rows = { "sequenceDiagram\nA->>B: " .. ("x"):rep(60000) }
  for _ = 2, mermaid.MAX_SEQUENCE_ITEMS do
    rows[#rows + 1] = "A->>B: x" .. ("<br>x"):rep(2)
  end
  eq({ render_in_time(table.concat(rows, "\n")) }, { nil, "too large to draw (60008 columns)" })
end

-- Parse `lines`, or fail when it took longer than a second.
local function parse_in_time(lines)
  local start = vim.uv.hrtime()
  local model, err = sequence.parse(lines)
  local elapsed = (vim.uv.hrtime() - start) / 1e6
  if elapsed > 1000 then
    error(("parsing took %.0f ms"):format(elapsed), 0)
  end
  return model, err
end

T["render()"]["reads a line of many no-break spaces or entity codes without a long pause"] = function()
  local nbsp = "\194\160"
  local indented = nbsp:rep(60000) .. "A->>B: x" .. nbsp:rep(60000)
  eq(assert(parse_in_time({ "sequenceDiagram", indented })).items, { message("A", "B", { "x" }) })
  eq(assert(render_in_time("sequenceDiagram\n" .. indented)).lines, draw("sequenceDiagram\nA->>B: x"))
  -- The `;` of an entity code ends no statement: each is looked at once.
  local codes = "A->>B: " .. ("#59;"):rep(20000)
  eq(assert(parse_in_time({ "sequenceDiagram", codes })).items, { message("A", "B", { (";"):rep(20000) }) })
  eq({ render_in_time("sequenceDiagram\n" .. codes) }, { nil, "too large to draw (20008 columns)" })
  -- Nor do the statements of a line: each is copied once.
  local statements = assert(parse_in_time({ "sequenceDiagram", ("activate A;deactivate A;"):rep(400) }))
  eq(statements.counts.activations, 800)
end

T["render()"]["counts at least the rows a diagram is drawn on"] = function()
  local sources = {
    "sequenceDiagram\nA->>B: x",
    "sequenceDiagram\nparticipant A as one<br>two\nA->>A: x<br>y\nA->>B:\nNote over A,B: a<br>b",
    "sequenceDiagram\nA->>B: x\nalt one\nA->>B: x\nelse two\nelse three\nNote left of A: n\nend\nB->>A: y",
    "sequenceDiagram\nloop\nopt\nA->>B: x\nend\nend\npar\nand\nend",
  }
  for _, source in ipairs(sources) do
    -- With a message more, of as many lines as make the drawing `rows` high.
    local function filled(rows)
      local lines = rows - assert(mermaid.render(source)).height - 1
      return mermaid.render(source .. "\nA->>B: " .. ("x<br>"):rep(lines - 1) .. "x")
    end
    local limit = mermaid.MAX_SEQUENCE_ROWS
    eq({ source, assert(filled(limit - 10)).height }, { source, limit - 10 })
    for rows = limit - 9, limit do
      local diagram = filled(rows)
      eq({ source, rows, diagram and diagram.height or rows }, { source, rows, rows })
    end
    eq({ source, (filled(limit + 1)) }, { source, nil })
  end
end

T["render()"]["draws the largest diagrams it accepts without a long pause"] = function()
  -- A message for every row over all the columns, in the deepest blocks, with notes over all
  -- the lifelines: a few tens of milliseconds each on a developer's machine, and a third of a
  -- second for the widest one, full of text. The bound leaves
  -- room for a slow CI runner, and still fails for a layout that takes seconds.
  local blocks = { "sequenceDiagram" }
  for index = 1, mermaid.MAX_PARTICIPANTS do
    blocks[#blocks + 1] = ("participant P%d as Participant %d"):format(index, index)
  end
  local open = 0
  for index = 1, mermaid.MAX_BLOCKS do
    if open == mermaid.MAX_BLOCK_DEPTH then
      vim.list_extend(blocks, vim.split(("end "):rep(open), " ", { trimempty = true }))
      open = 0
    end
    local own = index % mermaid.MAX_PARTICIPANTS + 1
    vim.list_extend(blocks, {
      "alt Case " .. index,
      ("P1->>+P%d: Over every lifeline"):format(mermaid.MAX_PARTICIPANTS),
      "else",
      ("Note over P1,P%d: Over every lifeline"):format(mermaid.MAX_PARTICIPANTS),
      ("P%d-->>-P1: Back"):format(mermaid.MAX_PARTICIPANTS),
      ("P%d->>P%d: To itself"):format(own, own),
    })
    open = open + 1
  end
  vim.list_extend(blocks, vim.split(("end "):rep(open), " ", { trimempty = true }))
  -- As many rows as are drawn, of messages over all the columns, each with its participants active.
  local rows = { large(mermaid.MAX_PARTICIPANTS, 0, 1) }
  local count = mermaid.MAX_SEQUENCE_ITEMS
  -- The rows of the boxes, of the blank ones around the messages, and of a line for each message.
  local lines = mermaid.MAX_SEQUENCE_ROWS - 5 - count
  for index = 1, count do
    local text = ("Line<br>"):rep(math.floor(lines / count) + (index <= lines % count and 1 or 0) - 1)
    rows[#rows + 1] = ("P1->>+P%d: %sLine"):format(mermaid.MAX_PARTICIPANTS, text)
  end
  -- The same rows, as wide as a diagram may be: a text over all the columns on each.
  local columns = mermaid.MAX_SEQUENCE_COLUMNS
  local wide = { "sequenceDiagram" }
  -- A note over two participants is four cells wider than its text; ten rows and a blank one each.
  local note = ("x"):rep(columns - 4)
  for _ = 1, math.floor((mermaid.MAX_SEQUENCE_ROWS - 5) / 11) do
    wide[#wide + 1] = "Note over A,B: " .. (note .. "<br>"):rep(7) .. note
  end
  local cases = {
    table.concat(rows, "\n"),
    table.concat(wide, "\n"),
    large(mermaid.MAX_PARTICIPANTS, mermaid.MAX_SEQUENCE_ITEMS, 1),
    large(mermaid.MAX_PARTICIPANTS, mermaid.MAX_SEQUENCE_ITEMS, mermaid.MAX_PARTICIPANTS - 1),
    table.concat(blocks, "\n"),
  }
  for index, source in ipairs(cases) do
    local start = vim.uv.hrtime()
    local diagram, err = mermaid.render(source)
    local elapsed = (vim.uv.hrtime() - start) / 1e6
    assert(diagram, err)
    eq(#diagram.lines, diagram.height)
    eq({ index, diagram.height }, { index, index == 1 and mermaid.MAX_SEQUENCE_ROWS or diagram.height })
    eq({ index, diagram.width }, { index, index == 2 and columns or diagram.width })
    eq({ index, diagram.width <= columns, diagram.height <= mermaid.MAX_SEQUENCE_ROWS }, { index, true, true })
    if elapsed > 1000 then
      error(("drawing the large diagram %d took %.0f ms"):format(index, elapsed), 0)
    end
  end
end

return T
