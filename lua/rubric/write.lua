---@brief Write many rows of a buffer as one change. A few edits are made one by one; more than that
--- are made as one edit for each block of rows, which spares the syntax trees of the buffer, and the
--- marks, extmarks and signs in these rows are put back. The cursors of the windows are kept.
--- The table aligner (lua/rubric/align.lua) and the numbering of lists (lua/rubric/continue.lua) write
--- with it.

local M = {}

---A piece of a line to replace.
---@class rubric.write.Edit
---@field col integer first column replaced, 0-based, in bytes
---@field end_col integer column after the last one replaced
---@field text string

---A row to write.
---@class rubric.write.Row
---@field row integer 0-based
---@field text string the new text of the row
---@field edits rubric.write.Edit[] what to replace in the text it has to get there, from left to right

---The most edits made one by one. Neovim passes each edit to every syntax tree of the buffer, and a
---table has one for each cell: with 3000 cells an edit takes about 2 ms, and as long again when it is
---undone. More edits than this are made as one for each block.
local MAX_EDITS = 50

---The column the byte column `col` of a row has once `edits` are made. In replaced text: the end of
---the new text.
---@param edits rubric.write.Edit[]
---@param col integer
---@param stay? boolean stay before text that is inserted at `col`
---@return integer
local function moved_col(edits, col, stay)
  local delta = 0
  for _, edit in ipairs(edits) do
    if col < edit.col or (col == edit.col and (stay or edit.end_col > col)) then
      break
    elseif col < edit.end_col then
      return edit.col + delta + #edit.text
    end
    delta = delta + #edit.text - (edit.end_col - edit.col)
  end
  return col + delta
end

---Make the edits of `change` one by one. Neovim moves the marks on the text between them.
---@param buf integer
---@param change rubric.write.Row
local function write_row(buf, change)
  -- From right to left: the columns of the edits still to make stay as they were read.
  local row, edits = change.row, change.edits
  for index = #edits, 1, -1 do
    local edit = edits[index]
    vim.api.nvim_buf_set_text(buf, row, edit.col, row, edit.end_col, { edit.text })
  end
end

---Set an extmark again from its details, as nvim_buf_get_extmarks() gives them. Of several highlight
---groups they have one only.
---@param buf integer
---@param id integer
---@param row integer
---@param col integer
---@param details table
---@param changes? table<string, any> other values for some of them
local function set_extmark(buf, id, row, col, details, changes)
  local opts = vim.tbl_extend("force", details, { id = id, strict = false }, changes or {})
  opts.ns_id = nil
  if opts.virt_text_pos == "win_col" then
    -- The column (`virt_text_win_col`) says it.
    opts.virt_text_pos = nil
  end
  vim.api.nvim_buf_set_extmark(buf, details.ns_id, row, col, opts)
end

---Whether an extmark is not one to put back. An invalid mark is not shown: its text is gone. A sign
---of sign_place() is no extmark to the API.
---@param details table
---@return boolean
local function is_left_out(details)
  return details.invalid or details.sign_name ~= nil
end

---Keep an extmark that Neovim deletes when its text is replaced: it is then told from one its plugin
---deletes. put_back_extmark() sets it as it was.
---@param buf integer
---@param mark table the extmark, as nvim_buf_get_extmarks() gives it, with its details
local function hold_extmark(buf, mark)
  local details = mark[4]
  if details.invalidate and details.undo_restore == false and not is_left_out(details) then
    set_extmark(buf, mark[1], mark[2], mark[3], details, { undo_restore = true })
  end
end

---What an extmark shows: its details without its place, and without what hold_extmark() and the edit
---change.
---@param details table
---@return table
local function shown(details)
  local rest = vim.tbl_extend("force", {}, details)
  rest.end_row, rest.end_col, rest.invalid, rest.undo_restore = nil, nil, nil, nil
  return rest
end

---Put an extmark back on its text, after the rows it is on were replaced. One that its plugin deleted
---or set anew when it was told of the edit is left as it is.
---@param buf integer
---@param mark table the extmark before that, as nvim_buf_get_extmarks() gives it, with its details
---@param edits table<integer, rubric.write.Edit[]> what changed in the rows, by row
---@param places integer[][] where the edit moves the extmarks in the rows: their start and their end
local function put_back_extmark(buf, mark, edits, places)
  local id, row, col, details = mark[1], mark[2], mark[3], mark[4]
  if is_left_out(details) then
    return
  end
  local now = vim.api.nvim_buf_get_extmark_by_id(buf, details.ns_id, id, { details = true })
  local place = { now[1], now[2] }
  local moved = vim.deep_equal(place, places[1]) or vim.deep_equal(place, places[2])
  if not (moved or vim.deep_equal(place, { row, col })) or not vim.deep_equal(shown(now[3]), shown(details)) then
    return
  end
  local end_col = details.end_col
  if details.end_row and end_col then
    end_col = moved_col(edits[details.end_row] or {}, end_col, not details.end_right_gravity)
  end
  col = moved_col(edits[row] or {}, col, details.right_gravity == false)
  set_extmark(buf, id, row, col, details, { end_col = end_col })
