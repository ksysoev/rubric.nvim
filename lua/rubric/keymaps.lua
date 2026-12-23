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
---@field mode string
---@field lhs string the key as Neovim keeps it: with `<leader>` as it was when the key was set
---@field plug string the right side `apply()` gave it

---The mappings `apply()` set, by buffer.
---@type table<integer, rubric.keymaps.Applied[]>
local applied = {}

---The keys whose mapping failed and was reported, so each is reported once.
---@type table<string, boolean>
local reported = {}

---The right side of the buffer-local mapping of `lhs` in `mode` of `buf`. A mapping to a Lua
---function has "".
---@param buf integer
---@param mode string
---@param lhs string
---@return string|nil rhs nil when the buffer has no mapping of its own on the key
---@return string|nil resolved the mapping's left side as Neovim keeps it, with `<leader>` replaced
local function buffer_rhs(buf, mode, lhs)
  -- maparg() reads the current buffer, and knows the key in any spelling.
  local ok, map = pcall(vim.api.nvim_buf_call, buf, function()
    return vim.fn.maparg(lhs, mode, false, true)
  end)
  if not ok or type(map) ~= "table" or map.buffer ~= 1 then
    return nil
  end
  return map.rhs or "", map.lhs
end

---Tell the user, once per key, that the key of the helper `name` could not be mapped.
---@param name string the helper's key in the `keymaps` option
---@param lhs string
---@param err any what vim.keymap.set() threw
local function report(name, lhs, err)
  require("rubric.log").error("keymaps.%s: cannot map %s: %s", name, lhs, tostring(err))
  if reported[lhs] then
    return
  end
  reported[lhs] = true
  local util = require("rubric.util")
  local msg = ('keymaps.%s: cannot map "%s": %s'):format(name, lhs, util.error_message(err))
  util.notify(msg, vim.log.levels.ERROR)
end

---Remove the keys `apply()` set in `buf`. Does nothing when it has none. A key the user mapped
---to something else since is left alone.
---@param buf integer
function M.remove(buf)
  for _, map in ipairs(applied[buf] or {}) do
    if vim.api.nvim_buf_is_valid(buf) and buffer_rhs(buf, map.mode, map.lhs) == map.plug then
      -- The buffer may be unloading.
      pcall(vim.keymap.del, map.mode, map.lhs, { buffer = buf })
    end
  end
  applied[buf] = nil
end

---Set the keys of the `keymaps` option in `buf`, in place of the ones set before. A key the
---buffer has a mapping of its own on is left alone. A key that cannot be mapped is reported,
---and the others are still set.
---@param buf integer
function M.apply(buf)
  M.remove(buf)
  local keymaps = require("rubric.config").get().keymaps
  local maps = {}
  for name, helper in pairs(M.helpers) do
    local lhs = keymaps[name]
    if type(lhs) == "string" and lhs ~= "" then
      for _, mode in ipairs(helper.modes) do
        local rhs = buffer_rhs(buf, mode, lhs)
        -- A mapping of the buffer's own to something else is the user's: it stays.
        if rhs == nil or rhs == helper.plug then
          -- `remap`: the right side is a mapping itself.
          local opts = { buffer = buf, remap = true, desc = "Rubric: " .. helper.desc }
          local ok, err = pcall(vim.keymap.set, mode, lhs, helper.plug, opts)
          if not ok then
            report(name, lhs, err)
            break
          end
          -- `<leader>` is read when the key is set: keep the key itself, so remove() finds
          -- it after a change of `mapleader`.
          local _, resolved = buffer_rhs(buf, mode, lhs)
          maps[#maps + 1] = { mode = mode, lhs = resolved or lhs, plug = helper.plug }
        end
      end
    end
  end
  applied[buf] = maps
end

return M
