---@brief :checkhealth rubric, with a registry of checks.
--- Built-in checks are registered at the bottom of this file. Feature checks are added there
--- too, with closures that `require` their module only when the check runs, so lazy loading
--- keeps working. Health checks may run short synchronous subprocesses with a timeout. See
--- |rubric-health|.

local M = {}

---@class rubric.HealthCheck
---@field name string
---@field fn fun()

---@type rubric.HealthCheck[]
local checks = {}

---Register a health check. Checks run in registration order, each in its own section.
---Registering an existing name replaces that check in place.
---@param name string section title shown by :checkhealth
---@param fn fun() reports with vim.health.ok/info/warn/error
function M.register(name, fn)
  vim.validate("name", name, "string")
  vim.validate("fn", fn, "function")
  for _, check in ipairs(checks) do
    if check.name == name then
      check.fn = fn
      return
    end
  end
  checks[#checks + 1] = { name = name, fn = fn }
end

---Entry point for :checkhealth rubric. A check that throws is reported as an error without
---hiding the others.
function M.check()
  for _, check in ipairs(checks) do
    vim.health.start(check.name)
    local ok, err = pcall(check.fn)
    if not ok then
      vim.health.error("check failed: " .. tostring(err))
    end
  end
end

---Report whether code blocks without a parser can be colored (lua/rubric/syntax.lua).
local function check_syntax_fallback()
  if not require("rubric.config").get().code.syntax_fallback then
    vim.health.info("regex syntax fallback for code blocks is turned off (code.syntax_fallback)")
  elseif require("rubric.syntax").available() then
    vim.health.ok("regex syntax fallback for code blocks is available")
  else
    vim.health.warn(
      "regex syntax fallback for code blocks is not available: syntax highlighting is off",
      { "Run `:syntax on`: code blocks whose language has no tree-sitter parser are then colored." }
    )
  end
end

local function check_core()
  local version = tostring(vim.version())
  if vim.fn.has("nvim-0.11") == 1 then
    vim.health.ok("Neovim " .. version)
  else
    vim.health.error("Neovim " .. version .. " is too old: rubric requires Neovim >= 0.11")
  end

  -- The parsers rubric reads Markdown with; Neovim ships both.
  for _, lang in ipairs({ "markdown", "markdown_inline" }) do
    -- 0.11 returns nil and a message for a missing parser; some versions throw instead.
    local ok, added = pcall(vim.treesitter.language.add, lang)
    if ok and added then
      vim.health.ok(("tree-sitter parser %s found"):format(lang))
    else
      vim.health.error(("tree-sitter parser %s not found"):format(lang))
    end
  end

  local config = require("rubric.config")
  local opts = config.user_opts()
  if opts == nil then
    vim.health.ok("setup() not called, using the default config")
  else
    local ok, err, unknown = config.validate(opts)
    if ok then
      vim.health.ok("config is valid")
    else
      vim.health.error("invalid config: " .. err)
    end
    if #unknown > 0 then
      vim.health.warn("unknown option(s): " .. table.concat(unknown, ", "))
    end
  end

  check_syntax_fallback()

  local cfg = config.get()
  vim.health.info("preset: " .. cfg.preset)
  if not cfg.code.label_icon then
    vim.health.info("language icons: off (code.label_icon is false)")
  else
    local provider = require("rubric.icons").provider()
    if provider then
      vim.health.ok("language icons: from " .. provider)
    else
      vim.health.info(
        "language icons: none (mini.icons is not set up, nvim-web-devicons is not installed),"
          .. " code block labels show the language name only"
      )
    end
  end

  vim.health.info("log file: " .. require("rubric.log").path())
  vim.health.info("version: " .. require("rubric.version").get())
end

-- Built-in checks. Add feature checks here with a lazy require, e.g.:
--   M.register("mermaid", function() require("rubric.mermaid").health() end)
M.register("rubric", check_core)

return M
