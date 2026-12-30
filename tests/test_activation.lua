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

-- Without a detected filetype no FileType event follows the loading (#28).
T[":Rubric enable lasts when a buffer without a filetype is loaded again"] = MiniTest.new_set()

-- A condition for helpers.wait(): the current buffer has marks on its third line.
local MARKS_ON_ROW_2 =
  "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, { 2, 0 }, { 2, -1 }, {}) > 0"

-- A file whose filetype is not detected, edited and enabled. The heading is below the lines
-- Neovim looks for a "#" comment in (filetype "conf").
---@return string path
local function open_no_filetype()
  local path = child.fn.tempname() .. ".rubricraw"
  child.fn.writefile({ "text", "", "", "", "", "", "# One" }, path)
  child.cmd("edit " .. vim.fn.fnameescape(path))
  eq(child.bo.filetype, "")
  child.cmd("Rubric enable")
  eq(helpers.mark_rows(child), { 6 })
  eq(winopts(), { 2, "v" })
  return path
end

T[":Rubric enable lasts when a buffer without a filetype is loaded again"]["by :edit"] = function()
  open_no_filetype()
  child.cmd("edit")
  eq(child.bo.filetype, "")
  eq(helpers.mark_rows(child), { 6 })
  eq(winopts(), { 2, "v" })
  -- Its changes are watched again.
  child.api.nvim_buf_set_lines(0, 2, 3, false, { "## Two" })
  helpers.wait(child, MARKS_ON_ROW_2)
  eq(helpers.mark_rows(child), { 2, 6 })
end

T[":Rubric enable lasts when a buffer without a filetype is loaded again"]["in a window, after :bunload"] = function()
  local path = open_no_filetype()
  child.cmd("edit tests/fixtures/basic.md")
  child.cmd("bunload " .. vim.fn.fnameescape(path))
  child.cmd("edit " .. vim.fn.fnameescape(path))
  eq(child.bo.filetype, "")
  eq(helpers.mark_rows(child), { 6 })
  eq(winopts(), { 2, "v" })
end

T[":Rubric enable lasts when a buffer without a filetype is loaded again"]["without a window"] = function()
  local path = open_no_filetype()
  local buf = child.api.nvim_get_current_buf()
  child.cmd("edit tests/fixtures/basic.md")
  child.cmd("bunload " .. vim.fn.fnameescape(path))
  eq(helpers.mark_rows(child, buf), {})
  child.fn.bufload(buf)
  eq(helpers.mark_rows(child, buf), { 6 })
end

-- A file that does not exist is not read: BufNewFile comes instead of BufReadPost.
T[":Rubric enable lasts when a buffer without a filetype is loaded again"]["without a file or a window"] = function()
  local path = child.fn.tempname() .. ".rubricraw"
  child.cmd("edit " .. vim.fn.fnameescape(path))
  local buf = child.api.nvim_get_current_buf()
  child.cmd("Rubric enable")
  child.cmd("edit tests/fixtures/basic.md")
  child.cmd("bunload " .. vim.fn.fnameescape(path))
  eq(child.lua_get("require('rubric.attach').is_enabled(...)", { buf }), false)
  child.fn.bufload(buf)
  eq(child.lua_get("require('rubric.attach').is_enabled(...)", { buf }), true)
end

T[":Rubric enable lasts when a buffer without a filetype is loaded again"]["not after :Rubric disable"] = function()
  open_no_filetype()
  child.cmd("Rubric disable")
  child.cmd("edit")
  eq(helpers.mark_rows(child), {})
  eq(winopts(), { 0, "" })
end

T[":Rubric enable lasts when a scratch buffer is loaded again"] = function()
  child.cmd("enew")
  child.cmd("setlocal buftype=nofile bufhidden=hide")
  local buf = child.api.nvim_get_current_buf()
  -- Not empty, or :edit would take the buffer for the file.
  child.api.nvim_buf_set_lines(buf, 0, -1, false, { "text" })
  child.cmd("Rubric enable")
  child.cmd("edit tests/fixtures/basic.md")
  child.cmd("bunload " .. buf)
  child.cmd("buffer " .. buf)
  eq(winopts(), { 2, "v" })
  child.api.nvim_buf_set_lines(buf, 0, -1, false, { "text", "", "# One" })
  helpers.wait(child, MARKS_ON_ROW_2)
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

T["window options"]["are set again after a FileType autocommand that runs after rubric's"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("split")
  -- As a filetype plugin of the user's (after/ftplugin/markdown.vim) does.
  child.cmd("autocmd FileType markdown setlocal conceallevel=0 concealcursor=nc")
  child.cmd("set filetype=markdown")
  -- The event is over once the child answers: what rubric scheduled has run.
  eq(winopts(), { 2, "v" })
  child.cmd("wincmd w")
  eq(winopts(), { 2, "v" })
  child.cmd("filetype detect")
  eq(winopts(), { 2, "v" })
  -- The values to restore are still the ones from before rubric, in both windows.
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
  child.cmd("wincmd w")
  eq(winopts(), { 1, "n" })
end

T["window options"]["are not set again once the buffer is disabled within the FileType event's command"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("set filetype=markdown | Rubric disable")
  eq(winopts(), { 1, "n" })
end

T["window options"]["set after the filetype on a special buffer's window are kept"] = function()
  -- As a plugin that shows Markdown in a floating window: filetype first, then the options.
  child.lua([[
    local scratch = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "# One", "", "text" })
    vim.bo[scratch].filetype = "markdown"
    _G.float = vim.api.nvim_open_win(scratch, false, { relative = "editor", row = 1, col = 1, width = 10, height = 3 })
    vim.wo[_G.float].conceallevel = 3
    vim.wo[_G.float].concealcursor = "nvic"
  ]])
  eq(child.lua_get([[{ vim.wo[_G.float].conceallevel, vim.wo[_G.float].concealcursor }]]), { 3, "nvic" })
end

T["window options"]["are set again after a FileType autocommand that runs before rubric's"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("autocmd FileType markdown setlocal conceallevel=0 concealcursor=nc")
  -- Load the plugin file again: its FileType autocommand now comes after the one above.
  child.lua([[
    vim.g.loaded_rubric = nil
    vim.cmd.runtime("plugin/rubric.lua")
    _G.seen = {}
    vim.api.nvim_create_autocmd("FileType", {
      pattern = "markdown",
      callback = function()
        _G.seen = { vim.wo.conceallevel, vim.wo.concealcursor }
      end,
    })
  ]])
  child.cmd("set filetype=markdown")
  -- Already within the event, not only once it is over.
  eq(child.lua_get("_G.seen"), { 2, "v" })
  eq(winopts(), { 2, "v" })
end

T["window options"]["are set again by :Rubric enable on a rendered buffer"] = function()
  open_headings()
  child.cmd("setlocal conceallevel=0 concealcursor=nc")
  child.cmd("Rubric enable")
  eq(winopts(), { 2, "v" })
end

T["window options"]["are left alone by a FileType event on a buffer that is not rendered"] = function()
  open_headings()
  child.cmd("Rubric disable")
  child.cmd("autocmd FileType markdown setlocal conceallevel=1 concealcursor=c")
  child.cmd("set filetype=markdown")
  eq(winopts(), { 1, "c" })
end

T["window options"]["are left alone by a FileType event that stops the rendering"] = function()
  open_headings()
  child.cmd("autocmd FileType text setlocal conceallevel=1 concealcursor=c")
  child.cmd("set filetype=text")
  eq(has_marks(), false)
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

-- Open a window on `buf` without entering it; returns its id.
local function open_unentered(buf, config)
  local current = child.api.nvim_get_current_win()
  local win = child.api.nvim_open_win(buf, false, config)
  eq(child.api.nvim_get_current_win(), current)
  return win
end

local function winopts_of(win)
  return child.lua(
    [[
      local win = ...
      return {
        vim.api.nvim_get_option_value("conceallevel", { scope = "local", win = win }),
        vim.api.nvim_get_option_value("concealcursor", { scope = "local", win = win }),
      }
    ]],
    { win }
  )
end

local FLOAT = { relative = "editor", row = 1, col = 1, width = 10, height = 2 }

T["window options"]["of a window opened without entering it"] = MiniTest.new_set()

local unentered = T["window options"]["of a window opened without entering it"]

unentered["are the user's after disable"] = MiniTest.new_set({
  parametrize = { { { split = "right" } }, { { split = "below", win = -1 } }, { FLOAT } },
}, {
  test = function(config)
    child.cmd("setlocal conceallevel=1 concealcursor=n")
    open_headings()
    local win = open_unentered(0, config)
    eq(winopts_of(win), { 2, "v" })
    child.cmd("Rubric disable")
    eq(winopts(), { 1, "n" })
    eq(winopts_of(win), { 1, "n" })
  end,
})

unentered["are the user's after disable, opened from a window that is not rendered"] = MiniTest.new_set({
  -- Whether the split is made from the rendered window (`win`) or from the current one.
  parametrize = { { true }, { false } },
}, {
  test = function(from_rendered)
    child.cmd("setlocal conceallevel=1 concealcursor=n")
    open_headings()
    local rendered = child.api.nvim_get_current_win()
    local buf = child.api.nvim_get_current_buf()
    child.cmd("vsplit tests/fixtures/heading.txt")
    local win = open_unentered(buf, { split = "below", win = from_rendered and rendered or nil })
    eq(winopts_of(win), { 2, "v" })
    child.lua("require('rubric.attach').disable(...)", { buf })
    eq(winopts_of(rendered), { 1, "n" })
    eq(winopts_of(win), { 1, "n" })
  end,
})

unentered["are those of the window it is split from"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("Rubric disable")
  child.cmd("split")
  child.cmd("setlocal conceallevel=3 concealcursor=nc")
  child.cmd("Rubric enable")
  -- From the other window, entered last, and not the one left last.
  child.cmd("wincmd w")
  local win = open_unentered(0, { split = "right" })
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
  eq(winopts_of(win), { 1, "n" })
end

unentered["are left alone when it shows another buffer"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local win = open_unentered(child.api.nvim_create_buf(false, true), FLOAT)
  -- The values rubric uses, but set by the plugin that owns the window.
  child.api.nvim_set_option_value("conceallevel", 2, { scope = "local", win = win })
  child.api.nvim_set_option_value("concealcursor", "v", { scope = "local", win = win })
  child.api.nvim_set_current_win(win)
  eq(winopts(), { 2, "v" })
end

unentered["are the user's when the buffer comes back to it after disable"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local buf = child.api.nvim_get_current_buf()
  local win = open_unentered(child.api.nvim_create_buf(false, true), { split = "right" })
  child.cmd("Rubric disable")
  child.api.nvim_win_set_buf(win, buf)
  eq(winopts_of(win), { 1, "n" })
end

unentered["are left alone when it shows another buffer, with rubric's values as the global ones"] = function()
  child.cmd("set conceallevel=2 concealcursor=v")
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local win = open_unentered(child.api.nvim_create_buf(false, true), { split = "right" })
  eq(winopts_of(win), { 2, "v" })
end

unentered["are left alone after disable"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("Rubric disable")
  child.cmd("setlocal conceallevel=2 concealcursor=v")
  local win = open_unentered(0, { split = "right" })
  child.api.nvim_set_current_win(win)
  eq(winopts(), { 2, "v" })
end

T["window options"]["of another buffer are kept in a window that showed a rendered one"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local buf = child.api.nvim_get_current_buf()
  child.cmd("vsplit tests/fixtures/heading.txt")
  local text = child.api.nvim_get_current_buf()
  local win = open_unentered(text, FLOAT)
  child.api.nvim_set_current_win(win)
  child.cmd("setlocal conceallevel=2 concealcursor=v")
  child.cmd("buffer " .. buf)
  child.cmd("buffer " .. text)
  eq(winopts(), { 2, "v" })
  -- Rendered now, with values of its own to go back to.
  child.cmd("Rubric enable")
  child.cmd("Rubric disable")
  eq(winopts(), { 2, "v" })
end

T["window options"]["of a split are the user's after disable of a second rendered buffer"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("split")
  child.cmd("edit tests/fixtures/basic.md")
  child.cmd("buffer " .. vim.fn.fnameescape(HEADINGS))
  child.cmd("buffer #")
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  MiniTest.expect.no_equality(winopts(), { 2, "v" })
end

T["window options"]["of a new window on a buffer no window showed"] = MiniTest.new_set()

local reopened = T["window options"]["of a new window on a buffer no window showed"]

-- Close the only window of the current buffer, from another one; returns the buffer.
local function close_only_window()
  local buf, win = child.api.nvim_get_current_buf(), child.api.nvim_get_current_win()
  child.cmd("new")
  child.api.nvim_win_close(win, false)
  eq(child.fn.win_findbuf(buf), {})
  return buf
end

reopened["are the user's after disable"] = MiniTest.new_set({
  -- Without 'hidden' the buffer is unloaded, and rendered again when it is loaded.
  parametrize = { { "hidden" }, { "nohidden" } },
}, {
  test = function(hidden)
    child.cmd("set " .. hidden)
    child.cmd("setlocal conceallevel=1 concealcursor=n")
    open_headings()
    local buf = close_only_window()
    child.cmd("sbuffer " .. buf)
    eq(winopts(), { 2, "v" })
    -- And once more, from the window that got them.
    close_only_window()
    child.cmd("sbuffer " .. buf)
    eq(winopts(), { 2, "v" })
    child.cmd("Rubric disable")
    eq(winopts(), { 1, "n" })
  end,
})

reopened["are the user's after disable, when the last window shows another buffer"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local buf = child.api.nvim_get_current_buf()
  child.cmd("edit tests/fixtures/heading.txt")
  local win = open_unentered(buf, { split = "right" })
  eq(winopts_of(win), { 2, "v" })
  child.lua("require('rubric.attach').disable(...)", { buf })
  eq(winopts_of(win), { 1, "n" })
end

reopened["are those of the last window, split from one on another rendered buffer"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local buf = close_only_window()
  child.cmd("edit tests/fixtures/basic.md")
  child.cmd("sbuffer " .. buf)
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
end

reopened["are the user's when it was disabled meanwhile"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local buf = close_only_window()
  child.lua("require('rubric.attach').disable(...)", { buf })
  child.cmd("sbuffer " .. buf)
  eq(winopts(), { 1, "n" })
end

reopened["are the user's when a filetype plugin sets one of them"] = function()
  child.cmd("set nohidden")
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local buf = close_only_window()
  -- BufReadPre stands in for a filetype plugin that runs before rubric's FileType autocommand.
  child.cmd("autocmd BufReadPre * setlocal conceallevel=3")
  child.cmd("sbuffer " .. buf)
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 3, "n" })
end

reopened["are kept when the user set rubric's values after disable"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("Rubric disable")
  child.cmd("setlocal conceallevel=2 concealcursor=v")
  local buf = close_only_window()
  child.cmd("sbuffer " .. buf)
  eq(winopts(), { 2, "v" })
end

reopened["are kept apart for each buffer of a split"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local first = child.api.nvim_get_current_buf()
  child.cmd("split")
  local win = child.api.nvim_get_current_win()
  child.cmd("new")
  child.cmd("setlocal conceallevel=3 concealcursor=nc")
  child.cmd("edit tests/fixtures/basic.md")
  child.cmd("setlocal conceallevel=3 concealcursor=nc")
  child.cmd("Rubric disable")
  child.cmd("setlocal conceallevel=3 concealcursor=nc")
  child.cmd("Rubric enable")
  local second = close_only_window()
  child.api.nvim_set_current_win(win)
  child.cmd("buffer " .. second)
  child.cmd("buffer " .. first)
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
  child.cmd("buffer " .. second)
  child.cmd("Rubric disable")
  eq(winopts(), { 3, "nc" })
end

reopened["are its own when the window showed the buffer before"] = function()
  open_headings()
  child.cmd("Rubric disable")
  child.cmd("setlocal conceallevel=2 concealcursor=")
  local buf, own = child.api.nvim_get_current_buf(), child.api.nvim_get_current_win()
  child.cmd("split")
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  local other = child.api.nvim_get_current_win()
  child.api.nvim_set_current_win(own)
  child.cmd("edit tests/fixtures/heading.txt")
  child.lua("require('rubric.attach').enable(...)", { buf })
  child.api.nvim_win_close(other, false)
  child.cmd("buffer " .. buf)
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 2, "" })
end

reopened["are the global ones after :bdelete"] = function()
  child.cmd("set conceallevel=2 concealcursor=v")
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("Rubric disable")
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  child.cmd("Rubric enable")
  local buf = child.api.nvim_get_current_buf()
  child.cmd("new")
  child.cmd("bdelete " .. buf)
  child.cmd("sbuffer " .. buf)
  child.cmd("Rubric disable")
  eq(winopts(), { 2, "v" })
end

reopened["are the user's after :set nobuflisted"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local buf = close_only_window()
  child.api.nvim_set_option_value("buflisted", false, { buf = buf })
  child.cmd("sbuffer " .. buf)
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
end

T["window options"]["of a window opened without autocommands"] = MiniTest.new_set()

local unannounced = T["window options"]["of a window opened without autocommands"]

local function without_autocommands(config)
  return vim.tbl_extend("force", config, { noautocmd = true })
end

-- Draw the screen; what rubric schedules while it is drawn has run once the child answers again.
local function draw()
  child.cmd("redraw")
  child.lua("vim.wait(20)")
end

-- A rendered buffer that no window has shown.
local function hidden_rendered()
  return child.lua(
    [[
      local buf = vim.fn.bufadd(...)
      vim.fn.bufload(buf)
      require("rubric.attach").enable(buf)
      return buf
    ]],
    { HEADINGS }
  )
end

unannounced["are rubric's on a buffer no window showed"] = MiniTest.new_set({
  parametrize = { { { split = "right" } }, { FLOAT } },
}, {
  test = function(config)
    local buf = hidden_rendered()
    local win = open_unentered(buf, without_autocommands(config))
    draw()
    eq(winopts_of(win), { 2, "v" })
    eq(#helpers.mark_rows(child, buf) > 0, true)
    child.lua("require('rubric.attach').disable(...)", { buf })
    eq(winopts_of(win), { 0, "" })
  end,
})

unannounced["are the user's after disable, on a buffer another window shows"] = MiniTest.new_set({
  parametrize = { { { split = "right" } }, { FLOAT } },
}, {
  test = function(config)
    child.cmd("setlocal conceallevel=1 concealcursor=n")
    open_headings()
    local win = open_unentered(0, without_autocommands(config))
    draw()
    eq(winopts_of(win), { 2, "v" })
    child.cmd("Rubric disable")
    eq(winopts(), { 1, "n" })
    eq(winopts_of(win), { 1, "n" })
  end,
})

unannounced["are the user's when it is disabled before the window is drawn"] = MiniTest.new_set({
  parametrize = { { "Rubric disable" }, { "set filetype=markdown | Rubric disable" } },
}, {
  test = function(command)
    child.cmd("setlocal conceallevel=1 concealcursor=n")
    open_headings()
    -- In one call: the child may draw between two.
    local win = child.lua(
      [[
        local win = vim.api.nvim_open_win(0, false, { split = "right", noautocmd = true })
        vim.cmd(...)
        return win
      ]],
      { command }
    )
    eq(winopts_of(win), { 1, "n" })
  end,
})

unannounced["are rubric's in a window that gets the buffer that way"] = function()
  child.cmd("edit tests/fixtures/heading.txt")
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  local buf = hidden_rendered()
  child.cmd("noautocmd buffer " .. buf)
  draw()
  eq(winopts(), { 2, "v" })
  child.cmd("buffer #")
  eq(winopts(), { 1, "n" })
end

unannounced["are the user's after disable in a window that showed another rendered buffer"] = function()
  child.lua([[require("rubric").setup({ enabled = false })]])
  child.cmd("edit tests/fixtures/basic.md")
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  local first = child.api.nvim_get_current_buf()
  child.cmd("edit " .. HEADINGS)
  child.cmd("setlocal conceallevel=3 concealcursor=nc")
  child.cmd("Rubric enable")
  local second = child.api.nvim_get_current_buf()
  child.lua("require('rubric.attach').enable(...)", { first })
  child.cmd("noautocmd buffer " .. first)
  draw()
  eq(winopts(), { 2, "v" })
  child.cmd("noautocmd buffer " .. second)
  draw()
  child.cmd("Rubric disable")
  eq(winopts(), { 3, "nc" })
  child.cmd("noautocmd buffer " .. first)
  draw()
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
end

-- A window with the options 1 and "n" on a rendered buffer, which then showed a second one without
-- autocommands. Returns both buffers.
local function switched_without_autocommands()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  local first = child.api.nvim_get_current_buf()
  local second = child.lua([[
    local buf = vim.fn.bufadd("tests/fixtures/basic.md")
    vim.fn.bufload(buf)
    require("rubric.attach").enable(buf)
    return buf
  ]])
  child.cmd("noautocmd buffer " .. second)
  draw()
  eq(winopts(), { 2, "v" })
  return first, second
end

unannounced["are the user's in the buffer before it, disabled meanwhile"] = function()
  local first = switched_without_autocommands()
  child.lua("require('rubric.attach').disable(...)", { first })
  child.cmd("buffer " .. first)
  eq(winopts(), { 1, "n" })
end

unannounced["are the user's after one of them was set in a rendered buffer"] = function()
  local first, second = switched_without_autocommands()
  child.cmd("setlocal concealcursor=nc")
  child.cmd("noautocmd buffer " .. first)
  draw()
  child.cmd("noautocmd buffer " .. second)
  draw()
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 0, "nc" })
end

unannounced["are rubric's when the buffer was enabled while another one was shown"] = function()
  child.lua([[require("rubric").setup({ enabled = false })]])
  child.cmd("edit tests/fixtures/basic.md | Rubric enable")
  open_headings()
  local buf = child.api.nvim_get_current_buf()
  child.cmd("noautocmd edit tests/fixtures/heading.txt")
  child.lua("require('rubric.attach').enable(...)", { buf })
  child.cmd("noautocmd buffer " .. buf)
  draw()
  eq(winopts(), { 2, "v" })
end

unannounced["are left alone on a buffer that is not rendered"] = function()
  open_headings()
  local win = open_unentered(child.api.nvim_create_buf(false, true), without_autocommands(FLOAT))
  draw()
  eq(winopts_of(win), { 0, "" })
end

unannounced["are set only once"] = function()
  local win = open_unentered(hidden_rendered(), without_autocommands(FLOAT))
  draw()
  child.api.nvim_set_option_value("conceallevel", 3, { scope = "local", win = win })
  draw()
  eq(winopts_of(win), { 3, "v" })
end

unannounced["are kept on a special buffer where the plugin set them"] = MiniTest.new_set({
  -- The options the plugin sets, and those the window has then (the user's global ones are 1, "").
  parametrize = {
    { {}, { 2, "v" } },
    { { conceallevel = 3 }, { 3, "" } },
    { { conceallevel = 3, concealcursor = "nvic" }, { 3, "nvic" } },
    { { conceallevel = 0 }, { 0, "" } },
    { { conceallevel = 1, concealcursor = "nvic" }, { 1, "nvic" } },
  },
}, {
  test = function(options, expected)
    child.cmd("set conceallevel=1")
    open_headings()
    local win = child.lua(
      [[
        local config, options = ...
        local scratch = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_buf_set_lines(scratch, 0, -1, false, { "# One", "", "text" })
        vim.bo[scratch].filetype = "markdown"
        local win = vim.api.nvim_open_win(scratch, false, config)
        for name, value in pairs(options) do
          vim.wo[win][name] = value
        end
        return win
      ]],
      { without_autocommands(FLOAT), options }
    )
    draw()
    eq(winopts_of(win), expected)
  end,
})

T["special buffers"] = MiniTest.new_set()

local special = T["special buffers"]

local PAGE_FLOAT = { relative = "editor", row = 0, col = 0, width = 30, height = 6 }

-- Show a Markdown scratch buffer with a table in a floating window that is not entered, with options
-- of the plugin that opened it. Returns the window.
local function open_page_float()
  local win = child.lua(
    [[
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Text", "", "| A | B |", "|---|---|", "| 1 | 2 |" })
      vim.bo[buf].filetype = "markdown"
      local win = vim.api.nvim_open_win(buf, false, ...)
      vim.wo[win].conceallevel = 3
      vim.wo[win].concealcursor = "nvic"
      return win
    ]],
    { PAGE_FLOAT }
  )
  draw()
  return win
end

-- Whether the buffer of `win` is rendered in full: its table has border lines.
local function in_full(win)
  draw()
  return child.lua(
    [[
      local ns = vim.api.nvim_get_namespaces().rubric
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(vim.api.nvim_win_get_buf(...), ns, 0, -1, { details = true })) do
        if mark[4].virt_lines then
          return true
        end
      end
      return false
    ]],
    { win }
  )
end

special["are drawn in full once their floating window is a normal one"] = MiniTest.new_set({
  parametrize = {
    { "vim.api.nvim_win_set_config(..., { split = 'below', win = vim.api.nvim_get_current_win() })" },
    { "vim.api.nvim_win_call(..., function() vim.cmd('wincmd J') end)" },
  },
}, {
  test = function(move)
    local win = open_page_float()
    eq(in_full(win), false)
    eq(winopts_of(win), { 3, "nvic" })
    child.lua(move, { win })
    eq(child.api.nvim_win_get_config(win).relative, "")
    eq(in_full(win), true)
    eq(winopts_of(win), { 2, "v" })
    -- And back.
    child.api.nvim_win_set_config(win, PAGE_FLOAT)
    eq(in_full(win), false)
    eq(winopts_of(win), { 3, "nvic" })
    -- Disabled in a normal window, it has them too.
    child.lua(move, { win })
    eq(in_full(win), true)
    child.lua("vim.api.nvim_win_call(..., function() vim.cmd('Rubric disable') end)", { win })
    eq(winopts_of(win), { 3, "nvic" })
  end,
})

special["are drawn in full while a normal window shows them besides a floating one"] = MiniTest.new_set({
  parametrize = { { false }, { true } },
}, {
  test = function(noautocmd)
    local float = open_page_float()
    local buf = child.api.nvim_win_get_buf(float)
    local win = child.api.nvim_open_win(buf, false, { split = "below", win = 0, noautocmd = noautocmd or nil })
    eq(in_full(float), true)
    eq(winopts_of(win), { 2, "v" })
    eq(winopts_of(float), { 2, "v" })
    child.api.nvim_win_close(win, true)
    eq(in_full(float), false)
    eq(winopts_of(float), { 3, "nvic" })
  end,
})

special["shown in a floating window after a normal one are not drawn in full there"] = function()
  local float = open_page_float()
  local buf = child.api.nvim_win_get_buf(float)
  child.api.nvim_win_close(float, true)
  local before = child.api.nvim_get_current_buf()
  child.api.nvim_set_current_buf(buf)
  eq(in_full(0), true)
  child.api.nvim_set_current_buf(before)
  -- Its filetype set again while hidden, then a window whose options are the plugin's.
  float = child.lua(
    [[
      local buf, config = ...
      vim.bo[buf].filetype = "markdown"
      local win = vim.api.nvim_open_win(buf, false, config)
      vim.wo[win].conceallevel = 3
      return win
    ]],
    { buf, without_autocommands(PAGE_FLOAT) }
  )
  eq(in_full(float), false)
  eq(winopts_of(float)[1], 3)
end

special["disabled by an autocommand for the options keep Neovim's highlighting"] = function()
  local win = open_page_float()
  local buf = child.api.nvim_win_get_buf(win)
  child.lua("vim.treesitter.start(..., 'markdown')", { buf })
  draw()
  child.lua(
    [[
      local buf = ...
      _G.highlighter = vim.treesitter.highlighter.active[buf]
      vim.api.nvim_create_autocmd("OptionSet", {
        pattern = "conceallevel",
        callback = function()
          require("rubric.attach").disable(buf)
        end,
      })
    ]],
    { buf }
  )
  -- Drawn at once: rubric notices the normal window then, before an event tells of it. Neovim has no
  -- OptionSet event for an option set in another autocommand.
  child.lua(
    [[
      vim.api.nvim_win_set_config(..., { split = "below", win = vim.api.nvim_get_current_win() })
      vim.cmd("redraw")
    ]],
    { win }
  )
  draw()
  eq(child.lua_get("require('rubric.attach').is_enabled(...)", { buf }), false)
  eq(child.lua_get("vim.treesitter.highlighter.active[...] == _G.highlighter", { buf }), true)
  eq(winopts_of(win), { 3, "nvic" })
end

special["give a floating window opened besides a normal one its options back"] = function()
  local normal = child.api.nvim_get_current_win()
  local float = open_page_float()
  local buf = child.api.nvim_win_get_buf(float)
  child.api.nvim_win_close(float, true)
  local win = child.api.nvim_open_win(buf, false, { split = "below", win = normal })
  eq(in_full(win), true)
  float = child.lua(
    [[
      local win = vim.api.nvim_open_win(...)
      vim.wo[win].conceallevel = 3
      vim.wo[win].concealcursor = "nvic"
      return win
    ]],
    { buf, false, without_autocommands(PAGE_FLOAT) }
  )
  draw()
  eq(winopts_of(float), { 2, "v" })
  child.api.nvim_win_close(win, true)
  eq(in_full(float), false)
  eq(winopts_of(float), { 3, "nvic" })
end

special["keep rubric's options in a normal window made a floating one when no plugin set them"] = function()
  local win = child.lua([[
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "Text", "", "| A | B |", "|---|---|", "| 1 | 2 |" })
      vim.bo[buf].filetype = "markdown"
      return vim.api.nvim_open_win(buf, false, { split = "below", win = 0, noautocmd = true })
    ]])
  eq(in_full(win), true)
  child.api.nvim_win_set_config(win, PAGE_FLOAT)
  eq(in_full(win), false)
  eq(winopts_of(win), { 2, "v" })
end

special["give back the options a plugin set last"] = function()
  local win = open_page_float()
  child.api.nvim_win_set_config(win, { split = "below", win = child.api.nvim_get_current_win() })
  eq(in_full(win), true)
  child.api.nvim_win_set_config(win, PAGE_FLOAT)
  eq(in_full(win), false)
  child.api.nvim_set_option_value("conceallevel", 1, { scope = "local", win = win })
  child.api.nvim_set_current_win(win)
  draw()
  child.cmd("Rubric disable")
  eq(winopts_of(win), { 1, "nvic" })
end

-- The options a plugin sets on its floating window after the filetype, and those the window has then.
local PLUGIN_OPTIONS = {
  { { conceallevel = 3, concealcursor = "nvic" }, { 3, "nvic" } },
  { { conceallevel = 0, concealcursor = "" }, { 0, "" } },
  { { conceallevel = 3 }, { 3, "v" } },
  { { concealcursor = "nvic" }, { 2, "nvic" } },
}

-- Show a Markdown scratch buffer in a floating window that is not entered, then set `options` on it.
-- Returns the window.
local function open_float_with(options, config)
  return child.lua(
    [[
      local options, config = ...
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "# One", "", "text" })
      vim.bo[buf].filetype = "markdown"
      local win = vim.api.nvim_open_win(buf, false, config)
      for name, value in pairs(options) do
        vim.wo[win][name] = value
      end
      return win
    ]],
    { options, config or PAGE_FLOAT }
  )
end

special["keep the options of their floating window when it is entered"] = MiniTest.new_set({
  parametrize = PLUGIN_OPTIONS,
}, {
  test = function(options, expected)
    local before = child.api.nvim_get_current_win()
    local win = open_float_with(options)
    for _ = 1, 2 do
      child.api.nvim_set_current_win(win)
      eq(winopts_of(win), expected)
      draw()
      eq(winopts_of(win), expected)
      child.api.nvim_set_current_win(before)
      draw()
      eq(winopts_of(win), expected)
    end
    child.api.nvim_set_current_win(win)
    child.cmd("Rubric disable")
    eq(winopts_of(win), expected)
  end,
})

special["keep the options of a floating window opened without autocommands when it is entered"] = MiniTest.new_set({
  -- The options the plugin sets, whether Neovim draws the window before it is entered, and the
  -- options it has then (the user's global ones are 1, "").
  parametrize = {
    { { conceallevel = 3, concealcursor = "nvic" }, true, { 3, "nvic" } },
    { { conceallevel = 3, concealcursor = "nvic" }, false, { 3, "nvic" } },
    { { conceallevel = 0 }, true, { 0, "" } },
    { { conceallevel = 0 }, false, { 0, "" } },
    { {}, true, { 2, "v" } },
    { {}, false, { 2, "v" } },
  },
}, {
  test = function(options, drawn, expected)
    child.cmd("set conceallevel=1")
    -- In one call when not drawn: Neovim draws between two.
    local win = child.lua(
      [[
        local options, config, drawn = ...
        local buf = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "# One", "", "text" })
        vim.bo[buf].filetype = "markdown"
        local win = vim.api.nvim_open_win(buf, false, config)
        for name, value in pairs(options) do
          vim.wo[win][name] = value
        end
        if not drawn then
          vim.api.nvim_set_current_win(win)
        end
        return win
      ]],
      { options, without_autocommands(PAGE_FLOAT), drawn }
    )
    draw()
    child.api.nvim_set_current_win(win)
    draw()
    eq(winopts_of(win), expected)
  end,
})

special["keep the options of a floating window entered as another one closes"] = MiniTest.new_set({
  -- As above: the window that was current before is gone when the floating one is entered.
  parametrize = {
    { { conceallevel = 3, concealcursor = "nvic" }, { 3, "nvic" } },
    { { conceallevel = 0 }, { 0, "" } },
    { {}, { 2, "v" } },
  },
}, {
  test = function(options, expected)
    child.cmd("set conceallevel=1")
    local win, entered = unpack(child.lua(
      [[
        local options, config = ...
        local buf = vim.api.nvim_create_buf(false, true)
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "# One", "", "text" })
        vim.bo[buf].filetype = "markdown"
        local closing = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), true, config)
        config.noautocmd = true
        local win = vim.api.nvim_open_win(buf, false, config)
        for name, value in pairs(options) do
          vim.wo[win][name] = value
        end
        -- The window Neovim enters when the current one closes is the previous one.
        vim.cmd(("noautocmd call win_gotoid(%d) | noautocmd call win_gotoid(%d)"):format(win, closing))
        vim.api.nvim_win_close(closing, true)
        return { win, vim.api.nvim_get_current_win() }
      ]],
      { options, PAGE_FLOAT }
    ))
    eq(entered, win)
    draw()
    eq(winopts_of(win), expected)
  end,
})

