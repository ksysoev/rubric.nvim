---@brief The layout of sequence diagrams: a rubric.mermaid.Sequence in, a canvas with its
--- drawing out. The participants are boxes in a row at the top (an actor's has round corners),
--- each with a lifeline below it; the items follow from top to bottom in the order of the source:
---
---     ┌───────┐         ╭─────╮
---     │ Alice │         │ Bob │
---     └───┬───┘         ╰──┬──╯
---         │                │
---         │ Hello Bob      │
---         │───────────────►┃
---         │                ┃───┐
---         │                ┃◄──┘
---         │       Hi Alice ┃
---         │◄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┃
---         │                │
---
--- A message is a line from the lifeline of its sender to the one of its receiver, with its text
--- on the rows above it; a message of a participant to itself is a loop to the right of its
--- lifeline. The line is dotted for the arrows with two dashes, and ends with `►` (`->>`), `×`
--- (`-x`), `>` (`-)`) or nothing (`->`). A note is a box beside a lifeline or over one or two,
--- an active participant has a thick lifeline (`┃`), and a block is a frame around its items,
--- titled with its kind and text, its parts divided by dotted lines.
---
--- The columns come first: every item says how far apart two lifelines must be for it (the text
--- of a message between them, a note beside one, …), and each lifeline goes as far left as
--- those distances allow, and a cell further where the text of a message would end right
--- beside it. Then the rows: the items are placed one below the other, and a frame
--- is as wide as what it holds. The diagram is placed twice, the second time moved right by
--- what the first one had left of column 0, and then drawn: boxes, lifelines, frames, arrows
--- and text, in that order, as text stands over lines and a frame's border over a lifeline.

-- Interpreted on macOS arm64, not compiled by LuaJIT: see lua/rubric/mermaid/layout.lua.
if jit and jit.os == "OSX" and jit.arch == "arm64" then
  jit.off(true, true)
end

local Canvas = require("rubric.mermaid.canvas")

local M = {}

local strwidth = vim.api.nvim_strwidth

-- The canvas groups of the lines: lifelines pass under the lines of messages and frames.
local LIFELINES = 1
local MESSAGES = 2
-- The group of the first frame; every frame has its own.
local FRAMES = 3

-- Blank cells between the boxes of two participants, at least.
local BOX_GAP = 2
-- Cells a message of a participant to itself reaches to the right of its lifeline.
local LOOP = 4
-- Cells between the border of a frame and the outermost lifeline or box it holds.
local FRAME_PAD = 2
-- Cells a note over two participants reaches beyond their lifelines.
local OVERHANG = 2
-- Cells between a note beside a lifeline and that lifeline, the blank one included.
local NOTE_GAP = 2

---The words on the line that starts another part of a block, by the kind of the block.
---@type table<rubric.mermaid.sequence.BlockType, string>
local DIVIDER_WORDS = { alt = "else", par = "and", critical = "option" }

---What the canvas draws at the end of a message, by the head of the message; nothing for a
---message without a head.
---@type table<rubric.mermaid.sequence.Head, rubric.mermaid.canvas.Head>
local HEADS = { arrow = "arrow", cross = "cross", open = "open" }

---A participant's column.
---@class rubric.mermaid.sequence_layout.Column
---@field x integer the column of its lifeline
---@field left integer the cells of its box left of the lifeline
---@field right integer the cells of its box right of the lifeline
---@field active integer[] the rows its activations that have not ended started on
---@field thick table<integer, boolean> the rows on which it is active
---@field cuts { [1]: integer, [2]: integer }[] the first and last row of each note over its lifeline

---Two lifelines that must be `width` columns apart at least: `cols[to].x - cols[from].x`.
---@class rubric.mermaid.sequence_layout.Distance
---@field from integer the index of the left participant
---@field to integer the index of the right one
---@field width integer

---A line of the text of a message between two lifelines that have others between them. It
---starts beside the sender, so it may end right beside one of those: `place_columns()` keeps
---them a cell apart.
---@class rubric.mermaid.sequence_layout.Span
---@field from integer the index of the left participant
---@field to integer the index of the right one
---@field width integer the width of the line
---@field leftward boolean whether the message goes to the left: the line then ends at `to`

---A box to draw: a note.
---@class rubric.mermaid.sequence_layout.Box
---@field x integer
---@field y integer
---@field width integer
---@field height integer
---@field text string[]

---A frame to draw.
---@class rubric.mermaid.sequence_layout.Frame
---@field x integer
---@field y integer
---@field width integer
---@field height integer
---@field title string
---@field dividers { y: integer, label: string }[] the lines between its parts

---The line of a message to draw.
---@class rubric.mermaid.sequence_layout.Arrow
---@field from integer the column of the sender's lifeline
---@field to integer the column of the receiver's; the same for a message to itself
---@field y integer its row; the first of two for a message to itself
---@field style rubric.mermaid.sequence.Style
---@field head? rubric.mermaid.canvas.Head what its end has; nil for nothing

---A line of text to draw.
---@class rubric.mermaid.sequence_layout.Text
---@field x integer
---@field y integer
---@field text string

---A diagram while it is placed, and what there is to draw once it is.
---@class rubric.mermaid.sequence_layout.Plan
---@field cols rubric.mermaid.sequence_layout.Column[]
---@field index table<string, integer> the index of a participant's column, by its id
---@field y integer the next free row
---@field aired boolean whether the row above `y` is blank
---@field line integer|nil the row of the line of a message, when a message was placed last
---@field min_x integer the leftmost column anything is drawn on
---@field max_x integer the rightmost one
---@field notes rubric.mermaid.sequence_layout.Box[]
---@field frames rubric.mermaid.sequence_layout.Frame[]
---@field arrows rubric.mermaid.sequence_layout.Arrow[]
---@field texts rubric.mermaid.sequence_layout.Text[]

---The width of the widest of `lines`, in screen cells.
---@param lines string[]
---@return integer
local function text_width(lines)
  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, strwidth(line))
  end
  return width
