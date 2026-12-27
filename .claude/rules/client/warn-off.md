---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/{WarnOffState,WarnOffCard,WarnOffController,hud_warn_vocab}.gd"
  - "clients/godot_thin_client/tools/ui_preview/chapters/warn_off.gd"
  - "clients/godot_thin_client/native/src/dict/dealings.rs"
---

# Warning another people off a source (#844)

`docs/plan_warn_off.md` is the design and `.claude/rules/core_sim/warn-off.md` is the sim. This file states
how the client holds it. The client reads the `warn_off` section and the appended `DealingState`,
`UnitState` and goodwill fields; it composes no sim number and guesses no missing field.

## The section and its model

`dict/dealings.rs` decodes `WarnOffSection` (`warn_off_to_dict`) on the snapshot path and the delta path.
It is a whole-section replace, and a delta that omits it leaves the model as it was. A herd id is a
**string** on the wire (`WarnSourceState.herdId`), so every source comparison is `WarnOffState.same_source`
and never an int compare. `WarnOffState` is held by `HudBandLaborState` beside the dealings and is reset
with them. It answers who works a source, who holds it, what was refused, promised or contracted, and
which hostility stands; the section's own `stay_default_turns` is what the Pay to stay sheet opens on.

## One line per other people, on the land and herd drawers

`WarnOffCard.lines_for` is a first-match-wins state machine, in this order: our unit holds the source,
their unit holds it, a stay contract either way, we promised to leave, a demand waiting, an offer of ours
waiting, then (they work it and nothing stands between us) **Send soldiers…** when they refused or are
hostile and work it, else **Tell them to leave…** (plus **Pay to stay…** beside it only where a band of
ours works the source). Their promise with nobody there is no line. The card draws the line and its link
buttons only; each link emits an action (`oob`, `send`, `demand`, `stay`) and `WarnOffController`
routes it. Unit commands live in the order of battle, so the holding line's only link goes there.

## The sheets and the answers

**Tell them to leave** and **Pay to stay** are one compose mission (`COMPOSE_MISSION_WARN`) in the shape
of the treaty sheet: a carrier road, else an envoy with a party stepper. The sending band defaults to one
with a standing link, else the nearest, and the sheet's destination is the working's band, else a known
band of theirs. Pay to stay and the answer **Counter** share one sheet: the turns stepper opens on the
dealing's turns, or the published default, over the goods picker, and sends `counter turns=<n> pay ...`.
The kinds `demand`, `stay_offer`, `peace` are `HudWarnVocab.NON_TRADE_KINDS`, join `treaty_proposal` on the
Peoples tab and its badge, and never reach the Trade tab. A demand's **Leave** confirms first.

## Soldiers, holding and the order of battle

**Send soldiers…** with a Squad opens the order of battle's March chooser aimed at the source with no map pick;
with none it opens the War party form of the lone band (`BandPanelController.open_war_party_at_source`, `war_party
... tile|herd`). It is greyed with its reason on hover when no band of theirs is known or no band can send
(`WarnOffController.send_block`). Under a contract it confirms first. `March on…`'s map pick also takes a click
on a tile or a herd another people works, tried after an army and a camp. A holding unit's Raze (only when
`can_raze`, confirming), Take… (only when `can_take`, `take_band` preselected, greyed with no band of ours) and
Recall are in `ArmyDetailColumn` and nowhere else. A herd is named by its species (`WarnSourceNames`, filled from
the world herds); a tile reads `land at (x, y)`. The held-against orb row covers herds and jumps to the herd's
hex while it is in view.

## Breaking a promise

`PromiseGate` stands where the player's own commands leave `Main` (labor, build and deposit verbs, tribe
works, a chief or tribe proposal, a denial raid). Its classifiers mirror the sim's `SourceRef::of_target`
(forage, extract and tile rows; any hunt row, a need-row that follows the herd included, since it musters by itself), `of_build`
(no road), the tribe work's tile, the raid's herd and an approved proposal's tile (read from the band's
`chief_proposals` row, or the `@x,y` of a tribe `build_key`). Any count asks, `No max` included; stopping a row,
a road, a scout, a band-wide role and a deferral never ask. The HUD's optimistic write is held while the question
is open; `Cancel` rolls it back as a refused send does. A tile-less chief proposal for a herd cannot be gated:
the herd id is not on the wire.

## The map outline

`warn_off.foreign_workings` also feeds the map: `Main` hands the rows to `MapView.set_foreign_workings` beside
`update_warn_off`, and every hex another people works wears a tile outline in that people's colour (outline only:
no ring, plate or badge). The rules are in `overlay-channels.md` -> "Worked-source marks".

## Feed

`source_scattered` and `hostility` are Notable receipts and an Alert only when bad news for the viewer
(`HudWarnVocab.is_bad_news`: a crew of ours scattered, hostility someone else opened). A line with a `source=`
token wears a `Go there` link (`EventDockPanel.source_place_requested`, relayed by `Main` to
`HudLayer.show_source_place`); hostility lines carry no place and no link.

## Hostility and the Peoples tab

A hostile people's row carries the danger line `Hostile since turn N · <who> attacked first`, offers
**Offer peace…** in place of **Propose a treaty**, and greys the dealings the sim refuses while hostile with
`HudWarnVocab.HOSTILE_REFUSAL`. A gift stays open. Promise and contract lines sit under the row.

## Harness

`command_guard` drives every new verb and form through the real parser, with the destination BandId and
entity stated for `demand_leave`, `offer_stay` and `propose_peace`, and the reply `counter_stay` for the
paying counter. `ui_preview`'s `warn_off` chapter renders every tile-card state, the answers, the orb row,
the three sheets, the Peoples danger line and a holding unit's column, each with asserted claims.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/hud_warn_vocab.gd` (`HudWarnVocab`) | Every word, key and command const of the arc; static funcs only for source wording |
| `ui/hud/WarnOffState.gd` | The section's model, with the source-matching and who-works queries |
| `ui/hud/WarnOffCard.gd` | The tile card's per-people lines and their links |
| `ui/hud/PromiseGate.gd` | The break-your-word question and its classifiers |
| `ui/hud/WarnSourceNames.gd` | Herd id to species label for source sentences |
| `ui/hud/WarnOffController.gd` | Routes a link: the sheets, the soldiers send, the map pick on a source |
