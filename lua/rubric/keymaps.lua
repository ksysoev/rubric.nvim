---@brief The keys of the editing helpers, set in the buffers rubric renders.
--- Each helper has a global `<Plug>` mapping, defined in plugin/rubric.lua, and a key in the
--- `keymaps` option: a mapping's left side, or `false` for no key. lua/rubric/attach.lua calls
--- `apply()` when it starts rendering a buffer and after setup(), and `remove()` when it stops.
--- A new helper adds an entry to `M.helpers`, a default and a schema line for `keymaps.<name>` in
--- lua/rubric/config.lua, and its `<Plug>` mapping. See |rubric-keymaps|.

local M = {}

---@class rubric.keymaps.Helper
---@field plug string the `<Plug>` mapping the key maps to
---@field modes string[] the modes the key is mapped in
---@field desc string what the key does, for the mapping's description

---The editing helpers, by their key in the `keymaps` option.
---@type table<string, rubric.keymaps.Helper>
M.helpers = {
  checkbox = { plug = "<Plug>(rubric-checkbox)", modes = { "n", "x" }, desc = "toggle checkbox" },
}

---@class rubric.keymaps.Applied
---@field modes string[]
---@field lhs string

---The mappings `apply()` set, by buffer.
---@type table<integer, rubric.keymaps.Applied[]>
local applied = {}

---Remove the keys `apply()` set in `buf`. Does nothing when it has none.
---@param buf integer
function M.remove(buf)
  for _, map in ipairs(applied[buf] or {}) do
    -- The buffer may be unloading, or the user may have deleted the mapping.
    pcall(vim.keymap.del, map.modes, map.lhs, { buffer = buf })
  end
  applied[buf] = nil
end

---Set the keys of the `keymaps` option in `buf`, in place of the ones set before.
---@param buf integer
function M.apply(buf)
  M.remove(buf)
  local keymaps = require("rubric.config").get().keymaps
  local maps = {}
  for name, helper in pairs(M.helpers) do
    local lhs = keymaps[name]
    if type(lhs) == "string" and lhs ~= "" then
      -- `remap`: the right side is a mapping itself.
      vim.keymap.set(helper.modes, lhs, helper.plug, { buffer = buf, remap = true, desc = "Rubric: " .. helper.desc })
      maps[#maps + 1] = { modes = helper.modes, lhs = lhs }
    end
  end
  applied[buf] = maps
end

return M
