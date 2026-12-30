-- Neovim's own Markdown conceals are off in rendered buffers, and only there: those of tree-sitter
-- (lua/rubric/conceals.lua) and those of the bundled syntax file (lua/rubric/legacy_conceals.lua,
-- the "syntax file" cases). The cases before those run with tree-sitter highlighting on, so they compare
-- the text on the screen, never its colors. rubric hides emphasis markers, backticks and link
-- URLs itself (lua/rubric/elements/inline.lua), so the cases run with its inline elements off,
-- but for the one that shows both at work: what is hidden then is hidden by Neovim.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

-- rubric's inline elements, all off.
local INLINE_OFF = {
  emphasis = { enabled = false },
  inline_code = { enabled = false },
  links = { enabled = false },
  images = { enabled = false },
}

local function inline_off()
  child.lua("require('rubric').setup(...)", { INLINE_OFF })
end

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.setup()
      inline_off()
    end,
    post_once = child.stop,
  },
})

local FIXTURE = "tests/fixtures/conceals.md"

-- What Neovim's Markdown highlight queries conceal in tests/fixtures/conceals.md, and rubric
-- does not render itself.
local MARKERS = {
  "*emphasis*",
  "**strong**",
  "`code`",
  "[link](http://example.com)",
  "&amp;",
}

-- The opening fence of the code block. Neovim's queries conceal its whole line; rubric hides its
-- text and shows the language as a label on that line (lua/rubric/elements/code.lua).
local FENCE = "```lua"

local H1 = "◉ Title"

-- Open the fixture with tree-sitter highlighting on (Neovim 0.11 does not start it for Markdown)
-- and the cursor on the blank line 2, which has nothing to reveal.
local function open(path)
  child.cmd("edit " .. vim.fn.fnameescape(path or FIXTURE))
  child.lua("vim.treesitter.start()")
  child.cmd("normal! 2G")
end

local function has(text, needle)
  return text:find(needle, 1, true) ~= nil
end

local function shows_all(text)
  for _, marker in ipairs(MARKERS) do
    if not has(text, marker) then
      return false
    end
  end
  return true
end

local function shows_none(text)
  for _, marker in ipairs(MARKERS) do
    if has(text, marker) then
      return false
    end
  end
  return not has(text, FENCE)
end

-- Highlighting is parsed and drawn asynchronously: poll the screen until `pred(text)` holds.
-- Returns the last screen text, for the failure message of the expectation that follows.
local function wait_screen(pred)
  local text = helpers.screen_text(child)
  local deadline = vim.uv.now() + 2000
  while not pred(text) and vim.uv.now() < deadline do
    vim.uv.sleep(20)
    text = helpers.screen_text(child)
  end
  return text
end

local function expect_markers_shown()
  local text = wait_screen(shows_all)
  for _, marker in ipairs(MARKERS) do
    eq({ marker, has(text, marker) }, { marker, true })
  end
end

local function expect_markers_hidden()
  local text = wait_screen(shows_none)
  for _, marker in ipairs(MARKERS) do
    eq({ marker, has(text, marker) }, { marker, false })
  end
  eq({ FENCE, has(text, FENCE) }, { FENCE, false })
end

local function has_highlighter()
  return child.lua_get("vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] ~= nil")
end

-- The number of `conceal` and `conceal_lines` directives in a parsed query: the text of a query
-- (Lua code, run in the child), or nil for the query Neovim uses for `lang`.
local function conceal_directives(lang, text_code)
  return child.lua(
    ([[
      local lang = ...
      local text = %s
      local query = text and vim.treesitter.query.parse(lang, text)
        or vim.treesitter.query.get(lang, "highlights")
      local count = 0
      for _, pattern in pairs(query.info.patterns) do
        for _, predicate in ipairs(pattern) do
          if predicate[1] == "set!" then
            for i = 2, #predicate do
              if predicate[i] == "conceal" or predicate[i] == "conceal_lines" then
                count = count + 1
              end
            end
          end
        end
      end
      return count
    ]]):format(text_code or "nil"),
    { lang }
  )
end