special["keep rubric's options in an entered floating window when no plugin set them"] = function()
  child.cmd("set conceallevel=1 concealcursor=n")
  local win = open_float_with({})
  eq(winopts_of(win), { 2, "v" })
  child.api.nvim_set_current_win(win)
  draw()
  eq(winopts_of(win), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts_of(win), { 1, "n" })
end

special["get rubric's options in an entered floating window by :Rubric enable"] = function()
  local win = open_float_with({ conceallevel = 3, concealcursor = "nvic" })
  child.api.nvim_set_current_win(win)
  child.cmd("Rubric enable")
  eq(winopts_of(win), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts_of(win), { 3, "nvic" })
end

special["get rubric's options in an entered floating window made a normal one"] = function()
  local before = child.api.nvim_get_current_win()
  local win = open_float_with({ conceallevel = 3, concealcursor = "nvic" })
  -- Entered before Neovim draws it as a normal one.
  child.lua(
    [[
      local win, before = ...
      vim.api.nvim_win_set_config(win, { split = "below", win = before })
      vim.api.nvim_set_current_win(win)
    ]],
    { win, before }
  )
  eq(winopts_of(win), { 2, "v" })
  child.api.nvim_win_set_config(win, PAGE_FLOAT)
  draw()
  eq(winopts_of(win), { 3, "nvic" })
