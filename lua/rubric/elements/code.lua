---@brief Code blocks. A fenced block (``` or ~~~) shows on a background band, with its fences
--- hidden and its language as a label on the opening line. An indented block gets the band.
--- The colors of the code are not rubric's: they come from Neovim's tree-sitter highlighting,
--- which injects the block's language (lua/rubric/languages.lua maps the names people write to
--- parsers). The cursor line shows its original text, and keeps the band. A `mermaid` block is
--- offered to lua/rubric/elements/mermaid.lua first, which draws it as a diagram when it can.

local M = {}

local QUERY = "(fenced_code_block) @fenced (indented_code_block) @indented"

-- Below tree-sitter highlighting (100): the band gives the background, and never takes the
-- foreground from the code's own colors.
local PRIORITY = 90

---@type vim.treesitter.Query|nil
local query

local function get_query()
  if not query then
    query = vim.treesitter.query.parse("markdown", QUERY)
  end
  return query
end

---A fence: the row and the column its marks start at.
---@class rubric.elements.code.Fence
---@field row integer
---@field col integer

---@class rubric.elements.code.Block
---@field first integer first row
---@field last integer last row, inclusive
---@field col integer column the block starts at on its first row
---@field prefixes table<integer, integer> on a later row: the column after the row's list indentation and quote marks
---@field indented? boolean an indented block: its rows start at `col`, before their indentation
---@field open? rubric.elements.code.Fence
---@field close? rubric.elements.code.Fence
---@field language? string the language after the opening fence, as written

---Note the prefix of each row of `node` that has one. The rows of a block nested in a list or a
---quote start with a block_continuation, which holds the indentation and the `>` marks.
---@param node TSNode
---@param prefixes table<integer, integer>
local function read_prefixes(node, prefixes)
  for child in node:iter_children() do
    if child:type() == "block_continuation" then
      local row, _, _, end_col = child:range()
      prefixes[row] = end_col
    end
  end
end

---The last row of `node`. A block node ends where the next block starts: at column 0 of the
---next row, or after that row's prefix in a list or a quote.
---@param ctx rubric.render.Context
---@param node TSNode
---@param prefixes table<integer, integer>
---@return integer
local function last_row(ctx, node, prefixes)
  local _, _, end_row, end_col = node:range()
  if end_col == 0 or (prefixes[end_row] and prefixes[end_row] >= end_col) then
    end_row = end_row - 1
  end
  -- An unclosed fence runs to the end of the buffer, and the node past its last line.
  return math.min(end_row, vim.api.nvim_buf_line_count(ctx.buf) - 1)
end

---@param ctx rubric.render.Context
---@param node TSNode a fenced_code_block
---@return rubric.elements.code.Block
local function read_fenced(ctx, node)
  local first, col = node:range()
  ---@type rubric.elements.code.Block
  local block = { first = first, last = first, col = col, prefixes = {} }
  read_prefixes(node, block.prefixes)
  for child in node:iter_children() do
    local kind = child:type()
    local row, start_col = child:range()
    if kind == "fenced_code_block_delimiter" then
      if not block.open then
        block.open = { row = row, col = start_col }
      else
        block.close = { row = row, col = start_col }
      end
    elseif kind == "info_string" then
      for part in child:iter_children() do
        if part:type() == "language" then
          block.language = vim.treesitter.get_node_text(part, ctx.buf)
        end
      end
    elseif kind == "code_fence_content" then
      read_prefixes(child, block.prefixes)
    end
  end
  block.last = block.close and block.close.row or last_row(ctx, node, block.prefixes)
  return block
end

---@param ctx rubric.render.Context
---@param node TSNode an indented_code_block
---@return rubric.elements.code.Block
local function read_indented(ctx, node)
  local first, col = node:range()
  ---@type rubric.elements.code.Block
  local block = { first = first, last = first, col = col, prefixes = {}, indented = true }
  read_prefixes(node, block.prefixes)
  block.last = last_row(ctx, node, block.prefixes)
  -- The node holds the blank lines after the code: they are not part of the block.
  while block.last > first and ctx:line(block.last):sub(col + 1):match("^%s*$") do
    block.last = block.last - 1
  end
  return block
end

---The column the band starts at on `row`: after the list indentation and the quote marks, so
---the quote bars stay outside the band.
---@param block rubric.elements.code.Block
---@param row integer
---@param line string the text of `row`
---@return integer
local function band_col(block, row, line)
  local col = block.col
  -- The prefix of an indented block's row holds the code's own indentation too.
  if row ~= block.first and not block.indented and block.prefixes[row] then
    col = block.prefixes[row]
  end
  return math.min(col, #line)
end

---The fence of `block` on `row`, if it has one there.
---@param block rubric.elements.code.Block
---@param row integer
---@return rubric.elements.code.Fence|nil
local function fence_on(block, row)
  if block.open and block.open.row == row then
    return block.open
  end
  if block.close and block.close.row == row then
    return block.close
  end
  return nil
end

---How a block is shown.
---@class rubric.elements.code.View
---@field label? string shown in place of the opening fence
---@field label_highlight string highlight group of the label, over the band's
---@field raw? boolean the fences are shown as they are written, on every row

---The label of `block`: its language as written, when the language has a parser.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@return string|nil
local function label_of(ctx, block)
  if not ctx.config.code.label or not block.language then
    return nil
  end
  if not require("rubric.languages").resolve(block.language) then
    return nil
  end
  return block.language
end

---The screen column the band of `block` ends at with `width = "block"`: the end of its longest
---row as it is drawn, a fence row being its prefix and the label.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param view rubric.elements.code.View
---@return integer
local function block_width(ctx, block, view)
  local width = 0
  local lines = vim.api.nvim_buf_get_lines(ctx.buf, block.first, block.last + 1, false)
  for index, line in ipairs(lines) do
    local row = block.first + index - 1
    local fence = not view.raw and fence_on(block, row) or nil
    local columns
    if fence then
      columns = vim.fn.strdisplaywidth(line:sub(1, fence.col))
      if fence == block.open and view.label then
        columns = columns + vim.fn.strdisplaywidth(view.label)
      end
    else
      columns = vim.fn.strdisplaywidth(line)
    end
    width = math.max(width, columns)
  end
  local limit = require("rubric.util").wrap_width(ctx.buf)
  return limit and math.min(width, limit) or width
end

---Draw one row of `block`.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param row integer
---@param left integer screen column the band starts at
---@param right integer|nil screen column the band ends at; nil: the window's right edge
---@param view rubric.elements.code.View
local function render_row(ctx, block, row, left, right, view)
  local config = ctx.config.code
  local line = ctx:line(row)
  local col = band_col(block, row, line)
  local fence = not view.raw and row ~= ctx.reveal and fence_on(block, row) or nil
  local shown_label = fence and fence == block.open and view.label or nil

  if right == nil then
    -- A highlight that runs over the end of the line is drawn to the window's edge, in every
    -- window, whatever its width, and takes no room: nothing wraps or moves the cursor.
    ctx:decorate(
      row,
      col,
      { end_row = row + 1, end_col = 0, hl_group = config.highlight, hl_eol = true, priority = PRIORITY }
    )
  elseif col < #line then
    ctx:decorate(row, col, { end_col = #line, hl_group = config.highlight, priority = PRIORITY })
  end

  -- What the row shows, in screen columns: its text, or the prefix and the label of a fence.
  local columns
  if fence then
    columns = vim.fn.strdisplaywidth(line:sub(1, fence.col))
      + (shown_label and vim.fn.strdisplaywidth(shown_label) or 0)
  else
    columns = vim.fn.strdisplaywidth(line)
  end
  ---@type [string, string?][]
  local padding = {}
  if columns < left then
    -- A blank line of a block in a list is shorter than the block's indentation: the band still
    -- starts at the block's left edge.
    padding[#padding + 1] = { (" "):rep(left - columns) }
    columns = left
  end
  if right and columns < right then
    local count = right - columns
    local limit = fence and require("rubric.util").wrap_width(ctx.buf)
    if limit then
      -- Neovim wraps a line by all of its text, the hidden fence and info string included: padding
      -- that takes the row past the window's width would give it a second, empty screen line.
      local label_columns = shown_label and vim.fn.strdisplaywidth(shown_label) or 0
      count = math.min(count, limit - vim.fn.strdisplaywidth(line) - label_columns)
    end
    if count > 0 then
      padding[#padding + 1] = { (" "):rep(count), config.highlight }
    end
  end
  if #padding > 0 then
    -- After the text, and it stays there when text is typed at the end of the revealed row.
    ctx:decorate(row, #line, { virt_text = padding, virt_text_pos = "inline" })
  end

  if fence then
    -- The fence and all that follows it: the info string, or spaces.
    if fence.col < #line then
      ctx:mark(row, fence.col, { end_col = #line, conceal = "" })
    end
    if shown_label then
      ctx:mark(row, fence.col, {
        virt_text = { { shown_label, { config.highlight, view.label_highlight } } },
        virt_text_pos = "inline",
        right_gravity = false,
      })
    end
  end
end

---How `block` is shown as a code block, or nil when it is not: a Mermaid block drawn as a
---diagram, or any block when code blocks are not rendered. A Mermaid block the cursor is in
---shows all of its source; one that cannot be drawn has the reason as its label, whatever
---`code.label` says.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@return rubric.elements.code.View|nil
local function view_of(ctx, block)
  ---@type rubric.elements.code.View
  local view = { label = label_of(ctx, block), label_highlight = ctx.config.code.label_highlight }
  if ctx.config.mermaid.enabled and block.open and (block.language or ""):lower() == "mermaid" then
    local shown, hint = require("rubric.elements.mermaid").draw(ctx, block)
    if shown == "drawn" then
      return nil
    elseif shown == "revealed" then
      view = { raw = true, label_highlight = view.label_highlight }
    elseif hint then
      view = { label = hint, label_highlight = ctx.config.mermaid.hint_highlight }
    end
  end
  return ctx.config.code.enabled and view or nil
end

---Draw the code blocks between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
local function draw(ctx)
  local config = ctx.config.code
  for id, node in get_query():iter_captures(ctx.root, ctx.buf, ctx.first, ctx.last) do
    local block
    if get_query().captures[id] == "fenced" then
      block = read_fenced(ctx, node)
    else
      block = read_indented(ctx, node)
    end
    local view = view_of(ctx, block)
    if view then
      local left = vim.fn.strdisplaywidth(ctx:line(block.first):sub(1, block.col))
      local right = config.width == "block" and block_width(ctx, block, view) or nil
      for row = math.max(block.first, ctx.first), math.min(block.last, ctx.last - 1) do
        render_row(ctx, block, row, left, right, view)
      end
    end
  end
end

---Draw the code blocks between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
function M.render(ctx)
  -- A Mermaid block is a diagram also when code blocks are not rendered.
  if not ctx.config.code.enabled and not ctx.config.mermaid.enabled then
    return
  end
  if vim.api.nvim_get_current_buf() == ctx.buf then
    draw(ctx)
  else
    -- The widths are measured with strdisplaywidth(), which takes 'tabstop' from the current
    -- buffer: a buffer drawn while another one is current is measured as itself.
    vim.api.nvim_buf_call(ctx.buf, function()
      draw(ctx)
    end)
  end
end

return M
