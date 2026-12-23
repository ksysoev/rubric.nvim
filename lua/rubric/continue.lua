---@brief List continuation: `<Plug>(rubric-list-enter)`, `<Plug>(rubric-list-below)` and
--- `<Plug>(rubric-list-above)`. Enter in Insert mode and `o` / `O` in Normal mode start the next
--- list item or block quote line, Enter on an empty item ends the list or moves it one level out,
--- and the ordered items after a new one are renumbered. Like the checkbox toggle, it reads the
--- lines of the buffer by pattern, not the tree-sitter tree: the parse can be behind the text.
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
  local indent = width(line:sub(from, pos - 1))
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
local function abbreviated(line, col)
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

---Number the ordered items of the list after row `row` of `buf`, which holds an ordered item,
---on from its number. Blank lines and the lines in the items (nested items, quotes) are skipped;
---the list ends at any other line.
---@param buf integer
---@param row integer 0-based
local function renumber(buf, row)
  local lines = vim.api.nvim_buf_get_lines(buf, row, -1, false)
  local first = parse(lines[1] or "")
  if not first or not first.number then
    return
  end
  local expected = first.number + 1
  for offset = 2, #lines do
    local line = lines[offset]
    -- A quote in an item is a line of the item: only the `>` around the list are read.
    local at = shape(line, first.quote)
    if at.pos <= #line and (at.quote ~= first.quote or at.indent <= first.indent) then
      local item = parse(line)
      local sibling = item and item.number and item.quote == first.quote and item.indent == first.indent
      if not item or not sibling or item.delim ~= first.delim then
        return
      end
      if item.number ~= expected then
        -- Only the digits change, so the marks on the rest of the line stay.
        local col = #item.prefix
        vim.api.nvim_buf_set_text(
          buf,
          row + offset - 1,
          col,
          row + offset - 1,
          col + item.digits,
          { numeral(first, expected) }
        )
      end
      expected = expected + 1
    end
  end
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

---Enter on an empty item: no new line. A nested item becomes an item of the list around it,
---another item loses its marker, and an empty line of a quote loses one `>`.
---@param buf integer
---@param row integer 0-based
---@param line string
---@param item rubric.continue.Item
local function end_item(buf, row, line, item)
  local text
  local ordered = false
  if not item.list then
    text = item.prefix:gsub(">[ \t]*$", "")
  else
    local parent = find_parent(buf, row, item)
    if parent then
      text = parent.prefix .. next_marker(parent, 1, item.task)
      ordered = parent.number ~= nil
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
  if ordered then
    renumber(buf, row)
  end
end

---Enter in the text of an item: the text after the cursor becomes the next item.
---@param buf integer
---@param row integer 0-based
---@param col integer the cursor's column, 0-based
---@param line string
---@param item rubric.continue.Item
local function split(buf, row, col, line, item)
  local rest = line:sub(col + 1):gsub("^[ \t]+", "")
  local head = item.prefix .. (item.list and next_marker(item, 1, item.task) or "")
  vim.api.nvim_buf_set_text(buf, row, col, row, #line, { "", head .. rest })
  vim.api.nvim_win_set_cursor(0, { row + 2, #head })
  if item.number then
    renumber(buf, row + 1)
  end
end

---Enter in Insert mode: the right side of `<Plug>(rubric-list-enter)`. Continues the list item
---or quote of the cursor line. The key does what it does without rubric when an entry of the
---popup menu is selected, outside Insert mode (Replace mode has the same mappings), after CTRL-X,
---in a prompt buffer, on a line that is no item or quote, in a fenced code block, and with the
---cursor before the text of an item.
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
  local item = parse(line)
  if not item or (col < item.text_col and not item.empty) or in_fence(buf, row) then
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
  local keys
  if menu then
    keys = "<C-y><Cmd>lua require('rubric.continue').enter('closed')<CR>"
  elseif step ~= "expanded" and mode == "i" and abbreviated(line, col) then
    keys = "<C-]><Cmd>lua require('rubric.continue').enter('expanded')<CR>"
  end
  if keys then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), "in", false)
    return
  end
  if item.empty then
    end_item(buf, row, line, item)
  else
    split(buf, row, col, line, item)
  end
end

---The item or quote of the cursor line that `o` and `O` continue.
---@return rubric.continue.Item|nil item nil on a closed fold, in a prompt buffer, in a fenced code
---block and on another line
local function continued_item()
  local buf = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  if vim.bo[buf].buftype == "prompt" or vim.fn.foldclosed(row) ~= -1 then
    return nil
  end
  local item = parse(vim.api.nvim_get_current_line())
  return item and not in_fence(buf, row - 1) and item or nil
end

---The buffer `o` or `O` last continued a list in.
---@type integer|nil
local last_buf

---`o` (`above` false) or `O` in Normal mode: the right side of `<Plug>(rubric-list-below)` and
---`<Plug>(rubric-list-above)`. The key does what it does without rubric with a count, on a
---closed fold, in a prompt buffer, on a line that is no item or quote, and in a fenced code
---block.
---@param name string the helper's key in the `keymaps` option
---@param above boolean
local function open(name, above)
  local buf = vim.api.nvim_get_current_buf()
  if vim.v.count > 0 or not vim.bo[buf].modifiable or not continued_item() then
    require("rubric.keymaps").fallback(name)
    return
  end
  last_buf = buf
  -- `c` with a command as its motion is what makes `.` repeat the new line: Vim runs the command
  -- again, then types the text. As the one Normal mode command of CTRL-O, the key is followed by
  -- Insert mode again, where the keys are read: that one is left first, or the `c` would be text.
  local leave = vim.api.nvim_get_mode().mode:sub(1, 2) == "ni" and "<Esc>" or ""
  local keys = ('%s"_c<Cmd>lua require("rubric.continue").motion(%s)<CR>'):format(leave, tostring(above))
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, true, true), "in", false)
end

