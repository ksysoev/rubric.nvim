---@brief Small helpers shared by rubric's modules: notifications, error lines, the width of text
--- and what it depends on, and the width lines wrap at.

local M = {}

local PREFIX = "[rubric] "

---Show `msg` to the user, prefixed with "[rubric] ". Safe in fast events (it is scheduled).
---@param msg string
---@param level? integer a vim.log.levels value, default INFO
function M.notify(msg, level)
  level = level or vim.log.levels.INFO
  local function show()
    vim.notify(PREFIX .. msg, level, { title = "rubric" })
  end
  if vim.in_fast_event() then
    vim.schedule(show)
  else
    show()
  end
end

---The first meaningful line of a caught error, for a notification. Of the first line, the
---message of a `Lua callback: ` (an autocommand's) when there is one, and of that a Vim error
---from `E<n>: ` on, else that without the `Lua: ` and `Vim:` prefixes pcall() of an API call
---adds. The stack traceback is dropped: log the full error with rubric.log where it matters.
---@param err any a caught error: a string, a table with a `message`, or anything else
---@return string
function M.error_message(err)
  if type(err) == "table" and type(err.message) == "string" then
    err = err.message
  end
  local line = tostring(err):match("^%s*([^\n]*)")
  -- Neovim 0.11 words it `Error executing lua callback: `.
  line = line:match(".*Lua callback: (.+)$") or line:match(".*lua callback: (.+)$") or line
  local vim_err = line:match("^(E%d+: .*)$") or line:match("Vim:(E%d+: .*)$") or line:match("Vim%([^)]*%):(E%d+: .*)$")
  if vim_err then
    return vim_err
  end
  line = line:gsub("^Lua: ", ""):gsub("^Vim:", "")
  return line ~= "" and line or "unknown error"
end

---`context: <error>` with the caught error `err` as one line (see error_message()); the full
---error is logged (warn) when the line leaves something out.
---@param context string what failed, e.g. "render: cannot draw the buffer"
---@param err any a caught error
---@return string
function M.error_line(context, err)
  local full = tostring(err)
  local line = M.error_message(err)
  if line ~= full then
    require("rubric.log").warn("%s: %s", context, full)
  end
  return ("%s: %s"):format(context, line)
end

---The number of screen columns `text`, a part of a buffer line, takes. It is the same in every
---window, but for text with a control character: that is left to vim.fn.strdisplaywidth(), which
---knows the width of a tab (by the current buffer's 'tabstop') but goes by the current window. In a
---text wider than the window it counts 'showbreak', and the column left free where a wide
---character does not fit at the edge.
---The text may hold a NUL byte. Neovim turns a Lua string with one into a Blob, which
---strdisplaywidth() rejects (E976). In a buffer line it keeps the NUL as a line break, and shows
---either as `^@`.
---@param text string
---@param col? integer the screen column `text` starts at, which the width of a tab in it goes by (default: 0)
---@return integer
function M.display_width(text, col)
  if not text:find("%c") then
    return vim.api.nvim_strwidth(text)
  end
  return vim.fn.strdisplaywidth((text:gsub("%z", "\n")), col or 0)
end

---What the number of screen cells a character takes depends on, as one string: 'ambiwidth', 'emoji'
---and setcellwidths(). Neovim has no event for the last one.
---@return string
function M.cell_env()
  return table.concat({ vim.o.ambiwidth, tostring(vim.o.emoji), vim.json.encode(vim.fn.getcellwidths()) }, "|")
end

---What the width of the text of `buf` (display_width()) depends on, as one string: its tab stops
---and cell_env().
---@param buf integer
---@return string
function M.width_env(buf)
  return table.concat({ vim.bo[buf].tabstop, vim.bo[buf].vartabstop, M.cell_env() }, "|")
end

---The windows of the current tab page that show `buf` and wrap its lines. Not those of other
---tab pages: what is drawn is fitted to the windows in sight, and again when a tab page is
---entered.
---@param buf integer
---@return integer[]
local function wrapping_windows(buf)
  local wins = {}
  local tab = vim.api.nvim_get_current_tabpage()
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.api.nvim_win_get_tabpage(win) == tab and vim.wo[win].wrap then
      wins[#wins + 1] = win
    end
  end
  return wins
end

---The number of screen columns of the narrowest window of the current tab page that shows `buf`
---and wraps its lines, or nil when none wraps. Virtual text is wrapped like text: what an element
---adds past that width (the padding of a code block's band, of a table's cells, a row of a
---diagram) would take a second screen line. A window that shows the ends of its lines ('list'
---with an `eol` in 'listchars') has one column less: the character of the end takes one after
---the line.
---@param buf integer
---@return integer|nil
function M.wrap_width(buf)
  ---@type integer|nil
  local width
  for _, win in ipairs(wrapping_windows(buf)) do
    local info = vim.fn.getwininfo(win)[1]
    local columns = vim.api.nvim_win_get_width(win) - (info and info.textoff or 0)
    if vim.wo[win].list and ("," .. vim.wo[win].listchars):find(",eol:", 1, true) then
      columns = columns - 1
    end
    width = math.min(width or columns, columns)
  end
  return width
end

---The screen columns of the inline virtual text that marks of the namespace `ns` have on `row`. Neovim
---lays a line out with it and with all of the line's text, the hidden part included.
---@param buf integer
---@param ns integer
---@param row integer 0-based
---@return integer
function M.inline_width(buf, ns, row)
  local width = 0
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { details = true })) do
    local details = mark[4]
    if details and details.virt_text and details.virt_text_pos == "inline" then
      for _, chunk in ipairs(details.virt_text) do
        width = width + vim.api.nvim_strwidth(chunk[1])
      end
    end
  end
  return width
end

return M
