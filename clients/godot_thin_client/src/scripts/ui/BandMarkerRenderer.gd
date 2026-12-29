class_name BandMarkerRenderer
extends RefCounted

## Renders the PRIMARY player-band map markers for MapView: the offset card-stack
## of settlement-stage tokens / expedition flag-discs, the nameplate (the fixed-size
## band NAME PILL at high zoom, the scaled faction banner below it), the food-runway
## dot, the travel/task arrow, and the ×N over-cap count pill. Extracted from MapView (composition — MapView owns one and calls
## draw_primary_bands() during its _draw pass). Every draw command routes through
## the MapView canvas item via the `_view` back-ref, and all shared geometry/glyph/
## pill primitives + the unit/selection state stay on MapView. Behaviour (and the
## rendered pixels) are identical to the old inlined band-marker code.

var _view: MapView = null
# StyleBoxFlat reused across banner draws; constant chrome set once, per-call
# fields (bg_color, corner radius) updated in _draw_band_banner.
var _band_banner_box: StyleBoxFlat = null
# THE NAME-PILL OVERLAP CULL, both halves rebuilt from scratch every draw pass (see
# `_reserve_name_pills`): the rects already claimed this pass, and the tile → rect grants that
# came out of it. Nothing here survives a frame — a stale rect would cull a label that has
# nothing to collide with.
var _label_rects: Array[Rect2] = []
var _label_grants: Dictionary = {}   # Vector2i -> Rect2
var _shared_grants: Dictionary = {}    # band entity -> its name pill's anchor rect, on a hex bands share
var _ghost_label_rects: Dictionary = {}   # subject band id -> Rect2, the ghosts' pills (see draw_remembered_bands)
var _station_badge_geometry: Dictionary = {}   # Vector2i -> {center, radius, token_center}, the badge drawn this frame
var _station_badge_tiles: Dictionary = {}   # Vector2i -> true, tiles whose host token wore the anchor badge this frame
var _deferred_captions: Array = []   # band groups on a deck hex, whose overlays draw after the deck (`draw_deck_overlays`)
var _deferred_badge_sources: Dictionary = {}
var _groups_by_tile: Dictionary = {}   # Vector2i -> the band groups drawn this frame
## "No placement given": a decoration helper called with this uses the token geometry it always did.
const NO_OVERRIDE := Vector2(INF, INF)
## Where each camp's food dot drew this frame, by tile: `{center, radius}` (harness probe: `food_dots`).
var _food_dots: Dictionary = {}
var _home_guard_badges: Dictionary = {}   # Vector2i -> {rect, mark, readiness, fill, has_plate, token_center, token_radius}, the home-guard shields drawn this frame
# …and the same pass's FOOTPRINTS, expressed RELATIVE to the token centre they were measured from —
# see `name_pill_offset`, the one consumer.
var _label_offsets: Dictionary = {}   # Vector2i -> Rect2

func _init(view: MapView) -> void:
	_view = view

## PRIMARY marker pass: draw player-band tokens as center card-stacks, one per
## occupied tile. Co-located bands fan up-right (back cards darkened/shrunk); the active band
## (selected, else first) is the opaque, full-brightness top card. There is NO per-token ring —
## the active band reads by brightness alone; selection is the hex-shape outline. Beyond
## _view.BAND_STACK_MAX_CARDS a `×N` count badge notes the hidden bands.
func draw_primary_bands(radius: float, origin: Vector2) -> void:
	_home_guard_badges.clear()
	_food_dots.clear()
	_station_badge_tiles.clear()
	_station_badge_geometry.clear()
	# A party stationed ON its host's drawn token is badged onto it, not drawn as a card
	# (`MapView.station_badges`, the one predicate; it stays in `units`, so it is still selectable).
	var badged_parties: Dictionary = {}   # entity -> true
	var badge_sources: Dictionary = _view.station_badges()
	for badge_tile in badge_sources.keys():
		for entity in badge_sources[badge_tile]:
			badged_parties[int(entity)] = true
	# Group _view.units by tile, preserving snapshot order (deterministic stack order).
	var by_tile: Dictionary = {}   # Vector2i -> Array[Dictionary]
	var order: Array = []          # tiles in first-seen order
	# An army is drawn ONCE, as its unit symbol (`UnitSymbolRenderer`): the viewer's own marching and recon
	# parties draw no band token. A foreign army or recon party has no band row at all (the sim publishes it
	# only as a sighted army), so every foreign row here is a real camp.
	for unit in _view.units:
		if UnitSymbolRenderer.is_scout_party(unit) or HudExpeditionVocab.is_army_march_party(unit):
			continue
		# Fog: a FOREIGN band on a hex you can't currently see isn't drawn (it used to render straight
		# through the fog). Your OWN bands always draw — see `_view._unit_hidden_by_fog`.
		if _view._unit_hidden_by_fog(unit):
			continue
		if badged_parties.has(int(unit.get("entity", -1))):
			continue
		var pos: Array = Array(unit.get("pos", []))
		if pos.size() != 2:
			continue
		var tile := Vector2i(int(pos[0]), int(pos[1]))
		if not by_tile.has(tile):
			by_tile[tile] = []
			order.append(tile)
		by_tile[tile].append(unit)
	# Decide the name pills BEFORE anything is drawn. It has to be a separate pre-pass because the
	# two orders differ and both matter: labels are placed SELECTED-FIRST (a cull must never eat the
	# label of the band the player is looking at), while tokens keep snapshot order so no glyph
	# changes what it stacks over. Resolving placement up front leaves the draw order below byte-for-
	# byte what it was.
	_groups_by_tile = by_tile
	_reserve_name_pills(by_tile, order, radius, origin)
	_deferred_captions.clear()
	_deferred_badge_sources = badge_sources
	for tile in order:
		# A hex with a unit on it is drawn as a deck (`UnitSymbolRenderer`), the camp one of its cards: its token, anchor badge
		# and decorations wait for `draw_deck_overlays`, which runs after the deck.
		if _view.tile_has_deck(tile):
			_deferred_captions.append(by_tile[tile])
			continue
		_draw_band_stack(by_tile[tile], radius, origin)
		_draw_band_stack(by_tile[tile], radius, origin, StackPhase.CAPTIONS)
		if badge_sources.has(tile):
			_draw_station_badge_on_active(by_tile[tile], tile, radius, origin, badge_sources)

## What a camp in a deck keeps of its token, drawn after the deck: the food dot, the ⚠, the follow badge and the travel arrow, the
## station badge, and the nameplate under the deck (there is no home-guard row: the deck's plate states the guard).
func draw_deck_overlays(radius: float, origin: Vector2) -> void:
	for group in _deferred_captions:
		_draw_band_stack(group, radius, origin, StackPhase.CAPTIONS)
		var pos: Array = Array((group[0] as Dictionary).get("pos", []))
		var tile := Vector2i(int(pos[0]), int(pos[1]))
		if _deferred_badge_sources.has(tile):
			_draw_station_badge_on_active(group, tile, radius, origin, _deferred_badge_sources)

## Where each camp's food dot drew last frame, by tile: `{center, radius}`.
func food_dots() -> Dictionary:
	return _food_dots

## The band whose camp is one card of the deck on `tile` (the selected band there, else the first), `{}` when none stands there.
func camp_on_tile(tile: Vector2i) -> Dictionary:
	if not _groups_by_tile.has(tile):
		return {}
	# A party the living land draws as people is on the ground already, so it is never a card.
	var group: Array = (_groups_by_tile[tile] as Array).filter(func(unit: Dictionary) -> bool:
		return not _view.living_land_draws_party(tile, int(unit.get("entity", -1))))
	return group[_active_index(group)] if not group.is_empty() else {}

## The camp's art alone (its stage sprite or glyph), fitted into a `fit`-px box centred at `at` (a card's content).
func draw_camp_art(unit: Dictionary, at: Vector2, fit: float, dim: bool) -> void:
	var token_radius: float = fit / _view.BAND_STAGE_GLYPH_SIZE_FACTOR
	_draw_band_token(unit, at, token_radius, dim)

