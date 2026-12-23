---@brief The parser of Mermaid flowcharts: the lines of a `flowchart` or `graph` diagram in, a
--- rubric.mermaid.Graph out. It reads the part of the syntax rubric draws: the header with its
--- direction, rectangular nodes (`A`, `A[Text]`), `-->` links, chains of them, `;` and `%%`
--- comment lines. Anything else is an error that names the line and the construct, never a
--- guess: a diagram rubric cannot draw right is left as its source. Errors are returned, not
--- thrown.

local Graph = require("rubric.mermaid.graph")

local M = {}

---The words a flowchart may start with.
---@type string[]
M.KEYWORDS = { "flowchart", "graph" }

---The directions of the header, and what the graph calls them (`TD` is another name of `TB`).
---@type table<string, rubric.mermaid.Direction>
local DIRECTIONS = { TD = "TB", TB = "TB", BT = "BT", LR = "LR", RL = "RL" }

---Statements that are not nodes and links, and what to call them in an error.
---@type table<string, string>
local STATEMENTS = {
  subgraph = "subgraphs are",
  ["end"] = "subgraphs are",
  direction = "direction statements are",
  style = "styles are",
  classDef = "styles are",
  class = "styles are",
  linkStyle = "styles are",
  click = "click actions are",
}

-- The bytes of a node id: letters, digits, `_`, and the bytes of any non-ASCII character.
local ID = "^([%w_\128-\255]+)()"

-- The longest piece of source quoted in an error, in characters.
local QUOTE_LENGTH = 20

---The line being read, and how far it is read.
---@class rubric.mermaid.flowchart.Scanner
---@field text string the line, trimmed
---@field pos integer byte index of the next character to read
---@field lnum integer the line's number in the diagram, from 1

---@param scanner rubric.mermaid.flowchart.Scanner
---@param message string
---@return nil
---@return string
local function fail(scanner, message)
  return nil, ("line %d: %s"):format(scanner.lnum, message)
end

---@param scanner rubric.mermaid.flowchart.Scanner
---@param what string the construct, with its verb: "subgraphs are"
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

