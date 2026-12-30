---@brief Mermaid diagrams as text, drawn by the package mermaid-text.lua: the source of a diagram in,
--- the lines of a Unicode drawing out. The package parses, lays out and draws; this module is what
--- it leaves to an editor. `render()` measures text as Neovim shows it, remembers each result until
--- the text, the width asked for or the widths of characters change, and logs why a diagram is not
--- drawn. Which types there are is up to the package: rubric has no list of them. A diagram it does not
--- draw stays a code block with its reason. So does every diagram when the package is not installed, or
--- cannot be loaded: nothing here throws then.
--- Nothing here touches a buffer: lua/rubric/elements/mermaid.lua shows the drawing. See
--- |rubric-mermaid|.

local M = {}

---A drawing of a diagram's text, or why there is none.
---@class rubric.mermaid.Entry
---@field diagram? mermaid_text.Diagram
---@field err? mermaid_text.Error

---What is remembered of a diagram's text.
---@class rubric.mermaid.Drawings
---@field every? rubric.mermaid.Entry the one for every width, when the width makes no difference
---@field by_width table<integer, rubric.mermaid.Entry> else those for the widths asked for
---@field logged table<string, true> the reasons in the log: the same one comes back for other widths

---Drawings remembered before the cache is emptied. An edited diagram is a new text on every
---redraw, and a window that is resized a new width, so the cache must not grow with them.
M.CACHE_SIZE = 64

---Why nothing is drawn without the package.
local NOT_INSTALLED = "mermaid-text.lua is not installed"

---The reason for a diagram that is not drawn because of a bug, not of what is in it.
local FAILED = "cannot draw the diagram"

---The longest line of the list of diagram types in the health check, in characters.
local LIST_WIDTH = 72

---How the package measures text: as Neovim shows it.
---@type mermaid_text.Measure
local MEASURE = {
  chars = function(text)
    return vim.fn.split(text, [[\zs]])
  end,
  width = vim.api.nvim_strwidth,
}

---By the text.
---@type table<string, rubric.mermaid.Drawings>
local cache = {}
---The number of drawings in it.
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

---Forget every drawing.
local function empty_cache()
  cache, cached = {}, 0
end

---Log why a diagram is not drawn.
---@param err mermaid_text.Error
local function log_error(err)
  local log = require("rubric.log")
  if err.kind == "internal" then
    log.error("mermaid: %s: %s", err.message, err.detail)
  elseif err.kind ~= "glyph_width" then
    log.warn("mermaid: %s", err.message)
  elseif not width_logged then
    width_logged = true
    log.warn("mermaid: %s (see 'ambiwidth' and setcellwidths())", err.message)
  end
end

---Draw the diagram `text` with `renderer`, without the cache.
---@param renderer table the module `mermaid_text`
---@param text string
---@param width integer
---@return rubric.mermaid.Entry
local function build(renderer, text, width)
  -- The package throws only on options it does not take, as a later version may do with these.
  ---@type boolean, any, mermaid_text.Error|nil
  local ok, diagram, err = pcall(renderer.render, text, { measure = MEASURE, width = width })
  if not ok then
    return { err = { kind = "internal", message = FAILED, detail = tostring(diagram) } }
  end
  if not diagram then
    return { err = err or { kind = "internal", message = FAILED, detail = "no diagram and no error" } }
  end
  return { diagram = diagram }
end

---The kinds of errors that are about the text or the characters, whatever the width.
---@type table<mermaid_text.ErrorKind, true>
local WIDTHLESS = { unsupported = true, syntax = true, glyph_width = true }

---The drawing of `text` for every width, or nil when the width makes a difference. The package does not
---tell which types fill a width, only that such a drawing is never wider than asked: so one that is
---wider than a single column is of a type that ignores the width.
---@param renderer table the module `mermaid_text`
---@param text string
---@return rubric.mermaid.Entry|nil
local function build_for_every_width(renderer, text)
  local entry = build(renderer, text, 1)
  if entry.diagram and entry.diagram.width > 1 or entry.err and WIDTHLESS[entry.err.kind] then
    return entry
  end
end

---Draw a Mermaid diagram as text. The result is cached by `text`, and by `width` too for a chart, a board
---or another type that fills a width: the others are drawn once for all widths. The reason a text cannot
---be drawn is logged once per text, unless `quiet`. The cache is dropped when the widths of characters change
---('ambiwidth', 'emoji', setcellwidths()): a drawing is laid out by them. No diagram is drawn while the
---box-drawing characters are not one screen cell wide, nor without the package: each of these reasons is
---logged once, not for every text.
---@param text string the diagram's source, its lines joined by "\n"
---@param width integer the screen columns a type that fills a width may take, at least 1
---@param quiet? boolean log no reason: another width may be tried next
---@return mermaid_text.Diagram|nil diagram the same table for the same text and width, while it is cached
---@return string|nil err a short reason when there is no diagram
function M.render(text, width, quiet)
  local renderer, load_error = load_package()
  if not renderer then
    return nil, load_error
  end
  local env = require("rubric.util").cell_env()
  if env ~= cached_env then
    empty_cache()
    cached_env = env
  end
  ---@type rubric.mermaid.Drawings|nil
  local drawings = cache[text]
  local entry = drawings and (drawings.every or drawings.by_width[width])
  if drawings and entry then
    stats.hits = stats.hits + 1
  else
    stats.misses = stats.misses + 1
    if cached >= M.CACHE_SIZE then
      empty_cache()
      drawings = nil
    end
    if not drawings then
      drawings = { every = build_for_every_width(renderer, text), by_width = {}, logged = {} }
      cache[text] = drawings
    end
    entry = drawings.every
    if not entry then
      entry = build(renderer, text, width)
      drawings.by_width[width] = entry
    end
    cached = cached + 1
  end
  if entry.err and not quiet and not drawings.logged[entry.err.message] then
    drawings.logged[entry.err.message] = true
    log_error(entry.err)
  end
  return entry.diagram, entry.err and entry.err.message
end

---How often `render()` found its drawing in the cache, and how often it did not, since `reset()`.
---@return { hits: integer, misses: integer }
function M.stats()
  return { hits = stats.hits, misses = stats.misses }
end

---Forget every cached diagram and the counts of `stats()`.
function M.reset()
  empty_cache()
  stats = { hits = 0, misses = 0 }
end

---`words` as lines of at most LIST_WIDTH characters, separated by commas.
---@param words string[]
---@return string[]
local function wrapped_list(words)
  ---@type string[]
  local lines = {}
  for index, word in ipairs(words) do
    local item = index < #words and word .. "," or word
    local line = lines[#lines]
    if line and #line + 1 + #item <= LIST_WIDTH then
      lines[#lines] = line .. " " .. item
    else
      lines[#lines + 1] = item
    end
  end
  return lines
end

---Report whether the package is there, and the diagram types it draws.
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
  ---@type string[]
  local names = {}
  -- Not a part of the package's documented API: a later version may do without the list.
  for _, kind in ipairs(type(renderer.TYPES) == "table" and renderer.TYPES or {}) do
    names[#names + 1] = kind.name
  end
  if #names > 0 then
    table.sort(names)
    vim.health.info(("%d diagram types:\n%s"):format(#names, table.concat(wrapped_list(names), "\n")))
  end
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
