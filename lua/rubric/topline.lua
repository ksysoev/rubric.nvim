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
---@field above integer how many of them, the first ones, are of the element above the group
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
---@field height integer
---@field wish { first: integer, line: integer }|nil the group and the line that a window that got smaller had at its top
---@field group rubric.topline.Group|nil the one at its top
---@field line integer|nil the line of the group at its top
---@field mark integer|nil the extmark on the row of that line, or of the next one that has a row
---@field view_after { topline: integer, topfill: integer }|nil where it is to start after the next draw, when that is in no group
---@field undrawn true|nil the line was found by look(), and the buffer is not drawn since
---@field entering true|nil it is given its buffer again: see shown_again()
---@field away true|nil its tab page is not the current one
---@field delta integer|nil from the line of that row to the line at the top

---@type table<integer, rubric.topline.State> by window
local states = {}
---@type table<integer, { tick: integer, lines: integer, groups: rubric.topline.Group[] }> by buffer, as last drawn
local drawn = {}

local ns = vim.api.nvim_create_namespace("rubric.topline")

---The last key typed as a command of its own, while a buffer has groups; nil for one that belongs to the
---command before it (the motion of an operator, the character of `f`).
---@type string|nil
local last_key
---The key that waits for the next one, and the one the last key belonged to.
---@type string|nil, string|nil
local pending, prefix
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
local PREFIXES = {}
for key in ("'`gz[]Zftrm\"q@FT"):gmatch(".") do
  PREFIXES[key] = true
end
local CTRL_W = vim.keycode("<C-w>")
PREFIXES[CTRL_W] = true

---@type fun()
local look_at_window_key

---Note a key: whether it is a command of its own.
---@param key string
local function note_key(key)
  if pending then
    prefix, last_key = pending, nil
    if not (pending == CTRL_W and key:find("^%d$")) then
      pending = nil
    end
    -- It tells only of what this command does: `zz` may change nothing.
    vim.schedule(function()
      prefix = nil
    end)
    return
  end
  prefix, last_key = nil, key
  local mode = vim.api.nvim_get_mode().mode
  if not mode:find("^[nvV\22]") then
    return
  end
  -- `q` ends a recording without another key.
  if PREFIXES[key] and not (key == "q" and vim.fn.reg_recording() ~= "") then
    pending = key
  end
  if mode:sub(1, 2) == "no" then
    last_key = nil
  elseif WINDOW_KEYS[key] then
    vim.schedule(look_at_window_key)
  end
end

---Watch the keys while a buffer has groups, and only then.
local function watch_keys()
  local needed = next(drawn) ~= nil
  if needed == watching then
    return
  end
  watching = needed
  last_key, pending, prefix = nil, nil, nil
  vim.on_key(needed and note_key or nil, ns)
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
    -- With one window the option tells the size of a page.
    local wins = vim.tbl_filter(function(other)
      return vim.api.nvim_win_get_config(other).relative == ""
    end, vim.api.nvim_tabpage_list_wins(0))
    local lines = #wins == 1 and vim.o.window < vim.o.lines - 1 and vim.o.window or height_of(win)
    count = count * math.max(lines - 2, 1)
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
  local state = { buf = buf, tick = vim.api.nvim_buf_get_changedtick(buf), view = view, height = height_of(win) }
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

---A place between two screen lines: before a line of a group, or before a row, or one of the virtual
---lines above it that are of no group.
---@class rubric.topline.Place
---@field group rubric.topline.Group|nil
---@field line integer|nil
---@field row integer|nil
---@field fill integer|nil the virtual lines above the row that come after the place

---Goes through the lines of `win` one by one, those of groups included. Only while `win` is the current
---window (nvim_win_call()).
---@class rubric.topline.Walker
---@field win integer
---@field groups rubric.topline.Group[]
---@field count integer the lines of the buffer
local Walker = {}
Walker.__index = Walker