end

---The title of a block's frame: its kind, and its text in brackets.
---@param word string
---@param label string
---@return string
local function titled(word, label)
  return label == "" and word or ("%s [%s]"):format(word, label)
end

---The width of the box of a note, its border included.
---@param note rubric.mermaid.sequence.Note
---@return integer
local function note_width(note)
  return text_width(note.text) + 4
end

---How far a message of a participant to itself reaches to the right of its lifeline: its loop,
---or its text, which starts two cells from the lifeline.
---@param message rubric.mermaid.sequence.Message
---@return integer
local function loop_reach(message)
  return math.max(LOOP, text_width(message.text) + 1)
end

---The columns of the participants, without their places yet, and the index of each by its id.
---@param sequence rubric.mermaid.Sequence
---@return rubric.mermaid.sequence_layout.Column[]
---@return table<string, integer>
local function new_columns(sequence)
  local cols, index = {}, {}
  for position, participant in ipairs(sequence.participants) do
    local width = text_width(participant.label) + 4
    local left = math.floor((width - 1) / 2)
    cols[position] = { x = 0, left = left, right = width - 1 - left, active = {}, thick = {}, cuts = {} }
    index[participant.id] = position
  end
  return cols, index
end

---The distances a note asks for: room for its box between the lifeline it is beside and the
---next one, around the lifeline it is over, or between the two it spans.
---@param note rubric.mermaid.sequence.Note
---@param index table<string, integer>
---@param distances rubric.mermaid.sequence_layout.Distance[]
local function note_distances(note, index, distances)
  local first, second = index[note.actors[1]], index[note.actors[2] or note.actors[1]]
  local width = note_width(note)
  if note.place == "left" then
    distances[#distances + 1] = { from = first - 1, to = first, width = width + NOTE_GAP + 1 }
  elseif note.place == "right" then
    distances[#distances + 1] = { from = first, to = first + 1, width = width + NOTE_GAP + 1 }
  elseif first == second then
    local left = math.floor((width - 1) / 2)
    distances[#distances + 1] = { from = first - 1, to = first, width = left + 2 }
    distances[#distances + 1] = { from = first, to = first + 1, width = width - 1 - left + 2 }
  else
    local from, to = math.min(first, second), math.max(first, second)
    distances[#distances + 1] = { from = from, to = to, width = width - 2 * OVERHANG - 1 }
  end
end

---The distance a message asks for, and the lines of its text that pass other lifelines.
---@param message rubric.mermaid.sequence.Message
---@param index table<string, integer>
---@param distances rubric.mermaid.sequence_layout.Distance[]
---@param spans rubric.mermaid.sequence_layout.Span[]
local function message_distances(message, index, distances, spans)
  local from, to = index[message.from], index[message.to]
  if from == to then
    -- A blank cell between the text or the loop and the next lifeline.
    distances[#distances + 1] = { from = from, to = from + 1, width = loop_reach(message) + 2 }
    return
  end
  local lo, hi = math.min(from, to), math.max(from, to)
  -- The text between the two lifelines, with a blank cell on either side.
  distances[#distances + 1] = { from = lo, to = hi, width = text_width(message.text) + 3 }
  if hi > lo + 1 then
    for _, line in ipairs(message.text) do
      spans[#spans + 1] = { from = lo, to = hi, width = strwidth(line), leftward = to < from }
    end
  end
end

---The distances the items ask for, those of the blocks among them included, and the lines of
---text that pass lifelines.
---@param items rubric.mermaid.sequence.Item[]
---@param index table<string, integer>
---@param distances rubric.mermaid.sequence_layout.Distance[]
---@param spans rubric.mermaid.sequence_layout.Span[]
local function item_distances(items, index, distances, spans)
  for _, item in ipairs(items) do
    if item.kind == "message" then
      message_distances(item, index, distances, spans)
    elseif item.kind == "note" then
      note_distances(item, index, distances)
    elseif item.kind == "block" then
      for _, section in ipairs(item.sections) do
        item_distances(section.items, index, distances, spans)
      end
    end
  end
end

---The columns the lifeline `position` must not be on: those right after the end of a line of
---text that passes it, or right before the start of one that ends at it (see `text_start()`),
---where the text would touch a lifeline. The lifelines left of `position` have their columns.
---@param cols rubric.mermaid.sequence_layout.Column[]
---@param spans rubric.mermaid.sequence_layout.Span[]
---@param position integer
---@return table<integer, boolean>
local function touching(cols, spans, position)
  local taken = {}
  for _, span in ipairs(spans) do
    if span.width > 0 then
      if not span.leftward and span.from < position and position < span.to then
        -- The line starts two cells right of its sender.
        taken[cols[span.from].x + span.width + 2] = true
      elseif span.leftward and span.to == position then
        -- The line ends two cells left of its sender, this lifeline.
        for between = span.from + 1, position - 1 do
          taken[cols[between].x + span.width + 2] = true
        end
      end
    end
  end
  return taken
end

---Give every lifeline its column: the first one `origin`, each next one as far left as the
---boxes of the participants and the distances allow, and off the columns where a text that
---passes a lifeline would touch one.
---@param cols rubric.mermaid.sequence_layout.Column[]
---@param distances rubric.mermaid.sequence_layout.Distance[]
---@param spans rubric.mermaid.sequence_layout.Span[]
---@param origin integer
local function place_columns(cols, distances, spans, origin)
  ---@type table<integer, rubric.mermaid.sequence_layout.Distance[]>
  local by_end = {}
  for _, distance in ipairs(distances) do
    if distance.from >= 1 and distance.to <= #cols then
      by_end[distance.to] = by_end[distance.to] or {}
      table.insert(by_end[distance.to], distance)
    end
  end
  cols[1].x = origin
  for position = 2, #cols do
    local before = cols[position - 1]
    local x = before.x + before.right + BOX_GAP + 1 + cols[position].left
    for _, distance in ipairs(by_end[position] or {}) do
      x = math.max(x, cols[distance.from].x + distance.width)
    end
    local taken = touching(cols, spans, position)
    while taken[x] do
      x = x + 1
    end
    cols[position].x = x
  end
end

---Leave a blank row above the next item, unless there is one.
---@param plan rubric.mermaid.sequence_layout.Plan
local function air(plan)
  if not plan.aired then
    plan.y = plan.y + 1
    plan.aired = true
  end
end

---Start an activation of a participant: on the line of the message placed last, or on the next
---row when a note or a border of a block comes before it.
---@param plan rubric.mermaid.sequence_layout.Plan
---@param position integer the index of the participant
local function activate(plan, position)
  table.insert(plan.cols[position].active, plan.line or plan.y)
end

---End the last activation of a participant on the last row placed.
---@param plan rubric.mermaid.sequence_layout.Plan
---@param position integer the index of the participant
---@param last? integer the row it ends on; default the last row placed
local function deactivate(plan, position, last)
  local col = plan.cols[position]
  local first = table.remove(col.active)
  for y = first or plan.y, last or plan.y - 1 do
    col.thick[y] = true
  end
end

---The union of two ranges of columns, either of which may be missing.
---@param lo integer|nil
---@param hi integer|nil
---@param other_lo integer|nil
---@param other_hi integer|nil
---@return integer|nil lo
---@return integer|nil hi
local function union(lo, hi, other_lo, other_hi)
  if not (lo and hi) then
    return other_lo, other_hi
  end
  if not (other_lo and other_hi) then
    return lo, hi
  end
  return math.min(lo, other_lo), math.max(hi, other_hi)
end

---What places an item, by its kind: each returns the first and last column the item is drawn
---on, or nothing for an item that is not drawn itself. Filled in below.
---@type table<string, fun(item: rubric.mermaid.sequence.Item, plan: rubric.mermaid.sequence_layout.Plan): integer|nil, integer|nil>
local PLACE = {}

---Place `items` one below the other.
---@param items rubric.mermaid.sequence.Item[]
---@param plan rubric.mermaid.sequence_layout.Plan
---@return integer|nil lo the first column they are drawn on, nil when nothing is drawn
---@return integer|nil hi the last one
local function place_items(items, plan)
  local lo, hi
  for _, item in ipairs(items) do
    lo, hi = union(lo, hi, PLACE[item.kind](item, plan))
  end
  return lo, hi
end

---The column a line of the text of a message starts on: centered between the lifelines of two
---neighbours; from the sender's lifeline on between two that have others between them, where a
---short text in the middle would stand on a lifeline; beside the lifeline for a message of a
---participant to itself.
---@param plan rubric.mermaid.sequence_layout.Plan
---@param from integer the index of the sender
---@param to integer the index of the receiver
---@param width integer the width of the line
---@return integer
local function text_start(plan, from, to, width)
  local lo, hi = plan.cols[math.min(from, to)].x, plan.cols[math.max(from, to)].x
  if from == to or to > from + 1 then
    return lo + 2
  elseif to < from - 1 then
    return hi - 1 - width
  end
  return lo + 1 + math.floor((hi - lo - 1 - width) / 2)
end

---A message: its text, a line each, then its line; two rows of loop for a message of a
---participant to itself.
---@param message rubric.mermaid.sequence.Message
---@param plan rubric.mermaid.sequence_layout.Plan
---@return integer lo
---@return integer hi
function PLACE.message(message, plan)
  local from, to = plan.index[message.from], plan.index[message.to]
  local lo, hi = plan.cols[math.min(from, to)].x, plan.cols[math.max(from, to)].x
  if #message.text == 0 then
    air(plan)
  end
  for _, line in ipairs(message.text) do
    table.insert(plan.texts, { x = text_start(plan, from, to, strwidth(line)), y = plan.y, text = line })
    plan.y = plan.y + 1
  end
  table.insert(plan.arrows, {
    from = plan.cols[from].x,
    to = plan.cols[to].x,
    y = plan.y,
    style = message.style,
    head = HEADS[message.head],
  })
  plan.y = plan.y + (from == to and 2 or 1)
  plan.aired = false
  plan.line = plan.y - 1
  if message.activate then
    activate(plan, to)
  end
  if message.deactivate then
    deactivate(plan, from)
  end
  return lo, from == to and lo + loop_reach(message) or hi
end

---@param item rubric.mermaid.sequence.Activation
---@param plan rubric.mermaid.sequence_layout.Plan
function PLACE.activate(item, plan)
  activate(plan, plan.index[item.actor])
end

---@param item rubric.mermaid.sequence.Activation
---@param plan rubric.mermaid.sequence_layout.Plan
function PLACE.deactivate(item, plan)
  deactivate(plan, plan.index[item.actor])
end

---The first column and the width of the box of a note.
---@param note rubric.mermaid.sequence.Note
---@param plan rubric.mermaid.sequence_layout.Plan
---@return integer x
---@return integer width
local function note_box(note, plan)
  local first, second = plan.index[note.actors[1]], plan.index[note.actors[2] or note.actors[1]]
  local width = note_width(note)
  local x = plan.cols[first].x
  if note.place == "left" then
    return x - NOTE_GAP - width + 1, width
  elseif note.place == "right" then
    return x + NOTE_GAP, width
  elseif first == second then
    return x - math.floor((width - 1) / 2), width
  end
  local lo, hi = math.min(x, plan.cols[second].x), math.max(x, plan.cols[second].x)
  return lo - OVERHANG, hi - lo + 2 * OVERHANG + 1
end

---A note: a box on rows of its own, which the lifelines it stands over end at.
---@param note rubric.mermaid.sequence.Note
---@param plan rubric.mermaid.sequence_layout.Plan
---@return integer lo
---@return integer hi
function PLACE.note(note, plan)
  air(plan)
  local x, width = note_box(note, plan)
  local height = #note.text + 2
  table.insert(plan.notes, { x = x, y = plan.y, width = width, height = height, text = note.text })
  for _, col in ipairs(plan.cols) do
    if col.x > x and col.x < x + width - 1 then
      table.insert(col.cuts, { plan.y, plan.y + height - 1 })
    end
  end
  plan.y = plan.y + height
  plan.aired = false
  plan.line = nil
  plan.min_x = math.min(plan.min_x, x)
  return x, x + width - 1
end

---Move the side of a frame at `x` away from a lifeline it is on or next to, outward: `step`
---is -1 for the left side and 1 for the right one.
---@param cols rubric.mermaid.sequence_layout.Column[]
---@param x integer
---@param step integer
---@return integer
local function clear_of_lifelines(cols, x, step)
  for _, col in ipairs(cols) do
    if math.abs(col.x - x) <= 1 then
      return col.x + step * FRAME_PAD
    end
  end
  return x
end

---Give a frame its columns: around the columns `lo` to `hi` of what it holds (every lifeline
---for a frame that holds nothing), and wide enough for its title and the words on its dividers.
---@param frame rubric.mermaid.sequence_layout.Frame
---@param plan rubric.mermaid.sequence_layout.Plan
---@param lo integer|nil
---@param hi integer|nil
local function fit_frame(frame, plan, lo, hi)
  local cols = plan.cols
  local left = clear_of_lifelines(cols, (lo or cols[1].x) - FRAME_PAD, -1)
  local width = strwidth(frame.title)
  for _, divider in ipairs(frame.dividers) do
    width = math.max(width, strwidth(divider.label))
  end
  -- A corner, a cell of border and a blank cell on either side of the text.
  local right = math.max((hi or cols[#cols].x) + FRAME_PAD, left + width + 5)
  right = clear_of_lifelines(cols, right, 1)
  frame.x, frame.width = left, right - left + 1
  plan.min_x = math.min(plan.min_x, left)
end

---A block: the top of its frame, its parts with a divider between them, and the bottom.
---@param block rubric.mermaid.sequence.Block
---@param plan rubric.mermaid.sequence_layout.Plan
---@return integer lo
---@return integer hi
function PLACE.block(block, plan)
  air(plan)
  ---@type rubric.mermaid.sequence_layout.Frame
  local frame = {
    x = 0,
    y = plan.y,
    width = 0,
    height = 0,
    title = titled(block.type, block.sections[1].label),
    dividers = {},
  }
  table.insert(plan.frames, frame)
  local lo, hi
  for position, section in ipairs(block.sections) do
    if position > 1 then
      table.insert(frame.dividers, { y = plan.y, label = titled(DIVIDER_WORDS[block.type], section.label) })
    end
    plan.y = plan.y + 1
    plan.aired = false
    plan.line = nil
    local first = plan.y
    lo, hi = union(lo, hi, place_items(section.items, plan))
    if plan.y == first then
      -- A part without rows: a blank one, so that the lines around it do not touch.
      air(plan)
    end
  end
  frame.height = plan.y - frame.y + 1
  plan.y = plan.y + 1
  plan.aired = false
  plan.line = nil
  fit_frame(frame, plan, lo, hi)
  return frame.x, frame.x + frame.width - 1
end

---Place the diagram with its first lifeline on column `origin`.
---@param sequence rubric.mermaid.Sequence
---@param distances rubric.mermaid.sequence_layout.Distance[]
---@param spans rubric.mermaid.sequence_layout.Span[]
---@param origin integer
---@param top integer the first row below the boxes of the participants
---@return rubric.mermaid.sequence_layout.Plan
local function place(sequence, distances, spans, origin, top)
  local cols, index = new_columns(sequence)
  place_columns(cols, distances, spans, origin)
  ---@type rubric.mermaid.sequence_layout.Plan
  local plan = {
    cols = cols,
    index = index,
    -- A blank row below the boxes.
    y = top + 1,
    aired = true,
    min_x = cols[1].x - cols[1].left,
    max_x = cols[#cols].x + cols[#cols].right,
    notes = {},
    frames = {},
    arrows = {},
    texts = {},
  }
  local _, hi = place_items(sequence.items, plan)
  plan.max_x = math.max(plan.max_x, hi or plan.max_x)
  -- An activation that is not ended lasts to the end of the lifeline, a row below the last item.
  for position, col in ipairs(cols) do
    while #col.active > 0 do
      deactivate(plan, position, plan.y)
    end
  end
  return plan
end

---Write `lines` centered in the box at `x`, `y`, from its first row inside.
---@param canvas rubric.mermaid.Canvas
---@param x integer
---@param y integer
---@param width integer the width of the box, its border included
---@param lines string[]
local function draw_centered(canvas, x, y, width, lines)
  for row, line in ipairs(lines) do
    canvas:text(x + 1 + math.floor((width - 2 - strwidth(line)) / 2), y + row, line, "text")
  end
end

---Draw the boxes of the participants and of the notes.
---@param canvas rubric.mermaid.Canvas
---@param sequence rubric.mermaid.Sequence
---@param plan rubric.mermaid.sequence_layout.Plan
---@param top integer the height of the participants' boxes
local function draw_boxes(canvas, sequence, plan, top)
  for position, participant in ipairs(sequence.participants) do
    local col = plan.cols[position]
    local width = col.left + col.right + 1
    canvas:box(col.x - col.left, 0, width, top, participant.actor and "round" or "rect")
    draw_centered(canvas, col.x - col.left, 0, width, participant.label)
  end
  for _, note in ipairs(plan.notes) do
    canvas:box(note.x, note.y, note.width, note.height)
    draw_centered(canvas, note.x, note.y, note.width, note.text)
  end
end

---Whether the lifeline of `col` is hidden between the rows `y` and `y + 1`: in a note over it.
---@param col rubric.mermaid.sequence_layout.Column
---@param y integer
---@return boolean
local function is_cut(col, y)
  for _, cut in ipairs(col.cuts) do
    if y >= cut[1] and y < cut[2] then
      return true
    end
  end
  return false
end

---Draw the lifelines, from the boxes of the participants to the row `bottom`: thick on the
---rows on which the participant is active, and not through a note over them.
---@param canvas rubric.mermaid.Canvas
---@param plan rubric.mermaid.sequence_layout.Plan
---@param top integer the height of the participants' boxes
---@param bottom integer
local function draw_lifelines(canvas, plan, top, bottom)
  for _, col in ipairs(plan.cols) do
    -- From the bottom up: a cell keeps the style of the line drawn on it last, which then is
    -- the one that comes to it from above.
    for y = bottom - 1, top - 1, -1 do
      if not is_cut(col, y) then
        canvas:line(col.x, y, col.x, y + 1, "edge", LIFELINES, col.thick[y + 1] and "thick" or "normal")
      end
    end
  end
end

---Draw the frames of the blocks, with the dotted lines between their parts.
---@param canvas rubric.mermaid.Canvas
---@param plan rubric.mermaid.sequence_layout.Plan
local function draw_frames(canvas, plan)
  for position, frame in ipairs(plan.frames) do
    local group = FRAMES + position - 1
    canvas:frame(frame.x, frame.y, frame.width, frame.height, frame.title, group)
    for _, divider in ipairs(frame.dividers) do
      canvas:line(frame.x, divider.y, frame.x + frame.width - 1, divider.y, "edge", group, "dotted")
      canvas:text(frame.x + 2, divider.y, " " .. divider.label .. " ", "text")
    end
  end
end

---Draw the lines of the messages, each from the cell next to the sender's lifeline to the one
---next to the receiver's, over the lifelines between them.
---@param canvas rubric.mermaid.Canvas
---@param plan rubric.mermaid.sequence_layout.Plan
local function draw_arrows(canvas, plan)
  for _, arrow in ipairs(plan.arrows) do
    local x, y = arrow.from, arrow.y
    ---@type integer, "left"|"right"
    local tip, direction
    if arrow.to == x then
      canvas:line(x + 1, y, x + LOOP, y, "edge", MESSAGES, arrow.style)
      canvas:line(x + LOOP, y, x + LOOP, y + 1, "edge", MESSAGES, arrow.style)
      canvas:line(x + LOOP, y + 1, x + 1, y + 1, "edge", MESSAGES, arrow.style)
      tip, direction, y = x + 1, "left", y + 1
    else
      local step = arrow.to > x and 1 or -1
      tip, direction = arrow.to - step, step == 1 and "right" or "left"
      canvas:line(x + step, y, tip, y, "edge", MESSAGES, arrow.style)
    end
    if arrow.head then
      canvas:arrow(tip, y, direction, arrow.head)
    end
  end
end

---Draw a sequence diagram.
---@param sequence rubric.mermaid.Sequence
---@param max_width? integer the most columns of a drawing; default any number
---@return rubric.mermaid.Canvas|nil canvas
---@return string|nil reason why there is no drawing
function M.draw(sequence, max_width)
  if #sequence.participants == 0 then
    return nil, "the diagram is empty"
  end
  local _, index = new_columns(sequence)
  ---@type rubric.mermaid.sequence_layout.Distance[]
  local distances = {}
  ---@type rubric.mermaid.sequence_layout.Span[]
  local spans = {}
  item_distances(sequence.items, index, distances, spans)
  local top = 2
  for _, participant in ipairs(sequence.participants) do
    top = math.max(top, #participant.label + 2)
  end
  -- Placed twice: what the first time has left of column 0 (a box, a note, a frame) tells how
  -- far right the diagram must start.
  local plan = place(sequence, distances, spans, 0, top)
  -- Before anything is drawn: a canvas is filled cell by cell.
  local width = plan.max_x - plan.min_x + 1
  if max_width and width > max_width then
    return nil, ("too large to draw (%d columns)"):format(width)
  end
  plan = place(sequence, distances, spans, -plan.min_x, top)
  local canvas = Canvas.new()
  draw_boxes(canvas, sequence, plan, top)
  -- The lifelines end a row below the last item.
  draw_lifelines(canvas, plan, top, plan.aired and plan.y - 1 or plan.y)
  draw_frames(canvas, plan)
  draw_arrows(canvas, plan)
  for _, text in ipairs(plan.texts) do
    canvas:text(text.x, text.y, text.text, "text")
  end
  return canvas
end

return M