end

special["get rubric's options in a normal window that is entered"] = function()
  local float = open_float_with({ conceallevel = 3, concealcursor = "nvic" })
  child.api.nvim_set_current_win(float)
  local buf = child.api.nvim_win_get_buf(float)
  local win = child.api.nvim_open_win(buf, false, { split = "below", win = 1000 })
  child.api.nvim_set_option_value("conceallevel", 0, { scope = "local", win = win })
  child.api.nvim_set_current_win(win)
  eq(winopts_of(win), { 2, "v" })
end

special["are drawn in full in a floating window by :Rubric enable"] = function()
  local win = open_page_float()
  child.lua("vim.api.nvim_win_call(..., function() vim.cmd('Rubric enable') end)", { win })
  eq(in_full(win), true)
  eq(winopts_of(win), { 2, "v" })
end

special["get rubric's window options in a normal window, and the user's back on disable"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  child.cmd("enew | setlocal buftype=nofile")
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  -- As a file has them: also when a FileType autocommand sets others.
  child.cmd("autocmd FileType markdown setlocal conceallevel=0")
  child.cmd("set filetype=markdown")
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts()[2], "n")
end

T["window options"]["that are rubric's values by the user's choice are kept on disable"] = function()
  child.lua([[require("rubric").setup({ enabled = false })]])
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("split")
  child.cmd("setlocal conceallevel=2 concealcursor=v")
  child.cmd("Rubric enable")
  child.cmd("wincmd w")
  child.cmd("wincmd w")
  child.cmd("Rubric disable")
  eq(winopts(), { 2, "v" })
  child.cmd("wincmd w")
  eq(winopts(), { 1, "n" })
