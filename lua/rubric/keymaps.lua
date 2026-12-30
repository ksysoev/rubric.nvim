---@brief The keys of the editing helpers, set in the buffers rubric renders.
--- Each helper has a global `<Plug>` mapping, defined in plugin/rubric.lua, and a key in the
--- `keymaps` option: a mapping's left side, or `false` for no key. lua/rubric/attach.lua calls
--- `apply()` when it starts rendering a buffer and after setup(), and `remove()` when it stops.
--- A new helper adds an entry to `M.helpers`, a default and a schema line for `keymaps.<name>` in
--- lua/rubric/config.lua, and its `<Plug>` mapping. A helper on a key that does something
--- without rubric (Enter, `o`, `zl`) names that key as its `key`: its `<Plug>` calls `fallback()` when
--- it has nothing to do. See |rubric-keymaps|.

local M = {}

---@class rubric.keymaps.Helper
---@field plug string the `<Plug>` mapping the key maps to
---@field modes string[] the modes the key is mapped in
---@field desc string what the key does, for the mapping's description
---@field key? string the built-in key the helper stands for, which fallback() feeds
---@field moves? boolean fallback() feeds the key the helper was moved to, when it was, and not `key`; and a key that types text is not mapped in Insert mode

---The editing helpers, by their key in the `keymaps` option.
---@type table<string, rubric.keymaps.Helper>
M.helpers = {
  checkbox = { plug = "<Plug>(rubric-checkbox)", modes = { "n", "x" }, desc = "toggle checkbox" },
  list_enter = {
    plug = "<Plug>(rubric-list-enter)",
    modes = { "i" },
    key = "<CR>",
    desc = "continue list",
  },
  list_below = {
    plug = "<Plug>(rubric-list-below)",
    modes = { "n" },
    key = "o",
    desc = "new list item below",
  },
  list_above = {
    plug = "<Plug>(rubric-list-above)",
    modes = { "n" },
    key = "O",
    desc = "new list item above",
  },
  table_next = {
    plug = "<Plug>(rubric-table-next)",
    modes = { "n", "i" },
    key = "<Tab>",
    moves = true,
    desc = "next table cell",
  },
  table_prev = {
    plug = "<Plug>(rubric-table-prev)",
    modes = { "n", "i" },
    key = "<S-Tab>",
    moves = true,
    desc = "previous table cell",
  },
  scroll_left = {
    plug = "<Plug>(rubric-scroll-left)",
    modes = { "n" },
    key = "zh",
    desc = "scroll wide block left",
  },
  scroll_right = {
    plug = "<Plug>(rubric-scroll-right)",
    modes = { "n" },
    key = "zl",
    desc = "scroll wide block right",
  },
  mermaid = { plug = "<Plug>(rubric-mermaid)", modes = { "n" }, desc = "open Mermaid diagram" },
}

---@class rubric.keymaps.Applied
---@field name string the helper's key in the `keymaps` option
---@field mode string
---@field lhs string the key as Neovim keeps it: with `<leader>` as it was when the key was set
---@field raw? string the key in the bytes Neovim reads, to find a global mapping of it
---@field plug string the right side `apply()` gave it

---The mappings `apply()` set, by buffer.
---@type table<integer, rubric.keymaps.Applied[]>
local applied = {}

---The keys whose mapping failed and was reported, so each is reported once.
---@type table<string, boolean>
local reported = {}

---The buffers whose keys are set when Neovim has started, see apply().
---@type table<integer, boolean>
local waiting = {}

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

---The private `<Plug>` mapping that fallback() feeds to run the global mapping of a helper's key.
---@param name string the helper's key in the `keymaps` option
---@return string
local function fallback_plug(name)
  return ("<Plug>(rubric-fallback-%s)"):format(name)
end

---The private `<Plug>` mapping for the key itself in a copied mapping, see copy_map().
---@param name string the helper's key in the `keymaps` option
---@return string
local function key_plug(name)
  return ("<Plug>(rubric-key-%s)"):format(name)
end

---Where the key `raw` ends at the start of `keys`, as in `imap <CR> <CR>!`: Vim does not map that
---key again, the rest it does.
---@param keys string spelled as in a mapping (`<CR>`)
---@param raw string the key as Neovim reads it
---@return integer|nil len the length of the key in `keys`; nil when they do not start with it
local function own_key_end(keys, raw)
  for len = 1, #keys do
    if termcodes(keys:sub(1, len)) == raw then
      return len
    end
  end
  return nil
