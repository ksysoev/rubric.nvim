---@brief The drawing core: parse the visible part of a buffer and draw its elements as extmarks.
--- Only the lines each window shows, plus MARGIN lines around them, are drawn. The inline elements
--- of these lines are parsed, and of the rows not measured yet of a table that reaches into them.
--- Parsing is asynchronous (LanguageTree:parse() with a callback), so a large file does not block
--- the UI.
--- The cursor line of the current window gets no marks at all: it shows its original text.
--- Elements live in lua/rubric/elements/ and draw through a rubric.render.Context.

local M = {}

---Lines drawn above and below each window's visible range.
M.MARGIN = 100

M.ns = vim.api.nvim_create_namespace("rubric")

-- The parsers rubric reads Markdown with: `markdown` for blocks, `markdown_inline` for inline
-- elements. Both ship with Neovim.
local PARSERS = { "markdown", "markdown_inline" }

-- Element modules, in drawing order.
local ELEMENTS = {
  "rubric.elements.headings",
  "rubric.elements.lists",
  "rubric.elements.quotes",
  "rubric.elements.rules",
  "rubric.elements.code",
  -- Before the inline elements: the padding of a table cell comes before the glyph of a link the
  -- cell starts with, both being virtual text at one column.
  "rubric.elements.tables",
  "rubric.elements.inline",
}

---@type boolean|nil
local parsers_found
---@type string|nil
local parsers_error

---Whether both parsers can be loaded. Checked once per session.
---@return boolean ok
---@return string|nil err which parser is missing
function M.parsers_ok()
  if parsers_found == nil then
    parsers_found = true
    for _, lang in ipairs(PARSERS) do
      -- 0.11 returns nil and a message for a missing parser; some versions throw instead.
      local ok, added = pcall(vim.treesitter.language.add, lang)
      if not (ok and added) then
        parsers_found = false
        parsers_error = ("tree-sitter parser %s not found"):format(lang)
        break
      end
    end
  end
  return parsers_found, parsers_error
end

---@class rubric.render.Context
---@field buf integer
---@field root TSNode root of the `markdown` tree
---@field inline TSNode[] roots of the `markdown_inline` trees that touch the rows to draw, in buffer order
---@field inline_rows integer[] the row each tree of `inline` starts on
---@field inline_parser vim.treesitter.LanguageTree|nil the `markdown_inline` parser, with the trees parsed so far
---@field complete boolean every row the elements asked for is parsed: false when that took longer than 'redrawtime' or threw
---@field first integer first row to draw, 0-based
---@field last integer row after the last one to draw, 0-based exclusive
---@field reveal integer|nil row that shows its original text
---@field config rubric.Config
---@field private answers table<string, any> what `shared()` was answered, by key: one table for the contexts of a draw
---@field private blocks rubric.scroll.Block[] what `scroll()` was asked for: one list for the contexts of a draw
---@field keeps_conceals boolean|nil the buffer keeps the conceals of Neovim's own Markdown highlighting, and its windows the height made for its lines (an LSP float): see `render()`
local Context = {}
Context.__index = Context

---Whether `row` is one this context draws. A node can reach into two drawn ranges (a list item
---longer than the gap between two windows): each context draws its own rows of it.
---@param row integer 0-based
---@return boolean
function Context:in_range(row)
  return row >= self.first and row < self.last
end

---Place an extmark in rubric's namespace, unless `row` is the revealed row or outside the
---context's rows (it would be drawn twice when another context has that row).
---@param row integer 0-based
---@param col integer 0-based
---@param opts vim.api.keyset.set_extmark
function Context:mark(row, col, opts)
  if row == self.reveal or not self:in_range(row) then
    return
  end
  opts.strict = false
  vim.api.nvim_buf_set_extmark(self.buf, M.ns, row, col, opts)
end

---Place an extmark in rubric's namespace on any of the context's rows, the revealed one too.
---Only for decoration that hides or replaces no text (the band of a code block): the revealed
---row must still show its original text.
---@param row integer 0-based
---@param col integer 0-based
---@param opts vim.api.keyset.set_extmark
function Context:decorate(row, col, opts)
  if not self:in_range(row) then
    return
  end
  opts.strict = false
  vim.api.nvim_buf_set_extmark(self.buf, M.ns, row, col, opts)
end

