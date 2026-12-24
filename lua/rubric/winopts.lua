---@brief The window options rendering needs, set on windows that show a rendered buffer.
--- `conceallevel` 2 hides what rubric conceals. rubric reveals the cursor line by drawing no
--- marks on it; `concealcursor` "v" keeps other conceal off the cursor line in normal and insert
--- mode, and keeps the other lines of a Visual selection concealed (without "v" Neovim shows
--- every selected line unconcealed).
---
--- Neovim keeps window options per window and buffer: `:buffer` of a buffer the window showed
--- before brings back the values it had with it, rubric's included. So the user's values are saved
--- per window and buffer too, and given back when the window has rubric's with a buffer that is not
--- rendered. See |rubric-window-options|.

local M = {}

---@alias rubric.winopts.Values table<string, any> values by option name

---@type rubric.winopts.Values
local VALUES = { conceallevel = 2, concealcursor = "v" }

---The user's values, by window id and buffer. There are some exactly while the options of that
---window with that buffer are rubric's, those Neovim keeps while the window shows another buffer
---included: without them, the values in the window are the user's, also when they equal rubric's.
---@type table<integer, table<integer, rubric.winopts.Values>>
local saved = {}

---The user's values of the window that last showed a buffer, by buffer, while no window shows it.
---Neovim gives a window that shows the buffer for the first time the options of that last window,
---rubric's included.
---@type table<integer, rubric.winopts.Values>
local remembered = {}

---The buffers each window has shown: Neovim gives it its own options back with them, not those of
---another window.
---@type table<integer, table<integer, boolean>>
local seen = {}

---The buffer each window was last known to show: an event told so, or rubric set its options. A window
---opened, or given another buffer, without autocommands shows one that is not noted here.
---@type table<integer, integer>
local announced = {}

---The buffer a window is leaving, as the last one that shows it. Neovim has kept the window's
---options for it by then: setting them does not change those.
---@type table<integer, integer>
local leaving = {}

---The window last entered or left. While a new window is announced (WinNew) that is the one that
---was current before it, whether the new one is entered (`:split`) or not (`nvim_open_win()`).
---@type integer|nil
local last_window

local function get(win, name)
  return vim.api.nvim_get_option_value(name, { scope = "local", win = win })
end

---@param win integer
---@param values rubric.winopts.Values
local function set(win, values)
  for name, value in pairs(values) do
    vim.api.nvim_set_option_value(name, value, { scope = "local", win = win })
  end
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

---The values saved for `win` with `buf`.
---@param win integer
---@param buf integer
---@return rubric.winopts.Values|nil
local function saved_for(win, buf)
  return saved[win] and saved[win][buf]
end

---@param win integer
---@param buf integer
---@param values rubric.winopts.Values|nil nil: the window has the user's values again
local function save_for(win, buf, values)
  saved[win] = saved[win] or {}
  saved[win][buf] = values
end

---The user's values of the window `win` got its options from with `buf`, which it shows, when that
---one had rubric's. Neovim gives a new window the options of the window it is split from (it starts
---with the buffer of that one), and a window that shows a buffer for the first time those of another
---window showing it, or of the last one that did. It is mostly the last window, but may be another
---one (`nvim_open_win()` with `win`), and Neovim does not tell which.
---@param win integer
---@param buf integer
---@return rubric.winopts.Values|nil
local function inherited(win, buf)
  if seen[win] and seen[win][buf] then
    return nil
  end
  local others = vim.fn.win_findbuf(buf)
  if last_window and vim.tbl_contains(others, last_window) then
    table.insert(others, 1, last_window)
  end
  for _, other in ipairs(others) do
    local values = other ~= win and saved_for(other, buf)
    if values and has_values(other) then
      return values
    end
  end
  return remembered[buf]
end

---Note the user's values of a window that has rubric's from another window.
---@param win integer
local function inherit(win)
  local buf = vim.api.nvim_win_get_buf(win)
  if not saved_for(win, buf) and has_values(win) then
    save_for(win, buf, inherited(win, buf))
  end
end

---Save the user's values of `win`, about to get rubric's.
---@param win integer
---@param anew boolean the window may have got other values since rubric set its own: those are the user's
local function save(win, anew)
  local buf = vim.api.nvim_win_get_buf(win)
  local earlier = saved_for(win, buf)
  if earlier and not anew then
    return
  end
  earlier = earlier or inherited(win, buf) or {}
  local values = {}
  for name, value in pairs(VALUES) do
    values[name] = get(win, name)
    -- Only the other option was set since (by a filetype plugin): this one is still rubric's.
    if values[name] == value and earlier[name] ~= nil then
      values[name] = earlier[name]
    end
  end
  save_for(win, buf, values)
