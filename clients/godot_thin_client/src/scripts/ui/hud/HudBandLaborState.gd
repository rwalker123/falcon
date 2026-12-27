class_name HudBandLaborState
extends RefCounted

## "The digested per-snapshot player world + the optimistic overlay" — the player-faction bands and
## expeditions captured each snapshot, the herds / forage-patch / food-module lookups the labor UI
## reads, the grid scalars for hex math, the losing-population diff, and the optimistic pending-labor
## overlay. Pure DATA: it never holds a scene node or a `%Name` lookup — the derived READS over those
## tables (`find_world_herd`, `food_module_icon`, `band_parties`/`band_party_workers`,
## `effective_role_workers`) live here too, because a pure filter of the model's own tables IS the
## model's remit; keeping them on the HUD is what made the band zone reach into the parties zone.
## `changed(reason)` is emitted on snapshot ingest and on a pending mutation; nothing consumes it yet
## (Phase 0 emits, Phase 2+ subscribes).
##
## Dictionaries/Arrays are returned BY REFERENCE from the read accessors, matching the HUD's existing
## in-place-read behaviour — callers must NOT assume a copy.

signal changed(reason: StringName)

# The pending-key labor vocabulary. Mirrors `SourceForecast.LABOR_KIND_FORAGE` / `LABOR_KIND_HUNT` (the
# command-side names); a forage source keys by tile, a hunt source by herd, every other role (scout /
# warrior) is one band-wide slot keyed by its own kind.
const LABOR_KIND_FORAGE := "forage"
const LABOR_KIND_HUNT := "hunt"

# **THE HARVEST AXIS IS A NUMBER NOW, so there is no option list to be per-kind.** The per-kind lists
# went with issue #442 (the build verbs left `policy` for their own axis); the four-stance list they
# collapsed into went with the harvest-floor arc, which replaced the stance with an escapement floor
# in `0.0..=1.0`. `DEFAULT_HARVEST_FLOOR` aliases SourceForecast's for the reason its predecessor did:
# the value lives in exactly one place.
const DEFAULT_HARVEST_FLOOR := SourceForecast.DEFAULT_HARVEST_FLOOR

# `home_band_entity` on a cohort no band detached — the decoder's own "0 for a normal band".
const NO_HOME_BAND_ENTITY := 0

# The tile a cohort stands on when the snapshot did not state one. **The party's and the home band's
# sentinels DIFFER on purpose**: `party_cancels_in_camp` compares the two positions, and one shared
# sentinel would make two silent absences read as "standing in the same camp".
const PARTY_POSITION_UNKNOWN := -1
const HOME_POSITION_UNKNOWN := -2

# The food-module `kind` that marks a HUNTING site rather than a gathering one — the split
# `FoodIcons.for_site` needs to pick a quarry glyph over a forage sprig. Lives here with
# `food_module_icon`, its only reader.
const FOOD_SITE_KIND_GAME_TRAIL := "game_trail"

# Every player-faction resident band from the latest snapshot (roster order; first == `_player_band`).
var _player_bands: Array = []
# The single player band (first player-faction cohort) — assign/move/clear-all target it.
var _player_band: Dictionary = {}
# The band currently shown in the dockable Band/City panel; persists across selection changes and
# re-resolves by entity each snapshot.
var _panel_band: Dictionary = {}
# The player-faction expedition cohorts (detached scout, denial and trade parties) captured each snapshot.
var _player_expeditions: Array = []
# Every herd in the snapshot — the live position + label source for hunted-herd rows (herds migrate).
var _world_herds: Array = []
## The sighted armies (`army.sighted`), kept only to NAME the army a recon party follows.
var _sighted: Array = []
# The viewer's CONTACT TIES (arc #527), whole-section replaced each snapshot that carries them. One
# DIRECTED row per edge — `observer_band_id` knows `subject_band_id` — already filtered sim-side to
# this faction's observers, so nothing here re-filters and nothing here asks about faction: faction
# is a property of the endpoint and never a column on the row.
var _connections: Array = []
# EARLY DIPLOMACY (#233) -- the three viewer-scoped sections, each a whole-section replace. The pending
# dealings (offers, proposals, counters, treaty proposals), the goodwill rows + word cuts, and the
# treaties in force + the standing links the sim published. Held verbatim: nothing here derives a link,
# a cut or a turns-left, because each is the sim's to say.
var _dealings: Array = []
var _goodwill: Dictionary = {}
var _treaties: Dictionary = {}
# The viewer's people's TRADE HISTORY (`trade_history`), oldest first, a whole-section replace: one
# record per trade from this people's point of view. Held verbatim, like the three above.
var _trade_history: Array = []
var _material_ids: Array = []
# Optimistic pending labor per band entity: {turn, assign:{key->{...}}, move:{x,y}} (see the HUD).
var _pending_labor: Dictionary = {}
# The authoritative snapshot turn (header tick) — reconciles pending against the server's processing.
var _current_turn: int = -1
# Map grid geometry: the dimensions AND the horizontal-wrap flag, all three arriving together on the
# snapshot `grid` key. Wrap lives here beside the width it is meaningless without — every wrap-aware
# hex distance needs the pair, so splitting them left the HUD threading one from a member and the
# other from this model.
var _grid_width: int = 0
var _grid_height: int = 0
var _wrap_horizontal: bool = false
# Previous per-band size (entity -> size) so a shrink is detectable across snapshots.
var _prev_band_sizes: Dictionary = {}
# Snapshot forage patches keyed by tile (the Current-actions Forage row's max-useful forecast source).
var _forage_patch_lookup: Dictionary = {}
# Snapshot food modules keyed by tile (a Forage row's resource glyph, matching the map marker).
var _food_module_by_tile: Dictionary = {}
# ---- THE KIT ROSTER (`docs/plan_denial_raid.md`) --------------------------------------------------
# The world's kit roster in `equipment.json` order, and the kit each verb uses when the player names
# none. WORLD-level data rather than band-level: one roster serves every band and every sheet, so it
# sits beside the grid scalars rather than being re-read per compose. The ORDER is the wire's and is
# preserved — `equipment.json` authors the null choice (`none`) last, which is what puts it at the
# bottom of every picker without this model knowing which entry is null.
var _kits: Array = []
var _default_hunt_kit_id: String = KitRoster.NO_KIT_ID
var _default_forage_kit_id: String = KitRoster.NO_KIT_ID
# The Scout's default (the wayfinding kit). The Warrior has no kit.
var _default_scout_kit_id: String = KitRoster.NO_KIT_ID
# The RANGING party's default — the `expedition` job's, which the two provisioned missions launch on.
# Its own field beside the four because one kit arms both of the ways a detached party feeds itself;
# see `KitRoster.JOB_EXPEDITION`.
var _default_expedition_kit_id: String = KitRoster.NO_KIT_ID
# The DEPOSIT crews' default — `SubsistenceSection.defaultExtractKitId`.
var _default_extract_kit_id: String = KitRoster.NO_KIT_ID

# ---- Read accessors (backing value returned by reference — no deep copy) --------------------------

func player_bands() -> Array:
	return _player_bands

func player_band() -> Dictionary:
	return _player_band

func panel_band() -> Dictionary:
	return _panel_band

func player_expeditions() -> Array:
	return _player_expeditions

func set_sighted(list: Array) -> void:
	_sighted = list

func sighted() -> Array:
	return _sighted

## The name the player knows for the camp at `tile`: the foreign band standing there, `""` when none is known.
func camp_name_at(tile: Vector2i) -> String:
	for known_variant in known_foreign_bands():
		var known: Dictionary = known_variant
		if known.get("tile", Vector2i(-1, -1)) == tile:
			return String(known.get("label", ""))
	return ""

## The name of the sighted army (or enemy recon party) under `unit`, "" when it is not on the list.
func sighted_army_name(unit: int) -> String:
	for army in _sighted:
		if army is Dictionary and int(army.get("unit", 0)) == unit:
			return String(army.get("unit_name", ""))
	return ""

func world_herds() -> Array:
	return _world_herds

func pending_labor() -> Dictionary:
	return _pending_labor

func current_turn() -> int:
	return _current_turn

func grid_width() -> int:
	return _grid_width

func grid_height() -> int:
	return _grid_height

## Does the map wrap east-west? Fed to `SourceForecast.hex_distance_wrapped` beside `grid_width()`.
func wrap_horizontal() -> bool:
	return _wrap_horizontal

func prev_band_sizes() -> Dictionary:
	return _prev_band_sizes

func forage_patch_lookup() -> Dictionary:
	return _forage_patch_lookup

func food_module_by_tile() -> Dictionary:
	return _food_module_by_tile

## The world's kit roster, in wire order.
func kits() -> Array:
	return _kits

## The kit a verb uses when the player names none — the token the command builders OMIT for, so a
## composition that never touched the picker emits the line it emitted before the picker existed.
## `""` for a job the wire has not named a default for.
func default_kit_id(job: String) -> String:
	match job:
		KitRoster.JOB_FORAGE:
			return _default_forage_kit_id
		KitRoster.JOB_SCOUT:
			return _default_scout_kit_id
		KitRoster.JOB_EXPEDITION:
			return _default_expedition_kit_id
		KitRoster.JOB_EXTRACT:
			# **THE JOB-LEVEL FALLBACK, THE WIRE'S `defaultExtractKitId`.** The extract default is
			# PER WORKING first (issue #663): each `deposits` row publishes its own `default_kit_id`,
			# which follows the rung the working holds (`sledding` on deadfall and gathering,
			# `woodcutting` on felling and coppice, `stonework` on a quarry), and the deposit sheet and
			# `Hud._emit_assign_labor` read off the SOURCE through `KitRoster.default_kit_for` — the
			# hunt's herd-first precedence, with this as the fallback behind a working that states
			# none. Stated rather than reached by fall-through, for the builders arm's reason below.
			return _default_extract_kit_id
		KitRoster.JOB_BUILDERS:
			return KitRoster.NO_KIT_ID
		_:
			return _default_hunt_kit_id

# ---- Snapshot lookups (derived reads over the ingested tables) -----------------------------------

## The snapshot herd with this id, wherever it is on the map; {} when unknown. Herds MIGRATE every
## turn, so `_world_herds` — not a hunt assignment's launch-time `target_x/target_y` — is the
## authority on where a hunted herd IS. Mirrors `MapView._herd_by_id` (the hunted-herd ring's resolver).
func find_world_herd(herd_id: String) -> Dictionary:
	if herd_id == "":
		return {}
	for herd in _world_herds:
		if herd is Dictionary and String((herd as Dictionary).get("id", "")) == herd_id:
			return herd
	return {}

## The herd a raiding party is bound to, resolved from the live telemetry; {} for a scout party, a
## party whose target was lost/replaced, or an unknown id. The stateless detail layer takes this as a
## PARAMETER (`DetailFormat.expedition_row_tooltip`), so the id → herd step lives here rather than
## being spelled at each of its call sites.
func expedition_target_herd(exp: Dictionary) -> Dictionary:
	return find_world_herd(String(exp.get("expedition_target_herd", "")).strip_edges())

## **The species name a PARTY declares for the herd `herd_id`** — "" when no live party is bound to it.
##
## The sim resolves this at launch and carries it on the party for the party's whole life
## (`expeditionTargetSpecies`), so it answers for a target that has left `_world_herds` entirely: herd
## telemetry is fog-filtered to hexes the player can see right now and pruned at local extinction, and
## a detached party is not a vision source — so a raiding party's own quarry routinely goes dark while
## the party is still bound to it, and the id was all the HUD had left to render (issue #378).
##
## **A pure filter of `_player_expeditions`, NOT a cache of herd names.** It holds nothing and remembers
## nothing: the parties array is replaced wholesale each snapshot, so this can only ever answer for a
## herd some live party is hunting *now*, and it goes quiet the moment that party folds back. A
## last-seen-name cache would answer for herds nobody is bound to any more and would go stale unnoticed.
func expedition_target_label(herd_id: String) -> String:
	if herd_id == "":
		return ""
	for party in _player_expeditions:
		if not (party is Dictionary):
			continue
		var exp := party as Dictionary
		if String(exp.get("expedition_target_herd", "")).strip_edges() != herd_id:
			continue
		var species := String(exp.get("expedition_target_species", "")).strip_edges()
		if species != "":
			return species
	return ""

## The resource glyph for the food module on (x, y) — the same icon `MapView._draw_food_site` draws
## there. "" when the tile has no known module (undiscovered), so the row renders bare rather than
## with a misleading fallback sprig.
func food_module_icon(x: int, y: int) -> String:
	var site: Variant = _food_module_by_tile.get(Vector2i(x, y), null)
	if not (site is Dictionary):
		return ""
	var module_key := String((site as Dictionary).get("module", ""))
	var is_hunt := String((site as Dictionary).get("kind", "")) == FOOD_SITE_KIND_GAME_TRAIL
	return FoodIcons.for_site(module_key, is_hunt, int((site as Dictionary).get("terrain_id", -1)))

## The bundled SPRITE for the food module on (x, y) — the art twin of `food_module_icon`, and the
## same art `MapView`'s marker draws there. `null` when the tile has no known module or the site's art
## key has no PNG, which is the caller's cue to fall back to the emoji (`HudWidgets.build_marker_icon`
## makes that choice).
##
## It lives here, beside its emoji twin, so the module / is-hunt / terrain triple is resolved ONCE:
## split across two files the sprite and the glyph could come to disagree about which site this is,
## which is the exact failure `FoodIcons.site_key_for` was factored out to prevent one layer down.
func food_module_sprite(x: int, y: int) -> Texture2D:
	var site: Variant = _food_module_by_tile.get(Vector2i(x, y), null)
	if not (site is Dictionary):
		return null
	var module_key := String((site as Dictionary).get("module", ""))
	var is_hunt := String((site as Dictionary).get("kind", "")) == FOOD_SITE_KIND_GAME_TRAIL
	return SiteSprites.for_site(module_key, is_hunt, int((site as Dictionary).get("terrain_id", -1)))

## The player expeditions this band detached (grouped by `home_band_entity`) — the parties zone's row
## set and the Workforce bar's Parties segment both read it, so the two can never disagree about which
## parties belong to the band.
func band_parties(band: Dictionary) -> Array:
	var band_entity := int(band.get("entity", -1))
	var rows: Array = []
	for exp_variant in _player_expeditions:
		if exp_variant is Dictionary and int((exp_variant as Dictionary).get("home_band_entity", 0)) == band_entity:
			rows.append(exp_variant)
	return rows

## **A SHIPMENT IS THE TRADE TAB'S, END TO END.** Whether a party is one is this ONE predicate, and every
## reader that lists or counts the band's parties for the PARTIES zone (its rows, its head's counts, its
## badge, the faction page's twin) goes through `band_zone_parties` / `faction_zone_parties` rather than
## testing the mission itself. Scouts, work parties and ENVOYS are not trade parties and stay.
static func is_trade_party(exp: Dictionary) -> bool:
	return String(exp.get("expedition_mission", "")).strip_edges().to_lower() \
		== HudExpeditionVocab.EXPEDITION_MISSION_TRADE

## The parties the PARTIES zone lists for `band`: every out-party but its shipments. (`band_parties` stays
## the whole set: the Workforce bar's `away` clause counts every worker who is out, shipments included,
## since those hands really are gone from the band.)
func band_zone_parties(band: Dictionary) -> Array:
	return band_parties(band).filter(func(exp: Dictionary) -> bool: return not is_trade_party(exp))

## Workers out with the parties `band_zone_parties` lists -- the Parties head's `N workers`.
func band_zone_party_workers(band: Dictionary) -> int:
	var total := 0
	for exp in band_zone_parties(band):
		total += int((exp as Dictionary).get("size", 0))
	return total

## The faction page's Parties zone: every player party but its shipments.
func faction_zone_parties() -> Array:
	return _player_expeditions.filter(
		func(exp: Variant) -> bool: return exp is Dictionary and not is_trade_party(exp))

## **THE TRADE PARTY STANDING IN A CAMP ON A PENDING DEALING**, or `{}`. The dealing names it:
## `party_band` is the waiting party's band id, equal to that party's cohort `band_id`, and `0` when no
## party carries the dealing. Two parties camped on one pair of bands therefore each answer for their own
## dealing.
func party_for_dealing(dealing: Dictionary) -> Dictionary:
	var party_band := int(dealing.get("party_band", HudConst.NO_BAND_ID))
	if party_band == HudConst.NO_BAND_ID:
		return {}
	for exp_variant in _player_expeditions:
		if exp_variant is Dictionary and is_trade_party(exp_variant) \
				and int((exp_variant as Dictionary).get("band_id", HudConst.NO_BAND_ID)) == party_band:
			return exp_variant
	return {}

## Is this trade party shown by a dealing's row (so the Trade tab must not list it a second time)?
func party_stands_on_a_dealing(exp: Dictionary) -> bool:
	for dealing_variant in _dealings:
		if dealing_variant is Dictionary \
				and int(party_for_dealing(dealing_variant).get("entity", -1)) == int(exp.get("entity", -2)):
			return true
	return false

## **THE TRADE TAB'S `On the road` SET**: this band's shipments that no dealing row stands for -- heading
## out, coming home, or standing in a camp with no pending dealing behind them.
func band_road_parties(band: Dictionary) -> Array:
	return band_parties(band).filter(func(exp: Dictionary) -> bool:
		return is_trade_party(exp) and not party_stands_on_a_dealing(exp))

## **WOULD RECALLING THIS PARTY CANCEL IT ON THE SPOT?** The client-side reading of the sim's
## `cancel_party_standing_in_camp`: a party standing in its home band's camp with no map report owed is
## folded back by `handle_recall_expedition` the instant the command lands, so the order is a CANCEL of
## something that never took effect rather than an errand home. `false` = the ordinary recall, which
## walks the party back over turns.
##
## **THE FOUR TERMS ARE THE SIM'S, MATCHED EXACTLY.** A looser client test — say "the phase is hunting
## and it carries nothing" — would print *Cancel* over a party that really does walk home, which is the
## same lie the wrong way round. In particular: co-location is EXACT, never comm range (the sim folds a
## `Returning` party back within 2 tiles, but doing that on a recall would teleport workers home rather
## than cancel an order); and the pack is NOT a term (a full larder does not force a round trip).
##
## Every single-party recall surface reads this one function — the parties row ✕, the parties inspector
## link, the Occupants drawer's button — so the verb they show and the confirm they raise cannot
## disagree about what the sim will do. Lives on this model because it is a question about the snapshot
## (the party, and the home band it is grouped under), not about any one panel.
func party_cancels_in_camp(exp: Dictionary) -> bool:
	if not bool(exp.get("is_expedition", false)):
		return false
	# "Nothing to deliver" is about the MAP, not the pack: flushing `pending_reveal` to the faction map
	# is the one thing an out-of-band fold-back cannot do, so it is what gates the sim. The decoder
	# projects the wire's coordinate pair to this count for exactly this question.
	if int(exp.get("pending_reveal_count", 0)) > 0:
		return false
	var home := player_band_by_entity(int(exp.get("home_band_entity", NO_HOME_BAND_ENTITY)))
	if home.is_empty():
		return false
	# Absent coordinates on either side must not read as a match, so the two defaults DIFFER — a party
	# whose position the snapshot never stated is in no camp.
	var party_x := int(exp.get("current_x", PARTY_POSITION_UNKNOWN))
	var party_y := int(exp.get("current_y", PARTY_POSITION_UNKNOWN))
	var home_x := int(home.get("current_x", HOME_POSITION_UNKNOWN))
	var home_y := int(home.get("current_y", HOME_POSITION_UNKNOWN))
	return party_x == home_x and party_y == home_y

