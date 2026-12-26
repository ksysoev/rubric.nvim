-- README.md against what it points at: the manual's install snippets, the pages and anchors of the
-- built site, the help tags and the demo clips.

local MiniTest = require("mini.test")

local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

local SITE = "https://ksysoev.github.io/rubric.nvim/"

---@param path string
---@return string
local function read(path)
  return table.concat(vim.fn.readfile(path), "\n") .. "\n"
end

local README = read("README.md")
local MANUAL = read("doc/rubric.txt")

---The matches of a pattern with one capture, in order.
---@param text string
---@param pattern string
---@return string[]
local function all(text, pattern)
  local found = {}
  for match in text:gmatch(pattern) do
    found[#found + 1] = match
  end
  return found
end

T["has the install snippets of the manual"] = function()
  local install = assert(README:match("\n## Install\n(.-)\n## "))
  local snippets = all(install, "```lua\n(.-)```")
  eq(#snippets, 2)
  local section = assert(MANUAL:match("%*rubric%-installation%*\n(.-)\n====="))
  local shown = {}
  for _, block in ipairs(all(section, ">lua\n(.-)<\n")) do
    -- The help file indents its code by four columns.
    local code = ("\n" .. block):gsub("\n    ", "\n"):sub(2)
    shown[code] = true
  end
  for _, snippet in ipairs(snippets) do
    eq({ snippet, shown[snippet] }, { snippet, true })
  end
end

T["links to pages and anchors the site has"] = function()
  local out = vim.fn.tempname()
  local result = vim.system({ vim.v.progpath, "--clean", "-l", "scripts/site.lua", out }, { text = true }):wait()
  eq({ result.code, result.stderr }, { 0, "" })
  local links = all(README, "%(" .. vim.pesc(SITE) .. "([^)]+)%)")
  eq(#links > 0, true)
  for _, link in ipairs(links) do
    local page, id = link:match("^([^#]+)#?(.*)$")
    local file = out .. "/" .. page
    eq({ link, vim.fn.filereadable(file) }, { link, 1 })
    eq({ link, id == "" or read(file):find('id="' .. id .. '"', 1, true) ~= nil }, { link, true })
  end
end

T["names help tags the manual has"] = function()
  local names = all(README, "`:help ([^`]+)`")
  eq(#names > 0, true)
  for _, name in ipairs(names) do
    eq({ name, MANUAL:find("*" .. name .. "*", 1, true) ~= nil }, { name, true })
  end
end

T["shows every demo clip, described and sized"] = function()
  local clips = {}
  for _, img in ipairs(all(README, "<img ([^>]+)>")) do
    local clip = assert(img:match('src="' .. vim.pesc(SITE) .. 'demo/([%w_-]+)%.gif"'), img)
    clips[#clips + 1] = clip
    eq({ clip, img:match('width="(%d+)"'), img:match('height="(%d+)"') }, { clip, "1280", "720" })
    eq({ clip, img:match('alt="[^"]+"') ~= nil }, { clip, true })
  end
  local tapes = vim.tbl_map(function(tape)
    return vim.fn.fnamemodify(tape, ":t:r")
  end, vim.fn.glob("demo/*.tape", false, true))
  table.sort(clips)
  table.sort(tapes)
  eq(clips, tapes)
end

T["closes every part left out of the landing page"] = function()
  local open = false
  for _, marker in ipairs(all(README, "<!%-%- landing: (%w+) %-%->")) do
    eq({ marker, open }, { open and "end" or "skip", open })
    open = not open
  end
  eq(open, false)
end

return T
