-- The repository's tooling stays in step: CI's lint Neovim is the one scripts/selene_std.lua
-- generates selene's std with (its PIN), the tests run on it too, and it builds the site
-- and renders the demo clips. The Site and Release workflows keep to their security rules.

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

T["the Site workflow builds and renders with the same Neovim"] = function()
  local pin = read("scripts/selene_std.lua"):match('\nlocal PIN = "([^"]+)"')
  local workflow = read(".github/workflows/site.yml")
  eq(job(workflow, "build"):match("\n%s+version: v(%S+)"), pin)
  eq(job(workflow, "render"):match("\n%s+version: v(%S+)"), pin)
end

T["the Site workflow deploys the clips, and only when all are rendered"] = function()
  local workflow = read(".github/workflows/site.yml")
  local render = job(workflow, "render")
  eq(render:find("\n      - run: mise run demo:ci\n", 1, true) ~= nil, true)
  eq(render:find("continue-on-error", 1, true), nil)
  eq(render:find("\n          name: demo-gifs\n          path: demo/out/*.gif\n", 1, true) ~= nil, true)
  local build = job(workflow, "build")
  eq(build:find("\n    needs: render\n", 1, true) ~= nil, true)
  -- A failed render skips the build, and so the deploy, but on a pull request, which deploys nothing.
  local rendered = "!cancelled() && (github.event_name == 'pull_request' || needs.render.result == 'success')"
  eq(build:find("\n    if: ${{ " .. rendered .. " }}\n", 1, true) ~= nil, true)
  eq(build:find("\n          name: demo-gifs\n          path: .site/demo\n", 1, true) ~= nil, true)
  eq(job(workflow, "deploy"):find("\n    needs: build\n", 1, true) ~= nil, true)
end

T["the Site workflow runs on changes of the manual, the README, the plugin and the demo"] = function()
  local workflow = read(".github/workflows/site.yml")
  for _, path in ipairs({ "doc/rubric.txt", "README.md", "lua/**", "plugin/**", "queries/**", "demo/**" }) do
    -- Once for pull requests, once for pushes.
    eq({ path, select(2, workflow:gsub("\n      %- " .. vim.pesc(path) .. "\n", "\n")) }, { path, 2 })
  end
end

-- Expects every action of a workflow to be pinned by commit, with its version in a comment.
-- Returns their number.
local function expect_pinned(workflow)
  local actions = 0
  for uses in workflow:gmatch("uses: ([^\n]+)") do
    actions = actions + 1
    local pinned = uses:match("^[%w_/.-]+@%x+ # v%d+%.%d+%.%d+$") ~= nil and #uses:match("@(%x+)") == 40
    eq({ uses, pinned }, { uses, true })
  end
  return actions
end

T["the Site workflow: pinned actions, no permissions but the jobs' own, no cache"] = function()
  local workflow = read(".github/workflows/site.yml")
  eq(expect_pinned(workflow), 10)
  eq(workflow:find("\npermissions: {}\n", 1, true) ~= nil, true)
  -- Only the deploy job, which runs on main only, writes to Pages.
  eq(job(workflow, "build"):find(": write", 1, true), nil)
  eq(job(workflow, "render"):find(": write", 1, true), nil)
  local deploy = job(workflow, "deploy")
  eq(deploy:find("\n      pages: write", 1, true) ~= nil, true)
  local on_main = "\n    if: github.event_name != 'pull_request' && github.ref == 'refs/heads/main'\n"
  eq(deploy:find(on_main, 1, true) ~= nil, true)
  eq(workflow:find("actions/cache", 1, true), nil)
  for _, name in ipairs({ "render", "build" }) do
    eq({ name, job(workflow, name):find("\n          cache: false\n", 1, true) ~= nil }, { name, true })
  end
end

T["the Release workflow: pinned actions, no permissions but the jobs' own, no cache"] = function()
  local workflow = read(".github/workflows/release.yml")
  eq(expect_pinned(workflow), 5)
  eq(workflow:find("\npermissions: {}\n", 1, true) ~= nil, true)
  eq(workflow:find("\ncache-mode: none\n", 1, true) ~= nil, true)
  eq(select(2, workflow:gsub("cache%-mode:", "")), 1)
  -- Only Publish, which creates the GitHub Release, writes.
  for _, name in ipairs({ "check", "luarocks", "rock" }) do
    eq({ name, job(workflow, name):find(": write", 1, true) }, { name, nil })
  end
  eq(job(workflow, "publish"):find("\n      contents: write ", 1, true) ~= nil, true)
end

T["the Release workflow: only the job that uploads the rock reads the secret"] = function()
  local workflow = read(".github/workflows/release.yml")
  local luarocks = job(workflow, "luarocks")
  eq(select(2, workflow:gsub("secrets[.%[]", "")), 1)
  eq(select(2, workflow:gsub("\n%s+environment:", "")), 1)
  eq(luarocks:find("\n          LUX_API_KEY: ${{ secrets.LUX_API_KEY }}\n", 1, true) ~= nil, true)
  eq(luarocks:find("\n    environment: luarocks\n", 1, true) ~= nil, true)
  -- After the gate, and for a release only.
  eq(luarocks:find("\n    needs: check\n    if: needs.check.outputs.kind == 'release'\n", 1, true) ~= nil, true)
end

T["the Release workflow tests the rock it uploads"] = function()
  local workflow = read(".github/workflows/release.yml")
  -- The inputs of the action that builds the rock, but the version, which a pull request has not.
  local function inputs(name)
    local text = job(workflow, name):match("luarocks%-tag%-release@.-\n        with:\n(.*)$")
    local lines = {}
    for line in text:gmatch("(          [^\n]+)") do
      if not line:find("^%s*#") and not line:find("^%s*version:") then
        lines[#lines + 1] = line
      end
    end
    return lines
  end
  eq(inputs("rock"), inputs("luarocks"))
  eq(inputs("rock")[1], "          name: rubric.nvim")
  for _, path in ipairs({
    ".github/extra.rockspec",
    "scripts/release.sh",
    "lua/**",
    "plugin/**",
    "doc/**",
    "queries/**",
  }) do
    eq({ path, workflow:find("\n      - " .. path .. "\n", 1, true) ~= nil }, { path, true })
  end
end

T["the rock and lazy.lua ask for the same mermaid-text.lua"] = function()
  local version = dofile("lazy.lua").dependencies[1].version
  local workflow = read(".github/workflows/release.yml")
  local dependency = "\n          dependencies: |\n            mermaid-text.lua " .. version:gsub("^>=", ">= ") .. "\n"
  for _, name in ipairs({ "rock", "luarocks" }) do
    eq({ name, job(workflow, name):find(dependency, 1, true) ~= nil }, { name, true })
  end
end

T["CI: a newer push cancels a pull request's run, never one of main"] = function()
  local workflow = read(".github/workflows/ci.yml")
  local concurrency = "\nconcurrency:\n"
    .. "  group: ci-${{ github.event_name == 'pull_request' && github.ref || github.run_id }}\n"
    .. "  cancel-in-progress: ${{ github.event_name == 'pull_request' }}\n"
  eq(workflow:find(concurrency, 1, true) ~= nil, true)
end

return T