-- The number of `conceal_lines` extmarks Neovim's highlighter placed in the current buffer.
local function conceal_lines_marks()
  return child.lua([[
    local ns = vim.api.nvim_get_namespaces()["nvim.treesitter.highlighter"]
    local count = 0
    if ns then
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })) do
        if mark[4].conceal_lines then
          count = count + 1
        end
      end
    end
    return count
  ]])
end

T["a rendered buffer shows what Neovim's Markdown queries conceal"] = function()
  open()
  eq(child.wo.conceallevel, 2)
  expect_markers_shown()
  local text = helpers.screen_text(child)
  -- The fence lines are not concealed as lines: they are rubric's rows of the code block, the
  -- opening one with the label, between the blank line before the block and the code.
  local rows = vim.tbl_map(vim.trim, vim.split(text, "\n"))
  eq({ rows[6], rows[7], rows[8], rows[9], rows[10] }, { "", "lua", "local x = 1", "", "" })
  eq(has(text, "```"), false)
  -- rubric's own rendering is unchanged.
  eq(has(text, H1), true)
  eq(has(text, "# Title"), false)
  eq(has_highlighter(), true)
end

T["rubric's inline elements hide their own markers, and the rest shows as written"] = function()
  child.lua("require('rubric').setup()")
  open()
  local text = wait_screen(function(screen)
    return has(screen, "Some emphasis and strong text.")
  end)
  eq(has(text, "Some emphasis and strong text."), true)
  eq(has(text, "A code span and a ↗ link."), true)
  -- What rubric does not render is not hidden by Neovim either.
  eq(has(text, "&amp;"), true)
  -- The fence is hidden by rubric's code block, which keeps its line.
  eq(has(text, FENCE), false)
  eq(conceal_lines_marks(), 0)
end

T["a rendered buffer's highlighter does not compute concealed lines"] = function()
  open()
  expect_markers_shown()
  eq(conceal_lines_marks(), 0)
  eq(child.lua_get("vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()]._conceal_line == true"), false)
  for _, lang in ipairs({ "markdown", "markdown_inline" }) do
    eq(child.lua_get(("type(require('rubric.conceals').queries().%s)"):format(lang)), "string")
    eq(conceal_directives(lang, ("require('rubric.conceals').queries().%s"):format(lang)), 0)
  end
end

T["the global queries and other buffers keep their conceals"] = function()
  local before = { conceal_directives("markdown"), conceal_directives("markdown_inline") }
  eq(before[1] > 0, true)
  eq(before[2] > 0, true)
  open()
  expect_markers_shown()
  eq({ conceal_directives("markdown"), conceal_directives("markdown_inline") }, before)

  -- A second Markdown buffer that rubric does not render.
  child.lua("require('rubric').setup(vim.tbl_extend('error', { enabled = false }, ...))", { INLINE_OFF })
  local copy = child.fn.tempname() .. ".md"
  child.fn.writefile(child.fn.readfile(FIXTURE), copy)
  open(copy)
  eq(child.lua_get("require('rubric.attach').is_enabled(vim.api.nvim_get_current_buf())"), false)
  child.cmd("setlocal conceallevel=2")
  expect_markers_hidden()
  eq(conceal_lines_marks() > 0, true)
end

T[":Rubric disable brings the conceals back"] = function()
  open()
  expect_markers_shown()
  child.cmd("Rubric disable")
  eq(has_highlighter(), true)
  child.cmd("setlocal conceallevel=2")
  expect_markers_hidden()
  eq(has(helpers.screen_text(child), "# Title"), true)

  child.cmd("Rubric enable")
  expect_markers_shown()
end

T["does not start highlighting on a buffer that has none"] = function()
  helpers.edit(child, FIXTURE)
  child.cmd("normal! 2G")
  eq(
    has(
      wait_screen(function(text)
        return has(text, H1)
      end),
      H1
    ),
    true
  )
  eq(has_highlighter(), false)
  child.cmd("Rubric disable")
  child.cmd("Rubric enable")
  child.cmd("normal! gg")
  child.cmd("normal! 2G")
  eq(has_highlighter(), false)
  eq(has(helpers.screen_text(child), H1), true)
end