end

T["window options"]["of two rendered buffers in one window"] = MiniTest.new_set({
  -- Without 'hidden' a buffer is unloaded when the window shows the other one.
  parametrize = { { "hidden" }, { "nohidden" } },
})

local two_buffers = T["window options"]["of two rendered buffers in one window"]

local BASIC = "tests/fixtures/basic.md"

-- Edit `path` with these options, not rendered; returns the buffer.
local function edit_with(path, conceallevel, concealcursor)
  child.cmd("edit " .. path)
  child.cmd(("setlocal conceallevel=%d concealcursor=%s"):format(conceallevel, concealcursor))
  return child.api.nvim_get_current_buf()
end

two_buffers["are the user's for one enabled while no window shows it"] = function(hidden)
  child.cmd("set " .. hidden)
  child.lua([[require("rubric").setup({ enabled = false })]])
  local first = edit_with(BASIC, 1, "n")
  edit_with(HEADINGS, 3, "nc")
  child.cmd("Rubric enable")
  child.lua("require('rubric.attach').enable(...)", { first })
  child.cmd("buffer " .. first)
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
end

two_buffers["are those of each after disable"] = function(hidden)
  child.cmd("set " .. hidden)
  child.lua([[require("rubric").setup({ enabled = false })]])
  local first = edit_with(BASIC, 1, "n")
  child.cmd("Rubric enable")
  local second = edit_with(HEADINGS, 3, "nc")
  child.cmd("Rubric enable")
  child.cmd("buffer " .. first)
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
  child.cmd("buffer " .. second)
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 3, "nc" })
  child.cmd("buffer " .. first)
  eq(winopts(), { 1, "n" })
