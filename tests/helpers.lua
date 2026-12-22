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

---Rows (0-based, sorted, each once) of the child's buffer `buf` (default: current) that have
---rubric extmarks.
---@param child table
---@param buf? integer
---@return integer[]
function M.mark_rows(child, buf)
  return child.lua(
    [=[
      local buf = ... or 0
      local ns = vim.api.nvim_get_namespaces().rubric
      local rows, seen = {}, {}
      if ns then
        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})) do
          if not seen[mark[2]] then
            seen[mark[2]] = true
            rows[#rows + 1] = mark[2]
          end
        end
      end
      table.sort(rows)
      return rows
    ]=],
    { buf }
  )
end

---The details of rubric's extmarks on `row` (0-based) of the current buffer, in placing order.
---@param child table
---@param row integer
---@return table[]
function M.marks_on(child, row)
  return child.lua(
    [[
      local row = ...
      local ns = vim.api.nvim_get_namespaces().rubric
      local out = {}
      local marks = vim.api.nvim_buf_get_extmarks(0, ns, { row, 0 }, { row, -1 }, { details = true })
      -- Extmark ids grow, so sorting by id gives the placing order.
      table.sort(marks, function(a, b)
        return a[1] < b[1]
      end)
      for _, mark in ipairs(marks) do
        local d = mark[4]
        out[#out + 1] = {
          col = mark[3],
          end_col = d.end_col,
          conceal = d.conceal,
          hl_group = d.hl_group,
          virt_text = d.virt_text,
        }
      end
      return out
    ]],
    { row }
  )
end

---Wait in the child, up to `timeout` ms (default 2000), until `cond` (Lua code returning a
---boolean, run in the child) holds. Errors when it does not.
---@param child table
---@param cond string
---@param timeout? integer
function M.wait(child, cond, timeout)
  local ok = child.lua(("return vim.wait(%d, function() return %s end, 10)"):format(timeout or 2000, cond))
  if not ok then
    error("timed out waiting for: " .. cond, 2)
  end
end

---The text on the child's screen after a redraw, its rows joined with "\n" (no highlight
---attributes: the same on every Neovim version, also with Neovim's own highlighting on).
---@param child table
---@return string
function M.screen_text(child)
  local rows = {}
  for _, row in ipairs(child.get_screenshot().text) do
    rows[#rows + 1] = table.concat(row)
  end
  return table.concat(rows, "\n")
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
