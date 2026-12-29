---@brief Mermaid diagrams as text, drawn by the package mermaid-text.lua: the source of a diagram in,
--- the lines of a Unicode drawing out. The package parses, lays out and draws; this module is what
--- it leaves to an editor. `render()` measures text as Neovim shows it, remembers each result until
--- the text or the widths of characters change, and logs why a diagram is not drawn. rubric draws
--- the types in TYPES; any other one stays a code block with a short reason. So does every diagram
--- when the package is not installed, or cannot be loaded: nothing here throws then.
--- Nothing here touches a buffer: lua/rubric/elements/mermaid.lua shows the drawing. See
--- |rubric-mermaid|.

local M = {}

---A diagram type rubric draws.
---@class rubric.mermaid.Type
---@field name string
---@field keywords string[] the words a diagram of the type starts with

---What is remembered of a diagram's text: the drawing, or why there is none.
---@class rubric.mermaid.Entry
---@field diagram? mermaid_text.Diagram
---@field err? string

---The diagram types rubric draws.
---@type rubric.mermaid.Type[]
M.TYPES = {
  { name = "flowchart", keywords = { "flowchart", "graph" } },
  { name = "sequence", keywords = { "sequenceDiagram" } },
}

---Texts remembered before the cache is emptied. An edited diagram is a new text on every
---redraw, so the cache must not grow with them.
M.CACHE_SIZE = 64

---Why nothing is drawn without the package.
local NOT_INSTALLED = "mermaid-text.lua is not installed"

---The reason for a diagram that is not drawn because of a bug, not of what is in it.
local FAILED = "cannot draw the diagram"

---The longest word quoted in a reason, in characters.
local QUOTE_LENGTH = 20

---How the package measures text: as Neovim shows it.
---@type mermaid_text.Measure
local MEASURE = {
  chars = function(text)
    return vim.fn.split(text, [[\zs]])
  end,
  width = vim.api.nvim_strwidth,
}

---@type table<string, rubric.mermaid.Entry>
local cache = {}
local cached = 0
---What the width of the text in the cached drawings depended on (`util.cell_env()`).
---@type string|nil
local cached_env
local stats = { hits = 0, misses = 0 }

---Whether it is in the log already that box characters are not one cell wide: it is logged once per
---session.
local width_logged = false

---Where the package was looked for when it could not be loaded, and why it could not.
---@type string|nil, string|nil
local searched, load_err

---The package mermaid-text.lua, or nil and why there is none. A `require` that fails searches the
---whole runtimepath, which is too slow to repeat on every redraw: it is tried again only when the
---places to look in changed. The reason is logged when it is found.
---@param again? boolean look for it also when the places are the same
---@return table|nil renderer its module `mermaid_text`
---@return string|nil err
local function load_package(again)
  local loaded = package.loaded["mermaid_text"]
  if type(loaded) == "table" then
    return loaded
  end
  local places = table.concat({ vim.o.runtimepath, package.path, package.cpath }, "\n")
  if searched == places and not again then
    return nil, load_err
  end
  ---@type boolean, any
  local ok, module = pcall(require, "mermaid_text")
  if ok and type(module) ~= "table" then
    -- Such as an empty file, left by an update that was cut off.
    ok, module = false, "it returns no module"
  end
  if ok then
    searched, load_err = nil, nil
    return module
  end
  -- What a failed load leaves there would hide the error of the next try, or a repaired package.
  package.loaded["mermaid_text"] = nil
  local message = tostring(module)
  -- Only the package itself: one that lacks a module of its own is installed, and broken.
  if message:find("module 'mermaid_text' not found", 1, true) then
    load_err = NOT_INSTALLED
    require("rubric.log").warn("mermaid: %s", load_err)
  else
    load_err = "cannot load mermaid-text.lua: " .. require("rubric.util").error_message(module)
    require("rubric.log").error("mermaid: cannot load mermaid-text.lua: %s", message)
  end
  searched = places
  return nil, load_err
end

---The white space the package skips before the first word of a diagram and Lua's `%s` does not find, in
---UTF-8: U+00A0, U+1680, U+2000 to U+200A, U+2028, U+2029, U+202F, U+205F, U+3000 and U+FEFF.
local WIDE_BLANKS = {
  "\194\160",
  "\225\154\128",
  "\226\128[\128-\138\168\169\175]",
  "\226\129\159",
  "\227\128\128",
  "\239\187\191",
}

---The position after the front matter whose opening `---` is at `pos`, or nil when nothing closes it. A
---`---` that is indented, and not as the opening one, is part of a value of several lines.
---@param text string
---@param pos integer
---@return integer|nil
local function after_front_matter(text, pos)
  local indent = text:sub(1, pos - 1):match("[^\n]*$")
  local from = text:find("\n", pos, true)
  while from do
    local before, after = text:match("^\n([^%S\n]*)%-%-%-[^%S\n]*()", from)
    if (before == "" or before == indent) and text:find("^%f[\n%z]", after) then
      return after
    end
    from = text:find("\n", from + 1, true)
  end
end

---The position in `text` after what may stand before the first word of a diagram: front matter,
---directives and comments. nil when the front matter is not closed.
---@param text string
---@return integer|nil
local function word_position(text)
  ---@type integer|nil
  local pos = 1
  local front_matter = false
  while pos do
    pos = text:match("^%s*()", pos)
    if text:find("^%%%%", pos) then
      local directive, after = text:match("^%%%%{(.-)}%%%%()", pos)
      -- One that nothing closes before the next one starts is a comment.
      local closed = directive and not directive:find("%%{", 1, true)
      pos = closed and after or text:match("^[^\n]*()", pos)
    elseif not front_matter and text:find("^%-%-%-[^%S\n]*%f[\n%z]", pos) then
      front_matter = true
      pos = after_front_matter(text, pos)
    else
      return pos
    end
  end
