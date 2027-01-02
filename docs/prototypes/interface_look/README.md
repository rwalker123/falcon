# Interface look prototype

The pictures of the new interface (#1205, #1226, #1220). The spec is
`docs/plan_interface_look.md`. Playable: https://claude.ai/artifact/BTVUAFAENi9zQTLvNf8JE5

| Folder | What |
|---|---|
| `boards/` | A picture of each screen. `Turn`, `Asks`, `Needs`, `Map`, `Forage`, `Faces` are the turn and the map; `Many`, `Wards`, `Ward`, `Log` are the 12-ward city; `Land` to `Quarry` are the Tile panel; `Job…` is one job and its big view, `NewHerd` and `NewHunt` a herd before and while a hunt is set up, `Kind…` all the wood a leader looks after, `Band`, `Rival`, `Store` and `Stores` what they say, `Foot` the foot of the list. `Pic…` are the newest and win over the rest: a hex, a job, a hunt, a band and the three forms (Scout, Trade, Split) with pictures in place of text, and a hex with many buildings, what stands on it and what could be built (`PicHexBuilt`, `PicStanding`, `PicBuild`). `…Deck` is 1280×800, `…Wide` is 3840×1050 shown at two-thirds |
| `art/` | The paintings and the hearth ring, at full size |
| `source/` | Four of the playable boards. They hold exact sizes, colours and wording; the pictures they load live on the canvas |

The numbers are from a real city game, except the rival army's strength and soldiers, which are made up. Plant and herd names, Living land and Movement only change their
switch in the prototype.
