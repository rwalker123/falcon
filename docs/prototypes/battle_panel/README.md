# Battle mark, battle panel and Militia card — UX prototypes (#974, #988, #975)

The interactive prototypes approved after the first playtest of PR #997. They are kept here so they
outlive the design session. Each file is one artboard of the "Battle mark, battle panel & militia card"
canvas (https://claude.ai/artifact/JuBjLJUNoQkCRpPjGzHSY1, private to its owner).

**These files are the canvas's source, not standalone pages.** Each `.dc.html` loads `./support.js`, the
canvas's own runtime, which is not in this folder, so opening one directly in a browser does not run it.
Read them for layout, wording and timing. The map board's sprites are the game's own (`assets/icons/`),
uploaded to the canvas. The `PROTOTYPE CONTROLS` column on each board is not part of the game.

| File | Artboard | What it settled |
|---|---|---|
| `Main.dc.html` | 1 · The battle on the map | A battle is drawn into its hex and takes no slot. It has large faint crossed swords behind everything on the hex, a double line just inside the edge, and a faint wash. States: fighting (red, pulsing), held (gold), fallen (dark red, darkened), and watching someone else's fight (grey, dashed). At far zoom the icons and names drop out and the swords turn solid. At region zoom the hex fills with its state colour. |
| `Panel.dc.html` | 2 · The battle panel | One bar per side, at any size (standing, wounded, dead), with a big standing count and each round's losses flashing beside it. The panel is its full size from the first frame, and the verdict lands on the field at the end. Playback has restart, play/pause, skip, a timeline marked by round, and 1× 2× 4× Max. Max has no limit: one round per frame. The chosen speed is kept. |
| `Militia.dc.html` | 3 · The Militia card | The stepper shows the setting alone, and you can type into it. A bar shows the share who can answer, with an amber hatched share who can't and the reasons on hover. The last fight is one chip ("T5 · 12 dead · 8 wounded"); the next turn it folds into the ⓘ tooltip, which also holds the card's description. |

Every count is drawn at real scale: 110 against 150, and 70 militia.

`canvas.json` is the canvas layout (board positions and titles).
