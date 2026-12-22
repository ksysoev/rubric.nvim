---@mod rubric rubric.nvim
---@brief Render Markdown in Neovim, in place.
--- This module stays thin: public functions require their feature module when called.

local M = {}

---Configure rubric. Calling it is optional; without it the defaults apply. See |rubric-config|.
---@param opts? rubric.Config|table user options, merged over the defaults
---@return boolean|nil ok
---@return string|nil err validation error, also shown to the user
function M.setup(opts)
  return require("rubric.config").setup(opts)
end

---rubric's version: the release it was installed from, or "dev". See |rubric.version()|.
---@return string
function M.version()
  return require("rubric.version").get()
end

return M
