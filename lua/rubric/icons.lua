---@brief Language icons, from mini.icons or nvim-web-devicons when one is available.
--- Neither plugin is required: without one there is no icon, and nothing fails. mini.icons
--- counts only once its `setup()` ran (it defines the `MiniIcons` global, and the highlight
--- groups of the icons); it is preferred when both plugins are available. mini.icons, once
--- found, stays for the session. nvim-web-devicons stays until mini.icons is loaded and set up:
--- the icons then come from mini.icons. While none is found it is looked for again each time an
--- icon is needed, by what is already loaded; a `require` that fails searches the runtimepath,
--- which is too slow to repeat on every redraw, so it is tried again only when the runtimepath
--- changed. See |rubric-presets|.

local M = {}

---@alias rubric.icons.Provider "mini.icons"|"nvim-web-devicons"

---The icon plugin found, or nil while none is.
---@type rubric.icons.Provider|nil
local found

---The module of the icon plugin found.
---@type any
local module

---The runtimepath at the last `require` of the plugins that found none.
---@type string|nil
local searched

---`mod` when it is a module with the function `fn`.
---@param mod any
---@param fn string
---@return any|nil
local function usable(mod, fn)
  if type(mod) == "table" and type(mod[fn]) == "function" then
    return mod
  end
  return nil
end

---Load the module `name` when it is installed and has the function `fn`.
---@param name string
---@param fn string
---@return any|nil
local function load(name, fn)
  ---@type boolean, any
  local ok, mod = pcall(require, name)
  return ok and usable(mod, fn) or nil
end

---Whether the `setup()` of mini.icons ran: it defines the `MiniIcons` global.
---@return boolean
local function mini_is_set_up()
  -- The global of another plugin is the only sign of its setup: read, never set.
  -- selene: allow(global_usage)
  return rawget(_G, "MiniIcons") ~= nil
end

---The icon plugin the icons come from, or nil when none is available.
---@return rubric.icons.Provider|nil
function M.provider()
  if found == "mini.icons" then
    return found
  end
  -- What is already loaded: no search, so it is cheap enough for every call.
  local mini = mini_is_set_up() and usable(package.loaded["mini.icons"], "get")
  if found and not mini then
    return found
  end
  local devicons = not mini and usable(package.loaded["nvim-web-devicons"], "get_icon_by_filetype")
  local runtimepath = vim.o.runtimepath
  if not mini and not devicons and searched ~= runtimepath then
    mini = load("mini.icons", "get")
    mini = mini_is_set_up() and mini or nil
    devicons = not mini and load("nvim-web-devicons", "get_icon_by_filetype")
    if not mini and not devicons then
      searched = runtimepath
    end
  end
  if mini then
    found, module = "mini.icons", mini
  elseif devicons then
    found, module = "nvim-web-devicons", devicons
  end
  return found
end

---The icon of `filetype` and its highlight group, as the plugin gives them; nil for a filetype
---the plugin has no icon of its own for.
---@param provider rubric.icons.Provider
---@param filetype string
---@return any icon
---@return any hl
local function lookup(provider, filetype)
  if provider == "mini.icons" then
    local icon, hl, is_default = module.get("filetype", filetype)
    if is_default then
      return nil, nil
    end
    return icon, hl
  end
  return module.get_icon_by_filetype(filetype, { default = false })
end

---The icon of the first of `filetypes` the icon plugin has one for. Never throws: an error of
---the plugin gives no icon.
---@param filetypes string[] candidate filetype names, tried in order
---@return string|nil icon
---@return string|nil hl its highlight group, when the plugin gives one
function M.get(filetypes)
  local provider = M.provider()
  if not provider then
    return nil, nil
  end
  for _, filetype in ipairs(filetypes) do
    ---@type boolean, any, any
    local ok, icon, hl = pcall(lookup, provider, filetype)
    if ok and type(icon) == "string" and icon ~= "" then
      return icon, type(hl) == "string" and hl ~= "" and hl or nil
    end
  end
  return nil, nil
end

return M
