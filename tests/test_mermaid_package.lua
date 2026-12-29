-- What stands between rubric and the package that draws Mermaid diagrams, mermaid-text.lua
-- (lua/rubric/mermaid.lua): the cache, the log, the types rubric draws, and a package that is missing,
-- broken or fails. The diagrams in a buffer have their specs in tests/test_mermaid.lua, the health
-- check in tests/test_health.lua. The drawings themselves are tested in the package.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.setup()
      -- A log file of its own.
      child.lua([[
        vim.env.XDG_STATE_HOME = vim.fn.tempname()
        package.loaded["rubric.log"] = nil
      ]])
    end,
    post_once = child.stop,
  },
})

local AB = { "┌───┐   ┌───┐", "│ A ├──►│ B │", "└───┘   └───┘" }

-- The lines of the diagram `text`, or nil, and the reason there is none.
local function render(text)
  local result = child.lua(
    [[
      local diagram, err = require("rubric.mermaid").render(...)
      return { lines = diagram and diagram.lines, err = err }
    ]],
    { text }
  )
  return result.lines, result.err
end

local function reason(text)
  local lines, err = render(text)
  eq(lines, nil)
  return err
end

local function stats()
  return child.lua_get([[require("rubric.mermaid").stats()]])
end

-- The log, as { level, message } of each entry; the lines after the first one of an entry are part of
-- its message.
local function log()
  local lines = child.lua([[
    local path = require("rubric.log").path()
    return vim.uv.fs_stat(path) and vim.fn.readfile(path) or {}
  ]])
  local entries = {}
  for _, line in ipairs(lines) do
    local level, message = line:match("^%d+%-%d+%-%S+ (%u+)%s+(.*)$")
    if level then
      entries[#entries + 1] = { level, message }
    else
      entries[#entries][2] = entries[#entries][2] .. "\n" .. line
    end
  end
  return entries
end

-- A scratch Markdown buffer with `lines`, the cursor on its first line.
local function buffer(lines)
  child.lua(
    [[
      vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)
      vim.bo.filetype = "markdown"
      vim.treesitter.stop()
      vim.cmd("setlocal syntax=OFF")
    ]],
    { lines }
  )
end

local PAGE = { "Text", "", "```mermaid", "graph LR", "A --> B", "```", "", "# Title", "", "- item" }

-- The hint on the fence of the block of PAGE.
local function hint()
  for _, mark in ipairs(helpers.marks_on(child, 2)) do
    if mark.virt_text then
      return mark.virt_text[1][1]
    end
  end
end

-- PAGE without its diagram, the hint `expected` on the block, and everything else rendered.
local function expect_page(expected)
  child.o.columns = 100
  buffer(PAGE)
  eq(hint(), expected)
  local rows = helpers.mark_rows(child)
  for _, row in ipairs({ 2, 3, 4, 5, 7, 9 }) do
    eq({ row, vim.tbl_contains(rows, row) }, { row, true })
  end
  -- The source of the block is not hidden.
  for _, mark in ipairs(helpers.marks_on(child, 4)) do
    eq(mark.conceal, nil)
  end
  eq(helpers.notifications(child), {})
  eq(child.v.errmsg, "")
end

-- `:Rubric mermaid` in the block of PAGE reports `expected` and opens nothing.
local function expect_message(expected)
  child.cmd("normal! 5G")
  child.cmd("Rubric mermaid")
  eq(helpers.notifications(child), { { msg = expected, level = vim.log.levels.ERROR } })
  eq(#child.api.nvim_list_wins(), 1)
end

-- Take the package off the runtimepath.
local function uninstall()
  child.lua([[vim.opt.runtimepath:remove(vim.fn.getcwd() .. "/.tests/mermaid-text.lua")]])
end

local function install()
  child.lua([[vim.opt.runtimepath:append(vim.fn.getcwd() .. "/.tests/mermaid-text.lua")]])
end

-- A package whose render() is the Lua code `body`.
local function fake(body)
  child.lua(([[package.loaded["mermaid_text"] = { render = function(text, opts) %s end }]]):format(body))
end

T["cache"] = MiniTest.new_set()

T["cache"]["keeps a diagram until its text changes"] = function()
  eq(render("graph LR\nA --> B"), AB)
  eq(stats(), { hits = 0, misses = 1 })
  -- The same table: nothing was drawn again.
  eq(
    child.lua([[
      local render = require("rubric.mermaid").render
      return rawequal(render("graph LR\nA --> B"), render("graph LR\nA --> B"))
    ]]),
    true
  )
  eq(stats(), { hits = 2, misses = 1 })
  render("graph LR\nA --> C")
  eq(stats(), { hits = 2, misses = 2 })
end

T["cache"]["draws again when the widths of characters change"] = function()
  local source = "graph LR\nA[☕] --> B"
  eq(render(source)[1], "┌────┐   ┌───┐")
  child.fn.setcellwidths({ { 0x2615, 0x2615, 1 } })
  eq(render(source)[1], "┌───┐   ┌───┐")
  eq(stats(), { hits = 0, misses = 2 })
end

T["cache"]["is emptied when it has too many diagrams"] = function()
  local size = child.lua([[
    local mermaid = require("rubric.mermaid")
    for index = 1, mermaid.CACHE_SIZE do
      mermaid.render("graph LR\nA --> B" .. index)
    end
    mermaid.render("graph LR\nA --> B1")
    return mermaid.CACHE_SIZE
  ]])
  eq(stats(), { hits = 1, misses = size })
  render("graph LR\nA --> C")
  render("graph LR\nA --> B1")
  eq(stats(), { hits = 1, misses = size + 2 })
end

T["log"] = MiniTest.new_set()

T["log"]["has the reason a text is not drawn once"] = function()
  local err = "line 2: invisible links are not supported yet"
  eq(reason("graph TD\nA ~~~ B"), err)
  eq(reason("graph TD\nA ~~~ B"), err)
  eq(stats(), { hits = 1, misses = 1 })
  eq(log(), { { "WARN", "mermaid: " .. err } })
  reason("graph TD\nA ~~~ C")
  eq(#log(), 2)
end

T["log"]["has it once that box characters are two cells wide"] = function()
  child.o.ambiwidth = "double"
  for _, source in ipairs({ "graph LR\nA --> B", "graph LR\nA --> C" }) do
    eq(reason(source), "needs single-width box characters")
  end
  child.o.ambiwidth = "single"
  eq(render("graph LR\nA --> B"), AB)
  child.o.ambiwidth = "double"
  eq(reason("graph LR\nA --> B"), "needs single-width box characters")
  eq(log(), { { "WARN", "mermaid: needs single-width box characters (see 'ambiwidth' and setcellwidths())" } })
end

T["types"] = MiniTest.new_set()

T["types"]["other than flowcharts and sequence diagrams are not drawn"] = function()
  local cases = {
    { "classDiagram\n  Animal <|-- Duck", "classDiagram" },
    { "stateDiagram-v2\n  [*] --> A", "stateDiagram-v2" },
    { 'pie\n  "a": 1', "pie" },
    { "flowchart-elk TD\n  A --> B", "flowchart-elk" },
    -- After what may stand before the first word.
    { "\n  \194\160classDiagram\n  A <|-- B", "classDiagram" },
    { "%% graph TD\nclassDiagram\n  A <|-- B", "classDiagram" },
    { "%%{init: {\n  'theme': 'dark'\n}}%% classDiagram\n  A <|-- B", "classDiagram" },
    { "---\ntitle: graph\n---\nclassDiagram\n  A <|-- B", "classDiagram" },
    { "---\n---\nclassDiagram\n  A <|-- B", "classDiagram" },
    { "%% c\n---\ntitle: x\n---\nclassDiagram\n  A <|-- B", "classDiagram" },
    { "%%{ note\nclassDiagram\n  A <|-- B", "classDiagram" },
    { "\227\128\128classDiagram\n  A <|-- B", "classDiagram" },
    { "aWordThatIsLongerThanAnyKeyword", "aWordThatIsLongerTha…" },
  }
  for _, case in ipairs(cases) do
    eq({ case[1], reason(case[1]) }, { case[1], ('"%s" is not supported'):format(case[2]) })
  end
end

T["types"]["are found after what may stand before the first word"] = function()
  local before = {
    "",
    "\n  \194\160",
    "\239\187\191",
    "%% classDiagram\n%%\n",
    "%%{init: {\n  'theme': 'dark'\n}}%%\n",
    "---\nconfig:\n  theme: dark\n---\n",
    "---\nconfig: |\n  a\n  ---\n  b\n---\n",
  }
  for _, text in ipairs(before) do
    eq({ text, (render(text .. "graph LR\nA --> B")) }, { text, AB })
    eq({ text, #render(text .. "sequenceDiagram\nA->>B: x") > 0 }, { text, true })
  end
  eq(render("graph LR;A --> B"), AB)
  -- The directive below does not close the one above.
  eq(render("%%{ note\ngraph LR\n%%{init: {}}%%\nA --> B"), AB)
end

T["types"]["leave a text without a first word to the package"] = function()
  eq(reason(""), "the diagram is empty")
  eq(reason("%% Only a comment."), "the diagram is empty")
  eq(reason("---\ntitle: x\nclassDiagram"), "line 1: the front matter is not closed")
end

T["missing package"] = MiniTest.new_set({ hooks = { pre_case = uninstall } })

T["missing package"]["leaves the block a code block with a hint, and the rest of the page rendered"] = function()
  expect_page("mermaid: mermaid-text.lua is not installed")
  -- Drawn again, several times: looked for and logged once.
  for _, line in ipairs({ 5, 8, 1 }) do
    child.cmd("normal! " .. line .. "G")
  end
  eq(log(), { { "WARN", "mermaid: mermaid-text.lua is not installed" } })
end

T["missing package"]["is reported by :Rubric mermaid"] = function()
  buffer(PAGE)
  expect_message("[rubric] mermaid: mermaid-text.lua is not installed")
end

T["missing package"]["is found once it is installed"] = function()
  eq(reason("graph LR\nA --> B"), "mermaid-text.lua is not installed")
  install()
  eq(render("graph LR\nA --> B"), AB)
end

T["broken package"] = MiniTest.new_set({ hooks = { pre_case = uninstall } })

-- Install a package whose main module is `source`.
local function install_broken(source)
  child.lua(
    [[
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir .. "/lua/mermaid_text", "p")
      vim.fn.writefile({ ... }, dir .. "/lua/mermaid_text/init.lua")
      vim.opt.runtimepath:append(dir)
    ]],
    { source }
  )
end

T["broken package"]["is reported with its own error, not as a missing one"] = function()
  install_broken([[error("half an update", 0)]])
  expect_page("mermaid: cannot load mermaid-text.lua: half an update")
  expect_message("[rubric] mermaid: cannot load mermaid-text.lua: half an update")
  eq(log(), { { "ERROR", "mermaid: cannot load mermaid-text.lua: half an update" } })
end

T["broken package"]["is one that lacks a module of its own"] = function()
  install_broken([[require("mermaid_text.gone")]])
  local err = reason("graph LR\nA --> B")
  eq(
    { err, err:find("^cannot load mermaid%-text%.lua: .*module 'mermaid_text%.gone' not found") },
    { err, 1, #err - 1 }
  )
  eq(err:find("\n", 1, true), nil)
end

T["broken package"]["keeps its error when it is loaded again, and works once it is repaired"] = function()
  install_broken([[error("half an update", 0)]])
  for _ = 1, 2 do
    eq(reason("graph LR\nA --> B"), "cannot load mermaid-text.lua: half an update")
    child.lua([[vim.opt.runtimepath:append(vim.fn.tempname())]])
  end
  child.lua([[vim.opt.runtimepath:prepend(vim.fn.getcwd() .. "/.tests/mermaid-text.lua")]])
  eq(render("graph LR\nA --> B"), AB)
end

T["broken package"]["is one whose file is empty"] = function()
  install_broken("")
  expect_page("mermaid: cannot load mermaid-text.lua: it returns no module")
end

T["missing package"]["is looked for again by the health check"] = function()
  reason("graph LR\nA --> B")
  -- As lazy.nvim's own loader gives it, with the runtimepath as it was.
  child.lua([[
    local root = vim.fn.getcwd() .. "/.tests/mermaid-text.lua/lua/"
    package.preload["mermaid_text"] = function()
      vim.opt.runtimepath:append(vim.fn.getcwd() .. "/.tests/mermaid-text.lua")
      return dofile(root .. "mermaid_text/init.lua")
    end
  ]])
  eq(reason("graph LR\nA --> B"), "mermaid-text.lua is not installed")
  child.cmd("checkhealth rubric")
  eq(render("graph LR\nA --> B"), AB)
end

T["internal error"] = MiniTest.new_set()

T["internal error"]["shows its message on the block, and its detail is in the log as an error"] = function()
  fake([[return nil, { kind = "internal", message = "cannot draw the diagram", detail = "boom\nstack traceback" }]])
  expect_page("mermaid: cannot draw the diagram")
  child.cmd("normal! 5G")
  child.cmd("normal! 1G")
  eq(log(), { { "ERROR", "mermaid: cannot draw the diagram: boom\nstack traceback" } })
end

T["internal error"]["is what a package that throws gives"] = function()
  fake([[error("opts.measure is gone", 0)]])
  expect_page("mermaid: cannot draw the diagram")
  eq(log(), { { "ERROR", "mermaid: cannot draw the diagram: opts.measure is gone" } })
end

return T
