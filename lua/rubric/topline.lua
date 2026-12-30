---@brief Keeps windows where they are, line by line, while blocks of the scroll view (lua/rubric/scroll.lua)
--- are at their top. The rows of such a group are hidden and its lines are virtual lines above a visible
--- row, so Neovim, which starts a window at a row, does not know at which line of the group a window
--- starts: it goes past all lines at once, or back to the first one, when the cursor moves into the
--- group, the window is scrolled by several lines, the text changes, or another window is entered.
---
--- So the line at the top of each window is kept here. `capture()`, before a draw, finds out what became
--- of it: whether the window was scrolled, and how far (by the key, see `steps_of()`), or Neovim only
--- lost the place. `restore()`, after the draw, puts each window at its line again. In between the text
--- may have changed: the line is kept with an extmark.

local M = {}

---@class rubric.topline.Host a visible row, with the lines of a group that are above it
---@field row integer 0-based
---@field from integer the first of the hidden rows right before it, or `row` when there is none
---@field start integer the first of the lines above it, 0-based in the group
---@field count integer how many there are

---@class rubric.topline.Group rows shown by lines; a row that shows its text counts as one line, its own
---@field first integer 0-based
---@field last integer
---@field count integer the lines
---@field line_of table<integer, integer> the line of each row, 0-based
---@field hosts rubric.topline.Host[]

---@class rubric.topline.View
---@field topline integer
---@field topfill integer
---@field lnum integer

---@class rubric.topline.State a window as it was last seen
---@field buf integer
---@field tick integer the changedtick then
---@field view rubric.topline.View
---@field group rubric.topline.Group|nil the one at its top
---@field line integer|nil the line of the group at its top
---@field mark integer|nil the extmark on the row of that line, or of the next one that has a row
---@field delta integer|nil from the line of that row to the line at the top

---@type table<integer, rubric.topline.State> by window
local states = {}
---@type table<integer, { tick: integer, groups: rubric.topline.Group[] }> by buffer, as last drawn
local drawn = {}

local ns = vim.api.nvim_create_namespace("rubric.topline")

---The last key typed, while a buffer has groups.
---@type string|nil
local last_key
local watching = false

---The keys that scroll a window: the direction, and what tells the number of lines.
---@type table<string, { [1]: 1|-1, [2]: "line"|"wheel"|"half"|"page" }>
local SCROLL_KEYS = {
  [vim.keycode("<C-e>")] = { 1, "line" },
  [vim.keycode("<C-y>")] = { -1, "line" },
  [vim.keycode("<ScrollWheelDown>")] = { 1, "wheel" },
  [vim.keycode("<ScrollWheelUp>")] = { -1, "wheel" },
  [vim.keycode("<C-d>")] = { 1, "half" },
  [vim.keycode("<C-u>")] = { -1, "half" },
  [vim.keycode("<C-f>")] = { 1, "page" },
  [vim.keycode("<PageDown>")] = { 1, "page" },
  [vim.keycode("<C-b>")] = { -1, "page" },
  [vim.keycode("<PageUp>")] = { -1, "page" },
}

---Watch the keys while a buffer has groups, and only then.
local function watch_keys()
  local needed = next(drawn) ~= nil
  if needed == watching then
    return
  end
  watching = needed
  last_key = nil
  vim.on_key(needed and function(key)
    last_key = key
  end or nil, ns)
end

---@param win integer
---@return integer
local function height_of(win)
  local info = vim.fn.getwininfo(win)[1]
  return info.height
end

---How far the last key scrolls `win`, in lines; negative for up. Nil when it does not scroll.
---@param win integer
---@return integer|nil
local function steps_of(win)
  local key = last_key and SCROLL_KEYS[last_key]
  if not key or vim.api.nvim_get_mode().mode:sub(1, 1) == "i" and key[2] ~= "wheel" then
    return nil
  end
  local count = vim.v.count1
  if key[2] == "wheel" then
    count = tonumber(vim.o.mousescroll:match("ver:(%d+)")) or 3
  elseif key[2] == "half" then
    -- A count sets the option.
    count = math.max(vim.wo[win].scroll, 1)
  elseif key[2] == "page" then
    count = count * math.max(height_of(win) - 2, 1)
  end
  return key[1] * count
end

