---@brief Neovim's own tree-sitter Markdown conceals, turned off in rendered buffers.
--- rubric sets 'conceallevel' 2 (lua/rubric/winopts.lua), which also switches on the conceals of
--- Neovim's bundled `markdown` and `markdown_inline` highlight queries: fence lines, backticks,
--- emphasis markers, link URLs, HTML entities. rubric does not control those, and their
--- `conceal_lines` makes the highlighter work out concealed lines as it draws, which is slow on
--- large files. `apply()` therefore replaces the tree-sitter highlighter of a rendered buffer with
--- one whose Markdown highlight queries are Neovim's own minus every `conceal` and
--- `conceal_lines` directive; `restore()` puts the default highlighter back. The global queries
--- are not changed, so other buffers keep their conceals. rubric never starts highlighting: a
--- buffer without a tree-sitter highlighter is left alone.
---
--- `vim.treesitter.highlighter` is not a documented Neovim API: every use of it is in this
--- module, and guarded with `pcall`.

local M = {}

---The languages whose highlight queries lose their conceals.
local LANGS = { "markdown", "markdown_inline" }

---The `#set!` keys that are removed.
---@type table<string, boolean>
local CONCEAL_KEYS = { conceal = true, conceal_lines = true }

local DIRECTIVE = "(#set!"

---The highlighters rubric created, by buffer. When a highlighter could not be replaced (an
---error, or no stripped query) it holds that highlighter instead, so that the replacement is not
---tried again on every draw.
---@type table<integer, vim.treesitter.highlighter>
local ours = {}

---The stripped queries, by language, once read.
---@type table<string, string>|nil
local cached_queries

---The position after the quoted string that opens at `pos`. A backslash escapes the next
---character.
---@param text string
---@param pos integer position of the opening quote
---@return integer
local function skip_string(text, pos)
  local i = pos + 1
  while i <= #text do
    local ch = text:sub(i, i)
    if ch == "\\" then
      i = i + 2
    elseif ch == '"' then
      return i + 1
    else
      i = i + 1
    end
  end
  return #text + 1
end

---The position of the paren that closes the directive opening at `pos`, skipping quoted strings
---(a value may hold a paren or an escaped quote).
---@param text string
---@param pos integer position of the directive's opening paren
---@return integer|nil close nil when the directive is not closed
local function directive_end(text, pos)
  local i = pos + #DIRECTIVE
  while i <= #text do
    local ch = text:sub(i, i)
    if ch == '"' then
      i = skip_string(text, i)
    elseif ch == ")" then
      return i
    else
      i = i + 1
    end
  end
  return nil
end

---Whether `directive` (from its opening to its closing paren) sets `conceal` or `conceal_lines`,
---for the pattern or for one capture.
---@param directive string
---@return boolean
local function sets_conceal(directive)
  local key = directive:match('^%(#set!%s+@[^%s%)"]+%s+([%w_.-]+)') or directive:match("^%(#set!%s+([%w_.-]+)")
  return key ~= nil and CONCEAL_KEYS[key] == true
end