## **REMEMBERED BANDS** — a ghost token for every people the viewer holds a tie to and cannot
## currently see (`MapView.remembered_bands`), at the tile it was last seen on. Same stage art a band
## token wears, desaturated, at faded by the age of the news (`REMEMBERED_FADE_TURNS`). Drawn in
## the live `_draw` (above the fog tint, which is a terrain tint), no decorations but the anchor badge of a
## delegate of ours stationed on the ghost's tile (`MapView.station_badges`).
##
## **A GHOST NAMES ITSELF, IN THE LIVE NAMEPLATE FAMILY, DIMMED.** Same gate and shape as a live band's
## plate: the NAME PILL (same font, same anchor under the token, same footprint maths) at/above
## `BAND_NAME_PILL_MIN_RADIUS`, the scaled bar between that and `ICON_MIN_DETAIL_RADIUS`, nothing below.
## Everything the plate inks takes the ghost's own `news_age` alpha, so it reads as remembered. The text
## is `ConnectionsRoster.subject_label` (the Peoples tab's rule; never a raw BandId). The border/bar is
## the subject's faction colour when the tie carries `subject_faction`, else the neutral fallback.
## Live pills are reserved first (`_reserve_name_pills`); a ghost pill whose footprint hits a placed
## rect (live or ghost) is SKIPPED, ghosts placing newest sighting first, then by subject band id.
func draw_remembered_bands(radius: float, origin: Vector2) -> void:
	_ghost_label_rects.clear()
	var rows: Array = _view.remembered_bands()
	if rows.is_empty():
		return
	var tex := _grey_stage_texture(_view.REMEMBERED_STAGE_ID)
	if tex == null:
		return
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var turn_a := int(a.get("last_seen_turn", 0))
		var turn_b := int(b.get("last_seen_turn", 0))
		if turn_a != turn_b:
			return turn_a > turn_b
		return int(a.get("subject_band_id", 0)) < int(b.get("subject_band_id", 0)))
	var token_radius := radius * _view.BAND_TOKEN_RADIUS_FACTOR
	var glyph_size := int(maxf(_view.SECONDARY_ICON_MIN_SIZE, token_radius * _view.BAND_STAGE_GLYPH_SIZE_FACTOR))
	var plates: Array = []   # [Rect2, name, border colour, alpha], drawn after every token
	var station_sources: Dictionary = _view.station_badges()
	for tie in rows:
		var alpha := lerpf(_view.REMEMBERED_MAX_ALPHA, _view.REMEMBERED_MIN_ALPHA,
			clampf(float(tie.get("news_age", 0)) / float(_view.REMEMBERED_FADE_TURNS), 0.0, 1.0))
		var center: Vector2 = _view._hex_center_wrapped(
			int(tie.get("last_seen_x", 0)), int(tie.get("last_seen_y", 0)), radius, origin)
		var box := Rect2(center - Vector2(glyph_size, glyph_size) * 0.5, Vector2(glyph_size, glyph_size))
		var shadow: Color = _view.MARKER_GLYPH_SHADOW_COLOR
		shadow.a *= alpha
		_view.draw_texture_rect(tex, Rect2(box.position + _view.MARKER_GLYPH_SHADOW_OFFSET, box.size), false, shadow)
		_view.draw_texture_rect(tex, box, false, Color(1.0, 1.0, 1.0, alpha))
		# Our delegate stationed with this remembered host rides its ghost token as the anchor badge,
		# at full alpha: it is live news about OUR party, not part of the remembered picture.
		var ghost_tile := Vector2i(int(tie.get("last_seen_x", 0)), int(tie.get("last_seen_y", 0)))
		var ghost_party := _badged_party_for(station_sources, ghost_tile, int(tie.get("subject_band_id", HudConst.NO_BAND_ID)))
		if ghost_party >= 0:
			_draw_station_badge(center, token_radius, radius, ghost_tile, _station_badge_color(ghost_party))
		if radius < _view.ICON_MIN_DETAIL_RADIUS:
			continue
		var faction_color: Color = MapView.faction_color(tie.get("subject_faction", ""),
			_view.BAND_FACTION_FALLBACK_COLOR)
		if radius < _view.BAND_NAME_PILL_MIN_RADIUS:
			_draw_band_banner(center, token_radius, faction_color, alpha)
			continue
		var band_name := ConnectionsRoster.subject_label(tie, _view._label_roster)
		var footprint: Rect2 = _name_pill_rects(center, token_radius, band_name)[NAME_PILL_FOOTPRINT]
		if footprint.size == Vector2.ZERO or _hits_placed_pill(footprint):
			continue
		_ghost_label_rects[int(tie.get("subject_band_id", HudConst.NO_BAND_ID))] = footprint
		plates.append([footprint, band_name, faction_color, alpha])
	for plate in plates:
		_draw_ghost_name_pill(plate[0], plate[1], plate[2], plate[3])

## The subject band id -> footprint of every ghost pill the last `draw_remembered_bands` placed.
func ghost_label_rects() -> Dictionary:
	return _ghost_label_rects

func _hits_placed_pill(footprint: Rect2) -> bool:
	for placed in _label_rects:
		if placed.intersects(footprint):
			return true
	for placed in _ghost_label_rects.values():
		if placed.intersects(footprint):
			return true
	return false

## The live pill's plate and text at the ghost's alpha. Same inked extent (`footprint` is the plate's).
func _draw_ghost_name_pill(footprint: Rect2, band_name: String, border: Color, alpha: float) -> void:
	var font: Font = ThemeDB.fallback_font
	if font == null:
		return
	var bg: Color = _view.MARKER_BADGE_BG
	bg.a *= alpha
	border.a = alpha
	PlatedMark.fill_pill(_view, footprint, bg, border, _view.BAND_NAME_PILL_BORDER_WIDTH)
	var text_size := _name_text_size(band_name)
	var fg: Color = _view.MARKER_BADGE_FG
	fg.a *= alpha
	var middle := footprint.get_center()
	_view.draw_string(font,
		Vector2(middle.x - text_size.x * 0.5, middle.y + text_size.y * NAME_PILL_BASELINE_FACTOR),
		band_name, HORIZONTAL_ALIGNMENT_LEFT, -1, _view.BAND_NAME_PILL_FONT_SIZE, fg)

var _grey_textures: Dictionary = {}   # stage id -> ImageTexture

## The stage sprite with its colour drained toward luminance grey (`REMEMBERED_GREY_AMOUNT`), cached.
func _grey_stage_texture(stage_id: String) -> Texture2D:
	if _grey_textures.has(stage_id):
		return _grey_textures[stage_id]
	var source := StageSprites.for_stage(stage_id)
	if source == null:
		return null
	var image := source.get_image()
	if image == null:
		return null
	image.convert(Image.FORMAT_RGBA8)
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var c := image.get_pixel(x, y)
			var luma := c.get_luminance()
			var grey := Color(luma, luma, luma, c.a)
			image.set_pixel(x, y, c.lerp(grey, _view.REMEMBERED_GREY_AMOUNT))
	var tex := ImageTexture.create_from_image(image)
	_grey_textures[stage_id] = tex
	return tex

## Which tiles won a name pill in the last pass (see `MapView.band_label_tiles`).
func placed_label_tiles() -> Array:
	return _label_grants.keys()

## **WHAT THIS TILE'S NAMEPLATE INKS, AS AN OFFSET FROM THE TOKEN'S CENTRE** — `Rect2()` where the
## band drew none (below `BAND_NAME_PILL_MIN_RADIUS`, an expedition, a nameless band, or one the
## overlap cull ate). The FOOTPRINT rect, so it includes the plate's end caps and the over-cap `×N`
## chip: it is the same measurement the cull tests, read rather than re-derived.
##
## **IT IS AN OFFSET AND NOT A POSITION, ON PURPOSE.** The offset is read relative to the band's centre as `BandOverlayRenderer` resolved it (`_band_effective_col`), while
## this pass resolves its own centre through `_hex_center_wrapped`. Handing back a relative rect means
## the two cannot disagree about WHICH wrapped copy of the band is being talked about.
func name_pill_offset(tile: Vector2i) -> Rect2:
	return _label_offsets.get(tile, Rect2())

