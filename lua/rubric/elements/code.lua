---@brief Code blocks. A fenced block (``` or ~~~) shows on a background band, with its fences
--- hidden and its language as a label on the opening line, after the language's icon with
--- `code.label_icon` (lua/rubric/icons.lua). An indented block gets the band.
--- The colors of the code come from Neovim's tree-sitter highlighting, which injects the
--- block's language (lua/rubric/languages.lua maps the names people write to parsers). Only a
--- fenced block whose language has no parser is colored by rubric, with Vim's regex syntax for
--- the language (lua/rubric/syntax.lua). The cursor line shows its original text, and keeps the
--- band and the colors. A `mermaid` block is offered to lua/rubric/elements/mermaid.lua first,
--- which draws it as a diagram when it can.

local M = {}

local QUERY = "(fenced_code_block) @fenced (indented_code_block) @indented"

-- Below tree-sitter highlighting (100): the band gives the background, and never takes the
-- foreground from the code's own colors.
local PRIORITY = 90

-- The colors of the regex syntax fallback: above the band, and above tree-sitter highlighting
-- (100), which gives the content of a block without an injected language one color of its own
-- (`@markup.raw.block`).
local SYNTAX_PRIORITY = 101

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
---@field language? string the language after the opening fence, as written; `python` for `{.python}` and `{#id .python}`

---Note the prefix of each row of `node` that has one. The rows of a block nested in a list or a
---quote start with a block_continuation, which holds the indentation and the `>` marks.
---Only the named children are visited: the content of a fenced block also has an unnamed one for
---each punctuation mark of the code. (`named_children()` is much slower than this loop.)
---@param node TSNode
---@param prefixes table<integer, integer>
local function read_prefixes(node, prefixes)
  for index = 0, node:named_child_count() - 1 do
    local child = node:named_child(index)
    if child and child:type() == "block_continuation" then
      local row, _, _, end_col = child:range()
      prefixes[row] = end_col
    end
  end
end

---The last row of `node`. A block node ends where the next block starts: at column 0 of the
---next row, or after that row's prefix in a list or a quote.
---@param buf integer
---@param node TSNode
---@param prefixes table<integer, integer>
---@return integer
local function last_row(buf, node, prefixes)
  local _, _, end_row, end_col = node:range()
  if end_col == 0 or (prefixes[end_row] and prefixes[end_row] >= end_col) then
    end_row = end_row - 1
  end
  -- An unclosed fence runs to the end of the buffer, and the node past its last line.
  return math.min(end_row, vim.api.nvim_buf_line_count(buf) - 1)
end

---Read a fenced block of `buf`.
---@param buf integer
---@param node TSNode a fenced_code_block
---@return rubric.elements.code.Block
function M.read_fenced(buf, node)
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
      local languages = require("rubric.languages")
      block.language = languages.pandoc_class(vim.treesitter.get_node_text(child, buf))
      if not block.language then
        for part in child:iter_children() do
          if part:type() == "language" then
            block.language = languages.name(vim.treesitter.get_node_text(part, buf))
          end
        end
      end
    elseif kind == "code_fence_content" then
      read_prefixes(child, block.prefixes)
    end
  end
  block.last = block.close and block.close.row or last_row(buf, node, block.prefixes)
  return block
end

---Whether `block` holds a Mermaid diagram: a fenced block whose language is `mermaid`, in any case.
---@param block rubric.elements.code.Block
---@return boolean
function M.is_mermaid(block)
  return block.open ~= nil and (block.language or ""):lower() == "mermaid"
end

---@param ctx rubric.render.Context
---@param node TSNode an indented_code_block
---@return rubric.elements.code.Block
local function read_indented(ctx, node)
  local first, col = node:range()
  ---@type rubric.elements.code.Block
  local block = { first = first, last = first, col = col, prefixes = {}, indented = true }
  read_prefixes(node, block.prefixes)
  block.last = last_row(ctx.buf, node, block.prefixes)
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

---The Vim regex syntax that colors `block`: only when its language has no parser (tree-sitter
---colors it otherwise), the fallback is on and the syntax can be used now (`:syntax on`, and it
---did not fail to load).
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@return string|nil
local function syntax_of(ctx, block)
  if not block.language or not ctx.config.code.syntax_fallback then
    return nil
  end
  local languages = require("rubric.languages")
  if languages.resolve(block.language) then
    return nil
  end
  local syntax = languages.syntax(block.language)
  if not syntax or not require("rubric.syntax").usable(syntax) then
    return nil
  end
  return syntax
end

---The label of a block: its language, after the language's icon when it has one. Or the reason
---a Mermaid block is not drawn as a diagram.
---@class rubric.elements.code.Label
---@field text string the language as written
---@field icon? string
---@field icon_hl? string highlight group of the icon
---@field highlight? string highlight group of the text, over the band's; nil: `code.label_highlight`

---How a block is shown.
---@class rubric.elements.code.View
---@field label? rubric.elements.code.Label shown in place of the opening fence
---@field raw? boolean the fences are shown as they are written, on every row

---The filetype names the icon of a language may be listed under, the likeliest first: the
---language as written, in lower case (`zsh` has an icon of its own, though `bash` reads it), the
---parser's name, and the other filetypes of the parser (`cs` for `c_sharp`), sorted. A language
---with no parser, colored by the regex syntax `syntax`: the language as written and `syntax`.
---@param language string the language as written
---@param parser string|nil the parser of the language
---@param syntax string|nil the regex syntax of a language with no parser
---@return string[]
local function icon_filetypes(language, parser, syntax)
  local candidates = { language:lower() }
  if parser then
    local filetypes = vim.treesitter.language.get_filetypes(parser)
    -- Neovim lists them in no order: the same icon on every redraw needs one.
    table.sort(filetypes)
    candidates[#candidates + 1] = parser
    vim.list_extend(candidates, filetypes)
  elseif syntax then
    candidates[#candidates + 1] = syntax
  end
  local names, seen = {}, {}
  for _, name in ipairs(candidates) do
    if not seen[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  return names
end

---The label of `block`: its language as written, when something colors the block: a parser, or
---the regex syntax `syntax`. With `code.label_icon`, the language's icon too, when an icon
---plugin has one.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param syntax string|nil the result of syntax_of()
---@return rubric.elements.code.Label|nil
local function label_of(ctx, block, syntax)
  local config = ctx.config.code
  if not config.label or not block.language then
    return nil
  end
  local parser = require("rubric.languages").resolve(block.language)
  if not parser and not syntax then
    return nil
  end
  ---@type rubric.elements.code.Label
  local label = { text = block.language }
  if config.label_icon then
    label.icon, label.icon_hl = require("rubric.icons").get(icon_filetypes(block.language, parser, syntax))
  end
  return label
end

---What `label` shows: its icon and a space, when it has one, and its text.
---@param config rubric.config.Code
---@param label rubric.elements.code.Label
---@return [string, string[]][] chunks virtual text
local function label_chunks(config, label)
  local chunks = {}
  if label.icon then
    chunks[#chunks + 1] = { label.icon .. " ", { config.highlight, label.icon_hl } }
  end
  chunks[#chunks + 1] = { label.text, { config.highlight, label.highlight or config.label_highlight } }
  return chunks
end

---The number of screen columns `label` takes; 0 without one.
---@param config rubric.config.Code
---@param label rubric.elements.code.Label|nil
---@return integer
local function label_width(config, label)
  local width = 0
  for _, chunk in ipairs(label and label_chunks(config, label) or {}) do
    width = width + vim.fn.strdisplaywidth(chunk[1])
  end
  return width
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
      columns = require("rubric.util").display_width(line:sub(1, fence.col))
      if fence == block.open then
        columns = columns + label_width(ctx.config.code, view.label)
      end
    else
      columns = require("rubric.util").display_width(line)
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
    columns = require("rubric.util").display_width(line:sub(1, fence.col)) + label_width(config, shown_label)
  else
    columns = require("rubric.util").display_width(line)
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
      count = math.min(count, limit - require("rubric.util").display_width(line) - label_width(config, shown_label))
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
        virt_text = label_chunks(config, shown_label),
        virt_text_pos = "inline",
        right_gravity = false,
      })
    end
  end
end

---The column the code starts at on a content row of a fenced `block`: after the row's list
---indentation and quote marks, or after the indentation of the block's fence.
---@param block rubric.elements.code.Block
---@param row integer
---@param line string the text of `row`
---@return integer
local function content_col(block, row, line)
  if block.prefixes[row] then
    return math.min(block.prefixes[row], #line)
  end
  -- A fence indented by up to three spaces takes as many, when they are there, from its lines.
  local indent = #line:match("^ *")
  return math.min(block.col, indent)
end

---Color the code of the fenced `block` with the Vim regex syntax `syntax`: one mark for each
---stretch of a syntax group, on the rows of `ctx`. The revealed row is colored too.
---@param ctx rubric.render.Context
---@param block rubric.elements.code.Block
---@param syntax string
local function color(ctx, block, syntax)
  if not block.open then
    return
  end
  local first = block.open.row + 1
  local last = block.close and block.close.row - 1 or block.last
  local from = math.max(first, ctx.first)
  local to = math.min(last, ctx.last - 1)
  if from > to then
    return
  end
  -- All of the block: what a line is (inside a string, a comment) depends on the lines before.
  local lines = vim.api.nvim_buf_get_lines(ctx.buf, first, last + 1, false)
  ---@type integer[]
  local cols = {}
  for index, line in ipairs(lines) do
    cols[index] = content_col(block, first + index - 1, line)
    lines[index] = line:sub(cols[index] + 1)
  end
  local spans = require("rubric.syntax").spans(syntax, lines, from - first + 1, to - first + 1)
  if not spans then
    return
  end
  for index, row_spans in pairs(spans) do
    local row = first + index - 1
    for _, span in ipairs(row_spans) do
      ctx:decorate(row, cols[index] + span.col, {
        end_col = cols[index] + span.end_col,
        hl_group = span.hl,
        priority = SYNTAX_PRIORITY,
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
---@param syntax string|nil the result of syntax_of()
---@return rubric.elements.code.View|nil
local function view_of(ctx, block, syntax)
  ---@type rubric.elements.code.View
  local view = { label = label_of(ctx, block, syntax) }
  if ctx.config.mermaid.enabled and M.is_mermaid(block) then
    local shown, hint = require("rubric.elements.mermaid").draw(ctx, block)
    if shown == "drawn" then
      return nil
    elseif shown == "revealed" then
      view = { raw = true }
    elseif hint then
      view = { label = { text = hint, highlight = ctx.config.mermaid.hint_highlight } }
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
      block = M.read_fenced(ctx.buf, node)
    else
      block = read_indented(ctx, node)
    end
    -- Not for a block that is not shown as code: a diagram, or with code blocks not rendered.
    local syntax = config.enabled and syntax_of(ctx, block) or nil
    local view = view_of(ctx, block, syntax)
    if view then
      local left = require("rubric.util").display_width(ctx:line(block.first):sub(1, block.col))
      local right = config.width == "block" and block_width(ctx, block, view) or nil
      for row = math.max(block.first, ctx.first), math.min(block.last, ctx.last - 1) do
        render_row(ctx, block, row, left, right, view)
      end
      if syntax then
        color(ctx, block, syntax)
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
    -- The width of a tab is measured with strdisplaywidth(), which takes 'tabstop' from the current
    -- buffer: a buffer drawn while another one is current is measured as itself.
    vim.api.nvim_buf_call(ctx.buf, function()
      draw(ctx)
    end)
  end
end

return M
