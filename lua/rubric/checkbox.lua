---@brief The checkbox toggle of list items: `<Plug>(rubric-checkbox)` and :Rubric checkbox.
--- It reads the lines of the buffer by pattern, not the tree-sitter tree: the parse can be behind
--- the text, and the toggle works where nothing is rendered (`checkboxes.enabled = false`, a
--- buffer that is not attached). The `checkboxes.cycle` option is the order of the states. See
--- |rubric-checkbox-toggle|.

local M = {}

---A list item found on a line.
---@class rubric.checkbox.Item
---@field text_col integer column (0-based, in bytes) of the item's text: of the `[` of a checkbox
---@field state? string the text between the brackets of its checkbox; nil when it has none
---@field pad? string what to add before a new checkbox: a space after a marker that has none
---@field row? integer the item's row, 0-based: set by toggle()

---The states a checkbox can have: `[ ]`, `[x]`, `[X]`, the custom states and those of the cycle.
---@param config rubric.config.Checkboxes
---@return table<string, boolean>
local function known_states(config)
  local states = { [" "] = true, x = true, X = true }
  for key, state in pairs(config.custom) do
    if state then
      states[key] = true
    end
  end
  for _, state in ipairs(config.cycle) do
    states[state] = true
  end
  return states
end

---Read `line` as the first line of a list item: indentation, any `>` of block quotes, then a
---marker (`-`, `*`, `+`, `1.` or `1)`) followed by whitespace or the end of the line. A thematic
---break (`- - -`) is not an item. When the item's text starts with a marker again (`- - item`),
---the last of them is the item read.
---@param line string
---@param states table<string, boolean> see known_states()
---@return rubric.checkbox.Item|nil item nil when the line is not a list item
function M.parse(line, states)
  local pos = line:match("^[ \t]*()") --[[@as integer]]
  while line:sub(pos, pos) == ">" do
    pos = line:match("^>[ \t]*()", pos)
  end
  -- Only the quote prefix is skipped: a `>` after it is text (`- -->`).
  local squeezed = line:sub(pos):gsub("[ \t]", "")
  if squeezed:match("^%-%-%-+$") or squeezed:match("^%*%*%*+$") or squeezed:match("^___+$") then
    return nil
  end
  ---@type rubric.checkbox.Item|nil
  local item
  while true do
    local after_marker = line:match("^[-*+]()", pos) or line:match("^%d+[.)]()", pos)
    if not after_marker then
      break
    end
    if after_marker > #line then
      return { text_col = #line, pad = " " }
    end
    local text = line:match("^[ \t]+()", after_marker)
    if not text then
      break
    end
    item = { text_col = text - 1 }
    pos = text
  end
  if not item then
    return nil
  end
  -- Whitespace or the end of the line follows a checkbox: `[x]text` and `[link](url)` are text.
  local state = line:match("^%[([^%]]+)%]%s", pos) or line:match("^%[([^%]]+)%]$", pos)
  if state and states[state] then
    item.state = state
  end
  return item
end

---The place of `state` in `cycle`; `[X]` counts as `[x]`.
---@param cycle string[]
---@param state string
---@return integer|nil
local function cycle_index(cycle, state)
  for index, entry in ipairs(cycle) do
    if entry == state then
      return index
    end
  end
  if state == "X" then
    return cycle_index(cycle, "x")
  end
  return nil
end

---The state the checkboxes of `tasks` get: the one after the earliest of their states in the
---cycle (the first again after the last), or the first when none is in the cycle. With the
---default cycle: checked when one is unchecked, else unchecked.
---@param cycle string[]
---@param tasks rubric.checkbox.Item[]
---@return integer index of the state in `cycle`
local function target_index(cycle, tasks)
  local from
  for _, task in ipairs(tasks) do
    local index = cycle_index(cycle, task.state)
    if index and (not from or index < from) then
      from = index
    end
  end
  if not from then
    return 1
  end
  return from % #cycle + 1
end

---@class rubric.checkbox.Edit
---@field row integer 0-based
---@field col integer first column replaced, 0-based
---@field end_col integer column after the last one replaced
---@field text string

---Toggle the checkboxes of the lines `first` to `last` of `buf`, as one change. Task items all
---get the next state of `checkboxes.cycle`, and the other lines are left alone. When the range
---has no task item, its list items without a checkbox get one, in the first state of the cycle.
---The cursor of the current window stays on its character.
---@param buf integer 0 for the current buffer
---@param first integer first line, 1-based
---@param last integer last line, inclusive
---@return boolean|nil ok
---@return string|nil err
function M.toggle(buf, first, last)
  if buf == 0 then
    buf = vim.api.nvim_get_current_buf()
  end
  if not vim.bo[buf].modifiable then
    return nil, "buffer is not modifiable"
  end
  local config = require("rubric.config").get().checkboxes
  local cycle = config.cycle
  local states = known_states(config)

  local tasks, plain = {}, {}
  for offset, line in ipairs(vim.api.nvim_buf_get_lines(buf, first - 1, last, false)) do
    local item = M.parse(line, states)
    if item then
      item.row = first + offset - 2
      local group = item.state and tasks or plain
      group[#group + 1] = item
    end
  end

  ---@type rubric.checkbox.Edit[]
  local edits = {}
  if #tasks > 0 then
    local target = target_index(cycle, tasks)
    for _, task in ipairs(tasks) do
      if cycle_index(cycle, task.state) ~= target then
        local col = task.text_col + 1
        edits[#edits + 1] = { row = task.row, col = col, end_col = col + #task.state, text = cycle[target] }
      end
    end
  else
    for _, item in ipairs(plain) do
      local text = (item.pad or "") .. "[" .. cycle[1] .. "] "
      edits[#edits + 1] = { row = item.row, col = item.text_col, end_col = item.text_col, text = text }
    end
  end

  local win = vim.api.nvim_get_current_win()
  local cursor = vim.api.nvim_win_get_buf(win) == buf and vim.api.nvim_win_get_cursor(win) or nil
  local shift = 0
  for _, edit in ipairs(edits) do
    -- Only the brackets' text changes, so the marks on the rest of the line stay.
    vim.api.nvim_buf_set_text(buf, edit.row, edit.col, edit.row, edit.end_col, { edit.text })
    if cursor and cursor[1] == edit.row + 1 and cursor[2] >= edit.end_col then
      shift = #edit.text - (edit.end_col - edit.col)
    end
  end
  -- Text was added or removed before the cursor: keep the cursor on its character.
  if cursor and shift ~= 0 then
    vim.api.nvim_win_set_cursor(win, { cursor[1], cursor[2] + shift })
  end
  return true
end

---Where the cursor was when the key was pressed, or repeated with `.`, in Normal mode.
---@class rubric.checkbox.Origin
---@field win integer
---@field cursor integer[] as nvim_win_get_cursor() gives it
---@field curswant integer the column the cursor keeps on other lines

---Set by remember() for the operatorfunc() call that follows it.
---@type rubric.checkbox.Origin|nil
local origin

---The motion of the toggle in Normal mode: it keeps where the cursor is and does not move it.
---The operator moves the cursor to the first line of a closed fold and takes the whole fold, so
---operatorfunc() could not tell the cursor line otherwise. `.` runs the motion again.
function M.remember()
  local win = vim.api.nvim_get_current_win()
  origin = { win = win, cursor = vim.api.nvim_win_get_cursor(win), curswant = vim.fn.winsaveview().curswant }
end

---The 'operatorfunc' of the toggle: toggles the line remember() kept (Normal mode), else the
---lines of the selection (Visual mode).
---@param _ string the motion's type, not used: the toggle works on whole lines
function M.operatorfunc(_)
  local from = origin
  origin = nil
  local win = vim.api.nvim_get_current_win()
  local first, last = vim.fn.line("'["), vim.fn.line("']")
  if from and from.win == win then
    first, last = from.cursor[1], from.cursor[1]
    vim.api.nvim_win_set_cursor(win, from.cursor)
  elseif first < 1 or last < first then
    return
  end
  local ok, err = M.toggle(0, first, last)
  if not ok and err then
    require("rubric.util").notify(err, vim.log.levels.ERROR)
  end
  -- Setting the cursor set the column it keeps on other lines to its own, which loses the one
  -- of `$`. Put it back, unless the toggle moved the cursor with its text: then only the one of
  -- `$`, the end of any line, still holds.
  if from and from.win == win then
    local moved = not vim.deep_equal(from.cursor, vim.api.nvim_win_get_cursor(win))
    if not moved or from.curswant == vim.v.maxcol then
      vim.fn.winrestview({ curswant = from.curswant })
    end
  end
end

---The right side of the `<Plug>(rubric-checkbox)` expression mappings. The toggle runs as an
---operator, which is what makes `.` repeat it: on the cursor line in Normal mode, on the
---selected lines in Visual mode.
---@return string keys
function M.operator()
  vim.go.operatorfunc = "v:lua.require'rubric.checkbox'.operatorfunc"
  origin = nil
  if vim.api.nvim_get_mode().mode:match("^[vV\22]") then
    return "g@"
  end
  -- The motion is a command that does not move the cursor: see remember().
  return "g@<Cmd>lua require('rubric.checkbox').remember()<CR>"
end

return M