---Place an extmark in rubric's namespace on any row of the buffer: outside the context's rows
---and on the revealed row too. Only for an element drawn as a whole, which decides itself what
---the cursor reveals and guards with `shared()` against drawing twice (a Mermaid diagram).
---@param row integer 0-based
---@param col integer 0-based
---@param opts vim.api.keyset.set_extmark
function Context:place(row, col, opts)
  opts.strict = false
  vim.api.nvim_buf_set_extmark(self.buf, M.ns, row, col, opts)
end

---What `make()` returns, called once for each `key` in a draw. The contexts of a draw share the
---answer: an element that reaches into two of them is drawn as a whole by the first one.
---@generic T
---@param key string
---@param make fun(): T
---@return T
function Context:shared(key, make)
  if self.answers[key] == nil then
    self.answers[key] = make()
  end
  return self.answers[key]
end

---Whether a drawing can be shown with `scroll()` in place of the rows `first` to `last` now. To be asked
---once in a draw for each drawing.
---@param first integer 0-based
---@param last integer 0-based
---@return boolean
function Context:can_scroll(first, last)
  return require("rubric.scroll").can_show(self.buf, first, last)
end

---Show a drawing in place of rows of the buffer, cut to the window with a scroll bar when it is wider
---(lua/rubric/scroll.lua). It is placed when all elements are drawn. As with `place()`, for an
---element drawn as a whole: once for each drawing, whatever part of it the context has.
---@param block rubric.scroll.Block
function Context:scroll(block)
  self.blocks[#self.blocks + 1] = block
end

---Whether `row` is hidden, as an element drawn before gave it to `scroll()`: marks on it would not
---show. There may be thousands of such rows: Neovim counts them to those a window shows.
---@param row integer 0-based
---@return boolean
function Context:is_hidden(row)
  for _, block in ipairs(self.blocks) do
    if row >= block.first and row <= block.last then
      return row ~= self.reveal
    end
  end
  return false
end

---The text of `row`.
---@param row integer 0-based
---@return string
function Context:line(row)
  return vim.api.nvim_buf_get_lines(self.buf, row, row + 1, false)[1] or ""
end

---The rows of `ranges`, sorted and with those that overlap or touch joined.
---@param ranges { [1]: integer, [2]: integer }[] sorted in place
---@return { [1]: integer, [2]: integer }[]
local function merge(ranges)
  table.sort(ranges, function(a, b)
    return a[1] < b[1]
  end)
  local merged = {}
  for _, range in ipairs(ranges) do
    local prev = merged[#merged]
    if prev and range[1] <= prev[2] then
      prev[2] = math.max(prev[2], range[2])
    else
      merged[#merged + 1] = { range[1], range[2] }
    end
  end
  return merged
end

---The row ranges to draw in `buf`: each window's visible range with MARGIN around it, sorted
---and merged. Empty when no window shows the buffer.
---@param buf integer
---@return { [1]: integer, [2]: integer }[] 0-based, end exclusive
function M.ranges(buf)
  local count = vim.api.nvim_buf_line_count(buf)
  local ranges = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local top = vim.fn.line("w0", win) - 1
    local bot = vim.fn.line("w$", win)
    ranges[#ranges + 1] = { math.max(0, top - M.MARGIN), math.min(count, bot + M.MARGIN) }
  end
  return merge(ranges)
end

---The row the current window's cursor is on, when that window shows `buf`.
---@param buf integer
---@return integer|nil 0-based
function M.reveal_row(buf)
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(win) ~= buf then
    return nil
  end
  return vim.api.nvim_win_get_cursor(win)[1] - 1
end

---Remove every rubric mark from `buf`.
---@param buf integer
function M.clear(buf)
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  end
end

---The roots of the `markdown_inline` trees that touch the rows `first` to `last` (exclusive), in
---buffer order: one per paragraph, heading text or table cell. Only the regions parsed so far have
---a tree. The rows are compared with the regions, which the parser keeps as plain tables, at the
---index of their tree: asking every tree of a long table for its range is some 30 times slower.
---@param parser vim.treesitter.LanguageTree|nil the `markdown_inline` parser
---@param first integer
---@param last integer
---@return TSNode[]
---@return table<integer, integer[]> columns by row: the columns the trees returned start at, in order
---@return integer[] rows the row each tree returned starts on
local function inline_between(parser, first, last)
  if not parser then
    return {}, {}, {}
  end
  ---@type { node: TSNode, first: integer, col: integer }[]
  local found = {}
  local trees = parser:trees()
  -- pairs(): the list of trees has holes where a region is not parsed yet.
  for index, region in pairs(parser:included_regions()) do
    local tree = trees[index]
    local from, to = region[1], region[#region]
    if tree and from and from[1] < last and to[4] >= first then
      found[#found + 1] = { node = tree:root(), first = from[1], col = from[2] }
    end
  end
  table.sort(found, function(a, b)
    if a.first ~= b.first then
      return a.first < b.first
    end
    return a.col < b.col
  end)
  local nodes, columns, rows = {}, {}, {}
  for i, root in ipairs(found) do
    nodes[i], rows[i] = root.node, root.first
    columns[root.first] = columns[root.first] or {}
    table.insert(columns[root.first], root.col)
  end
  return nodes, columns, rows
end

---A mark an element asked a recorder for.
---@class rubric.render.RecordedMark
---@field row integer 0-based
---@field col integer 0-based
---@field opts vim.api.keyset.set_extmark

---A context that places no extmarks: `mark()` and `decorate()` note what they are asked for in
---`marks`. An element drawn through it tells what it would show, whatever is drawn now (it has
---no revealed row).
---@class rubric.render.Recorder : rubric.render.Context
---@field marks rubric.render.RecordedMark[] in asking order
---@field inline_columns table<integer, integer[]> by row: the columns the trees of `inline` start at, in order
local Recorder = setmetatable({}, { __index = Context })
Recorder.__index = Recorder

---Note the mark, unless `row` is outside the recorder's rows.
---@param row integer 0-based
---@param col integer 0-based
---@param opts vim.api.keyset.set_extmark
function Recorder:mark(row, col, opts)
  if self:in_range(row) then
    self.marks[#self.marks + 1] = { row = row, col = col, opts = opts }
  end
end

---Note the mark, unless `row` is outside the recorder's rows.
---@param row integer 0-based
---@param col integer 0-based
---@param opts vim.api.keyset.set_extmark
function Recorder:decorate(row, col, opts)
  self:mark(row, col, opts)
end

---A recorder for the rows `first` to `last` (exclusive) of this context's buffer, which may reach
---outside the context's own rows. A table measures its cells with one: what the inline elements
---hide and add in a cell must not depend on the cursor's row.
---@param first integer 0-based
---@param last integer 0-based, exclusive
---@return rubric.render.Recorder
function Context:recorder(first, last)
  local inline, inline_columns, inline_rows = inline_between(self.inline_parser, first, last)
  return setmetatable({
    buf = self.buf,
    root = self.root,
    inline = inline,
    inline_rows = inline_rows,
    inline_columns = inline_columns,
    inline_parser = self.inline_parser,
    complete = self.complete,
    first = first,
    last = last,
    config = self.config,
    blocks = {},
    marks = {},
  }, Recorder)
end

---What already failed to draw ("headings", "the buffer"): each is reported once. Not by
---message: one that carries a row or an address would be new on every render.
---@type table<string, boolean>
local draw_failed = {}

---Report a caught drawing error, once for each `what`: a warning to the user and the full
---error in the log. Never throws (it runs in the parse callback of M.render): a report that
---fails is dropped.
---@param what string what could not be drawn, e.g. "headings" or "the buffer"
---@param err any the caught error
local function warn_draw_error(what, err)
  if draw_failed[what] then
    return
  end
  draw_failed[what] = true
  local util = require("rubric.util")
  pcall(require("rubric.log").warn, "render: cannot draw %s: %s", what, tostring(err))
  -- vim.notify() may be a plugin's.
  pcall(util.notify, ("render: cannot draw %s: %s"):format(what, util.error_message(err)), vim.log.levels.WARN)
end

---Draw the rows of `ranges`. An element that fails is reported (warn_draw_error()) and skipped
---for the rest of this draw: the other elements are still drawn.
---@param buf integer
---@param parser vim.treesitter.LanguageTree the `markdown` parser
---@param tree TSTree its tree
---@param ranges { [1]: integer, [2]: integer }[]
---@param reveal integer|nil
---@param keeps_conceals boolean|nil
---@param complete boolean whether every row the elements asked for is parsed
local function draw(buf, parser, tree, ranges, reveal, keeps_conceals, complete)
  M.clear(buf)
  require("rubric.scroll").begin(buf)
  local config = require("rubric.config").get()
  local root = tree:root()
  local inline_parser = parser:children().markdown_inline
  local contexts = {}
  ---@type table<string, any>
  local answers = {}
  ---@type rubric.scroll.Block[]
  local blocks = {}
  for i, range in ipairs(ranges) do
    local inline, _, inline_rows = inline_between(inline_parser, range[1], range[2])
    contexts[i] = setmetatable({
      buf = buf,
      root = root,
      inline = inline,
      inline_rows = inline_rows,
      inline_parser = inline_parser,
      complete = complete,
      first = range[1],
      last = range[2],
      reveal = reveal,
      config = config,
      answers = answers,
      blocks = blocks,
      keeps_conceals = keeps_conceals,
    }, Context)
  end
  for _, name in ipairs(ELEMENTS) do
    local ok, err = pcall(function()
      local element = require(name)
      for _, ctx in ipairs(contexts) do
        element.render(ctx)
      end
    end)
    if not ok then
      warn_draw_error(name:match("[^.]+$"), err)
    end
  end
  local ok, err = pcall(function()
    require("rubric.scroll").place(buf, M.ns, blocks, reveal)
  end)
  if not ok then
    warn_draw_error("what is wider than the window", err)
  end
end

---Rubric's own Markdown parsers, by buffer.
---@type table<integer, vim.treesitter.LanguageTree>
local own_parsers = {}

-- The injected languages of rubric's own parsers: only the inline elements. The languages of code
-- blocks are left to Neovim's parser, which colors them: here they would cost time, and an error in
-- one of them (a query that does not match its parser) would end the parse.
-- The second pattern injects nothing, as it names no language. A query with a combined injection makes
-- Neovim read the regions of the whole buffer at once, not of the parsed rows only: otherwise each
-- scrolled line would give other regions, and all of them would be parsed again.
local INJECTIONS = {
  markdown = [[
    ([(inline) (pipe_table_cell)] @injection.content
      (#set! injection.language "markdown_inline"))
    ((html_block) @injection.content
      (#set! injection.combined))
  ]],
  markdown_inline = "",
}

---The parsers an asynchronous parse runs on, and the start of the last render() that waits for it to
---end. Two parses at a time on one parser would mix up their trees: see get_parser().
---@type table<vim.treesitter.LanguageTree, true>
local parsing = {}
---@type table<vim.treesitter.LanguageTree, fun()>
local waiting = {}

---The parsers with a parse that threw since the last render() started: some trees may be missing, or
---be those of the text before an edit. Weak keys: a parser of get_filled_parser() is dropped at the
---next edit.
---@type table<vim.treesitter.LanguageTree, true>
local threw = setmetatable({}, { __mode = "k" })

---A parser of the text of a buffer with other text in the table rows tree-sitter cannot read
---(tables.fill_rows()).
---@class rubric.render.Filled
---@field tick integer the `changedtick` of the text
---@field parser vim.treesitter.LanguageTree|nil nil when the text has no such row

---@type table<integer, rubric.render.Filled> by buffer
local filled_parsers = {}

---Drop rubric's own parser of `buf`: it follows the text no more. A parse that runs on it may never
---end.
---@param buf integer
local function drop_parser(buf)
  local filled = filled_parsers[buf]
  if filled then
    filled_parsers[buf] = nil
    if filled.parser then
      waiting[filled.parser] = nil
    end
  end
  local parser = own_parsers[buf]
  if parser then
    own_parsers[buf] = nil
    parsing[parser] = nil
    waiting[parser] = nil
    threw[parser] = nil
  end
end

---Make a parse of `parser` that throws end with the trees made so far. An asynchronous parse runs in
---steps, and Neovim tells nobody of an error in a later one: the renders would wait for its end for
---ever. LanguageTree:_parse() is what each step runs; it is private: without it nothing is caught.
---@param buf integer
---@param parser table a vim.treesitter.LanguageTree
local function catch_errors(buf, parser)
  local parse = parser._parse
  if type(parse) ~= "function" then
    return
  end
  local reported = false
  parser._parse = function(self, ...)
    -- LuaJIT lets a step be suspended inside a pcall.
    local ok, trees, finished = pcall(parse, self, ...)
    if ok then
      return trees, finished
    end
    threw[parser] = true
    if not reported then
      reported = true
      require("rubric.log").warn("render: parsing buffer %d failed: %s", buf, tostring(trees))
    end
    return self:trees(), true
  end
end

---The `markdown` parser rubric draws `buf` from: one of its own, not the one Neovim caches for the
---buffer (vim.treesitter.get_parser()). An asynchronous parse stops every few milliseconds, also in
---the middle of an inline element's region, and goes on with the state the parser is in then.
---Neovim's highlighter parses the cached one at any time: a region parsed on both sides of that would
---get a tree of other text, and keep it until it is edited. And for a buffer of another language (a
---listed filetype such as "quarto", or one enabled by :Rubric enable) get_parser() would replace the
---cached parser, taking it from its other users.
---vim.treesitter._create_parser() is the only way to get a buffer parser that follows edits
---without that cache (0.11 and 0.12); it is private, so it is called in a pcall.
---@param buf integer
---@return vim.treesitter.LanguageTree|nil parser nil when `buf` is not loaded or cannot have one
local function get_parser(buf)
  if not vim.api.nvim_buf_is_loaded(buf) then
    return nil
  end
  if not own_parsers[buf] then
    local ok, parser = pcall(vim.treesitter._create_parser, buf, "markdown", { injections = INJECTIONS })
    if not ok or not parser then
      require("rubric.log").warn("render: cannot create a markdown parser for buffer %d: %s", buf, parser)
      return nil
    end
    own_parsers[buf] = parser
    catch_errors(buf, parser)
    -- The buffer may be unloaded without a BufUnload event.
    parser:register_cbs({
      on_detach = function()
        if own_parsers[buf] == parser then
          drop_parser(buf)
        end
      end,
    })
  end
  return own_parsers[buf]
end

---The parser to draw `buf` from when it has table rows tree-sitter cannot read: one of a text of the
---same length with other ones in their place. Its trees are of the text at one `changedtick`: it does
---not follow edits.
---@param buf integer
---@return vim.treesitter.LanguageTree|nil parser nil when there is no such row
local function get_filled_parser(buf)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local filled = filled_parsers[buf]
  if filled and filled.tick == tick then
    return filled.parser
  end
  local tables = require("rubric.tables")
  local lines = tables.fill_rows(vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  local parser
  if lines then
    parser = vim.treesitter.get_string_parser(tables.source(lines), "markdown", { injections = INJECTIONS })
    catch_errors(buf, parser)
  end
  filled_parsers[buf] = { tick = tick, parser = parser }
  return parser
end

---Neovim's `markdown` parser of `buf`, the one highlighting uses. Its injected languages color the
---code blocks.
---@param buf integer
---@return vim.treesitter.LanguageTree|nil parser nil when the filetype of `buf` is of another language
local function get_shared_parser(buf)
  if vim.treesitter.language.get_lang(vim.bo[buf].filetype) ~= "markdown" then
    return nil
  end
  return vim.treesitter.get_parser(buf, "markdown", { error = false })
end

---The root of the `markdown` tree of `buf`, parsed now: the tree of the last draw may be behind
---the text. Only the blocks are parsed (no range is given, so no injected language is), which is
---what a reader of tables needs (lua/rubric/align.lua). For a buffer rubric renders: for another
---one this would create a parser of rubric's own that nothing forgets.
---@param buf integer
---@return TSNode|nil root nil when the buffer has no parser or cannot be parsed
function M.root(buf)
  local parser = get_parser(buf)
  if not parser then
    return nil
  end
  local ok, trees = pcall(parser.parse, parser)
  if not ok or type(trees) ~= "table" or not trees[1] then
    require("rubric.log").warn("render: parsing buffer %d failed: %s", buf, tostring(trees))
    return nil
  end
  return trees[1]:root()
end

---Whether `query` has the pattern of queries/markdown/injections.scm.
---@param query vim.treesitter.Query|nil
---@return boolean
local function reads_all_names(query)
  return type(query) == "table" and vim.list_contains(query.captures, "_rubric")
end

---Make Neovim's parser of `buf` read the block languages that queries/markdown/injections.scm adds
---(`c++`, `{.python}`). A parser made before rubric was on 'runtimepath' (a lazy-loaded plugin)
---keeps the injection query of that time, and nothing public replaces it: the field is private,
---hence the pcall. Such a parser would go on without colors for these blocks.
---@param buf integer
---@return boolean changed whether the query was replaced: the buffer must be parsed again
function M.sync_injections(buf)
  local ok, changed = pcall(function()
    local parser = get_shared_parser(buf) --[[@as table]]
    if not parser or reads_all_names(parser._injection_query) then
      return false
    end
    local query = vim.treesitter.query.get("markdown", "injections")
    if not reads_all_names(query) then
      -- Neovim keeps a query it has read; it misses a 'runtimepath' changed in an autocommand.
      ---@diagnostic disable-next-line: undefined-field
      vim.treesitter.query.get:clear("markdown", "injections")
      query = vim.treesitter.query.get("markdown", "injections")
    end
    if not reads_all_names(query) then
      return false
    end
    parser._injection_query = query
    return true
  end)
  return ok and changed
end

---Make the next parse of Neovim's parser of `buf` start over, injected languages included: a code
---block parsed before its language got an alias (lua/rubric/languages.lua) has no injected tree
---until then.
---@param buf integer
function M.invalidate(buf)
  local ok, parser = pcall(get_shared_parser, buf)
  if ok and parser then
    pcall(parser.invalidate, parser, true)
  end
end

---The number of the last render() of each buffer, and of the last one of all.
---@type table<integer, integer>
local last_render = {}
local renders = 0

---Whether LanguageTree:parse() takes a list of ranges. Neovim 0.11 takes only one.
local PARSES_LISTS = vim.fn.has("nvim-0.12") == 1

---The ranges of the last parse of inline elements of a parser when it ended with an error, a timeout
---most often: tree-sitter may have stopped in the middle of a cell or paragraph of them.
---@type table<vim.treesitter.LanguageTree, { [1]: integer, [2]: integer }[]>
local stopped = setmetatable({}, { __mode = "k" })

---Drop what is left of a stopped parse of inline elements, before other rows are parsed. Tree-sitter
---goes on with a parse it stopped in, whatever text it is given next: a row would get a tree with
---nodes of the cell or paragraph where the time ran out. The trees made so far stay, and so does a
---stopped parse of the blocks: it is of the same text, and the next one goes on from there.
---@param parser vim.treesitter.LanguageTree
local function drop_stopped(parser)
  local inline_parser = parser:children().markdown_inline --[[@as table?]]
  if inline_parser then
    -- `_parser` is private.
    pcall(function()
      inline_parser._parser:reset()
    end)
  end
end

---Parse `ranges` with `parser`, asynchronously, and call `on_parsed`; then start the render() that waits
---for the parser, unless `on_parsed` goes on parsing. Not to be called while the parser parses.
---Several ranges are parsed one after another where Neovim takes only one: the parser parses until the
---last of them ends. An error ends them all.
---@param parser vim.treesitter.LanguageTree
---@param ranges { [1]: integer, [2]: integer }[]|nil 0-based, end exclusive, sorted, one at least; nil: only the blocks
---@param is_wanted fun(): boolean whether to go on with the next range
---@param on_parsed fun(err: any) `err` is nil when the ranges are parsed, or not wanted any more; must not throw
local function parse(parser, ranges, is_wanted, on_parsed)
  local function ended(err)
    parsing[parser] = nil
    if ranges then
      stopped[parser] = err and ranges or nil
    end
    on_parsed(err)
    local start = waiting[parser]
    if start and not parsing[parser] then
      waiting[parser] = nil
      -- Later: a parse of the same rows asked for in a parse callback gets the result of the one
      -- that ended, a timeout too.
      vim.schedule(start)
    end
  end

  ---@param rows any what LanguageTree:parse() takes
  ---@param on_done fun(err: any)
  local function run(rows, on_done)
    local ok, parse_err = pcall(parser.parse, parser, rows, function(err, trees)
      on_done(not trees and (err or "no tree") or err)
    end)
    if not ok then
      ended(parse_err)
    end
  end

  parsing[parser] = true
  -- The same rows again go on where the time ran out: a paragraph may take longer than 'redrawtime'.
  -- (Neovim itself resets the parser at an edit.)
  if ranges and stopped[parser] and not vim.deep_equal(stopped[parser], ranges) then
    drop_stopped(parser)
  end
  if not ranges or #ranges == 1 then
    run(ranges and ranges[1], ended)
    return
  end
  if PARSES_LISTS then
    run(ranges, ended)
    return
  end

  local source = parser:source()
  ---The `changedtick` of the text; nil for a parser of a string, which never changes.
  local function tick()
    return type(source) == "number" and vim.api.nvim_buf_get_changedtick(source) or nil
  end
  local first_tick
  local function run_from(index)
    run(ranges[index], function(err)
      if err then
        -- Later, as in ended(): `on_parsed` may ask for this range again.
        vim.schedule(function()
          ended(err)
        end)
        return
      end
      if not is_wanted() then
        ended()
        return
      end
      if index == 1 then
        first_tick = tick()
      elseif tick() ~= first_tick then
        -- Neovim starts only the range it parses again after an edit: the ones before may have lost
        -- their trees.
        run_from(1)
        return
      end
      if index == #ranges then
        ended()
      else
        run_from(index + 1)
      end
    end)
  end
  run_from(1)
end

---Drop rubric's own parser of `buf`: its buffer is unloaded, which detaches the parser.
---@param buf integer
function M.forget(buf)
  drop_parser(buf)
  last_render[buf] = nil
end

---Buffers whose parse failed, so the failure is logged once per buffer.
---@type table<integer, boolean>
local parse_failed = {}

local function warn_parse_error(buf, err)
  if not parse_failed[buf] then
    parse_failed[buf] = true
    require("rubric.log").warn("render: parsing buffer %d failed: %s", buf, tostring(err))
  end
end

---The rows to parse to draw `ranges` with every table in them measured: each range, and the rows not
---measured yet of the tables that reach into it.
---@param buf integer
---@param root TSNode root of the `markdown` tree
---@param ranges { [1]: integer, [2]: integer }[]
---@param keeps_conceals boolean|nil passed on to the tables element, which decides whether tables are drawn
---@return { [1]: integer, [2]: integer }[] 0-based, end exclusive, sorted and merged
local function with_tables(buf, root, ranges, keeps_conceals)
  local tables = require("rubric.elements.tables")
  local widened = {}
  for i, range in ipairs(ranges) do
    widened[i] = { tables.widen(root, buf, range[1], range[2], keeps_conceals) }
  end
  return merge(widened)
end

---Whether each of `ranges` lies within one of `parsed`.
---@param parsed { [1]: integer, [2]: integer }[]
---@param ranges { [1]: integer, [2]: integer }[]
---@return boolean
local function covers(parsed, ranges)
  for _, range in ipairs(ranges) do
    local found = false
    for _, rows in ipairs(parsed) do
      found = found or (rows[1] <= range[1] and rows[2] >= range[2])
    end
    if not found then
      return false
    end
  end
  return true
end

---Parse the visible part of `buf`, and the rows not measured yet of the tables in it, and draw the
---visible part. The blocks are parsed first: they tell how far the tables reach. `on_done`, if
---given, is called with the revealed row once the marks are drawn: at once when the tree is up to
---date, later otherwise. An error while drawing is caught and reported once, and `on_done` is still
---called.
---A call made while an earlier one of the same buffer still parses takes its place: the earlier one
---neither draws nor calls its `on_done`, and the call starts when the parse that runs has ended.
---@param buf integer
---@param is_current fun(): boolean whether the buffer should still be drawn when parsing ends
---@param on_done? fun(reveal: integer|nil)
---@param keeps_conceals? boolean the buffer keeps the conceals of Neovim's own Markdown highlighting (lua/rubric/attach.lua): the elements that need them gone, or that add screen lines, leave it alone
function M.render(buf, is_current, on_done, keeps_conceals)
  if #M.ranges(buf) == 0 then
    return
  end
  local own_parser = get_parser(buf)
  if not own_parser then
    return
  end
  -- The parser to draw from: rubric's own one, or that of get_filled_parser().
  local parser = own_parser

  -- The cursor may move many times while a long table is parsed: only the last call draws, not
  -- each of them, one after the other, when the parse ends.
  renders = renders + 1
  local this_render = renders
  last_render[buf] = this_render
  local function is_wanted()
    return last_render[buf] == this_render and vim.api.nvim_buf_is_valid(buf) and is_current()
  end

  local function done()
    if on_done then
      on_done(M.reveal_row(buf))
    end
  end

  ---The parser the rows of `ranges` are to be drawn from now.
  ---@param ranges { [1]: integer, [2]: integer }[]
  ---@return vim.treesitter.LanguageTree
  local function parser_for(ranges)
    local tree = own_parser:trees()[1]
    for _, range in ipairs(tree and ranges or {}) do
      if require("rubric.tables").needs_filling(tree:root(), buf, range[1], range[2]) then
        return get_filled_parser(buf) or own_parser
      end
    end
    return own_parser
  end

  ---@type fun()
  local start
  ---@type fun(next: vim.treesitter.LanguageTree)
  local parse_blocks

  ---Go on with another parser, or start again, when what is parsed is not what is to be drawn now.
  ---@return boolean moved the caller has nothing left to do
  local function follow()
    local filled = filled_parsers[buf]
    if parser ~= own_parser then
      if not filled or filled.parser ~= parser or filled.tick ~= vim.api.nvim_buf_get_changedtick(buf) then
        -- The text was edited while this parser, which does not follow it, parsed.
        start()
        return true
      end
      return false
    end
    local ok, next = pcall(parser_for, M.ranges(buf))
    if not ok then
      warn_parse_error(buf, next)
    elseif next ~= parser then
      parse_blocks(next)
      return true
    end
    return false
  end

  -- An error that leaves a parse callback keeps its range marked as being parsed in the
  -- LanguageTree, so no later parse of it would draw: the callbacks below catch theirs.
  ---@param complete boolean whether every row the elements asked for is parsed
  local function draw_now(complete)
    if follow() then
      return
    end
    -- Ranges and the cursor are read now: they may have moved while the parse ran.
    local tree = parser:trees()[1]
    if tree then
      local ok, err =
        pcall(draw, buf, parser, tree, M.ranges(buf), M.reveal_row(buf), keeps_conceals, complete and not threw[parser])
      if not ok then
        warn_draw_error("the buffer", err)
      end
    end
    done()
  end

  ---Parse `ranges`, then call `on_parsed`, unless the buffer is not to be drawn any more.
  ---@param ranges { [1]: integer, [2]: integer }[]|nil nil: only the blocks
  ---@param on_parsed fun(err: any) `err` is nil when the ranges are parsed
  local function parse_ranges(ranges, on_parsed)
    parse(parser, ranges, is_wanted, function(err)
      if is_wanted() then
        on_parsed(err)
      end
    end)
  end

  ---Parse what drawing needs, and draw. `parsed` are the ranges parsed so far.
  ---@param parsed { [1]: integer, [2]: integer }[]|nil
  local function parse_and_draw(parsed)
    if follow() then
      return
    end
    local ranges, tree = M.ranges(buf), parser:trees()[1]
    if #ranges == 0 or not tree then
      draw_now(false)
      return
    end
    local ok, wanted = pcall(with_tables, buf, tree:root(), ranges, keeps_conceals)
    if not ok then
      -- Drawing fails in the same way, and reports it.
      wanted = ranges
    end
    if parsed and covers(parsed, wanted) then
      draw_now(ok)
      return
    end
    parse_ranges(wanted, function(err)
      if not err then
        -- Not drawn yet if a window was scrolled to other rows meanwhile, or a table grew.
        parse_and_draw(wanted)
        return
      end
      warn_parse_error(buf, err)
      if vim.deep_equal(wanted, ranges) then
        done()
        return
      end
      -- E.g. a table too long to parse within 'redrawtime': draw it with what is parsed of it.
      -- The next draw goes on from there.
      parse_ranges(ranges, function(ranges_err)
        if ranges_err then
          done()
        else
          draw_now(false)
        end
      end)
    end)
  end

  ---Parse the blocks with `next`, then draw from it. When another render() parses with it, start again
  ---once that has ended.
  ---@param next vim.treesitter.LanguageTree
  function parse_blocks(next)
    parser = next
    if parsing[parser] then
      waiting[parser] = start
      return
    end
    threw[parser] = nil
    parse_ranges(nil, function(err)
      if err then
        -- E.g. "TIMEOUT" past 'redrawtime'. Keep the marks drawn before, and report the attempt
        -- as done, so moving the cursor on the same line does not parse again and again.
        warn_parse_error(buf, err)
        done()
        return
      end
      parse_and_draw()
    end)
  end

  function start()
    if is_wanted() then
      parse_blocks(own_parser)
    end
  end
  start()
end

return M
