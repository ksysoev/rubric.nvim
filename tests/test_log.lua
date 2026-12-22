-- The file logger (lua/rubric/log.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

-- Point the child's $XDG_STATE_HOME at a fresh directory two levels below a new temp dir, so
-- neither stdpath("log") nor its parent exists, and reload rubric.log so it resolves its path there.
-- Returns the log file's path.
local function fresh_state_home()
  return child.lua([[
    local root = vim.fn.tempname()
    vim.env.XDG_STATE_HOME = vim.fs.joinpath(root, "state", "home")
    package.loaded["rubric.log"] = nil
    return require("rubric.log").path()
  ]])
end

-- The lines of the child's log file, or nil when it does not exist.
local function log_lines(path)
  return child.lua(
    [[
    local path = ...
    if vim.uv.fs_stat(path) == nil then
      return vim.NIL
    end
    return vim.fn.readfile(path)
  ]],
    { path }
  )
end

T["creates the log directory with its missing parents"] = function()
  local path = fresh_state_home()
  eq(log_lines(path), vim.NIL)

  child.lua([[require("rubric.log").error("no %s", "parents")]])

  local lines = log_lines(path)
  eq(#lines, 1)
  eq(lines[1]:match("ERROR no parents$") ~= nil, true)
end

T["creates the log directory in a fast event"] = function()
  local path = fresh_state_home()

  child.lua([[
    _G.done = false
    local timer = assert(vim.uv.new_timer())
    timer:start(0, 0, function()
      timer:close()
      require("rubric.log").error("from a fast event")
      _G.done = true
    end)
    vim.wait(1000, function()
      return _G.done
    end)
  ]])

  eq(child.lua_get("_G.done"), true)
  local lines = log_lines(path)
  eq(#lines, 1)
  eq(lines[1]:match("ERROR from a fast event$") ~= nil, true)
end

return T