## **THE PARTY THIS BAND HAS POSTED WITH (OR IS WALKING TO) `host_band_id`**, or `{}` — a station party
## (issue #774) whose `expedition_destination_band` is the host, outbound or stationed. A party that is
## already returning does not count: the post is over. One post per host per band is the offer the
## client makes, so this is a lookup, not a sum.
func station_party_for_host(band_id: int, host_band_id: int) -> Dictionary:
	var band := player_band_by_band_id(band_id)
	if band.is_empty():
		return {}
	for exp_variant in band_parties(band):
		var exp: Dictionary = exp_variant
		if String(exp.get("expedition_mission", "")) != HudExpeditionVocab.EXPEDITION_MISSION_STATION:
			continue
		var phase := String(exp.get("expedition_phase", ""))
		if phase != HudExpeditionVocab.EXPEDITION_PHASE_OUTBOUND \
				and phase != HudExpeditionVocab.EXPEDITION_PHASE_STATIONED:
			continue
		if int(exp.get("expedition_destination_band", HudConst.NO_BAND_ID)) == host_band_id:
			return exp
	return {}

## Workers currently out with this band's parties — the Workforce bar's Parties segment.
func band_party_workers(band: Dictionary) -> int:
	var total := 0
	for exp in band_parties(band):
		total += int((exp as Dictionary).get("size", 0))
	return total

# ---- Snapshot ingest / mutators (emit `changed`) -------------------------------------------------

func set_turn(turn: int) -> void:
	_current_turn = turn
	changed.emit(&"turn")

func set_grid(width: int, height: int, wrap_horizontal_flag: bool) -> void:
	_grid_width = width
	_grid_height = height
	_wrap_horizontal = wrap_horizontal_flag
	changed.emit(&"grid")

func set_world_herds(herds: Array) -> void:
	_world_herds = herds
	WarnSourceNames.update(herds)
	changed.emit(&"world_herds")

## Ingest the viewer's contact ties. A whole-section replace, like the herd list above: the sim
## re-sends the vector whenever any edge moves and omits it otherwise, so a non-Array is ignored and
## the last value stands (`set_kit_roster`'s rule) — a delta that carried no ties means "unchanged",
## never "you have forgotten everyone".
func set_connections(connections_variant: Variant) -> void:
	if not (connections_variant is Array):
		return
	_connections = connections_variant
	changed.emit(&"connections")

func connections() -> Array:
	return _connections

## Ingest the viewer's PENDING DEALINGS (`dealings` -- early diplomacy). A whole-section replace: a
## non-Array is ignored and the last value stands, and an EMPTY Array means "nothing is pending now".
func set_dealings(dealings_variant: Variant) -> void:
	if not (dealings_variant is Array):
		return
	_dealings = dealings_variant
	changed.emit(&"dealings")

func dealings() -> Array:
	return _dealings

## Ingest the viewer's TRADE HISTORY (`trade_history`). A whole-section replace: a non-Array is ignored
## and the last value stands, and an EMPTY Array means "no records now".
func set_trade_history(history_variant: Variant) -> void:
	if not (history_variant is Array):
		return
	_trade_history = history_variant
	changed.emit(&"trade_history")

func trade_history() -> Array:
	return _trade_history

## **THE RECORDS THIS BAND TOOK PART IN, NEWEST FIRST** -- rows whose `own_band` is the band, plus the
## same-people rows (`other_faction` is the viewer's own, a shipment between two of its bands writes ONE
## record) whose `other_band` is the band. The sim publishes oldest first and the order of equal turns
## is the sim's, so the newest-first list is the held list reversed, never re-sorted.
func trade_history_for_band(band_id: int) -> Array:
	var rows: Array = []
	if band_id == HudConst.NO_BAND_ID:
		return rows
	for index in range(_trade_history.size() - 1, -1, -1):
		var row_variant: Variant = _trade_history[index]
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if int(row.get("own_band", HudConst.NO_BAND_ID)) == band_id \
				or (int(row.get("other_faction", HudConst.NO_FACTION_ID)) == HudConst.PLAYER_FACTION_ID \
				and int(row.get("other_band", HudConst.NO_BAND_ID)) == band_id):
			rows.append(row)
	return rows

## The world's material ids, in catalogue order (`materials[].id`), for the one reader that must name a good
## the band does not hold: a proposal or counter's ASK list. Ignored unless an Array, the last value
## standing -- the crafting catalogue is a per-world constant a delta never restates.
func set_material_catalog(materials_variant: Variant) -> void:
	if not (materials_variant is Array):
		return
	var ids: Array = []
	for row_variant in materials_variant:
		if row_variant is Dictionary:
			var id := String((row_variant as Dictionary).get("id", ""))
			if id != "":
				ids.append(id)
	_material_ids = ids

func material_ids() -> Array:
	return _material_ids

## The warn-off section (#844), replaced whole when a frame carries it. The model is `WarnOffState`.
var _warn_off := WarnOffState.new()

func set_warn_off(section_variant: Variant) -> void:
	if not (section_variant is Dictionary):
		return
	_warn_off.set_section(section_variant)
	changed.emit(&"warn_off")

func warn_off() -> WarnOffState:
	return _warn_off

## Forget the three diplomacy sections -- a new world restarts its dealing ids and its band handles.
func reset_diplomacy() -> void:
	_dealings = []
	_goodwill = {}
	_treaties = {}
	_trade_history = []
	_warn_off.reset()
	changed.emit(&"dealings")

## The goodwill section (`{known, own, cuts}`) and the treaty section (`{treaties, standing_links}`),
## each ignored unless a Dictionary -- the same last-value-stands rule as the ties.
func set_goodwill(goodwill_variant: Variant) -> void:
	if not (goodwill_variant is Dictionary):
		return
	_goodwill = goodwill_variant
	changed.emit(&"goodwill")

func goodwill() -> Dictionary:
	return _goodwill

func set_treaties(treaties_variant: Variant) -> void:
	if not (treaties_variant is Dictionary):
		return
	_treaties = treaties_variant
	changed.emit(&"treaties")

func treaties() -> Dictionary:
	return _treaties

## The other peoples a treaty can be proposed to as far as tribes go: the sim's own list (`treaty_peoples`), never derived. A people
## is left out for one of two reasons (none of our bands holds a live tie with any of its bands, or it has no tribe), so the reason
## is read apart (`in_touch_with`).
func treaty_peoples() -> Array:
	return Array(_treaties.get("treaty_peoples", []))

func can_treat_with(faction: int) -> bool:
	return treaty_peoples().has(faction)

## **DO WE HAVE A TRIBE** -- any player band in a tribe or a city (a lone band can found a city with no tribe behind it). The one
## question the warn-off voice and the treaty strip ask: demands, unasked offers to pay and treaties belong to a people with one.
func has_tribe() -> bool:
	for band_variant in current_player_bands():
		var band: Dictionary = band_variant
		if TribeRoster.tribe_id_of(band) != HudTribeVocab.NO_TRIBE or TribeRoster.city_id_of(band) != HudTribeVocab.NO_CITY:
			return true
	return false

## Does any of OUR bands hold a live tie with any band of `faction`? (A parked tie, strength 0, is not in touch.)
func in_touch_with(faction: int) -> bool:
	for row_variant in _connections:
		if not (row_variant is Dictionary):
			continue
		var tie: Dictionary = row_variant
		if int(tie.get("subject_faction", HudConst.NO_FACTION_ID)) == faction and tie_is_live(tie):
			return true
	return false

## **THE DEALINGS THIS BAND TAKES PART IN** -- as sender, receiver or the party's shipper -- in the
## sim's id order (ids are monotonic, so the order is a pure function of the rows and two frames of
## one section cannot reshuffle). Keyed on the durable `band_id`.
func dealings_for_band(band_id: int) -> Array:
	var rows: Array = []
	if band_id == HudConst.NO_BAND_ID:
		return rows
	for row_variant in _dealings:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if int(row.get("sender_band", HudConst.NO_BAND_ID)) == band_id \
				or int(row.get("receiver_band", HudConst.NO_BAND_ID)) == band_id \
				or int(row.get("shipper_band", HudConst.NO_BAND_ID)) == band_id:
			rows.append(row)
	return rows

## One pending dealing by its id, or `{}`.
func dealing_by_id(dealing_id: int) -> Dictionary:
	for row_variant in _dealings:
		if row_variant is Dictionary and int((row_variant as Dictionary).get("id", 0)) == dealing_id:
			return row_variant
	return {}

## **THE STANDING LINKS THE SIM PUBLISHED FOR THIS BAND** -- `{viewer_band, other_band, other_faction}`.
## The client never derives a link (a kept road on every tile between two camps is the sim's
## `routes::standing_link`); a mode that needs one is offered from these rows alone.
func standing_links_for_band(band_id: int) -> Array:
	var rows: Array = []
	for row_variant in Array(_treaties.get("standing_links", [])):
		if row_variant is Dictionary and int((row_variant as Dictionary).get("viewer_band", 0)) == band_id:
			rows.append(row_variant)
	return rows

## The published standing link between this band and `other_band_id`, or `{}`.
func standing_link_between(band_id: int, other_band_id: int) -> Dictionary:
	for link_variant in standing_links_for_band(band_id):
		if int((link_variant as Dictionary).get("other_band", 0)) == other_band_id:
			return link_variant
	return {}

## **THE OTHER PEOPLES THIS CLIENT HAS ANY PUBLISHED FACT ABOUT** -- every faction named by a goodwill
## row (either direction), a treaty, a standing link or a pending dealing, plus the `extra` ones the
## caller holds (a border override, a visible foreign band). Ascending by faction id, so two frames of
## the same rows cannot reshuffle the Peoples tab. The player's own faction is never one of them.
func known_peoples(extra: Array = []) -> Array[int]:
	var seen: Dictionary = {}
	for key in ["known", "own"]:
		for row_variant in Array(_goodwill.get(key, [])):
			if row_variant is Dictionary:
				seen[int((row_variant as Dictionary).get("other_faction", HudConst.NO_FACTION_ID))] = true
	for row_variant in Array(_treaties.get("treaties", [])):
		if row_variant is Dictionary:
			seen[int((row_variant as Dictionary).get("other_faction", HudConst.NO_FACTION_ID))] = true
	for row_variant in Array(_treaties.get("standing_links", [])):
		if row_variant is Dictionary:
			seen[int((row_variant as Dictionary).get("other_faction", HudConst.NO_FACTION_ID))] = true
	for row_variant in _dealings:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		seen[int(row.get("sender_faction", HudConst.NO_FACTION_ID))] = true
		seen[int(row.get("receiver_faction", HudConst.NO_FACTION_ID))] = true
	for faction_variant in extra:
		seen[int(faction_variant)] = true
	seen.erase(HudConst.PLAYER_FACTION_ID)
	seen.erase(HudConst.NO_FACTION_ID)
	var ids: Array[int] = []
	for faction in seen:
		ids.append(int(faction))
	ids.sort()
	return ids

## The factions of the foreign bands this frame shows, for `known_peoples`' `extra`.
func foreign_factions() -> Array:
	var factions: Array = []
	for band_variant in _foreign_bands.values():
		var faction := int((band_variant as Dictionary).get("faction", HudConst.NO_FACTION_ID))
		if faction != HudConst.NO_FACTION_ID and not factions.has(faction):
			factions.append(faction)
	return factions

## The peoples of the bands ANY tie of the player's people remembers (`subject_faction`), live or parked,
## for `known_peoples`' `extra` -- a people met only through a past sighting still has a band an envoy can
## be sent to (`ConnectionLedger::launch_aim` accepts any edge from any band of the sender's people).
func remembered_factions() -> Array:
	var factions: Array = []
	for row_variant in _connections:
		if not (row_variant is Dictionary):
			continue
		var faction := int((row_variant as Dictionary).get("subject_faction", HudConst.NO_FACTION_ID))
		if faction != HudConst.NO_FACTION_ID and not factions.has(faction):
			factions.append(faction)
	return factions

## **WHAT THE SIM PUBLISHES ABOUT ONE PEOPLE'S REGARD**: the row of `known` (what they think of us, as
## last reported) or `own` (what we think of them, live) for `faction`, or `{}` when there is none. A
## missing row is "not known", never a default neutral.
func goodwill_row(which: String, faction: int) -> Dictionary:
	for row_variant in Array(_goodwill.get(which, [])):
		if row_variant is Dictionary \
				and int((row_variant as Dictionary).get("other_faction", HudConst.NO_FACTION_ID)) == faction:
			return row_variant
	return {}

## The word cuts the sim published (`{wary_below, friendly_above}`), `{}` before any frame carried them.
func goodwill_cuts() -> Dictionary:
	return Dictionary(_goodwill.get("cuts", {}))

## The treaty in force with `faction` (`{other_faction, terms, formed_turn}`), or `{}`.
func treaty_with(faction: int) -> Dictionary:
	for row_variant in Array(_treaties.get("treaties", [])):
		if row_variant is Dictionary \
				and int((row_variant as Dictionary).get("other_faction", HudConst.NO_FACTION_ID)) == faction:
			return row_variant
	return {}

## **THE BANDS OF `faction` THIS CLIENT CAN NAME**, as `[{band_id, label}]` by band id: the foreign bands
## in sight, the far ends of the standing links, and the bands a pending dealing names -- the only places
## the wire states which people a band belongs to -- then, after those, the bands any tie of the people
## remembers under that people (`subject_faction`, clock 1), live or PARKED. An envoy's destination is picked
## from these; it is the people-level knowledge the Trade and Station surfaces read (`people_knows_band`).
## The people a band that is not ours belongs to, read off whatever the wire names it by (a seen band, a standing link,
## a dealing), or NO_FACTION_ID.
func faction_of_band(band_id: int) -> int:
	if _foreign_bands.has(band_id):
		return int((_foreign_bands[band_id] as Dictionary).get("faction", HudConst.NO_FACTION_ID))
	for link_variant in Array(_treaties.get("standing_links", [])):
		if link_variant is Dictionary and int((link_variant as Dictionary).get("other_band", HudConst.NO_BAND_ID)) == band_id:
			return int((link_variant as Dictionary).get("other_faction", HudConst.NO_FACTION_ID))
	for row_variant in _dealings:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if int(row.get("sender_band", HudConst.NO_BAND_ID)) == band_id:
			return int(row.get("sender_faction", HudConst.NO_FACTION_ID))
		if int(row.get("receiver_band", HudConst.NO_BAND_ID)) == band_id:
			return int(row.get("receiver_faction", HudConst.NO_FACTION_ID))
	return HudConst.NO_FACTION_ID

## Whether the people that owns `band_id` is hostile to us: the sim refuses an offer, a proposal or a trade to it.
func is_band_hostile(band_id: int) -> bool:
	var faction := faction_of_band(band_id)
	return faction != HudConst.NO_FACTION_ID and _warn_off.is_hostile(faction)

func known_bands_of_people(faction: int) -> Array:
	var ids: Dictionary = {}
	for band_id in _foreign_bands:
		if int((_foreign_bands[band_id] as Dictionary).get("faction", HudConst.NO_FACTION_ID)) == faction:
			ids[int(band_id)] = true
	for link_variant in Array(_treaties.get("standing_links", [])):
		if link_variant is Dictionary \
				and int((link_variant as Dictionary).get("other_faction", HudConst.NO_FACTION_ID)) == faction:
			ids[int((link_variant as Dictionary).get("other_band", HudConst.NO_BAND_ID))] = true
	for row_variant in _dealings:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if int(row.get("sender_faction", HudConst.NO_FACTION_ID)) == faction:
			ids[int(row.get("sender_band", HudConst.NO_BAND_ID))] = true
		if int(row.get("receiver_faction", HudConst.NO_FACTION_ID)) == faction:
			ids[int(row.get("receiver_band", HudConst.NO_BAND_ID))] = true
	ids.erase(HudConst.NO_BAND_ID)
	var sorted_ids: Array = ids.keys()
	sorted_ids.sort()
	# Remembered bands follow, filed under their people by the tie's `subject_faction` (clock 1). A parked
	# tie (strength 0) counts: the sim accepts any edge, live or parked, from any band of the sender's people
	# (`ConnectionLedger::launch_aim`), so the envoy surface asks what the people knows, not what is live.
	var remembered_ids: Array = []
	for row_variant in _connections:
		if not (row_variant is Dictionary):
			continue
		var tie: Dictionary = row_variant
		var subject := int(tie.get("subject_band_id", HudConst.NO_BAND_ID))
		if subject == HudConst.NO_BAND_ID or ids.has(subject) or remembered_ids.has(subject):
			continue
		if int(tie.get("subject_faction", HudConst.NO_FACTION_ID)) == faction:
			remembered_ids.append(subject)
	remembered_ids.sort()
	sorted_ids.append_array(remembered_ids)
	var bands: Array = []
	for band_id in sorted_ids:
		var label := host_label_for_id(int(band_id))
		if label == "" and _foreign_bands.has(band_id):
			label = HudFormat.band_name(_foreign_bands[band_id])
		if label == "":
			label = HudDealingsVocab.WHO_UNKNOWN_BAND
		bands.append({"band_id": int(band_id), "label": label})
	return bands