## THE NAME-PILL RESERVATION PASS. Fixed-size text does not shrink with the map, so at the gate
## radius a 15-character pill spans roughly two hexes and neighbouring bands collide. A pill whose
## rect intersects one already placed is SKIPPED ENTIRELY — no pill, and no fall back to the scaled
## faction bar (two different nameplate shapes in one frame reads as two kinds of band). The token,
## its stack, its ⚠ and its food dot all still draw.
##
## SELECTED FIRST, THEN SNAPSHOT ORDER. The tile holding `_view.selected_unit_id` claims its rect
## before any other, so the band the player is working can never be the one culled. Everything after
## it keeps snapshot order for the reason the secondary slots fill sequentially: placement has to be
## the same answer frame to frame or labels flicker on and off as the array shuffles.
func _reserve_name_pills(by_tile: Dictionary, order: Array, radius: float, origin: Vector2) -> void:
	_label_rects.clear()
	_label_grants.clear()
	_shared_grants.clear()
	_label_offsets.clear()
	if radius < _view.BAND_NAME_PILL_MIN_RADIUS:
		return
	var token_radius := radius * _view.BAND_TOKEN_RADIUS_FACTOR
	for tile in _label_priority_order(by_tile, order):
		var group: Array = by_tile[tile]
		var active: Dictionary = group[_active_index(group)]
		var shared := _shared_camps(group, tile)
		if not shared.is_empty():
			_reserve_shared_pills(shared, _more_camps_text(group, shared), tile, radius, origin)
			continue
		# Expeditions carry their faction on the flag-disc ring and have never worn a nameplate;
		# the pill inherits that exactly.
		if bool(active.get("is_expedition", false)):
			continue
		var center: Vector2 = _view._hex_center_wrapped(tile.x, tile.y, radius, origin)
		var drop: float = _view.deck_drop(tile, radius, token_radius)
		var rects := _name_pill_rects(center + Vector2(0.0, drop), token_radius, String(active.get("id", "")),
			_count_pill_text(group.size()))
		var footprint: Rect2 = rects[NAME_PILL_FOOTPRINT]
		if not _has_room(footprint):
			continue
		# The cull reasons about the FOOTPRINT; the draw pass is handed the ANCHOR, which is the same
		# plate ending where the `×N` chip has to be centred. See `_name_pill_rects`.
		_label_rects.append(footprint)
		_label_grants[tile] = rects[NAME_PILL_ANCHOR]
		# The same footprint, minus the centre it was measured from — see `name_pill_offset`.
		_label_offsets[tile] = Rect2(footprint.position - center, footprint.size)

## Whether a nameplate has ink and hits none already placed.
func _has_room(footprint: Rect2) -> bool:
	if footprint.size == Vector2.ZERO:
		return false
	for placed in _label_rects:
		if placed.intersects(footprint):
			return false
	return true

# ---- bands that share a hex, each with its own camp on the land -----------------------------------

## `{unit, at}` for each camp the land draws on a hex that several bands share, the one in front first
## (`LivingLandLayer.shared_camps`). Empty where one token or one camp stands for the hex, and in a deck,
## whose cards already say who is there.
func _shared_camps(group: Array, tile: Vector2i) -> Array:
	if group.size() < 2 or _view.tile_has_deck(tile):
		return []
	var shared := []
	for spot in _view.living_land_shared_camps(tile):
		for unit in group:
			if int((unit as Dictionary).get("entity", -1)) == int(spot["entity"]):
				shared.append({"unit": unit, "at": spot["at"]})
	return shared

## The bands here with no camp of their own drawn, as `+N` on the front camp's name; "" when all are.
func _more_camps_text(group: Array, shared: Array) -> String:
	var bands := group.filter(func(unit: Dictionary) -> bool: return not bool(unit.get("is_expedition", false)))
	return "+%d" % (bands.size() - shared.size()) if bands.size() > shared.size() else ""

## A name for each camp, the front one's first so it is never the one dropped.
func _reserve_shared_pills(shared: Array, more: String, tile: Vector2i, radius: float, origin: Vector2) -> void:
	var center: Vector2 = _view._hex_center_wrapped(tile.x, tile.y, radius, origin)
	for i in shared.size():
		var unit: Dictionary = shared[i]["unit"]
		var band_name := String(unit.get("id", ""))
		var fire: Vector2 = center + (shared[i]["at"] as Vector2) * radius
		var foot: float = radius * _view.BAND_SHARED_CAMP_FOOT
		if i > 0:
			var height := _name_plate_half(_name_text_size(band_name)).y * 2.0
			foot = -(radius * _view.BAND_SHARED_CAMP_ROOF + height + _view.BAND_NAME_PILL_GAP)
		var rects := _name_pill_rects(fire, foot, band_name, more if i == 0 else "")
		var footprint: Rect2 = rects[NAME_PILL_FOOTPRINT]
		if not _has_room(footprint):
			continue
		_label_rects.append(footprint)
		_shared_grants[int(unit.get("entity", -1))] = rects[NAME_PILL_ANCHOR]
		if i == 0:
			_label_grants[tile] = rects[NAME_PILL_ANCHOR]
			_label_offsets[tile] = Rect2(footprint.position - center, footprint.size)

## The middle of a shared hex's camp on screen, which its marks are placed round.
func _shared_camp_center(center: Vector2, at: Vector2, radius: float) -> Vector2:
	return center + (at - Vector2(0.0, _view.BAND_SHARED_CAMP_LIFT)) * radius

## A shared hex's marks: each camp's own, the front camp's last. A party here that has no camp keeps its token.
func _draw_shared_camps(group: Array, shared: Array, center: Vector2, radius: float, origin: Vector2) -> void:
	var token_radius: float = radius * _view.BAND_TOKEN_RADIUS_FACTOR
	var active: Dictionary = group[_active_index(group)]
	for unit in group:
		if bool((unit as Dictionary).get("is_expedition", false)):
			_draw_band_token(unit, center, token_radius * _view.BAND_STACK_BEHIND_SCALE, unit != active)
			if unit == active:
				_draw_band_task_arrow(unit, center, radius, origin)
	for i in range(shared.size() - 1, -1, -1):
		_draw_band_decorations(shared[i]["unit"], _shared_camp_center(center, shared[i]["at"], radius),
			token_radius * _view.BAND_SHARED_CAMP_SCALE, radius, origin)

func _draw_shared_captions(group: Array, shared: Array, center: Vector2, radius: float, tile: Vector2i) -> void:
	var front: Dictionary = shared[0]["unit"]
	if HudConst.is_player_unit(front):
		_draw_home_guard_badge(front, _shared_camp_center(center, shared[0]["at"], radius),
			radius * _view.BAND_TOKEN_RADIUS_FACTOR * _view.BAND_SHARED_CAMP_SCALE, radius, tile)
	for i in range(shared.size() - 1, -1, -1):
		var unit: Dictionary = shared[i]["unit"]
		var granted: Variant = _shared_grants.get(int(unit.get("entity", -1)), null)
		if granted == null:
			continue
		var rect := _draw_band_name_pill(granted, String(unit.get("id", "")), _band_faction_color(unit))
		var more := _more_camps_text(group, shared)
		if i == 0 and more != "":
			_view._draw_count_pill(Vector2(rect.end.x, rect.get_center().y), more)

## The bands named on a shared hex in the last pass, by entity.
func shared_camp_names() -> Array:
	return _shared_grants.keys()

## The screen rects of the nameplates this pass has placed, for a later label to keep clear of.
func placed_labels() -> Array[Rect2]:
	return _label_rects

## `order`, with the selected band's tile moved to the front — the ONE reordering the cull does, and
## it touches label placement only (the caller still draws tokens in `order`).
func _label_priority_order(by_tile: Dictionary, order: Array) -> Array:
	if _view.selected_unit_id < 0:
		return order
	for tile in order:
		for unit in by_tile[tile]:
			if int((unit as Dictionary).get("entity", -1)) == _view.selected_unit_id:
				var prioritized: Array = [tile]
				for other in order:
					if other != tile:
						prioritized.append(other)
				return prioritized
	return order

