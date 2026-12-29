---
paths:
  - "core_sim/src/warn_off.rs"
  - "core_sim/src/warn_dealings.rs"
  - "core_sim/src/hostility.rs"
  - "core_sim/src/source_holders.rs"
  - "core_sim/src/warn_soldiers.rs"
  - "core_sim/src/snapshot/warn_off.rs"
  - "core_sim/tests/warn_off_state.rs"
  - "core_sim/tests/warn_off_dealings.rs"
  - "core_sim/tests/warn_off_wire.rs"
  - "core_sim/tests/warn_off_soldiers.rs"
  - "core_sim/tests/warn_off_on_the_way.rs"
  - "core_sim/tests/warn_off_playtest_scenario.rs"
  - "core_sim/tests/ai_warn_off_scenario.rs"
  - "sim_schema/src/state/warn_off.rs"
  - "sim_schema/src/codec/warn_off.rs"
---

# Warn off a source — demands, pay-to-stay, promises, hostility (#844)

Design: `docs/plan_warn_off.md` (the shape, the answers, the AI's part). This file states what the
code does. The dealings these ride on are `diplomacy.md`'s.

## The three books and the one question

`warn_off.rs` holds three `BTreeMap`-backed `SimState` resources (no `Entity`, no config):

| Book | Key | Meaning |
|---|---|---|
| `RefusedDemands` | `(demander, refuser, source)` -> turn | a demand refused or ignored |
| `LeavePromises` | `(promiser, to, source)` -> turn | a people has agreed to leave a source alone |
| `StayContracts` | id -> `StayContract { payer, demander, source, goods, turns, state }` | `AwaitingPayment { party }` or `Running { ends_turn }` |

A `SourceRef` is a tile or a herd id. **`works_source(world, faction, source)` is the one question**:
a staffed row (workers above zero) of a resident band of the people, or ownership (`ForagePatch::owner`,
`Herd::owner`, a tile improvement's faction, the last ignored while the people has promised the tile).

## Who may warn off, and where

`tribe::has_tribe(world, faction)` (the registries hold a tribe OR a city of that people; the city is
asked for itself because a lone chiefed band founds one with `tribe: None`) is the one predicate, and
"a tribe" below means either. A people with no tribe cannot talk about a place; it can still answer.

| Verb | Needs | Refusal |
|---|---|---|
| `demand_leave` (road or envoy, when SENT) | a tribe, then `works_source(demander, source)`, both before the sight check | "only a tribe can tell another people to leave" / `NOT_WORKED_BY_YOU` ("your people don't work there") |
| `stay_offer` unasked | a tribe, and works the source | "only a tribe can offer to pay to stay" / `NOT_WORKED_BY_YOU` |
| `unit_march` / `war_party` on a source | a reason (below) | `NO_REASON`, or `NOT_WORKED_BY_YOU` for a tribeless sender that does not work the place |
| `propose_treaty`, treaty `send_envoy` | a tribe on BOTH sides (`dealings::check_tribes_for_treaty`) | "only a tribe can make a treaty" / "their people have no tribe to make a treaty with" |

**A second message waits for the first.** `gate_demand` and `gate_stay_offer` (the SEND gates only;
arrival never runs this) refuse "your message about that is already on its way" while
an envoy of the sender, not yet delivered (phase `Outbound`), carries a demand or a stay offer about the
same source to the same people, or walks home (`Returning`) with an answer the sender has not heard
(`outcome: Some`) and refuses "your envoy about that is not home yet"; a demand and a stay offer block each
other. An envoy waiting in their camp, or recalled (returning with no outcome), does not count.
`warn_dealings::message_on_its_way` and `envoys_on_the_way` are the one reading, behind the refusal and the
wire's `onTheWay`; the outcome itself is never published.

**An envoy's arrival asks again whether the demand still stands** (`post_arrived_envoys`): the receiver works
the source, and the demander has not agreed meanwhile to leave them alone there (`agreed_to_leave_alone`: a
stay contract covering it, or a leave promise it gave them; `check_demand` asks the same at send). Failing
either, nothing is said, no refusal is recorded, and the envoy goes home.

An envoy already walking otherwise still delivers. Answering a demand, a stay offer, a treaty or peace is open to
every people. Treaties in force survive a people losing its last tribe. Peace, gifts, offers and
trade are unchanged. `scatter_reason` has a fourth reason, `SameGround`, asked last: the sender has no
tribe and works the source (refused, hostile and contract keep precedence; a tribe with none of the
three is still refused). Arrival asks again, so a sender that formed a tribe on the way goes home. The
scatter opens hostility as any other does.

**Feed lines name a herd by its species** ("the Wild Aurochs herd"; "a herd" once it is gone), never its
id: `warn_off::HerdNames` is the one helper (`SourceRef::describe`, `EnvoyErrand::describe`, the stay
phrase and every demand, stay and soldiers line take it). A tile reads "tile (x, y)".

**Detail tokens of a dealing's feed lines** (labels, order, kinds and who is told are unchanged).
A SENDER-side line (the ones carrying `destination=`, kinds `dealing` and `treaty`: resolved, envoy
home, "nothing said") ends `with=<receiver faction id>`, the people that answered, before any
`reason=`; `posted` lines are left as they were. A demand or stay-offer line, either side (`posted`,
`offered`, resolved, envoy home, "nothing said", stay `paid` / `payment_failed`), carries
`source=<token>`, `warn_soldiers::source_token`'s spelling (`tile:x,y` / `herd:<id>`, the raw id even
though the label names the species), written by `WarnTerms::source_detail` (empty for peace). A
promise line (`left`, `promise_broken`, `payment_failed`, `payment_lost`) reads `status= with=<the
other people> source=<token> by=<the people that left, broke the promise or failed to pay>`; both
peoples' copies carry the same `by`. A war party in any of these lines (and in `army_got_away`,
`source_scattered`, `source_hold_ended`) is named by `warn_soldiers::unit_label`, which resolves the
unit with the live band names the snapshot uses (`<band name> war party`); a band that is gone reads
by its number.

