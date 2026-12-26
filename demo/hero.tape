# The hero clip: a project's page opens as raw Markdown, `:Rubric enable` renders it, and the cursor
# walks down through it: headings, a task list, a callout, a table, a Lua code block and a Mermaid
# diagram. Each line it rests on shows its source. Run through demo/render.sh (mise run demo hero).
#
# Each element is waited for in its rendered form (its glyph, its frame), so a take where one is not
# rendered fails, and then in its source, with the cursor on it. The sleeps are the viewer's reading
# time.

Output demo/out/hero.gif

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

# Off camera: the editor on the document, its rendering off.
Hide
Type "clear && demo/nvim.sh demo/hero/trail-map.md"
Enter
Wait+Screen@20s /Offline hiking maps/
Type ":Rubric disable"
Enter
Wait+Screen@5s /- \[x\] Vector tiles/
Type ":echo"
Enter
Show

# Raw text, then rendered.
Sleep 1500ms
Type ":Rubric enable"
Sleep 300ms
Enter
Wait+Screen@5s /󰲣 Release 2[.]0/
Wait+Screen@5s /󰄵 Vector tiles/
Wait+Screen@5s /┃ 󰀪 Warning/
Wait+Screen@5s /│ Alps +│ 420 MB │/
Sleep 2s

# The heading, the task list and the callout: each line shows its source while the cursor is on it.
Down@100ms 5
Wait+Screen@5s /## Release 2[.]0/
Sleep 900ms
Down@100ms 4
Wait+Screen@5s /- \[ \] Share a route/
Sleep 1200ms
Down@100ms 4
Wait+Screen@5s /> \[!WARNING\]/
Sleep 1200ms

# A row of the table.
Down@100ms 7
Wait+Screen@5s /[|] Alps [|] 420 MB/
Sleep 1500ms

# The code block, then the diagram below it.
Down@100ms 17
# The code block's label, in place of its fence.
Wait+Screen@5s /[^ `] lua/
Wait+Screen@5s /│ Pick region ├/
Sleep 2500ms
# Into the diagram: the block shows its source, and is drawn again when the cursor leaves it.
Down@100ms 4
Wait+Screen@5s /A\[Pick region\] --> B/
Sleep 1800ms
Down@100ms 6
Wait+Screen@5s /│ Pick region ├/
Sleep 3s