end

two_buffers["are those an autocommand sets for each file"] = function(hidden)
  child.cmd("set " .. hidden)
  child.cmd("autocmd BufReadPre basic.md setlocal conceallevel=1 concealcursor=n")
  child.cmd("autocmd BufReadPre headings.md setlocal conceallevel=3 concealcursor=nc")
  child.cmd("edit " .. BASIC)
  child.cmd("edit " .. HEADINGS)
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 3, "nc" })
  child.cmd("edit " .. BASIC)
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
end

two_buffers["are the user's for one disabled while no window shows it"] = function(hidden)
  child.cmd("set " .. hidden)
  child.lua([[require("rubric").setup({ enabled = false })]])
  local first = edit_with(BASIC, 1, "n")
  child.cmd("Rubric enable")
  edit_with(HEADINGS, 3, "nc")
  child.cmd("Rubric enable")
  child.lua("require('rubric.attach').disable(...)", { first })
  child.cmd("buffer " .. first)
  eq(winopts(), { 1, "n" })
end

T["window options"]["equal to rubric's, set by the user"] = MiniTest.new_set()

local equal = T["window options"]["equal to rubric's, set by the user"]

-- A rendered buffer disabled again, with rubric's values set by the user then.
local function set_after_disable()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
  child.cmd("setlocal conceallevel=2 concealcursor=v")
