# The lists clip: Ctrl-Space toggles a checkbox, and several in a Visual selection. Enter and `o`
# continue a bullet, a numbered and a task item, and the numbers after a new item are updated. Run
# through demo/render.sh (mise run demo lists).
#
# The document's headings name the keys, which leave no trace on the screen. VHS and its terminal pass
# Ctrl-Space through to Neovim, so the clip uses the real key. Each step is waited for in the text its
# key brings. The sleeps are the viewer's reading time.

Output demo/out/lists.gif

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
Type "clear && demo/nvim.sh demo/lists/trip.md"
Enter
Wait+Screen@20s /󰄱 Book the hut/
Type ":echo"
Enter
Show
Sleep 1500ms

# One checkbox. The cursor's line shows its source.
Down@150ms 4
Wait+Screen@5s /- \[ \] Book the hut/
Sleep 700ms
Ctrl+Space
Wait+Screen@5s /- \[x\] Book the hut/
Sleep 1200ms

# Several, in a Visual selection.
Down@150ms 1
Type "V"
Down@200ms 2
Wait+Screen@5s /V-LINE/
Sleep 700ms
Ctrl+Space
Wait+Screen@5s /- \[x\] Charge the lamp/
Wait+Screen@5s /󰄵 Fill the bottles/
Wait+Screen@5s /󰄵 Print the map/
Sleep 1500ms

# A bullet: Enter at the end of an item starts the next one, and so does `o` below it.
Down@80ms 6
Wait+Screen@5s /- Boots/
Type "A"
Enter
Sleep 400ms
Type "Water filter"
Wait+Screen@5s /- Water filter/
Sleep 500ms
Escape
Type "o"
Sleep 400ms
Type "Torch"
Wait+Screen@5s /- Torch/
Sleep 700ms
Escape

# A numbered item: the items after the new one count on from it.
Down@80ms 3
Wait+Screen@5s /17:/
Sleep 300ms
Type "o"
Wait+Screen@5s /3[.] Walk to the hut/
Wait+Screen@5s /4[.] Climb the ridge/
Sleep 700ms
Type "Park the car"
Wait+Screen@5s /2[.] Park the car/
Sleep 300ms
Enter
Wait+Screen@5s /4[.] Walk to the hut/
Wait+Screen@5s /5[.] Climb the ridge/
Type "Buy bread"
Wait+Screen@5s /3[.] Buy bread/
Sleep 900ms
Escape

# A task item: the new one has an empty checkbox.
Down@80ms 4
Wait+Screen@5s /- \[x\] Tell a friend/
Type "o"
Sleep 400ms
Type "Check the weather"
Wait+Screen@5s /- \[ \] Check the weather/
Sleep 400ms
Enter
Sleep 400ms
Type "Pack a snack"
Wait+Screen@5s /- \[ \] Pack a snack/
Escape
Sleep 2500ms
