-- The width of text (lua/rubric/util.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local function display_width(text, col)
  return child.lua([[return require("rubric.util").display_width(...)]], { text, col })
end

T["display_width()"] = MiniTest.new_set()

T["display_width()"]["is the same in every window"] = function()
  local texts = { [("w"):rep(200)] = 200, [("a漢"):rep(60)] = 180, [("🎉é"):rep(50)] = 150, [""] = 0 }
  for _, columns in ipairs({ 20, 47, 80, 300 }) do
    for _, showbreak in ipairs({ "", ">>> " }) do
      for _, wrap in ipairs({ true, false }) do
        child.o.columns = columns
        child.o.showbreak = showbreak
        child.o.wrap = wrap
        for text, width in pairs(texts) do
          local window = { columns = columns, showbreak = showbreak, wrap = wrap }
          eq({ window, text, display_width(text) }, { window, text, width })
          -- Nor does it depend on the column the text starts at.
          eq({ window, text, display_width(text, 13) }, { window, text, width })
        end
      end
    end
  end
end

T["display_width()"]["measures a tab from the column the text starts at"] = function()
  child.bo.tabstop = 8
  eq(display_width("\t"), 8)
  eq(display_width("ab\tc"), 9)
  eq(display_width("\t", 3), 5)
  eq(display_width("a\tb", 6), 3)
  child.bo.tabstop = 4
  eq(display_width("\t", 3), 1)
end

T["display_width()"]["counts a NUL byte as the two columns it shows in"] = function()
  eq(display_width("a\0b"), 4)
  eq(display_width("\0\0漢"), 6)
end

return T
