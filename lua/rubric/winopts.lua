---@brief The window options rendering needs, set on windows that show a rendered buffer.
--- `conceallevel` 2 hides what rubric conceals. rubric reveals the cursor line by drawing no
--- marks on it; `concealcursor` "v" keeps other conceal off the cursor line in normal and insert
--- mode, and keeps the other lines of a Visual selection concealed (without "v" Neovim shows
--- every selected line unconcealed). The window's own values are saved when rubric first sets
--- them and put back by `restore()`. See |rubric-window-options|.

local M = {}

---@type table<string, any>
local VALUES = { conceallevel = 2, concealcursor = "v" }

---The window's own values, by window id: saved when rubric first sets its values, and kept after
---`restore()`. Neovim brings window options back per buffer (`:buffer` of a buffer the window
---showed before restores the values it had then, rubric's included), so a window that already
---has rubric's values is not saved again: those are not the user's.
---@type table<integer, table<string, any>>
local originals = {}

---Windows that have rubric's values now.
---@type table<integer, boolean>
local applied = {}

---Windows whose saved values are another window's (`copy()`, `recall()`), with those values by the
---buffer they hold for: those rendered in the window. With another buffer the window may have the
---same values as rubric's of its own, which are not to be replaced by the other window's.
---`originals` then has the first values the window got, for the next buffer rendered in it.
---@type table<integer, table<integer, table<string, any>>>
local copied = {}

---The user's values of the window that last showed a buffer, by buffer, while no window shows it.
---Neovim gives a window that shows the buffer for the first time the options of that last window,
---rubric's included. None when that window did not have rubric's values.
---@type table<integer, table<string, any>>
local remembered = {}

---The buffers each window has shown: Neovim gives it its own options back with them, not those of
---the window that last showed the buffer.
---@type table<integer, table<integer, boolean>>
local seen = {}

---The buffer each window was last known to show: an event told so, or rubric set its options. A window
---opened, or given another buffer, without autocommands shows one that is not noted here.
---@type table<integer, integer>
local announced = {}

---The values to restore in `win` with the buffer it shows, if any are saved.
---@param win integer
---@return table<string, any>|nil
local function saved(win)
  if copied[win] then
    return copied[win][vim.api.nvim_win_get_buf(win)]
  end
  return originals[win]
end

---The user's values of the window whose options Neovim gave to `win` with the buffer it shows.
---@param win integer
---@return table<string, any>|nil
local function last_values(win)
  local buf = vim.api.nvim_win_get_buf(win)
  if seen[win] and seen[win][buf] then
    return nil
  end
  return remembered[buf]
end

---Save the values of another window for `win`, with the buffer it shows.
---@param win integer
---@param values table<string, any>
local function adopt(win, values)
  originals[win] = originals[win] or values
  copied[win] = copied[win] or {}
  copied[win][vim.api.nvim_win_get_buf(win)] = values
end

local function get(win, name)
  return vim.api.nvim_get_option_value(name, { scope = "local", win = win })
end

local function set(win, name, value)
  vim.api.nvim_set_option_value(name, value, { scope = "local", win = win })
end

---Whether `win` has rubric's values.
---@param win integer
---@return boolean
local function has_values(win)
  for name, value in pairs(VALUES) do
    if get(win, name) ~= value then
      return false
    end
  end
  return true
end

---Whether rubric has set the options of `win`.
---@param win integer
---@return boolean
function M.is_applied(win)
  return applied[win] == true
end

---`win` has rubric's values and shows a buffer no other window showed: Neovim gave it those of the
---window that last did (unless `win` showed the buffer before), so save the user's values of that
---one. A window that has saved values of its own keeps them.
---@param win integer
local function recall(win)
  local values = last_values(win)
  if values and has_values(win) and (copied[win] or not originals[win]) and not saved(win) then
    adopt(win, values)
  end
end

---Whether rubric knows that `win` shows the buffer it does: otherwise no event told so.
---@param win integer
---@return boolean
function M.is_announced(win)
  return announced[win] == vim.api.nvim_win_get_buf(win)
end

---Set rubric's values on `win`, saving the window's own first.
---@param win integer
function M.apply(win)
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  recall(win)
  if not applied[win] and not (saved(win) and has_values(win)) then
    -- A filetype plugin may have set one of the options since: only the other one is rubric's.
    local last = last_values(win) or {}
    local values = {}
    for name, value in pairs(VALUES) do
      values[name] = get(win, name)
      if values[name] == value and last[name] ~= nil then
        values[name] = last[name]
      end
    end
    originals[win] = values
    copied[win] = nil
  end
  if copied[win] and not saved(win) then
    adopt(win, originals[win])
  end
  applied[win] = true
  announced[win] = vim.api.nvim_win_get_buf(win)
  for name, value in pairs(VALUES) do
    set(win, name, value)
  end
end

---Whether something set the options of `win`: one has another value than a new window gets, the
---user's global one. The global value of the current window is no help for that window itself
---(`vim.wo[win]` sets both): it is compared with Neovim's default.
---@param win integer
---@return boolean
local function is_customized(win)
  local current = win == vim.api.nvim_get_current_win()
  for name in pairs(VALUES) do
    local initial
    if current then
      initial = vim.api.nvim_get_option_info2(name, {}).default
    else
      initial = vim.api.nvim_get_option_value(name, { scope = "global" })
    end
    if get(win, name) ~= initial then
      return true
    end
  end
  return false
end

---Rubric's values were set in `win` with another buffer: save those the window has now for the
---buffer it shows, which they came with, and keep the ones saved before for the other buffers.
---@param win integer
local function save_for_buffer(win)
  local earlier = copied[win] and saved(win) or {}
  if not copied[win] and originals[win] then
    copied[win] = {}
    for buf in pairs(seen[win] or {}) do
      copied[win][buf] = originals[win]
    end
  end
  local values = {}
  for name, value in pairs(VALUES) do
    values[name] = get(win, name)
    -- Only the other option was set since rubric set both.
    if values[name] == value and earlier[name] ~= nil then
      values[name] = earlier[name]
    end
  end
  adopt(win, values)
end

---Set rubric's values on a window no event told of (`is_announced()`).
---@param win integer
---@param keep_custom boolean leave a window alone whose options something set
function M.apply_unannounced(win, keep_custom)
  if not has_values(win) then
    if keep_custom and is_customized(win) then
      return
    end
    if applied[win] then
      save_for_buffer(win)
    end
  end
  M.apply(win)
end

---`buf` is rendered from now on: a window that showed it before and shows another buffer now needs
---its options set when it shows `buf` again, also without an event.
---@param buf integer
function M.rendered(buf)
  for win, shown in pairs(announced) do
    if shown == buf and not (vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf) then
      announced[win] = nil
    end
  end
end

---Put back the window's own values, while the window has rubric's: values something else set
---since (the ftplugin of the buffer the window shows now) are left alone. Also when rubric's
---values came back without rubric (Neovim restoring them with a buffer no longer rendered).
---@param win integer
function M.restore(win)
  applied[win] = nil
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  recall(win)
  local values = saved(win)
  if not values or not has_values(win) then
    return
  end
  for name, value in pairs(values) do
    set(win, name, value)
  end
end

---Apply or restore, depending on whether `win` now shows a rendered buffer.
---@param win integer
---@param rendered boolean
function M.sync(win, rendered)
  if rendered then
    M.apply(win)
  else
    M.restore(win)
  end
end

---Neovim gave the window `to` the options of `from`, rubric's values included: give it the values
---saved for `from`, so restoring it gives the user's own. Only when both have rubric's values, as
---`from` is a guess: a window without them is not where `to` got its options. `to` is not marked
---as set by rubric: restore() then changes it only while it still has rubric's values, and shows
---a buffer that was rendered in it. A window that has saved values keeps them.
---@param from integer
---@param to integer
function M.copy(from, to)
  if from == to or not originals[from] or (originals[to] and not copied[to]) then
    return
  end
  if not vim.api.nvim_win_is_valid(from) or not vim.api.nvim_win_is_valid(to) then
    return
  end
  local values = saved(from)
  if values and not saved(to) and has_values(from) and has_values(to) then
    adopt(to, values)
  end
end

---The last window that shows a buffer is about to show another one, or to close: keep the user's
---values for the next window that shows the buffer.
---@param win integer
---@param rendered boolean whether the buffer is rendered; otherwise the window's values are the user's
function M.leave(win, rendered)
  remembered[vim.api.nvim_win_get_buf(win)] = rendered and has_values(win) and saved(win) or nil
end

---`win` shows `buf` and has its options: the next window gets them from it, not from the window that
---last showed the buffer.
---@param win integer
---@param buf integer
function M.shown(win, buf)
  remembered[buf] = nil
  announced[win] = buf
  seen[win] = seen[win] or {}
  seen[win][buf] = true
end

---Neovim forgets the window options it kept for `buf`: it was deleted.
---@param buf integer
function M.forget_buffer(buf)
  remembered[buf] = nil
end

---Drop what is saved for a closed window.
---@param win integer
function M.forget(win)
  originals[win] = nil
  applied[win] = nil
  copied[win] = nil
  seen[win] = nil
  announced[win] = nil
end

return M
