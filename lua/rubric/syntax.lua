---@brief Vim's regex syntax, evaluated off the buffer: the colors of a code block whose language
--- has no tree-sitter parser. The lines of a block are loaded into a hidden scratch buffer that
--- has the syntax of the language (one buffer for each syntax), and `synID()` is read for every
--- column. The Markdown buffer's own 'syntax' is never touched. Results are cached by the text of
--- the block, so a redraw evaluates nothing and an edit evaluates the edited block only. See
--- |rubric-code-syntax|.

local M = {}

---A colored stretch of a line.
---@class rubric.syntax.Span
---@field col integer 0-based byte column
---@field end_col integer 0-based byte column, exclusive
---@field hl string the syntax group, e.g. "pythonStatement"

---The rows of a block evaluated so far, by their index in its lines.
---@class rubric.syntax.Entry
---@field rows table<integer, rubric.syntax.Span[]>

---@class rubric.syntax.Scratch
---@field buf integer
---@field key string|nil the cache key of the lines the buffer holds

-- The cache is dropped as a whole past either limit: a redraw fills what is visible again.
local MAX_ENTRIES = 300
local MAX_BYTES = 2 * 1024 * 1024

---@type table<string, rubric.syntax.Entry>
local cache = {}
local cache_entries = 0
local cache_bytes = 0

---The scratch buffer of each syntax.
---@type table<string, rubric.syntax.Scratch>
local scratches = {}

---Syntaxes that could not be loaded: not tried again until reset().
---@type table<string, boolean>
local failed = {}

---Syntaxes whose failure was logged: once for each, until reset().
---@type table<string, boolean>
local warned = {}

---The name of each syntax group id seen so far.
---@type table<integer, string>
local names = {}

local evaluated = 0

---Whether regex syntax can be evaluated: syntax highlighting is on (`:syntax on`, Neovim's
---default). With `:syntax off` no syntax file is loaded for a buffer.
---@return boolean
function M.available()
  return vim.g.syntax_on ~= nil
end

---The scratch buffer of `syntax`, created when there is none.
---@param syntax string
---@return rubric.syntax.Scratch
local function scratch_of(syntax)
  local scratch = scratches[syntax]
  if scratch and vim.api.nvim_buf_is_valid(scratch.buf) then
    return scratch
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].swapfile = false
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].undolevels = -1
  scratch = { buf = buf }
  scratches[syntax] = scratch
  return scratch
end

---The name of the syntax group `id`.
---@param id integer
---@return string
local function name_of(id)
  local name = names[id]
  if not name then
    name = vim.fn.synIDattr(id, "name")
    names[id] = name
  end
  return name
end

