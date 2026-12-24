---@brief The languages of code blocks: from the name after a fence to a tree-sitter parser, or
--- to a Vim regex syntax when there is no parser (M.syntax(), |rubric-code-syntax|).
--- Neovim's Markdown injection colors a block when its language names a parser, or a filetype
--- registered to one (`vim.treesitter.language.register()`). The names people write (`sh`, `js`,
--- `yml`) are neither, so rubric registers them from the alias table of the config. The
--- registration is global to the Neovim session, like every other: a name that is taken, by a
--- parser or by an earlier registration, is left alone. See |rubric-code-aliases|.
--- Neovim rejects a name with other characters than letters, digits, `_` and `-`.
--- queries/markdown/injections.scm rewrites the ones people write (`c++`, `c#`, `{.python}`) to
--- a name it takes, and normalize() does the same here.

local M = {}

---The aliases rubric registered, with their parsers.
---@type table<string, string>
local registered = {}

---The parser of each language name looked up so far (false: none). A failed
---`vim.treesitter.language.add()` searches the runtimepath every time, so misses are kept too.
---@type table<string, string|false>
local resolved = {}

---The Vim syntax of each language name looked up so far (false: none).
---@type table<string, string|false>
local syntaxes = {}

-- Scripts in Neovim's syntax/ directory that are not the syntax of a language: sourcing one
-- turns syntax highlighting on or off for the session, opens a window or converts the buffer.
local NOT_A_SYNTAX = {
  ["2html"] = true,
  colortest = true,
  hitest = true,
  manual = true,
  nosyntax = true,
  syncolor = true,
  synload = true,
  syntax = true,
  whitespace = true,
}

-- Well-known names whose syntax file has another name, and that are neither a parser nor a
-- default alias. Tried last.
---@type table<string, string>
local SYNTAX_NAMES = {
  tsx = "typescriptreact",
}

---How many times register() changed a registration. A buffer parsed before the last change has
---code blocks that were read with other aliases.
local generation = 0

---The language `text` names, `text` being the language of a code block as the Markdown parser
---gives it: without the `.` of a Pandoc class (`.python` in `{.python}`).
---@param text string
---@return string
function M.name(text)
  return (text:gsub("^%.", ""))
end

---The first class of the Pandoc attributes `info` (`python` in `{ .python }` and in
---`{#id key="value" .python}`), `info` being the text after a fence. Nil when it is not made of
---attributes only, or when something else than an id or a `key=value` pair comes before the class
---(`{python .x}`). Nil too when the class comes right after the brace: the Markdown parser gives
---that one as the language. The same steps as in queries/markdown/injections.scm, which says what
---the frontiers are for: keep the two equal.
---@param info string
---@return string|nil
function M.pandoc_class(info)
  if not info:match("^{[^.]") then
    return nil
  end
  local rest = info:gsub('="[^"]*"', "="):gsub("='[^']*'", "=")
  rest = rest:gsub("%f[^%s{}][^%s{}]+=[^%s}]*", ""):gsub("([%s{])#[^%s}]*", "%1")
  return rest:match("^{%s*%.([^%s},]+)%f[%s},][^}]*}%s*$")
end

---A language name as Neovim's injection reads it: rewritten by queries/markdown/injections.scm
---(no leading `.`, `+` as `_plus`, `#` as `_hash`: keep the two equal), then by `resolve_lang()`
---in vim/treesitter/languagetree.lua (lower case, `-` as `_`). So `c++` is `c_plus_plus`. Nil for
---a name that is still not made of letters, digits and `_`: Neovim rejects those.
---@param name string
---@return string|nil
local function normalize(name)
  local lang = M.name(name):gsub("%+", "_plus"):gsub("#", "_hash")
  lang = lang:gsub("%s+", ""):lower():gsub("%-", "_")
  if not lang:match("^[%w_]+$") then
    return nil
  end
  return lang
end

---Whether the parser of `lang` can be loaded.
---@param lang string
---@return boolean
local function has_parser(lang)
  -- 0.11 and 0.12 return nil and a message for a missing parser; some versions throw instead.
  local ok, added = pcall(vim.treesitter.language.add, lang)
  return ok and added == true
end

---Whether a parser named `name` is installed. Looked up as a file, not loaded: a registered alias
---would make `vim.treesitter.language.add()` look for the parser the alias points to.
---@param name string
---@return boolean
local function has_parser_file(name)
  return #vim.api.nvim_get_runtime_file(("parser/%s.*"):format(name), false) > 0
end

---Whether `alias` is free to be registered: no parser has that name, and nobody else registered
---the name to a language.
---@param alias string
---@return boolean
local function is_free(alias)
  if has_parser_file(alias) then
    return false
  end
  -- get_lang() gives the name itself when it is not registered.
  local lang = vim.treesitter.language.get_lang(alias)
  return lang == nil or lang == alias or lang == registered[alias]