T["highlighting started again later loses the conceals too"] = function()
  open()
  expect_markers_shown()
  child.lua("vim.treesitter.stop()")
  eq(has_highlighter(), false)
  child.lua("vim.treesitter.start()")
  -- No cursor move or edit: drawing the window is enough to notice the new highlighter.
  expect_markers_shown()
  eq(conceal_lines_marks(), 0)
end

T["loading the buffer again keeps the conceals off"] = function()
  open()
  expect_markers_shown()

  child.cmd("edit")
  child.lua("vim.treesitter.start()")
  child.cmd("normal! 2G")
  expect_markers_shown()

  local buf = child.api.nvim_get_current_buf()
  child.cmd("enew")
  child.cmd("bdelete " .. buf)
  open()
  expect_markers_shown()
  eq(has(helpers.screen_text(child), H1), true)
  eq(child.cmd_capture("messages"), "")
  eq(helpers.notifications(child), {})
end

-- Lua code for the child: the current buffer's highlighter is the one kept in `_G.kept`.
local SAME_HIGHLIGHTER = "vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] == _G.kept"

-- LSP hover and diagnostics show Markdown in a scratch buffer written for Neovim's conceals.
T["a Markdown scratch buffer in a floating window keeps its conceals"] = function()
  child.lua(
    [[
    local lines = vim.fn.readfile(...)
    local buf = vim.lsp.util.open_floating_preview(lines, "markdown", { focusable = true })
    vim.treesitter.start(buf, "markdown")
    _G.float_buf = buf
  ]],
    { FIXTURE }
  )
  eq(child.lua_get("require('rubric.attach').is_enabled(_G.float_buf)"), true)
  local text = wait_screen(function(screen)
    return has(screen, "emphasis") and shows_none(screen)
  end)
  eq(shows_none(text), true)
  -- Enabled by the user, it is rubric's: the conceals go.
  child.lua("vim.api.nvim_buf_call(_G.float_buf, function() vim.cmd('Rubric enable') end)")
  text = wait_screen(function(screen)
    return has(screen, "*emphasis*")
  end)
  eq(has(text, "*emphasis*"), true)
end

T["a Markdown scratch buffer in a normal window loses its conceals until :Rubric disable"] = function()
  child.lua(
    [[
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.fn.readfile(...))
    vim.bo[buf].modifiable = false
    vim.bo[buf].filetype = "markdown"
    vim.treesitter.start(buf, "markdown")
    vim.api.nvim_set_current_buf(buf)
  ]],
    { FIXTURE }
  )
  eq(child.bo.buftype, "nofile")
  local text = wait_screen(function(screen)
    return has(screen, "*emphasis*")
  end)
  eq(has(text, "*emphasis*"), true)
  child.cmd("Rubric disable")
  child.cmd("setlocal conceallevel=2 concealcursor=nvic")
  text = wait_screen(function(screen)
    return has(screen, "emphasis") and shows_none(screen)
  end)
  eq(shows_none(text), true)
end

T["a highlighter that is not for Markdown is left alone"] = function()
  local path = child.fn.tempname() .. ".lua"
  child.fn.writefile({ "local x = 1", "return x" }, path)
  child.cmd("edit " .. vim.fn.fnameescape(path))
  child.lua("vim.treesitter.start()")
  child.lua("_G.kept = vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()]")
  eq(child.lua_get("_G.kept ~= nil"), true)

  child.cmd("Rubric enable")
  eq(child.lua_get("require('rubric.attach').is_enabled(vim.api.nvim_get_current_buf())"), true)
  child.cmd("normal! G")
  helpers.screen_text(child)
  eq(child.lua_get(SAME_HIGHLIGHTER), true)
  eq(child.lua_get("require('rubric.conceals').stale(vim.api.nvim_get_current_buf())"), false)

  child.cmd("Rubric disable")
  helpers.screen_text(child)
  eq(child.lua_get(SAME_HIGHLIGHTER), true)
end

