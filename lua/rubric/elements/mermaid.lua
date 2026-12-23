---@brief Mermaid diagrams. A `mermaid` fenced block whose diagram rubric can draw
--- (lua/rubric/mermaid/) shows as that drawing in place of its source. The drawing is virtual
--- text: its first row stands on the line of the opening fence, the others are virtual lines
--- below it, and the other lines of the block are hidden, so the buffer's text is untouched. With
--- the cursor in the block, the whole block shows its source. A block that cannot be drawn, or
--- whose drawing is wider than a window that wraps its lines, stays a code block. This is not an
--- element of its own in lua/rubric/render.lua: the code element owns fenced blocks and asks here
--- first. See |rubric-mermaid|.

local M = {}

---What a Mermaid block shows: its diagram, all of its source (the cursor is in it), or a code
---block.
---@alias rubric.elements.mermaid.Shown "drawn"|"revealed"|"fallback"

---The source of the diagram in `block`: its lines without the fences, each without the list
---indentation and quote marks before it.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block a fenced block
---@return string
local function source(ctx, block)
  local first = block.open.row + 1
  local last = block.close and block.close.row - 1 or block.last
  local lines = vim.api.nvim_buf_get_lines(ctx.buf, first, last + 1, false)
  for index, line in ipairs(lines) do
    local prefix = block.prefixes[first + index - 1]
    if prefix then
      lines[index] = line:sub(math.min(prefix, #line) + 1)
    end
  end
  return table.concat(lines, "\n")
end

---A row of the diagram as virtual text, each run in the highlight group of its kind.
---@param ctx rubric.render.Context
---@param chunks rubric.mermaid.canvas.Chunk[]
---@param left integer screen columns of blank before the row
---@return [string, string?][]
local function virtual_row(ctx, chunks, left)
  local config = ctx.config.mermaid
  ---@type table<rubric.mermaid.canvas.Kind, string>
  local groups = { node = config.node_highlight, text = config.text_highlight, edge = config.edge_highlight }
  ---@type [string, string?][]
  local row = {}
  if left > 0 then
    row[1] = { (" "):rep(left) }
  end
  for _, chunk in ipairs(chunks) do
    row[#row + 1] = { chunk[1], chunk[2] and groups[chunk[2]] or nil }
  end
  if #row == 0 then
    row[1] = { "" }
  end
  return row
end

---Place the marks that show `diagram` in place of `block`.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param diagram rubric.mermaid.Diagram
---@param left integer the screen column the block starts at
local function place(ctx, block, diagram, left)
  local open = block.open --[[@as rubric.elements.code.Fence]]
  local line = ctx:line(open.row)
  if open.col < #line then
    ctx:place(open.row, open.col, { end_col = #line, conceal = "" })
  end
  -- Inline, not an overlay: it scrolls sideways with the window when lines do not wrap.
  ctx:place(open.row, open.col, {
    virt_text = virtual_row(ctx, diagram.chunks[1] or {}, 0),
    virt_text_pos = "inline",
    right_gravity = false,
  })
  ---@type [string, string?][][]
  local below = {}
  for index = 2, #diagram.chunks do
    below[#below + 1] = virtual_row(ctx, diagram.chunks[index], left)
  end
  if #below > 0 then
    ctx:place(open.row, 0, { virt_lines = below, virt_lines_overflow = "scroll" })
  end
  -- Virtual lines are not drawn below a hidden line: the fence's line stays, the others go.
  for row = open.row + 1, block.last do
    ctx:place(row, 0, { conceal_lines = "" })
  end
end

---Decide what the Mermaid block `block` shows, and draw its diagram when that is it.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block a fenced block
---@return rubric.elements.mermaid.Shown shown
---@return string|nil hint for "fallback": why there is no diagram, when that is worth telling
function M.draw(ctx, block)
  if ctx.reveal and ctx.reveal >= block.first and ctx.reveal <= block.last then
    return "revealed"
  end
  local diagram, err = require("rubric.mermaid").render(source(ctx, block))
  if not diagram then
    return "fallback", "mermaid: " .. tostring(err)
  end
  local left = vim.fn.strdisplaywidth(ctx:line(block.first):sub(1, block.col))
  local limit = require("rubric.util").wrap_width(ctx.buf)
  if limit and left + diagram.width > limit then
    -- Wrapped, the drawing would be torn apart. Not an error: it is drawn where lines do not wrap.
    return "fallback"
  end
  -- A block that reaches into two contexts is drawn as a whole by the first one.
  if ctx:once("mermaid:" .. block.first) then
    place(ctx, block, diagram, left)
  end
  return "drawn"
end

return M