end

equal["stay when the window is entered again"] = function()
  set_after_disable()
  child.cmd("new")
  child.cmd("wincmd p")
  eq(winopts(), { 2, "v" })
end

equal["stay when the window shows another buffer in between"] = MiniTest.new_set({
  parametrize = { { "hidden" }, { "nohidden" } },
}, {
  test = function(hidden)
    child.cmd("set " .. hidden)
    set_after_disable()
    child.cmd("edit tests/fixtures/heading.txt")
    child.cmd("buffer #")
    eq(winopts(), { 2, "v" })
  end,
})

equal["stay on a text file in a window that showed a rendered buffer"] = function()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("edit tests/fixtures/heading.txt")
  child.cmd("setlocal conceallevel=2 concealcursor=v")
  child.cmd("new")
  child.cmd("wincmd p")
  eq(winopts(), { 2, "v" })
end

equal["come back after the buffer was rendered again"] = function()
  set_after_disable()
  child.cmd("Rubric enable")
  child.cmd("Rubric disable")
  eq(winopts(), { 2, "v" })
end

equal["stay in a window opened without autocommands, on a buffer rendered then"] = function()
  child.lua([[require("rubric").setup({ enabled = false })]])
  edit_with(HEADINGS, 1, "n")
  local win = open_unentered(0, without_autocommands({ split = "right" }))
  child.api.nvim_set_option_value("conceallevel", 2, { scope = "local", win = win })
  child.api.nvim_set_option_value("concealcursor", "v", { scope = "local", win = win })
  child.cmd("Rubric enable")
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
  eq(winopts_of(win), { 2, "v" })
