-- rubric.nvim entry point. Defines the :Rubric command, the <Plug> mappings of the editing helpers
-- and the FileType autocommand that renders Markdown buffers; every module is loaded on first use.

if vim.g.loaded_rubric then
  return
end
vim.g.loaded_rubric = true

if vim.fn.has("nvim-0.11") == 0 then
  vim.notify("[rubric] requires Neovim >= 0.11", vim.log.levels.WARN)
  return
end

vim.api.nvim_create_user_command("Rubric", function(opts)
  require("rubric.commands").run(opts)
end, {
  nargs = "*",
  -- For the subcommands that take one (:Rubric checkbox, :Rubric table align); the others ignore it.
  range = true,
  desc = "rubric.nvim: render Markdown in place",
  complete = function(arglead, cmdline, cursorpos)
    return require("rubric.commands").complete(arglead, cmdline, cursorpos)
  end,
})

-- Global, so it exists in every buffer and whatever `keymaps.checkbox` is: the key of a rendered
-- buffer maps to it (lua/rubric/keymaps.lua), and so can a mapping of the user's.
vim.keymap.set({ "n", "x" }, "<Plug>(rubric-checkbox)", function()
  return require("rubric.checkbox").operator()
end, { expr = true, desc = "Rubric: toggle checkbox" })

-- Not expression mappings: they change the buffer or draw it again. Where they have nothing to do,
-- the key does what it does without rubric (fallback() in lua/rubric/keymaps.lua).
vim.keymap.set("i", "<Plug>(rubric-list-enter)", function()
  require("rubric.continue").enter()
end, { desc = "Rubric: continue list" })
vim.keymap.set("n", "<Plug>(rubric-list-below)", function()
  require("rubric.continue").below()
end, { desc = "Rubric: new list item below" })
vim.keymap.set("n", "<Plug>(rubric-list-above)", function()
  require("rubric.continue").above()
end, { desc = "Rubric: new list item above" })
vim.keymap.set({ "n", "i" }, "<Plug>(rubric-table-next)", function()
  require("rubric.navigate").press(1)
end, { desc = "Rubric: next table cell" })
vim.keymap.set({ "n", "i" }, "<Plug>(rubric-table-prev)", function()
  require("rubric.navigate").press(-1)
end, { desc = "Rubric: previous table cell" })
vim.keymap.set("n", "<Plug>(rubric-scroll-left)", function()
  require("rubric.scroll").press(-1)
end, { desc = "Rubric: scroll wide block left" })
vim.keymap.set("n", "<Plug>(rubric-scroll-right)", function()
  require("rubric.scroll").press(1)
end, { desc = "Rubric: scroll wide block right" })

-- The command itself: it changes no buffer, and tells when there is no diagram to open.
vim.keymap.set("n", "<Plug>(rubric-mermaid)", "<Cmd>Rubric mermaid<CR>", { desc = "Rubric: open Mermaid diagram" })

vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("rubric.filetype", { clear = true }),
  desc = "rubric.nvim: render buffers of the configured filetypes",
  callback = function(args)
    require("rubric.attach").on_filetype(args.buf)
  end,
})

-- Loaded after startup (a plugin manager's lazy loading): buffers opened before missed FileType.
if vim.v.vim_did_enter == 1 then
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype ~= "" then
      require("rubric.attach").on_filetype(buf)
    end
  end
end
