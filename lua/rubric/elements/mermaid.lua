---@brief Mermaid diagrams. A `mermaid` fenced block whose diagram rubric can draw
--- (lua/rubric/mermaid.lua) shows as that drawing in place of its source. The drawing is virtual
--- text: each of its rows stands on a line of the block, whose text is hidden; the rows of a
--- drawing taller than its block are virtual lines below the block's last line, and the lines a
--- shorter one leaves over (the longest ones) are hidden. So the buffer's text is untouched. With the cursor in the
--- block, the whole block shows its source. A drawing that does not fit a window that wraps its lines
--- goes to the scroll view (lua/rubric/scroll.lua), which cuts it to the window when it is wider;
--- with that off, and when it cannot be drawn, the block stays a code block. This is not an element
--- of its own in lua/rubric/render.lua: the code element owns fenced blocks and asks here first. See
--- |rubric-mermaid|.

local M = {}

---The screen columns a chart, or another diagram of a type that fills a width, takes at most.
local MAX_WIDTH = 80

---What a Mermaid block shows: its diagram, all of its source (the cursor is in it), or a code
---block.
---@alias rubric.elements.mermaid.Shown "drawn"|"revealed"|"fallback"

---What became of a block whose diagram was asked for.
---@class rubric.elements.mermaid.Outcome
---@field shown rubric.elements.mermaid.Shown
---@field hint? string for "fallback": why there is no diagram, when that is worth telling