end

---Set rubric's values on `wins`, saving the user's first: of all of them before any is set, as a
---window that has rubric's values may be taken for the one another window got its options from.
---@param wins integer[]
---@param anew boolean see save()
local function apply(wins, anew)
  for _, win in ipairs(wins) do
    save(win, anew)
  end
  for _, win in ipairs(wins) do
    -- An OptionSet autocommand may close windows.
    if vim.api.nvim_win_is_valid(win) then
      announced[win] = vim.api.nvim_win_get_buf(win)
      leaving[win] = nil
      set(win, VALUES)
    end
  end
end

---Give `wins` the user's values back, while they have rubric's: values something else set since
---(a filetype plugin, the user) are left alone.
---@param wins integer[]
local function restore(wins)
  for _, win in ipairs(wins) do
    inherit(win)
  end
  for _, win in ipairs(wins) do
    if vim.api.nvim_win_is_valid(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      local values = saved_for(win, buf)
      if values then
        -- Neovim brings rubric's values back with a buffer the window is leaving.
        if leaving[win] ~= buf then
          save_for(win, buf, nil)
        end
        if has_values(win) then
          set(win, values)
        end
      end
    end
  end
end

---Set rubric's values on the windows of a rendered buffer, or give them the user's back.
---@param wins integer[] windows that show the same buffer
---@param rendered boolean whether that buffer is rendered
---@param anew? boolean it was not rendered until now
function M.sync(wins, rendered, anew)
  if rendered then
    apply(wins, anew == true)
  else
    restore(wins)
  end
end

---Whether rubric knows that `win` shows the buffer it does: otherwise no event told so.
---@param win integer
---@return boolean
function M.is_announced(win)
  return announced[win] == vim.api.nvim_win_get_buf(win)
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

---Set rubric's values on those of `wins` no event told of (`is_announced()`).
---@param wins integer[] windows that show the same rendered buffer
---@param keep_custom boolean leave a window alone whose options something set
function M.sync_unannounced(wins, keep_custom)
  local unset = {}
  for _, win in ipairs(wins) do
    if not M.is_announced(win) then
      if has_values(win) or not (keep_custom and is_customized(win)) then
        unset[#unset + 1] = win
      else
        M.shown(win)
      end
    end
  end
  apply(unset, true)
  for _, win in ipairs(unset) do
    if vim.api.nvim_win_is_valid(win) then
      M.shown(win)
    end
  end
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

---`win` has its options with the buffer it shows: the next window gets them from it, not from the
---window that last showed the buffer.
---@param win integer
function M.shown(win)
  local buf = vim.api.nvim_win_get_buf(win)
  remembered[buf] = nil
  announced[win] = buf
  seen[win] = seen[win] or {}
  seen[win][buf] = true
end

---A new window was opened. It has the options, and still the buffer, of the window it is split from.
---@param win integer
function M.opened(win)
  inherit(win)
  M.shown(win)
end

---`win` was entered, or shows another buffer or one loaded again.
---@param win integer
---@param rendered boolean whether that buffer is rendered
function M.entered(win, rendered)
  leaving[win] = nil
  M.sync({ win }, rendered)
  if vim.api.nvim_win_is_valid(win) then
    M.shown(win)
  end
end

---`win` is the current window, just entered or about to be left.
---@param win integer
function M.visited(win)
  last_window = win
end

---The last window that shows a buffer is about to show another one, or to close: keep the user's
---values for the next window that shows the buffer.
---@param win integer
function M.leave(win)
  local buf = vim.api.nvim_win_get_buf(win)
  leaving[win] = buf
  remembered[buf] = saved_for(win, buf)
end

---Neovim forgets the window options it kept for `buf`: it was deleted.
---@param buf integer
function M.forget_buffer(buf)
  remembered[buf] = nil
  for _, by_buffer in pairs({ saved, seen }) do
    for _, buffers in pairs(by_buffer) do
      buffers[buf] = nil
    end
  end
  for _, by_window in pairs({ announced, leaving }) do
    for win, shown in pairs(by_window) do
      if shown == buf then
        by_window[win] = nil
      end
    end
  end
end

---Drop what is saved for a closed window.
---@param win integer
function M.forget(win)
  saved[win] = nil
  seen[win] = nil
  announced[win] = nil
  leaving[win] = nil
end

return M
