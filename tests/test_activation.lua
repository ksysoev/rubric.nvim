-- Activation: the enable/disable/toggle subcommands, the `enabled` and `filetypes` options, the
-- FileType events and the window options (lua/rubric/attach.lua, lua/rubric/winopts.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local HEADINGS = "tests/fixtures/headings.md"

local function has_marks()
  return #helpers.mark_rows(child) > 0
end

-- Open the fixture with the cursor on its blank line 7.
local function open_headings()
  helpers.edit(child, HEADINGS)
  child.cmd("normal! 7G")
end

local function winopts()
  return { child.wo.conceallevel, child.wo.concealcursor }
end

T[":Rubric disable shows the buffer as without the plugin"] = function()
  -- The plugin-less screen: rendering off by default, so the buffer is never drawn.
  child.lua([[require("rubric").setup({ enabled = false })]])
  open_headings()
  local raw = tostring(child.get_screenshot())
  eq(has_marks(), false)

  child.cmd("Rubric enable")
  eq(has_marks(), true)
  MiniTest.expect.no_equality(tostring(child.get_screenshot()), raw)

  child.cmd("Rubric disable")
  eq(has_marks(), false)
  eq(tostring(child.get_screenshot()), raw)
  eq(helpers.notifications(child), {})
end

T[":Rubric toggle switches rendering"] = function()
  open_headings()
  eq(has_marks(), true)
  child.cmd("Rubric toggle")
  eq(has_marks(), false)
  child.cmd("Rubric toggle")
  eq(has_marks(), true)
  eq(helpers.notifications(child), {})
end

T[":Rubric disable applies to the current buffer only"] = function()
  open_headings()
  local first = child.api.nvim_get_current_buf()
  child.cmd("split tests/fixtures/basic.md")
  child.cmd("Rubric disable")
  eq(has_marks(), false)
  eq(#helpers.mark_rows(child, first) > 0, true)
end

T["a disabled buffer stays disabled on FileType"] = function()
  open_headings()
  child.cmd("Rubric disable")
  child.cmd("set filetype=markdown")
  eq(has_marks(), false)
end

T["`enabled = false` turns default rendering off"] = function()
  child.lua([[require("rubric").setup({ enabled = false })]])
  open_headings()
  eq(has_marks(), false)
  eq(winopts(), { 0, "" })
  child.cmd("Rubric enable")
  eq(has_marks(), true)
end

T["`filetypes` decides which buffers are rendered"] = function()
  child.lua([[require("rubric").setup({ filetypes = { "text" } })]])
  open_headings()
  eq(has_marks(), false)
  child.cmd("edit tests/fixtures/heading.txt")
  eq(child.bo.filetype, "text")
  child.cmd("normal! G")
  eq(helpers.mark_rows(child), { 0 })
end

T["stops rendering a buffer whose filetype is no longer listed"] = function()
  open_headings()
  child.cmd("set filetype=text")
  eq(has_marks(), false)
  eq(winopts(), { 0, "" })
end

T["renders buffers opened before a lazy load of the plugin"] = function()
  -- As if the plugin file had not run yet when the buffer was opened.
  child.api.nvim_clear_autocmds({ group = "rubric.filetype" })
  open_headings()
  eq(has_marks(), false)
  child.g.loaded_rubric = nil
  child.cmd("runtime plugin/rubric.lua")
  eq(has_marks(), true)
end

T["setup() after a lazy load decides again for rendered buffers"] = function()
  child.api.nvim_clear_autocmds({ group = "rubric.filetype" })
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.g.loaded_rubric = nil
  child.cmd("runtime plugin/rubric.lua")
  eq(has_marks(), true)
  -- setup() runs after the plugin file rendered the buffer with the defaults.
  child.lua([[require("rubric").setup({ enabled = false })]])
  eq(has_marks(), false)
  eq(winopts(), { 1, "n" })
  child.lua([[require("rubric").setup({})]])
  eq(has_marks(), true)
  child.lua([[require("rubric").setup({ filetypes = { "text" } })]])
  eq(has_marks(), false)
end

T["setup() redraws rendered buffers with the new options"] = function()
  open_headings()
  child.lua([[require("rubric").setup({ headings = { h1 = { glyph = "I " } } })]])
  eq(helpers.marks_on(child, 0)[2].virt_text, { { "I ", "RubricH1" } })
end

T["renders a compound filetype with a listed part"] = function()
  open_headings()
  child.cmd("normal! 7G")
  child.cmd("set filetype=markdown.pandoc")
  eq(has_marks(), true)
  child.lua([[require("rubric").setup({ filetypes = { "pandoc" } })]])
  child.cmd("set filetype=text.pandoc")
  eq(has_marks(), true)
  child.cmd("set filetype=text")
  eq(has_marks(), false)
  -- A compound filetype listed as a whole.
  child.lua([[require("rubric").setup({ filetypes = { "markdown.pandoc" } })]])
  child.cmd("set filetype=markdown.pandoc")
  eq(has_marks(), true)
end

-- Unload the current buffer and edit it again.
local function reload()
  local name = child.api.nvim_buf_get_name(0)
  child.cmd("edit tests/fixtures/basic.md")
  child.cmd("bunload " .. vim.fn.fnameescape(name))
  child.cmd("edit " .. vim.fn.fnameescape(name))
  child.cmd("normal! G")
end

T[":Rubric enable lasts when the buffer is loaded again"] = function()
  child.cmd("edit tests/fixtures/heading.txt")
  child.cmd("normal! G")
  child.cmd("Rubric enable")
  eq(has_marks(), true)
  reload()
  eq(has_marks(), true)
  -- And after :Rubric disable, it does not.
  child.cmd("Rubric disable")
  reload()
  eq(has_marks(), false)
end

T["setup() keeps a buffer enabled with :Rubric enable"] = function()
  child.lua([[require("rubric").setup({ enabled = false })]])
  open_headings()
  child.cmd("Rubric enable")
  child.lua([[require("rubric").setup({ enabled = false, log_level = "info" })]])
  eq(has_marks(), true)
end

T["window options"] = MiniTest.new_set()

T["window options"]["are set while rendered and restored on disable"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
  child.cmd("Rubric enable")
  eq(winopts(), { 2, "v" })
end

T["window options"]["are restored when the window shows another buffer"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("edit tests/fixtures/heading.txt")
  -- A buffer new to the window gets the global values, as without rubric (the `setlocal` values
  -- belong to the buffer it was set with).
  eq(winopts(), { 0, "" })
  child.cmd("buffer " .. vim.fn.fnameescape(HEADINGS))
  eq(winopts(), { 2, "v" })
end

T["window options"]["are the user's after the buffer comes back to the window"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  -- :buffer brings back the options the window had with the buffer: rubric's.
  child.cmd("edit tests/fixtures/heading.txt")
  child.cmd("buffer #")
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
  -- Disabled while hidden: rubric's values that come back with it are removed too.
  child.cmd("Rubric enable")
  child.cmd("edit tests/fixtures/heading.txt")
  child.cmd("buffer #")
  child.cmd("Rubric disable")
  child.cmd("edit tests/fixtures/heading.txt")
  child.cmd("buffer #")
  eq(winopts(), { 1, "n" })
end

T["window options"]["of a split in a new tab page are the user's after disable"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("tab split")
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
end

T["window options"]["of a window opened without entering it are left alone"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  -- Leave the rendered window for one that is not rendered, then open a float from there without
  -- entering it. The float gets Neovim's values (the global ones), not the rendered window's.
  child.cmd("vsplit tests/fixtures/heading.txt")
  child.cmd("setlocal conceallevel=3 concealcursor=nc")
  child.lua([[
    local scratch = vim.api.nvim_create_buf(false, true)
    _G.float = vim.api.nvim_open_win(scratch, false, { relative = "editor", row = 1, col = 1, width = 10, height = 2 })
  ]])
  eq(
    child.lua_get([[{
      vim.api.nvim_get_option_value("conceallevel", { scope = "local", win = _G.float }),
      vim.api.nvim_get_option_value("concealcursor", { scope = "local", win = _G.float }),
    }]]),
    { 0, "" }
  )
  eq(winopts(), { 3, "nc" })
end

T["window options"]["set by the next buffer's ftplugin are kept"] = function()
  open_headings()
  -- As a filetype plugin that conceals does (typst, rust, ...).
  child.cmd("autocmd FileType text setlocal conceallevel=1 concealcursor=c")
  child.cmd("edit tests/fixtures/heading.txt")
  eq(winopts(), { 1, "c" })
end

T["window options"]["of a split are the user's after disable"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("split")
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
  child.cmd("wincmd w")
  eq(winopts(), { 1, "n" })
end

return T
