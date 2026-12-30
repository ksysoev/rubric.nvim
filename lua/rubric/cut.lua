---@brief Cutting what is wider than its window: rows of virtual text cut to a range of screen
--- columns, and the scroll bar that shows which part of them is seen. It knows nothing of tables,
--- buffers or extmarks: lua/rubric/scroll.lua places what is made here.

local M = {}

---A piece of virtual text: its text, and its highlight group or groups (the last one wins).
---@alias rubric.cut.Chunk { [1]: string, [2]: (string|string[])? }

---The part of a drawing that is seen.
---@class rubric.cut.View
---@field offset integer screen columns scrolled away on the left
---@field width integer screen columns seen
---@field total integer screen columns of the whole drawing

---What a cut edge and the parts of the bar are drawn with: one screen column each.
---@class rubric.cut.Symbols
---@field cut_left string
---@field cut_right string
---@field arrow_left string
---@field arrow_right string
---@field track string
---@field thumb string

---@type rubric.cut.Symbols
local SYMBOLS =
  { cut_left = "…", cut_right = "…", arrow_left = "◂", arrow_right = "▸", track = "─", thumb = "━" }

-- In place of these while one of them is not one column wide ('ambiwidth' "double", setcellwidths()).
---@type rubric.cut.Symbols
local ASCII_SYMBOLS = { cut_left = "<", cut_right = ">", arrow_left = "<", arrow_right = ">", track = "-", thumb = "=" }

---@return rubric.cut.Symbols
local function symbols()
  for _, symbol in pairs(SYMBOLS) do
    if vim.api.nvim_strwidth(symbol) ~= 1 then
      return ASCII_SYMBOLS
    end
  end
  return SYMBOLS
end

