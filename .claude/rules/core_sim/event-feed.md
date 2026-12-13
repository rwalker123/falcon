---
paths:
  - "core_sim/src/resources.rs"
  - "core_sim/src/systems/population.rs"
  - "core_sim/src/systems/labor.rs"
  - "core_sim/src/snapshot/mod.rs"
  - "core_sim/src/snapshot/campaign.rs"
  - "core_sim/tests/demographic_events.rs"
  - "core_sim/tests/delta_streaming.rs"
  - "core_sim/tests/apply_delta_producer.rs"
  - "sim_schema/src/apply_delta.rs"
  - "xtask/src/decode_fixture.rs"
---

# The event feed: a turn window, a sequence, and an append-only delta

`CommandEventLog` is the one player-facing stream of *things that happened* — command echoes, the
Telling's beats, a pen lost, a predator raid, and (issue #272) the demographic flows the sim had
always resolved and discarded. This file is the engineering rationale for the three changes that
made it a feed a player can actually read: the bound, the sequence, and the delta.

Design of record: `docs/event_dock_ux_proposal.html`. The client half — the dock, the rungs, the
grouped log — is `.claude/rules/client/`.

## Config files

| File | Key | Purpose |
|---|---|---|
| `src/data/simulation_config.json` | `command_events_retention_turns` (**20**) | How many turns of world events the log keeps — **N means N distinct turns**, the newest included. Long enough to answer *"what happened while I was away"*, short enough to bound a full snapshot. Read into `SimulationConfig`, applied to the log at `build_headless_app` and re-applied on a `reload_config` (`set_retention_turns` prunes immediately, so the published window and the published rows cannot disagree). Published as `CampaignSection.commandEventsRetentionTurns`. **`0` is rejected at parse time** (`SimulationConfigError::ZeroCommandEventsRetentionTurns`) |

## The bound is a TURN WINDOW, not a count

The log used to keep the newest **32 entries**. That was fine while it carried only command echoes.
Once births, deaths and coming-of-age report per band per turn, a count-bounded ring evicts a wolf
raid inside two turns — the cap eats exactly what it exists to preserve.

So `push` drops whole turns off the back: everything older than
`newest_tick − (retention_turns − 1)` goes. A turn is the unit the player thinks in, the unit the
client groups by, and the unit *"earlier turns"* walks backwards through.

- **The newest entry's tick is the window's anchor.** Pushes are monotonic in tick (a turn resolves
  before the next begins; a rollback replaces the log whole), so the row just pushed is the latest
  turn the log knows about.
- **The anchor turn counts toward the window** — ticks `anchor − (N − 1) ..= anchor`, exactly **N**
  distinct turns. The `− 1` is the whole content of the rule: the key is named for a *count of
  turns*, and the client's dock prunes to exactly that count, so reaching back N turns *past* the
  anchor (as `evict` originally did) ships an N+1st turn the dock discards on ingest and makes the
  expanded log's *"showing N of M retained turns"* foot describe a frame that carried M+1.
- **A zero-turn window cannot be configured**, which is what lets `evict` subtract 1 without a
  second underflow guard. `0` is also the FlatBuffers default for
  `CampaignSection.commandEventsRetentionTurns`, and both client decoders read it as *"the sim did
  not state a window"* and fall back to their own default — so a configured `0` would be a silent
  divergence rather than a narrow window. `SimulationConfigData::into_config` rejects it for both
  the boot and hot-reload paths (see `config-loading.md`).
- **The consumer mirrors the window.** `WorldSnapshot::apply_delta` (`sim_schema/src/apply_delta.rs`)
  appends a delta's rows by new `seq` and then keeps `tick >= newest_held − (N − 1)`, anchored on
  the newest tick the client holds — the same arithmetic as `evict`, on the viewer's own rows. The
  backstop below is not mirrored; `core_sim/tests/apply_delta_producer.rs` pins the agreement.
- **`MAX_RETAINED_EVENTS` (512) is a backstop, not the bound.** It exists so one pathological turn
  cannot grow the log — and therefore the resync snapshot — without limit. Reaching it drops events
  from *inside* the window, which is why it sits well above a normal turn's traffic rather than at
  it.

