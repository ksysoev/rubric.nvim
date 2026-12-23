---@brief Small helpers shared by rubric's modules: notifications, error lines and the width lines
--- wrap at.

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

---The number of screen columns of the narrowest window that shows `buf` and wraps its lines,
---or nil when none wraps. Virtual text is wrapped like text: what an element adds past that
---width (the padding of a code block's band, of a table's cells) would take a second screen line.
---A window that shows the ends of its lines ('list' with an `eol` in 'listchars') has one column
---less: the character of the end takes one after the line.
---@param buf integer
---@return integer|nil
function M.wrap_width(buf)
  ---@type integer|nil
  local width
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.wo[win].wrap then
      local info = vim.fn.getwininfo(win)[1]
      local columns = vim.api.nvim_win_get_width(win) - (info and info.textoff or 0)
      if vim.wo[win].list and ("," .. vim.wo[win].listchars):find(",eol:", 1, true) then
        columns = columns - 1
      end
      width = math.min(width or columns, columns)
    end
  end
  return width
end

return M
