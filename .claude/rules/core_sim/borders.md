---
paths:
  - "core_sim/src/control.rs"
  - "core_sim/src/control_config.rs"
  - "core_sim/src/data/control_config.json"
  - "core_sim/tests/control.rs"
---

# Borders: control, how firmly a people holds each hex

Design of record: `docs/plan_borders.md` -> "Control". Engine: `core_sim/src/control.rs`; levers:
`control_config.rs` and `data/control_config.json`. Control is a `0..1` value per hex per people,
recomputed every turn from systems that already exist. It is **never shown as ownership**: it is
the input the claim states (#1064) are judged on.

## The formula

```text
control(p, h) = clamp( Σ weight_i × term_i(h), 0, 1 )      i ∈ presence, reach, use, force, watch
```

Each term is in `[0, 1]` and is the **maximum** over its sources on that hex, never a sum within a
term (two roads on one hex are as firm as one). A people with no resident band reads `0` everywhere.

| Term | Source and where it is read |
|---|---|
| **presence** | Every resident band (`ResidentBand`) radiates from where it **stands** (`cohort.current_tile`, never `home`). Radius `R = min(max_radius, base_radius + radius_per_person × size + radius_bonus × Influence / 100)`, Influence being the people's `MobilityScore` (`0..100`, absent `0`). At hex distance `d` (`grid_utils::hex_distance_wrapped`, wrap from `SimulationConfig.map_topology.wrap_horizontal`) the value is `1 − d / (R + 1)` for `d <= R`, else `0`. Heritage, the people's `SedentarizationScore` (`0..100`, absent `0`), multiplies it by `1 + near_home_gain × score / 100`, the term clamped to `1`. A city is several ward bands, each radiating on its own: there is no city case |
| **reach** | `1` on every hex of the ancestors' reach region of each resident band holding a `belief_anchor`: `WalkReach::belief_region`, the same call the snapshot's `belief_reach` makes, built from the same `WalkReach::for_people` inputs. Direct region only, no kin relay. Anchors are de-duplicated per people before the search, which is the same union |
| **use** | `1` on each hex the people works or has built on: the tile of every `LaborAllocation` row of its bands that has staffed hands (`workers > 0`; a row held at zero by a cut or a need row is not work) — `Forage`, `Extract`, `Tile`, and a `Hunt` row reads the herd's current tile in `HerdRegistry` — every `WorkParty.position` of its rows (counted whatever the row's headcount), every `ForagePatch` it owns (`owner`: a tended patch or a Field) on the patch's tile, every `Herd` it owns (`owner`: a tamed or penned herd) on the herd's `current_pos`, every `TileImprovementRegistry` entry of its faction, and every `RoadRegistry` road whose `keeper` is the people's. Wild patches and herds have no owner and do not count. A road nobody keeps is transit and does not count |
| **force** | A `Unit` of the people with `holds_soldiers()` and `stands_at() == Some(band)`: `1` on that band's tile, `neighbor_share` on its six neighbours (`hex_neighbors_wrapped`). A marching unit or one walking to a new station has no `stands_at` and counts for nothing |
| **watch** | `1` on every hex within distance `1` of where the people stands: each resident band's tile and each work party's position. It is not the visibility ledger's sight range: sight further out does not count |

Depots, caches, relay posts and checkpoints add to **use** and **force** when they exist, and
watchtowers to **watch**; none is read yet because none is built.

## Derived, and why it is not saved

`ControlMap` (`by_faction: BTreeMap<FactionId, Vec<f32>>`, row-major `y × width + x`) is rebuilt
whole by `advance_control` in `TurnStage::Visibility` every turn, after the chain that settles sight
and sites, and is listed as derived in `tests/sim_state_coverage.rs`. Nothing steers by it and nothing
publishes it, so a restored world loses nothing. **The moment a frame publishes control, a load
publishes its first frame with no turn in between** (`checkpoints.md` -> "A save load reads the world
with no turn in between"); a publisher must therefore rebuild the map on load or carry it in
`SimState`, and `sim_state_coverage.rs` must move it out of the derived table.

`control_grid` is the pure function from `PeopleStanding` (plain inputs) to one people's grid;
`advance_control` only gathers those inputs and calls it, so the formula is tested without a world.

## Config files

| File | Purpose |
|---|---|
| `src/data/control_config.json` | Every number of the formula (strict: every field required, unknown keys refused, no hand `Default`; all finite). Loader `control_config.rs`, env override `CONTROL_CONFIG_PATH`; stageable in the Workbench as the `control` kind (proto `CONFIG_OVERRIDE_KIND_CONTROL = 17`), each lever a row in `tuning_manifest.json`. All values are OPENING VALUES and PLAYTEST DIALS |
| | `weights.presence` **0.5**, `weights.reach` **0.25**, `weights.use` **0.25**, `weights.force` **0.25**, `weights.watch` **0.1**: each `>= 0`; they are not required to sum to `1`, the sum is clamped |
| | `presence.base_radius` **2.0** (`>= 0`), `presence.radius_per_person` **0.04** (`>= 0`), `presence.max_radius` **10.0** (`>= base_radius`): hexes |
| | `heritage.near_home_gain` **0.5** (`>= 0`): the multiplier added to presence at a full-score Heritage |
| | `influence.radius_bonus` **3.0** (`>= 0`): hexes of presence radius a full-score Influence adds |
| | `force.neighbor_share` **0.5** (`[0, 1]`): the share of a stationed unit's hold on its camp's six neighbours |

Tests: `core_sim/tests/control.rs`.
