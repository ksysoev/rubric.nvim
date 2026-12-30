---@brief What stands before a drawing that takes the place of rows of the buffer (lua/rubric/scroll.lua):
--- the indentation of a list item with its bullet, and the bars of a quote, as virtual text that looks
--- as the rows do.

local M = {}

---A row and the column the drawing starts at in it.
---@class rubric.elements.prefix.Row
---@field row integer 0-based
---@field col integer 0-based

---What stands before the column of each of `rows`, and before a line of the drawing that is none of
---them: the bars and blanks of the first one, without its bullet.
---@param ctx rubric.render.Context
---@param rows rubric.elements.prefix.Row[] from top to bottom, one at least
---@param width integer|nil the screen columns each result takes; nil: as many as the first row shows
---@return table<integer, rubric.cut.Chunk[]> by_row
---@return rubric.cut.Chunk[] other
---@return integer width screen columns
function M.chunks(ctx, rows, width)
  ---@type table<integer, rubric.cut.Chunk[]>
  local by_row = {}
  local cut = require("rubric.cut")
  local first = rows[1]
  local recorder = ctx:recorder(first.row, rows[#rows].row + 1)
  require("rubric.elements.lists").render(recorder)
  local of_lists = #recorder.marks
  require("rubric.elements.quotes").render(recorder)
  ---@type table<integer, { [1]: integer, [2]: vim.api.keyset.set_extmark }[]>
  local marks = {}
  -- Those of the first row with blanks for the bullet.
  ---@type { [1]: integer, [2]: vim.api.keyset.set_extmark }[]
  local bars = {}
  for index, mark in ipairs(recorder.marks) do
    local opts = mark.opts
    marks[mark.row] = marks[mark.row] or {}
    table.insert(marks[mark.row], { mark.col, opts })
    if mark.row == first.row then
      if index <= of_lists and opts.virt_text then
        local blank = (" "):rep(cut.width(opts.virt_text --[[@as rubric.cut.Chunk[] ]]))
        opts = vim.tbl_extend("force", opts, { virt_text = { { blank } } })
      end
      bars[#bars + 1] = { mark.col, opts }
    end
  end
  for _, row in ipairs(rows) do
    -- Up to the column: what is inline at it is the row's.
    local chunks = cut.compose(ctx:line(row.row), 0, row.col, marks[row.row] or {})
    width = width or cut.width(chunks)
    by_row[row.row] = cut.slice(chunks, 0, width)
  end
  local blank = ctx:line(first.row):sub(1, first.col):gsub("[^%s>]", " ")
  return by_row, cut.slice(cut.compose(blank, 0, first.col, bars), 0, width), width
end

return M
