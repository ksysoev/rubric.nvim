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

---Checks that each code block of `lang` in the README's Install is one of the manual's Installation.
---@param lang string
---@param count integer how many blocks of `lang` the README's Install has
---@return string[] snippets the README's blocks
local function expect_install_snippets(lang, count)
  local install = assert(README:match("\n## Install\n(.-)\n## "))
  local snippets = all(install, "```" .. lang .. "\n(.-)```")
  eq(#snippets, count)
  local section = assert(MANUAL:match("%*rubric%-installation%*\n(.-)\n====="))
  local shown = {}
  for _, block in ipairs(all(section, ">" .. lang .. "\n(.-)<\n")) do
    -- The help file indents its code by four columns.
    local code = ("\n" .. block):gsub("\n    ", "\n"):sub(2)
    shown[code] = true
  end
  for _, snippet in ipairs(snippets) do
    eq({ snippet, shown[snippet] }, { snippet, true })
  end
  return snippets
end

T["has the install snippets of the manual"] = function()
  expect_install_snippets("lua", 2)
end

T["has the rocks.nvim command of the manual"] = function()
  eq(expect_install_snippets("vim", 1), { ":Rocks install rubric.nvim\n" })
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
