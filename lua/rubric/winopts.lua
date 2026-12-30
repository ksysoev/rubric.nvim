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

---The options each window last had with the buffers it showed. Neovim gives the window those back
---with the buffer, not another window's, but for a buffer the window only started with: `:new`
---replaces that one, and Neovim keeps no options for it.
---@type table<integer, table<integer, rubric.winopts.Values>>
local kept = {}

---The user's values of the window that last left a buffer, by buffer: none when that window had the
---user's. Neovim gives a window that shows the buffer for the first time the options of that last
---window, rubric's included.
---@type table<integer, rubric.winopts.Values>
local remembered = {}

---The buffer each window was last known to show: an event told so, or rubric set its options. A window
---opened, or given another buffer, without autocommands shows one that is not noted here.
---@type table<integer, integer>
local announced = {}

---The buffer a window is leaving, as the last one that shows it. Neovim has kept the window's
---options for it by then: setting them does not change those.
---@type table<integer, integer>
local leaving = {}

---Windows opened by the command that runs: Neovim may keep no options for the buffer they start with.
---@type table<integer, boolean>
local starting = {}

---The window last entered or left. While a new window is announced (WinNew) that is the one that
---was current before it, whether the new one is entered (`:split`) or not (`nvim_open_win()`).
---@type integer|nil
local last_window

---The global values of the options in the window last entered or left, noted then: it may be closed
---when the next one is entered.
---@type rubric.winopts.Values
local last_globals = {}

---@param win integer
---@return rubric.winopts.Values
local function current(win)
  local values = {}
  for name in pairs(VALUES) do
    values[name] = vim.api.nvim_get_option_value(name, { scope = "local", win = win })
  end
  return values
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
  return vim.deep_equal(current(win), VALUES)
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

---Whether `win` has its own options with `buf`, which it shows: it showed the buffer all along, or
---got back the options it had with it.
---@param win integer
---@param buf integer
---@return boolean
local function has_own(win, buf)
  return announced[win] == buf or vim.deep_equal(kept[win] and kept[win][buf], current(win))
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
  if has_own(win, buf) then
    return nil
  end
  local others = vim.fn.win_findbuf(buf)
  if last_window and vim.tbl_contains(others, last_window) then
    table.insert(others, 1, last_window)
  end
  for _, other in ipairs(others) do
    if other ~= win and has_values(other) then
      -- None: they are the user's in that window, and so in this one.
      return saved_for(other, buf)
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
  if earlier and not anew and (has_own(win, buf) or has_values(win)) then
    return
  end
  earlier = earlier or inherited(win, buf) or {}
  local values = current(win)
  for name, value in pairs(VALUES) do
    -- Only the other option was set since (by a filetype plugin): this one is still rubric's.
    if values[name] == value and earlier[name] ~= nil then
      values[name] = earlier[name]
    end
  end
  save_for(win, buf, values)
end