## **WHAT THIS CLIENT CALLS THE BAND WITH THIS DURABLE `band_id`** — `""` when the roster holds no
## such band at all, which is the answer a caller must be able to act on rather than a name it can
## print. (Empty is never a NAME: a cohort with no `name` still resolves through
## `HudFormat.band_name`'s id fallback.)
##
## **THE SIM OWNS THE NAME; THIS IS THE JOIN FROM A DURABLE `band_id` ONTO IT** (issue #615). The
## cohort carries its own `name`, minted at founding and unchanged by another band's death, and
## `HudFormat.band_name` is the single rule that turns a cohort into words — the cycler, the band
## picker, the faction page and the event dock's `band=` substitution all go through it, so one band
## cannot be called two things on two surfaces. Anything holding a band by its id and needing a label
## — a shipment's destination, a connection's subject, an event row — comes here. (The dock keeps its
## own `{band_id: name}` dictionary rather than calling this, because it must relabel rows it is
## already holding when the roster changes; it is built from the same `band_name` in the same pass, so
## the two cannot disagree.)
##
## **EXPEDITION PARTIES ARE SEARCHED TOO, AND THAT IS NOT AN EXTRA** — a party carries its own
## `band_id`, so an event about one found nothing while this looked at resident bands alone and the
## row rendered nameless. Bands first, then parties: a resident band is the commoner subject, and the
## two id spaces do not overlap, so the order is only a cost ordering.
func band_label_for_id(band_id: int) -> String:
	if band_id == HudConst.NO_BAND_ID:
		return ""
	for candidate_variant in _player_bands:
		var candidate: Dictionary = candidate_variant
		if int(candidate.get("band_id", HudConst.NO_BAND_ID)) == band_id:
			return HudFormat.band_name(candidate)
	for party_variant in _player_expeditions:
		var party: Dictionary = party_variant
		if int(party.get("band_id", HudConst.NO_BAND_ID)) == band_id:
			return HudFormat.band_name(party)
	return ""

## **WHAT TO CALL A BAND THIS FACTION MAY NOT HOLD — a tie's subject, a stationed party's host.** The
## roster's own label (`band_label_for_id`) when it holds the band; else the name the tie REMEMBERS
## (clock 1, `subject_name`); else `Band near (x, y)` at the tile the tie last saw them. `""` only where
## no tie names the band either. The `BandId` is a database key and never reaches the label — the same
## three tiers as `ConnectionsRoster.subject_label`, asked by id rather than by tie row.
func host_label_for_id(band_id: int) -> String:
	var label := band_label_for_id(band_id)
	if label != "":
		return label
	if _foreign_bands.has(band_id):
		return HudFormat.band_name(_foreign_bands[band_id])
	var row := freshest_tie_to(band_id)
	if row.is_empty():
		return ""
	var remembered := String(row.get("subject_name", ""))
	if remembered != "":
		return remembered
	return HudComposeVocab.COMPOSE_DESTINATION_REMEMBERED_LABEL_FORMAT % [
		int(row.get("last_seen_x", -1)), int(row.get("last_seen_y", -1))]

## **A LIVE TIE IS ONE WITH STRENGTH ABOVE ZERO** — the sim's own gate (`strength > NO_TIE`), read in
## one place so the shipment sheet's destination, its live re-resolve and the map's pre-selection
## click can never disagree about which tie is the live one.
static func tie_is_live(tie: Dictionary) -> bool:
	return float(tie.get("strength", 0.0)) > HudConst.TIE_STRENGTH_NONE

## **THE TIES ONE BAND HOLDS**, in the ledger's own order (the sim publishes a stable `BTreeMap`
## walk, so the picker's rows do not reshuffle frame to frame).
##
## Keyed on the DURABLE `band_id`, never the entity: a tie outlives a rollback and the command that
## spends it addresses the band the same way.
##
## **A PARKED EDGE (strength 0) IS RETURNED, not filtered.** It means "we know such a people exist
## and have no current tie", which the destination picker shows disabled with that as its reason —
## dropping it here would hide from the player the very fact that the tie is what gates trade.
func connections_for_band(band_id: int) -> Array:
	var rows: Array = []
	if band_id == HudConst.NO_BAND_ID:
		return rows
	for row_variant in _connections:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if int(row.get("observer_band_id", HudConst.NO_BAND_ID)) == band_id:
			rows.append(row)
	return rows

## **WHAT THE PEOPLE KNOWS ABOUT A BAND — the ONE reading every send surface asks.** Knowing WHERE a band
## is belongs to the whole people; tie STRENGTH stays per band. The people knows a band when ANY of these
## holds: it is one of the player's own bands, it is visible this frame (a population row), or ANY of the
## player's bands holds a connection row to it, live or parked. `{}` is a band it has never met.
##
## Otherwise `{tile, turn, visible, tie}`: `tile` is where it STANDS when visible and else where the
## freshest sighting put it (`Vector2i(-1, -1)` for a row that never recorded one), `turn` the turn that
## position is from (`current_turn()` when visible), and `tie` the freshest connection row to it across
## every observer (`freshest_tie_to`), `{}` for a band known by sight alone. The sim's own aim rule,
## read back: the live tile if visible, else the freshest `last_seen_turn`, ties to the lower observer id.
func people_last_known(band_id: int) -> Dictionary:
	if band_id == HudConst.NO_BAND_ID:
		return {}
	var tie := freshest_tie_to(band_id)
	var standing := player_band_by_band_id(band_id)
	if standing.is_empty():
		standing = foreign_band(band_id)
	if not standing.is_empty():
		return {"tile": SourceForecast.band_tile(standing), "turn": current_turn(), "visible": true,
			"tie": tie}
	if tie.is_empty():
		return {}
	return {"tile": Vector2i(int(tie.get("last_seen_x", -1)), int(tie.get("last_seen_y", -1))),
		"turn": int(tie.get("last_seen_turn", 0)), "visible": false, "tie": tie}

func people_knows_band(band_id: int) -> bool:
	return not people_last_known(band_id).is_empty()

## The connection row to `subject` with the newest `last_seen_turn`, across EVERY observer (each one is a
## band of the player's people); equal turns go to the lower observer id. `{}` when none holds one.
## `MapView.remembered_bands` picks its ghost's tie by this same rule.
func freshest_tie_to(subject: int) -> Dictionary:
	var best: Dictionary = {}
	for row_variant in _connections:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if int(row.get("subject_band_id", HudConst.NO_BAND_ID)) != subject:
			continue
		if best.is_empty() or is_fresher_sighting(row, best):
			best = row
	return best

## Is connection row `a` a fresher sighting than `b`? Newer `last_seen_turn`, then the lower observer id.
static func is_fresher_sighting(a: Dictionary, b: Dictionary) -> bool:
	var turn_a := int(a.get("last_seen_turn", 0))
	var turn_b := int(b.get("last_seen_turn", 0))
	if turn_a != turn_b:
		return turn_a > turn_b
	return int(a.get("observer_band_id", HudConst.NO_BAND_ID)) \
		< int(b.get("observer_band_id", HudConst.NO_BAND_ID))

## Every band the people knows other than `except_band_id` (the sender), each its `people_last_known`
## reading plus `band_id`, in a stable order: visible first, then by band id. The Trade sheet's rings and
## the click resolving them read this and nothing else. A detached party is not a band and is never listed.
func known_bands(except_band_id: int) -> Array:
	var ids: Array[int] = []
	for band_variant in current_player_bands():
		ids.append(int((band_variant as Dictionary).get("band_id", HudConst.NO_BAND_ID)))
	for band_id in _foreign_bands:
		ids.append(int(band_id))
	for row_variant in _connections:
		if row_variant is Dictionary:
			ids.append(int((row_variant as Dictionary).get("subject_band_id", HudConst.NO_BAND_ID)))
	var known: Array = []
	var seen: Dictionary = {}
	for band_id in ids:
		if band_id == HudConst.NO_BAND_ID or band_id == except_band_id or seen.has(band_id):
			continue
		seen[band_id] = true
		var reading := people_last_known(band_id)
		if reading.is_empty():
			continue
		reading["band_id"] = band_id
		known.append(reading)
	known.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if bool(a["visible"]) != bool(b["visible"]):
			return bool(a["visible"])
		return int(a["band_id"]) < int(b["band_id"]))
	return known

## **THE BANDS OF OTHER PEOPLES THIS PEOPLE KNOWS**, as `[{band_id, label}]` (visible first, then by id):
## `known_bands` without the player's own bands -- the order of battle's "March on…" picker. The same
## people-level knowledge the sim's `check_destination` gates a march on.
func known_foreign_bands() -> Array:
	var out: Array = []
	for reading_variant in known_bands(HudConst.NO_BAND_ID):
		var band_id := int((reading_variant as Dictionary).get("band_id", HudConst.NO_BAND_ID))
		if not player_band_by_band_id(band_id).is_empty():
			continue
		var label := host_label_for_id(band_id)
		if label == "":
			label = HudArmyVocab.TARGET_FALLBACK_FORMAT % band_id
		out.append({"band_id": band_id, "label": label, "tile": (reading_variant as Dictionary).get("tile", Vector2i(-1, -1))})
	return out

## The bands the people knows only THROUGH A SIBLING: `band_id` holds no connection row to them, another
## of the player's bands does, and they are not one of the player's own. Each `{band_id, tie}` where `tie`
## is the freshest row across every observer (its `observer_band_id` names the sibling that holds the
## freshest sighting). The Peoples tab lists them so their send links are reachable.
func known_through_siblings(band_id: int) -> Array:
	var mine: Dictionary = {}
	var out: Array = []
	for row_variant in connections_for_band(band_id):
		mine[int((row_variant as Dictionary).get("subject_band_id", HudConst.NO_BAND_ID))] = true
	var seen: Dictionary = {}
	for row_variant in _connections:
		if not (row_variant is Dictionary):
			continue
		var subject := int((row_variant as Dictionary).get("subject_band_id", HudConst.NO_BAND_ID))
		if subject == HudConst.NO_BAND_ID or subject == band_id or mine.has(subject) or seen.has(subject) \
				or not player_band_by_band_id(subject).is_empty():
			continue
		seen[subject] = true
		out.append({"band_id": subject, "tie": freshest_tie_to(subject)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["band_id"]) < int(b["band_id"]))
	return out

## Ingest the world's kit roster and the five job defaults. **They ride ONE call**, because they are
## one fact: a roster whose defaults name kits it does not contain would let every picker open on an
## entry it cannot show. A non-Array roster is ignored (the last value stands), matching the
## `set_food_modules` / `set_forage_patches` ingest — a delta carries a section only when it changed,
## so absence means unchanged and never "the world has no kits".
func set_kit_roster(kits_variant: Variant, default_hunt: String, default_forage: String,
		default_scout: String, default_expedition: String,
		default_extract: String = KitRoster.NO_KIT_ID) -> void:
	if not (kits_variant is Array):
		return
	_kits = kits_variant
	_default_hunt_kit_id = default_hunt
	_default_forage_kit_id = default_forage
	_default_scout_kit_id = default_scout
	_default_expedition_kit_id = default_expedition
	_default_extract_kit_id = default_extract
	changed.emit(&"kits")

func set_panel_band(band: Dictionary) -> void:
	_panel_band = band
	changed.emit(&"panel_band")

## The OTHER peoples' bands the viewer can currently see, by durable `band_id` — the join a contact-drift
## sentence needs to name the band pulling its culture (and, through its `faction`, the people). Only
## what this frame carries: a band out of sight is absent, and the caller then says `another band`.
var _foreign_bands: Dictionary = {}

func set_foreign_bands(bands: Array) -> void:
	_foreign_bands = {}
	for band_variant in bands:
		var band: Dictionary = band_variant
		var band_id := int(band.get("band_id", HudConst.NO_BAND_ID))
		if band_id != HudConst.NO_BAND_ID:
			_foreign_bands[band_id] = band

## The roster's row for a band by `BandId` -- ours, else a foreign band in sight -- or `{}`.
func band_entry_for_id(band_id: int) -> Dictionary:
	if band_id == HudConst.NO_BAND_ID:
		return {}
	for candidate_variant in _player_bands:
		if int((candidate_variant as Dictionary).get("band_id", HudConst.NO_BAND_ID)) == band_id:
			return candidate_variant
	return _foreign_bands.get(band_id, {})

## What to call the band that builds a source, `""` when the roster does not hold it.
func builder_label(band_id: int) -> String:
	var entry := band_entry_for_id(band_id)
	return "" if entry.is_empty() else HudFormat.band_name(entry)

## The visible foreign band with this id, or `{}`.
func foreign_band(band_id: int) -> Dictionary:
	return _foreign_bands.get(band_id, {})

## Ingest the per-snapshot player-faction split (the four fields `update_band_alerts` sets together).
func ingest_snapshot_bands(prev_sizes: Dictionary, band: Dictionary, bands: Array, expeditions: Array) -> void:
	_prev_band_sizes = prev_sizes
	_player_band = band
	_player_bands = bands
	_player_expeditions = expeditions
	changed.emit(&"snapshot")

## Ingest the snapshot food modules (x/y/module/kind + terrain_id) into the per-tile lookup. A
## non-Array input is ignored (the lookup keeps its last value), matching the old ingest.
## Per-tile temperature (°C) keyed by `Vector2i`, so the orb can ask whether a band is STANDING ON
## ground the sim is killing on (issue #614).
##
## **IT IS `MapView.tile_temperature` FORWARDED, NOT A SECOND DECODE.** `Main` hands over the dict the
## map already ingested from the `tiles` section, exactly as it forwards `map_view.food_sites` rather
## than the raw `food_modules` array — no new wire field, no new schema, and no second place that
## could disagree with the map about what a hex reads. The lethality VERDICT is not cached with it:
## `TileSurvivability` owns that, and one authority answering the card, the map and the orb is the
## whole point.
var _tile_temperature: Dictionary = {}

## Ingest the forwarded per-tile temperatures. A non-Dictionary input is ignored (the last value
## stands), matching every other catalogue setter here: a delta carries a section only when it
## CHANGED, so absence means unchanged and never "the world has no temperatures".
## The belief standing on each tile (`{Vector2i: float}`, `MapView.tile_belief`, held by reference). A tile
## with none has NO entry, so absence reads as zero. A tile-sourced branch's site gate (`min_belief`) reads
## it for a Work-tab row, which has no `tile_info` of its own.
var _tile_belief: Dictionary = {}

func set_tile_beliefs(beliefs_variant: Variant) -> void:
	if not (beliefs_variant is Dictionary):
		return
	_tile_belief = beliefs_variant
	changed.emit(&"tile_beliefs")

## The per-tile terrain-tag masks (`MapView.terrain_tags_overlay`, row-major, `width` per row), the
## per-tile river-edge masks (`MapView.tile_river_edges`, keyed by `Vector2i`) and the grid's horizontal
## wrap, for the knowledge screen's Worked Land test. A tile off the grid has no tags.
var _terrain_tags: PackedInt32Array = PackedInt32Array()
var _terrain_tags_width: int = 0
var _river_edges: Dictionary = {}

## odd-r neighbour offsets by row parity -- the sim's `grid_utils::HEX_NEIGHBOR_OFFSETS` (same table as
## `TerrainRenderer.ROAD_NEIGHBOR_OFFSETS_*`).
const HEX_NEIGHBOR_OFFSETS_EVEN_ROW: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 1),
	Vector2i(-1, 0), Vector2i(-1, -1), Vector2i(0, -1),
]
const HEX_NEIGHBOR_OFFSETS_ODD_ROW: Array[Vector2i] = [
	Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1),
	Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, -1),
]

func set_terrain_tags(tags: PackedInt32Array, width: int, river_edges: Dictionary = {}) -> void:
	_terrain_tags = tags
	_terrain_tags_width = width
	_river_edges = river_edges
	changed.emit(&"terrain_tags")

## True once the terrain-tag overlay has been ingested. Before that every tile reads "no fresh water",
## which is UNKNOWN, not dry -- callers must not act on it.
func has_terrain_tags() -> bool:
	return _terrain_tags_width > 0 and not _terrain_tags.is_empty()

## One tile's own FRESHWATER bit; off-grid is false.
func _own_tile_freshwater(x: int, y: int) -> bool:
	if _terrain_tags_width <= 0 or x < 0 or y < 0 or x >= _terrain_tags_width:
		return false
	var index := y * _terrain_tags_width + x
	if index >= _terrain_tags.size():
		return false
	return (int(_terrain_tags[index]) & HudKnowledgeVocab.TERRAIN_TAG_FRESHWATER) != 0

## **Mirrors the sim's `forage::tile_is_fresh_watered`**: the tile's own FRESHWATER bit, OR a river on
## any of its edges, OR a FRESHWATER neighbour hex (odd-r, wrapping horizontally per `set_grid`).
func tile_has_fresh_water(x: int, y: int) -> bool:
	if _own_tile_freshwater(x, y):
		return true
	if int(_river_edges.get(Vector2i(x, y), 0)) != 0:
		return true
	if _terrain_tags_width <= 0:
		return false
	var height := _terrain_tags.size() / _terrain_tags_width
	var offsets: Array[Vector2i] = HEX_NEIGHBOR_OFFSETS_ODD_ROW if (y & 1) == 1 \
			else HEX_NEIGHBOR_OFFSETS_EVEN_ROW
	for off in offsets:
		var ny := y + off.y
		if ny < 0 or ny >= height:
			continue
		var nx := x + off.x
		if _wrap_horizontal:
			nx = posmod(nx, _terrain_tags_width)
		elif nx < 0 or nx >= _terrain_tags_width:
			continue
		if _own_tile_freshwater(nx, ny):
			return true
	return false

func tile_belief_at(x: int, y: int) -> float:
	return float(_tile_belief.get(Vector2i(x, y), 0.0))

## Per-tile habitability drain (`MapView.tile_habitability` forwarded, same precedent as temperature).
var _tile_habitability: Dictionary = {}

func set_tile_habitability(habitability_variant: Variant) -> void:
	if not (habitability_variant is Dictionary):
		return
	_tile_habitability = habitability_variant
	changed.emit(&"tile_habitability")

## The `TileHabitability` rating of a tile, or "" when the world publishes no habitability there —
## unknown, which callers must treat as NOT harsh. The bucket is `TileHabitability`'s alone.
func terrain_rating_at(x: int, y: int) -> String:
	var key := Vector2i(x, y)
	if not _tile_habitability.has(key):
		return ""
	return TileHabitability.rating_for(float(_tile_habitability[key]))

func set_tile_temperatures(temperatures_variant: Variant) -> void:
	if not (temperatures_variant is Dictionary):
		return
	_tile_temperature = temperatures_variant
	changed.emit(&"tile_temperatures")

## The temperature (°C) at a tile, or `null` when the world has no reading there — a caller must
## distinguish "no reading" from a cold one, so this deliberately does not default to a number.
func temperature_at(x: int, y: int) -> Variant:
	return _tile_temperature.get(Vector2i(x, y), null)

