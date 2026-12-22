---@brief rubric's version, read from where it is installed.
--- A LuaRocks install copies rubric's runtime directories (plugin/, doc/, …) into
--- `<tree>/lib/luarocks/rocks-5.1/rubric.nvim/<ver>-<rev>/`, so the path of plugin/rubric.lua gives
--- the version; any other install (a git checkout) is "dev". rocks.nvim reaches that directory
--- through a symlink, so M.get() resolves the path first.

local M = {}

---The version in a rock's install path: the `<ver>` of a `rocks-<lua>/rubric.nvim/<ver>-<rev>`
---part of `path` (`<rev>` digits; `0.2.0-rc.1-1` gives `0.2.0-rc.1`), nil when it has none.
---Backslashes count as `/`. Pure.
---@param path string|nil
---@return string|nil
function M.parse(path)
  if type(path) ~= "string" then
    return nil
  end
  local parts = vim.split((path:gsub("\\", "/")), "/", { plain = true, trimempty = true })
  for i = 1, #parts - 2 do
    if parts[i]:match("^rocks%-") and parts[i + 1] == "rubric.nvim" then
      local version = parts[i + 2]:match("^(.+)%-%d+$")
      if version then
        return version
      end
    end
  end
  return nil
end

---rubric's version: the one in the install path of `path` (resolved, so a symlink to the rock's
---directory counts), else "dev". `path` defaults to the plugin/rubric.lua on 'runtimepath'.
---@param path? string
---@return string
function M.get(path)
  if path == nil then
    path = vim.api.nvim_get_runtime_file("plugin/rubric.lua", false)[1]
  end
  if path == nil then
    return "dev"
  end
  return M.parse(vim.uv.fs_realpath(path) or path) or "dev"
end

return M
