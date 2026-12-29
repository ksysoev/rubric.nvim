-- What lazy.nvim reads from the root of an installed plugin: it adds this spec to the user's own, so
-- `{ "ksysoev/rubric.nvim" }` installs the package that draws Mermaid diagrams too. Keep the version
-- the one of the rock's dependency (.github/workflows/release.yml).
-- selene: allow(mixed_table)
return {
  "ksysoev/rubric.nvim",
  dependencies = {
    { "ksysoev/mermaid-text.lua", version = ">=0.1.0" },
  },
}
