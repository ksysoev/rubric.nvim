-- Neovim's own tree-sitter Markdown conceals are off in rendered buffers, and only there
-- (lua/rubric/conceals.lua). These cases run with tree-sitter highlighting on, so they compare
-- the text on the screen, never its colors.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local FIXTURE = "tests/fixtures/conceals.md"

-- What Neovim's Markdown highlight queries conceal in tests/fixtures/conceals.md.
local MARKERS = {
  "*emphasis*",
  "**strong**",
  "`code`",
  "[link](http://example.com)",
  "&amp;",
  "```lua",
}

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
  return true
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
  eq(has(text, "```\n") or has(text, "``` "), true)
  -- rubric's own rendering is unchanged.
  eq(has(text, H1), true)
  eq(has(text, "# Title"), false)
  eq(has_highlighter(), true)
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
  child.lua("require('rubric').setup({ enabled = false })")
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
