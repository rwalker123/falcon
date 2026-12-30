---
paths:
  - "core_sim/src/leadership.rs"
  - "core_sim/src/leaders.rs"
  - "core_sim/src/snapshot/leaders.rs"
  - "core_sim/tests/leaders.rs"
  - "core_sim/src/scenario/bands.rs"
  - "core_sim/src/chief_proposals.rs"
  - "core_sim/src/leadership_config.rs"
  - "core_sim/src/leader_names.rs"
  - "core_sim/src/data/leadership_config.json"
  - "core_sim/src/data/leader_names.json"
  - "core_sim/tests/leadership.rs"
  - "core_sim/src/tribe.rs"
  - "core_sim/src/city.rs"
  - "core_sim/tests/city.rs"
  - "core_sim/tests/tribe.rs"
  - "core_sim/src/tribe_levy.rs"
  - "core_sim/tests/tribe_levy.rs"
  - "core_sim/tests/leadership_consent.rs"
  - "core_sim/tests/leaders_playtest_scenario.rs"
  - "core_sim/scenarios/leaders_playtest.json"
  - "core_sim/src/food_orders.rs"
  - "core_sim/src/leader_help.rs"
  - "core_sim/src/command_config.rs"
  - "core_sim/src/data/command_config.json"
  - "core_sim/src/battle/aftermath.rs"
  - "core_sim/src/leader_work.rs"
  - "core_sim/tests/military_leaders.rs"
---

# Leadership: a chief emerges from work that needs an organiser

A band is given a leader by what it has to organise, not by a button and not by winning. Design:
`docs/plan_labor_at_scale.md` ("How a chief emerges: work that needs an organiser") and
`docs/plan_civilization_steps.md` ("The chief comes first"). This file states what the
code does.

## One pool of people, and the posts they hold

Every leader is a person in one `LeaderRegistry` (`leaders.rs`; checkpoint and save state, keyed by
ids, never `Entity`): `Leader { id: LeaderId, name, faction, specialty, home, experience,
earned_turn, post, stage, middle_turn, old_turn, deeds }`.

| Field | What it holds |
|---|---|
| `id` | minted from the registry, never 0, never reused |
| `specialty` | `LeaderSpecialty`, in `ALL` order: `Civic` ("Civic Leader"), `Military` ("Military Leader"), `Religious` ("Religious Leader"), `Engineer` ("Engineer"), `Education` ("Education Leader") |
| `home` | `LeaderHome` `Band`, `Tribe`, `City` or `Unit`: where the person was earned or raised |
| `experience` | per specialty; "most experienced" is the sum, ties to the lowest id (`most_experienced`) |
| `post` | `LeaderPost::Band`, `Tribe` or `Unit`; `None` = waiting in the pool |
| `stage` | `LeaderStage` `YoungAdult`, `MiddleAged` or `Old` (`young_adult`, `middle_aged`, `old`), which sets the chance of dying ("Life stages and old age") |
| `middle_turn`, `old_turn` | signed: the turns they become each, either may be before the world began. Not on the wire |
| `deeds` | what they have done, in battle points by side ("Military leaders"), which their statistics are read from |

One person holds at most one post and a post has at most one holder. **Every change of holder goes
through `leaders.rs`**, which keeps the registry, `BandLeadership.leader` and `Tribe.leader` in step
(`check_agreement` asserts both directions). The name is `leader_names.json`'s permutation indexed by
the **leader id**, so names are unique across people.

## The band's record

Every resident band carries a `BandLeadership` (`leadership.rs`), spawned default at worldgen and at
a fission splinter: points banked **per source** (`from_builds`, `from_splits`, `from_herd`,
`from_stages`, `from_tribe`; `practice()` is their sum), `stages_paid`, `tribe_paid`,
`leaders_earned` (Civic leaders), `first_leader_turn`, two hand-over fields by kind
(`unposted_experience`, `pending_tribe_practice`), `banks`, `work_help` ("What a leader gives a band,
tribe or city") and `leader: Option<BandLeader>`.

**One bank per kind.** Civic is banked per source; every other kind keeps a `KindBank { practice,
earned }` in `banks`, on the band and on the `Tribe`, priced by its own count. `ever_earned()` is the
Civic count plus every bank's, and is what `leadersEarned` publishes and `assign_leader` refuses on.
`bank_points` banks a kind on a band and gives its post holder the same as experience; Military gives
the holder nothing, its experience going to those who fought.
A `BandLeader` is `{ id, name, kind: Chief | ElderCouncil, since_turn }`: the band's view of who
holds its post. `kind` belongs to the **post**: fixed when the band's first leader emerges and kept
for every later holder. A led band keeps earning.

## What earns points

| Source | Where it is credited | Quantum (`leadership_config.json`) |
|---|---|---|
| A finished **Cultivate, Farm, Tame, Corral, storage pit, granary or monument** build — the rungs flagged `directed_work` (`cultivate`, `sow`, `tame`, `corral`, `food_stores:storage_pit`, `food_stores:granary`, `belief:monument`; not a road, felling, coppicing, quarrying, a pen's ring or a herd's output commitment) | the per-band completion seam in `advance_labor_allocation`, `BuildJob::Climb` only | `practice_per_directed_build` |
| A **commanded band split** — to BOTH the parent and the new band | `split_band_from_parent` (`systems/fission.rs`), the wrapper the player's `split_band` verb runs. The breeding break-off and the independence break-away call `split_band_from_parent_with` directly and credit nothing: nobody ordered them | `practice_per_split`, each band, once |
| **Hexes walked following a herd**, in any roam state, the catch-up walk included | `advance_leadership` reads `mobility::HerdFollowSteps::hexes_of` — the very measure the mobility score's distance input drains, filled by `advance_band_movement`. No recomputation and no ordering hack: `advance_leadership` is ordered after labor and `mobility_tick` has an explicit `.after(advance_leadership)`, so the steps are there when read and still there when drained. A plain move order records no steps | `practice_per_herd_hex` per hex |
| **Becoming a member of a tribe** — at founding or by joining later; once ever, only while the band has no leader. Someone has to speak for the band in the tribe. Leaving and rejoining, or joining another tribe, pays nothing more (`tribe_paid`); a band that holds a leader is paid nothing and is not owed it later | `advance_tribes` (`tribe.rs`), where membership is diffed: the bands of each newly founded tribe and each `joined` list are credited through `BandLeadership::credit_tribe_joined`; `found_scenario_tribe` credits through the same method. A splinter starts unpaid. An AI people's bands are credited the same way | `practice_per_tribe_joined` (0 switches it off) |
| A **settlement stage reached** — the first time a band stands in each stage above the first | `advance_leadership`, off the band's OWN stage (read over the band alone from its people, store rung, stored food and anchor belief: `campaign.md` -> "Settlements: derived clusters") and the stage's index in `settlement_stage_config.json`; it resolves the stage inline THIS turn through the same `settlement::read_bands` / `band_stage` that `advance_settlements` uses (not `SettlementStages`, which is written later in the turn), so a band that starts at 150 people is credited its two stages on the first turn; a band in a tribe has the tribe's leader so the tribe's stage feeds no credit. `stages_paid` is the highest index already paid: a shrink and regrow does not repay, reaching two stages at once pays both, and the first stage is never paid | `practice_per_stage_reached` per stage |

The other kinds:

| Kind | What earns it | Where | Quantum (`leadership_config.json`) |
|---|---|---|---|
| Religious | work a band pays toward keeping a standing monument: an improvement whose HELD rung `belief_config.json` -> `improvement_belief` lists. Unkept, unpaid or half-built pays nothing | the tile keeping seam in `advance_labor_allocation`; the band's tribe's bank when the tile and branch are one of the tribe's works, else the band's | `practice_per_monument_keeping` per unit of work |
| Religious | belief a belief-focus ward's hands add while its gathering place holds a standing monument | `advance_ward_focus`; the city's tribe, or the ward itself for a city on no tribe | `practice_per_rites_belief` per unit of belief |
| Engineer | each item a bench finishes, by the recipe's work; a half-made item pays nothing | `advance_crafting`, the band | `practice_per_craft_work` per unit of work |
| Education | the lesson progress a city's teachers add (the rise after the ledger's clamp, summed over lessons), shared over the teaching wards by their teachers | `advance_ward_focus`; the city's tribe, or the ward itself | `practice_per_lesson_taught` per whole lesson |
| Military | fighting ("Military leaders") | `battle/aftermath.rs` | `command_config.json` |

Points for a tribe are parked on a member band (`pending_tribe_practice`) and moved by
`advance_tribes` the next time it runs. A source set to 0 is off.

**Opening values against the price of a first leader (10).** A kept monument pays 0.5 work a turn,
so about 50 turns. A bench raises its first Engineer in about 30 turns where it has steady orders (a
crafting scenario); in the settled scenarios, whose benches idle once stocked, a band earns 1 to 7
points in 30 turns. Twenty teachers over the lessons an active city practises earn about 0.2 a turn,
so about 50 turns. An ordinary opening's first leader therefore comes from organising.

A kill credits nothing. Which builds count is the rung flag `RungDef::directed_work` (config), so no
seam tests which rung it is.

## Earning a leader

`advance_leadership` runs right after `advance_labor_allocation` in the same turn (and before
`mobility_tick` drains the herd steps), so a build finished this turn can make a leader this turn. It
first reconciles the posts against the bands, then banks the herd and stage points for every band,
then hands the turn's points to the band post's holder as experience by kind, then raises at most one
leader per band per bank, Civic first (`raise_from_bank`, the one body the militia's bank also
raises through). A tribe's banks raise in `advance_tribes`, to the pool.

- **The price** is `leader_threshold`: `practice_threshold * (1 + practice_growth_per_leader *
  leaders_earned)` (10, 20, 30 at the opening values). `BandLeadership::earn` takes it out of the
  bank, each source keeping its share of the remainder, and raises `leaders_earned`. The new person's
  opening experience is the points paid.
- **The first leader** takes the band's post at once. It needs the band's own culture layer: the
  **kind** is the sign of `HierarchicalEgalitarian` (below zero a `Chief`, zero or above an
  `ElderCouncil`). A band with no layer yet banks but waits. A leaderless band seats its first from
  whichever bank pays first.
- **Every later one** joins the pool with a `leader_rose` line, the article from
  `title_with_article`: "<Name>, an Engineer, has risen in Band <id>".
- **Feed for the first**: `CommandEventKind::LeaderEmerged` `.with_band(band)`, detail
  `kind=chief|elder_council name=<name>`, label "Orrin is chief" / "The elders' council forms; Orrin
  speaks for it".
- **Arrival takeover** (#860): the first managing pass over a band with a leader gives it an order for
  every kind in `labor_config.json` -> `band_orders.ordered_kinds` (owner Chief, `starting_target`),
  and `advance_leadership` ends by draining `LaborAllocation::unannounced_takeover` into one
  `Extraction`-kind feed line per band, `.with_band(band)`: "Orrin is chief of Bitterbrook — he takes
  over the band's work: he keeps 20 turns of food, 30 stone and 30 wood on hand." / "Bitterbrook's
  elders take over the band's work: they keep …". Mechanism: `work-party.md` -> "A chief keeps an
  ordered material on hand".

**`leaders_earned == 0` means the band cannot be given a leader** (a command refusal).

### A vacated band post

`leaders::fill_band_post`: the pool leader of the band's people with the most Civic experience (ties
to the most in all, `best_in`), so a Military Leader is taken last, else a new Civic leader raised
from that band with no experience, which counts in neither `leaders_earned` nor the bank. It runs at
once, so a led band is never leaderless.

### Bands that change hands or end

`leaders::reconcile`: a band gone over to another people (defection, conquest, breakaway) takes its
post holder, whose `faction` changes; a band that no longer exists loses its holder from the registry.
Pool leaders stay with their people. It runs at the start of `advance_leadership` and
`advance_tribes`, and before `assign_leader` reads the registry. A split's new band starts with no
leader and nothing earned.

## Life stages and old age

