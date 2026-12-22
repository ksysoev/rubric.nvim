-- The repository's tooling stays in step: CI's lint Neovim is the one scripts/selene_std.lua
-- generates selene's std with (its PIN), and the tests run on it too.

local MiniTest = require("mini.test")

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

local function read(path)
  local file = assert(io.open(path, "r"))
  local text = file:read("*a")
  file:close()
  return text
end

-- The text of a job in a workflow: from its `  <name>:` line to the next job.
local function job(workflow, name)
  local start = workflow:find("\n  " .. name .. ":\n", 1, true)
  assert(start, "no job " .. name)
  local next_job = workflow:find("\n  %S", start + 1)
  return workflow:sub(start, next_job)
end

T["CI's lint Neovim is the selene std PIN"] = function()
  local pin = read("scripts/selene_std.lua"):match('\nlocal PIN = "([^"]+)"')
  local workflow = read(".github/workflows/ci.yml")
  eq(job(workflow, "lint"):match("\n%s+version: v(%S+)"), pin)
  -- The default Neovim list of the test matrix: the one after `||`.
  local default_nvim = job(workflow, "test"):match("\n%s+nvim:.-%|%| '(%[[^]]*%])'")
  eq(vim.json.decode(default_nvim), { "v0.11.7", "v" .. pin })
end

return T
