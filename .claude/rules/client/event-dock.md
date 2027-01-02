---
paths:
  - "clients/godot_thin_client/src/scripts/ui/EventDockPanel.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_event_vocab.gd"
    - "clients/godot_thin_client/src/ui/EventDockPanel.tscn"
  - "clients/godot_thin_client/src/scripts/ui/hud/{EventLogModel,EventLogView,EventLogController,EventWords,EventLinks,hud_event_log_vocab,ListingView}.gd"
---

# The event dock — the client's notification surface

Issue #272. The spec of record is `docs/event_dock_ux_proposal.html`, including its interactive
prototype: the filter/pin/expand logic here is a port of that `<script>` block, and the two
"what building it changed" findings at the bottom of §03 are the two failure modes this file exists
to keep closed.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/EventDockPanel.gd` / `src/ui/EventDockPanel.tscn` | The **events** CanvasLayer (104): stores the events and draws the latest rows at the top left of the room. See "Where the events stand" |
| `ui/hud/EventWords.gd` · `EventLinks.gd` | An event's rung, headline, detail and the choices it still offers; what it can be pressed for. The rows and All events read the same answers |
| `ui/hud/EventLogModel.gd` · `EventLogView.gd` · `EventLogController.gd` · `hud_event_log_vocab.gd` | All events: the model, the drawing, open or shut, the words |
| `ui/hud/ListingView.gd` | The base of All events and All wards: heading, `✕`, pages |
| `ui/hud/hud_event_vocab.gd` (`HudEventVocab`) | The importance model, as an ALL-`const` vocabulary leaf (`hud-modules.md`): `RUNG_BY_KIND` · `CHANNEL_BY_KIND` · `DETAIL_STATUS_RUNG` (the `status=` token sets a row's rung, the only override above `RUNG_BY_KIND`) · `DETAIL_STATUS_WORK_LINK` + `WORK_TAB_LINK_TEXT` (which of those tokens offers the Work-tab jump) · `DETAIL_FLOOR` (the three player settings as a floor on the rung ladder) · **`IGNORED_KINDS`** (the kinds the dock drops at ingest — see "A kind the dock IGNORES") plus the two client-minted kinds `KIND_SYSTEM` / `KIND_COMMAND_ECHO` and the dock's word tables. It reads nothing, so it cannot enter a class-load cycle |

## What a row says

A row from this turn carries no turn tag; an older one says `turn 7`. A bar row whose headline is a
sentence (`SENTENCE_WORDS` words or more) has no detail after it: the hover and All events hold it, except on a
refused order (`FAILED_SUFFIX`), which always says why. The turn tag comes
last, after any detail. Events are one row (`_folded`) only when turn, headline, importance, the
`band=` / `source=` target and, for a refused order, the detail all match (`_fold_key`); both are still
counted by `N more` and listed in All events. A `ONE_LINE_KINDS` notice about a good says one row a turn;
All events keeps a row per band. A
settle site found reads `Good place to settle: <name>`.

## Three questions, kept apart

Collapsing any two of them is what turns a notification system into one undifferentiated stream, so
`HudEventVocab` answers them in three separate tables:

| | Question | Table |
|---|---|---|
| **Channel** | where did it come from? | `CHANNEL_BY_KIND` — `world` (the sim), `system` (the client's own plumbing) and `battles` (a battle at the camp) |
| **Rung** | how loudly does it say it? | `RUNG_BY_KIND` — `alert` / `notable` / `routine`, one per kind |
| **Detail floor** | how much does the player want? | `DETAIL_FLOOR` — a floor on the rung ladder, admitting its own rung and everything louder |

**The floor is a floor, not a second taxonomy.** That is what keeps the preference to three legible
options rather than a checklist of twenty-seven kinds, and it is why the channel toggles sit
*alongside* it: a player who wants world events but not socket chatter says so without touching the
floor.

**`band_founded` is ALERT, and `died` / `migrated` sitting at Notable is exactly why it has to be
said out loud** (issue #510). Notable is for things that happen to a band as a matter of course — a
death, a migration, a party reaching its objective (`expedition_arrived`, one table row away). A
founding is the opposite on every count: rare, player-initiated, and the first act in the band economy
that cannot be undone. The same kind carries the command's REFUSALS, which belong there too — a
refused irreversible order is as loud as a taken one.

**`band_changed_hands` is ALERT too — `band_founded`'s twin, one step out.** The same three
properties earn it the rung (rare, irreversible, the roster moves by a whole band), and the one that
differs is what makes it *louder* rather than quieter: a founding is a player's own act, and a
handover is not. A band with knowledge and high morale walks off to a people it has met, or arrives
from one, on the sim's own turn — so the dock is the only place the player can learn of it at all,
where a founding was at least something they pressed. It was reported from play precisely because it
was MISSING from `RUNG_BY_KIND`: it took `DEFAULT_RUNG` (`RUNG_ROUTINE`), sat below
`DEFAULT_DETAIL_LEVEL`, and the roster changed with the bar saying nothing.

**Both sides of a handover take that rung**, and each player sees exactly one of them: the sim
pushes two entries — `side=lost` filed under the losing faction, `side=gained` under the gaining one
— and `snapshot::campaign::command_events_to_state` keeps only `entry.faction == viewer`
(`.claude/rules/core_sim/event-feed.md` → "One EVENT, two ROWS"). A band arriving is as irreversible
as a band leaving, and the gaining player has no other surface that reports it either.

**Its `band=` join needs no new rule, and the LOSING side's un-joined label is the correct
reading.** The sim spells the band from its durable id (`Band 4`) and repeats it as `band=4`, so
`BAND_ID_TOKEN_LABELS` relabels the row like any other — on the GAINING side, where the band is now
in the viewer's roster. On the losing side the band has left, `band_label_for_id` answers `""`, and
`_swap_band_label`'s empty-name refusal leaves the sim's own spelling standing. That is the honest
answer rather than a gap: there is no client-side name for a band this people no longer has.
**`from=` / `to=` are FACTION ids and get the same kind of join.** The sim spells a people
`Faction <id>` in a label (`systems::population::faction_label`, mirrored as
`HudEventVocab.SIM_FACTION_LABEL_FORMAT`) and publishes every faction's NAME separately, world-visible,
as the campaign section's `faction_names` (`[{faction, name}]`). `Main` ingests that table into the one
static store `FactionNames`, and `EventDockPanel._swap_people_label` replaces the span with
`FactionMark.faction_name` — the ONE people-name resolver in the client, reading that store; do not add
a second. The name is used exactly as the sim publishes it (no article is added). The
walk is `HudEventVocab.PEOPLE_ID_TOKEN_KEYS` (`from`, `to`), keyed on the token exactly as the `band=`
walk is: the prose is searched only for the span the token names, bounded at a digit (`_swap_span`,
shared with the band join), and never parsed for a number. The viewer's own people resolves the same
way. A token whose `Faction <id>` the label does not spell is a no-op — `band_changed_hands`' viewer-side
token is said as "us", so it has no span. An id the table has no row for keeps the resolver's fallback
(`HudTradeVocab.FACTION_NAME_FALLBACK_FORMAT`, `Faction N` — the sim's own spelling, so the label is
unchanged). `FactionNames` is PER WORLD: `Main._reset_per_world_state` clears it. The tokens themselves stay in
`DETAIL_KEY_HIDDEN`: the label says the people, so the detail column never prints a raw id.

**`party_defected` is ALERT on both sides — `band_changed_hands` one scale down** (issue #512,
`docs/plan_band_fission.md` §Defection). A whole party walks off to another people on the sim's own
turn: irreversible, not player-initiated, and reported nowhere else. It is one event as two rows
(`side=lost` / `side=gained`), and **the gained side is Alert too because a rung is per KIND**: the
only per-row override is `DETAIL_STATUS_RUNG`, which matches a `key=value` fragment on ANY kind, so
a `side=gained` entry there would demote `band_changed_hands`' gained half with it. **The lost row
names no place by design** — its detail is `side=lost expedition=<bits>` alone, both keys hidden, so
it renders an empty detail phrase and no `Work` link: the party is out of contact and the notice
says only that it is gone. The gained row (`A party of N from Faction F joined Band Y`, `band=
count= from= side=gained`) takes the ordinary `band=` join and the `from=` people join below.

**`culture_pull` is NOTABLE** (#820, detail `band=<id> faction=<pulling people id>`, filed under the band's
owner): another people's culture beginning to pull one of the viewer's bands. Nothing is lost and the
standing reading is on the band's Beliefs lines. The label's `Faction <id>` span is swapped for the
published people name through `PEOPLE_ID_TOKEN_KEYS` (which now includes `faction`), and `faction` joins
`DETAIL_KEY_HIDDEN` so the detail column stays empty.

**The four tribe kinds are NOTABLE** (#861, `leadership.md` → "A tribe forms when linked bands share
a gathering place"): `tribe_formed`, `tribe_band_joined`, `tribe_band_left`, `tribe_dissolved`. They
take `leader_emerged`'s rung for its reason, a change in how the people is organised with nothing
lost. Unlisted, they fell to `DEFAULT_RUNG` and a tribe formed below the default floor. The label
names the tribe and the leader; `tribe=` and `leader=` join `DETAIL_KEY_HIDDEN`, and `band=` takes
the ordinary roster join.

**`band_broke_away` is ALERT on both sides, and `lost_touch` is NOTABLE** (issue #284,
`docs/plan_band_fission.md` §Independence). A break-away is a cut-off group of bands becoming its own
people: irreversible, not player-initiated, and two rows (`side=lost|gained`, detail `band= from= to=`)
on `band_changed_hands`' shape. The gained side stays Alert for `party_defected`'s reason — the only
per-row override matches a `key=value` fragment on ANY kind, so a `side=gained` demotion would reach
the other two handover kinds. `lost_touch` (detail `band=`) is the warning one step before it: nothing
is lost yet and a visit restores contact, so it is Notable. All four tokens are already in
`DETAIL_KEY_HIDDEN`, so both kinds render an empty detail column. A culture split (#702) adds
`cause=culture` to the same detail; the label already says it ("grew too far from our ways"), so
`HudEventVocab.DETAIL_FRAGMENT_HIDDEN` drops that whole fragment by exact match and the column stays
empty. It is a fragment table and not a `cause` key entry because `cause=cold|heat|age` on `died` is
real content. The rung stays Alert on both sides.

**A cross-people `migrated` line takes the handover's treatment exactly.** The source side reads
`N left Band X to join Faction F` with `to=<faction>`, the destination side `N from Faction F joined
Band Y` with `from=<faction>`; `DETAIL_KEY_HIDDEN` drops `to` / `from` for every kind, and the label's
`Faction F` reads as that people's name through the same token join `band_changed_hands` takes. The
gained `party_defected` line names its people the same way (`A party of N from Faction F joined Band
Y`, joined on `from=`).

**`trade_delivered` is NOTABLE, and it is the one expedition event that happens where OTHER PEOPLE
live** (arc #527). That novelty is what earns it a kind of its own sim-side; it is not what decides
its rung, because the ladder asks how LOUDLY, not how new. A shipment landing sits exactly beside
`expedition_arrived`: a party reached where it was going and did the thing it was sent to do, turns
after the player asked for it. Alert is for violence, for an investment lost and for an irreversible
player-initiated act — none of which a delivery is. **A REFUSED shipment is not this kind at all**:
a rejected command rides `system`, which is already Alert.

**`died` and `migrated` are NOTABLE, not Alert.** Bands lose elders to cold as a matter of course,
and a rung that interrupts for every one of them trains the player to stop reading the bar — the
precise failure the three-rung ladder exists to prevent. A death that *matters* (a whole band
starving out) announces itself through the starvation and morale channels that already exist. Alert
is kept for violence, for an investment going feral, and for the client's own faults.

## The demographic kinds split on HEAD-COUNT

One line settles all five:

> **`born` / `died` / `migrated` change how many people the band HAS — Notable. `came_of_age` and
> `aged` move one person between brackets and leave the total untouched — Routine.**

**Both halves were learned from play, in opposite directions**, which is why the rule is written as a
rule rather than five table rows:

- `born` shipped **Routine**, i.e. below `DEFAULT_DETAIL_LEVEL`, so a birth never appeared unless the
  player chose "Everything", where it arrived buried among forage receipts. Reported at population
  31: the counter ticked up and the bar said nothing — the failure this whole arc exists to remove.
- `came_of_age` shipped **Notable** and was reported from a playthrough as **too much noise**. It
  fires constantly while the population never moves, so it filled the default floor with rows that
  answered no question — the same "stop reading the bar" failure, reached from the other side.

**Two retired framings, both real but on the wrong axis.** "A birth is a mouth, a coming-of-age is a
new pair of hands" measured how much a turn's LABOUR changed. "Anything that touches the working-age
population" measured which BRACKET moved. A rung is neither: it asks whether the world changed in a
way worth knowing. A settlement gaining or losing a person is the plainest such change there is; a
person having a birthday is not, however consequential the bracket it moves them into.

`ui_preview` pins **both directions as a pair** — every head-count kind above the default floor,
every transition below it. Either assertion alone passes on a table that has collapsed all five onto
one rung, which is precisely the state both reports were complaining about.

## Battle rows ride the Battles channel and the dock does not change for them

Five kinds ride the `battles` channel and replaced `predator_raid`: `battle_started`,
`battle_group_broke` and `battle_ended` are Alert, `battle_round` and `militia_short` are Notable.

A battle starting only records its rows. The battle panel is the surface a fight is read on, so the rows
stay as the player left them.

## A kind the dock IGNORES is dropped at INGEST, in both inlets

`HudEventVocab.IGNORED_KINDS` is a set of KINDS the dock never stores. It is deliberately none of the
three questions above: not a rung, not a channel toggle, not a floor, and **not a render-time skip**.
An ignored kind cannot appear at any detail level — `Everything` included, the setting where every
other filter has given up — on either channel, in the rows or in All events, and it occupies
neither a `seq` de-duplication slot nor a retention row.

**Both inlets filter, and a mechanism covering only one is a trap.** `ingest_events` (the sim's
`command_events`) and `note_system` (every client-side line) are independent doors into `_events`;
today's ignored kind arrives through the second, and a filter on the first alone would have looked
right and done nothing. In `ingest_events` the test sits **before** the de-duplication, so an ignored
row burns no `seq` — otherwise the day a kind stopped being ignored, the dock would swallow the first
re-ingest of every row it had previously dropped.

**AN IGNORED KIND IS NOT A RETIRED KIND**, and that is the obvious misreading to keep closed. The
event still exists and is still emitted: the sim goes on writing it, the Inspector's Logs tab
goes on printing it in full, and a mod may want to read it. This is a display filter on ONE surface.

### The System channel carries two kinds, because it carried two things

`system` used to carry both an acknowledgement and a fault under one name, so no kind-level rule
could separate them and `Advance 1 turn.` sat on the bar on turns 1 and 2 of a new game — a receipt
for a button pressed a second earlier, printed as news.

| Kind | What it is | Where it goes |
|---|---|---|
| `command_echo` | a receipt for a command this client accepted for sending — `Advance 1 turn.`, `Answered the question.`, `Stop improving (12, 8).`, every `_send_formatted_command` message | the Inspector's Logs buffer only; **the dock ignores it** |
| `system` | a FAULT or a state change — command refused, socket lost/restored, `resync requested (unapplicable delta)`, and the HUD's own feedback (`Quick-hunt · No idle workers to assign`) | the Logs buffer AND the dock's System channel |

**The boundary is: a command accepted for sending is an echo; everything else is a fault.** A
rejected or failed send stays `system` — that is exactly when the player needs to hear it — and so do
both `resync` sends, which state `KIND_SYSTEM` explicitly rather than taking the echo default: the
client sent them because a frame could not be applied, so they are not a receipt for anything the
player did.

The kind is threaded as a **defaulted parameter** down `Inspector.system_event` → `Main.
_on_inspector_system_event` → `_note_system_event` → `EventDockPanel.note_system`, so every existing
caller keeps its meaning and only the acknowledgement path opts in — one line, `_send_command`'s
accepted-send log, which is the single place in the client where a command is known to have gone.
`Main._send_runtime_command` and `Inspector.send_runtime_command` carry an `ack_kind` for the same
reason in reverse: their default IS the echo, and the resync caller overrides it.

**The HUD's own `system_note_requested` chain carries no kind, and posts at the Alert rung.** Its one
note today is the turn orb's unanswered fork, a fault or a state change by construction; the HUD has
no acknowledgement path, so `Main` states nothing and the `system` default stands. It is an ALERT
because a routine note sits under the dock's default detail floor, so the player never sees it — the
fog-off notice (#1137) was silent in playtest for exactly that reason.

`command_echo` has a `CHANNEL_BY_KIND` row even though the dock never reaches that lookup for it: the
channel a kind belongs to is a fact about the kind, independent of one surface hiding it, and without
the row, dropping it from `IGNORED_KINDS` would file command receipts on the WORLD channel.

`ui_preview` states the claim as ABSENCE FROM THE STORED POOL rather than from the rendered rows —
"ignored" is stronger than "not shown", and a rendered-scope assertion narrows silently to whatever
is on screen. Eight assertions: both inlets, the `seq` slot, the `Everything` floor with both
channels on, and — in the same batch — a genuine `system` fault and a world event that MUST survive,
without which every one of them would pass on a dock that ignored everything. Sabotage-verified by
moving the filter to `_visible_events()`, which fails the four pool-scoped assertions while the two
visible-scoped ones stay green, and by moving the ingest test after the de-duplication, which fails
the `seq`-slot one alone.

## A row's ink is its rung

A row carries no icon. Its message is in the danger ink at Alert, plain ink at Notable and quiet ink
at Routine; the turn follows it, quiet. The rung is the whole of the mark, so a `status=` token that
changes the rung changes the ink with it.

## Herds short of hands, and the hunt's report

`herd_under_herded` is Alert (a loss under way); a slipping rung stays Routine. A `hunt_report` the sim names
without a verb (`The Wild Boar hunt`) is composed from its figures: `Hunters killed 2 <species>`, that the
animal got away, or that none was found (`EventWords`, `HudEventVocab.HUNT_*`).

## The `status=` token sets the rung, and it is the only thing above the kind

`_resolve_rung` asks `DETAIL_STATUS_RUNG` first and `RUNG_BY_KIND` second. The table is
`{token: rung}`, and the row's ink follows the rung.

| token | rung | why |
|---|---|---|
| `status=feral` | Alert | a rung has reverted; the investment is gone |
| `status=lapsed` | Alert | the labor row was destroyed outright and its queued build went with it |
| `status=trimmed` | Notable | the source is still worked, by fewer hands than the player set |
| `status=pruned` | Notable | the crew still stands there; what it TAKES was narrowed |
| `status=stalled` | Notable | the crafting bench lost its LAST hand; the job stops and keeps everything |
| `status=slipping` | Routine | a rung's meter is falling for want of keeping; the rung still stands |

**Notable is the ladder's own answer for a crew that was merely cut.** Routine is *"bracket
transitions, and receipts for things the player asked for"*, and a cut crew is the opposite of a
receipt — the player asked for six and got three. Notable is *"the world changed in a way worth
knowing"*. Not Alert: this ladder puts a DEATH at Notable (see "The demographic kinds split on
HEAD-COUNT"), and a shed crew is a consequence of one.

**The two Notable tokens were silent for a release, and the absence is what the split fixes.**
`trimmed` and `pruned` ride `forage` / `hunt` / `cultivate` / `corral`, every one of which is
`RUNG_ROUTINE`, against a `DEFAULT_DETAIL_LEVEL` of `RUNG_NOTABLE` — so `systems::labor::
announce_shed_crew` announced a band going 6 → 3 to nobody on default settings, which reads from the
player's side as the number they had just set moving on its own.

### `stalled` is a THIRD Notable token, because neither existing one was true

The crafting bench joined the shedding order, and a short band that takes its **last** hand stops the
job — the recipe, the progress, the finished count and the **materials already drawn** all stay, and
re-staffing resumes where it left off. `systems::labor::announce_shed_bench` needed a token neither
existing one could carry:

- **`trimmed` says *the crew is smaller and the source is still worked*.** A bench at zero is not
  worked, so on the last hand that is false.
- **`lapsed` says *the row is GONE and its investment with it*, and is ranked ALERT for exactly that
  reason.** Nothing here is destroyed, so it would be false **and** would shout — about a state one
  command undoes.

So `stalled` ranks with `trimmed`: **Notable**, chosen on the ladder's own words.

**A bench that still has hands on it IS a `trimmed`**, in that token's own terms, and reuses it with
`kind=bench`. The third token exists only for the state neither describes, and the harness stages
both bench lines so the new one cannot quietly become every bench row.

⛔ **IT NEEDED A `DETAIL_STATUS_RUNG` ROW AT ALL BECAUSE `craft` IS NOT IN `RUNG_BY_KIND`** — so it
takes `DEFAULT_RUNG` (`RUNG_ROUTINE`), under the dock's own `DEFAULT_DETAIL_LEVEL`. Without the row a
craft crew disappearing announces itself to nobody, which is precisely the defect the `trimmed` /
`pruned` split was added to close one web over. **It also takes a `DETAIL_STATUS_WORK_LINK` row**: the
sim changed a labor row unasked, the bench is staffed from the list like any other crew, and
`announce_shed_bench` writes the `band=` the jump needs.

### `slipping` is ROUTINE, and its loss is the Alert

`core_sim::intensification::announce_rung_decay` writes two lines about one rung:

- **The slip:** `status=slipping rung=<key> x= y= progress=<%>`, labelled `Field at (44, 24) is
  slipping — 94%`, at Info importance.
- **The loss:** `status=feral reason=untended …`, which is already Alert.

**The slip is a meter moving, and staffing the keeping reverses it.** So it sits below the default
floor at Routine, in the quiet ink. A player who
raises the floor to Everything sees it coming; one on defaults is told when the rung is gone.

**The detail column says only the status.** The label already says the place and the percent in
words, so `rung`, `progress`, `x`, `y` and `reason` are dropped from both decay lines, and the
column reads `slipping` / `feral`. The drop is `HudEventVocab.DETAIL_KEY_HIDDEN_BY_STATUS`, keyed by
the `status=` token. It is not `DETAIL_KEY_HIDDEN`, because `x` / `y` are the only place a forage
`trimmed` line names its tile.

**It is in `DETAIL_STATUS_WORK_LINK`**, because the keeping is staffed from the list. Like every
member, it links only where the detail carries `band=`. **The sim writes `band=` on both decay
lines** — the faction's band with the largest crew on the site, or a road's keeper — so a slip on a
band-held site offers the jump; a line with no band of that faction on the site carries none and
renders linkless. `chapters/event_dock.gd` (`event_dock_rung_slipping`) stages both shapes and claims
that only the `band=`-bearing one offers it.

### A cut row offers the way to what it cut

A row whose `status=` token is in `DETAIL_STATUS_WORK_LINK` (`trimmed`, `lapsed`, `pruned`,
`stalled` — a labor row the sim changed unasked; `slipping`, whose remedy is the keeping crew;
**not** `feral`, which changes a source and leaves the work list alone)
draws a `Work` link and emits `band_work_tab_requested(band_id)`. It is the dock's **first and
only per-row signal**; every other one it publishes is about the strip.

- **The link appears only where the detail carries a `band=` token.** A jump has to name a band, and
  the client will not recover one by reading `foragers at (60, 0)` out of a rendered label —
  recovering data from prose is the drift the whole `key=value` contract exists to prevent. Absent,
  the row still renders, still at its Notable rung, with no link.
- **The labor system writes it, through one seam.** `systems::labor::band_detail_token` appends
  `band={id}` at `announce_shed_crew` and at the three lapse sites beside it (`out_of_range`,
  `herd_gone`, `out_of_leash`), and `server.rs`'s `status=pruned` line writes its own. It is the
  band's **durable `BandId`**, never the ECS entity — both are `u64`, which is the confusion
  `xtask/src/command_guard.rs` exists because someone once shipped.
- **A cohort with no durable id still emits its line and renders linkless**, which is the demographic
  feed's own rule rather than a fabricated `band=0`. The band-wide roles (`kind=scout` / `warrior`)
  name no source at all, which is the second reason the band is stated rather than inferred from the
  row.
- **It carries a `band_id`, not an `entity`.** The dock's only handle on a band is the wire's durable
  `BandId`; `BandPanelController.show_work_tab` takes the client-local entity. **The roster is the
  only place the two meet**, so the join happens exactly once, in `HudLayer.show_band_work_tab`
  (`HudBandLaborState.player_band_by_band_id`) — the dock never learns an entity and the panel never
  learns a `band_id`. `Main` relays, as it does for every other dock signal.
- **The route is the job's, not a second one** — `jump_to_band_entity`, whose note forbids
  a second way to make a band the subject. Everything downstream of the join (jump only when the
  subject is not already that band, tab set AFTER the jump, an unresolvable band still gets the tab)
  is `show_work_tab`'s own contract.
- **The link is a `Button`, and it must not be `clip_text`.** Clipping keeps a Button's text out of
  its minimum size, which beside a `SIZE_EXPAND_FILL` label means it is allocated exactly zero pixels
  — it shipped that way for one build, passing every count-and-press assertion while rendering
  nothing. A row's natural width is allowed to grow instead, which is what the unclipped detail label
  beside it has always done; a detail that does not fit is cut or left
  out rather than widening the row. `ui_preview` asserts a drawn width, not just a count.

## The wire tokens are a CONTRACT; what the player sees is rendered from them

A `detail` arrives as space-delimited `key=value` fragments — `category=settle_site at (64,36)`,
`band=3 count=4 direction=out`. **They are sized for a parser, not for a reader**, and they exist so
the client can do work with them: join `band=` to the roster name, promote a `status=` row to the
Alert rung. The dock printed them verbatim at first, so a row read `category=settle_site at (64,36)`
on a player-facing bar — an internal identifier where prose belongs.

`EventDockPanel.detail_phrase` renders them, over three tables in `HudEventVocab`:

| Layer | Does | Example |
|---|---|---|
| `DETAIL_KEY_HIDDEN` | drops keys the LABEL already carries — `band`, `count`, `expedition`, `killed`, and `band_changed_hands`' `from` / `to` / `side` | `band=3 count=4 direction=out` → `departed`; `band=4 from=1 to=0 side=gained` → `` |
| `DETAIL_VALUE_LABELS` | the enumerated values in English, used VERBATIM (several are deliberately lowercase, reading as a phrase continuing the label) | `settle_site` → `Settle site`, `out` → `departed` |
| the generic fallback | underscores → spaces, first letter capitalised | `herd_gone` → `Herd gone` |

**The fallback is the load-bearing layer, not the safety net.** Kinds and tokens are added
server-side with no schema change, so a value with no table row is the *common* case over time — a
raw identifier reaching the screen has to be impossible by construction rather than by anyone
remembering to add a row. `ui_preview` states both guarantees as general properties — no Label the dock renders may contain a
`=`, and no rendered detail may carry a trailing-zero decimal — each with preconditions so it cannot
pass vacuously. **The second one caught the harness twice**: first the fixture had no `{:.3}` number
in it at all, and then, once it did, the row carrying it sat outside the log's five-turn window, so
the on-screen scan walked rows that never could have failed. It now scans `detail_phrase` over the
whole retained pool as well as the rendered labels, which is the complete property and cannot drift
out of view.

Three details in the walk are not obvious:

- **A NUMERIC value keeps its key, an enumerated one does not.** `Killed 2.000` is meaningless
  without the key; `Category Settle site` is worse for having it.
- **A bare word continues the previous value.** The sim writes `species=Grey Wolf`, so a naive
  space-split drops the `Wolf`. The one exception is `DETAIL_FILLER_WORDS` (`at`), which is grammar
  the ` · ` join already supplies.
- **Coordinates stay** — re-spaced to `(64, 36)`. They were the one part of the raw detail worth
  keeping.
- **A handover renders an EMPTY detail column, and every one of its four tokens is hidden on the
  same test.** `band=` is substituted into the label as always; `from=` / `to=` are raw FACTION ids
  the label already names in prose (*"left us for Faction 1"*, which the people join renders as the
  faction's published name), so rendering them would print `From 0 · To 1` — exactly the
  identifier-on-a-player-bar the walk exists to prevent. `side=lost|gained` is hidden rather than given
  `DETAIL_VALUE_LABELS` rows because *left us* / *joined us* is the whole of what it means and the
  label says it in English; it stays a machine contract, the handle that matches the two halves of
  one handover. **`direction=out|in` on `migrated` is not the counter-example it looks like**: that
  label counts PEOPLE and never says which way they went, which is why its value is spelled out
  where this one is dropped.
- **A number is TRIMMED, never rounded** (`_trimmed_number`). The sim writes casualties with
  `{:.3}` — honest on the wire, where a `Scalar` really can be fractional, and debug output on a
  notification bar: `Killed 2.000` is a float where the player is owed a count. Trailing zeros and a
  bare decimal point come off, so `2.000` → `2` while `1.750` → `1.75`. Rounding would state a
  precision the sim did not, and a casualty count reading `2` when the sim said `1.5` is a lie the
  player cannot detect. The early return on "no decimal point at all" is load-bearing: `rstrip("0")`
  on a bare `100` answers `1`.
- **`killed` is hidden and `wounded` is not.** The label already says "cost the party three lives",
  so `Killed 3.000` beside it says one thing twice in two notations; `wounded` is the half the label
  never carries.

**The RAW string stays the input to `DETAIL_STATUS_RUNG`.** That rule matches whole `key=value`
fragments against the wire text and must never start matching prose, which is why the phrase is
built at RENDER time and never stored back onto the event.

### …but a detail the sim wrote as a SENTENCE is shown verbatim

**Every COMMAND REFUSAL takes that shape.** `emit_command_failure` puts the sim's own explanation in
the `detail` slot — *"Scouts 2 cannot start a life here — nobody at home could point at that place —
a founding site must join one of your bands across ground your people have mapped."* — and the token
walk splits on spaces, so it rejoined that sentence as a column of capitalised words separated by
` · `. `detail_phrase` therefore short-circuits on prose (`_is_prose_detail`).

**A SINGLE BARE TOKEN IS NOT PROSE**, which is half the test: `herd_gone` is an identifier and must
keep reaching the screen as `Herd gone` through the generic fallback. Nor is a detail carrying a
`key=value` fragment or a `(x,y)` coordinate anywhere in it — one token of the machine contract makes
the whole string one. So the rule is *more than one word, and no contract token anywhere*.

It surfaced with `band_founded`'s refusals (issue #510) and it was never specific to them: it fixes
every command failure the sim emits, all of which had been rendering that way.

**Assert the two as a PAIR** — `event_dock_band_founded` carries a refusal and a founding side by
side, and the token row is what proves the walk still runs for details that really are the contract.

**STILL OPEN — a band id in a DETAIL is not joined to its roster name.** That founding's detail
renders `… · Parent 71204 · …`: the `band=` join is `_row_label`'s and is LABEL-scoped, so a second
band id carried as a detail token reaches the player as a raw durable id. Closing it means teaching
`detail_phrase` which keys are band-valued and giving it the roster, which it cannot have today —
it is `static` and takes no roster. The same detail also renders its site as `X 39 · Y 26`, the
existing treatment of every `x=`/`y=` pair in the corpus rather than anything this kind does
differently.

## De-duplication is on `seq`, and that fixed a real bug

Every consumer used to key on the synthesized signature `"%d|%s|%s|%s" % [tick, kind, label, detail]`
(`CommandFeedController`, `TellingPanel`, `Inspector`). **Two identical events in the same turn
therefore collapsed into one** — two wolf packs raiding the same band on the same turn were reported
as a single raid. `seq` is a monotonic per-event int, so it cannot.

**`seq` is ONE-BASED and `0` is a SENTINEL** meaning "this row never went through
`CommandEventLog::push`" — and it is also the FlatBuffers default for an absent field. Keyed on, every
such row would collide onto one; so a row with `seq <= 0` takes the signature fallback instead. That
fallback is deliberately a degrade path, not a second mechanism: it exists so a mixed frame cannot
crash or duplicate every row every turn, and it carries the old collapse-two-identical-rows bug for
exactly the rows that give it no better key.

`ui_preview`'s `event_dock_*` block asserts all three halves — that the fixture's two byte-identical
turn-47 raids survive as two, that a `seq`-less row ingested twice lands once, and that two rows both
carrying `seq: 0` do not collide.

## THE DOCK IS CLEARED ON EVERY FULL SNAPSHOT, AND THAT IS CORRECTNESS

The whole per-frame sequence is `Main.apply_event_dock_frame(dock, snapshot, is_delta)` — **RESET →
CURRENT TURN → RETENTION → INGEST**, in one function because every arrow in it is load-bearing and a
sequence spread across a fan-out is one where nobody can see the order. It is `static` and takes the
dock so `ui_preview` can drive the shipped sequence itself; an assertion that re-typed the order in
the harness would pass on whatever order `Main` chose, which is the only thing under test.

The clear comes first, and on a full frame only: `if not is_delta: reset()`, **before** that
snapshot's events are ingested.

`CommandEventLog` is checkpoint state, so a **rollback** restores it *including* its `next_seq`
counter — the replayed events therefore reuse sequence numbers the client has already seen. A
rollback publishes a FULL frame. Without the clear the dock suppresses every replayed row as a
duplicate `seq` and goes on showing a plausible but stale log, with nothing anywhere reporting a
fault. It is the same guard `Main` used to apply as `reset_command_feed`, repointed.

**The order is part of the contract**: the same frame carries the backfill, so clearing *after* the
dispatch would wipe what just landed. Nothing is lost by clearing first — a full snapshot carries the
whole retained ring — except the client's own System-channel notes, and a full frame is rare enough
(first frame, resync, `new_game`, rollback) for that to be the right trade against a silently wrong
log.

**For the same reason the retention trim keys on `tick`, never on `seq` arithmetic** — `seq` is not
monotonic across a rollback. A world change needs no separate clear either: it always arrives on a
full snapshot.

`ui_preview` drives the regression directly: a batch, a `reset()` (what the full frame does), then
rows REUSING those `seq` values with different labels, asserting the new rows are what the dock holds
and the replaced ones are gone. Sabotage-verified by making `reset()` keep `_seen_seq`.

### …so THE CURRENT TURN IS SET AFTER THE CLEAR, NOT BEFORE IT

`reset()` sets `_current_turn = -1` and `set_current_turn` only ever **raises** it, so a stamp taken
ahead of the clear is simply erased. What the dock then calls "now" is whatever the newest INGESTED
event's tick happened to be — or `-1` on an empty ring, where `_prune()` no-ops entirely until the
next snapshot. A resync at turn 500 whose newest retained event is turn 495 leaves a client-side
`note_system` posted before the next frame stamped `T495` and grouped under Turn 495 in All events; on an empty ring it is stamped with nothing at all.

The two orderings are not in tension — the clear stays first for the rollback reason above, and the
turn follows it — which is exactly why they live in one function rather than at two points of a
fan-out, where this ordering was wrong for the life of the feature.

`ui_preview` asserts it through `apply_event_dock_frame` on both ring states, reading `_current_turn`
and the stored row's `tick` rather than the rendered rows (the stamp is applied at ingest; a
render-scoped read narrows to whichever page All events is drawing). Sabotage-verified by putting
`set_current_turn` back ahead of the clear: four assertions fail, and the fixture's
"the frame's own event is retained" premise correctly stays green, since it is a claim about the
retention window and not about the order.

## The dock names a band the way the rest of the HUD does

**An event label is composed sim-side, where no roster is in reach**, so it spells the band out from
its durable `BandId` (`Band 7`) and repeats that id as a `band=` detail token — precisely so the
client can re-label the row. The client's own name is the cohort's `name`, the sim's own field, run
through `HudFormat.band_name`; the two renderings differ by construction, and the token is the only
thing that can join them. `Band <id>` is an **id spelled out, not a row number** — it does not move
when another band dies, and it is not a second naming rule.

**An EMPTY client name never substitutes.** `band_label_for_id` answers `""` for a band the roster
does not hold, and the map is published wholesale, so `EventDockPanel._swap_band_label` leaves the
sim's own label standing rather than deleting the subject out of the sentence.

The join needs the roster, which the HUD owns, and the dock is `Main`'s panel — so
`HudLayer.update_band_alerts` publishes `band_labels_changed({band_id: name})` and `Main` relays it.
The sim's label is never changed; neither surface reaches into the other.

**The join is kind-agnostic.** `_row_label` walks `BAND_ID_TOKEN_LABELS` on every row, so the command
echoes pushed through the sim's `push_band_event` (craft queue/edits/priority/auto-craft/skip/crew,
`assign_labor`, `move_band`, `cancel_order`, expedition sends, split, shipment) are re-labelled from
their `band=` token with no per-kind entry; a kind needs none unless it names the band by a different token.

Four details:

- **Resolved at RENDER time, not stamped at ingest** (`_row_label`), so a roster change relabels rows
  already held and a row that arrives before the first `set_band_labels` is not stuck with the
  fallback forever.
- **EVERY token that names a band is swapped, not just `band=`** (arc #527, `BAND_ID_TOKEN_LABELS`).
  A shipment's landing line names the receiving band through the sim's own fallback spelling and
  repeats the id as `destination=<id>`; without a second entry the feed would print one band's raw id
  beside the `Bound for Band 2` the parties strip prints for the same party — two surfaces naming one
  band differently, which is the defect the `band=` swap exists to remove. A table is what stops it
  regrowing once per producer, and each token is its own ROLE: a line can name the sender as `band=`
  and the receiver as `destination=` at once, and sharing a key would rewrite one with the other's
  name.
- **A STATIONED PARTY'S `host=<id>` IS THE THIRD ROLE** (issue #774, `DETAIL_HOST_KEY`). Its launch,
  arrival and end lines name the host through `ExpeditionMission::host_display`, which falls back to
  the same lower-case `band <id>` spelling as a shipment's destination, so it reuses
  `SIM_DESTINATION_LABEL_FORMAT`. The raw id is also hidden from the detail column
  (`DETAIL_KEY_HIDDEN`). **The sim writes the sentences** (`Party stationed with band 5`, `band 5 withdrew
  its hospitality — party returning home`, …) and the client only swaps the name in; it does not rewrite
  them. **A post that ends of its own accord is NOTABLE**: `reason=hospitality_closed|host_gone|home_gone`
  are `DETAIL_STATUS_RUNG` rows at `RUNG_NOTABLE`, because `expedition_recalled` is otherwise Routine
  and a player at the default floor would never learn their people were on the road home. The
  player's own `reason=recalled` stays the Routine receipt it is.
- **A SECOND TOKEN NEEDS A SECOND FORMAT STRING, and the two shipped differ in CASE.** The sim writes
  a band as `Band 3` (`systems::population::band_label`) and a shipment's destination as `band 30`
  (`ExpeditionMission::destination_display`'s last-resort tier, which is the normal path today
  because bands have no names). `SIM_DESTINATION_LABEL_FORMAT` is therefore separate from
  `SIM_BAND_LABEL_FORMAT` rather than a reuse — a shared format would have looked right and never
  fired, which is exactly the silent no-op `SIM_BAND_LABEL_FORMAT`'s own note warns about.
- **The substitution stops at a DIGIT BOUNDARY.** A plain `String.replace` of `Band 3` finds the
  `Band 3` inside `Band 30` first and corrupts the label to `Band 10`. The sim names exactly one band
  per label today, so no live event reaches that trap — which is why `ui_preview`'s fixture
  CONSTRUCTS it (`"Four left Band 3 for Band 30"`) rather than quoting one. It also pins the honest
  limitation: only the band a token NAMES is substituted; a band in the label that no token names
  keeps whatever the sim called it.

## `command_events` is per-frame history, so the dock ACCUMULATES

A delta carries only the rows appended since the baseline; a full snapshot carries the whole retained
ring. So re-ingesting a full snapshot's ring is harmless — it is the backfill for a player who
connected mid-session, and the `seq` de-duplication absorbs the overlap.

Re-ingesting is harmless, but it is **not** what happens: the dock is cleared on every full frame
first, for the rollback reason in the section above. The two are not in tension — the clear costs
nothing on an ordinary full snapshot precisely *because* that frame carries the whole ring, and the
one thing it does cost (the client's own System-channel notes) is the deliberate trade against a
silently stale log. A world boundary needs no separate clear of its own; it always arrives on a full
snapshot and is covered by the same line.

**Retention is measured in TURNS, not entries.** Add a birth, a death and a coming-of-age per band
per turn and a fixed entry ring evicts a wolf raid inside two turns — the cap would quietly eat
exactly the events it exists to preserve. A turn is also the unit the player thinks in and the unit All events groups by. The sim is the authority (`command_events_retention_turns`); the client's
`DEFAULT_RETENTION_TURNS` only bounds accumulation before it has heard.

That window is **hot-reloadable server-side**, so it is read per snapshot rather than latched at boot,
and `Main` pushes it **before** the frame's events — a frame can both narrow the window and carry the
events that must be trimmed against the new value. The native decoder withholds a `0`, which is the
FlatBuffers default and means "not stated", so the client's own default stands rather than a retention
window of zero silently emptying the log.

`TellingPanel` keeps claiming the narrative kinds through **`handles_kind()`**, and the dock skips
whatever that claims. The test stays there, so a kind can never be claimed by both surfaces or
dropped by both.

## The rows are newest first, with one exception

**An unread Alert pins to the leading slot** and holds it until All events is opened (`mark_read`): chronology,
and the raid is never lost under two forage receipts. A new alert re-arms the pin. The pin is tracked as an
**`order`** (the ingest counter), never the record: two events can carry equal field values.

## All events

A `ListingView` over the list, opened by `All events` under the rows; `R` hides only the rows.

- **Left:** turn headings, newest first, one line per kind per turn, paged. The five people kinds are summed in
  words (`42 born, 62 died of old age`); others fold as `3 fields slipping`. **The sum is taken after the rung
  is worked out, only over one rung**, so an alert never hides in a quiet sum. A folded death keeps cause and
  who per ward, and the line names the cause when all share one.
- **Across the top:** `Show` (Trouble, Notable, Everything), `World` / `System` / `Battles`, `All wards`
  (by the event's band; not saved), `Lines on the map`. The first two and the last are the saved preferences.
- **Right:** the chosen line, a painting where one fits, each event with its ward and links (a folded line has
  them on each part); out-of-sight ones are dim with the reason. A people kind charts the turns held: the gold
  bar is the line's own figure, what other levels add stands on it in red. `Show on the map` where there is a
  place. Knowledge learned links to `Knowledge`.
- What is shown while it is open counts as read, and the page follows the chosen line on a new turn. Picking
  anything else closes it; a new world forgets its state.

## Where the events stand

The events take the top of the room `ScreenLayout` gives (`land-panel.md`): top left, at most
`ScreenLayout.EVENTS_WIDTH` wide, never at the bottom. They are not a reserver: no `MapView` inset,
no HUD offset, nothing in `_reservations`.

- **`set_layout(rect, small)`** is how they are placed (`Main.forward_screen_layout`). A panel docked
  left moves them beside it and one docked top moves them under it, because the room did that. With no
  layout given they compute one of their own.
- **`height_changed(height, glass)`** says how far down they draw (`drawn_height()`, 0 while hidden)
  and whether they stand on a glass pane. `Hud.set_events_extent` puts it into the layout, which
  starts the floating room and the left column under them and draws the pane.
- **The height is the preference's, not the content's**: `recent_count` rows of `ROW_HEIGHT` and the
  link row, with blank slots for rows there is nothing to put in. A small screen shows
  `SMALL_ROW_COUNT`.
- **Only rows and links take the mouse**; the card and containers are `IGNORE`, so the map has the rest of
  the strip.
- **A row never widens the events rect.** Links are drawn whole; the detail is cut to what is left,
  and left out (the tooltip carries it) when that is too little to read.
- **Type is the new look's** (`LookStyle.theme()` on the root): rows 20, nothing under 18.

`ui_preview`'s `event_dock` chapter drives these through `tools/ui_preview/event_bar.gd`, which
wires a panel to the HUD the way `Main` does.

## Preferences live in `[events]` of `user://narrative.cfg`

