---@brief The scroll view: what an element draws wider than a window that wraps its lines is shown cut
--- to the window, with a scroll bar under it, and `:Rubric scroll` moves it sideways. An element
--- gives a block (rubric.scroll.Block): the rows to hide and the lines to show in their place. This
--- module knows nothing of what the lines are.
---
--- Neovim wraps a line by all of its text, the hidden part included, so a row cannot be cut in
--- place: the rows of a block are hidden as a whole ('conceal_lines') and its lines are virtual
--- lines. Those of a hidden row are not shown, so they hang on a visible one, their host: the row of
--- the cursor when it is in the block, else the next visible row after the block. Not the one before
--- it, but at the end of the buffer: Neovim miscounts the screen lines of virtual lines that are
--- followed by hidden rows, and scrolls wrongly then.
---
--- Each draw places all marks of rubric's namespace again. How far a block is scrolled is kept with a
--- mark in a namespace of its own (its anchor), which follows the block as the text around it is
--- edited.

local M = {}

---The screen columns one step of `:Rubric scroll` moves a block by.
M.STEP = 6

---The fewest screen columns a block is cut to: in fewer there is nothing useful to see.
M.MIN_WIDTH = 10

---The namespace of the anchors.
M.ns = vim.api.nvim_create_namespace("rubric.scroll")

---A line of a block.
---@class rubric.scroll.Line
---@field row integer|nil the buffer row the line shows, 0-based; nil for one that is no row (a border)
---@field before rubric.cut.Chunk[] what stands before the drawing and does not scroll
---@field chunks rubric.cut.Chunk[] the drawing

---A drawing shown in place of rows of the buffer.
---@class rubric.scroll.Block
---@field first integer the first row it takes the place of, 0-based
---@field last integer the last one
---@field lines rubric.scroll.Line[] from top to bottom; the same table as long as they are the same
---@field total integer screen columns of the drawing, without what stands before it
---@field width integer screen columns there are for it: less than `total`, and it is cut

