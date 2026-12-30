---@brief Which buffers are rendered, and when they are drawn again.
--- plugin/rubric.lua calls `on_filetype()` for every FileType event; the :Rubric enable, disable
--- and toggle subcommands call `enable()`, `disable()` and `toggle()`. A buffer the user enabled
--- is rendered again when it is loaded again (`on_loaded()`). A FileType event on a rendered
--- buffer sets the options of its windows again (lua/rubric/winopts.lua). A rendered buffer is
--- drawn again when its text changes (after DEBOUNCE_MS; whoever changes it, also while another buffer
--- is current, and when it is read again from its file), when the cursor moves to another line,
--- when a window showing it scrolls or is resized, when 'wrap' or another option that changes
--- what fits a window is set, or 'tabstop' or another one that changes how wide the text is, when
--- one of these widths changes without an event (watch_widths()), and when the current window
--- changes or shows the buffer anew (the cursor line of the current window is the one that shows
--- its original text).
--- See |rubric-activation|.
--- A rendered buffer also loses the conceals of Neovim's own Markdown highlighting
--- (lua/rubric/conceals.lua for tree-sitter, lua/rubric/legacy_conceals.lua for the syntax file),
--- until it is detached. Not so a special buffer that only floating windows show (wants_full()).
--- And the table under its cursor is aligned when insert mode is left (lua/rubric/align.lua).

local M = {}

---Delay between the last change of the text and drawing again.
M.DEBOUNCE_MS = 100

---@class rubric.attach.State
---@field timer? uv.uv_timer_t debounce timer
---@field reveal? integer|false row revealed by the last draw (false: none)
---@field auto boolean enabled because of its filetype, rather than by :Rubric enable
---@field full boolean rendered in full: without Neovim's own conceals, and with tables and diagrams (wants_full())
---@field scroll_pending? boolean a look at what is wider than the window is scheduled (watch_scroll())
---@field full_pending? boolean a draw for another `full` is scheduled
---@field conceals_pending? boolean a `conceals.apply()` is scheduled
---@field syntax_pending? boolean a `legacy_conceals.apply()` is scheduled, or runs
---@field limit? integer|false the width the buffer's lines wrap at (`util.wrap_width()`) at the last draw (false: no window wraps them)
---@field width_env? string what the width of the text depends on (`util.width_env()`) at the last draw
---@field widths_pending? boolean a draw for another `limit` or `width_env` is scheduled
---@field watched? boolean the changes of its text are watched (watch_text())
---@field winopts_pending? boolean setting the window options again is scheduled (on_filetype())
---@field windows_pending? boolean setting the options of windows no event told of is scheduled (watch_windows())

---Rendered buffers.
---@type table<integer, rubric.attach.State>
local attached = {}

---Rendered buffers whose text is not watched (watch_text()): unloaded without a BufUnload event
---(also one loaded again that way, by `:noautocmd edit!`, until enable() watches it again), or
---enabled while not loaded. Nothing tells when one of these is wiped without events either:
---release_wiped() looks for them when the screen is drawn.
---@type table<integer, rubric.attach.State>
local unwatched = {}

---Buffers the user disabled with :Rubric disable or toggle: a later FileType event leaves them
---alone.
---@type table<integer, boolean>
local user_disabled = {}

---Buffers the user enabled with :Rubric enable or toggle: they stay rendered when they are
---loaded again (`:edit`) or get another filetype.
---@type table<integer, boolean>
local user_enabled = {}

---The registration of code block languages (`languages.generation()`) each buffer's parser was
---last invalidated at. Kept while the buffer is not rendered: the aliases may change meanwhile.
---@type table<integer, integer>
local parsed_generation = {}

local warned = false

---The augroup of the autocommands for every window, created on the first enable().
---@type integer|nil
local global_group

---Whether `win` is a floating window, one shown outside of the editor (`external`) included.
---@param win integer
---@return boolean
local function is_floating(win)
  local config = vim.api.nvim_win_get_config(win)
  return config.relative ~= "" or config.external == true
end

---Whether `buf` is to be rendered in full now: without Neovim's own Markdown conceals, and with
---tables and diagrams. Not a special buffer ('buftype' set) rendered because of its filetype while
---only floating windows show it: those of LSP hover and of diagnostics are Markdown scratch buffers
---whose content is written for those conceals, in a window as high as its lines. In a normal window
---it is a page like any other. A buffer the user enabled with :Rubric enable is not excepted. One no
---window shows stays as it is.
---@param buf integer
---@param state rubric.attach.State
---@return boolean
local function wants_full(buf, state)
  if not state.auto or vim.bo[buf].buftype == "" then
    return true
  end
  local shown = false
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    -- Neovim runs autocommands and `nvim_buf_call()` for a hidden buffer in a floating window of
    -- its own, which shows nothing.
    if vim.fn.win_gettype(win) ~= "autocmd" then
      if not is_floating(win) then
        return true
      end
      shown = true
    end
  end
  return not shown and state.full
end

---@param buf integer
---@param state rubric.attach.State
local function strip_conceals(buf, state)
  if state.full then
    require("rubric.conceals").apply(buf)
  end
