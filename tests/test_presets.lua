-- The glyph presets as they are drawn: the nerd glyphs of headings, bullets, checkboxes,
-- callouts, links and images (lua/rubric/presets.lua). The config side of the presets is in
-- tests/test_config.lua, the language icons of code blocks in tests/test_code.lua.

local MiniTest = require("mini.test")
local helpers = require("tests.helpers")

local eq = MiniTest.expect.equality
local child = helpers.new_child()

local T = MiniTest.new_set({ hooks = { pre_case = child.setup, post_once = child.stop } })

local char = vim.fn.nr2char

-- One of each element a preset has a glyph for; the cursor goes to the blank last line.
local LINES = {
  "# One", -- row 0
  "###### Six",
  "",
  "- first", -- row 3
  "  - second",
  "    - third",
  "      - fourth",
  "- [ ] todo", -- row 7
  "- [x] done",
  "- [-] partly",
  "",
  "> [!NOTE]", -- row 11
  "> text",
  "",
  "> [!CAUTION]", -- row 14
  "> text",
  "",
  "[text](https://example.com) and ![alt](image.png)", -- row 17
  "",
  "---", -- row 19
  "",
}

local function open(opts)
  if opts then
    child.lua([[require("rubric").setup(...)]], { opts })
  end
  child.o.lines = 30
  child.lua(
    [[
      vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)
      vim.bo.filetype = "markdown"
      vim.treesitter.stop()
      vim.cmd("setlocal syntax=OFF")
      vim.cmd("normal! G")
    ]],
    { LINES }
  )
end

-- What the marks on `row` show in place of the text: "<text>|<highlight group>" of the first
-- chunk of each virtual text, in placing order.
local function shown(row)
  local out = {}
  for _, mark in ipairs(helpers.marks_on(child, row)) do
    if mark.virt_text then
      out[#out + 1] = mark.virt_text[1][1] .. "|" .. tostring(mark.virt_text[1][2])
    end
  end
  return out
end

-- What every element shows, by row.
local function drawn()
  local out = {}
  for _, row in ipairs({ 0, 1, 3, 4, 5, 6, 7, 8, 9, 11, 14, 17 }) do
    out[row] = shown(row)
  end
  -- The quote bar and the rule: one glyph each, and the rule's is repeated across the window.
  out.quote = shown(12)
  out.rule = { vim.fn.strcharpart(shown(19)[1], 0, 1) }
  return out
end

local UNICODE = {
  [0] = { "◉ |RubricH1" },
  [1] = { "• |RubricH6" },
  [3] = { "•|RubricBullet" },
  [4] = { "◦|RubricBullet" },
  [5] = { "▪|RubricBullet" },
  [6] = { "▫|RubricBullet" },
  [7] = { "☐|RubricCheckboxUnchecked" },
  [8] = { "☑|RubricCheckboxChecked" },
  [9] = { "⊟|RubricCheckboxCustom" },
  [11] = { "ℹ Note|RubricCalloutNote", "┃|RubricCalloutNote" },
  [14] = { "✖ Caution|RubricCalloutCaution", "┃|RubricCalloutCaution" },
  [17] = { "↗ |RubricLink", "▨ |RubricImage" },
  quote = { "┃|RubricCalloutNote" },
  rule = { "─" },
}

local NERD = {
  [0] = { char(0xF0CA1) .. " |RubricH1" },
  [1] = { char(0xF0CAB) .. " |RubricH6" },
  [3] = { char(0xF111) .. "|RubricBullet" },
  [4] = { char(0xF10C) .. "|RubricBullet" },
  [5] = { char(0xF0C8) .. "|RubricBullet" },
  [6] = { char(0xF096) .. "|RubricBullet" },
  [7] = { char(0xF0131) .. "|RubricCheckboxUnchecked" },
  [8] = { char(0xF0135) .. "|RubricCheckboxChecked" },
  [9] = { char(0xF06F2) .. "|RubricCheckboxCustom" },
  [11] = { char(0xF02FD) .. " Note|RubricCalloutNote", "┃|RubricCalloutNote" },
  [14] = { char(0xF0CE6) .. " Caution|RubricCalloutCaution", "┃|RubricCalloutCaution" },
  [17] = { char(0xF0339) .. " |RubricLink", char(0xF0976) .. " |RubricImage" },
  -- The same in both presets.
  quote = { "┃|RubricCalloutNote" },
  rule = { "─" },
}

T["the unicode preset draws the default glyphs"] = function()
  open()
  eq(drawn(), UNICODE)
  -- Naming the default preset changes nothing.
  child.lua([[require("rubric").setup({ preset = "unicode" })]])
  eq(drawn(), UNICODE)
  eq(helpers.notifications(child), {})
end

T["the nerd preset draws its glyphs for every element"] = function()
  open({ preset = "nerd" })
  eq(drawn(), NERD)
  eq(helpers.notifications(child), {})
  eq(child.v.errmsg, "")
end

T["the nerd preset applies to rendered buffers when setup() sets it, and is taken back"] = function()
  open()
  eq(drawn(), UNICODE)
  child.lua([[require("rubric").setup({ preset = "nerd" })]])
  eq(drawn(), NERD)
  child.lua([[require("rubric").setup({})]])
  eq(drawn(), UNICODE)
end

T["a glyph of the config is drawn in place of the preset's"] = function()
  open({
    preset = "nerd",
    headings = { h1 = { glyph = "# " } },
    bullets = { glyphs = { "*" } },
    checkboxes = { checked = { glyph = "X" }, custom = { ["-"] = false } },
    callouts = { note = { glyph = "N " } },
    links = { glyph = "> " },
  })
  local expected = vim.deepcopy(NERD)
  expected[0] = { "# |RubricH1" }
  for row = 3, 6 do
    expected[row] = { "*|RubricBullet" }
  end
  expected[8] = { "X|RubricCheckboxChecked" }
  -- A removed state is a plain list item: it shows its bullet.
  expected[9] = { "*|RubricBullet" }
  expected[11] = { "N Note|RubricCalloutNote", "┃|RubricCalloutNote" }
  expected[17] = { "> |RubricLink", char(0xF0976) .. " |RubricImage" }
  eq(drawn(), expected)
  eq(helpers.notifications(child), {})
end

return T
