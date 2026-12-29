-- What stands between rubric and the package that draws Mermaid diagrams, mermaid-text.lua
-- (lua/rubric/mermaid.lua): the cache, the log, the types it passes on, and a package that is missing,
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

-- The lines of the diagram `text`, or nil, and the reason there is none. In 80 columns when no
-- `width` is given.
local function render(text, width)
  local result = child.lua(
    [[
      local diagram, err = require("rubric.mermaid").render(...)
      return { lines = diagram and diagram.lines, err = err }
    ]],
    { text, width or 80 }
  )
  return result.lines, result.err
end

local function reason(text, width)
  local lines, err = render(text, width)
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
      return rawequal(render("graph LR\nA --> B", 80), render("graph LR\nA --> B", 80))
    ]]),
    true
  )
  eq(stats(), { hits = 2, misses = 1 })
  render("graph LR\nA --> C")
  eq(stats(), { hits = 2, misses = 2 })
end

T["cache"]["keeps a diagram for each width asked for"] = function()
  local source = 'pie\n"a" : 1\n"b" : 2'
  local function width_of(lines)
    return math.max(unpack(vim.tbl_map(vim.api.nvim_strwidth, lines)))
  end
  for _ = 1, 2 do
    eq(width_of(render(source, 40)), 40)
    eq(width_of(render(source, 60)), 60)
  end
  eq(stats(), { hits = 2, misses = 2 })
end

T["cache"]["keeps one drawing for all widths of a type that ignores the width"] = function()
  for _, width in ipairs({ 1, 40, 80, 200 }) do
    eq(render("graph LR\nA --> B", width), AB)
  end
  eq(stats(), { hits = 3, misses = 1 })
end

T["cache"]["draws a chart whose drawing fails in one column only"] = function()
  fake([[
    if opts.width == 1 then return nil, { kind = "internal", message = "bug", detail = "bug" } end
    return { lines = { text }, chunks = { { { text } } }, width = #text, height = 1 }
  ]])
  eq(render("chart"), { "chart" })
  eq(log(), {})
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
      mermaid.render("graph LR\nA --> B" .. index, 80)
    end
    mermaid.render("graph LR\nA --> B1", 80)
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
  -- Nor for another width.
  eq(reason("graph TD\nA ~~~ B", 40), err)
  eq(stats(), { hits = 2, misses = 1 })
  eq(#log(), 1)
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

T["types"]["are those of the package"] = function()
  for _, source in ipairs({
    "graph LR\nA --> B",
    "sequenceDiagram\nA->>B: x",
    "classDiagram\nAnimal <|-- Duck",
    "stateDiagram-v2\n[*] --> A",
    "%% a comment\nmindmap\n  root\n    leaf",
    '---\ntitle: x\n---\npie-beta\n"a": 1',
  }) do
    eq({ source, #(render(source) or {}) > 0 }, { source, true })
  end
end

T["types"]["may be ones rubric has never heard of"] = function()
  fake([[return { lines = { text }, chunks = { { { text } } }, width = #text, height = 1 }]])
  eq(render("typeOfALaterVersion"), { "typeOfALaterVersion" })
end

T["types"]["the package does not know give its reason"] = function()
  eq(reason("flowchart-elk TD\n  A --> B"), '"flowchart-elk" is not supported')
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