end

---Turn the conceals of the Markdown syntax file off in `buf`, once the current command is over.
---Not at once: `Syntax` autocommands may come before Neovim's own, which loads the syntax, and
---cannot load it again; and tree-sitter highlighting may start right after the syntax was loaded
---(Neovim 0.12), which then has no use for it. `syntax_pending` stays set while the syntax is
---loaded again, so the `Syntax` event of that does not ask for another time.
---@param buf integer
local function strip_syntax_later(buf)
  local state = attached[buf]
  if not state or state.syntax_pending then
    return
  end
  state.syntax_pending = true
  vim.schedule(function()
    if attached[buf] == state and vim.api.nvim_buf_is_loaded(buf) and state.full then
      local legacy_conceals = require("rubric.legacy_conceals")
      legacy_conceals.apply(buf)
      -- A `Syntax` autocommand of the user's may have disabled the buffer meanwhile.
      if attached[buf] ~= state then
        legacy_conceals.restore(buf)
      end
    end
    state.syntax_pending = nil
  end)
end

---Set the options of the windows of `buf`, or give the user's back when it is not rendered.
---@param buf integer
---@param anew? boolean it is rendered from now on
local function sync_windows(buf, anew)
  require("rubric.winopts").sync(buf, attached[buf] ~= nil, anew)
end

---Render `buf` in full from now on, or no longer, when that changed (wants_full()): it is shown in
---another kind of window, or the user enabled it. The caller draws it.
---@param buf integer
---@param state rubric.attach.State
---@return boolean changed
local function sync_full(buf, state)
  local full = wants_full(buf, state)
  if full == state.full then
    return false
  end
  state.full = full
  local winopts = require("rubric.winopts")
  if full then
    -- The plugin that owns a floating window may have set its options: they come back when only
    -- floating windows show the buffer again, and when it is disabled.
    winopts.sync_unannounced(buf, false)
    sync_windows(buf, true)
    -- An OptionSet autocommand of the user's may have disabled the buffer.
    if attached[buf] == state then
      strip_conceals(buf, state)
      strip_syntax_later(buf)
    end
  else
    require("rubric.conceals").restore(buf)
    require("rubric.legacy_conceals").restore(buf)
    if attached[buf] == state then
      winopts.give_back(buf)
    end
  end
  return true
end

---@type fun()
local check_reveals_when_idle

local function render(buf)
  local state = attached[buf]
  -- Not valid: wiped without a BufUnload event, and not released yet (release_if_wiped()).
  if not state or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  sync_full(buf, state)
  -- An autocommand of the user's, for an option or the syntax set there, may have disabled the buffer.
  if attached[buf] ~= state or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  -- Before every draw: tree-sitter highlighting may have started, or started again, since.
  strip_conceals(buf, state)
  local util = require("rubric.util")
  state.limit = util.wrap_width(buf) or false
  state.width_env = util.width_env(buf)
  -- May move a cursor, and so come before the revealed row is known.
  require("rubric.topline").capture(buf)
  require("rubric.render").render(buf, function()
    return attached[buf] == state
  end, function(reveal)
    state.reveal = reveal or false
    -- The text is measured now: the parse may have taken a while.
    state.width_env = util.width_env(buf)
    check_reveals_when_idle()
  end, not state.full)
end

---Draw `buf` again now, if it is rendered: something that is not in its text changed.
---@param buf integer
function M.redraw(buf)
  render(buf)
end

local function stop_timer(state)
  if state.timer then
    state.timer:stop()
    state.timer:close()
    state.timer = nil
  end
end

local function render_later(buf)
  local state = attached[buf]
  if not state then
    return
  end
  if not state.timer then
    state.timer = assert(vim.uv.new_timer())
  end
  state.timer:stop()
  state.timer:start(
    M.DEBOUNCE_MS,
    0,
    vim.schedule_wrap(function()
      render(buf)
    end)
  )
end

---Drop what is kept for `buf` until it is wiped, rendered or not.
---@param buf integer
local function forget_wiped(buf)
  parsed_generation[buf] = nil
  require("rubric.winopts").forget_buffer(buf)
end

---Detach `buf` when it was wiped without the events that do it (`:noautocmd bwipeout!`, a window
---with 'bufhidden' "wipe" closed in an autocommand that is not `nested`). One that was only unloaded
---that way stays rendered: enable() watches it again, and release_wiped() releases it when it is
---wiped later.
---@param buf integer
---@param state rubric.attach.State
local function release_if_wiped(buf, state)
  if attached[buf] == state and not vim.api.nvim_buf_is_valid(buf) then
    M.detach(buf, true)
    require("rubric.render").forget(buf)
    forget_wiped(buf)
  end
end

---Detach the rendered buffers that were wiped while their text was not watched (`unwatched`): one
---unloaded without a BufUnload event (`:noautocmd bunload!`) has no BufUnload event when it is
---wiped later, and no watcher left whose detach callback tells of it. Called whenever the screen is
---drawn, so it costs nothing while every rendered buffer is watched, and detaches later: Neovim
---is drawing.
local function release_wiped()
  for buf, state in pairs(unwatched) do
    if not vim.api.nvim_buf_is_valid(buf) then
      unwatched[buf] = nil
      vim.schedule(function()
        release_if_wiped(buf, state)
      end)
    end
  end
