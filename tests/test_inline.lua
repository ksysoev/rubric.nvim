-- Inline elements: emphasis, inline code, links, autolinks and images, their nesting, the
-- cursor-line reveal, their options, and how they render inside list items, quotes and callouts
-- (lua/rubric/elements/inline.lua).

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local INLINE = "tests/fixtures/inline.md"

-- Rows of tests/fixtures/inline.md (0-based) with marks. Row 13 has only what is not a link.
local ALL_ROWS = { 0, 1, 2, 3, 4, 5, 6, 7, 9, 11, 12, 14, 15, 16 }

local function without(rows, row)
  return vim.tbl_filter(function(r)
    return r ~= row
  end, rows)
end

-- Open the fixture with the cursor on a blank line, which has nothing to reveal: line 9 shows
-- the first half of the file, line 18 (scrolled to the top of the second half) the links.
local function open_inline(line)
  helpers.edit(child, INLINE)
  child.cmd("normal! " .. (line or 9) .. "G")
  if line == 18 then
    child.cmd("normal! 11Gzt18G")
  end
end

-- Open a Markdown file made of `lines` plus a blank last line, with the cursor on that line.
local function open_lines(lines)
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.fn.writefile(vim.list_extend(vim.deepcopy(lines), { "" }), path)
  helpers.edit(child, path)
  child.cmd("normal! G")
end