`recent_count` (2) · `detail_level` (`notable`) · `channels` · `suppressed`. **Not a third
prefs file** — that file already holds the voice register, the Telling's collapsed state and
`[hud_panels]`, and the panel rules say not to add another.

`config_path_override` is a static, and it falls through to `NarrativeForkPanel.config_path()` when
unset — so a harness that has already isolated `narrative.cfg` (every one of them has) gets this
section isolated with it, and the explicit override is there for one that wants the dock's own walk
kept out of the Telling's scratch file too.

**`suppressed` migrates from `[hud_panels] command_feed_suppressed`**, read once and then ERASED, so
a player who had opened the retired feed with `R` lands on the bar that replaces it open too and a
stale key can never overwrite a later choice. Note the *default* flipped: the feed shipped hidden
(six read-only receipts in a dock column that had the verbs in it); the bar ships **visible**,
because a notification the player has to go and find is the thing this arc exists to remove.

## Other command surfaces
- The Inspector's console chatter fills the Logs tab's buffer AND rides out to the dock's System channel,
  the only surface a player sees it on.
- **The controller that posts a client-side note takes a `Callable` note sink** rather than a
  `CommandFeedController` reference — `TurnOrbController`, for the unanswered fork (the knowledge
  unlock and the quarry refusals that once shared it are retired). It resolves to
  `HudLayer.note_system_event` → the `system_note_requested` signal → `Main` → the dock. The HUD
  emits rather than reaching for a panel it does not own — the coordinator mediates, as everywhere
  else.

