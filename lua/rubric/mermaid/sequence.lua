---@brief The parser of Mermaid sequence diagrams: the lines of a `sequenceDiagram` in, a
--- rubric.mermaid.Sequence out: the participants in the order of their columns, and the items
--- (messages, notes, activations and blocks) in the order of the source. It reads the part of
--- the syntax rubric draws: `participant` and `actor` with `as` aliases, participants named by
--- a message, a note or an activation only, the arrows `->>`, `-->>`, `->`, `-->`, `-x`, `--x`,
--- `-)` and `--)`, messages of a participant to itself, `activate` and `deactivate` with the
--- `+` and `-` of a message, notes (`Note left of`, `right of`, `over` one or two
--- participants), the blocks `loop`, `alt` with `else`, `opt`, `par` with `and`, `critical`
--- with `option` and `break`, nested or not, `autonumber`, `;` between statements, `%%`
--- comment lines and `#` comments to the end of a line. Keywords are read in any case, as in
--- Mermaid. `link`, `links`, `properties` and `details` draw nothing but the participant they
--- name; `accTitle` and `accDescr` draw nothing and are left out. Anything else is an error
--- that names the line and the construct, never a guess: a diagram rubric cannot draw right is
--- left as its source. Errors are returned, not thrown.
---
--- `autonumber` is applied here: the number of a message is the start of its text. As in
--- Mermaid, every message counts, also the ones before `autonumber` and after `autonumber off`.

-- Interpreted on macOS arm64, not compiled by LuaJIT: see lua/rubric/mermaid/layout.lua.
if jit and jit.os == "OSX" and jit.arch == "arm64" then
  jit.off(true, true)
end

local Text = require("rubric.mermaid.text")

local clip, label_lines = Text.clip, Text.label_lines

local M = {}

---The word a sequence diagram starts with.
M.KEYWORD = "sequenceDiagram"

---How the line of a message is drawn.
---@alias rubric.mermaid.sequence.Style "normal"|"dotted"

---What the end of a message has: a filled arrowhead, nothing, a cross or an open arrowhead.
---@alias rubric.mermaid.sequence.Head "arrow"|"none"|"cross"|"open"

---@alias rubric.mermaid.sequence.BlockType "loop"|"alt"|"opt"|"par"|"critical"|"break"

---A participant: a column of the diagram.
---@class rubric.mermaid.sequence.Participant
---@field id string the name the statements use
---@field label string[] the lines of its text: its alias, or its id
---@field actor boolean declared with `actor`

---A message from a participant to another one, or to itself.
---@class rubric.mermaid.sequence.Message
---@field kind "message"
---@field from string the id of the sender
---@field to string the id of the receiver
---@field text string[] the lines of its text, none for a message without text
---@field style rubric.mermaid.sequence.Style
---@field head rubric.mermaid.sequence.Head
---@field activate boolean the receiver is activated by it (`->>+`)
---@field deactivate boolean the sender is deactivated by it (`->>-`)

---A note beside a participant, or over one or two.
---@class rubric.mermaid.sequence.Note
---@field kind "note"
---@field place "left"|"right"|"over"
---@field actors string[] the id of its participant, or of the two it spans
---@field text string[] the lines of its text

---The start or the end of an activation of a participant.
---@class rubric.mermaid.sequence.Activation
---@field kind "activate"|"deactivate"
---@field actor string the id of the participant

---A part of a block: the block's own, or the one an `else`, `and` or `option` starts.
---@class rubric.mermaid.sequence.Section
---@field label string its text, "" when it has none
---@field items rubric.mermaid.sequence.Item[]

---A block: a frame around its items.
---@class rubric.mermaid.sequence.Block
---@field kind "block"
---@field type rubric.mermaid.sequence.BlockType
---@field sections rubric.mermaid.sequence.Section[] one at least

---@alias rubric.mermaid.sequence.Item
---| rubric.mermaid.sequence.Message
---| rubric.mermaid.sequence.Note
---| rubric.mermaid.sequence.Activation
---| rubric.mermaid.sequence.Block

