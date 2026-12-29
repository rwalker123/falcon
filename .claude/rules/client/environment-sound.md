---
paths:
  - "clients/godot_thin_client/src/scripts/EnvironmentSound.gd"
  - "clients/godot_thin_client/src/scripts/EnvironmentSoundTable.gd"
  - "clients/godot_thin_client/tools/environment_sound_guard.gd"
  - "clients/godot_thin_client/tools/environment_sound_guard.tscn"
  - "clients/godot_thin_client/assets/sound/**"
  - "scripts/sound/**"
  - "clients/godot_thin_client/manual/14_credits.md"
---

# The environment sounds

The hex the player is looking at is heard: its ground, the people and the work on it, the animals on it. While the
Production screen shows, its benches are heard instead.

| Selected | Heard |
|---|---|
| A hex's land | The ground: sea, river, marsh, grass, forest or bare wind |
| A band or an army | Its people in front, the ground faint behind; see "The settlements" |
| A hex where the player's crews cut wood or break stone | The axe or the pick in front, the ground faint behind |
| A herd | Its call now and then, the ground faint behind |
| A herd with no recording yet | The ground alone, at its own level |
| Nothing, or a selection scrolled out of view | The ground, and any work, in the middle of the view, quieter |
| A hex never seen | Nothing |
| The Production screen, in front | The crafts being worked in the scope it shows; nothing for idle benches |

## Key scripts

| Script | Purpose |
|---|---|
| `EnvironmentSound.gd` (autoload) | Fades the loops, times the calls, applies zoom and volume |
| `EnvironmentSoundTable.gd` | Which recording belongs to which biome and species, and every level in the mix |
| `MapView.sound_subject` | What is being looked at, with the fog applied |
| `ProductionController.crafts_being_worked` | The crafts of the orders in state `WORKING` on the benches in view |
| `scripts/sound/environment.py` | Cuts every recording from its source; `python3 scripts/sound/environment.py [name ...]` |
| `tools/environment_sound_guard.gd` / `.tscn` | Headless gate: every row has its recording, the land drops behind, the fog hides a herd |

## It asks the map; nothing tells it

The selection changes by a click, a dock row, a new turn, a herd walking off, fog closing. A handler per
route would miss one, so `EnvironmentSound` asks `MapView.sound_subject` ten times a second. Asking again
with the same answer changes nothing.

**A sound never says more than the map does.** `sound_subject` leaves out a herd on ground the player only
remembers, and answers `{}` for a hex never seen. The guard asserts both.

It is an autoload so a run's sounds fade across the scene swap at its end, as the music does. It plays only
under `Main.tscn`, so no harness makes a noise.

## The settlements

A selected band sounds as big as the map draws it (`HudFormat.settlement_stage_view`: its tribe's stage, else its own).
An army or a party is the smallest.

| Stage | In front | Behind |
|---|---|---|
| nomadic, camp (`fireside`) | A fire | Someone chipping flint and working a hide |
| `village` | Talk | Children, hammering, a fire |
| `town` | An ox cart, a market | Hammering, children |
| `city` | A packed street, a carriage, wagons, hooves | |

**Each has a sound of its own in front**: a bigger crowd alone could not be told apart. **The camp has no talk**: a
recorded crowd sounds like a crowd however quiet it is, and the ear follows a few clear voices. Hammering is dulled
and given an echo (`nearby`), or it is beside the listener. Children are dulled too: pitch cuts through more than level.

## The benches

The Production screen plays what is **being** worked, not what could be: any band can work all five crafts by hand
from the first turn, so "what they can make" would never change. Zoom does not apply. The more crafts there are the
softer each is, so a busy camp is fuller but not louder. A craft or a material with no row in `BENCH_BY_CRAFT` or
`WORK_BY_MATERIAL` is silent.

## Loops and calls

A **loop** (land, people) fades between levels and starts at a random place, so one bird does not greet
every visit. `environment.py` crossfades each loop's end into its start; Godot plays the mp3 with no gap at
the join.

A **call** (an animal) plays on selection, then at uneven gaps, never the same take twice running where
there are two, each a little higher or lower. A call from a herd no longer selected fades out in half a
second.

## The mix

The files are equally loud (loops -24 LUFS, calls -20), so every level is in `EnvironmentSoundTable`. Wind
and water are a steady hiss and tire the ear first: they sit lowest. The elk's bugle is a scream, so it is
soft and rare.

Zoom scales everything: nearly silent with the whole map in view, full from `ZOOM_FULL` in.

`ClientSettings.environment_volume` (`[sound]`, linear 0..1, default 0.7, 0 is off) is the only setting.
`MusicPlayer.duck` is the one dip under the narrator and applies here too.

## Where the recordings come from

| Source | Licence |
|---|---|
| BigSoundBank (Joseph Sardin) | CC0 |
| US National Park Service: wolf, elk | Public domain; asks for credit "where appropriate" |
| Freesound 573812 (TRP): axe | CC0 |
| Freesound 40540 (hubertmichel): hide | CC Attribution 3.0 |
| Freesound 59961 (Benboncan): wood carving | CC Attribution 4.0 |
| Freesound 184383 and 743230 (qubodup): stone and flint; bone | CC0 |
| Freesound 612995 (felix.blume): boar | CC0 |
| Freesound 437076, 437078, 437091 (craigsmith): carriage, ox cart, wagon | CC0 |
| Freesound 91560 (polymorpheva): seals | CC0 |
| Freesound 157162 (inchadney): grouse | CC Attribution 4.0 |
| Freesound 757773 (naturenotesuk): red deer | CC Attribution 4.0 |
| Wikimedia Commons: elephant (Info-farmer), geese (US Fish and Wildlife Service) | CC0; public domain |

They are downloaded into `target/sound_samples` and are not checked in. Freesound and OpenGameArt do not
allow automated tools: a recording from either is downloaded by a person, and the part used is checked in under
`scripts/sound/recordings/`, with no metadata.

A new source needs a licence that allows sale inside a game: CC0, public domain or Attribution, never
NonCommercial. **An Attribution recording needs its row in `manual/14_credits.md` in the same PR**, naming the
title, the person, the page, the licence and that it was changed. Freesound's page gives the exact text to use.

The mammoth is an elephant slowed down, the aurochs a cow slowed down, wild fowl borrow the geese and ibex
the goat (`CALL_FILES`). The two invented species are slowed too: steppe runners a sheep, marsh grazers a goat. The talk is modern crowds, layered
and dulled so no word can be made out: keep `voices` that way.

`at_work` lays out single strokes with a person's uneven rhythm, for a recording too short to loop whole. The crafts
are cut the same way: a hide is a hand on a drum skin, with the drum's own note filtered out, flint is the lighter blows on rock, bone is one half-second stroke at
many speeds. A whetstone slowed down squeals like a pig. **A lone clean
knock sounds like a ball being hit**, worse with an echo: use the real work, whole where it is long enough
(`cutting_wood`, `woodworking`), and keep what crumbles after each blow where it is not (`breaking_stone`).