## The material half's two kinds (`docs/plan_standing_upkeep.md` §4.9 item 12)

**NEITHER COULD HAVE INHERITED A RUNG, AND ONE OF THEM DOES NOT TAKE ITS KIND'S.** `kit_life` and
`material_shortfall` are the sim's two new `CommandEventKind`s, and importance is resolved entirely
client-side — **no schema change**.

- **`material_shortfall` → `RUNG_ALERT`, and IT NAMES THE BAND.** An investment is about to start
  coming apart for want of a good, which is the Alert rung's own description. The sim edge-gates it on
  `LaborAllocation::material_shortfall_warned`, so the rung never means "every turn".
- **`kit_life` → `RUNG_NOTABLE` in `RUNG_BY_KIND`, and that entry is the FALLBACK.** The line's real
  rung is the `life_readout` SEAM it crossed, which the sim writes as `severity=warn|danger` —
  resolved by `snapshot::crafting::life_severity` off `equipment.json`'s own `warn_fraction` 0.34 /
  `danger_fraction` 0.10. ⛔ **No threshold is invented on this side.** The quieter of the two is the
  honest default for a line carrying no token at all.

- **`bench_material_short` → `RUNG_NOTABLE`, `status=bench_short` NOTABLE, WITH THE WORK-TAB LINK**
  (issue #777). *"{Material} will run short at the bench"* is a forecast: nothing is lost yet, the bench
  stalls and recovers when stock arrives — the difference from `material_shortfall`'s Alert, where an
  investment is already coming apart. Its remedy is a crew gathering the material, sent from the list, and the
  sim writes `band=<BandId>` (`status=bench_short material=<id> short=<n> held=<n> band=<BandId>`), so it
  is in `DETAIL_STATUS_WORK_LINK`. `material` / `short` / `held` take the generic detail walk exactly as
  `status=outrunning`'s keys do; none is in `DETAIL_KEY_HIDDEN`.

**THE SPLIT RIDES `DETAIL_STATUS_RUNG`, NOT A PARALLEL TABLE.** That table already overrides a kind's
rung from a whole space-delimited `key=value` fragment, which is exactly the job — so `severity=warn`
(Notable) and `severity=danger` (Alert) are rows in it. `_detail_status_key` matches whole fragments, so a
`severity=` token can only match the field it names. It is why that table's contract is `key=value` and
not `status=`.

**`status=outrunning` IS IN THE TABLE TOO, AND IT AGREES WITH ITS KIND RATHER THAN OVERRIDING IT.**
`material_shortfall` is already Alert; the row exists for the two things only a member of that table
gets — the `⚠` its rung names, and eligibility for `DETAIL_STATUS_WORK_LINK`, which
`_detail_status_key` returns no token for otherwise. **Warn amber, not the raid crimson**, exactly as
`feral` and `lapsed`: a loss the player can still head off by crafting or by holding less.

> ### ⛔ WITHOUT THE `Work tab` LINK THE MATERIAL ALERT NAMES NO BAND AT ALL
>
> The sim's label is *"Hurdles is running out"* — no band in it — so `SIM_BAND_LABEL_FORMAT` has
> nothing to rewrite, and `band` sits in `DETAIL_KEY_HIDDEN` on the premise that the label already said
> it. **This kind exists to replace the faction `Gear` row's `⚠ 1 band` → *which band* drill-down,
> which was a JUMP**, so the link is not a convenience: without it the discovery path would have been
> deleted rather than moved. `announce_material_shortfall` writes `band=` as the durable `BandId`.
>
> **The Work page is the right destination rather than merely an available one.** The bill is what this
> band's improvements demand, and what the player can DO about it is on that tab: staff the bench that
> makes the good, or stop holding a rung. A `kit_life` row deliberately offers NO such jump — a worn
> spear is not a labor row the sim changed unasked, and a link mounted on every new kind means nothing.

**Both kinds are stated in `CHANNEL_BY_KIND`** rather than left to `DEFAULT_CHANNEL`, for the reason
that table gives about `KIND_COMMAND_ECHO`: a channel is a fact about the kind, and these two are the
ones most easily mistaken for client chatter, since the remedy for both is something the PLAYER does.

**Frame:** `event_dock_material` (`chapters/event_dock.gd`) carries all three rows at once — the whole
claim is that the two kit seams read APART, and a split asserted one row at a time passes on a client
that files every `kit_life` line at one rung.

## ⛔ A DEATH'S RUNG IS ITS BRACKET, and half of the old invariant was reversed to get there

`died` was pinned at `RUNG_NOTABLE` for every bracket. The justification beside it was written
**entirely about elders** — *"bands lose elders to cold as a matter of course, and a rung that
interrupts for every one of them trains the player to stop reading the bar"* — and never made a case
for workers or children, because there is none: a worker dying is labour lost whatever killed them,
and a child is the band's next worker. It then leant on an escape hatch: *"a death that MATTERS (a
band starving out) announces itself through the starvation and morale channels that already exist."*