func set_food_modules(modules_variant: Variant) -> void:
	if not (modules_variant is Array):
		return
	_food_module_by_tile.clear()
	for entry in modules_variant:
		if not (entry is Dictionary):
			continue
		var site: Dictionary = entry
		var sx := int(site.get("x", -1))
		var sy := int(site.get("y", -1))
		if sx >= 0 and sy >= 0:
			_food_module_by_tile[Vector2i(sx, sy)] = site
	changed.emit(&"food_modules")

## **THE ROADS IN THE GROUND**, as the `routes` section sent them — one row per road TILE (arc #532).
##
## Held whole rather than indexed, because its one reader asks a whole-list question: *"does this
## faction keep a road standing on the rung Roadbuilding unlocked"*. `MapView` keeps its own per-tile
## index for the map draw and the tile card, which are per-hex questions.
##
## ⛔ **A ROAD IS THE ONE SOURCE WITH NO LABOR ROW**, so ownership is read off the road itself
## (`has_keeper` / `keeper_band_id`) rather than through a band's assignments the way a herd's is.
var _roads: Array = []

## Ingest the snapshot road rows. A non-Array input is ignored (the list keeps its last value),
## matching every other catalogue setter here: a delta carries a section only when it CHANGED, so
## absence means unchanged and never "the world has no roads".
func set_roads(roads_variant: Variant) -> void:
	if not (roads_variant is Array):
		return
	_roads = roads_variant
	changed.emit(&"roads")

## The road rows, BY REFERENCE — this model's accessor convention; every reader is read-only.
func roads() -> Array:
	return _roads

## **THE LIVE WORKINGS ON THE GROUND**, as the `deposits` section sent them — one row per
## `(tile, material)` pair (arc #583).
##
## ⛔ **A MISSING ROW IS NOT "NO DEPOSIT HERE".** The registry is sparse and lazy: a working opens the
## first turn a band puts a crew on it, so an untouched map publishes no rows at all. What a tile
## HOLDS is a pure function of its terrain and is not on this table, so a reader that painted
## *nothing here* from the absence of a row would hide every unworked seam on the map.
##
## Held whole rather than indexed, `_roads`' arrangement and for its reason: this model's reader is
## the WORKINGS ROSTER, which asks a whole-list question (*which workings is this band paying for*).
## `MapView` keeps its own per-tile index for the tile card, which is a per-hex question.
var _deposits: Array = []

## Ingest the snapshot deposit rows. A non-Array input is ignored (the list keeps its last value),
## matching every other catalogue setter here: a delta carries a section only when it CHANGED, so
## absence means unchanged and never "the world has no workings".
func set_deposits(deposits_variant: Variant) -> void:
	if not (deposits_variant is Array):
		return
	_deposits = deposits_variant
	changed.emit(&"deposits")

## The working rows, BY REFERENCE — every reader is read-only.
func deposits() -> Array:
	return _deposits

## **THE IMPROVEMENTS ON TILE-KIND BRANCHES**, as `RouteSection.tileImprovements` sent them (issue
## #175), one row per `(tile, branch)`. Held whole for `_deposits`' reason; empty until a tile branch
## ships, which every reader reads as *no tile improvement*.
var _tile_improvements: Array = []

func set_tile_improvements(rows_variant: Variant) -> void:
	if not (rows_variant is Array):
		return
	_tile_improvements = rows_variant
	changed.emit(&"tile_improvements")

func tile_improvements() -> Array:
	return _tile_improvements

## The `tile_improvements` row at `(x, y)` on `branch`, `{}` where the frame carries none -- a crew on
## ground nothing stands on yet.
func tile_improvement_at(x: int, y: int, branch: String) -> Dictionary:
	for row_variant in _tile_improvements:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if int(row.get("tile_x", -1)) == x and int(row.get("tile_y", -1)) == y \
				and String(row.get("branch", "")) == branch:
			return row
	return {}

## This band's `band` labor rows (a band improvement's crew, e.g. a drying rack), in wire order.
func band_improvement_assignments_of(band: Dictionary) -> Array:
	var rows: Array = []
	for entry in labor_assignments_of(band):
		if entry is Dictionary \
				and String((entry as Dictionary).get("kind", "")).to_lower() == HudConst.LABOR_KIND_BAND:
			rows.append(entry)
	return rows

## This band's `tile` labor rows (the wire's `kind == "tile"`), in wire order.
func tile_assignments_of(band: Dictionary) -> Array:
	var rows: Array = []
	for entry in labor_assignments_of(band):
		if entry is Dictionary \
				and String((entry as Dictionary).get("kind", "")).to_lower() == HudConst.LABOR_KIND_TILE:
			rows.append(entry)
	return rows

## This band's confirmed `tile` labor row at `(x, y)` on `branch`, `{}` when it crews no such improvement.
func tile_assignment_of(band: Dictionary, x: int, y: int, branch: String) -> Dictionary:
	for entry in tile_assignments_of(band):
		var a: Dictionary = entry
		if int(a.get("target_x", -1)) == x and int(a.get("target_y", -1)) == y \
				and String(a.get("branch", "")) == branch:
			return a
	return {}

## The sim's crew (or, before the snapshot confirms, the player's pending count) this band has on the tile
## improvement at `(x, y)` -- the branch rides `pending_key`'s material slot.
func effective_tile_workers(band: Dictionary, x: int, y: int, branch: String) -> int:
	return int(effective_worker_map(band).get(
		pending_key(HudConst.LABOR_KIND_TILE, x, y, "", branch), {}).get("workers", 0))

## Does this band hold a tile row (confirmed or pending) on the improvement? A row at zero Max still counts.
func has_tile_row(band: Dictionary, x: int, y: int, branch: String) -> bool:
	return effective_worker_map(band).has(pending_key(HudConst.LABOR_KIND_TILE, x, y, "", branch))

## The STAFFED hands on the tile improvement across every player band -- the figure the tile card's crew
## mark prints. NEVER a gate: see `tile_rows_held`.
func tile_crew_total(x: int, y: int, branch: String) -> int:
	var total := 0
	for band_variant in current_player_bands():
		if band_variant is Dictionary:
			total += effective_tile_workers(band_variant as Dictionary, x, y, branch)
	return total

## How many player bands HOLD a tile row (confirmed or pending, at ANY crew or Max) on the improvement:
## the gate `build <verb>` actually obeys. A tile row's `workers` is the SIM's staffed count and a tile
## improvement has no take and (unbuilt) no keeping bill, so the sim staffs 0 until a build is declared --
## gating on `workers` deadlocks the very press that would declare it. The server admits a band whose row
## is held (`LaborTarget::Tile` is staffed), so holding is the whole test.
func tile_rows_held(x: int, y: int, branch: String) -> int:
	var held := 0
	for band_variant in current_player_bands():
		if band_variant is Dictionary and has_tile_row(band_variant as Dictionary, x, y, branch):
			held += 1
	return held

## The `deposits` row at `(x, y)` holding `material`, `{}` where the frame carries none — the working
## a deposit command is ABOUT, which is what `KitRoster.default_kit_for` reads the working's own
## default kit off. Keyed by the pair: one hex can hold wood and stone both.
func find_deposit(x: int, y: int, material: String) -> Dictionary:
	for row_variant in _deposits:
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if int(row.get("tile_x", -1)) == x and int(row.get("tile_y", -1)) == y \
				and String(row.get("material", "")) == material:
			return row
	return {}

## ⛔ **WHICH ROAD TILES HAVE A BUILD DECLARED ON THEM — `{Vector2i: true}`.**
##
## A road is the one build source with **no labor row** (a road is not worked like a patch or a herd),
## so the tile card cannot ask a crew. The road row itself states it: `builders_cap` is non-zero where
## a band of the viewer's has declared a build there (`SourceForecast.build_is_declared`).
##
## **The TILE is the key**, the road row's own identity (`tile_x` / `tile_y`).
##
## `{}` where no road build is declared, which every consumer reads as *nothing is declared*.
func road_queue_tiles() -> Dictionary:
	var tiles: Dictionary = {}
	for road_variant in _roads:
		if not (road_variant is Dictionary):
			continue
		var road: Dictionary = road_variant
		if SourceForecast.build_is_declared(road, SourceForecast.BARE_SOURCE_PREFIX):
			tiles[HudRouteVocab.tile_of(road)] = true
	return tiles

## Ingest the snapshot forage patches into the per-tile lookup. A non-Array input is ignored (the
## lookup keeps its last value), matching the old ingest.
func set_forage_patches(patches_variant: Variant) -> void:
	if not (patches_variant is Array):
		return
	_forage_patch_lookup.clear()
	for entry in patches_variant:
		if not (entry is Dictionary):
			continue
		var patch: Dictionary = entry
		var px := int(patch.get("x", -1))
		var py := int(patch.get("y", -1))
		if px >= 0 and py >= 0:
			_forage_patch_lookup[Vector2i(px, py)] = patch
	changed.emit(&"forage_patches")

# ---- Optimistic pending labor overlay ------------------------------------------------------------

## Stable key identifying a source/role within a band's assignment set.
##
## ⛔ **`roadwork` NAMES TWO DIFFERENT THINGS ON THE WIRE, AND THE TILE IS WHAT TELLS THEM APART.**
## It is a band-wide standing ROLE (`assign_labor <faction> <band> roadwork <n>`, one slot per band,
## keeping the roads the band built) **and** it is the kind of a declared ROAD build, one per TILE.
## Both arrive through this function, so the road arm is gated on a real tile: a road build carries
## `target_x`/`target_y` and keys per road, while the role — asked at `-1, -1` like every other
## band-wide role — keeps the bare kind it has always had. **Without the tile, two declared roads
## share one key** and the board would join both to whichever road it looked up first, draw one row
## for two jobs, and send that row's command for both.
##
## ⛔ **AND AN `extract` ROW KEYS PER TILE *AND* MATERIAL, WHICH IS WHY THIS TAKES A FIFTH TOKEN**
## (arc #583). One tile can hold two workings — a wooded highland holds timber and rock — so a key
## built from the tile alone would join a band's Wood crew to its Stone crew, draw one row for two
## jobs and send that row's count for both. It is `roadwork`'s two-queued-roads trap with a second
## axis, and the axis is the material.
##
## **The parameter is OPTIONAL and every existing call site is untouched.** No other kind reads it,
## and an `extract` row missing it keys as the bare-material working, which is a row the wire cannot
## produce (`LaborTarget::Extract` carries the material by construction).
func pending_key(kind: String, x: int, y: int, herd_id: String, material: String = "") -> String:
	match kind:
		LABOR_KIND_FORAGE:
			return "forage:%d,%d" % [x, y]
		LABOR_KIND_HUNT:
			return "hunt:%s" % herd_id
		HudConst.LABOR_KIND_EXTRACT:
			return "extract:%d,%d:%s" % [x, y, material]
		HudConst.LABOR_KIND_TILE:
			# A tile improvement keys per `(tile, branch)`; the BRANCH rides the `material` slot, the
			# one free string a per-source key has.
			return "tile:%d,%d:%s" % [x, y, material]
		HudConst.LABOR_KIND_BAND:
			# A band improvement keys per BRANCH alone (the improvement is the band's own).
			return "band:%s" % material
		HudConst.LABOR_KIND_ROADWORK:
			# A road BUILD keys per tile; the band-wide roadwork ROLE falls through to the bare kind.
			if x >= 0 and y >= 0:
				return "roadwork:%d,%d" % [x, y]
			return kind
		_:
			return kind  # scout / warrior / builders — one band-wide role each

func pending_assigns_for(entity: int) -> Dictionary:
	var e: Variant = _pending_labor.get(entity, {})
	if not (e is Dictionary):
		return {}
	var a: Variant = (e as Dictionary).get("assign", {})
	return a if a is Dictionary else {}

## **THE DECLARATION THE OVERLAY IS CARRYING FOR ONE SOURCE** — `IMPROVEMENT_NONE` when this band has
## no un-acknowledged edit on it (`docs/plan_standing_upkeep.md` §4.7a ①).
##
## It exists so an OPEN compose sheet can see a `⌃` pressed on the Work board a moment ago: the sheet
## derives its rung through `SourceForecast.build_verb`, whose `declared` argument is honoured at a
## zero meter, and without this the sheet would go on OFFERING a rung the band has just queued.
##
## **IT READS THE OVERLAY ALONE, NEVER THE CONFIRMED ASSIGNMENT.** `improvement_for_forage` / `_hunt`
## answer that other question and the compose sheet already seeds from them; folding the two here
## would make the composition un-clearable — a sheet that deliberately composes *no build* over a
## source the wire says is building one is a state the harnesses stage directly.
##
## The key shape is `pending_key`'s, so this cannot drift from what `record_pending_assign` wrote.
func pending_improvement_for(band: Dictionary, kind: String, x: int, y: int,
		herd_id: String) -> String:
	var entry: Variant = pending_assigns_for(int(band.get("entity", -1))).get(
		pending_key(kind, x, y, herd_id), null)
	if not (entry is Dictionary):
		return SourceForecast.IMPROVEMENT_NONE
	return String((entry as Dictionary).get("improvement", SourceForecast.IMPROVEMENT_NONE))

## `improvement` is what the source will be building once the edit lands — the composed improvement on
## a sheet that just ticked one on, else whatever it was already building. It is recorded because
## `assign_labor` deliberately does NOT touch that axis (issue #442), so an optimistic overlay that
## dropped it would flash a running build off the board for one turn.
##
## ⛔ **`kit_id` RIDES THE RECORD FOR THE OPPOSITE REASON, AND ITS ABSENCE WAS A DEAD CONTROL.**
## `assign_labor` DOES state the take kit, so the optimistic row must state the kit the command just
## carried — never the CONFIRMED row's, which on a brand-new assignment does not exist. It was not
## recorded at all, and `effective_worker_map`'s pending branch REPLACES the merged row rather than
## patching it, so every pending row rebuilt with `kit_id == ""`. Two things followed. The work
## inspector's `Harvesters` picker opened on NOTHING — no selected entry, an EMPTY FACE, since `""`
## resolves through `KitRoster.display_name_for_id` to `""` — and picking a kit from it re-sent
## `assign_labor`, which re-recorded the row with no kit again, so the face never filled and the
## control read as dead. Worse, `BandPanelController._emit_work_assign` RESTATES `model.kit_id` on
## every `+`/`−` and `Main._kit_token` OMITS an empty one, so a crew edit on a pending row silently
## re-kitted the crew back to the job default — the exact failure that restate exists to prevent.
##
## **THE HUNT WEB ONLY LOOKED IMMUNE.** A herd publishes `default_kit_id`, so the picker's fallback
## resolved a real face there and the blank face never showed; the SILENT RE-KIT was live on both webs.
##
## ⛔ **`material` IS THE `extract` ROW'S OTHER HALF-KEY** (arc #583) and rides the record for
## `kit_id`'s reason: the pending branch REPLACES the merged row rather than patching it, so a
## material left off here is a pending working with no material at all — which would key it apart
## from the confirmed row it is shadowing and leave both drawn.
func record_pending_assign(entity: int, kind: String, workers: int, x: int, y: int, herd_id: String,
		floor: float, improvement: String = SourceForecast.IMPROVEMENT_NONE,
		kit_id: String = KitRoster.NO_KIT_ID, material: String = "",
		move_with_herd: bool = false) -> void:
	if entity < 0:
		return
	var entry: Dictionary = _pending_labor.get(entity, {})
	entry["turn"] = _current_turn
	var assigns: Dictionary = entry.get("assign", {})
	assigns[pending_key(kind, x, y, herd_id, material)] = {
		"kind": kind, "workers": max(0, workers), "x": x, "y": y, "herd_id": herd_id,
		"floor": SourceForecast.clamp_floor(floor), "improvement": improvement,
		"kit_id": kit_id, "material": material,
		# MIGRATION MODE rides the record like the kit: `assign_labor` STATES it (a bare `follow`
		# token, absent = off), and the pending branch of `effective_worker_map` REPLACES the merged
		# row, so a flag left off here would flash a followed hunt back to an ordinary one.
		"move_with_herd": move_with_herd,
	}
	entry["assign"] = assigns
	_pending_labor[entity] = entry
	changed.emit(&"pending")

# ---- THE WITHDRAWAL — a stopped build's one optimistic fact ----------------------------------------
#
# **IT RIDES THE EXISTING PER-BAND RECORD, beside `assign` and `move`** (`docs/plan_standing_upkeep.md`
# §4.7b ④), so `reconcile_pending` and `_prune_pending_entity` cover it with no second lifecycle to
# keep in step.
#
# ⛔ **IT IS KEYED ON THE TURN, NOT ON THE NEXT SNAPSHOT.** The declared build is captured live off
# the allocation, so the recapture an `unqueue` triggers has already dropped it, and so has the
# `improvement` token on the source's own labor row; the overlay only has to bridge the round trip.
#
# What the overlay still covers is the ROUND TRIP: the frame is drawn the instant the `✕` is pressed
# and the recapture is a network hop away, so without it the row sits there until the reply lands.
# Keying on the TURN is what carries it across that window and no further — `reconcile_pending`
# already drops additions on *a snapshot with a NEWER turn*, and this takes the identical rule for
# free by living in the same record.
#
# A withdrawal has nothing to drift against — it removes a row rather than ranking one — which is
# why it survives where the ordering did not.

## **STOP A DECLARATION OPTIMISTICALLY.** The build leaves the work row on the frame the chip is
## pressed rather than a turn later, which is the asymmetry the declaration's own optimistic row
## created.
func pending_unqueues_for(entity: int) -> Dictionary:
	var e: Variant = _pending_labor.get(entity, {})
	if not (e is Dictionary):
		return {}
	var u: Variant = (e as Dictionary).get("unqueue", {})
	return u if u is Dictionary else {}


## ⛔ **IT CLEARS THE IMPROVEMENT; IT DOES NOT DROP THE PENDING RECORD.** `unqueue` withdraws a
## DECLARATION and leaves the take crew standing — and the same record may be holding a pending CREW
## edit on that very source, which dropping it would discard. `effective_worker_map` blanks the
## effective improvement for a withdrawn key instead, so the work row's `⌃` returns to its offer face
## on the same frame without anything else about the row moving.
func record_pending_unqueue(entity: int, kind: String, x: int, y: int, herd_id: String,
		material: String = "") -> void:
	if entity < 0:
		return
	var entry: Dictionary = _pending_labor.get(entity, {})
	entry["turn"] = _current_turn
	var withdrawn: Dictionary = entry.get("unqueue", {})
	withdrawn[pending_key(kind, x, y, herd_id, material)] = true
	entry["unqueue"] = withdrawn
	_pending_labor[entity] = entry
	changed.emit(&"pending")