> **A test that counts rows in this log across a long run is now measuring the window.** Several
> already did. `telling_memory`'s medium-advance guard drove 25 turns of collapse and then asserted
> the log still held exactly one advance line; the honest form is *"nothing fired **after** the
> advance"*, keyed on `tick`, because the original legitimately ages out while a re-fire would be
> inside the window and still visible. Same for the demographic guards: they run 15 turns, not 40.

## The sequence is ONE-BASED, and that is load-bearing

Every entry carries a `seq`, stamped by `push` and never reused. A delta ships the rows whose `seq`
exceeds the client's cursor, and **a fresh cursor is `0`** — so a zeroth event would be permanently
unsendable to every new client. `FIRST_COMMAND_EVENT_SEQ` is therefore `1`, and `0` survives as the
*never-pushed* value `CommandEventEntry::new` leaves behind (the log is the only writer).

`next_seq` is monotonic **across eviction**: the cursor is a statement about what the client has
seen, not an index into the ring, so a reissued number would silently suppress a real event.

> ### ⛔ THE CURSOR IS PER SEAT, BECAUSE IT IS A FACT ABOUT ONE CLIENT
>
> *"What the client has seen"* is the whole definition, so a world publishing to N seats keeps N
> cursors — one per `SeatPublishState`, beside that seat's baselines and its own `frame_seq`
> (`factions.md` → "One frame per seat").
>
> **Sharing one would lose rows with no error anywhere.** `diff_appended` ships `seq > cursor` and
> advances the cursor to the highest it *shipped*, so whichever seat's frame was built first would
> take the new rows and the other seat's frame would carry none of them — and because the feed is
> already filtered to the viewer, those rows would then appear in **no** frame at all. The symptom is
> an event feed quietly missing the turns the other player's frame happened to cover: no gap, no
> resync, nothing to notice.
>
> It is also why the cursor could not be made world-level *"since the rows are filtered anyway"*: the
> filter is what removes the evidence. `seat_frames::each_seat_is_sent_every_event_of_its_own_and_none_of_the_others`
> pins it by pushing one row per faction per turn and asserting each seat received every one of its
> own — with the log's window widened for the run, so a row that merely aged out cannot be mistaken
> for a row a shared cursor swallowed.

## `diff_appended` — the third diff shape

Beside `diff_whole` / `diff_indexed` in `snapshot/mod.rs`, and the only one whose baseline is a
single `u64`. `command_events` is a *log*: rows are appended, never edited, and the oldest fall out
of the window. `diff_whole` re-serialised the whole retained ring every turn any event fired — at a
20-turn window, ~200 rows to say that three are new, and the cost grows with the very feature being
added.

**A dropped delta permanently loses the events it carried**, where the old whole-vector resend was
self-healing. That is safe for exactly one reason, and the pairing is not optional:

> the client applies a delta only when it holds the named base frame (`WorldCache::accepts`), and a
> mismatch raises `resync_needed`, whose answer is a **full snapshot** carrying the entire retained
> ring.

`delta_streaming::a_dropped_delta_is_detectable_and_the_resync_answer_re_backfills_every_event`
pins both halves — that the gap is detectable, and that the resync answer really does re-backfill.

**`Baseline::Hold` must NOT advance the cursor.** A mid-tick recapture diffs from the *turn's*
baseline, so advancing the cursor there would consume the rows: the recapture frame would carry
them and the committed turn delta — which the client may be the only recipient of — would never
send them at all. It is the same cumulativity property every other section already has for
recaptures, and here it is the difference between a lost frame being free and being unrecoverable.
A rollback rewinds the cursor to the highest `seq` in the restored entry (`0` when empty), for the
mirror reason: a cursor left ahead of a rewound world suppresses the re-send.

