---@brief Scrolling what is wider than the window with the mouse: the horizontal wheel over a block of
--- the scroll view (lua/rubric/scroll.lua), and clicks and drags on its scroll bar. See
--- |rubric-scroll-mouse|.
---
--- Neovim runs the mappings of the current buffer for a mouse event, not those of the buffer under the
--- pointer. So the current buffer has the mappings, rendered or not, as long as a window of the tab
--- page shows a block that is cut; no other buffer has them (update()). Over anything but such a block
--- they do what the key does without rubric: they run a global mapping of it, else the key itself.
---
--- They are expression mappings, so that this key is run as if it was typed. Neovim allows no drawing
--- while it evaluates one, so to scroll it gives a `<Plug>` mapping, which does it right after. Its
--- right side is a function: the characters of a `<Cmd>` would reach the functions of vim.on_key(),
--- which lua/rubric/topline.lua goes by.

local M = {}

local SCROLL_PLUG = "<Plug>(rubric-mouse-scroll)"

---The modes the mappings are for: all but the command line, where Neovim ignores these keys.
local MODES = { "n", "x", "s", "o", "i", "t" }

---The keys, without their brackets. Neovim numbers the events of a double click and those after it.
---@type table<string, "left"|"right"|"press"|"drag"|"release">
local KEYS = { ScrollWheelLeft = "left", ScrollWheelRight = "right" }
for _, clicks in ipairs({ "", "2-", "3-", "4-" }) do
  KEYS[clicks .. "LeftMouse"] = "press"
  KEYS[clicks .. "LeftDrag"] = "drag"
  KEYS[clicks .. "LeftRelease"] = "release"
end

---The buffer that has the mappings.
---@type integer|nil
local mapped

---Whether an update() is scheduled.
local pending = false

---What the button is held on since it was pressed on a scroll bar: the thumb, or something else.
---@class rubric.mouse.Held
---@field thumb rubric.mouse.Thumb|nil

---@class rubric.mouse.Thumb
---@field buf integer
---@field anchor integer the block's, see lua/rubric/scroll.lua
---@field column integer the screen column it was pressed at
---@field before integer the columns of the track before it then
---@field free integer the columns it can move by
---@field offset integer how far the block was scrolled then
---@field furthest integer

---@type rubric.mouse.Held|nil
local held

---What SCROLL_PLUG is to do: scroll a block of a buffer to an offset; nil for nothing.
---@type { buf: integer, anchor: integer, offset: integer }|nil
local wish

---The block under the pointer, in a window that wraps its lines.
---@class rubric.mouse.Target
---@field buf integer
---@field drawn rubric.scroll.Drawn
---@field column integer|nil the column of its scroll bar the pointer is on, 0-based; nil beside the bar

---@return rubric.mouse.Target|nil
local function target()
  -- Its `line` is a row of the buffer, also with the pointer on virtual lines: go by the screen line.
  local pointer = vim.fn.getmousepos()
  local win = pointer.winid
  if win == 0 or not vim.wo[win].wrap then
    return nil
  end
  local buf, scroll = vim.api.nvim_win_get_buf(win), require("rubric.scroll")
  if not scroll.is_cut(buf) then
    return nil
  end
  local info = vim.fn.getwininfo(win)[1]
  -- The top and the left one of the 8 parts of a border.
  local border = vim.api.nvim_win_get_config(win).border
  local function thickness(part)
    local sign = type(border) == "table" and border[part] or ""
    return (type(sign) == "table" and sign[1] or sign) ~= "" and 1 or 0
  end
  local line = pointer.winrow - 1 - thickness(2) - info.winbar
  local column = pointer.wincol - 1 - thickness(8)
  if line < 0 or line >= info.height or column < 0 or column >= info.width then
    return nil
  end
  local drawn, bar = scroll.block_at(win, line)
  if not drawn then
    return nil
  end
  column = column - info.textoff - drawn.indent
  return { buf = buf, drawn = drawn, column = bar and column >= 0 and column < drawn.width and column or nil }
end

---Press the button on a scroll bar.
---@param on rubric.mouse.Target
---@param column integer of the bar
local function press(on, column)
  local drawn = on.drawn
  local before, thumb, free = require("rubric.cut").thumb({
    offset = drawn.offset,
    width = drawn.width,
    total = drawn.width + drawn.furthest,
  })
  held = {}
  local step = require("rubric.scroll").STEP
  ---@type integer
  local by
  if column == 0 then
    by = -step
  elseif column == drawn.width - 1 then
    by = step
  elseif column - 1 < before then
    by = -drawn.width
  elseif column - 1 >= before + thumb then
    by = drawn.width
  else
    held.thumb = {
      buf = on.buf,
      anchor = drawn.anchor,
      column = vim.fn.getmousepos().screencol,
      before = before,
      free = free,
      offset = drawn.offset,
      furthest = drawn.furthest,
    }
    return
  end
  wish = { buf = on.buf, anchor = drawn.anchor, offset = drawn.offset + by }
end

---Move the thumb with the pointer, wherever that is.
---@param thumb rubric.mouse.Thumb
local function drag(thumb)
  local by = vim.fn.getmousepos().screencol - thumb.column
  -- Back where it was pressed the block is as it was: its offset may be between those of two columns.
  local offset = by == 0 and thumb.offset or math.floor((thumb.before + by) * thumb.furthest / thumb.free + 0.5)
  wish = { buf = thumb.buf, anchor = thumb.anchor, offset = offset }