---Note the buffer `win` shows now, and that it has left the one it showed before.
---@param win integer
local function announce(win)
  local buf = vim.api.nvim_win_get_buf(win)
  local before = announced[win]
  if before and before ~= buf and not (starting[win] and not saved_for(win, before)) then
    remembered[before] = saved_for(win, before)
  end
  announced[win] = buf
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
    -- An OptionSet autocommand may close windows, or disable the buffer: restore() has dropped the
    -- saved values then, and not given back the options of a window that had only one of rubric's.
    if vim.api.nvim_win_is_valid(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      local values = saved_for(win, buf)
      if values then
        announce(win)
        leaving[win] = nil
        set(win, VALUES)
        if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf and not saved_for(win, buf) then
          set(win, values)
        end
      end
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

---`win`, the current window, may be about to show another buffer: note the options it has.
---@param win integer
local function keep(win)
  local buf = vim.api.nvim_win_get_buf(win)
  kept[win] = kept[win] or {}
  kept[win][buf] = current(win)
end

---`win` has its options with the buffer it shows.
---@param win integer
local function note_shown(win)
  announce(win)
  keep(win)
end

---Set rubric's values on `wins`, or give them the user's back.
---@param wins integer[] windows that show the same buffer
---@param rendered boolean whether that buffer is rendered
---@param anew? boolean it was not rendered until now
local function sync(wins, rendered, anew)
  if rendered then
    apply(wins, anew == true)
  else
    restore(wins)
  end
end

---Set rubric's values on the windows of `buf`, or give them the user's back.
---@param buf integer
---@param rendered boolean whether `buf` is rendered
---@param anew? boolean it was not rendered until now
function M.sync(buf, rendered, anew)
  sync(vim.fn.win_findbuf(buf), rendered, anew)
end

---Whether rubric knows that `win` shows the buffer it does: otherwise no event told so.
---@param win integer
---@return boolean
function M.is_announced(win)
  return announced[win] == vim.api.nvim_win_get_buf(win)
end

---Whether something set `values`, options of `win`: one is another value than a new window gets, the
---user's global one. The global value of the current window is no help for that window itself
---(`vim.wo[win]` sets both): it is compared with Neovim's default, or with `globals`.
---@param win integer
---@param values rubric.winopts.Values
---@param globals? rubric.winopts.Values the global values of the window that was current before `win`
---@return boolean
local function is_custom(win, values, globals)
  local is_current = win == vim.api.nvim_get_current_win()
  for name, value in pairs(values) do
    local initial
    if globals then
      initial = globals[name]
    elseif is_current then
      initial = vim.api.nvim_get_option_info2(name, {}).default
    else
      initial = vim.api.nvim_get_option_value(name, { scope = "global" })
    end
    if value ~= initial then
      return true
    end
  end
  return false
end

---Set rubric's values on the windows of `buf` no event told of (`is_announced()`).
---@param buf integer a rendered buffer
---@param keep_custom boolean leave a window alone whose options something set
function M.sync_unannounced(buf, keep_custom)
  local unset = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if not M.is_announced(win) then
      if has_values(win) or not (keep_custom and is_custom(win, current(win))) then
        unset[#unset + 1] = win
      else
        note_shown(win)
      end
    end
  end
  apply(unset, true)
  for _, win in ipairs(unset) do
    if vim.api.nvim_win_is_valid(win) then
      note_shown(win)
    end
  end
end

---Give the windows of `buf` the options back that something set, such as the plugin that owns a
---floating window. The others keep rubric's.
---@param buf integer
function M.give_back(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    -- An OptionSet autocommand may close windows.
    local values = vim.api.nvim_win_is_valid(win) and saved_for(win, buf)
    if values and has_values(win) and is_custom(win, values) then
      save_for(win, buf, nil)
      set(win, values)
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

---A new window was opened. It has the options, and still the buffer, of the window it is split from.
---@param win integer
local function opened(win)
  inherit(win)
  note_shown(win)
  starting[win] = true
  vim.schedule(function()
    starting[win] = nil
  end)
end

---Whether something set the options of `win`, just entered, after rubric did: the plugin that owns a
---floating window.
---@param win integer
---@return boolean
local function was_set_since(win)
  if has_values(win) then
    return false
  end
  if M.is_announced(win) or saved_for(win, vim.api.nvim_win_get_buf(win)) then
    -- It had rubric's values, or was opened from a window that has the plugin's.
    return true
  end
  -- Opened without autocommands, and not drawn yet: as sync_unannounced() does then.
  return is_custom(win, current(win), last_globals)
end

---`win` was entered, or shows another buffer or one loaded again.
---@param win integer
---@param rendered boolean whether that buffer is rendered
---@param got_buffer boolean it shows the buffer from now on, with the options Neovim gave it
---@param keep_custom boolean leave the window alone when it is only entered and something set its options
function M.entered(win, rendered, got_buffer, keep_custom)
  leaving[win] = nil
  if rendered and not got_buffer and keep_custom and was_set_since(win) then
    note_shown(win)
    return
  end
  if not rendered and not got_buffer then
    -- Opened without autocommands, it may have been given options since: they are its own.
    announce(win)
  end
  sync({ win }, rendered)
  if vim.api.nvim_win_is_valid(win) then
    note_shown(win)
  end
end

---`win` is the current window, just entered or about to be left.
---@param win integer
local function visited(win)
  last_window = win
  for name in pairs(VALUES) do
    last_globals[name] = vim.api.nvim_get_option_value(name, { scope = "global" })
  end
end

---`win` is about to close: keep the user's values for the next window that shows its buffer.
---@param win integer
local function closing(win)
  if vim.api.nvim_win_is_valid(win) then
    local buf = vim.api.nvim_win_get_buf(win)
    remembered[buf] = saved_for(win, buf)
  end
end

---The last window that shows a buffer is about to show another one, or to close.
---@param win integer
local function leave(win)
  leaving[win] = vim.api.nvim_win_get_buf(win)
  keep(win)
  closing(win)
end

---Neovim forgets the window options it kept for `buf`: it was deleted.
---@param buf integer
function M.forget_buffer(buf)
  remembered[buf] = nil
  for _, by_buffer in pairs({ saved, kept }) do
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
local function forget(win)
  saved[win] = nil
  kept[win] = nil
  announced[win] = nil
  leaving[win] = nil
end

---Drop what is saved for windows that closed without a WinClosed event.
function M.forget_closed()
  for _, by_window in pairs({ saved, kept, announced, leaving }) do
    for win in pairs(by_window) do
      if not vim.api.nvim_win_is_valid(win) then
        by_window[win] = nil
      end
    end
  end
end

---Follow the window and buffer events from now on, and note the windows open now. Called once,
---after the attach module has registered its own WinEnter and BufWinEnter handlers in `group`:
---those call entered(), which goes by the window that was current before the one entered.
---
---The tables of the state stay upvalues of exported functions (this one, forget_buffer() and
---forget_closed()): the spec that proves nothing is kept for a wiped buffer or a closed window
---walks those upvalues.
---@param group integer the augroup the autocommands go in (attach's `rubric`)
function M.start(group)
  -- Not `winnr("#")`: it does not find the window a new tab page is split from (`:tab split`), and
  -- is not the current window when a new one is not entered.
  visited(vim.api.nvim_get_current_win())
  vim.api.nvim_create_autocmd({ "WinEnter", "WinLeave" }, {
    group = group,
    callback = function()
      visited(vim.api.nvim_get_current_win())
    end,
  })
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    note_shown(win)
  end
  vim.api.nvim_create_autocmd("WinNew", {
    group = group,
    callback = function()
      opened(vim.api.nvim_get_current_win())
    end,
  })
  vim.api.nvim_create_autocmd("BufLeave", {
    group = group,
    callback = function()
      keep(vim.api.nvim_get_current_win())
    end,
  })
  -- No window shows the buffer any more, but for the one leaving it.
  vim.api.nvim_create_autocmd("BufWinLeave", {
    group = group,
    callback = function(args)
      for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
        leave(win)
      end
    end,
  })
  -- Later: the BufWinLeave of the closing window comes after this event. Window ids are not reused.
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(args)
      local win = tonumber(args.match) or -1
      closing(win)
      vim.schedule(function()
        forget(win)
      end)
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(args)
      M.forget_buffer(args.buf)
    end,
  })
  -- `:bdelete` drops the window options Neovim keeps for the buffer. `:set nobuflisted` has this
  -- event too, with the option off already, and keeps them.
  vim.api.nvim_create_autocmd("BufDelete", {
    group = group,
    callback = function(args)
      if vim.bo[args.buf].buflisted then
        M.forget_buffer(args.buf)
      end
    end,
  })
end

return M