## Which card of a co-located group is the ACTIVE (top) one: the selected band if it is on this
## tile, else the first in snapshot order. Shared by the reservation pass and the draw pass so the
## pill can never name a different band than the token it sits under.
func _active_index(group: Array) -> int:
	for i in range(group.size()):
		if int((group[i] as Dictionary).get("entity", -1)) == _view.selected_unit_id:
			return i
	return 0

## `_draw_band_stack`'s two halves. TOKEN is the card stack and what hangs on the token (food dot, ⚠, follow badge, task
## arrow); CAPTIONS is what NAMES the camp (the home-guard row, the name pill or banner, the `×N` chip). On a hex that holds a
## deck the token is the deck's camp card, so CAPTIONS also carries the decorations and omits the home-guard row.
enum StackPhase { TOKEN, CAPTIONS }

func _draw_band_stack(group: Array, radius: float, origin: Vector2, phase: int = StackPhase.TOKEN) -> void:
	var count := group.size()
	if count == 0:
		return
	var first: Dictionary = group[0]
	var pos: Array = Array(first.get("pos", []))
	var group_tile := Vector2i(int(pos[0]), int(pos[1]))
	var center: Vector2 = _view._hex_center_wrapped(group_tile.x, group_tile.y, radius, origin)
	# Active band = the selected one on this tile (_view.selected_unit_id is the cycle target),
	# else the first. _view.selected_unit_id already tracks the cycled/roster-picked band.
	var active_idx := _active_index(group)
	var token_radius := radius * _view.BAND_TOKEN_RADIUS_FACTOR
	var active: Dictionary = group[active_idx]
	var shared := _shared_camps(group, group_tile)
	if not shared.is_empty():
		if phase == StackPhase.CAPTIONS:
			_draw_shared_captions(group, shared, center, radius, group_tile)
		else:
			_draw_shared_camps(group, shared, center, radius, origin)
		return
	if phase == StackPhase.CAPTIONS:
		var in_deck: bool = _view.tile_has_deck(group_tile)
		if in_deck:
			_draw_band_decorations(active, center, token_radius, radius, origin, _view.unit_deck_info(group_tile))
		_draw_band_captions(active, center, token_radius, count, radius, group_tile, in_deck)
		return
	# Back cards = every non-active band (decorative depth), active drawn last on top.
	var back_bands: Array = []
	for i in range(count):
		if i != active_idx:
			back_bands.append(group[i])
	var back_to_draw := mini(count, _view.BAND_STACK_MAX_CARDS) - 1
	var back_radius := token_radius * _view.BAND_STACK_BEHIND_SCALE   # shrink back cards for depth
	for j in range(back_to_draw):
		var depth := back_to_draw - j   # furthest (largest offset) drawn first
		var offset := _view.BAND_STACK_CARD_STEP * radius * float(depth)
		if not _view.living_land_draws_camp(group_tile, int((back_bands[j] as Dictionary).get("entity", -1))):
			_draw_band_token(back_bands[j], center + offset, back_radius, true)
	# Active top card at base position.
	if not _view.living_land_draws_camp(group_tile, int(active.get("entity", -1))):
		_draw_band_token(active, center, token_radius, false)
	_draw_band_decorations(active, center, token_radius, radius, origin)

## Active band reads by brightness alone (full-color top card over darkened back cards); the hex selection outline still marks the
## selected tile. Decorations on the active band only (expeditions show provisions in their drawer, not a dot).
##
## **IN A DECK THE DECORATIONS ATTACH TO THE DECK, NOT TO THE OLD TOKEN SPOT.** `deck` is `unit_deck_info(tile)`: the food dot is a
## pip on the TOP card's top-right corner, the 👣 sits past it on the same diagonal, the ⚠ out along the up-left diagonal from the
## top card's top-left corner, and the travel arrow starts from the deck's centre. The anchor badge sits on the top-left corner
## (`_draw_station_badge_on_active`). A camp with no deck keeps every one where it was.
func _draw_band_decorations(active: Dictionary, center: Vector2, token_radius: float, radius: float, origin: Vector2,
		deck: Dictionary = {}) -> void:
	var in_deck := not deck.is_empty()
	var top_rect: Rect2 = (deck["card_rects"] as Array)[0] if in_deck else Rect2()
	if HudConst.is_player_unit(active) and not bool(active.get("is_expedition", false)):
		var pip := Vector2(top_rect.end.x, top_rect.position.y)
		_draw_band_status(active, center, token_radius, pip if in_deck else NO_OVERRIDE)
		# …and the ⚠ for ground that is killing them, in the one free corner of the token.
		var lethal_at := NO_OVERRIDE
		if in_deck:
			lethal_at = top_rect.position + Vector2(-1.0, -1.0).normalized() \
				* token_radius * _view.BAND_LETHAL_MARK_SIZE_FACTOR * (0.5 + _view.BAND_LETHAL_MARK_CLEARANCE_FACTOR)
		_draw_band_lethal_mark(active, center, token_radius, radius, lethal_at)
		# …and the 👣 for a band whose camp moves with a herd, past the food dot on the same diagonal.
		var follow_at := NO_OVERRIDE
		if in_deck:
			var pip_radius: float = token_radius * _view.BAND_FOOD_DOT_RADIUS_FACTOR
			var disc_radius: float = token_radius * _view.BAND_FOLLOW_BADGE_DISC_FACTOR
			follow_at = pip + Vector2(1.0, -1.0).normalized() * (pip_radius + disc_radius)
		_draw_band_follow_badge(active, center, token_radius, radius, follow_at)
	_draw_band_task_arrow(active, deck["center"] if in_deck else center, radius, origin)

## What NAMES a camp, drawn last (see `StackPhase`): the home-guard row above the token, then the nameplate under the
## active (primary) card, LOD-gated (suppressed below the threshold that hides secondary icons/chips), then the `×N` chip
## for bands past the visible cap. Expeditions carry their faction on the flag-disc ring, not a settlement nameplate, so
## they get neither the row nor a plate (and the nameplate-anchored count pill falls back to the offset).
func _draw_band_captions(active: Dictionary, center: Vector2, token_radius: float, count: int, radius: float,
		group_tile: Vector2i, in_deck: bool = false) -> void:
	var active_is_expedition := bool(active.get("is_expedition", false))
	if HudConst.is_player_unit(active) and not active_is_expedition and not in_deck:
		_draw_home_guard_badge(active, center, token_radius, radius, group_tile)
	# ONE nameplate, two forms, chosen by zoom. Above `BAND_NAME_PILL_MIN_RADIUS` the fixed-size NAME
	# PILL replaces the scaled faction bar at the same anchor (and only if the cull granted this tile
	# a rect); between that and `ICON_MIN_DETAIL_RADIUS` the bar draws exactly as it always has; below
	# it, nothing. Either shape hands its Rect2 to the `×N` anchoring below unchanged.
	var granted: Variant = _label_grants.get(group_tile, null)
	var show_banner := radius >= _view.ICON_MIN_DETAIL_RADIUS \
		and radius < _view.BAND_NAME_PILL_MIN_RADIUS and not active_is_expedition
	var banner_rect := Rect2()
	var has_nameplate := false
	if show_banner:
		banner_rect = _draw_band_banner(center + Vector2(0.0, _view.deck_drop(group_tile, radius, token_radius)),
			token_radius, _band_faction_color(active))
		has_nameplate = true
	elif granted != null:
		banner_rect = _draw_band_name_pill(granted, String(active.get("id", "")),
			_band_faction_color(active))
		has_nameplate = true
	# Count badge for hidden bands beyond the visible cap (suppressed at far zoom). Folded onto
	# the right end of the banner (nameplate-with-count look); falls back to the old bottom-right
	# offset only if the banner is LOD-suppressed (which shares the same zoom gate, so in practice
	# it always caps the banner).
	var chip := _count_pill_text(count)
	if chip != "" and radius >= _view.ICON_MIN_DETAIL_RADIUS:
		var pill_center := center + _view.BAND_COUNT_BADGE_OFFSET * radius
		if has_nameplate:
			pill_center = Vector2(banner_rect.position.x + banner_rect.size.x, banner_rect.position.y + banner_rect.size.y * 0.5)
		_view._draw_count_pill(pill_center, chip)