---Add `text` to `chunks`, to the last one when that has the same highlight.
---@param chunks rubric.cut.Chunk[]
---@param text string
---@param highlight string|string[]|nil
local function append(chunks, text, highlight)
  local last = chunks[#chunks]
  if last and vim.deep_equal(last[2], highlight) then
    last[1] = last[1] .. text
  elseif text ~= "" then
    chunks[#chunks + 1] = { text, highlight }
  end
end

---The screen columns `chunks` take.
---@param chunks rubric.cut.Chunk[]
---@return integer
function M.width(chunks)
  local width = 0
  for _, chunk in ipairs(chunks) do
    width = width + vim.api.nvim_strwidth(chunk[1])
  end
  return width
end

---The marks of a line, sorted by what they do.
---@class rubric.cut.Marks
---@field inline table<integer, rubric.cut.Chunk[]> by column: the virtual text shown before it
---@field overlays table<integer, rubric.cut.Chunk[]> by column: the virtual text shown over it
---@field hidden table<integer, { col: integer, opts: vim.api.keyset.set_extmark }> by column: the conceal over it
---@field highlights { from: integer, to: integer, group: string }[] in placing order

---@param marks { [1]: integer, [2]: vim.api.keyset.set_extmark }[]
---@return rubric.cut.Marks
local function sort_marks(marks)
  ---@type rubric.cut.Marks
  local sorted = { inline = {}, overlays = {}, hidden = {}, highlights = {} }
  for _, mark in ipairs(marks) do
    local col, opts = mark[1], mark[2]
    if opts.virt_text then
      if opts.virt_text_pos == "overlay" then
        sorted.overlays[col] = opts.virt_text --[[@as rubric.cut.Chunk[] ]]
      else
        sorted.inline[col] = vim.list_extend(sorted.inline[col] or {}, opts.virt_text)
      end
    elseif opts.conceal then
      for at = col, opts.end_col - 1 do
        sorted.hidden[at] = { col = col, opts = opts }
      end
    elseif opts.hl_group and opts.hl_group ~= "" then
      sorted.highlights[#sorted.highlights + 1] = { from = col, to = opts.end_col, group = opts.hl_group }
    end
  end
  return sorted
end

---The groups of the highlights over the column `col`: nil, one group, or a list of them.
---@param highlights { from: integer, to: integer, group: string }[]
---@param col integer
---@return string|string[]|nil
local function groups_at(highlights, col)
  local groups = {}
  for _, highlight in ipairs(highlights) do
    if highlight.from <= col and col < highlight.to then
      groups[#groups + 1] = highlight.group
    end
  end
  if #groups <= 1 then
    return groups[1]
  end
  return groups
end

---The bytes `from` to `to` (exclusive) of `line` as virtual text that looks as the line does with
---`marks`: concealed text is left out, inline virtual text (also the one at `to`) and overlays are
---in their places, and the text has its highlights. A tab is blank, and another control character
---as Neovim shows it.
---@param line string
---@param from integer
---@param to integer
---@param marks { [1]: integer, [2]: vim.api.keyset.set_extmark }[] in placing order
---@return rubric.cut.Chunk[]
function M.compose(line, from, to, marks)
  local sorted = sort_marks(marks)
  ---@type rubric.cut.Chunk[]
  local chunks = {}
  -- `covered` is how many columns of the text to come an overlay stands on.
  local column, covered = 0, 0
  ---@param added rubric.cut.Chunk[]|nil
  local function add(added)
    for _, chunk in ipairs(added or {}) do
      append(chunks, chunk[1], chunk[2])
      column = column + vim.api.nvim_strwidth(chunk[1])
    end
  end
  local text = line:sub(from + 1, to)
  local positions = vim.str_utf_pos(text)
  for index, start in ipairs(positions) do
    local col = from + start - 1
    add(sorted.inline[col])
    if sorted.overlays[col] then
      add(sorted.overlays[col])
      covered = M.width(sorted.overlays[col])
    end
    local hidden = sorted.hidden[col]
    if hidden then
      if hidden.col == col then
        add({ { hidden.opts.conceal, hidden.opts.hl_group } })
      end
    else
      local char = text:sub(start, (positions[index + 1] or #text + 1) - 1)
      if char == "\t" then
        char = (" "):rep(require("rubric.util").display_width(char, column))
      elseif char:find("%c") then
        char = vim.fn.strtrans(char)
      end
      local width = vim.api.nvim_strwidth(char)
      if covered > 0 then
        char = (" "):rep(width - covered)
        covered = math.max(covered - width, 0)
      end
      add({ { char, groups_at(sorted.highlights, col) } })
    end
  end
  add(sorted.inline[to])
  return chunks
end

---The screen columns `from` to `from + width` (exclusive) of `chunks`. A wide character with one
---half outside of them is blank, and what is too short is filled up: the result is always `width`
---columns wide.
---@param chunks rubric.cut.Chunk[]
---@param from integer
---@param width integer
---@return rubric.cut.Chunk[]
function M.slice(chunks, from, width)
  ---@type rubric.cut.Chunk[]
  local cut = {}
  local to, column = from + width, 0
  for _, chunk in ipairs(chunks) do
    local text = chunk[1]
    if column >= to then
      break
    elseif not text:find("[\128-\255]") then
      append(cut, text:sub(math.max(from - column, 0) + 1, to - column), chunk[2])
      column = column + #text
    else
      -- With its composing characters, a character is one item.
      for _, char in ipairs(vim.fn.split(text, [[\zs]])) do
        local char_width = vim.api.nvim_strwidth(char)
        local seen = math.min(column + char_width, to) - math.max(column, from)
        if seen == char_width and column >= from then
          append(cut, char, chunk[2])
        elseif seen > 0 then
          append(cut, (" "):rep(seen), chunk[2])
        end
        column = column + char_width
      end
    end
  end
  local missing = width - M.width(cut)
  if missing > 0 then
    append(cut, (" "):rep(missing))
  end
  return cut
end

---A row of a drawing cut to `view`. Each edge that is cut shows a `…` in its outermost column.
---@param chunks rubric.cut.Chunk[] the row as a whole
---@param view rubric.cut.View
---@param highlight string highlight group of the `…`
---@return rubric.cut.Chunk[]
function M.row(chunks, view, highlight)
  local left = view.offset > 0 and 1 or 0
  local right = view.offset + view.width < view.total and 1 or 0
  local cut = M.slice(chunks, view.offset + left, view.width - left - right)
  if left > 0 then
    table.insert(cut, 1, { symbols().cut_left, highlight })
  end
  if right > 0 then
    cut[#cut + 1] = { symbols().cut_right, highlight }
  end
  return cut
end

---The thumb in the scroll bar of `view`. It is at an end of the track only when the drawing is scrolled
---to that end, where the track has room to show it.
---@param view rubric.cut.View at least 4 columns wide, and narrower than the drawing
---@return integer before the columns of the track before the thumb
---@return integer thumb those of the thumb
---@return integer free those of the track without the thumb, at least 1
function M.thumb(view)
  local track, furthest = view.width - 2, view.total - view.width
  local thumb = math.min(math.max(math.floor(track * view.width / view.total), 1), track - 1)
  local free = track - thumb
  local before = math.floor(free * view.offset / furthest + 0.5)
  if free > 1 and view.offset > 0 and view.offset < furthest then
    before = math.min(math.max(before, 1), free - 1)
  end
  return before, thumb, free
end

---The scroll bar of `view`: an arrow at each end, and between them a track with a thumb.
---@param view rubric.cut.View at least 4 columns wide, and narrower than the drawing
---@param highlight string highlight group of the arrows and the track
---@param thumb_highlight string
---@return rubric.cut.Chunk[]
function M.bar(view, highlight, thumb_highlight)
  local before, thumb, free = M.thumb(view)
  local signs = symbols()
  return {
    { signs.arrow_left .. signs.track:rep(before), highlight },
    { signs.thumb:rep(thumb), thumb_highlight },
    { signs.track:rep(free - before) .. signs.arrow_right, highlight },
  }
end

return M
