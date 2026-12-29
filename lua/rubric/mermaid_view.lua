---@brief The window of a Mermaid diagram: `:Rubric mermaid` and `<Plug>(rubric-mermaid)`. It shows
--- the diagram of the block under the cursor as the text of a scratch buffer in a floating window,
--- where the cursor reaches all of it. A diagram drawn in place (lua/rubric/elements/mermaid.lua)
--- is virtual text, which cannot all be scrolled into view when it is larger than the window. The
--- block is read from the text of the buffer, rendered or not, and the window shows the diagram as
--- it was then, a chart as wide as the editor. See |:Rubric-mermaid|.

local M = {}

local ns = vim.api.nvim_create_namespace("rubric.mermaid_view")

---The Mermaid block of `buf` that has the row `row`, its fences included.
---@param buf integer
---@param row integer 0-based
---@return rubric.elements.code.Block|nil block
---@return string|nil err
local function block_at(buf, row)
  local root, err = require("rubric.align").root(buf)
  if not root then
    return nil, err or "cannot parse the buffer"
  end
  local code = require("rubric.elements.code")
  local query = vim.treesitter.query.parse("markdown", "(fenced_code_block) @block")
  for _, node in query:iter_captures(root, buf, row, row + 1) do
    local block = code.read_fenced(buf, node)
    if row >= block.first and row <= block.last and code.is_mermaid(block) then
      return block
    end
  end
  return nil, "no Mermaid block under the cursor"
end

---The widest drawing the package makes of a chart, or of another type that fills a width, by its
---default limits: asked for more, it draws none.
local MAX_WIDTH = 700

---The columns the editor has for the text of the window: less a border of one cell on each side.
---@return integer
local function editor_columns()
  return vim.o.columns - 2
end

---Where the window of `diagram` stands: in the middle of the editor, as large as the diagram, or
---as the editor when that is smaller.
---@param diagram mermaid_text.Diagram
---@return vim.api.keyset.win_config
local function geometry(diagram)
  -- Less the border, as for the columns.
  local rows = vim.o.lines - vim.o.cmdheight - 2
  local columns = editor_columns()
  local height = math.max(math.min(diagram.height, rows), 1)
  local width = math.max(math.min(diagram.width, columns), 1)
  return {
    relative = "editor",
    row = math.max(math.floor((rows - height) / 2), 0),
    col = math.max(math.floor((columns - width) / 2), 0),
    height = height,
    width = width,
  }
end

---A scratch buffer with the text of `diagram`, highlighted as the diagram drawn in place is. It
---is gone when no window shows it.
---@param diagram mermaid_text.Diagram
---@return integer buf
local function create_buffer(diagram)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, diagram.lines)
  vim.bo[buf].modifiable = false
  -- The groups are defined when the first buffer is rendered, which may not have happened.
  require("rubric.highlights").setup()
  local groups = require("rubric.elements.mermaid").groups(require("rubric.config").get().mermaid)
  for index, chunks in ipairs(diagram.chunks) do
    local col = 0
    for _, chunk in ipairs(chunks) do
      local end_col = col + #chunk[1]
      local group = chunk[2] and groups[chunk[2]] or ""
      if group ~= "" then
        vim.api.nvim_buf_set_extmark(buf, ns, index - 1, col, { end_col = end_col, hl_group = group })
      end
      col = end_col
    end
  end
  return buf
end

---Keep the window `win` within the editor when the editor is resized, as long as it is a floating
---window that shows `buf`.
---@param win integer
---@param buf integer
---@param diagram mermaid_text.Diagram
local function follow_editor_size(win, buf, diagram)
  vim.api.nvim_create_autocmd("VimResized", {
    desc = "rubric.nvim: fit the window of a Mermaid diagram to the editor",
    callback = function()
      if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= buf then
        return true
      end
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        vim.api.nvim_win_set_config(win, geometry(diagram))
      end
    end,
  })
end

---Open the diagram of the Mermaid block under the cursor in a floating window, and go there. `q`
---closes the window and goes back.
---@return boolean|nil ok nil when there is no block or no diagram: nothing is opened then
---@return string|nil err
function M.open()
  local source_win = vim.api.nvim_get_current_win()
  local source_buf = vim.api.nvim_win_get_buf(source_win)
  local block, block_err = block_at(source_buf, vim.api.nvim_win_get_cursor(source_win)[1] - 1)
  if not block then
    return nil, block_err
  end
  local text = require("rubric.elements.mermaid").source(source_buf, block)
  local width = math.max(math.min(editor_columns(), MAX_WIDTH), 1)
  local diagram, err = require("rubric.mermaid").render(text, width)
  if not diagram then
    return nil, "mermaid: " .. tostring(err)
  end

  local buf = create_buffer(diagram)
  local config = geometry(diagram)
  config.style = "minimal"
  if vim.o.winborder == "" then
    config.border = "rounded"
  end
  local win = vim.api.nvim_open_win(buf, true, config)
  -- After CTRL-O in Insert mode, that mode would go on in the window, where `q` is text.
  vim.cmd("stopinsert")
  -- What the minimal style leaves to the user's `:set`: folds ('foldmethod' set to "indent") would
  -- hide rows, and a bound window would move the cursor of the source with its own.
  local options = { wrap = false, foldenable = false, scrollbind = false, cursorbind = false }
  for name, value in pairs(options) do
    vim.api.nvim_set_option_value(name, value, { scope = "local", win = win })
  end
  vim.keymap.set("n", "q", function()
    local ok, close_err = pcall(vim.api.nvim_win_close, 0, true)
    if not ok then
      -- The last window, once the user has made it a split and closed the others.
      local util = require("rubric.util")
      util.notify(util.error_message(close_err), vim.log.levels.ERROR)
      return
    end
    if vim.api.nvim_win_is_valid(source_win) then
      vim.api.nvim_set_current_win(source_win)
    end
  end, { buffer = buf, nowait = true, desc = "Rubric: close the diagram" })
  follow_editor_size(win, buf, diagram)
  return true
end

return M
