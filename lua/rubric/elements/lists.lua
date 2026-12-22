---@brief Lists. A bullet (`-`, `*`, `+`) shows the glyph of its nesting level; the number of an
--- ordered item stays as written. A task item (`[ ]`, `[x]`, or a custom state such as `[-]`)
--- shows the state's glyph in place of the brackets, and hides its bullet.

local M = {}

local QUERY = "(list_item) @item"

---@type vim.treesitter.Query|nil
local query

local function get_query()
  if not query then
    query = vim.treesitter.query.parse("markdown", QUERY)
  end
  return query
end

local BULLET_MARKERS = { list_marker_minus = true, list_marker_plus = true, list_marker_star = true }
local ORDERED_MARKERS = { list_marker_dot = true, list_marker_parenthesis = true }
local TASK_STATES = { task_list_marker_unchecked = "unchecked", task_list_marker_checked = "checked" }

-- The group of a custom state that names none.
local CUSTOM_HIGHLIGHT = "RubricCheckboxCustom"

---The parts of a list item the drawing needs.
---@class rubric.elements.lists.Item
---@field marker TSNode the bullet or the number, with the whitespace after it
---@field bullet boolean whether the marker is a bullet rather than a number
---@field task? TSNode the `[ ]` or `[x]` the parser found
---@field paragraph? TSNode the item's first paragraph

---@param node TSNode a list_item
---@return rubric.elements.lists.Item|nil
local function read_item(node)
  local marker, bullet, task, paragraph
  for child in node:iter_children() do
    local kind = child:type()
    if BULLET_MARKERS[kind] or ORDERED_MARKERS[kind] then
      marker, bullet = child, BULLET_MARKERS[kind] == true
    elseif TASK_STATES[kind] then
      task = child
    elseif kind == "paragraph" and not paragraph then
      paragraph = child
    end
  end
  if not marker then
    return nil
  end
  return { marker = marker, bullet = bullet, task = task, paragraph = paragraph }
end

---The nesting level of a list item: the number of lists around it, ordered ones included.
---@param node TSNode a list_item
---@return integer
local function level_of(node)
  local level = 0
  local parent = node:parent()
  while parent do
    if parent:type() == "list" then
      level = level + 1
    end
    parent = parent:parent()
  end
  return level
end

---A checkbox found on an item's first line.
---@class rubric.elements.lists.Checkbox
---@field glyph string
---@field highlight string
---@field text_highlight? string
---@field start_col integer column of the `[`, 0-based
---@field end_col integer column after the `]`

---The checkbox of an item: the task marker the parser found, or a custom state from the config.
---The parser knows `[ ]` and `[x]` only, so a custom state (`[-]`) is plain text to it: the text
---right after the list marker is matched against the configured keys.
---@param ctx rubric.render.Context
---@param item rubric.elements.lists.Item
---@return rubric.elements.lists.Checkbox|nil
local function find_checkbox(ctx, item)
  local config = ctx.config.checkboxes
  if item.task then
    local state = config[TASK_STATES[item.task:type()]]
    local _, start_col, _, end_col = item.task:range()
    return {
      glyph = state.glyph,
      highlight = state.highlight,
      text_highlight = state.text_highlight,
      start_col = start_col,
      end_col = end_col,
    }
  end
  local row, _, _, marker_end = item.marker:range()
  local rest = ctx:line(row):sub(marker_end + 1)
  -- Whitespace and text follow a checkbox: `[-]text` and `[-]` alone are not checkboxes, as
  -- `[ ]text` and `[ ]` alone are not for the parser.
  local key, after = rest:match("^%[([^%]]+)%]()%s+%S")
  if not key then
    return nil
  end
  local state = config.custom[key]
  -- `false` removes a default state; a state without a glyph has nothing to show.
  if type(state) ~= "table" or not state.glyph then
    return nil
  end
  return {
    glyph = state.glyph,
    highlight = state.highlight or CUSTOM_HIGHLIGHT,
    text_highlight = state.text_highlight,
    start_col = marker_end,
    end_col = marker_end + after - 1,
  }
end

---The column of the mark itself (`-`, `*`, `+`) in a bullet marker node, which may start with
---the item's indentation.
---@param ctx rubric.render.Context
---@param marker TSNode
---@return integer row
---@return integer col
---@return integer end_col column after the node: the mark and the whitespace after it
local function bullet_position(ctx, marker)
  local row, start_col, _, end_col = marker:range()
  local indent = ctx:line(row):sub(start_col + 1, end_col):match("^%s*")
  return row, start_col + #indent, end_col
end

---Highlight the text of an item's first paragraph, one mark per row, leaving out the checkbox
---on its first row and the indentation and quote marks before the text on the later ones.
---@param ctx rubric.render.Context
---@param paragraph TSNode
---@param checkbox rubric.elements.lists.Checkbox
local function highlight_text(ctx, paragraph, checkbox)
  local start_row, _, end_row, end_col = paragraph:range()
  for row = start_row, end_row do
    local line = ctx:line(row)
    local from = row == start_row and checkbox.end_col or 0
    from = from + #line:sub(from + 1):match(row == start_row and "^%s*" or "^[%s>]*")
    -- The paragraph ends on its last row before the line does when a block follows it there.
    local to = row == end_row and math.min(end_col, #line) or #line
    if to > from then
      ctx:mark(row, from, { end_col = to, hl_group = checkbox.text_highlight })
    end
  end
end

---@param ctx rubric.render.Context
---@param item rubric.elements.lists.Item
---@param checkbox rubric.elements.lists.Checkbox
local function render_checkbox(ctx, item, checkbox)
  local row = item.marker:range()
  if item.bullet then
    -- The checkbox stands for the bullet: hide the mark and the space after it. A number stays.
    local _, col, end_col = bullet_position(ctx, item.marker)
    ctx:mark(row, col, { end_col = end_col, conceal = "" })
  end
  ctx:mark(row, checkbox.start_col, { end_col = checkbox.end_col, conceal = "" })
  ctx:mark(row, checkbox.start_col, {
    virt_text = { { checkbox.glyph, checkbox.highlight } },
    virt_text_pos = "inline",
    right_gravity = false,
  })
  if checkbox.text_highlight and item.paragraph then
    highlight_text(ctx, item.paragraph, checkbox)
  end
end

---@param ctx rubric.render.Context
---@param node TSNode the list_item
---@param item rubric.elements.lists.Item
local function render_bullet(ctx, node, item)
  local config = ctx.config.bullets
  local glyph = config.glyphs[(level_of(node) - 1) % #config.glyphs + 1]
  local row, col = bullet_position(ctx, item.marker)
  ctx:mark(row, col, { end_col = col + 1, conceal = "" })
  ctx:mark(row, col, {
    virt_text = { { glyph, config.highlight } },
    virt_text_pos = "inline",
    right_gravity = false,
  })
end

---Draw the list items between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
function M.render(ctx)
  local bullets, checkboxes = ctx.config.bullets.enabled, ctx.config.checkboxes.enabled
  if not bullets and not checkboxes then
    return
  end
  for _, node in get_query():iter_captures(ctx.root, ctx.buf, ctx.first, ctx.last) do
    local item = read_item(node)
    -- An item is captured when any of its rows is in the range: its marker row may not be.
    if item and ctx:in_range((item.marker:range())) then
      local checkbox = checkboxes and find_checkbox(ctx, item) or nil
      if checkbox then
        render_checkbox(ctx, item, checkbox)
      elseif bullets and item.bullet then
        render_bullet(ctx, node, item)
      end
    end
  end
end

return M
