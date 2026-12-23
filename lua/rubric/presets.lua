---@brief Glyph presets: the sets of glyphs the `preset` option picks from.
--- A preset is a partial config that holds glyphs only, and `code.label_icon`. It is merged over
--- the defaults and under the user's options (lua/rubric/config.lua), so a glyph set in the
--- config wins over the preset. The quote bar and the rule are box-drawing characters in every
--- preset. See |rubric-presets|.

local M = {}

---The names of the presets, as the `preset` option takes them.
---@type string[]
M.NAMES = { "unicode", "nerd" }

---The preset of the default config.
M.DEFAULT = "unicode"

---What each preset changes in the default config.
---@type table<string, table>
M.glyphs = {
  -- The defaults of lua/rubric/config.lua are the unicode set.
  unicode = {},
  -- Icons of the Nerd Fonts (v3), in the Private Use Areas: they need a Nerd Font.
  nerd = {
    headings = {
      h1 = { glyph = "󰲡 " }, -- U+F0CA1 nf-md-numeric_1_circle_outline
      h2 = { glyph = "󰲣 " }, -- U+F0CA3 nf-md-numeric_2_circle_outline
      h3 = { glyph = "󰲥 " }, -- U+F0CA5 nf-md-numeric_3_circle_outline
      h4 = { glyph = "󰲧 " }, -- U+F0CA7 nf-md-numeric_4_circle_outline
      h5 = { glyph = "󰲩 " }, -- U+F0CA9 nf-md-numeric_5_circle_outline
      h6 = { glyph = "󰲫 " }, -- U+F0CAB nf-md-numeric_6_circle_outline
    },
    bullets = {
      glyphs = {
        "", -- U+F111 nf-fa-circle
        "", -- U+F10C nf-fa-circle_o
        "", -- U+F0C8 nf-fa-square
        "", -- U+F096 nf-fa-square_o
      },
    },
    checkboxes = {
      unchecked = { glyph = "󰄱" }, -- U+F0131 nf-md-checkbox_blank_outline
      checked = { glyph = "󰄵" }, -- U+F0135 nf-md-checkbox_marked_outline
      custom = { ["-"] = { glyph = "󰛲" } }, -- U+F06F2 nf-md-minus_box_outline
    },
    callouts = {
      note = { glyph = "󰋽 " }, -- U+F02FD nf-md-information_outline
      tip = { glyph = "󰌶 " }, -- U+F0336 nf-md-lightbulb_outline
      important = { glyph = "󰅾 " }, -- U+F017E nf-md-comment_alert_outline
      warning = { glyph = "󰀪 " }, -- U+F002A nf-md-alert_outline
      caution = { glyph = "󰳦 " }, -- U+F0CE6 nf-md-alert_octagon_outline
    },
    -- The language's icon before the label of a code block (lua/rubric/icons.lua).
    code = { label_icon = true },
    links = { glyph = "󰌹 " }, -- U+F0339 nf-md-link_variant
    images = { glyph = "󰥶 " }, -- U+F0976 nf-md-image_outline
  },
}

return M