func _draw_band_token(unit: Dictionary, center: Vector2, token_radius: float, dim: bool) -> void:
	if bool(unit.get("is_expedition", false)):
		# The living land draws a travelling party as people, so no disc over them.
		var party_pos := Array(unit.get("pos", []))
		var party_tile := Vector2i(int(party_pos[0]), int(party_pos[1])) if party_pos.size() == 2 else Vector2i(-1, -1)
		if _view.living_land_draws_party(party_tile, int(unit.get("entity", -1))):
			# The awaiting-orders pulse stays, round where the person stands.
			_draw_expedition_phase_marks(unit,
				center + _view.living_land_party_offset(party_tile) * _view.last_hex_radius, token_radius)
			return
		# A detached scouting party keeps its distinct hollow flag disc + awaiting-orders pulse
		# (not a settlement glyph). Faction reads off the ring, so no nameplate banner is drawn
		# (guarded in _draw_band_stack). Expeditions are lone on their tile, so `dim` is unused.
		_draw_expedition_body(unit, center, token_radius, _band_faction_color(unit))
		return
	var stage_view := HudFormat.settlement_stage_view(unit)
	var stage_icon := String(stage_view["icon"])
	var glyph_size := int(maxf(_view.SECONDARY_ICON_MIN_SIZE, token_radius * _view.BAND_STAGE_GLYPH_SIZE_FACTOR))
	# Bundled stage sprite FIRST — the emoji path draws through `ThemeDB.fallback_font`, so the OS
	# emoji font would otherwise decide what a camp/village looks like (the same platform-inconsistency
	# the fauna/site sprites already fixed). Keyed on the server's stable `settlement_stage_id`.
	# This attempt MUST precede the empty-glyph placeholder below: that branch returns early, so a
	# sprite-mapped stage whose glyph happened to be empty would wrongly draw a square.
	var stage_sprite := StageSprites.for_stage(String(stage_view["id"]))
	if stage_sprite != null:
		# Undimmed = plain white modulate (unchanged art); a behind card recedes by the same
		# `BAND_STACK_BEHIND_TINT` the glyph path multiplies its colour by.
		var sprite_modulate := Color.WHITE
		if dim:
			sprite_modulate *= _view.BAND_STACK_BEHIND_TINT
		_view._draw_marker_sprite(center, stage_sprite, glyph_size, sprite_modulate)
		return
	if stage_icon == "":
		# Fallback: pre-stage / missing snapshot — a small neutral, NON-circular placeholder
		# square (never a faction disc). Ownership is still carried by the banner below.
		var marker_color := _view.BAND_FALLBACK_MARKER_COLOR
		var outline := _view.BAND_TOKEN_OUTLINE_COLOR
		if dim:
			marker_color *= _view.BAND_STACK_BEHIND_TINT
			outline *= _view.BAND_STACK_BEHIND_TINT
		var side := token_radius * _view.BAND_FALLBACK_MARKER_SIZE_FACTOR
		var square := Rect2(center.x - side * 0.5, center.y - side * 0.5, side, side)
		_view.draw_rect(square, marker_color)
		_view.draw_rect(square, outline, false, _view.BAND_TOKEN_OUTLINE_WIDTH)
		return
	# Stage glyph token: just the shadowed glyph — ownership is carried by the banner, not a ring.
	var glyph_color := _view.BAND_STAGE_GLYPH_COLOR
	if dim:
		glyph_color *= _view.BAND_STACK_BEHIND_TINT
	_view._draw_marker_glyph(center, stage_icon, glyph_size, glyph_color)

## Faction color lookup for a band token, with a neutral fallback for unknown factions.
func _band_faction_color(unit: Dictionary) -> Color:
	return MapView.faction_color(unit.get("faction", ""), MapView.BAND_FACTION_FALLBACK_COLOR)

## THE BAND NAME PILL's geometry, resolved WITHOUT drawing — the reservation pass needs the rects
## before it knows whether the pill may be drawn at all, and the draw then reuses the very rect that
## was tested, so a granted label can never land somewhere the cull did not clear.
##
## Fixed screen size: the plate is measured off the text at `BAND_NAME_PILL_FONT_SIZE` and the gap
## below the token is a fixed pixel count, so the only thing zoom moves is the anchor (which follows
## the token's radius, keeping the pill off the glyph at every scale).
##
## ⛔ **A NAME PILL HAS TWO RECTS AND THEY ARE NOT THE SAME ONE.** Collapsing them is what let the
## cull clear two labels whose plates visibly overlapped, and what put the `×N` chip's outer half
## outside the reservation entirely.
##
## - `NAME_PILL_FOOTPRINT` — **every pixel the label inks**: the plate's round END CAPS (which reach a
##   plate half-height further out on each side than the body — see `MapView.pill_half_extent`) and
##   BOTH halves of the `×N` chip. This is what the overlap cull tests and stores.
## - `NAME_PILL_ANCHOR` — the same plate, but ending where the chip must be CENTRED, which is one chip
##   half-width past the plate's rectangular BODY. `_draw_band_stack` centres the chip on this rect's
##   right edge — the identical rule it applies to the faction bar's rect — so one anchoring line
##   serves both nameplate shapes and the mid-zoom path is untouched.
##
## **THE CHIP FOLDS ONTO THE BODY EDGE, NOT THE INKED EDGE**, and that is the look, not an oversight:
## the chip's round left cap nests into the plate's round right cap, so `Thornhollow ×4` reads as one
## nameplate. Anchoring past the inked edge would push the chip a full cap clear of the plate and it
## would read as a separate badge.
##
## Both rects are empty for a band with no name, which gets no pill at all: the name is the sim's, and
## this renderer never invents one.
const NAME_PILL_FOOTPRINT := 0
const NAME_PILL_ANCHOR := 1
func _name_pill_rects(center: Vector2, token_radius: float, band_name: String, chip: String = "") -> Array[Rect2]:
	var text_size := _name_text_size(band_name)
	if text_size == Vector2.ZERO:
		return [Rect2(), Rect2()] as Array[Rect2]
	var half := _name_plate_half(text_size)
	var left: float = center.x - half.x
	var top: float = center.y + token_radius + _view.BAND_NAME_PILL_GAP
	var height: float = half.y * 2.0
	var inked_right: float = center.x + half.x
	var anchor_right: float = inked_right
	var footprint_right: float = inked_right
	if chip != "":
		var chip_reach: float = _view.count_pill_reach(chip)
		anchor_right = center.x + _name_plate_body_half_w(text_size) + chip_reach
		# The chip is centred on `anchor_right` and reaches `chip_reach` further right again. `maxf`
		# because a short name under a big count could still be the narrower of the two.
		footprint_right = maxf(inked_right, anchor_right + chip_reach)
	return [
		Rect2(left, top, footprint_right - left, height),
		Rect2(left, top, anchor_right - left, height),
	] as Array[Rect2]

## The name at `BAND_NAME_PILL_FONT_SIZE`, measured once and threaded through the geometry below.
## `Vector2.ZERO` for no name / no font.
func _name_text_size(band_name: String) -> Vector2:
	var font: Font = ThemeDB.fallback_font
	if font == null or band_name == "":
		return Vector2.ZERO
	return font.get_string_size(band_name, HORIZONTAL_ALIGNMENT_LEFT, -1,
		_view.BAND_NAME_PILL_FONT_SIZE)

## The plate's INKED half-extents, end caps and border included — `MapView.pill_half_extent` asked
## about this pill's padding and border. The plate is centred on `x` within its rect, so this is also
## what the draw pass offsets by to put the plate back under the token.
func _name_plate_half(text_size: Vector2) -> Vector2:
	return _view.pill_half_extent(text_size, _view.BAND_NAME_PILL_PAD_X,
		_view.BAND_NAME_PILL_BORDER_WIDTH)

