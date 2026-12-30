---@brief The scroll view: what an element draws wider than a window that wraps its lines is shown cut
--- to the window, with a scroll bar under it, and `:Rubric scroll` moves it sideways, as do the keys
--- `zh` and `zl` and the mouse (lua/rubric/mouse.lua). An element gives a block (rubric.scroll.Block): the rows to hide and the lines to
--- show in their place. This module knows nothing of what the lines are.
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
---@field whole boolean|nil its lines show all rows together, none of them a row of its own (a diagram): no row shows its text among them
---@field title string|nil the text it is known by when its lines are replaced; nil: that of its first row

---Some of the virtual lines that show a block.
---@class rubric.scroll.Spot
---@field mark integer the extmark (in rubric's namespace) that holds them
---@field above boolean they are above the mark's row
---@field from integer the first of the block's lines among the lines of the mark, 1-based
---@field to integer the last one
---@field count integer the lines of the mark

---A row of a block that is shown itself: its text, or a line of the drawing over it.
---@class rubric.scroll.Own
---@field delta integer the row, counted from the first one of the block
---@field bar boolean the scroll bar covers it

---A block that is cut, as it was last drawn.
---@class rubric.scroll.Drawn
---@field anchor integer its extmark in M.ns
---@field offset integer screen columns scrolled away
---@field furthest integer the largest offset
---@field width integer screen columns it is cut to
---@field indent integer screen columns before its scroll bar
---@field spots rubric.scroll.Spot[] from top to bottom; the scroll bar is the last line of the last one, or in `own`
---@field own rubric.scroll.Own[] from top to bottom

---What is kept of a buffer.
---@class rubric.scroll.Kept
---@field offsets table<integer, integer> by anchor: how far the block was scrolled, which may be more than it can be now
---@field drawn rubric.scroll.Drawn[] from top to bottom
---@field titles table<integer, string> by anchor: the block's title
---@field asked rubric.scroll.Asked[] what the last draw asked can_show()
---@field revealed { first: integer, last: integer, title: string }|nil the block given to keep() in this draw

---An answer of can_show(), or of is_folded().
---@class rubric.scroll.Asked
---@field check fun(buf: integer, first: integer, last: integer): boolean what was asked
---@field first integer
---@field last integer
---@field answer boolean

---@type table<integer, rubric.scroll.Kept>
local kept = {}

---@param buf integer
---@return rubric.scroll.Kept
local function kept_of(buf)
  kept[buf] = kept[buf] or { offsets = {}, drawn = {}, titles = {}, asked = {} }
  return kept[buf]
end

---Forget how far the blocks of `buf` are scrolled: it is no longer rendered.
---@param buf integer
---@param unloading? boolean the buffer is being unloaded
function M.forget(buf, unloading)
  kept[buf] = nil
  require("rubric.topline").forget(buf, unloading)
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  end
  require("rubric.mouse").forget(buf)
end

---Whether every window of the current tab page that shows `buf` can show a block in place of the rows
---`first` to `last`: it hides the lines Neovim is told to hide ('conceallevel'), shows no differences, which virtual lines
---cannot ('diff'), and has no closed fold
---that starts or ends with them, starts right after them, or has the cursor in them. The virtual lines of a folded row are not
---shown, nor is the line of a fold that starts on a hidden row.
---@param buf integer
---@param first integer
---@param last integer
---@return boolean
local function windows_can_show(buf, first, last)
  local tab = vim.api.nvim_get_current_tabpage()
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.api.nvim_win_get_tabpage(win) == tab then
      if vim.wo[win].conceallevel < 2 or vim.wo[win].diff then
        return false
      end
      local at = vim.api.nvim_win_get_cursor(win)[1]
      local folded = vim.wo[win].foldenable
        and vim.api.nvim_win_call(win, function()
          return vim.fn.foldclosed(first + 1) ~= -1
            or vim.fn.foldclosed(last + 1) ~= -1
            or vim.fn.foldclosed(last + 2) ~= -1
            -- At the end of the buffer the lines are below the line before.
            or (last + 1 >= vim.api.nvim_buf_line_count(buf) and first > 0 and vim.fn.foldclosed(first) ~= -1)
            or (at > first and at <= last + 1 and vim.fn.foldclosed(at) ~= -1)
        end)
      if folded then
        return false
      end
    end
  end
  return true
end

---Whether a window of the current tab page that shows `buf` has `row` in a closed fold.
---@param buf integer
---@param row integer
---@return boolean
local function is_folded(buf, row)
  local tab = vim.api.nvim_get_current_tabpage()
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.api.nvim_win_get_tabpage(win) == tab and vim.wo[win].foldenable then
      local fold = vim.api.nvim_win_call(win, function()
        return vim.fn.foldclosed(row + 1)
      end)
      if fold ~= -1 then
        return true
      end
    end
  end
  return false
end

---Whether a block can be shown in place of the rows `first` to `last` now. To be asked in a draw, before
---the block is given: when the answer becomes another one, the buffer is drawn again (is_stale()).
---@param buf integer
---@param first integer
---@param last integer
---@return boolean
function M.can_show(buf, first, last)
  local answer = windows_can_show(buf, first, last)
  local asked = kept_of(buf).asked
  asked[#asked + 1] = { check = windows_can_show, first = first, last = last, answer = answer }
  return answer
end

---Whether the last draw of `buf` asked can_show().
---@param buf integer
---@return boolean
function M.has_asked(buf)
  return kept[buf] ~= nil and #kept[buf].asked > 0
end

---Whether something asked in the last draw of `buf` has another answer now.
---@param buf integer
---@return boolean
function M.is_stale(buf)
  for _, asked in ipairs(kept[buf] and kept[buf].asked or {}) do
    if asked.check(buf, asked.first, asked.last) ~= asked.answer then
      return true
    end
  end
  return false
end

---Get ready for a draw of `buf`, before its marks are removed.
---@param buf integer
function M.begin(buf)
  if kept[buf] then
    kept[buf].drawn, kept[buf].asked, kept[buf].revealed = {}, {}, nil
  end
end

---Whether the text an anchor stood for was deleted: nothing is left of its range. It has its range
---back when the deletion is undone.
---@param mark { [1]: integer, [2]: integer, [3]: vim.api.keyset.extmark_details? } its row, column and details
---@return boolean
local function is_deleted(mark)
  local details = mark[3]
  if not details or details.end_row < mark[1] then
    -- Replaced lines leave the ends the wrong way round.
    return true
  end
  return details.end_row == mark[1] and details.end_col <= mark[2]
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

---The anchor of a deleted block with this title that comes first: when lines are replaced (by a
---formatter, say) the marks on them have lost their text as if it was deleted.
---@param buf integer
---@param title string
---@return integer|nil
local function lost_anchor(buf, title)
  ---@type integer|nil
  local found
  for anchor, its_title in pairs(kept_of(buf).titles) do
    if its_title == title and not rows_of(buf, anchor) and (not found or anchor < found) then
      found = anchor
    end
  end
  return found
end

---The anchor of a block: the one that starts in its rows, else that of the same block before its lines
---were replaced, or nil. Of several (two blocks that became one) the first is taken and the others are
---dropped.
---@param buf integer
---@param first integer the rows of the block
---@param last integer
---@param title string
---@return integer|nil
local function find_anchor(buf, first, last, title)
  ---@type integer|nil
  local anchor
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, M.ns, { first, 0 }, { last, -1 }, { details = true })) do
    local valid = not is_deleted({ mark[2], mark[3], mark[4] })
    if valid and anchor then
      vim.api.nvim_buf_del_extmark(buf, M.ns, mark[1])
      kept_of(buf).offsets[mark[1]], kept_of(buf).titles[mark[1]] = nil, nil
    elseif valid then
      anchor = mark[1]
    end
  end
  return anchor or lost_anchor(buf, title)