**Issue #614 is the case that disproves the escape hatch.** Temperature mortality is FOOD-INDEPENDENT
and leaves morale clamped at 100 %, so a band freezing its workers away announces itself through
neither channel — the count fell and the bar carried one Notable line the player had every reason to
skim.

So the kind SPLITS ON THE `bracket=` TOKEN, riding the mechanism `kit_life`'s `severity=` split
already established (`DETAIL_STATUS_RUNG`, matched on a whole space-delimited fragment):

| `bracket=` | rung | why |
|---|---|---|
| `elder` | **Notable** — unlisted, falls through to the kind | unchanged, and deliberately so until an elder means something mechanically |
| `working` | **Alert** | labour lost, whatever killed them |
| `child` | **Alert** | the band's next worker |

**The tokens are the sim's own** (`systems::population`'s `DeathBracket` — `child` / `working` /
`elder`, written by the single `bracket=` site in the workspace). Invent a fourth spelling and the
split silently stops matching.

**A promoted death reads in the danger ink** (Alert) and an elder's in the plain ink (Notable).

**The elder row is the CONTROL in `ui_preview`, not decoration.** Without it, promoting the whole kind
passes every other claim in that state and throws away the reason the kind was Notable in the first
place — and the run proves it: promoting `died` outright also broke a pre-existing pinned-alert
assertion elsewhere in the suite.