end

---The edit write_locked() makes: the arguments of nvim_buf_set_text().
---@type table|nil
local locked_edit

---Make the edit of write_block(). It is run by a command, which can have the modifier |:lockmarks|.
function M.write_locked()
  local edit = locked_edit
  locked_edit = nil
  if edit then
    vim.api.nvim_buf_set_text(unpack(edit))
  end
end

---Write the rows of `changes`, all of one block, as one edit, from the first of them to the last.
---The marks that have a line (a-z, `'^`, `'<`, the change list) stay as they are. The extmarks and signs
---of all plugins in these rows are moved away from their text, or deleted, and are put back where it
---is now. That cannot be done for an undo or a redo. Undo puts them back by itself, but for signs of
---sign_place() and extmarks made not to be (`undo_restore`); redo puts back none.
---@param buf integer
---@param changes rubric.write.Row[] in the order of their rows
local function write_block(buf, changes)
  local api = vim.api
  local first, last = changes[1].row, changes[#changes].row
  local lines = api.nvim_buf_get_lines(buf, first, last + 1, false)
  local last_len = #lines[#lines]
  ---@type table<integer, rubric.write.Edit[]>
  local edits = {}
  for _, change in ipairs(changes) do
    edits[change.row] = change.edits
    lines[change.row - first + 1] = change.text
  end

  local extmarks = api.nvim_buf_get_extmarks(
    buf,
    -1,
    { first, 0 },
    { last, last_len },
    { details = true, overlap = true }
  )
  local signs = vim.fn.sign_getplaced(buf, { group = "*" })[1].signs

  -- A mark that cannot be set again must not keep the others, and the cursor, from their place.
  ---@param what string
  ---@param set fun(...)
  ---@param ... any
  local function try(what, set, ...)
    local ok, err = pcall(set, ...)
    if not ok then
      require("rubric.log").debug("write: buffer %d: %s not set again: %s", buf, what, err)
    end
  end
  for _, mark in ipairs(extmarks) do
    try("extmark", hold_extmark, buf, mark)
  end

  -- The number of lines stays, so the marks need no moving: Neovim would drop those of replaced lines.
  locked_edit = { buf, first, 0, last, last_len, lines }
  api.nvim_cmd({ cmd = "lua", args = { "require('rubric.write').write_locked()" }, mods = { lockmarks = true } }, {})

  ---The edit deletes the signs: one that is there was placed again by its plugin.
  ---@param sign table
  ---@return boolean
  local function is_placed(sign)
    return #vim.fn.sign_getplaced(buf, { group = sign.group, id = sign.id })[1].signs > 0
  end
  local places = { { first, 0 }, { last, #lines[#lines] } }
  for _, mark in ipairs(extmarks) do
    try("extmark", put_back_extmark, buf, mark, edits, places)
  end
  for _, sign in ipairs(signs) do
    -- The sign of an extmark has no name.
    if sign.name ~= "" and sign.lnum > first and sign.lnum <= last + 1 and not is_placed(sign) then
      local opts = { lnum = sign.lnum, priority = sign.priority }
      -- It fails when the sign is defined no more.
      try("sign", vim.fn.sign_place, sign.id, sign.group, sign.name, buf, opts)
    end
  end
end

---Write the rows of `blocks` to `buf`, as one change, and keep the cursors: `cursor_col` says where the
---one of a window goes in a row that is written. The number of lines stays, so no window scrolls.
---With many edits each block is written as one, from its first row to its last.
---@param buf integer
---@param blocks rubric.write.Row[][] the rows whose text changes, by block; in a block, in their order
---@param cursor_col fun(row: integer, col: integer): integer the new column of a cursor at the row and
---  byte column given, both 0-based. It is called before anything is written
function M.write(buf, blocks, cursor_col)
  local count = 0
  ---@type table<integer, boolean>
  local written = {}
  for _, changes in ipairs(blocks) do
    for _, change in ipairs(changes) do
      count = count + #change.edits
      written[change.row] = true
    end
  end
  local as_block = count > MAX_EDITS

  -- Edits made one by one also move the cursors of the other windows.
  local current = vim.api.nvim_get_current_win()
  ---@type table<integer, integer[]>
  local cursors = {}
  for _, win in ipairs(as_block and vim.fn.win_findbuf(buf) or { current }) do
    if vim.api.nvim_win_get_buf(win) == buf then
      local cursor = vim.api.nvim_win_get_cursor(win)
      local row = cursor[1] - 1
      if written[row] then
        cursors[win] = { cursor[1], cursor_col(row, cursor[2]) }
      end
    end
  end

  for _, changes in ipairs(blocks) do
    if as_block and #changes > 0 then
      write_block(buf, changes)
    else
      for _, change in ipairs(changes) do
        write_row(buf, change)
      end
    end
  end

  for win, cursor in pairs(cursors) do
    -- A column past the end of the line is the last one in Normal mode.
    vim.api.nvim_win_set_cursor(win, cursor)
  end
end

return M