---The source of the diagram in `block`: its lines without the fences, each without the list
---indentation and quote marks before it. A NUL byte is written `^@`, as Neovim shows it in the
---buffer: neither Vim's string functions nor virtual text take one.
---@param buf integer
---@param block rubric.elements.code.Block a fenced block
---@return string
function M.source(buf, block)
  local first = block.open.row + 1
  local last = block.close and block.close.row - 1 or block.last
  local lines = vim.api.nvim_buf_get_lines(buf, first, last + 1, false)
  for index, line in ipairs(lines) do
    local prefix = block.prefixes[first + index - 1]
    if prefix then
      lines[index] = line:sub(math.min(prefix, #line) + 1)
    end
  end
  return (table.concat(lines, "\n"):gsub("%z", "^@"))
end

---The highlight group of each kind of text in a diagram.
---@param config rubric.config.Mermaid
---@return table<mermaid_text.canvas.Kind, string>
function M.groups(config)
  return { node = config.node_highlight, text = config.text_highlight, edge = config.edge_highlight }
end

---A row of the diagram as virtual text, each run in the highlight group of its kind.
---@param ctx rubric.render.Context
---@param chunks mermaid_text.canvas.Chunk[]
---@param before [string, string?][] virtual text before the row
---@return [string, string?][]
local function virtual_row(ctx, chunks, before)
  local groups = M.groups(ctx.config.mermaid)
  ---@type [string, string?][]
  local row = vim.list_slice(before)
  for _, chunk in ipairs(chunks) do
    row[#row + 1] = { chunk[1], chunk[2] and groups[chunk[2]] or nil }
  end
  if #row == 0 then
    row[1] = { "" }
  end
  return row
end

---A line of the block that shows a row of the diagram in place of its text.
---@class rubric.elements.mermaid.Slot
---@field row integer
---@field col integer the column the row of the diagram starts at: after the list indentation and quote marks
---@field pad integer screen columns of blank between that column and the diagram
---@field width integer screen columns Neovim lays the line out in: its text (the hidden part too), the inline virtual text of other elements and the diagram's row

---The rows of `block` that show a row of a diagram of `height` rows each, in order: all of them
---when the diagram is not shorter than the block, else its shortest lines. Neovim wraps a line
---by all of its text, the hidden source included, so the less text a row of the diagram shares
---its line with, the narrower the window it fits in. The block's first line is always one of
---them when something other than blanks and quote marks stands before the block on it: the
---marker of the list item the block opens must not be hidden with the line.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param height integer at least 1
---@return integer[]
local function drawn_rows(ctx, block, height)
  ---@type integer[]
  local rows = {}
  ---@type table<integer, integer>
  local widths = {}
  local lines = vim.api.nvim_buf_get_lines(ctx.buf, block.first, block.last + 1, false)
  for index, line in ipairs(lines) do
    rows[index] = block.first + index - 1
    widths[rows[index]] = require("rubric.util").display_width(line)
  end
  if height < #rows then
    if (lines[1] or ""):sub(1, block.col):find("[^%s>]") then
      -- Before every other line, whatever its length.
      widths[block.first] = -1
    end
    table.sort(rows, function(a, b)
      if widths[a] ~= widths[b] then
        return widths[a] < widths[b]
      end
      return a < b
    end)
    rows = vim.list_slice(rows, 1, height)
    table.sort(rows)
  end
  return rows
end

---The screen columns of the inline virtual text that the elements drawn before (the bars of a
---quote, the glyphs of a list) have put on `row`. Neovim lays a line out with it and with all
---of the line's text, the text those elements hid included.
---@param ctx rubric.render.Context
---@param row integer
---@return integer
local function inline_width(ctx, row)
  local width = 0
  local ns = require("rubric.render").ns
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(ctx.buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
    local details = mark[4]
    if details and details.virt_text and details.virt_text_pos == "inline" then
      for _, chunk in ipairs(details.virt_text) do
        width = width + vim.api.nvim_strwidth(chunk[1])
      end
    end
  end
  return width
end

---The line `row` of `block` as one that shows a row of a diagram, which starts at the screen column
---`left`. Its `width` is without the diagram's row.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param row integer
---@param left integer
---@return rubric.elements.mermaid.Slot
local function slot_at(ctx, block, row, left)
  local display_width = require("rubric.util").display_width
  local line = ctx:line(row)
  local col = math.min(row ~= block.first and block.prefixes[row] or block.col, #line)
  -- A line shorter than the block's indentation (a blank one in a list item) is filled up.
  local pad = math.max(left - display_width(line:sub(1, col)), 0)
  return { row = row, col = col, pad = pad, width = display_width(line) + inline_width(ctx, row) + pad }
end

---The lines of `block` that show a row of `diagram` each, in the order of the diagram's rows.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param diagram mermaid_text.Diagram
---@param left integer the screen column the block starts at
---@return rubric.elements.mermaid.Slot[]
local function slots_of(ctx, block, diagram, left)
  ---@type rubric.elements.mermaid.Slot[]
  local slots = {}
  for index, row in ipairs(drawn_rows(ctx, block, diagram.height)) do
    local slot = slot_at(ctx, block, row, left)
    slot.width = slot.width + vim.api.nvim_strwidth(diagram.lines[index])
    slots[index] = slot
  end
  return slots
end

---The width to ask for a diagram of a type that fills one: MAX_WIDTH, or what a window that wraps its
---lines at `limit` leaves beside the longest line of `block`, as Neovim wraps a line of the drawing
---by the hidden source too. Which lines a drawing shorter than the block stands on is not known
---before it is drawn, so all of them count.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param left integer the screen column the block starts at
---@param limit integer|nil nil where lines do not wrap
---@return integer
local function room(ctx, block, left, limit)
  if not limit then
    return MAX_WIDTH
  end
  local widest = 0
  for row = block.first, block.last do
    widest = math.max(widest, slot_at(ctx, block, row, left).width)
  end
  return math.max(math.min(limit - widest, MAX_WIDTH), 1)
end

---Whether the diagram can be drawn in a window that wraps its lines at `limit` screen columns
---without a row of it being wrapped.
---@param diagram mermaid_text.Diagram
---@param slots rubric.elements.mermaid.Slot[]
---@param left integer the screen column the diagram starts at, after the quote bars as drawn
---@param limit integer
---@return boolean
local function fits(diagram, slots, left, limit)
  if left + diagram.width > limit then
    return false
  end
  -- Neovim wraps a line by all of its text, the hidden source included: a line that is too long
  -- with it would take a second, empty screen line in the middle of the drawing.
  for _, slot in ipairs(slots) do
    if slot.width > limit then
      return false
    end
  end
  return true
end

---Place the marks that show `diagram` in place of `block`.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param diagram mermaid_text.Diagram
---@param slots rubric.elements.mermaid.Slot[]
---@param before [string, string?][] virtual text before the rows below the block: its indentation and quote bars
local function place(ctx, block, diagram, slots, before)
  ---@type table<integer, boolean>
  local drawn = {}
  for index, slot in ipairs(slots) do
    drawn[slot.row] = true
    local length = #ctx:line(slot.row)
    if slot.col < length then
      ctx:place(slot.row, slot.col, { end_col = length, conceal = "" })
    end
    -- Inline, not an overlay: it scrolls sideways with the window when lines do not wrap.
    ctx:place(slot.row, slot.col, {
      virt_text = virtual_row(ctx, diagram.chunks[index], slot.pad > 0 and { { (" "):rep(slot.pad) } } or {}),
      virt_text_pos = "inline",
      right_gravity = false,
    })
  end
  -- Neovim miscounts the screen lines of virtual lines that are followed by hidden lines, and
  -- scrolls wrongly then. So the rows of a diagram taller than its block hang below the block's
  -- last line, and the lines a shorter diagram leaves over are hidden with nothing hung on them.
  if diagram.height > #slots then
    ---@type [string, string?][][]
    local below = {}
    for index = #slots + 1, diagram.height do
      below[#below + 1] = virtual_row(ctx, diagram.chunks[index], before)
    end
    ctx:place(block.last, 0, { virt_lines = below, virt_lines_overflow = "scroll" })
  end
  for row = block.first, block.last do
    if not drawn[row] then
      ctx:place(row, 0, { conceal_lines = "" })
    end
  end
end

---What stands before the lines of `block` in the scroll view: before the first one, and before the
---others.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@return rubric.cut.Chunk[] first
---@return rubric.cut.Chunk[] rest
---@return integer width screen columns of each
local function chunks_before(ctx, block)
  if block.col == 0 then
    return {}, {}, 0
  end
  local by_row, rest, width = require("rubric.elements.prefix").chunks(ctx, { { row = block.first, col = block.col } })
  return by_row[block.first], rest, width
end

---The lines of a diagram for the scroll view, and what they were made from.
---@class rubric.elements.mermaid.Lines
---@field first rubric.cut.Chunk[]
---@field rest rubric.cut.Chunk[]
---@field config rubric.Config
---@field lines rubric.scroll.Line[]

---As last made. The scroll view cuts lines again only when they are another table.
---@type table<mermaid_text.Diagram, rubric.elements.mermaid.Lines>
local last_lines = setmetatable({}, { __mode = "k" })

---The lines of `diagram` for the scroll view.
---@param ctx rubric.render.Context
---@param diagram mermaid_text.Diagram
---@param first rubric.cut.Chunk[] what stands before the first line
---@param rest rubric.cut.Chunk[] and before the others
---@return rubric.scroll.Line[]
local function lines_of(ctx, diagram, first, rest)
  local last = last_lines[diagram]
  if last and last.config == ctx.config and vim.deep_equal(last.first, first) and vim.deep_equal(last.rest, rest) then
    return last.lines
  end
  ---@type rubric.scroll.Line[]
  local lines = {}
  for index, chunks in ipairs(diagram.chunks) do
    lines[index] = { before = index == 1 and first or rest, chunks = virtual_row(ctx, chunks, {}) }
  end
  last_lines[diagram] = { first = first, rest = rest, config = ctx.config, lines = lines }
  return lines
end

---Give the diagram of a block that does not fit a window that wraps its lines at `limit` beside its
---source to the scroll view. A chart the source leaves too little room for is drawn as wide as the
---window: its source is hidden there.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param source string
---@param diagram mermaid_text.Diagram|nil nil for such a chart
---@param limit integer
---@return boolean shown false when the scroll view is off, cannot show it now or has no room for a useful part of it
local function scroll_block(ctx, block, source, diagram, limit)
  if not ctx.config.scroll.enabled then
    return false
  end
  local first, rest, before_width = chunks_before(ctx, block)
  local width = limit - before_width
  if not diagram and width > 0 then
    diagram = require("rubric.mermaid").render(source, math.min(width, MAX_WIDTH), true)
  end
  if
    not diagram
    or width < math.min(diagram.width, require("rubric.scroll").MIN_WIDTH)
    or not ctx:can_scroll(block.first, block.last)
  then
    return false
  end
  ctx:scroll({
    first = block.first,
    last = block.last,
    lines = lines_of(ctx, diagram, first, rest),
    total = diagram.width,
    width = width,
    whole = true,
    title = source,
  })
  return true
end

---Draw the diagram of `block` as a whole, or find why not.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@return rubric.elements.mermaid.Outcome
local function draw_block(ctx, block)
  local util = require("rubric.util")
  local left = util.display_width(ctx:line(block.first):sub(1, block.col))
  -- Less the cell 'list' shows at the end of a line, where it does.
  local limit = util.wrap_width(ctx.buf)
  local source, width = M.source(ctx.buf, block), room(ctx, block, left, limit)
  local render = require("rubric.mermaid").render
  local diagram = render(source, width, true)
  if not diagram then
    if limit and scroll_block(ctx, block, source, nil, limit) then
      return { shown = "drawn" }
    end
    -- Again, for the reason and the log.
    local _, err = render(source, width)
    return { shown = "fallback", hint = "mermaid: " .. tostring(err) }
  end
  local slots = slots_of(ctx, block, diagram, left)
  -- The block's first line has the `>` of every quote around it, and the diagram starts where the
  -- block does on it.
  local before, before_width = require("rubric.elements.quotes").prefix(ctx, block.first, block.col)
  if limit and not fits(diagram, slots, before_width, limit) then
    -- Wrapped, the drawing would be torn apart. Not an error: it is drawn where lines do not wrap.
    return { shown = scroll_block(ctx, block, source, diagram, limit) and "drawn" or "fallback" }
  end
  place(ctx, block, diagram, slots, before)
  return { shown = "drawn" }
end

---Decide what the Mermaid block `block` shows, and draw its diagram when that is it.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block a fenced block
---@return rubric.elements.mermaid.Shown shown
---@return string|nil hint for "fallback": why there is no diagram, when that is worth telling
function M.draw(ctx, block)
  if ctx.keeps_conceals then
    -- The floating window of an LSP hover is as high as its lines: a diagram, which has another
    -- number of rows than its block, would not fit it. A code block, as for a table left as text.
    return "fallback"
  end
  if ctx.reveal and ctx.reveal >= block.first and ctx.reveal <= block.last then
    require("rubric.scroll").keep(ctx.buf, block.first, block.last, M.source(ctx.buf, block))
    return "revealed"
  end
  -- A block that reaches into two contexts is drawn as a whole by the first one, which decides
  -- for the others too: with the marks it placed on the lines, they would measure otherwise.
  local outcome = ctx:shared("mermaid:" .. block.first, function()
    return draw_block(ctx, block)
  end)
  return outcome.shown, outcome.hint
end

return M
