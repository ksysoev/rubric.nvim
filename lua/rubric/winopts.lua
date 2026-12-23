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

---Windows whose saved values were copied from another window (`copy()`), and that rubric has not
---set itself since.
---@type table<integer, boolean>
local copied = {}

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

---Set rubric's values on `win`, saving the window's own first.
---@param win integer
function M.apply(win)
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  if not applied[win] and not (originals[win] and has_values(win)) then
    local values = {}
    for name in pairs(VALUES) do
      values[name] = get(win, name)
    end
    originals[win] = values
  end
  applied[win] = true
  copied[win] = nil
  for name, value in pairs(VALUES) do
    set(win, name, value)
  end
end

---Put back the window's own values, while the window has rubric's: values something else set
---since (the ftplugin of the buffer the window shows now) are left alone. Also when rubric's
---values came back without rubric (Neovim restoring them with a buffer no longer rendered).
---Values copied for a window that got other options before rubric set any (a float opened for a
---scratch buffer) are dropped: if it has rubric's values later, those are not rubric's doing.
---@param win integer
function M.restore(win)
  applied[win] = nil
  local values = originals[win]
  if not values or not vim.api.nvim_win_is_valid(win) then
    return
  end
  if not has_values(win) then
    if copied[win] then
      M.forget(win)
    end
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
---as set by rubric: restore() then changes it only while it still has rubric's values.
---@param from integer
---@param to integer
function M.copy(from, to)
  if not originals[from] or originals[to] then
    return
  end
  if not vim.api.nvim_win_is_valid(from) or not vim.api.nvim_win_is_valid(to) then
    return
  end
  if has_values(from) and has_values(to) then
    originals[to] = vim.deepcopy(originals[from])
    copied[to] = true
  end
end

---Drop what is saved for a closed window.
---@param win integer
function M.forget(win)
  originals[win] = nil
  applied[win] = nil
  copied[win] = nil
end

return M
