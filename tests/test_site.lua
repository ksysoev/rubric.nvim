-- scripts/site.lua and scripts/site/: the documentation site built from doc/rubric.txt. The pure
-- modules on small help texts (each vimdoc element's HTML, the section split, tag resolution,
-- the link check, the search index, the page shell), then the script on the real manual.
local MiniTest = require("mini.test")
local eq = MiniTest.expect.equality

---@type site.Vimdoc
local vimdoc = dofile("scripts/site/vimdoc.lua")
---@type site.Tags
local tags = dofile("scripts/site/tags.lua")
---@type site.Html
local html = dofile("scripts/site/html.lua")
---@type site.Search
local search = dofile("scripts/site/search.lua")

local T = MiniTest.new_set()

local RULE = string.rep("=", 78)

---A help line with `tag` right-aligned at column 78, after `text`.
---@param text string
---@param tag string e.g. "*rubric-first*"
---@return string
local function right(text, tag)
  return text .. string.rep(" ", math.max(2, 78 - #text - #tag)) .. tag
end

---A help file: the title line, CONTENTS, then the sections, each `{ heading, tags, body }`.
---@param sections { [1]: string, [2]: string, [3]: string }[]
---@return string
local function help(sections)
  local lines = { "*t.txt*  A test manual", "", RULE, right("CONTENTS", "*t-contents*"), "" }
  for i, s in ipairs(sections) do
    lines[#lines + 1] = ("  %d. %s %s |%s|"):format(i, s[1]:sub(1, 1) .. s[1]:sub(2):lower(), "....", s[2])
  end
  for i, s in ipairs(sections) do
    vim.list_extend(lines, { "", RULE, right(("%d. %s"):format(i, s[1]:upper()), "*" .. s[2] .. "*"), "" })
    lines[#lines + 1] = s[3]
  end
  return table.concat(lines, "\n") .. "\n"
end

-- Neovim's tags for the cases: tag → help file.
local NVIM = {
  ["'runtimepath'"] = "options.txt",
  ["packages"] = "repeat.txt",
  [":help"] = "helphelp.txt",
  ["help.txt"] = "help.txt",
  ["index"] = "index.txt",
}

---Parse a help file and index its tags, Neovim's from NVIM.
---@param text string
---@return site.Doc doc
---@return site.Index index
---@return string[] errors of the index and the link check
---@param opts? site.ParseOpts given to vimdoc.parse
local function build(text, opts)
  local doc = vimdoc.parse(text, opts)
  local index, index_errors = tags.build(doc, "t.txt")
  index.nvim = NVIM
  local errors = tags.problems(doc, "t.txt")
  vim.list_extend(errors, index_errors)
  vim.list_extend(errors, tags.check(doc, index, "t.txt"))
  return doc, index, tags.sort(errors, "t.txt")
end

---The HTML of the first section's blocks, for a body; a second section `rubric-second` exists.
---@param body string
---@param opts? site.ParseOpts given to vimdoc.parse
---@return string
local function render(body, opts)
  local doc, index = build(help({ { "First", "rubric-first", body }, { "Second", "rubric-second", "Text." } }), opts)
  local page = doc.sections[1].slug
  return html.blocks(doc.sections[1].blocks, function(name)
    return tags.resolve(index, name, page)
  end)
end

T["vimdoc element"] = MiniTest.new_set({
  parametrize = {
    { "a paragraph, rows joined", "One line\nand the next.", { "<p>One line\nand the next.</p>" } },
    { "two paragraphs", "One.\n\nTwo.", { "<p>One.</p>\n<p>Two.</p>" } },
    { "HTML escaped", [[a < b & "c" > d]], { "<p>a &lt; b &amp; &quot;c&quot; &gt; d</p>" } },
    { "column heading", "Options ~\nText.", { '<h2 id="_options">Options</h2>', "<p>Text.</p>" } },
    { "indented column heading", "Top ~\n    sub ~\n        Text.", { '<h3 id="_sub" style="--in:4">sub</h3>' } },
    {
      "tags above a heading go into it",
      right("", "*rubric-opt*") .. "\nopt ~\n    Text.",
      {
        '<h2 id="_opt"><span class="tags"><a class="tag" id="rubric-opt" href="#rubric-opt">rubric-opt</a></span>opt</h2>',
      },
    },
    {
      "tag row before text",
      right("", "*rubric-a*") .. "\nText.",
      { '<div class="tags"><a class="tag" id="rubric-a" href="#rubric-a">rubric-a</a></div>', "<p>Text.</p>" },
    },
    {
      "trailing tag after a term",
      right(":Foo {x}", "*:Foo*") .. "\n    Does foo.",
      {
        '<div class="tags"><a class="tag" id="%3AFoo" href="#%3AFoo">:Foo</a></div>',
        '<p class="term">:Foo <code class="arg">{x}</code></p>',
        '<p style="--in:4">Does foo.</p>',
      },
    },
    {
      "inline tag",
      "See *rubric-inline* here.",
      { '<p>See <a class="tag" id="rubric-inline" href="#rubric-inline">rubric-inline</a> here.</p>' },
    },
    { "taglink on the page", "See |rubric-first|.", { '<p>See <a href="#rubric-first">rubric-first</a>.</p>' } },
    {
      "taglink to another page",
      "See |rubric-second|.",
      { '<p>See <a href="second.html#rubric-second">rubric-second</a>.</p>' },
    },
    {
      "taglink to Neovim's help",
      "See |packages| and |:help|.",
      {
        '<a class="nvim" href="https://neovim.io/doc/user/repeat/#packages">packages</a>',
        '<a class="nvim" href="https://neovim.io/doc/user/helphelp/#%3Ahelp">:help</a>',
      },
    },
    {
      "optionlink",
      "Set 'runtimepath' first.",
      { "<a class=\"nvim\" href=\"https://neovim.io/doc/user/options/#'runtimepath'\">'runtimepath'</a>" },
    },
    {
      "missing taglink",
      "See |nope|.",
      { '<p>See <span class="broken">|nope|</span>.</p>' },
    },
    { "codespan", "Run `:Rubric mermaid` now.", { "<p>Run <code>:Rubric mermaid</code> now.</p>" } },
    { "argument", "Give {base} here.", { '<p>Give <code class="arg">{base}</code> here.</p>' } },
    { "keycodes", "Press <CR> or CTRL-W.", { "<p>Press <kbd>&lt;CR&gt;</kbd> or <kbd>CTRL-W</kbd>.</p>" } },
    { "a key name and letters, one key", "A CTRL-click opens it.", { "<p>A <kbd>CTRL-click</kbd> opens it.</p>" } },
    {
      "url",
      "Docs: https://example.com/a?b=1&c=2 there.",
      { '<a href="https://example.com/a?b=1&amp;c=2">https://example.com/a?b=1&amp;c=2</a>' },
    },
    {
      "list",
      "- one\n- two, which\n  goes on",
      { "<ul>\n<li>one</li>\n<li>two, which\ngoes on</li>\n</ul>" },
    },
    { "numbered list", "1. one\n2. two", { "<ol>\n<li>one</li>\n<li>two</li>\n</ol>" } },
    {
      "code block, unchanged but for the common indent",
      'Example: >lua\n    if a < b and c then\n      print("&")\n    end\n<\nAfter.',
      {
        "<p>Example:</p>",
        '<pre class="code"><code class="language-lua">if a &lt; b and c then\n  print(&quot;&amp;&quot;)\nend</code></pre>',
        "<p>After.</p>",
      },
    },
    {
      "code block without a language",
      "Run: >\n    make\n<",
      { '<pre class="code"><code>make</code></pre>' },
    },
    {
      "text after the < that ends a code block, at the indent of the rows below",
      "- Do this: >lua\n    x()\n<  Then that, see\n  |rubric-first|.",
      {
        "<li>Do this:</li>",
        '<pre class="code" style="--in:2"><code class="language-lua">x()</code></pre>',
        '<p style="--in:2">Then that, see\n<a href="#rubric-first">rubric-first</a>.</p>',
      },
    },
    {
      "a sentence, then a column block",
      "Keys:\n  q        close.\n  <CR>     open.",
      { "<p>Keys:</p>", '<pre class="text" style="--in:2">q        close.\n<kbd>&lt;CR&gt;</kbd>     open.</pre>' },
    },
    {
      "the head of a table, its first row",
      "  Name     Parser ~\n  sh       bash\n  `c++`      cpp",
      {
        '<pre class="text" style="--in:2"><strong>Name     Parser</strong>\nsh       bash\n<code>c++</code>      cpp</pre>',
      },
    },
    {
      "text at the margin that ends a code block without a <",
      "Example: >lua\n    x()\nText after it.",
      { '<code class="language-lua">x()</code></pre>\n<p>Text after it.</p>' },
    },
    {
      "stacked signatures, each with a tag, all terms",
      right(":Foo next", "*:Foo-next*") .. "\n" .. right(":Foo prev", "*:Foo-prev*") .. "\n    Moves.",
      { '<p class="term">:Foo next</p>', '<p class="term">:Foo prev</p>' },
    },
    {
      "a paragraph before a signature stays one",
      "Text.\n\n" .. right(":Foo", "*:Foo*") .. "\n    Does foo.",
      { "<p>Text.</p>", '<p class="term">:Foo</p>' },
    },
    {
      "text right after the < that ends a code block",
      "This: >\n    a\n<shows as: >\n    b\n<",
      { "<p>shows as:</p>" },
    },
    {
      "tabs, as columns of 8",
      "\tq\tclose.\n\té\topen.",
      { '<pre class="text" style="--in:8">q       close.\né       open.</pre>' },
    },
    {
      "column block, preformatted with its links",
      "  q        close (|rubric-first|).\n  <CR>     open.",
      {
        '<pre class="text" style="--in:2">q        close (<a href="#rubric-first">rubric-first</a>).\n<kbd>&lt;CR&gt;</kbd>     open.</pre>',
      },
    },
  },
})

T["vimdoc element"]["renders"] = function(_, body, expected)
  local out = render(body)
  for _, fragment in ipairs(expected) do
    if not out:find(fragment, 1, true) then
      error(("missing %q in:\n%s"):format(fragment, out))
    end
  end
end

-- Neovim 0.11's vimdoc parser has no `prefix` node: the marker is read from the text instead.
T["lists, with a parser without prefix"] = MiniTest.new_set({
  parametrize = {
    { "- one\n- two, which\n  goes on", "<ul>\n<li>one</li>\n<li>two, which\ngoes on</li>\n</ul>" },
    { "1. one\n2. two", "<ol>\n<li>one</li>\n<li>two</li>\n</ol>" },
    { "• one\n• two", "<ul>\n<li>one</li>\n<li>two</li>\n</ul>" },
    { "-1 is not an item.", "<p>-1 is not an item.</p>" },
  },
})

T["lists, with a parser without prefix"]["read the marker"] = function(body, expected)
  local out = render(body, { has_prefix = false })
  if not out:find(expected, 1, true) then
    error(("missing %q in:\n%s"):format(expected, out))
  end
end

T["vimdoc element"]["the modeline left out"] = function()
  local doc, index = build(help({ { "A", "rubric-a", "Last words.\n\n vim:tw=78:ts=8:noet:ft=help:norl:" } }))
  local out = html.blocks(doc.sections[1].blocks, function(name)
    return tags.resolve(index, name, "a.html")
  end)
  eq(out, "<p>Last words.</p>")
end

T["sections"] = function()
  local doc = vimdoc.parse(help({
    { "Intro", "rubric-intro", "Hello." },
    { "Lua api", "rubric-api", "API." },
    { "Odd words", "odd-words", "x" },
  }))
  eq(doc.tagline, "A test manual")
  eq(
    vim.tbl_map(function(t)
      return t.name
    end, doc.index_tags),
    { "t.txt", "t-contents" }
  )
  eq(
    vim.tbl_map(function(s)
      return { s.number, s.title, s.slug, s.line, s.tags[1].name }
    end, doc.sections),
    {
      { 1, "Intro", "intro.html", 11, "rubric-intro" },
      { 2, "Lua api", "api.html", 16, "rubric-api" },
      { 3, "Odd words", "section-3.html", 21, "odd-words" },
    }
  )
  -- CONTENTS is not a section: no block holds its rows.
  eq(doc.sections[1].blocks[1].kind, "para")
end

T["sections: the CONTENTS label is the title"] = function()
  local text = help({ { "Lua api", "rubric-api", "API." } }):gsub("1%. Lua api", "1. Lua API")
  eq(vimdoc.parse(text).sections[1].title, "Lua API")
end

T["sections: none takes the start page's name"] = function()
  eq(vimdoc.parse(help({ { "Index", "rubric-index", "x" } })).sections[1].slug, "index-2.html")
end

T["encode"] = MiniTest.new_set({
  parametrize = {
    { "rubric-config-agent", "rubric-config-agent" },
    { ":Rubric", "%3ARubric" },
    { "'runtimepath'", "'runtimepath'" },
    { "a b/c", "a%20b%2Fc" },
    { "rubric.show()", "rubric.show()" },
    { "é", "%C3%83%C2%A9" },
  },
})

T["encode"]["as neovim.io does"] = function(tag, id)
  eq(tags.encode(tag), id)
end

T["nvim_url"] = function()
  eq(tags.nvim_url("options.txt", "'rtp'"), "https://neovim.io/doc/user/options/#'rtp'")
  eq(tags.nvim_url("help.txt", "help.txt"), "https://neovim.io/doc/user/#help.txt")
  eq(tags.nvim_url("index.txt", "index"), "https://neovim.io/doc/user/vimindex/#index")
end

T["parse_nvim"] = function()
  eq(tags.parse_nvim("!\tchange.txt\t/*!*\n'rtp'\toptions.txt\t/*'rtp'*\n\n"), {
    ["!"] = "change.txt",
    ["'rtp'"] = "options.txt",
  })
end

T["resolve across pages"] = MiniTest.new_set({
  parametrize = {
    { "rubric-a", "a.html", "#rubric-a" },
    { "rubric-a", "b.html", "a.html#rubric-a" },
    { "rubric-b", "a.html", "b.html#rubric-b" },
    { "t-contents", "a.html", "index.html#t-contents" },
    { ":Rubric-b", "a.html", "b.html#%3ARubric-b" },
    { "packages", "a.html", "https://neovim.io/doc/user/repeat/#packages" },
    { "nope", "a.html", vim.NIL },
  },
})

T["resolve across pages"]["gives the href"] = function(name, page, href)
  local doc = vimdoc.parse(help({
    { "A", "rubric-a", "Text." },
    { "B", "rubric-b", right(":Rubric b", "*:Rubric-b*") .. "\n    Text." },
  }))
  local index = tags.build(doc, "t.txt")
  index.nvim = NVIM
  eq(tags.resolve(index, name, page) or vim.NIL, href)
end

T["link check"] = MiniTest.new_set({
  parametrize = {
    { "every link has a target", "|rubric-a| |packages| 'runtimepath'", {} },
    {
      "a link with no target, with its line",
      "|rubric-a|\nthen |nope| and 'nooption'.",
      { "t.txt:12: no target for |nope|", "t.txt:12: no target for 'nooption'" },
    },
    {
      "a tag twice",
      "*rubric-x* and\n*rubric-x* again.",
      { "t.txt:12: duplicate tag *rubric-x*, also at line 11" },
    },
    {
      "a code span wrapped onto the next line",
      "Run `:Rubric\nreview` now.",
      { "t.txt:11: unclosed code span `:Rubric" },
    },
    {
      "backticks around the arguments of a wrapped code span",
      "    Call `f(`{x}`, `{y}`,\n    `{z}` [, `{o}`])`, once.",
      -- The first error only: whether the next row gives one too depends on the parser
      -- (Neovim 0.11's gives none).
      { "t.txt:11: unclosed code span `," },
      true,
    },
    {
      "errors by line, whatever found them",
      "|nope|\n*rubric-x* *rubric-x*",
      { "t.txt:11: no target for |nope|", "t.txt:12: duplicate tag *rubric-x*, also at line 12" },
    },
    {
      "a tag and a heading with one id",
      -- The tag before a space: tree-sitter-vimdoc 4.2 reads "*foo*." as no tag.
      "Options ~\nText *_options* here.",
      { 't.txt:11: duplicate anchor "_options" on a.html: heading "Options", also *_options* at line 12' },
    },
  },
})

T["link check"]["finds"] = function(_, body, expected, first)
  local _, _, errors = build(help({ { "A", "rubric-a", body } }))
  eq(first and { errors[1] } or errors, expected)
end

T["link check"]["covers CONTENTS"] = function()
  local text = help({ { "A", "rubric-a", "Text." } }):gsub("|rubric%-a|", "|rubric-aa|", 1)
  local _, _, errors = build(text)
  eq(errors, { "t.txt:6: no target for |rubric-aa|" })
end

T["search index"] = function()
  local doc = vimdoc.parse(help({
    { "A", "rubric-a", "Opts ~\n" .. right("", "*rubric-a-x*") .. "\n    Text." },
    { "B", "rubric-b", right(":Rubric b", "*:Rubric-b*") .. "\n    Text." },
  }))
  local entries = search.entries(doc)
  eq(entries, {
    { t = "t.txt", k = "tag", h = "index.html#t.txt", s = "" },
    { t = "t-contents", k = "tag", h = "index.html#t-contents", s = "" },
    { t = "1. A", k = "section", h = "a.html", s = "1. A" },
    { t = "rubric-a", k = "tag", h = "a.html#rubric-a", s = "1. A" },
    { t = "Opts", k = "heading", h = "a.html#_opts", s = "1. A" },
    { t = "rubric-a-x", k = "tag", h = "a.html#rubric-a-x", s = "1. A" },
    { t = "2. B", k = "section", h = "b.html", s = "2. B" },
    { t = "rubric-b", k = "tag", h = "b.html#rubric-b", s = "2. B" },
    { t = ":Rubric-b", k = "tag", h = "b.html#%3ARubric-b", s = "2. B" },
  })
  local script = search.script(entries)
  eq(script:sub(1, 30), "window.RUBRIC_SEARCH_INDEX = [")
  eq(script:sub(-2), ";\n")
  eq(vim.json.decode(script:match("= (.*);\n$")), entries)
  eq(search.json({ entries[1] }), '[\n{"t":"t.txt","k":"tag","h":"index.html#t.txt","s":""}\n]')
end

-- The search box's ranking (search.js; search.find is the same in Lua).
local ENTRIES = {
  { t = "rubric-review", k = "tag", h = "a", s = "" },
  { t = ":Rubric-review", k = "tag", h = "b", s = "" },
  { t = "Sending a review", k = "heading", h = "c", s = "" },
  { t = "review", k = "heading", h = "d", s = "" },
  { t = "16. Review", k = "section", h = "e", s = "" },
  { t = "prereview", k = "tag", h = "f", s = "" },
  { t = "'runtimepath'", k = "tag", h = "g", s = "" },
  { t = "<Plug>(rubric-send)", k = "tag", h = "h", s = "" },
}

T["search ranking"] = MiniTest.new_set({
  parametrize = {
    { "the case typed first", "Rubric rev", { "b", "a" } },
    { "else the manual's order", "rubric rev", { "a", "b" } },
    { "leading punctuation ignored, - as a space", ":rubric review", { "a", "b" } },
    { "a quote ignored", "'runtime", { "g" } },
    { "a < ignored", "<plug>", { "h" } },
    {
      "a prefix, a word's start, elsewhere; then the case typed, the kind",
      "review",
      { "d", "a", "b", "c", "e", "f" },
    },
    { "no match", "nothing", {} },
    { "an empty query", " - ", {} },
  },
})

T["search ranking"]["finds"] = function(_, query, hrefs)
  eq(
    vim.tbl_map(function(e)
      return e.h
    end, search.find(ENTRIES, query)),
    hrefs
  )
end

---@param page string
---@param pattern string
---@return string[]
local function all(page, pattern)
  local found = {}
  for m in page:gmatch(pattern) do
    found[#found + 1] = m
  end
  return found
end

T["page shell"] = function()
  local doc, index = build(help({ { "A", "rubric-a", "a" }, { "B", "rubric-b", "b" }, { "C", "rubric-c", "c" } }))
  local function resolve(name, page)
    return tags.resolve(index, name, page)
  end
  local first, middle, last =
    html.section(doc, 1, resolve), html.section(doc, 2, resolve), html.section(doc, 3, resolve)
  -- The sidebar lists every section and marks the current one.
  eq(all(middle, '<li><a href="([%w.]+)"'), { "a.html", "b.html", "c.html" })
  eq(all(middle, 'href="([%w.]+)" aria%-current="page"'), { "b.html" })
  -- Previous and next; the first goes back to the index, the last has no next.
  eq(all(first, '<a rel="(%w+)" href="([%w.]+)"'), { "prev", "next" })
  eq(all(first, '<a rel="%w+" href="([%w.]+)"'), { "index.html", "b.html" })
  eq(all(middle, '<a rel="%w+" href="([%w.]+)"'), { "a.html", "c.html" })
  eq(all(last, '<a rel="%w+" href="([%w.]+)"'), { "b.html" })
  -- The heading, its tag an anchor; the search box hidden until search.js shows it.
  MiniTest.expect.equality(middle:find('<h1><span class="num">2.</span> B <span class="tags">', 1, true) ~= nil, true)
  MiniTest.expect.equality(middle:find('id="rubric-b" href="#rubric-b"', 1, true) ~= nil, true)
  MiniTest.expect.equality(middle:find('<div class="search" role="search" hidden>', 1, true) ~= nil, true)
  -- Every link is relative.
  for _, page in ipairs({ first, middle, last }) do
    eq(all(page, '(href="/)'), {})
    eq(all(page, '(src="/)'), {})
  end
end

---A new temporary directory of the test runner.
---@return string
local function tmp_dir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

---@param path string
---@return string
local function read(path)
  local f = assert(io.open(path, "rb"))
  local text = f:read("*a")
  f:close()
  return text
end

---@param path string
---@param text string
local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

---Whether `text` has `fragment`, in a form that shows the fragment when a case fails.
---@param text string
---@param fragment string
local function has(text, fragment)
  eq({ fragment, text:find(fragment, 1, true) ~= nil }, { fragment, true })
end

---Run scripts/site.lua into `out` (default a new directory), on `help_file` when given.
---@param help_file? string
---@param out? string
---@return vim.SystemCompleted result
---@return string out the output directory
local function run_script(help_file, out)
  out = out or tmp_dir() .. "/site"
  local result = vim
    .system({ vim.v.progpath, "--clean", "-l", "scripts/site.lua", out, help_file }, { text = true })
    :wait(60000)
  return result, out
end

T["index page"] = function()
  local doc = vimdoc.parse(help({ { "A", "rubric-a", "a" }, { "Lua & more", "rubric-b", "b" } }))
  local page = html.index(doc)
  has(page, "<title>rubric.nvim: A test manual</title>")
  has(page, '<h1>rubric.nvim</h1>\n<p class="tagline">A test manual</p>')
  has(page, '<a href="https://github.com/ksysoev/rubric.nvim">rubric.nvim on GitHub</a>')
  has(page, '<li value="1"><a href="a.html">A</a></li>\n<li value="2"><a href="b.html">Lua &amp; more</a></li>')
  -- The anchors of the tags before the first section.
  eq(all(page, '<span id="([%w.-]+)"></span>'), { "t.txt", "t-contents" })
  -- No sidebar: the page is the list of the sections.
  eq(page:find('class="toc"', 1, true), nil)
end

T["the script on the real manual"] = MiniTest.new_set()

local MANUAL = "doc/rubric.txt"

-- The site of the real manual, built once for the cases below.
local built ---@type string|nil

---@return string
local function site()
  if not built then
    local result, out = run_script()
    eq({ result.code, result.stderr }, { 0, "" })
    built = out
  end
  return built
end

T["the script on the real manual"]["writes a page per section, the index and the assets"] = function()
  local lines = vim.fn.readfile(MANUAL)
  local numbered = 0
  for _, line in ipairs(lines) do
    if line:match("^%d+%. %u[%u ]+") then
      numbered = numbered + 1
    end
  end
  eq(numbered > 10, true)
  eq(#vim.fn.glob(site() .. "/*.html", false, true), numbered + 1)
  for _, file in ipairs({ "index.html", "style.css", "search.js", "search-index.js" }) do
    eq({ file, vim.fn.filereadable(site() .. "/" .. file) }, { file, 1 })
  end
end

---HTML as the text a reader sees.
---@param s string
---@return string
local function plain(s)
  -- The tags of a heading come before its text, in a <span>.
  s = s:gsub("</span>", "\n"):gsub("<[^>]*>", "")
  return (s:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&amp;", "&"))
end

T["the script on the real manual"]["every word of a section is on its page"] = function()
  local doc = vimdoc.parse(read(MANUAL))
  local lines = vim.fn.readfile(MANUAL)
  for n, section in ipairs(doc.sections) do
    local page = plain(read(site() .. "/" .. section.slug))
    local seen = {}
    for word in page:gmatch("[%w_]+") do
      seen[word] = true
    end
    local next_section = doc.sections[n + 1]
    -- The rows after the heading, to the rule of the next one (or the modeline).
    for i = section.line + 1, next_section and next_section.line - 1 or #lines - 1 do
      for word in lines[i]:gsub(">%l*$", ""):gmatch("[%w_]+") do
        if not seen[word] then
          error(("%s:%d: %q is not on %s"):format(MANUAL, i, word, section.slug))
        end
      end
    end
  end
end

T["the script on the real manual"]["code blocks and diagrams keep their rows"] = function()
  local lines = vim.fn.readfile(MANUAL)
  local pages = {}
  for _, file in ipairs(vim.fn.glob(site() .. "/*.html", false, true)) do
    pages[#pages + 1] = plain(read(file))
  end
  local all_pages = table.concat(pages, "\n")
  local blocks = 0
  local block, indent ---@type string[]|nil, integer
  for _, line in ipairs(lines) do
    if block and line:find("^%S") then
      while block[#block] == "" do
        block[#block] = nil
      end
      for i, row in ipairs(block) do
        block[i] = row:sub(indent + 1)
      end
      has(all_pages, table.concat(block, "\n"))
      blocks = blocks + 1
      block = nil
    elseif block then
      block[#block + 1] = line
      if line ~= "" then
        indent = math.min(indent, #line:match("^ *"))
      end
    end
    if not block and (line:find(" >%l*$") or line:find("^>%l*$")) then
      block, indent = {}, math.huge
    end
  end
  eq(blocks > 20, true)
end

T["the script on the real manual"]["the columns of a table start under its head's"] = function()
  local tables = 0
  for _, file in ipairs(vim.fn.glob(site() .. "/*.html", false, true)) do
    for block in read(file):gmatch('<pre class="text"[^>]*>(<strong>.-)</pre>') do
      tables = tables + 1
      -- Spaces at the start of a code span are its text, not the gap before it.
      block = block:gsub("<code>( +)", function(spaces)
        return "<code>" .. ("·"):rep(#spaces)
      end)
      local rows = vim.split(plain(block), "\n")
      -- Where each column but the first starts: after two or more spaces.
      for at in rows[1]:gmatch("  ()%S") do
        for i = 2, #rows do
          local before = vim.fn.strcharpart(rows[i], at - 3, 2)
          local first = vim.fn.strcharpart(rows[i], at - 1, 1)
          eq({ rows[i], before, first:find("%S") ~= nil }, { rows[i], "  ", true })
        end
      end
    end
  end
  eq(tables, 7)
end

T["the script on the real manual"]["links go to other pages and to neovim.io"] = function()
  has(read(site() .. "/getting-started.html"), 'href="config.html#')
  has(read(site() .. "/rendering.html"), "href=\"https://neovim.io/doc/user/options/#'filetype'\"")
  has(read(site() .. "/mermaid.html"), 'id="rubric-mermaid" href="#rubric-mermaid"')
  -- Every local link has its page and anchor.
  local pages = {}
  for _, file in ipairs(vim.fn.glob(site() .. "/*.html", false, true)) do
    pages[vim.fs.basename(file)] = read(file)
  end
  for name, page in pairs(pages) do
    for _, href in ipairs(all(page, '<a [^>]*href="([^"]+)"')) do
      if not href:find("^https?://") then
        local file, id = href:match("^([^#]*)#?(.*)$")
        local target = pages[file ~= "" and file or name]
        eq({ href, target ~= nil }, { href, true })
        eq({ href, id == "" or target:find('id="' .. id .. '"', 1, true) ~= nil }, { href, true })
      end
    end
  end
end

T["the script on the real manual"]["the search finds a command and an option's tag"] = function()
  local index_js = read(site() .. "/search-index.js")
  local entries = vim.json.decode(index_js:match("= (.*);\n$"))
  local function first(query)
    local e = search.find(entries, query)[1]
    return e and { e.t, e.h }
  end
  eq(first(":Rubric mer"), { ":Rubric-mermaid", "commands.html#%3ARubric-mermaid" })
  eq(first("Rubric mermaid"), { ":Rubric-mermaid", "commands.html#%3ARubric-mermaid" })
  eq(first("config-tab"), { "rubric-config-tables", "config.html#rubric-config-tables" })
end

T["the script removes the pages an earlier build had, and nothing else"] = function()
  local dir = tmp_dir()
  write(dir .. "/t.txt", help({ { "A", "rubric-a", "Text." } }))
  local out = dir .. "/site"
  write(out .. "/old.html", "<p>a section since renamed</p>")
  write(out .. "/a.html", "<p>stale</p>")
  write(out .. "/notes.txt", "kept")
  local result = run_script(dir .. "/t.txt", out)
  eq({ result.code, result.stderr }, { 0, "" })
  eq(vim.fn.filereadable(out .. "/old.html"), 0)
  eq(read(out .. "/notes.txt"), "kept")
  eq(read(out .. "/a.html"):find("stale", 1, true), nil)
  eq(vim.fn.filereadable(out .. "/index.html"), 1)
end

T["the script fails on a bad help file, naming the lines, writing nothing"] = function()
  local dir = tmp_dir()
  local file = dir .. "/bad.txt"
  write(file, help({ { "A", "rubric-a", "See |nope|.\n*rubric-a* again.\nRun `:Rubric\nenable` now." } }))
  local result, out = run_script(file)
  eq(result.code, 1)
  eq(vim.split(vim.trim(result.stderr), "\n"), {
    file .. ":11: no target for |nope|",
    file .. ":12: duplicate tag *rubric-a*, also at line 9",
    file .. ":13: unclosed code span `:Rubric",
    "site: 3 error(s), nothing written",
  })
  eq(vim.fn.isdirectory(out), 0)
end

return T