**And it carries no `Whole::held` flag, which is not an omission.** Every other whole section now
does (`turn-profiling.md` → "A HELD section must be restated when it comes back"), because a command
can change a section and a later command in the same tick change it *back*, leaving the client on an
intermediate value no diff reports. **An append-only log has no "back".** The cursor stays at the
turn's value across every held frame, so each one re-ships *every* row since that turn — the second
recapture restates the first's rows by construction, which is exactly what the flag buys elsewhere.
The cost is a double-send, and the client de-duplicates on `seq`;
`delta_streaming::a_recapture_delta_carries_every_event_since_the_turn_baseline` pins it. The window
scalar beside it (`command_events_retention_turns`) is an ordinary `Whole<u32>` and *does* take the
flag — a `reload_config` issued and reverted within one tick is precisely the reverting section that
guard exists for.

## The demographic flows: a rate becomes an event

`advance_demographics` resolved `births`, `maturation` and its death terms as locals and dropped
them, so a band that lost two elders to cold and gained a child looked exactly like a band that did
neither. `DemographicOutcome::flows` returns them; `DemographicFlowAccumulator` turns them into
events.

**Births are a rate.** `births = working × fertility` on a thirty-person band is a fraction of a
person per turn. Rounding per turn either invents a birth in a band too small to have had one, or
reports none all game. So each flow accrues on a per-band carry, and an event fires only when the
carry crosses a whole person, `accrue` subtracting exactly the count it reported and keeping the
remainder. That remainder is what makes a small band's births *late* rather than *absent*, and it is
pinned directly (`components::tests::the_remainder_survives_the_crossing`).

- **One event names a COUNT**, never one event per person: three elders lost to one cold snap is one
  line.
- **The death cause is recorded on the turn it happens** (`DeathCause`, the dominant per-capita
  fraction among starvation, temperature and old age, ties to `Hunger`), and read at the crossing.
  Nothing afterwards can answer it — post-turn brackets carry no record of which term emptied them.
  The temperature term has **two** causes — `cold` below `cold.onset_temp`, `heat` above
  `heat.onset_temp` — carried out of `active_temperature_tail` with the tail rather than re-derived,
  so the same fraction is never printed as the wrong death.
- **Migration needs no accumulator.** `last_emigrated` / `last_immigrated` are whole people already,
  so `push_migration_events` fires from `advance_population_migration` — where those counts are
  resolved — rather than from `simulate_population`, which would report the *previous* turn's moves
  under the current tick.
- **The carry is checkpoint state** (`sim_state::BandRecord::flow_accumulator`, classified in
  `SIM_STATE_COMPONENTS`), for the same reason `BandTravel` is: a band two-thirds of the way to a
  birth was two-thirds of the way there, and dropping the remainder re-times every event after a
  restore.

### Deaths pool onto ONE carry — not one per bracket

`DemographicFlowAccumulator::deaths` is a single `Scalar` fed by the sum of the three bracket flows.
Per-bracket carries is the intuitive shape, it was the shipped shape, and it is wrong for a reason
worth writing down because it will be proposed again:

> **A per-bracket remainder is stranded the moment that bracket's flow stops.** A cold snap kills
> 0.4 of the children and ends; nothing further ever accrues to the child carry, so that 0.4 of a
> person sits unreported for the rest of the game. Three brackets, three permanent leaks — and the
> band's head-count has moved by people the feed will never mention. Pooled, any later death from
> any bracket pays the remainder off, and the *most* the feed can ever be behind is the one
> sub-person remainder every carry has by construction.

The secondary win is latency: a loss spread thin across brackets (0.4 + 0.4 + 0.3 = 1.1 people) is
announced when the **band** loses a person rather than when one bracket alone does.

**What the pooling costs is attribution, and only attribution.** The `count` stays exact — `accrue`
still subtracts precisely what it reported — but a single crossing may span brackets, so
`bracket=` / `cause=` name the **dominant contributor since the last crossing** rather than
asserting every one of those people was an elder. The per-bracket `*_death_contribution` fields
exist purely for that labelling and are reset at each crossing, so an event describes the deaths it
is announcing and not every death since the band was founded. `population::death_event_tests` pins
all four properties.

### Every term that removes a person must be in `DemographicFlows`