---Remove from the query `text` every `(#set! conceal "…")` and `(#set! conceal_lines "…")`
---directive, and their capture forms (`(#set! @capture conceal "…")`). Everything else, comments
---and other `#set!` keys included, stays as it is.
---@param text string
---@return string
function M.strip(text)
  local out = {}
  local keep_from = 1
  local pos = 1
  while pos <= #text do
    local ch = text:sub(pos, pos)
    if ch == ";" then
      -- A comment, up to the end of the line.
      pos = (text:find("\n", pos, true) or #text) + 1
    elseif ch == '"' then
      pos = skip_string(text, pos)
    elseif ch == "(" and text:sub(pos, pos + #DIRECTIVE - 1) == DIRECTIVE then
      local close = directive_end(text, pos)
      if close and sets_conceal(text:sub(pos, close)) then
        out[#out + 1] = text:sub(keep_from, pos - 1)
        keep_from = close + 1
      end
      pos = (close or #text) + 1
    else
      pos = pos + 1
    end
  end
  out[#out + 1] = text:sub(keep_from)
  return table.concat(out)
end

---The text of the highlight query Neovim uses for `lang`: its files on 'runtimepath', joined
---(as `vim.treesitter.query.get()` reads them, so `after/queries` and `;extends` files are in).
---@param lang string
---@return string|nil text nil when there is no file, or one cannot be read
local function read_query(lang)
  local files = vim.treesitter.query.get_files(lang, "highlights")
  if #files == 0 then
    return nil
  end
  local parts = {}
  for _, file in ipairs(files) do
    local f = io.open(file, "r")
    if not f then
      return nil
    end
    parts[#parts + 1] = f:read("*a")
    f:close()
  end
  return table.concat(parts, "\n")
end

---The highlight queries of `markdown` and `markdown_inline` without their conceals, by language.
---Read once per session. A language whose query cannot be read, or does not parse once stripped,
---is left out: it keeps Neovim's query, conceals included.
---
---A query set with `vim.treesitter.query.set()` cannot be read back: it is not used in rendered
---buffers, which get the query of the files on 'runtimepath'.
---@return table<string, string>
function M.queries()
  if cached_queries then
    return cached_queries
  end
  local queries = {}
  for _, lang in ipairs(LANGS) do
    local ok, text = pcall(read_query, lang)
    if ok and text then
      local stripped = M.strip(text)
      local parsed, err = pcall(vim.treesitter.query.parse, lang, stripped)
      if parsed then
        queries[lang] = stripped
      else
        require("rubric.log").warn("conceals: the %s highlights query does not parse: %s", lang, err)
      end
    else
      require("rubric.log").warn("conceals: no readable highlights query for %s: %s", lang, ok and "no file" or text)
    end
  end
  cached_queries = queries
  return queries
end

---Replace the highlighter `hl` of `buf` with one for the same tree and `queries` (nil: Neovim's
---own). When that fails the buffer gets a default highlighter.
---@param buf integer
---@param hl vim.treesitter.highlighter
---@param queries table<string, string>|nil
---@return vim.treesitter.highlighter|nil new the buffer's highlighter now
local function replace(buf, hl, queries)
  local highlighter = vim.treesitter.highlighter
  local tree = hl.tree
  local ok, result = pcall(function()
    -- destroy() first: new() returns the buffer's highlighter when it has one for the same tree.
    hl:destroy()
    return highlighter.new(tree, queries and { queries = queries } or nil)
  end)
  if ok then
    -- The new highlighter draws on the next redraw: ask for one (a private API, hence the pcall;
    -- without it the window is drawn again with the next change).
    pcall(vim.api.nvim__redraw, { buf = buf, valid = false })
    return result
  end
  require("rubric.log").warn("conceals: could not replace the highlighter of buffer %d: %s", buf, result)
  if not highlighter.active[buf] then
    pcall(highlighter.new, tree)
  end
  return highlighter.active[buf]
end

---Turn Neovim's Markdown conceals off in `buf`: replace its tree-sitter highlighter with one that
---uses `queries()`. Does nothing when the buffer has no tree-sitter highlighting, or has rubric's
---highlighter already, so it is cheap to call before every draw: that catches highlighting
---started, or started again, after the buffer was enabled.
---
---Not to be called while Neovim draws (from a decoration provider): see `stale()`.
---@param buf integer
function M.apply(buf)
  local hl = vim.treesitter.highlighter.active[buf]
  if not hl then
    ours[buf] = nil
    return
  end
  if hl == ours[buf] then
    return
  end
  local queries = M.queries()
  if next(queries) == nil then
    ours[buf] = hl
    return
  end
  ours[buf] = replace(buf, hl, queries)
end

---Whether `buf` has a tree-sitter highlighter that `apply()` has not seen: one started after the
---last `apply()`. A table lookup, safe to call while Neovim draws.
---@param buf integer
---@return boolean
function M.stale(buf)
  local hl = vim.treesitter.highlighter.active[buf]
  return hl ~= nil and hl ~= ours[buf]
end

---Put Neovim's default highlighter back in `buf`, conceals included, when the buffer still has
---the one `apply()` created.
---@param buf integer
function M.restore(buf)
  local hl = ours[buf]
  ours[buf] = nil
  if hl and vim.treesitter.highlighter.active[buf] == hl and vim.api.nvim_buf_is_loaded(buf) then
    replace(buf, hl, nil)
  end
end

---Forget `buf`, which is being unloaded: Neovim removes its highlighter itself.
---@param buf integer
function M.forget(buf)
  ours[buf] = nil
end

return M