---The size of a diagram, for the limits of what is drawn.
---@class rubric.mermaid.sequence.Counts
---@field items integer its messages and notes
---@field activations integer its `activate` and `deactivate` statements
---@field blocks integer
---@field depth integer how deep its blocks are nested: 1 for a block in no other

---A sequence diagram.
---@class rubric.mermaid.Sequence
---@field participants rubric.mermaid.sequence.Participant[] in the order of their columns
---@field items rubric.mermaid.sequence.Item[] in the order of the source
---@field counts rubric.mermaid.sequence.Counts

---A block whose `end` is not read yet.
---@class rubric.mermaid.sequence.Open
---@field block rubric.mermaid.sequence.Block
---@field lnum integer the line of its statement

---What the parser keeps while it reads.
---@class rubric.mermaid.sequence.State
---@field sequence rubric.mermaid.Sequence
---@field by_id table<string, rubric.mermaid.sequence.Participant>
---@field items rubric.mermaid.sequence.Item[] where the next item goes: the diagram's, or a section's
---@field open rubric.mermaid.sequence.Open[] the blocks being read, the innermost last
---@field active table<string, integer> how many activations of a participant are not ended
---@field number integer the number of the next message
---@field step integer what the number grows by
---@field numbering boolean whether messages show their number
---@field lnum integer the line being read
---@field statement string the statement being read

---Reads the rest of a statement, after its keyword, into the state.
---@alias rubric.mermaid.sequence.Handler fun(state: rubric.mermaid.sequence.State, rest: string): boolean|nil, string|nil

---The arrows of a message, the longer of two that start alike first.
---@type { [1]: string, [2]: rubric.mermaid.sequence.Style, [3]: rubric.mermaid.sequence.Head }[]
local ARROWS = {
  { "-->>", "dotted", "arrow" },
  { "->>", "normal", "arrow" },
  { "--x", "dotted", "cross" },
  { "-x", "normal", "cross" },
  { "--)", "dotted", "open" },
  { "-)", "normal", "open" },
  { "-->", "dotted", "none" },
  { "->", "normal", "none" },
}

---The keywords that start another part of a block, and the block each belongs to.
---@type table<string, rubric.mermaid.sequence.BlockType>
local DIVIDERS = { ["else"] = "alt", ["and"] = "par", option = "critical" }

---Statements rubric does not draw, and what to call them in an error.
---@type table<string, string>
local UNSUPPORTED = {
  box = "participant boxes are",
  rect = "background highlights (`rect`) are",
  create = "created participants are",
  destroy = "destroyed participants are",
  title = "titles are",
  par_over = "`par_over` blocks are",
}

---Statements that draw nothing in the diagram: the texts for screen readers.
---@type table<string, boolean>
local IGNORED = { acctitle = true, accdescr = true }

---Statements that draw nothing but the participant they name: the links and the properties of
---its menu.
---@type table<string, boolean>
local MENUS = { link = true, links = true, properties = true, details = true }

---@param state rubric.mermaid.sequence.State
---@param message string
---@return nil
---@return string
local function fail(state, message)
  return nil, ("line %d: %s"):format(state.lnum, message)
end

---@param state rubric.mermaid.sequence.State
---@param what string the construct, with its verb: "titles are"
---@return nil
---@return string
local function unsupported(state, what)
  return fail(state, what .. " not supported yet")
end

---The error for a statement that is no sequence diagram syntax rubric knows.
---@param state rubric.mermaid.sequence.State
---@return nil
---@return string
local function cannot_parse(state)
  return fail(state, ('cannot parse "%s"'):format(clip(state.statement)))
end

---A no-break space (U+00A0) in UTF-8: white space to Mermaid, but not to Lua's `%s`.
local NBSP = "\194\160"

