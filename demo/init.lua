-- The demo's editor config: this checkout of rubric with the `nerd` preset, Tokyo Night, file icons
-- and a lualine statusline, and nothing of the user's own. demo/nvim.sh starts Neovim with it, once
-- demo/render.sh has fetched the plugins at the commits demo/deps.sh pins. rubric itself needs
-- only mermaid-text.lua, for the diagrams.

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.runtimepath:prepend(root)
vim.opt.packpath:prepend(root .. "/.tests/demo")

for _, plugin in ipairs({ "mermaid-text.lua", "tokyonight.nvim", "nvim-web-devicons", "lualine.nvim" }) do
  local ok, err = pcall(vim.cmd.packadd, plugin)
  if not ok then
    -- Quit rather than leave a half-made editor for the tape to record: the tape's wait then fails.
    -- selene: allow(incorrect_standard_library_use)
    io.stderr:write(("demo: %s is missing (run the demo with `mise run demo`): %s\n"):format(plugin, err))
    vim.cmd.cquit()
  end
end

vim.o.termguicolors = true
vim.o.number = true
vim.o.signcolumn = "no"
vim.o.cursorline = true
vim.o.scrolloff = 8
vim.o.showmode = false
vim.o.mouse = ""
vim.cmd.colorscheme("tokyonight-night")
require("nvim-web-devicons").setup()
require("lualine").setup({
  options = { theme = "tokyonight", globalstatus = true },
  sections = { lualine_b = {}, lualine_x = { "filetype" } },
})

---@type table the options set here; setup() merges them over the defaults
local opts = { preset = "nerd" }
require("rubric").setup(opts)