---Some of the virtual lines that show a block.
---@class rubric.scroll.Spot
---@field mark integer the extmark (in rubric's namespace) that holds them
---@field above boolean they are above the mark's row
---@field from integer the first of the block's lines among the lines of the mark, 1-based
---@field to integer the last one
---@field count integer the lines of the mark

---A block that is cut, as it was last drawn.
---@class rubric.scroll.Drawn
---@field anchor integer its extmark in M.ns
---@field offset integer screen columns scrolled away
---@field furthest integer the largest offset
---@field spots rubric.scroll.Spot[]

---A visible row with virtual lines of a group above it.
---@class rubric.scroll.Host
---@field row integer
---@field first integer the first row of the group
---@field from integer the first of the hidden rows right before it
---@field before integer the lines of the group before the ones above it
---@field count integer the lines above it

---What is kept of a buffer.
---@class rubric.scroll.Kept
---@field offsets table<integer, integer> by anchor: how far the block was scrolled, which may be more than it can be now
---@field drawn rubric.scroll.Drawn[] from top to bottom
---@field hosts rubric.scroll.Host[] of the last draw

---@type table<integer, rubric.scroll.Kept>
local kept = {}

---@param buf integer
---@return rubric.scroll.Kept
local function kept_of(buf)
  kept[buf] = kept[buf] or { offsets = {}, drawn = {}, hosts = {} }
  return kept[buf]
end

---Where the top of a window is that starts in the middle of a group.
---@class rubric.scroll.Top
---@field buf integer
---@field first integer the first row of the group
---@field line integer the lines of the group above the window

---@type table<integer, rubric.scroll.Top> by window
local tops = {}

---Forget how far the blocks of `buf` are scrolled: it is no longer rendered.
---@param buf integer
function M.forget(buf)
  kept[buf] = nil
  for win, top in pairs(tops) do
    if top.buf == buf or not vim.api.nvim_win_is_valid(win) then
      tops[win] = nil
    end
  end
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  end
end

---Whether the text an anchor stood for was deleted: nothing is left of its range. It has its range
---back when the deletion is undone.
---@param mark { [1]: integer, [2]: integer, [3]: vim.api.keyset.extmark_details? } its row, column and details
---@return boolean
local function is_deleted(mark)
  local details = mark[3]
  return not details or (details.end_row == mark[1] and details.end_col == mark[2])
end

---The rows an anchor spans now, or nil when its text was deleted.
---@param buf integer
---@param anchor integer
---@return integer|nil first
---@return integer|nil last
local function rows_of(buf, anchor)
  local mark = vim.api.nvim_buf_get_extmark_by_id(buf, M.ns, anchor, { details = true })
  if not mark[1] or is_deleted(mark) then
    return nil
  end
  return mark[1], mark[3].end_row
end

---The anchor of a block: the one that starts in its rows, moved to where the block is now, or a new
---one. Of several (two blocks that became one) the first is taken and the others are dropped.
---@param buf integer
---@param block rubric.scroll.Block
---@return integer
local function anchor_of(buf, block)
  ---@type integer|nil
  local anchor
  for _, mark in
    ipairs(vim.api.nvim_buf_get_extmarks(buf, M.ns, { block.first, 0 }, { block.last, -1 }, { details = true }))
  do
    local valid = not is_deleted({ mark[2], mark[3], mark[4] })
    if valid and anchor then
      vim.api.nvim_buf_del_extmark(buf, M.ns, mark[1])
      kept_of(buf).offsets[mark[1]] = nil
    elseif valid then
      anchor = mark[1]
    end
  end
  return vim.api.nvim_buf_set_extmark(buf, M.ns, block.first, 0, {
    id = anchor,
    end_row = block.last,
    end_col = #(vim.api.nvim_buf_get_lines(buf, block.last, block.last + 1, false)[1] or ""),
    strict = false,
  })
end

---The lines of blocks as they were last cut: a draw for a move of the cursor cuts none again.
---@type table<rubric.scroll.Line[], { offset: integer, width: integer, config: rubric.config.Scroll, rows: rubric.cut.Chunk[][] }>
local last_cut = setmetatable({}, { __mode = "k" })

---The lines of `block` as virtual lines, cut to its width, with a scroll bar as one more line after
---them; as they are when they fit.
---@param block rubric.scroll.Block
---@param offset integer
---@return rubric.cut.Chunk[][]
local function rows_shown(block, offset)
  local config = require("rubric.config").get().scroll
  local last = last_cut[block.lines]
  if last and last.offset == offset and last.width == block.width and last.config == config then
    return last.rows
  end
  local cut = require("rubric.cut")
  local view = { offset = offset, width = block.width, total = block.total }
  local is_cut = block.total > block.width
  local rows = {}
  for index, line in ipairs(block.lines) do
    local chunks = is_cut and cut.row(line.chunks, view, config.bar_highlight) or line.chunks
    rows[index] = vim.list_extend(vim.list_slice(line.before), chunks)
  end
  if is_cut then
    local under = block.lines[#block.lines]
    rows[#rows + 1] =
      vim.list_extend(vim.list_slice(under.before), cut.bar(view, config.bar_highlight, config.thumb_highlight))
  end
  last_cut[block.lines] = { offset = offset, width = block.width, config = config, rows = rows }
  return rows
end

---Blocks with no row between them: their lines hang on the same host.
---@class rubric.scroll.Group
---@field first integer
---@field last integer
---@field blocks rubric.scroll.Block[]

---@param blocks rubric.scroll.Block[] sorted in place
---@return rubric.scroll.Group[]
local function group(blocks)
  table.sort(blocks, function(a, b)
    return a.first < b.first
  end)
  ---@type rubric.scroll.Group[]
  local groups = {}
  for _, block in ipairs(blocks) do
    local last = groups[#groups]
    if last and block.first == last.last + 1 then
      last.last = block.last
      last.blocks[#last.blocks + 1] = block
    else
      groups[#groups + 1] = { first = block.first, last = block.last, blocks = { block } }
    end
  end
  return groups
end

---Whether another element hid `row` (a line a Mermaid diagram leaves over).
---@param buf integer
---@param ns integer
---@param row integer
---@return boolean
local function is_hidden(buf, ns, row)
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
    -- The type of the details lacks `conceal_lines`.
    local details = mark[4] --[[@as table?]]
    if details and details.conceal_lines then
      return true
    end
  end
  return false
end

---The first visible row from `row` on in the direction `step`, or nil when there is none.
---@param buf integer
---@param ns integer
---@param row integer
---@param step 1|-1
---@return integer|nil
local function visible_from(buf, ns, row, step)
  local count = vim.api.nvim_buf_line_count(buf)
  while row >= 0 and row < count do
    if not is_hidden(buf, ns, row) then
      return row
    end
    row = row + step
  end
  return nil
end

---The row of a group that stays visible in a buffer that has no other visible row, when the cursor of
---the current window is not in it: the one a window's cursor is on, else the first.
---@param buf integer
---@param blocks rubric.scroll.Group
---@return integer
local function row_to_keep(buf, blocks)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local row = vim.api.nvim_win_get_cursor(win)[1] - 1
    if row >= blocks.first and row <= blocks.last then
      return row
    end
  end
  return blocks.first
end

---Virtual lines for one place.
---@class rubric.scroll.Lines
---@field rows rubric.cut.Chunk[][]
---@field parts { drawn: rubric.scroll.Drawn, from: integer, to: integer }[] which of them show a block that is cut

---Add the lines `from` to `to` of a block to `lines`.
---@param lines rubric.scroll.Lines
---@param rows rubric.cut.Chunk[][] the block's
---@param from integer
---@param to integer
---@param drawn rubric.scroll.Drawn|nil
local function add_rows(lines, rows, from, to, drawn)
  if to < from then
    return
  end
  if drawn then
    lines.parts[#lines.parts + 1] = { drawn = drawn, from = #lines.rows + 1, to = #lines.rows + 1 + to - from }
  end
  vim.list_extend(lines.rows, rows, from, to)
end

---Hang `lines` above or below `row`.
---@param buf integer
---@param ns integer
---@param row integer
---@param above boolean
---@param lines rubric.scroll.Lines
local function hang(buf, ns, row, above, lines)
  if #lines.rows == 0 then
    return
  end
  local mark = vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
    virt_lines = lines.rows,
    virt_lines_above = above,
    -- A window that does not wrap its lines may show the buffer too, scrolled sideways.
    virt_lines_overflow = "scroll",
    -- Lines above come before the top border a table on that row may have, which has right gravity.
    right_gravity = not above,
    strict = false,
  })
  for _, part in ipairs(lines.parts) do
    table.insert(part.drawn.spots, { mark = mark, above = above, from = part.from, to = part.to, count = #lines.rows })
  end
end

---The number of the lines of `block` that stand before the one of `row`.
---@param block rubric.scroll.Block
---@param row integer
---@return integer
local function lines_before(block, row)
  for index, line in ipairs(block.lines) do
    if line.row == row then
      return index - 1
    end
  end
  return #block.lines
end

---Show a group of blocks: hide their rows and hang their lines on the visible rows around.
---@param buf integer
---@param ns integer
---@param blocks rubric.scroll.Group
---@param reveal integer|nil the row that shows its text
local function place_group(buf, ns, blocks, reveal)
  if reveal and (reveal < blocks.first or reveal > blocks.last) then
    reveal = nil
  end
  local after = visible_from(buf, ns, blocks.last + 1, 1)
  local before = not after and visible_from(buf, ns, blocks.first - 1, -1) or nil
  if not (reveal or after or before) then
    reveal = row_to_keep(buf, blocks)
  end

  local of_buf = kept_of(buf)
  ---@type rubric.scroll.Lines, rubric.scroll.Lines
  local over, under = { rows = {}, parts = {} }, { rows = {}, parts = {} }
  for _, block in ipairs(blocks.blocks) do
    local furthest, offset = block.total - block.width, 0
    ---@type rubric.scroll.Drawn|nil
    local drawn
    if furthest > 0 then
      local anchor = anchor_of(buf, block)
      offset = math.min(of_buf.offsets[anchor] or 0, furthest)
      drawn = { anchor = anchor, offset = offset, furthest = furthest, spots = {} }
      of_buf.drawn[#of_buf.drawn + 1] = drawn
    end
    local rows = rows_shown(block, offset)
    if not reveal or reveal < block.first then
      add_rows(under, rows, 1, #rows, drawn)
    elseif reveal > block.last then
      add_rows(over, rows, 1, #rows, drawn)
    else
      local count = lines_before(block, reveal)
      add_rows(over, rows, 1, count, drawn)
      add_rows(under, rows, count + 2, #rows, drawn)
    end
  end

  if reveal and #over.rows > 0 then
    of_buf.hosts[#of_buf.hosts + 1] =
      { row = reveal, first = blocks.first, from = blocks.first, before = 0, count = #over.rows }
  end
  if after and #under.rows > 0 then
    of_buf.hosts[#of_buf.hosts + 1] = {
      row = after,
      first = blocks.first,
      from = reveal and reveal + 1 or blocks.first,
      -- The row that shows its text stands for its line.
      before = reveal and #over.rows + 1 or 0,
      count = #under.rows,
    }
  end

  for row = blocks.first, blocks.last do
    if row ~= reveal then
      vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { conceal_lines = "" })
    end
  end
  if reveal then
    hang(buf, ns, reveal, true, over)
  end
  if after then
    hang(buf, ns, after, true, under)
  else
    hang(buf, ns, reveal or before --[[@as integer]], false, under)
  end
end

---The host whose lines are at the top of a window with the top line `top`: that line, or the next
---visible one after it.
---@param buf integer
---@param top integer 0-based
---@return rubric.scroll.Host|nil
local function host_at(buf, top)
  for _, host in ipairs(kept[buf] and kept[buf].hosts or {}) do
    if top >= host.from and top <= host.row then
      return host
    end
  end
  return nil
end

---Note where the top of `win` is, when that is in a group.
---@param win integer
---@param buf integer the window's
---@param view vim.fn.winsaveview.ret
local function note_top(win, buf, view)
  local host = host_at(buf, view.topline - 1)
  if not host then
    tops[win] = nil
    return
  end
  -- From a hidden row on, all lines above the host are in sight.
  local seen = view.topline - 1 == host.row and view.topfill or host.count
  tops[win] = { buf = buf, first = host.first, line = host.before + host.count - seen }
end

---Keep the current window at the line of a group it started at, when the cursor moved to another row of
---that group: Neovim takes that row for one that was not in sight, as it was hidden, and scrolls to
---it. The window moves as far as it must for the row to be in sight.
---@param buf integer
---@param reveal integer
local function keep_top(buf, reveal)
  local win = vim.api.nvim_get_current_win()
  local host, top = host_at(buf, reveal), tops[win]
  if not host or host.row ~= reveal or not top or top.buf ~= buf or top.first ~= host.first then
    return
  end
  local text = vim.api.nvim_win_text_height(win, { start_row = reveal, start_vcol = 0, end_row = reveal })
  local height = vim.fn.getwininfo(win)[1].height
  local margin = math.min(vim.wo[win].scrolloff, math.floor((height - 1) / 2))
  local most = math.max(height - (text.all - text.fill) - margin, math.min(margin, host.count))
  local fill = math.min(math.max(host.count - top.line, margin), most, host.count)
  local view = vim.fn.winsaveview()
  if view.topline ~= reveal + 1 or view.topfill ~= fill then
    vim.fn.winrestview({ topline = reveal + 1, topfill = fill })
  end
  note_top(win, buf, vim.fn.winsaveview())
end

---Put right how far `win` was scrolled. To be called when it was, before the buffer is drawn again.
---Neovim scrolls up over the virtual lines above a line one by one (CTRL-Y), but when the rows before
---that line are hidden it also makes the first of them the top line, and all the virtual lines show
---at once, the cursor maybe below the window. Such a view has a count of virtual lines at the top
---though its top line has none. And it shows no more virtual lines above a line than the window has
---room for: to go on, the cursor moves to the row before.
---@param win integer
function M.settle(win)
  local buf = vim.api.nvim_win_get_buf(win)
  if not kept[buf] then
    return
  end
  vim.api.nvim_win_call(win, function()
    local view = vim.fn.winsaveview()
    local row, last = view.topline - 1, tops[win]
    local host = host_at(buf, row)
    if host and row ~= host.row then
      if view.topfill > 0 then
        vim.fn.winrestview({ topline = host.row + 1, topfill = view.topfill })
      elseif
        view.lnum - 1 == host.row
        and host.row > host.first
        and host.count >= vim.fn.getwininfo(win)[1].height
        and last
        and last.first == host.first
        and last.line > 0
      then
        vim.fn.winrestview({ lnum = host.row, topline = host.row })
        tops[win] = { buf = buf, first = host.first, line = last.line - 1 }
        return
      end
    end
    note_top(win, buf, vim.fn.winsaveview())
  end)
end

---Show the blocks of a draw in `buf`, in place of those of the draw before. Called when all elements
---have placed their marks: they tell which rows are hidden.
---@param buf integer
---@param ns integer rubric's namespace, cleared since the last draw
---@param blocks rubric.scroll.Block[]
---@param reveal integer|nil the row that shows its text
function M.place(buf, ns, blocks, reveal)
  if kept[buf] then
    kept[buf].drawn, kept[buf].hosts = {}, {}
  end
  for _, blocks_of_group in ipairs(group(blocks)) do
    place_group(buf, ns, blocks_of_group, reveal)
  end
  if reveal then
    keep_top(buf, reveal)
  end
end

---Whether a line of a block shows in `win`.
---@param win integer
---@param buf integer the window's
---@param drawn rubric.scroll.Drawn
---@return boolean
local function in_sight(win, buf, drawn)
  local info = vim.fn.getwininfo(win)[1]
  local view = vim.api.nvim_win_call(win, vim.fn.winsaveview)
  local top = view.topline - 1
  ---The screen lines from the top of the window to the text of `row`, which is not above it.
  ---@param row integer
  ---@return integer
  local function lines_to(row)
    if row == top then
      return view.topfill
    end
    local height = vim.api.nvim_win_text_height(win, { start_row = top, start_vcol = 0, end_row = row, end_vcol = 0 })
    return view.topfill + height.all
  end
  for _, spot in ipairs(drawn.spots) do
    local row = vim.api.nvim_buf_get_extmark_by_id(buf, require("rubric.render").ns, spot.mark, {})[1]
    if row and row >= top then
      -- The screen line of the first virtual line of the mark, 0-based.
      local start = lines_to(row) - spot.count
      if not spot.above then
        local own = vim.api.nvim_win_text_height(win, { start_row = row, start_vcol = 0, end_row = row })
        start = lines_to(row) + own.all - own.fill
      end
      if start + spot.to > 0 and start + spot.from <= info.height then
        return true
      end
    end
  end
  return false
end

---The block a command acts on in `win`: the one the cursor is in, else the nearest one in sight.
---@param win integer
---@return rubric.scroll.Drawn|nil
local function target(win)
  local buf = vim.api.nvim_win_get_buf(win)
  local cursor = vim.api.nvim_win_get_cursor(win)[1] - 1
  ---@type rubric.scroll.Drawn|nil, integer|nil
  local nearest, distance
  for _, drawn in ipairs(kept[buf] and kept[buf].drawn or {}) do
    local first, last = rows_of(buf, drawn.anchor)
    if first and last then
      local away = math.max(first - cursor, cursor - last, 0)
      if away == 0 then
        return drawn
      end
      if (not distance or away < distance) and in_sight(win, buf, drawn) then
        nearest, distance = drawn, away
      end
    end
  end
  return nearest
end

---Move the block under the cursor of the current window, else the nearest one in sight, sideways. At
---an end nothing happens.
---@param direction 1|-1 1: to the right
---@param steps integer how many steps of M.STEP columns
---@return boolean|nil ok
---@return string|nil err no block is in sight
function M.move(direction, steps)
  local win = vim.api.nvim_get_current_win()
  local drawn = target(win)
  if not drawn then
    return nil, "scroll: nothing wider than the window is in sight"
  end
  local offset = math.min(math.max(drawn.offset + direction * steps * M.STEP, 0), drawn.furthest)
  if offset ~= drawn.offset then
    local buf = vim.api.nvim_win_get_buf(win)
    kept_of(buf).offsets[drawn.anchor] = offset
    -- Also for a move that comes before the draw, which may have to wait for a parse.
    drawn.offset = offset
    require("rubric.attach").redraw(buf)
  end
  return true
end

return M
