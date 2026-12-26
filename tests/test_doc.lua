-- The manual, doc/rubric.txt: its help tags and links, its sections, and the defaults it shows.
-- The site makes a page of each numbered section, named after the first tag of its heading.

local MiniTest = require("mini.test")

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

local MANUAL = "doc/rubric.txt"

-- The tags in a tags file.
local function read_tags(path)
  local tags = {}
  for _, line in ipairs(vim.fn.readfile(path)) do
    tags[line:match("^[^\t]+")] = true
  end
  return tags
end

-- The tags of the manual. Built from a copy, so doc/ gets no tags file. Fails on a duplicate tag.
local function manual_tags()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile(vim.fn.readfile(MANUAL), dir .. "/rubric.txt")
  vim.cmd.helptags(vim.fn.fnameescape(dir))
  return read_tags(dir .. "/tags")
end

-- The nodes of `kind` in the manual, as { line, text }.
local function nodes(kind)
  local text = table.concat(vim.fn.readfile(MANUAL), "\n") .. "\n"
  local root = vim.treesitter.get_string_parser(text, "vimdoc"):parse()[1]:root()
  local query = vim.treesitter.query.parse("vimdoc", ("(%s) @node"):format(kind))
  local found = {}
  for _, node in query:iter_captures(root, text) do
    found[#found + 1] = { node:start() + 1, vim.treesitter.get_node_text(node, text) }
  end
  return found
end

-- The entries of the table of contents and the headings after a `====` rule, each as
-- { number, title in lower case, first tag }. A heading that is not `N. TITLE  *tag*` is kept as
-- its line, so that it equals no entry.
local function sections()
  local lines = vim.fn.readfile(MANUAL)
  local contents, headings = {}, {}
  for i, line in ipairs(lines) do
    local number, title, tag = line:match("^  (%d+)%. (.-) %.+ |([^|]+)|$")
    if number then
      contents[#contents + 1] = { tonumber(number), title:lower(), tag }
    end
    if i > 1 and lines[i - 1]:match("^=+$") and not vim.startswith(line, "CONTENTS") then
      number, title, tag = line:match("^(%d+)%. (%u[%u ]-)%s+%*([^*]+)%*")
      headings[#headings + 1] = number and { tonumber(number), title:lower(), tag } or { line }
    end
  end
  return contents, headings
end

-- The value of the Lua block after the line `Defaults: >lua`.
local function shown_defaults()
  local text = table.concat(vim.fn.readfile(MANUAL), "\n")
  local block = assert(text:match("\nDefaults: >lua\n(.-)\n<"), "no block of defaults")
  return assert(loadstring("return " .. block))()
end

T["has no duplicate tag"] = function()
  MiniTest.expect.no_error(manual_tags)
end

T["has a target for every link"] = function()
  local tags = manual_tags()
  local nvim_tags = read_tags(vim.env.VIMRUNTIME .. "/doc/tags")
  local links = nodes("taglink")
  eq(#links > 0, true)
  local broken = {}
  for _, link in ipairs(links) do
    local name = link[2]:sub(2, -2)
    if not tags[name] and not nvim_tags[name] then
      broken[#broken + 1] = link
    end
  end
  eq(broken, {})
end

T["lists every section in its contents"] = function()
  local contents, headings = sections()
  eq(contents, headings)
  for i, heading in ipairs(headings) do
    eq(heading[1], i)
  end
end

T["has a section for each tag a page is named after"] = function()
  local _, headings = sections()
  local first_tags = vim.tbl_map(function(heading)
    return heading[3]
  end, headings)
  eq(first_tags, {
    "rubric-introduction",
    "rubric-installation",
    "rubric-getting-started",
    "rubric-rendering",
    "rubric-code",
    "rubric-tables",
    "rubric-mermaid",
    "rubric-editing",
    "rubric-config",
    "rubric-commands",
    "rubric-highlights",
    "rubric-health",
    "rubric-log",
    "rubric-api",
    "rubric-troubleshooting",
  })
end

-- The vimdoc parser cannot close a code span that goes on on the next line.
T["closes every code span on its line"] = function()
  local in_code = {}
  for _, block in ipairs(nodes("codeblock")) do
    local _, rows = block[2]:gsub("\n", "")
    for line = block[1] + 1, block[1] + rows do
      in_code[line] = true
    end
  end
  local open = {}
  for i, line in ipairs(vim.fn.readfile(MANUAL)) do
    local _, backticks = line:gsub("`", "")
    if not in_code[i] and backticks % 2 == 1 then
      open[#open + 1] = { i, line }
    end
  end
  eq(open, {})
end

T["shows the defaults of the config"] = function()
  eq(shown_defaults(), require("rubric.config").defaults)
end

return T