## The withdrawal's rollback, for a `unqueue` that never left the client — `drop_pending_assign`'s
## rule, one key at a time, so a band's other un-acknowledged edits survive a failed send.
func drop_pending_unqueue(entity: int, key: String) -> bool:
	var entry: Variant = _pending_labor.get(entity, null)
	if not (entry is Dictionary):
		return false
	var withdrawn: Variant = (entry as Dictionary).get("unqueue", {})
	if not (withdrawn is Dictionary) or not (withdrawn as Dictionary).has(key):
		return false
	(withdrawn as Dictionary).erase(key)
	_prune_pending_entity(entity, entry as Dictionary)
	changed.emit(&"pending")
	return true

func record_pending_move(entity: int, x: int, y: int) -> void:
	if entity < 0:
		return
	var entry: Dictionary = _pending_labor.get(entity, {})
	entry["turn"] = _current_turn
	entry["move"] = {"x": x, "y": y}
	_pending_labor[entity] = entry
	changed.emit(&"pending")

## **DROP ONE OPTIMISTIC ENTRY THAT NEVER LEFT THE CLIENT.** The write above is made BEFORE the
## command is handed to the transport, which is right — the card must answer the stepper on the frame
## it was pressed — but nothing rolled it back when the send FAILED. Reported from play: an
## `assign_labor … scout 3` that never reached the server left the Scout card showing three scouts the
## sim had never heard of, until the next turn's `reconcile_pending` quietly took them away. One
## screen, two answers, and the wrong one was the one with the number on it.
##
## **IT DROPS THAT ENTRY AND NOTHING ELSE.** A failure clears the edit that failed; a rollback that
## emptied the whole overlay would discard the player's OTHER un-acknowledged edits on the same band —
## a worse bug than the one it fixes, and one that passes any "the bad entry is gone" check. The
## entity's record itself is pruned only once it is genuinely empty, so a band with a pending MOVE
## keeps it.
##
## Returns whether anything was dropped, so the caller re-renders exactly when there is something to
## re-render.
func drop_pending_assign(entity: int, key: String) -> bool:
	var entry: Variant = _pending_labor.get(entity, null)
	if not (entry is Dictionary):
		return false
	var assigns: Variant = (entry as Dictionary).get("assign", {})
	if not (assigns is Dictionary) or not (assigns as Dictionary).has(key):
		return false
	(assigns as Dictionary).erase(key)
	_prune_pending_entity(entity, entry as Dictionary)
	changed.emit(&"pending")
	return true

## The move twin — same failure, same rule. The move overlay is ONE slot per band rather than a keyed
## set, so the identity is the band alone and there is nothing narrower to name.
func drop_pending_move(entity: int) -> bool:
	var entry: Variant = _pending_labor.get(entity, null)
	if not (entry is Dictionary) or not (entry as Dictionary).has("move"):
		return false
	(entry as Dictionary).erase("move")
	_prune_pending_entity(entity, entry as Dictionary)
	changed.emit(&"pending")
	return true

## Forget a band's pending RECORD once it holds nothing — but only then. `reconcile_pending` walks
## these by entity and an empty husk would be a turn's worth of no-op work; a record still holding the
## band's other un-acknowledged edits must survive untouched.
func _prune_pending_entity(entity: int, entry: Dictionary) -> void:
	var assigns: Variant = entry.get("assign", {})
	if (assigns is Dictionary) and (assigns as Dictionary).is_empty():
		entry.erase("assign")
	# The withdrawal set is the assign map's twin and prunes on the same rule: an empty one is a husk,
	# and a record still holding ANY of the band's three un-acknowledged edits must survive untouched.
	var withdrawn: Variant = entry.get("unqueue", {})
	if (withdrawn is Dictionary) and (withdrawn as Dictionary).is_empty():
		entry.erase("unqueue")
	if entry.has("assign") or entry.has("move") or entry.has("unqueue"):
		_pending_labor[entity] = entry
		return
	_pending_labor.erase(entity)

## Drop pending entries the server has already processed: a snapshot whose turn is NEWER than the
## entry's issue turn is authoritative confirmation (and reflects any clamping). Returns true when it
## dropped anything, so the caller can push the pruned overlay onward.
func reconcile_pending(turn: int) -> bool:
	if _pending_labor.is_empty():
		return false
	var dropped := false
	for entity in _pending_labor.keys():
		var entry: Dictionary = _pending_labor[entity]
		if int(entry.get("turn", -1)) < turn:
			_pending_labor.erase(entity)
			dropped = true
	if dropped:
		changed.emit(&"pending")
	return dropped

# Per-source rate keys whose ABSENCE is meaningful, so they are copied through only when the wire
# assignment carried them (see the loop in `effective_worker_map`). `realized_yield` is the steady
# food average. (Its issue-#337 twins in the trade account went with that axis, arc #527.)
## THE FORECAST'S BAND (`docs/plan_hunt_through_combat.md` §6.4) travels the same presence-sensitive
## way, and for a sharper reason than the rates above: `source_yield_readout` renders a range ONLY
## when the two bounds differ, so a `get(..., 0.0)` default would hand it `0.0–0.0` — equal, and
## therefore silent — on an assignment that never carried them. Copying only what the wire sent keeps
## "no band published" and "the band is a point" the same rendered answer by construction rather than
## by luck.
const OPTIONAL_YIELD_KEYS: Array[String] = [
	# `fodder_yield` is the THIRD account (issue #449) and it rides this list for the plain reason the
	# others do — a key not copied here does not exist as far as the work board is concerned, and a
	# sown hay Field's whole product is this one number. It is the one entry whose absence carries no
	# second meaning: there is no `realized_fodder_yield` to fall back from, so an absent key and a
	# published zero are the same reading (`SourceForecast.fodder_rate_of` says why at length).
	"realized_yield", "fodder_yield",
	SourceForecast.YIELD_RANGE_LOW_KEY, SourceForecast.YIELD_RANGE_HIGH_KEY,
	# The row's own keeping hands, for the same reason: the Work row's crew-split marks read it off
	# the merged row, and a key not copied here does not exist for them.
	SourceForecast.ASSIGNMENT_KEEP_HANDS_KEY,
]

## **THE HANDS ONE MERGED ROW SPENDS**, the client's transcription of
## `LaborAssignment::staffed_total`.
##
static func staffed_total(entry: Dictionary) -> int:
	return maxi(int(entry.get("workers", 0)), 0)

## **THE STAFFED KINDS** (#871) - the rows whose `workers` the SIM strikes from the player's floor
## (`docs/plan_labor_at_scale.md`): forage, hunt, extract, tile, Roadwork and Scout. On them the count the
## player states is a MAX (`max_workers`, `0` = no Max), never a crew - and on Scout the range. Builders, Warrior and the
## bench keep a player-set count, and so does a hunting-by-need row (`move_with_herd`), whose count slot
## is unchanged.
const STAFFED_KINDS: Array[String] = [
	LABOR_KIND_FORAGE, LABOR_KIND_HUNT, HudConst.LABOR_KIND_EXTRACT,
	HudConst.LABOR_KIND_TILE, HudConst.LABOR_KIND_BAND, HudConst.LABOR_KIND_ROADWORK,
	# **SCOUT IS SIM-STAFFED (#875)**: the player states a RANGE in tiles, the sim places the scouts.
	# On its row the pending number is that range (`scouting_state`), the crew stays the settled one.
	HudConst.LABOR_KIND_SCOUT,
]

## The wire keys the three staffing passes publish on a row, copied onto the merged row as integers:
## the player's Max, the hands to hold / reach the floor, the three-way split of `workers` into keepers
## / kitted / bare, and the pass-3 ceiling. **This map is a hand-listed allowlist**, so a key not copied
## here does not exist as far as the work board is concerned. `bare_idle` is a wire bool that rides
## as 0/1 like its neighbours (read back with `!= 0`).
const STAFFED_KEYS: Array[String] = [
	"max_workers", "hold_crew", "reach_crew", "keepers_staffed", "kitted_staffed", "bare_staffed",
	"useful_crew", "bare_idle",
]

## Is this row's crew the sim's? `move_with_herd` is the hunting-by-need row, whose count is not.
static func is_staffed_row(kind: String, move_with_herd: bool = false) -> bool:
	return STAFFED_KINDS.has(kind) and not move_with_herd

## Confirmed labor assignments overlaid with this band's pending assigns, keyed by source/role.
## Each value: {kind, workers, x, y, herd_id, policy, pending: bool, + per-source yield fields}.
func effective_worker_map(band: Dictionary) -> Dictionary:
	var merged: Dictionary = {}
	for a in labor_assignments_of(band):
		if not (a is Dictionary):
			continue
		var kind := String((a as Dictionary).get("kind", "")).strip_edges().to_lower()
		# **THE MATERIAL IS THE `extract` ROW'S OTHER HALF-KEY** (arc #583) and is read off the
		# confirmed row here, so a Wood crew and a Stone crew on ONE tile stay two rows. Empty on
		# every other kind, which `pending_key` ignores.
		var key := pending_key(kind, int(a.get("target_x", -1)), int(a.get("target_y", -1)),
			String(a.get("fauna_id", "")),
			String(a.get("branch", "")) \
				if kind == HudConst.LABOR_KIND_TILE or kind == HudConst.LABOR_KIND_BAND \
				else String(a.get("material", "")))
		merged[key] = {
			"kind": kind, "workers": int(a.get("workers", 0)),
			"branch": String(a.get("branch", "")),
			"x": int(a.get("target_x", -1)), "y": int(a.get("target_y", -1)),
			"herd_id": String(a.get("fauna_id", "")),
			# WHERE THIS CREW STOPS, as a fraction of the source's capacity — the whole of the harvest
			# axis. The decoder always inserts it, so an absent one means "no such assignment"; the
			# default is the sim's own.
			"floor": SourceForecast.clamp_floor(
				float(a.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR))),
			# THE SECOND AXIS (issue #442) — what this crew is BUILDING, "" when nothing. Carried
			# beside the floor everywhere the map is read, so no consumer has to go back to the raw
			# assignment for it.
			"improvement": String(a.get("improvement", "")), "pending": false,
			# **WHAT THIS CREW CARRIES WHEN IT WORKS THE SOURCE** (`docs/plan_standing_upkeep.md`
			# §4.9 item 12c) — the TAKE kit, the left half of the work inspector's kit pair. It is
			# the assignment's own `kit_id`, already resolved by the sim, and it rides this map for
			# the reason every other key here does: **this map is a hand-listed allowlist**, so a key
			# not copied here does not exist as far as the work board is concerned. (That is exactly
			# how the good-shortfall pair below came out empty on a row whose wire carried it.)
			"kit_id": String(a.get("kit_id", "")),
			# The sim's sentence for the hands this take row's hold crew gave a bench order ("" = none).
			HudWorkVocab.ROW_HANDS_TO_BENCH_KEY: String(a.get(HudWorkVocab.ROW_HANDS_TO_BENCH_KEY, "")),
			# MIGRATION MODE (`docs/plan_roaming_bands.md`): the band's camp moves with this hunt's
			# migratory herd. A bool the decoder always writes; absent reads as off.
			"move_with_herd": bool(a.get("move_with_herd", false)),
			# **WHERE THE PLAYER PUT THIS ROW WHEN THE BAND RUNS SHORT** (`docs/plan_standing_upkeep.md`
			# §4.9 item 9b) — one of the three WORDS the decoder writes, normalized here so no reader
			# downstream has to decide what an unrecognised token means. It rides beside the floor for
			# the floor's reason: it is a standing property of the row, and every surface that reads
			# this map reads it.
			"priority": HudWorkVocab.work_priority_of(a.get("priority", "")),
			# Per-source yields (food/turn) for the row headline/tooltip/overhunt flag. `has_yield`
			# gates the readout — a confirmed assignment carries them; a pending one (below) does not.
			"actual_yield": float(a.get("actual_yield", 0.0)),
			"sustainable_yield": float(a.get("sustainable_yield", 0.0)),
			"has_yield": a.has("actual_yield"),
			# Min workers that produced this turn's take — drives the overstaffing note.
			"workers_needed": int(a.get("workers_needed", 0)),
			# Provisions offered but not collected (under-crewed) — drives the muted "· N wasted" note.
			"wasted_yield": float(a.get("wasted_yield", 0.0)),
			# WHEN this source's food lands (index i = i+1 turns from now) — drives the row's arrival
			# tick strip. Empty = "not projected", which renders no strip (never a famine).
			"arrival_schedule": as_schedule(a.get("arrival_schedule", null)),
		}
		for staffed_key in STAFFED_KEYS:
			(merged[key] as Dictionary)[staffed_key] = int((a as Dictionary).get(staffed_key, 0))
		# The PRESENCE-SENSITIVE rate keys, copied through only when the wire carried them:
		# `source_yield_readout` distinguishes "absent" (fall back to the actual/sustainable split)
		# from "present and 0", so a `get(..., 0.0)` default here would silently assert a zero.
		for rate_key in OPTIONAL_YIELD_KEYS:
			if (a as Dictionary).has(rate_key):
				(merged[key] as Dictionary)[rate_key] = float((a as Dictionary)[rate_key])
		# **THE MATERIAL ACCOUNT TRAVELS TOO, AND IT IS NOT A SCALAR** (arc #527 follow-up). It rides
		# beside the list above on the same reasoning one account further out — an inedible quarry's
		# WHOLE product is this vector, and a key not copied here does not exist as far as the work
		# board is concerned — but it cannot ride IN it: every entry there is coerced through
		# `float()`, and an Array through that constructor is a hard script error, not a zero. An
		# absent key and an empty array are one reading (no row), so there is nothing to fall back
		# from here either, and it is copied verbatim rather than normalized: `material_rows_of` is
		# the one normalizer and it lives beside the readouts that spend it.
		if (a as Dictionary).has(SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY):
			(merged[key] as Dictionary)[SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY] = \
				(a as Dictionary)[SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY]
		# **AND SO DOES THE GOOD-SIDE SHORTFALL PAIR** (`docs/plan_standing_upkeep.md` §2.7) — what
		# this row's SOURCE was billed in materials and what the band's store paid toward it. Copied
		# verbatim beside the account above, for the same two reasons: they are ARRAYS, so they cannot
		# ride the `float()`-coerced list; and **this map is a hand-listed allowlist**, so a key not
		# copied here does not exist as far as the work board is concerned — which is exactly how the
		# board's good-shortfall note came out empty on a row whose wire carried both terms.
		#
		# **THE PENDING OVERLAY DELIBERATELY DOES NOT PRESERVE THEM.** A `+`/`−` on a row is a TAKE
		# edit; what the source was billed in goods is settled by the turn, so a pending row states no
		# shortfall until the recapture answers — the same shape `actual_yield` has, and the opposite
		# of `improvement`, which the player is mid-edit on.
		for material_key in [SourceForecast.ASSIGNMENT_MATERIAL_UPKEEP_DEMAND_KEY,
				SourceForecast.ASSIGNMENT_MATERIAL_UPKEEP_SUPPLIED_KEY]:
			if (a as Dictionary).has(material_key):
				(merged[key] as Dictionary)[material_key] = (a as Dictionary)[material_key]
		# **THE SIM'S OWN CREW CEILING FOR THIS ROW**, and it rides presence-sensitively for a
		# sharper reason than the rates above: its `0` is *no crew is useful here* on a HUNT row and
		# *does not apply* on every other one, so a `get(..., 0)` default would assert the first
		# reading about a forage patch and kill its `+`. The board's hunt branch is the only reader
		# (`SourceForecast.with_published_useful_crew`), and an absent key leaves the closed forms
		# answering exactly as they did.
		if (a as Dictionary).has(SourceForecast.ASSIGNMENT_HUNT_USEFUL_WORKERS_KEY):
			(merged[key] as Dictionary)[SourceForecast.ASSIGNMENT_HUNT_USEFUL_WORKERS_KEY] = \
				int((a as Dictionary)[SourceForecast.ASSIGNMENT_HUNT_USEFUL_WORKERS_KEY])
		# **AND HOW FAR THIS ROW'S GEAR REACHES**, presence-sensitively for the ceiling's reason and
		# not the rates': its `0` is the SHARPEST shortfall there is — *this row is staffed and not
		# one of them is outfitted* — so a `get(..., 0.0)` default would assert that of every band
		# whose wire predates the field, and every row on the board would carry a kit warning.
		# Absent means *this row states no coverage*, which is silence.
		if (a as Dictionary).has(SourceForecast.ASSIGNMENT_KIT_WORKERS_HOLDING_KEY):
			(merged[key] as Dictionary)[SourceForecast.ASSIGNMENT_KIT_WORKERS_HOLDING_KEY] = \
				float((a as Dictionary)[SourceForecast.ASSIGNMENT_KIT_WORKERS_HOLDING_KEY])
		# …and its TABLE OF EQUIPMENT, which is what decides whether it is short at all.
		if (a as Dictionary).has(SourceForecast.ASSIGNMENT_KIT_TOE_KEY):
			(merged[key] as Dictionary)[SourceForecast.ASSIGNMENT_KIT_TOE_KEY] = \
				(a as Dictionary)[SourceForecast.ASSIGNMENT_KIT_TOE_KEY]
		# **AND THE WORK PARTY** (`docs/plan_civilization_steps.md` §One work party) — the party keys
		# that say where this row's workers are standing when it is not where the band is. Copied
		# VERBATIM and as a SET: **this map is a hand-listed allowlist**, so a key not copied here
		# does not exist as far as the work board is concerned, and the set is named once
		# (`SourceForecast.ASSIGNMENT_PARTY_KEYS`) rather than spelled out nine times.
		#
		# **Blind rather than presence-sensitive, and that is safe for exactly one reason**: the
		# party's own `party_workers == 0` is the sim's *there is no party*, so an absent key and a
		# published zero are one reading — unlike `kit_workers_holding` above, whose zero is the
		# sharpest shortfall there is.
		for party_key in SourceForecast.ASSIGNMENT_PARTY_KEYS:
			if (a as Dictionary).has(party_key):
				(merged[key] as Dictionary)[party_key] = (a as Dictionary)[party_key]
		# **AND THE HANDS WALKING HOME FROM THIS ROW'S SOURCE** (`HudWorkVocab.row_homeward_line`) —
		# copied blind for the party's reason: `homeward_workers == 0` is the sim's *nobody walking
		# home*, so absent and zero are one reading. They are on no row, so `workers` never counts them.
		for homeward_key in HudWorkVocab.ROW_HOMEWARD_KEYS:
			if (a as Dictionary).has(homeward_key):
				(merged[key] as Dictionary)[homeward_key] = (a as Dictionary)[homeward_key]
		# **HUNTING BY NEED** (`docs/plan_roaming_bands.md` §Hunting by need) — the muster figures of a need
		# row and the lent hands of a donor row. Copied here because **this map is a hand-listed
		# allowlist**: a key not copied does not exist as far as the work board is concerned. Present-
		# only, so an absent key reads as "the wire said nothing" (`turns_until_hunt` in particular).
		for need_key in HudWorkVocab.NEED_ROW_KEYS:
			if (a as Dictionary).has(need_key):
				(merged[key] as Dictionary)[need_key] = (a as Dictionary)[need_key]
	var pend := pending_assigns_for(int(band.get("entity", -1)))
	for key in pend:
		var pd: Dictionary = pend[key]
		# **THE PUBLISHED CREW CEILING SURVIVES A PENDING EDIT**, for the reason `improvement` does:
		# `assign_labor` does not restate it, and blanking it would drop this row back onto the
		# fightless closed form — a HIGHER ceiling — for the one frame between the click and its
		# confirmation, which is precisely the frame the `+` is being clicked in. Its domain (the
		# hands on the row plus the band's idle ones) is unmoved by a `+`/`-` on this same row.
		var settled: Variant = (merged.get(key, {}) as Dictionary).get(
			SourceForecast.ASSIGNMENT_HUNT_USEFUL_WORKERS_KEY, null)
		# **AND THE RANK SURVIVES A PENDING CREW EDIT, for the reason the ceiling above does.**
		# `assign_labor` states no priority — the mark is `work_priority`'s alone — so rebuilding the
		# row from the pending dict would blank a High mark for exactly the frame the `+` is being
		# clicked in, and the player would watch their own prefix flicker off their own press. Read
		# off the CONFIRMED row; a source with no confirmed row at all is a brand-new assignment,
		# which the sim creates at `Normal`, and that is what the normalizer answers for `""`.
		var settled_priority := HudWorkVocab.work_priority_of(
			(merged.get(key, {}) as Dictionary).get("priority", ""))
		# …and the confirmed row's PARTY, read before the rebuild drops it — see the copy below.
		var settled_party: Dictionary = merged.get(key, {})
		# **THERE IS NO BUILD CREW LEFT TO PRESERVE HERE** (`docs/plan_standing_upkeep.md` §2.5). This
		# overlay used to carry the confirmed `improvement_workers` through a pending TAKE edit,
		# because `assign_labor` states no build crew and blanking it made staffed builders read as
		# idle for the turn between the command and its confirmation. The builders are a band-level
		# ROLE now, so their hands are a row of their own that a per-source edit never touches — and
		# the `improvement` below is still preserved for exactly the reason it always was.
		merged[key] = {
			"kind": String(pd.get("kind", "")), "workers": int(pd.get("workers", 0)),
			"x": int(pd.get("x", -1)), "y": int(pd.get("y", -1)),
			"herd_id": String(pd.get("herd_id", "")),
			"floor": SourceForecast.clamp_floor(
				float(pd.get("floor", SourceForecast.DEFAULT_HARVEST_FLOOR))),
			# The improvement the edit LEAVES IN PLACE. `assign_labor` no longer re-asserts (or
			# clears) an improvement — that is the whole point of the split — so a pending crew edit
			# on a cultivating patch must keep showing the build, not blank it for one turn.
			#
			# **A BLANK PENDING IMPROVEMENT DEFERS TO THE CONFIRMED ROW'S.** `assign_labor` never changes
			# an improvement (the build is a separate `BuildRung` command), so a pending entry recorded
			# right after a build was stopped carries `""` and, until the turn ends, masked the server's
			# confirmed build (the Work row offered `⌃` while the tile panel said "not started"). A NON-
			# blank one is a declaration (`Hud._on_work_row_improvement_requested` records the rung it
			# just sent) and wins; with no confirmed row the pending value stands as it is.
			"improvement": String(pd.get("improvement", "")) \
				if String(pd.get("improvement", "")) != "" \
				else String(settled_party.get("improvement", "")), "pending": true,
			"priority": settled_priority,
			# **THE KIT THE COMMAND JUST CARRIED, not the one the confirmed row states.** This is the
			# opposite treatment to `priority` above and to the ceiling above that, and the difference
			# is whether `assign_labor` states the field: it does not state a rank, so a rank is read
			# off the settled row; it DOES state the take kit, so the optimistic row states what was
			# sent. On a brand-new assignment there is no settled row to fall back to anyway, which
			# is the case the work inspector's blank, unselectable kit picker was reported on.
			"kit_id": String(pd.get("kit_id", KitRoster.NO_KIT_ID)),
			# **AND THE FOLLOW FLAG THE COMMAND JUST CARRIED**, the kit's treatment: the command states it.
			"move_with_herd": bool(pd.get("move_with_herd", false)),
			# **AND NO KIT COVERAGE EITHER** (`SourceForecast.ASSIGNMENT_KIT_WORKERS_HOLDING_KEY`),
			# which is the good-shortfall pair's treatment and for the same reason: a `+`/`−` moves
			# the very denominator the coverage is a fraction of, and it re-cuts the band's ledger
			# across every OTHER row as well, so the settled row's pair describes a staffing this
			# band no longer has. The key is simply absent until the recapture answers, and absent
			# is the reading *this row states no coverage*.
			#
			# A pending (optimistic) assign has no confirmed yield yet — render no yield number.
			# Likewise no confirmed workers_needed, so 0 ⇒ "unknown" ⇒ no overstaffing note until
			# the next snapshot resolves what the source actually used.
			"actual_yield": 0.0, "sustainable_yield": 0.0, "has_yield": false,
			"workers_needed": 0,
			# Nor any projected arrivals — the schedule comes from the sim's forward run, so an
			# un-acknowledged edit shows no strip until the next snapshot projects it.
			"arrival_schedule": PackedFloat32Array(),
		}
		if settled != null:
			(merged[key] as Dictionary)[SourceForecast.ASSIGNMENT_HUNT_USEFUL_WORKERS_KEY] = \
				int(settled)
		# **ON A STAFFED ROW THE PENDING NUMBER IS THE MAX, NOT A CREW** (#871). The sim strikes the crew,
		# so the overlay states the Max the player just set and leaves the crew - and its split, and the
		# hold / reach figures - at the settled row's until the recapture answers (the server restaffs at
		# once, so it is one round trip). A brand-new source has no settled row, so it reads a crew of 0.
		if is_staffed_row(String(pd.get("kind", "")), bool(pd.get("move_with_herd", false))):
			for staffed_key in STAFFED_KEYS:
				(merged[key] as Dictionary)[staffed_key] = int(settled_party.get(staffed_key, 0))
			(merged[key] as Dictionary)["workers"] = int(settled_party.get("workers", 0))
			(merged[key] as Dictionary)["max_workers"] = int(pd.get("workers", 0))
		# **AND THE PARTY SURVIVES A PENDING CREW EDIT**, for the ceiling's reason and a sharper one
		# of its own: `LaborAllocation::set_assignment` carries the party across the re-push
		# precisely so that a `−`/`+` does not restart the transit countdown, so a client that
		# blanked the block here would flash a far posting back to a local row — every turn the
		# player adjusted it — and then flash it back on the next snapshot. The figures are LAST
		# turn's for that one frame, which is what every preserved field on this overlay is.
		for party_key in SourceForecast.ASSIGNMENT_PARTY_KEYS:
			if settled_party.has(party_key):
				(merged[key] as Dictionary)[party_key] = settled_party[party_key]
		# …and so do the hands already walking home from it: a pending crew edit sends no one home
		# until the turn answers, so the walk on the settled row is still the one under way.
		for homeward_key in HudWorkVocab.ROW_HOMEWARD_KEYS:
			if settled_party.has(homeward_key):
				(merged[key] as Dictionary)[homeward_key] = settled_party[homeward_key]
		# …and the need row's muster: a pending edit changes nothing the sim has decided for next turn.
		for need_key in HudWorkVocab.NEED_ROW_KEYS:
			if settled_party.has(need_key):
				(merged[key] as Dictionary)[need_key] = settled_party[need_key]
	# **A WITHDRAWAL BLANKS THE IMPROVEMENT AND TOUCHES NOTHING ELSE** (`docs/plan_standing_upkeep.md`
	# §4.7b ④). `unqueue` withdraws a DECLARATION: the crew stays, the floor stays, the banked meter
	# stays — so the one thing that must stop being true on the frame the chip is pressed is that this
	# source is building something. Blanking it here puts the work row's `⌃` back to its offer face on
	# the same frame, off the one map every readout shares.
	for withdrawn_key in pending_unqueues_for(int(band.get("entity", -1))):
		if merged.has(withdrawn_key):
			(merged[withdrawn_key] as Dictionary)["improvement"] = SourceForecast.IMPROVEMENT_NONE
	return merged