**The stages are set when the person is made**, in `LeaderRegistry::mint`, from the map seed and the
leader id alone (`LeaderClock`, salted draws apart from `death_draw`), so every way of making a
leader gets them and a reload draws the same. `LeaderMaking` (name catalog, seed, clock) is what
`mint` takes.

| Draw | Range |
|---|---|
| age on appearing | uniform over whole turns `leader_age_youngest ..= leader_age_oldest` |
| age middle age begins | `leader_middle_age` x (1 +- `leader_stage_spread`), whole turns |
| age old age begins | `leader_old_age` x (1 +- `leader_stage_spread`), whole turns; after middle age and the day they appear |

The ages only place `middle_turn` and `old_turn`; the person keeps no age. A new leader is young
adult or middle aged, never old.

| Stage | Chance of dying in one turn (`leaders::death_chance`) |
|---|---|
| young adult | `leader_death_young` |
| middle aged | `leader_death_middle` |
| old | `leader_death_old` + `leader_death_old_rise` x turns since `old_turn`, at most 1 |

**The draw** is a number in `[0, 1)`, a pure function of the map seed, the turn and the leader id
(its own salt, the turn and the id mixed apart), so a reload replays it. All chances 0 means nobody
dies of age or suddenly.

**The step** (`leadership::pass_of_years`) runs in `advance_leadership` after the posts are reconciled
against the bands and before the turn's points are handed out, over every people's leaders, in leader
id order:

1. Each leader dies when the turn's draw is under the chance of the stage they hold
   (`LeaderRegistry::dying`). All of the turn's dead leave the registry before any post is filled, so
   nobody is seated on the turn they die.
2. Stages move on (`advance_stages`), and everyone who became old is told of once. A leader therefore
   never dies old before their old age has been told.

| Post of the dead | What follows |
|---|---|
| a band's | `fill_band_post` at once; the death line names the successor, and no `leader_posted` line is written for that band |
| a tribe's, settled | `advance_tribes`, later the same turn, seats an acting leader (`uphold_tribe_post`, the clock restarts, the `leader_posted` line); the city's Mayor follows |
| a tribe's, acting (they hold a band post) | the band rule, then the tribe picks its acting leader again |
| a unit's | the post stays empty and `Unit.lost_leader` is set. Nobody is shaken: `shaken_penalty` keys on `Battle.shaken`, which only a death in battle writes |
| the pool | gone |