end

---Put an anchor on the rows of its block.
---@param buf integer
---@param anchor integer|nil nil: a new one
---@param first integer
---@param last integer
---@param title string
---@return integer anchor
local function set_anchor(buf, anchor, first, last, title)
  anchor = vim.api.nvim_buf_set_extmark(buf, M.ns, first, 0, {
    id = anchor,
    end_row = last,
    end_col = #(vim.api.nvim_buf_get_lines(buf, last, last + 1, false)[1] or ""),
    strict = false,
  })
  kept_of(buf).titles[anchor] = title
  return anchor
end

---The anchor of a block, on its rows as they are now.
---@param buf integer
---@param block rubric.scroll.Block
---@return integer
local function anchor_of(buf, block)
  local title = block.title or vim.api.nvim_buf_get_lines(buf, block.first, block.first + 1, false)[1] or ""
  -- Its spaces change when a table is aligned.
  title = title:gsub("%s+", " ")
  return set_anchor(buf, find_anchor(buf, block.first, block.last, title), block.first, block.last, title)
end

---Keep how far a block is scrolled that shows its text in this draw, all of its rows, also when its lines
---are replaced meanwhile. For one that is not scrolled this does nothing. To be asked in a draw, at most
---for one block: the one with the cursor.
---@param buf integer
---@param first integer
---@param last integer
---@param title string the block's `title`
function M.keep(buf, first, last, title)
  if kept[buf] then
    -- For place(), which goes through the blocks in order: blocks of the same title need that.
    kept[buf].revealed = { first = first, last = last, title = (title:gsub("%s+", " ")) }
  end
