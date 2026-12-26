-- scripts/site.lua and scripts/site/: the documentation site built from doc/rubric.txt and
-- README.md. The pure modules on small help texts (each vimdoc element's HTML, the section split, tag resolution,
-- the link check, the search index, the page shell) and small READMEs (each element's HTML, each
-- error, the landing page), then the script on the real manual and README.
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
---@type site.ReadmeParser
local readme_parser = dofile("scripts/site/readme.lua")
---@type site.Landing
local landing = dofile("scripts/site/landing.lua")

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

-- A section body with the tags the landing page and its README link to.
local LANDING_BODY = table.concat({
  right("Start", "*rubric-getting-started*"),
  right("Links", "*rubric-review* *rubric-tools* *:Rubric-x*"),
}, "\n")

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

---Run scripts/site.lua into `out` (default a new directory), on `help_file` and `readme` when given.
---@param help_file? string
---@param out? string
---@param readme? string
---@return vim.SystemCompleted result
---@return string out the output directory
local function run_script(help_file, out, readme)
  out = out or tmp_dir() .. "/site"
  local cmd = { vim.v.progpath, "--clean", "-l", "scripts/site.lua", out, help_file or "doc/rubric.txt", readme }
  return vim.system(cmd, { text = true }):wait(60000), out
end

-- The README's start for the cases: title, tagline, hero, caption and intro (lines 1 to 9), then a
-- section `## S` at line 11 whose body starts at line 13.
local README_HEAD = table.concat({
  "# rubric.nvim",
  "",
  "**The *tagline*.**",
  "",
  '<img width="1280" height="720" alt="The hero" src="https://ksysoev.github.io/rubric.nvim/demo/hero.gif" />',
  "",
  "<sub>The caption.</sub>",
  "",
  "The intro.",
}, "\n")

---Parse a README of README_HEAD and a section `## S` with `body`.
---@param body string
---@param opts? site.ReadmeOpts
---@return site.Readme|nil
---@return string[]|nil errors
local function readme_of(body, opts)
  return readme_parser.parse(README_HEAD .. "\n\n## S\n\n" .. body .. "\n", opts)
end

