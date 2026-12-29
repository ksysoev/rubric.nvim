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

---What is remembered of a diagram's text at a width: the drawing, or why there is none.
---@class rubric.mermaid.Entry
---@field diagram? mermaid_text.Diagram
---@field err? string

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

---By the width asked for and the text.
---@type table<string, rubric.mermaid.Entry>
local cache = {}
local cached = 0
---The reasons in the log, each with the text it is about: a text is drawn again for another width, and
---its reason is logged once. Emptied with the cache.
---@type table<string, true>
local logged = {}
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
  cache, cached, logged = {}, 0, {}
end

---Why `err` of the package leaves the diagram `text` undrawn, for the user; logged.
---@param text string
---@param err mermaid_text.Error
---@return string
local function reason_of(text, err)
  local key = err.message .. "\n" .. text
  if logged[key] then
    return err.message
  end
  logged[key] = true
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
---@param width integer
---@return rubric.mermaid.Entry
local function build(renderer, text, width)
  -- The package throws only on options it does not take, as a later version may do with these.
  ---@type boolean, any, mermaid_text.Error|nil
  local ok, diagram, err = pcall(renderer.render, text, { measure = MEASURE, width = width })
  if not ok then
    return { err = reason_of(text, { kind = "internal", message = FAILED, detail = tostring(diagram) }) }
  end
  if not diagram then
    err = err or { kind = "internal", message = FAILED, detail = "no diagram and no error" }
    return { err = reason_of(text, err) }
  end
  return { diagram = diagram }
end

---Draw a Mermaid diagram as text. The result is cached by `text` and `width`: a chart, a board or
---another type that fills a width is fitted to it, the others ignore it, and the package does not tell
---which is which. The reason a text cannot be drawn is logged once per text. The cache is dropped when the widths
---of characters change ('ambiwidth', 'emoji', setcellwidths()): a drawing is laid out by them. No
---diagram is drawn while the box-drawing characters are not one screen cell wide, nor without the
---package: each of these reasons is logged once, not for every text.
---@param text string the diagram's source, its lines joined by "\n"
---@param width integer the screen columns a type that fills a width may take, at least 1
---@return mermaid_text.Diagram|nil diagram the same table for the same text and width, while it is cached
---@return string|nil err a short reason when there is no diagram
function M.render(text, width)
  local renderer, load_error = load_package()
  if not renderer then
    return nil, load_error
  end
  local env = require("rubric.util").cell_env()
  if env ~= cached_env then
    empty_cache()
    cached_env = env
  end
  local key = width .. "\n" .. text
  local entry = cache[key]
  if entry then
    stats.hits = stats.hits + 1
  else
    stats.misses = stats.misses + 1
    if cached >= M.CACHE_SIZE then
      empty_cache()
    end
    entry = build(renderer, text, width)
    cache[key] = entry
    cached = cached + 1
  end
  return entry.diagram, entry.err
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
