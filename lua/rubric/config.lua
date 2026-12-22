---@brief Configuration: defaults, schema validation, merge and access.
--- Every option has an entry in `schema` (the source of truth for allowed keys) and, when it
--- has one, a default in `defaults`. Read options with `get()` at call time rather than caching
--- them. See |rubric-config|.

local M = {}

---@class rubric.config.Heading
---@field glyph string shown in place of the `#` marks of an ATX heading
---@field highlight string highlight group of the heading line

---@class rubric.config.Headings
---@field h1 rubric.config.Heading
---@field h2 rubric.config.Heading
---@field h3 rubric.config.Heading
---@field h4 rubric.config.Heading
---@field h5 rubric.config.Heading
---@field h6 rubric.config.Heading

---@class rubric.config.Emphasis
---@field enabled boolean render emphasis
---@field italic string highlight group of `*text*` and `_text_`
---@field bold string highlight group of `**text**` and `__text__`
---@field strikethrough string highlight group of `~~text~~`

---@class rubric.config.InlineCode
---@field enabled boolean render inline code
---@field highlight string highlight group of the code, without its backticks

---@class rubric.config.Links
---@field enabled boolean render links, reference links and autolinks
---@field glyph string shown before the link's text
---@field highlight string highlight group of the glyph and the link's text

---@class rubric.config.Images
---@field enabled boolean render images
---@field glyph string shown before the image's alt text
---@field highlight string highlight group of the glyph and the alt text

---@class rubric.Config
---@field log_level string|integer log level name or vim.log.levels number
---@field enabled boolean render buffers of the listed filetypes when they open
---@field filetypes string[] filetypes whose buffers are rendered
---@field headings rubric.config.Headings per level: glyph and highlight
---@field emphasis rubric.config.Emphasis italic, bold and strikethrough text
---@field inline_code rubric.config.InlineCode inline code
---@field links rubric.config.Links links, reference links and autolinks
---@field images rubric.config.Images images, shown as their alt text

---@type rubric.Config
M.defaults = {
  log_level = "warn",
  enabled = true,
  filetypes = { "markdown" },
  -- Plain Unicode glyphs, so any font shows them.
  headings = {
    h1 = { glyph = "◉ ", highlight = "RubricH1" },
    h2 = { glyph = "◎ ", highlight = "RubricH2" },
    h3 = { glyph = "○ ", highlight = "RubricH3" },
    h4 = { glyph = "◆ ", highlight = "RubricH4" },
    h5 = { glyph = "◇ ", highlight = "RubricH5" },
    h6 = { glyph = "• ", highlight = "RubricH6" },
  },
  emphasis = {
    enabled = true,
    italic = "RubricItalic",
    bold = "RubricBold",
    strikethrough = "RubricStrikethrough",
  },
  inline_code = { enabled = true, highlight = "RubricInlineCode" },
  links = { enabled = true, glyph = "↗ ", highlight = "RubricLink" },
  images = { enabled = true, glyph = "▨ ", highlight = "RubricImage" },
}

---@alias rubric.config.Validator string|string[]|fun(v: any): boolean, string?

---@class rubric.config.SchemaEntry
---@field type rubric.config.Validator passed to vim.validate
---@field optional? boolean the value may be nil (the option has no default)
---@field open? boolean keys below this path are user-defined and not reported as unknown
---@field desc? string|fun(): string what the option takes, for the validation error; a function is called when the error needs it

local function validate_level(v)
  return require("rubric.log").parse_level(v) ~= nil
end

-- A non-empty list of strings. An empty table would merge as a dictionary and keep the default.
local function validate_string_list(v)
  if type(v) ~= "table" or next(v) == nil or not vim.islist(v) then
    return false
  end
  for _, item in ipairs(v) do
    if type(item) ~= "string" then
      return false
    end
  end
  return true
end

---Schema keyed by dotted path. A `*` segment matches any key, e.g. "filetypes.*".
---@type table<string, rubric.config.SchemaEntry>
M.schema = {
  log_level = {
    type = validate_level,
    desc = 'one of "trace", "debug", "info", "warn", "error", "off", or a vim.log.levels number',
  },
  enabled = { type = "boolean" },
  filetypes = {
    type = validate_string_list,
    desc = "a non-empty list of filetype names (set enabled = false to render none)",
  },
  headings = { type = "table" },
  emphasis = { type = "table" },
  ["emphasis.enabled"] = { type = "boolean" },
  ["emphasis.italic"] = { type = "string" },
  ["emphasis.bold"] = { type = "string" },
  ["emphasis.strikethrough"] = { type = "string" },
  inline_code = { type = "table" },
  ["inline_code.enabled"] = { type = "boolean" },
  ["inline_code.highlight"] = { type = "string" },
  links = { type = "table" },
  ["links.enabled"] = { type = "boolean" },
  ["links.glyph"] = { type = "string" },
  ["links.highlight"] = { type = "string" },
  images = { type = "table" },
  ["images.enabled"] = { type = "boolean" },
  ["images.glyph"] = { type = "string" },
  ["images.highlight"] = { type = "string" },
}