T["README element"] = MiniTest.new_set({
  parametrize = {
    { "a paragraph, rows joined", "One line\nand the next.", "<p>One line\nand the next.</p>" },
    { "two paragraphs", "One.\n\nTwo.", "<p>One.</p>\n<p>Two.</p>" },
    { "HTML escaped", [[a < b & "c" > d]], "<p>a &lt; b &amp; &quot;c&quot; &gt; d</p>" },
    { "emphasis", "*a* _b_ **c** __d__", "<p><em>a</em> <em>b</em> <strong>c</strong> <strong>d</strong></p>" },
    { "nested emphasis", "**a *b* c**", "<p><strong>a <em>b</em> c</strong></p>" },
    { "inline code, escaped", "`a <b> & c`", "<p><code>a &lt;b&gt; &amp; c</code></p>" },
    { "inline code with a backtick", "`` a`b ``", "<p><code>a`b</code></p>" },
    { "inline code wrapped", "`a\nb`", "<p><code>a b</code></p>" },
    { "a link", "[a `b`](https://x.org/a?b=1&c)", '<p><a href="https://x.org/a?b=1&amp;c">a <code>b</code></a></p>' },
    { "an autolink", "<https://x.org/>", '<p><a href="https://x.org/">https://x.org/</a></p>' },
    { "a backslash escape", [[\*a\* \<b\>]], "<p>*a* &lt;b&gt;</p>" },
    { "an entity", "a &amp; b &#8212; c", "<p>a &amp; b &#8212; c</p>" },
    { "brackets with no link", "a [b] c", "<p>a [b] c</p>" },
    { "markup in brackets", "[a `b` **c**]", "<p>[a <code>b</code> <strong>c</strong>]</p>" },
    { "a URL with an entity", "[a](https://x.org/?a=1&amp;b=2)", '<p><a href="https://x.org/?a=1&amp;b=2">a</a></p>' },
    { "a URL with an escape", [[[a](https://x.org/b\_c)]], '<p><a href="https://x.org/b_c">a</a></p>' },
    { "a URL as a link's text", "[https://x.org](https://x.org)", '<p><a href="https://x.org">https://x.org</a></p>' },
    { "a hard line break of two spaces", "a  \nb", "<p>a<br>\nb</p>" },
    { "an ordered list with )", "1) a\n2) b", "<ol>\n<li>a</li>\n<li>b</li>\n</ol>" },
    { "a code block fenced with ~~~", "~~~\na\n~~~", '<pre class="code"><code>a</code></pre>' },
    { "a hard line break", "a\\\nb", "<p>a<br>\nb</p>" },
    { "<sub>", "<sub>a</sub>", "<p><sub>a</sub></p>" },
    { "a strikethrough", "a ~~b~~ c", "<p>a <del>b</del> c</p>" },
    { "two dollar signs, as written", "$5 and $6", "<p>$5 and $6</p>" },
    {
      "markdown between two dollar signs",
      "$5 and [a `b`](https://x.org/) $6",
      '<p>$5 and <a href="https://x.org/">a <code>b</code></a> $6</p>',
    },
    { "a link in angle brackets", "[a](<https://x.org/b c>)", '<p><a href="https://x.org/b c">a</a></p>' },
    {
      "a fenced code block in a list item",
      "1. a\n\n   ```lua\n   local x\n     y()\n   ```\n2. b",
      '<ol>\n<li>a\n<pre class="code"><code class="language-lua">local x\n  y()</code></pre></li>\n<li>b</li>\n</ol>',
    },
    { "a bullet list", "- a\n- b", "<ul>\n<li>a</li>\n<li>b</li>\n</ul>" },
    { "a list item wrapped", "- a\n  b\n- c", "<ul>\n<li>a\nb</li>\n<li>c</li>\n</ul>" },
    { "an ordered list", "1. a\n2. b", "<ol>\n<li>a</li>\n<li>b</li>\n</ol>" },
    { "an ordered list from 3", "3. a\n4. b", '<ol start="3">\n<li>a</li>\n<li>b</li>\n</ol>' },
    { "a nested list", "- a\n  - b", "<ul>\n<li>a\n<ul>\n<li>b</li>\n</ul></li>\n</ul>" },
    {
      "a list item of two paragraphs",
      "- a\n\n  b\n- c",
      "<ul>\n<li><p>a</p>\n<p>b</p></li>\n<li>c</li>\n</ul>",
    },
    {
      "a fenced code block, escaped",
      '```lua\nlocal a = "<x>"\n  b()\n```',
      '<pre class="code"><code class="language-lua">local a = &quot;&lt;x&gt;&quot;\n  b()</code></pre>',
    },
    { "a fenced code block without a language", "```\na\n```", '<pre class="code"><code>a</code></pre>' },
    {
      "the README's own parts left out",
      "a\n\n<!-- landing: skip -->\n\n> A note.\n\n<b>x</b>\n\n<!-- landing: end -->\n\nb",
      "<p>a</p>\n<p>b</p>",
    },
    { "a comment left out", "a\n\n<!-- a note for the README's editors -->\n\nb", "<p>a</p>\n<p>b</p>" },
  },
})

T["README element"]["renders"] = function(_, body, expected)
  local readme, errors = readme_of(body)
  eq(errors, nil)
  eq(assert(readme).sections[1].html, expected)
end

T["README: the model"] = function()
  local text = README_HEAD
    .. "\n\n<!-- landing: skip -->\n\n[![CI](https://x.org/ci.svg)](https://x.org/ci)\n\n<!-- landing: end -->"
    .. "\n\nMore intro.\n\n## Features\n\n### Walk the `tour`\n\nWalk it."
    .. '\n\n<details><summary>Watch the demo</summary>\n\n<img width="640" height="360" alt="A &amp; clip" src="https://x.org/a.gif" />'
    .. "\n\n</details>\n\n### And more\n\n- a\n- b\n\n## Quick start\n\n1. a\n\n<!-- landing: skip -->\n\n## Documentation\n\nb\n"
  local readme, errors = readme_parser.parse(text)
  eq(errors, nil)
  ---@cast readme site.Readme
  eq(readme.title, "rubric.nvim")
  eq(readme.tagline, "The <em>tagline</em>.")
  eq(readme.caption, "The caption.")
  eq(readme.intro, { "<p>The intro.</p>", "<p>More intro.</p>" })
  eq(readme.hero, {
    src = "https://ksysoev.github.io/rubric.nvim/demo/hero.gif",
    alt = "The hero",
    width = 1280,
    height = 720,
    line = 5,
  })
  local sections = vim.tbl_map(function(s)
    return { s.level, s.title, s.id, s.line, s.list, s.clip and s.clip.src or false }
  end, readme.sections)
  eq(sections, {
    { 2, "Features", "features", 19, false, false },
    { 3, "Walk the <code>tour</code>", "walk-the-tour", 21, false, "https://x.org/a.gif" },
    { 3, "And more", "and-more", 31, true, false },
    { 2, "Quick start", "quick-start", 36, true, false },
  })
  eq(readme.sections[2].html, "<p>Walk it.</p>")
  eq(readme.sections[2].clip, { src = "https://x.org/a.gif", alt = "A & clip", width = 640, height = 360, line = 27 })
end

T["README: fails on"] = MiniTest.new_set({
  parametrize = {
    { "a block quote", "a\n\n> b", { "README.md:15: a block quote, which the landing page cannot render" } },
    { "a table", "| a |\n| - |\n| b |", { "README.md:13: a table, which the landing page cannot render" } },
    { "a thematic break", "a\n\n---", { "README.md:15: a thematic break, which the landing page cannot render" } },
    {
      "an indented code block",
      "    a",
      { "README.md:13: an indented code block, which the landing page cannot render" },
    },
    { "an image", "a ![b](c.png)", { "README.md:13: image, which the landing page cannot render" } },
    {
      "a link with a title",
      '[a](b "c")',
      { "README.md:13: a link with a title, which the landing page cannot render" },
    },
    {
      "an unknown inline tag",
      "a\nb <b>c</b>",
      {
        "README.md:14: an HTML tag the landing page cannot render: <b>",
        "README.md:14: an HTML tag the landing page cannot render: </b>",
      },
    },
    {
      "an unknown HTML block",
      "<div>\na\n</div>",
      {
        "README.md:13: an HTML tag the landing page cannot render: <div>",
        "README.md:14: text in an HTML block, which the landing page cannot render: a",
        "README.md:15: an HTML tag the landing page cannot render: </div>",
      },
    },
    { "a <sub> not closed", "a <sub>b</sub> <sub>c", { "README.md:13: a <sub> with no </sub>" } },
    { "a </sub> with no <sub>", "a </sub>", { "README.md:13: a </sub> with no <sub>" } },
    {
      "an <img> not on the web",
      '<details>\n\n<img width="1" height="1" alt="a" src="demo/a.gif" />\n\n</details>',
      { "README.md:15: an <img> whose src is not an https:// URL, which the site cannot show: demo/a.gif" },
    },
    {
      "a level 4 heading",
      "#### a",
      { "README.md:13: a level 4 heading, which the landing page cannot render: ## and ### only" },
    },
    {
      "a clip outside a <details>",
      '<img width="1" height="1" alt="a" src="https://x.org/b.gif" />',
      {
        "README.md:13: a clip outside a <details>: the landing page shows a section's clip from its <details>",
      },
    },
    {
      "two clips in a section",
      table.concat({
        "<details><summary>a</summary>",
        "",
        '<img width="1" height="1" alt="a" src="https://x.org/b.gif" />',
        '<img width="1" height="1" alt="a" src="https://x.org/c.gif" />',
        "",
        "</details>",
      }, "\n"),
      { "README.md:16: a second clip in a section: its clip is the one at line 15" },
    },
    {
      "an <img> without its height",
      '<details>\n\n<img width="1" alt="a" src="https://x.org/b.gif" />\n\n</details>',
      {
        "README.md:15: an <img> without src, alt, width and height",
      },
    },
    {
      "an <img> with another attribute",
      '<details>\n\n<img width="1" height="1" alt="a" src="https://x.org/b.gif" class="c" />\n\n</details>',
      {
        "README.md:15: an <img> with class, which the landing page cannot render",
      },
    },
    {
      "a <details> not closed",
      "<details>\n\na",
      {
        "README.md:13: a <details> with no </details>",
        "README.md:15: a paragraph inside a <details>: a section's <details> holds its clip only",
      },
    },
    {
      "an unknown marker",
      "<!-- landing: hide -->",
      { "README.md:13: an unknown landing page marker <!-- landing: hide -->" },
    },
    { "a setext heading", "a\n---", { "README.md:13: a setext heading, which the landing page cannot render" } },
    {
      "a link reference definition",
      "[a]: https://x.org/",
      { "README.md:13: a link reference definition, which the landing page cannot render" },
    },
    {
      "a reference link, defined in a part left out",
      "a [Foo] b\n\n<!-- landing: skip -->\n\n[foo]: https://x.org/\n\n<!-- landing: end -->",
      { "README.md:13: a reference link, which the landing page cannot render: [Foo]" },
    },
    {
      "a link with brackets in its text",
      "[a [b]](c.md)",
      { "README.md:13: a link with brackets in its text, which the landing page cannot render" },
    },
    {
      "a bare URL",
      "a\nsee https://x.org/b c",
      { "README.md:14: a bare URL, which the landing page cannot render: write <https://x.org/b>" },
    },
    {
      "an unknown entity in a URL",
      "[a](https://x.org/&nope;)",
      { "README.md:13: &nope; in a URL or an attribute, which the landing page cannot read" },
    },
    { "a second title", "# a", { "README.md:13: a second title (# heading)" } },
    {
      "a skip in a skip",
      "<!-- landing: skip -->\n\n<!-- landing: skip -->",
      { "README.md:15: <!-- landing: skip --> inside another one" },
    },
    { "a </details> with no <details>", "</details>", { "README.md:13: </details> with no <details>" } },
    {
      "a <details> in a <details>",
      "<details>\n\n<details>\n\n</details>",
      { "README.md:15: a <details> inside another one" },
    },
    {
      "a <summary> not closed",
      "<details><summary>a\n\n</details>",
      { "README.md:13: a <summary> with no </summary>" },
    },
    {
      "a <summary> outside a <details>",
      "<summary>a</summary>",
      { "README.md:13: a <summary> outside a <details>" },
    },
    {
      "a </summary> with no <summary>",
      "<details></summary>\n\n</details>",
      { "README.md:13: </summary> with no <summary>" },
    },
    {
      "an <img> attribute without quotes",
      "<details>\n\n<img width=1>\n\n</details>",
      { "README.md:15: an <img> attribute the landing page cannot read: width=1" },
    },
    {
      "a heading in a <details>",
      "<details>\n\n### a\n\n</details>",
      { "README.md:15: a heading inside a <details>" },
    },
    {
      "a list and code in a <details>",
      "<details>\n\n- a\n\n```\nb\n```\n\n</details>",
      {
        "README.md:15: a list inside a <details>: a section's <details> holds its clip only",
        "README.md:17: a fenced code block inside a <details>: a section's <details> holds its clip only",
      },
    },
    {
      "an end with no skip",
      "<!-- landing: end -->",
      {
        "README.md:13: <!-- landing: end --> with no <!-- landing: skip --> before it",
      },
    },
    { "two sections with one id", "a\n\n## s", { 'README.md:15: a second section with the id "s", also at line 11' } },
  },
})

T["README: fails on"]["it, naming the line"] = function(_, body, expected)
  local readme, errors = readme_of(body)
  eq(readme, nil)
  eq(errors, expected)
end

T["README: fails without"] = MiniTest.new_set({
  parametrize = {
    { "a title", README_HEAD:gsub("^# rubric.nvim\n", "", 1), "README.md:1: no title: a # heading" },
    { "a tagline", README_HEAD:gsub("%*%*The %*tagline%*%.%*%*\n", "", 1), "README.md:1: no tagline" },
    { "a hero clip", README_HEAD:gsub("<img [^\n]*\n", "", 1), "README.md:1: no hero clip" },
  },
})

T["README: fails without"]["it"] = function(_, head, err)
  local readme, errors = readme_parser.parse(head .. "\n\n## S\n\na\n")
  eq(readme, nil)
  errors = assert(errors, "no errors")
  eq({ errors[1], errors[1]:find(err, 1, true) == 1 }, { errors[1], true })
end

T["README: fails before the first section on"] = MiniTest.new_set({
  parametrize = {
    { "a <details>", "<details>\n\n</details>", "README.md:11: a <details> before the first section" },
    {
      "a second clip",
      '<img width="1" height="1" alt="a" src="https://x.org/b.gif" />',
      "README.md:11: a second clip before the first section: the hero is the one at line 5",
    },
  },
})

T["README: fails before the first section on"]["it"] = function(_, body, err)
  local readme, errors = readme_parser.parse(README_HEAD .. "\n\n" .. body .. "\n\n## S\n\na\n")
  eq(readme, nil)
  eq(errors, { err })
end

T["README: a list and code are part of the intro, the caption is optional"] = function()
  local head = README_HEAD:gsub("<sub>.-</sub>\n\n", "", 1)
  local readme = assert(readme_parser.parse(head .. "\n\n- a\n\n```\nb\n```\n"))
  eq(readme.caption, nil)
  eq(readme.intro, { "<p>The intro.</p>", "<ul>\n<li>a</li>\n</ul>", '<pre class="code"><code>b</code></pre>' })
end

T["README: an alt text's entities are decoded"] = function()
  local text = README_HEAD:gsub('alt="The hero"', 'alt="A &quot;b&quot; &#8212; &#x63;"', 1)
  eq(assert(readme_parser.parse(text)).hero.alt, 'A "b" — c')
end

T["README: a link it cannot rewrite fails, naming the line"] = function()
  local readme, errors = readme_of("a\n\nb [c](https://x.org/c) and <https://x.org/d>\n- [e](https://x.org/e)", {
    link = function(url)
      if url == "https://x.org/c" then
        return "c.html"
      end
      return nil, "no page for " .. url
    end,
  })
  eq(readme, nil)
  eq(errors, { "README.md:15: no page for https://x.org/d", "README.md:16: no page for https://x.org/e" })
end

---@param body string the first section's body
---@return site.Doc doc
---@return site.Index index
local function landing_doc(body)
  local doc, index = build(help({ { "A", "rubric-a", body }, { "B", "rubric-b", "b" } }))
  return doc, index
end

T["landing link"] = MiniTest.new_set({
  parametrize = {
    { "a page of the site", "https://ksysoev.github.io/rubric.nvim/a.html", "a.html" },
    { "a page's anchor", "https://ksysoev.github.io/rubric.nvim/a.html#rubric-review", "a.html#rubric-review" },
    { "a heading's anchor", "https://ksysoev.github.io/rubric.nvim/a.html#_options", "a.html#_options" },
    { "the site", "https://ksysoev.github.io/rubric.nvim/", "index.html" },
    { "the site, no slash", "https://ksysoev.github.io/rubric.nvim", "index.html" },
    { "the site, no slash, a bad anchor", "https://ksysoev.github.io/rubric.nvim#nope", false, "no anchor #nope" },
    { "the site over http", "http://ksysoev.github.io/rubric.nvim/a.html", "a.html" },
    {
      "a site of a longer name",
      "https://ksysoev.github.io/rubric.nvim2/a",
      "https://ksysoev.github.io/rubric.nvim2/a",
    },
    { "nothing", "", false, "a link to nothing in the README" },
    {
      "a page with a query",
      "https://ksysoev.github.io/rubric.nvim/a.html?x=1#rubric-review",
      "a.html?x=1#rubric-review",
    },
    { "an anchor as written", "https://ksysoev.github.io/rubric.nvim/a.html#:Rubric-x", "a.html#%3ARubric-x" },
    { "a file of the repo, from /", "/LICENSE", "https://github.com/ksysoev/rubric.nvim/blob/main/LICENSE" },
    { "an index tag", "https://ksysoev.github.io/rubric.nvim/#t-contents", "index.html#t-contents" },
    { "a file of the repo", "CONTRIBUTING.md", "https://github.com/ksysoev/rubric.nvim/blob/main/CONTRIBUTING.md" },
    {
      "a file of the repo, from ./",
      "./doc/rubric.txt",
      "https://github.com/ksysoev/rubric.nvim/blob/main/doc/rubric.txt",
    },
    { "another site", "https://x.org/a#b", "https://x.org/a#b" },
    { "mailto", "mailto:a@b.c", "mailto:a@b.c" },
    { "a page the site does not have", "https://ksysoev.github.io/rubric.nvim/c.html", false, "no page c.html" },
    {
      "an anchor the page does not have",
      "https://ksysoev.github.io/rubric.nvim/a.html#nope",
      false,
      "no anchor #nope on a.html",
    },
    { "a clip as a link", "https://ksysoev.github.io/rubric.nvim/demo/a.gif", false, "no page demo/a.gif" },
    { "an anchor of the README", "#install", false, "a link to #install in the README" },
  },
})

T["landing link"]["goes"] = function(_, url, href, err)
  local _, index = landing_doc(LANDING_BODY .. "\nOptions ~\nText.")
  local got, why = landing.link(url, index)
  eq(got or false, href)
  eq({ why, why == nil and err == nil or (why or ""):find(err or "", 1, true) ~= nil }, { why, true })
end

-- A README with each kind of section: features with a clip and without, And more, the sections after.
local LANDING_README = README_HEAD
  .. "\n\n## Features\n\n### Walk\n\nWalk it. [More](https://ksysoev.github.io/rubric.nvim/a.html#rubric-review)"
  .. "\n\n### Review\n\nReview it.\n\n<details><summary>Watch the demo</summary>"
  .. '\n\n<img width="1280" height="720" alt="Review" src="https://ksysoev.github.io/rubric.nvim/demo/review.gif" />'
  .. "\n\n</details>\n\n### And more\n\n- `show`\n\n## Requirements\n\n- Neovim\n\n## Install\n\n```vim\n:Rocks install rubric.nvim\n```"
  .. "\n\n## Quick start\n\n1. `:Rubric`\n"

---@param text string the README
---@param body? string|false the manual's first section (default LANDING_BODY)
---@return string|nil page
---@return string|nil err
local function landing_page(text, body)
  local doc, index = landing_doc(body or LANDING_BODY)
  local readme = assert(readme_parser.parse(text, {
    link = function(url)
      return landing.link(url, index)
    end,
  }))
  return html.index(doc, function(name, page)
    return tags.resolve(index, name, page)
  end, readme)
end

T["landing page"] = function()
  local page = assert(landing_page(LANDING_README))
  -- The intro, the hero, the features, the sections after them and the manual's, in order.
  eq(all(page, '<section class="([^"]+)"'), {
    "intro",
    "feature hero",
    "feature",
    "feature clip",
    "more-features",
    "part requirements",
    "part install",
    "part quick-start",
    "read-on",
  })
  eq(
    all(page, "<h2>([^<]+)</h2>"),
    { "Walk", "Review", "And more", "Requirements", "Install", "Quick start", "Read on" }
  )
  eq(
    page:find("<h1>rubric.nvim</h1>\n" .. '<p class="tagline">The <em>tagline</em>.</p>\n<p>The intro.</p>', 1, true)
      ~= nil,
    true
  )
  -- The hero first and fetched first, the caption under it; a feature's clip beside its text,
  -- lazy-loaded; each with its alt text and size.
  eq(all(page, "<img [^>]*>"), {
    '<img src="https://ksysoev.github.io/rubric.nvim/demo/hero.gif" alt="The hero" width="1280" height="720"'
      .. ' fetchpriority="high" decoding="async">',
    '<img src="https://ksysoev.github.io/rubric.nvim/demo/review.gif" alt="Review" width="1280" height="720"'
      .. ' loading="lazy" decoding="async">',
  })
  eq(page:find('<figcaption class="demo-caption">The caption.</figcaption></figure>', 1, true) ~= nil, true)
  eq(page:find('<section class="feature" id="walk">\n<div class="text">', 1, true) ~= nil, true)
  eq(page:find('<section class="feature clip" id="review">\n<figure><img ', 1, true) ~= nil, true)
  -- The README's code block, the Install button's target, the link to the site made relative.
  eq(page:find('<code class="language-vim">:Rocks install rubric.nvim</code>', 1, true) ~= nil, true)
  eq(page:find('<section class="part install" id="install">', 1, true) ~= nil, true)
  eq(page:find('<a class="button" href="#install">Install</a>', 1, true) ~= nil, true)
  eq(page:find('<a href="a.html#rubric-review">More</a>', 1, true) ~= nil, true)
  -- Links: Getting started, the manual's first section, each section, the repo.
  eq(all(page, 'class="button primary" href="([^"]+)"'), { "a.html#rubric-getting-started" })
  eq(page:find('<a class="button" href="a.html">Read the manual</a>', 1, true) ~= nil, true)
  eq(all(page, '<li value="%d"><a href="([%w.]+)">'), { "a.html", "b.html" })
  eq(page:find('href="' .. landing.LICENSE .. '"', 1, true) ~= nil, true)
  eq(page:find("early development", 1, true) ~= nil, true)
  eq(all(page, '(href="/)'), {})
  eq(all(page, '(src="/)'), {})
  -- The anchors of the tags before the first section stay on the index.
  eq(all(page, '<span id="([%w.-]+)"></span>'), { "t.txt", "t-contents" })
end

T["landing page: a ## section's clip is shown beside its text"] = function()
  local clip = '\n\n<details><summary>Watch</summary>\n\n<img width="2" height="1" alt="Needs" src="https://x.org/n.gif" />'
    .. "\n\n</details>\n"
  local page = assert(landing_page((LANDING_README:gsub("\n%- Neovim\n", "\n- Neovim" .. clip, 1))))
  local section = assert(page:match('<section class="feature clip" id="requirements">\n(.-)</section>'))
  eq(section:find('^<figure><img src="https://x.org/n.gif" alt="Needs" width="2" height="1" loading="lazy"'), 1)
  eq(section:find("<h2>Requirements</h2>", 1, true) ~= nil, true)
end

T["landing page: fails without"] = MiniTest.new_set({
  parametrize = {
    { "the README's Install", (LANDING_README:gsub("## Install", "## Setup", 1)), false, "no section ## Install" },
    {
      "a text in the README's Install",
      (LANDING_README:gsub("(## Install\n\n).-(\n\n## Quick)", "%1%2", 1)),
      false,
      "no section ## Install, or an empty one",
    },
    {
      "the Getting started tag",
      LANDING_README,
      LANDING_BODY:gsub("%*rubric%-getting%-started%*", "", 1),
      "*rubric-getting-started*",
    },
  },
})

T["landing page: fails without"]["it"] = function(_, text, body, err)
  local page, got = landing_page(text, body)
  eq(page, nil)
  eq({ got, (got or ""):find(err, 1, true) ~= nil }, { got, true })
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

T["landing page: fails without a numbered section in the manual"] = function()
  local readme = assert(readme_parser.parse(LANDING_README))
  local page, err = landing.main(vimdoc.parse(help({})), readme, function() end)
  eq(page, nil)
  eq(err, "the manual has no numbered section for the landing page to link to")
end

T["the landing page of the real README"] = MiniTest.new_set()

T["the landing page of the real README"]["has its parts in order, each clip in its feature"] = function()
  local page = read(site() .. "/index.html")
  eq(all(page, '<section class="([^"]+)"'), {
    "intro",
    "feature hero",
    "feature",
    "feature clip",
    "feature clip",
    "feature clip",
    "more-features",
    "part requirements",
    "part install",
    "part quick-start",
    "read-on",
  })
  eq(all(page, "<h2>([^<]+)</h2>"), {
    "Rendering",
    "Mermaid diagrams",
    "Lists and checkboxes",
    "Tables",
    "And more",
    "Requirements",
    "Install",
    "Quick start",
    "Read on",
  })
  local clips = {}
  for _, img in ipairs(all(page, "<img [^>]+>")) do
    has(img, ' width="1280" height="720" ')
    clips[#clips + 1] = { img:match('src="' .. vim.pesc(landing.DEMO_URL) .. '([%w-]+)%.gif"'), img:match("lazy") }
  end
  eq(clips, { { "hero" }, { "mermaid", "lazy" }, { "lists", "lazy" }, { "tables", "lazy" } })
  eq(all(page, 'class="button[^"]*" href="([^"]+)"'), {
    "getting-started.html#rubric-getting-started",
    "introduction.html",
    "#install",
    landing.REPO,
  })
end

T["the landing page of the real README"]["leaves out the parts for GitHub"] = function()
  local page = read(site() .. "/index.html")
  local gone = { "shields.io", "badge.svg", "Early development", "CONTRIBUTING", ">Documentation<", ">License<" }
  for _, text in ipairs(gone) do
    eq({ text, page:find(text, 1, true) }, { text, nil })
  end
  -- The status is in the footer only.
  eq(#all(page, "early development"), 1)
  has(assert(page:match("<footer.*")), "early development")
end

T["the landing page of the real README"]["no page mentions duet"] = function()
  for _, file in ipairs(vim.fn.glob(site() .. "/*", false, true)) do
    eq({ file, read(file):lower():find("duet", 1, true) }, { file, nil })
  end
end

T["the landing page of the real README"]["follows a changed sentence"] = function()
  local file = tmp_dir() .. "/README.md"
  local readme, changed = read("README.md"):gsub("Tables show with borders", "Tables have borders", 1)
  eq(changed, 1)
  write(file, readme)
  local result, out = run_script(nil, nil, file)
  eq({ result.code, result.stderr }, { 0, "" })
  has(read(site() .. "/index.html"), "<p>Tables show with borders")
  has(read(out .. "/index.html"), "<p>Tables have borders")
end

---LANDING_README with no links to the site: for a help file of other sections.
local PLAIN_README = LANDING_README:gsub("%(https://ksysoev%.github%.io/[^)]*%)", "(https://x.org/)")

T["the script fails on a README it cannot render, naming the lines, writing nothing"] = function()
  local dir = tmp_dir()
  local help_file, file = dir .. "/t.txt", dir .. "/README.md"
  write(help_file, help({ { "A", "rubric-a", LANDING_BODY .. "\nSee |nope|." } }))
  -- The link is at line 15, the quote after the last line.
  write(file, LANDING_README:gsub("a%.html#rubric%-review", "a.html#nope", 1) .. "\n> A quote.\n")
  local result, out = run_script(help_file, nil, file)
  eq(result.code, 1)
  local errors = vim.split(vim.trim(result.stderr), "\n")
  local quote_line = select(2, LANDING_README:gsub("\n", "")) + 2
  eq(errors[1]:find(help_file .. ":%d+: no target for |nope|$") ~= nil, true)
  eq(vim.list_slice(errors, 2), {
    ("%s:15: no anchor #nope on a.html for the link %sa.html#nope"):format(file, landing.SITE_URL),
    ("%s:%d: a block quote, which the landing page cannot render"):format(file, quote_line),
    "site: 3 error(s), nothing written",
  })
  eq(vim.fn.isdirectory(out), 0)
end

T["the script fails without the section the Install button goes to, writing nothing"] = function()
  local file = tmp_dir() .. "/README.md"
  write(file, (read("README.md"):gsub("\n## Install\n", "\n## Setup\n", 1)))
  local result, out = run_script(nil, nil, file)
  eq(result.code, 1)
  has(result.stderr, "no section ## Install")
  eq(vim.fn.isdirectory(out), 0)
end

T["the script removes the pages an earlier build had, and nothing else"] = function()
  local dir = tmp_dir()
  write(dir .. "/t.txt", help({ { "A", "rubric-a", LANDING_BODY } }))
  write(dir .. "/README.md", PLAIN_README)
  local out = dir .. "/site"
  write(out .. "/old.html", "<p>a section since renamed</p>")
  write(out .. "/a.html", "<p>stale</p>")
  write(out .. "/notes.txt", "kept")
  local result = run_script(dir .. "/t.txt", out, dir .. "/README.md")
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
  write(dir .. "/README.md", PLAIN_README)
  local result, out = run_script(file, nil, dir .. "/README.md")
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