`elder_mortality` (elders × `elder_mortality_rate`) was computed, applied to the elder bracket, and
**routed nowhere** — so the one death a fed band in fair weather actually experiences was invisible.
A 30-person band lost ~0.3 people/turn to old age with the feed completely silent; the reported
symptom was a population going 30 → 29 by turn 5 with no `died` row at any detail level. It now
rides in `flows.elder_deaths` alongside that bracket's starvation/cold term — one number, because
they are one thing to the player — with `DeathCause::Age` to name it.

**`cause=age` is its own value and not a fold-in**: a peaceful old-age death reported as `hunger`
tells the player something false about their larder every few turns, and a wrong cause is worse than
a coarse one. The token is `age`; the *label* reads "died of old age" (`DeathCause::label_phrase`),
because the token is a wire contract and the label is prose.

> **The guard that catches this class of bug is a LEDGER, not a case.**
> `demographic_events::the_reported_flows_account_for_every_person_a_band_gains_or_loses` closes over
> births, deaths, migration **and** the carries at once: a band's head-count moves by exactly
> `(born reported + births carried) − (died reported + deaths carried) + migration`, because the
> carry holds precisely the sub-person remainder the events have not claimed. A term nobody routed
> shows up as residue. It failed by **3.78 people over 12 turns** before the fix — a per-case
> assertion could not have found it, because a per-case assertion only checks the terms someone
> thought of.

### A bracket TRANSITION is an event, and is outside the ledger

`maturations` (children→working) and `agings` (working→elders) are carried and reported exactly like
births and deaths — `came_of_age` and `aged`, one carry each on `DemographicFlowAccumulator`, same
crossing arithmetic — but they are a different kind of fact. **They move a person between brackets;
the band's head-count does not change.** `aging` was the second silent transition: computed in
`advance_demographics`, applied to the working bracket, and announced nowhere, so a band's workforce
drained into elderhood with the feed saying only that people were being born and dying. It reports
now, and it is deliberately **not** a notable — losing a pair of hands is worth a line, not an
interrupt.

> **They must NOT join the ledger's identity.**
> `the_reported_flows_account_for_every_person_a_band_gains_or_loses` closes over *head-count*:
> `births − deaths + migration`, carries included. A transition contributes zero to that total, so
> counting either side of it would create residue against a number that never moved — the guard
> would fail on a correct sim. Their honesty is pinned by their own carry guards
> (`population::aging_event_tests`, `demographic_events::a_band_reports_workers_joining_the_elders`),
> which assert the crossing reports whole people and the remainder survives. The rule *"every term
> that removes a person must be in `DemographicFlows`"* is about people leaving the **band**; a
> transition is in `DemographicFlows` for the different reason that the feed must speak it.

**Combat casualties are the deliberate exception.** `PopulationCohort::apply_combat_casualties`
(hunt danger, predator raids) takes people out of the working bracket without passing through
`DemographicFlows`; those deaths narrate as `HuntDanger` / `BattleRound` rows carrying their own
`killed=` detail, so the player is told — just not as a `died` row. That means the ledger identity
**does not hold across a raid turn** (measured: the residue is exactly the casualties). The ledger
guard asserts no casualty event fired on its pinned seed, so a seed change that starts raiding fails
with that sentence rather than mutely breaking the arithmetic.

**Detail tokens are space-delimited `key=value`**, the form the client's feed already parses:

| Kind | Detail |
|---|---|
| `born` | `band= count=` |
| `came_of_age` | `band= count=` |
| `aged` | `band= count=` |
| `died` | `band= count= bracket={child\|working\|elder} cause={hunger\|cold\|age}` |
| `migrated` | `band= count= direction={out\|in}` |
| `hunt_report` | `engaged= fled= killed= carried_biomass= wasted_biomass= hunters_killed= hunters_wounded= bound={engagement\|floor\|carry\|fight} species=` |
| a shed crew | `status={trimmed\|lapsed} reason=too_few_workers kind={forage\|hunt\|extract\|scout\|warrior\|builders\|roadwork} [x= y=\|herd=] workers= lost= band=` |
| a lapsed source row | `status=lapsed reason=herd_gone …source terms… band=` — `out_of_range` is retired: a far deposit posts a work party like every other source (`work-party.md`), and `out_of_leash` went with the hunt leash |
| a narrowed take | `status=pruned reason=not_here role= band= dropped=` |