---The screen lines the text of a row takes that is in no group, and the virtual lines above it that are
---of no group.
---@param row integer
---@return integer text
---@return integer fill
function Walker:height(row)
  local height = vim.api.nvim_win_text_height(self.win, { start_row = row, end_row = row })
  local fill = height.fill
  for _, group in ipairs(self.groups) do
    if row_after(group) == row then
      fill = fill - group.hosts[#group.hosts].count
    end
  end
  return height.all - height.fill, math.max(fill, 0)
end

---@param row integer
---@return rubric.topline.Group|nil
function Walker:group_of(row)
  for _, group in ipairs(self.groups) do
    if has(group, row) then
      return group
    end
  end
  return nil
end

---The next row from `row` on in the direction `step` that is in a group or visible.
---@param row integer
---@param step 1|-1
---@return integer|nil
function Walker:next_row(row, step)
  row = row + step
  while row >= 0 and row < self.count do
    if self:group_of(row) then
      return row
    end
    local fold = vim.fn.foldclosed(row + 1)
    if fold ~= -1 and fold ~= row + 1 then
      row = step > 0 and vim.fn.foldclosedend(row + 1) or fold - 1
    elseif self:height(row) > 0 then
      return row
    else
      row = row + step
    end
  end
  return nil
end

---The place one line further down, and the screen lines on the way.
---@param place rubric.topline.Place
---@return rubric.topline.Place|nil
---@return integer|nil
function Walker:down(place)
  local group = place.group
  if group then
    local after = row_after(group)
    -- At the end of the buffer a window can start at a row, not at the lines below the last one.
    local count = after and group.count or group.line_of[group.last] + 1
    if place.line + 1 < count then
      return { group = group, line = place.line + 1 }, 1
    elseif after then
      return { row = after, fill = select(2, self:height(after)) }, 1
    end
    return nil, nil
  elseif place.fill > 0 then
    return { row = place.row, fill = place.fill - 1 }, 1
  end
  local text, row = self:height(place.row), self:next_row(place.row, 1)
  if not row then
    return nil, nil
  end
  local below = self:group_of(row)
  if below then
    return { group = below, line = 0 }, text
  end
  return { row = row, fill = select(2, self:height(row)) }, text
end

---The place one line further up, and the screen lines on the way.
---@param place rubric.topline.Place
---@return rubric.topline.Place|nil
---@return integer|nil
function Walker:up(place)
  local group = place.group
  if group and place.line > 0 then
    return { group = group, line = place.line - 1 }, 1
  elseif not group and place.fill < select(2, self:height(place.row)) then
    return { row = place.row, fill = place.fill + 1 }, 1
  end
  local row = self:next_row(group and group.first or place.row --[[@as integer]], -1)
  if not row then
    return nil, nil
  end
  local above = self:group_of(row)
  if above then
    return { group = above, line = above.count - 1 }, 1
  end
  return { row = row, fill = 0 }, (self:height(row))
end

---The place `steps` lines away from `place`, or the last one before the end of the buffer.
---@param place rubric.topline.Place
---@param steps integer negative: up
---@param by_row boolean a row counts as one line however many it takes, as for CTRL-E
---@return rubric.topline.Place
---@return integer left the steps there was no line for, not negative
function Walker:go(place, steps, by_row)
  local step = steps < 0 and self.up or self.down
  local left = math.abs(steps)
  while left > 0 do
    local to, lines = step(self, place)
    if not to then
      return place, left
    end
    place, left = to, left - (by_row and 1 or lines)
  end
  return place, 0
end

---The screen lines from `place` to the text of `row`; `most` when there are that many or more. 0 when it
---is before.
---@param place rubric.topline.Place
---@param row integer
---@param most integer
---@return integer
function Walker:distance(place, row, most)
  local lines = 0
  while lines < most do
    local group = place.group
    if group then
      if row < group.first or has(group, row) and place.line >= group.line_of[row] then
        return lines
      end
    elseif place.row > row or place.row == row and place.fill == 0 then
      return lines
    end
    local to, way = self:down(place)
    if not to then
      return lines
    end
    place, lines = to, lines + way
  end
  return most
end

---Whether `a` comes before `b`.
---@param a rubric.topline.Place
---@param b rubric.topline.Place
---@return boolean
local function is_before(a, b)
  local first, second = a.group and a.group.first or a.row, b.group and b.group.first or b.row
  if first ~= second then
    return first < second
  end
  return (a.line or -a.fill) < (b.line or -b.fill)
end

---The lines to keep below the cursor when it is on `row` of `group`: `margin`, but fewer when the buffer
---ends before.
---@param win integer
---@param group rubric.topline.Group
---@param row integer
---@param margin integer
---@return integer
local function margin_below(win, group, row, margin)
  local after = row_after(group)
  local last_line = after and group.count - 1 + vim.api.nvim_buf_line_count(vim.api.nvim_win_get_buf(win)) - after
    or group.line_of[group.last]
  return math.min(margin, last_line - group.line_of[row])
end

---The row to put the cursor on in a window that starts at `top`: the one `offset` lines below, or the
---nearest one that is as far from the edges as 'scrolloff' asks for.
---@param walker rubric.topline.Walker
---@param top rubric.topline.Place
---@param offset integer
---@return integer
local function cursor_row(walker, top, offset)
  local win, height = walker.win, height_of(walker.win)
  local _, below = walker:go(top, height, false)
  ---@param at integer
  ---@return integer row
  ---@return boolean fits
  local function row_for(at)
    local place = walker:go(top, at, false)
    local row = place.group and row_at(place.group, place.line) or place.row --[[@as integer]]
    local own = place.group and text_lines(win, row) or walker:height(row)
    local margin = margin_of(win, own)
    local away = walker:distance(top, row, height)
    if top.group and has(top.group, row) and top.group.line_of[row] < top.line then
      return row, false
    end
    -- At the ends of the buffer there are no lines to keep.
    local under = below > 0 and 0 or margin
    if place.group then
      under = margin_below(win, place.group, row, margin)
    end
    return row, away >= (walker:up(top) and margin or 0) and away + own <= height - under
  end
  offset = math.min(math.max(offset, 0), height - 1)
  for at = offset, 0, -1 do
    local row, fits = row_for(at)
    if fits then
      return row
    end
  end
  for at = offset + 1, height - 1 do
    local row, fits = row_for(at)
    if fits then
      return row
    end
  end
  return (row_for(offset))
end

---Where `win` starts when a key scrolled it by `steps`, and the row its cursor goes to. Nil when no
---group is near: Neovim scrolls it right then.
---@param win integer
---@param groups rubric.topline.Group[]
---@param last rubric.topline.State the window before the key
---@param view rubric.topline.View the window now
---@param steps integer
---@param kind "line"|"wheel"|"half"|"page"
---@return rubric.topline.Place|nil top
---@return integer|nil row
local function scroll(win, groups, last, view, steps, kind)
  local walker = setmetatable({ win = win, groups = groups, count = vim.api.nvim_buf_line_count(last.buf) }, Walker)
  local by_row = kind == "line" or kind == "wheel"
  local height, cursor = height_of(win), last.view.lnum - 1
  ---@type rubric.topline.Place
  local from = last.group and { group = last.group, line = last.line }
    or { row = last.view.topline - 1, fill = last.view.topfill }
  local top, left = walker:go(from, steps, by_row)
  if kind == "half" and steps > 0 then
    -- Not past the last line.
    local group = walker:group_of(walker.count - 1)
    ---@type rubric.topline.Place
    local last_line = group and { group = group, line = group.count - 1 } or { row = walker.count - 1, fill = 0 }
    local own = group and 1 or walker:height(walker.count - 1)
    local furthest = walker:go(last_line, math.min(own - height, 0), false)
    if is_before(furthest, top) then
      furthest = is_before(furthest, from) and from or furthest
      left = steps
      local place = from
      while left > 0 and is_before(place, furthest) do
        local to, lines = walker:down(place)
        if not to then
          break
        end
        place, left = to, left - lines
      end
      top = furthest
    end
  end

  local first = math.min(last.view.topline, view.topline, (top.row or top.group.first) + 1) - 1
  local bottom = walker:go(top, height, false)
  local final = math.max(bottom.row or bottom.group.last, cursor, view.lnum - 1, vim.fn.line("w$") - 1)
  local near = false
  for _, group in ipairs(groups) do
    near = near or group.last >= first - 1 and group.first <= final + 1
  end
  if not near then
    return nil, nil
  end

  local offset = walker:distance(from, cursor, 2 * height)
  if by_row then
    -- The cursor stays on its row as long as that is in sight.
    offset = is_before(top, { row = cursor, fill = 0 }) and walker:distance(top, cursor, 2 * height) or 0
    local group = walker:group_of(cursor)
    if group and top.group == group then
      offset = math.max(group.line_of[cursor] - top.line, 0)
    end
  elseif kind == "half" then
    offset = offset + (steps > 0 and left or -left)
  end
  return top, cursor_row(walker, top, offset)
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
    return group, cursor == group.first and group.above or group.line_of[cursor]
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
  elseif last.entering then
    return
  elseif last.away then
    -- Its tab page is entered again: the line is kept as it was.
    last.away, last.view = nil, view
    return
  elseif vim.deep_equal(last.view, view) and last.height == height_of(win) then
    return
  end

  local moved = last.view.lnum ~= view.lnum
  local steps = steps_of(win)
  local resized = last.height ~= height_of(win)
  local edited = last.tick ~= vim.api.nvim_buf_get_changedtick(buf)
  if not (steps or moved or prefix == "z") and (resized or edited or last.undrawn) then
    -- Nobody scrolled: Neovim forgets the virtual lines at the top when a window gets another height, and
    -- when the text changes. And until the draw is done, which may wait for a parse, the lines are not
    -- where they will be.
    last.view = view
    if resized then
      last.height = height_of(win)
      for _, group in ipairs(groups) do
        if last.wish and last.wish.first == group.first then
          note(win, buf, view, group, last.wish.line)
        end
      end
    end
    return
  end
  prefix = nil
  local group, line = read(groups, view)
  if steps then
    local kind = SCROLL_KEYS[last_key][2]
    -- The key is done: what Neovim corrects after it is no other step.
    last_key = nil
    local top, row = unpack(vim.api.nvim_win_call(win, function()
      return { scroll(win, groups, last, view, steps, kind) }
    end))
    if top then
      if row ~= view.lnum - 1 then
        vim.api.nvim_win_call(win, function()
          vim.fn.winrestview({ lnum = row + 1 })
        end)
      end
      note(win, buf, view_of(win), top.group, top.line)
      states[win].undrawn = true
      states[win].view_after = top.row and { topline = top.row + 1, topfill = top.fill } or nil
      return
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
  states[win].undrawn = true
end

---Move the cursor for a key of WINDOW_KEYS that did nothing: Neovim took the cursor to be on that line.
function look_at_window_key()
  local win = vim.api.nvim_get_current_win()
  local buf, last = vim.api.nvim_win_get_buf(win), states[win]
  local groups = drawn[buf]
  if
    not (groups and last and last.buf == buf and WINDOW_KEYS[last_key])
    or groups.lines ~= vim.api.nvim_buf_line_count(buf)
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
  -- When lines were added or removed the last draw tells nothing of the views: the lines at the top are
  -- kept as they were.
  if not last or last.lines ~= vim.api.nvim_buf_line_count(buf) then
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
    line = math.max(line, at + own + margin_below(win, group, cursor, margin) - height)
    line = math.max(math.min(line, at - margin), 0)
  elseif cursor < group.first or not after then
    return
  else
    line = math.max(line, group.count + lines_after(win, after, cursor) - height)
    if line >= group.count then
      return
    end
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

---Start `win`, that has a line of a group at its top, at the row of that line: the group is text now.
---@param win integer
---@param mark integer
local function show_row(win, mark)
  local row = vim.api.nvim_buf_get_extmark_by_id(vim.api.nvim_win_get_buf(win), ns, mark, {})[1]
  if row then
    vim.api.nvim_win_call(win, function()
      vim.fn.winrestview({ topline = row + 1, topfill = 0 })
    end)
  end
end

---Put `win` back at its line, and note where it is then.
---@param win integer
---@param buf integer
---@param groups rubric.topline.Group[]
local function restore_window(win, buf, groups)
  if states[win] then
    states[win].away = nil
  end
  if states[win] and states[win].entering then
    return
  end
  if #groups == 0 and not states[win] then
    -- Nothing to keep, nor to note: the rows at the top may become a group later.
    note(win, buf, view_of(win))
  else
    local found = false
    local wanted = states[win]
    ---@type { first: integer, line: integer }|nil
    local wish
    if wanted and wanted.view_after and wanted.tick == vim.api.nvim_buf_get_changedtick(buf) then
      vim.api.nvim_win_call(win, function()
        vim.fn.winrestview(wanted.view_after)
      end)
      found = true
    end
    for _, group in ipairs(groups) do
      local line = not found and line_in(win, buf, group)
      if line then
        put(win, group, line)
        -- Until the window is scrolled or gets another height: look().
        wish = wanted and wanted.wish or { first = group.first, line = line }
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
      if state.group then
        vim.schedule(function()
          if states[win] == state and not state.group and vim.api.nvim_win_is_valid(win) then
            show_row(win, state.mark)
            state.view = view_of(win)
          end
        end)
      end
      state.group, state.view, state.tick = nil, view, vim.api.nvim_buf_get_changedtick(buf)
      if moved then
        note(win, buf, view)
      end
    else
      note(win, buf, view, group, line)
      states[win].wish = wish
    end
  end
end

---Put the windows of `buf` back at their lines. To be called when it was drawn.
---@param buf integer
---@param groups rubric.topline.Group[] from top to bottom
function M.restore(buf, groups)
  drawn[buf] = #groups > 0
      and {
        tick = vim.api.nvim_buf_get_changedtick(buf),
        lines = vim.api.nvim_buf_line_count(buf),
        groups = groups,
      }
    or nil
  watch_keys()
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if states[win] then
      states[win].away = true
    end
  end
  for _, win in ipairs(windows_of(buf)) do
    restore_window(win, buf, groups)
  end
  for win in pairs(states) do
    if not vim.api.nvim_win_is_valid(win) then
      states[win] = nil
    end
  end
end

---Note that `win` shows its buffer again after another one: it starts at the row it did, but without the
---virtual lines above. Neovim puts the cursor on its row only later in the command, so the window is left
---alone until that is over.
---@param win integer
function M.shown_again(win)
  local state = states[win]
  if not state or not state.group or state.buf ~= vim.api.nvim_win_get_buf(win) then
    return
  end
  state.entering = true
  vim.schedule(function()
    state.entering = nil
    if states[win] == state and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == state.buf then
      state.away = true
      require("rubric.attach").redraw(state.buf)
    end
  end)
end

---Forget what is kept of `buf`, whose groups are text now.
---@param buf integer
---@param unloading? boolean the buffer is being unloaded: its windows are left alone
function M.forget(buf, unloading)
  drawn[buf] = nil
  if not unloading and vim.api.nvim_buf_is_loaded(buf) then
    for _, win in ipairs(windows_of(buf)) do
      local state = states[win]
      if state and state.buf == buf and state.group and state.mark then
        show_row(win, state.mark)
      end
    end
  end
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
