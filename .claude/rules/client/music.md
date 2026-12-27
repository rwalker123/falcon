---
paths:
  - "clients/godot_thin_client/src/scripts/MusicPlayer.gd"
  - "clients/godot_thin_client/src/scripts/ui/LandingScreen.gd"
  - "clients/godot_thin_client/assets/music/**"
  - "scripts/music/**"
---

# The music

One piece exists: the title theme, on the landing screen. Nothing plays during a run.

## Key scripts

| Script | Purpose |
|---|---|
| `MusicPlayer.gd` (autoload) | Plays the title theme: `play_title()` from the landing screen's `_ready`, `leave_title()` from its `_exit_tree` |
| `scripts/music/title_theme.py` | Composes and renders `assets/music/title_theme.mp3` |

## The player is an autoload so the theme can outlive the menu

Every way off the landing screen (New Game, Load, a scenario, attaching to a running world) is a scene
swap, which frees everything the screen owns. A player held by the screen would be cut off mid-note.
`leave_title` fades over `FADE_OUT_SECONDS`, across the swap.

The Options pane's theme "Apply now" reloads the landing screen, so `leave_title` and `play_title`
arrive back to back. `play_title` on a theme still sounding lifts the fade and keeps its place.

`play_title` is called deferred: the landing screen is not `current_scene` until after its `_ready`,
and `current_scene` is what keeps the harnesses silent (each runs under a scene of its own).

The theme is not a loop. It ends, `TITLE_REPEAT_GAP_SECONDS` of quiet follow, and it plays again.

## Volume

`ClientSettings.music_volume` (`[music]`, linear 0..1, default 0.7) is the only setting: 0 is off, so
there is no separate switch. The player applies it on `ClientSettings.changed`, so a drag is heard at
once. The file itself is mastered to -18 LUFS; a new piece should match it, or the one slider would
mean different things for different pieces.

## Where the title theme comes from

It is written as notes in `title_theme.py` and played by recordings of real instruments. The script
always makes the same file, byte for byte, given the same `ffmpeg`. Change the piece there, never by
editing the mp3.

The recordings are from VCSL and VSCO 2 Community Edition by Versilian Studios, both CC0 1.0 (public
domain: commercial use, no credit required). The script pins the commit of each. They are downloaded
into `target/music_samples` and are not checked in. A new source of recordings needs a licence that
allows sale inside a game.

The tune is `CALL` (D F G A, up to a held D, back to A) and `ANSWER` (home to D).
