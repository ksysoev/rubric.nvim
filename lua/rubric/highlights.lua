---@brief rubric's highlight groups, each linked to a standard group by default.
--- Defined with `default = true`, so a colorscheme or the user can override them; defined again
--- on ColorScheme, as `:highlight clear` removes them. See |rubric-highlights|.

local M = {}

M.HEADING_LEVELS = 6

---The default link of each group other than the heading ones.
---@type table<string, string>
M.LINKS = {
  RubricBullet = "@markup.list",
  RubricCheckboxUnchecked = "@markup.list.unchecked",
  RubricCheckboxChecked = "@markup.list.checked",
  RubricCheckboxCustom = "@markup.list",
  RubricQuote = "@markup.quote",
  RubricRule = "@punctuation.special",
  -- The colors GitHub gives its callouts map to the diagnostic ones of a colorscheme.
  RubricCalloutNote = "DiagnosticInfo",
  RubricCalloutTip = "DiagnosticOk",
  RubricCalloutImportant = "DiagnosticHint",
  RubricCalloutWarning = "DiagnosticWarn",
  RubricCalloutCaution = "DiagnosticError",
  -- A group that sets a background only in most colorschemes: the band keeps the code's colors.
  RubricCode = "ColorColumn",
  RubricCodeLabel = "@label",
  -- The boxes and lines of a diagram are quiet, its text is the buffer's own.
  RubricMermaidNode = "FloatBorder",
  RubricMermaidText = "Normal",
  RubricMermaidEdge = "@punctuation.special",
  RubricMermaidHint = "DiagnosticHint",
  RubricItalic = "@markup.italic",
  RubricBold = "@markup.strong",
  RubricStrikethrough = "@markup.strikethrough",
  -- A group with a background in most colorschemes: inline code stands out by it.
  RubricInlineCode = "ColorColumn",
  RubricLink = "@markup.link.label",
  RubricImage = "@markup.link.label",
}

---Define the default links of rubric's groups.
function M.setup()
  for level = 1, M.HEADING_LEVELS do
    -- A group a colorscheme leaves undefined falls back to its parent: `@markup.heading.1.markdown`
    -- to `@markup.heading`, which the default colorscheme links to Title.
    vim.api.nvim_set_hl(0, "RubricH" .. level, { link = ("@markup.heading.%d.markdown"):format(level), default = true })
  end
  for group, link in pairs(M.LINKS) do
    vim.api.nvim_set_hl(0, group, { link = link, default = true })
  end
end

return M