## Where the plate's rectangular BODY ends, measured from the pill's centre — i.e. the plate half-
## extent WITHOUT its end cap. Only the chip anchor wants this (see `_name_pill_rects`); everything
## measuring the label's size wants `_name_plate_half`.
func _name_plate_body_half_w(text_size: Vector2) -> float:
	return text_size.x * 0.5 + _view.BAND_NAME_PILL_PAD_X + _view.BAND_NAME_PILL_BORDER_WIDTH

## The over-cap count chip's text, "" for a stack the cap shows whole, written once so the string the caller DRAWS and the string the
## pill MEASURES its reservation against can never drift apart.
func _count_pill_text(count: int) -> String:
	return "×%d" % count if count > _view.BAND_STACK_MAX_CARDS else ""

## Draw the band's name into the ANCHOR rect `_name_pill_rects` measured and the cull cleared.
## The plate is the shared `_draw_pill_plate` — the same family as the `×N`/`+N` badges — with the
## FACTION COLOR on its border rather than its fill: the fill has to stay dark for `MARKER_BADGE_FG`
## text to read, and tinting it per faction would make every faction's label a different style.
## Returns that rect so the caller can centre the `×N` count pill on its right end, exactly as the
## faction bar does.
func _draw_band_name_pill(rect: Rect2, band_name: String, faction_color: Color) -> Rect2:
	var font: Font = ThemeDB.fallback_font
	var text_size := _name_text_size(band_name)
	if font == null or text_size == Vector2.ZERO:
		return Rect2()
	# The plate is LEFT-aligned in the rect, not centred in it: the rect ends at the CHIP ANCHOR, not
	# at the plate (see `_name_pill_rects`), while the plate itself still has to sit under the token.
	# `rect.position.x` is `center.x - half.x`, so this puts it back exactly on the hex centre.
	var half := _name_plate_half(text_size)
	var pill_center := Vector2(rect.position.x + half.x, rect.position.y + rect.size.y * 0.5)
	_view._draw_pill_plate(pill_center, text_size, _view.BAND_NAME_PILL_PAD_X, _view.MARKER_BADGE_BG,
		faction_color, _view.BAND_NAME_PILL_BORDER_WIDTH)
	_view.draw_string(font,
		Vector2(pill_center.x - text_size.x * 0.5, pill_center.y + text_size.y * NAME_PILL_BASELINE_FACTOR),
		band_name, HORIZONTAL_ALIGNMENT_LEFT, -1, _view.BAND_NAME_PILL_FONT_SIZE, _view.MARKER_BADGE_FG)
	return rect

## Where the text baseline sits below the plate's centre, as a fraction of the measured text height —
## the same optical centring `MapView._draw_count_pill` uses, so the two pill families sit their text
## identically.
const NAME_PILL_BASELINE_FACTOR := 0.32

## Faction-colored nameplate banner drawn under the PRIMARY band token (caller draws it for the
## active top card only — never the dimmed back cards). Ownership reads off the fill color, so no
## ring/disc is needed. This is the MID-zoom form only: it is sized off the token radius, so it
## cannot hold text at any legible size, and above `BAND_NAME_PILL_MIN_RADIUS` the name pill replaces
## it at the same anchor. Returns the bar Rect2 so the caller can anchor the `×N` count pill to its
## right end.
func _draw_band_banner(center: Vector2, token_radius: float, faction_color: Color, alpha: float = 1.0) -> Rect2:
	var width := token_radius * _view.BAND_BANNER_WIDTH_FACTOR
	var height := token_radius * _view.BAND_BANNER_HEIGHT_FACTOR
	var top := center.y + token_radius + token_radius * _view.BAND_BANNER_GAP_FACTOR
	var rect := Rect2(center.x - width * 0.5, top, width, height)
	if _band_banner_box == null:
		# Constant chrome (border) set once; per-call fields updated below.
		_band_banner_box = StyleBoxFlat.new()
		_band_banner_box.border_color = _view.BAND_BANNER_OUTLINE_COLOR
		_band_banner_box.set_border_width_all(int(_view.BAND_BANNER_OUTLINE_WIDTH))
	# `alpha` < 1 is a remembered band's bar; a live band's is 1.0 and draws exactly as before.
	var outline: Color = _view.BAND_BANNER_OUTLINE_COLOR
	outline.a *= alpha
	_band_banner_box.border_color = outline
	faction_color.a *= alpha
	_band_banner_box.bg_color = faction_color
	_band_banner_box.set_corner_radius_all(int(maxf(0.0, height * _view.BAND_BANNER_CORNER_RADIUS_FACTOR)))
	_view.draw_style_box(_band_banner_box, rect)
	return rect

## Travel/task destination arrow for a band, extracted so the stack draws it for the
## active card only. Skips the arrow when the band is already at its destination or the
## line would span the wrap seam.
func _draw_band_task_arrow(unit: Dictionary, center: Vector2, radius: float, origin: Vector2) -> void:
	var pos: Array = Array(unit.get("pos", []))
	if pos.size() != 2:
		return
	var dest_x: int = int(unit.get("dest_x", -1))
	var dest_y: int = int(unit.get("dest_y", -1))
	if dest_x < 0 or dest_y < 0:
		return
	if int(pos[0]) == dest_x and int(pos[1]) == dest_y:
		return
	var dest_center: Vector2 = _view._hex_center_wrapped(dest_x, dest_y, radius, origin)
	if abs(center.x - dest_center.x) > _view.last_map_size.x * 0.4:
		return
	var arrow_color: Color = _travel_arrow_color(String(unit.get("travel_task_kind", "")))
	_view.draw_line(center, dest_center, arrow_color, _view.BAND_TASK_ARROW_WIDTH)
	_view._draw_arrowhead(center, dest_center, arrow_color)

func _travel_arrow_color(task_kind: String) -> Color:
	match task_kind:
		"harvest":
			return Color(0.3, 0.8, 0.3, 0.85)  # Green
		"hunt":
			return Color(0.8, 0.3, 0.3, 0.85)  # Red
		"scout":
			return Color(0.3, 0.6, 0.9, 0.85)  # Blue
		_:
			return Color(0.7, 0.7, 0.7, 0.85)  # Gray

## Draw an expedition's map body (docs/plan_exploration_and_sites.md §2 / §2b): a hollow,
## faction-tinted disc — visually distinct from a resident band's solid dot — carrying a mission
## glyph (scout = ⚑ flag, trade = 📦 pack, station = ⚓, envoy = ✉ — each the fallback
## for its `ExpeditionSprites` art). Phase decoration: an `awaiting` party
## pulses an amber ring (needs a command). The shared label / travel arrow / selection ring stay in
## `_draw_unit`.
func _draw_expedition_body(unit: Dictionary, center: Vector2, marker_radius: float, color: Color) -> void:
	var mission := String(unit.get("expedition_mission", ""))
	var glyph := _view.EXPEDITION_GLYPH
	# The mission's ART key: a party on none of the named missions is a SCOUTING party, whatever its
	# mission string says, exactly as the glyph default above reads it.
	var art_mission := HudExpeditionVocab.EXPEDITION_MISSION_SCOUT
	if mission == _view.EXPEDITION_TRADE_MISSION \
			or mission == _view.EXPEDITION_STATION_MISSION or mission == _view.EXPEDITION_ENVOY_MISSION:
		# A mission whose sprite fails to resolve falls to its glyph below.
		art_mission = mission
	if mission == _view.EXPEDITION_TRADE_MISSION:
		glyph = _view.EXPEDITION_TRADE_GLYPH
	elif mission == _view.EXPEDITION_STATION_MISSION:
		glyph = _view.EXPEDITION_STATION_GLYPH
	elif mission == _view.EXPEDITION_ENVOY_MISSION:
		glyph = _view.EXPEDITION_ENVOY_GLYPH
	# Dark backing disc keeps the glyph legible over any terrain (mirrors the site/herd markers).
	_view.draw_circle(center, marker_radius, Color(0.04, 0.06, 0.07, _view.EXPEDITION_DISC_ALPHA))
	# Hollow faction ring — no solid fill, so it never reads as a resident band's dot.
	_view.draw_arc(center, marker_radius * _view.EXPEDITION_RING_FACTOR, 0, TAU, 24, color, _view.EXPEDITION_RING_WIDTH)
	# Mission ART at the center (`ExpeditionSprites`), drawn the fauna marker's way (`_draw_marker_sprite`,
	# the same drop shadow, untinted, under the renderer's pinned filter); the glyph is the fallback for
	# a mission with no art.
	var sprite := ExpeditionSprites.for_mission(art_mission)
	if sprite != null:
		_view._draw_marker_sprite(center, sprite,
			int(maxf(_view.EXPEDITION_SPRITE_MIN_SIZE, marker_radius * _view.EXPEDITION_SPRITE_SIZE_FACTOR * 2.0)))
		_draw_expedition_phase_marks(unit, center, marker_radius)
		return
	var font: Font = ThemeDB.fallback_font
	if font != null:
		var glyph_size: int = int(maxf(12.0, marker_radius * _view.EXPEDITION_GLYPH_SIZE_FACTOR * 2.0))
		var text_size: Vector2 = font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, glyph_size)
		var pos := Vector2(center.x - text_size.x * 0.5, center.y + glyph_size * 0.34)
		_view.draw_string(font, pos, glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, glyph_size, _view.EXPEDITION_GLYPH_COLOR)
	_draw_expedition_phase_marks(unit, center, marker_radius)