end

---Put the anchor of the block given to keep() on its rows, when it has one. Only an anchor that starts
---where the block does is its own: a block without its end yet reaches over those that follow.
---@param buf integer
local function keep_revealed(buf)
  local revealed = kept[buf].revealed
  kept[buf].revealed = nil
  if not revealed then
    return
  end
  local first, last, title = revealed.first, revealed.last, revealed.title
  local anchor = lost_anchor(buf, title)
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, M.ns, { first, 0 }, { first, -1 }, { details = true })) do
    if not is_deleted({ mark[2], mark[3], mark[4] }) then
      anchor = mark[1]
      break
    end
  end
  if anchor then
    set_anchor(buf, anchor, first, last, title)
  end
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
  local kept_row = blocks.first
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local row = vim.api.nvim_win_get_cursor(win)[1] - 1
    if row >= blocks.first and row <= blocks.last then
      kept_row = row
      break
    end
  end
  for _, block in ipairs(blocks.blocks) do
    if block.whole and kept_row >= block.first and kept_row <= block.last then
      -- A line of the drawing covers it: the shortest one takes a single screen line.
      ---@type integer|nil
      local shortest
      for index, line in ipairs(vim.api.nvim_buf_get_lines(buf, block.first, block.last + 1, false)) do
        local length = vim.api.nvim_strwidth(line)
        if not shortest or length < shortest then
          kept_row, shortest = block.first + index - 1, length
        end
      end
    end
  end
  return kept_row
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

---The lines of a group, and which of them show the rows.
---@class rubric.scroll.Content
---@field blocks { rows: rubric.cut.Chunk[][], before: integer, drawn: rubric.scroll.Drawn|nil }[] with the lines of the group before each
---@field count integer
---@field above integer the first lines, that are of the element above the group
---@field line_of table<integer, integer> the line of each row, 0-based
---@field whole table<integer, integer> of the rows of blocks that are `whole`: the screen columns of the window