---The lines 'scrolloff' keeps between the cursor and the edges of `win`.
---@param win integer
---@param own integer the screen lines of the cursor's row
---@return integer
local function margin_of(win, own)
  return math.min(vim.wo[win].scrolloff, math.max(math.floor((height_of(win) - own) / 2), 0))
end

---The screen lines the text of `row` takes in `win`, whether it is hidden now or not.
---@param win integer
---@param row integer
---@return integer
local function text_lines(win, row)
  if not vim.wo[win].wrap then
    return 1
  end
  local width = vim.api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
  local text = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), row, row + 1, false)[1] or ""
  return math.max(math.ceil(vim.fn.strdisplaywidth(text) / math.max(width, 1)), 1)
end

---@param win integer
---@return rubric.topline.View
local function view_of(win)
  local view = vim.api.nvim_win_call(win, vim.fn.winsaveview)
  return { topline = view.topline, topfill = view.topfill, lnum = view.lnum }
end

---The line at the top of a window with this view, when that is in a group.
---@param groups rubric.topline.Group[]
---@param view rubric.topline.View
---@return rubric.topline.Group|nil
---@return integer|nil line
local function read(groups, view)
  local top = view.topline - 1
  for _, group in ipairs(groups) do
    for _, host in ipairs(group.hosts) do
      if top >= host.from and top <= host.row then
        if top < host.row and view.topfill == 0 then
          -- From a hidden row on, all lines above the host are in sight.
          return group, host.start
        elseif host.row > group.last and view.topfill == 0 then
          return nil, nil
        end
        -- Also with a hidden row at the top: CTRL-Y leaves such a view, that Neovim cannot show.
        return group, host.start + math.max(host.count - view.topfill, 0)
      end
    end
  end
  return nil, nil
end

---@param group rubric.topline.Group
---@param row integer
---@return boolean
local function has(group, row)
  return row >= group.first and row <= group.last
end

