---@brief Block quotes and callouts. Every `>` of a quote shows a bar, on each of the quote's
--- lines and for each nesting level. A quote whose first line starts with one of GitHub's
--- callout markers (`[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`) is a
--- callout: the marker shows the type's glyph and title, and the quote's bars take its color.

local M = {}

-- A quote's first `>` is a block_quote_marker. On its later rows, and on every row of a block
-- inside it, the `>` marks are in a block_continuation node, which holds the row's whole prefix
-- (`> > ` for a nested quote, `>   ` for a list in a quote, only spaces for a plain list).
local QUERY = "(block_quote_marker) @prefix (block_continuation) @prefix"

---@type vim.treesitter.Query|nil
local query

local function get_query()
  if not query then
    query = vim.treesitter.query.parse("markdown", QUERY)
  end
  return query
end

---A callout found on a quote's first line.
---@class rubric.elements.quotes.Callout
---@field config rubric.config.Callout
---@field row integer row of the marker
---@field start_col integer column of the `[`, 0-based
---@field end_col integer column after the `]`

---The callouts of the quotes seen in one render, by node id (false: a plain quote).
---@alias rubric.elements.quotes.Callouts table<string, rubric.elements.quotes.Callout|false>

---The `>` that opens a quote.
---@param quote TSNode a block_quote
---@return TSNode|nil
local function marker_of(quote)
  for child in quote:iter_children() do
    if child:type() == "block_quote_marker" then
      return child
    end
  end
  return nil
end

---Read the callout marker of a quote. The marker has no node of its own: it is text at the start
---of the quote's first line. An unknown type (`[!X]`) is no callout, and its text stays.
---@param ctx rubric.render.Context
---@param quote TSNode a block_quote
---@return rubric.elements.quotes.Callout|false
local function read_callout(ctx, quote)
  local marker = marker_of(quote)
  if not ctx.config.callouts.enabled or not marker then
    return false
  end
  local row, _, _, marker_end = marker:range()
  local rest = ctx:line(row):sub(marker_end + 1)
  local indent, name, after = rest:match("^(%s*)%[!(%a+)%]()")
  -- `[!NOTE]text` is not a callout: the marker ends the line or a space follows it.
  if not name or not rest:sub(after, after):match("^%s?$") then
    return false
  end
  -- The type is matched in any case, as on GitHub.
  name = name:lower()
  if not vim.tbl_contains(require("rubric.config").CALLOUT_TYPES, name) then
    return false
  end
  -- Indented by four columns or more, the line is code (an indented_code_block), not a marker.
  local col = marker_end + #indent
  local text = quote:named_descendant_for_range(row, col, row, col + 1)
  if not text or text:type() ~= "inline" then
    return false
  end
  return {
    config = ctx.config.callouts[name],
    row = row,
    start_col = col,
    end_col = marker_end + after - 1,
  }
end

---@param ctx rubric.render.Context
---@param callouts rubric.elements.quotes.Callouts
---@param quote TSNode a block_quote
---@return rubric.elements.quotes.Callout|false
local function callout_of(ctx, callouts, quote)
  local id = quote:id()
  if callouts[id] == nil then
    callouts[id] = read_callout(ctx, quote)
  end
  return callouts[id]
end

