---
paths:
  - "clients/godot_thin_client/src/scripts/MusicPlayer.gd"
  - "clients/godot_thin_client/src/scripts/MusicPiece.gd"
  - "clients/godot_thin_client/src/scripts/ui/LandingScreen.gd"
  - "clients/godot_thin_client/assets/music/**"
  - "scripts/music/**"
---

# The music

| Piece | When it plays | Quiet between plays |
|---|---|---|
| Title theme | On the landing screen | 15 seconds |
| Battle | During a run, every turn the player's people fight | 6 seconds |
| Hardship | During a run, while any of the player's bands is starving | 3 minutes |
| Early wandering | During a run, while every settlement of the player's is nomadic or a camp | 3 minutes |
| Settled life | During a run, from the first village on | 3 minutes |

## Key scripts

| Script | Purpose |
|---|---|
| `MusicPlayer.gd` (autoload) | Which piece belongs to which moment, the volume, the dip under the narrator |
| `MusicPiece.gd` | One piece: play, gap, play again, fade out, finish. No `class_name`; `MusicPlayer` preloads it |
| `scripts/music/ensemble.py` | The instruments, how each is played, the echo and the mp3; shared by every piece |
| `scripts/music/title_theme.py`, `wandering.py`, `settled.py`, `hardship.py`, `battle.py` | One piece each: its notes and its arrangement |

## The player is an autoload so a piece can outlive its scene

Every way off the landing screen, and every way a run ends, is a scene swap that frees all the scene
owns. A player held by the scene would be cut off mid-note. `LandingScreen._exit_tree` and
`Main._exit_tree` ask for a fade, which runs across the swap.

The Options pane's theme "Apply now" reloads the landing screen, so a fade and a start arrive back to
back. `start` with no delay on a piece still fading lifts the fade and keeps its place. `start` with a
delay lets the fade end and plays after it, so a calm piece never returns over fading battle music.

`play_title` is called deferred: the landing screen is not `current_scene` until after its `_ready`,
and `current_scene` is what keeps the harnesses silent (each runs under a scene of its own).

The mp3s are loaded by path on first play, never preloaded: a fresh checkout's first import parses the
autoloads before any mp3 has been imported, and a preload there fails the whole script.

## Which piece a run plays

`Main` calls `Hud.refresh_music` once every section of a frame has landed, and that hands
`MusicPlayer.update_run` three facts. In order of rank:

1. **Fighting** (`BattleController.viewer_fights_this_turn`): battle, at once, over whatever is fading out.
   It counts a battle still on AND one whose last round was fought this turn, because most battles open
   and settle within one turn and are never seen "still on". It fades on the next turn without a round.
   Another people's battle in sight does not count.
2. **Starving** (`DetailFormat.band_has_starving_alert`, the test behind the red alert): hardship.
3. **The settlement stage** the map shows (`HudFormat.settlement_stage_view`): one village makes settled
   life; otherwise wandering.

Between the last three nothing is faded: the piece playing reaches its own end, `HANDOVER_PAUSE_SECONDS`
of quiet follow, and the next begins. A shortage that ends within that time is never heard. The same quiet
follows a battle, and a change made while nothing is sounding. Only the first piece of a run comes sooner,
after `RUN_FIRST_DELAY_SECONDS`. A loaded game starts on the piece its people have earned.

A piece's own quiet keeps running while another piece is wanted (`finish` leaves the timer alone), so a
shortage that comes and goes cannot make the same piece play twice in a row. Only a fade clears it.

**Every call on this path must be harmless when repeated.** The server sends a frame after each command,
not only each turn, so `update_run` can run several times inside one fade or one wait. A call that
restarts a tween or a timer that is already running stretches it for as long as the player gives orders.

The call sits after the whole fan-out because whose battle it is needs `battles`, `army` and `populations`
together, and `army` lands after `battles`.

## Volume

`ClientSettings.music_volume` (`[music]`, linear 0..1, default 0.35) is the only setting: 0 is off, so
there is no separate switch. A drag is heard at once.

While the narrator reads, the music drops to `DUCK_SPEAKING` of that. `NarratorController.is_reading`
covers a whole page, the pauses between its lines included, so the music does not pump up and down
between sentences.

Mastered loudness, in LUFS: title -18, battle -19, wandering -20, settled life -21, hardship -23. A piece
that plays behind turns sits under the title, a steadier one a little lower, and a sparse one lowest.

## Where the pieces come from

Each is written as notes and played by recordings of real instruments. A script always makes the same
file, byte for byte, given the same `ffmpeg`; the order of its calls is part of the piece, because the
small human variations come from one seeded generator. Change a piece in its script, never by editing the
mp3. After changing `ensemble.py`, rebuild every piece: an unintended change shows as a changed mp3.

The recordings are from VCSL and VSCO 2 Community Edition by Versilian Studios, both CC0 1.0 (public
domain: commercial use, no credit required). `ensemble.py` pins the commit of each. They are downloaded
into `target/music_samples` and are not checked in. A new source of recordings needs a licence that
allows sale inside a game.

**One tune runs through every piece**: `CALL` in `title_theme.py` (D F G A, up to a held D, back to A)
and `ANSWER` (home to D). The title ends on the held high D. Wandering stops one note short of it.
Settled life puts F major under the same five notes and comes to rest on F.
Hardship never reaches the high D, and the second voice that answers in the other pieces is silent. Battle
plays the tune at half speed in the lowest voices.

**The rubbed glass is only used under a flute note.** Alone it is piercing.
