---@brief rubric's highlight groups, each linked to a standard group by default.
--- Defined with `default = true`, so a colorscheme or the user can override them; defined again
--- on ColorScheme, as `:highlight clear` removes them. See |rubric-highlights|.

local M = {}

M.HEADING_LEVELS = 6

---Define the default links of rubric's groups.
function M.setup()
  for level = 1, M.HEADING_LEVELS do
    -- A group a colorscheme leaves undefined falls back to its parent: `@markup.heading.1.markdown`
    -- to `@markup.heading`, which the default colorscheme links to Title.
    vim.api.nvim_set_hl(0, "RubricH" .. level, { link = ("@markup.heading.%d.markdown"):format(level), default = true })
  end
end

return M