## Hostility

`hostility.rs`: `Hostilities` is keyed by the unordered pair; a `Hostility` holds `since_turn`,
`last_attack_turn`, `started_by` (the attacker) and an optional `WarLeader` (its `LeaderId`, and the name as it
was). `leader_of_unit` picks it: the leader posted to the attacking unit, else to the nearest unit above it,
else a war party's band leader or the tribe's leader. `open_hostility(world, attacker, victim, war_leader, cause)` is the one entry point: a camp
attack, a field battle, a scatter and an overrun headquarters (as a field attack, no goodwill cost) all
call it. Newly hostile: any treaty ends with the attacker as
breaker, pending dealings between the two are withdrawn, promises and contracts between them drop.
Already hostile: only `last_attack_turn` moves. A camp attack costs the victim's goodwill toward the
attacker `goodwill.attack`. While hostile, offers, trades, treaty proposals, demands and stay offers
between the two are refused; gifts and peace are not (`refusal_while_hostile`).

**Cooling and the leader question (#956).** `advance_warn_off` (an exclusive system, once a turn) ends a
hostility whose war leader is gone (`war_leader_is_gone`) after `hostility.cool_turns` without an attack.
Gone means dead: the `LeaderId` is no longer in the `LeaderRegistry`. A leader moved to another post or back
to the pool still stands. A hostility with no war leader cools.

**The openers run before `advance_command_aftermath`** (`lib.rs`), so a leader who dies in the attack they led is
still in the registry when the war is recorded.

## The dealings

`warn_dealings.rs`: a demand, a pay-to-stay offer and an offer of peace are `Dealing`s carrying a
`WarnProposal { terms, carrier }`. They travel as a treaty proposal does: over a standing link the turn
they are made, else with an envoy that waits in the receiver's camp. Silence refuses at `expires_turn`.

- **A demand** is answered by leaving (`apply_leave`), by a pay-to-stay counter, or by a refusal
  (`RefusedDemands::record`). Leaving drops the leaver's rows on the source, clears the chief's roster
  entries (`order_rows`, `handed_rows`), drops stale builds, turns Deny expeditions home, releases
  ownership, removes the people's tribe works on the tile, records the promise and costs the demander
  `goodwill.complied_demand`, then restaffs.
- **A stay offer** accepted sends the payer's party with the goods; the contract runs from the turn they
  arrive (`register_stay_payment`). A party lost, recalled or never arriving voids the contract and the
  payer's word drops as an unpaid trade does (`fail_stay_payment`, `void_lost_payments`). Refusing an
  offer that answers a demand leaves that demand refused.
- **Peace** accepted calls `make_peace`.

## How a promise breaks

`break_promise_if_any(world, faction, source)` is what a player's own order calls. A promise breaks only
after the order succeeds: a refused order keeps it. The orders: `assign_labor` that opens or staffs a
row on the source (a hunt by need too: its row stands with no hands and musters by itself), a build or deposit verb on it (`command_seam::break_promise_of_build`),
`approve_proposal` (a chief offer on it), and `tribe_work` for a tile work (also via `tribe_proposal approve`; a
road over the tile is no work on the source and keeps the promise). The break costs the breaker's word.

## The one seam that keeps automatic paths off

`source_holders.rs`: `SourceHolders` loads `LeavePromises`; `OtherBands::promised(key)` is true when the
people promised to leave that source, and `blocks_candidate` / `outranks_my_listed_row` answer true
first. So the chief's food listing, the dig sites and a listed row on a promised source retire all go
through it. The chief's and the tribe's build proposals filter promised tiles in `candidates()`.
Rows that exist only because a player created them are never retired by it, and the staffing preview is
not blocked. A band that flips people keeps the promise with the people that made it.

## The wire

Append-only, viewer-scoped (`factions.md`): `WarnOffSection` on the snapshot and delta
(`sim_schema/schemas/snapshot.fbs`). The section is one `Whole` in capture: any list moving restates
every list; an unchanged section is absent on a delta (lists absent versus present-but-empty is how the
decoder tells them apart).

| List | Who sees it |
|---|---|
| `hostilities` | the two peoples of the pair |
| `refusedDemands` | the demander and the refuser |
| `leavePromises` | the promiser and the people promised to |
| `stayContracts` | the payer and the demander |
| `foreignWorkings` | any viewer, for each source it has in sight now (the tile, or the tile a herd stands on; fog off counts as in sight) that ANOTHER people works: source, tile, people, and the band id only when that band's own row is already published to the viewer, else `0`; `oursToo` is whether the VIEWER's people works or owns that source (`works_source`: its staffed row, an owned patch or herd, a tile improvement not promised away). Never hands, rungs, progress or yields |
| `heldSources` | the holder and the people held against: `{ holder, against, source, unit, sinceTurn }` per unit holding a source |
| `onTheWay` | the SENDING people only: `{ from, to, kind (demand / stay_offer), source, party, returning }` per envoy still walking with a demand or a stay offer, `party` the envoy party's band id, `returning` true once it walks home with an answer not yet reported (the answer is not on the wire), in party order; the receiver learns nothing before arrival; peace and treaties are not in it |
| `stayDefaultTurns` | everyone: `diplomacy.stay.default_turns`, echoed so a client never restates it |

`DealingState` gained `source` (kind 0 none, 1 tile, 2 herd), `stayTurns`, `payerFaction`,
`demanderFaction`, `payGoods` and `answersDemand`; its `kind` reads `demand`, `stay_offer` or `peace`.
`snapshot/warn_off.rs` builds the section; foreign workings are one pass over the bands' rows and the
owners, never `works_source` per tile.

## Soldiers sent at a source (`warn_soldiers.rs`)

A unit is sent with `unit_march <f> <unit> <band> tile <x> <y> | herd <id> [food=] [muster=]` or
`war_party <f> <band> <count> <band> tile <x> <y> | herd <id> [food=]` (exactly one target;
`MarchTarget::Source { faction, source }`, `faction` the people whose crew is scattered). Both verbs
share one gate, `warn_soldiers::scatter_reason`, and it is re-checked on arrival.

- **The reason.** A refused demand on the source, a standing hostility, or a pay-to-stay contract with
  the sender (either state). None: refused "ask them to leave first" (`NO_REASON`). A refused demand on a
  tile needs no sighting of the source; every other reason needs the source in sight now and worked by that
  people (`NOBODY_THERE` wording). A herd is always in sight when ordered. Refused: a source on the hex of
  any camp of that people ("march on the camp"), the sender's own people, an unknown herd, off the map.
  A refused demand is dropped by `advance_warn_off` the turn its refuser no longer works the source, so a
  march on a demand alone goes home on arrival if the crews left.
- **Food.** The default is the march's own default plus `war.source_hold_turns`, bounded by the carry;
  `food=` overrides. A holding unit turns home the turn food no longer covers the walk home plus one turn
  (no desertion); the feed line says it left for want of food.
- **Arrival.** The unit halts ON the tile (no gates), or beside a tile nobody can stand on (`travel.md`, `Goal::Reach`). `advance_war` runs `arrive_at_sources` AFTER the steps
  and `stop_at_contact`, beside `announce_at_gates`: every living `Marching` unit whose target is a source and
  whose party is at the source's tile that turn (a herd's tile where it is now) goes through
  `arrive_at_source`, the turn it gets there. A unit in contact with an enemy army that turn does not scatter
  that turn. The reason must still stand, and no camp of that people may stand on a TILE source by then
  (a herd's is waited for beside it); else the unit goes home, scattering and holding nothing, with no feed line.
  Arrival asks only those two; `gate_source_order` runs when the order is given. Then every staffed row,
  party and declared build of that people on the source ends (`warn_dealings::end_rows_on_source`, the body
  `apply_leave` shares, crews walk home, hands kept, nobody hurt, load lying at the source lost, packs on the road kept), no promise is recorded and ownership stays. **`advance_war` runs
  before `advance_labor_allocation`, so the scatter turn's take is lost.** A stay contract with the sender
  breaks the sender's word (`word.broken_treaty`) before hostility ends it. `open_hostility(.., Scatter)` with
  the unit's war leader opens once per scatter; nobody there means no attack, hostility or goodwill and the
  unit still holds. Feed lines to both peoples: `source_scattered` with `status=scattered|empty unit= source=
  faction= against= [bands=] [reason=] [count=]`; `source_hold_ended` with `status=left|...`.
- **A hold that ends is told** (`tell_hold_ended`, both peoples, `source_hold_ended` with `status=left
  reason=`): `food`, `gone` (the source), `peace`, `recalled` (`unit_recall`, or `recall_expedition` on its party) and
  `ordered` (anything through `retarget`: `unit_attack`, or `unit_march` at another source). It is told before the
  phase changes (`tell_hold_ended_by_order`). Sending the unit at the SAME source is no end, a unit only marching tells
  nothing, and a hold lost in a battle is the battle's to tell.
- **Holding** is `MarchPhase::HoldingSource { since_turn }` (wire status `holding`; not `is_holding()`).
  It eats, can be recalled or retargeted, follows a herd (it walks after it and stays `HoldingSource` with the
  same `since_turn` when it ends the turn on the herd's tile: no second scatter, no feed line, still held; it
  drops to `Marching` only when it cannot catch up or contact halts it; herd dead: home),
  and is eligible for field contact with `returning: false`. A winner resumes marching on the source and
  holds again; a beaten unit goes home. `hostility::field_attacker` scores a side marching on or holding the
  other's source as the attacker. `make_peace` sends home every unit of either people marching on or
  holding a source of the other (`send_home_between`).
- **A herd at their camp is waited for.** A herd that wanders onto a camp of the hunters' people cannot be
  scattered there (`target_position` is `None`), but it is no reason to give up: `sheltered_herd_tile` keeps the
  unit coming, it stops `SHELTERED_HERD_HALT` (1) hex short, and it scatters once the herd is off the camp. A
  holder keeps its hold and its `since_turn` through it. Either goes home when `food_covers_the_walk_home` fails.
- **While held** (`held_against(world, faction, source) -> Option<holder>`) the people cannot put anyone
  back: every player order that calls `break_promise_if_any` is refused first (`held_refusal`: "soldiers of
  Faction N hold <place>; you cannot work it until they leave."), breaking no promise. Automatic paths stay
  off through the same `source_holders` seam as promises (`SourceHolders::with_held`,
  `warn_off::promised_or_held`); chief and tribe proposal candidates filter it; `advance_warn_off` quietly
  ends rows on a source a people promised to leave or that is held against it (`end_rows_on_barred_sources`;
  the promise is not broken, no word cost).
- **Raze and take** (`unit_source <f> <unit> raze | take [band=<id>]`, `UnitOrderAction::Source`): refused
  unless the unit is the sender's and holding; the unit keeps holding. They act on what the scattered people
  owns on the source. Raze (`wreck`) puts a patch or deposit working back to wild ground, removes the tile
  improvement, looses a penned or tamed herd unowned (the bodies `army/victory.rs` razes with); refused
  "nothing is built there" when nothing. A raised deposit counts as built only while no resident band of
  another people than the scattered one works it (`deposits_worked_by_others`; the capture's `canRaze` reads
  the same). Take (`take_source`) makes everything built the sender's people's at
  the rung and progress it stands, then the named band (default `pick_take_band`: a band of theirs already
  working it, lowest id, else the one whose camp is nearest, ties to the lowest `BandId`) opens an
  ordinary player row and is restaffed. **"Already works it" is one predicate**
  (`warn_soldiers::works_what_a_take_opens`, asked by the verb and by the wire's `takeBand` alike): the
  band holds a STAFFED row (workers above zero) doing the work the take would open, the first order of
  `row_orders_in`: the same kind and, for a dig, the same material, for a tile row, the same branch. An empty
  row, or a row of another kind on the tile, does not count and the take opens the player row; a hunt row on
  the taken herd counts staffed or not (a hunt by need stands with no hands and musters by itself). When the
  band's chief keeps the row the take opens (it is listed under his order, `order_rows`), the take hands over
  that ONE row as `band_order <kind> release <x> <y> | <herd>` does and asks again; the order stays his. The row is what the scattered crew was doing (`UnitMarch.crew`, the
  ended row with the most hands, kept across a field fight's resume, cleared on retarget, saved); with
  nothing remembered, what is built (improvement, owned patch, raised deposit), then a wild patch, then a
  deposit. A never-renewing dig is retried at `NEVER_RENEWING_DIG_CREW`. When the take transfers but opens
  no row, the reply names why. Allowed with nothing built; `band=` must be a resident band of the sender's. No extra goodwill.
  Feed: `source_razed`, `source_taken`.
- **Wire.** `UnitState` appends `targetSource` (`WarnSourceState`), `targetSourceFaction` +
  `hasTargetSourceFaction`, `canRaze` (something of the scattered people's is built there), `canTake`
  (the unit holds) and `takeBand` (the band `take` defaults to, `pick_take_band` over the one predicate above; 0 = none). Sighted armies publish status `holding` and
  never the target. `WarnOffSection.heldSources` is above.

## Config levers

| File | Key | Opening | Meaning |
|---|---|---|---|
| `src/data/combat_config.json` | `war.source_hold_turns` | **10** | turns of hold the default food of a march on a source covers (finite, `>= 0`; Workbench row `/war/source_hold_turns`) |
| `src/data/diplomacy_config.json` | `stay.default_turns` | **20** | the turns a pay-to-stay offer opens at |
| | `hostility.cool_turns` | **20** | turns without an attack before a leaderless hostility cools |
| | `goodwill.complied_demand` | **0.1** | what leaving on demand costs the demander's goodwill |
| | `goodwill.attack` | **0.4** | what each scatter or camp attack costs the attacker with the attacked |

## Tests

A treaty or a demand is tested on both sides of each gate (`tests/treaties.rs`, `warn_off_dealings.rs`,
`warn_off_soldiers.rs`, `warn_off_wire.rs`; a paper tribe is `tests/common/tribe_stub.rs`).
`tests/warn_off_playtest_scenario.rs` also checks, on load, that every step's precondition holds
(`each_steps_precondition_holds_on_load`). `tests/warn_off_state.rs` (the books, `works_source`, hostility, cooling), `tests/warn_off_dealings.rs`
(the answers, contracts, promise breaking, `apply_leave`), `tests/warn_off_wire.rs` (every table on the
ENCODED frame: scoping, a working out of sight absent, a hidden band's id `0`, the delta dropping an
ended row, the `stay.default_turns` echo). `tests/warn_off_soldiers.rs` (the reason gate, scatter and
its lost take, goodwill once, contract breach, the victim's refusal, food out, peace, retarget, raze, take,
a checkpoint mid-hold, the wire on the encoded frame, the promised-source invariant); the chief's side
is in `tests/one_band_per_source.rs`.

## See also

- `.claude/rules/core_sim/diplomacy.md` — the dealings, goodwill and word these use
- `.claude/rules/core_sim/factions.md` — which sections are viewer-scoped
