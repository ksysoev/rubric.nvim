---@brief Dispatcher for the :Rubric command and its subcommand registry.
--- plugin/rubric.lua calls `run` and `complete`. Built-in subcommands are registered at the
--- bottom of this file with closures that `require` their feature module only when they
--- run, so that lazy loading keeps working. See |:Rubric|.

local M = {}

---@class rubric.CommandOpts : vim.api.keyset.create_user_command.command_args
---@field rest string raw text after the subcommand word, with its original spacing

---@class rubric.Subcommand
---@field impl fun(args: string[], opts: rubric.CommandOpts): any, string? runs the subcommand; may return nil (or false), err
---@field complete? fun(arglead: string, args: string[]): string[] completes the argument being typed; `args` are the complete words before it
---@field desc? string one-line description

---@type table<string, rubric.Subcommand>
local registry = {}

---Register a subcommand of :Rubric. Registering an existing name replaces it.
---@param name string
---@param spec rubric.Subcommand
function M.register(name, spec)
  vim.validate("name", name, "string")
  vim.validate("spec", spec, "table")
  vim.validate("spec.impl", spec.impl, "function")
  vim.validate("spec.complete", spec.complete, "function", true)
  vim.validate("spec.desc", spec.desc, "string", true)
  if name == "" or name:find("%s") then
    error(("commands: invalid subcommand name %q"):format(name), 2)
  end
  registry[name] = spec
end

---Remove a subcommand of :Rubric. Removing an unknown name does nothing.
---@param name string
function M.unregister(name)
  registry[name] = nil
end

---Names of the registered subcommands, sorted.
---@return string[]
function M.names()
  local names = vim.tbl_keys(registry)
  table.sort(names)
  return names
end

local function usage()
  local names = M.names()
  local list = #names > 0 and table.concat(names, ", ") or "(none yet)"
  return "usage: :Rubric <subcommand> [args]. Subcommands: " .. list
end

local function dispatch(name, spec, args, opts)
  local util = require("rubric.util")
  local ok, result, err = xpcall(spec.impl, debug.traceback, args, opts)
  if not ok then
    -- The full error, with the traceback xpcall() added, goes to the log; one line to the user.
    require("rubric.log").error("subcommand %s failed: %s", name, result)
    util.notify(("%s: %s"):format(name, util.error_message(result)), vim.log.levels.ERROR)
    return
  end
  if (result == nil or result == false) and err ~= nil then
    util.notify(tostring(err), vim.log.levels.ERROR)
  end
end

---Run :Rubric with the given command options.
---@param opts vim.api.keyset.create_user_command.command_args
function M.run(opts)
  local util = require("rubric.util")
  local fargs = opts.fargs or {}
  local name = fargs[1]
  local cmd_opts = opts --[[@as rubric.CommandOpts]]

  if name == nil then
    util.notify(usage(), vim.log.levels.INFO)
    return
  end

  local spec = registry[name]
  if not spec then
    local names = M.names()
    local available = #names > 0 and table.concat(names, ", ") or "(none yet)"
    util.notify(("unknown subcommand '%s'. Available: %s"):format(name, available), vim.log.levels.ERROR)
    return
  end

  cmd_opts.rest = (opts.args or ""):match("^%s*%S+%s?(.*)$") or ""
  dispatch(name, spec, vim.list_slice(fargs, 2), cmd_opts)
end

---Strip everything up to and including the command name (range, `!`, abbreviations).
---@param line string
---@return string|nil rest text after the command name, or nil if it wasn't found
local function after_command(line)
  local pos = 1
  while true do
    -- %f[%a] rather than %f[%w], so a range ending in a digit ("5,10Rubric") still matches.
    local s, e = line:find("%f[%a]R%a*!?%s+", pos)
    if not s then
      return nil
    end
    local word = line:sub(s, e):match("^(%a+)")
    if vim.startswith("Rubric", word) then
      return line:sub(e + 1)
    end
    pos = e + 1
  end
end

