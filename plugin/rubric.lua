-- rubric.nvim entry point. Defines the :Rubric command and the FileType autocommand that renders
-- Markdown buffers; every module is loaded on first use.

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
  desc = "rubric.nvim: render Markdown in place",
  complete = function(arglead, cmdline, cursorpos)
    return require("rubric.commands").complete(arglead, cmdline, cursorpos)
  end,
})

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
