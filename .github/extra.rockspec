-- The description of every rubric.nvim rockspec. The release workflow (.github/workflows/release.yml) passes
-- this file to luarocks-tag-release as its `template`, and Lux merges it over the rockspec the action
-- generates. Lux takes `description` as a whole: this table replaces the generated one, so summary, license
-- and homepage are here too. Keep the summary equal to the GitHub repository's description and the homepage
-- to its website. Never set `version` or `source` here: the action generates them.
--
-- luarocks.org fills a module's page from the first rockspec uploaded only. A later change to the text below
-- reaches https://luarocks.org/modules/ksysoev/rubric.nvim by hand: paste `detailed` (and the labels) into the
-- module's Edit form there. This file is the source of truth for both.
--
-- `detailed` is plain text: luarocks.org renders blank lines as paragraphs and does not parse Markdown.
--
-- Lux ignores a `description` it cannot read (a bad URL, a wrong type) and keeps the generated one, without
-- failing: after a change here, read the rockspec the Rock (test mode) job prints (step "Generate rockspec"),
-- not only its status.
description = {
  summary = "Render Markdown in Neovim, in place: the most complete Markdown support, with Mermaid diagrams, syntax-highlighted code blocks and more.",
  detailed = [[
rubric.nvim renders Markdown in the buffer you edit, not in a preview beside it. It only draws over the text and never changes it, and the line under the cursor shows its source.

Features:
- Rendering in place: headings, lists, checkboxes, block quotes, callouts, tables, code blocks, emphasis, links and images.
- Mermaid diagrams: flowcharts, sequence, class, state and ER diagrams, gantt and pie charts, mindmaps and every other type of Mermaid, drawn as text by mermaid-text.lua, with no external tool and no image protocol.
- Lists and checkboxes: toggle a checkbox with a key; Enter, o and O continue a list and keep its numbers right.
- Tables: borders and aligned columns, Tab to move between the cells, and the source aligned when you leave Insert mode.
- Plain Unicode glyphs by default, Nerd Font icons with one option.

Requirements: Neovim 0.11 or later, and mermaid-text.lua, which is installed with this rock. No setup() call needed.

Install with rocks.nvim: :Rocks install rubric.nvim
Then open a Markdown file, and see :help rubric.

Documentation: https://ksysoev.github.io/rubric.nvim/
Source and issues: https://github.com/ksysoev/rubric.nvim]],
  license = "MIT",
  homepage = "https://ksysoev.github.io/rubric.nvim/",
  issues_url = "https://github.com/ksysoev/rubric.nvim/issues",
  maintainer = "Kirill Sysoev <k.sysoev@me.com>",
  labels = { "neovim", "markdown", "mermaid" },
}
