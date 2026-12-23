---@brief The keys of the editing helpers, set in the buffers rubric renders.
--- Each helper has a global `<Plug>` mapping, defined in plugin/rubric.lua, and a key in the
--- `keymaps` option: a mapping's left side, or `false` for no key. lua/rubric/attach.lua calls
--- `apply()` when it starts rendering a buffer and after setup(), and `remove()` when it stops.
--- A new helper adds an entry to `M.helpers`, a default and a schema line for `keymaps.<name>` in
--- lua/rubric/config.lua, and its `<Plug>` mapping. A helper on a key that does something
--- without rubric (Enter, `o`) is a `wrap` helper: its `<Plug>` calls `fallback()` when it has
--- nothing to do. See |rubric-keymaps|.

local M = {}

---@class rubric.keymaps.Helper
---@field plug string the `<Plug>` mapping the key maps to
---@field modes string[] the modes the key is mapped in
---@field desc string what the key does, for the mapping's description
---@field wrap? boolean the key is set over a mapping the buffer has on it, which fallback() runs
---@field key? string the built-in key of a `wrap` helper, for fallback()

---The editing helpers, by their key in the `keymaps` option.
---@type table<string, rubric.keymaps.Helper>
M.helpers = {
  checkbox = { plug = "<Plug>(rubric-checkbox)", modes = { "n", "x" }, desc = "toggle checkbox" },
  list_enter = {
    plug = "<Plug>(rubric-list-enter)",
    modes = { "i" },
    wrap = true,
    key = "<CR>",
    desc = "continue list",
  },
  list_below = {
    plug = "<Plug>(rubric-list-below)",
    modes = { "n" },
    wrap = true,
    key = "o",
    desc = "new list item below",
  },
  list_above = {
    plug = "<Plug>(rubric-list-above)",
    modes = { "n" },
    wrap = true,
    key = "O",
    desc = "new list item above",
  },
}

---@class rubric.keymaps.Applied
---@field name string the helper's key in the `keymaps` option
---@field mode string
---@field lhs string the key as Neovim keeps it: with `<leader>` as it was when the key was set
---@field raw? string the key in the bytes Neovim reads, to find a global mapping of it
---@field plug string the right side `apply()` gave it
---@field saved? table<string, any> the buffer-local mapping the key had, as maparg() gives it
---@field fallback? string the private `<Plug>` mapping that runs `saved`

---The mappings `apply()` set, by buffer.
---@type table<integer, rubric.keymaps.Applied[]>
local applied = {}

---The keys whose mapping failed and was reported, so each is reported once.
---@type table<string, boolean>
local reported = {}

---The fallbacks whose mapping may be calling the helper back, by buffer and helper: a call of
---the helper now gets the built-in key.
---@type table<string, boolean>
local falling = {}

---How many fallbacks ran a mapping since Neovim last waited for a key, by buffer and helper.
---@type table<string, integer>
local rounds = {}

---More fallbacks than this without a wait for a key are a loop: a mapping that calls the helper
---back in a way `falling` does not see.
local MAX_ROUNDS = 200

---@param keys string
---@return string
local function termcodes(keys)
  return vim.api.nvim_replace_termcodes(keys, true, true, true)
end

---The buffer-local mapping of `lhs` in `mode` of `buf`, as maparg() gives it.
---@param buf integer
---@param mode string
---@param lhs string
---@return table<string, any>|nil map nil when the buffer has no mapping of its own on the key
local function buffer_map(buf, mode, lhs)
  -- maparg() reads the current buffer, and knows the key in any spelling.
  local ok, map = pcall(vim.api.nvim_buf_call, buf, function()
    return vim.fn.maparg(lhs, mode, false, true)
  end)
  if not ok or type(map) ~= "table" or map.buffer ~= 1 then
    return nil
  end
  return map
end

---The right side of the buffer-local mapping of `lhs` in `mode` of `buf`. A mapping to a Lua
---function has "".
---@param buf integer
---@param mode string
---@param lhs string
---@return string|nil rhs nil when the buffer has no mapping of its own on the key
local function buffer_rhs(buf, mode, lhs)
  local map = buffer_map(buf, mode, lhs)
  if not map then
    return nil
  end
  return map.rhs or ""
