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
---@field away true|nil its tab page is not the current one
---@field delta integer|nil from the line of that row to the line at the top

---@type table<integer, rubric.topline.State> by window
local states = {}
---@type table<integer, { tick: integer, groups: rubric.topline.Group[] }> by buffer, as last drawn
local drawn = {}

local ns = vim.api.nvim_create_namespace("rubric.topline")

---The last key typed, while a buffer has groups; nil for one that goes with the key before it.
---@type string|nil
local last_key
local after_prefix = false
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
  [vim.keycode("<S-Down>")] = { 1, "page" },
  [vim.keycode("<S-Up>")] = { -1, "page" },
  [vim.keycode("<S-ScrollWheelDown>")] = { 1, "page" },
  [vim.keycode("<S-ScrollWheelUp>")] = { -1, "page" },
  [vim.keycode("<C-ScrollWheelDown>")] = { 1, "page" },
  [vim.keycode("<C-ScrollWheelUp>")] = { -1, "page" },
}

-- Of the keys above, those that do something else in Insert mode.
local NOT_IN_INSERT = {}
for _, key in ipairs({ "<C-e>", "<C-y>", "<C-d>", "<C-u>", "<C-f>", "<C-b>" }) do
  NOT_IN_INSERT[vim.keycode(key)] = true
end

-- The keys that move the cursor to a line of the window, and those that make another command of the next key.
local WINDOW_KEYS = { H = true, M = true, L = true }
local PREFIXES = { ["'"] = true, ["`"] = true, g = true, z = true, ["["] = true, ["]"] = true }

---@type fun()
local look_at_window_key

