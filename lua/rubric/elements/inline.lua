---@brief Inline elements: emphasis, inline code, links and images.
--- Emphasis (`*a*`, `_a_`, `**a**`, `__a__`, `~~a~~`) hides its markers and takes a highlight;
--- nested emphasis takes each of its highlights. Inline code hides its backticks and takes a
--- highlight with a background. A link (`[text](url)`, `[text][ref]`, `[text][]`, `[text]`,
--- `<url>`, `<a@b.c>`) and an image (`![alt](src)`) show a glyph and their text; the brackets, the
--- URL and the label are hidden. A reference link or image (`[text][ref]`, `[text][]`, `[text]`,
--- `![alt][ref]`, `![alt][]`, `![alt]`) is one only when the buffer defines its label (`[ref]: url`;
--- without a label of its own, the text is the label), as in CommonMark: tree-sitter reports every
--- bracketed text as one, `array[i]` and `m[a][b]` included. A footnote reference (`[^1]`) is not a
--- link and stays raw.
---
--- The parser misreads some images, such as the 4th of many in one paragraph
--- (tree-sitter-markdown issue 186), in two ways: as a `!` and a link (`!` + `[alt](src)`), or, for
--- a reference, as a shorter image and what follows it (`![alt]` + `[ref]`, `![alt]` + `[]`). They
--- are drawn as the images they are. A correct parse has neither.

local M = {}

local QUERY = [[
[
  (emphasis)
  (strong_emphasis)
  (strikethrough)
  (code_span)
  (inline_link)
  (full_reference_link)
  (collapsed_reference_link)
  (shortcut_link)
  (uri_autolink)
  (email_autolink)
  (image)
] @inline
]]

local DEFINITIONS_QUERY = "(link_reference_definition (link_label) @label)"

---@type vim.treesitter.Query|nil
local query
---@type vim.treesitter.Query|nil
local definitions_query

local function get_query()
  if not query then
    query = vim.treesitter.query.parse("markdown_inline", QUERY)
  end
  return query
end

local function get_definitions_query()
  if not definitions_query then
    definitions_query = vim.treesitter.query.parse("markdown", DEFINITIONS_QUERY)
  end
  return definitions_query
end

---What draws one inline tree: the context, and where the tree's text starts on each row.
---@class rubric.elements.inline.Painter
---@field ctx rubric.render.Context
---@field starts table<integer, integer> by row: the column the inline text starts at, after a
---quote marker or a list item's indent. Rows the tree does not start a range on have none.
local Painter = {}
Painter.__index = Painter

---@param ctx rubric.render.Context
---@param root TSNode root of a `markdown_inline` tree
---@return rubric.elements.inline.Painter
local function new_painter(ctx, root)
  local starts = {}
  local start_row, _, end_row = root:range()
  -- A tree of one row starts where its nodes do.
  if end_row > start_row then
    for _, range in ipairs(root:tree():included_ranges(false)) do
      starts[range[1]] = range[2]
    end
  end
  return setmetatable({ ctx = ctx, starts = starts }, Painter)
end