### `cause=heat` — the temperature term's other tail needs its own word

The sim grew `DeathCause::Heat` when the temperature term became two tails, so a death on hot ground
reports `cause=heat` and labels "3 workers died of heat in Band 1". **It rides the `died` event's
detail string, so there is no schema change** — but the client's `DETAIL_VALUE_LABELS` had `cold` and
not `heat`, and an unlisted value falls through to `_english`, which capitalises. The row would have
read `Heat` in the middle of a sentence: legible, and not English.

So `"heat": "heat"` sits lower-case beside `"cold"`, for the reason the whole lower-case cluster
there exists — **the phrase CONTINUES the label, it does not head a column.** `ui_preview` asserts the
rendered phrase both ways (contains `heat`, does NOT contain `Heat`), because a check for presence
alone is satisfied by the capitalised fallback.

> #### ⛔ A `cause=heat` OR `cause=cold` ROW IS NEVER AN ELDER, AND A FIXTURE MUST NOT MAKE ONE
>
> Elders always report `cause=age` on a lethal tile: the flat old-age term (20 %/turn) outweighs even
> the elder-weighted temperature ceiling (15 %), so the temperature causes can only ever appear on
> **child and worker** rows. That is pre-existing and correct — it is what stops a band burying its
> elders from reading as a weather report — and it is **not** to be special-cased. It only matters
> here because an elder fixture written to exercise this vocabulary would fail for a reason that has
> nothing to do with it.

