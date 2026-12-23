---@brief Table cell navigation: `<Plug>(rubric-table-next)`, `<Plug>(rubric-table-prev)` and
--- :Rubric table next / prev. A move goes to the start of the text of the next or the previous
--- cell, row by row and past the delimiter row, and aligns the table (lua/rubric/align.lua). Next
--- from the last cell adds a row of empty cells. Outside a table the keys do what they do without
--- rubric (`require("rubric.keymaps").fallback()`), and so they do while a completion menu or a
--- snippet that another mapping of the key handles is active. See |rubric-table-navigation|.

local M = {}

---@alias rubric.navigate.Step 1|-1 to the next cell, or to the previous one

---The helper of each step, by its key in the `keymaps` option.
---@type table<rubric.navigate.Step, string>
local HELPERS = { [1] = "table_next", [-1] = "table_prev" }

---The table of `buf` that has the row `row`, in a tree parsed now. When the buffer has rows of
---empty cells, which tree-sitter cannot read, the tree is that of a text with them filled.
---@param buf integer
---@param row integer 0-based
---@return rubric.tables.Table|nil tbl nil when there is none, or not all of it could be read
---@return integer index of the row in the table's rows
local function table_at(buf, row)
  local tables = require("rubric.tables")
  -- Every row of a pipe table has a pipe: most lines are done here, before anything is parsed.
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  if not line:find("|", 1, true) then
    return nil, 0
  end
  local filled = tables.fill_empty_rows(vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  local root = require("rubric.align").root(buf, filled)
  if not root then
    return nil, 0
  end
  for _, tbl in ipairs(tables.find(root, buf, row, row + 1)) do
    for index, table_row in ipairs(tbl.rows) do
      if table_row.row == row and not tbl.broken then
        return tbl, index
      end
    end
  end
  return nil, 0
end

---The cell of `row` the byte column `col` is in: up to the separator after the cell, which
---counts as its end. 0 before the first cell: on the leading separator or before the row.
---@param row rubric.tables.Row
---@param col integer
---@return integer
local function cell_at(row, col)
  local column = 0
  for index, cell in ipairs(row.cells) do
    if col >= cell.from then
      column = index
    end
  end
  return column
end

---The cell one `step` from the cell `column` of the row `index` of `tbl`. The delimiter row is
---passed over: from it, the next cell is the first one of the body, the previous one the last one
---of the header.
---@param tbl rubric.tables.Table
---@param index integer
---@param column integer 0 for the start of the row
---@param step rubric.navigate.Step
---@return integer index 0 before the header; one more than the number of rows after the last one
---@return integer column
local function neighbour(tbl, index, column, step)
  local in_row = tbl.rows[index].kind ~= "delimiter"
  if in_row and column + step >= 1 and column + step <= tbl.columns then
    return index, column + step
  end
  index = index + step
  if tbl.rows[index] and tbl.rows[index].kind == "delimiter" then
    index = index + step
  end
  return index, step == 1 and 1 or tbl.columns
end

---Add a row with no cells yet to the end of `tbl`, in the model and in `buf`: it has what stands
---before the last row (indentation, the marks of a quote). Aligning the table adds the cells.
---@param buf integer
---@param tbl rubric.tables.Table
local function add_row(buf, tbl)
  local last = tbl.rows[#tbl.rows]
  local line = vim.api.nvim_buf_get_lines(buf, last.row, last.row + 1, false)[1] or ""
  local prefix = line:sub(1, last.col)
  -- A file with CRLF line ends read as one with LF: the new line ends as the others do.
  local ending = line:sub(-1) == "\r" and "\r" or ""
  vim.api.nvim_buf_set_lines(buf, last.row + 1, last.row + 1, false, { prefix .. ending })
  tbl.last = last.row + 1
  tbl.rows[#tbl.rows + 1] = {
    row = tbl.last,
    kind = "row",
    col = #prefix,
    end_col = #prefix,
    pipes = {},
    cells = {},
    leading = false,
    trailing = false,
  }
end

---Move the cursor of the current window one cell on or back, in the table it is in, and align
---the table. From the last cell the next one is in a new row; before the first cell of the header
---there is none, and nothing changes.
---@param step rubric.navigate.Step
---@return boolean|nil ok nil with `err` when there is no table under the cursor
---@return string|nil err
function M.move(step)
  local buf = vim.api.nvim_get_current_buf()
  if not vim.bo[buf].modifiable then
    return nil, "buffer is not modifiable"
  end
  local cursor = vim.api.nvim_win_get_cursor(0)
  local tbl, from = table_at(buf, cursor[1] - 1)
  if not tbl then
    return nil, "no table under the cursor"
  end
  local index, column = neighbour(tbl, from, cell_at(tbl.rows[from], cursor[2]), step)
  if index < 1 then
    return true
  end
  -- Setting 'undolevels', to the value it has, closes the undo block (`:h undo-break`): the move
  -- is an undo step of its own, apart from what was typed before it and what is typed after it.
  -- The second time is needed also when no text changed: Insert mode saves the line it types in
  -- for undo only when a block starts, so text typed on another row could not be undone.
  vim.bo[buf].undolevels = vim.bo[buf].undolevels
  if index > #tbl.rows then
    add_row(buf, tbl)
  end
  local layouts = require("rubric.align").align_table(buf, tbl)
  vim.api.nvim_win_set_cursor(0, { tbl.rows[index].row + 1, layouts[index].cells[column].col })
  vim.bo[buf].undolevels = vim.bo[buf].undolevels
  return true
end

---Whether a snippet is active that can jump by `step`: one of Neovim's or of LuaSnip.
---@param step rubric.navigate.Step
---@return boolean
local function in_snippet(step)
  if vim.snippet.active({ direction = step }) then
    return true
  end
  local luasnip = package.loaded["luasnip"]
  local ok, jumpable = pcall(function()
    return luasnip.locally_jumpable(step)
  end)
  return ok and jumpable == true
end

---Whether a completion menu is open: Neovim's popup menu, or the window of nvim-cmp or blink.cmp.
---@return boolean
local function menu_open()
  if vim.fn.pumvisible() == 1 then
    return true
  end
  for name, method in pairs({ ["cmp"] = "visible", ["blink.cmp"] = "is_visible" }) do
    local plugin = package.loaded[name]
    local ok, visible = pcall(function()
      return plugin[method]()
    end)
    if ok and visible == true then
      return true
    end
  end
  return false
end

---Whether the key of `step` is left to another mapping of it, in Insert mode: a global one, while
---a completion menu is open or a snippet is active. Neovim's own mapping of Tab only jumps in a
---snippet, so with a menu it does not count. (A buffer-local one is there instead of rubric's.)
---@param step rubric.navigate.Step
---@return boolean
local function yields(step)
  local map = require("rubric.keymaps").other_mapping(HELPERS[step])
  if not map then
    return false
  end
  local default = vim.startswith(map.desc or "", "vim.snippet.jump")
  return in_snippet(step) or (not default and menu_open())
end

---The right side of the `<Plug>` mappings: move by `step`, or do what the key does without
---rubric where there is no table, outside Normal and Insert mode (Replace mode has the mappings
---of Insert mode), after CTRL-X, in a prompt buffer, and when another mapping is to handle a
---completion menu or a snippet.
---@param step rubric.navigate.Step
---@param prepared? boolean a later run, which press() feeds itself: the popup menu was closed, or
---the abbreviation before the cursor expanded
function M.press(step, prepared)
  local keymaps = require("rubric.keymaps")
  local buf = vim.api.nvim_get_current_buf()
  local mode = vim.api.nvim_get_mode().mode
  -- "ic": a completion, with the popup menu or without one.
  local insert = mode == "i" or mode == "ic"
  local handled = (insert or mode:sub(1, 1) == "n")
    and vim.bo[buf].modifiable
    and vim.bo[buf].buftype ~= "prompt"
    and not (insert and not prepared and yields(step))
  local cursor = vim.api.nvim_win_get_cursor(0)
  if not handled or not table_at(buf, cursor[1] - 1) then
    keymaps.fallback(HELPERS[step])
    return
  end
  if insert and not prepared then
    -- CTRL-Y closes the popup menu and keeps the text. A typed Tab expands the abbreviation
    -- before the cursor, a mapping of it does not: CTRL-] does. Then run again, as the text may
    -- have changed.
    local first
    if vim.fn.pumvisible() == 1 then
      first = "<C-y>"
    elseif mode == "i" and require("rubric.continue").abbreviated(vim.api.nvim_get_current_line(), cursor[2]) then
      first = "<C-]>"
    end
    if first then
      local keys = ("%s<Cmd>lua require('rubric.navigate').press(%d, true)<CR>"):format(first, step)
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), "in", false)
      return
    end
  end
  M.move(step)
end

return M
