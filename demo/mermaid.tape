# The mermaid clip: a flowchart and a sequence diagram drawn in place of their code blocks. The cursor
# enters the flowchart, which shows its source; a line added there adds a node to the diagram. Then
# `:Rubric mermaid` opens the sequence diagram in a window of its own. Run through demo/render.sh
# (mise run demo mermaid).
#
# Each step is waited for in a text that only its result brings: a node's frame, a message's arrow,
# a line of the source. The sleeps are the viewer's reading time.

Output demo/out/mermaid.gif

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

# Off camera: the editor on the document, both diagrams drawn.
Hide
Type "clear && demo/nvim.sh demo/mermaid/order.md"
Enter
Wait+Screen@20s /│ Cart ├/
Wait+Screen@5s /│ Shop │ +│ Bank │/
Type ":echo"
Enter
Show
Sleep 2500ms

# Into the flowchart: the block shows its source.
Down@150ms 6
Wait+Screen@5s /A\[Cart\] --> B/
Sleep 1500ms

# A new line in the source is a new node in the diagram, drawn when the cursor leaves the block.
Down@150ms 1
Type "o"
Type "B -->|no| D[Remind]"
Wait+Screen@5s /B -->\|no\| D\[Remind\]/
Sleep 600ms
Escape
Sleep 600ms
Down@150ms 3
Wait+Screen@5s /│ Remind │/
Sleep 2500ms

# The sequence diagram in a window of its own: its block, with the cursor in it, shows the source.
Down@150ms 5
Wait+Screen@5s /S->>B: Charge the card/
Sleep 1200ms
Type ":Rubric mermaid"
Sleep 500ms
Enter
# The window's border is next to the frames: the diagram in place, drawn again, has none.
Wait+Screen@5s /││ Shop │ +│ Bank ││/
Sleep 3500ms