---Add an empty item below the cursor line, or above it, and put the cursor at its end.
---@param item rubric.continue.Item the item of the cursor line
---@param above boolean
---@param tail string text to add after the marker
local function add_item(item, above, tail)
  local buf = vim.api.nvim_get_current_buf()
  local text = item.prefix .. (item.list and next_marker(item, above and 0 or 1, item.task) or "") .. tail
  -- Above: the new item takes the number of the item of the cursor line, which gets the next.
  local row = vim.api.nvim_win_get_cursor(0)[1] - (above and 1 or 0)
  vim.api.nvim_buf_set_lines(buf, row, row, false, { text })
  -- Insert mode has not started yet: without "onemore" the cursor stops before the last character.
  local scope = { scope = "local", win = 0 }
  local virtualedit = vim.api.nvim_get_option_value("virtualedit", scope)
  vim.api.nvim_set_option_value("virtualedit", "onemore", scope)
  vim.api.nvim_win_set_cursor(0, { row + 1, #text })
  vim.api.nvim_set_option_value("virtualedit", virtualedit, scope)
  if item.number then
    renumber(buf, row)
  end
end

---Whether 'eventignore' or 'eventignorewin' keeps the autocommands of InsertEnter from running.
---@return boolean
local function insert_enter_ignored()
  local values = vim.go.eventignore
  if vim.fn.exists("+eventignorewin") == 1 then
    values = values .. "," .. vim.wo.eventignorewin
  end
  values = values:lower()
  return values:find("insertenter", 1, true) ~= nil or values:find("all", 1, true) ~= nil
end

---Whether the keys of the helper `name` are in use in the current buffer: a mapping leads to its
---`<Plug>`, or it is the buffer the helper ran in last (a mapping may call it from a function).
---@param name string the helper's key in the `keymaps` option
---@return boolean
local function in_use(name)
  local plug = require("rubric.keymaps").helpers[name].plug
  return vim.api.nvim_get_current_buf() == last_buf or vim.fn.hasmapto(plug, "n") == 1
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
  local buf = vim.api.nvim_get_current_buf()
  if not vim.bo[buf].modifiable then
    -- An error drops the `c`. Without it the text of the last change would be lost for `.`.
    vim.api.nvim_echo({ { "E21: Cannot make changes, 'modifiable' is off" } }, true, { err = true })
    return
  end
  local name = above and "list_above" or "list_below"
  local item = in_use(name) and continued_item() or nil
  if not item then
    vim.cmd("noautocmd normal! " .. (above and "O" or "o") .. "x")
    vim.cmd("normal! v")
    return
  end
  if insert_enter_ignored() or vim.go.cpoptions:find("E", 1, true) then
    add_item(item, above, "x")
    vim.api.nvim_win_set_cursor(0, { vim.api.nvim_win_get_cursor(0)[1], #vim.api.nvim_get_current_line() - 1 })
    vim.cmd("normal! v")
    return
  end

  local id = vim.api.nvim_create_autocmd("InsertEnter", {
    once = true,
    desc = "rubric.nvim: add the line of a list continuation",
    callback = function()
      add_item(item, above, "")
      -- Without it Vim puts the cursor back, see |InsertEnter|.
      vim.v.char = "x"
    end,
  })
  -- When `c` failed, the next start of Insert mode is another command's.
  vim.schedule(function()
    pcall(vim.api.nvim_del_autocmd, id)
  end)
end

---The right side of `<Plug>(rubric-list-below)`: start a new item below the cursor line.
function M.below()
  open("list_below", false)
end

---The right side of `<Plug>(rubric-list-above)`: start a new item above the cursor line.
function M.above()
  open("list_above", true)
end

return M