---Place `opts` (a conceal or a highlight) from (start_row, start_col) to (end_row, end_col), as
---one extmark per row, so that the revealed row and the rows outside the drawn range get none.
---The indent of a row the span continues on and the trailing whitespace of a row it continues
---from are left out.
---@param start_row integer
---@param start_col integer
---@param end_row integer
---@param end_col integer
---@param opts vim.api.keyset.set_extmark
function Painter:span(start_row, start_col, end_row, end_col, opts)
  local ctx = self.ctx
  for row = math.max(start_row, ctx.first), math.min(end_row, ctx.last - 1) do
    local line = ctx:line(row)
    local from, to = start_col, end_col
    if row ~= start_row then
      from = (line:find("%S", (self.starts[row] or 0) + 1) or #line + 1) - 1
    end
    if row ~= end_row then
      to = #line - #line:match("%s*$")
    end
    if to > from then
      ctx:mark(row, from, vim.tbl_extend("force", opts, { end_col = to }))
    end
  end
end

---Show `glyph` at (row, col), unless it is empty.
---@param row integer
---@param col integer
---@param glyph string
---@param highlight string
function Painter:glyph(row, col, glyph, highlight)
  if glyph == "" or row < self.ctx.first or row >= self.ctx.last then
    return
  end
  self.ctx:mark(row, col, {
    virt_text = { { glyph, highlight } },
    virt_text_pos = "inline",
    right_gravity = false,
  })
end

---The children of `node` of the type `type`.
---@param node TSNode
---@param type string
---@return TSNode[]
local function children_of(node, type)
  local found = {}
  for child in node:iter_children() do
    if child:type() == type then
      found[#found + 1] = child
    end
  end
  return found
end

---The label a node gives, as CommonMark compares them: in lower case (non-ASCII letters too),
---with each run of whitespace as one space. A `link_label` node has its brackets, which are
---dropped; a link's text has none, so a `]` it ends with (`[foo\]]`) is its own. A NUL byte is
---given as a line break, which no label has once its whitespace is collapsed: Neovim turns a Lua
---string with a NUL into a Blob, which tolower() rejects (E976).
---@param ctx { buf: integer }
---@param node TSNode a `link_label`, `link_text` or `image_description` node
---@return string
local function label_of(ctx, node)
  local label = vim.treesitter.get_node_text(node, ctx.buf)
  if node:type() == "link_label" then
    label = label:sub(2, -2)
  end
  label = vim.trim(label):gsub("%s+", " "):gsub("%z", "\n")
  return vim.fn.tolower(label)
end

---The labels of the last buffer asked for, at its `changedtick`.
---@type { buf: integer, tick: integer, labels: table<string, boolean> }|nil
local definitions

---The labels the buffer defines (`[label]: url`), normalized. Read from the whole document,
---once per change. What a reference shows depends on them, and on nothing else outside its text.
---@param ctx { buf: integer, root: TSNode } a context, or its buffer and the root of its `markdown` tree
---@return table<string, boolean>
function M.defined_labels(ctx)
  local tick = vim.api.nvim_buf_get_changedtick(ctx.buf)
  if definitions and definitions.buf == ctx.buf and definitions.tick == tick then
    return definitions.labels
  end
  local labels = {}
  for _, node in get_definitions_query():iter_captures(ctx.root, ctx.buf) do
    labels[label_of(ctx, node)] = true
  end
  definitions = { buf = ctx.buf, tick = tick, labels = labels }
  return labels
end

---Whether a reference is to a footnote (`[^1]`): its text or its label starts with `^`. The parser
---has no footnotes: it reads `[^1]` as a shortcut link and `[^1][^2]` as one full reference link, and
---`[^1]: word` as the definition of the label `^1`.
---@param ctx rubric.render.Context
---@param text TSNode the `link_text` or `image_description` of the reference
---@param label TSNode|nil its `link_label`, or the `link_text` of the link misread as its label
---@return boolean
local function is_footnote(ctx, text, label)
  if vim.startswith(vim.treesitter.get_node_text(text, ctx.buf), "^") then
    return true
  end
  return label ~= nil and vim.treesitter.get_node_text(label, ctx.buf):find("^%[?%^") ~= nil
end

---Whether the link or image `node` has a target: its own destination (`[text](url)`), or a
---definition of its label in the buffer. The label of a reference is `label` (`[text][ref]`), or
---else its text (`[text][]`, `[text]`). A footnote reference has none.
---@param ctx rubric.render.Context
---@param node TSNode the whole link or image
---@param text TSNode its `link_text` or `image_description`
---@param label TSNode|nil its `link_label`, or the `link_text` of the link misread as its label
---@return boolean
local function has_target(ctx, node, text, label)
  if #children_of(node, "(") > 0 then
    return true
  end
  if is_footnote(ctx, text, label) then
    return false
  end
  return M.defined_labels(ctx)[label_of(ctx, label or text)] == true
end

---Whether the link `node` is an image misread as a `!` and a link: the `!` is right before it, and
---is not escaped (`\![text](url)` is a `!` and a link).
---@param ctx rubric.render.Context
---@param node TSNode
---@return boolean
local function is_misread_image(ctx, node)
  local row, col = node:start()
  local line = ctx:line(row)
  if line:sub(col, col) ~= "!" then
    return false
  end
  local backslashes = line:sub(1, col - 1):match("\\*$")
  return #backslashes % 2 == 0
end

---Whether `node` is an image without a label or a destination: `![alt]`.
---@param node TSNode
---@return boolean
local function is_shortcut_image(node)
  return node:type() == "image" and #children_of(node, "]") == 1 and #children_of(node, "(") == 0
end

---Whether the node `next` starts where `node` ends.
---@param node TSNode
---@param next TSNode
---@return boolean
local function is_adjacent(node, next)
  local end_row, end_col = node:end_()
  local row, col = next:start()
  return row == end_row and col == end_col
end

---Whether the link `node` is the label of an image misread as a shorter image and a link:
---`[ref]` of `![alt][ref]`.
---@param node TSNode
---@return boolean
local function is_misread_label(node)
  if node:type() ~= "shortcut_link" then
    return false
  end
  local image = node:prev_sibling()
  return image ~= nil and is_shortcut_image(image) and is_adjacent(image, node)
end

local EMPHASIS_KEYS = { emphasis = "italic", strong_emphasis = "bold", strikethrough = "strikethrough" }

---@param painter rubric.elements.inline.Painter
---@param node TSNode
local function render_emphasis(painter, node)
  local opts = painter.ctx.config.emphasis
  if not opts.enabled then
    return
  end
  for _, delimiter in ipairs(children_of(node, "emphasis_delimiter")) do
    local start_row, start_col, end_row, end_col = delimiter:range()
    painter:span(start_row, start_col, end_row, end_col, { conceal = "" })
  end
  local start_row, start_col, end_row, end_col = node:range()
  painter:span(start_row, start_col, end_row, end_col, { hl_group = opts[EMPHASIS_KEYS[node:type()]] })
end

---@param painter rubric.elements.inline.Painter
---@param node TSNode
local function render_code(painter, node)
  local opts = painter.ctx.config.inline_code
  if not opts.enabled then
    return
  end
  local delimiters = children_of(node, "code_span_delimiter")
  local open, close = delimiters[1], delimiters[#delimiters]
  if #delimiters < 2 or not open or not close then
    return
  end
  local open_row, open_col, open_end_row, open_end_col = open:range()
  local close_row, close_col, close_end_row, close_end_col = close:range()
  painter:span(open_row, open_col, open_end_row, open_end_col, { conceal = "" })
  painter:span(open_end_row, open_end_col, close_row, close_col, { hl_group = opts.highlight })
  painter:span(close_row, close_col, close_end_row, close_end_col, { conceal = "" })
end

---Draw a link or an image: hide everything but `text`, highlight it and put the glyph before it.
---@param painter rubric.elements.inline.Painter
---@param range integer[] the whole link or image: start row and column, end row and column
---@param text TSNode its `link_text` or `image_description`
---@param opts rubric.config.Links|rubric.config.Images
local function render_text_link(painter, range, text, opts)
  local start_row, start_col, end_row, end_col = unpack(range)
  local text_row, text_col, text_end_row, text_end_col = text:range()
  painter:span(start_row, start_col, text_row, text_col, { conceal = "" })
  painter:glyph(start_row, start_col, opts.glyph, opts.highlight)
  painter:span(text_row, text_col, text_end_row, text_end_col, { hl_group = opts.highlight })
  painter:span(text_end_row, text_end_col, end_row, end_col, { conceal = "" })
end

---@param painter rubric.elements.inline.Painter
---@param node TSNode an image, or a link that is a misread image
local function render_image(painter, node)
  local ctx = painter.ctx
  local opts = ctx.config.images
  if not opts.enabled then
    return
  end
  local range = { node:range() }
  local text = children_of(node, "image_description")[1]
  if node:type() ~= "image" then
    -- A misread image: its `!` is before the link.
    range[2] = range[2] - 1
    text = children_of(node, "link_text")[1]
  end
  if not text then
    return
  end
  local label = children_of(node, "link_label")[1]
  if is_shortcut_image(node) then
    -- A misread reference has its label, or the `[]` in place of one, after the node.
    local next = node:next_sibling()
    if next and is_misread_label(next) then
      label = children_of(next, "link_text")[1]
      range[3], range[4] = next:end_()
    elseif ctx:line(range[3]):sub(range[4] + 1, range[4] + 2) == "[]" then
      range[4] = range[4] + 2
    end
  end
  if not has_target(ctx, node, text, label) then
    return
  end
  render_text_link(painter, range, text, opts)
end

---@param painter rubric.elements.inline.Painter
---@param node TSNode
local function render_link(painter, node)
  if is_misread_image(painter.ctx, node) then
    render_image(painter, node)
    return
  end
  local opts = painter.ctx.config.links
  -- The label of a misread image is drawn with the image.
  if not opts.enabled or is_misread_label(node) then
    return
  end
  -- A link without text (`[](url)`) has nothing to show in place of its URL: it stays raw.
  local text = children_of(node, "link_text")[1]
  if not text then
    return
  end
  -- A reference without a definition is text: `m[a][b]`, `array[i]`.
  if not has_target(painter.ctx, node, text, children_of(node, "link_label")[1]) then
    return
  end
  render_text_link(painter, { node:range() }, text, opts)
end

---@param painter rubric.elements.inline.Painter
---@param node TSNode `<url>` or `<a@b.c>`, on one row
local function render_autolink(painter, node)
  local opts = painter.ctx.config.links
  if not opts.enabled then
    return
  end
  local row, start_col, end_row, end_col = node:range()
  if end_row ~= row or end_col - start_col < 2 then
    return
  end
  painter:span(row, start_col, row, start_col + 1, { conceal = "" })
  painter:glyph(row, start_col, opts.glyph, opts.highlight)
  painter:span(row, start_col + 1, row, end_col - 1, { hl_group = opts.highlight })
  painter:span(row, end_col - 1, row, end_col, { conceal = "" })
end

---@type table<string, fun(painter: rubric.elements.inline.Painter, node: TSNode)>
local RENDERERS = {
  emphasis = render_emphasis,
  strong_emphasis = render_emphasis,
  strikethrough = render_emphasis,
  code_span = render_code,
  inline_link = render_link,
  full_reference_link = render_link,
  collapsed_reference_link = render_link,
  shortcut_link = render_link,
  uri_autolink = render_autolink,
  email_autolink = render_autolink,
  image = render_image,
}

---Draw the inline elements between `ctx.first` and `ctx.last`.
---@param ctx rubric.render.Context
function M.render(ctx)
  for index, root in ipairs(ctx.inline) do
    -- A tree that starts on a hidden row is one of a table's cell, and ends there.
    if not ctx:is_hidden(ctx.inline_rows[index]) then
      local painter = new_painter(ctx, root)
      for _, node in get_query():iter_captures(root, ctx.buf, ctx.first, ctx.last) do
        local render = RENDERERS[node:type()]
        if render then
          render(painter, node)
        end
      end
    end
  end
end

return M
