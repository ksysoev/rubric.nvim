-- Init file of the test runner and of each spec's child Neovim (`nvim --clean -u tests/minit.lua`).
-- Both run from the repository root (scripts/test.sh changes to it).

local root = vim.fn.getcwd()

-- rubric first, so its plugin/rubric.lua loads with the other plugins and :Rubric exists.
vim.opt.runtimepath:prepend(root)
vim.opt.runtimepath:append(root .. "/.tests/mini.test")
-- What rubric draws Mermaid diagrams with.
vim.opt.runtimepath:append(root .. "/.tests/mermaid-text.lua")

vim.o.swapfile = false