end

---Register `aliases` with Neovim, and take back the ones rubric registered before that are no
---longer in the table (a later setup() removed them), or whose name is now the name of an
---installed parser.
---@param aliases table<string, string|false> language name to parser; false: no alias
---@return boolean changed whether a registration changed
function M.register(aliases)
  local changed = false
  ---@type table<string, string>
  local wanted = {}
  for alias, parser in pairs(aliases) do
    local name = normalize(alias)
    if name and parser then
      wanted[name] = parser
    end
  end
  for name, parser in pairs(registered) do
    if wanted[name] ~= parser or has_parser_file(name) then
      -- There is no call that removes a registration: registering the name to itself gives what
      -- an unregistered name gives. Not when somebody else registered the name since.
      if vim.treesitter.language.get_lang(name) == parser then
        vim.treesitter.language.register(name, name)
      end
      registered[name] = nil
      changed = true
    end
  end
  for name, parser in pairs(wanted) do
    if registered[name] ~= parser and is_free(name) then
      vim.treesitter.language.register(parser, name)
      registered[name] = parser
      changed = true
    end
  end
  if changed then
    generation = generation + 1
    M.reset()
  end
  return changed
end

---A number that changes whenever register() changes a registration.
---@return integer
function M.generation()
  return generation
end

---The parser Neovim's injection uses for the language `name` of a code block, when it is
---installed.
---@param name string the language as written after the fence
---@return string|nil parser
function M.resolve(name)
  local lang = normalize(name)
  if not lang then
    return nil
  end
  local known = resolved[lang]
  if known == nil then
    known = false
    if has_parser(lang) then
      known = lang
    else
      local target = vim.treesitter.language.get_lang(lang)
      if target and target ~= lang and has_parser(target) then
        known = target
      end
    end
    resolved[lang] = known
  end
  return known or nil
end

---Whether Vim has a regex syntax named `name`: a file syntax/<name>.vim or .lua in the runtime.
---@param name string
---@return boolean
local function has_syntax_file(name)
  if NOT_A_SYNTAX[name] then
    return false
  end
  for _, extension in ipairs({ "vim", "lua" }) do
    if #vim.api.nvim_get_runtime_file(("syntax/%s.%s"):format(name, extension), false) > 0 then
      return true
    end
  end
  return false
end

---The alias the user wrote for the language `lang` themselves: the one of the active config,
---when it is not the default for the name.
---@param lang string a normalized name
---@return string|nil
local function user_alias(lang)
  local config = require("rubric.config")
  for name, alias in pairs(config.get().code.aliases) do
    -- The names of the config are as people write them (`c++`).
    if normalize(name) == lang and alias and alias ~= config.defaults.code.aliases[name] then
      return alias
    end
  end
  return nil
end

---The names a syntax file of the language `lang` may have, in the order they are tried: the
---alias the user wrote for the name (an explicit choice, so it wins over a syntax file that
---happens to have the name), the name itself (`jsonc` and `zsh` have a syntax of their own,
---better than the one of the parser a default alias gives them), the parser the name is
---registered to (`rs` is `rust`), that parser's filetypes (`c_sharp` is `cs`) and, last, the
---name in SYNTAX_NAMES.
---@param lang string a normalized name
---@return string[]
local function syntax_candidates(lang)
  local candidates = {}
  candidates[#candidates + 1] = user_alias(lang)
  candidates[#candidates + 1] = lang
  local target = vim.treesitter.language.get_lang(lang)
  if target and target ~= lang then
    candidates[#candidates + 1] = target
  end
  local ok, filetypes = pcall(vim.treesitter.language.get_filetypes, target or lang)
  if ok and type(filetypes) == "table" then
    vim.list_extend(candidates, filetypes)
  end
  candidates[#candidates + 1] = SYNTAX_NAMES[lang]
  return candidates
end

---The Vim regex syntax (`syntax/<name>.vim`) for the language `name` of a code block, when the
---runtime has one. Whether the language has a parser is not looked at: the caller prefers
---tree-sitter (M.resolve()).
---@param name string the language as written after the fence
---@return string|nil syntax made of letters, digits and `_`
function M.syntax(name)
  local lang = normalize(name)
  if not lang then
    return nil
  end
  local known = syntaxes[lang]
  if known == nil then
    known = false
    for _, candidate in ipairs(syntax_candidates(lang)) do
      -- A filetype registered by somebody else may be any string: it goes into a command.
      if type(candidate) == "string" and candidate:match("^[%w_]+$") and has_syntax_file(candidate) then
        known = candidate
        break
      end
    end
    syntaxes[lang] = known
  end
  return known or nil
end

---Forget which languages have a parser or a syntax file: one may have been installed, or
---registered, since.
function M.reset()
  resolved = {}
  syntaxes = {}
end

return M