## **WHAT THE PLAYER IS DOING ON ONE SOURCE, FOLDED ACROSS EVERY BAND** — `{workers, improvement}`.
## The per-BAND readers above answer "does THIS band work it"; a tile card and an attention producer
## are asking about the source, which several bands may share and which the *panel* band may not be
## one of. Reading `player_band()` there would have called an improved patch unworked whenever the
## crew on it belonged to another band.
##
## Pending-aware, because it reads `effective_worker_map`: a just-issued Cultivate stops the tile card
## reading "Reverting" on the same frame rather than one snapshot later.
##
## `improvement` is the FIRST non-empty one found. At most one improvement is ever in flight on a
## source (the ladder's own rule — an improvement is always the source's next rung), so a second one
## would be a wire contradiction, not a case to merge.
##
## `bands` names the ROSTER to fold over; empty means the INGESTED one, which is what every reader
## running after `ingest_snapshot_bands` wants. The turn-orb attention producers pass the INCOMING
## roster instead — they run BEFORE the ingest (Producer 2's decline diff requires that ordering), so
## the ingested list is still LAST turn's, and a band whose crews the client has not ingested yet
## would read as working nothing at all.
func forage_effort_at(x: int, y: int, bands: Array = []) -> Dictionary:
	return _effort_on(pending_key(LABOR_KIND_FORAGE, x, y, ""), bands)

## The herd twin of `forage_effort_at`, keyed by fauna id — herds MIGRATE, so a herd is never located
## by tile in this model.
func hunt_effort_on(herd_id: String, bands: Array = []) -> Dictionary:
	return _effort_on(pending_key(LABOR_KIND_HUNT, -1, -1, herd_id), bands)

## **`workers` HERE IS THE TAKE CREW ALONE, AND THAT IS NOT THE `staffed_total` OMISSION.** Every
## reader of this answer asks *"is anybody HARVESTING this source"* — the attention producers' unworked
## rung and under-crewed herd, the tile card's worked mark — and a builder takes nothing, so folding
## the build crew in would report a patch nobody is gathering as gathered. What a build is doing here
## is the `improvement` beside it, which those readers have their own use for.
func _effort_on(key: String, bands: Array = []) -> Dictionary:
	var workers := 0
	var improvement := SourceForecast.IMPROVEMENT_NONE
	for band_variant in (bands if not bands.is_empty() else current_player_bands()):
		if not (band_variant is Dictionary):
			continue
		var merged := effective_worker_map(band_variant)
		if not merged.has(key):
			continue
		var m: Dictionary = merged[key]
		workers += int(m.get("workers", 0))
		if improvement == SourceForecast.IMPROVEMENT_NONE:
			improvement = String(m.get("improvement", "")).strip_edges().to_lower()
	return {"workers": workers, "improvement": improvement}

## Optimistic idle = working-age minus **every** hand each effective assignment spends
## (`staffed_total`), minus the bench crew.
##
## **A SITE'S BUILD CREW IS COUNTED ALREADY.** A declared build is worked by its own site's crew
## (`docs/plan_labor_at_scale.md`), drawn from the hands that row spends, so `staffed_total` is the
## row's `workers` and a build adds no hands of its own. **A reader that started filtering this list by
## KIND would put phantom hands back** — a band with three hands on a Cultivate reporting three idle who
## were already spent. The sim's `LaborAllocation::assigned_total` sums the same
## `LaborAssignment::staffed_total`; any disagreement here is the client's.
##
## **A WORKER AT THE BENCH IS ASSIGNED LABOR, AND THE BENCH IS NOT A `LaborTarget`.** A band's people
## are spent on the `labor_assignments` this overlays AND on the crafting bench, and a bench crew is
## nowhere in that map — so netting only the assignments counted those hands as free, and every
## "n idle" the player sees (the WORKFORCE zone's three sites, `FactionRollup`'s faction total)
## over-reported by the crew already standing at the bench, in the reassuring direction. This is the
## same subtraction the sim makes in `BandWorkforce::idle()`, which is what `PopulationCohortState`
## publishes as `idle_workers`.
##
## **IT IS STILL COMPUTED AND NOT READ OFF THE WIRE.** `idle_workers` is last snapshot's answer; the
## `+` steppers gate on an OPTIMISTIC idle so a just-issued assignment counts before the turn
## resolves, which is exactly what `effective_worker_map`'s pending overlay supplies. The bench
## crew is the sim's own staffing and carries no such overlay, so the published crew is the right
## term to subtract.
##
## **NOR ARE HANDS WALKING HOME FROM A STOOD-DOWN PARTY** (#706, `homeward_workers`): on no row and at
## no bench, but not with the band either — the sim's `BandWorkforce::idle()` nets them out until their
## walk ends, so this does too, or every `+` would offer hands the sim refuses.
func effective_idle(band: Dictionary) -> int:
	var assigned := 0
	var merged := effective_worker_map(band)
	for key in merged:
		assigned += staffed_total(merged[key] as Dictionary)
	return max(0, int(band.get("working_age", 0)) - assigned - bench_workers(band)
		- homeward_workers(band) - builders_of(band))

## **THE BAND'S BUILDERS, as the residual of the CONFIRMED wire** (`docs/plan_labor_at_scale.md`,
## "Builds join the site's crew"). The sim staffs a declared build from the site's builders in its
## pass 3 and publishes them on no labor row (`buildersStaffed` rides the source), so the only place
## they exist band-wide is the gap between `working_age` and everything the wire accounts for:
## `working_age - idle_workers - Sum(confirmed rows' workers) - bench - homeward`. `idle_workers` is the
## sim's pass-3 leftover, so what it does not name is the builders. **CONFIRMED rows only** (never the
## pending overlay): a pending edit moves a row's crew before `idle_workers` moves with it, and mixing
## the two would read the player's own press as builders. A band dict with no `idle_workers` key is a
## fixture that states no workforce, and reads as no builders.
func builders_of(band: Dictionary) -> int:
	if not band.has("idle_workers"):
		return 0
	var staffed := 0
	for a in labor_assignments_of(band):
		if a is Dictionary:
			staffed += staffed_total(a as Dictionary)
	return maxi(int(band.get("working_age", 0)) - int(band.get("idle_workers", 0)) - staffed
		- bench_workers(band) - homeward_workers(band), 0)

## **THE HANDS THE NEXT HUNTING-BY-NEED MUSTER TAKES, AND WHICH SEGMENT EACH ONE COMES OUT OF.**
## The muster takes idle hands first, then lends hands off the band's local source rows and the
## bench. The wire keeps every lent hand on its home row/bench (`workers` is the standing crew), so
## the Workforce bar has to move them: each lent hand leaves its row's kind (`by_kind`) or the
## Bench, the idle hands taken leave Idle, and the sum is the one "Out hunting" segment.
## Returns `{idle, by_kind: {kind: n}, bench, total}`. Every term is clamped to the segment it comes
## out of, so the segments still partition `working_age` whatever the wire says.
func hunt_muster_out(band: Dictionary) -> Dictionary:
	var idle_out := mini(maxi(int(band.get(HudWorkVocab.COHORT_IDLE_MUSTERED_KEY, 0)), 0),
		effective_idle(band))
	var by_kind: Dictionary = {}
	var kind_workers: Dictionary = {}
	var merged := effective_worker_map(band)
	for key in merged:
		var m: Dictionary = merged[key]
		var kind := String(m.get("kind", ""))
		kind_workers[kind] = int(kind_workers.get(kind, 0)) + staffed_total(m)
		by_kind[kind] = int(by_kind.get(kind, 0)) + maxi(int(m.get("lent_to_hunt", 0)), 0)
	var total := idle_out
	for kind in by_kind.keys():
		by_kind[kind] = mini(int(by_kind[kind]), int(kind_workers.get(kind, 0)))
		total += int(by_kind[kind])
	var bench_out := 0
	var bench_variant: Variant = band.get(HudCraftingVocab.BAND_BENCH_KEY, {})
	if bench_variant is Dictionary:
		bench_out = mini(maxi(int((bench_variant as Dictionary).get(
			HudCraftingVocab.BENCH_LENT_TO_HUNT_KEY, 0)), 0), bench_workers(band))
	return {"idle": idle_out, "by_kind": by_kind, "bench": bench_out, "total": total + bench_out}

## **THE IDLE COUNT THE PLAYER IS TOLD, in ONE place** (the People bar's Idle segment, the idle card,
## the faction page's totals and rows, the orb's "N idle workers" alert all read this). It is
## `effective_idle` (pending-aware, net of every row, the bench and hands walking home) less the idle
## hands the next hunting-by-need muster takes, which read as out hunting, i.e. as working.
func people_idle(band: Dictionary) -> int:
	return maxi(effective_idle(band) - int(hunt_muster_out(band)["idle"]), 0)

## `{working, idle}` over a band's working-age people: `idle` is `people_idle`, `working` is the rest of
## `working_age`. With the children and the elders they sum to the band's `size`.
func people_split(band: Dictionary) -> Dictionary:
	var idle := people_idle(band)
	return {"working": maxi(int(band.get("working_age", 0)) - idle, 0), "idle": idle}