## `reason=host_not_found` / `reason=destination_not_found` — arrived at the remembered place, found nobody

Two more `expedition_recalled` end reasons beside `host_gone`: a stationed party reached where its host
was last seen and found nobody (`status=returning reason=host_not_found host=<id>`), and a shipment's
destination likewise (`reason=destination_not_found destination=<id>`). Both are `DETAIL_STATUS_RUNG`
rows at `RUNG_NOTABLE` with the reduced mark, exactly `host_gone`'s; the phrase table says "no sign of
them where last seen". The sim writes the sentence and `BAND_ID_TOKEN_LABELS` swaps the band's name in.

`reason=home_gone` (`status=returning reason=home_gone host=<id> expedition=<bits>`) is a third
sim-ended post: the party's own home band is gone. It is a `DETAIL_STATUS_RUNG` row at `RUNG_NOTABLE`
with the reduced mark, and the phrase table says "their home band is gone".
**`destination` joined `host` in `DETAIL_KEY_HIDDEN`**: its raw id had been printing as
`Destination 5183` beside the already-named label.

## `dealing` and `treaty` lines (early diplomacy, issue #233)

Two kinds, both **Routine** in `RUNG_BY_KIND` (stated rather than left to the default): a post, an answer,
a lapse, a settled exchange, a treaty formed or amended are receipts for things the player asked for or
already saw on the Trade tab. The moments that matter are lifted by the DETAIL, never by the kind:

