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
