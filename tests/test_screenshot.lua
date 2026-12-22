-- The screenshot harness: a Markdown buffer's screen against its reference in tests/screenshots/.
-- Rendering specs follow this pattern; `mise run test:screenshots` rewrites the references.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

T["shows a Markdown buffer"] = function()
  helpers.edit(child, "tests/fixtures/basic.md")
  MiniTest.expect.equality(child.bo.filetype, "markdown")
  helpers.expect_screenshot(child)
end

return T
