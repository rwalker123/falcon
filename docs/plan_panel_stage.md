# One stage for opened screens and the game's questions (#970)

Prototype: https://claude.ai/artifact/9N61D2bthPPa2TQMXyo4oN (built from the real panels' preview frames).

## The problem

Every floating panel places itself, on one shared CanvasLayer, so draw order is whatever was added
last. In play the *At the gates* card opened over Materials & Crafting, and both sat over the tile
card. Three one-off fixes exist (the fork's "card up" hold, the aftermath closing the battle panel,
the opening card's `move_to_front`); this spec replaces them with one rule.

## What is on screen (three kinds)

1. **Docked panels**: Band/City panel, tile card, event dock, At the fire, minimap, turn orb. Each
   reserves an edge or overlays by design. **Out of scope** — they do not pile up.
2. **Work screens the player opens**: Materials & Crafting, Knowledge, the outfitting card, the
   attack picker, a store's page (one tab, titled for the store, renamed when another store is opened).
3. **The game asking for an answer**: the opening card, the narrative fork (the settle question),
   the camp warning, *At the gates*, the battle panel, the after-battle card.

Kinds 2 and 3 go on the stage. **Stay off it:** compose sheets (anchored beside their card, modal,
dismissed by an outside click), the battle replay (a full-screen moment you click to skip), the
Band panel's work inspector (a non-modal companion of the dock), small `PopupPanel` popovers, the
order of battle (a full-screen view on its own layer).

## The stage

- **One region**: the map area between the docks — the room the cards already measure against
  (`floating_room` ∩ `center_room`). **One surface shows at a time.** Nothing floats over anything.
- **Each surface keeps its own size**, centred in the stage below the strip. A surface taller than
  the stage scrolls inside itself (what `AutoSizingPanel` already does).
- **The strip**: a thin bar at the top of the stage. `‹ Back` · one tab per open surface (the one
  showing lit) · on the right a red **N waiting** badge when questions are held. Clicking a tab
  brings it forward; the badge opens the orb's attention list.
- **History**: surfaces are held in the order opened. Opening a new one appends it and shows it;
  opening one already open brings it forward. **Back** shows the tab to the left of the showing one
  and closes nothing. On the leftmost tab Back reads `✕ Close` for a work screen (closes it) and
  `‹ Not now` for a question (sends it back to the orb list unanswered). A surface's own `✕` closes
  it; a question's `✕` is "not now", never a discard.
- **Esc = Back**: one step of `Main.escape_claimant`, after the existing compose / targeting / verb
  form / work inspector / knowledge-reading steps and before the pause menu. Every stage surface is
  therefore Esc-closable, which most were not.
- **One owner**: a `StageController` owns the region, the history and the strip. A surface asks it
  to show itself and **never positions itself**. A new surface that floats outside it re-creates
  the bug.

## Questions wait

- When the game asks something while the stage holds anything, the question does **not** take the
  stage. It becomes a row in the turn orb's *Needs your attention* list and counts in the strip's
  badge. It takes the stage when the stage is empty (next in arrival order), or when the player
  clicks its row or badge.
- The camp warning and *At the gates* get attention rows (new kinds); the fork already has one.
- **Blocking is unchanged**: an unanswered fork still blocks End Turn ("Answer first to advance");
  the camp cards do not block; the battle caption chip stays as it is.
- This replaces `TurnOrbController`'s card-up hold and `ForkHeldChip`, `aftermath_opened →
  close_battle_panel`, and `OpeningCardPanel.move_to_front`.

## Answers can be changed until End Turn

- An answered question leaves the stage and stays in the orb's list as an **answered row**: a ✓,
  the question, `You chose: <answer>`, and `Change ▸`. It does not count in the badge and does not
  block End Turn. No section heading — the ✓ and `Change ▸` say it.
- `Change ▸` reopens the card on the stage with the current answer outlined; picking another
  replaces it. Advance clears the answered rows.
- **Camp cards**: their answers are orders, so a change cancels the previous answer's order and
  sends the new one (Hold sends nothing; Send the Squad out → recall those Squads; Move the band →
  cancel the move; Send recon → recall the party; They mean no harm → un-ignore).

### The sim half: a fork answer applies at End Turn

Today `TellingLedger::answer_fork` applies stance offsets and flags and removes the fork on receipt.
Agreed model (Ray, 2026-12-13): **the answer is a setting until the turn resolves**, like every
other order.

- `answer_fork` **records** the choice on the pending fork (validated exactly as today: unknown
  beat / no pending fork / unknown choice are still refused). A second answer replaces the first.
- At the **start of turn resolution**, every pending fork with a recorded answer resolves through
  the existing application path (stance, flags, `mark_fired`, `answers`, rearm, removal, echo).
  The rearm timer counts from that resolution tick.
- The expiry valve runs after that, so a recorded answer always wins over an auto-defer.
- AI factions answer through the same command and take the same path.
- Wire: `PendingForkState` gains `answeredChoice:string` (appended; empty = unanswered), decoded
  as `answered_choice` on each pending-fork dict.
