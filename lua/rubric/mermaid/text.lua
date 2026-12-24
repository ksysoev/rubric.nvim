---@brief The text of Mermaid diagrams, as every diagram type reads it: the lines of a label
--- (`<br>` starts a new one, entity codes such as `#quot;` and `#9829;` become their characters),
--- a line without the white space around it, no-break spaces included, and a piece of the
--- source cut short for an error message. The parsers of the diagram types
--- (lua/rubric/mermaid/flowchart.lua, lua/rubric/mermaid/sequence.lua) share it, so a label
--- reads the same in each of them.

-- Interpreted on macOS arm64, not compiled by LuaJIT: see lua/rubric/mermaid/layout.lua.
if jit and jit.os == "OSX" and jit.arch == "arm64" then
  jit.off(true, true)
end

local M = {}

---The characters of entity codes with a name (`#quot;`).
---@type table<string, string>
local ENTITIES = { quot = '"', amp = "&", lt = "<", gt = ">", nbsp = " ", apos = "'" }

-- The longest piece of source quoted in an error, in characters.
local QUOTE_LENGTH = 20

---A no-break space (U+00A0) in UTF-8: white space to Mermaid, but not to Lua's `%s`.
M.NBSP = "\194\160"

-- The pattern of a no-break space at the position a search starts from.
local NBSP_HERE = "^" .. M.NBSP

---`text` without the white space around it, no-break spaces included: an editor or a paste may
---indent a line with them. Each byte is looked at once, however long the white space is.
---@param text string
---@return string
function M.trim(text)
  local first, last = 1, #text
  while first <= last do
    if text:find("^%s", first) then
      first = first + 1
    elseif text:find(NBSP_HERE, first) then
      first = first + #M.NBSP
    else
      break
    end
  end
  while last >= first do
    if text:find("^%s", last) then
      last = last - 1
    elseif last > first and text:find(NBSP_HERE, last - 1) then
      last = last - #M.NBSP
    else
      break
    end
  end
  return text:sub(first, last)
end

---`text`, cut to the longest piece of source an error quotes.
---@param text string
---@return string
function M.clip(text)
  if vim.fn.strchars(text) <= QUOTE_LENGTH then
    return text
  end
  return vim.fn.strcharpart(text, 0, QUOTE_LENGTH) .. "…"
end

---The character of the entity code `#name;`, or nil for a name Mermaid does not know or a number
---that is no printable character: the code is then kept as it is written.
---@param name string
---@return string|nil
function M.entity(name)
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
---@param raw string the text of the label as it is written
---@return string[]|nil lines nil when the label has no text
function M.label_lines(raw)
  local lines = {}
  local from = 1
  local empty = true
  while true do
    local first, last = raw:find("<[bB][rR]%s*/?>", from)
    local line = vim.trim(raw:sub(from, first and first - 1 or -1)):gsub("%s+", " ")
    empty = empty and line == ""
    lines[#lines + 1] = (line:gsub("#(%w+);", M.entity))
    if not first then
      break
    end
    from = last + 1
  end
  return not empty and lines or nil
end

return M