- **A dealing's `offered`, `accepted`, `refused`, `declined`, `expired` and `failed` are Notable; `posted`,
  `withdrawn` and `countered` stay Routine** (`HudEventVocab.is_notable_dealing_line` over
  `DEALING_NOTABLE_STATUS_TOKENS`, read by `EventDockPanel._resolve_rung`; a TREATY line is Notable only on
  `status=offered`). `offered` is written to the RECEIVER alone and silence refuses the item after one turn;
  the others say a bargain landed or fell through. A reply (`kind=reply`) is an ordinary dealing line: the
  sim posts `offered` to the original sender, `posted` to the namer, then `accepted` / `declined` /
  `expired` / `failed reason=receiver_short` to both and `withdrawn` to the namer. Their phrases
  (`DETAIL_VALUE_LABELS`: `declined` reads `turned down`) continue the label. It is not in
  `DETAIL_STATUS_RUNG`: an offer keeps its kind's Notable rung.
- **A treaty ended by the OTHER people is Notable; the viewer's own breach is a receipt**
  (`HudEventVocab.is_treaty_end` / `breach_against_us`). Both sides get the same `status=ended`, and the
  difference is a comparison, `with=<partner> breaker=<who broke it>`: a breach against the viewer has the
  partner as the breaker, so the two match; `breaker=0` against another partner is a lapse (that people is
  no more). A treaty end is decided by that comparison alone, because the status table's
  `reason=hospitality_closed` row would otherwise lift the breaker's own line. The breach wears the reduced
  amber mark (`BREACH_STYLE`).

Every other status the sim emits (`posted`, `accepted`, `refused`, `expired`, `countered`, `withdrawn` with
`reason=link_broken`, `failed` with `reason=launch_failed|receiver_short`, `settled`) is Routine, so none
shows at the default floor.

