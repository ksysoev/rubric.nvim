---@brief The parser of Mermaid flowcharts: the lines of a `flowchart` or `graph` diagram in, a
--- rubric.mermaid.Graph out. It reads the part of the syntax rubric draws: the header with its
--- direction, nodes of the classic shapes (`A`, `A[Text]`, `A(Text)`, `A{Text}`, …) with quoted
--- text and entity codes, links of each kind (`-->`, `---`, `-.->`, `==>`, longer ones, with
--- arrowheads, circles or crosses on one end or both, and labels), chains of them, `&` between nodes,
--- subgraphs (`subgraph` … `end`, nested, with links to and from them), `;` and `%%` comment lines.
--- Styles, classes and click actions are read and left out: rubric does not apply them. Anything
--- else is an error that names the line and the construct, never a guess: a diagram rubric cannot
--- draw right is left as its source. Errors are returned, not thrown.
---
--- A node is a member of the first subgraph to end that names it in its body, as in Mermaid: a
--- subgraph nested in another ends first, so a node both name is the inner one's. An id that names
--- a subgraph is that subgraph wherever it is used, also in a link written before the subgraph.
--- A subgraph at the top that another one's body names is nested in that one, the first to end
--- that names it, as in Mermaid: `subgraph two; one; end` puts the subgraph `one` in `two`.

-- Interpreted on macOS arm64, not compiled by LuaJIT: see lua/rubric/mermaid/layout.lua.
if jit and jit.os == "OSX" and jit.arch == "arm64" then
  jit.off(true, true)
end

local Graph = require("rubric.mermaid.graph")

local M = {}

---The words a flowchart may start with.
---@type string[]
M.KEYWORDS = { "flowchart", "graph" }

---The directions of the header, and what the graph calls them (`TD` is another name of `TB`).
---@type table<string, rubric.mermaid.Direction>
local DIRECTIONS = { TD = "TB", TB = "TB", BT = "BT", LR = "LR", RL = "RL" }

---Statements that are not nodes and links and that rubric does not read, and what to call them in
---an error.
---@type table<string, string>
local STATEMENTS = {
  direction = "direction statements are",
}

---Statements that only style the diagram or make it clickable: skipped to the `;` or the end of
---the line that ends them, as they may hold `:`, `,` and quoted text of their own.
---@type table<string, boolean>
local IGNORED = { style = true, classDef = true, class = true, linkStyle = true, click = true }

---The shapes of a node, by the brackets around its text. The longer opener of two that start
---alike comes first.
---@type { [1]: string, [2]: string, [3]: rubric.mermaid.Shape }[]
local SHAPES = {
  { "([", "])", "stadium" },
  { "[[", "]]", "subroutine" },
  { "[(", ")]", "cylinder" },
  { "((", "))", "circle" },
  { "{{", "}}", "hexagon" },
  { "[", "]", "rect" },
  { "(", ")", "round" },
  { "{", "}", "rhombus" },
}

---The openers of shapes rubric does not draw: a double circle, an ellipse, a flag, the
---parallelograms and trapezoids, and a shape object. Looked for before SHAPES, as some start like
---one of those.
---@type string[]
local OTHER_SHAPES = { "(((", "(-", ">", "[/", "[\\", "@{" }

---What the end of a link has, by the character after its line, and by the one before it.
---@type table<string, rubric.mermaid.Head>
local HEADS = { [">"] = "arrow", o = "circle", x = "cross" }
---@type table<string, rubric.mermaid.Head>
local TAILS = { ["<"] = "arrow", o = "circle", x = "cross" }

---The characters of entity codes with a name (`#quot;`).
---@type table<string, string>
local ENTITIES = { quot = '"', amp = "&", lt = "<", gt = ">", nbsp = " ", apos = "'" }

-- The bytes of a node id: letters, digits, `_`, and the bytes of any non-ASCII character.
local ID = "^([%w_\128-\255]+)()"

