# The tables clip: text typed into a cell makes the table uneven, and leaving Insert mode aligns it. Tab
# and Shift-Tab move between the cells, and Tab in the last cell adds a row. Run through
# demo/render.sh (mise run demo tables).
#
# The document names the keys, which leave no trace on the screen. The cursor's row shows its source:
# its pipes are ASCII, those of the rendered rows are box lines. A move is waited for in the statusline's
# line:column. The sleeps are the viewer's reading time.

Output demo/out/tables.gif

Set Shell "bash"
Set FontSize 18
Set Width 1280
Set Height 720
Set Padding 12
Set Framerate 25
# The editor's colors (Tokyo Night: demo/init.lua) and the font demo/deps.sh pins.
Set Theme "tokyonight"
Set FontFamily "JetBrainsMono Nerd Font Mono"
Set TypingSpeed 60ms
Set CursorBlink false

# Off camera: the editor on the document, rendered.
Hide
Type "clear && demo/nvim.sh demo/tables/trails.md"
Enter
Wait+Screen@20s /│ Ridge +│/
Type ":echo"
Enter
Show
Sleep 1500ms

# Text typed into a cell pushes the rest of its row out of line.
Down@150ms 7
Wait+Screen@5s /[|] Lake   [|]/
Sleep 700ms
Type "wea"
Type " and waterfall"
Wait+Screen@5s /[|] Lake and waterfall   [|]/
Sleep 1500ms
# Leaving Insert mode aligns the table.
Escape
Wait+Screen@5s /[|] Lake and waterfall [|]   5 km [|]/
Sleep 2s

# From cell to cell: Tab, over the end of a row too, and Shift-Tab back.
Down@100ms 7
Type "0w"
Wait+Screen@5s / 15:3\s/
Sleep 800ms
Tab
Wait+Screen@5s / 15:13\s/
Sleep 600ms
Tab
Wait+Screen@5s / 15:18\s/
Sleep 600ms
Tab
Wait+Screen@5s / 16:3\s/
Sleep 800ms
Shift+Tab
Wait+Screen@5s / 15:18\s/
Sleep 600ms
Shift+Tab
Wait+Screen@5s / 15:13\s/
Sleep 1s

# On to the last cell, where Tab adds a row.
Tab@400ms 4
Wait+Screen@5s / 16:18\s/
Sleep 1s
Tab
Wait+Screen@5s / 17:3\s/
Sleep 500ms
Type "iWest"
Sleep 300ms
Tab
Type "8"
Sleep 300ms
Tab
Type "spring"
Sleep 300ms
Escape
Wait+Screen@5s /[|] West  [|]    8 [|] spring   [|]/
Sleep 2500ms
