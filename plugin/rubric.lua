-- rubric.nvim entry point. Only defines the :Rubric command; every module is loaded on first use.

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
