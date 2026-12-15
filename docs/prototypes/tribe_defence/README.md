# Tribe defence — UX prototype (#980)

The approved prototype for the tribe and city page's **Guard** box, **Defence** boxes and box-shaped
**Bands** list. `Main.dc.html` is the one artboard of the "Tribe defence block (#980)" canvas
(https://claude.ai/artifact/RyWr8uCWEogbzKbqt6aRr8 — private to its owner).

**It is the canvas's source, not a standalone page.** It loads `./support.js`, the canvas's own runtime,
which is not in this folder. Read it for layout, wording and the behaviour in its `<script>`. Every number
in it is a placeholder.

Drawn at the game's own sizes: a side dock is 440 wide (Tribe and Work tabs, each reading top to bottom);
the bottom dock reads the same page left to right and scrolls sideways as one.

| What to try | Where |
|---|---|
| Set **Levy** to High: the Guard box reads *10 of 16 soldiers* | setup strip → Guard at Rushford |
| Press **+** on Duskmere's militia: the amber "without weapons" part of its bar grows | Defence boxes |
| **Guard marching away**: every camp is militia-only, Rushford reads *guard away* | setup strip |
| **Bottom** dock: the whole page runs left to right | setup strip |
| Open a band's **▶** on the Work tab: its box takes a full row | Work tab |
