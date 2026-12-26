---@brief List continuation: `<Plug>(rubric-list-enter)`, `<Plug>(rubric-list-below)` and
--- `<Plug>(rubric-list-above)`. Enter in Insert mode and `o` / `O` in Normal mode start the next
--- list item or block quote line, Enter on an empty item ends the list or moves it one level out,
--- and the ordered items after a new one are renumbered, with their nested lines kept inside them.
--- The wrapped lines of an item's text continue it as the line with its marker does.
--- Like the checkbox toggle, it reads the lines of the buffer by pattern, not the tree-sitter tree:
--- the parse can be behind the text.
--- Where it has nothing to do, the key does what it does without rubric
--- (`require("rubric.keymaps").fallback()`). See |rubric-list-continuation|.

local M = {}

---Where the text of a line starts, after its indentation and the `>` of block quotes.
---@class rubric.continue.Shape
---@field quote integer the number of `>` before the text
---@field indent integer the width of the whitespace before the text, inside the quote
---@field pos integer index (1-based, in bytes) of the first character after them

---A list item or a line of a block quote.
---@class rubric.continue.Item
---@field prefix string the indentation and the `>` with their spaces: all before the marker
---@field quote integer see rubric.continue.Shape
---@field indent integer see rubric.continue.Shape
---@field list boolean the line has a list marker; false for a plain line of a quote
---@field marker? string the marker of a bullet item: `-`, `*` or `+`
---@field number? integer the number of an ordered item
---@field digits? integer how many characters the number takes
---@field zeros? boolean the number is padded with zeros (`01.`): the next ones keep its width
---@field delim? string what follows the number: `.` or `)`
---@field pad string the whitespace after the marker
---@field task boolean the text starts with a checkbox
---@field text_col integer column (0-based, in bytes) of the text, after the marker and the checkbox
---@field empty boolean no text follows

---The width of the whitespace `space` on the screen, with a tab stop every 4 columns as Markdown
---counts them.
---@param space string
---@return integer
local function width(space)
  local cols = 0
  for char in space:gmatch(".") do
    cols = char == "\t" and cols + 4 - cols % 4 or cols + 1
  end
  return cols
end

---@param line string
---@param depth? integer read no more than this many `>`: a deeper quote is text then
---@return rubric.continue.Shape
local function shape(line, depth)
  local pos = line:match("^[ \t]*()") --[[@as integer]]
  local from, quote = 1, 0
  while line:sub(pos, pos) == ">" and quote ~= depth do
    quote = quote + 1
    from = pos + 1
    pos = line:match("^>[ \t]*()", pos)
  end
  -- The tab stops are counted from the start of the line, in a quote too.
  local indent = width(line:sub(1, pos - 1)) - width(line:sub(1, from - 1))
  -- The first space after a `>` belongs to it.
  if quote > 0 and indent > 0 then
    indent = indent - 1
  end
  return { quote = quote, indent = indent, pos = pos }
end

---Whether the text of a line makes it a thematic break (`- - -`, `***`, `___`), which is not an
---item.
---@param text string the line without its indentation and quote markers
---@return boolean
local function is_rule(text)
  local squeezed = text:gsub("[ \t]", "")
  return (squeezed:match("^%-%-%-+$") or squeezed:match("^%*%*%*+$") or squeezed:match("^___+$")) ~= nil
end

---The end of the list marker (`-`, `*`, `+`, `1.` or `1)`) at `pos` of `line`. A number has up
---to 9 digits, as in CommonMark.
---@param line string
---@param pos integer 1-based
---@return integer|nil after index of the character after the marker; nil when there is none
---@return string|nil number the digits of an ordered marker
---@return string|nil delim what follows them: `.` or `)`
local function marker_end(line, pos)
  if line:find("^[-*+]", pos) then
    return pos + 1
  end
  local number, delim = line:match("^(%d+)([.)])", pos)
  if not number or #number > 9 then
    return nil
  end
  return pos + #number + 1, number, delim
end

