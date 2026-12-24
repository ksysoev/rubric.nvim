---@brief Headings. An ATX heading (`#` to `######`) shows its level's glyph in place of its `#`
--- marks, and its line takes the level's highlight. A setext heading (text underlined with `===`
--- or `---`) is highlighted as a level 1 or 2 heading; its text stays as written.

local M = {}

local QUERY = "(atx_heading) @heading (setext_heading) @heading"

---@type vim.treesitter.Query|nil
local query

local function get_query()
  if not query then
    query = vim.treesitter.query.parse("markdown", QUERY)
  end
  return query
end

local SETEXT_LEVELS = { setext_h1_underline = 1, setext_h2_underline = 2 }

---The level of an ATX heading from its marker child, and that child.
---@param node TSNode
---@return integer|nil level
---@return TSNode|nil marker
local function atx_level(node)
  for child in node:iter_children() do
    local level = child:type():match("^atx_h(%d)_marker$")
    if level then
      return tonumber(level), child
    end
  end
  return nil, nil
end

---The level of a setext heading from its underline child, and that child.
---@param node TSNode
---@return integer|nil level
---@return TSNode|nil underline
local function setext_level(node)
  for child in node:iter_children() do
    local level = SETEXT_LEVELS[child:type()]
    if level then
      return level, child
    end
  end
  return nil, nil
end

---@param ctx rubric.render.Context
---@param level integer
---@return rubric.config.Heading
local function level_config(ctx, level)
  return ctx.config.headings["h" .. level]
end

---@param ctx rubric.render.Context
---@param node TSNode
local function render_atx(ctx, node)
  local level, marker = atx_level(node)
  if not level or not marker then
    return
  end
  local opts = level_config(ctx, level)
  local row, start_col, _, end_col = marker:range()
  local line = ctx:line(row)
  -- Hide the space after the marks too: the glyph brings its own.
  if line:sub(end_col + 1, end_col + 1):match("[ \t]") then
    end_col = end_col + 1
  end
  ctx:mark(row, start_col, { end_col = end_col, conceal = "" })
  ctx:mark(row, start_col, {
    virt_text = { { opts.glyph, opts.highlight } },
    virt_text_pos = "inline",
    right_gravity = false,
  })
  ctx:mark(row, start_col, { end_col = #line, hl_group = opts.highlight })
end

---@param ctx rubric.render.Context
---@param node TSNode
local function render_setext(ctx, node)
  local level, underline = setext_level(node)
  if not level or not underline then
    return
  end
  local hl = level_config(ctx, level).highlight
  -- Up to the underline: the heading node itself ends in the row after it, past the quote marks or
  -- the indentation of the container.
  for row = node:start(), (underline:start()) do
    ctx:mark(row, 0, { end_col = #ctx:line(row), hl_group = hl })
  end
end

---Draw the headings between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
function M.render(ctx)
  for _, node in get_query():iter_captures(ctx.root, ctx.buf, ctx.first, ctx.last) do
    if node:type() == "atx_heading" then
      render_atx(ctx, node)
    else
      render_setext(ctx, node)
    end
  end
end

return M