end

---The private `<Plug>` mapping that fallback() feeds to run the mapping a helper's key had.
---@param name string the helper's key in the `keymaps` option
---@return string
local function fallback_plug(name)
  return ("<Plug>(rubric-fallback-%s)"):format(name)
end

---Set a copy of the mapping `map` on the key `lhs`, in `mode` only: in `buf`, or globally
---without one. The copy does all the mapping does, whatever its kind (an expression, a Lua
---function).
---@param map table<string, any> a mapping as maparg() gives it
---@param lhs string
---@param mode string
---@param buf? integer
---@return boolean ok
local function copy_map(map, lhs, mode, buf)
  local copy = vim.deepcopy(map)
  copy.lhs = lhs
  copy.lhsraw = termcodes(lhs)
  copy.lhsrawalt = nil
  copy.buffer = buf and 1 or 0
  local function set()
    vim.fn.mapset(mode, false, copy)
  end
  if buf then
    return (pcall(vim.api.nvim_buf_call, buf, set))
  end
  return (pcall(set))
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

---Remove the keys `apply()` set in `buf`, and put back the mappings they were set over. Does
---nothing when it has none. A key the user mapped to something else since is left alone.
---@param buf integer
function M.remove(buf)
  for _, map in ipairs(applied[buf] or {}) do
    if vim.api.nvim_buf_is_valid(buf) then
      if buffer_rhs(buf, map.mode, map.lhs) == map.plug then
        -- The buffer may be unloading.
        pcall(vim.keymap.del, map.mode, map.lhs, { buffer = buf })
        if map.saved then
          pcall(vim.api.nvim_buf_call, buf, function()
            vim.fn.mapset(map.mode, false, map.saved)
          end)
        end
      end
      if map.fallback then
        pcall(vim.keymap.del, map.mode, map.fallback, { buffer = buf })
      end
    end
  end
  applied[buf] = nil
end