---Whether the brackets at `pos` of `line` are a checkbox, as the checkbox toggle reads one: a
---known state between them (`checkboxes.custom` and `checkboxes.cycle` add to `[ ]`, `[x]` and
---`[X]`), and whitespace or the end of the line after them. `[A]`, `[x]text` and `[link](url)`
---are text.
---@param line string
---@param pos integer 1-based
---@return integer|nil after index of the character after the `]`; nil when it is no checkbox
local function checkbox_end(line, pos)
  local state, after = line:match("^%[([^%]]+)%]()", pos)
  if not state or not (after > #line or line:find("^[ \t]", after)) then
    return nil
  end
  local states = require("rubric.checkbox").known_states(require("rubric.config").get().checkboxes)
  return states[state] and after or nil
end

---Read `line` as a list item (indentation, any `>` of block quotes, then `-`, `*`, `+`, `1.` or
---`1)` followed by whitespace) or as a line of a block quote. A marker that ends the line is
---text: `1945.` may be the end of a sentence.
---@param line string
---@return rubric.continue.Item|nil item nil when the line is neither
local function parse(line)
  local at = shape(line)
  local pos = at.pos
  local after, number, delim = marker_end(line, pos)
  local pad = after and line:match("^[ \t]+", after)
  if not after or not pad or is_rule(line:sub(pos)) then
    if at.quote == 0 then
      return nil
    end
    ---@type rubric.continue.Item
    return {
      prefix = line:sub(1, pos - 1),
      quote = at.quote,
      indent = at.indent,
      list = false,
      pad = "",
      task = false,
      text_col = pos - 1,
      empty = pos > #line,
    }
  end

  local text = after + #pad
  local box_end = checkbox_end(line, text)
  if box_end then
    text = line:match("^[ \t]*()", box_end)
  end
  ---@type rubric.continue.Item
  return {
    prefix = line:sub(1, pos - 1),
    quote = at.quote,
    indent = at.indent,
    list = true,
    marker = not number and line:sub(pos, pos) or nil,
    number = tonumber(number),
    digits = number and #number or nil,
    zeros = number and #number > 1 and number:sub(1, 1) == "0" or nil,
    delim = delim,
    pad = pad,
    task = box_end ~= nil,
    text_col = text - 1,
    empty = text > #line,
  }
end

---The backticks or tildes that open a fenced code block in `text`, a line without its indentation
---and quote markers. They may follow the markers of list items.
---@param text string
---@return string|nil run nil when the line opens no block
local function fence_run(text)
  -- The text of an item starts after its marker and the whitespace that follows it.
  local after = marker_end(text, 1)
  local rest = after and text:match("^[ \t]+()", after)
  while rest do
    text = text:sub(rest)
    after = marker_end(text, 1)
    rest = after and text:match("^[ \t]+()", after)
  end
  local run = text:match("^(```+)") or text:match("^(~~~+)")
  -- Backticks after the opening ones make the line inline code.
  if run and (run:sub(1, 1) == "~" or not text:find("`", #run + 1, true)) then
    return run
  end
  return nil
end

---Whether row `row` of `buf` is in a fenced code block, its fence lines included. The fences
---are found by reading the lines above: a line of three or more backticks or tildes opens a
---block, and a line of at least as many of the same closes it. The opening fence may follow the
---markers of list items (`- ```lua`), the closing one may not. A block opened in a quote ends
---with the quote, and its lines are read after the `>` of that quote only: a deeper `>` is code.
---@param buf integer
---@param row integer 0-based
---@return boolean
local function in_fence(buf, row)
  local char, len, depth
  local inside = false
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, row + 1, false)) do
    local at = shape(line, depth)
    if char and at.quote < depth then
      -- The quote ended, and the block with it: the line is read as one outside a block.
      char, depth = nil, nil
      at = shape(line)
    end
    local text = line:sub(at.pos)
    if char then
      inside = true
      local run = text:match("^(" .. char .. "+)[ \t]*$")
      if run and #run >= len then
        char, depth = nil, nil
      end
    else
      local run = fence_run(text)
      if run then
        char, len, depth = run:sub(1, 1), #run, at.quote
      end
      inside = char ~= nil
    end
  end
  return inside
end

---Whether the text before column `col` of `line` ends in an Insert mode abbreviation, which a
---typed Enter would expand. Every end of the word is looked up: an abbreviation may start with
---other characters than those of 'iskeyword' (`#d`), or end in one (`d#`).
---@param line string
---@param col integer 0-based, in bytes
---@return boolean
function M.abbreviated(line, col)
  local word = line:sub(1, col):match("%S+$")
  if not word then
    return false
  end
  for _, start in ipairs(vim.str_utf_pos(word)) do
    if vim.fn.maparg(word:sub(start), "i", true) ~= "" then
      return true
    end
  end
  return false
end

---The number `number` as the ordered item `item` writes its own: with zeros before it up to the
---width of a padded one (`01.`).
---@param item rubric.continue.Item an ordered item
---@param number integer
---@return string
local function numeral(item, number)
  if item.zeros then
    return ("%0" .. item.digits .. "d"):format(number)
  end
  return ("%d"):format(number)
end

---The start of the item that follows `item` in its list: its marker (for an ordered item the
---number plus `offset`), the whitespace after it, and an empty checkbox when `task`.
---@param item rubric.continue.Item a list item
---@param offset integer
---@param task boolean
---@return string
local function next_marker(item, offset, task)
  local marker = item.marker or (numeral(item, item.number + offset) .. item.delim)
  return marker .. item.pad .. (task and "[ ] " or "")
end

---The column where the content of an item starts, from the start of the line or of the quote
---around it. A line of the item is indented at least that much. As in CommonMark, it is one column
---after the marker when the item starts with an empty line or with indented code.
---@param item rubric.continue.Item a list item
---@param digits? integer how many characters its number takes; nil for a bullet item
---@param filled? boolean read an empty item as one with text
---@return integer
local function content_col(item, digits, filled)
  local marker = (digits or 0) + 1
  -- As in shape(), the tab stops are counted from the start of the line.
  local before = width(item.prefix) + marker
  local pad = width((" "):rep(before) .. item.pad) - before
  if pad > 4 or (item.empty and not item.task and not filled) then
    pad = 1
  end
  return item.indent + marker + pad
end

---Whether `text` is a line of its own kind, not of a paragraph: a thematic break, a heading or the
---opening fence of a code block.
---@param text string the line without its indentation and quote markers
---@return boolean
local function is_block(text)
  return is_rule(text) or text:find("^#+[ \t]") ~= nil or text:find("^#+$") ~= nil or fence_run(text) ~= nil
end

---Whether a line with `text` ends in a paragraph, which the next line can go on.
---@param text string the line without its indentation; the markers of items and quotes may be before
---the paragraph
---@return boolean
local function has_paragraph(text)
  local rest ---@type string|nil
  while not is_block(text) do
    local after = marker_end(text, 1)
    rest = text:match("^>[ \t]*(.*)$") or (after and text:sub(after):match("^[ \t]+(.*)$"))
    if not rest then
      return text:find("%S") ~= nil and not (after and after > #text)
    end
    text = rest
  end
  return false
end

---The tags that start an HTML block, also right after a paragraph, as CommonMark lists them.
---@type table<string, true>
local HTML_BLOCKS = {}
for tag in
  ([[
  address article aside base basefont blockquote body caption center col colgroup dd details dialog
  dir div dl dt fieldset figcaption figure footer form frame frameset h1 h2 h3 h4 h5 h6 head header
  hr html iframe legend li link main menu menuitem nav noframes ol optgroup option p param pre script
  search section style summary table tbody td textarea tfoot th thead title tr track ul
]]):gmatch("%S+")
do
  HTML_BLOCKS[tag] = true
end

---Whether `text` starts an HTML block that ends a paragraph: a comment or a tag like `<div>`. Other
---tags (`<kbd>`) and autolinks (`<https://example.com>`) are text of the paragraph.
---@param text string the line without its indentation
---@return boolean
local function is_html_block(text)
  if text:find("^<%?") or text:find("^<!%-%-") or text:find("^<!%a") or text:find("^<!%[CDATA%[") then
    return true
  end
  local tag, after = text:match("^</?(%w+)(.?)")
  return tag ~= nil and HTML_BLOCKS[tag:lower()] ~= nil and after:find("^[%s/>]?$") ~= nil
end

---Whether a line with `text` can go on a paragraph of an item without the indentation of the item
---(a lazy continuation line). A line that starts another block ends the item instead.
---@param text string the line without its indentation and the `>` around the list
---@return boolean
local function is_lazy(text)
  local after = marker_end(text, 1)
  local bare = after and not text:find("%S", after)
  return not (parse(text) or bare or is_html_block(text) or is_block(text))
end

---Whether a line with `text` starts a block whose lines are not wrapped text, although they may look
---like it: an HTML block or a block of math.
---@param text string the line without its indentation and the markers before it
---@return boolean
local function is_verbatim(text)
  -- `$$x$$ is` on one line is a formula in the text.
  return is_html_block(text) or (text:sub(1, 2) == "$$" and not text:find("$$", 3, true))
end

---Whether a line with `text` goes on the text of the item above it, as a line that was wrapped. A
---line that starts with a pipe is one of a table, also before the table has its delimiter row.
---@param text string the line without its indentation and the `>` around the list
---@param numbers boolean a number in `text` does not start an item: as in CommonMark, only `1.` does
---so right after a paragraph (`1984. was` is text)
---@return boolean
local function is_wrapped(text, numbers)
  if numbers then
    local number, rest = text:match("^(%d+)[.)](.*)$")
    -- `1945.` may be the end of a sentence. With a space after it, it is an item about to be typed.
    if number and (rest == "" or (tonumber(number) ~= 1 and rest:find("%S"))) then
      return true
    end
  end
  return is_lazy(text) and text:sub(1, 1) ~= "|" and not is_verbatim(text)
end

---The index in `line` where spaces that move it right go, for a line of an item.
---@param line string
---@param at rubric.continue.Shape its shape, read up to the `>` around the list
---@param col integer the column where the content of the item starts
---@param code boolean the line is code
---@return integer index 0-based, in bytes
local function shift_col(line, at, col, code)
  if not code then
    -- After all of the whitespace: a tab after the spaces would take them in.
    return at.pos - 1
  end
  -- Where the content starts, so that a tab at the start of the code stays in it.
  local index = #line:sub(1, at.pos - 1):gsub("[ \t]*$", "")
  -- The first space after a `>` belongs to it.
  local target = width(line:sub(1, index)) + col + (at.quote > 0 and 1 or 0)
  while index < at.pos - 1 and width(line:sub(1, index)) < target do
    index = index + 1
  end
  return index
end

---An item whose content may move right.
---@class rubric.continue.Move
---@field index integer the index of its line in the lines read
---@field old integer the column its content started at
---@field new integer the column its content starts at now
---@field typed boolean it is the new item: when it is empty, a paragraph is typed next

---Replaces the text between two columns (0-based, in bytes, the second one not included) of the line
---with the index given.
---@alias rubric.continue.Replace fun(index: integer, col: integer, end_col: integer, text: string)

---Read the lines of an item up to its end, and keep them inside it when its content moves right:
---indent them by as much. They stay as they are when that changes nothing: with enough
---indentation, all are still in the item, and its indented code is still code.
---@param lines string[] lines of the buffer, with the changes made to them so far
---@param move rubric.continue.Move
---@param last integer the index of the last line to read
---@param quote integer the number of `>` around the list
---@param replace rubric.continue.Replace
---@return boolean open no line up to `last` ends the list of the item. A list item with too little
---indentation to be in this one (`1. a`, then `  - b`) ends the item only: it is meant as nested
local function keep_inside(lines, move, last, quote, replace)
  local old, new = move.old, move.new
  local own_line = lines[move.index]
  local own = parse(own_line)
  local own_text = own and own_line:sub(#own.prefix + (own.digits or 0) + 1 + #own.pad + 1) or ""
  local own_item = parse(own_text)
  -- An item in the line of this one (`9. - b`) moves with it, and the lines in it have to follow.
  local moves = own_item ~= nil and own_item.list
  local inside = {} ---@type { index: integer, col: integer }[]
  local fence = fence_run(own_text)
  -- The column of the content of the nested item above.
  local inner = moves and own_item and content_col(parse((" "):rep(old) .. own_text) or own_item, own_item.digits)
    or nil
  local paragraph = (move.typed and own_text == "") or has_paragraph(own_text)
  -- The indentation of a line that needs no paragraph to go on, and whether the item itself ended.
  local content, ended = old, false
  local open = true
  for index = move.index + 1, last do
    local line = lines[index]
    local at = shape(line, quote)
    if at.quote < quote then
      -- The quote ends, and the list with it.
      open = false
      break
    elseif at.pos > #line then
      paragraph = false
    else
      local text = line:sub(at.pos)
      local item = parse((" "):rep(at.indent) .. text)
      -- The list marker of a quote in the item is not one of the item.
      item = item and item.list and item.quote == 0 and item or nil
      if at.indent < content then
        local deeper = own and at.indent - own.indent or 0
        -- With the space, a marker that ends the line is an item too.
        local nested = deeper > 0 and parse((" "):rep(at.indent) .. text .. " ") or nil
        if nested and nested.list and nested.quote == 0 then
          ended = true
          content = math.min(content, content_col(nested, nested.digits))
          paragraph = has_paragraph(text)
          fence = fence_run(text)
          inner = nil
        elseif not paragraph or (deeper < 4 and not is_lazy(text)) then
          -- Only the next line of a paragraph may have less indentation. Any other ends the list.
          -- With 4 columns more than the marker (`100. a`), no line starts another block.
          open = false
          break
        end
      else
        local depth = at.indent - old
        local code = false
        if not fence then
          if depth < 4 then
            inner = item and content_col(item, item.digits)
          elseif inner and at.indent < inner then
            inner = nil
          end
          code = depth >= 4 and not inner
          -- Indentation makes no code of a line in a paragraph.
          paragraph = (code and paragraph) or (not code and has_paragraph(text))
        end
        if not ended then
          moves = moves or at.indent < new or (code and at.indent - new < 4)
          inside[#inside + 1] = { index = index, col = shift_col(line, at, old, code or fence ~= nil) }
        end
        if fence then
          local run = text:match("^(" .. fence:sub(1, 1) .. "+)[ \t]*$")
          if run and #run >= #fence then
            fence = nil
          end
        elseif not code then
          fence = fence_run(text)
        end
      end
    end
  end
  if moves and new > old then
    local shift = (" "):rep(new - old)
    for _, pos in ipairs(inside) do
      replace(pos.index, pos.col, pos.col, shift)
    end
  end
  return open
end

---Number the ordered items of a list after a new one, on from its number. Blank lines and the lines
---in the items (nested items, quotes) are skipped; the list ends at any other line, and with the
---quote around it. The lines in an item whose number gets longer stay in it, see keep_inside().
---@param lines string[] the line of the new item and the ones after it, with the changes made so far
---@param source rubric.continue.Item the item that the lines after the new one were in
---@param replace rubric.continue.Replace
local function number_items(lines, source, replace)
  local first = parse(lines[1] or "")
  if not first or not first.number then
    return
  end
  local expected = first.number + 1
  -- The item whose lines are being passed.
  ---@type rubric.continue.Move
  local move = {
    index = 1,
    old = content_col(source, source.digits),
    new = content_col(first, first.digits, true),
    typed = true,
  }
  for index = 2, #lines do
    local line = lines[index]
    -- A quote in an item is a line of the item: only the `>` around the list are read.
    local at = shape(line, first.quote)
    if at.pos <= #line and (at.quote ~= first.quote or at.indent <= first.indent) then
      local item = parse(line)
      local sibling = item and item.number and item.quote == first.quote and item.indent == first.indent
      if not item or not sibling or item.delim ~= first.delim then
        -- The lines after one of a paragraph (`text`) may be in the item: keep_inside() finds its end.
        break
      end
      if not keep_inside(lines, move, index - 1, first.quote, replace) then
        -- The list ended above: this item is one of another list.
        return
      end
      local digits = item.digits --[[@as integer]]
      if item.number ~= expected then
        -- Only the digits change, so the marks on the rest of the line stay.
        local col = #item.prefix
        local number = numeral(first, expected)
        replace(index, col, col + digits, number)
        digits = #number
      end
      move = {
        index = index,
        old = content_col(item, item.digits),
        new = content_col(item, digits),
        typed = false,
      }
      expected = expected + 1
    end
  end
  keep_inside(lines, move, #lines, first.quote, replace)
end

---Number the ordered items of the list after row `row` of `buf`, which holds a new ordered item, see
---number_items(). The changes are written together: many of them are one edit (lua/rubric/write.lua).
---@param buf integer
---@param row integer 0-based
---@param source rubric.continue.Item the item that the lines after the new one were in
local function renumber(buf, row, source)
  local lines = vim.api.nvim_buf_get_lines(buf, row, -1, false)
  -- In the order of their rows. Each row has one edit: a line in an item is none of the items numbered.
  ---@type rubric.write.Row[]
  local changes = {}
  ---@type table<integer, rubric.write.Edit>
  local edits = {}
  number_items(lines, source, function(index, col, end_col, text)
    local line = lines[index]
    lines[index] = line:sub(1, col) .. text .. line:sub(end_col + 1)
    local edit = { col = col, end_col = end_col, text = text }
    local item_row = row + index - 1
    edits[item_row] = edit
    changes[#changes + 1] = { row = item_row, text = lines[index], edits = { edit } }
  end)
  -- As Neovim moves a cursor in an edit: after the changed text it stays on its character, on a digit
  -- it stays at its column, or goes to the last digit when the number gets shorter than that.
  require("rubric.write").write(buf, { changes }, function(cursor_row, col)
    local edit = edits[cursor_row]
    if col >= edit.end_col then
      return col + #edit.text - (edit.end_col - edit.col)
    end
    local text_end_col = edit.col + #edit.text
    return col > text_end_col and text_end_col - 1 or col
  end)
end

---The item that the list of `item`, on row `row` of `buf`, is nested in: the nearest list item
---above with less indentation, in the same quote.
---@param buf integer
---@param row integer 0-based
---@param item rubric.continue.Item
---@return rubric.continue.Item|nil parent nil for an item of a top-level list
local function find_parent(buf, row, item)
  if item.indent == 0 then
    return nil
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, row, false)
  for index = #lines, 1, -1 do
    local line = lines[index]
    -- A quote in an item is a line of the item: only the `>` around the list are read.
    local at = shape(line, item.quote)
    -- Blank lines, the items of the same list and their lines are passed over.
    if at.pos <= #line then
      if at.quote ~= item.quote then
        return nil
      end
      if at.indent < item.indent then
        local parent = parse(line)
        return parent and parent.list and parent.quote == item.quote and parent or nil
      end
    end
  end
  return nil
end

---@param buf integer
---@param row integer 0-based
---@return string|nil line nil outside the buffer
local function line_at(buf, row)
  return row >= 0 and vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or nil
end

---The last row of the text of `item`, whose marker is on row `row` of `buf`: that of the last
---wrapped line, or `row`. The wrapped lines are indented deeper than the marker and follow it
---with no blank line between. The text ends at a line of another kind: a nested item, a quote, a
---code block, a heading, a table, HTML or math.
---@param buf integer
---@param row integer 0-based
---@param item rubric.continue.Item a list item
---@return integer last 0-based
local function text_end(buf, row, item)
  local own_text = (line_at(buf, row) or ""):sub(item.text_col + 1)
  if is_verbatim(own_text) then
    return row
  end
  local content = content_col(item, item.digits)
  -- The text belongs to the innermost item on the line (`- 1. a`).
  local nested = false
  local inner_text = own_text
  local inner = not item.task and parse((" "):rep(content) .. inner_text) or nil
  while inner and inner.list and inner.quote == 0 do
    nested = true
    content = content_col(inner, inner.digits)
    inner_text = inner_text:sub(inner.text_col - inner.indent + 1)
    inner = not inner.task and parse((" "):rep(content) .. inner_text) or nil
  end
  local paragraph = has_paragraph(own_text)
  local last = row
  local line = line_at(buf, last + 1)
  while line do
    local at = shape(line, item.quote)
    if at.quote ~= item.quote or at.pos > #line or at.indent <= item.indent then
      break
    end
    local text = line:sub(at.pos)
    -- With less indentation than the text of the item, `---` is a thematic break and `===` is text.
    local inside = at.indent >= content
    if inside and (text:find("^=+[ \t]*$") or text:find("^%-%-+[ \t]*$")) then
      -- The underline of a heading: the lines above it are the heading.
      return row
    elseif text:find("^[|: \t-]+$") and text:find("|", 1, true) and text:find("-", 1, true) then
      -- The delimiter row of a table: the line above it is the header.
      return math.max(row, last - 1)
    elseif not is_wrapped(text, paragraph and inside and not nested) then
      break
    end
    paragraph = true
    last = last + 1
    line = line_at(buf, last + 1)
  end
  return last
end

---The item or quote line that a line of the buffer belongs to.
---@class rubric.continue.Place
---@field item rubric.continue.Item
---@field first integer the row (0-based) of its marker
---@field last integer the row of the last line of its text
---@field text_col integer column (0-based, in bytes) where the text of the line starts
---@field empty boolean the line is an empty item or an empty line of a quote

---Find the item of a line. The lines are read from the top of the block of indented lines around it,
---as what a line is depends on the ones above: `1984. was` is text below text, else an item.
---@param buf integer
---@param row integer 0-based
---@return rubric.continue.Place|nil place nil when the line is not in the text of an item or quote
local function find_place(buf, row)
  local line = line_at(buf, row) or ""
  local at = shape(line)
  if at.pos > #line and at.quote == 0 then
    return nil
  end
  local top = row
  local indent = at.pos <= #line and at.indent or 0
  while indent > 0 do
    local above = line_at(buf, top - 1)
    local above_at = above and shape(above)
    if not above or not above_at or above_at.quote ~= at.quote or above_at.pos > #above then
      break
    end
    top = top - 1
    indent = above_at.indent
  end
  while top <= row do
    local item = parse(line_at(buf, top) or "")
    local last = top
    if item and item.list then
      last = text_end(buf, top, item)
      if last >= row then
        local own = top == row
        return {
          item = item,
          first = top,
          last = last,
          text_col = own and item.text_col or at.pos - 1,
          empty = own and item.empty,
        }
      end
    end
    top = last + 1
  end
  -- A line of a quote that is in no item.
  local item = parse(line)
  return item and { item = item, first = row, last = row, text_col = item.text_col, empty = item.empty } or nil
end

---Enter on an empty item: no new line. A nested item becomes an item of the list around it,
---another item loses its marker, and an empty line of a quote loses one `>`.
---@param buf integer
---@param row integer 0-based
---@param line string
---@param item rubric.continue.Item
local function end_item(buf, row, line, item)
  local text
  local parent ---@type rubric.continue.Item|nil
  if not item.list then
    text = item.prefix:gsub(">[ \t]*$", "")
  else
    parent = find_parent(buf, row, item)
    if parent then
      text = parent.prefix .. next_marker(parent, 1, item.task)
    else
      text = item.prefix
    end
  end
  -- Only indentation is left: the line is empty, as after Enter on an indented empty line.
  if not text:find("%S") then
    text = ""
  end
  vim.api.nvim_buf_set_text(buf, row, 0, row, #line, { text })
  vim.api.nvim_win_set_cursor(0, { row + 1, #text })
  if parent and parent.number then
    renumber(buf, row, parent)
  end
end

---Enter in the text of an item: the text after the cursor becomes the next item, with the lines of
---the item below it.
---@param buf integer
---@param row integer 0-based
---@param col integer the cursor's column, 0-based
---@param line string
---@param place rubric.continue.Place
local function split(buf, row, col, line, place)
  local item = place.item
  local rest = line:sub(col + 1):gsub("^[ \t]+", "")
  local head = item.prefix .. (item.list and next_marker(item, 1, item.task) or "")
  local new_row = row + 1
  if row > place.first and col == place.text_col then
    -- All of a wrapped line moves: it becomes the item, and no line with only indentation stays.
    new_row = row
    vim.api.nvim_buf_set_text(buf, row, 0, row, #line, { head .. rest })
  else
    vim.api.nvim_buf_set_text(buf, row, col, row, #line, { "", head .. rest })
  end
  vim.api.nvim_win_set_cursor(0, { new_row + 1, #head })
  if item.number then
    renumber(buf, new_row, item)
  end
end

---Feed CTRL-], which expands the abbreviation before the cursor as a typed key does, and then have
---the Ex command `run` done. The abbreviation may read the key that triggered it, with getchar()
---(`Eatchar()` in |abbreviations|). It must not get a part of that command, or the rest would be
---typed as text: a second CTRL-] is there to be read. It does nothing when the abbreviation returns
---it as text to insert. Unread it would act as a key of its own (expand again, or jump to a tag
---after an abbreviation that ends Insert mode), so it is then the start of a mapping that does
---`run`. The mappings are global and in all these modes: the abbreviation may change mode and
---buffer. Each helper has its own: the abbreviation may press the key of another one.
---@param name string the helper's key in the `keymaps` option
---@param run string an Ex command
function M.expand(name, run)
  local plug = ("<Plug>(rubric-expanded-%s)"):format(name)
  local lhs = { plug, "<C-]>" .. plug }
  local modes = { "", "!" }
  for _, mode in ipairs(modes) do
    for _, keys in ipairs(lhs) do
      vim.api.nvim_set_keymap(mode, keys, "<Cmd>" .. run .. "<CR>", { noremap = true, silent = true })
    end
  end
  -- They would make a typed CTRL-] wait for more keys. SafeState comes when no key is left to
  -- read, also after an error in the abbreviation, which drops the keys.
  vim.api.nvim_create_autocmd("SafeState", {
    group = vim.api.nvim_create_augroup("rubric.expanded." .. name, { clear = true }),
    once = true,
    desc = "rubric.nvim: remove the mappings that follow an expanded abbreviation",
    callback = function()
      for _, mode in ipairs(modes) do
        for _, keys in ipairs(lhs) do
          pcall(vim.api.nvim_del_keymap, mode, keys)
        end
      end
    end,
  })
  -- Each is put before the ones already fed.
  vim.api.nvim_feedkeys(vim.keycode("<C-]>" .. plug), "im", false)
  vim.api.nvim_feedkeys(vim.keycode("<C-]>"), "in", false)
end

---Enter in Insert mode: the right side of `<Plug>(rubric-list-enter)`. Continues the list item
---or quote of the cursor line, also from a wrapped line of the item. The key does what it does without rubric when an entry of the
---popup menu is selected, outside Insert mode (Replace mode has the same mappings), after CTRL-X,
---in a prompt buffer, on a line that is in no item or quote, in a fenced code block, and with the
---cursor before the text of the line.
---@param step? string a later run, which enter() feeds itself. "closed": the popup menu was
---closed; "expanded": the abbreviation before the cursor is expanded too
function M.enter(step)
  local keymaps = require("rubric.keymaps")
  local buf = vim.api.nvim_get_current_buf()
  local mode = vim.api.nvim_get_mode().mode
  -- "ic": a completion, with the popup menu or without one, as CTRL-N with one match.
  local insert = mode == "i" or mode == "ic"
  local menu = vim.fn.pumvisible() == 1
  -- Enter accepts the selected entry of the menu. With none selected there is nothing to accept.
  local accepts = menu and (step ~= nil or vim.fn.complete_info({ "selected" }).selected ~= -1)
  -- In a prompt buffer Enter submits the line, whatever it reads as.
  if not insert or accepts or not vim.bo[buf].modifiable or vim.bo[buf].buftype == "prompt" then
    keymaps.fallback("list_enter")
    return
  end
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1] - 1, cursor[2]
  local line = vim.api.nvim_get_current_line()
  local place = find_place(buf, row)
  if not place or (col < place.text_col and not place.empty) or in_fence(buf, row) then
    keymaps.fallback("list_enter")
    return
  end
  -- A typed Enter expands the abbreviation before the cursor, a mapping of it does not. Have
  -- CTRL-] do that first, then run again: the line may have changed. The second run is told so
  -- by its argument: when the keys are dropped (an error in the abbreviation), nothing is left
  -- behind. During a completion CTRL-] is not fed: the word before the cursor was not typed.
  -- Without an abbreviation nothing is fed: keys in the typeahead can be read by something else.
  -- With the menu open, CTRL-Y closes it first and keeps the text as it is: none of its entries
  -- is selected.
  if menu then
    local keys = "<C-y><Cmd>lua require('rubric.continue').enter('closed')<CR>"
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), "in", false)
    return
  end
  if step ~= "expanded" and mode == "i" and M.abbreviated(line, col) then
    M.expand("list_enter", "lua require('rubric.continue').enter('expanded')")
    return
  end
  if place.empty then
    end_item(buf, row, line, place.item)
  else
    split(buf, row, col, line, place)
  end
end

---The item or quote of the cursor line that `o` and `O` continue.
---@return rubric.continue.Place|nil place nil on a closed fold, in a prompt buffer, in a fenced code
---block and on another line
local function continued_place()
  local buf = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  if vim.bo[buf].buftype == "prompt" or vim.fn.foldclosed(row) ~= -1 then
    return nil
  end
  local place = find_place(buf, row - 1)
  return place and not in_fence(buf, row - 1) and place or nil
end

---The key was pressed, and its motion() did not run yet: the next one is not a repeat.
local pressed = false

---The buffer the helper ran in last, when nothing else tells that its keys are in use there.
---@type integer|nil
local last_buf

---Whether the helper `name` is in use in `buf`: rubric renders the buffer, or a mapping leads to
---the helper's `<Plug>`.
---@param name string the helper's key in the `keymaps` option
---@param buf integer the current buffer
---@return boolean
local function in_use(name, buf)
  local plug = require("rubric.keymaps").helpers[name].plug
  return require("rubric.attach").is_enabled(buf) or vim.fn.hasmapto(plug, "n") == 1
end

---`o` (`above` false) or `O` in Normal mode: the right side of `<Plug>(rubric-list-below)` and
---`<Plug>(rubric-list-above)`. The key does what it does without rubric with a count, on a
---closed fold, in a prompt buffer, on a line that is in no item or quote, and in a fenced
---code block.
---@param name string the helper's key in the `keymaps` option
---@param above boolean
local function open(name, above)
  local buf = vim.api.nvim_get_current_buf()
  if vim.v.count > 0 or not vim.bo[buf].modifiable or not continued_place() then
    require("rubric.keymaps").fallback(name)
    return
  end
  pressed = true
  -- A mapping may call the `<Plug>` from a function, which in_use() cannot see.
  last_buf = not in_use(name, buf) and buf or nil
  -- `c` with a command as its motion is what makes `.` repeat the new line: Vim runs the command
  -- again, then types the text. As the one Normal mode command of CTRL-O, the key is followed by
  -- Insert mode again, where the keys are read: that one is left first, or the `c` would be text.
  local leave = vim.api.nvim_get_mode().mode:sub(1, 2) == "ni" and "<Esc>" or ""
  local keys = ('%s"_c<Cmd>lua require("rubric.continue").motion(%s)<CR>'):format(leave, tostring(above))
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), "in", false)
end

---Add an empty item below the text of the item of the cursor line, or above the item, and put the
---cursor at its end.
---@param place rubric.continue.Place the place of the cursor line
---@param above boolean
---@param tail string text to add after the marker
local function add_item(place, above, tail)
  local item = place.item
  local buf = vim.api.nvim_get_current_buf()
  local text = item.prefix .. (item.list and next_marker(item, above and 0 or 1, item.task) or "") .. tail
  -- Above: the new item takes the number of the item of the cursor line, which gets the next.
  local row = above and place.first or place.last + 1
  vim.api.nvim_buf_set_lines(buf, row, row, false, { text })
  -- Insert mode has not started yet: without "onemore" the cursor stops before the last character.
  local scope = { scope = "local", win = 0 }
  local virtualedit = vim.api.nvim_get_option_value("virtualedit", scope)
  vim.api.nvim_set_option_value("virtualedit", "onemore", scope)
  vim.api.nvim_win_set_cursor(0, { row + 1, #text })
  vim.api.nvim_set_option_value("virtualedit", virtualedit, scope)
  if item.number then
    renumber(buf, row, item)
  end
end

---Whether no autocommand of InsertEnter would run now: 'eventignore' or 'eventignorewin' has it,
---or an autocommand is running, which starts no others.
---@return boolean
local function insert_enter_ignored()
  if vim.fn.expand("<amatch>") ~= "" or vim.fn.expand("<abuf>") ~= "" then
    return true
  end
  local values = vim.go.eventignore
  if vim.fn.exists("+eventignorewin") == 1 then
    values = values .. "," .. vim.wo.eventignorewin
  end
  values = values:lower()
  return values:find("insertenter", 1, true) ~= nil or values:find("all", 1, true) ~= nil
end

---Run `callback` once, when the repeated insert has ended.
---@param callback fun()
local function after_repeat(callback)
  local id
  local function run()
    if id then
      pcall(vim.api.nvim_del_autocmd, id)
      id = nil
      callback()
    end
  end
  id = vim.api.nvim_create_autocmd("InsertLeave", {
    desc = "rubric.nvim: clean up after a repeated list continuation",
    callback = run,
  })
  -- InsertLeave may be ignored, or the `c` fail. A repeat reads no typed keys, so it is over then.
  vim.schedule(run)
end

---Keep the Backspace, CTRL-W and CTRL-U of a repeated insert in its line. They were typed after
---the marker of another line: a shorter one, or none, would have them join the line to the one
---above and delete the text there.
local function guard_backspace()
  local backspace = vim.go.backspace
  if not (backspace:find("eol", 1, true) or backspace:find("[123]")) then
    return
  end
  vim.go.backspace = "indent,start"
  after_repeat(function()
    vim.go.backspace = backspace
  end)
end

---The last Visual selection of the current buffer, to put back after another one.
---@return fun() restore
local function keep_selection()
  local buf = vim.api.nvim_get_current_buf()
  local first = vim.api.nvim_buf_get_mark(buf, "<")
  local last = vim.api.nvim_buf_get_mark(buf, ">")
  local kind = vim.fn.visualmode()
  return function()
    if kind == "" or first[1] == 0 or vim.api.nvim_get_current_buf() ~= buf or vim.api.nvim_get_mode().mode ~= "n" then
      return
    end
    local view = vim.fn.winsaveview()
    -- The marks alone would leave the kind of the selection (`V`) behind.
    pcall(function()
      vim.api.nvim_win_set_cursor(0, first)
      vim.cmd("noautocmd normal! " .. kind)
      vim.api.nvim_win_set_cursor(0, last)
      vim.cmd("noautocmd normal! \27")
      vim.api.nvim_buf_set_mark(buf, "<", first[1], first[2], {})
      vim.api.nvim_buf_set_mark(buf, ">", last[1], last[2], {})
    end)
    vim.fn.winrestview(view)
  end
end

---Add the line of the built-in `o` or `O`, for a repeat where the helper has nothing to do, and
---select the character in it that the `c` replaces.
---@param above boolean
local function add_plain(above)
  vim.cmd("noautocmd normal! " .. (above and "O" or "o") .. "x")
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local restore = keep_selection()
  vim.cmd("noautocmd normal! v")
  after_repeat(function()
    -- As the built-in keys, leave no indentation in a line that got no text.
    if vim.api.nvim_win_get_cursor(0)[1] == row and vim.api.nvim_get_current_line():find("^[ \t]+$") then
      vim.api.nvim_set_current_line("")
    end
    restore()
  end)
end

---The motion of the `c` that below() and above() feed, run again by `.`. It makes the `c` start
---Insert mode on a new line, in one of two ways:
--- - On an item or quote the cursor stays, so that `c` deletes nothing, and the start of Insert
---   mode adds the line. This leaves the last Visual selection (`gv`) alone.
--- - Where that cannot work (InsertEnter is ignored, or "E" in 'cpoptions' makes a `c` of nothing
---   fail) the line is added here, with a character more, which is selected for `c` to replace.
---   So is the line of the built-in `o` or `O`, on a repeat where the helper has nothing to do.
---@param above boolean
function M.motion(above)
  local repeated = not pressed
  pressed = false
  local buf = vim.api.nvim_get_current_buf()
  if not vim.bo[buf].modifiable then
    -- An error drops the `c`. Without it the text of the last change would be lost for `.`.
    vim.api.nvim_echo({ { "E21: Cannot make changes, 'modifiable' is off" } }, true, { err = true })
    return
  end
  if repeated then
    guard_backspace()
  end
  local name = above and "list_above" or "list_below"
  local place = (buf == last_buf or in_use(name, buf)) and continued_place() or nil
  if not place then
    add_plain(above)
    return
  end
  if insert_enter_ignored() or vim.go.cpoptions:find("E", 1, true) then
    add_item(place, above, "x")
    vim.api.nvim_win_set_cursor(0, { vim.api.nvim_win_get_cursor(0)[1], #vim.api.nvim_get_current_line() - 1 })
    vim.cmd("noautocmd normal! v")
    return
  end

  local id = vim.api.nvim_create_autocmd("InsertEnter", {
    once = true,
    desc = "rubric.nvim: add the line of a list continuation",
    callback = function()
      add_item(place, above, "")
      -- Without it Vim puts the cursor back, see |InsertEnter|.
      vim.v.char = "x"
    end,
  })
  -- When `c` failed, the next start of Insert mode is another command's.
  vim.schedule(function()
    pcall(vim.api.nvim_del_autocmd, id)
  end)
end

---The right side of `<Plug>(rubric-list-below)`: start a new item below the item
---of the cursor line.
function M.below()
  open("list_below", false)
end

---The right side of `<Plug>(rubric-list-above)`: start a new item above the item
---of the cursor line.
function M.above()
  open("list_above", true)
end

return M