**Tokens become labels the existing way.** `sender=<band>` is a fourth role beside `band=` /
`destination=` / `host=` (`DETAIL_SENDER_KEY`, the sim's lower-case `band <id>`); `with=` and `breaker=`
join `from=` / `to=` in `PEOPLE_ID_TOKEN_KEYS` and swap the sim's `Faction <id>` for the published name.
`dealing`, `sender`, `kind`, `with`, `breaker`, `carrier` and `reported` are hidden from the phrase (join
keys, or said by the label), `status=ended`'s `reason` is hidden, and the new stage and reason values have
`DETAIL_VALUE_LABELS` phrases. **A foreign band has no roster name**, so `Hud.update_band_alerts` also
publishes the names the viewer's ties remember (`subject_name`) in `band_labels_changed`; the roster's own
name always wins.

## `settlement_stage_reached` is NOTABLE; `found_settlement` and `sedentarization_prompt` are gone

A settlement (a tribe, or a lone band in none) reaching a new stage is told on the feed the first turn it
does (#176), and `hud_event_vocab.RUNG_BY_KIND` rungs it `RUNG_NOTABLE` -- the world changed in a way
worth knowing, not a danger. The founding and prompt kinds left the sim with the stage's removal from the
sedentarization meter, so neither has a rung or a fixture.

## `camp_raided` / `camp_razed` / `camp_conquered` / `camp_withdrawn` — the war news (#850, #1052)

Each event is two rows, one per side, carrying `band= from= to= side=lost|gained captives= food= took=
burned_food= burned=` (the last two on a raze only; a withdrawal carries none of the goods). The dock
composes the label itself (`EventDockPanel._camp_event_label`, tables in `HudEventVocab`), in the SAME
words as the after-the-battle panel's headline (`HudAftermathVocab.headline` IS `camp_event_label`); the people is
the subject: lost side `<People> raided X` / `<People> burned X` / `<People> conquered X` / `<People> withdrew from X`;
gained side `You raided X` / `You burned X` / `You conquered X` / `You withdrew from X`. The band is joined by `band=` through
`HudEventVocab.camp_name_of` (the roster's name, else the camp's name cut out of the sim's **unswapped**
sentence, since the people swap rewrites the ` of Faction N` span the name is recovered from), the one
resolver the panel reads too; the other people by `to=` on a lost row through `FactionNames`. A row missing
its tokens keeps the sim's label. The row's detail phrase is `HudAftermathVocab.summary`
(`lost 40 food, 6 goods, 2 captives` / `carried off ...`, empty when nothing moved); the items are counted,
not named, because the dock holds no item catalogue and the panel names each.

Rungs are per KIND, so they cannot differ by side: raid, raze and withdrawal are Notable, conquest Alert,
on both. They ride the World channel (the default). The panel the same rows open is in
`hud-modules.md` -> "After the battle".

## An army sighted is a decision (`army_sighted`)

The sim tells a people once when another people's army comes into sight (edge-triggered), and the dock
turns it into a row with a choice. `HudEventVocab.KIND_ARMY_SIGHTED` is Notable on the Battles channel.
`EventDockPanel._army_sighted_label` composes the label in on-screen words from the detail tokens
`unit= size_low= size_high= near_name= distance= direction=` (the count reads `N` or `L–H`): `2nd Squad sights the Riverfolk Spears (12 warriors), 3
hexes east` (no near unit: `We sight the ...`). The army's name is the sighted section's while it is in
sight, else recovered from the sim's own sentence; a row missing its tokens keeps the sim's label. The row's
detail phrase is suppressed because the label already states every token.

**The two buttons depend on the live sighted set, not on the row.** `Main` pushes `ArmySection.sighted` to
the dock (`set_sighted_armies`, a whole-section replace, rows re-render when it changes). A row offers
`Attack` and `Keep going` only while its `unit=` army is in that set and the player has not pressed
`Keep going` for its `seq`; both disappear the moment the army leaves sight. `Keep going` sends nothing.
`Attack` emits `army_attack_requested(enemy_unit, near_unit, near_band)`, which `Main` relays to
`Hud.show_attack_mode`; the dock never holds the order of battle. Harness: `chapters/sighting.gd`.

## Battle rows read in words

`EventDockPanel.battle_detail_phrase` turns a `battle_round` / `battle_ended` detail into `6 of yours dead, 1 wounded · 4 of theirs dead, 1 wounded` / `2 rounds`: the `battle_round` tokens are `killed= wounded= theirs_killed= theirs_wounded=`, whole people from the receiving people's point of view, dead and wounded apart, and a side that lost nobody says nothing. They are the same integers the battle panel's cost lines show (`HudCampStoryVocab.losses`); `battle_started` and `battle_group_broke` carry no phrase, so engine fields (`killed=0.597`, `index=`, the Debug `outcome`) never reach a row. Strings live in `HudEventVocab` (`BATTLE_*`). Asserted in `ui_preview/chapters/camp_story.gd`.

## `scouts_sighted` (#850)

`HudEventVocab.KIND_SCOUTS_SIGHTED` is Notable on the Battles channel, worded `SCOUTS_SIGHTED_LABEL` ("Recon sighted"). Its detail (`kind=scouts unit=<key>`) is hidden like `army_sighted`'s. It is in `SIGHTING_KINDS`, so the row offers `Attack` / `Keep going` under the same in-sight rule as an army.

## `army_closing` / `army_at_gates` (#850)

Both rows are ALERT rung on the BATTLES channel (`HudEventVocab.KIND_ARMY_CLOSING`, `KIND_ARMY_AT_GATES`); their detail is hidden like `army_sighted`'s. A battle round's "of theirs" counts read `theirs_killed` / `theirs_wounded`.

## `predator_sighted` / `predator_closing` (Predators Phase 4)

`HudEventVocab.KIND_PREDATOR_SIGHTED` is Notable and `KIND_PREDATOR_CLOSING` is Alert (rung table), both `⚠` in the
style table — amber `HUNT_DANGER_ACCENT` for the sighting, crimson `THREAT_ACCENT` for the pack that has set off.
Both stay on the default channel (a pack is not a battle). Their detail is hidden like `army_sighted`'s: the label names the species, the place and the
camp, and `herd=` / `species=` are ids. The Warrior card reads the matching per-cohort fields
(`packs_in_sight`, `pack_closing`) — see `band-city-panel.md`.

## Leader lines (#956)

`leader_rose` and `leader_posted` are Notable with their own mark; how their words and details are
composed is `leaders.md`.

`leader_old` is Notable. `leader_died` is an Alert, except two that are Notable: one of old age
(`cause=age`), which `leader_old` told of beforehand, and any in the pool (`post=pool`), which leaves
no post empty. So a sudden death (`cause=sudden`) of somebody who leads something is an Alert.
`headquarters_overrun` is an Alert for its owner and Notable for the
attacker: both copies carry the reader's faction, so the detail's `side=owner|attacker`
(`HudEventVocab.OVERRUN_SIDE_ATTACKER`) tells them apart. `people=` is a head count. Both rows carry a
`Show` (`army_event_link_requested`): the `hex=` on the map, else the unit in the order of battle.

## The warn-off kinds (#844)

`hostility`, `source_scattered`, `source_hold_ended`, `source_razed` and `source_taken` are in
`HudEventVocab.RUNG_BY_KIND`. A crew scattered and a people turning hostile are Alert
rungs, a hold ending, a raze and a take are Notable. The detail keys `unit`, `source`, `against`, `bands` and
`opened` are in `DETAIL_KEY_HIDDEN`: the sim composes the readable label itself and the dock only swaps
`Faction N` for the people's name. The arc is `warn-off.md`. `by` (the promise lines) and `started_by`
(hostility) are hidden for the same reason, and `by`, `started_by` and `against` are in `PEOPLE_ID_TOKEN_KEYS`
so the label's `Faction N` is swapped for whichever of them carries the id.

These five kinds, the army and pack sightings and `army_got_away` are in `HudEventVocab.LABEL_ONLY_KINDS`: the label says
everything their tokens do, so no detail phrase is drawn beside it. `army_got_away` is Notable on the Battles channel
and its label is composed client-side (`HudAftermathVocab.escape_label`: *Snowreach war party fell back. No fight.*).

`is_notable_dealing_line` lifts a sender-side reply (`HudReplyVocab.parse`) and the promise lines
(`promise_broken`, `paid`, `payment_failed`, `payment_lost`) to Notable; `Go there` shows for a `dealing` line
that carries a `source=`.