-- The characters unquoted text in a node's brackets may not have: Mermaid reads them as brackets.
local NODE_TEXT = '^[^%[%]%(%){}"]*()'
-- The characters unquoted text between the bars of a link may not have.
local BAR_TEXT = '^[^|"]*()'

-- The longest piece of source quoted in an error, in characters.
local QUOTE_LENGTH = 20

---The line being read, and how far it is read.
---@class rubric.mermaid.flowchart.Scanner
---@field text string the line, trimmed
---@field pos integer byte index of the next character to read
---@field lnum integer the line's number in the diagram, from 1

---A subgraph whose `end` is not read yet.
---@class rubric.mermaid.flowchart.Open
---@field subgraph rubric.mermaid.Subgraph
---@field lnum integer the line of its `subgraph` statement
---@field mentioned string[] the ids its statements name, in order, once each
---@field seen table<string, boolean>

---What the parser keeps while it reads, besides the graph.
---@class rubric.mermaid.flowchart.State
---@field graph rubric.mermaid.Graph
---@field open rubric.mermaid.flowchart.Open[] the subgraphs being read, the innermost last
---@field closed rubric.mermaid.flowchart.Open[] the subgraphs read, in the order of their `end`
---@field outlined table<string, integer> the ids given a text or a shape, with the line of the first time
---@field links table<string, integer> the line of each link between a subgraph and another end, by "from\0to"
---@field max_edges? integer the most edges the graph may have; nil for no limit

---A link as it is read, before it joins its nodes.
---@class rubric.mermaid.flowchart.Link: rubric.mermaid.EdgeOptions
---@field line rubric.mermaid.Line
---@field length integer

---@param scanner rubric.mermaid.flowchart.Scanner
---@param message string
---@return nil
---@return string
local function fail(scanner, message)
  return nil, ("line %d: %s"):format(scanner.lnum, message)
end

---@param scanner rubric.mermaid.flowchart.Scanner
---@param what string the construct, with its verb: "invisible links are"
---@return nil
---@return string
local function unsupported(scanner, what)
  return fail(scanner, what .. " not supported yet")
end

---`text`, cut to QUOTE_LENGTH characters.
---@param text string
---@return string
local function clip(text)
  if vim.fn.strchars(text) <= QUOTE_LENGTH then
    return text
  end
  return vim.fn.strcharpart(text, 0, QUOTE_LENGTH) .. "…"
end

---The error for text that is no flowchart syntax rubric knows, from the scanner's position on.
---@param scanner rubric.mermaid.flowchart.Scanner
---@return nil
---@return string
local function cannot_parse(scanner)
  return fail(scanner, ('cannot parse "%s"'):format(clip(scanner.text:sub(scanner.pos))))
end

---@param scanner rubric.mermaid.flowchart.Scanner
local function skip_spaces(scanner)
  scanner.pos = scanner.text:match("^%s*()", scanner.pos)
end

---The character of the entity code `#name;`, or nil for a name Mermaid does not know or a number
---that is no printable character: the code is then kept as it is written.
---@param name string
---@return string|nil
local function entity(name)
  if ENTITIES[name] then
    return ENTITIES[name]
  end
  local digits = name:match("^%d+$")
  local code = digits and tonumber(digits)
  if not code or code < 32 or (code >= 127 and code < 160) or code > 0x10FFFF then
    return nil
  end
  if code >= 0xD800 and code <= 0xDFFF then
    return nil
  end
  return vim.fn.nr2char(code, true)
end

