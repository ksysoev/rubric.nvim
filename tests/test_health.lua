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

-- The report lists every type of the package, on lines that fit an 80-column window.
local function expect_types(report)
  local names = child.lua([[
    return vim.tbl_map(function(kind) return kind.name end, require("mermaid_text").TYPES)
  ]])
  table.sort(names)
  local list = report:match(("%d diagram types:(.-)\n[^%%s]"):format(#names))
  MiniTest.expect.equality(vim.split(vim.trim(list), ",%s+"), names)
  for line in vim.gsplit(list, "\n", { plain = true }) do
    MiniTest.expect.equality(#line < 80, true)
  end
end

T["reports Mermaid rendering and the diagram types it supports"] = function()
  local report = checkhealth()
  -- The heading of the section of the check registered as "mermaid".
  expect_line(report, "mermaid ~", "")
  expect_line(report, "OK", "Mermaid diagrams are rendered as text")
  expect_line(report, "OK", "mermaid-text.lua found")
  expect_types(report)
end

T["reports that Mermaid rendering is off"] = function()
  child.lua([[require("rubric").setup({ mermaid = { enabled = false } })]])
  local report = checkhealth()
  expect_line(report, "Mermaid diagrams are not rendered", "`mermaid.enabled` is false")
  expect_types(report)
end

-- Take the package that draws Mermaid diagrams off the runtimepath.
local function without_package()
  child.lua([[vim.opt.runtimepath:remove(vim.fn.getcwd() .. "/.tests/mermaid-text.lua")]])
end

T["reports a missing mermaid-text.lua, with how to install it"] = function()
  without_package()
  local report = checkhealth()
  expect_line(report, "ERROR", "mermaid-text.lua is not installed")
  expect_line(report, "lazy.nvim", "restart Neovim")
  expect_line(report, "rocks.nvim", ":Rocks install mermaid-text.lua")
  expect_line(report, "vim.pack", "https://github.com/ksysoev/mermaid-text.lua")
  expect_line(report, "See :help", "rubric-installation")
  -- Nothing is drawn: no types are listed. The other checks go on.
  MiniTest.expect.equality(report:find("diagram types:", 1, true), nil)
  expect_line(report, "OK", "tree-sitter parser markdown found")
end

T["reports a mermaid-text.lua that cannot be loaded with its own error"] = function()
  without_package()
  child.lua([[package.preload["mermaid_text"] = function() error("half an update", 0) end]])
  local report = checkhealth()
  expect_line(report, "ERROR", "cannot load mermaid-text.lua: half an update")
  MiniTest.expect.equality(report:find("not installed", 1, true), nil)
end

T["lists no diagram types of a mermaid-text.lua that does not tell them"] = function()
  child.lua([[package.loaded["mermaid_text"] = { render = function() end }]])
  local report = checkhealth()
  expect_line(report, "OK", "mermaid-text.lua found")
  MiniTest.expect.equality(report:find("diagram types:", 1, true), nil)
  MiniTest.expect.equality(report:find("check failed", 1, true), nil)
end

T["reports that the regex syntax fallback for code blocks is available"] = function()
  expect_line(checkhealth(), "OK", "regex syntax fallback for code blocks is available")
end

T["reports a regex syntax fallback that is turned off"] = function()
  child.lua([[require("rubric").setup({ code = { syntax_fallback = false } })]])
  -- An info line has no status word on every Neovim version.
  expect_line(checkhealth(), "", "regex syntax fallback for code blocks is turned off (code.syntax_fallback)")
end

T["warns that the regex syntax fallback needs syntax highlighting"] = function()
  child.cmd("syntax off")
  local report = checkhealth()
  expect_line(report, "WARNING", "regex syntax fallback for code blocks is not available")
  expect_line(report, "", ":syntax on")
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
-- load as a plugin that is not installed does (whatever is installed on this machine). mini.icons
-- is set up (the `MiniIcons` global, which its `setup()` defines) unless `mini_set_up` is false.
local function icon_plugins(installed, mini_set_up)
  child.lua(
    [[
      local installed, mini_set_up = ...
      _G.MiniIcons = vim.tbl_contains(installed, "mini.icons") and mini_set_up ~= false and {} or nil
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
    { installed, mini_set_up }
  )
end

local NO_ICON_PLUGIN = "language icons: none (mini.icons is not set up, nvim-web-devicons is not installed),"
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

T["reports nvim-web-devicons when mini.icons is not set up"] = function()
  icon_plugins({ "mini.icons", "nvim-web-devicons" }, false)
  child.lua([[require("rubric").setup({ preset = "nerd" })]])
  expect_line(checkhealth(), "OK", "language icons: from nvim-web-devicons")
end

T["reports mini.icons once it is set up after nvim-web-devicons was found"] = function()
  icon_plugins({ "mini.icons", "nvim-web-devicons" }, false)
  child.lua([[require("rubric").setup({ preset = "nerd" })]])
  expect_line(checkhealth(), "OK", "language icons: from nvim-web-devicons")
  -- As its setup() does: the module is loaded and the global defined.
  child.lua([[
    require("mini.icons")
    _G.MiniIcons = {}
  ]])
  expect_line(checkhealth(), "OK", "language icons: from mini.icons")
end

T["reports no icon plugin when mini.icons is not set up and it is the only one"] = function()
  icon_plugins({ "mini.icons" }, false)
  child.lua([[require("rubric").setup({ preset = "nerd" })]])
  expect_line(checkhealth(), "", NO_ICON_PLUGIN)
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