end

T["window options"]["of a new window are the user's after a split was closed"] = MiniTest.new_set({
  -- What takes the split's window off the buffer, and the window the new one is split from.
  parametrize = {
    { "close", "new" },
    { "close", "new | edit tests/fixtures/basic.md" },
    { "edit tests/fixtures/heading.txt", "new" },
    -- Rendered while it is loaded, before the window is known to show it.
    { "edit tests/fixtures/basic.md", "new" },
  },
}, {
  test = function(leave, open)
    child.cmd("set hidden")
    child.cmd("setlocal conceallevel=1 concealcursor=n")
    open_headings()
    local buf = child.api.nvim_get_current_buf()
    child.cmd("split")
    child.cmd(leave)
    child.lua("require('rubric.attach').disable(...)", { buf })
    child.cmd(open)
    child.cmd("buffer " .. buf)
    eq(winopts(), { 1, "n" })
  end,
})

T["window options"]["of a window opened with :new are those of the window that shows the buffer"] = function()
  child.lua([[require("rubric").setup({ enabled = false })]])
  open_headings()
  local buf = child.api.nvim_get_current_buf()
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  -- The new window starts with the buffer, but Neovim keeps no options for it.
  child.cmd("new")
  child.lua("require('rubric.attach').enable(...)", { buf })
  child.cmd("buffer " .. buf)
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
end

T["window options"]["set while the buffer is rendered are not saved"] = function()
  child.cmd("set hidden")
  child.cmd("setlocal conceallevel=1 concealcursor=n")
  open_headings()
  child.cmd("setlocal conceallevel=3")
  child.cmd("edit tests/fixtures/heading.txt")
  child.cmd("buffer #")
  eq(winopts(), { 2, "v" })
  child.cmd("Rubric disable")
  eq(winopts(), { 1, "n" })
end

equal["stay in a window opened without autocommands, after another one left the buffer"] = MiniTest.new_set({
  parametrize = { { "split | close" }, { "enew | buffer #" } },
}, {
  test = function(leave)
    child.cmd("set hidden")
    child.cmd("setlocal conceallevel=1 concealcursor=n")
    open_headings()
    child.cmd(leave)
    child.cmd("Rubric disable")
    eq(winopts(), { 1, "n" })
    local win = open_unentered(0, without_autocommands(FLOAT))
    child.api.nvim_set_option_value("conceallevel", 2, { scope = "local", win = win })
    child.api.nvim_set_option_value("concealcursor", "v", { scope = "local", win = win })
    child.api.nvim_set_current_win(win)
    eq(winopts(), { 2, "v" })
  end,
})

-- Whether lua/rubric/winopts.lua keeps anything under the key `id`, a window or a buffer, in the
-- tables of its state: neither is reused by Neovim, so that is not seen otherwise.
local function is_kept(id)
  return child.lua(
    [[
      local id = ...
      local function has_key(value, depth)
        if type(value) ~= "table" or depth > 2 then
          return false
        end
        for key, inner in pairs(value) do
          if key == id or has_key(inner, depth + 1) then
            return true
          end
        end
        return false
      end
      for _, func in pairs(require("rubric.winopts")) do
        local index = 1
        while true do
          local name, value = debug.getupvalue(func, index)
          if not name then
            break
          end
          if has_key(value, 1) then
            return true
          end
          index = index + 1
        end
      end
      return false
    ]],
    { id }
  )
end

T["window options"]["saved for a buffer are dropped when it is wiped out"] = function()
  open_headings()
  local buf = child.api.nvim_get_current_buf()
  child.cmd("split")
  child.cmd("edit " .. BASIC)
  child.cmd("wincmd p")
  child.cmd("edit " .. BASIC)
  eq(is_kept(buf), true)
  child.cmd("bwipeout " .. buf)
  eq(is_kept(buf), false)
end

T["window options"]["saved for a window are dropped when it closes"] = function()
  open_headings()
  child.cmd("split")
  local win = child.api.nvim_get_current_win()
  child.cmd("edit " .. BASIC)
  eq(is_kept(win), true)
  child.cmd("close")
  eq(is_kept(win), false)
end

-- Run `code` in the child, with `...` its arguments, in an autocommand that is not `nested`: Neovim
-- fires no event for the windows it closes and the buffers it wipes.
local function in_autocommand(code, args)
  child.lua(
    [[
      local code, args = ...
      vim.api.nvim_create_autocmd("User", {
        pattern = "RubricTest",
        once = true,
        callback = function()
          assert(loadstring(code))(unpack(args))
        end,
      })
      vim.cmd("doautocmd User RubricTest")
    ]],
    { code, args }
  )