---Set the keys of the `keymaps` option in `buf`, in place of the ones set before. A key the
---buffer has a mapping of its own on is left alone, except by a `wrap` helper: its key is set
---over the mapping, which is kept for fallback() and remove(). A key that cannot be mapped is
---reported, and the others are still set.
---@param buf integer
function M.apply(buf)
  M.remove(buf)
  local keymaps = require("rubric.config").get().keymaps
  local maps = {}
  for name, helper in pairs(M.helpers) do
    local lhs = keymaps[name]
    if type(lhs) == "string" and lhs ~= "" then
      for _, mode in ipairs(helper.modes) do
        local before = buffer_map(buf, mode, lhs)
        local rhs = before and (before.rhs or "")
        -- A mapping of the buffer's own to something else is the user's: it stays, under the
        -- key of a helper that falls back to it.
        local saved = helper.wrap and rhs ~= nil and rhs ~= helper.plug and before or nil
        if rhs == nil or rhs == helper.plug or saved then
          -- `remap`: the right side is a mapping itself.
          local opts = { buffer = buf, remap = true, desc = "Rubric: " .. helper.desc }
          local ok, err = pcall(vim.keymap.set, mode, lhs, helper.plug, opts)
          if not ok then
            report(name, lhs, err)
            break
          end
          -- `<leader>` is read when the key is set: keep the key itself, so remove() finds
          -- it after a change of `mapleader`.
          local own = buffer_map(buf, mode, lhs) or {}
          ---@type rubric.keymaps.Applied
          local map = { name = name, mode = mode, lhs = own.lhs or lhs, raw = own.lhsraw, plug = helper.plug }
          if saved then
            map.saved = saved
            local plug = fallback_plug(name)
            map.fallback = copy_map(saved, plug, mode, buf) and plug or nil
          end
          maps[#maps + 1] = map
        end
      end
    end
  end
  applied[buf] = maps
end

---The global mapping of the key of `map` in its mode, copied to a private `<Plug>` mapping. It
---is looked up when the key is pressed: a plugin loaded later may have set it after rubric's.
---@param map rubric.keymaps.Applied
---@return string|nil plug the `<Plug>` mapping to feed; nil when the key has no global mapping
local function global_fallback(map)
  for _, global in ipairs(vim.api.nvim_get_keymap(map.mode)) do
    local same = map.raw ~= nil and (global.lhsraw == map.raw or global.lhsrawalt == map.raw)
    -- A global mapping to the helper itself would only come back here.
    if same and global.rhs ~= map.plug then
      local plug = fallback_plug(map.name)
      return copy_map(global, plug, map.mode) and plug or nil
    end
  end
  return nil
end

---The keys that call `M.fallen(id, step)` when they are read.
---@param id string
---@param step string
---@return string
local function marker(id, step)
  return termcodes(("<Cmd>lua require('rubric.keymaps').fallen('%s', '%s')<CR>"):format(id, step))
end

---Follow the keys fallback() fed, to know when a call of the helper comes from the mapping it
---ran. Called by the keys of marker(), which fallback() feeds around the mapping.
---@param id string the buffer and the helper, as fallback() names them
---@param step string "mapped": the mapping has run; "typed": the keys typed ahead are read,
---the ones the mapping fed after them follow; "done": those are read too
function M.fallen(id, step)
  if step == "typed" then
    falling[id] = true
    vim.api.nvim_feedkeys(marker(id, "done"), "n", false)
  else
    falling[id] = nil
  end
end

---Do what the key of the `wrap` helper `name` does without rubric, in the current buffer: run
---the buffer-local mapping rubric's key was set over, else a global mapping of the key, else the
---built-in key. The keys are fed before any typed ahead. Called by the helper's `<Plug>` mapping
---when it has nothing to do. A mapping that calls the `<Plug>` back gets the built-in key.
---@param name string the helper's key in the `keymaps` option
function M.fallback(name)
  local helper = M.helpers[name]
  local buf = vim.api.nvim_get_current_buf()
  local mode = helper.modes[1]
  ---@type rubric.keymaps.Applied|nil
  local map
  for _, entry in ipairs(applied[buf] or {}) do
    if entry.name == name and entry.mode == mode then
      map = entry
    end
  end

  local id = ("%d:%s"):format(buf, name)
  local plug
  -- When the mapping fed below called the helper again, the loop ends here.
  if map and not falling[id] and (rounds[id] or 0) < MAX_ROUNDS then
    plug = map.fallback or global_fallback(map)
  end
  if plug then
    falling[id] = true
    rounds[id] = (rounds[id] or 0) + 1
    -- Fed keys are read before scheduled callbacks run: this is for keys that were dropped.
    vim.schedule(function()
      falling[id] = nil
      rounds[id] = nil
    end)
    -- The mapping may feed the helper's `<Plug>`, before the keys typed ahead or after them.
    -- Those keys are not the mapping's: a key typed ahead runs the mapping again.
    vim.api.nvim_feedkeys(marker(id, "typed"), "n", false)
    vim.api.nvim_feedkeys(marker(id, "mapped"), "in", false)
    vim.api.nvim_feedkeys(termcodes(plug), "im", false)
  else
    -- A key the helper was moved to does what that key does when it is not mapped.
    local keys = termcodes(map and map.lhs or helper.key --[[@as string]])
    local now = vim.api.nvim_get_mode().mode
    if (now == "i" or now == "R" or now == "Rv") and vim.fn.pumvisible() == 0 then
      -- A typed key expands the abbreviation before the cursor, a fed one does not: CTRL-]
      -- does. With the popup menu it would end the completion, and after CTRL-X it starts one.
      keys = termcodes("<C-]>") .. keys
    end
    vim.api.nvim_feedkeys(keys, "in", false)
  end
  if mode == "n" and vim.v.count > 0 then
    vim.api.nvim_feedkeys(tostring(vim.v.count), "in", false)
  end
end

return M
