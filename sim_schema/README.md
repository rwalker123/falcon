# sim_schema

Pure data contracts for the Shadow-Scale simulation stack. This crate defines
snapshots, deltas, axis bias payloads, and generation metadata. It is consumed
by both the runtime (`sim_runtime`, `core_sim`) and tooling (the Godot thin
client plus external consumers) and purposely avoids Bevy or other heavy
dependencies.

## Module map

The crate is partitioned along the **same ten domain sections `schemas/snapshot.fbs`
uses**, so each feature arc appends into its own file instead of colliding in one
6k-line module. `src/lib.rs` is module declarations plus glob re-exports, so every
item is still reachable as `sim_schema::Foo` — consumers never name a submodule.

| Path | Contents |
|---|---|
| `src/state/map.rs` | `TileState`, `TerrainType`/`TerrainTags`/`TerrainSample`, `MountainKind`, terrain & elevation overlays, `ClimateBandsState`, `TemperatureSurvivabilityState`, `StartMarkerState`, `RiverClass`/`RiverChannel`, `ScalarRasterState`/`FloatRasterState` |
| `src/state/economy.rs` | faction inventories, `KnownTechFragment` (the logistics/trade-link states were demolished in arc #527 — `docs/plan_contact_and_logistics.md` §As-built; their `.fbs` tables were deleted from the schema) |
| `src/state/population.rs` | cohorts, demographics, generations, labor assignments, harvest/scout tasks, stockpiles |
| `src/state/subsistence.rs` | herds + herd telemetry, forage/graze registries, forage patches, food modules, sedentarization, intensification knowledge, `GRAZE_PHASE_*` |
| `src/state/knowledge.rs` | the leak ledger + countermeasures/infiltrations/modifiers, knowledge timeline & metrics, great discoveries, discovered sites |
| `src/state/governance.rs` | power nodes/incidents/telemetry, corruption ledger, crisis gauges + overlay |
| `src/state/culture.rs` | culture layers/traits/tensions, influential individuals, influence domains, sentiment telemetry |
| `src/state/campaign.rs` | campaign profiles, command events, victory, the viewer's own faction policies (Hospitality), and the whole Telling family (beats, voice, forks, stance) |
| `src/state/connections.rs` | `ConnectionState` — the directed band-to-band tie contact leaves behind (arc #527, `docs/plan_contact_and_logistics.md` §Q2). Deliberately carries **no** faction column and no rider vocabulary: faction is a property of the endpoints, and logistics/culture/knowledge each own their own state |
| `src/state/treaties.rs` | `TreatyState` / `TreatyTermsState` / `TreatyBundleState` / `StandingLinkState` — the treaties the viewer's people is party to (the other people, road rights, hospitality, agreed-trade bundles as two unrated goods lists each, the turn formed) and the standing links between its bands and other peoples' bands it knows (`docs/plan_early_diplomacy.md` §3, issue #233), viewer-scoped. `TreatyTermsState` also rides a treaty proposal (`DealingState.treaty` + `carrier`) and an envoy party's errand (`PopulationCohortState.envoyTerms`); `FactionPolicyState.hospitalityOverrides` carries the viewer's per-people Hospitality overrides |
| `src/state/dealings.rs` | `DealingState` / `DealingGoodsState` — the pending offers, proposals and counters between peoples (issue #233, `docs/plan_early_diplomacy.md` §1), viewer-scoped: addressed to the viewer's people or sent by them. A goods list is the shipment's own representation (food, hay, material batches with their readings), never a summed value; a proposal's or counter's legs are the same shape with unrated material rows, and the row names the shipper band and the party's workers |
| `src/state/goodwill.rs` | `GoodwillState` / `GoodwillCutsState` — what other peoples are known to think of the viewer's people (issue #233, `docs/plan_early_diplomacy.md` §2): the opinion as per-source components plus their total and the turn it was observed, and the word cuts published once; and the viewer's **own** live opinion of each other people (`own_goodwill`, `reportedTurn` the current tick) beside the carried-news rows, each row also carrying the people's word of that pair (`wordKept`, `wordBroken`, `wordUnpaid`, `wordTotal`) and the cuts the word cuts (`wordDoubtedBelow`, `wordTrustedAbove`) |
| `src/world.rs` | the deliberately **flat** `WorldSnapshot`/`WorldDelta`, `SnapshotHeader`, `hash_snapshot`, `MapExport`, and the **JSON** codecs (`encode_/decode_snapshot_json`, `_delta_json` — the only pair here with both directions; `MapExport` rides JSON too). **There is no bincode codec** — `finalize`/`hash_snapshot` call `bincode::serialize` inline purely to get bytes to hash, and nothing anywhere bincode-*decodes* these structs: the bincode snapshot socket was retired in #388, and the frames were never decodable anyway (`skip_serializing_if` omits fields a non-self-describing format still expects back) |
| `src/codec/mod.rs` | `encode_snapshot_flatbuffer`/`encode_delta_flatbuffer` and their inverses `decode_snapshot_flatbuffer`/`decode_delta_flatbuffer`/`decode_frame_flatbuffer` (→ `FramePayload`, errors as `DecodeError`), the `build_*_flatbuffer` / `decode_*_table` envelope assembly, and helpers shared by two or more sections in both directions (`create_scalar_raster`/`decode_scalar_raster`, `create_float_raster`/`decode_float_raster`, `create_known_fragments`/`decode_known_fragments`, the `map_rows`/`decode_rows` vocabulary). Its `round_trip_tests` are the decoder's definition of done: the saturated fixture must survive encode → decode → encode byte for byte |
| `src/codec/<section>.rs` | that section's `serialize_<section>_section` + `_delta` **and** `decode_<section>_section` + `_delta`, plus the `create_*`/`to_fb_*` helpers and their `decode_*`/`to_state_*` inverses, side by side so a field is added in one file for both directions. Every decoded struct is an **exhaustive** literal (no `..Default::default()`), so an appended field fails to compile until decoded; an unknown enum discriminant is a `DecodeError`, never a default. `vision` is codec-only — its state is the rasters in `state/map.rs` |
| `src/apply_delta.rs` | `WorldSnapshot::apply_delta` / `ApplyDeltaError` — the consumer of `core_sim`'s three diff shapes (`diff_indexed` → upsert-by-key then sweep `removed_*`, `diff_whole` → `Some` replaces and `Some(empty)` clears, `diff_appended` → append by new `seq` then trim by tick window), gated on `base_frame_seq`/`world_epoch`, destructuring the delta exhaustively so a new field has to be given a rule. `core_sim/tests/apply_delta_producer.rs` proves it against the shipped publication path |
| `src/fixture.rs` | `saturated_snapshot()` — the one `WorldSnapshot` with every section, repeated field and scalar leaf populated. Consumed by this crate's codec round trip **and** by `cargo xtask decode-fixture` for the Godot decode guard; `assert_no_empty_arrays` refuses to build it with an unseeded `Vec`, which is what makes "every section is covered" a checked claim rather than a hope |

**The rule when you add a snapshot field:** append it to your section's
`state/` file *and* that section's `codec/` file — serializer **and** decoder, which
the exhaustive decode literal will insist on (and to your section table in
`schemas/snapshot.fbs`, where a new field goes at the END of its table — see
"Field order and retiring a field" below). If it is a `Vec`, seed it in `fixture.rs` or the fixture refuses to
build. Nothing else should need to change. If a codec helper gains a second
section as a consumer, hoist it to `codec/mod.rs` rather than duplicating it.

**Then run `cargo xtask decode-guard`** — "nothing else should need to change" is
true of *this* crate, but a field the client never decodes is invisible from here,
and the Godot decoder has silently dropped an appended field six times (see
`clients/godot_thin_client/CLAUDE.md` → Native Extension). The guard decodes a
synthetic snapshot in which every section is populated and diffs the resulting
dictionary against a golden; your new field should show up as a new line whose
value is its own wire path. Two things will stop you first if you skip it: a new
**repeated** field fails the fixture build until it is seeded, and a field added to
one of the state structs without a `Default` fails to compile
(`src/fixture.rs` holds exhaustive literals for those on purpose, and every decoder
literal in `codec/` is exhaustive for the same reason).

## Each string is written once per frame

Every codec writes a string through `FbBuilder::shared_string` (`src/codec/mod.rs`), never the
builder's own `create_string`. `FbBuilder` is a newtype over `FlatBufferBuilder` (reached through
`Deref`, so generated `create` functions take it unchanged) that hands every repeat of a string the
offset of its first copy. A frame names the same few hundred strings tens of thousands of times: each
forage patch's composition repeats its plants' species, display name and role, and every rung quote
its `branch:id` key. Writing each occurrence made the `war_city_playtest` full frame 3.53 MB; one copy
per string makes it 2.56 MB, and a turn's delta 15% smaller. A shared string is an ordinary string
offset, so the wire and every decoder are unchanged.

**Why not FlatBuffers' own `create_shared_string`:** its pool is a sorted `Vec` searched by comparing
bytes in the buffer and grown by insertion. Measured in release on that frame, it made the full
encode ~35% slower (6.0 to 8.1 ms) and the per-turn delta ~30% slower (0.88 to 1.15 ms). The hash map
in `FbBuilder` costs about 5% on either encode (6.0 to ~6.2 ms full, 0.88 to ~0.93 ms delta), the
same size as run-to-run noise on the machine measured.

`core_sim/tests/snapshot_frame_size.rs` holds the full frame under a byte ceiling and checks that it
decodes and re-encodes to the same bytes.

## Field order and retiring a field

**A new field is appended at the end of its table.** FlatBuffers assigns a field's vtable slot by
declaration order, so a field inserted mid-table re-seats every field after it, and two branches
that both appended to one table do not merge order-free — keep each append contiguous and
resolve such a merge by hand.

**A retired field is DELETED from `snapshot.fbs`, never kept as a `(deprecated)` slot.** Deleting
it shifts every later field's slot, and that is safe here for one reason: nothing has shipped. There
are no saves or external clients holding an old vtable, and every reader — `core_sim`, the client's
native extension, `sim_ai` — regenerates its bindings from this one schema at build time. Delete the
field together with the comment that explained it, and let the compiler find any straggler (a
deleted field has no accessor and no `Args` member, so a leftover reader or writer fails to build).

**The one hazard is a STALE BUILD.** A binary built against the old schema reading frames from one
built against the new misreads every shifted field silently rather than failing. After a schema
change, rebuild both halves — the sim and the native extension (`cargo xtask decode-guard` rebuilds
the extension and proves the decode path against the golden).

## Terrain Overlay Channel
- `WorldSnapshot` now carries a `terrainOverlay` table (width, height, packed
  samples of `TerrainType` + `TerrainTags`).
- `WorldDelta` mirrors the same table whenever the raster changes so clients can
  redraw map biomes without re-deriving from component state.
- Consumers should prefer the overlay for large renders while keeping tile-level
  data for debugging.

## Map Export (offline inspection & test fixtures)

`MapExport` bundles a full `WorldSnapshot` with the resolved worldgen `seed`,
`preset`, and grid `width`/`height` so a running game's exact map can be dumped
to a single self-describing JSON file — reproducible and inspectable offline.

- Written by the server's `export_map` command (see `core_sim` server) into the
  gitignored `exports/` scratch dir; the Godot Terrain tab has an **Export Map**
  button that triggers it.
- Round-trip helpers: `encode_map_export_json` / `decode_map_export_json`.
  `MapExport::from_snapshot` derives `width`/`height` from the terrain overlay so
  they can never desync from the sample buffer.
- `MapExport::tile_at(x, y)` resolves a terrain sample by **row-major `(x, y)`** —
  the same coordinate the Godot inspector shows as `@x,y` — so tests (and agents)
  can reference a hex by coordinate. See `integration_tests/tests/map_fixture.rs`
  for the round-trip + per-hex assertion pattern.

## Pending Culture Payload Additions

To stay ahead of the culture subsystem work, the FlatBuffers schema will pick up
new enums and tables so downstream code can rely on stable contracts:

- `CultureLayerScope` (Global/Regional/Local) and `CultureTensionKind`
  (DriftWarning/AssimilationPush/SchismRisk) describe layer granularity and
  forecast buckets.
- `CultureTraitAxis` enumerates the 15 culture axes captured in the game manual
  (passive↔aggressive, open↔closed, … , pluralistic↔monocultural). Tooling can
  drive overlays without hard-coded strings.
- `CultureLayerState` carries the layer's topology (id/owner/parent/scope); its
  trait vector and divergence metrics stay sim-side and do not cross the wire.
- `CultureTensionState` records pending drift events surfaced to the Cultural
  Inspector (layer id, scope, severity, timer, tension kind).
- `WorldSnapshot`/`WorldDelta` will export `cultureLayers`,
  `removedCultureLayers`, and `cultureTensions` sequences once the schema change
  lands.

These definitions live in `schemas/snapshot.fbs`; once merged, regenerate the
bindings via `make flatbuffers` (or the `shadow_scale_flatbuffers` helper) so
`sim_runtime`, `core_sim`, and client crates pick up the new payloads.