## The expedition marker's PHASE decoration, drawn over its face whichever face it wears (art or
## glyph): the awaiting-orders pulse.
func _draw_expedition_phase_marks(unit: Dictionary, center: Vector2, marker_radius: float) -> void:
	# Awaiting-orders idle indicator (scout): a pulsing amber ring (needs a command).
	# A shipment or envoy standing in a camp waits on an ANSWER and needs no command, so it pulses nothing.
	if String(unit.get("expedition_phase", "")) == _view.EXPEDITION_PHASE_AWAITING \
			and HudFormat.awaits_orders(unit):
		var pulse: float = 0.5 + 0.5 * sin(_view._expedition_time * _view.EXPEDITION_AWAITING_PULSE_SPEED)
		var ring_radius: float = marker_radius * (_view.EXPEDITION_AWAITING_RING_FACTOR + _view.EXPEDITION_AWAITING_PULSE_AMPLITUDE * pulse)
		var ring_color := Color(HudStyle.WARN.r, HudStyle.WARN.g, HudStyle.WARN.b, 0.45 + 0.4 * pulse)
		_view.draw_arc(center, ring_radius, 0, TAU, 28, ring_color, _view.EXPEDITION_AWAITING_RING_WIDTH)

## The LETHAL-GROUND mark: a ⚠ up-left of a player band's token while it stands where the sim is
## killing people (issue #614).
##
## **A STATE, NOT AN EVENT.** It is true for as long as the band is on that hex and gone the turn it
## moves off — so there is no edge to gate, and none of the *"has it camped or is it passing
## through?"* judgement an event would have needed. Nothing accumulates and nothing has to be
## dismissed.
##
## **`TileSurvivability.is_lethal` IS THE TEST**, the same authority the tile chip's ⚠ and the
## temperature overlay's hatch read, off the temperature `MapView` already decoded. A hex the world
## has no reading for draws nothing — unknown is not deadly.
##
## LOD-gated on `BAND_LETHAL_MARK_MIN_RADIUS` — its OWN threshold, higher than the banner's, because
## a ⚠ has to resolve as a triangle to mean anything and a dot or a nameplate does not. See that
## constant for the measurement. The temperature OVERLAY still hatches that ground at any zoom, which
## is the map-scale answer to the same question.
func _draw_band_lethal_mark(unit: Dictionary, center: Vector2, token_radius: float,
		radius: float, mark_at: Vector2 = NO_OVERRIDE) -> void:
	if radius < _view.BAND_LETHAL_MARK_MIN_RADIUS or not TileSurvivability.has_model():
		return
	var temperature: Variant = _view.tile_temperature.get(
		Vector2i(int(unit.get("current_x", -1)), int(unit.get("current_y", -1))), null)
	if temperature == null or not TileSurvivability.is_lethal(float(temperature)):
		return
	var size := int(round(token_radius * _view.BAND_LETHAL_MARK_SIZE_FACTOR))
	# Out along the up-left diagonal, far enough that the glyph's BOX clears the token — see
	# `BAND_LETHAL_MARK_CLEARANCE_FACTOR`.
	var mark_center := center + Vector2(-1.0, -1.0).normalized() \
		* (token_radius + float(size) * _view.BAND_LETHAL_MARK_CLEARANCE_FACTOR)
	if mark_at != NO_OVERRIDE:
		mark_center = mark_at
	# The bundled `warn` art tinted DANGER (the symbols family is one white tone tinted in code); the
	# glyph is the fallback when the art is missing.
	var lethal_art := SymbolSprites.for_symbol(SymbolSprites.KEY_WARN)
	if lethal_art != null:
		_view._draw_marker_sprite(mark_center, lethal_art, size, HudStyle.DANGER)
		return
	_view._draw_marker_glyph(mark_center, _view.BAND_LETHAL_MARK_GLYPH, size, HudStyle.DANGER,
		_view.BAND_LETHAL_MARK_STROKE_PX)

## **THE ANCHOR BADGE** — a light disc with the station art (⚓ fallback) on a host token's UPPER-LEFT shoulder (overlapping the glyph, not out at the hex corner),
## standing for our delegate stationed on that host's tile (`MapView.station_badges`). The party draws no
## card of its own there. Follow-badge house style (light disc, `PANEL_SOLID`-weight rim) but the rim is OUR
## faction's colour. Gated on `ICON_MIN_DETAIL_RADIUS`; full alpha even on a ghost. Foreign hosts carry
## neither the player-only ⚠ nor any other upper-left decoration, so the corner is free.
func _draw_station_badge(center: Vector2, token_radius: float, radius: float, tile: Vector2i,
		rim_color: Color, badge_at: Vector2 = NO_OVERRIDE) -> void:
	if radius < _view.ICON_MIN_DETAIL_RADIUS:
		return
	_station_badge_tiles[tile] = true
	var glyph_half := token_radius * _view.BAND_STAGE_GLYPH_SIZE_FACTOR * 0.5
	var badge_center := center + Vector2(-1.0, -1.0) * glyph_half * _view.BAND_STATION_BADGE_OFFSET_FACTOR
	if badge_at != NO_OVERRIDE:
		badge_center = badge_at
	var disc_radius: float = token_radius * _view.BAND_STATION_BADGE_DISC_FACTOR
	_station_badge_geometry[tile] = {"center": badge_center, "radius": disc_radius, "token_center": center,
		"token_radius": token_radius}
	_view.draw_circle(badge_center, disc_radius, Color(HudStyle.INK, 0.95))
	_view.draw_arc(badge_center, disc_radius, 0, TAU, _view.BAND_FOLLOW_BADGE_RIM_SEGMENTS,
		rim_color, _view.BAND_STATION_BADGE_RIM_WIDTH)
	var glyph_size := int(maxf(_view.SECONDARY_ICON_MIN_SIZE, token_radius * _view.BAND_STATION_BADGE_SIZE_FACTOR))
	var art := ExpeditionSprites.for_mission(_view.EXPEDITION_STATION_MISSION)
	if art != null:
		_view._draw_marker_sprite(badge_center, art, glyph_size)
	else:
		_view._draw_marker_glyph(badge_center, _view.EXPEDITION_STATION_GLYPH, glyph_size, HudStyle.PANEL_SOLID)

