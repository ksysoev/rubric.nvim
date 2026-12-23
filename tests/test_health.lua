-- :checkhealth rubric (lua/rubric/health.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

-- Run :checkhealth rubric in the child and return its report as one string.
local function checkhealth()
  child.cmd("checkhealth rubric")
  return table.concat(child.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end

-- The report words a status differently across Neovim versions ("OK", "- OK", "✅ OK"): match the
-- status word and the message on one line.
local function expect_line(report, status, msg)
  for line in vim.gsplit(report, "\n", { plain = true }) do
    if line:find(status, 1, true) and line:find(msg, 1, true) then
      return
    end
  end
  error(("no %s line with %q in the report:\n%s"):format(status, msg, report), 0)
end

T["reports Neovim, the parsers and the default config"] = function()
  local report = checkhealth()
  -- The heading of the section of the check registered as "rubric".
  expect_line(report, "rubric ~", "")
  expect_line(report, "OK", "Neovim " .. child.lua_get("tostring(vim.version())"))
  expect_line(report, "OK", "tree-sitter parser markdown found")
  expect_line(report, "OK", "tree-sitter parser markdown_inline found")
  expect_line(report, "OK", "setup() not called, using the default config")
end

T["reports a valid config"] = function()
  child.lua([[require("rubric").setup({ log_level = "info" })]])
  expect_line(checkhealth(), "OK", "config is valid")
end

T["reports an invalid config"] = function()
  child.lua([[require("rubric").setup({ log_level = "loud" })]])
  expect_line(checkhealth(), "ERROR", "invalid config: log_level")
end

T["reports unknown options"] = function()
  child.lua([[require("rubric").setup({ nope = 1 })]])
  expect_line(checkhealth(), "WARNING", "unknown option(s): nope")
end

-- Icon plugins in the child: each of `installed` is a module that loads, the other one fails to
-- load as a plugin that is not installed does (whatever is installed on this machine).
local function icon_plugins(installed)
  child.lua(
    [[
      local installed = ...
      local fakes = {
        ["mini.icons"] = { get = function() end },
        ["nvim-web-devicons"] = { get_icon_by_filetype = function() end },
      }
      for name, fake in pairs(fakes) do
        package.preload[name] = function()
          if not vim.tbl_contains(installed, name) then
            error("module '" .. name .. "' not found")
          end
          return fake
        end
      end
    ]],
    { installed }
  )
end

local NO_ICON_PLUGIN = "language icons: none (neither mini.icons nor nvim-web-devicons is installed),"
  .. " code block labels show the language name only"

T["reports the unicode preset and no language icons by default"] = function()
  icon_plugins({ "mini.icons", "nvim-web-devicons" })
  local report = checkhealth()
  expect_line(report, "", "preset: unicode")
  expect_line(report, "", "language icons: off (code.label_icon is false)")
end

T["reports the nerd preset and mini.icons"] = function()
  icon_plugins({ "mini.icons" })
  child.lua([[require("rubric").setup({ preset = "nerd" })]])
  local report = checkhealth()
  expect_line(report, "", "preset: nerd")
  expect_line(report, "OK", "language icons: from mini.icons")
end

T["reports nvim-web-devicons when mini.icons is not installed"] = function()
  icon_plugins({ "nvim-web-devicons" })
  child.lua([[require("rubric").setup({ preset = "nerd" })]])
  expect_line(checkhealth(), "OK", "language icons: from nvim-web-devicons")
end

T["reports mini.icons when both icon plugins are installed"] = function()
  icon_plugins({ "mini.icons", "nvim-web-devicons" })
  child.lua([[require("rubric").setup({ code = { label_icon = true } })]])
  local report = checkhealth()
  expect_line(report, "", "preset: unicode")
  expect_line(report, "OK", "language icons: from mini.icons")
end

T["reports that no icon plugin is installed"] = function()
  icon_plugins({})
  child.lua([[require("rubric").setup({ preset = "nerd" })]])
  local report = checkhealth()
  expect_line(report, "", "preset: nerd")
  expect_line(report, "", NO_ICON_PLUGIN)
  MiniTest.expect.equality(report:find("ERROR", 1, true), nil)
  MiniTest.expect.equality(report:find("WARNING", 1, true), nil)
end

T["reports the nerd preset with the language icons turned off"] = function()
  icon_plugins({ "mini.icons" })
  child.lua([[require("rubric").setup({ preset = "nerd", code = { label_icon = false } })]])
  local report = checkhealth()
  expect_line(report, "", "preset: nerd")
  expect_line(report, "", "language icons: off (code.label_icon is false)")
end

return T