## The `band=` token is what makes a loss line clickable

The event dock renders a **"Work tab"** link on a `status=trimmed` / `lapsed` / `pruned` row — a jump
to the band whose crew the sim cut without being asked — and it renders it **only where the detail
carries a `band=` token**. `CommandEventState` on the wire is `{tick, kind, faction, label, detail,
seq, band}`, but its `band` field is set only where a writer chose `CommandEventEntry::with_band`
(today the `starting_loadout` refusal); every other row carries `0`, "not about one band", so for
these lines the detail token is the whole channel. The dock will not recover a band by reading the
label's prose, because a link that jumped to whatever band the panel happened to be showing is worse
than no link.

- **`systems::labor::band_detail_token` is the one writer for the labor system's lines** —
  `announce_shed_crew` plus the `herd_gone` lapse — and the
  `assign_labor` command writes its own on the `status=pruned` line. `advance_labor_allocation` takes
  `Option<&BandId>` for it, on the same rule the demographic feed follows: a band with no durable id
  publishes its rows unchanged and simply renders linkless.
- **⛔ THE DURABLE `BandId`, NEVER THE `Entity`.** Both are `u64` and neither fails to compile; the
  client resolves the id through a roster join keyed on `band_id`, so entity bits name a band that
  does not exist. `xtask/src/command_guard.rs` exists because that confusion once silently broke every
  band-addressed order. `labor_allocation::every_labor_loss_line_names_the_band_by_its_durable_id`
  asserts on the emitted detail and against the entity's bits — a test that only checked the token was
  *present* would pass on the wrong number.
- **The band-wide roles name no source at all** (`kind=scout` / `warrior` / `builders`), which is the
  second reason the band is stated rather than inferred: on those lines there is nothing to infer it
  from.
- **On the `pruned` line it sits before `dropped=`.** That value is a comma-joined list of display
  names, so it can only be the trailing remainder; an appended token would be swallowed by it.

## A command's own echo names the band the same way

Every command echo that is about one band (`assign_labor`, `move_band`, the expedition sends, the
craft queue and its edits, `bench_crew`, `cancel_order`, a split) is pushed through
`bin/server.rs`'s `push_band_event`: the label names `Band {id}` (`systems::band_label`, the shared
spelling) and **never the unit's kind** (`BandScout`, which every band of a people shares), the entry
carries the durable `BandId` (`CommandEventEntry::with_band`) and the detail a `band=<id>` token unless
the writer already stated one. `select_starting_band` hands the handler a `SelectedBand { entity, id,
label }` whose label is that spelling, so a handler cannot reach for the kind. The client's
`BAND_ID_TOKEN_LABELS` join re-labels the row from the `band=` token like every other band line.
A refusal's prose detail names the band the same way but cannot be re-labelled (it is a sentence, not
a label). Pinned by `server::tests::a_craft_line_names_the_band_by_its_durable_id_and_not_its_unit_kind`.

## The hunt report: facts, and the sim's guess at importance is deliberately absent

`CommandEventKind::HuntReport` (`docs/plan_hunt_through_combat.md` §6.6) fires from every real hunt —
the resident band's Hunt arm, the raid's `Hunting` arm, and the scout's opportunistic replenish —
through the one `systems::expeditions::hunt_report_event`, so a consumer reads **one shape** whichever
way the hunt was run. Gated on `engaged > 0`, which is a **fact** gate (did a hunt happen) and not an
importance one.

- **The label composes nothing but the species** (*"The Red Deer hunt"*) and every number rides the
  detail. #272 owns importance and phrasing; emitting presentation-ready text here would bake this
  arc's guesses about an importance ladder into the sim, and #272 would then have to unpick prose to
  recover the numbers it needs.
- **`species` is the LAST token, and it has to be.** A display name contains spaces, so in a
  space-delimited `key=value` grammar it can only be the trailing remainder — which is where the
  `hunt_danger` line beside it already puts the same value. Read it as *everything after `species=`*.