---Take the virtual lines away that other elements hang below `row`: the bottom border of a table, or
---the rows of a diagram taller than its block. None while the row is in a closed fold, which hides them.
---@param buf integer
---@param ns integer
---@param row integer
---@return rubric.cut.Chunk[][]
local function take_lines_below(buf, ns, row)
  ---@type rubric.cut.Chunk[][]
  local lines = {}
  if row < 0 then
    return lines
  end
  ---@type integer[]
  local marks = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
    local details = mark[4]
    if details and details.virt_lines and not details.virt_lines_above then
      vim.list_extend(lines, details.virt_lines --[[@as rubric.cut.Chunk[][] ]])
      marks[#marks + 1] = mark[1]
    end
  end
  if #marks == 0 then
    return lines
  end
  local folded = is_folded(buf, row)
  local asked = kept_of(buf).asked
  asked[#asked + 1] = { check = is_folded, first = row, last = row, answer = folded }
  if folded then
    return {}
  end
  for _, mark in ipairs(marks) do
    vim.api.nvim_buf_del_extmark(buf, ns, mark)
  end
  return lines
end

---@param buf integer
---@param ns integer
---@param blocks rubric.scroll.Group
---@return rubric.scroll.Content
local function content_of(buf, ns, blocks)
  local of_buf = kept_of(buf)
  ---@type rubric.scroll.Content
  local content = { blocks = {}, count = 0, above = 0, line_of = {}, whole = {} }
  -- Lines right before the hidden rows would be miscounted: they become a part of the group.
  local above = take_lines_below(buf, ns, blocks.first - 1)
  if #above > 0 then
    content.blocks[1] = { rows = above, before = 0 }
    content.count, content.above = #above, #above
  end
  for _, block in ipairs(blocks.blocks) do
    local furthest, offset = block.total - block.width, 0
    ---@type rubric.scroll.Drawn|nil
    local drawn
    if furthest > 0 then
      local anchor = anchor_of(buf, block)
      offset = math.min(of_buf.offsets[anchor] or 0, furthest)
      drawn = {
        anchor = anchor,
        offset = offset,
        furthest = furthest,
        width = block.width,
        indent = require("rubric.cut").width(block.lines[#block.lines].before),
        spots = {},
        own = {},
      }
      of_buf.drawn[#of_buf.drawn + 1] = drawn
    end
    local rows = rows_shown(block, offset)
    content.blocks[#content.blocks + 1] = { rows = rows, before = content.count, drawn = drawn }
    for index, line in ipairs(block.lines) do
      if line.row then
        content.line_of[line.row] = content.count + index - 1
      end
    end
    if block.whole then
      local height = block.last - block.first + 1
      local width = block.width + require("rubric.cut").width(block.lines[1].before)
      for index = 0, height - 1 do
        local row = block.first + index
        content.line_of[row] = content.count + math.floor(index * #rows / height)
        content.whole[row] = width
      end
    end
    content.count = content.count + #rows
  end
  return content
end

---The lines `from` to `to` (exclusive, 0-based) of a group.
---@param content rubric.scroll.Content
---@param from integer
---@param to integer
---@return rubric.scroll.Lines
local function lines_between(content, from, to)
  ---@type rubric.scroll.Lines
  local lines = { rows = {}, parts = {} }
  for _, block in ipairs(content.blocks) do
    add_rows(
      lines,
      block.rows,
      math.max(from - block.before, 0) + 1,
      math.min(to - block.before, #block.rows),
      block.drawn
    )
  end
  return lines
end

---The screen columns Neovim lays `row` out in: its text, the hidden part too, and inline virtual text.
---@param buf integer
---@param ns integer
---@param row integer
---@return integer
local function text_width(buf, ns, row)
  local util = require("rubric.util")
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
  -- In the buffer, for its 'tabstop'.
  local width = vim.api.nvim_buf_call(buf, function()
    return util.display_width(line)
  end)
  return width + util.inline_width(buf, ns, row)
end

---Whether a window that shows `buf` is scrolled sideways, as one can be that does not wrap its lines.
---@param buf integer
---@return boolean
local function is_scrolled_sideways(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.api.nvim_win_call(win, vim.fn.winsaveview).leftcol > 0 then
      return true
    end
  end
  return false
end

---Show `chunks`, a line of a drawing, in place of the text of `row`.
---@param buf integer
---@param ns integer
---@param row integer
---@param chunks rubric.cut.Chunk[]
local function cover(buf, ns, row, chunks)
  local length = #(vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "")
  if length > 0 then
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { end_col = length, conceal = "" })
  end
  -- At a window column: over what other elements put on the row, such as the bars of a quote.
  vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { virt_text = chunks, virt_text_win_col = 0 })
end

---Keep which rows of the blocks that are cut are shown themselves.
---@param content rubric.scroll.Content
---@param blocks rubric.scroll.Group
---@param shown table<integer, true>
local function note_own(content, blocks, shown)
  -- The first lines may be those of the element above the group.
  local skipped = #content.blocks - #blocks.blocks
  for index, block in ipairs(blocks.blocks) do
    local placed = content.blocks[skipped + index]
    for row = block.first, placed.drawn and block.last or -1 do
      if shown[row] then
        local bar = content.whole[row] ~= nil and content.line_of[row] == placed.before + #placed.rows - 1
        table.insert(placed.drawn.own, { delta = row - block.first, bar = bar })
      end
    end
  end
end

---Show a group of blocks: hide their rows and hang their lines on the visible rows around.
---@param buf integer
---@param ns integer
---@param blocks rubric.scroll.Group
---@param reveal integer|nil the row that shows its text
---@return rubric.topline.Group
local function place_group(buf, ns, blocks, reveal)
  local content = content_of(buf, ns, blocks)
  ---@type rubric.topline.Group
  local placed = {
    first = blocks.first,
    last = blocks.last,
    count = content.count,
    above = content.above,
    line_of = content.line_of,
    hosts = {},
  }
  local shown = require("rubric.topline").rows_to_show(buf, placed)
  ---@type table<integer, true>
  local covered = {}
  local rows = vim.tbl_keys(shown)
  table.sort(rows)
  for _, row in ipairs(rows) do
    local width, line = content.whole[row], content.line_of[row]
    if width then
      -- A line of the drawing covers the row, if that takes one screen line, and one row the line. It
      -- does not scroll sideways, as the other lines do.
      if covered[line] or text_width(buf, ns, row) > width or is_scrolled_sideways(buf) then
        shown[row] = nil
      else
        covered[line] = true
      end
    end
  end
  if reveal and reveal >= blocks.first and reveal <= blocks.last then
    shown[reveal] = true
  end
  local after = visible_from(buf, ns, blocks.last + 1, 1)
  local before = not after and visible_from(buf, ns, blocks.first - 1, -1) or nil
  if not (next(shown) or after or before) then
    shown[row_to_keep(buf, blocks)] = true
  end

  for row = blocks.first, blocks.last do
    if not shown[row] then
      vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { conceal_lines = "" })
    elseif content.whole[row] then
      local line = content.line_of[row]
      cover(buf, ns, row, lines_between(content, line, line + 1).rows[1])
    end
  end
  note_own(content, blocks, shown)
  -- The lines above each visible row, from the one after the last visible row on.
  local from, start = blocks.first, 0
  local hosts = vim.tbl_keys(shown)
  table.sort(hosts)
  hosts[#hosts + 1] = after
  for _, row in ipairs(hosts) do
    local own = content.line_of[row] or content.count
    hang(buf, ns, row, true, lines_between(content, start, own))
    placed.hosts[#placed.hosts + 1] = { row = row, from = from, start = start, count = own - start }
    from, start = row + 1, own + 1
  end
  if not after then
    local last = hosts[#hosts] or before --[[@as integer]]
    hang(buf, ns, last, false, lines_between(content, start, content.count))
  end
  return placed
end

---Show the blocks of a draw in `buf`, in place of those of the draw before. Called when all elements
---have placed their marks: they tell which rows are hidden.
---@param buf integer
---@param ns integer rubric's namespace, cleared since the last draw
---@param blocks rubric.scroll.Block[]
---@param reveal integer|nil the row that shows its text
function M.place(buf, ns, blocks, reveal)
  local groups = {}
  for _, blocks_of_group in ipairs(group(blocks)) do
    if kept[buf] and kept[buf].revealed and kept[buf].revealed.first < blocks_of_group.first then
      keep_revealed(buf)
    end
    groups[#groups + 1] = place_group(buf, ns, blocks_of_group, reveal)
  end
  if kept[buf] then
    keep_revealed(buf)
    -- Only the draw after a replacement of lines takes the anchor of a block that is gone.
    for anchor in pairs(kept[buf].titles) do
      if not rows_of(buf, anchor) then
        kept[buf].titles[anchor] = nil
      end
    end
  end
  require("rubric.topline").restore(buf, groups)
end

---Whether the last draw of `buf` cut a block.
---@param buf integer
---@return boolean
function M.is_cut(buf)
  return kept[buf] ~= nil and #kept[buf].drawn > 0
end

---A window, to ask on which of its screen lines something is: 0-based, negative above its top.
---@class rubric.scroll.Screen
---@field win integer
---@field buf integer
---@field top integer the row at its top
---@field fill integer the virtual lines in sight above that row
---@field height integer the screen lines of that row in sight
---@field above integer those above the top, with 'smoothscroll'

---@param win integer
---@return rubric.scroll.Screen
local function screen_of(win)
  local view = vim.api.nvim_win_call(win, vim.fn.winsaveview)
  local top, skipped = view.topline - 1, view.skipcol
  ---@param column integer
  ---@return integer
  local function lines_from(column)
    local rest = vim.api.nvim_win_text_height(win, { start_row = top, start_vcol = column, end_row = top })
    return rest.all - rest.fill
  end
  local all = lines_from(0)
  local height = skipped > 0 and lines_from(skipped) or all
  if height < 1 then
    -- Left from another row, and past the end of this one: Neovim shows one line of it, if it is not hidden.
    height = math.min(all, 1)
  end
  return {
    win = win,
    buf = vim.api.nvim_win_get_buf(win),
    top = top,
    fill = view.topfill,
    height = height,
    above = all - height,
  }
end

---The screen line of the text of `row`, which is not above the row at the top.
---@param screen rubric.scroll.Screen
---@param row integer
---@return integer
local function line_of(screen, row)
  if row == screen.top then
    return screen.fill
  end
  local range = { start_row = screen.top, start_vcol = 0, end_row = row, end_vcol = 0 }
  return screen.fill - screen.above + vim.api.nvim_win_text_height(screen.win, range).all
end

---The screen lines the text of `row` takes.
---@param screen rubric.scroll.Screen
---@param row integer
---@return integer
local function height_of(screen, row)
  if row == screen.top then
    return screen.height
  end
  local height = vim.api.nvim_win_text_height(screen.win, { start_row = row, start_vcol = 0, end_row = row })
  return height.all - height.fill
end

---The virtual lines that other marks on `row` put before and after those of `mark`, on the same side of
---the row.
---@param buf integer
---@param row integer
---@param mark integer an extmark of rubric's namespace
---@param above boolean its lines are above the row
---@return integer before
---@return integer after
local function lines_around(buf, row, mark, above)
  local ns = require("rubric.render").ns
  local before, after, passed = 0, 0, false
  -- In the order Neovim shows their lines in.
  for _, other in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, { row, 0 }, { row, -1 }, { details = true })) do
    local details = other[4] --[[@as vim.api.keyset.extmark_details]]
    if other[1] == mark and details.ns_id == ns then
      passed = true
    elseif details.virt_lines and (details.virt_lines_above or false) == above then
      if passed then
        after = after + #details.virt_lines
      else
        before = before + #details.virt_lines
      end
    end
  end
  return before, after
end

---The screen line of the first of the virtual lines `spot` is among, or nil when they are above the top.
---@param screen rubric.scroll.Screen
---@param spot rubric.scroll.Spot
---@return integer|nil
local function start_of(screen, spot)
  local row = vim.api.nvim_buf_get_extmark_by_id(screen.buf, require("rubric.render").ns, spot.mark, {})[1]
  if not row or spot.above and row < screen.top then
    return nil
  end
  local before, after = lines_around(screen.buf, row, spot.mark, spot.above)
  if spot.above then
    return line_of(screen, row) - after - spot.count
  elseif row < screen.top then
    -- The rows after it are hidden, and the window starts at one of them: with the last of these lines.
    return screen.fill - after - spot.count
  end
  return line_of(screen, row) + height_of(screen, row) + before
end

---Whether a line of a block shows in `win`.
---@param win integer
---@param drawn rubric.scroll.Drawn
---@return boolean
local function in_sight(win, drawn)
  local screen, height = screen_of(win), vim.fn.getwininfo(win)[1].height
  for _, spot in ipairs(drawn.spots) do
    local start = start_of(screen, spot)
    if start and start + spot.to > 0 and start + spot.from <= height then
      return true
    end
  end
  return false
end

---The block that is cut and has a line, or a row that shows its text, on a screen line of `win`.
---@param win integer
---@param line integer 0-based from the top of the text
---@return rubric.scroll.Drawn|nil
---@return boolean bar the line is its scroll bar
function M.block_at(win, line)
  local screen = screen_of(win)
  for _, drawn in ipairs(kept[screen.buf] and kept[screen.buf].drawn or {}) do
    local first = rows_of(screen.buf, drawn.anchor)
    for _, own in ipairs(first and drawn.own or {}) do
      local row = first + own.delta
      if row >= screen.top then
        local start = line_of(screen, row)
        if line >= start and line < start + height_of(screen, row) then
          return drawn, own.bar
        end
      end
    end
    for index, spot in ipairs(drawn.spots) do
      local start = start_of(screen, spot)
      if start and line < start + spot.from - 1 and index == 1 and #drawn.own == 0 then
        -- The blocks after it are further down.
        return nil, false
      end
      if start and line >= start + spot.from - 1 and line < start + spot.to then
        local last_own = drawn.own[#drawn.own]
        local bar = index == #drawn.spots and line == start + spot.to - 1 and not (last_own and last_own.bar)
        return drawn, bar
      end
    end
  end
  return nil, false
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
      if (not distance or away < distance) and in_sight(win, drawn) then
        nearest, distance = drawn, away
      end
    end
  end
  return nearest
end

---Scroll a block of `buf` to `offset`, or to the end it is past. Nothing happens when the block is no
---longer drawn cut.
---@param buf integer
---@param anchor integer the block's
---@param offset integer
function M.scroll_to(buf, anchor, offset)
  for _, drawn in ipairs(kept[buf] and kept[buf].drawn or {}) do
    if drawn.anchor == anchor then
      offset = math.min(math.max(offset, 0), drawn.furthest)
      if offset ~= drawn.offset then
        kept[buf].offsets[anchor] = offset
        -- Also for a move that comes before the draw, which may have to wait for a parse.
        drawn.offset = offset
        require("rubric.attach").redraw(buf)
      end
      return
    end
  end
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
  M.scroll_to(vim.api.nvim_win_get_buf(win), drawn.anchor, drawn.offset + direction * steps * M.STEP)
  return true
end

---Move a block by [count] steps, or do what the key does without rubric when there is none to move:
---the keys of the helpers `scroll_left` and `scroll_right`. A window that does not wrap its lines
---scrolls itself, also while another window shows the buffer with blocks that are cut.
---@param direction 1|-1 1: to the right
function M.press(direction)
  if not (vim.wo.wrap and M.move(direction, vim.v.count1)) then
    require("rubric.keymaps").fallback(direction == 1 and "scroll_right" or "scroll_left")
  end
end

return M
