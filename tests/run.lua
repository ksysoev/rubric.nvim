-- Run the specs: the ones in $RUBRIC_TEST_FILES (one path per line), else every
-- tests/**/test_*.lua. Sourced by scripts/test.sh in the headless runner Neovim.

local MiniTest = require("mini.test")

local files = vim.split(vim.env.RUBRIC_TEST_FILES or "", "\n", { trimempty = true })

-- A case's id starts with its file's path as given, and its reference screenshot is named
-- after the id: give every file as `tests/...`, relative to the repo root (the cwd), however
-- it was typed (`./tests/...`, an absolute path), so it finds its reference.
local root = vim.fs.normalize(vim.fn.getcwd()) .. "/"
for i, file in ipairs(files) do
  local full = vim.fs.normalize(vim.fn.fnamemodify(file, ":p"))
  if vim.startswith(full, root) then
    files[i] = full:sub(#root + 1)
  end
end

---@type table|nil
local opts
if #files > 0 then
  opts = {
    collect = {
      find_files = function()
        return files
      end,
    },
  }
end

-- The stdout reporter quits with exit code 1 when a case fails, else 0. An error before it
-- runs would leave the headless Neovim waiting: quit with an error exit code instead.
local ok, err = pcall(MiniTest.run, opts)
if not ok then
  vim.api.nvim_echo({ { "test: " .. tostring(err) .. "\n" } }, true, { err = true })
  vim.cmd("cquit 1")
end