---Watch the keys while a buffer has groups, and only then.
local function watch_keys()
  local needed = next(drawn) ~= nil
  if needed == watching then
    return
  end
  watching = needed
  last_key, after_prefix = nil, false
  vim.on_key(needed and function(key)
    last_key = not after_prefix and key or nil
    after_prefix = not after_prefix and PREFIXES[key] or false
    if WINDOW_KEYS[last_key] then
      vim.schedule(look_at_window_key)
    end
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
  local inserting = vim.api.nvim_get_mode().mode:find("^[iR]") ~= nil
  if not key or inserting and NOT_IN_INSERT[last_key] then
    return nil
  end
  local count = inserting and 1 or vim.v.count1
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
  if row < after then
    -- Another element hides it, until the next draw.
    return 0
  end
  return vim.api.nvim_win_text_height(win, { start_row = after, start_vcol = 0, end_row = row }).all
end

---Move the cursor of `win` into the lines in sight when `line` is the one at its top, as Neovim does
---when it scrolls a window.
---@param win integer
---@param group rubric.topline.Group
---@param line integer
---@param cursor integer the row it was on: Neovim may have moved it past lines it does not count
local function drag_cursor(win, group, line, cursor)
  local function move_to(row)
    if vim.api.nvim_win_get_cursor(win)[1] ~= row + 1 then
      vim.api.nvim_win_call(win, function()
        vim.fn.winrestview({ lnum = row + 1 })
      end)
    end
  end
  local height, after = height_of(win), row_after(group)
  local margin = margin_of(win, has(group, cursor) and text_lines(win, cursor) or 1)
  local below = group.count - line
  local target
  if cursor > group.last and after then
    if below + lines_after(win, after, cursor) <= height then
      move_to(cursor)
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
      move_to(cursor)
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
  move_to(target)
end

---The last row of `group` that is at `line` or before it.
---@param group rubric.topline.Group
---@param line integer
---@return integer
local function row_at(group, line)
  for row = group.last, group.first + 1, -1 do
    if group.line_of[row] <= line then
      return row
    end
  end
  return group.first
end

---The row the cursor of `win` goes to with the last key when that is `H`, `M` or `L` and the row is one
---of a group, or below one: Neovim counts its rows without the lines of the group.
---@param win integer
---@param groups rubric.topline.Group[]
---@param last rubric.topline.State the window before the key
---@return integer|nil row
local function window_row(win, groups, last)
  if not WINDOW_KEYS[last_key] or not vim.api.nvim_get_mode().mode:find("^[nvV\22]") then
    return nil
  end
  local height, cursor = height_of(win), last.view.lnum - 1
  local group, passed = last.group, 0
  if group then
    passed = -last.line
  else
    for _, other in ipairs(groups) do
      if other.first >= last.view.topline - 1 then
        group = other
        break
      end
    end
    if not group or not group.hosts[1] then
      return nil
    end
    passed = last.view.topfill
    if group.first >= last.view.topline then
      passed = passed
        + vim.api.nvim_win_text_height(
          win,
          { start_row = last.view.topline - 1, start_vcol = 0, end_row = group.first - 1 }
        ).all
    end
  end
  local off = math.max(vim.v.count1 - 1, margin_of(win, 1))
  -- The screen line, then the line of the group.
  local line = last_key == "H" and off or last_key == "L" and height - 1 - off or math.floor((height - 1) / 2)
  line = line - passed
  if line < 0 then
    return nil
  end
  if last_key ~= "H" and has(group, cursor) and line > group.line_of[cursor] then
    -- The row that shows its text may take several.
    line = math.max(line - text_lines(win, cursor) + 1, group.line_of[cursor])
  end
  if line < group.count then
    return row_at(group, line)
  end
  local row, count = row_after(group), vim.api.nvim_buf_line_count(last.buf)
  if not row then
    return group.last
  end
  local after = row
  while row + 1 < count and lines_after(win, after, row + 1) <= line - group.count + 1 do
    row = row + 1
  end
  return row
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

---The line at the top of `win` when a key scrolled it by `steps`: the group it is in, and which one, or
---nil when it is not in a group.
---@param win integer
---@param groups rubric.topline.Group[]
---@param last rubric.topline.State the window before the key
---@param steps integer
---@return rubric.topline.Group|nil
---@return integer|nil line
local function top_after_scroll(win, groups, last, steps)
  local group, line = last.group, last.line
  if group and line then
    line = line + steps
  elseif steps > 0 then
    -- Into a group from the text above it.
    for _, below in ipairs(groups) do
      if last.view.topline <= below.first then
        local passed = vim.api.nvim_win_text_height(
          win,
          { start_row = last.view.topline - 1, start_vcol = 0, end_row = below.first - 1 }
        ).all
        group, line = below, steps - passed - last.view.topfill
        break
      end
    end
  end
  if group and line and line >= 0 and line < group.count then
    return group, line
  end
  return nil, nil
end

---The line to have at the top of `win` when its cursor moved to another row: in a group, Neovim takes
---that row for one that was not in sight, and scrolls to it.
---@param win integer
---@param last rubric.topline.State the window before the move
---@param cursor integer the row
---@param group rubric.topline.Group|nil the one at the top now
---@param line integer|nil its line there
---@return rubric.topline.Group|nil
---@return integer|nil line
local function top_after_move(win, last, cursor, group, line)
  local kept, at = last.group, last.line
  if kept and at then
    local after = row_after(kept)
    if has(kept, cursor) then
      return kept, line_for(win, kept, at, cursor)
    elseif after and cursor > kept.last and kept.count - at + lines_after(win, after, cursor) <= height_of(win) then
      return kept, at
    end
  end
  if group and has(group, cursor) then
    return group, cursor == group.first and 0 or group.line_of[cursor]
  end
  return group, line
end

---Put the cursor of `win` on `row`, with the window where it was in `last`.
---@param win integer
---@param last rubric.topline.State
---@param row integer
local function go_to(win, last, row)
  vim.api.nvim_win_call(win, function()
    vim.fn.winrestview({ lnum = row + 1, topline = last.view.topline, topfill = last.view.topfill })
  end)
end

---Find out what line is at the top of `win` now, and move its cursor into sight when it was scrolled.
---@param win integer
---@param buf integer
---@param groups rubric.topline.Group[]
local function look(win, buf, groups)
  local view = view_of(win)
  local last = states[win] --[[@as rubric.topline.State?]]
  if not last or last.buf ~= buf then
    note(win, buf, view, read(groups, view))
    return
  elseif last.away then
    -- Its tab page is entered again: the line is kept as it was.
    last.away, last.view = nil, view
    return
  elseif vim.deep_equal(last.view, view) then
    return
  end

  local group, line = read(groups, view)
  local moved = last.view.lnum ~= view.lnum
  local scrolled = last.view.topline ~= view.topline or last.view.topfill ~= view.topfill
  local steps = scrolled and steps_of(win) or nil
  if steps then
    local kind = SCROLL_KEYS[last_key][2]
    local by_key, to = top_after_scroll(win, groups, last, steps)
    if by_key and to then
      local from = last.view.lnum - 1
      if last.group == by_key and has(by_key, from) and (kind == "half" or kind == "page") then
        -- The cursor keeps its place in the window.
        from = row_at(by_key, math.max(by_key.line_of[from] + to - last.line, 0))
      end
      group, line = by_key, to
      drag_cursor(win, group, line, from)
      view = view_of(win)
      -- The key is done: what Neovim corrects after it is no other step.
      last_key = nil
    end
  elseif moved then
    local row = window_row(win, groups, last)
    if row then
      go_to(win, last, row)
      last_key = nil
      group, line, view = last.group, last.line, view_of(win)
    else
      group, line = top_after_move(win, last, view.lnum - 1, group, line)
    end
  end
  note(win, buf, view, group, line)
end

---Move the cursor for a key of WINDOW_KEYS that did nothing: Neovim took the cursor to be on that line.
function look_at_window_key()
  local win = vim.api.nvim_get_current_win()
  local buf, last = vim.api.nvim_win_get_buf(win), states[win]
  local groups = drawn[buf]
  if
    not (groups and last and last.buf == buf and WINDOW_KEYS[last_key])
    or groups.tick ~= vim.api.nvim_buf_get_changedtick(buf)
    or not vim.deep_equal(last.view, view_of(win))
  then
    return
  end
  local row = window_row(win, groups.groups, last)
  last_key = nil
  if row and row ~= last.view.lnum - 1 then
    go_to(win, last, row)
  end
end

---The windows of the current tab page that show `buf`.
---@param buf integer
---@return integer[]
local function windows_of(buf)
  local tab = vim.api.nvim_get_current_tabpage()
  return vim.tbl_filter(function(win)
    return vim.api.nvim_win_get_tabpage(win) == tab
  end, vim.fn.win_findbuf(buf))
end

---See where the windows of `buf` are. To be called before it is drawn again.
---@param buf integer
function M.capture(buf)
  local last = drawn[buf]
  -- After a change of the text the last draw tells nothing of the views: the lines are kept as they were.
  if not last or last.tick ~= vim.api.nvim_buf_get_changedtick(buf) then
    return
  end
  for _, win in ipairs(windows_of(buf)) do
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
    -- All lines were replaced, which moves the marks out of them.
    local was = state.group
    if was and was.first == group.first and was.count == group.count then
      return state.line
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
  for _, win in ipairs(windows_of(buf)) do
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
    if states[win] then
      states[win].away = true
    end
  end
  for _, win in ipairs(windows_of(buf)) do
    if states[win] then
      states[win].away = nil
    end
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