end

---Watch the text of `buf` and draw it again, after the debounce, when it changes. The
---TextChanged autocommands are not enough: they fire for the current buffer only, so a buffer
---shown in another window and changed from elsewhere (`nvim_buf_set_lines()`, a plugin, an LSP
---edit, `:checktime`) would keep its old marks. A watcher cannot be removed from outside: one
---whose `state` is no longer the buffer's (disabled, or enabled again since) removes itself at
---the next change, and Neovim drops them all when the buffer is unloaded. `state.watched` tells
---whether the buffer's own is in place: enable() watches again when it is not (the buffer was not
---loaded yet, or was unloaded without a BufUnload event, as by `:noautocmd edit!`).
---@param buf integer
---@param state rubric.attach.State
local function watch_text(buf, state)
  state.watched = vim.api.nvim_buf_attach(buf, false, {
    -- Runs while the text may not be changed (textlock): only the timer is started here.
    on_lines = function()
      if attached[buf] ~= state then
        return true
      end
      render_later(buf)
    end,
    -- The buffer was read again from its file without being unloaded (`:checktime`): that
    -- replaces the whole text, and is not reported as a change of lines.
    on_reload = function()
      if attached[buf] == state then
        render_later(buf)
      end
    end,
    -- Comes with every unload, also without events. A buffer being wiped is still valid here.
    on_detach = function()
      state.watched = false
      if attached[buf] == state then
        unwatched[buf] = state
        vim.schedule(function()
          release_if_wiped(buf, state)
        end)
      end
    end,
  })
  unwatched[buf] = not state.watched and state or nil
  if not state.watched then
    require("rubric.log").warn("buffer %d is not loaded: its changes are not watched", buf)
  end
end

-- The cursor moved: draw again only when it reached another line, so typing does not redraw on
-- every key (a change of the text does, after the debounce: watch_text(), TextChangedI).
local function on_cursor_moved(buf)
  local state = attached[buf]
  if state and state.reveal ~= (require("rubric.render").reveal_row(buf) or false) then
    render(buf)
  end
end

---Draw the rendered buffers that a window shows and whose revealed line is another one now.
local function check_reveals()
  for buf in pairs(attached) do
    if #vim.fn.win_findbuf(buf) > 0 then
      on_cursor_moved(buf)
    end
  end
end

local reveals_pending = false

---Look at the revealed line of every rendered buffer that a window shows once the command is over,
---and draw those where it is another one by then. For a draw that may be made while another window
---is the current one for a moment only (`nvim_win_set_buf()`, `nvim_buf_call()`, `win_execute()`):
---it takes the cursor of that window for the one that reveals a line, and no event tells when the
---real current window is back. When the code run there waits (`vim.wait()`), this look is made during
---the wait, too early: check_reveals_when_idle() makes the one after it.
local function check_reveals_later()
  if reveals_pending then
    return
  end
  reveals_pending = true
  vim.schedule(function()
    reveals_pending = false
    check_reveals()
  end)
end

---How often a call that waits in another window is looked at in Terminal mode.
local TERMINAL_POLL_MS = 50

local idle_check_pending = false
local terminal_check_pending = false

---Look at the revealed lines once the code that made a draw in Terminal mode is over. Neovim has no
---SafeState in that mode, but the current window shows a terminal in it, unless code runs in another
---window: ask again until it does. A prompt of that code (`input()`) has the mode of the command line.
local function check_reveals_in_terminal_mode()
  local mode = vim.api.nvim_get_mode().mode
  if mode:sub(1, 1) == "c" or (mode == "t" and vim.bo.buftype ~= "terminal") then
    vim.defer_fn(check_reveals_in_terminal_mode, TERMINAL_POLL_MS)
    return
  end
  terminal_check_pending = false
  check_reveals()
end

---Look at the revealed lines once more when Neovim is about to wait for a key, after every draw: any
---of them may be made while code run in another window (`nvim_win_call()`, `nvim_buf_call()`) waits.
---SafeState does not come during a `vim.wait()`, so the real current window is back by then. It does
---come while that code asks for input on the command line (`input()`): that one is passed over. The
---look is made in the event, not scheduled: other code that waits could run first, and the look would
---draw during that wait. Called when a draw is done, not when it is asked for: a look during a long
---parse would start another draw in place of the one that waits for it, each time.
function check_reveals_when_idle()
  if vim.api.nvim_get_mode().mode == "t" then
    -- With the terminal as the current window, the draw took no line for the revealed one.
    if vim.bo.buftype ~= "terminal" and not terminal_check_pending then
      terminal_check_pending = true
      vim.defer_fn(check_reveals_in_terminal_mode, TERMINAL_POLL_MS)
    end
    return
  end
  if idle_check_pending then
    return
  end
  idle_check_pending = true
  vim.api.nvim_create_autocmd("SafeState", {
    group = global_group,
    desc = "rubric.nvim: look at the revealed lines after a draw",
    callback = function()
      if vim.api.nvim_get_mode().mode:sub(1, 1) == "c" then
        return false
      end
      idle_check_pending = false
      check_reveals()
      return true -- Removes the autocommand.
    end,
  })