---Complete :Rubric arguments.
---@param arglead string
---@param cmdline string
---@param cursorpos integer
---@return string[]
function M.complete(arglead, cmdline, cursorpos)
  local rest = after_command(cmdline:sub(1, cursorpos))
  if rest == nil then
    return {}
  end
  local words = vim.split(rest, "%s+", { trimempty = true })
  if rest == "" or rest:match("%s$") then
    words[#words + 1] = ""
  end

  if #words <= 1 then
    return vim.tbl_filter(function(name)
      return vim.startswith(name, arglead)
    end, M.names())
  end

  local spec = registry[words[1]]
  if not spec or not spec.complete then
    return {}
  end
  local ok, result = pcall(spec.complete, arglead, vim.list_slice(words, 2, #words - 1))
  if not ok or type(result) ~= "table" then
    require("rubric.log").error("completion for %s failed: %s", words[1], result)
    return {}
  end
  return result
end

-- Built-in subcommands. Each closure requires its feature module only when it runs, so
-- lazy loading keeps working.

M.register("enable", {
  desc = "Render the current buffer",
  impl = function()
    -- A missing parser is reported as a warning by attach, not as a failure.
    require("rubric.attach").enable()
    return true
  end,
})

M.register("disable", {
  desc = "Stop rendering the current buffer",
  impl = function()
    require("rubric.attach").disable()
    return true
  end,
})

M.register("toggle", {
  desc = "Toggle rendering of the current buffer",
  impl = function()
    -- A missing parser is reported as a warning by attach, not as a failure.
    require("rubric.attach").toggle()
    return true
  end,
})

M.register("checkbox", {
  desc = "Toggle the checkbox of the list items in the range (default: the cursor line)",
  impl = function(_, opts)
    local first, last = vim.fn.line("."), vim.fn.line(".")
    if opts.range > 0 then
      first, last = opts.line1, opts.line2
    end
    return require("rubric.checkbox").toggle(0, first, last)
  end,
})

M.register("table", {
  desc = "Align the table under the cursor, or every table in the range; move to its next or previous cell",
  impl = function(args, opts)
    local action = args[1]
    if #args > 1 or not vim.list_contains({ "align", "next", "prev" }, action) then
      return nil, "usage: :Rubric table align|next|prev"
    end
    if action ~= "align" then
      return require("rubric.navigate").move(action == "next" and 1 or -1)
    end
    local first, last = vim.fn.line("."), vim.fn.line(".")
    if opts.range > 0 then
      first, last = opts.line1, opts.line2
    end
    local count, err = require("rubric.align").align(0, first, last)
    if not count then
      return nil, err
    end
    return true
  end,
  complete = function(arglead, args)
    -- The actions take no argument.
    if #args > 0 then
      return {}
    end
    return vim.tbl_filter(function(action)
      return vim.startswith(action, arglead)
    end, { "align", "next", "prev" })
  end,
})

M.register("scroll", {
  desc = "Scroll the table under the cursor, or the nearest table or diagram in sight, sideways when it is wider than the window",
  impl = function(args)
    local direction, steps = args[1], args[2] or "1"
    if #args > 2 or not vim.list_contains({ "left", "right" }, direction) or not steps:find("^0*[1-9]%d*$") then
      return nil, "usage: :Rubric scroll left|right [number]"
    end
    return require("rubric.scroll").move(direction == "right" and 1 or -1, tonumber(steps) --[[@as integer]])
  end,
  complete = function(arglead, args)
    -- Nothing to offer for the number.
    if #args > 0 then
      return {}
    end
    return vim.tbl_filter(function(direction)
      return vim.startswith(direction, arglead)
    end, { "left", "right" })
  end,
})

M.register("mermaid", {
  desc = "Open the Mermaid diagram under the cursor in a window of its own",
  impl = function()
    return require("rubric.mermaid_view").open()
  end,
})

M.register("health", {
  desc = "Run :checkhealth rubric",
  impl = function()
    vim.cmd("checkhealth rubric")
    return true
  end,
})

M.register("version", {
  desc = "Show rubric's version",
  impl = function()
    require("rubric.util").notify("version " .. require("rubric.version").get())
    return true
  end,
})

return M
