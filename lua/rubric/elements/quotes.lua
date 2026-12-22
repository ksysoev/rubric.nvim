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

---Draw a bar in place of each `>` of a prefix node.
---@param ctx rubric.render.Context
---@param callouts rubric.elements.quotes.Callouts
---@param node TSNode a block_quote_marker or block_continuation
local function render_bars(ctx, callouts, node)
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
  -- A continuation holds one `>` per quote it continues, outermost first. It has fewer than
  -- there are quotes around it on a lazy line and where an inner quote ends.
  local index, from = 0, 1
  while true do
    local pos = text:find(">", from, true)
    if not pos then
      break
    end
    index, from = index + 1, pos + 1
    local quote = quotes[index]
    if not quote then
      break
    end
    local callout = callout_of(ctx, callouts, quote)
    local col = start_col + pos - 1
    local virt_text = { { config.glyph, callout and callout.config.highlight or config.highlight } }
    if config.repeat_linebreak then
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