end

---Whether `buf` is rendered.
---@param buf integer
---@return boolean
function M.is_enabled(buf)
  return attached[buf] ~= nil
end

---Draw every rendered buffer that a window shows: the revealed line follows the current window.
local function render_visible()
  for buf in pairs(attached) do
    if #vim.fn.win_findbuf(buf) > 0 then
      render(buf)
    end
  end
end

---The options whose value in one window, or for all of Neovim, changes what is drawn in others:
---a global one and one that is global unless a window has its own.
---@type table<string, boolean>
local SHARED_OPTIONS = { ambiwidth = true, emoji = true, listchars = true }

local options_pending = false

---An option that changes what fits a window, or how wide the text is, was set: draw the rendered
---buffers again, once for all the options set at a time. Later, not now: while an option of another window is set
---(`vim.wo[win]`), Neovim makes that window the current one for a moment, and a draw would take
---its cursor for the one that reveals a line. (An option of another buffer, `vim.bo[buf]`, is set
---with a window showing that buffer as the current one.) Nothing is drawn for an option of a window
---that shows no rendered buffer, unless only the global value is set (the window is not known then).
---@param option string
local function on_option_set(option)
  local buf = vim.api.nvim_win_get_buf(vim.api.nvim_get_current_win())
  local everywhere = SHARED_OPTIONS[option] or vim.v.option_command == "setglobal"
  if options_pending or not (everywhere or attached[buf]) then
    return
  end
  options_pending = true
  vim.schedule(function()
    options_pending = false
    render_visible()
  end)
end