end

T["window options"]["saved for windows closed without a WinClosed event are dropped"] = function()
  open_headings()
  local wins = {}
  for index = 1, 3 do
    wins[index] = open_unentered(0, FLOAT)
    eq(is_kept(wins[index]), true)
  end
  in_autocommand("for _, win in ipairs(...) do vim.api.nvim_win_close(win, true) end", { wins })
  draw()
  for _, win in ipairs(wins) do
    eq(is_kept(win), false)
  end
  eq(is_kept(child.api.nvim_get_current_win()), true)
  eq(winopts(), { 2, "v" })
end

-- What is left of the rendered buffer `buf`, once the debounce time is over.
local function leftovers(buf)
  return child.lua(
    [[
      local buf = ...
      local attach = require("rubric.attach")
      vim.wait(attach.DEBOUNCE_MS * 3)
      local timers = 0
      vim.uv.walk(function(handle)
        if handle:get_type() == "timer" and not handle:is_closing() then
          timers = timers + 1
        end
      end)
      return {
        valid = vim.api.nvim_buf_is_valid(buf),
        enabled = attach.is_enabled(buf),
        timers = timers,
        group = pcall(vim.api.nvim_get_autocmds, { group = "rubric.buf." .. buf }),
        messages = vim.api.nvim_exec2("messages", { output = true }).output,
      }
    ]],
    { buf }
  )
end

local NOTHING_LEFT = { valid = false, enabled = false, timers = 0, group = false, messages = "" }

T["a rendered buffer wiped without a BufUnload event is detached"] = MiniTest.new_set({
  parametrize = { { true }, { false } },
})

local wiped = T["a rendered buffer wiped without a BufUnload event is detached"]

-- Neovim 0.13 watches the file of a loaded buffer for 'autoread', with a timer that a wipe without
-- events leaves open. Off before the file is loaded, so that every timer left is rubric's.
local function no_file_watcher()
  child.o.autoread = false
end

-- Change the text of `buf`, so that a draw is pending. In the call that wipes it: the debounce could
-- end between two.
local CHANGE =
  "local buf, changed = ...; if changed then vim.api.nvim_buf_set_lines(buf, 0, 0, false, { '# New' }) end\n"

wiped["by :noautocmd bwipeout!"] = function(changed)
  no_file_watcher()
  open_headings()
  local buf = child.api.nvim_get_current_buf()
  child.lua(CHANGE .. "vim.cmd('noautocmd bwipeout! ' .. buf)", { buf, changed })
  eq(leftovers(buf), NOTHING_LEFT)
  eq(is_kept(buf), false)
end

wiped["by closing its window in an autocommand"] = function(changed)
  local buf = child.lua([[
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "# One", "", "text" })
    vim.bo[buf].bufhidden = "wipe"
    return buf
  ]])
  local win = open_unentered(buf, FLOAT)
  child.lua("vim.bo[...].filetype = 'markdown'", { buf })
  eq(#helpers.mark_rows(child, buf) > 0, true)
  in_autocommand(CHANGE .. "vim.api.nvim_win_close(select(3, ...), true)", { buf, changed, win })
  eq(leftovers(buf), NOTHING_LEFT)
  eq(is_kept(buf), false)
  draw()
  eq(is_kept(win), false)
end

-- Whether lua/rubric/attach.lua still lists `buf` among the rendered buffers whose text is not
-- watched (`unwatched`, an upvalue of detach()).
local function is_unwatched(buf)
  return child.lua(
    [[
      local detach, index = require("rubric.attach").detach, 1
      while true do
        local name, value = debug.getupvalue(detach, index)
        if name == "unwatched" then
          return value[...] ~= nil
        end
        assert(name, "detach() has no upvalue `unwatched`")
        index = index + 1
      end
    ]],
    { buf }
  )
end

-- No event and no watcher tells of the wipe of a buffer that was unloaded before: it is noticed
-- when the screen is next drawn.
wiped["by :noautocmd bwipeout!, after :noautocmd bunload!"] = function(changed)
  no_file_watcher()
  local buf = hidden_rendered()
  child.lua(CHANGE .. "vim.cmd('noautocmd bunload! ' .. buf)", { buf, changed })
  -- Only unloaded: still rendered, also once the screen was drawn.
  draw()
  eq(child.api.nvim_buf_is_loaded(buf), false)
  eq(child.lua_get("require('rubric.attach').is_enabled(...)", { buf }), true)
  eq(is_unwatched(buf), true)
  child.cmd("noautocmd bwipeout! " .. buf)
  draw()
  eq(leftovers(buf), NOTHING_LEFT)
  eq(is_kept(buf), false)
  eq(is_unwatched(buf), false)
end

wiped["by :bwipeout!, after :noautocmd bunload!"] = function(changed)
  local buf = hidden_rendered()
  child.lua(CHANGE .. "vim.cmd('noautocmd bunload! ' .. buf)", { buf, changed })
  child.cmd("bwipeout! " .. buf)
  draw()
  eq(leftovers(buf), NOTHING_LEFT)
  eq(is_kept(buf), false)
  eq(is_unwatched(buf), false)
end

-- Not in the set above: the text of a buffer that is not loaded cannot be changed.
T["a rendered buffer that was enabled while not loaded is detached when wiped without events"] = function()
  local buf = child.lua(
    [[
      local buf = vim.fn.bufadd(...)
      require("rubric.attach").enable(buf)
      return buf
    ]],
    { HEADINGS }
  )
  eq(child.api.nvim_buf_is_loaded(buf), false)
  eq(child.lua_get("require('rubric.attach').is_enabled(...)", { buf }), true)
  child.cmd("noautocmd bwipeout! " .. buf)
  draw()
  eq(leftovers(buf), NOTHING_LEFT)
  eq(is_kept(buf), false)
  eq(is_unwatched(buf), false)
end

T["a rendered buffer unloaded without a BufUnload event is drawn again when it is loaded"] = function()
  local buf = hidden_rendered()
  child.cmd("noautocmd bunload! " .. buf)
  draw()
  child.cmd("buffer " .. buf)
  draw()
  eq(child.lua_get("require('rubric.attach').is_enabled(...)", { buf }), true)
  eq(is_unwatched(buf), false)
  eq(#helpers.mark_rows(child, buf) > 0, true)
  -- Its changes are watched again.
  child.api.nvim_buf_set_lines(buf, 0, -1, false, { "text" })
  child.lua("vim.wait(require('rubric.attach').DEBOUNCE_MS * 3)")
  eq(#helpers.mark_rows(child, buf), 0)
end

return T