---The lines of a label: split at `<br>`, each trimmed and with single spaces, and their entity
---codes (`#quot;`, `#9829;`) turned into the characters they stand for. The codes are read last,
---so `#lt;br>` is text.
---@param raw string the text between the brackets
---@return string[]|nil lines nil when the label has no text
local function label_lines(raw)
  local lines = {}
  local from = 1
  local empty = true
  while true do
    local first, last = raw:find("<[bB][rR]%s*/?>", from)
    local line = vim.trim(raw:sub(from, first and first - 1 or -1)):gsub("%s+", " ")
    empty = empty and line == ""
    lines[#lines + 1] = (line:gsub("#(%w+);", entity))
    if not first then
      break
    end
    from = last + 1
  end
  return not empty and lines or nil
end

---Read text and the `closer` after it, from the scanner's position: `"quoted"`, which may hold
---any character but `"`, or unquoted text of the characters `chars` allows.
---@param scanner rubric.mermaid.flowchart.Scanner
---@param closer string
---@param chars string a pattern that matches the allowed characters from its start and gives the position after them
---@return string|nil raw the text, without the quotes; nil when there is no such text or on an error
---@return string|nil err
local function read_text(scanner, closer, chars)
  local text, pos = scanner.text, scanner.pos
  if text:sub(pos, pos + 1) == '"`' then
    return unsupported(scanner, "markdown strings are")
  end
  local raw, stop
  if text:sub(pos, pos) == '"' then
    local quote = text:find('"', pos + 1, true)
    if quote then
      raw, stop = text:sub(pos + 1, quote - 1), quote + 1
    end
  else
    stop = text:match(chars, pos)
    raw = text:sub(pos, stop - 1)
  end
  if not raw or text:sub(stop, stop + #closer - 1) ~= closer then
    return nil
  end
  scanner.pos = stop + #closer
  return raw
end

---The shape and text of a node, as they are read.
---@class rubric.mermaid.flowchart.Outline
---@field shape rubric.mermaid.Shape
---@field label string[]

---Read the shape and text of a node at the scanner's position, if it has them.
---@param scanner rubric.mermaid.flowchart.Scanner
---@return rubric.mermaid.flowchart.Outline|false|nil outline false when the node has no brackets, nil on an error
---@return string|nil err
local function read_shape(scanner)
  local text, pos = scanner.text, scanner.pos
  for _, opener in ipairs(OTHER_SHAPES) do
    if text:sub(pos, pos + #opener - 1) == opener then
      return unsupported(scanner, "node shapes are")
    end
  end
  for _, shape in ipairs(SHAPES) do
    local opener, closer, name = shape[1], shape[2], shape[3]
    if text:sub(pos, pos + #opener - 1) == opener then
      scanner.pos = pos + #opener
      local raw, err = read_text(scanner, closer, NODE_TEXT)
      if err then
        return nil, err
      end
      if not raw then
        scanner.pos = pos
        return cannot_parse(scanner)
      end
      local label = label_lines(raw)
      if not label then
        return fail(scanner, "a node has an empty label")
      end
      return { shape = name, label = label }
    end
  end
  return false
end

---Read a node at the scanner's position and add it to the graph, and to what the innermost open
---subgraph names. A class after it (`A:::name`) is skipped. The id of a subgraph is no node: it
---is returned as it is.
---@param scanner rubric.mermaid.flowchart.Scanner
---@param state rubric.mermaid.flowchart.State
---@return string|nil id
---@return string|nil err
local function read_node(scanner, state)
  local graph = state.graph
  local text = scanner.text
  local id, stop = text:match(ID, scanner.pos)
  if not id then
    if scanner.pos > #text then
      return fail(scanner, "a link has no node after it")
    end
    return cannot_parse(scanner)
  end
  scanner.pos = stop
  local outline, err = read_shape(scanner)
  if outline == nil then
    return nil, err
  end
  local class_end = text:match("^:::[%w_]+()", scanner.pos)
  if class_end then
    -- A class name may have dashes between its words, but not the dashes of a link right after
    -- it: `A:::foo-->B`, `A:::my-class-.->B`.
    while text:match("^%-[%w_]", class_end) do
      class_end = text:match("^%-[%w_]+()", class_end)
    end
    scanner.pos = class_end
  end
  if outline then
    if graph:subgraph(id) then
      return fail(scanner, ('"%s" names a node and a subgraph'):format(clip(id)))
    end
    state.outlined[id] = state.outlined[id] or scanner.lnum
    graph:add_node(id, outline.label, outline.shape)
  elseif not graph:subgraph(id) then
    graph:add_node(id)
  end
  local open = state.open[#state.open]
  if open and not open.seen[id] then
    open.seen[id] = true
    open.mentioned[#open.mentioned + 1] = id
  end
  return id
end

---Read nodes joined by `&` (`A & B`), or a single node.
---@param scanner rubric.mermaid.flowchart.Scanner
---@param state rubric.mermaid.flowchart.State
---@return string[]|nil ids
---@return string|nil err
local function read_group(scanner, state)
  local ids = {}
  local seen = {}
  while true do
    local id, err = read_node(scanner, state)
    if not id then
      return nil, err
    end
    -- A node named twice in a group is linked once: the edges of a link are then as many as
    -- its pairs of ends, which bounds the work of a long group.
    if not seen[id] then
      seen[id] = true
      ids[#ids + 1] = id
    end
    local after = scanner.text:match("^%s*&%s*()", scanner.pos)
    if not after then
      return ids
    end
    scanner.pos = after
    if scanner.pos > #scanner.text then
      return fail(scanner, "`&` has no node after it")
    end
  end
end

---Read the line of a link from `pos`: `-->` and `---` (normal), `-.->` and `-.-` (dotted), `==>`
---and `===` (thick), the longer forms of each, and the character of the head after it.
---@param text string
---@param pos integer
---@return rubric.mermaid.Line|nil line nil when no line starts at `pos`
---@return integer count the dashes, dots or equals signs that make its length
---@return string head the character after the line, "" at the end of the text
---@return integer stop the position after the line
local function read_line(text, pos)
  local dots, stop = text:match("^%-(%.+)%-()", pos)
  ---@type rubric.mermaid.Line|nil
  local line
  local count = 0
  if dots then
    line, count = "dotted", #dots
  else
    local run
    run, stop = text:match("^(%-%-+)()", pos)
    if run then
      line, count = "normal", #run
    else
      run, stop = text:match("^(==+)()", pos)
      if run then
        line, count = "thick", #run
      end
    end
  end
  if not line then
    return nil, 0, "", pos
  end
  return line, count, text:sub(stop, stop), stop
end

---The length of a link, Mermaid's way: one rank for the shortest form (`-->`, `---`, `-.->`,
---`==>`), one more for each dash, dot or equals sign more.
---@param line rubric.mermaid.Line
---@param count integer the dashes, dots or equals signs
---@param head? rubric.mermaid.Head
---@return integer
local function link_length(line, count, head)
  if line == "dotted" then
    return count
  end
  -- An open link ends in one more `-` or `=` than one with a head: `---` is as long as `-->`.
  return head and count - 1 or count - 2
end

---Read the text of a link written inside it (`-- text -->`, `-. text .->`, `== text ==>`), from
---the scanner's position after its opening part, and the closing part.
---@param scanner rubric.mermaid.flowchart.Scanner
---@param line rubric.mermaid.Line
---@return rubric.mermaid.flowchart.Link|nil link without its tail; nil when it does not parse
---@return string|nil err
local function read_inner_label(scanner, line)
  local text = scanner.text
  skip_spaces(scanner)
  -- Quoted text may hold what would close the link: look for the closing part after the quote.
  local from = text:match('^"[^"]*"()', scanner.pos) or scanner.pos
  local finish, closer
  if line == "dotted" then
    finish = text:find("%-?%.+%-", from)
    closer = "^%-?(%.+)%-()"
  elseif line == "thick" then
    finish = text:find("==", from, true)
    closer = "^(==+)()"
  else
    finish = text:find("--", from, true)
    closer = "^(%-%-+)()"
  end
  if not finish then
    return nil
  end
  local raw = vim.trim(text:sub(scanner.pos, finish - 1))
  if raw:sub(1, 2) == '"`' then
    return unsupported(scanner, "markdown strings are")
  end
  local quoted = raw:match('^"(.*)"$')
  raw = quoted or raw
  if raw:find('"', 1, true) then
    return nil
  end
  local run, stop = text:match(closer, finish)
  local head = HEADS[text:sub(stop, stop)]
  -- `--` alone does not close a link: `---`, `-->`, `--o` or `--x` does.
  if line ~= "dotted" and not head and #run < 3 then
    return nil
  end
  local label = label_lines(raw)
  if not label then
    return nil
  end
  scanner.pos = head and stop + 1 or stop
  return { line = line, head = head, length = link_length(line, #run, head), label = label }
end

---Read what follows a group of nodes: a link, or the end of the statement.
---@param scanner rubric.mermaid.flowchart.Scanner
---@return rubric.mermaid.flowchart.Link|false|nil link false at the end of the statement, nil on an error
---@return string|nil err
local function read_link(scanner)
  skip_spaces(scanner)
  local text, start = scanner.text, scanner.pos
  local rest = text:sub(start)
  if rest == "" or rest:sub(1, 1) == ";" then
    return false
  end
  if rest:match("^~~~") then
    return unsupported(scanner, "invisible links are")
  end
  if rest:match("^[%w_]+@") then
    return unsupported(scanner, "edge ids are")
  end
  local pos = start
  local first = text:sub(pos, pos)
  ---@type rubric.mermaid.Head|nil
  local tail
  -- `o` and `x` are heads only right before a line: else they are the id of a node.
  if TAILS[first] and (first == "<" or text:match("^[%-=]", pos + 1)) then
    tail = TAILS[first]
    pos = pos + 1
  end
  local line, count, head_char, stop = read_line(text, pos)
  local head = HEADS[head_char]
  -- The line of a link whose text is inside it: `--`, `-.` or `==` before the text.
  ---@type rubric.mermaid.Line|nil
  local opener
  if not line then
    local after = text:match("^%-%.()", pos)
    if not after then
      return cannot_parse(scanner)
    end
    opener, stop = "dotted", after
  elseif line ~= "dotted" and not head and count == 2 then
    -- `--` or `==` alone: text follows. A dotted line has its opener above; `-..-` is a link.
    opener = line
  end
  ---@type rubric.mermaid.flowchart.Link|nil
  local link
  if opener then
    scanner.pos = stop
    local err
    link, err = read_inner_label(scanner, opener)
    if err then
      return nil, err
    end
  elseif line then
    scanner.pos = head and stop + 1 or stop
    link = { line = line, head = head, length = link_length(line, count, head) }
    local bar = text:match("^%s*|()", scanner.pos)
    if bar then
      scanner.pos = bar
      local raw, err = read_text(scanner, "|", BAR_TEXT)
      if err then
        return nil, err
      end
      link.label = raw and label_lines(raw)
      if not link.label then
        link = nil
      end
    end
  end
  if not link or (tail and tail ~= link.head) then
    -- A head only at the start of a link, or another one than at its end.
    scanner.pos = start
    return cannot_parse(scanner)
  end
  link.tail = tail
  skip_spaces(scanner)
  return link
end

---Whether a link follows the word of `text` that ends before `after`.
---@param text string
---@param after integer
---@return boolean
local function is_link(text, after)
  return text:match("^%s*[%-=~<&]", after) ~= nil or text:match("^%s*[ox][%-=]", after) ~= nil
end

---Whether the word of `text` that ends before `after` is the keyword of a statement, not the
---id of a node: the statement ends there, or a space and something other than a link follow.
---@param text string
---@param after integer
---@return boolean
local function is_keyword(text, after)
  local following = text:match("^%s*(.?)", after)
  if following == "" or following == ";" then
    return true
  end
  return text:match("^%s", after) ~= nil and not following:match("[%-=~<&]")
end

---The position of the `;` that ends the statement in which `pos` is, or after the end of `text`:
---a `;` in a quoted string is part of the statement.
---@param text string
---@param pos integer
---@return integer
local function statement_end(text, pos)
  while true do
    local found = text:find('[;"]', pos)
    if not found or text:sub(found, found) == ";" then
      return found or #text + 1
    end
    local close = text:find('"', found + 1, true)
    if not close then
      return #text + 1
    end
    pos = close + 1
  end
end

---Read the rest of a `subgraph` statement, from the scanner's position after the keyword: an id
---(`one`), an id and a title in brackets (`one [Title]`, `one["Title"]`), a quoted title
---(`"Title"`), or a title of words (`Title with spaces`), which is then the id too.
---@param scanner rubric.mermaid.flowchart.Scanner
---@return string|nil id
---@return string[]|string|nil title the lines of the title; the error when there is no id
local function read_subgraph_header(scanner)
  skip_spaces(scanner)
  local text = scanner.text
  if scanner.pos > #text then
    return fail(scanner, "a subgraph has no name")
  end
  local id, stop = text:match(ID, scanner.pos)
  local bracket = id and text:match("^%s*%[()", stop)
  ---@type string|nil
  local raw
  if bracket then
    scanner.pos = bracket
    local err
    raw, err = read_text(scanner, "]", NODE_TEXT)
    if err then
      return nil, err
    end
    if not raw then
      scanner.pos = bracket - 1
      return cannot_parse(scanner)
    end
  elseif text:sub(scanner.pos, scanner.pos) == '"' then
    local err
    raw, err = read_text(scanner, "", NODE_TEXT)
    if err then
      return nil, err
    end
    if not raw then
      return cannot_parse(scanner)
    end
  else
    -- Words up to the end of the statement: the title, and the id.
    local words_end = text:match('^[^%[%]%(%){}"|;]*()', scanner.pos)
    if words_end <= #text and text:sub(words_end, words_end) ~= ";" then
      scanner.pos = words_end
      return cannot_parse(scanner)
    end
    raw = text:sub(scanner.pos, words_end - 1)
    scanner.pos = words_end
  end
  skip_spaces(scanner)
  -- The statement ends with the line or a `;`, and the next one may follow on the line.
  if scanner.pos <= #text and text:sub(scanner.pos, scanner.pos) ~= ";" then
    return cannot_parse(scanner)
  end
  local title = label_lines(raw)
  if not title then
    return fail(scanner, "a subgraph has an empty title")
  end
  return bracket and id or table.concat(title, " "), title
end

---Read a `subgraph` statement: open a subgraph, nested in the innermost open one.
---@param scanner rubric.mermaid.flowchart.Scanner
---@param state rubric.mermaid.flowchart.State
---@return boolean|nil ok
---@return string|nil err
local function open_subgraph(scanner, state)
  local id, title = read_subgraph_header(scanner)
  if not id then
    return nil, title --[[@as string]]
  end
  ---@cast title string[]
  local graph = state.graph
  if state.outlined[id] then
    return fail(scanner, ('"%s" names a node and a subgraph'):format(clip(id)))
  end
  -- A link before the subgraph named it as a node.
  graph:remove_node(id)
  local parent = state.open[#state.open]
  local subgraph, err = graph:add_subgraph(id, title, parent and parent.subgraph)
  if not subgraph then
    return fail(scanner, err or "cannot add a subgraph")
  end
  if parent and not parent.seen[id] then
    parent.seen[id] = true
    parent.mentioned[#parent.mentioned + 1] = id
  end
  state.open[#state.open + 1] = { subgraph = subgraph, lnum = scanner.lnum, mentioned = {}, seen = {} }
  return true
end

---Read one statement into the graph: a chain of nodes, or groups of nodes joined by `&`, joined by
---links, or the start or the end of a subgraph. A link joins every node of the group before it to
---every node of the group after it.
---@param scanner rubric.mermaid.flowchart.Scanner
---@param state rubric.mermaid.flowchart.State
---@return boolean|nil ok
---@return string|nil err
local function read_statement(scanner, state)
  local graph = state.graph
  local word, after = scanner.text:match("^([%w_]+)()", scanner.pos)
  -- A keyword starts a statement, unless a link follows it: then it is the id of a node.
  if word and (STATEMENTS[word] or IGNORED[word]) and is_keyword(scanner.text, after) then
    if IGNORED[word] then
      if word == "style" then
        -- Mermaid adds the node a style is for, which may be named nowhere else.
        local id = scanner.text:match("^%s+([%w_\128-\255]+)", after)
        if id and not graph:subgraph(id) then
          graph:add_node(id)
        end
      end
      scanner.pos = statement_end(scanner.text, after)
      return true
    end
    return unsupported(scanner, STATEMENTS[word])
  end
  if
    word == "subgraph"
    and (after > #scanner.text or scanner.text:match("^%s", after))
    and not is_link(scanner.text, after)
  then
    scanner.pos = after
    return open_subgraph(scanner, state)
  end
  if word == "end" and is_keyword(scanner.text, after) then
    local open = table.remove(state.open)
    if not open then
      return fail(scanner, "`end` without a subgraph")
    end
    state.closed[#state.closed + 1] = open
    scanner.pos = after
    return true
  end
  local froms, err = read_group(scanner, state)
  while froms do
    local link
    link, err = read_link(scanner)
    if not link then
      -- The end of the statement, or an error.
      return link == false or nil, err
    end
    local tos
    tos, err = read_group(scanner, state)
    if not tos then
      return nil, err
    end
    for _, from in ipairs(froms) do
      for _, to in ipairs(tos) do
        if to == from then
          return unsupported(scanner, "self-loops are")
        end
        local ok, edge_err = graph:add_edge(from, to, link)
        if not ok then
          return fail(scanner, edge_err or "cannot add an edge")
        end
        local key = from .. "\0" .. to
        state.links[key] = state.links[key] or scanner.lnum
        -- Stop at once: groups joined by `&` multiply into edges, `A & … --> B & …` of a
        -- thousand nodes on each side into a million.
        if state.max_edges and #graph.edges > state.max_edges then
          return nil, ("too large to draw (more than %d edges)"):format(state.max_edges)
        end
      end
    end
    froms = tos
  end
  return nil, err
end

---Read the statements from the scanner's position to the end of its line.
---@param scanner rubric.mermaid.flowchart.Scanner
---@param state rubric.mermaid.flowchart.State
---@return boolean|nil ok
---@return string|nil err
local function read_statements(scanner, state)
  while true do
    scanner.pos = scanner.text:match("^[%s;]*()", scanner.pos)
    if scanner.pos > #scanner.text then
      return true
    end
    local ok, err = read_statement(scanner, state)
    if not ok then
      return nil, err
    end
  end
end

---Read the header: the diagram's keyword and its direction.
---@param scanner rubric.mermaid.flowchart.Scanner
---@return rubric.mermaid.Direction|nil
---@return string|nil err
local function read_header(scanner)
  local word, stop = scanner.text:match("^([^%s;]+)()")
  if word == "---" then
    return unsupported(scanner, "front matter is")
  end
  if not vim.tbl_contains(M.KEYWORDS, word) then
    return nil, ('"%s" is not supported'):format(clip(word))
  end
  scanner.pos = stop
  skip_spaces(scanner)
  local direction, after = scanner.text:match("^([^%s;]+)()", scanner.pos)
  if not direction then
    -- Mermaid draws a diagram without a direction top-down.
    return "TB"
  end
  if not DIRECTIONS[direction] then
    return fail(scanner, ('unknown direction "%s"'):format(clip(direction)))
  end
  scanner.pos = after
  skip_spaces(scanner)
  if scanner.pos <= #scanner.text and scanner.text:sub(scanner.pos, scanner.pos) ~= ";" then
    return cannot_parse(scanner)
  end
  return DIRECTIONS[direction]
end

---Give the subgraphs their members, now that every id is known to be a node or a subgraph: each
---subgraph, in the order of their `end`, takes the nodes its statements named that no subgraph
---took before, and the subgraphs they named that are at the top, unless that one is the subgraph
---or a subgraph it is in. Then check what a layout cannot draw: an empty subgraph, and a link between a
---subgraph and a node or a subgraph inside it.
---@param state rubric.mermaid.flowchart.State
---@return boolean|nil ok
---@return string|nil err
local function resolve_subgraphs(state)
  local graph = state.graph
  local lnums = {}
  for _, closed in ipairs(state.closed) do
    lnums[closed.subgraph] = closed.lnum
    for _, id in ipairs(closed.mentioned) do
      local named = graph:subgraph(id)
      if graph:node(id) then
        graph:add_member(closed.subgraph, id)
      elseif named and not named.parent and not Graph.within(closed.subgraph, named) then
        graph:nest(named, closed.subgraph)
      end
    end
  end
  ---@param subgraph rubric.mermaid.Subgraph
  ---@return boolean
  local function has_nodes(subgraph)
    if #subgraph.nodes > 0 then
      return true
    end
    for _, child in ipairs(subgraph.children) do
      if has_nodes(child) then
        return true
      end
    end
    return false
  end
  for _, subgraph in ipairs(graph.subgraphs) do
    if not has_nodes(subgraph) then
      return nil, ("line %d: a subgraph is empty"):format(lnums[subgraph])
    end
  end
  for _, edge in ipairs(graph.edges) do
    local from, to = graph:subgraph(edge.from), graph:subgraph(edge.to)
    -- The subgraph of each end: its own for a subgraph, the one it is in for a node.
    local from_in = from or graph:subgraph_of(edge.from)
    local to_in = to or graph:subgraph_of(edge.to)
    if (from and Graph.within(to_in, from)) or (to and Graph.within(from_in, to)) then
      local lnum = state.links[edge.from .. "\0" .. edge.to]
      return nil, ("line %d: links between a subgraph and its own nodes are not supported yet"):format(lnum)
    end
  end
  return true
end

---Parse a flowchart.
---@param lines string[] the lines of the diagram, without the fences of its code block
---@param max_edges? integer the most edges to read: the parse stops at one more, with the reason
---"too large to draw (more than … edges)"; nil for no limit
---@return rubric.mermaid.Graph|nil graph
---@return string|nil err a short reason, with the line it is about when there is one
function M.parse(lines, max_edges)
  ---@type rubric.mermaid.flowchart.State|nil
  local state
  for lnum, line in ipairs(lines) do
    local text = vim.trim(line)
    -- Only a whole line is a comment in Mermaid.
    if text ~= "" and not vim.startswith(text, "%%") then
      ---@type rubric.mermaid.flowchart.Scanner
      local scanner = { text = text, pos = 1, lnum = lnum }
      if not state then
        local direction, err = read_header(scanner)
        if not direction then
          return nil, err
        end
        state = {
          graph = Graph.new(direction),
          open = {},
          closed = {},
          outlined = {},
          links = {},
          max_edges = max_edges,
        }
      end
      local ok, err = read_statements(scanner, state)
      if not ok then
        return nil, err
      end
    end
  end
  if not state then
    return nil, "the diagram is empty"
  end
  if #state.open > 0 then
    return nil, ("line %d: a subgraph is not closed"):format(state.open[#state.open].lnum)
  end
  local ok, err = resolve_subgraphs(state)
  if not ok then
    return nil, err
  end
  if #state.graph.nodes == 0 then
    return nil, "the diagram has no nodes"
  end
  return state.graph
end

return M