end

---What a copied expression mapping returned, with its own key at the start, which Vim does not
---map again, replaced by the private `<Plug>` mapping for it. Called by the copy (copy_map()).
---@param name string the helper's key in the `keymaps` option
---@param raw string the key as Neovim reads it
---@param spelled boolean the keys are spelled as in a mapping; else they are as Neovim reads them
---@param keys any what the mapping returned
---@return any
function M.own_key(name, raw, spelled, keys)
  if type(keys) ~= "string" then
    return keys
  end
  if spelled then
    local len = own_key_end(keys, raw)
    return len and key_plug(name) .. keys:sub(len + 1) or keys
  end
  return vim.startswith(keys, raw) and termcodes(key_plug(name)) .. keys:sub(#raw + 1) or keys
end

---Set a copy of the global mapping `map` on the key `lhs`, in `mode` only. The copy does all
---the mapping does, whatever its kind (an expression, a Lua function). Its own key at the start
---of its right side stays the built-in key: `name` names the private `<Plug>` mapping for it.
---@param map table<string, any> a mapping as maparg() gives it
---@param lhs string
---@param mode string
---@param name string the helper's key in the `keymaps` option, or another name
---@return boolean ok
function M.copy_map(map, lhs, mode, name)
  local copy = vim.deepcopy(map)
  if map.noremap == 0 then
    -- Under another key the right side would be mapped from its start, back to rubric's key.
    if not pcall(vim.api.nvim_set_keymap, mode, key_plug(name), map.lhs, { noremap = true }) then
      return false
    end
    local spelled = map.replace_keycodes == 1
    if map.expr == 1 and map.callback then
      copy.callback = function()
        return M.own_key(name, map.lhsraw, spelled, map.callback())
      end
    elseif map.expr == 1 then
      -- Still an expression of the script that made the mapping, with its `s:` functions.
      copy.rhs = ("v:lua.require'rubric.keymaps'.own_key('%s', \"%s\", v:%s, (%s))"):format(
        name,
        map.lhsraw:gsub(".", function(char)
          return ("\\x%02x"):format(char:byte())
        end),
        spelled and "true" or "false",
        map.rhs
      )
    elseif map.rhs then
      local len = own_key_end(map.rhs, map.lhsraw)
      copy.rhs = len and key_plug(name) .. map.rhs:sub(len + 1) or map.rhs
    end
  end
  copy.lhs = lhs
  copy.lhsraw = termcodes(lhs)
  copy.lhsrawalt = nil
  return (pcall(vim.fn.mapset, mode, false, copy))
end

---Whether a key starts with a character that is text in Insert mode, as `<leader>` mostly does.
---@param raw string|nil the key as Neovim reads it
---@return boolean
local function types_text(raw)
  local byte = raw and raw:byte() or 0
  -- 0x7f is <BS> in some terminals, 0x80 starts a special key; from 0xc2 on UTF-8 characters.
  return (byte >= 0x20 and byte < 0x7f) or byte >= 0xc2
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

---Set the keys of the buffers that wait for it, once Neovim has started and the plugins set up
---at startup have set their mappings: with a UI those run up to the callbacks scheduled at
---UIEnter (lazy.nvim's VeryLazy), without one up to VimEnter.
local function apply_after_startup()
  local function flush()
    vim.schedule(function()
      local bufs = waiting
      waiting = {}
      for buf in pairs(bufs) do
        if vim.api.nvim_buf_is_valid(buf) then
          M.apply(buf)
        end
      end
    end)
  end
  vim.api.nvim_create_autocmd("VimEnter", {
    once = true,
    desc = "rubric.nvim: set the keys of the editing helpers after startup",
    callback = function()
      if #vim.api.nvim_list_uis() == 0 then
        flush()
      else
        vim.api.nvim_create_autocmd("UIEnter", { once = true, callback = flush })
      end
    end,
  })
end

---Remove the keys `apply()` set in `buf`. Does nothing when it has none. A key the user mapped
---to something else since is left alone.
---@param buf integer
function M.remove(buf)
  waiting[buf] = nil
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
---and the others are still set. While Neovim starts no key is set: a plugin set up at startup
---that looks for a mapping of Enter before it sets its own would find rubric's. The keys are
---set when startup is over, unless remove() came first.
---@param buf integer
function M.apply(buf)
  M.remove(buf)
  if vim.v.vim_did_enter == 0 then
    if next(waiting) == nil then
      apply_after_startup()
    end
    waiting[buf] = true
    return
  end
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
          local own = buffer_map(buf, mode, lhs) or {}
          if mode == "i" and helper.moves and types_text(own.lhsraw) then
            vim.keymap.del(mode, own.lhs, { buffer = buf })
          else
            maps[#maps + 1] = { name = name, mode = mode, lhs = own.lhs or lhs, raw = own.lhsraw, plug = helper.plug }
          end
        end
      end
    end
  end
  applied[buf] = maps
end

---The mapping apply() set in the current buffer for the helper `name`, in the current mode.
---@param name string the helper's key in the `keymaps` option
---@return rubric.keymaps.Applied|nil
local function applied_map(name)
  -- Replace mode has the mappings of Insert mode.
  local mode = vim.api.nvim_get_mode().mode:sub(1, 1) == "n" and "n" or "i"
  for _, entry in ipairs(applied[vim.api.nvim_get_current_buf()] or {}) do
    if entry.name == name and entry.mode == mode then
      return entry
    end
  end
  return nil
end

---The global mapping of the key of `map` in its mode. It is looked up when the key is pressed: a
---plugin loaded later may have set it after rubric's.
---@param map rubric.keymaps.Applied
---@return table<string, any>|nil global as maparg() gives it; nil when the key has none
local function global_map(map)
  for _, global in ipairs(vim.api.nvim_get_keymap(map.mode)) do
    local same = map.raw ~= nil and (global.lhsraw == map.raw or global.lhsrawalt == map.raw)
    -- A global mapping to the helper itself would only come back here.
    if same and global.rhs ~= map.plug then
      return global
    end
  end
  return nil
end

---The global mapping, in the current mode, of the key rubric set in the current buffer for the
---helper `name`: what fallback() runs.
---@param name string the helper's key in the `keymaps` option
---@return table<string, any>|nil map as maparg() gives it; nil when there is none
function M.other_mapping(name)
  local map = applied_map(name)
  return map and global_map(map)
end

---Do what the key of the helper `name` does without rubric, in the current buffer: run a global
---mapping of the key rubric set in the buffer, else the helper's built-in key. The keys are fed
---before any typed ahead, and nothing else is: a command that waits for a key gets the next one
---typed. Called by the helper's `<Plug>` mapping when it has nothing to do. A global mapping
---that calls the `<Plug>` back comes here again, without end.
---@param name string the helper's key in the `keymaps` option
function M.fallback(name)
  local helper = M.helpers[name]
  local map = applied_map(name)
  local global = map and global_map(map)
  local plug
  if map and global and M.copy_map(global, fallback_plug(name), map.mode, name) then
    plug = fallback_plug(name)
  end

  -- Fed last, so read first: the keys are the one Normal mode command of CTRL-O in Insert mode,
  -- as the helper was.
  local now = vim.api.nvim_get_mode().mode
  local keys = now:sub(1, 2) == "ni" and termcodes("<C-o>") or ""
  if now:sub(1, 1) == "n" and vim.v.count > 0 then
    keys = keys .. tostring(vim.v.count)
  end
  if plug then
    vim.api.nvim_feedkeys(termcodes(plug), "im", false)
  else
    -- The built-in key, also for a helper moved to another key, unless it is to act as that one.
    local key = helper.moves and map and map.raw or termcodes(helper.key --[[@as string]])
    if (now == "i" or now == "R" or now == "Rv") and vim.fn.pumvisible() == 0 then
      -- A typed key expands the abbreviation before the cursor, a fed one does not: CTRL-]
      -- does. With the popup menu it would end the completion, and after CTRL-X it starts one.
      key = termcodes("<C-]>") .. key
    end
    vim.api.nvim_feedkeys(key, "in", false)
  end
  if keys ~= "" then
    vim.api.nvim_feedkeys(keys, "in", false)
  end
end

return M