end

---Handle a mouse event.
---@param event "left"|"right"|"press"|"drag"|"release"
---@return boolean handled false when it is not for rubric
local function handle(event)
  wish = nil
  if event == "drag" or event == "release" then
    if not held then
      return false
    end
    if event == "release" then
      held = nil
    elseif held.thumb then
      drag(held.thumb)
    end
    return true
  end
  if event == "press" then
    -- Also when the button was released unseen.
    held = nil
  end
  local on = target()
  if not on or event == "press" and not on.column then
    return false
  end
  if event == "press" then
    press(on, on.column --[[@as integer]])
  else
    local step = (event == "right" and 1 or -1) * require("rubric.scroll").STEP
    wish = { buf = on.buf, anchor = on.drawn.anchor, offset = on.drawn.offset + step }
  end
  return true
end

---What `key` runs without rubric: a mapping to a copy of its global mapping, else one to the key itself.
---@param key string
---@param mode string
---@return string keys
local function without_rubric(key, mode)
  local name = "mouse-" .. key
  local raw = vim.keycode("<" .. key .. ">")
  for _, global in ipairs(vim.api.nvim_get_keymap(mode)) do
    if global.lhsraw == raw or global.lhsrawalt == raw then
      local plug = ("<Plug>(rubric-fallback-%s)"):format(name)
      if require("rubric.keymaps").copy_map(global, plug, mode, name) then
        return plug
      end
    end
  end
  return ("<Plug>(rubric-plain-%s)"):format(name)
end

---The right side of the mapping of `key` in `mode`.
---@param key string
---@param mode string
---@return string
local function rhs_of(key, mode)
  return ([[v:lua.require'rubric.mouse'.on("%s", "%s")]]):format(key, mode)
end

---Called by the mappings.
---@param key string one of KEYS
---@param mode string the mode of the mapping
---@return string keys what to run
function M.on(key, mode)
  if not handle(KEYS[key]) then
    return without_rubric(key, mode)
  end
  -- An operator that waits for a motion gets none.
  return (mode == "o" and "<Esc>" or "") .. SCROLL_PLUG
end

---Define the `<Plug>` mappings, once.
local function define_plugs()
  if vim.fn.maparg(SCROLL_PLUG, "n") ~= "" or next(vim.fn.maparg(SCROLL_PLUG, "n", false, true)) then
    return
  end
  vim.keymap.set(MODES, SCROLL_PLUG, function()
    if wish then
      local to = wish
      wish = nil
      require("rubric.scroll").scroll_to(to.buf, to.anchor, to.offset)
    end
  end, { desc = "Rubric: scroll wide block with the mouse" })
  for key in pairs(KEYS) do
    -- The key as the right side of its own mapping would be mapped again, but for its first byte.
    vim.keymap.set(MODES, ("<Plug>(rubric-plain-mouse-%s)"):format(key), "<" .. key .. ">")
  end
end

---The buffer-local mapping of `key` in `mode` of the current buffer.
---@param key string
---@param mode string
---@return table<string, any>|nil
local function own_map(key, mode)
  local map = vim.fn.maparg("<" .. key .. ">", mode, false, true)
  return map.buffer == 1 and map or nil
end

---Remove the mappings from the buffer that has them. One the user replaced since is left alone.
local function remove()
  local buf = mapped
  mapped, held = nil, nil
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  -- The buffer may be unloading.
  pcall(vim.api.nvim_buf_call, buf, function()
    for key in pairs(KEYS) do
      for _, mode in ipairs(MODES) do
        local map = own_map(key, mode)
        if map and map.rhs == rhs_of(key, mode) then
          vim.keymap.del(mode, "<" .. key .. ">", { buffer = buf })
        end
      end
    end
  end)
end

---The buffer that is to have the mappings: the current one, when a window of the tab page shows a block
---that is cut.
---@return integer|nil
local function wanted()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if require("rubric.scroll").is_cut(vim.api.nvim_win_get_buf(win)) then
      return vim.api.nvim_get_current_buf()
    end
  end
  return nil
end

---Set the mappings in the current buffer, or remove them.
local function sync()
  local buf = wanted()
  if buf == mapped then
    return
  end
  remove()
  if not buf then
    return
  end
  define_plugs()
  mapped = buf
  for key in pairs(KEYS) do
    for _, mode in ipairs(MODES) do
      -- One of the buffer's own is the user's.
      if not own_map(key, mode) then
        vim.keymap.set(mode, "<" .. key .. ">", rhs_of(key, mode), {
          buffer = buf,
          expr = true,
          remap = true,
          silent = true,
          desc = "Rubric: scroll wide block with the mouse",
        })
      end
    end
  end
end

---Set the mappings in the current buffer or remove them, when the command being run is over: the
---current buffer may be another one only while it runs. Called when another buffer becomes the current
---one and whenever the screen is drawn, so kept cheap. Not while Neovim starts, as with the keys (lua/rubric/keymaps.lua): VimEnter
---calls it again.
function M.update()
  if pending or vim.v.vim_did_enter == 0 or wanted() == mapped then
    return
  end
  pending = true
  vim.schedule(function()
    pending = false
    sync()
  end)
end

---`buf` is no longer rendered: remove its mappings now. It gets them again when another window shows a
---block that is cut.
---@param buf integer
function M.forget(buf)
  if mapped == buf then
    remove()
  end
  M.update()
end

return M
