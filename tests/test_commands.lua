-- The :Rubric command: subcommands, errors and completion (lua/rubric/commands.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

T[":Rubric version"] = function()
  child.cmd("Rubric version")
  eq(helpers.notifications(child), { { msg = "[rubric] version dev", level = vim.log.levels.INFO } })
end

T[":Rubric with an unknown subcommand"] = function()
  child.cmd("Rubric foo")
  eq(helpers.notifications(child), {
    {
      msg = "[rubric] unknown subcommand 'foo'. Available: checkbox, disable, enable, health, mermaid, scroll, table, toggle, version",
      level = vim.log.levels.ERROR,
    },
  })
end

T[":Rubric without a subcommand shows the usage"] = function()
  child.cmd("Rubric")
  eq(helpers.notifications(child), {
    {
      msg = "[rubric] usage: :Rubric <subcommand> [args]. Subcommands: checkbox, disable, enable, health, mermaid, scroll, table, toggle, version",
      level = vim.log.levels.INFO,
    },
  })
end

T["completes subcommands"] = function()
  eq(child.fn.getcompletion("Rubric ", "cmdline"), {
    "checkbox",
    "disable",
    "enable",
    "health",
    "mermaid",
    "scroll",
    "table",
    "toggle",
    "version",
  })
  eq(child.fn.getcompletion("Rubric c", "cmdline"), { "checkbox" })
  eq(child.fn.getcompletion("Rubric m", "cmdline"), { "mermaid" })
  eq(child.fn.getcompletion("Rubric v", "cmdline"), { "version" })
end

return T