T["the buffer keeps its 'syntax'"] = function()
  open()
  expect_markers_shown()
  child.cmd("Rubric disable")
  child.lua("vim.bo.syntax = 'ON'")

  child.cmd("Rubric enable")
  child.cmd("normal! 2G")
  eq(child.bo.syntax, "ON")
  -- Tree-sitter's conceals are off. Those of the syntax file, which 'syntax' loads as well
  -- (emphasis markers), stay: the syntax of a buffer with tree-sitter highlighting is not loaded
  -- again.
  local text = wait_screen(function(screen)
    return has(screen, "(http://example.com)")
  end)
  eq(has(text, "(http://example.com)"), true)
  eq(conceal_lines_marks(), 0)

  child.cmd("Rubric toggle")
  eq(child.bo.syntax, "ON")
  child.cmd("Rubric toggle")
  eq(child.bo.syntax, "ON")
  eq(conceal_lines_marks(), 0)
end

-- Lua code for the child that breaks `vim.treesitter.highlighter`, which is not a documented
-- API, for rubric (Neovim's own highlighter keeps its reference to the module).
local BROKEN_API = {
  ["no active table"] = "vim.treesitter.highlighter.active = nil",
  ["an active table of another type"] = "vim.treesitter.highlighter.active = 1",
  ["no highlighter module"] = "rawset(vim.treesitter, 'highlighter', false)",
}

T["rendering goes on without the highlighter API"] = MiniTest.new_set()

for name, code in pairs(BROKEN_API) do
  T["rendering goes on without the highlighter API"][name] = function()
    helpers.edit(child, FIXTURE)
    child.cmd("normal! 2G")
    child.lua(code)

    eq(child.lua_get("require('rubric.conceals').stale(vim.api.nvim_get_current_buf())"), false)
    child.lua("require('rubric.conceals').apply(vim.api.nvim_get_current_buf())")
    child.cmd("Rubric toggle")
    child.cmd("Rubric toggle")
    child.cmd("normal! gg")
    child.cmd("normal! 2G")
    eq(has(helpers.screen_text(child), H1), true)
    -- Neovim's own highlighter may complain about its broken module: rubric must not.
    eq(has(child.cmd_capture("messages"), "rubric/conceals.lua"), false)
    eq(helpers.notifications(child), {})
  end
end

T["queries()"] = MiniTest.new_set()

T["queries()"]["reads a query again when its list of files changes"] = function()
  local conceals = "require('rubric.conceals')"
  eq(child.lua_get(("%s.queries().markdown:find('rubric-extra', 1, true) == nil"):format(conceals)), true)

  local dir = child.fn.tempname()
  child.fn.mkdir(dir .. "/queries/markdown", "p")
  child.fn.writefile(
    { ";; extends", "; rubric-extra", '((atx_heading) @markup.heading (#set! conceal ""))' },
    dir .. "/queries/markdown/highlights.scm"
  )
  child.cmd("set runtimepath+=" .. vim.fn.fnameescape(dir))

  eq(child.lua_get(("%s.queries().markdown:find('rubric-extra', 1, true) ~= nil"):format(conceals)), true)
  eq(conceal_directives("markdown", conceals .. ".queries().markdown"), 0)
end

T["queries()"]["does not keep a language that could not be read"] = function()
  child.lua([[
    _G.get_files = vim.treesitter.query.get_files
    vim.treesitter.query.get_files = function(lang, name)
      if lang == "markdown" then
        return {}
      end
      return _G.get_files(lang, name)
    end
  ]])
  eq(child.lua_get("type(require('rubric.conceals').queries().markdown)"), "nil")
  eq(child.lua_get("type(require('rubric.conceals').queries().markdown_inline)"), "string")

  child.lua("vim.treesitter.query.get_files = _G.get_files")
  eq(child.lua_get("type(require('rubric.conceals').queries().markdown)"), "string")
end

-- Highlighting by Neovim's bundled syntax/markdown.vim: the default in 0.11, in 0.12 only once
-- tree-sitter highlighting is stopped.
T["syntax file"] = MiniTest.new_set()

local SYNTAX_LINES = {
  "# Title",
  "",
  "Some *emphasis*, **strong** and ~~struck~~.",
  "",
  "| Call | Note |",
  "| --- | --- |",
  "| f(*args, **kwargs) | *required |",
  "| g(x) | plain |",
}

-- What the syntax file hides of SYNTAX_LINES, with rubric's inline elements off.
local SYNTAX_MARKERS = { "*emphasis*", "**strong**", "~~struck~~", "f(*args, **kwargs)", "*required" }

local function shows_syntax_markers(text)
  for _, marker in ipairs(SYNTAX_MARKERS) do
    if not has(text, marker) then
      return false
    end
  end
  return true
end

local function expect_syntax_markers()
  local text = wait_screen(shows_syntax_markers)
  for _, marker in ipairs(SYNTAX_MARKERS) do
    eq({ marker, has(text, marker) }, { marker, true })
  end
end

local function expect_no_syntax_markers()
  local function hidden(text)
    return has(text, "Some emphasis, strong and struck.")
  end
  eq(hidden(wait_screen(hidden)), true)
end

-- Record the Syntax events, as { buffer, 'syntax' value }: each one loads a syntax.
local function record_loads()
  child.lua([[
    _G.loads = {}
    vim.api.nvim_create_autocmd("Syntax", {
      callback = function(args)
        table.insert(_G.loads, { args.buf, args.match })
      end,
    })
  ]])
end

-- The number of syntaxes loaded since the last call, once what rubric scheduled has run.
local function loads()
  child.lua("vim.wait(50)")
  return child.lua([[
    local count = #_G.loads
    _G.loads = {}
    return count
  ]])
end

-- Edit a new file with `lines` and the cursor on line 2, highlighted by the syntax file.
local function open_syntax(lines)
  local path = child.fn.tempname() .. ".md"
  child.fn.writefile(lines or SYNTAX_LINES, path)
  child.cmd("edit " .. vim.fn.fnameescape(path))
  if has_highlighter() then
    child.lua("vim.treesitter.stop()")
  end
  child.cmd("normal! 2G")
  eq(child.b.current_syntax, "markdown")
  return child.api.nvim_get_current_buf()
end

T["syntax file"]["its conceals are off in a rendered buffer"] = function()
  open_syntax()
  expect_syntax_markers()
  eq(child.bo.syntax, "markdown")
  eq(child.b.current_syntax, "markdown")
  eq(has_highlighter(), false)
  -- The colors are still those of the syntax file.
  eq(child.lua_get("vim.fn.synIDattr(vim.fn.synID(3, 8, 1), 'name')"), "markdownItalic")
  eq(child.cmd_capture("messages"), "")
end

T["syntax file"]["a table with cells it would conceal is aligned"] = function()
  open_syntax()
  expect_syntax_markers()
  local ends = {}
  for _, row in ipairs(vim.split(helpers.screen_text(child), "\n")) do
    -- The rows of the table: they start with a border character.
    if vim.tbl_contains({ "┌", "├", "│", "└" }, vim.fn.strcharpart(row, 0, 1)) then
      ends[#ends + 1] = vim.fn.strdisplaywidth(vim.trim(row))
    end
  end
  eq(#ends, 6)
  for _, width in ipairs(ends) do
    eq(width, ends[1])
  end
end

T["syntax file"]["rubric's own inline elements still hide their markers"] = function()
  child.lua("require('rubric').setup()")
  open_syntax()
  local text = wait_screen(function(screen)
    return has(screen, "f(*args, **kwargs)") and has(screen, "Some emphasis")
  end)
  eq(has(text, "f(*args, **kwargs)"), true)
  eq(has(text, "*required"), true)
  eq(has(text, "Some emphasis, strong and struck."), true)
end

T["syntax file"]["the fences of g:markdown_fenced_languages show with code blocks off"] = function()
  child.lua("require('rubric').setup({ code = { enabled = false } })")
  child.g.markdown_fenced_languages = { "python" }
  open_syntax({ "# Title", "", "```python", "x = 1", "```", "", "The end." })
  local text = wait_screen(function(screen)
    return has(screen, "```python")
  end)
  local rows = vim.tbl_map(vim.trim, vim.split(text, "\n"))
  eq({ rows[3], rows[4], rows[5] }, { "```python", "x = 1", "```" })
end

T["syntax file"]["its conceals stay off after :edit! and :syntax on"] = function()
  open_syntax()
  expect_syntax_markers()
  child.cmd("edit!")
  if has_highlighter() then
    child.lua("vim.treesitter.stop()")
  end
  expect_syntax_markers()

  for _ = 1, 2 do
    child.cmd("syntax on")
    expect_syntax_markers()
    eq(child.bo.syntax, "markdown")
  end
  child.cmd("syntax off")
  child.cmd("syntax on")
  expect_syntax_markers()
end

T["syntax file"]["highlighting stopped and started later is handled"] = function()
  open_syntax()
  expect_syntax_markers()
  child.lua("vim.treesitter.start()")
  expect_syntax_markers()
  eq(child.bo.syntax, "")
  child.lua("vim.treesitter.stop()")
  expect_syntax_markers()
  eq(child.bo.syntax, "markdown")
  eq(has_highlighter(), false)
end

T["syntax file"][":Rubric disable brings its conceals back"] = function()
  open_syntax()
  expect_syntax_markers()
  child.cmd("Rubric disable")
  child.cmd("setlocal conceallevel=2")
  expect_no_syntax_markers()
  eq(child.bo.syntax, "markdown")
  -- Loaded again while not rendered: they stay.
  child.cmd("syntax on")
  child.lua("vim.wait(50)")
  expect_no_syntax_markers()

  child.cmd("Rubric enable")
  expect_syntax_markers()
end

T["syntax file"]["g:markdown_syntax_conceal keeps its value"] = function()
  open_syntax()
  expect_syntax_markers()
  eq(child.fn.exists("g:markdown_syntax_conceal"), 0)

  -- An explicit 1 does not keep the conceals in rendered buffers.
  child.g.markdown_syntax_conceal = 1
  open_syntax()
  expect_syntax_markers()
  eq(child.g.markdown_syntax_conceal, 1)

  child.cmd("lockvar g:markdown_syntax_conceal")
  open_syntax()
  expect_no_syntax_markers()
  eq(child.g.markdown_syntax_conceal, 1)
  eq(child.cmd_capture("messages"), "")
end

T["syntax file"]["buffers rubric does not render keep its conceals"] = function()
  local rendered = open_syntax()
  expect_syntax_markers()
  child.lua("require('rubric').setup(vim.tbl_extend('error', { enabled = false }, ...))", { INLINE_OFF })
  local other = open_syntax()
  eq(other ~= rendered, true)
  eq(child.lua_get("require('rubric.attach').is_enabled(...)", { other }), false)
  child.cmd("setlocal conceallevel=2")
  child.lua("vim.wait(50)")
  expect_no_syntax_markers()
end

-- Show SYNTAX_LINES in a scratch buffer, in a floating window, highlighted by the syntax file.
local function open_syntax_float()
  child.lua(
    [[
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, ...)
    vim.api.nvim_open_win(buf, true, { relative = "editor", row = 0, col = 0, width = 50, height = 10 })
    vim.bo.filetype = "markdown"
  ]],
    { SYNTAX_LINES }
  )
  if has_highlighter() then
    child.lua("vim.treesitter.stop()")
  end
  child.cmd("normal! 2G")
end

T["syntax file"]["a special buffer loses its conceals while a normal window shows it"] = function()
  open_syntax_float()
  child.lua("vim.wait(50)")
  expect_no_syntax_markers()
  local float = child.api.nvim_get_current_win()
  child.cmd("wincmd p")
  child.api.nvim_win_set_buf(0, child.api.nvim_win_get_buf(float))
  child.api.nvim_win_close(float, true)
  child.cmd("normal! 2G")
  child.lua("vim.wait(50)")
  expect_syntax_markers()
  child.cmd("Rubric disable")
  child.cmd("setlocal conceallevel=2")
  expect_no_syntax_markers()
end

T["syntax file"]["a special buffer in a floating window keeps its conceals until :Rubric enable"] = function()
  open_syntax_float()
  eq(child.lua_get("require('rubric.attach').is_enabled(vim.api.nvim_get_current_buf())"), true)
  child.lua("vim.wait(50)")
  expect_no_syntax_markers()

  child.cmd("Rubric enable")
  expect_syntax_markers()
end

T["syntax file"]["it is loaded again once, and not for each draw"] = function()
  record_loads()
  open_syntax()
  expect_syntax_markers()
  loads()
  -- One by the option, one by rubric.
  child.cmd("setlocal syntax=markdown")
  eq(loads(), 2)
  child.cmd("normal! G")
  child.cmd("normal! gg")
  child.api.nvim_buf_set_lines(0, 2, 3, false, { "Other *emphasis*." })
  child.lua("vim.wait(200)")
  eq(loads(), 0)
  -- Already loaded without conceals: nothing to do.
  child.g.markdown_syntax_conceal = 0
  child.cmd("setlocal syntax=markdown")
  eq(loads(), 1)
end

T["syntax file"]["a buffer with tree-sitter highlighting is not loaded again"] = function()
  open()
  expect_markers_shown()
  record_loads()
  child.cmd("setlocal syntax=ON")
  eq(loads(), 1)
  child.cmd("Rubric enable")
  eq(loads(), 0)
end

T["syntax file"]["another syntax is not loaded again"] = MiniTest.new_set()

T["syntax file"]["another syntax is not loaded again"]["of another language"] = function()
  record_loads()
  open_syntax()
  expect_syntax_markers()
  loads()
  child.cmd("setlocal syntax=lua")
  eq(loads(), 1)
  child.cmd("Rubric disable")
  eq(loads(), 0)
  eq(child.b.current_syntax, "lua")
end

T["syntax file"]["another syntax is not loaded again"]["from a file before the bundled one"] = function()
  local dir = child.fn.tempname()
  child.fn.mkdir(dir .. "/syntax", "p")
  child.fn.writefile({
    [[syn region markdownItalic matchgroup=markdownItalicDelimiter start="\*\S\@=" end="\S\@<=\*" concealends]],
    [[let b:current_syntax = "markdown"]],
  }, dir .. "/syntax/markdown.vim")
  child.cmd("set runtimepath^=" .. vim.fn.fnameescape(dir))
  record_loads()
  open_syntax()
  local function hidden(text)
    return has(text, "Some emphasis,")
  end
  eq(hidden(wait_screen(hidden)), true)
  loads()
  child.cmd("setlocal syntax=markdown")
  eq(loads(), 1)
  eq(hidden(helpers.screen_text(child)), true)
end

-- Whether the current buffer's syntax conceals the first `*` of line 3, seen from window `win`.
local function star_concealed(win)
  return child.lua("return vim.api.nvim_win_call(..., function() return vim.fn.synconcealed(3, 6)[1] end)", { win })
    == 1
end

T["syntax file"]["a window with its own syntax does not get in the way"] = function()
  open_syntax()
  expect_syntax_markers()
  local main = child.api.nvim_get_current_win()
  child.cmd("split")
  child.cmd("ownsyntax lua")
  child.cmd("Rubric disable")
  child.lua("for _, win in ipairs(vim.api.nvim_list_wins()) do vim.wo[win].conceallevel = 2 end")
  eq(star_concealed(main), true)
  child.cmd("Rubric enable")
  child.lua("vim.wait(50)")
  eq(star_concealed(main), false)
  eq(child.w.current_syntax, "lua")
end

T["syntax file"]["it is loaded again while 'eventignore' has the event"] = function()
  open_syntax()
  expect_syntax_markers()
  local win = child.api.nvim_get_current_win()
  child.o.eventignore = "Syntax"
  child.cmd("Rubric disable")
  child.cmd("setlocal conceallevel=2")
  eq(star_concealed(win), true)
  child.cmd("Rubric enable")
  child.lua("vim.wait(50)")
  eq(star_concealed(win), false)
  eq(child.o.eventignore, "Syntax")
end

T["syntax file"]["an error in a syntax file does not cost the buffer its colors"] = function()
  open_syntax()
  expect_syntax_markers()
  child.g.markdown_fenced_languages = { "nosuchlanguage" }
  child.cmd("silent! syntax on")
  expect_syntax_markers()
  eq(child.b.current_syntax, "markdown")
  eq(child.lua_get("vim.fn.synIDattr(vim.fn.synID(3, 8, 1), 'name')"), "markdownItalic")
  eq(child.cmd_capture("messages"), "")
end

T["syntax file"]["its conceals come back beside those of an after/syntax file"] = function()
  local dir = child.fn.tempname()
  child.fn.mkdir(dir .. "/after/syntax", "p")
  child.fn.writefile({
    [[syn region markdownItalic matchgroup=markdownItalicDelimiter start="+\S\@=" end="\S\@<=+" concealends]],
  }, dir .. "/after/syntax/markdown.vim")
  child.cmd("set runtimepath+=" .. vim.fn.fnameescape(dir .. "/after"))
  open_syntax()
  expect_syntax_markers()
  child.cmd("Rubric disable")
  child.cmd("setlocal conceallevel=2")
  expect_no_syntax_markers()
end

T["syntax file"]["its conceals come back when a Syntax autocommand disables rubric"] = function()
  open_syntax()
  expect_syntax_markers()
  child.lua([[
    local count = 0
    vim.api.nvim_create_autocmd("Syntax", {
      callback = function()
        count = count + 1
        if count == 2 then
          vim.cmd("Rubric disable")
        end
      end,
    })
  ]])
  -- The first event is this one, the second that of rubric's reload.
  child.cmd("setlocal syntax=markdown")
  child.lua("vim.wait(50)")
  eq(child.lua_get("require('rubric.attach').is_enabled(vim.api.nvim_get_current_buf())"), false)
  child.cmd("setlocal conceallevel=2")
  expect_no_syntax_markers()
end

T["syntax file"]["items of an after/syntax file are kept"] = function()
  local dir = child.fn.tempname()
  child.fn.mkdir(dir .. "/after/syntax", "p")
  child.fn.writefile({
    -- A user's file that drops one of the groups: the others still conceal.
    "syn clear markdownItalic",
    "syn keyword markdownMine Some",
  }, dir .. "/after/syntax/markdown.vim")
  child.cmd("set runtimepath+=" .. vim.fn.fnameescape(dir .. "/after"))
  open_syntax()
  expect_syntax_markers()
  eq(child.lua_get("vim.fn.synIDattr(vim.fn.synID(3, 1, 1), 'name')"), "markdownMine")
end

T["strip()"] = MiniTest.new_set()

local STRIP_CASES = {
  {
    name = "the plain form",
    input = '((x) @y\n  (#set! conceal ""))',
    expected = "((x) @y\n  )",
  },
  {
    name = "the capture form",
    input = '((x) @y (#set! @y conceal "z"))',
    expected = "((x) @y )",
  },
  {
    name = "conceal_lines, plain and for a capture",
    input = '((x) @y (#set! conceal_lines "") (#set! @y conceal_lines ""))',
    expected = "((x) @y  )",
  },
  {
    name = "a value that is an escaped quote",
    input = '((x) @y (#set! conceal "\\""))\n(z) @w',
    expected = "((x) @y )\n(z) @w",
  },
  {
    name = "a value that holds a paren",
    input = '((x) @y (#set! conceal ")") (#eq? @y "a"))',
    expected = '((x) @y  (#eq? @y "a"))',
  },
  {
    name = "other #set! keys are kept",
    input = '((x) @y (#set! priority 90) (#set! conceal "") (#set! @y url "conceal") (#set! injection.language "lua"))',
    expected = '((x) @y (#set! priority 90)  (#set! @y url "conceal") (#set! injection.language "lua"))',
  },
  {
    name = "a directive in a comment or in a string is kept",
    input = '; (#set! conceal "•"))\n((x) @y (#eq? @y "(#set! conceal \\"\\")"))',
    expected = '; (#set! conceal "•"))\n((x) @y (#eq? @y "(#set! conceal \\"\\")"))',
  },
  {
    name = "text without directives is unchanged",
    input = '(atx_heading) @markup.heading\n[\n  "*"\n  "_"\n] @punctuation ; "\n',
    expected = '(atx_heading) @markup.heading\n[\n  "*"\n  "_"\n] @punctuation ; "\n',
  },
  {
    name = "an unclosed directive is kept",
    input = '((x) @y (#set! conceal "',
    expected = '((x) @y (#set! conceal "',
  },
}

for _, case in ipairs(STRIP_CASES) do
  T["strip()"][case.name] = function()
    eq(require("rubric.conceals").strip(case.input), case.expected)
  end
end

return T