end

---The word `text` starts with when it names a type rubric does not draw. nil also when no word is
---found: the package then says what is wrong with the text. The package does not tell the type of
---a diagram.
---@param text string
---@return string|nil
local function other_type(text)
  for _, blank in ipairs(WIDE_BLANKS) do
    text = text:gsub(blank, " ")
  end
  local pos = word_position(text)
  local name = pos and text:match("^%a[%w%-]*", pos)
  if not name then
    return nil
  end
  -- The package reads each keyword with `-beta` after it too.
  name = name:gsub("%-beta$", "")
  for _, kind in ipairs(M.TYPES) do
    if vim.tbl_contains(kind.keywords, name) then
      return nil
    end
  end
  return text:match("^[^%s;]+", pos)
end

---`word`, cut to the longest one a reason quotes.
---@param word string
---@return string
local function clip(word)
  if vim.fn.strchars(word) <= QUOTE_LENGTH then
    return word
  end
  return vim.fn.strcharpart(word, 0, QUOTE_LENGTH) .. "…"
end

---Why `err` of the package leaves a diagram undrawn, for the user; logged.
---@param err mermaid_text.Error
---@return string
local function reason_of(err)
  local log = require("rubric.log")
  if err.kind == "internal" then
    log.error("mermaid: %s: %s", err.message, err.detail)
  elseif err.kind ~= "glyph_width" then
    log.warn("mermaid: %s", err.message)
  elseif not width_logged then
    width_logged = true
    log.warn("mermaid: %s (see 'ambiwidth' and setcellwidths())", err.message)
  end
  return err.message
end

---Draw the diagram `text` with `renderer`, without the cache. The reason there is none is logged.
---@param renderer table the module `mermaid_text`
---@param text string
---@return rubric.mermaid.Entry
local function build(renderer, text)
  local word = other_type(text)
  if word then
    return { err = reason_of({ kind = "unsupported", message = ('"%s" is not supported'):format(clip(word)) }) }
  end
  -- The package throws only on options it does not take, as a later version may do with these.
  ---@type boolean, any, mermaid_text.Error|nil
  local ok, diagram, err = pcall(renderer.render, text, { measure = MEASURE })
  if not ok then
    return { err = reason_of({ kind = "internal", message = FAILED, detail = tostring(diagram) }) }
  end
  if not diagram then
    return { err = reason_of(err or { kind = "internal", message = FAILED, detail = "no diagram and no error" }) }
  end
  return { diagram = diagram }
end

---Draw a Mermaid diagram as text. The result is cached by `text`; the reason a text cannot be
---drawn is logged when it enters the cache, so once per text. The cache is dropped when the widths
---of characters change ('ambiwidth', 'emoji', setcellwidths()): a drawing is laid out by them. No
---diagram is drawn while the box-drawing characters are not one screen cell wide, nor without the
---package: each of these reasons is logged once, not for every text.
---@param text string the diagram's source, its lines joined by "\n"
---@return mermaid_text.Diagram|nil diagram the same table for the same text, while it is cached
---@return string|nil err a short reason when there is no diagram
function M.render(text)
  local renderer, load_error = load_package()
  if not renderer then
    return nil, load_error
  end
  local env = require("rubric.util").cell_env()
  if env ~= cached_env then
    cache, cached, cached_env = {}, 0, env
  end
  local entry = cache[text]
  if entry then
    stats.hits = stats.hits + 1
  else
    stats.misses = stats.misses + 1
    if cached >= M.CACHE_SIZE then
      cache, cached = {}, 0
    end
    entry = build(renderer, text)
    cache[text] = entry
    cached = cached + 1
  end
  return entry.diagram, entry.err
end

---How often `render()` found its text in the cache, and how often it did not, since `reset()`.
---@return { hits: integer, misses: integer }
function M.stats()
  return { hits = stats.hits, misses = stats.misses }
end

---Forget every cached diagram and the counts of `stats()`.
function M.reset()
  cache, cached = {}, 0
  stats = { hits = 0, misses = 0 }
end

---Report whether the package is there, and the diagram types drawn with it.
local function check_package()
  local renderer, err = load_package(true)
  if not renderer then
    local advice = err == NOT_INSTALLED
        and {
          "lazy.nvim: restart Neovim, which installs it with rubric.",
          "rocks.nvim: run `:Rocks install mermaid-text.lua`.",
          "vim.pack and others: add https://github.com/ksysoev/mermaid-text.lua next to rubric.nvim.",
          "See :help rubric-installation",
        }
      or { "Update or reinstall mermaid-text.lua. The whole error is in the log file." }
    vim.health.error(err or NOT_INSTALLED, advice)
    return
  end
  vim.health.ok("mermaid-text.lua found")
  local types = {}
  for index, kind in ipairs(M.TYPES) do
    types[index] = ("%s (%s)"):format(kind.name, table.concat(kind.keywords, ", "))
  end
  vim.health.info("supported diagram types: " .. table.concat(types, "; "))
end

---The Mermaid section of :checkhealth rubric.
function M.health()
  if require("rubric.config").get().mermaid.enabled then
    vim.health.ok("Mermaid diagrams are rendered as text (`mermaid.enabled`)")
  else
    vim.health.info("Mermaid diagrams are not rendered: `mermaid.enabled` is false")
  end
  check_package()
  vim.health.info("anything else in a mermaid block stays a code block, with the reason in the log")
end

return M
