---@brief The window options rendering needs, set on windows that show a rendered buffer.
--- `conceallevel` 2 hides what rubric conceals. rubric reveals the cursor line by drawing no
--- marks on it; `concealcursor` "v" keeps other conceal off the cursor line in normal and insert
--- mode, and keeps the other lines of a Visual selection concealed (without "v" Neovim shows
--- every selected line unconcealed). The window's own values are saved when rubric first sets
--- them and put back by `restore()`. See |rubric-window-options|.

local M = {}

---@type table<string, any>
local VALUES = { conceallevel = 2, concealcursor = "v" }

---Saved window-local values, by window id.
---@type table<integer, table<string, any>>
local saved = {}

local function get(win, name)
  return vim.api.nvim_get_option_value(name, { scope = "local", win = win })
end

local function set(win, name, value)
  vim.api.nvim_set_option_value(name, value, { scope = "local", win = win })
end

---Whether rubric has set the options of `win`.
---@param win integer
---@return boolean
function M.is_applied(win)
  return saved[win] ~= nil
end

---Set rubric's values on `win`, saving the window's own first.
---@param win integer
function M.apply(win)
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  if not saved[win] then
    local values = {}
    for name in pairs(VALUES) do
      values[name] = get(win, name)
    end
    saved[win] = values
  end
  for name, value in pairs(VALUES) do
    set(win, name, value)
  end
end

---Put back the values saved by `apply()`. Does nothing for a window rubric has not set.
---@param win integer
function M.restore(win)
  local values = saved[win]
  saved[win] = nil
  if not values or not vim.api.nvim_win_is_valid(win) then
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

---A new window split from `from` copies its options, rubric's values included: give it the
---values saved for `from`, so restoring it gives the user's own.
---@param from integer
---@param to integer
function M.copy(from, to)
  if saved[from] and not saved[to] then
    saved[to] = vim.deepcopy(saved[from])
  end
end

---Drop what is saved for a closed window.
---@param win integer
function M.forget(win)
  saved[win] = nil
end

return M