---Draw a callout's first line: the type's glyph and title in place of the marker. A title the
---line has after the marker is kept, and takes the callout's highlight.
---@param ctx rubric.render.Context
---@param callout rubric.elements.quotes.Callout
local function render_header(ctx, callout)
  local opts = callout.config
  local row, line = callout.row, ctx:line(callout.row)
  local gap = line:sub(callout.end_col + 1):match("^%s*")
  local title_col = callout.end_col + #gap
  local has_title = title_col < #line
  -- With a title of its own, the space before it goes too: the glyph brings its own.
  ctx:mark(row, callout.start_col, { end_col = has_title and title_col or callout.end_col, conceal = "" })
  ctx:mark(row, callout.start_col, {
    virt_text = { { has_title and opts.glyph or (opts.glyph .. opts.title), opts.highlight } },
    virt_text_pos = "inline",
    right_gravity = false,
  })
  if has_title then
    ctx:mark(row, title_col, { end_col = #line, hl_group = opts.highlight })
  end
end

---The quotes around `node`, outermost first.
---@param node TSNode
---@return TSNode[]
local function quotes_around(node)
  local quotes = {}
  local parent = node:parent()
  while parent do
    if parent:type() == "block_quote" then
      table.insert(quotes, 1, parent)
    end
    parent = parent:parent()
  end
  return quotes
end

---A bar to show in place of a `>`.
---@class rubric.elements.quotes.Bar
---@field col integer column of the `>`, 0-based
---@field chunk [string, string] virtual text: the glyph, in the color of its quote or callout

---The bars of a prefix node, one for each `>` in it, outermost quote first.
---@param ctx rubric.render.Context
---@param callouts rubric.elements.quotes.Callouts
---@param node TSNode a block_quote_marker or block_continuation
---@return rubric.elements.quotes.Bar[]
local function bars_of(ctx, callouts, node)
  local config = ctx.config.quotes
  local row, start_col, end_row, end_col = node:range()
  local line = ctx:line(row)
  local text = line:sub(start_col + 1, end_row == row and end_col or #line)
  local quotes = quotes_around(node)
  if node:type() == "block_quote_marker" then
    -- The marker opens the innermost quote around it; the outer ones have their `>` in a
    -- node of their own, before this one.
    quotes = { quotes[#quotes] }
  end
  ---@type rubric.elements.quotes.Bar[]
  local bars = {}
  -- A continuation holds one `>` per quote it continues, outermost first. It has fewer than
  -- there are quotes around it on a lazy line and where an inner quote ends.
  local from = 1
  for _, quote in ipairs(quotes) do
    local pos = text:find(">", from, true)
    if not pos then
      break
    end
    from = pos + 1
    local callout = callout_of(ctx, callouts, quote)
    bars[#bars + 1] = {
      col = start_col + pos - 1,
      chunk = { config.glyph, callout and callout.config.highlight or config.highlight },
    }
  end
  return bars
end

---Draw a bar in place of each `>` of a prefix node.
---@param ctx rubric.render.Context
---@param callouts rubric.elements.quotes.Callouts
---@param node TSNode a block_quote_marker or block_continuation
local function render_bars(ctx, callouts, node)
  local row = node:range()
  for _, bar in ipairs(bars_of(ctx, callouts, node)) do
    local col, virt_text = bar.col, { bar.chunk }
    if ctx.config.quotes.repeat_linebreak then
      -- Only an overlay is repeated on the screen lines a long line wraps to. It is drawn at
      -- a window column, over whatever is there: over the text on those screen lines, unless
      -- 'breakindent' indents them, and in a window scrolled sideways ('nowrap').
      ctx:mark(row, col, { virt_text = virt_text, virt_text_pos = "overlay", virt_text_repeat_linebreak = true })
    else
      -- Inline text in place of the hidden `>` scrolls with the line.
      ctx:mark(row, col, { end_col = col + 1, conceal = "" })
      ctx:mark(row, col, { virt_text = virt_text, virt_text_pos = "inline", right_gravity = false })
    end
  end
end

---The first `col` bytes of `row` as a virtual line shows them: blank, with the bars of the row's
---quotes in the columns the row shows them in. It is read from the tree, so it does not matter
---whether the bars of `row` are drawn yet, or by which context.
---@param ctx rubric.render.Context
---@param row integer
---@param col integer the column after the row's indentation and quote marks
---@return [string, string?][] chunks virtual text; empty for a column of 0
---@return integer width screen columns of `chunks`
function M.prefix(ctx, row, col)
  local config = ctx.config.quotes
  local text = ctx:line(row):sub(1, col)
  ---@type rubric.elements.quotes.Bar[]
  local bars = {}
  if config.enabled then
    ---@type rubric.elements.quotes.Callouts
    local callouts = {}
    for _, node in get_query():iter_captures(ctx.root, ctx.buf, row, row + 1) do
      if node:range() == row then
        vim.list_extend(bars, bars_of(ctx, callouts, node))
      end
    end
  end

  ---@type [string, string?][]
  local chunks = {}
  -- `column` is where the row shows the text after the last bar, `filled` how far `chunks` reach:
  -- further, after a wide glyph that is drawn over the text.
  local column, filled, from = 0, 0, 1
  ---@param to integer the last byte of the text to leave blank
  local function blank(to)
    column = column + require("rubric.util").display_width(text:sub(from, to), column)
    if column > filled then
      chunks[#chunks + 1] = { (" "):rep(column - filled) }
      filled = column
    end
  end
  for _, bar in ipairs(bars) do
    blank(bar.col)
    chunks[#chunks + 1] = bar.chunk
    local glyph_width = vim.api.nvim_strwidth(bar.chunk[1])
    filled = filled + glyph_width
    -- Inline, the glyph moves the rest of the row; an overlay stands on the `>`.
    column = column + (config.repeat_linebreak and 1 or glyph_width)
    from = bar.col + 2
  end
  blank(#text)
  return chunks, filled
end

---Draw the quote bars and the callout headers between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
function M.render(ctx)
  local bars, headers = ctx.config.quotes.enabled, ctx.config.callouts.enabled
  if not bars and not headers then
    return
  end
  ---@type rubric.elements.quotes.Callouts
  local callouts = {}
  for _, node in get_query():iter_captures(ctx.root, ctx.buf, ctx.first, ctx.last) do
    if ctx:in_range((node:range())) then
      if node:type() == "block_quote_marker" then
        local quote = node:parent()
        local callout = quote and callout_of(ctx, callouts, quote)
        if callout then
          render_header(ctx, callout)
        end
      end
      if bars then
        render_bars(ctx, callouts, node)
      end
    end
  end
end

return M
