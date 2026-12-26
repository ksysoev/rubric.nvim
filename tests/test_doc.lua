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

-- The root node of the manual, and the text it was parsed from.
local function parse()
  local text = table.concat(vim.fn.readfile(MANUAL), "\n") .. "\n"
  return vim.treesitter.get_string_parser(text, "vimdoc"):parse()[1]:root(), text
end

-- The nodes of `kind` in the manual, as { line, text }.
local function nodes(kind)
  local root, text = parse()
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

T["has no syntax error"] = function()
  eq(nodes("ERROR"), {})
  -- A node the parser had to make up is an error too, but not an ERROR node.
  local root = parse()
  eq(root:has_error(), false)
end

-- Neovim hides the `<` that ends a code block only when nothing, or a space, follows it. Text in the
-- first column ends the block without one.
T["has no text right after the < that ends a code block"] = function()
  local lines = vim.fn.readfile(MANUAL)
  local keys = {}
  for _, key in ipairs(nodes("keycode")) do
    if vim.startswith(lines[key[1]], key[2]) then
      keys[key[1]] = true
    end
  end
  local stray = {}
  for _, block in ipairs(nodes("codeblock")) do
    local _, rows = block[2]:gsub("\n", "")
    local last = block[1] + rows
    local line = lines[last]
    if line and line:match("^<%S") and not keys[last] then
      stray[#stray + 1] = { last, line }
    end
  end
  eq(stray, {})
end

T["shows the defaults of the config"] = function()
  eq(shown_defaults(), require("rubric.config").defaults)
end

return T