**Feed.** `leader_old` ("Orrin, chief of Rushford, has grown old.") and `leader_died`: "Orrin, chief
of Rushford, has died of old age. Tamsin leads now." for an old leader (`cause=age`), "has died
suddenly." for one not yet old (`cause=sudden`). The clause between the commas names the post
(`leaders::Station`): "chief of", "alderman of" (a city's ward), "who speaks for" (a council), "who
leads" the tribe, city or unit, "who has no post"; a death words it in the past. Detail: `leader=
name= post=band|tribe|unit|pool` plus `band=`/`tribe=`/`unit=`; a death carries `cause=` ahead of
`post=` and, for a band, `next= next_name=`. A death in battle carries `cause=battle`.

## The `assign_leader` command

`assign_leader <faction> <leader_id> band=<id>|tribe=<id>|unit=<id>|pool [fill=<leader_id>]`
(`leaders::assign_leader`; proto `AssignLeaderCommand`, envelope field 117;
`CommandPayload::AssignLeader`; seat-gated by `faction`).

- The target post's holder goes to the pool.
- A band post the chosen leader leaves is taken by `fill` if given (it must be in the pool once the
  leader has moved, so the person just displaced is legal), else by `fill_band_post`.
- A tribe whose leader moves to a band goes back to an acting leader.
- Choosing the acting leader for the tribe settles them and vacates their band.
- **Refused**, with a sentence on the feed and nothing changed: a leader, band or tribe of another
  people; a band that has never earned a leader; a leader already in that post; an illegal `fill`.

`assign_leader` logs each post taken once, and a refusal is a `leader_posted` entry too. A success
re-reads the city mayors and the tribe proposals.

## Military leaders

**Earned by fighting** (`battle/aftermath.rs`, the turn's step after `resolve_battles`). Every battle
that ends after at least one round banks points by side: won, lost and held together, or broke (a
`Spared` ending is broke for both sides).

| Who fought | Where it banks |
|---|---|
| a soldier unit, marching or defending from its station | `Unit.military_points`, priced by `Unit.military_leaders` |
| a camp's militia | the camp band's `BandLeadership.banks[Military]` |
| a war party | its home band's bank |

The price is `leader_threshold`, counted per bank. One bank raises at most one leader per turn. A
unit's leader joins the pool with the price paid as Military experience, home the unit; no soldier
leaves the unit. A band with no leader seats its first from the military bank exactly as a Civic one
(`raise_first_band_leader`); a band with no culture layer keeps the points and waits. A guard that
grows hands bank and count to its new 1st Squad. A unit removed or changing people leaves its
earned leaders at home with the guard's tribe, else the band (`reconcile_units`,
`Leader.unit_fallback`). A recon skirmish is not a stored battle and banks nothing.

**Deeds.** Beside the points, what earned them is kept by side (`leaders::Deeds { attacked,
defended, commanded }`): `Unit.deeds` follows `military_points` wherever it goes, and
`BandLeadership.military_deeds` sits beside the band's Military bank (militia defend; a war party's
follows its group's side). A bank that raises a Military leader for `price` gives them `price /
points held` of its deeds and keeps the rest.

**Experience in a post.** A unit's leader gains Military experience equal to the points their
unit banked. A headquarters' leader gains the best of the units under them that fought within reach,
times `level_share` once per level above. A soldier unit's leader
adds the same points to `attacked` or `defended` by the side the unit fought on; a headquarters'
leader adds their gain to `commanded`.

**Unit posts.** Every unit of a guard, containers included; never the root or a war party. Nothing
fills one by itself. `assign_leader` refuses, each in one sentence: not the people's unit; already
leads it; the unit is in a battle; the leader's present unit is in a battle; a walking unit or
headquarters; the leader is out with another unit; the unit is away from its people's camps and the
leader is not on its hex (a pool leader is at home). `fill=` passes the same checks, and a unit left
without it stays without a leader. `pool` takes a unit's leader out of the post under the same checks;
it is refused for a band's or a tribe's leader, whose posts are never empty.

**Death in battle.** A unit that loses people in a turn's rounds loses its leader with probability
killed / standing before x `leader_exposure` (0.4 of a soldier's own risk), and always when every one
of them was killed; drawn from the battle seed and the leader id
(`death_draw`). `LeaderRegistry::die` removes the person, the feed gets `leader_died`, and the unit
is **shaken** until that battle ends: `shaken_penalty` off in place of its own leader's help.
`Unit.lost_leader` (`lostLeader` on the wire) stays set until somebody takes the post.

## What a leader gives

`leader_help::help_of`, summed over a soldier unit and every unit above it below the root:
`(military + other_kind_share x other experience) x help_per_experience x home_bonus (at home)
x level_share ^ levels up x reach`. At home for a unit post: earned in that unit, below it or above it
in its chain, or by the tribe, city or band the guard serves. Reach is 1 for a unit's own leader and
a headquarters' reach above it (`battles.md` -> "Headquarters").

## Leader statistics

`command_config.json` -> `statistics`, a map by id. Each entry is `name`, `description`,
`grows_from` (a weight per deed) and `gives` (per point of value, each of five effects). Every key of
both is required, every number finite and `>= 0`; an empty map is legal. A statistic is worked out
when read and never stored, so retuning or adding one applies to every living leader, and a new one
is a config entry (plus its Workbench row, which `tests/tuning_manifest_drift.rs` demands).

A statistic's **value** is the sum of `grows_from[deed] x deeds[deed]`. What a leader gets is, for
each effect, the sum over statistics of `value x gives[effect]` (`CommandConfig::gifts`):

| Effect | Meaning |
|---|---|
| `attacking` | share added to a unit's attack while its group attacks |
| `defending` | share added to its defence while its group defends |
| `hold` | share its break point is raised by |
| `range_hexes` | whole hexes added to their own headquarters' command range |
| `units` | whole units added to what their own headquarters handles |

`attacking`, `defending` and `hold` travel as help does (`leader_help::carried`: `home_bonus`,
`level_share` per level, reach, summed over every leader above, x the headquarters' factor).
`range_hexes` and `units` act on the leader's own headquarters only.

| Shipped | Grows from | A point gives |
|---|---|---|
| Command | `commanded` x1 | 0.05 hexes of range, 0.05 units |
| Daring | `attacked` x1 | 0.004 `attacking` |
| Steadiness | `defended` x1 | 0.01 `hold` |

## What a leader gives a band, tribe or city

`leader_work.rs`. A leader makes work **of their own kind** go better where they lead:
`experience of that kind x work_help_per_experience x work_home_bonus (at home)`. No share for other
kinds; Military gives none here (the army reads it). A band's figure is its own leader's plus its
settled tribe leader's x `work_level_share`; an acting tribe leader gives the tribe nothing and still
helps their own band. At home for a band or tribe post (`at_home`): the home is the post, a band of
that tribe or city, or the tribe or city the band is in; a unit home counts as its `unit_fallback`.

| Kind | Effect |
|---|---|
| Civic | the leader's own reach x (1 + their own help), never summed with the level above ("A leader's reach") |
| Religious | a held monument's belief each turn x (1 + the best help among the bands that paid its keeping; nobody, none); a ward's rites x (1 + the ward's help) |
| Engineer | bench progress per turn x (1 + the band's help), in the turn and in every forecast (`BandBench::work_rate`) |
| Education | a ward's teachers count as heads x (1 + the ward's help) |

**`BandLeadership::work_help(kind)` is the one question every consumer asks.** The figures are struck
by `refresh_leader_work`, between the last turn stage and the snapshot, after `assign_leader` and at
the end of a scenario load, onto `BandLeadership::work_help`, `BandBench::leader_help` and
`Tribe::civic_help`, all saved. The next turn works the figure the last frame forecast with, so a
forecast cannot disagree with the turn. The monument's keeper help rides
`TileImprovement::keeper_help` from the labor pass to `advance_improvement_belief`.

At home, 10 / 30 / 50 experience of a kind gives 6.25% / 18.75% / 31.25%; through a settled tribe
leader 4.4% / 13.1% / 21.9%.

## Config

| File | Purpose |
|---|---|
| `src/data/leadership_config.json` (env `LEADERSHIP_CONFIG_PATH`; `leadership_config.rs`) | `practice_threshold` (10.0), `practice_growth_per_leader` (1.0, finite `>= 0`), `acting_leader_turns` (5, `>= 1`), `tribe_name_max_chars` (24, `>= 1`), `practice_per_directed_build` (3.0), `practice_per_split` (3.0), `practice_per_herd_hex` (1.0), `practice_per_stage_reached` (5.0), `practice_per_tribe_joined` (5.0); and the tribe levers `tribe_weight_origin` (3.0), `tribe_weight_likeness` (3.0), `tribe_weight_tie` (2.0), `tribe_weight_belief` (1.0), `tribe_weight_acting` (3.0), `tribe_weight_settlement` (2.0), `tribe_weight_monument` (2.0), `tribe_weight_settlement` (2.0), `tribe_points_fade_turns` (100.0), `tribe_score_threshold` (100.0); and the reach levers `reach_chief_people` (150.0), `reach_paramount_bands` (4.0), `over_reach_efficiency` (0.5); and the levy levers `levy_share_low` (0.25), `levy_share_normal` (0.5), `levy_share_high` (1.0), `tribe_acting_full_share` (0.2); and the city levers `city_decay_grace_turns` (20), `city_join_offer_turns` (5), `city_join_auto_turns` (5), `specialization_food_extra_turns` (10), `teaching_share_per_teacher` (0.002), `rites_belief_per_worker` (0.003), `rites_half_saturation` (50.0) ("A city grows out of a tribe"); and the kind levers `practice_per_monument_keeping` (0.4), `practice_per_rites_belief` (2.0), `practice_per_craft_work` (0.05), `practice_per_lesson_taught` (40.0), `work_help_per_experience` (0.005), `work_home_bonus` (1.25), `work_level_share` (0.7), each finite and `>= 0` (0 switches it off); and the life levers `leader_age_youngest` (25), `leader_age_oldest` (50, `>=` the youngest and under the earliest old age), `leader_middle_age` (40), `leader_old_age` (60), `leader_stage_spread` (0.15, in `[0, 1)`; the latest middle age is before the earliest old age), `leader_death_young` (0.002), `leader_death_middle` (0.007), `leader_death_old` (0.04), each chance in `[0, 1]`, and `leader_death_old_rise` (0.002, finite `>= 0`) ("Life stages and old age"). Strict: every key required, unknown keys rejected; the practice levers (bar `practice_per_tribe_joined`), the fade turns, the threshold and the two reaches finite and `> 0`, the seven weights and `practice_per_tribe_joined` finite and `>= 0`, `over_reach_efficiency` finite and in `(0, 1]`, the three levy shares `0 < low <= normal <= high <= 1`, `tribe_acting_full_share` in `(0, 1]`. All are Workbench levers (`ConfigOverrideKind::Leadership`, proto 11) |
| `src/data/command_config.json` (env `COMMAND_CONFIG_PATH`; `command_config.rs`) | military leaders and headquarters: `military_points_won` 3, `military_points_lost` 5, `military_points_broke` 2, `leader_exposure` 0.4, `shaken_penalty` 0.1, `help_per_experience` 0.003, `other_kind_share` 0.5, `home_bonus` 1.25, `level_share` 0.7, `headquarters_people` (by level 1..7: 2, 3, 4, 6, 8, 12, 16), `headquarters_leader_death` 1.0, `range_first` 3, `range_growth` 1.5, `range_fade_multiple` 2.0, `road_hex_cost` 0.5, `exposed_tiles` 3, and `media` (id, word, range multiplier, required knowledge or null; the best known is used; one row, `runners` x1); `headquarters_units` 4 (whole, `>= 1`), `over_units_share` 0.5 (in `(0, 1]`), `statistic_full` 50 (`> 0`; the value that fills a bar) and `statistics` ("Leader statistics"). Workbench levers under Army leaders (`ConfigOverrideKind::Command`, proto 20) |
| `src/data/leader_names.json` (env `LEADER_NAMES_PATH`; `leader_names.rs`) | The leader-name pool — content, not tuning. A duplicate or empty pool is refused at load |
| `intensification_ladder.json` → `rungs[].directed_work` | `true` on `cultivate`, `sow`, `tame`, `corral`, `food_stores:storage_pit`, `food_stores:granary` and `belief:monument` |

## Save, wire and the Telling

- **Save**: `SimState::leaders` (`LeaderRegistry`) and `BandRecord::leadership`; no `Entity` in
  either (`SAVE_FORMAT_VERSION` 130: the banks by kind, the work help on the band, the bench and the
  tribe, and the monument's keeper help; 132: each leader's `stage`, `middle_turn` and
  `old_turn`; 133: `deeds` on leaders and units, `military_deeds` on the band, and
  `BattleGroup.lead`'s four shares).
- **Wire, the band row**: appended to `PopulationCohortState` — `leaderName`, `leaderKind` (0 none, 1
  chief, 2 elders' council), `leadershipPractice` (the sum), `leadershipThreshold` (the price of the
  band's NEXT leader) and the five per-source parts `leadershipFromBuilds`, `leadershipFromSplits`,
  `leadershipFromHerd`, `leadershipFromStages`, `leadershipFromTribe` (they sum to
  `leadershipPractice`, which is what a split bar draws). Reach rides after the tribe fields (below). The posts: `leaderId`,
  `leadersEarned`, `tribeLeaderId`, `tribeLeaderActing`, `tribeLeaderActingTurnsLeft`,
  `tribeLeadershipPractice`, `tribeLeadershipThreshold`. Own bands only; a foreign row carries the
  defaults.
- **Wire, the banks**: `leaderBanks` and `tribeLeaderBanks` (`LeaderBankState { specialty,
  specialtyWord, practice, threshold }`; the tribe's on every own member band, as
  `tribeLeadershipPractice` is), with or without a leader. One function decides each list
  (`leadership::bank_readings`): Civic, then in `ALL` order every kind the place can earn, at zero
  too and at its real price, plus any it holds points or a count of. A band can earn Civic,
  Military, Religious and Engineer, and Education as a ward of a city on no tribe; a tribe Civic and
  Religious, and Education once a city stands on it.
- **Wire, the help**: `leaderHelp` (`LeaderHelpState { specialty, specialtyWord, help,
  fromBandLeader, fromTribeLeader }`): Religious, Engineer and Education above 0, own bands only.
  Civic help shows in `leaderReach` / `tribeLeaderReach`.
- **Wire, the people**: `LeaderSection` on snapshot and delta (`snapshot/leaders.rs`), viewer-scoped,
  id order, re-sent whole when it changes: `LeaderState { id, name, specialty, specialtyWord,
  experience, experienceByKind, homeKind (1 band, 2 tribe, 3 city, 4 unit), homeId, homeName,
  postKind (0 pool, 1 band, 2 tribe, 3 unit), postId, postName, earnedTurn, sinceTurn (0 in the
  pool), stage, statistics, army }`, and the section's `statistics: [{ id, name, description }]`,
  the configured ones by id. A leader's `statistics` rows are `{ id, fill }`, `fill` being value /
  `statistic_full` held to 1: one per configured statistic for a Military Leader and anyone with
  deeds, none otherwise. `army` is `{ help, attacking, defending, hold, rangeHexes, units }`, what
  they give away from home as the leader of a unit. `stage` is the id (`young_adult`, `middle_aged`, `old`); `middle_turn` and
  `old_turn` are not on the wire. `experience` is the total; `experienceByKind` rows are `{ specialty, specialtyWord,
  points, help, helpAtHome }` for kinds with points above 0, `help` / `helpAtHome` being that
  leader's own work help away from and at home (0 for Military). An acting tribe
  leader reads as their band post; the tribe side is on the band row.
- **The Telling**: signals `leadership.chiefs_emerged_this_turn` / `leadership.councils_emerged_this_turn`
  and nouns `leadership.newest_chief` / `leadership.newest_council`, all read off
  `first_leader_turn`, so only a band's first leader is news (kind-scoped, so a chief and a
  council emerging together each name their own leader; see `telling.md`), driving the beats
  `leadership.chief_rises` and
  `leadership.council_forms` (not `once`; each band may get one). The prose says the band grew too
  many, too spread out and too much on the move for everyone to just know what to do.

## The band judges its leader by what he delivers

Design: `docs/plan_civilization_steps.md` -> "Directed labor and consent" and `docs/plan_labor_at_scale.md`
-> "Band orders - the chief". **Strain comes from the leader failing to deliver, not from how much he
directs; when goals are met the leader gains popularity.** The leader is credited and blamed for the
band's overall results whoever crews the rows: a player-crewed ("Crew it yourself") order counts exactly
like a chief-owned one.

**The term.** `MoraleContributions::leadership` (`MoraleFactor::Leadership`, `MoraleCause::Leadership`,
wire cause `6`), signed. Only a band with a leader (`BandLeadership::leader.is_some()`) has it; every other
band reads `0`. Priced inside `simulate_population`'s per-band loop by `leadership::judge_leader`: the
hunger half needs this turn's meal deficit, which is struck there. The band's opening
`DemographicState` is built before morale, and `meal_deficit_fraction` / `deficit_fraction_of` are the same
function `advance_demographics` kills with, so the term and the deaths read one deficit.

Per turn, for a led band:

| Part | Reads | Term |
|---|---|---|
| Each order in `LaborAllocation::orders` (every kind, either owner; fodder only while the band pens hay-eaters) | `food_orders::OrderReadings::figures` - `on_hand`, `target`, `take`, `draw`, the same figures `PopulationCohortState.bandOrders` publishes (`snapshot::population::band_order_rows` calls it too) | **Met** (`on_hand >= target`): `+popularity_per_met_order`. **Falling** (`on_hand < target` and `take < draw`): `-strain_per_falling_order x patience`. Below target but filling: `0` |
| The people go short at the meal | the real starvation deficit (`deficit_fraction > 0`), never income against consumption | `-starvation_strain x min(1, deficit / starvation_full_at) x patience` |

The order readings are one turn old (`LaborAllocation` resolves after `simulate_population`), the same lag the
fertility food-flow reading has.

**A build the chief proposed and the player approved counts once.** When the approved build completes
(`chief_proposals::refresh_proposals`, the turn's pass, sees the improvement at or above the rung it raised)
`ChiefProposalBook` banks one `met_builds_fresh` for the band; `advance_leadership` ends by moving it to
`met_builds_ready`, which `judge_leader` adds to `met_orders` on the next judgement (the same
`popularity_per_met_order`) and so to `last_leadership.met_orders`, which the Hierarchical drift reads: the
same morale and the same drift as a met order, once, and nothing while it is building. A build abandoned
before it completes is dropped with no penalty. `chief_proposals.rs` owns it; `work-party.md` -> "A chief
proposes a build" has the rest.

**Patience.** `max(0, 1 + egalitarian_sensitivity x clamp(axis / CULTURE_TRAIT_SPAN, -1, 1))` on the band's
own culture layer's `HierarchicalEgalitarian` value (negative = hierarchical); a band with no layer reads
patience 1. It scales the negative parts only, so egalitarian bands turn on a failing leader sooner.

**Delivery drifts the band toward Hierarchical.** `simulate_population` parks the counts on
`PopulationCohort::last_leadership` (`LeadershipReading { met_orders, falling_orders, hungry }`).
`advance_leadership` ends by subtracting `drift_per_met_order x met_orders` from the band layer's MODIFIER on
the axis (`CultureManager::drift_band_toward_hierarchical`, clamped to the span; the modifier, never the
resolved value, as contact drift and the personality lean). Failing orders drift nothing the other way, and
a leader's kind stays what it was at emergence. The drift lives in `advance_leadership` because that is the
leadership system that already holds the culture manager (`ResMut`); a separate system tripped the
ambiguity gate against most of the Population stage.

**Config.** `wellbeing_config.json` -> `leadership` (`LeadershipMoraleConfig`; validated finite, `>= 0`,
`starvation_full_at > 0`; Workbench rows in `tuning_manifest.json` under Wellbeing). All OPENING VALUES and
PLAYTEST DIALS:

| Lever | Opening |
|---|---|
| `popularity_per_met_order` | 0.002 |
| `strain_per_falling_order` | 0.004 |
| `starvation_strain` | 0.03 |
| `starvation_full_at` | 0.1 (share of the meal) |
| `egalitarian_sensitivity` | 0.5 |
| `drift_per_met_order` | 0.0005 (trait units) |

**Wire and save.** `PopulationCohortState.moraleLeadership:long` (appended last; fixed-point; native dict key
`morale_leadership`), part of the breakdown whose signed sum is `moraleDelta`; `moraleCause` `6` names it.
Not on the foreign-row allow-list, so a rival's row reads `0`. `SAVE_FORMAT_VERSION` 70 (`MoraleContributions`
gained `leadership`, `PopulationCohort` gained `last_leadership`).

**The Telling.** Signals `leadership.bands_hungry_under_leader` (led bands whose people went short at this
turn's meal), `leadership.bands_leader_failing` (led bands whose term is negative) and
`leadership.bands_leader_delivering` (term positive), each a count read off the cohort fields above. Two
ambient, edge-gated (`crosses` rising through 1) beats: `leadership.leader_cannot_feed_us` and
`leadership.leader_delivers`; the prose names no leader kind, so one line serves a chief and a council.
Tests: `core_sim/tests/leadership_consent.rs`.

## A leader's reach

Design: `docs/plan_labor_at_scale.md` ("A leader can only run so much well"). Code:
`LeaderReach` and its constructors in `leadership.rs`. Each leader has a **reach** (how much it runs
well) and a **load** (how much it actually runs). Past the reach orders are carried out worse, never
refused. Reach is a function of config and the leader's struck Civic help ("What a leader gives a
band, tribe or city"), and may be fractional.

| Level | Reach | Load |
|---|---|---|
| Band leader (chief or elders' council) | `reach_chief_people` x (1 + own Civic help) people | the band's total people (`PopulationCohort::size`, the headcount the tribe code ranks bands by) |
| Tribe leader (paramount chief or council of chiefs) | `reach_paramount_bands` x (1 + own Civic help, settled leaders only) member bands | the tribe's member count |

Kind (hierarchical or egalitarian) does not change reach. `LeaderReach::orders_carried_out(config)` is `1` when
`load <= reach` (and for load 0), else
`(reach + over_reach_efficiency * (load - reach)) / load`, always in `(0, 1]`: reach 4, load 5,
efficiency 0.5 gives 0.9. `tribe_orders_carried_out_for_member` is the tribe leader's factor times
`over_reach_efficiency` again when the member band has no leader of its own, the same lossy shape.
Tax, aid and tribe staffing read `orders_carried_out`.

## The chief warns when the land cannot feed everyone

Advice only: it performs no action. Code: `core_sim/src/land_warning.rs` (the reading),
`chief_proposals::refresh_proposals` (the clock and the row), `tests/land_warning.rs`.

- **Ceiling** = the sum, over the food sites INSIDE THE CHIEF'S FENCE (`work-party.md`, "Closest site first":
  the band's local range), of each site's steady take at the best rung the band reaches with the knowledge
  it HAS: a rung already built counts, a build in progress counts at its finished yield, a known rung nobody
  has started counts as if built (its beneath rungs counting too, and on a plant the site rule admitting
  it), and a rung whose lesson is not learned does not count. Plants are priced by `forage::rung_payoff`,
  herds by their sustained MSY at the rung times the species' provisions rate.
- **Need** = the food the band eats a turn (`PopulationCohort::last_food_need`).
- When ceiling < need for `labor_config.band_orders.land_shortfall_warn_turns` (**3**, a playtest dial)
  turns running (counted by the turn's own pass: `BandProposals::land_shortfall_turns`), the chief
  publishes "Our land can't feed us all. It feeds about F of our N." with the two suggestions, split the
  band or move camp. It clears the pass the ceiling covers the need. Where the improved land would cover
  the need there is NO warning: the chief proposes the build instead.
- **Dismissal** is `defer_proposal` with the key `chief_proposals::LAND_SHORTFALL_KEY`
  (`proposal_not_now_turns`). The warning cannot be approved: it is not the band's `current` offer.
- **Wire**: a row of `PopulationCohortState.chiefProposals` (`BandProposals::advice`, published after the
  build offer by `ChiefProposalBook::published`) with `trigger = "land_shortfall"`, `buildKey =
  "land_shortfall"`, `text` the sentence, `phrase` the suggestions, and the two appended
  `ChiefProposal` fields `feedable` (F) and `mouths` (N), both `0` on a build offer. Save format 85.

## A tribe is earned: close bands that share a gathering place, one of them chiefed

Design: `docs/plan_labor_at_scale.md` ("Leaders: four levels of orders", level 2). Code:
`core_sim/src/tribe.rs`, `tests/tribe.rs`. The tribe itself is sim state; each own band's
progress toward one is on the wire ("On the wire" below).

**Local.** Two bands are *local* on a turn when they are one people, holding the same belief anchor
tile (`PopulationCohort::belief_anchor`, the urn on the map; `belief.md`), with a **live tie in BOTH
directions** in the `ConnectionLedger` (each direction's strength above `NO_TIE`:
`ConnectionLedger::tied_both_ways`). The supply network plays no part, so far kin that stay in touch
are local however far apart they stand. A tie stays live through sight, kin relay and scout / station
reports, and lapses about 50 quiet turns after the last contact (`strength.decay_per_turn` 0.02, half
that once the people knows `messengers`, `connections.md`); that clock decides how long far kin stay
local. A fission child inherits its parent's anchor and is tied to it at full strength, so locality
alone is not a tribe: it has to be earned.

**The points bank.** Every local pair has a bank of points (`TribeRegistry::points`, per pair,
checkpoint state). Each turn a pair is local and at least one of its two bands has a leader
(`BandLeadership.leader.is_some()`), the bank gains the pair's **rate** (`points_per_turn`, a pure
function of `CloseInputs` and the config): the sum over seven inputs, each in `[0, 1]`, of
`weight x input`. The bank is clamped at `tribe_score_threshold` (100.0) and a pair is *close* when
it holds that much. A local pair with no leader on either side holds its bank, so a pair that never
had a chief stays at 0; nothing counts toward a tribe until a chief exists.

| Input (points per turn at 1) | Reads | Lever (opening) |
|---|---|---|
| Shared origin | 1 if the two bands' `PopulationCohort::founding_lines` share any `LineId::origin_band` (both descend from one starting band: a split from one another or from a common ancestor), else 0 | `tribe_weight_origin` 3.0 |
| Culture likeness | `likeness(a, b) = clamp(1 - gap / (2 * CULTURE_TRAIT_SPAN), 0, 1)` with `gap = culture::max_axis_gap` of the two bands' own culture layers: the one existing culture-distance metric, normalised by the full axis range. 0 if either band has no layer | `tribe_weight_likeness` 3.0 |
| Knowing each other | `ConnectionLedger::edges_between(a, b)`: the larger of the two directions' `Connection::strength` (`FULL_TIE` = 1) | `tribe_weight_tie` 2.0 |
| Belief on the shared urn | `CultureConfig::anchor_weight(BeliefRegistry::get(anchor))`, the weight belief already uses (`belief / (belief + belief_half_saturation)`), at the pair's shared anchor | `tribe_weight_belief` 1.0 |
| A kept monument on the shared urn | `kept_monument`: 1 while the anchor tile's `TileImprovementRegistry` entry HOLDS a rung `belief_config.json` -> `improvement_belief` lists (the shipped list is `belief:monument`, `belief.md`), else 0. The engine names no rung: the list that says which rungs add belief also says which make a monument. Held, not built: a half-raised monument (`partial_credit: on_completion`) reads 0, and an unkept one reads 0 the turn it decays to `gathering_ground` | `tribe_weight_monument` 2.0 |
| Acting as a tribe | `acting_as_a_tribe(levy, tribe_acting_full_share)`: for a pair inside one tribe, `min(1, levied / (tribe_acting_full_share x pool))` ("A tribe levies its bands" below); 0 for any pair outside one tribe | `tribe_weight_acting` 3.0 |
| Settlement pull | `settlement_pull`: the larger of the two bands' tribe stage readings (`SettlementStageConfig::pull_strength`: the stage's place on the ladder, `0` below `pull_from_stage` = village), read off `SettlementStages` as last turn resolved them; `0` for a band in no tribe. It only adds to the rate, so a pair still banks only while one side has a chief. A nearby band joins by the same bank as any member; bands of another people never reach a tribe | `tribe_weight_settlement` 2.0 |

**Fading.** A pair that is not local (another urn, another people, or a lapsed or one-way tie) loses
`tribe_score_threshold / tribe_points_fade_turns` points a turn (opening: 1 a turn, a full bank
empties in 100 turns apart), clamped at 0. **Never reset on parting.** An entry is pruned at 0 or when either band no longer exists.

The opening numbers: a pair from one origin band, alike and fully tied, earns 3 + 3 + 2 = 8 a turn
(a little more with belief), so it forms a tribe 13 turns after the first chief (`ceil(100 / 8)`).
Different origins with a full tie earn 5 (20 turns); different origins with no tie earn 3 (34
turns); a half-alike kin pair earns 6.5 (16 turns). A kept monument adds 2 to any of them. A pair
that parts keeps its bank minus 1% of a full one a turn, so a short parting is re-earned in a turn
or two and a long one has to be rebuilt.

**Who forms one.** Within each (people, anchor) set of bands, take the connected components of the
close pairs (a close pair is a full bank and still local). A component is a tribe-candidate iff it
has `MIN_TRIBE_BANDS` (2, "several" by definition, not a lever) or more bands AND at least one
member has a `BandLeader` of its own. Two close bands with no chief never form, however high the score; they form the turn one is
crowned. A tribe whose group loses its last chiefed band dissolves, as does one whose members are no
longer close or no longer local to one another (a band whose ties to the rest have lapsed leaves the
same turn; its bank fades rather than resets).

**Identity across turns** (`resolve_matches`, pure and unit-pinned) runs on those candidate groups.
The `TribeRegistry` resource holds tribes (`TribeId`, people, member `BandId`s, name, leader),
`next_id`, the points banks and a per-people cumulative `formed` count. Each tribe, in ascending
id order, picks the group of its own people that holds the most of its previous members (ties: the
group whose lowest `BandId` is lowest). Where several tribes picked one group, the one with more
previous members in it keeps it (ties: the lower `TribeId`); a loser does not try a second group and
dissolves. So a split of the tie graph keeps the tribe on the majority side and the other side (2+ close bands,
one chiefed) forms a new tribe; two tribes that come to share a tie-connected anchor stay two until
their cross pairs have banked the points to be close, then the one holding more survives and the other
dissolves, its bands reading as joining. Membership becomes the group's current bands and is diffed
for join/leave. A tribe with no group of its people dissolves.

**The tribe has a leader of its own** (a person holding `LeaderPost::Tribe`), and a **seat**
(`Tribe::seat`, the member band it is led from; settlement, proposals and the city read it). The seat
opens as the first acting leader's band; if it leaves, it becomes the largest led member. The tribe's
`TribeLeader { id, name, kind, since_turn, acting }` takes its kind from the seat band when the tribe
forms (`Chief` -> `ParamountChief`, `ElderCouncil` -> `CouncilOfChiefs`) and keeps it. The tribe's
**name** is "<its own name> tribe", never a member band's: minted at formation, taken from the city its
bands are wards of where there is one, and changed only by `tribe_rename` (`band-names.md` -> "Tribe
and city names").

- **Acting.** When a tribe forms, or its post falls empty, the most experienced member-band leader
  acts for it and keeps their band post (`acting: true`, `since_turn` the turn it began). An acting
  leader is not a post holder in the registry and earns no experience from tribe works.
- **Settled by the clock.** After `acting_leader_turns` with no choice made, the acting leader takes
  the tribe's post for good and their band's post is filled ("A vacated band post" above). If the
  acting leader's band leaves, another is picked and the clock restarts.
- **A settled leader stays** when bands leave. A tribe still needs a led member band; a dissolved
  tribe's leader goes to the pool.

**The tribe earns its own leaders.** A finished build on a tribe work (a levy row's build) whose rung
is `directed_work` banks `practice_per_directed_build` on the TRIBE (`Tribe::practice`), once however
many members carried it, and not on the carrying band. The labor pass parks it on the band
(`pending_tribe_practice`) and `advance_tribes` moves it across, giving a settled tribe leader the
same as experience. The price, growth and `leaders_earned` are the band's rule, on `Tribe`; the
person raised joins the pool with the tribe as home, or the city when one stands on it.

**What the player is told.** A leader taking a tribe's post, or beginning to act for it, is a
`leader_posted` line against the seat (detail `leader= name= tribe= acting=0|1`): "Orrin takes over
the Velmar tribe in 5 turns" while acting (the turns left of the wait), "Orrin now leads the Velmar
tribe" (a council: "speaks for") once settled; a tribe a city stands on reads "Velmar City"
(`CityRegistry::title_of_tribe`). Four tribe
`CommandEventKind`s, each filed under the tribe's people with
`with_band`. Bands are spelled in labels as `Band <id>` (`systems::band_label`) and in details as
`band=<BandId.0>`, so the client swaps in the roster name; no detail carries `name=`.

| Kind | Label | Detail | Against |
|---|---|---|---|
| `TribeFormed` | "Velmar tribe forms; Orrin takes over in 5 turns" (`acting_leader_turns`; the same sentence for a council) | `tribe=<id> kind=paramount_chief\|council_of_chiefs leader=<name> acting=1` | the largest band |
| `TribeBandJoined` | "Band 4 joins the Reedwater tribe" | `tribe=<id> band=<BandId>` | that band |
| `TribeBandLeft` | "Band 4 leaves the Reedwater tribe" (a band that no longer exists is not announced) | `tribe=<id> band=<BandId>` | that band |
| `TribeDissolved` | "The Reedwater tribe breaks up" | `tribe=<id>` | the largest former band still standing |

The Telling signal `tribes.formed_this_turn` is `TribeRegistry::formed_by(faction)` diffed against
last turn's total, which rides `CumulativeTotals::tribes_formed` under `internal.tribes.formed_total`;
it drives the `tribe.forms` beat.

**Schedule.** `advance_tribes` is ordered `.after(sedentarization_tick)`, the end of the Population
stage. The ties it reads (`ConnectionLedger`) are written by `advance_connections` in the Visibility
stage, which runs after Population, so locality sees the previous turn's ties: a tie formed or
lapsed on turn N changes locality on turn N+1. The edge is that late because the
system reads `PopulationCohort` and files on `CommandEventLog`, which most of the stage writes, and
the ambiguity gate rejects a system left unordered against them (an earlier
`.after(simulate_population)` / `.after(advance_leadership)` placement produced 13 conflicts). From
the end of the spine and the pressure/sedentarization tail it follows `simulate_population` (which
refreshes the anchors), `advance_leadership` (so a band crowned this turn counts this turn),
migration, defection, independence and the culture splits.

**On the wire.** Every own band's progress toward a tribe (a chiefless band can join one) rides
`PopulationCohortState`, appended last: `tribeThreshold` (`tribe_score_threshold`), `tribeWeights` (a `TribeClosenessState`: the
seven weights (`settlement` last), the most points per turn each input can add) and `tribePairs` (one `TribePairState` per local partner
band of the band's people, partner id ascending: `partnerBand`, `partnerName`, `points`
(the banked points, on the `tribeThreshold` scale), `contribution`, each input times its weight: its
points per turn, summing to the pair's rate, and `partnerHasLeader`, whether the partner has a
leader of its own: points bank only while at least one of a pair does, so a chiefless band reads its
turns-remaining estimate off it). Parted
pairs are not published. Membership in a *formed* tribe is separate and is published to every member
band, chiefless ones included, as `tribeName`, `tribeMemberNames` (every member's name, largest
band first, ties by band id), `tribeLeaderName` and `tribeLeaderKind`
(`sim_schema::TRIBE_LEADER_*`: 0 none, 1 paramount chief, 2 council of chiefs); all four are empty
in no tribe. Whether a pair is already in one tribe is not on the wire: a band in a tribe shows the
tribe, not progress. **Reach** is appended after `tribeLeaderKind` (floats, 0 = nothing to show):
`leaderReach` / `leaderLoad` (people; set only for an own band with a leader of its own),
`tribeLeaderReach` / `tribeLeaderLoad` (member bands; set for every own member band of a formed
tribe, the `tribeLeaderName` rule) and `ordersCarriedOut` (the factor this band's orders arrive at:
`tribe_orders_carried_out_for_member` for a tribe member, the band leader's own
`orders_carried_out` for a chiefed band in no tribe, 0 with neither leader nor tribe) and `leaderOrdersCarriedOut` (appended last: the band's OWN leader's
`LeaderReach::orders_carried_out` for its reach against its load, in or out of a tribe, 0 with no leader of
its own; own bands only). A foreign
band and an expedition party carry the defaults; the capture builds them in
`snapshot::population::reach_readout`. A foreign band and an expedition party carry the defaults of
the progress fields (threshold 0, which a client reads as nothing to show) and of the tribe fields
too; an own band the registry has not scored yet carries the progress defaults. The scoring lives in
`TribeRegistry` (`scores`, the inputs of this turn's local pairs, and `standing`: `Local`, `NoUrn`,
`OutOfTouch` (an urn and same-people bands on it, but no live two-way tie to any) or `Alone`; the
standing is not on the wire), rebuilt from
scratch each turn by `advance_tribes`, rather than in a derived resource: the registry is
checkpoint state, so a snapshot published right after a load still shows progress. The capture
reads it through `snapshot::population::tribe_progress`, which takes the set of live bands with a
leader (`BandLeaderLookup`) for `partnerHasLeader`.

**Checkpoint.** `SimState::tribes` (`TribeRegistry`: tribes, per-pair `points`, `next_id`, `formed`,
this turn's `scores` and `standing`;
`SIM_STATE_RESOURCES`); a tribe also carries its works, levy ceiling, scouting range and carriers (`SAVE_FORMAT_VERSION` 72).

## A tribe levies its bands

Design: `docs/plan_labor_at_scale.md` ("Each level owns its own work, and levies the level below for it",
"2. Tribe orders"). Code: `core_sim/src/tribe_levy.rs` (the pass, the stretch, the four commands'
sim halves), the levy step in `staffing.rs`, `tests/tribe_levy.rs`.

**What the tribe owns** (`Tribe`, checkpoint state, `SAVE_FORMAT_VERSION` 72): `works: Vec<TribeWork>` in
the order added (`{ tile, branch, target_rung: Option<RungId>, priority }`, tile-kind branches and the
route branch - a patch, herd, deposit or band-kind branch is refused `not_a_tribe_work`), `levy: LevyCeiling` (`none |
low | normal | high`, default `normal`), `scouting_range: u32`, and `carriers` (per work, the member bands
that carried a levy row for it at the last pass, nearest first, with the Max each row carried and the heads
on it). A tribe forms with `scouting_range` = the largest Scout-row range among its members, no works and
a `normal` ceiling. Identity survival (`resolve_matches`) carries all of it, because the registry keeps the
`Tribe` and only rewrites its members.

**Commands**, each band-addressed (the band names its tribe; refused `band_not_in_tribe` otherwise, and a
band of another people `no_such_band`), each followed by the tribe pass and a restaff of every member, each
echoed on the band's feed (`push_band_event`):

| Command | Does | Refusals (token) |
|---|---|---|
| `tribe_work <f> <b> <branch> <x> <y> [<branch>:<rung>] [high\|normal\|low]` | add or update a work. With a rung the work declares a build to it through `build_gates::validate_tile_verb`, the band's own `build` verb's gate (knowledge, `rung_site_refusal`, the rung beneath, another people's improvement). **With no rung** the work is accepted exactly where `assign_labor ... tile` would be, through the same seam (`build_gates::place_tile_improvement_root`): another people's improvement on the site is refused `build_refused` with the band's own sentence ("The improvement at (x, y) belongs to another people."), and an empty site gets the branch's root. A **road work** (`route`) is one road tile and **requires** its rung (`route:dirt_road` = grade, `route:paved_road` = pave); its gate is `build_gates::validate_road_verb`, the band's own `grade` / `pave` gate, asked of the work's carrier | `not_a_tribe_work`, `road_needs_rung`, `road_kept_by_another_tribe` ("Another tribe keeps the road at (x, y)."), `unknown_rung`, `build_refused` (the gate's own sentence), `unknown_priority` |
| `tribe_work <f> <b> stop <branch> <x> <y>` | remove the work and drop its levy rows; a road work's declared build goes with it, the road and its keeper stay | `no_such_work` |
| `tribe_levy <f> <b> none\|low\|normal\|high` | set the ceiling | `unknown_levy` |
| `tribe_rename <f> <b> <name...>` | rename the tribe and, when the band is a ward, its city; a lone band's city too (`band-names.md` -> "Tribe and city names") | `empty_name`, `name_too_long`, `name_taken`, `name_is_a_band`; `band_not_in_tribe` for a band in neither a tribe nor a city |
| `tribe_scout <f> <b> <N>` | set the tribe's one range, clamped to `labor_config.scout.range_past_local_max` exactly as `assign_labor ... scout` clamps | - |
| `tribe_proposal <f> <b> approve\|defer <key>` | answer the tribe leader's proposal ("The tribe leader proposes tribe works" below): `approve` adds its works through `tribe_work` at the default priority, `defer` hides the key for `labor_config.band_orders.proposal_not_now_turns` | `no_such_proposal` (the key is not the tribe's current offer, or no longer a candidate) |

`assign_labor <f> <b> scout <N>` on a member is refused `scouting_set_by_tribe` when `N` (clamped) is not the band's current range; naming the current range with a `kit` is accepted and applies the kit alone, because the tribe owns the range and the kit is the band's (a band in no tribe is unchanged). Wire: one proto message `TribeOrderCommand` (field 100, `action` = `work | stop_work | levy |
scout | rename | ...`), one `CommandPayload::TribeOrder { faction_id, band_id, action: TribeOrderAction }`; the text verbs
are `tribe_work`, `tribe_levy`, `tribe_scout`, `tribe_proposal` and `tribe_rename`, and `render_command_line` writes them back in the parser's
own shapes. `xtask`'s command guard classifies it as band-addressed (durable `BandId`).

**The tribe pass** (`tribe_levy::apply_tribe_pass`; `advance_tribe_levy` runs it for every tribe at the end
of the Population stage, `.after(advance_tribes)`, preparing the rows the next labor pass staffs, and every
command re-runs it). For each work in Priority order (High to Low, then added order): members are ordered by
wrap-aware hex distance from their camp to the work's tile, ties lowest `BandId`. The nearest carries a
`LaborTarget::Tile` row marked `LaborAssignment::for_tribe = Some(tribe)` with the work's Priority and, with
a `target_rung`, the declared build (`BuildJob::Climb`, the improvement placed as the band's own `build`
places it). **A work at its target stops only its own build** (#1136): once the tile holds the target
rung the pass removes a `Climb` to that rung or below, and leaves a member's climb above it (a chief's
granary over the tribe's pit) on the tribe's row; a work with no `target_rung` declares nothing and stops
nothing. **Whose build it is:** a build on a levy row's tile is the tribe's only when it is a `Climb` to
the work's target or below (`tribe_levy::build_is_levied`, over the per-band `LeviedBuilds`); any other
build there is the band's own, crewed from the band's hands even with the levy at `none`, and kept out
of the work's published workers, the overflow shortfall and the tribe leader's `builds_are_full`. The
row's other workers stay levy. **Overflow, one turn behind:** a carrier whose row finished the last staffing short of its want
(`workers < reach_crew`, or a build that **can progress** (open to builders: no refusing gate, no materials stall) and holds fewer than `BuildCrew::cap` builders, **including none at all** when the levy budget ran out before it was dealt one; a build that cannot progress is never "short", so a gated build cannot chain the work across the whole tribe) passes the shortfall
to the next nearest member, whose row for the same work carries `max_workers = Some(shortfall)` (and caps its
builders likewise); a carrier that is not short ends the chain, so the overflow rows behind it are dropped.
Levy rows of works no longer on the list are removed (their declared builds with them; progress stays on the
tile's own meter). **Adoption:** a member's existing Tile row on a work's `(tile, branch)` becomes the
tribe's - `tribe_work` without a rung takes the declared build's rung as the work's target, and the pass
moves the row to whoever should carry it. The pass also syncs every member's Scout row to the tribe's range
and stamps its stretch, and hands bands that left a tribe back: levy rows dropped, the Scout row keeps the
tribe's range as the band's own, stretch back to `1.0`. A band that joins takes the range the same way.

**A road work** is one road tile with a target rung on the route branch, and a road has no labor row, so
it is carried differently (`tribe_levy::{road_carrier, apply_road_works, release_departed_keepers}`;
`routes.md` -> "A tribe's road"). Its **carrier** is the band that keeps the tile when that band is a
member, else the nearest member (wrap-aware hex distance from its camp, ties lowest `BandId`), so the tile
is not handed around as bands move. **A tile another tribe's band keeps is that tribe's**: this tribe's work does not take it (no carrier, no declared build) and `release_departed_keepers` never releases that keeper, so two tribes of one people listing one road tile leave its keeper where it is; only a keeper that belongs to no tribe and is no longer a member is released. There is **no overflow chain**: one band per road tile, and the
work's `carriers` entry holds that one band. The carrier declares the build exactly as its own `grade` /
`pave` does (`BuildSource::Road(tile)`, `BuildJob::Climb(rung)`, the keeper named with the remoteness
quote), after the same gate; a carrier that already keeps the tile at or above the rung declares nothing,
and a gate that refuses leaves what stands untouched. The build's builders are **the tribe's levy**:
`LevyPlan::road_tiles` (the tiles of the tribe's road works, derived from `Tribe::works`, so nothing extra
is saved) marks a `Road` build on one of them as a levy build, dealt in the levy step within the levy
budget and trimmed before the band's own builders at equal priority; with a `none` ceiling it gets none.
Every other member drops a declaration it holds on such a tile. The wire's `TribeWorkState` names the
carrier in `bands` and the builders on the build in `workers`.

**The levy in staffing** (`staffing.rs`; the deal is `work-party.md` -> "Closest site first, each fully funded"). A member's levy
rows (`StaffRowInput::levy`) and its scouts are dealt AHEAD of the band's own sites, from the levy
budget `floor(share x factor x pool)` - `share` the ceiling's lever (`none` 0), `factor` the share
of the tribe leader's orders that reach the member
(`leadership::tribe_orders_carried_out_for_member`, so a band with no leader of its own gets the
over-reach efficiency again), `pool` the staffable pool - and at least one head while `share > 0`
and a hand is left. The deal funds the scouts first, then the levy rows closest first, every head counted against the
budget; the band's own sites are dealt from what is left. The settle trim takes a levy head (a levy row's or a levy build's builder) before any of the band's own heads (a row's or a build's) at equal priority; the existing tie-breaks apply after that. A band in no tribe is exactly as before (scouts in pass 0, no levy rows).

**One scouting range, each band its stretch.** Each member's Scout row carries the tribe's range N and a
`scouting_stretch` (`scouting_stretches`): the union of hex discs of radius `supply_network_config.reach_tiles`
around every member's camp, its edge hexes (a neighbour outside the union; off the map counts as outside)
assigned to the nearest camp (ties lowest `BandId`), over `6 x reach_tiles` - a lone band's ring reads `1.0`,
a member enclosed by the others `0`. The stretch needs `ceil(stretch x N)` scout-tiles; kitted scouts first
(`min(heads the shelf can arm, ceil(needed / kitted_tiles), budget)`), then bare for what is left, all within
the budget; `scouting_reach` is `N + (seen - needed)` once `seen >= needed` (the overshoot is the raw scout-tile surplus, exactly as a lone band's is) and `floor(seen / stretch)` short of `needed` (always under `N`, so the two meet); a zero
stretch deals no scouts and reads reach 0. Visibility and the watched ring keep reading `scouting_reach`
per band.

**A member's unwatched side passes to the other members** (`tribe_levy::apply_scout_lending`). Once every
member has staffed its own stretch, each member's shortfall is the scout-tiles its stretch needs less what
its own scouts see. Short members are served in `BandId` order; for each, the other members are tried
nearest camp first (wrap-aware hex distance, ties lowest `BandId`). A helper places scouts toward the
shortfall by the rule its own stretch uses (`staffing::place_scouts`: kitted first from its own shelf and
vantage tier, then bare) and spends only what its own staffing left: `min(levy budget left after its stretch,
levy rows and builds, hands free after every crew)` (`staffing::ScoutOffer`, stamped by `staff_rows_settled`).
It never trims a row of its own and never passes the levy ceiling; the lending stops when the shortfall is
covered or no helper has anything left. The lent heads sit on the helper's Scout row (`workers`, `staffing`),
so `advance_tribes` counts each once in `levied`; their scout-tiles count toward the short member's `seen`,
so its `scouting_reach` is the formula above over own plus borrowed scout-tiles, while a helper's own reach
counts only its own. The step is derived from every member's own staffing each time it runs and nothing
else (`LaborAllocation::scout_lending`: the own crew, tile values and spare heads each staffing stamps, and
the lent and borrowed heads the step writes): the `advance_scout_lending` system runs after the Population
stage's tail and before `advance_tribes`, and every restaff of a member re-runs it for the tribe, so the
frame always shows the settled lending. A band that leaves its tribe lends and borrows nothing. The wire
carries `LaborAssignment.scoutsLent` / `scoutsBorrowed` on the Scout row (0 elsewhere and outside a tribe).
`SAVE_FORMAT_VERSION` 77 (`ScoutLending` rides the allocation because the lent heads are inside the Scout
row's `workers`).

**Acting as a tribe reads the levy.** `advance_tribes` (after the labor pass, so it reads this turn's
staffing) sums, per tribe, the heads on its members' levy rows and their scouts (`levied`, each scout head counted once) and the members'
staffable pools (`pool`); the reading `min(1, levied / (tribe_acting_full_share x pool))` (0 with no hands) is
`CloseInputs::acting` for every pair inside the tribe, so a tribe that levies keeps itself together at
`tribe_weight_acting` points a turn.

**A wider free supply link reach inside a tribe.** `supply_network_config.json` -> `reach_tiles_in_tribe` (**5**):
`balance_supply_networks`' link test gives a same-tribe pair `max(that pair's free reach, reach_tiles_in_tribe)`
(roads still widen it). It is also how far a tribe's own store serves its members
(`fixed_store::StoreReach`, `logistics.md` -> "Open stores give first"), with no road widening. Validated at load `reach_tiles_with_messengers <=
reach_tiles_in_tribe` and at boot `reach_tiles_in_tribe < routes::trail_reach_tiles(ladder)`, beside
messengers' checks; the supply bins are sized by it too.

**Wire** (appended last): `LaborAssignment.forTribe` / `scoutingStretch` / `scoutsLent` / `scoutsBorrowed`; `PopulationCohortState.tribeLevyCeiling`
(`sim_schema::TRIBE_LEVY_*`: 0 not in a tribe, 1 none, 2 low, 3 normal, 4 high), `tribeScoutingRange` and
`tribeWorks:[TribeWorkState { x, y, branch, targetRung (empty = keep), priority, bands (BandIds carrying a
levy row for it, nearest first), workers (heads on those carriers' levy rows **plus the builders on the build each carrier declared for that (tile, branch)**, so an approved work being raised never reads 0; a road work has no row, so its heads are the build's builders alone. Restated in the Snapshot stage by `tribe_levy::refresh_all_levy_workers` after the last restaff that can touch a levy row or a build crew, so the frame's `tribeWorks[].workers` equals what the band rows show) }]`, published to every own member band of a
formed tribe (the `tribeName` rule); a foreign row and a non-member carry the defaults.

**The tribe on screen** (#863, appended after `tribeSettlementStage`, published by the same rule as `tribeName`):
`tribeId` (the `TribeId`, `0` = in no tribe, so a client keys a tribe stably), `tribeMemberBands` (`[ulong]`:
the member `BandId`s in exactly the order of `tribeMemberNames`, parallel to it) and `tribeProposal` (below).

Pinned by `tests/tribe_levy.rs` (the nearest-member row on the encoded frame, overflow and its removal,
adoption, stop, every refusal, the range lifecycle, scout lending (nearest helper, tie order, budget, partial cover, the wire fields), the acting reading and its effect on the pair's rate, the
checkpoint), `staffing::tests` (the levy step, the ceiling ladder, the leaderless budget, scouts after pass 1,
the stretch, the trim order), `tribe_levy::tests` (the stretch geometry), `route_traffic::a_tribe_pair_pools_out_to_the_tribe_reach_and_no_further`,
`supply_network_config::tests`, `command_text` (the round trips) and `sim_ai`'s
`a_tribe_member_does_not_ask_to_scout`.

### The guard: a tribe raises its soldiers through the levy (#968)

Design: `docs/plan_battles.md`; the unit tree is `battles.md` -> "The order of battle". A tribe is the only thing that
raises soldiers (a city's guard is its tribe's). **One `UnitKind::Guard` per tribe** is created when the tribe forms
and removed (with everything under it) when it dissolves (`OrderOfBattle::sync`), named `<tribe> tribe Guard` or, once
the tribe is a city, `<city> City Guard`.

- **The soldiers are a levy row.** The tribe pass writes, for each member band that is the home of at least one Squad,
  `LaborAssignment { target: Warrior, for_tribe: Some(tribe), max_workers: Some(want) }` (`tribe_levy::sync_guard_row`),
  `want` being the **sum of that band's home Squads' wants** (`Unit.warriors`, set with `unit_resize`). A band with no
  want carries no row. Staffing deals it from the levy budget like any other levy row (`ReachTarget::Heads`, bare
  hands), so **the actual is capped by the tribe's levy ceiling**; the heads are dealt to the band's Squads in unit-id
  order, each up to its want. `LaborTarget::is_staffed` includes Warrior, so the row is restaffed every turn.
- **A band that leaves its tribe** has its levy rows released like any other, its Squads disbanded, and keeps its
  militia (the count on the labor card, which belongs to the band, not the tribe).
- **A tribe with a guard counts its soldiers as levied hands** in "acting as a tribe" (the Warrior row is a levy row).

### The tribe leader proposes tribe works

Code: `core_sim/src/tribe_proposals.rs`, `tests/tribe_proposals.rs`. The paramount chief never adds a work
himself: the player answers one offer a tribe at a time, as the band chief's build proposal is answered
(`work-party.md` -> "A chief proposes a build; the player approves it"). The engine names no rung: each is read
off the ladder or a config list.

**A member of a standing tribe never proposes a tile store itself** (pit, granary, storehouse): its chief's and elders' candidates skip them (`chief_proposals::candidates`, the fourth trigger `storage_would_save`), so the tribe leader's proposal below is the only one; the drying rack stays the band's own. A band in no tribe is unchanged.

**One candidate list, ranked storage, monument, roads** (storage first: stock is lost every turn a store is missing and a member offers none itself, so an unanswered monument must not hide it; within a kind: pits by member order, roads by
pair), and **the first whose key is not deferred is the offer**:

| Kind | What | Gate |
|---|---|---|
| `monument` | the rungs `belief_config.json -> improvement_belief` lists, at the leader band's `belief_anchor` (the members' shared gathering place; nothing if it has none) | `build_gates::validate_tile_verb`, the gate `tribe_work` runs (the `ritual` lesson, `min_belief`, the rung beneath, another people's improvement); skipped when the tile already holds the rung or the tribe already has a work on that tile and branch |
| `storage` | a **food store** for each member with no food store of its own and none of the tribe's with room left within the tribe's store reach (`reach_tiles_in_tribe`), the tile-kind row of the band's own `storageSaves` (`chief_proposals::band_spoilage_for`) with the lesson known, nothing declared and `foodSaved >= labor_config.band_orders.storage_build_min_saved` (a raise of the tribe's own full pit, the granary, comes before a second pit); then a **storehouse** for each member whose goods still lie in the open after every shelter (`BandSpoilage::storehouse_anywhere`, read off the weather's open and lost) and lose at least `storehouse_build_min_saved` a turn, **even with a tribe store in reach** (it is full). None for a kind while a tribe store of it is being built or declared as a work within that member's reach (`tribe_store_under_way`), or while any member's own build of that kind is declared there (`member_store_build_under_way`). Both read works and orders, never the improvement on the ground: its record stays after a dropped build or a full collapse | `validate_tile_verb`; the site is the member's camp hex, else the nearest hex within `reach_tiles` that the gate allows and is free (no work of the tribe, nothing of the branch there but the tribe's own store a raise builds on), ties by row then column (`store_site`). The work is carried by the nearest member, which is the band it is for, and the declared build places the store owned by its carrier |
| `road` | a minimum spanning tree over the members' camps (wrap-aware hex distance, Kruskal, ties by lower `BandId` pair); each edge without `routes::standing_link` is one road: a `routes::first_built_rung` work for each `routes::trace_path` tile standing below that rung and not already a tribe work | `tribe_levy::road_work_gate` (`build_gates::validate_road_verb`, asked of each tile's carrier) must accept **every** tile or the candidate is dropped. Only member camps are considered |

**When**: `tribe_proposals::advance_tribe_proposals` runs `.after(advance_tribe_levy)` so it reads the fresh levy, and
every `tribe_*` command that succeeds re-runs it. No offer while the levy ceiling is `none`, and none while any tribe
work with a declared build **that can progress** (`staffing::band_build_can_progress`, the test the overflow chain's
shortfall uses) holds fewer builders than its `BuildCrew::cap`, summed across the work's carriers: a gated or
materials-stalled build never holds the offer back. There is no idle-hands or falling-food trigger.

**Keys** are stable across turns: `monument@x,y`, `storage:<branch:rung>@x,y`, `road:<bandA>-<bandB>` (lower id first).
**The offer says what it is for, never who proposes it.** `TribeProposalState` carries three pieces composed in
the sim, with no leader, elders or tribe named: `title` (the rung's own name, `Storehouse`, `Storage pit`,
`Granary`, `Monument`; `Road` for a road), `purpose` (`For Duskmere's goods` for a storehouse, `For Millstone's food`
for a pit or granary, `For the whole tribe` for a monument, `From Pinewold to Greyfen` for a road) and `text`, the
short ask with the rung's own verb, the first word of its `proposal_phrase` (`Build it at (17, 11)?`, `Dig it at
(x, y)?`, `Raise it at (x, y)?`; a road reads `Build it?`). A band chief's own offers (`chief_proposals`) keep
their wording. The feed line on approval reads "The <tribe> agrees to <the rung's phrase> ..." and is unchanged.

**State**: `TribeProposalBook` (`SimState::tribe_proposals`, `SAVE_FORMAT_VERSION` 76): per `TribeId` the `deferred` map
(key -> the tick it returns at) and `current`; entries of tribes that no longer exist are pruned each pass.

**Commands**: `approve` re-derives the candidates, requires the key to be the tribe's current offer **and** still a
candidate (else `no_such_proposal`), then calls `tribe_work` once per work at the default priority (a road: one per
tile) and re-runs the pass; `defer` stores `tick + proposal_not_now_turns`. Both echo and refuse as `handle_tribe_order`
does for the other tribe verbs; wire: `TribeOrderCommand.action` `approve_proposal` | `defer_proposal` with `key`
(proto field 11).

**Wire**: `PopulationCohortState.tribeProposal` (`TribeProposalState { key, kind (monument|storage|road), text, tileX,
tileY (the monument or pit tile, or the first road tile), forBand (the pit's band, else 0) }`), the same row on **every**
own member band of the tribe; an empty `key` is no proposal. Native keys: `tribe_proposal`, `tribe_id`,
`tribe_member_bands`, `tribe_levy_ceiling`, `tribe_works`.

Pinned by `tests/tribe_proposals.rs` (the monument's lesson and belief gates, the `none` ceiling, a pit for the rotting
band without one and not for the one that owns a pit, a short crew holding the offer back and a stalled build not,
the road's one-work-per-tile approval, defer and its return, a stale approve refused by token, the book across a
checkpoint, and the encoded frame's rows) and `command_text`'s round trips.

## A city grows out of a tribe (#865)

Design: `docs/plan_city_from_tribe.md` and `docs/plan_labor_at_scale.md` ("Leaders: four levels of
orders"). Code: `core_sim/src/city.rs`, `tests/city.rs`; the city row and the candidates are
`settlement.rs`, the store rule is `fixed_store.rs`, the cut-off pairs are `tribe.rs`.

**A city is a layer on top, as a tribe is on its bands.** Every band keeps its larder, bench, leader
and rows; the tribe keeps its works, levy and scouting range. The city adds who its **wards** are, its
**Mayor**, shared use of its wards' stores, wards that stay put and the titles. The city and its tribe
are the same bands: there is no band half in, half out.

### Wards, the seat and the Mayor

A **ward** is a band of the city's people on the city's gathering place (one belief anchor) and
**linked** to the other wards by the food-sharing link test, `supply::bands_link` (one function, read
by `balance_supply_networks` for the supply links and by the city for its ward set: the free reach a pair of one
tribe holds, `supply_network_config.reach_tiles_in_tribe` 5, widened by a trail or road to 6 / 10 / 16,
and a live tie). Linked is re-read every turn (`city::linked_groups`, over `city::LinkWorld`), so a road
that decays drops a ward (`WardLeft`). A band holding a `move_with_herd` hunt row is never a ward.

**The seat** is the band the city is led from: the tribe's seat while it is a led ward, else the
largest led ward (a lone band: itself). **The Mayor** (Hierarchical, `CityLeaderKind::Mayor`) or
**city assembly** is the tribe's leader, acting included, the same person; a lone band's city is led
by its band's leader. The title follows the kind, and a tribe becoming a city keeps its leader.
`CityLeader { id, name, kind, since_turn, band }`; `city::sync_mayors` re-reads it after a command.
The sim sends kinds (`kind=mayor|city_assembly` on the wire, `CITY_LEADER_*`) and the client words
them; a ward's own leader reads **Alderman** / **Ward council**, and the `LeaderEmerged` line for a
band that is a ward says "Orrin is alderman" / "The ward council forms; Orrin speaks for it"
(`leadership::emergence_entry_in`, detail `kind=` unchanged, plus `city=<id>`).

A city needs a leader: with no chiefed ward left it comes off (`CityFell`). A lone band with no chief
never forms one, as no tribe forms without a chief (such a band still reads its stage; the layer does not
form).

### Forming: the city row counts the would-be wards

`advance_settlements` resolves a tribe's stage over all members as before. When that lands at or above
the city row (`settlement_stage_config.json` -> `city_stage`, **"city"**), it re-checks the row over each
**linked group** of the tribe's members (herd-followers left out, a chiefed band required) and, with
no city standing, falls to the highest row below the city row if no group passes. The largest passing
group is parked in `SettlementStages::city_candidates`; `advance_cities` (Population stage,
`.after(advance_settlements).before(advance_tribe_levy)`) founds the city from it the first turn. A lone
chiefed band at the row is a candidate of its own. **The announcement is the existing
`SettlementStageReached` line, and it is not re-fired while a city stands** (a stage that dips and
recovers inside the grace says nothing). The city is named for the tribe, minus its " tribe" suffix; a
lone band's city mints its own name, never the band's (`band-names.md` -> "Tribe and city names").

### The tribe splits when the city forms

`advance_tribes` reads the `CityRegistry`: wards of one city are **close to one another whatever their
points banks hold**, and a pair across the city's edge (one ward, one not) is **not close** at all, its
bank untouched. `resolve_matches` takes a `keepers` map (the tribe a city stands on -> the seat), so the
city's side keeps the `TribeId`, the name, the works and the levy whatever the member counts. The bands
left out form their own tribe under today's rules if two or more are close and chiefed (a lone one is a
lone band); the feed is today's `TribeBandLeft` and `TribeFormed` lines. When the city falls the cross
pairs count again and two tribes on one gathering place merge once their banks are full.

### Joining

Bands there at forming are wards at once. A later band of the city's people, on its gathering place,
linked to a ward, not following a herd, runs a **join clock** (`CityRegistry::join_clocks`, per band,
checkpoint state): it rises while the band stays put; a move, a lost link or a herd drops or resets it.
At `city_join_offer_turns` (**5**) the offer opens (`cityJoinOffer`); at `city_join_auto_turns` (**5**)
more the band joins on its own. `city_join <faction> <band>` joins it at once once the offer is open
(refused `no_join_offer`). **A band that follows a migratory herd never joins**, so moving is the only way
to say no. AI factions take the automatic join; nothing offers them anything. A ward joined this way
enters the tribe a turn later through the wards-are-close rule above. A band split off a ward is a
newcomer and goes through the clock.

### Decay

The city holds while its wards meet the city row (`advance_cities` reads the row over the wards with the
same `settlement::inputs_over` the tribe uses). Each turn they do not, `failing_turns` rises; a turn
they do, it returns to 0, silently. At `leadership_config.city_decay_grace_turns` (**20**, `>= 1`) the
layer comes off with "Reedwater is no longer a city" (`CityFell`); the tribe (if the bands are still
close), its bands and their buildings remain, and the buildings decay under their own upkeep. The wire's
`cityShortOf` is the criteria the wards miss (`StageCriteria::shortfall`, `CITY_SHORT_*`: 1 people, 2
granary, 4 food, 8 belief).

### Stores: who may use them, and what a ward reads

The store's `owner` stays a band; ownership does not move. **`fixed_store::owned_stores_in_reach` is the
one seam**: a ward's stores are its own within reach, nearest first, then every other ward's store that
stands within `reach_tiles` of its owner ward, by distance from the ward (`PreservationScene::cities`
carries the registry; each ward's tile and head-count are kept on the `City`). The meal's draw, the
deposit, the runway, the fertility reserve, the food order and `storeInReach` all go through it. The
draw runs wards in `BandId` order. **A ward READS a head-count share** (`reachable_stores`: the stores'
food times `ward_people / city_people`) wherever it counts the stores as its own food, so every chief
does not count the same granary; the tether, the stage and a capture read the contents once.

### Wards stay put

`move_band` is refused for a ward ("Greyfen is a ward of Reedwater - a city does not move.",
`city::ward_stays_put_refusal`, expedition parties excepted), a follow-the-herd row is refused at
`assign_labor` for a ward, and `follow_hunted_herds` skips wards. Because a band holding such a row is
never counted into a city, no ward ever holds one, so nothing switches a row at forming.

### The four focuses (`city_focus <faction> <band> <focus>`)

A ward's spare hands (`BandWorkforce::idle`) go toward a focus the city sets (`City::focus`, default
none; wire `wardFocus`). `city::advance_ward_focus` (after `advance_cities`) feeds each into one
existing seam:

| Focus | Seam | Lever (opening) |
|---|---|---|
| Food | `LaborAllocation::food_focus_turns`, which `food_orders::order_target_turns` adds to the food order's target (the chief's want, the leader's judgement and the wire line read the one function), so more sources are crewed and the surplus reaches the city's stores by the deposit rule | `specialization_food_extra_turns` **10** |
| Crafts | `auto_craft`: a crafts-focus ward keeps queueing from the suggestions whose row has no order yet (a top-up of a queued row adds no crew), up to its spare hands, instead of one order per fill | none |
| Learning | each lesson whose ledger progress rose since last turn gains `teaching_share_per_teacher x teachers` of that rise through the ledger; the mark is struck after the boost, so a boost is never taught again, and a lesson nobody practised rises by nothing | `teaching_share_per_teacher` **0.002** |
| Belief | `BeliefRegistry::credit_improvement` (the seam a kept monument pays through) at the ward's gathering place: `rites_belief_per_worker x half x n / (n + half)` per turn, so each extra hand adds less | `rites_belief_per_worker` **0.003**, `rites_half_saturation` **50** |

**The opening values were measured, not guessed.** In `settlement_city_playtest.json` each ward holds
about 100 spare hands (pool 107, idle 88-102). A first-in-row lesson costs 40 practice at `learn_rate` 1.0 (40 worked
turns), so 100 teachers at 0.002 add 20% to the practice a lesson earns (a 40-turn lesson in about 33).
A kept monument pays 0.1 belief a turn, and 100 rites hands at 0.003 / half 50 add 0.1 a turn too (the
curve flattens at 0.15), against a city row that asks for 30. All are playtest dials, Workbench rows
under the Leadership kind.

### State, save and wire

`CityRegistry` (`SimState::cities`, `SAVE_FORMAT_VERSION` 89; names are minted through
`SimState::tribe_names`, version 129): per city `{ id, faction, name, seat,
tribe, wards, ward_tiles, ward_people, mayor, since_turn, failing_turns, stage, short_of, focus }`, every
band's join clock, the teaching marks; `SettlementStages::city_candidates` rides with it. Events:
`CityFell`, `WardJoined` ("Greyfen becomes a ward of Reedwater"), `WardLeft` ("Greyfen is cut off from
Reedwater"), each against the band.

Wire, appended to `PopulationCohortState` (own bands only, each ward carries a copy, the tribe
precedent): `cityId` (0 = not a ward), `cityName`, `cityWardBands` / `cityWardNames` (parallel, sim
order), `cityMayorName`, `cityMayorKind` (`CITY_LEADER_*`: 0 none, 1 mayor, 2 city assembly),
`cityStage` (a `SettlementStageView`), `cityFailingTurns`, `cityGraceTurns` (0 = not a ward),
`cityShortOf`, `cityJoinTurns` / `cityJoinOffer` / `cityJoinTarget` / `cityJoinTargetName` /
`cityJoinTurnsLeft` (a band that is not a ward, on a join clock; the last two are the city's name and the
turns until the band joins on its own, so the client reads no config), `wardFocus` (`WARD_FOCUS_*`: 0 none, 1 food, 2 crafts, 3 learning, 4 belief). Native keys
are the snake_case (`city_stage_id` / `_label` / `_icon` for the stage). Commands: `city_focus` and
`city_join`, one proto message `CityOrderCommand` (field 106), `CommandPayload::CityOrder`, handled by
`handle_city_order`; `xtask`'s command guard classifies it band-addressed.

Pinned by `tests/city.rs` (forming and the mayor, the crafts focus's depth against a plain ward's one, the fallen city's two tribes merging the turn after, the linked-only count and the trail, the split, the
join clock and `city_join`, a herd or a move resetting it, a ward cut off, shared stores and the share
reading, decay and a silent recovery, the focuses, the checkpoint).

## Scenario section

The leader keys of the bands and factions sections (`core_sim/src/scenario/bands.rs`), all optional.
The file states a leader's specialty (the kind of work they were earned by), never whether they are a
chief or a council, nor anyone's name.

| key | meaning | refused when |
|---|---|---|
| `bands[].leader: true` | the band opens with a leader (`apply_leaders`) | the band has no culture layer (`bands[j].leader`; a band has one by the time `finish_scenario` runs, so no test reaches it) |
| `bands[].leader_kind` | that leader's specialty, one of the five words of `leader_pool[].kind`; absent is `civic` | without `leader: true` (`bands[j].leader_kind`); an unknown word fails the parse |
| `bands[].leader_experience` | that leader's experience in `leader_kind`; absent is untried | without `leader: true`, negative or not finite (`bands[j].leader_experience`) |
| `bands[].other_experience: { "<kind>": points }` | that leader's experience in kinds other than `leader_kind` | without `leader: true` (`bands[j].other_experience`); their own kind, an unknown kind, a figure negative or not finite (`bands[j].other_experience.<kind>`) |
| `bands[].leader_middle_in` | whole turns from the load until that leader is middle aged, 0 or less for already (and that long ago); absent is drawn | without `leader: true`; not less than a stated `leader_old_in` (`bands[j].leader_middle_in`) |
| `bands[].leader_old_in` | the same for old age | without `leader: true` (`bands[j].leader_old_in`) |
| `bands[].leader_deeds: { attacked, defended, commanded }` | what that leader has done; each absent is 0 | without `leader: true` (`bands[j].leader_deeds`); a figure negative or not finite (`bands[j].leader_deeds.<deed>`) |
| `bands[].leadership_practice` | the practice banked toward the band's next leader, the figure at load | negative or not finite (`bands[j].leadership_practice`) |
| `bands[].leader_banks: { "<kind>": points }` | points banked toward the band's next leader of each kind but Civic | a key that is not such a kind, a figure negative or not finite (`bands[j].leader_banks.<kind>`) |
| `factions[].tribes[].leader_banks` | the same for the tribe's banks | the same (`tribes[k].leader_banks.<kind>`) |
| `factions[].leader_pool: [{ home, experience, kind, other_experience, middle_in, old_in, deeds }]` | leaders waiting in the pool at load; `home` is a band id of this faction, `kind` `civic` (absent), `military`, `religious`, `engineer` or `education` (`apply_leader_pool`) | `home` is not a band of this faction (`leader_pool[k].home`); `experience` negative or not finite (`leader_pool[k].experience`); `other_experience` as on a band (`leader_pool[k].other_experience.<kind>`); `middle_in` not less than a stated `old_in` (`leader_pool[k].middle_in`); a `deeds` figure negative or not finite (`leader_pool[k].deeds.<deed>`) |

**`leader: true`.** The setter runs in `finish_scenario` after the outfit and auto-craft replays and
immediately before labor (a `band_order` entry needs a leader, and a led band's restaff runs its
chief's managing pass; a `leader: true` band's build-turn leadership, orders and listed rows are
reset first, and its build-turn holder removed). It mints a real person through
`leaders::raise_first_band_leader`, the body emergence runs, with one leader of `leader_kind` earned
(`leaders_earned` for Civic, else that kind's bank): chief or council is
`LeaderKind::for_axis_value` of the band's own `HierarchicalEgalitarian` reading, `since_turn` is the
current tick, and the same `LeaderEmerged` feed line (`emergence_entry`) is written. A band that
already has a leader is left alone. A scenario tribe opens with an acting leader, as any new tribe
does.

**Stages** (`LeaderRegistry::set_stages`, as of the load's turn) are resolved at load with no feed
line. Where one of the two is stated and the other's draw contradicts it, the drawn one moves to keep
middle age before old age. A scenario names no unit's leader, so a unit leader's stages are stated on
the waiting leader.

**`leader_pool`.** Each entry is minted through `LeaderRegistry::mint` in file order, after every
band's own leader, with no feed line. **A pool leader counts as earned by the home band**: its
`leaders_earned` rises by one per entry, because that is what `BandLeadership::earn` does for every
later leader a band raises, so the band's next one costs `leader_threshold` of the raised count (a
band with `leader: true` and one pool leader pays for its third). A home band with no leader counts
them the same way. An entry of another kind is counted in that kind's bank instead.

**`leadership_practice`** (`apply_leadership_practice`, on the finished world) replaces the bank: the
figure is held as `from_builds`, the other four sources are zeroed, and `stages_paid` is raised to
the stage the band stands in, so neither the build turn's banking nor the first turn's stage credit
moves it. A stage reached after load pays as usual. At or over the price, the game's own pass raises
a leader on the first turn.

**`leader_banks`** sets exactly the figure for each kind it names (bands in
`apply_leadership_practice`, tribes as they are founded); a kind left out keeps what the load banked.

**Export** writes the band keys: `leader_banks` (each bank above 0), `leader: true`, `leader_kind` (absent
for Civic), `leader_experience` and `other_experience` (the holder's experience in their own kind and
in each other, with the points not yet handed over; 0 is left out), `leadership_practice` (always on a led band, else when
above 0) and `leader_pool` (the faction's waiting leaders whose home is a band of its section, with
their `kind`, `experience` and `other_experience`), with both stages of every exported leader
(`leader_middle_in`, `leader_old_in`, `middle_in`, `old_in`). Deeds are written
(`leader_deeds`, `deeds`) for anyone with a figure above 0; a unit's or a militia bank's are not. Noted and not exported: a leader's name (derived
again from the new leader id) and whether they are a chief or a council (from the culture axis),
a tribe's settled leader, a waiting leader whose home is a tribe, a city or a band outside the
section, and a band whose reload counts a different number earned of any kind (one of its people holds another
post). A band's post holder reloads with that band as home.

`core_sim/scenarios/leaders_playtest.json` sets all of them on `city_forming_playtest.json`'s economy
(`tests/leaders_playtest_scenario.rs`): a pool leader of every kind, a kept monument and banks that
raise a Religious Leader and an Engineer within about 5 turns, and a tribe Education bank that a ward
put on Learning (its wood and stone orders released and their hands taken off) fills within a few
turns of the city forming. It leaves `woodcraft` unlearned so there is a lesson to teach. Its
ordinary chiefs and waiting leaders are young adults or middle aged; Foxhollow's chief grows old on
the third turn, and Brookfell's chief, the 44-experience waiting Civic leader and the 3-experience one
load old. `army_leaders_playtest.json` loads its most experienced waiting Military Leader old and gives its
three waiting Military Leaders deeds.

### The `tribes` section

`factions[].tribes` (`core_sim/src/scenario/tribes.rs`) is optional: `[{ "bands": ["home", "east", "south"] }]` founds each
entry as one tribe at load, so a settlement scenario opens with its tribe instead of earning it over about
eighteen turns. Each entry is founded in `finish_scenario` **after `apply_leaders` and before labor** through
`tribe::found_scenario_tribe`, which runs `found_tribe`, the body `advance_tribes` forms a group with (id, name,
an acting leader, opening scouting range, `formed` count, the `TribeFormed` line).
The load then **establishes** what the game would have to earn, so the next turn keeps the tribe (it does not
refuse a file that lacks them): every member is set to one belief anchor (the strongest place of belief on the
map, a `tiles[].belief` or the dead the build turn buried), every pair with a missing direction gets a full tie
both ways, and every pair's points bank is set to `tribe_score_threshold`. The settlement stage is then
resolved once (`advance_settlements`), so the world opens at its stage.

| key | meaning | refused when |
|---|---|---|
| `tribes[].name` | optional: the tribe's own bare name (and its city's), held to `tribe_rename`'s rules; absent mints one. Every name the file gives is held before any tribe is founded | empty, over `tribe_name_max_chars`, another tribe's or city's, or one of the people's bands' at `tribes[k].name` |
| `tribes[].bands` | the member bands' scenario ids, all of this faction (a tribe is one people, so another people's band is "not a band of this faction") | fewer than `MIN_TRIBE_BANDS` (2) bands at `tribes[k].bands`; an id the faction does not declare; an id listed twice in one tribe or in two tribes; at apply time, no member with a leader (`leader: true`, or one the build turn emerged) at `tribes[k]`; no place of belief on the map |

**`tribes[].city`** is optional (`true` only; `false` is refused at `tribes[k].city`): it stands the tribe's city at load by running `city::advance_cities` once after the tribes are founded and `advance_settlements` has resolved their stages, so the city (name, wards, seat, Mayor) is the game's own and is on the first frame; a tribe that does not meet the city row at load is refused at `tribes[k].city`. Without it a city forms on a later turn, or never.

**`factions[].army_sizes_learned`** is optional (`>= 1`, and the faction needs a `tribes` entry): each unit counts as `army.battles_per_size` battles fought, so `1` opens a people that knows the second word of its ladder and its guard grows to it (see `scenarios.md` -> `soldiers`).

**`tribes[].works`** is optional (the key is an `Option`, so existing files are untouched): a list of
`{ band, branch, at: [x, y], target_rung, priority }` (`target_rung` and `priority` may be `null`), each
the `tribe_work` command (`tribe_levy::tribe_work`, the body the server's verb runs) addressed to a
member band. Pass 1 refuses a `band` that is not a member of THIS tribe entry and a `branch` the ladder
does not carry (paths `tribes[k].works[w].band` / `.branch`). The works replay in file order right after
the tribe is founded and before the labor replay, so a road work's trail must be seated by the `roads`
section (`rung: trail`) and its lesson listed in `knowledge`; any refusal the verb makes (an unknown
priority included) stops that tribe's works at `factions[i].tribes[k].works[w]` with the verb's message.
`core_sim/scenarios/tribe_bench_playtest.json` uses it (tests: `tests/tribe_bench_scenario.rs`).

Export writes no tribes and notes "tribes are not exported" (so no names or works either).

## A tribe's store takes what its members spare (#1077 stage 2)

A store a tribe levy row places is the tribe's from its first work (`logistics.md` -> "Who owns a store"). At the
end of each logistics pass the members in reach put in what they can spare: a member with a chief keeps his goal,
a leaderless one keeps the default chief food goal in turns. The tribe leader sets the most of each good the store
takes with `store_goal` (refused while the leader band has no leader, and for a good the kind of store cannot hold), and a good with no goal takes whatever fits.
The mechanism, the order and the refusals are `logistics.md` -> "A tribe's store takes what its members spare".
