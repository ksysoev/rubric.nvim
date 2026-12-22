-- Helpers for the specs: a child Neovim with rubric loaded, its notifications and screenshots.

local MiniTest = require("mini.test")

local M = {}

-- Small, so reference screenshots stay readable.
M.LINES = 12
M.COLUMNS = 50

---A child Neovim (see |MiniTest-child-neovim|) whose `setup()` (re)starts it with
---tests/minit.lua, a fixed screen size and notifications recorded instead of shown.
---Use `setup` as a `pre_case` hook and `stop` as `post_once`.
---@return table child
function M.new_child()
  local child = MiniTest.new_child_neovim()

  function child.setup()
    child.restart({ "-u", "tests/minit.lua" })
    child.o.lines = M.LINES
    child.o.columns = M.COLUMNS
    child.lua([[
      _G.notifications = {}
      vim.notify = function(msg, level)
        table.insert(_G.notifications, { msg = msg, level = level or vim.log.levels.INFO })
      end
    ]])
  end

  return child
end

---The notifications the child recorded since `setup()`, oldest first.
---@param child table
---@return { msg: string, level: integer }[]
function M.notifications(child)
  return child.lua_get("_G.notifications")
end

---Edit `path` in the child with Neovim's own Markdown highlighting off: tree-sitter highlighting
---(on by default for Markdown since Neovim 0.12) and the syntax file (0.11). The screen then
---shows rubric's highlights only, the same on every Neovim version.
---@param child table
---@param path string relative to the repository root
function M.edit(child, path)
  child.cmd("edit " .. vim.fn.fnameescape(path))
  child.lua("vim.treesitter.stop()")
  child.cmd("setlocal syntax=OFF")
end

---Expect the child's screen to equal its reference screenshot in tests/screenshots/, named
---after the case. RUBRIC_UPDATE_SCREENSHOTS=1 rewrites the reference instead.
---@param child table
---@param opts? table options of MiniTest.expect.reference_screenshot()
function M.expect_screenshot(child, opts)
  opts = vim.tbl_extend("force", { force = vim.env.RUBRIC_UPDATE_SCREENSHOTS == "1" }, opts or {})
  MiniTest.expect.reference_screenshot(child.get_screenshot(), nil, opts)
end

return M