## What the working people are doing: `{part label: count}`, non-zero parts only, in a fixed order
## (`HudWorkVocab.WORKING_PART_*`). The hands the next hunt muster takes move from their row (or the
## bench) to Out hunting. The parts are the working segment's tooltip; the bar does not draw them.
func working_breakdown(band: Dictionary) -> Dictionary:
	var forage_workers := 0
	var hunt_workers := 0
	var extract_workers := 0
	var merged := effective_worker_map(band)
	for key in merged:
		var m: Dictionary = merged[key]
		var workers := int(m.get("workers", 0))
		match String(m.get("kind", "")):
			SourceForecast.LABOR_KIND_FORAGE: forage_workers += workers
			SourceForecast.LABOR_KIND_HUNT: hunt_workers += workers
			HudConst.LABOR_KIND_EXTRACT, HudConst.LABOR_KIND_TILE, HudConst.LABOR_KIND_BAND:
				extract_workers += workers
	var muster_out := hunt_muster_out(band)
	var out_by_kind: Dictionary = muster_out["by_kind"]
	forage_workers -= int(out_by_kind.get(SourceForecast.LABOR_KIND_FORAGE, 0))
	hunt_workers -= int(out_by_kind.get(SourceForecast.LABOR_KIND_HUNT, 0))
	extract_workers -= int(out_by_kind.get(HudConst.LABOR_KIND_EXTRACT, 0))
	# Builders are the SITES' own crews (`build_crews`), counted on their sources; scout, warrior and the
	# roadwork pool are the Roles.
	var role_workers := int(effective_role_workers(band, HudConst.LABOR_KIND_SCOUT).get("workers", 0)) \
		+ int(effective_role_workers(band, HudConst.LABOR_KIND_WARRIOR).get("workers", 0)) \
		+ int(effective_role_workers(band, HudConst.LABOR_KIND_ROADWORK).get("workers", 0))
	var parts: Dictionary = {}
	for spec in [
		[HudWorkVocab.WORKING_PART_FORAGE, forage_workers],
		[HudWorkVocab.WORKING_PART_HUNT, hunt_workers],
		[HudWorkVocab.WORKING_PART_EXTRACT, extract_workers],
		[HudWorkVocab.WORKING_PART_ROLES, role_workers],
		[HudWorkVocab.WORKING_PART_BUILD, builders_of(band)],
		[HudWorkVocab.WORKING_PART_BENCH, bench_workers(band) - int(muster_out["bench"])],
		[HudWorkVocab.WORKING_PART_HOMEWARD, homeward_workers(band)],
		[HudWorkVocab.WORKING_PART_OUT_HUNTING, int(muster_out["total"])],
	]:
		if int(spec[1]) > 0:
			parts[String(spec[0])] = int(spec[1])
	return parts

## Hands of a stood-down far party still walking home (`PopulationCohortState.homewardWorkers`) —
## out of the idle pool until they arrive. 0 = nobody walking home.
func homeward_workers(band: Dictionary) -> int:
	return max(0, int(band.get(HudWorkVocab.HOMEWARD_WORKERS_KEY, 0)))

## The crew standing at the band's crafting bench (`PopulationCohortState.bench.workers`) — spent
## labor that carries no `LaborAssignment`, hence its own reader. Beside `effective_idle` because it
## is that function's third term.
func bench_workers(band: Dictionary) -> int:
	var bench_variant: Variant = band.get(HudCraftingVocab.BAND_BENCH_KEY, {})
	if not (bench_variant is Dictionary):
		return 0
	var bench: Dictionary = bench_variant
	return max(0, int(bench.get(HudCraftingVocab.BENCH_WORKERS_KEY, 0)))

## **THE HANDS THE PLAYER CAN STILL ORDER ONTO A PLAYER-SET CREW — the ONE sum every such ceiling
## reads** (Scout, Warrior, Builders, a party's crew). Sim-staffed crews are what is
## left AFTER the player's own orders, so they never block one: the ceiling is `effective_idle` plus the
## crews standing on the staffed rows (`STAFFED_KINDS`, a hunting-by-need row excluded as its count is
## the player's), which the sim re-staffs from whatever remains. With every hand on a staffed row
## `effective_idle` is 0 and a ceiling built on it alone pins every stepper at zero.
##
## **NO DOUBLE COUNT**: the staffed rows' `workers` are the wire's (a staffed row carries no pending
## crew), and a player-set edit's own pending crew sits in `effective_idle`'s subtraction, so raising a
## stepper lowers this by exactly what it raised and the staffed rows shrink on the next snapshot,
## never locally. A staffed row's OWN display is untouched — it still reads `workers`.
func orderable_hands(band: Dictionary) -> int:
	return effective_idle(band) + staffed_crews_total(band)

## Σ crews on the sim-staffed rows (`is_staffed_row`), read off the same merged map `effective_idle` nets.
func staffed_crews_total(band: Dictionary) -> int:
	var total := 0
	var merged := effective_worker_map(band)
	for key in merged:
		var row: Dictionary = merged[key]
		if is_staffed_row(String(row.get("kind", "")), bool(row.get("move_with_herd", false))):
			total += staffed_total(row)
	return total

## **DOES THIS BAND HOLD A ROW ON THIS SOURCE?** (#871) - pending-aware, and the test `Work` and the
## compose sheets use for "the band works it". A staffed row can read a crew of ZERO (nobody free, or the
## source under its floor) and is still worked, so a crew count is no longer the test.
func has_hunt_row(band: Dictionary, herd_id: String) -> bool:
	return effective_worker_map(band).has(pending_key(LABOR_KIND_HUNT, -1, -1, herd_id))

func has_forage_row(band: Dictionary, x: int, y: int) -> bool:
	return effective_worker_map(band).has(pending_key(LABOR_KIND_FORAGE, x, y, ""))

func has_extract_row(band: Dictionary, x: int, y: int, material: String) -> bool:
	return effective_worker_map(band).has(
		pending_key(HudConst.LABOR_KIND_EXTRACT, x, y, "", material))

## Effective worker count on ONE forage tile, overlaying any pending value (the single-source scalar
## twin of `effective_worker_map` — beside it because it reads the same pending overlay + confirmed base).
func effective_forage_workers(band: Dictionary, x: int, y: int) -> int:
	return int(effective_worker_map(band).get(pending_key(LABOR_KIND_FORAGE, x, y, ""), {}).get(
		"workers", 0))

## **THE PLAYER'S MAX ON ONE SOURCE, PENDING-AWARE** (#871) - `0` = no Max. A staffed row's pending edit
## states the Max (the crew is the sim's), so these three are what a sheet seeds its Max stepper from.
func effective_forage_max(band: Dictionary, x: int, y: int) -> int:
	return int(effective_worker_map(band).get(pending_key(LABOR_KIND_FORAGE, x, y, ""), {}).get(
		"max_workers", 0))

func effective_hunt_max(band: Dictionary, herd_id: String) -> int:
	return int(effective_worker_map(band).get(pending_key(LABOR_KIND_HUNT, -1, -1, herd_id), {}).get(
		"max_workers", 0))

func effective_extract_max(band: Dictionary, x: int, y: int, material: String) -> int:
	return int(effective_worker_map(band).get(
		pending_key(HudConst.LABOR_KIND_EXTRACT, x, y, "", material), {}).get("max_workers", 0))

## Effective worker count hunting ONE herd, overlaying any pending value.
func effective_hunt_workers(band: Dictionary, herd_id: String) -> int:
	return int(effective_worker_map(band).get(pending_key(LABOR_KIND_HUNT, -1, -1, herd_id), {}).get(
		"workers", 0))

## > ### ⛔ RETIRED — `upkeep_pool_state`, the Agriculture/Husbandry pool's summed bill
## >
## > It summed each web's per-source `{demand, supplied, shortfall}` for the POOL cards. Those pools
## > are gone (`docs/plan_site_crews.md`): a patch or a herd is kept by its OWN crew, so each row states
## > its own bill (`upkeep_demand` / `upkeep_supplied` / `upkeep_hands`) and nothing sums them.

## **THE `roadwork` POOL'S STATE — read off the COHORT, never summed from the road rows** (arc #532).
##
## ⛔ **THE SIM SUMS IT AND THE CLIENT MUST NOT.** `routes` rows are fog-filtered, so a road out of
## sight would silently drop out of a client-side total while the band certainly still owes its
## keeping — `fodder_need`'s rule, load-bearing for the identical reason. The sim sums these three
## over the roads under the band's OWN tile (there is no radius) precisely so no client has to.
##
## Three published fields and no arithmetic: `demand − supplied == shortfall` holds verbatim on the
## wire, so the shortfall rides out as its own key rather than being re-derived by whoever reads it.
## The demand is summed BEFORE the head-count gate sim-side, so a band with nobody on `roadwork`
## reports the bill it is FAILING to pay rather than a reassuring zero — it is the alarm.
##
## **It carries no `POOL_PER_WORKER_TURN_KEY`, and it does not need one**: the two food webs project
## their supply from the pool's own hands because `upkeep_supplied` there is a per-source share capped
## by that source's demand. This pool's supply is the band's OWN contribution across every road it
## stands on, and the shortfall beside it is the sim's answer to "did that cover it", so there is
## nothing left for a projection to decide.
func roadwork_pool_state(band: Dictionary) -> Dictionary:
	return {
		"demand": float(band.get("roadwork_demand", SourceForecast.NO_UPKEEP_DEMAND)),
		"supplied": float(band.get("roadwork_supplied", SourceForecast.NO_UPKEEP_DEMAND)),
		"shortfall": float(band.get("roadwork_shortfall", SourceForecast.NO_UPKEEP_DEMAND)),
	}

## **WHICH WAY THIS BAND SPLITS A POOL IT CANNOT STRETCH** — `PopulationCohortState.upkeepFundMode`,
## normalized to one of the two tokens `upkeep_mode` takes.
##
## **AN EMPTY VALUE READS AS `spread`, and that is the sim's own rule**: empty is only ever a frame
## the sim did not write, and an unstated policy singles nobody out. Anything unrecognised reads the
## same way rather than being echoed back — the control that renders this offers exactly two choices,
## so a third token would light neither and leave the band looking unset.
func upkeep_fund_mode(band: Dictionary) -> String:
	var mode := String(band.get("upkeep_fund_mode", "")).strip_edges().to_lower()
	return mode if mode == HudConst.UPKEEP_FUND_MODE_PRIORITY else HudConst.UPKEEP_FUND_MODE_SPREAD

## Effective worker count on a band-wide ROLE (scout/warrior), overlaying any pending value — the
## role twin of `effective_forage_workers` / `effective_hunt_workers`. Roles key by kind alone (one
## band-wide slot each), so there is no tile/herd to pass. Returns `{workers, pending}` because the
## role CARDS tint their title amber while an optimistic edit is unconfirmed.
func effective_role_workers(band: Dictionary, kind: String) -> Dictionary:
	var key := pending_key(kind, -1, -1, "")
	var pend := pending_assigns_for(int(band.get("entity", -1)))
	if kind == HudConst.LABOR_KIND_SCOUT:
		# **SCOUT'S PENDING NUMBER IS A RANGE** (#875): `workers` stays the staffed scouts the wire
		# last published (the People bar's segment reads it), `range` is the overlaid ask.
		var state := scouting_state(band)
		return {"workers": int(state["workers"]), "range": int(state["range"]),
			"pending": pend.has(key)}
	if pend.has(key):
		return {"workers": int((pend[key] as Dictionary).get("workers", 0)), "pending": true}
	return {"workers": workers_for_role(band, kind), "pending": false}

## **THE SCOUT ROW'S SETTLED FIGURES, WITH THE PENDING RANGE OVERLAID** (#875) -
## `{range, reach, workers, kitted}`. `range` is the tiles past the local range the player asked for
## (the pending command's number while one is un-acknowledged, else the row's `scouting_range`; 0 with
## no row); `workers` / `kitted` are the staffed scouts and the geared ones among them.
##
## **A PENDING RANGE READS AS REACHED**: the staffing that answers it is the sim's, so until the
## recapture lands the card claims no shortfall it cannot know about - `reach` follows the ask, and the
## counts are the settled ones.
func scouting_state(band: Dictionary) -> Dictionary:
	# A tribe member's range is the tribe's (#862): the row's own `scouting_range` is not the ask.
	if in_tribe(band):
		return _scouting_state_of(band, int(band.get("tribe_scouting_range", 0)), false)
	return _scouting_state_of(band, -1, true)

## A band that belongs to a formed tribe: `tribe_name` is empty for a band in none.
static func in_tribe(band: Dictionary) -> bool:
	return String(band.get("tribe_name", "")) != ""

## `forced_range` < 0 reads the row's own range; `overlay_pending` lets a pending command replace it.
func _scouting_state_of(band: Dictionary, forced_range: int, overlay_pending: bool) -> Dictionary:
	var row: Dictionary = {}
	for entry in labor_assignments_of(band):
		if entry is Dictionary and String((entry as Dictionary).get("kind", "")).to_lower() \
				== HudConst.LABOR_KIND_SCOUT:
			row = entry
			break
	var pend := pending_assigns_for(int(band.get("entity", -1)))
	var key := pending_key(HudConst.LABOR_KIND_SCOUT, -1, -1, "")
	var wanted := int(row.get("scouting_range", 0)) if forced_range < 0 else forced_range
	var reach := int(row.get("scouting_reach", 0))
	if overlay_pending and pend.has(key):
		wanted = int((pend[key] as Dictionary).get("workers", 0))
		reach = wanted
	return {"range": wanted, "reach": reach, "workers": int(row.get("workers", 0)),
		"kitted": int(row.get("kitted_staffed", 0))}

## The stepper's ceiling: `PopulationCohortState.scoutingRangeMax`.
static func scouting_range_max(band: Dictionary) -> int:
	return maxi(int(band.get("scouting_range_max", 0)), 0)

## > ### ⛔ RETIRED — `role_assignment_of`, THE POOL ROW'S RAW GEAR PAIR
## >
## > It read: *"THE BAND'S STANDING ROW FOR ONE ROLE, RAW … the POOLS cards need the row's own
## > published gear pair (`kit_workers_holding` over `workers`) and `workers_for_role` below throws
## > everything but the head count away."* Every word of that described the reader it existed for, and
## > `docs/plan_pool_toe.md` §4 deleted the QUESTION rather than the reader: a pool row publishes
## > `kitId` `""` and `kitWorkersHolding == workers`, the *nothing to be short of* reading, so the
## > pair it returned can no longer state a shortfall for anybody. A pool's gear is
## > `pool_toe_for`'s now.
## >
## > **Its pending caveat outlived it and is stated where it is still true**
## > (`BandPanelController._pool_toe_settled_rows`): a settled per-pool reading describes the staffing
## > the TURN resolved, so the caller gates on `effective_role_workers`' `pending` flag rather than
## > quoting a requirement the `+` just moved.

## Workers currently on a band-wide role (scout/warrior); 0 when unstaffed. The role sibling of
## `workers_for_forage` / `workers_for_hunt`.
func workers_for_role(band: Dictionary, kind: String) -> int:
	for entry in labor_assignments_of(band):
		if entry is Dictionary and String((entry as Dictionary).get("kind", "")).to_lower() == kind:
			return int((entry as Dictionary).get("workers", 0))
	return 0

## **THE KIT THE SIM HAS THIS ROLE RESOLVED TO** — the band's own row's `LaborAssignment.kitId`,
## `KitRoster.NO_KIT_ID` when the role is unstaffed (no row at all).
##
## `static` because it reads the band dict and nothing else: the role CARD and the two compose sheets
## both need it, and a second private copy is how one of them comes to read `kit_id` off the wrong
## row.
static func role_kit_id(band: Dictionary, kind: String) -> String:
	for entry in labor_assignments_of(band):
		if entry is Dictionary and String((entry as Dictionary).get("kind", "")).to_lower() == kind:
			return String((entry as Dictionary).get("kit_id", KitRoster.NO_KIT_ID))
	return KitRoster.NO_KIT_ID

## Coerce a wire `arrival_schedule` to a PackedFloat32Array. The native decoder already hands over a
## packed array; a fixture (or an absent field) may hand over a plain Array or null.
static func as_schedule(value: Variant) -> PackedFloat32Array:
	if value is PackedFloat32Array:
		return value
	var packed := PackedFloat32Array()
	if value is Array:
		for amount in (value as Array):
			packed.push_back(float(amount))
	return packed

## A band's `labor_assignments` array, or [] when the snapshot carried none (pure read of the band
## dict). `static` + PUBLIC so `DetailFormat` / `AttentionController` reach it as a class-name static
## (`HudBandLaborState.labor_assignments_of`) instead of a fourth private copy or a Callable injection;
## a static is callable unqualified from this class's own methods, which is how the four readers below
## reach it.
static func labor_assignments_of(band: Dictionary) -> Array:
	var v: Variant = band.get("labor_assignments", [])
	return v if v is Array else []

## The wire's per-`(pool, item)` TOE row (`docs/plan_pool_toe.md` §4), decoded onto the band dict by
## `native/src/dict/population.rs` as `pool_toe`.
const POOL_TOE_KEY := "pool_toe"
const POOL_TOE_POOL_KEY := "pool"
const POOL_TOE_ITEM_KEY := "item_id"
const POOL_TOE_REQUIRED_KEY := "required"
const POOL_TOE_FILLED_KEY := "filled"

## **ONE POOL'S TABLE OF EQUIPMENT — the rows of `pool_toe` whose `pool` is this one, in wire order.**
##
## ⛔ **`pool` IS THE LABOR-ROLE TOKEN**, the same spelling `LaborAssignment.kind` publishes for the
## row — `roadwork`, the one band-wide pool left (`docs/plan_site_crews.md` §2.4) — so a pool line
## joins its lines on a string it already holds and this layer keeps no table of its own.
##
## ⛔ **NOTHING IS DROPPED HERE, AND AN ABSENT ROW AND A FILLED ROW ARE DIFFERENT SENTENCES.** A line
## exists only where `required > 0`, and a pool whose requirement was MET keeps its line with
## `filled == required` — so *this pool wants nothing of this item* is the row being ABSENT and *it
## wanted some and got all of it* is the equality. A filter that dropped filled rows here would
## destroy the only distinction the vector carries; what renders is the reader's decision.
static func pool_toe_for(band: Dictionary, pool: String) -> Array:
	var lines: Array = []
	var v: Variant = band.get(POOL_TOE_KEY, [])
	if not (v is Array):
		return lines
	for row_variant in (v as Array):
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if String(row.get(POOL_TOE_POOL_KEY, "")) == pool:
			lines.append(row)
	return lines

## The wire's per-keeping-pool CREW row (issue #715), decoded onto the band dict by
## `native/src/dict/population.rs` as `pool_crew`.
const POOL_CREW_KEY := "pool_crew"
const POOL_CREW_POOL_KEY := "pool"
const POOL_CREW_IDLE_KEY := "idle_keepers"
## **THE HEAD COUNT THE IDLE FIGURE WAS STRUCK AGAINST** — the keepers this pool held when the turn
## SETTLED it, which is not necessarily the number the band's labor row carries now.
const POOL_CREW_KEEPERS_KEY := "keepers"

