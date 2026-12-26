-- The repository's tooling stays in step: CI's lint Neovim is the one scripts/selene_std.lua
-- generates selene's std with (its PIN), the tests run on it too, and it builds the site.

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

T["the Site workflow builds with the same Neovim"] = function()
  local pin = read("scripts/selene_std.lua"):match('\nlocal PIN = "([^"]+)"')
  eq(job(read(".github/workflows/site.yml"), "build"):match("\n%s+version: v(%S+)"), pin)
end

T["the Site workflow: pinned actions, no permissions but the jobs' own, no cache"] = function()
  local workflow = read(".github/workflows/site.yml")
  local actions = 0
  for uses in workflow:gmatch("uses: ([^\n]+)") do
    actions = actions + 1
    local pinned = uses:match("^[%w_/.-]+@%x+ # v%d+%.%d+%.%d+$") ~= nil and #uses:match("@(%x+)") == 40
    eq({ uses, pinned }, { uses, true })
  end
  eq(actions, 5)
  eq(workflow:find("\npermissions: {}\n", 1, true) ~= nil, true)
  -- Only the deploy job, which runs on main only, writes to Pages.
  eq(job(workflow, "build"):find(": write", 1, true), nil)
  local deploy = job(workflow, "deploy")
  eq(deploy:find("\n      pages: write", 1, true) ~= nil, true)
  local on_main = "\n    if: github.event_name != 'pull_request' && github.ref == 'refs/heads/main'\n"
  eq(deploy:find(on_main, 1, true) ~= nil, true)
  eq(workflow:find("actions/cache", 1, true), nil)
  eq(workflow:find("\n          cache: false\n", 1, true) ~= nil, true)
end

return T
