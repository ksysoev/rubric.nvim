---@brief The conceals of Neovim's bundled Markdown syntax file, turned off in rendered buffers.
--- Without tree-sitter highlighting (the default in Neovim 0.11, and after
--- `vim.treesitter.stop()`) Markdown is highlighted by `syntax/markdown.vim`. It hides emphasis
--- and strikethrough markers, and the fences of the languages in `g:markdown_fenced_languages`,
--- once 'conceallevel' is 2: also `*` and `_` that are no emphasis to tree-sitter, in text whose
--- width rubric measured without that. The file reads `g:markdown_syntax_conceal` while it is
--- loaded, so `apply()` loads the buffer's syntax again with that variable at 0 for the moment;
--- `restore()` loads it once more with the user's value. Other syntax files are left alone. The
--- tree-sitter side is lua/rubric/conceals.lua.

local M = {}

local CONCEAL_VAR = "markdown_syntax_conceal"

---The groups the syntax file conceals the ends of. Several, as a user's `after/syntax` file may
---clear some of them.
local GROUPS = { "markdownItalic", "markdownBold", "markdownBoldItalic", "markdownStrike" }

---The buffers whose syntax was loaded again without its conceals.
---@type table<integer, boolean>
local stripped = {}

---Run `fn` with `buf` current, in a window that shows the buffer's syntax: not one with its own
---(`:ownsyntax`), unless there is no other.
---@param buf integer
---@param fn fun()
local function in_buffer(buf, fn)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.w[win].current_syntax == nil then
      vim.api.nvim_win_call(win, fn)
      return
    end
  end
  vim.api.nvim_buf_call(buf, fn)
end

---The definitions of GROUPS in the syntax of `buf`, as `:syntax list` shows them.
---@param buf integer
---@return string items empty when the buffer's syntax has none of them
local function syntax_items(buf)
  local parts = {}
  in_buffer(buf, function()
    for _, group in ipairs(GROUPS) do
      -- Throws for a group that does not exist (E28).
      local ok, result = pcall(vim.api.nvim_exec2, "syntax list " .. group, { output = true })
      if ok and result.output:find("matchgroup=", 1, true) then
        parts[#parts + 1] = result.output
      end
    end
  end)
  return table.concat(parts, "\n")
end

---Whether the Markdown syntax file in use is the one Neovim ships: the first on 'runtimepath'. A
---plugin's (or the user's) comes before it, and usually keeps it from loading.
---@return boolean
local function is_bundled()
  local first = vim.api.nvim_get_runtime_file("syntax/markdown.{vim,lua}", true)[1]
  local bundled = vim.uv.fs_realpath(vim.env.VIMRUNTIME .. "/syntax/markdown.vim")
  return first ~= nil and bundled ~= nil and vim.uv.fs_realpath(first) == bundled
end

---Load the syntax of `buf` again: setting 'syntax', to the value it has, does that. Also while
---'eventignore' has the `Syntax` event, which would load nothing: the buffer would keep the
---conceals it should lose, or stay without those it should get back. An error in a syntax file
---(a language in `g:markdown_fenced_languages` without one) was shown when the syntax was first
---loaded: `silent!` goes on after it, as that load did, where an API call would stop there and
---leave the buffer without colors.
---@param buf integer
local function reload(buf)
  local ignored = vim.o.eventignore
  local ok, err = pcall(in_buffer, buf, function()
    if ignored ~= "" then
      vim.o.eventignore = ""
    end
    vim.cmd("silent! let &l:syntax = &l:syntax")
  end)
  if ignored ~= "" then
    vim.o.eventignore = ignored
  end
  if not ok then
    require("rubric.log").warn("conceals: could not load the syntax of buffer %d again: %s", buf, err)
  end
end

---Turn the conceals of the bundled syntax file off in `buf`. Does nothing when the buffer has
---tree-sitter highlighting, or when its syntax has no such conceals (another syntax, none, or
---loaded without them already).
---
---Not to be called from a `Syntax` autocommand: setting 'syntax' to the same value loads nothing
---there.
---@param buf integer
function M.apply(buf)
  if vim.b[buf].ts_highlight or not syntax_items(buf):find("concealends", 1, true) or not is_bundled() then
    return
  end
  local value = vim.g[CONCEAL_VAR]
  -- Throws for a locked variable: the syntax is left as it is then.
  local ok, err = pcall(vim.api.nvim_set_var, CONCEAL_VAR, 0)
  if not ok then
    require("rubric.log").warn("conceals: could not set g:%s: %s", CONCEAL_VAR, err)
    return
  end
  reload(buf)
  vim.g[CONCEAL_VAR] = value
  stripped[buf] = true
end

---Give `buf` the conceals of its syntax file back, when `apply()` turned them off and the buffer
---still has that syntax.
---@param buf integer
function M.restore(buf)
  local was_stripped = stripped[buf]
  stripped[buf] = nil
  if not was_stripped or not vim.api.nvim_buf_is_loaded(buf) or vim.b[buf].ts_highlight then
    return
  end
  -- Not decided by whether the items conceal: those of an `after/syntax` file may, in both cases.
  if syntax_items(buf) ~= "" then
    reload(buf)
  end
end

---Forget `buf`, which is being unloaded.
---@param buf integer
function M.forget(buf)
  stripped[buf] = nil
end

return M
