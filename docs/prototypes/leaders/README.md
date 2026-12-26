# Leaders — UX prototype (#956)

The approved prototype for the one leader system: the pool, the posts at bands, tribes and cities, and
the leaders and headquarters of an army. Each file is one artboard of the "Leaders" canvas
(https://claude.ai/artifact/QfqbmeBfAHCNvHVKfrTChv — private to its owner).

**They are the canvas's source, not standalone pages.** Each `.dc.html` loads `./support.js`, the canvas's
own runtime, which is not in this folder. Read them for layout, wording and the behaviour in each file's
`<script>`. The numbers are the opening values of `command_config.json` and placeholders elsewhere.

| File | Artboard | What to try |
|---|---|---|
| `Main.dc.html` | Bands, a tribe and a city: the leader block, the picker, the Leaders tab and its Assign panel | Choose a tribe leader and the leader who fills the band they leave |
| `Army.dc.html` | An army: leaders and headquarters in the order of battle and on the map, at every level from a Squad to an Army | **An Army: every level**, then **Show on the map** and click units of different levels |

The size names (Squad … Army) stand in for a faction's naming ladder. Riders, telegraph, radio and
satellites are drawn to show how command range grows; their rows belong to #1080 and #1084.