- **`carried_biomass` / `wasted_biomass` are BIOMASS, and the token says so.** Provisions is a
  conversion that differs by path (a raid applies no output multiplier, a band applies its own), and
  the food a band banked is already on its assignment row; the biomass is the unambiguous physical
  fact the event owes.
- **`bound` is why this event exists at all.** `fauna::hunt_take_bound` names which of the take's five
  limits ran out first — reach, the floor, the party's own **throughput**, carry, or the fight — read
  off the same terms `quantise_animal_take` was handed, through the same `whole_animals` helper, with
  the tie precedence `Floor/Throughput → Carry → Fight/Engagement` stated on the function.
  `bound=throughput` is a **detached party only** (a resident band banks nothing between the herd and
  the crew) and it is the reading that used to arrive as `bound=floor` — see `fauna.md`. `plan_hunt_through_combat.md` §11's first
  open question is that an `engage_rate` authored too low silently becomes a **second floor**;
  `bound=engagement` is what makes that legible instead of mysterious.

> **`HuntDanger` did NOT widen to cover wounded-only turns, and the report is why.** That line stays
> told only on a **whole life** (`fauna::lives_to_report`, `FEWEST_LIVES_TO_REPORT` 1; the deaths
> themselves are applied above `NO_DEATHS_TO_REPORT`) because the hunt's baseline injury risk (§4.6)
> makes *every* engagement produce some `wounded`, so `casualties.any()` would push a "cost 0 lives"
> line for every band every turn — the exact non-report the gate was narrowed to prevent. The wounded
> were nonetheless invisible, which was the real defect; they now ride `hunters_wounded` on **every**
> hunt report. Pinned together by
> `hunt_forecast_range::a_harmless_hunt_publishes_its_wounded_without_a_danger_line`: on a
> `ferocity 0` quarry the feed carries no `hunt_danger` row and a `hunt_report` row whose
> `hunters_wounded` is strictly positive.

**The label names `Band {id}`**, and every event also carries the id as a `band=` token — which is
what lets the client re-label the row with the band's real name. The **name** rides
`PopulationCohortState.name` on the cohort row, not on the event: an event is a fact about a moment
and the roster is where a band's identity is published, so a name copied onto every line would be one
more place for the two to disagree. See `.claude/rules/core_sim/band-names.md`.

`Option<&BandId>` / `Option<&mut DemographicFlowAccumulator>` on the query: worldgen gives every
real band both, and `demographic_events::every_resident_band_carries_a_flow_accumulator` fails if a
spawn seam forgets — a band that silently never narrates is the failure mode that would otherwise
ship unnoticed.

## One EVENT, two ROWS — the kinds pushed twice

The feed is per-faction on the wire — `snapshot::campaign::command_events_to_state` keeps only
`entry.faction == viewer` — so an event that happens to TWO peoples is pushed twice, once under each,
or it reaches exactly one of the players it happened to. Three things are told that way, and which
side a row describes rides its detail:

- **`BandChangedHands`** — a remnant went over with its leavers. Both rows carry the same
  `band=/from=/to=` and `side=lost|gained`, so the two halves can be matched up. The mechanism and the
  rung are `.claude/rules/core_sim/ecs-systems.md` → "THE HANDOVER IS TOLD TO BOTH PEOPLES".
- **`BandBrokeAway`** — a cut-off, aggrieved group of bands became a people of its own
  (`independence.md`). `BandChangedHands`' shape: one row per band per side, `band=/from=/to=` and
  `side=lost|gained` on both. Its sibling **`LostTouch`** is filed under the band's own people only
  (detail `band=`), edge-gated on the turn the band's last live tie to its people's heart parks.
- **`Migrated` across peoples** — one line per band, each filed under the band's own people: the
  source's *"N left Band X to join Faction F"* carries `direction=out to=<faction>`, and the
  destination's *"N from Faction F joined Band Y"* carries `direction=in from=<faction>`
  (`population::push_migration_events`). A move among one people's own bands has neither token.
