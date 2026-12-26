-- The writer of many rows (lua/rubric/write.lua), with rows that are no table. The specs of long
-- tables (tests/test_align.lua) cover the marks and signs in full.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

-- A buffer with `count` lines `<n>. item`, and a mark on the "item" of the second one.
local function open(count)
  child.lua(
    [[
    local lines = {}
    for index = 1, ... do
      lines[index] = index .. ". item"
    end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    _G.ns = vim.api.nvim_create_namespace("test")
    vim.api.nvim_buf_set_extmark(0, _G.ns, 1, 3, { id = 1, end_row = 1, end_col = 7, hl_group = "Error" })
    _G.edits = 0
    vim.api.nvim_buf_attach(0, false, { on_bytes = function() _G.edits = _G.edits + 1 end })
  ]],
    { count }
  )
end

-- Put "10" before the number of the rows of each block, `{ first, last }` (0-based), and move a cursor
-- in them two columns on.
local function write(blocks)
  child.lua(
    [[
    local blocks = {}
    for index, range in ipairs(...) do
      blocks[index] = {}
      for row = range[1], range[2] do
        local line = vim.api.nvim_buf_get_lines(0, row, row + 1, true)[1]
        local edits = { { col = 0, end_col = 0, text = "10" } }
        table.insert(blocks[index], { row = row, text = "10" .. line, edits = edits })
      end
    end
    require("rubric.write").write(vim.api.nvim_get_current_buf(), blocks, function(_, col)
      return col + 2
    end)
  ]],
    { blocks }
  )
end

local function lines()
  return child.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function mark()
  return child.lua([[
    local found = vim.api.nvim_buf_get_extmark_by_id(0, _G.ns, 1, { details = true })
    return { found[1], found[2], found[3].end_row, found[3].end_col }
  ]])
end

-- The number of edits made for `blocks`, in a buffer of 60 lines.
local function edits_for(blocks)
  open(60)
  write(blocks)
  return child.lua_get("_G.edits")
end

T["makes up to 50 edits one by one"] = function()
  eq(edits_for({ { 0, 49 } }), 50)
  eq({ lines()[1], lines()[50], lines()[51] }, { "101. item", "1050. item", "51. item" })
  eq(mark(), { 1, 5, 1, 9 })
end

T["makes more than 50 edits as one for each block"] = function()
  eq(edits_for({ { 0, 50 } }), 1)
  eq({ lines()[1], lines()[51], lines()[52] }, { "101. item", "1051. item", "52. item" })
  eq(mark(), { 1, 5, 1, 9 })

  -- The edits of all blocks count.
  child.cmd("enew!")
  eq(edits_for({ { 0, 29 }, { 32, 59 } }), 2)
  eq({ lines()[30], lines()[31], lines()[32], lines()[33] }, { "1030. item", "31. item", "32. item", "1033. item" })
end

T["puts the cursor of each window where the caller says"] = function()
  open(60)
  child.api.nvim_win_set_cursor(0, { 3, 4 })
  child.cmd("split")
  child.api.nvim_win_set_cursor(0, { 60, 4 })
  child.cmd("split")
  child.api.nvim_win_set_cursor(0, { 5, 3 })
  write({ { 0, 54 } })
  eq(child.api.nvim_win_get_cursor(0), { 5, 5 })
  child.cmd("wincmd j")
  -- Its row is not written.
  eq(child.api.nvim_win_get_cursor(0), { 60, 4 })
  child.cmd("wincmd j")
  eq(child.api.nvim_win_get_cursor(0), { 3, 6 })
end

return T