for level = 1, 6 do -- headings.h1 .. headings.h6
  local prefix = "headings.h" .. level
  M.schema[prefix] = { type = "table" }
  M.schema[prefix .. ".glyph"] = { type = "string" }
  M.schema[prefix .. ".highlight"] = { type = "string" }
end

---@type rubric.Config|nil
local current
---@type table|nil
local last_user_opts

-- A non-empty list is a leaf value: it replaces, and its indexes are not option keys.
local function is_list(t)
  return type(t) == "table" and next(t) ~= nil and vim.islist(t)
end

local function is_dict(t)
  return type(t) == "table" and not is_list(t)
end

---Find the schema entry for an option path, trying exact keys before wildcards. The path is
---a list of segments rather than a dotted string, because user keys may contain dots.
---@param schema table<string, rubric.config.SchemaEntry>
---@param segments string[]
---@return rubric.config.SchemaEntry|nil
local function lookup(schema, segments)
  local exact = schema[table.concat(segments, ".")]
  if exact then
    return exact
  end
  for key, entry in pairs(schema) do
    local pattern = vim.split(key, ".", { plain = true })
    if #pattern == #segments then
      local match = true
      for i, seg in ipairs(pattern) do
        if seg ~= "*" and seg ~= segments[i] then
          match = false
          break
        end
      end
      if match then
        return entry
      end
    end
  end
  return nil
end

local function sorted_keys(t)
  local keys = vim.tbl_keys(t)
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  return keys
end

---Validate user options against a schema without changing any state.
---@param opts any user options
---@param schema? table<string, rubric.config.SchemaEntry> defaults to `M.schema`
---@return boolean ok
---@return string|nil err first validation error, prefixed with the dotted option path
---@return string[] unknown dotted paths of unknown options, sorted
function M.validate(opts, schema)
  schema = schema or M.schema
  local unknown = {}
  if type(opts) ~= "table" then
    return false, ("config: expected table, got %s"):format(type(opts)), unknown
  end

  local err
  local function walk(tbl, prefix, open)
    for _, key in ipairs(sorted_keys(tbl)) do
      local value = tbl[key]
      local segments = vim.list_extend(vim.deepcopy(prefix), { tostring(key) })
      local path = table.concat(segments, ".")
      local entry = lookup(schema, segments)
      if entry then
        local desc = entry.desc
        if type(desc) == "function" then
          desc = desc()
        end
        local ok, msg = pcall(vim.validate, path, value, entry.type, entry.optional, desc)
        if not ok then
          err = err or msg
        end
      elseif not open then
        unknown[#unknown + 1] = path
      end
      if is_dict(value) and (entry or open) then
        walk(value, segments, open or (entry ~= nil and entry.open == true))
      end
    end
  end
  walk(opts, {}, false)

  if err then
    return false, err, unknown
  end
  return true, nil, unknown
end

---Merge `src` into `dst` in place: dictionaries merge deeply, lists and scalars replace.
---@param dst table
---@param src table
---@return table dst
local function merge(dst, src)
  for key, value in pairs(src) do
    if is_dict(value) and is_dict(dst[key]) then
      merge(dst[key], value)
    else
      dst[key] = vim.deepcopy(value)
    end
  end
  return dst
end

---Validate and apply user options over the defaults. Each call starts from the defaults
---again, so calling it twice does not stack. On a validation error the previous config is
---kept and an error is shown. Unknown options produce one warning.
---@param opts? table user options
---@return boolean|nil ok
---@return string|nil err
function M.setup(opts)
  local util = require("rubric.util")
  if opts == nil then
    opts = {}
  end
  last_user_opts = vim.deepcopy(opts)
  local ok, err, unknown = M.validate(opts)
  if not ok then
    util.notify("invalid config: " .. err, vim.log.levels.ERROR)
    return nil, err
  end
  if #unknown > 0 then
    util.notify("unknown option(s): " .. table.concat(unknown, ", "), vim.log.levels.WARN)
  end
  current = merge(vim.deepcopy(M.defaults), opts)
  return true
end

---Current configuration. Read-only by contract; returns the defaults if setup() never ran.
---@return rubric.Config
function M.get()
  if not current then
    current = vim.deepcopy(M.defaults)
  end
  return current
end

---The options last passed to setup(), valid or not, or nil. Used by :checkhealth.
---@return table|nil
function M.user_opts()
  return last_user_opts
end

return M