---The lines of a label: split at `<br>`, each trimmed and with single spaces.
---@param raw string the text between the brackets
---@return string[]|nil lines nil when the label has no text
local function label_lines(raw)
  local lines = {}
  local from = 1
  local empty = true
  while true do
    local first, last = raw:find("<[bB][rR]%s*/?>", from)
    local line = vim.trim(raw:sub(from, first and first - 1 or -1)):gsub("%s+", " ")
    lines[#lines + 1] = line
    empty = empty and line == ""
    if not first then
      break
    end
    from = last + 1
  end
  return not empty and lines or nil
end

---Read the `[label]` at the scanner's position.
---@param scanner rubric.mermaid.flowchart.Scanner
---@return string[]|nil lines
---@return string|nil err
local function read_label(scanner)
  local text = scanner.text
  local second = text:sub(scanner.pos + 1, scanner.pos + 1)
  if second == "[" or second == "(" or second == "/" or second == "\\" then
    return unsupported(scanner, "node shapes are")
  end
  local raw, stop
  if second == '"' then
    -- A quoted label may hold a `]`.
    raw, stop = text:match('^%["(.-)"%]()', scanner.pos)
  else
    raw, stop = text:match("^%[([^%]]*)%]()", scanner.pos)
  end
  if not raw then
    return cannot_parse(scanner)
  end
  local lines = label_lines(raw)
  if not lines then
    return fail(scanner, "a node has an empty label")
  end
  scanner.pos = stop
  return lines
end

---Read a node at the scanner's position and add it to `graph`.
---@param scanner rubric.mermaid.flowchart.Scanner
---@param graph rubric.mermaid.Graph
---@return string|nil id
---@return string|nil err
local function read_node(scanner, graph)
  local text = scanner.text
  local id, stop = text:match(ID, scanner.pos)
  if not id then
    if scanner.pos > #text then
      return fail(scanner, "a link has no node after it")
    end
    return cannot_parse(scanner)
  end
  scanner.pos = stop
  local char = text:sub(stop, stop)
  if char == "(" or char == "{" or char == ">" or text:sub(stop, stop + 1) == "@{" then
    return unsupported(scanner, "node shapes are")
  end
  ---@type string[]|nil
  local label
  if char == "[" then
    local err
    label, err = read_label(scanner)
    if not label then
      return nil, err
    end
  end
  graph:add_node(id, label)
  return id
end

---Whether `rest`, which starts with a link, is a link with a label: `-->|text|`, `-- text -->`.
---@param rest string
---@return boolean
local function has_edge_label(rest)
  if rest:match("^[ox<]?[%-=~%.]+[>ox]?%s*|") then
    return true
  end
  return rest:match("^[%-=][%-=%.]%s*[^%-=%.>%s].-[%-=%.][%-=]") ~= nil
end

---Read what follows a node: a `-->` link, or the end of the statement.
---@param scanner rubric.mermaid.flowchart.Scanner
---@return boolean|nil linked true after a link, false at the end of the statement
---@return string|nil err
local function read_link(scanner)
  skip_spaces(scanner)
  local rest = scanner.text:sub(scanner.pos)
  if rest == "" or rest:sub(1, 1) == ";" then
    return false
  end
  if rest:match("^%-%->") and not rest:match("^%-%->%s*|") then
    scanner.pos = scanner.pos + 3
    skip_spaces(scanner)
    return true
  end
  if rest:sub(1, 1) == "&" then
    return unsupported(scanner, "`&` is")
  end
  if rest:sub(1, 3) == ":::" then
    return unsupported(scanner, "styles are")
  end
  if rest:match("^[ox<]?[%-=~][%-=~%.>]") then
    if has_edge_label(rest) then
      return unsupported(scanner, "edge labels are")
    end
    return fail(scanner, "only `-->` links are supported")
  end
  return cannot_parse(scanner)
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

---Read one statement, a chain of nodes joined by links, into `graph`.
---@param scanner rubric.mermaid.flowchart.Scanner
---@param graph rubric.mermaid.Graph
---@return boolean|nil ok
---@return string|nil err
local function read_statement(scanner, graph)
  local word, after = scanner.text:match("^([%w_]+)()", scanner.pos)
  -- A keyword starts a statement, unless a link follows it: then it is the id of a node.
  if word and STATEMENTS[word] and is_keyword(scanner.text, after) then
    return unsupported(scanner, STATEMENTS[word])
  end
  local from, err = read_node(scanner, graph)
  while from do
    local linked
    linked, err = read_link(scanner)
    if not linked then
      -- The end of the statement, or an error.
      return linked == false or nil, err
    end
    local to
    to, err = read_node(scanner, graph)
    if to == from then
      return unsupported(scanner, "self-loops are")
    end
    if to then
      graph:add_edge(from, to)
    end
    from = to
  end
  return nil, err
end

---Read the statements from the scanner's position to the end of its line.
---@param scanner rubric.mermaid.flowchart.Scanner
---@param graph rubric.mermaid.Graph
---@return boolean|nil ok
---@return string|nil err
local function read_statements(scanner, graph)
  while true do
    scanner.pos = scanner.text:match("^[%s;]*()", scanner.pos)
    if scanner.pos > #scanner.text then
      return true
    end
    local ok, err = read_statement(scanner, graph)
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

---Parse a flowchart.
---@param lines string[] the lines of the diagram, without the fences of its code block
---@return rubric.mermaid.Graph|nil graph
---@return string|nil err a short reason, with the line it is about when there is one
function M.parse(lines)
  ---@type rubric.mermaid.Graph|nil
  local graph
  for lnum, line in ipairs(lines) do
    local text = vim.trim(line)
    -- Only a whole line is a comment in Mermaid.
    if text ~= "" and not vim.startswith(text, "%%") then
      ---@type rubric.mermaid.flowchart.Scanner
      local scanner = { text = text, pos = 1, lnum = lnum }
      if not graph then
        local direction, err = read_header(scanner)
        if not direction then
          return nil, err
        end
        graph = Graph.new(direction)
      end
      local ok, err = read_statements(scanner, graph)
      if not ok then
        return nil, err
      end
    end
  end
  if not graph then
    return nil, "the diagram is empty"
  end
  if #graph.nodes == 0 then
    return nil, "the diagram has no nodes"
  end
  return graph
end

return M
