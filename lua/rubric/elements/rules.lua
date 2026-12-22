---@brief Horizontal rules. A thematic break (`---`, `***`, `___`) shows a line across the
--- window in place of its marks.

local M = {}

local QUERY = "(thematic_break) @rule"

---@type vim.treesitter.Query|nil
local query

local function get_query()
  if not query then
    query = vim.treesitter.query.parse("markdown", QUERY)
  end
  return query
end

---The number of screen columns a rule must cover to reach the right edge of every window that
---shows `buf`. Extmarks belong to the buffer, so one line serves all its windows: it is as long
---as the widest needs, and Neovim cuts it at the edge of the narrower ones. A window scrolled
---sideways ('nowrap') needs the columns left of its first one too.
---@param buf integer
---@return integer
local function columns(buf)
  local width = 0
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local info = vim.fn.getwininfo(win)[1]
    if info then
      width = math.max(width, info.width + (info.leftcol or 0))
    end
  end
  return width
end

---Draw the horizontal rules between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
function M.render(ctx)
  local config = ctx.config.rules
  if not config.enabled then
    return
  end
  ---@type string|nil
  local line
  for _, node in get_query():iter_captures(ctx.root, ctx.buf, ctx.first, ctx.last) do
    if not line then
      -- A glyph of two cells needs half as many; one of no width (a combining mark) counts as one.
      local glyph_width = math.max(1, vim.fn.strdisplaywidth(config.glyph))
      line = config.glyph:rep(math.ceil(columns(ctx.buf) / glyph_width))
    end
    local row, col = node:range()
    -- Drawn over the marks rather than concealing them: an overlay is not wrapped, so the
    -- line may be longer than the window.
    ctx:mark(row, col, { virt_text = { { line, config.highlight } }, virt_text_pos = "overlay" })
  end
end

return M