## The home guard's row: the units at home on this band's camp (`ArmyTree.home_guard`) as a plated row centred ABOVE the token,
## clear of its food dot, ⚠ and anchor badge: a shield filled with their readiness (`ArmyTree.readiness_color`) then the size
## mark of the unit that holds everything at home there (`HudArmyVocab.LEVEL_MARKS`), on the name pill's plate
## (`PlatedMark.draw_above`, the one drawing both renderers share). Own bands only: the client is handed no home-guard figures
## for another people's camp. Drawn wherever the token is; below `ICON_MIN_DETAIL_RADIUS` it is the rimless shield alone.
func _draw_home_guard_badge(unit: Dictionary, center: Vector2, token_radius: float, radius: float,
		tile: Vector2i) -> void:
	var guard := ArmyTree.home_guard(_view.army_units, int(unit.get("band_id", HudConst.NO_BAND_ID)))
	if guard.is_empty():
		return
	var fill := ArmyTree.readiness_color(int(guard["readiness"]))
	var mark := ArmyTree.level_mark(int(guard["level"]))
	var bottom := Vector2(center.x, center.y - token_radius * _view.BAND_HOME_GUARD_ROW_CLEAR_FACTOR
		- _view.BAND_HOME_GUARD_ROW_GAP)
	var has_plate: bool = radius >= _view.ICON_MIN_DETAIL_RADIUS
	var rect: Rect2
	if has_plate:
		rect = PlatedMark.draw_above(_view, bottom, mark, fill)
	else:
		rect = PlatedMark.draw_shield(_view, bottom - Vector2(0.0, PlatedMark.SHIELD_HALF_HEIGHT), fill)
	_home_guard_badges[tile] = {"rect": rect, "mark": mark, "readiness": int(guard["readiness"]), "fill": fill,
		"has_plate": has_plate, "token_center": center, "token_radius": token_radius}

## Where the home-guard shield drew, per tile: `{rect, mark, readiness, fill, has_plate, token_center, token_radius}` (harness probe).
func home_guard_badges() -> Dictionary:
	return _home_guard_badges

## The badge on a LIVE host's stack: worn by the tile's active card, where the nameplate hangs. Only a
## party whose host is a live band standing in this very group badges here (a ghost host's badge is the
## ghost's, even when another band of ours happens to share the hex).
func _draw_station_badge_on_active(group: Array, tile: Vector2i, radius: float, origin: Vector2,
		sources: Dictionary) -> void:
	var party_entity := -1
	var host := -1
	for unit in group:
		if bool((unit as Dictionary).get("is_expedition", false)):
			continue
		party_entity = _badged_party_for(sources, tile, int((unit as Dictionary).get("band_id", HudConst.NO_BAND_ID)))
		if party_entity >= 0:
			host = int((unit as Dictionary).get("entity", -1))
			break
	if party_entity < 0:
		return
	var center: Vector2 = _view._hex_center_wrapped(tile.x, tile.y, radius, origin)
	for camp in _shared_camps(group, tile):
		if int((camp["unit"] as Dictionary).get("entity", -1)) == host:
			_draw_station_badge(_shared_camp_center(center, camp["at"], radius),
				radius * _view.BAND_TOKEN_RADIUS_FACTOR * _view.BAND_SHARED_CAMP_SCALE, radius, tile,
				_station_badge_color(party_entity))
			return
	var deck: Dictionary = _view.unit_deck_info(tile)
	# On a deck the anchor badge rides the top card's top-left corner.
	var badge_at := ((deck["card_rects"] as Array)[0] as Rect2).position if not deck.is_empty() else NO_OVERRIDE
	_draw_station_badge(center, radius * _view.BAND_TOKEN_RADIUS_FACTOR, radius, tile, _station_badge_color(party_entity), badge_at)

## The badged party (entity) on `tile` whose destination host is `host_band`, or -1.
func _badged_party_for(sources: Dictionary, tile: Vector2i, host_band: int) -> int:
	if not sources.has(tile):
		return -1
	for entity in sources[tile]:
		for unit in _view.units:
			if int(unit.get("entity", -1)) == int(entity) \
					and int(unit.get("expedition_destination_band", HudConst.NO_BAND_ID)) == host_band:
				return int(entity)
	return -1

## Rim colour: the badged party's own faction colour.
func _station_badge_color(party_entity: int) -> Color:
	for unit in _view.units:
		if int(unit.get("entity", -1)) == party_entity:
			return _band_faction_color(unit)
	return HudStyle.PANEL_SOLID

## Where the badge drew, per tile: `{center, radius, token_center, token_radius}` (harness probe).
func station_badge_geometry() -> Dictionary:
	return _station_badge_geometry

## Tiles whose host token wore the anchor badge in the last draw pass.
func station_badge_tiles() -> Array:
	return _station_badge_tiles.keys()

## The migration-mode badge: the `follow` hoofprint (👣 fallback) on a disc at the token's upper-right, shown while any of the
## band's hunt rows moves its camp with a herd. Gated on the detail radius like the nameplate — below
## it the glyph is a smudge.
func _draw_band_follow_badge(unit: Dictionary, center: Vector2, token_radius: float,
		radius: float, badge_at: Vector2 = NO_OVERRIDE) -> void:
	if radius < _view.ICON_MIN_DETAIL_RADIUS or not MapView.unit_follows_herd(unit):
		return
	var badge_center := center + Vector2(token_radius, -token_radius) * _view.BAND_FOLLOW_BADGE_OFFSET_FACTOR
	if badge_at != NO_OVERRIDE:
		badge_center = badge_at
	var disc_radius: float = token_radius * _view.BAND_FOLLOW_BADGE_DISC_FACTOR
	var glyph_size := int(maxf(_view.SECONDARY_ICON_MIN_SIZE, token_radius * _view.BAND_FOLLOW_BADGE_SIZE_FACTOR))
	var art := HudSprites.for_mark(HudWorkVocab.FOLLOW_MARK)
	if art != null:
		# The hoofprint art is PALE, so it takes a DARK disc with an ink rim (the expedition markers'
		# treatment); the glyph fallback below keeps the light disc a dark colour emoji needs.
		_view.draw_circle(badge_center, disc_radius, Color(HudStyle.PANEL_SOLID, 0.95))
		_view.draw_arc(badge_center, disc_radius, 0, TAU, _view.BAND_FOLLOW_BADGE_RIM_SEGMENTS,
			HudStyle.INK, _view.BAND_FOLLOW_BADGE_RIM_WIDTH)
		_view._draw_marker_sprite(badge_center, art, glyph_size)
		return
	# A LIGHT disc: the footprints are a dark colour glyph (the emoji font ignores the tint), so they
	# read on the console's ink and vanish on its panel fill — measured on the first render.
	_view.draw_circle(badge_center, disc_radius, Color(HudStyle.INK, 0.95))
	_view.draw_arc(badge_center, disc_radius, 0, TAU, _view.BAND_FOLLOW_BADGE_RIM_SEGMENTS,
		HudStyle.PANEL_SOLID, _view.BAND_FOLLOW_BADGE_RIM_WIDTH)
	_view._draw_marker_glyph(badge_center, _view.BAND_FOLLOW_BADGE_GLYPH, glyph_size, HudStyle.INK)

## One decoration on a player band marker: a food-runway dot (green/amber/red by
## the shared BandFoodStatus thresholds) up-and-right of the marker.
func _draw_band_status(unit: Dictionary, center: Vector2, marker_radius: float, dot_at: Vector2 = NO_OVERRIDE) -> void:
	var turns: float = float(unit.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
	var dot_color := BandFoodStatus.color_for_turns(turns)
	var dot_radius: float = marker_radius * _view.BAND_FOOD_DOT_RADIUS_FACTOR
	var dot_center := center + Vector2(marker_radius, -marker_radius) * _view.BAND_FOOD_DOT_OFFSET_FACTOR
	if dot_at != NO_OVERRIDE:
		dot_center = dot_at
	var pos: Array = Array(unit.get("pos", []))
	if pos.size() == 2:
		_food_dots[Vector2i(int(pos[0]), int(pos[1]))] = {"center": dot_center, "radius": dot_radius}
	_view.draw_circle(dot_center, dot_radius, dot_color)
	_view.draw_arc(dot_center, dot_radius, 0, TAU, 10, Color(0, 0, 0, 0.5), 1.0)