---The colored spans of line `lnum` (1-based) of the current buffer.
---@param lnum integer
---@param length integer the number of bytes of the line
---@return rubric.syntax.Span[]
local function read_line(lnum, length)
  local spans = {}
  ---@type rubric.syntax.Span|nil
  local open
  local open_id = 0
  for col = 1, length do
    -- Transparent items give the item they show, so a group is the one that colors the text.
    local id = vim.fn.synID(lnum, col, 1)
    if id ~= open_id then
      open = nil
      open_id = id
      if id ~= 0 then
        open = { col = col - 1, end_col = col, hl = name_of(id) }
        spans[#spans + 1] = open
      end
    elseif open then
      open.end_col = col
    end
  end
  return spans
end

---Whether the `Syntax` event is ignored ('eventignore'): setting 'syntax' then loads no syntax
---file, and every line would read as uncolored.
---@return boolean
local function syntax_event_ignored()
  local ignored = false
  for _, event in ipairs(vim.split(vim.o.eventignore:lower(), ",", { plain = true, trimempty = true })) do
    if event == "syntax" then
      return true
    elseif event == "-syntax" then
      -- Neovim 0.12: `all,-Syntax` ignores every event but that one.
      return false
    elseif event == "all" then
      ignored = true
    end
  end
  return ignored
end

---Evaluate the rows `first` to `last` of `lines` that `known` does not have. Throws when it
---cannot: nothing is kept of the call then.
---@param syntax string
---@param key string the cache key of `lines`
---@param known table<integer, rubric.syntax.Span[]> the rows evaluated before
---@param lines string[]
---@param first integer
---@param last integer
---@return table<integer, rubric.syntax.Span[]>|nil rows the rows evaluated; nil: the syntax cannot be loaded
---@return string|nil err why the syntax cannot be loaded
local function evaluate(syntax, key, known, lines, first, last)
  local scratch = scratch_of(syntax)
  if scratch.key ~= key then
    -- No key while the lines are being replaced: the call may throw (E565 under a text lock).
    scratch.key = nil
    vim.api.nvim_buf_set_lines(scratch.buf, 0, -1, false, lines)
    scratch.key = key
  end
  ---@type table<integer, rubric.syntax.Span[]>
  local rows = {}
  ---@type string|nil
  local load_err
  vim.api.nvim_buf_call(scratch.buf, function()
    -- Also after `:syntax off` and `:syntax on`, which clear the syntax of every buffer. The
    -- name is made of letters, digits and `_` (lua/rubric/languages.lua).
    if vim.fn.exists("b:current_syntax") == 0 then
      local ok, err = pcall(function()
        vim.cmd("setlocal syntax=" .. syntax)
      end)
      if not ok then
        load_err = tostring(err)
        return
      end
    end
    local synmaxcol = vim.bo.synmaxcol
    for index = first, last do
      if not known[index] then
        local length = #lines[index]
        if synmaxcol > 0 then
          length = math.min(length, synmaxcol)
        end
        rows[index] = read_line(index, length)
      end
    end
  end)
  if load_err then
    return nil, load_err
  end
  return rows
end

---The cache entry of `key`, made when there is none.
---@param key string
---@return rubric.syntax.Entry
local function entry_of(key)
  local entry = cache[key]
  if entry then
    return entry
  end
  if cache_entries >= MAX_ENTRIES or cache_bytes + #key > MAX_BYTES then
    cache = {}
    cache_entries = 0
    cache_bytes = 0
  end
  entry = { rows = {} }
  cache[key] = entry
  cache_entries = cache_entries + 1
  cache_bytes = cache_bytes + #key
  return entry
end

---Whether the syntax `syntax` can color a block now: syntax highlighting is on, and the syntax
---did not fail to load.
---@param syntax string
---@return boolean
function M.usable(syntax)
  return M.available() and not failed[syntax]
end

---The colored spans of the lines `first` to `last` of a code block, as Vim's regex syntax
---`syntax` colors them. Nil when syntax highlighting is off, when the `Syntax` event is ignored
---('eventignore'), or when the syntax cannot be evaluated (logged once for each syntax). A
---syntax that cannot be loaded is not tried again until reset(); any other error is taken to be
---passing (a text lock), and the next call tries again. Nothing is cached for a call that gives
---nil.
---@param syntax string a syntax name made of letters, digits and `_` (rubric.languages.syntax())
---@param lines string[] all the lines of the block's content, without their list or quote prefix
---@param first integer first line wanted, 1-based index into `lines`
---@param last integer last line wanted, inclusive
---@return table<integer, rubric.syntax.Span[]>|nil spans by index into `lines`
function M.spans(syntax, lines, first, last)
  if not M.usable(syntax) then
    return nil
  end
  first = math.max(first, 1)
  last = math.min(last, #lines)
  local key = syntax .. "\n" .. table.concat(lines, "\n")
  local entry = cache[key]
  local known = entry and entry.rows or {}
  local missing = false
  for index = first, last do
    if not known[index] then
      missing = true
      break
    end
  end
  if missing then
    if syntax_event_ignored() then
      return nil
    end
    local ok, rows, load_err = pcall(evaluate, syntax, key, known, lines, first, last)
    if not ok or not rows then
      if ok then
        failed[syntax] = true
      end
      if not warned[syntax] then
        warned[syntax] = true
        local what = ok and "load" or "evaluate"
        require("rubric.log").warn(
          "syntax: cannot %s the syntax %s: %s",
          what,
          syntax,
          tostring(ok and load_err or rows)
        )
      end
      return nil
    end
    entry = entry_of(key)
    for index, row in pairs(rows) do
      entry.rows[index] = row
      evaluated = evaluated + 1
    end
    known = entry.rows
  end
  local spans = {}
  for index = first, last do
    spans[index] = known[index]
  end
  return spans
end

---Forget everything: the cached spans, the syntaxes that failed, and the scratch buffers, which
---are wiped out.
function M.reset()
  cache = {}
  cache_entries = 0
  cache_bytes = 0
  failed = {}
  warned = {}
  names = {}
  for _, scratch in pairs(scratches) do
    if vim.api.nvim_buf_is_valid(scratch.buf) then
      pcall(vim.api.nvim_buf_delete, scratch.buf, { force = true })
    end
  end
  scratches = {}
end

---Counters for the specs.
---@return { evaluated: integer } evaluated: the lines evaluated since Neovim started
function M.stats()
  return { evaluated = evaluated }
end

return M