## **ONE KEEPING POOL'S CREW ACCOUNT — `{idle_keepers, keepers}`, BOTH TERMS OR NEITHER.** `{}` for a
## pool the wire states nothing about, which is the answer and not a zero: see the absent-row rule
## below.
##
## ⛔ **THE TWO ARE ONE READING AND THIS CLIENT MAY NOT SEPARATE THEM.** `idle_keepers` is *how many
## keepers this pool employed on nothing at all this turn*, struck against `keepers` — the staffing
## the TURN resolved. A labor row is edited the instant the player presses the stepper, OUTSIDE the
## turn, so between a press and the next resolution the row already carries the new count while
## `idle_keepers` still describes the old one. A reader holding the idle figure alone cannot tell
## which of those two worlds it is in. The sim writes the pair at one seam deliberately; a
## convenience reader for the idle half alone is how a caller comes to anchor its projection on the
## band's own row and subtract the pending count from itself — the live-game defect that returned
## `0` on the frame the player staffed a pool (issue #715 follow-up). It was exactly that shape and
## it is why `pool_crew_idle_for` is retired below.
##
## ⛔ **IT IS READ, NEVER DERIVED.** The card's own `supply` figure is a projection off a NOTIONAL
## kit — it knows neither which tools the settlement actually handed this pool nor that the sim puts
## leftover hands back BARE onto sites still carrying a deficit — so a client-side *this keeper is
## idle* is wrong in exactly the cases that top-up exists for. `idle_keepers` is struck AFTER the
## top-up, which is what makes it mean *these people did nothing at all*.
##
## **BOTH ARE IN KEEPERS AND BOTH ARE FLOATS**, a pool's share arithmetic being continuous: `1.68`
## keepers left standing is an ordinary reading rather than a rounding artefact, and a caller
## subtracting against the head count casts nothing.
## ⛔ **`pool` IS THE LABOR-ROLE TOKEN**, `pool_toe_for`'s rule verbatim, so a card resolves its crew
## row and its table of equipment off the one `kind` token it already holds. The vocabulary is the ONE
## keeping pool left — `roadwork` (`docs/plan_site_crews.md` §2.4).
##
## ⛔ **AN ABSENT ROW IS `{}` AND IT IS NOT A PAIR OF ZEROES.** A row exists for every keeping pool
## the cohort CAN HOLD — `roadwork` for a band, none for an anonymous cohort, which keeps no roads —
## whether or not it staffs it, so within that set `0.0 / 0.0` genuinely means *this pool employed
## every hand it was given*, and a missing row means *this cohort has no such pool* (as does any frame
## the wire never wrote). Answering those with zeroes would hand a projecting caller an anchor of `0`
## and a whole head count of phantom idle keepers; the empty dict makes the caller say so.
static func pool_crew_for(band: Dictionary, pool: String) -> Dictionary:
	var v: Variant = band.get(POOL_CREW_KEY, [])
	if not (v is Array):
		return {}
	for row_variant in (v as Array):
		if not (row_variant is Dictionary):
			continue
		var row: Dictionary = row_variant
		if String(row.get(POOL_CREW_POOL_KEY, "")) == pool:
			return {
				POOL_CREW_IDLE_KEY: maxf(float(row.get(POOL_CREW_IDLE_KEY, 0.0)), 0.0),
				POOL_CREW_KEEPERS_KEY: maxf(float(row.get(POOL_CREW_KEEPERS_KEY, 0.0)), 0.0),
			}
	return {}

## > ### ⛔ RETIRED — `pool_crew_idle_for`, THE IDLE HALF ON ITS OWN
## >
## > It answered `idle_keepers` alone, defaulting to `0.0` for a pool with no row, and its one caller
## > (`BandPanelController._projected_pool_idle`) then took its delta against the band's own labor
## > row. That row moves the instant the player presses the stepper — the server applies an assign
## > OUTSIDE the turn — so in the live game both sides of that subtraction had already moved and the
## > projection collapsed to the stale figure. `pool_crew_for` above hands back the ANCHOR with the
## > figure so the delta can be struck where it belongs, and there is no longer a way to ask for one
## > without the other.

# ---- Player band roster + per-source labor readers -----------------------------------------------

## The player bands the band-picker lists. Normally `_player_bands` (captured each snapshot); falls back
## to `[_player_band]` when only the single band was seeded (e.g. the ui_preview harness, or before the
## first alerts pass) so the dropdown is always populated.
func current_player_bands() -> Array:
	if not _player_bands.is_empty():
		return _player_bands
	return [_player_band] if not _player_band.is_empty() else []

## Resolve a listed player band by its entity id; {} if it is no longer present.
func player_band_by_entity(entity: int) -> Dictionary:
	for b in current_player_bands():
		if b is Dictionary and int((b as Dictionary).get("entity", -1)) == entity:
			return b
	return {}

## **THE SAME BAND, REACHED FROM THE OTHER HANDLE** — its durable `BandId`, which is what the SIM
## names a band by. `player_band_by_entity` above answers the client-local handle every overlay reader
## keys on; this one exists for the single direction that cannot use it, an event's `band=` detail
## token arriving from the wire (`EventDockPanel.band_work_tab_requested`).
##
## **THE ROSTER IS THE ONLY PLACE THE TWO HANDLES MEET**, which is why the join is here and not at
## either end of that hop: the dock holds no entities and `BandPanelController` takes no `band_id`.
## `{}` when the roster does not know the id — a band that starved out, or a row still held from
## before a resync.
func player_band_by_band_id(band_id: int) -> Dictionary:
	for b in current_player_bands():
		if b is Dictionary and int((b as Dictionary).get("band_id", -1)) == band_id:
			return b
	return {}

## The band's standing FORAGE assignment on (x,y) — `{}` when it works no such tile. The one lookup
## behind the worker count, the seeded policy and the drawer's standing summary, so the three can
## never read different assignments.
func forage_assignment_of(band: Dictionary, x: int, y: int) -> Dictionary:
	for entry in labor_assignments_of(band):
		if not (entry is Dictionary):
			continue
		var a: Dictionary = entry
		if String(a.get("kind", "")).to_lower() == LABOR_KIND_FORAGE \
				and int(a.get("target_x", -1)) == x and int(a.get("target_y", -1)) == y:
			return a
	return {}

## The band's standing EXTRACT assignment on ONE WORKING — `{}` when it works no such deposit
## (arc #583). The deposit twin of `forage_assignment_of`.
##
## ⛔ **IT MATCHES ON THE TILE *AND* THE MATERIAL**, because that pair is the working's identity: a
## band cutting timber and quarrying rock on one hex holds TWO rows, and a tile-only match would hand
## the Stone stepper the Wood crew's count.
func extract_assignment_of(band: Dictionary, x: int, y: int, material: String) -> Dictionary:
	for entry in labor_assignments_of(band):
		if not (entry is Dictionary):
			continue
		var a: Dictionary = entry
		if String(a.get("kind", "")).to_lower() == HudConst.LABOR_KIND_EXTRACT \
				and int(a.get("target_x", -1)) == x and int(a.get("target_y", -1)) == y \
				and String(a.get("material", "")) == material:
			return a
	return {}

## Workers currently on ONE working; 0 when nobody is cutting it.
func workers_for_extract(band: Dictionary, x: int, y: int, material: String) -> int:
	return int(extract_assignment_of(band, x, y, material).get("workers", 0))

## Effective worker count on ONE working, overlaying any pending value —
## `effective_forage_workers`' twin, and it keys through the material for `extract_assignment_of`'s
## reason.
func effective_extract_workers(band: Dictionary, x: int, y: int, material: String) -> int:
	return int(effective_worker_map(band).get(
		pending_key(HudConst.LABOR_KIND_EXTRACT, x, y, "", material), {}).get("workers", 0))

## The band's standing HUNT assignment on `herd_id` — `{}` when it hunts no such herd. The herd twin
## of `forage_assignment_of`.
func hunt_assignment_of(band: Dictionary, herd_id: String) -> Dictionary:
	for entry in labor_assignments_of(band):
		if not (entry is Dictionary):
			continue
		var a: Dictionary = entry
		if String(a.get("kind", "")).to_lower() == LABOR_KIND_HUNT and String(a.get("fauna_id", "")) == herd_id:
			return a
	return {}

## Whether the band's hunt row on `herd_id` has migration mode on (CONFIRMED row; seeds the sheet's box).
func move_with_herd_for_hunt(band: Dictionary, herd_id: String) -> bool:
	return bool(hunt_assignment_of(band, herd_id).get("move_with_herd", false))

## Workers currently foraging a specific in-range tile; 0 when unstaffed.
func workers_for_forage(band: Dictionary, x: int, y: int) -> int:
	return int(forage_assignment_of(band, x, y).get("workers", 0))

## Workers currently hunting a specific herd; 0 when unstaffed.
func workers_for_hunt(band: Dictionary, herd_id: String) -> int:
	return int(hunt_assignment_of(band, herd_id).get("workers", 0))

## The ESCAPEMENT FLOOR of the band's existing hunt on `herd_id`, else the default. The wire always
## carries the field (the decoder inserts it unconditionally), so an ABSENT one means no such
## assignment — which is exactly when the default is the right answer for a picker being seeded.
func floor_for_hunt(band: Dictionary, herd_id: String) -> float:
	var assignment := hunt_assignment_of(band, herd_id)
	if not assignment.has("floor"):
		return DEFAULT_HARVEST_FLOOR
	return SourceForecast.clamp_floor(float(assignment["floor"]))

## **THE FLOOR A BLOCKED ESCAPEMENT BUILD WAS GATED ON**: the escapement floor of the first player band
## working this source, `-1` (`DetailFormat.BLOCKED_FLOOR_UNKNOWN`) where none does. Unlike
## `floor_for_hunt` it never answers the default for a source nobody works — a reason quoting a floor
## nobody set would be a made-up number.
func working_floor_hunt(herd_id: String) -> float:
	for band_variant in current_player_bands():
		if band_variant is Dictionary:
			var a := hunt_assignment_of(band_variant, herd_id)
			if a.has("floor"):
				return SourceForecast.clamp_floor(float(a["floor"]))
	return DetailFormat.BLOCKED_FLOOR_UNKNOWN

func working_floor_forage(x: int, y: int) -> float:
	for band_variant in current_player_bands():
		if band_variant is Dictionary:
			var a := forage_assignment_of(band_variant, x, y)
			if a.has("floor"):
				return SourceForecast.clamp_floor(float(a["floor"]))
	return DetailFormat.BLOCKED_FLOOR_UNKNOWN

## The plant twin: the floor of the band's existing forage on (x,y), else the default.
func floor_for_forage(band: Dictionary, x: int, y: int) -> float:
	var assignment := forage_assignment_of(band, x, y)
	if not assignment.has("floor"):
		return DEFAULT_HARVEST_FLOOR
	return SourceForecast.clamp_floor(float(assignment["floor"]))

## …and the DEPOSIT twin: the floor of the band's existing `extract` row on ONE working, else the
## default. Keyed through the `(tile, material)` pair for `extract_assignment_of`'s reason.
##
## ⛔ **A REOPENED SHEET SEEDS FROM THE ASSIGNMENT, NEVER FROM `DepositState.floor`** — the crop
## seeding rule one section over, and for its reason. That wire field is the SOURCE's reading, kept at
## the deepest floor any band cutting the working named, so seeding a dial from it silently adopts
## another band's order; and on a working nobody has opened it is `0`, which is *strip it bare* — the
## one value that must never be reached by accident. The assignment is the record of what THIS band
## asked for, and its absence is exactly when the default is the right answer.
func floor_for_extract(band: Dictionary, x: int, y: int, material: String) -> float:
	var assignment := extract_assignment_of(band, x, y, material)
	if not assignment.has("floor"):
		return DEFAULT_HARVEST_FLOOR
	return SourceForecast.clamp_floor(float(assignment["floor"]))

## **THE SECOND AXIS** (issue #442) — what the band's existing hunt on `herd_id` is BUILDING, or
## `IMPROVEMENT_NONE` when it builds nothing. Validated against the animal ladder so a mis-spelled or
## cross-web value reads as "building nothing" rather than driving a control the source cannot offer.
func improvement_for_hunt(band: Dictionary, herd_id: String) -> String:
	return _validated_improvement(hunt_assignment_of(band, herd_id), find_world_herd(herd_id))

## The plant twin: what the band's existing forage on (x,y) is building.
func improvement_for_forage(band: Dictionary, x: int, y: int) -> String:
	return _validated_improvement(forage_assignment_of(band, x, y),
		forage_patch_lookup().get(Vector2i(x, y), {}))

## A verb counts as a build only when the SOURCE's own ladder (its `rung_quotes`, stamped from the
## catalog) offers it -- so a mis-spelled or cross-web value
## reads as "building nothing", and a verb the config adds is accepted with no list to extend.
func _validated_improvement(assignment: Dictionary, source: Dictionary) -> String:
	var improvement := String(assignment.get("improvement", "")).strip_edges().to_lower()
	# A source the snapshot does not carry (yet) has no ladder to check against, so the assignment's
	# verb -- which the sim validated when it stored it -- stands rather than reading as "nothing".
	if source.is_empty():
		return improvement
	return improvement if improvement in RungQuotes.verbs(source) else SourceForecast.IMPROVEMENT_NONE

##
## **THERE IS NO `maintain_workers_for_*` TWIN EITHER** (§2.5), for the same reason one slice earlier:
## a source gets a SHARE of the keeping pool, read through `SourceForecast.upkeep_state`.

## **THE CROP THIS BAND ASKED FOR ON A PATCH** — the player's stated SELECTION, which is not the same
## question as `ForagePatchState.committedSpecies`.
##
## The patch's field is what the GROUND is committed to and is only set once a crew has worked it; this
## one exists from the moment the player chose, so it is the only answer available on a sheet reopened
## over ground nobody has worked yet. `""` = *"pick the tile's dominant legal plant for me"*, which is
## a real instruction rather than an absent one.
func species_for_forage(band: Dictionary, x: int, y: int) -> String:
	return String(forage_assignment_of(band, x, y).get("species", "")).strip_edges()

## **WHICH PLANTS THIS BAND'S CREW ALREADY CARRIES HOME FROM (x, y)** — the standing take selection,
## EMPTY for the whole basket. A different question from `species_for_forage` one row up: that is the
## COMMIT crop a Cultivate/Sow names, this is what the gatherers pick up at rung 1, and a crew can be
## doing both at once on different plants.
##
## **THE WIRE'S ORDER IS PRESERVED** — the sim sorts and deduplicates the set at the source, so this is
## already the ascending key order the composed selection is normalised into, and the two are therefore
## comparable by value. Never re-sort it into a display order: what would go back on the wire is a
## different instruction from the one that came off it.
func take_species_for_forage(band: Dictionary, x: int, y: int) -> PackedStringArray:
	var keys := PackedStringArray()
	for key in forage_assignment_of(band, x, y).get("take_species", []):
		var trimmed := String(key).strip_edges()
		if trimmed != "":
			keys.append(trimmed)
	return keys

## **THE HANDS ONE COMPOSE SHEET MAY SPEND — idle, plus the crew this band already has on THIS
## source.** It is the ceiling the sim judges `assign_labor` against (`set_assignment` gives back the
## standing crew of the row being restated), so a sheet re-editing a fully-staffed source can still
## reach the count it is already at rather than being clamped down to the band's bare idle.
##
## **THE BUILD TERM IS GONE, AND SO IS THE PAIRED-CEILING PROBLEM IT SOLVED**
## (`docs/plan_standing_upkeep.md` §2.5). This pool carried `+ this source's builders` while a sheet
## edited two crews and committed them as one transaction; a verb states no hands now, so the sheet
## has ONE stepper and this is once again a plain per-activity ceiling — the shape it started as,
## reached from the other side.
##
## ⛔ **IT IS THE WORK ROW'S IDLE RULE — `effective_idle` plus the EFFECTIVE crew here — so the
## sheet's `+` and the row's `+` gate on one count.** It read the published `idleWorkers` plus the
## wire crew, on the reasoning that a ceiling built on the optimistic overlay offers a crew on the
## strength of a command the server has not acknowledged. The row's `+` cannot take that rule — it
## has to count its own just-pressed edits or repeated presses outrun the band — so the two rules
## disagreed exactly while an edit was in flight: a `+` pressed on one row left the sheet beside it
## offering the hand the row had just spent. `effective_idle` nets the bench and every role row the
## same way `BandWorkforce::idle()` does, so on a settled frame the two readings are equal.
func source_crew_pool_hunt(band: Dictionary, herd_id: String) -> int:
	return maxi(effective_idle(band) + effective_hunt_workers(band, herd_id), 0)

func source_crew_pool_forage(band: Dictionary, x: int, y: int) -> int:
	return maxi(effective_idle(band) + effective_forage_workers(band, x, y), 0)

## …and the deposit twin, keyed through the `(tile, material)` PAIR for `extract_assignment_of`'s
## reason: a tile-keyed pool would offer the Wood crew's hands back to the Stone sheet beside it.
func source_crew_pool_extract(band: Dictionary, x: int, y: int, material: String) -> int:
	return maxi(effective_idle(band) + effective_extract_workers(band, x, y, material), 0)

## **A RUNG THIS FACTION HAS DECLARED AND PUT NOBODY ON** - the declared verb when the source's build has
## no builder staffed on it this turn (`crew`: the source row's own `builders_staffed`, read by the caller
## off the dict it holds), `IMPROVEMENT_NONE` otherwise. A build is worked by its site's own crew
## (`docs/plan_labor_at_scale.md`), so *is anybody building it* is a fact of the SOURCE, not of a band-wide
## role. The client half of the declared-but-unstaffed readout (`SourceForecast.unstaffed_build_state`
## decides which of the two unstaffed states it is).
func unstaffed_build_forage(x: int, y: int, crew: int, bands: Array = []) -> String:
	return _unstaffed_build(bands, crew,
		func(band: Dictionary) -> String: return improvement_for_forage(band, x, y),
		func(band: Dictionary) -> bool: return not forage_assignment_of(band, x, y).is_empty())

func unstaffed_build_hunt(herd_id: String, crew: int, bands: Array = []) -> String:
	return _unstaffed_build(bands, crew,
		func(band: Dictionary) -> String: return improvement_for_hunt(band, herd_id),
		func(band: Dictionary) -> bool: return not hunt_assignment_of(band, herd_id).is_empty())

## `works_source` says whether a band holds the source at all, so the declaration is read off a band
## that works it; `crew` is the source's own staffed builders.
func _unstaffed_build(bands: Array, crew: int, declared_of: Callable, works_source: Callable) -> String:
	if crew > SourceForecast.BUILD_CREW_NONE:
		return SourceForecast.IMPROVEMENT_NONE
	for band_variant in (bands if not bands.is_empty() else current_player_bands()):
		if band_variant is Dictionary and bool(works_source.call(band_variant)):
			var declared := String(declared_of.call(band_variant))
			if declared != SourceForecast.IMPROVEMENT_NONE:
				return declared
	return SourceForecast.IMPROVEMENT_NONE