- **`PartyDefected`** — **deliberately NOT symmetric.** The losing people is told one generic line,
  *"Your scouting party has left your control."* (the mission's noun — scouting / hunting / raiding /
  trading), whose detail is `side=lost expedition=<entity bits>` and nothing else: no reason, no
  place, no band, no destination — out of communication range they have no way to know why their
  people did not come back. The receiving people's line, *"A party of N from Faction F joined Band
  Y"*, names the other faction in `migrated`'s `direction=in` register (`faction_label`) so a client
  can substitute its real name, and carries `band=/count=/from=<faction>/side=gained`. Pinned by
  `defection::a_party_accrues_pull_and_goes_whole_once_it_reaches_the_threshold`, which asserts the
  losing line carries none of `band= to= from= x= y=`.

## A rung's decay is two edges — a slip (Info) and a loss (Alert)

Every branch whose rungs decay announces through one seam: `intensification::rung_decay_edges`
names what a falling position crossed, and `intensification::announce_rung_decay` writes the lines.

| Edge | When | Label | Detail | Dock importance |
|---|---|---|---|---|
| **slip** | the position leaves a rung's TOP (`was >= top && now < top`) | `Field at (44, 24) is slipping — 94%` | `status=slipping rung=<wire key> x= y= progress=<whole %> band=<BandId>` | the lowest rung (`routine`) |
| **loss** | the position falls to the rung's BASE — the top of the rung beneath | `Field at (44, 24) lost — back to a tended patch` | `status=feral reason=untended rung=<wire key> x= y= band=<BandId>` | Alert |

- **Both are EDGES**, so a position staying below re-announces nothing, and a rung that climbs
  back to its top and slips again is announced again. A loss subsumes a slip crossed in the same
  decay.
- **A loss is only of something HAD.** Each source carries `peak_rung` (`ForagePatch`, `Road`,
  `DepositSource`; checkpointed with its registry): the highest rung achieved since the position
  last stood at its base — raised in the position mutator the turn a rung completes
  (`intensification::raise_peak`), lowered beneath every loss announced
  (`intensification::settle_achieved_losses`). A part-built meter rotting to empty was never had,
  so it gets no loss line (the row already reads *not queued, losing ground*), and it never stood at
  its top, so no slip line either. Pinned by
  `forage_field::a_part_built_field_rotting_to_empty_is_not_announced_lost`.
- **Spans are read BEFORE the decay** — a plant patch's Field price lapses with its meter.
- **Every value is one word**; the prose (the rung's `label` / `label_fallback`) lives in the label.
- **`band=` links the line to the Work row** — for each people told, its band with a row on the
  site carrying the largest crew, ties to the lowest `BandId` (`intensification::site_band_for`); a
  road's keeping band. Absent where no band of that people has a row on the site. Pinned by
  `server::tests::a_slip_line_names_the_band_with_the_largest_crew_on_the_site`. The plant pass reads
  the bands' rows, so it runs **before** `balance_supply_networks`, which writes them.
- **Who hears it, per branch:** a plant patch's `owner`, on `Cultivate`/`Sow`; a road's keeper
  people (read before the bleed, since a road falling into the free floor releases its keeper), on
  `Road`; a working's — which has no owner — every people with a band holding an `extract` row on
  it, on `Extraction`. **The animal web has no decay** (no animal rung declares a `meter_decay`;
  neglect sheds animals instead), so it has no slip line. Road **disuse** on the free floor is
  nobody's to hear and stays silent.
- The three Logistics passes append in a declared order — plant, herd, road, working
  (`advance_roads.after(advance_husbandry)`, `advance_deposits.after(advance_roads)`).

Pinned by `forage_cultivation::{a_tended_patch_slipping_is_one_info_line_and_losing_it_one_alert,
a_tended_patch_that_recovers_and_slips_again_is_announced_twice}`,
`forage_field::losing_a_field_pushes_one_slip_and_one_loss_on_the_sow_channel` and
`routes::tests::a_kept_road_slipping_is_one_info_line_and_losing_its_rung_one_alert`.

## What is NOT here

There is **no `System` event kind**. System/console lines are synthesized client-side; the sim
publishes only things that happened in the world.