---The visible row after a group, that has its last lines above it; nil at the end of the buffer.
---@param group rubric.topline.Group
---@return integer|nil
local function row_after(group)
  local host = group.hosts[#group.hosts]
  return host and host.row > group.last and host.row or nil
end

---The screen lines from the row after a group to the end of `row`.
---@param win integer
---@param after integer
---@param row integer
---@return integer
local function lines_after(win, after, row)
  return vim.api.nvim_win_text_height(win, { start_row = after, start_vcol = 0, end_row = row }).all
end

---Move the cursor of `win` into the lines in sight when `line` is the one at its top, as Neovim does
---when it scrolls a window.
---@param win integer
---@param group rubric.topline.Group
---@param line integer
---@param cursor integer its row
local function drag_cursor(win, group, line, cursor)
  local height, after = height_of(win), row_after(group)
  local margin = margin_of(win, has(group, cursor) and text_lines(win, cursor) or 1)
  local below = group.count - line
  local target
  if cursor > group.last and after then
    if below + lines_after(win, after, cursor) <= height then
      return
    end
    local row = after
    while row < cursor and below + lines_after(win, after, row + 1) <= height do
      row = row + 1
    end
    target = below + lines_after(win, after, row) <= height and row or nil
  elseif has(group, cursor) then
    local at = group.line_of[cursor]
    if at >= line + margin and at + text_lines(win, cursor) <= line + height - margin then
      return
    end
  end
  if not target then
    local up = cursor < group.first or has(group, cursor) and group.line_of[cursor] < line + margin
    if up then
      -- The first row in sight.
      for row = group.first, group.last do
        if group.line_of[row] >= line + margin then
          target = row
          break
        end
      end
      target = target or after or group.last
    else
      -- The last one.
      for row = group.last, group.first, -1 do
        local at = group.line_of[row]
        if at <= line or at + text_lines(win, row) <= line + height - margin then
          target = row
          break
        end
      end
      target = target or group.first
    end
  end
  if target ~= cursor then
    vim.api.nvim_win_call(win, function()
      vim.fn.winrestview({ lnum = target + 1 })
    end)
  end
end

---The line to have at the top of `win` for the cursor to be in sight on `row` of `group`, when `line` was
---there: none other when it is, else the row is brought into the middle if it is far away, as Neovim
---does. A row that is near is left to put().
---@param win integer
---@param group rubric.topline.Group
---@param line integer
---@param row integer
---@return integer
local function line_for(win, group, line, row)
  local height, at, own = height_of(win), group.line_of[row], text_lines(win, row)
  local away = math.max(line - at, at + own - (line + height))
  if away >= height - 1 then
    return math.max(at - math.floor((height - own) / 2), 0)
  end
  return line
end

---Note that `win` shows `view`, with `line` of `group` at its top when it is in a group.
---@param win integer
---@param buf integer
---@param view rubric.topline.View
---@param group rubric.topline.Group|nil
---@param line integer|nil
local function note(win, buf, view, group, line)
  local old = states[win]
  local mark = old and old.buf == buf and old.mark or nil
  if old and old.mark and not mark and vim.api.nvim_buf_is_valid(old.buf) then
    vim.api.nvim_buf_del_extmark(old.buf, ns, old.mark)
  end
  ---@type rubric.topline.State
  local state = { buf = buf, tick = vim.api.nvim_buf_get_changedtick(buf), view = view }
  if group and line then
    local at = group.last
    for row = group.first, group.last do
      if group.line_of[row] >= line then
        at = row
        break
      end
    end
    state.group, state.line = group, line
    state.delta = line - group.line_of[at]
    state.mark = vim.api.nvim_buf_set_extmark(buf, ns, at, 0, { id = mark, strict = false })
  elseif mark then
    vim.api.nvim_buf_del_extmark(buf, ns, mark)
  end
  states[win] = state
end

---Find out what line is at the top of `win` now, and move its cursor into sight when it was scrolled.
---@param win integer
---@param buf integer
---@param groups rubric.topline.Group[]
local function look(win, buf, groups)
  local view = view_of(win)
  local last = states[win] --[[@as rubric.topline.State?]]
  if last and (last.buf ~= buf or last.tick ~= vim.api.nvim_buf_get_changedtick(buf)) then
    last = nil
  end
  if last and vim.deep_equal(last.view, view) then
    return
  end
  local group, line = read(groups, view)
  local cursor = view.lnum - 1
  if last then
    local scrolled = last.view.topline ~= view.topline or last.view.topfill ~= view.topfill
    local steps = scrolled and steps_of(win) or nil
    ---@type rubric.topline.Group|nil, integer|nil
    local by_key, to
    if steps and last.group then
      by_key, to = last.group, last.line + steps
    elseif steps and steps > 0 and group and last.view.topline <= group.first then
      -- Into a group from the text above it.
      local passed = vim.api.nvim_win_text_height(
        win,
        { start_row = last.view.topline - 1, start_vcol = 0, end_row = group.first - 1 }
      ).all
      by_key, to = group, steps - passed - last.view.topfill
    end
    if by_key and to and to >= 0 and to < by_key.count then
      group, line = by_key, to
      drag_cursor(win, group, line, cursor)
      view = view_of(win)
      -- The key is done: what Neovim corrects after it is no other step.
      last_key = nil
    elseif not steps and last.view.lnum ~= view.lnum then
      -- The cursor moved. In a group, Neovim takes its row for one that was not in sight.
      local after = last.group and row_after(last.group)
      local below = last.group and last.group.count - last.line
      if
        last.group
        and (
          has(last.group, cursor)
          or after and cursor > last.group.last and below + lines_after(win, after, cursor) <= height_of(win)
        )
      then
        local kept = last.group --[[@as rubric.topline.Group]]
        local at = last.line --[[@as integer]]
        group, line = kept, has(kept, cursor) and line_for(win, kept, at, cursor) or at
      elseif group and has(group, cursor) then
        line = cursor == group.first and 0 or group.line_of[cursor]
      end
    end
  end
  note(win, buf, view, group, line)
end

---See where the windows of `buf` are. To be called before it is drawn again.
---@param buf integer
function M.capture(buf)
  local last = drawn[buf]
  -- After a change of the text the last draw tells nothing of the views: the lines are kept as they were.
  if not last or last.tick ~= vim.api.nvim_buf_get_changedtick(buf) then
    return
  end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    look(win, buf, last.groups)
  end
end

---The line of `group` to have at the top of a window that showed the rows as text. On the first row of
---the buffer that is the first line, the border of a table: nothing else can be above it.
---@param view rubric.topline.View
---@param group rubric.topline.Group
---@return integer|nil
local function line_from_text(view, group)
  local top = view.topline - 1
  if top == 0 and group.first == 0 then
    return 0
  end
  return top > group.first and has(group, top) and group.line_of[top] or nil
end

---The line of `group`, one of a new draw, that is to be at the top of `win`.
---@param win integer
---@param buf integer
---@param group rubric.topline.Group
---@return integer|nil
local function line_in(win, buf, group)
  local state = states[win]
  if not state or state.buf ~= buf then
    return line_from_text(view_of(win), group)
  end
  if state.mark and not state.group and view_of(win).topline ~= state.view.topline then
    return line_from_text(view_of(win), group)
  elseif state.mark then
    local row = vim.api.nvim_buf_get_extmark_by_id(buf, ns, state.mark, {})[1]
    if row and has(group, row) then
      return math.min(math.max(group.line_of[row] + state.delta, 0), group.count - 1)
    end
  elseif state.tick == vim.api.nvim_buf_get_changedtick(buf) then
    -- The rows were text until this draw.
    return line_from_text(state.view, group)
  end
  return nil
end

---The rows of `group`, one of a new draw, that must stay visible for windows that are not the current
---one: Neovim keeps the cursor of a window in sight, so a window that starts in the middle of the
---group can only stay there while the row of its cursor is visible.
---@param buf integer
---@param group rubric.topline.Group without hosts yet
---@return table<integer, true>
function M.rows_to_show(buf, group)
  local rows = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local cursor = vim.api.nvim_win_get_cursor(win)[1] - 1
    if win ~= vim.api.nvim_get_current_win() and has(group, cursor) then
      local line = line_in(win, buf, group)
      if line and (line > 0 or group.line_of[cursor] + text_lines(win, cursor) > height_of(win)) then
        rows[cursor] = true
      end
    end
  end
  return rows
end

---Put `win` at `line` of `group`, or as near as its cursor allows.
---@param win integer
---@param group rubric.topline.Group
---@param line integer
local function put(win, group, line)
  local cursor = vim.api.nvim_win_get_cursor(win)[1] - 1
  local after, height = row_after(group), height_of(win)
  local topline, topfill
  if has(group, cursor) then
    local own, at = text_lines(win, cursor), group.line_of[cursor]
    local margin = margin_of(win, own)
    line = math.max(line, at + own + margin - height)
    line = math.max(math.min(line, at - margin), 0)
  elseif cursor < group.first or not after or group.count - line + lines_after(win, after, cursor) > height then
    return
  end
  for _, host in ipairs(group.hosts) do
    -- The first row that has the line above it, or is it.
    if host.start + host.count >= line and (host.row <= group.last or line < group.count) then
      topline, topfill = host.row + 1, host.start + host.count - line
      break
    end
  end
  if not topline then
    return
  end
  vim.api.nvim_win_call(win, function()
    local view = vim.fn.winsaveview()
    if view.topline ~= topline or view.topfill ~= topfill then
      vim.fn.winrestview({ topline = topline, topfill = topfill })
    end
  end)
end

---Put the windows of `buf` back at their lines. To be called when it was drawn.
---@param buf integer
---@param groups rubric.topline.Group[] from top to bottom
function M.restore(buf, groups)
  drawn[buf] = #groups > 0 and { tick = vim.api.nvim_buf_get_changedtick(buf), groups = groups } or nil
  watch_keys()
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if #groups == 0 and not states[win] then
      -- Nothing to keep, nor to note: the rows at the top may become a group later.
      note(win, buf, view_of(win))
    else
      local found = false
      for _, group in ipairs(groups) do
        local line = line_in(win, buf, group)
        if line then
          put(win, group, line)
          found = true
          break
        end
      end
      local view, state = view_of(win), states[win]
      local group, line = read(groups, view)
      if not (group or found) and state and state.buf == buf and state.mark then
        -- The group is text for now, maybe for one draw only: a floating window that opens shows the
        -- buffer for a moment. The line is kept as long as the window stays where it is.
        local moved = not state.group and state.view.topline ~= view.topline
        state.group, state.view, state.tick = nil, view, vim.api.nvim_buf_get_changedtick(buf)
        if moved then
          note(win, buf, view)
        end
      else
        note(win, buf, view, group, line)
      end
    end
  end
  for win in pairs(states) do
    if not vim.api.nvim_win_is_valid(win) then
      states[win] = nil
    end
  end
end

---Forget what is kept of `buf`.
---@param buf integer
function M.forget(buf)
  drawn[buf] = nil
  watch_keys()
  for win, state in pairs(states) do
    if state.buf == buf then
      states[win] = nil
    end
  end
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
end

return M
