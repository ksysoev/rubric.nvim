; extends

; Code blocks tagged `c++`, `c#` or `{.python}` (the grammar gives `.python` as the language).
; Neovim takes a language name made of letters, digits, `_` and `-` only, so these are rewritten
; to one: `c_plus_plus`, `c_hash`, `python`. rubric registers the names it has an alias for under
; the same rewriting: keep it equal to normalize() in lua/rubric/languages.lua.
; Built-in directives only: this file is read for every Markdown tree, rendered by rubric or not.
; `_rubric` tells a query with this pattern from one without it (lua/rubric/render.lua).
((fenced_code_block
  (info_string
    (language) @injection.language)
  (code_fence_content) @injection.content) @_rubric
  (#lua-match? @injection.language "[.+#]")
  (#gsub! @injection.language "^%." "")
  (#gsub! @injection.language "%+" "_plus")
  (#gsub! @injection.language "#" "_hash"))

; Code blocks whose Pandoc attributes do not start with the class: `{ .python }` (the grammar gives
; no language) and `{#id key="value" .python}` (it gives `#id`). The language is taken from the whole
; info string: without the values in quotes, the `key=value` pairs and the ids, the class comes
; first. An info string with no class there (`{python .x}`, `{#id}`) keeps its brace, and Neovim
; takes no such name. The frontiers (`%f`) keep a pattern from being tried again at every character of
; a long word, which would freeze Neovim. Keep this equal to pandoc_class() in lua/rubric/languages.lua.
((fenced_code_block
  (info_string) @injection.language
  (code_fence_content) @injection.content)
  (#lua-match? @injection.language "^{")
  (#not-lua-match? @injection.language "^{%.")
  (#gsub! @injection.language "=\"[^\"]*\"" "=")
  (#gsub! @injection.language "='[^']*'" "=")
  (#gsub! @injection.language "%f[^%s{}][^%s{}]+=[^%s}]*" "")
  (#gsub! @injection.language "([%s{])#[^%s}]*" "%1")
  (#gsub! @injection.language "^{%s*%.([^%s},]+)%f[%s},][^}]*}%s*$" "%1")
  (#gsub! @injection.language "%+" "_plus")
  (#gsub! @injection.language "#" "_hash"))