---`text` without the white space around it, no-break spaces included: an editor or a paste may
---indent a line with them, and a name with one left on it would be another participant.
---@param text string
---@return string
local function trim(text)
  text = vim.trim(text)
  while true do
    if text:sub(1, #NBSP) == NBSP then
      text = vim.trim(text:sub(#NBSP + 1))
    elseif text:sub(-#NBSP) == NBSP then
      text = vim.trim(text:sub(1, -#NBSP - 1))
    else
      return text
    end
  end
end

---`line` without its comment: a `#` that starts no entity code (`#59;`, `#quot;`) and what
---follows it, as in Mermaid, whatever the statement.
---@param line string
---@return string
local function without_comment(line)
  local pos = 1
  while true do
    local hash = line:find("#", pos, true)
    if not hash then
      return line
    end
    local _, last = line:find("^#%w+;", hash)
    if not last then
      return line:sub(1, hash - 1)
    end
    pos = last + 1
  end
end

---`statement` with the no-break spaces before its `:` as spaces: they stand between its words
---there, as white space does. Its text, after the `:`, keeps them.
---@param statement string
---@return string
local function spaced(statement)
  local colon = statement:find(":", 1, true) or #statement + 1
  return (statement:sub(1, colon - 1):gsub(NBSP, " ")) .. statement:sub(colon)
end

---The statements of a line: its parts between `;`. The `;` that ends an entity code (`#59;`)
---is part of its statement.
---@param line string trimmed
---@return string[] statements trimmed, none of them empty
local function split_statements(line)
  local statements = {}
  local from, pos = 1, 1
  while from <= #line do
    local semicolon = line:find(";", pos, true)
    if semicolon and line:sub(from, semicolon):match("#%w+;$") then
      pos = semicolon + 1
    else
      local statement = trim(line:sub(from, (semicolon or #line + 1) - 1))
      if statement ~= "" then
        statements[#statements + 1] = statement
      end
      from = (semicolon or #line) + 1
      pos = from
    end
  end
  return statements
end

---Whether `id` can name a participant: not empty, and without the characters of arrows, of
---the `+` and `-` of an activation, of lists and of participant types (`A@{ … }`).
---@param id string
---@return boolean
local function is_id(id)
  return id ~= "" and not id:find("[%+<>:,;{}]") and not id:find("^%-") and not id:find("%-$")
end

---The participant `id`, added as the last one when no statement named it before.
---@param state rubric.mermaid.sequence.State
---@param id string
---@return rubric.mermaid.sequence.Participant
local function participant(state, id)
  local found = state.by_id[id]
  if not found then
    found = { id = id, label = label_lines(id) or { id }, actor = false }
    state.by_id[id] = found
    table.insert(state.sequence.participants, found)
  end
  return found
end

---The text after the `:` of a message or a note, without the `wrap:` or `nowrap:` that tells
---Mermaid how to break it. Mermaid reads the two in lower case only: `Wrap: on` is text.
---@param raw string
---@return string[]|nil lines nil when there is no text
local function text_lines(raw)
  local text = vim.trim(raw)
  return label_lines(text:match("^nowrap:(.*)$") or text:match("^wrap:(.*)$") or text)
end

---Read a `participant` or an `actor` statement: `participant A`, `participant A as Alice`. A
---participant named before keeps its column; an alias gives it its text and its kind.
---@param actor boolean
---@return rubric.mermaid.sequence.Handler
local function declaration(actor)
  return function(state, rest)
    local id, alias = rest:match("^(.-)%s+[aA][sS]%s+(.+)$")
    id = trim(id or rest)
    if not is_id(id) then
      return cannot_parse(state)
    end
    local known = state.by_id[id] ~= nil
    local declared = participant(state, id)
    if alias then
      declared.label = label_lines(alias) or { id }
      declared.actor = actor
    elseif not known then
      declared.actor = actor
    end
    return true
  end
end

---Start an activation of the participant `id`.
---@param state rubric.mermaid.sequence.State
---@param id string
local function activate(state, id)
  state.active[id] = (state.active[id] or 0) + 1
end

---End an activation of the participant `id`, which must have one.
---@param state rubric.mermaid.sequence.State
---@param id string
---@return boolean|nil ok
---@return string|nil err
local function deactivate(state, id)
  local active = state.active[id] or 0
  if active == 0 then
    return fail(state, ('"%s" is not active'):format(clip(id)))
  end
  state.active[id] = active - 1
  return true
end

---Read an `activate` or a `deactivate` statement.
---@param kind "activate"|"deactivate"
---@return rubric.mermaid.sequence.Handler
local function activation(kind)
  return function(state, rest)
    if not is_id(rest) then
      return cannot_parse(state)
    end
    participant(state, rest)
    if kind == "activate" then
      activate(state, rest)
    else
      local ok, err = deactivate(state, rest)
      if not ok then
        return nil, err
      end
    end
    local counts = state.sequence.counts
    counts.activations = counts.activations + 1
    table.insert(state.items, { kind = kind, actor = rest })
    return true
  end
end

---Where a note goes, by the words after `Note`, in any case; each pattern gives the position
---after them.
---@type { [1]: string, [2]: "left"|"right"|"over" }[]
local PLACES = {
  { "^[lL][eE][fF][tT]%s+[oO][fF]%s+()", "left" },
  { "^[rR][iI][gG][hH][tT]%s+[oO][fF]%s+()", "right" },
  { "^[oO][vV][eE][rR]%s+()", "over" },
}

---Read a note: `Note left of A: text`, `Note right of A: text`, `Note over A: text`,
---`Note over A,B: text`.
---@type rubric.mermaid.sequence.Handler
local function note(state, rest)
  for _, place in ipairs(PLACES) do
    local after = rest:match(place[1])
    if after then
      local names, raw = rest:sub(after):match("^([^:]*):(.*)$")
      if not names then
        return cannot_parse(state)
      end
      local actors = vim.split(names, ",", { plain = true, trimempty = false })
      if #actors > (place[2] == "over" and 2 or 1) then
        return cannot_parse(state)
      end
      for index, id in ipairs(actors) do
        actors[index] = trim(id)
        if not is_id(actors[index]) then
          return cannot_parse(state)
        end
        participant(state, actors[index])
      end
      if actors[2] == actors[1] then
        actors[2] = nil
      end
      local counts = state.sequence.counts
      counts.items = counts.items + 1
      table.insert(state.items, { kind = "note", place = place[2], actors = actors, text = text_lines(raw) or { "" } })
      return true
    end
  end
  return cannot_parse(state)
end

---The text of a block or of a part of one, on one line.
---@param rest string
---@return string
local function block_label(rest)
  local lines = label_lines(rest)
  return lines and table.concat(lines, " ") or ""
end

---Read the statement that opens a block of `type`: `loop Every minute`.
---@param type rubric.mermaid.sequence.BlockType
---@return rubric.mermaid.sequence.Handler
local function open_block(type)
  return function(state, rest)
    ---@type rubric.mermaid.sequence.Block
    local block = { kind = "block", type = type, sections = { { label = block_label(rest), items = {} } } }
    table.insert(state.items, block)
    table.insert(state.open, { block = block, lnum = state.lnum })
    state.items = block.sections[1].items
    local counts = state.sequence.counts
    counts.blocks = counts.blocks + 1
    counts.depth = math.max(counts.depth, #state.open)
    return true
  end
end

---Read the statement that starts another part of a block: `else`, `and` or `option`, each in
---its own kind of block only.
---@param word string
---@return rubric.mermaid.sequence.Handler
local function divider(word)
  return function(state, rest)
    local open = state.open[#state.open]
    if not open or open.block.type ~= DIVIDERS[word] then
      return fail(state, ("`%s` without `%s`"):format(word, DIVIDERS[word]))
    end
    local section = { label = block_label(rest), items = {} }
    table.insert(open.block.sections, section)
    state.items = section.items
    return true
  end
end

---Read `end`: close the innermost block.
---@type rubric.mermaid.sequence.Handler
local function close_block(state, rest)
  if rest ~= "" then
    return cannot_parse(state)
  end
  if not table.remove(state.open) then
    return fail(state, "`end` without a block")
  end
  local outer = state.open[#state.open]
  if outer then
    local sections = outer.block.sections
    state.items = sections[#sections].items
  else
    state.items = state.sequence.items
  end
  return true
end

---Read `autonumber`, `autonumber <start>`, `autonumber <start> <step>` or `autonumber off`. As
---in Mermaid, a start without a step counts by 1 again, and a start or a step of 0 leaves the
---number or the step as it is.
---@type rubric.mermaid.sequence.Handler
local function autonumber(state, rest)
  if rest:lower() == "off" then
    state.numbering = false
    return true
  end
  local start, step = rest:match("^(%d+)%s+(%d+)$")
  start = start or rest:match("^%d+$")
  if rest ~= "" and not start then
    return cannot_parse(state)
  end
  local first, by = tonumber(start), tonumber(step or start and 1)
  state.number = first and first > 0 and first or state.number
  state.step = by and by > 0 and by or state.step
  state.numbering = true
  return true
end

---Read a `link`, `links`, `properties` or `details` statement: `link A: Docs @ https://…`.
---Nothing of it is drawn, but the participant it names is one of the diagram, as in Mermaid.
---@type rubric.mermaid.sequence.Handler
local function menu(state, rest)
  local id = rest:match("^([^:]*):")
  id = id and trim(id)
  if not id or not is_id(id) then
    return cannot_parse(state)
  end
  participant(state, id)
  return true
end

---What reads the rest of a statement, by the keyword it starts with, in lower case.
---@type table<string, rubric.mermaid.sequence.Handler>
local HANDLERS = {
  participant = declaration(false),
  actor = declaration(true),
  activate = activation("activate"),
  deactivate = activation("deactivate"),
  note = note,
  loop = open_block("loop"),
  alt = open_block("alt"),
  opt = open_block("opt"),
  par = open_block("par"),
  critical = open_block("critical"),
  ["break"] = open_block("break"),
  ["else"] = divider("else"),
  ["and"] = divider("and"),
  option = divider("option"),
  ["end"] = close_block,
  autonumber = autonumber,
}

---The arrow of a message in `head`, the part of a statement before its `:`: the first one from
---the left. A `-` that starts no arrow is part of a name (`web-app->>db`).
---@param head string
---@return integer|nil first the position of the arrow
---@return { [1]: string, [2]: rubric.mermaid.sequence.Style, [3]: rubric.mermaid.sequence.Head }|nil arrow
local function find_arrow(head)
  local pos = 1
  while true do
    local dash = head:find("-", pos, true)
    if not dash then
      return nil
    end
    for _, arrow in ipairs(ARROWS) do
      if head:sub(dash, dash + #arrow[1] - 1) == arrow[1] then
        return dash, arrow
      end
    end
    pos = dash + 1
  end
end

---Give a message its number, when messages are numbered, and count it.
---@param state rubric.mermaid.sequence.State
---@param text string[]
local function number_message(state, text)
  if state.numbering then
    text[1] = text[1] and ("%d. %s"):format(state.number, text[1]) or ("%d."):format(state.number)
  end
  state.number = state.number + state.step
end

---Read a message: `A->>B: text`, with `+` or `-` after the arrow to activate the receiver or
---deactivate the sender.
---@param state rubric.mermaid.sequence.State
---@return boolean|nil ok
---@return string|nil err
local function message(state)
  local head, raw = state.statement:match("^([^:]*):(.*)$")
  if not head then
    return cannot_parse(state)
  end
  if head:find("<<%-%-?>>") then
    return unsupported(state, "bidirectional arrows are")
  end
  local first, arrow = find_arrow(head)
  if not first or not arrow then
    return cannot_parse(state)
  end
  local from = trim(head:sub(1, first - 1))
  local sign, to = head:sub(first + #arrow[1]):match("^%s*([%+%-]?)(.*)$")
  to = trim(to)
  if from:find("%(%)$") or to:find("^%(%)") then
    return unsupported(state, "central connections are")
  end
  -- Mermaid ends a name where an arrow starts: with a second arrow, this is no message.
  if not is_id(from) or not is_id(to) or find_arrow(to) then
    return cannot_parse(state)
  end
  participant(state, from)
  participant(state, to)
  if sign == "+" then
    activate(state, to)
  elseif sign == "-" then
    local ok, err = deactivate(state, from)
    if not ok then
      return nil, err
    end
  end
  local text = text_lines(raw) or {}
  number_message(state, text)
  local counts = state.sequence.counts
  counts.items = counts.items + 1
  table.insert(state.items, {
    kind = "message",
    from = from,
    to = to,
    text = text,
    style = arrow[2],
    head = arrow[3],
    activate = sign == "+",
    deactivate = sign == "-",
  })
  return true
end

---Read the statement of the state: by its keyword, or as a message. A keyword is a word with a
---space, a `:` or the end of the statement after it: `loop->>A: x` is a message of `loop`.
---@param state rubric.mermaid.sequence.State
---@return boolean|nil ok
---@return string|nil err
local function read_statement(state)
  local statement = state.statement
  local word, after = statement:match("^([A-Za-z_]+)()")
  local following = word and statement:sub(after, after)
  if word and (following == "" or following:match("[%s:{]")) then
    local keyword = word:lower()
    if keyword == "accdescr" and statement:match("^%s*{", after) then
      return unsupported(state, "descriptions of several lines are")
    end
    -- With an arrow before its `:`, the statement is a message of a participant of that name.
    if IGNORED[keyword] and not find_arrow(statement:match("^[^:]*")) then
      return true
    end
    -- So is one with an arrow right after the word: a name further on may hold one (`linux-x86`).
    local rest = trim(statement:sub(after))
    if MENUS[keyword] and find_arrow(rest) ~= 1 then
      return menu(state, rest)
    end
    if UNSUPPORTED[keyword] then
      return unsupported(state, UNSUPPORTED[keyword])
    end
    if HANDLERS[keyword] and following ~= ":" and following ~= "{" then
      return HANDLERS[keyword](state, rest)
    end
  end
  return message(state)
end

---Read the header, the first statement of a diagram: its keyword.
---@param state rubric.mermaid.sequence.State
---@return boolean|nil ok
---@return string|nil err
local function read_header(state)
  local word = state.statement:match("^%S+")
  if word == "---" then
    return unsupported(state, "front matter is")
  end
  if word ~= M.KEYWORD then
    return nil, ('"%s" is not supported'):format(clip(word))
  end
  if state.statement ~= M.KEYWORD then
    return cannot_parse(state)
  end
  return true
end

---@return rubric.mermaid.sequence.State
local function new_state()
  ---@type rubric.mermaid.Sequence
  local sequence = { participants = {}, items = {}, counts = { items = 0, activations = 0, blocks = 0, depth = 0 } }
  return {
    sequence = sequence,
    by_id = {},
    items = sequence.items,
    open = {},
    active = {},
    number = 1,
    step = 1,
    numbering = false,
    lnum = 0,
    statement = "",
  }
end

---Parse a sequence diagram.
---@param lines string[] the lines of the diagram, without the fences of its code block
---@return rubric.mermaid.Sequence|nil sequence
---@return string|nil err a short reason, with the line it is about when there is one
function M.parse(lines)
  local state = new_state()
  local header = false
  for lnum, line in ipairs(lines) do
    local text = trim(line)
    -- Only a whole line is a `%%` comment in Mermaid.
    if text ~= "" and not vim.startswith(text, "%%") then
      state.lnum = lnum
      for _, statement in ipairs(split_statements(without_comment(text))) do
        state.statement = header and spaced(statement) or statement
        local ok, err
        if header then
          ok, err = read_statement(state)
        else
          ok, err = read_header(state)
          header = true
        end
        if not ok then
          return nil, err
        end
      end
    end
  end
  if #state.open > 0 then
    return nil, ("line %d: a block is not closed"):format(state.open[#state.open].lnum)
  end
  if #state.sequence.participants == 0 then
    return nil, "the diagram is empty"
  end
  return state.sequence
end

return M