---Windows in a WinScrolled or WinResized event (`v:event` keys that are window ids).
local function event_windows()
  local wins = {}
  for key in pairs(vim.v.event) do
    local win = tonumber(key)
    if win and vim.api.nvim_win_is_valid(win) then
      wins[#wins + 1] = win
    end
  end
  return wins
end

local function on_scrolled()
  local seen = {}
  for _, win in ipairs(event_windows()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if attached[buf] and not seen[buf] then
      seen[buf] = true
      render(buf)
    end
  end
end

-- A window was entered, or shows another buffer or one loaded again (`:edit`). Neovim may put the
-- cursor on its line only after these events (BufWinEnter comes with the cursor on line 1), and
-- without a CursorMoved when the window's cursor was at that position before. And the window may
-- be the current one only while the event runs. So look at the revealed lines once more when the
-- command is over.
-- In a special buffer that only floating windows show (wants_full()), a window that is only entered
-- keeps the options the plugin that owns it set. Also when that is about to change, or just did:
-- the draw then sets them or gives them back (sync_full()).
---@param got_buffer boolean the window shows the buffer from now on
local function on_win_enter(got_buffer)
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local state = attached[buf]
  local keep_custom = state ~= nil and not (state.full and wants_full(buf, state))
  require("rubric.winopts").entered(win, state ~= nil, got_buffer, keep_custom)
  render_visible()
  check_reveals_later()
end

---Whether the widths `buf` was last drawn with are no longer those of now: the width its lines wrap
---at, or what the width of its text depends on. Not before the first draw.
---@param buf integer
---@param state rubric.attach.State
---@return boolean
local function widths_changed(buf, state)
  if state.limit == nil then
    return false
  end
  local util = require("rubric.util")
  return (util.wrap_width(buf) or false) ~= state.limit or util.width_env(buf) ~= state.width_env
end

-- The width the lines of a buffer wrap at changes without an event when the text of a window
-- gets narrower or wider at the same window width ('number', 'signcolumn', 'foldcolumn', the
-- first sign, 'list'). A table or a diagram is drawn whole or cut by that width. And the width of the text itself
-- changes without one when an autocommand that is not `nested` sets 'tabstop', 'vartabstop',
-- 'ambiwidth' or 'emoji', and with setcellwidths(). Draw again when one is another than at the
-- last draw. Checked whenever a window showing the buffer is drawn, so kept cheap; the draw
-- records the widths it was made with, so it does not ask for a next one.
---@param buf integer
---@param state rubric.attach.State
local function watch_widths(buf, state)
  if state.widths_pending or not widths_changed(buf, state) then
    return
  end
  state.widths_pending = true
  vim.schedule(function()
    state.widths_pending = nil
    -- Another draw (on_option_set()) may have come first.
    if attached[buf] == state and vim.api.nvim_buf_is_loaded(buf) and widths_changed(buf, state) then
      render(buf)
    end
  end)
end

---What is wider than a window is drawn cut or left as text by things that change without an event: the
---closed folds, and 'conceallevel' set by an autocommand. Look at them after `buf` was drawn on the
---screen; the folds cannot be asked for while Neovim draws.
---@param buf integer
---@param state rubric.attach.State
local function watch_scroll(buf, state)
  local scroll = require("rubric.scroll")
  if state.scroll_pending or not scroll.has_asked(buf) then
    return
  end
  state.scroll_pending = true
  vim.schedule(function()
    state.scroll_pending = nil
    if attached[buf] == state and vim.api.nvim_buf_is_loaded(buf) and scroll.is_stale(buf) then
      render(buf)
    end
  end)
end

---A window opened, or given another buffer, without autocommands (`nvim_open_win()` with
---`noautocmd`, as preview windows are, or `:noautocmd buffer`) has no event that sets its options.
---It is noticed when Neovim draws it; an option cannot be set while Neovim draws, so that is
---scheduled. In a special buffer that only floating windows show (wants_full()), a window whose
---options the plugin that owns it set before that is left alone, as on_filetype() does.
---@param win integer
---@param buf integer
---@param state rubric.attach.State
local function watch_windows(win, buf, state)
  local winopts = require("rubric.winopts")
  if state.windows_pending or winopts.is_announced(win) then
    return
  end
  state.windows_pending = true
  vim.schedule(function()
    state.windows_pending = nil
    if attached[buf] ~= state or not vim.api.nvim_buf_is_loaded(buf) then
      return
    end
    -- First: it notes the options the windows have.
    sync_full(buf, state)
    if attached[buf] ~= state then
      return
    end
    winopts.sync_unannounced(buf, not state.full)
    -- The lines the window shows may not be drawn yet.
    render(buf)
  end)
end

---A special buffer is rendered in full or not by the windows that show it (wants_full()). Most
---changes of those come with a draw, which looks at that. No event tells of a floating window made
---a normal one (`nvim_win_set_config()`, `<C-w>L`), of one closed while another is current, or of
---one opened without autocommands: called whenever the screen is drawn, and draws the buffers again
---later, as nothing can be set while Neovim draws.
local function watch_full()
  for buf, state in pairs(attached) do
    if not state.full_pending and vim.api.nvim_buf_is_loaded(buf) and wants_full(buf, state) ~= state.full then
      state.full_pending = true
      vim.schedule(function()
        state.full_pending = nil
        if attached[buf] == state and vim.api.nvim_buf_is_loaded(buf) then
          render(buf)
        end
      end)
    end
  end
end

-- Tree-sitter highlighting started on a rendered buffer after it was enabled (a later
-- `vim.treesitter.start()`) is noticed when a window showing the buffer is drawn. The highlighter
-- cannot be replaced while Neovim draws, so that is scheduled. So is a draw for another width of
-- the text (watch_widths()), and setting the options of a window no event told of (watch_windows()).
-- And a window closed without a WinClosed event is noticed when the screen is drawn without it,
-- as is a rendered buffer wiped without events after its text stopped being watched, and a special
-- buffer shown in another kind of window (watch_full()), and what the mouse has mappings for.
local function watch_highlighters()
  local winopts = require("rubric.winopts")
  vim.api.nvim_set_decoration_provider(require("rubric.render").ns, {
    on_start = function()
      winopts.forget_closed()
      release_wiped()
      watch_full()
      -- A block that is cut came into a window, or is gone.
      require("rubric.mouse").update()
    end,
    on_win = function(_, win, buf)
      local state = attached[buf]
      if state then
        watch_windows(win, buf, state)
        watch_widths(buf, state)
        watch_scroll(buf, state)
      end
      if not state or state.conceals_pending or not state.full or not require("rubric.conceals").stale(buf) then
        return
      end
      state.conceals_pending = true
      vim.schedule(function()
        state.conceals_pending = nil
        if attached[buf] == state and vim.api.nvim_buf_is_loaded(buf) then
          strip_conceals(buf, state)
        end
      end)
    end,
  })
end

---Whether the insert being made started from Visual block mode (`<C-v>` and `I`, `A` or `c`).
local block_insert = false

---Whether an insert that started from Visual block mode is being made. Neovim repeats it on the other
---lines of the block when it ends, by how much its first line grew: nothing else may change that
---line until then.
---@return boolean
function M.in_block_insert()
  return block_insert
end

---Whether Normal mode was reached from the mode of a `<C-o>` command, and it is not known yet
---whether the insert is over (see on_ctrl_o_normal()).
local ctrl_o_normal = false

---Align the table that has the row `row` of `buf` once the command being run is over, if Neovim
---is in Normal mode then and `buf` is still the current buffer and rendered. The row is the one
---the insert ended on: the cursor may be elsewhere by then (a macro, keys typed ahead).
---@param buf integer
---@param row integer 0-based
---@param before? fun() called first, when the command is over
local function align_later(buf, row, before)
  local state = attached[buf]
  vim.schedule(function()
    if before then
      before()
    end
    -- Only in Normal mode: while an insert goes on, the text is not to change under it, and a
    -- change of the first line of an insert from Visual block mode would be repeated on the
    -- other lines of the block. The next time insert mode is left aligns then.
    if attached[buf] == state and vim.api.nvim_get_current_buf() == buf and vim.api.nvim_get_mode().mode == "n" then
      require("rubric.align").on_insert_leave(buf, row)
    end
  end)
end

-- Insert or Replace mode was left: align the table the cursor is in (lua/rubric/align.lua), when
-- Normal mode is what was reached. InsertLeave also comes with `<C-o>`, in the mode `niI`, which
-- is no end of the insert. And not ModeChanged: `:normal` run from insert mode (a mapping with
-- `<Cmd>normal! l<CR>`) changes the mode to Normal and back while the insert goes on, with no
-- InsertLeave.
-- The alignment is made now, so that what follows `<Esc>` in a mapping (`<Esc>:w<CR>`) has the
-- aligned text. But not after an insert from Visual block mode: Neovim still has to repeat what
-- was typed on the other lines of the block, and it reads that from how much the first line
-- grew, so aligning now would be repeated with it. That alignment waits until the command is
-- over. So does the one of an insert made inside a `<C-o>` command (`<C-o>:normal! ix<CR>`): the
-- insert around it may go on (on_ctrl_o_normal()).
local function on_insert_leave()
  local buf = vim.api.nvim_get_current_buf()
  local block = block_insert
  block_insert = false
  if not attached[buf] or ctrl_o_normal or vim.api.nvim_get_mode().mode ~= "n" then
    return
  end
  if block then
    align_later(buf, vim.api.nvim_win_get_cursor(0)[1] - 1)
  else
    require("rubric.align").on_insert_leave(buf)
  end
end

-- Normal mode was reached from the mode of a `<C-o>` command (`niI`, `niR` or `niV`: Insert,
-- Replace or Virtual Replace mode). Either the command ended the insert (`<C-o>:stopinsert`),
-- or it runs Normal mode commands and the insert goes on after it (`<C-o>:normal! l`): only when
-- the command is over does the mode tell which. Until then no insert that ends is the end of
-- the outer one.
local function on_ctrl_o_normal()
  local buf = vim.api.nvim_get_current_buf()
  block_insert = false
  if ctrl_o_normal then
    return
  end
  ctrl_o_normal = true
  align_later(buf, vim.api.nvim_win_get_cursor(0)[1] - 1, function()
    ctrl_o_normal = false
  end)
end

-- Autocommands for every window, created on the first enable().
local function create_global_autocmds()
  if global_group then
    return
  end
  global_group = vim.api.nvim_create_augroup("rubric", { clear = true })
  watch_highlighters()
  local function add(events, callback)
    vim.api.nvim_create_autocmd(events, {
      group = global_group,
      callback = function()
        callback()
      end,
    })
  end
  -- Before on_win_enter(), which goes by whether the buffer is rendered. BufReadPost and BufNewFile
  -- come for a buffer loaded without a window too (`bufload()`), BufWinEnter for one that reads
  -- no file ('buftype' "nofile"): that one is rendered again only once a window shows it.
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile", "BufWinEnter" }, {
    group = global_group,
    callback = function(args)
      M.on_loaded(args.buf)
    end,
  })
  add("BufWinEnter", function()
    require("rubric.topline").shown_again(vim.api.nvim_get_current_win())
    on_win_enter(true)
  end)
  add("WinEnter", function()
    on_win_enter(false)
  end)
  add({ "WinScrolled", "WinResized" }, on_scrolled)
  -- Neovim goes by the mappings of the current buffer, wherever the pointer is.
  add({ "WinEnter", "BufEnter", "VimEnter" }, function()
    require("rubric.mouse").update()
  end)
  -- After on_win_enter(): that one goes by the window that was current before the one entered.
  require("rubric.winopts").start(global_group)
  -- Also for disabled buffers: unloading detaches rubric's own parser, which must not be reused.
  vim.api.nvim_create_autocmd("BufUnload", {
    group = global_group,
    callback = function(args)
      require("rubric.render").forget(args.buf)
    end,
  })
  -- The syntax of a buffer was loaded, with its conceals: a filetype was set, `:syntax on`,
  -- `vim.treesitter.stop()`.
  vim.api.nvim_create_autocmd("Syntax", {
    group = global_group,
    callback = function(args)
      strip_syntax_later(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = global_group,
    callback = function(args)
      parsed_generation[args.buf] = nil
    end,
  })
  -- An insert left with CTRL-C has no InsertLeave. This comes before the ModeChanged of an insert,
  -- and not when one goes on after a `:normal`.
  add("InsertEnter", function()
    block_insert = false
  end)
  vim.api.nvim_create_autocmd("ModeChanged", {
    group = global_group,
    pattern = { "*:i*", "*:R*" },
    callback = function(args)
      -- The match is `old:new`, and "\22" is `<C-v>`. Kept over a `<C-o>` command: the insert goes
      -- on after it.
      if args.match:sub(1, 1) == "\22" then
        block_insert = true
      end
    end,
  })
  add("InsertLeave", on_insert_leave)
  vim.api.nvim_create_autocmd("ModeChanged", {
    group = global_group,
    pattern = { "niI:n", "niR:n", "niV:n" },
    callback = function()
      on_ctrl_o_normal()
    end,
  })
  add("ColorScheme", function()
    require("rubric.highlights").setup()
  end)
  -- What fits a window depends on 'wrap', on the columns beside the text and on the cell 'list'
  -- shows at the end of a line: a table or a Mermaid diagram wider than the text area of a window
  -- that wraps its lines is cut to it. And no diagram is drawn
  -- while 'ambiwidth' makes its glyphs two cells wide. (A sign column that appears by itself
  -- sets no option: watch_widths() sees the width change when the window is drawn.)
  -- The widths of the text, which the padding of code blocks and tables goes by, depend on the
  -- tab stops, 'ambiwidth' and 'emoji'. (Neovim has no OptionSet event for an option set in an
  -- autocommand that is not `nested`, and none for setcellwidths(): watch_widths() sees those.)
  vim.api.nvim_create_autocmd("OptionSet", {
    group = global_group,
    pattern = {
      "wrap",
      "ambiwidth",
      "number",
      "relativenumber",
      "numberwidth",
      "signcolumn",
      "foldcolumn",
      "statuscolumn",
      "list",
      "listchars",
      "tabstop",
      "vartabstop",
      "emoji",
    },
    callback = function(args)
      on_option_set(args.match)
    end,
  })
end

---Register the aliases of code block languages and forget which languages have a parser: one
---may have been installed since. None when code blocks are not rendered: the registration is
---global to Neovim, so rubric then makes none, and takes back the ones it made. A regex syntax
---that failed to load is tried again; the colors and the scratch buffers of the others are kept.
local function sync_languages()
  local languages = require("rubric.languages")
  local config = require("rubric.config").get().code
  languages.register(config.enabled and config.aliases or {})
  languages.reset()
  require("rubric.syntax").retry()
end

---Make `buf` be parsed again when the aliases changed since it last was, or when its parser was
---made before rubric's injection query could be read: highlighting may have
---parsed it before, and its code blocks were then read with the aliases of that time. That holds
---for every buffer, not only for the one rendered when the registration changed.
---@param buf integer
local function sync_parser(buf)
  local render_module = require("rubric.render")
  local generation = require("rubric.languages").generation()
  local injections_changed = render_module.sync_injections(buf)
  if injections_changed or (parsed_generation[buf] or 0) ~= generation then
    parsed_generation[buf] = generation
    render_module.invalidate(buf)
  end
end

local function buffer_group(buf)
  return "rubric.buf." .. buf
end

local function create_buffer_autocmds(buf)
  local group = vim.api.nvim_create_augroup(buffer_group(buf), { clear = true })
  local function add(events, callback)
    vim.api.nvim_create_autocmd(events, {
      group = group,
      buffer = buf,
      callback = function()
        callback(buf)
      end,
    })
  end
  -- Besides watch_text(), which sees every change: Neovim also fires TextChanged for a change
  -- made before the buffer was enabled, once it is idle, and that draw is kept. Both start the
  -- same timer, so a change still draws once.
  add({ "TextChanged", "TextChangedI", "TextChangedP" }, render_later)
  add({ "CursorMoved", "CursorMovedI" }, on_cursor_moved)
  -- Buffer numbers are not reused, so `user_disabled` and `user_enabled` need no cleanup.
  add("BufUnload", function()
    M.detach(buf, true)
  end)
end

---Stop rendering `buf`: remove its marks and autocommands, restore its windows' options. Unlike
---disable(), a later FileType event may render it again. The buffer gets the conceals of Neovim's
---own Markdown highlighting back.
---@param buf integer
---@param unloading? boolean the buffer is being unloaded: its highlighting is left to Neovim
function M.detach(buf, unloading)
  local state = attached[buf]
  if not state then
    return
  end
  attached[buf] = nil
  unwatched[buf] = nil
  stop_timer(state)
  pcall(vim.api.nvim_del_augroup_by_name, buffer_group(buf))
  require("rubric.render").clear(buf)
  require("rubric.elements.tables").forget(buf)
  require("rubric.scroll").forget(buf, unloading)
  require("rubric.keymaps").remove(buf)
  if unloading then
    require("rubric.conceals").forget(buf)
    require("rubric.legacy_conceals").forget(buf)
  else
    require("rubric.conceals").restore(buf)
    require("rubric.legacy_conceals").restore(buf)
  end
  if vim.api.nvim_buf_is_valid(buf) then
    sync_windows(buf)
  end
end

-- One warning per session for buffers opened with a missing parser; :Rubric enable is asked for,
-- so it warns every time.
local function warn_missing_parser(err, auto)
  require("rubric.log").warn("not rendering: %s", err)
  if not warned or not auto then
    warned = true
    require("rubric.util").notify(err .. ": Markdown is not rendered", vim.log.levels.WARN)
  end
end

---Render `buf`. One that is rendered already is left as it is, but for the options of its
---windows, which are set again, unless the changes of its text are no longer watched
---(watch_text()): then it is watched and drawn again.
---@param buf? integer default: the current buffer
---@param auto? boolean enabled because of its filetype
---@return boolean ok false when a parser is missing: the buffer stays raw, and a warning is shown
function M.enable(buf, auto)
  buf = buf or vim.api.nvim_get_current_buf()
  if not auto then
    user_disabled[buf] = nil
    user_enabled[buf] = true
  end
  if attached[buf] then
    local state = attached[buf]
    state.auto = state.auto and auto == true
    -- A special buffer the user now enabled loses Neovim's conceals, and gets what is not drawn
    -- while it keeps them (tables).
    local changed = sync_full(buf, state)
    if attached[buf] ~= state then
      return true
    end
    -- A FileType autocommand that ran before this one (a filetype plugin) may have set the
    -- options of its windows.
    sync_windows(buf)
    strip_conceals(buf, state)
    strip_syntax_later(buf)
    if not state.watched and vim.api.nvim_buf_is_loaded(buf) then
      -- The text may have changed unseen meanwhile.
      watch_text(buf, state)
      render(buf)
      check_reveals_later()
    elseif changed then
      render(buf)
      check_reveals_later()
    end
    return true
  end
  local ok, err = require("rubric.render").parsers_ok()
  if not ok then
    warn_missing_parser(err --[[@as string]], auto)
    return false
  end
  require("rubric.highlights").setup()
  sync_languages()
  sync_parser(buf)
  create_global_autocmds()
  attached[buf] = { auto = auto == true, reveal = false, full = false }
  attached[buf].full = wants_full(buf, attached[buf])
  require("rubric.winopts").rendered(buf)
  create_buffer_autocmds(buf)
  local state = attached[buf]
  watch_text(buf, state)
  require("rubric.keymaps").apply(buf)
  sync_windows(buf, true)
  render(buf)
  check_reveals_later()
  strip_syntax_later(buf)
  -- Once more after the other FileType autocommands: one of them may start tree-sitter
  -- highlighting (Neovim's Markdown filetype plugin does), which would otherwise keep its
  -- conceals until the next draw.
  vim.schedule(function()
    if attached[buf] == state and vim.api.nvim_buf_is_loaded(buf) then
      strip_conceals(buf, state)
    end
  end)
  return true
end

---Stop rendering `buf` until :Rubric enable or toggle.
---@param buf? integer default: the current buffer
---@return boolean ok
function M.disable(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  user_disabled[buf] = true
  user_enabled[buf] = nil
  M.detach(buf)
  return true
end

---Enable or disable `buf`.
---@param buf? integer default: the current buffer
---@return boolean ok
function M.toggle(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if attached[buf] then
    return M.disable(buf)
  end
  return M.enable(buf)
end

---Whether `filetype` is in `filetypes`. A compound filetype ("markdown.pandoc") is listed when
---it is, or one of its parts is, as Vim matches FileType autocommands.
---@param filetype string
---@param filetypes string[]
---@return boolean
function M.listed(filetype, filetypes)
  if vim.tbl_contains(filetypes, filetype) then
    return true
  end
  for _, part in ipairs(vim.split(filetype, ".", { plain = true })) do
    if vim.tbl_contains(filetypes, part) then
      return true
    end
  end
  return false
end

---Handle a FileType event: render a buffer of a listed filetype, stop rendering one that
---got another filetype or that `enabled = false` no longer renders (unless the user enabled it
---with :Rubric enable). The windows of a rendered buffer get rubric's options again: a filetype
---plugin or another FileType autocommand may set them (`setlocal conceallevel=0`), before this
---one or after it. So once now (enable()) and once when the event is over. Not the second time
---for a special buffer that only floating windows show (wants_full()): the plugin that fills a
---floating window sets its filetype and then the options of the window, and those are not a
---filetype plugin's.
---@param buf integer
function M.on_filetype(buf)
  local config = require("rubric.config").get()
  local wanted = config.enabled and M.listed(vim.bo[buf].filetype, config.filetypes)
  local state = attached[buf]
  if user_enabled[buf] then
    M.enable(buf)
  elseif wanted and not user_disabled[buf] then
    M.enable(buf, true)
  elseif state and state.auto and not wanted then
    M.detach(buf)
  end
  state = attached[buf]
  if state and not state.winopts_pending then
    state.winopts_pending = true
    vim.schedule(function()
      state.winopts_pending = nil
      if attached[buf] ~= state or not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      if wants_full(buf, state) ~= state.full then
        render(buf)
      elseif state.full then
        sync_windows(buf)
      end
    end)
  end
end

---Handle a buffer that was loaded: render one the user enabled with :Rubric enable again.
---Unloading it stopped that (BufUnload), and no FileType event follows the loading of a file
---whose filetype is not detected.
---@param buf integer
function M.on_loaded(buf)
  if user_enabled[buf] and not attached[buf] and vim.api.nvim_buf_is_loaded(buf) then
    M.enable(buf)
  end
end

---Decide again for every loaded buffer, after setup() changed the options: a lazy-loaded plugin
---may have rendered buffers with the defaults before setup() ran. Buffers the user enabled or
---disabled keep that choice. Rendered buffers get the keys of |rubric-keymaps| again.
function M.refresh()
  sync_languages()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      local was_attached = attached[buf] ~= nil
      M.on_filetype(buf)
      -- enable() leaves a buffer it renders already as drawn: draw it with the new options.
      if was_attached then
        sync_parser(buf)
        render(buf)
        check_reveals_later()
      end
      -- The keys of the editing helpers may have changed too.
      if attached[buf] then
        require("rubric.keymaps").apply(buf)
      end
    end
  end
end

return M
