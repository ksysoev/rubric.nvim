---@brief Language icons, from mini.icons or nvim-web-devicons when one is installed.
--- Neither plugin is required: without one there is no icon, and nothing fails. The plugin is
--- looked for once per session, the first time an icon is needed: a `require` that fails
--- searches the runtimepath, which is too slow to repeat on every redraw. mini.icons is
--- preferred when both are installed. See |rubric-presets|.

local M = {}

---@alias rubric.icons.Provider "mini.icons"|"nvim-web-devicons"

---The icon plugin found (false: none), or nil before the first lookup.
---@type rubric.icons.Provider|false|nil
local found

---The module of the icon plugin found.
---@type any
local module

---Load the module `name` when it is installed and has the function `fn`.
---@param name string
---@param fn string
---@return any|nil
local function load(name, fn)
  ---@type boolean, any
  local ok, mod = pcall(require, name)
  if ok and type(mod) == "table" and type(mod[fn]) == "function" then
    return mod
  end
  return nil
end

---The icon plugin the icons come from, or nil when none is installed.
---@return rubric.icons.Provider|nil
function M.provider()
  if found == nil then
    found = false
    local mini = load("mini.icons", "get")
    local devicons = not mini and load("nvim-web-devicons", "get_icon_by_filetype") or nil
    if mini then
      found, module = "mini.icons", mini
    elseif devicons then
      found, module = "nvim-web-devicons", devicons
    end
  end
  return found or nil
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