-- The marks on `row` (0-based) in placing order, one string each: "7-8 conceal" (hidden
-- columns, end exclusive), "7-13 RubricItalic" (highlight), "7 glyph [↗ ] RubricLink".
local function marks(row)
  local out = {}
  for _, mark in ipairs(helpers.marks_on(child, row)) do
    if mark.virt_text then
      out[#out + 1] = ("%d glyph [%s] %s"):format(mark.col, mark.virt_text[1][1], mark.virt_text[1][2])
    elseif mark.conceal then
      out[#out + 1] = ("%d-%d conceal"):format(mark.col, mark.end_col)
    else
      out[#out + 1] = ("%d-%d %s"):format(mark.col, mark.end_col, mark.hl_group)
    end
  end
  return out
end

-- The first `count` rows of the screen, without their trailing spaces.
local function screen_rows(count)
  local rows = vim.split(helpers.screen_text(child), "\n")
  for i = 1, count do
    rows[i] = rows[i]:gsub("%s+$", "")
  end
  return vim.list_slice(rows, 1, count)
end

local HAS_MARKS = "#vim.api.nvim_buf_get_extmarks(0, vim.api.nvim_get_namespaces().rubric, {%d, 0}, {%d, -1}, {}) > 0"

local function wait_for_marks(row, timeout)
  helpers.wait(child, HAS_MARKS:format(row, row), timeout)
end

T["hides the markers of italic, bold and struck text and styles it"] = function()
  open_inline()
  -- Italic *star* and _underscore_.
  eq(marks(0), {
    "7-8 conceal",
    "12-13 conceal",
    "7-13 RubricItalic",
    "18-19 conceal",
    "29-30 conceal",
    "18-30 RubricItalic",
  })
  -- Bold **star** and __underscore__.
  eq(marks(1), {
    "5-6 conceal",
    "6-7 conceal",
    "11-12 conceal",
    "12-13 conceal",
    "5-13 RubricBold",
    "18-19 conceal",
    "19-20 conceal",
    "30-31 conceal",
    "31-32 conceal",
    "18-32 RubricBold",
  })
  -- Struck ~~through~~ text. (tree-sitter nests one strikethrough node per tilde)
  eq(marks(2), {
    "7-8 conceal",
    "17-18 conceal",
    "7-18 RubricStrikethrough",
    "8-9 conceal",
    "16-17 conceal",
    "8-17 RubricStrikethrough",
  })
end

T["combines the styles of nested emphasis"] = function()
  open_inline()
  -- Nested ***both*** and **bold _italic_ bold**.
  eq(marks(3), {
    "7-8 conceal",
    "16-17 conceal",
    "7-17 RubricItalic",
    "8-9 conceal",
    "9-10 conceal",
    "14-15 conceal",
    "15-16 conceal",
    "8-16 RubricBold",
    "22-23 conceal",
    "23-24 conceal",
    "42-43 conceal",
    "43-44 conceal",
    "22-44 RubricBold",
    "29-30 conceal",
    "36-37 conceal",
    "29-37 RubricItalic",
  })
  -- Struck ~~**bold**~~ and *wrapped
  local row = marks(4)
  eq(vim.list_slice(row, 1, 11), {
    "7-8 conceal",
    "18-19 conceal",
    "7-19 RubricStrikethrough",
    "8-9 conceal",
    "17-18 conceal",
    "8-18 RubricStrikethrough",
    "9-10 conceal",
    "10-11 conceal",
    "15-16 conceal",
    "16-17 conceal",
    "9-17 RubricBold",
  })
end

T["draws emphasis that wraps over two lines row by row"] = function()
  open_inline()
  -- Struck ~~**bold**~~ and *wrapped / over two lines* here.
  eq(vim.list_slice(marks(4), 12), { "24-25 conceal", "24-32 RubricItalic" })
  eq(marks(5), { "14-15 conceal", "0-15 RubricItalic" })
  -- With the cursor on one of its lines, the other one stays rendered.
  child.cmd("normal! 5G")
  eq(marks(4), {})
  eq(marks(5), { "14-15 conceal", "0-15 RubricItalic" })
  child.cmd("normal! 6G")
  eq(vim.list_slice(marks(4), 12), { "24-25 conceal", "24-32 RubricItalic" })
  eq(marks(5), {})
end

T["starts a wrapped element after the quote marker or the list indent"] = function()
  open_lines({ "> quote `code", "> span` end", "", "- item ~wrapped", "  text~ end" })
  -- The quote's bars and the item's bullet are drawn first (lua/rubric/elements/quotes.lua, lists.lua).
  eq(marks(0), { "0-1 conceal", "0 glyph [┃] RubricQuote", "8-9 conceal", "9-13 RubricInlineCode" })
  eq(marks(1), { "0-1 conceal", "0 glyph [┃] RubricQuote", "2-6 RubricInlineCode", "6-7 conceal" })
  eq(marks(3), { "0-1 conceal", "0 glyph [•] RubricBullet", "7-8 conceal", "7-15 RubricStrikethrough" })
  eq(marks(4), { "6-7 conceal", "2-7 RubricStrikethrough" })
end

T["leaves the indent of a continuation line and the trailing spaces before it unstyled"] = function()
  open_lines({ "plain **bold  ", "   indented** end" })
  eq(marks(0), { "6-7 conceal", "7-8 conceal", "6-12 RubricBold" })
  eq(marks(1), { "11-12 conceal", "12-13 conceal", "3-13 RubricBold" })
end

T["draws a link that wraps over two lines row by row"] = function()
  open_lines({ "See [the long", "  link text](http://example.com) here." })
  eq(marks(0), { "4-5 conceal", "4 glyph [↗ ] RubricLink", "5-13 RubricLink" })
  eq(marks(1), { "2-11 RubricLink", "11-32 conceal" })
  -- With the cursor on one of its lines, the other one stays rendered.
  child.cmd("normal! 1G")
  eq(marks(0), {})
  eq(marks(1), { "2-11 RubricLink", "11-32 conceal" })
  child.cmd("normal! 2G")
  eq(marks(0), { "4-5 conceal", "4 glyph [↗ ] RubricLink", "5-13 RubricLink" })
  eq(marks(1), {})
end

T["draws inline code that wraps over two lines row by row"] = function()
  open_lines({ "Code `first", "second` end." })
  eq(marks(0), { "5-6 conceal", "6-11 RubricInlineCode" })
  eq(marks(1), { "0-6 RubricInlineCode", "6-7 conceal" })
  child.cmd("normal! 1G")
  eq(marks(0), {})
  eq(marks(1), { "0-6 RubricInlineCode", "6-7 conceal" })
  child.cmd("normal! 2G")
  eq(marks(0), { "5-6 conceal", "6-11 RubricInlineCode" })
  eq(marks(1), {})
end

T["hides the backticks of inline code and gives it a background group"] = function()
  open_inline()
  -- Code `span` and ``back`tick``.
  eq(marks(6), {
    "5-6 conceal",
    "6-10 RubricInlineCode",
    "10-11 conceal",
    "16-18 conceal",
    "18-27 RubricInlineCode",
    "27-29 conceal",
  })
end

T["leaves escaped markers and markers inside inline code alone"] = function()
  open_inline()
  -- Escaped \*not\* and code `*a*` stay.
  eq(marks(7), { "25-26 conceal", "26-29 RubricInlineCode", "29-30 conceal" })
end

T["renders inline elements inside a heading"] = function()
  open_inline(18)
  -- # Heading with *emphasis* and `code`
  eq(marks(9), {
    "0-2 conceal",
    "0 glyph [◉ ] RubricH1",
    "0-36 RubricH1",
    "15-16 conceal",
    "24-25 conceal",
    "15-25 RubricItalic",
    "30-31 conceal",
    "31-35 RubricInlineCode",
    "35-36 conceal",
  })
end

T["renders emphasis inside a table cell"] = function()
  -- Without the table's own marks (tests/test_tables.lua has the cells of a drawn table).
  child.lua("require('rubric').setup({ tables = { enabled = false } })")
  open_lines({ "| a | *b* |", "|---|-----|", "| `c` | d |" })
  eq(marks(0), { "6-7 conceal", "8-9 conceal", "6-9 RubricItalic" })
  eq(marks(2), { "2-3 conceal", "3-4 RubricInlineCode", "4-5 conceal" })
end

T["shows an inline link as a glyph and its text"] = function()
  open_inline(18)
  -- Inline [link](http://example.com) here.
  eq(marks(11), {
    "7-8 conceal",
    "7 glyph [↗ ] RubricLink",
    "8-12 RubricLink",
    "12-33 conceal",
  })
end

T["shows full, collapsed and shortcut reference links as a glyph and their text"] = function()
  open_inline(18)
  -- Refs [text][ref], [ref][] and [Ref].
  eq(marks(12), {
    "5-6 conceal",
    "5 glyph [↗ ] RubricLink",
    "6-10 RubricLink",
    "10-16 conceal",
    "18-19 conceal",
    "18 glyph [↗ ] RubricLink",
    "19-22 RubricLink",
    "22-25 conceal",
    "30-31 conceal",
    "30 glyph [↗ ] RubricLink",
    "31-34 RubricLink",
    "34-35 conceal",
  })
end

T["leaves bracketed text without a definition and a link without text raw"] = function()
  open_inline(18)
  -- Not links: [nodef], array[i] and [](empty).
  eq(marks(13), {})
  eq(helpers.mark_rows(child), ALL_ROWS)
end

T["renders a shortcut link once its definition is written"] = function()
  open_lines({ "See [the docs] and ![a logo].", "" })
  eq(marks(0), {})
  child.api.nvim_buf_set_lines(0, 2, 2, false, { "[The  Docs]: http://example.com", "[a logo]: logo.png" })
  wait_for_marks(0)
  eq(marks(0), {
    "4-5 conceal",
    "4 glyph [↗ ] RubricLink",
    "5-13 RubricLink",
    "13-14 conceal",
    "19-21 conceal",
    "19 glyph [▨ ] RubricImage",
    "21-27 RubricImage",
    "27-28 conceal",
  })
  -- Without the definitions they are text again.
  child.api.nvim_buf_set_lines(0, 2, 4, false, {})
  helpers.wait(child, "not (" .. HAS_MARKS:format(0, 0) .. ")")
  eq(marks(0), {})
end

T["leaves reference links and images without a definition raw"] = function()
  -- `[d]` is defined, but as the text of `[d][zz]` it is not the label.
  open_lines({ "grid[i][j] = m[a][b] and x[0][] ![a][zz]", "Also [d][zz], ![c][] and ![c].", "", "[d]: url" })
  eq(marks(0), {})
  eq(marks(1), {})
  eq(helpers.mark_rows(child), {})
end

T["renders every reference form whose label is defined"] = function()
  open_lines({ "[t][r] [r][] [r]", "![a][r] ![r][] ![r]", "", "[r]: url" })
  eq(marks(0), {
    "0-1 conceal",
    "0 glyph [↗ ] RubricLink",
    "1-2 RubricLink",
    "2-6 conceal",
    "7-8 conceal",
    "7 glyph [↗ ] RubricLink",
    "8-9 RubricLink",
    "9-12 conceal",
    "13-14 conceal",
    "13 glyph [↗ ] RubricLink",
    "14-15 RubricLink",
    "15-16 conceal",
  })
  eq(marks(1), {
    "0-2 conceal",
    "0 glyph [▨ ] RubricImage",
    "2-3 RubricImage",
    "3-7 conceal",
    "8-10 conceal",
    "8 glyph [▨ ] RubricImage",
    "10-11 RubricImage",
    "11-14 conceal",
    "15-17 conceal",
    "15 glyph [▨ ] RubricImage",
    "17-18 RubricImage",
    "18-19 conceal",
  })
end

T["matches a label to its definition whatever the case, non-ASCII letters included"] = function()
  -- "Ä" and "ä" are two bytes each.
  open_lines({ "See [ÄB] and [x][Öl].", "", "[äb]: url", "[öL]: url" })
  eq(marks(0), {
    "4-5 conceal",
    "4 glyph [↗ ] RubricLink",
    "5-8 RubricLink",
    "8-9 conceal",
    "14-15 conceal",
    "14 glyph [↗ ] RubricLink",
    "15-16 RubricLink",
    "16-22 conceal",
  })
end

T["matches a label that ends with an escaped bracket"] = function()
  open_lines({ "See [foo\\]] here.", "", "[foo\\]]: url" })
  eq(marks(0), {
    "4-5 conceal",
    "4 glyph [↗ ] RubricLink",
    "5-10 RubricLink",
    "10-11 conceal",
  })
end

-- Labels with a NUL byte. open_lines() writes the lines with writefile(), which takes a "\n" in a
-- line for a NUL.
T["labels with a NUL byte"] = MiniTest.new_set()

local function expect_no_errors()
  eq(helpers.notifications(child), {})
  eq(child.v.errmsg, "")
end

T["labels with a NUL byte"]["match their definition, and the lines after are drawn"] = function()
  open_lines({ "text [a\nb] x", "", "[u](v) *e* `c`", "", "[a\nb]: http://x" })
  eq(child.lua_get("vim.api.nvim_buf_get_lines(0, 0, 1, false)[1]:byte(8)"), 0)
  eq(marks(0), {
    "5-6 conceal",
    "5 glyph [↗ ] RubricLink",
    "6-9 RubricLink",
    "9-10 conceal",
  })
  eq(marks(2), {
    "0-1 conceal",
    "0 glyph [↗ ] RubricLink",
    "1-2 RubricLink",
    "2-6 conceal",
    "7-8 conceal",
    "9-10 conceal",
    "7-10 RubricItalic",
    "11-12 conceal",
    "12-13 RubricInlineCode",
    "13-14 conceal",
  })
  expect_no_errors()
end

T["labels with a NUL byte"]["match whatever the case and the whitespace"] = function()
  open_lines({ "[t][Ä\nB  c]", "", "[ä\nb C]: url" })
  eq(marks(0), {
    "0-1 conceal",
    "0 glyph [↗ ] RubricLink",
    "1-2 RubricLink",
    "2-12 conceal",
  })
  expect_no_errors()
end

T["labels with a NUL byte"]["do not affect an unrelated reference link"] = function()
  open_lines({ "text [q] x", "", "[a\nb]: http://x", "[q]: http://y" })
  eq(marks(0), {
    "5-6 conceal",
    "5 glyph [↗ ] RubricLink",
    "6-7 RubricLink",
    "7-8 conceal",
  })
  expect_no_errors()
end

T["labels with a NUL byte"]["stay raw without a definition, and the markup after is drawn"] = function()
  open_lines({ "text [a\nb] *e*", "", "*f*" })
  eq(marks(0), { "11-12 conceal", "13-14 conceal", "11-14 RubricItalic" })
  eq(marks(2), { "0-1 conceal", "2-3 conceal", "0-3 RubricItalic" })
  expect_no_errors()
end

T["labels with a NUL byte"]["do not match a label with a space in its place"] = function()
  open_lines({ "[a\nb] and [c d]", "", "[a b]: http://x", "[c\nd]: http://y" })
  eq(marks(0), {})
  expect_no_errors()
end

-- What a footnote's definition can look like. The parser reads all but the last as the definition
-- of a link's label.
local FOOTNOTE_DEFINITIONS = {
  { kind = "one word", text = "word" },
  { kind = "a bare URL", text = "https://example.com" },
  { kind = "a URL with a title", text = 'https://example.com "Title"' },
  { kind = "several words", text = "Some words of text." },
}

T["leaves footnote references raw"] = MiniTest.new_set()

for _, case in ipairs(FOOTNOTE_DEFINITIONS) do
  T["leaves footnote references raw"]["defined as " .. case.kind] = function()
    -- The normal link on the last row shows that the buffer is rendered.
    open_lines({
      "One[^1] and named[^note].",
      "Two[^1][^note] and three[^1][^note][^1].",
      "[text][^1] [^1][r] [^1][] ![^1] ![alt][^1] ![^1][r] ![^1][]",
      "[r]",
      "",
      "[^1]: " .. case.text,
      "",
      "[^note]: " .. case.text,
      "",
      "[r]: url",
    })
    eq(marks(0), {})
    eq(marks(1), {})
    eq(marks(2), {})
    eq(helpers.mark_rows(child), { 3 })
    -- Back to the top of the file, with the cursor on a blank line.
    child.cmd("normal! gg5G")
    eq(screen_rows(2), { "One[^1] and named[^note].", "Two[^1][^note] and three[^1][^note][^1]." })
  end
end

T["renders a reference link next to a footnote reference"] = function()
  open_lines({ "text[^1] and [t][r]", "", "[^1]: word", "[r]: url" })
  eq(marks(0), {
    "13-14 conceal",
    "13 glyph [↗ ] RubricLink",
    "14-15 RubricLink",
    "15-19 conceal",
  })
end

T["renders an inline link and image whose text starts with a caret"] = function()
  open_lines({ "[^up](https://example.com) ![^up](a.png)", "", "[^up]: word" })
  eq(marks(0), {
    "0-1 conceal",
    "0 glyph [↗ ] RubricLink",
    "1-4 RubricLink",
    "4-26 conceal",
    "27-29 conceal",
    "27 glyph [▨ ] RubricImage",
    "29-32 RubricImage",
    "32-40 conceal",
  })
end

T["shows autolinks as a glyph and their address"] = function()
  open_inline(18)
  -- Auto <http://example.com> and <a@b.c>.
  eq(marks(14), {
    "5-6 conceal",
    "5 glyph [↗ ] RubricLink",
    "6-24 RubricLink",
    "24-25 conceal",
    "30-31 conceal",
    "30 glyph [↗ ] RubricLink",
    "31-36 RubricLink",
    "36-37 conceal",
  })
end

T["shows an image as a glyph and its alt text"] = function()
  open_inline(18)
  -- Image ![alt](src.png) and ![alt][ref].
  eq(marks(15), {
    "6-8 conceal",
    "6 glyph [▨ ] RubricImage",
    "8-11 RubricImage",
    "11-21 conceal",
    "26-28 conceal",
    "26 glyph [▨ ] RubricImage",
    "28-31 RubricImage",
    "31-37 conceal",
  })
end

T["renders emphasis inside a link's text"] = function()
  open_inline(18)
  -- Link with [**bold** text](http://example.com).
  eq(marks(16), {
    "10-11 conceal",
    "10 glyph [↗ ] RubricLink",
    "11-24 RubricLink",
    "24-45 conceal",
    "11-12 conceal",
    "12-13 conceal",
    "17-18 conceal",
    "18-19 conceal",
    "11-19 RubricBold",
  })
end

-- [![alt](src)](url)
local LINKED_IMAGE = {
  link = { "0-1 conceal", "0 glyph [↗ ] RubricLink", "1-12 RubricLink", "12-18 conceal" },
  image = { "1-3 conceal", "1 glyph [▨ ] RubricImage", "3-6 RubricImage", "6-12 conceal" },
}

T["renders an image inside a link's text as both"] = function()
  open_lines({ "[![alt](src)](url)" })
  eq(marks(0), vim.list_extend(vim.deepcopy(LINKED_IMAGE.link), LINKED_IMAGE.image))
end

-- The parser reads some images as links (tree-sitter-markdown issue 186): one of many in a
-- paragraph, and one after some emphasis runs. They are drawn as images.
T["misread images"] = MiniTest.new_set()

local MISREAD_AFTER_EMPHASIS = {
  "Nested ***both*** and **bold _italic_ bold**.",
  "Struck ~~**bold**~~ and ~~*it*~~ and ___u3___.",
  "Image ![alt](src.png) and ![alt2][ref] and ![ref] and ![x][nodef].",
  "",
  "[ref]: http://example.com",
}

-- 11 images, `target` after each alt text, and the definitions they need.
local function many_images(target)
  local images, definitions = {}, { "", "[ref]: src" }
  for i = 1, 11 do
    images[i] = ("![a%d]%s"):format(i, target)
    definitions[#definitions + 1] = ("[a%d]: src"):format(i)
  end
  return images, definitions
end

-- The marks of the image `![a<i>]<target>` at `col`.
local function image_marks(col, i, target)
  local text_end = col + 2 + #("a" .. i)
  return {
    ("%d-%d conceal"):format(col, col + 2),
    ("%d glyph [▨ ] RubricImage"):format(col),
    ("%d-%d RubricImage"):format(col + 2, text_end),
    ("%d-%d conceal"):format(text_end, text_end + 1 + #target),
  }
end

-- The kinds of links `text` (one paragraph) is read to have.
local function link_kinds(text)
  return child.lua(
    [[
    local kinds = {}
    local function walk(node)
      for child in node:iter_children() do
        if child:type():find("_link$") then
          kinds[child:type()] = true
        end
        walk(child)
      end
    end
    walk(vim.treesitter.get_string_parser(..., "markdown_inline"):parse()[1]:root())
    return kinds
  ]],
    { text }
  )
end

for name, target in pairs({ inline = "(src)", full = "[ref]", collapsed = "[]", shortcut = "" }) do
  T["misread images"][("draws each of many %s images, one per line"):format(name)] = function()
    local images, definitions = many_images(target)
    open_lines(vim.list_extend(vim.deepcopy(images), definitions))
    for i = 1, #images do
      eq(marks(i - 1), image_marks(0, i, target))
    end
  end

  T["misread images"][("draws each of many %s images on one line"):format(name)] = function()
    local images, definitions = many_images(target)
    open_lines(vim.list_extend({ table.concat(images, " ") }, definitions))
    local expected, col = {}, 0
    for i, image in ipairs(images) do
      vim.list_extend(expected, image_marks(col, i, target))
      col = col + #image + 1
    end
    eq(marks(0), expected)
  end
end

T["misread images"]["leave no marker on the screen"] = function()
  local images = many_images("(src)")
  open_lines({ table.concat(images, " ") })
  eq(screen_rows(1)[1]:find("[!%[%]]"), nil)
end

T["misread images"]["are drawn as images after emphasis"] = function()
  open_lines(MISREAD_AFTER_EMPHASIS)
  -- `![x][nodef]` has no definition: it stays raw.
  eq(marks(2), {
    "6-8 conceal",
    "6 glyph [▨ ] RubricImage",
    "8-11 RubricImage",
    "11-21 conceal",
    "26-28 conceal",
    "26 glyph [▨ ] RubricImage",
    "28-32 RubricImage",
    "32-38 conceal",
    "43-45 conceal",
    "43 glyph [▨ ] RubricImage",
    "45-48 RubricImage",
    "48-49 conceal",
  })
end

T["misread images"]["are raw when their label is not defined"] = function()
  local lines = vim.deepcopy(MISREAD_AFTER_EMPHASIS)
  -- The label decides, not the text, and a footnote is no label.
  lines[3] = "Image ![alt2][nodef] and ![alt2][^1] and ![nodef][]."
  vim.list_extend(lines, { "[alt2]: http://example.com", "[^1]: note" })
  open_lines(lines)
  eq(marks(2), {})
end

T["misread images"]["follow the image options"] = function()
  child.lua("require('rubric').setup({ images = { enabled = false } })")
  open_lines(MISREAD_AFTER_EMPHASIS)
  eq(marks(2), {})

  child.lua("require('rubric').setup({ links = { enabled = false } })")
  open_lines(MISREAD_AFTER_EMPHASIS)
  eq(#marks(2), 12)
end

T["misread images"]["are not links after an escaped exclamation mark"] = function()
  -- \![alt](src.png): the `!` is text. \\![alt](src.png): the backslash is, and the image is one.
  open_lines({ [[\![alt](src.png)]], "", [[\\![alt](src.png)]] })
  eq(marks(0), { "2-3 conceal", "2 glyph [↗ ] RubricLink", "3-6 RubricLink", "6-16 conceal" })
  eq(marks(2), { "2-4 conceal", "2 glyph [▨ ] RubricImage", "4-7 RubricImage", "7-17 conceal" })

  -- The same image when misread, as one of many.
  local images = many_images("(src)")
  for i, image in ipairs(images) do
    images[i] = [[\\]] .. image
  end
  eq(link_kinds(table.concat(images, "\n") .. "\n"), { inline_link = true })
  open_lines(images)
  for i = 1, #images do
    eq(marks(i - 1), image_marks(2, i, "(src)"))
  end
end

T["misread images"]["are what the parser reports in these specs"] = function()
  -- When this fails, the bundled parser reads them right, and the workaround can go once the
  -- oldest supported Neovim has that parser.
  eq(link_kinds(table.concat(vim.list_slice(MISREAD_AFTER_EMPHASIS, 1, 3), "\n") .. "\n"), {
    inline_link = true,
    shortcut_link = true,
    full_reference_link = true,
  })
end

T["in blocks"] = MiniTest.new_set()

T["in blocks"]["leaves a callout marker and a checkbox to their own elements"] = function()
  open_lines({ "> [!NOTE]", "> body", "", "- [ ] todo", "- [x] done", "- [-] custom" })
  -- tree-sitter reports `[!NOTE]` and `[-]` as shortcut links: without a definition they are none.
  eq(
    marks(0),
    { "2-9 conceal", "2 glyph [ℹ Note] RubricCalloutNote", "0-1 conceal", "0 glyph [┃] RubricCalloutNote" }
  )
  eq(marks(3), { "0-2 conceal", "2-5 conceal", "2 glyph [☐] RubricCheckboxUnchecked" })
  eq(marks(4), { "0-2 conceal", "2-5 conceal", "2 glyph [☑] RubricCheckboxChecked" })
  eq(marks(5), { "0-2 conceal", "2-5 conceal", "2 glyph [⊟] RubricCheckboxCustom" })
  eq(screen_rows(6), {
    "┃ ℹ Note",
    "┃ body",
    "",
    "☐ todo",
    "☑ done",
    "⊟ custom",
  })
end

T["in blocks"]["renders inside list items and checkbox items after their marks"] = function()
  child.lua("require('rubric').setup({ checkboxes = { checked = { text_highlight = 'Comment' } } })")
  open_lines({
    "- item **b** [link](url) `c`",
    "  1. nested *i*",
    "- [ ] task *em* <http://a.b>",
    "- [x] ~~struck~~ `c`",
  })
  eq(marks(0), {
    "0-1 conceal",
    "0 glyph [•] RubricBullet",
    "7-8 conceal",
    "8-9 conceal",
    "10-11 conceal",
    "11-12 conceal",
    "7-12 RubricBold",
    "13-14 conceal",
    "13 glyph [↗ ] RubricLink",
    "14-18 RubricLink",
    "18-24 conceal",
    "25-26 conceal",
    "26-27 RubricInlineCode",
    "27-28 conceal",
  })
  eq(marks(1), { "12-13 conceal", "14-15 conceal", "12-15 RubricItalic" })
  eq(marks(2), {
    "0-2 conceal",
    "2-5 conceal",
    "2 glyph [☐] RubricCheckboxUnchecked",
    "11-12 conceal",
    "14-15 conceal",
    "11-15 RubricItalic",
    "16-17 conceal",
    "16 glyph [↗ ] RubricLink",
    "17-27 RubricLink",
    "27-28 conceal",
  })
  -- The inline highlights are placed after the highlight of the item's text, inside it.
  eq(marks(3), {
    "0-2 conceal",
    "2-5 conceal",
    "2 glyph [☑] RubricCheckboxChecked",
    "6-20 Comment",
    "6-7 conceal",
    "15-16 conceal",
    "6-16 RubricStrikethrough",
    "7-8 conceal",
    "14-15 conceal",
    "7-15 RubricStrikethrough",
    "17-18 conceal",
    "18-19 RubricInlineCode",
    "19-20 conceal",
  })
  eq(screen_rows(4), {
    "• item b ↗ link c",
    "  1. nested i",
    "☐ task em ↗ http://a.b",
    "☑ struck c",
  })
end

T["in blocks"]["renders inside quotes and callout titles after their marks"] = function()
  open_lines({
    "> quote *em* [l](u)",
    "> > nested `c` ![alt](src)",
    "",
    "> [!TIP] A **bold** [link](u) and `c`",
    "> more",
  })
  eq(marks(0), {
    "0-1 conceal",
    "0 glyph [┃] RubricQuote",
    "8-9 conceal",
    "11-12 conceal",
    "8-12 RubricItalic",
    "13-14 conceal",
    "13 glyph [↗ ] RubricLink",
    "14-15 RubricLink",
    "15-19 conceal",
  })
  eq(marks(1), {
    "0-1 conceal",
    "0 glyph [┃] RubricQuote",
    "2-3 conceal",
    "2 glyph [┃] RubricQuote",
    "11-12 conceal",
    "12-13 RubricInlineCode",
    "13-14 conceal",
    "15-17 conceal",
    "15 glyph [▨ ] RubricImage",
    "17-20 RubricImage",
    "20-26 conceal",
  })
  -- The callout hides its marker up to the title; the title's inline elements start after it.
  eq(marks(3), {
    "2-9 conceal",
    "2 glyph [✦ ] RubricCalloutTip",
    "9-37 RubricCalloutTip",
    "0-1 conceal",
    "0 glyph [┃] RubricCalloutTip",
    "11-12 conceal",
    "12-13 conceal",
    "17-18 conceal",
    "18-19 conceal",
    "11-19 RubricBold",
    "20-21 conceal",
    "20 glyph [↗ ] RubricLink",
    "21-25 RubricLink",
    "25-29 conceal",
    "34-35 conceal",
    "35-36 RubricInlineCode",
    "36-37 conceal",
  })
  eq(screen_rows(5), {
    "┃ quote em ↗ l",
    "┃ ┃ nested c ▨ alt",
    "",
    "┃ ✦ A bold ↗ link and c",
    "┃ more",
  })
end

T["reveal"] = MiniTest.new_set()

T["reveal"]["shows the cursor line raw in normal mode"] = function()
  open_inline()
  eq(helpers.mark_rows(child), ALL_ROWS)
  child.cmd("normal! 4G")
  eq(helpers.mark_rows(child), without(ALL_ROWS, 3))
  helpers.expect_screenshot(child)
  -- Moving away renders it again.
  child.cmd("normal! 12G")
  eq(helpers.mark_rows(child), without(ALL_ROWS, 11))
end

T["reveal"]["shows the cursor line raw in insert mode"] = function()
  open_inline(18)
  child.cmd("normal! 12G")
  child.type_keys("i", "<Down>")
  eq(child.fn.mode(), "i")
  eq(helpers.mark_rows(child), without(ALL_ROWS, 12))
  helpers.expect_screenshot(child)
end

T["reveal"]["shows the cursor line raw in visual mode"] = function()
  open_inline()
  child.cmd("normal! 1G")
  child.type_keys("V", "j")
  eq(child.fn.mode(), "V")
  eq(helpers.mark_rows(child), without(ALL_ROWS, 1))
end

T["screenshots"] = MiniTest.new_set()

T["screenshots"]["emphasis, nesting and inline code"] = function()
  open_inline()
  helpers.expect_screenshot(child)
end

T["screenshots"]["links, autolinks and images"] = function()
  open_inline(18)
  helpers.expect_screenshot(child)
end

T["re-renders after an edit"] = function()
  open_inline()
  -- A change off the cursor line, drawn after the debounce.
  child.api.nvim_buf_set_lines(0, 17, 17, false, { "Added **bold** text." })
  wait_for_marks(17)
  eq(marks(17), { "6-7 conceal", "7-8 conceal", "12-13 conceal", "13-14 conceal", "6-14 RubricBold" })
end

T["renders the inline elements of a far region after a scroll"] = function()
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.lua(
    [[
      local lines = {}
      for i = 1, 20000 do
        lines[i] = i % 10 == 1 and ("text *" .. i .. "* end") or ""
      end
      vim.fn.writefile(lines, ...)
    ]],
    { path }
  )
  child.cmd("edit " .. path)
  wait_for_marks(10, 5000)
  eq(marks(10), { "5-6 conceal", "8-9 conceal", "5-9 RubricItalic" })
  eq(child.lua_get(HAS_MARKS:format(10000, 10000)), false)
  child.cmd("normal! 10002Gzz")
  wait_for_marks(10000, 5000)
  eq(marks(10000), { "5-6 conceal", "11-12 conceal", "5-12 RubricItalic" })
end

T["renders far-apart regions shown in two windows"] = function()
  local path = child.lua_get("vim.fn.tempname() .. '.md'")
  child.lua(
    [[
      local lines = {}
      for i = 1, 20000 do
        lines[i] = i % 10 == 1 and ("text *" .. i .. "* end") or ""
      end
      vim.fn.writefile(lines, ...)
    ]],
    { path }
  )
  child.cmd("edit " .. path)
  wait_for_marks(10, 5000)
  child.cmd("split")
  child.cmd("normal! 10002Gzz")
  wait_for_marks(10000, 5000)
  -- Both windows are drawn at once: the top of the file and its middle.
  eq(marks(10), { "5-6 conceal", "8-9 conceal", "5-9 RubricItalic" })
  eq(marks(10000), { "5-6 conceal", "11-12 conceal", "5-12 RubricItalic" })
  -- Nothing between them is.
  eq(child.lua_get(HAS_MARKS:format(5000, 5000)), false)
end

T["renders a buffer of another language through rubric's own parser"] = function()
  local path = child.lua_get("vim.fn.tempname() .. '.lua'")
  child.lua("vim.fn.writefile({ '-- *note* and `code`', 'local x = 1', '' }, ...)", { path })
  child.cmd("edit " .. path)
  child.cmd("normal! G")
  child.cmd("Rubric enable")
  wait_for_marks(0)
  eq(marks(0), {
    "3-4 conceal",
    "8-9 conceal",
    "3-9 RubricItalic",
    "14-15 conceal",
    "15-19 RubricInlineCode",
    "19-20 conceal",
  })
  -- The own parser's inline trees follow the edits.
  child.api.nvim_buf_set_lines(0, 1, 2, false, { "a [link](url)" })
  wait_for_marks(1)
  eq(marks(1), { "2-3 conceal", "2 glyph [↗ ] RubricLink", "3-7 RubricLink", "7-13 conceal" })
end

T["links the highlight groups to standard groups"] = function()
  open_inline()
  local links = {
    RubricItalic = "@markup.italic",
    RubricBold = "@markup.strong",
    RubricStrikethrough = "@markup.strikethrough",
    RubricInlineCode = "ColorColumn",
    RubricLink = "@markup.link.label",
    RubricImage = "@markup.link.label",
  }
  for group, link in pairs(links) do
    eq({ group, child.lua_get(("vim.api.nvim_get_hl(0, { name = %q })"):format(group)).link }, { group, link })
  end
  -- A user's own definition wins over the default link.
  child.cmd("highlight RubricBold gui=underline")
  child.lua('require("rubric.highlights").setup()')
  eq(child.lua_get('vim.api.nvim_get_hl(0, { name = "RubricBold" })').link, nil)
end

T["options"] = MiniTest.new_set()

T["options"]["apply glyphs and highlights"] = function()
  child.lua([[
    require("rubric").setup({
      emphasis = { italic = "Comment", bold = "Error", strikethrough = "Todo" },
      inline_code = { highlight = "Visual" },
      links = { glyph = "L:", highlight = "Underlined" },
      images = { glyph = "", highlight = "Special" },
    })
  ]])
  open_inline(18)
  eq(vim.list_slice(marks(0), 1, 3), { "7-8 conceal", "12-13 conceal", "7-13 Comment" })
  eq(marks(1)[5], "5-13 Error")
  eq(marks(2)[3], "7-18 Todo")
  eq(marks(6)[2], "6-10 Visual")
  eq(marks(11), { "7-8 conceal", "7 glyph [L:] Underlined", "8-12 Underlined", "12-33 conceal" })
  eq(vim.list_slice(marks(14), 1, 3), { "5-6 conceal", "5 glyph [L:] Underlined", "6-24 Underlined" })
  -- An empty glyph: no virtual text at all.
  eq(vim.list_slice(marks(15), 1, 3), { "6-8 conceal", "8-11 Special", "11-21 conceal" })
end

-- With one kind off, its rows of the fixture are raw; `raw` lists those that lose every mark.
local OFF_CASES = {
  { kind = "emphasis", raw = { 0, 1, 2, 3, 4, 5 }, row = 9, expected = 6 },
  { kind = "inline_code", raw = { 6, 7 }, row = 9, expected = 6 },
  { kind = "links", raw = { 11, 12, 14 }, row = 16, expected = 5 },
  { kind = "images", raw = { 15 }, row = 16, expected = 9 },
}

for _, case in ipairs(OFF_CASES) do
  T["options"]["turn " .. case.kind .. " off with enabled = false"] = function()
    child.lua("require('rubric').setup({ [...] = { enabled = false } })", { case.kind })
    open_inline(18)
    local rows = ALL_ROWS
    for _, row in ipairs(case.raw) do
      rows = without(rows, row)
    end
    eq(helpers.mark_rows(child), rows)
    -- A row with several kinds keeps the marks of the others.
    eq(#marks(case.row), case.expected)
    eq(helpers.notifications(child), {})
  end
end

T["options"]["turn links off and leave the image inside a link on"] = function()
  child.lua("require('rubric').setup({ links = { enabled = false } })")
  open_lines({ "[![alt](src)](url)" })
  eq(marks(0), LINKED_IMAGE.image)
end

T["options"]["turn images off and leave the link around an image on"] = function()
  child.lua("require('rubric').setup({ images = { enabled = false } })")
  open_lines({ "[![alt](src)](url)" })
  eq(marks(0), LINKED_IMAGE.link)
end

return T
