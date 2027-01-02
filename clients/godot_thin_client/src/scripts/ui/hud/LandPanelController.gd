class_name LandPanelController
extends RefCounted

## **The land panel's facts and presses.** Gathers what the hex and its lit subject hold (off the same data
## functions the detail card reads), hands them to `LandPanelModel`, draws the answer with `LandPanel`, and
## turns a press back into the call today's button makes. The card (`%TilePanel`) holds only an open verb's
## form, and shows only while one stands.

const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")
const P = HudComposeVocab.BARE_FORECAST_PREFIX
const FP = HudComposeVocab.FORAGE_FORECAST_PREFIX
const HudJobVocabRef = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

## Something else was picked on the map.
signal picked_changed

var view: LandPanel = null
## Set once both exist; a job draws through this panel.
var jobs: JobController = null

var _page := 0
## `Build` is open on the hex: the builds it offers stand as things.
var _page_hex := Vector2i(-1, -1)
## The subject the page belongs to: another one starts at the first.
## The widest the panel's row has asked for in this selection.
var _width_held := HeldSlots.new()
var _sizing := false
var _page_subject: Array = []

var _hud: CanvasLayer = null
var _layout: ScreenLayoutController = null
var _selection: HudSelectionState = null
var _band_labor: HudBandLaborState = null
var _compose: ComposeState = null
var _topbar: FactionReadouts = null
var _card: SelectionCardController = null
var _drawer: SubjectDrawerController = null
var _dcc: DrawerComposeController = null
var _bandpanel: BandPanelController = null
var _camp: CampStoryController = null
var _about := AboutData.new()
var _battles: BattleController = null
var _targeting: TargetingController = null
var _tile_panel: PanelCard = null
var _dock: MarginContainer = null
var _dock_bottom_margin := 0
var _card_look: DetailCardLook = null
var _item_names: Dictionary = {}

## How many times the facts were read and the panel laid out; a harness reads both.
var refresh_count := 0
var place_count := 0
var _queued := false
var _facts: Dictionary = {}
## What is picked, so a new pick is announced once.
var _picked: Array = []
## The work groups the map last read (`LandPanel.work_groups_given`).
var _work: Dictionary = {}


## `parts` is every collaborator by name: the HUD builds it once.
func setup(parts: Dictionary) -> void:
	_hud = parts["hud"]
	_layout = parts["layout"]
	_selection = parts["selection"]
	_band_labor = parts["band_labor"]
	_compose = parts["compose"]
	_topbar = parts["topbar"]
	_card = parts["card"]
	_drawer = parts["drawer"]
	_dcc = parts["drawercompose"]
	_bandpanel = parts["bandpanel"]
	_camp = parts["camp"]
	_battles = parts["battles"]
	_targeting = parts["targeting"]
	_about.setup(parts)
	_tile_panel = parts["tile_panel"]
	_dock = parts["dock"]
	_dock_bottom_margin = _dock.get_theme_constant("margin_bottom")
	# The card stands at the room's own left edge and insets its words itself.
	_dock.add_theme_constant_override("margin_left", 0)
	view = LandPanel.new()
	_hud.add_child(view)
	_hud.move_child(view, (parts["layout_root"] as Node).get_index() + 1)
	view.action_requested.connect(on_action)
	view.closed.connect(close_panel)
	view.work_groups_given.connect(_on_work_groups)
	view.visible = false
	_tile_panel.visible = false
	_dock.visible = false
	_layout.layout_changed.connect(_place)
	# The row the dock stands in may be resized after the layout changed: the card's margin is read off it.
	(_dock.get_parent() as Control).resized.connect(_sync_card, CONNECT_DEFERRED)
	_layout.panel_allowed_changed.connect(func(_allowed: bool) -> void: refresh())
	_card_look = DetailCardLook.new()
	_card_look.name = "DetailCardLook"
	_hud.add_child(_card_look)
	_card_look.setup(_tile_panel, _layout.glass())
	_card_look.close_requested.connect(close_form)


func set_item_names(names: Dictionary) -> void:
	_item_names = names


# ---- open and close -----------------------------------------------------------

func is_panel_open() -> bool:
	return view != null and view.visible


func set_card_open(open: bool) -> void:
	if open == _drawer.reading:
		return
	if not open:
		close_form()
		return
	_drawer.reading = true
	_rerender_card()
	_drawer.fit_subject_drawer(true)


func _rerender_card() -> void:
	_drawer.render_subject_drawer()
	refresh()


func is_card_open() -> bool:
	return _tile_panel.visible


## The card's `✕` and Esc: the verb's form goes, and the card with it.
func close_form() -> void:
	var was_reading := _drawer.reading
	_drawer.reading = false
	if _bandpanel.has_pending_verb():
		_bandpanel.close_verb_form()
	if was_reading:
		_rerender_card()
	else:
		refresh()


## `✕`: the panel and the card close and the hex is let go.
func close_panel() -> void:
	if jobs != null:
		jobs.close()
	_hud.call("release_selection")


## What the big view of what is picked is written from.
func about_data() -> Dictionary:
	var data := _about.gather(_facts, _names(_facts), _climate_words)
	data["farm_only"] = String(_facts.get("kind", "")) == V.KIND_LAND and farm_only(_selection.tile_info())
	return data


## Ground nobody can gather on that a crop can be planted in, with nothing of ours on it yet.
func farm_only(tile: Dictionary) -> bool:
	var x := int(tile.get("x", -1))
	var y := int(tile.get("y", -1))
	return DetailFormat.offsite_crop_verb(tile) != "" and _card.forage_site_crew(tile) <= 0 \
		and _card.forage_builders(tile) <= 0 and RungQuotes.held(tile, FP).is_empty() \
		and String(tile.get("patch_committed_species", "")) == "" \
		and not SourceForecast.build_is_declared(tile, FP) \
		and _band_labor.unstaffed_build_forage(x, y, SourceForecast.build_crew_staffed(tile, FP)) == ""


## The rung `track` says is being raised, `{}` with none.
static func _raising(track: Array) -> Dictionary:
	for row: Dictionary in track:
		if bool(row.get(RungLadder.ROW_ROUTE_BUILDING_KEY, false)):
			return row
	return {}


## The facts the big view of the picked herd writes (`The herd`), `{}` with none.
func herd_about_section(panel: Dictionary) -> Dictionary:
	for section: Dictionary in JobModelAbout.about(_about.gather(panel, [], _climate_words))["sections"]:
		if String(section.get(HudJobVocabRef.ID, "")) == HudJobVocabRef.SECTION_ABOUT:
			return section
	return {}


## The player's own band the panel is on, `{}` on anything else.
func about_band() -> Dictionary:
	return _selection.unit() if String(_facts.get("kind", "")) == V.KIND_BAND else {}


## The panel's facts as last read.
func facts() -> Dictionary:
	return _facts


func request_refresh() -> void:
	if _queued:
		return
	_queued = true
	_run_queued.call_deferred()


## A pass that ran in between has already answered the request.
func _run_queued() -> void:
	if _queued:
		refresh()


func refresh() -> void:
	_queued = false
	if view == null:
		return
	var open := not _selection.tile_info().is_empty()
	_layout.set_panel_open(open)
	_sync_card()
	refresh_count += 1
	# The facts are read even while a stage screen hides the panel, so closing it never shows old ones.
	if open:
		var tile_now := _selection.tile_info()
		var hex := Vector2i(int(tile_now.get("x", -1)), int(tile_now.get("y", -1)))
		if hex != _page_hex:
			_page_hex = hex
			_page = 0
		var subject := [hex, _selection.subject(), _selection.unit().get("entity", -1),
			_selection.herd().get("id", ""), ArmyTree.occupant_key(_selection.army()),
			_selection.battle().get("id", 0), jobs.subject_key() if jobs != null else ""]
		if subject != _page_subject:
			_page_subject = subject
			_page = 0
		_facts = _gather()
		if jobs != null and jobs.is_about():
			jobs.show_about()
		elif jobs != null and jobs.holds_selection():
			# The ground's own heading, not the card's lit subject, names the hex in the job's quiet words.
			var job_facts := jobs.panel_facts(_land_facts(_selection.tile_info()), _facts)
			if not job_facts.is_empty():
				_facts = job_facts
		elif jobs != null and _opens_as_job():
			jobs.adopt_herd(String(_selection.herd().get("id", "")))
			var herd_job := jobs.panel_facts(_land_facts(_selection.tile_info()), _facts)
			if not herd_job.is_empty():
				_facts = herd_job
		if jobs != null and not jobs.is_open():
			jobs.forget_from_list()
		# It grows while a selection lasts, so a figure changing never moves its edge.
		var held_key := [_selection.tile_info().get("x", -1), _selection.tile_info().get("y", -1),
			_selection.subject(), _selection.unit().get("entity", -1), _selection.herd().get("id", ""),
			jobs.held_subject(), JobRow.state_of(_facts.get("parts", [])), _layout.rect(ScreenLayout.ROOM)]
		_facts[V.HELD_KEY] = held_key
		_width_held.begin(held_key)
		_sizing = true
		_layout.set_panel_width(_width_held.most("width", view.wanted_width(_facts)))
		_sizing = false
		_layout.set_panel_columns(not (_facts.get("columns", []) as Array).is_empty()
			or not (_facts.get(V.ITEMS, []) as Array).is_empty()
			or not (_facts.get("parts", []) as Array).is_empty(),
			[V.LAYOUT_JOB, V.LAYOUT_CREW].has(String(_facts.get(V.LAYOUT, ""))),
			String(_facts.get(V.LAYOUT, "")) == V.LAYOUT_CREW)
		var tile := _selection.tile_info()
		var picked := [tile.get("x", -1), tile.get("y", -1), _selection.subject(),
			_selection.unit().get("entity", -1), _selection.herd().get("id", ""),
			ArmyTree.occupant_key(_selection.army()), _selection.battle().get("id", 0)]
		if picked != _picked:
			_picked = picked
			picked_changed.emit()
		var sender := _bandpanel.verb_band()
		if _drawer.reading:
			_card_look.set_heading(String(_facts.get("heading", "")),
				V.HEX % [int(tile.get("x", -1)), int(tile.get("y", -1))])
		else:
			_card_look.set_heading(HudFormat.band_name(sender) if not sender.is_empty() else "", "")
		_card_look.queue_dress()
	_place()


## The selection was let go: the next one is measured afresh.
func forget_layout() -> void:
	_width_held.begin(null)
	if view != null:
		view.forget_layout()


## The rects moved, or the facts did.
func _place() -> void:
	# A width asked for in the middle of a refresh is laid out by that refresh.
	if view == null or _sizing:
		return
	var shown := not _selection.tile_info().is_empty() and _layout.panel_drawn() and not _layout.need_open()
	view.visible = shown
	_sync_card()
	if not shown:
		_layout.glass().clear_pane(V.PANE)
		return
	place_count += 1
	var panel := _layout.rect(ScreenLayout.PANEL)
	view.place(panel, _layout.rect(ScreenLayout.PANEL_TEXT))
	_layout.glass().set_pane(V.PANE, panel, _layout.panel_fades())
	var built := LandPanelPaging.paged(LandPanelModel.build(_facts), view.column_limit(_layout.is_small()),
		_page, view.text_width())
	built[V.SMALL] = _layout.is_small()
	built[V.HELD_KEY] = _facts.get(V.HELD_KEY, [])
	view.show_model(built)
	# Only a page that can be drawn is kept, so a press past the last one is not owed back.
	_page = view.shown_page()


## The card stands in the layout's `sheet` rect, only while it is asked for.
func _sync_card() -> void:
	var form := (_drawer.reading or _drawer.verb_form_shown()) and not _selection.tile_info().is_empty()
	var shown := form and _layout.panel_allowed() and not _layout.listing_open()
	_tile_panel.visible = shown
	_dock.visible = shown
	_layout.set_card_shown(shown, form)
	if not shown:
		return
	var sheet := _layout.rect(ScreenLayout.SHEET)
	var bottom := minf((_dock.get_parent() as Control).get_global_rect().end.y,
		_dock.get_viewport_rect().size.y)
	var margin := _dock_bottom_margin
	if sheet.has_area():
		# The words stop a fade's depth above the card's foot; the glass fades over that depth. A card that
		# takes the whole room ends at a docked panel or the screen, and keeps the depth for its words. The
		# two margins never add to more than the room, or the row would grow a little at every refresh.
		var fade := 0.0 if _layout.card_fills() else ScreenLayout.CARD_FADE
		margin = maxi(int(bottom - sheet.end.y + fade), _dock_bottom_margin)
		margin = mini(margin, maxi(int(bottom - sheet.position.y - ScreenLayout.CARD_FADE), 0))
		_card_look.stand_in(sheet.size.x, _layout.lead())
		_card_look.set_head_fade(0.0 if _layout.card_over_events() or _layout.events_rect().size.y <= 0.0
			else GlassLayer.EVENTS_FOOT)
	_dock.add_theme_constant_override("margin_bottom", margin)


# ---- facts --------------------------------------------------------------------

func _gather() -> Dictionary:
	var tile := _selection.tile_info()
	var facts: Dictionary
	match _selection.subject():
		HudSelectionState.SUBJECT_UNIT:
			facts = _unit_facts(_selection.unit())
		HudSelectionState.SUBJECT_HERD:
			facts = _herd_facts(_selection.herd())
		HudSelectionState.SUBJECT_ARMY:
			facts = _army_facts(_selection.army())
		HudSelectionState.SUBJECT_BATTLE:
			facts = _battle_facts(_selection.battle())
		_:
			facts = _land_facts(tile)
	var deadly := _deadly_climate(tile, facts)
	if not deadly.is_empty():
		facts["quiet"] = [deadly] + (facts.get("quiet", []) as Array)
	facts["quiet"] = _once(facts.get("quiet", []))
	var names := _names(facts)
	if names.size() > 1:
		facts["names"] = names
	# Anything with no painting of its own stands on the ground's; unexplored ground has none.
	if (facts.get("painting", {}) as Dictionary).is_empty() and String(facts.get("kind", "")) != V.KIND_UNEXPLORED:
		facts["painting"] = LandPanelModel.land_painting(int(tile.get("terrain_id", -1)), false, false)
	var kind := String(facts.get("kind", ""))
	facts["heading_action"] = {V.ACTION: V.ACT_MORE, "toggle": true}
	if kind == V.KIND_LAND or kind == V.KIND_REMEMBERED:
		_as_things(facts, names)
	elif kind == V.KIND_HERD:
		_as_herd_thing(facts, names)
	return facts


# ---- a picked herd -------------------------------------------------------------

## A picked herd our people work, or may hunt or herd now, opens as its job.
func _opens_as_job() -> bool:
	return not jobs.is_open() and _selection.subject() == HudSelectionState.SUBJECT_HERD \
		and _herd_block(_live_herd(_selection.herd())) == ""


func _live_herd(selected: Dictionary) -> Dictionary:
	var live := _band_labor.find_world_herd(String(selected.get("id", "")))
	return live if not live.is_empty() else selected


## Why nobody can be sent to `herd` now, in a few words; `""` where its job opens.
func _herd_block(herd: Dictionary) -> String:
	if not bool(herd.get("huntable", false)):
		return V.HERD_NOT_HUNTED
	if _dcc.reads.job_seed_band().is_empty():
		return V.HERD_NO_BAND
	return ""


## A herd nobody can be sent to: its picture and head, what endangers it, and the dim button with why.
func _as_herd_thing(facts: Dictionary, names: Array) -> void:
	var herd := _live_herd(_selection.herd())
	var reason := _herd_block(herd)
	if reason == "" or (jobs != null and jobs.is_open()
			and jobs.subject_key() == HudJobVocabRef.HERD_SUBJECT + String(herd.get("id", ""))):
		return
	var species := String(herd.get("species", herd.get("label", "")))
	var head := herd_head_count(herd)
	# The heading names it; under the picture is only how many are here.
	var item := {"id": "herd", "name": "", "art": HudObjectVocab.animal(species), "action": {},
		"figure": HudArmyVocab.grouped(head) if head > 0 else "", "side": V.HERE if head > 0 else "",
		"rank": V.RANK_PLAIN, "tooltip": herd_head_words(herd)}
	var quiet: Array = (facts.get("quiet", []) as Array).duplicate()
	for entry: Dictionary in names:
		if String(entry["kind"]) == "land":
			quiet.append(_quiet(String(entry["text"]), LookStyle.Tone.QUIET, String(entry["tooltip"]),
				entry["action"]))
	var others := _name_items(names.filter(func(entry: Dictionary) -> bool:
		return not bool(entry.get("lit", false))))
	var word: String = V.HUNT
	if _dcc.hunt.herd_is_managed(herd):
		word = V.HERDERS
	facts["verbs"] = [_verb(reason, {}, false), _verb(word, {}, false, reason)]
	facts[V.LAYOUT] = V.LAYOUT_THINGS
	facts[V.ITEMS] = [item] + others
	facts["panel_quiet"] = quiet


## Animals in `herd`, its weight where it is not counted in head.
static func herd_head_count(herd: Dictionary) -> int:
	var head := SourceForecast.animal_count(float(herd.get("biomass", 0.0)), float(herd.get("body_mass", 0.0)))
	return head if head != SourceForecast.ANIMAL_COUNT_NONE else roundi(float(herd.get("biomass", 0.0)))


## `19 of the 22 this land feeds`.
static func herd_head_words(herd: Dictionary) -> String:
	var capacity := float(herd.get("carrying_capacity", 0.0))
	var head := SourceForecast.animal_count(float(herd.get("biomass", 0.0)), float(herd.get("body_mass", 0.0)))
	var ceiling := SourceForecast.animal_count(capacity, float(herd.get("body_mass", 0.0))) \
		if head != SourceForecast.ANIMAL_COUNT_NONE else roundi(capacity)
	if ceiling <= 0:
		return ""
	return V.HERD_OF_FEEDS % [HudArmyVocab.grouped(herd_head_count(herd)), HudArmyVocab.grouped(ceiling)]


# ---- the hex as things ---------------------------------------------------------

## The land's things beside what else stands there, and the heading's few words: a climate that kills,
## another people's name, that it is remembered, and the idle hands a job here would be seeded from.
func _as_things(facts: Dictionary, names: Array) -> void:
	var remembered := String(facts["kind"]) == V.KIND_REMEMBERED
	var quiet: Array = []
	var items: Array = []
	var links: Array = []
	for column: Dictionary in facts.get("columns", []):
		if column.has("thing"):
			items.append((column["thing"] as Dictionary).merged({"rank": int(column["rank"])}))
		if String(column["id"]) == V.BUILD_ID:
			links = column["links"]
	if not remembered:
		items = _bundle_buildings(items)
	# What the wild things can take, less what they never will.
	if not remembered and jobs != null:
		links = links.duplicate()
		for choice: Dictionary in jobs.wild_choices(""):
			if not bool(choice.get("never", false)):
				links.append({"text": V.a_thing(String(choice["name"]))})
	if not links.is_empty():
		items.append(_build_item(links))
	items = _name_items(names) + items
	for entry: Dictionary in facts.get("quiet", []):
		if entry.get("tone", LookStyle.Tone.QUIET) == LookStyle.Tone.DANGER or entry.has("color") \
				or not (entry.get("action", {}) as Dictionary).is_empty() or String(entry["text"]) == V.REMEMBERED:
			quiet.append(entry)
	var idle := 0 if remembered else _idle_hands()
	if idle > 0:
		var figure := _quiet(str(idle), LookStyle.Tone.INK)
		figure["strong"] = true
		quiet.append(figure)
		quiet.append(_quiet(_idle_words(idle)))
	facts[V.LAYOUT] = V.LAYOUT_THINGS
	LandPanelModel.vary_people(items)
	facts[V.ITEMS] = items
	facts["panel_quiet"] = quiet


## The one `Build`, which opens the buildings panel on what can be built.
func _build_item(links: Array) -> Dictionary:
	var words: Array = links.map(func(link: Dictionary) -> String: return String(link["text"]))
	var last: String = words.pop_back()
	var tip := V.TIP_BUILD % (last if words.is_empty() else V.OR_JOIN % [", ".join(PackedStringArray(words)), last])
	return {"id": V.BUILD_ID, "name": V.BUILD, "art": HudObjectVocab.PERSON_BUILD, "rank": V.RANK_BUILD,
		"action": {V.ACTION: V.ACT_BUILDINGS, "side": HudJobVocabRef.SIDE_BUILD}, "hover": tip}


## From three buildings of ours, one thing for them all; one in trouble also stands on its own after it.
func _bundle_buildings(items: Array) -> Array:
	var standing: Array = hex_buildings(_selection.tile_info())["standing"]
	if standing.size() < V.BUNDLE_FROM:
		return items
	var ids := {}
	var arts: Array = []
	for entry: Dictionary in standing:
		ids["store:%s" % entry["id"]] = true
		if arts.size() < V.BUNDLE_FROM:
			arts.append(entry["art"])
	var out: Array = []
	var troubled: Array = []
	var at := -1
	for item: Dictionary in items:
		if not ids.has(String(item.get("id", ""))):
			out.append(item)
			continue
		if at < 0:
			at = out.size()
		if String(item.get("warn", "")) != "":
			troubled.append(item.merged({"rank": V.RANK_PLAIN}, true))
	var bundle := {"id": V.BUNDLE_ID, "name": V.BUILDINGS_WORD, "figure": str(standing.size()),
		"figure_first": true, "art": arts[0], "arts": arts, "rank": V.RANK_PLAIN,
		"action": {V.ACTION: V.ACT_BUILDINGS, "side": HudJobVocabRef.SIDE_STANDING},
		"hover": V.TIP_LOOK % (V.BUILDINGS_COUNT % standing.size())}
	var stands := out.size() if at < 0 else at
	out.insert(stands, bundle)
	for index in troubled.size():
		out.insert(stands + 1 + index, troubled[index])
	return out


func _idle_words(idle: int) -> String:
	var words := V.IDLE_ONE if idle == 1 else V.IDLE_MANY
	var tile := _selection.tile_info()
	if _dcc.reads.bands_near(int(tile.get("x", -1)), int(tile.get("y", -1))) < 2:
		return words
	return V.IDLE_OF % [words, HudFormat.band_name(_dcc.reads.job_seed_band())]


## The idle hands of the band a job on this hex would open with.
func _idle_hands() -> int:
	var band := _dcc.reads.job_seed_band()
	return _band_labor.people_idle(band) if not band.is_empty() else 0


## What else stands on the hex, each a thing that picks it as its name in the heading does.
func _name_items(names: Array) -> Array:
	var out: Array = []
	for entry: Dictionary in names:
		var kind := String(entry["kind"])
		if kind == "land":
			continue
		var item := {"id": "name:%d" % out.size(), "name": String(entry["text"]), "action": entry["action"],
			"tooltip": String(entry["tooltip"]), "rank": V.NAMES_RANK,
			"hover": V.TIP_LOOK % String(entry["text"]), "art": HudObjectVocab.PARTY}
		var payload: Variant = (entry["action"] as Dictionary).get("payload")
		match kind:
			"unit":
				for unit: Dictionary in _selection.roster_units():
					if int(unit.get("entity", -1)) == int(payload):
						_band_item(item, unit)
			"army":
				var row: Dictionary = payload
				item["art"] = HudObjectVocab.ARMY_OWN if String(row.get("side", "")) == HudArmyVocab.SIDE_OWN \
					else HudObjectVocab.ARMY_RIVAL
			"force_unit":
				item["art"] = HudObjectVocab.ARMY_RIVAL
			"battle":
				item["art"] = HudObjectVocab.BATTLE
			"herd":
				for herd: Dictionary in _selection.roster_herds():
					if String(herd.get("id", "")) == String(payload):
						_herd_item(item, herd)
		out.append(item)
	return out


func _band_item(item: Dictionary, unit: Dictionary) -> void:
	item["figure"] = HudArmyVocab.grouped(int(unit.get("size", 0)))
	if not bool(unit.get("is_expedition", false)):
		item["art"] = HudObjectVocab.place(String(HudFormat.settlement_stage_view(unit)["id"]))


## A herd: its head, or the people on it with the warning its job would give.
func _herd_item(item: Dictionary, selected: Dictionary) -> void:
	var herd_id := String(selected.get("id", ""))
	var live := _band_labor.find_world_herd(herd_id)
	var herd: Dictionary = live if not live.is_empty() else selected
	var species := String(herd.get("species", herd.get("label", "")))
	item["name"] = species
	item["art"] = HudObjectVocab.animal(species)
	var head := herd_head_count(herd)
	item["figure"] = HudArmyVocab.grouped(head) if head > 0 else ""
	var crew := _card.herd_site_crew(herd)
	var rows := _job_rows(SourceForecast.LABOR_KIND_HUNT, int(herd.get("x", -1)), int(herd.get("y", -1)),
		herd_id, "", false)
	var workers := _herd_workers(herd, herd_id, crew, rows)
	if not workers.is_empty():
		_mark_alert(item, workers)
	if crew > 0:
		# Builders with nobody hunting are drawn as herders, and say what they do.
		var building := _card.herd_site_hunters(herd) <= 0
		item["art"] = HudObjectVocab.PERSON_HERD if building or _dcc.hunt.herd_is_managed(herd) \
			else HudObjectVocab.PERSON_HUNT
		item["figure"] = HudArmyVocab.grouped(crew)
		item["side"] = V.BUILDING_WORD if building else V.AT_WORK
		item["hover"] = V.TIP_CHANGE
	elif _dcc.hunt.herd_compose_available(herd):
		item["hover"] = V.TIP_HUNT % species.to_lower()


## A thing's second line: the job column's warning or danger, never dropped.
static func _mark_alert(item: Dictionary, column: Dictionary) -> void:
	var alert := String(column.get("alert", ""))
	if alert != "":
		item["warn"] = alert
		item["danger"] = bool(column.get("alert_danger", false))


## The quiet words with no word said twice.
func _once(quiet: Array) -> Array:
	var said: Dictionary = {}
	var out: Array = []
	for entry: Dictionary in quiet:
		var key := String(entry.get("text", "")).to_lower()
		if key == "" or said.has(key):
			continue
		said[key] = true
		for part: String in key.split(V.CLIMATE_JOIN):
			said[part] = true
		out.append(entry)
	return out


## The warning a climate that kills carries, `{}` elsewhere. It goes first on the heading line, so a narrow
## line never drops it, for every subject on the hex.
func _deadly_climate(tile: Dictionary, facts: Dictionary) -> Dictionary:
	if String(facts.get("kind", "")) == V.KIND_UNEXPLORED:
		return {}
	var chip := _climate_chip(tile)
	if chip.is_empty() or String(chip["tooltip"]) == "":
		return {}
	var words := String(chip["text"]).trim_prefix(HudSelectionVocab.CHIP_CLIMATE_LETHAL_PREFIX)
	var said := _quiet(_climate_words(words), LookStyle.Tone.DANGER, String(chip["tooltip"]))
	# Where the line is tight, the band alone is said and the reading goes to the hover.
	said["short"] = String(said["text"]).get_slice(V.CLIMATE_JOIN, 0)
	return said


func _climate_chip(tile: Dictionary) -> Dictionary:
	for chip: Dictionary in _card.chip_descriptors(tile):
		if String(chip["key"]) == "climate":
			return chip
	return {}


## The names on the hex in the order clicking it again steps through: bands, armies, battles, herds, land.
func _names(facts: Dictionary) -> Array:
	var tile := _selection.tile_info()
	var out: Array = []
	var subject := _selection.subject()
	var force: Array = _selection.army().get(SelectionCardController.FORCE_MEMBERS_KEY, []) \
		if subject == HudSelectionState.SUBJECT_ARMY else []
	for unit: Dictionary in _selection.roster_units():
		var id := int(unit.get("entity", -1))
		var lit := subject == HudSelectionState.SUBJECT_UNIT and int(_selection.unit().get("entity", -1)) == id
		# A lit party is headed by what it is; in the row of names it keeps its short form.
		out.append(_name_entry(String(facts.get("heading", "")) if lit and String(facts.get("kind", "")) == V.KIND_PARTY
			else HudFormat.band_name(unit), "unit", id, lit))
	for row: Dictionary in _card.armies_here():
		var lit := subject == HudSelectionState.SUBJECT_ARMY \
			and ArmyTree.occupant_key(_selection.army()) == ArmyTree.occupant_key(row)
		if not lit or String(row.get("side", "")) == HudArmyVocab.SIDE_OWN:
			out.append(_name_entry(String(row["name"]), "army", row, lit))
			continue
		# The lit army is named by its own heading. A force, or the force one opened unit belongs to, stays
		# in reach: the force by its title, each of its units by name.
		var members := force if ArmyTree.is_force(force) else _card.force_members_of(_selection.army())
		if not ArmyTree.is_force(members):
			out.append(_name_entry(String(facts.get("heading", "")), "army", row, true))
			continue
		var open_unit := 0
		if ArmyTree.is_force(force):
			out.push_front(_name_entry(String(facts.get("heading", "")), "army", row, true))
		else:
			open_unit = int(_selection.army().get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))
			out.append(_name_entry(String(facts.get("heading", "")), "army", row, true))
			out.append(_name_entry(ArmyTree.force_title(members), "army", row, false))
		for member: Dictionary in members:
			var number := int(member.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))
			if number != open_unit:
				out.append(_name_entry(String(member.get(HudArmyVocab.SIGHTED_NAME_KEY, "")), "force_unit",
					number, false))
	for row: Dictionary in _card.battles_here():
		out.append(_name_entry(String(row["title"]), "battle", row,
			subject == HudSelectionState.SUBJECT_BATTLE and int(_selection.battle().get("id", 0)) == int(row["id"])))
	for herd: Dictionary in _selection.roster_herds():
		var herd_id := String(herd.get("id", ""))
		out.append(_name_entry(String(herd.get("species", herd.get("label", ""))), "herd", herd_id,
			subject == HudSelectionState.SUBJECT_HERD and String(_selection.herd().get("id", "")) == herd_id))
	if not out.is_empty() and String(facts["kind"]) != V.KIND_UNEXPLORED:
		out.append(_name_entry(_land_heading(tile), "land", null,
			subject == HudSelectionState.SUBJECT_LAND))
	return out


func _name_entry(text: String, kind: String, payload: Variant, lit: bool) -> Dictionary:
	return {"text": text, "kind": kind, "lit": lit,
		"action": {V.ACTION: V.ACT_SELECT, "kind": kind, "payload": payload}, "tooltip": text}


func _quiet(text: String, tone: LookStyle.Tone = LookStyle.Tone.QUIET, tooltip: String = "",
		action: Dictionary = {}) -> Dictionary:
	return {"text": text, "tone": tone, "tooltip": tooltip, "action": action}


## Another people's name, a link only where the hex's sources say there is something to open.
func _people_word(people: int, hex: Vector2i) -> Dictionary:
	var action := {}
	for entry: Dictionary in _card.peoples_on(hex):
		if int(entry["people"]) == people and bool(entry["link"]):
			action = {V.ACTION: V.ACT_PEOPLE, "people": people, "hex": hex}
	return _people_name(people, action)


## A people's name in its own colour, the one its border on the map wears.
func _people_name(people: int, action: Dictionary) -> Dictionary:
	var word := _quiet(FactionMark.faction_name(people), LookStyle.Tone.QUIET,
		"" if action.is_empty() else HudWarnVocab.NAME_TIP, action)
	word["color"] = WarnOffPlaces.people_color(people)
	return word


func _people_quiet(out: Array) -> void:
	var tile := _selection.tile_info()
	var hex := Vector2i(int(tile.get("x", -1)), int(tile.get("y", -1)))
	for entry: Dictionary in _card.peoples_on(hex):
		var people := int(entry["people"])
		var action := {V.ACTION: V.ACT_PEOPLE, "people": people, "hex": hex} if bool(entry["link"]) else {}
		out.append(_people_name(people, action))


func _verb(word: String, action: Dictionary, enabled: bool = true, reason: String = "",
		active: bool = false) -> Dictionary:
	return {"word": word, "enabled": enabled, "reason": reason, "action": action, "active": active}


## A live verb's own words, on its hover.
func _said(verb: Dictionary, tooltip: String) -> Dictionary:
	verb["tooltip"] = tooltip
	return verb


# ---- land ---------------------------------------------------------------------

## The terrain's name, or a landmark's own where one stands on the hex.
func _land_heading(tile: Dictionary) -> String:
	var site := String(tile.get("site_name", "")).strip_edges()
	if site != "" and String(tile.get("site_category", "")) == V.LANDMARK:
		return site
	return LandPanelModel.sentence_case(String(tile.get("terrain_label", "")))


## The land's quiet words from the card's chips, lower case but for a place's own name.
func _ground_words(tile: Dictionary) -> Array:
	var chips := {}
	for chip: Dictionary in _card.chip_descriptors(tile):
		chips[String(chip["key"])] = String(chip["text"])
	var out: Array = []
	var heading := _land_heading(tile)
	var terrain := LandPanelModel.sentence_case(String(tile.get("terrain_label", "")))
	if heading != terrain:
		out.append(_quiet(terrain.to_lower()))
	if chips.has("site") and String(chips["site"]) != heading:
		out.append(_quiet(String(chips["site"])))
	for tag: String in String(chips.get("tags", "")).to_lower().split(V.CLIMATE_JOIN, false):
		out.append(_quiet(tag))
	var water := (int(tile.get("tags_mask", 0)) & MapView.PASTURE_WATER_TAG) != 0
	if chips.has("habitability") and not water:
		var rating := String(chips["habitability"]).to_lower()
		out.append(_quiet(String(V.HABITABILITY_WORDS.get(rating, rating))))
	return out



func _land_facts(tile: Dictionary) -> Dictionary:
	var visibility := String(tile.get("visibility_state", ""))
	if visibility == HudConst.VISIBILITY_UNEXPLORED:
		return {"kind": V.KIND_UNEXPLORED, "heading": V.UNEXPLORED}
	var remembered := visibility == HudConst.VISIBILITY_DISCOVERED
	var quiet: Array = []
	if remembered:
		quiet.append(_quiet(V.REMEMBERED))
	quiet.append_array(_ground_words(tile))
	if int(tile.get("river_edges", 0)) != 0:
		quiet.append(_quiet(V.BY_A_RIVER))
	_people_quiet(quiet)
	# Last, so it is the first to give way. A climate that kills already leads the line.
	var mild := _climate_chip(tile)
	if not mild.is_empty() and String(mild["tooltip"]) == "":
		quiet.append(_quiet(_climate_words(String(mild["text"]))))
	var columns: Array = []
	var farmed := false
	var quarried := false
	var forage := _forage_column(tile, remembered)
	if not forage.is_empty():
		columns.append(forage)
		farmed = not remembered and _card.forage_site_crew(tile) > 0
	for working_variant in Array(tile.get("deposits", [])):
		if working_variant is Dictionary:
			var working := _drawer.live_working(working_variant)
			columns.append(_deposit_column(working, remembered))
			quarried = quarried or _drawer.deposit_crew(working) > 0
	columns.append_array(_store_columns(tile))
	# A granary is the hex's picture where nothing else is worked on it.
	var painting := HudPaintingVocab.for_store() if not farmed and not quarried and _has_granary(tile) \
		else LandPanelModel.land_painting(int(tile.get("terrain_id", -1)), farmed, quarried)
	var sacred := _sacred_column(tile)
	if not sacred.is_empty():
		columns.append(sacred)
	columns.append_array(_road_columns(tile))
	var graze := _graze_column(tile, remembered)
	if not graze.is_empty():
		columns.append(graze)
	return {"kind": V.KIND_REMEMBERED if remembered else V.KIND_LAND,
		"heading": _land_heading(tile), "quiet": quiet, "columns": columns,
		"painting": painting}


## The climate chip's words as two quiet words, `polar, -3.3 °C`.
func _climate_words(text: String) -> String:
	return V.CLIMATE_JOIN.join(text.to_lower().replace("°c", "°C").split(V.CLIMATE_SEPARATOR))


func _bands() -> Array:
	var bands := _band_labor.player_bands()
	return bands if not bands.is_empty() else [_band_labor.player_band()]


## The player's bands that hold a row on this source.
func _bands_on(kind: String, x: int, y: int, herd_id: String, material: String = "") -> Array:
	var out: Array = []
	var key := _band_labor.pending_key(kind, x, y, herd_id, material)
	for band: Variant in _bands():
		if band is Dictionary and not (band as Dictionary).is_empty() \
				and _band_labor.effective_worker_map(band).has(key):
			out.append(band)
	return out


func _assignment(band: Dictionary, kind: String, x: int, y: int, herd_id: String,
		material: String) -> Dictionary:
	match kind:
		SourceForecast.LABOR_KIND_FORAGE:
			return _band_labor.forage_assignment_of(band, x, y)
		SourceForecast.LABOR_KIND_HUNT:
			return _band_labor.hunt_assignment_of(band, herd_id)
	return _band_labor.extract_assignment_of(band, x, y, material)


## What the bands on a job say about it: the first kit shortfall, the chief who runs it, and the stepper
## (only for a job exactly one band works and the player crews).
func _job_rows(kind: String, x: int, y: int, herd_id: String, material: String,
		never_renews: bool) -> Dictionary:
	var out := {"kit_short": "", "chief": "", "stepper": {}, "wasted": false, "overdraws": false}
	var bands := _bands_on(kind, x, y, herd_id, material)
	var by_need := false
	var chief_owned := false
	for band: Dictionary in bands:
		by_need = by_need or bool(band_need_row(band, kind, herd_id))
		var assignment := _assignment(band, kind, x, y, herd_id, material)
		var short := HudOrdersVocab.row_kit_short(
			assignment.get(SourceForecast.ASSIGNMENT_KIT_TOE_KEY, []) as Array, _item_names)
		if out["kit_short"] == "" and not short.is_empty():
			out["kit_short"] = HudOrdersVocab.kit_items_text(short)
		out["wasted"] = out["wasted"] or _dcc.reads.row_overstaffed(assignment, kind)
		out["overdraws"] = out["overdraws"] or bool(assignment.get("overdraws", false))
		if bool(assignment.get(HudOrdersVocab.ROW_CHIEF_OWNED_KEY, false)):
			chief_owned = true
			# Said of hands that are there to be sent.
			if out["chief"] == "" and int(assignment.get("workers", 0)) > 0:
				out["chief"] = V.SENDS_THEM % _chief_sends(band)
	# A need row holds no standing workers, so there is no count to set.
	if bands.size() != 1 or chief_owned or by_need:
		return out
	var band: Dictionary = bands[0]
	var key := _band_labor.pending_key(kind, x, y, herd_id, material)
	var row: Dictionary = _band_labor.effective_worker_map(band).get(key, {})
	var value := int(row.get("max_workers", 0))
	var upper := int(band.get("working_age", 0))
	var floor_workers := HudDepositVocab.DIG_CREW_MIN if never_renews else 0
	out["stepper"] = {"value": value, "can_lower": value > floor_workers, "can_raise": value < upper,
		"action": {V.ACTION: V.ACT_STEP, "kind": kind, "x": x, "y": y, "herd_id": herd_id,
			"material": material, "band": int(band.get("entity", -1)), "value": value, "upper": upper,
			"floor": floor_workers}}
	return out


## Whether this band hunts the herd by need (`move_with_herd`).
func band_need_row(band: Dictionary, kind: String, herd_id: String) -> bool:
	return kind == SourceForecast.LABOR_KIND_HUNT and _band_labor.move_with_herd_for_hunt(band, herd_id)


## The hunt by need on a herd: `{need, out}`, out the hands going next turn.
func _need_hunt(herd_id: String) -> Dictionary:
	var out := {"need": false, "out": 0}
	for band: Variant in _bands():
		if band is Dictionary and band_need_row(band, SourceForecast.LABOR_KIND_HUNT, herd_id):
			out["need"] = true
			out["out"] += int(_band_labor.hunt_assignment_of(band, herd_id).get("muster_crew", 0))
	return out


func _chief_sends(band: Dictionary) -> String:
	var verb := V.SENDS
	if HudOrdersVocab.is_council(band):
		verb = verb.trim_suffix("s")
	return "%s %s" % [HudOrdersVocab.who_lower(band), verb]


## The food a turn the bands' rows bring from a source, `0.0` when none.
func _food_rate(kind: String, x: int, y: int, herd_id: String) -> float:
	var total := 0.0
	for band: Dictionary in _bands_on(kind, x, y, herd_id):
		total += float((_bandpanel.source_strip_row(band, kind, x, y, herd_id, "").get("row", {})
			as Dictionary).get("rate", 0.0))
	return total


## A worked source in the hex view's words: what it brings a turn, and what stands there.
func _source(kind: String, x: int, y: int, herd_id: String, material: String, stock: String) -> Dictionary:
	var food := _food_rate(kind, x, y, herd_id) if material == "" else 0.0
	var brings := V.RATE_FOOD % SourceForecast.format_signed(food) if food >= SourceForecast.FOOD_FLOW_MIN \
		else _brings(kind, x, y, herd_id, material)
	return {"brings": brings, "stock": stock, "rounded": _brings(kind, x, y, herd_id, material)}


## What the bands' rows bring from a source in a turn: the food, else the goods, `""` when neither.
func _brings(kind: String, x: int, y: int, herd_id: String, material: String = "") -> String:
	var food := _food_rate(kind, x, y, herd_id) if material == "" else 0.0
	if food >= SourceForecast.FOOD_FLOW_MIN:
		return V.RATE_FOOD % LandPanelModel.rate(food)
	var goods: Dictionary = {}
	for band: Dictionary in _bands_on(kind, x, y, herd_id, material):
		var assignment := _assignment(band, kind, x, y, herd_id, material).duplicate()
		if not assignment.has("has_yield"):
			assignment["has_yield"] = assignment.has("actual_yield")
		var readout := SourceForecast.source_yield_readout(assignment, kind,
			HudDepositVocab.published_useful_cutters(assignment))
		for row: Dictionary in readout.get("material_rows", []):
			var id := String(row.get(SourceForecast.MATERIAL_PAYOFF_ID_KEY, ""))
			goods[id] = float(goods.get(id, 0.0)) + float(row.get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, 0.0))
	var out := PackedStringArray()
	for id: String in goods:
		if float(goods[id]) >= SourceForecast.MATERIAL_FLOW_MIN:
			out.append(V.RATE_GOOD % [LandPanelModel.rate(goods[id]),
				HudLoadoutVocab.material_label(id).to_lower()])
	return V.SIDE_JOIN.join(out)


func _whole(value: float) -> String:
	return HudArmyVocab.grouped(roundi(value))


## The warning word of a worked source: a rung going back, else a take past the regrowth, else hands past
## what the take needs. A plant rung with something to lose says that in the danger's place instead; a herd
## sheds animals and is not lost, so it says `drifting` however long it has.
func _warn_word(src: Dictionary, prefix: String, rows: Dictionary,
		kind: String = SourceForecast.SOURCE_KIND_FORAGE) -> String:
	var under := SourceForecast.is_under_kept(src, prefix) or DetailFormat.rung_material_is_short(src, prefix)
	if under and (kind == SourceForecast.SOURCE_KIND_HERD or _lost_turns(src, prefix) < 0):
		return DetailFormat.rung_under_kept_word(kind)
	if bool(rows["overdraws"]):
		return HudSelectionVocab.WARN_WORD_TAKING_TOO_MUCH
	return HudSelectionVocab.WARN_WORD_TOO_MANY if bool(rows["wasted"]) else ""


func _lost_turns(src: Dictionary, prefix: String) -> int:
	if not SourceForecast.is_under_kept(src, prefix):
		return -1
	var state := SourceForecast.upkeep_state(src, prefix)
	return int(state["grace"]) if bool(state["at_risk"]) else -1


func _building_words(src: Dictionary, prefix: String, verb: String) -> String:
	if verb == "":
		return ""
	var turns := SourceForecast.build_turns_remaining(src, prefix)
	if turns == 1:
		return V.BUILDING_TURN
	return V.BUILDING_TURNS % turns if turns > 1 else V.BUILDING


func _forage_column(tile: Dictionary, remembered: bool) -> Dictionary:
	var capacity := DetailFormat.patch_capacity(tile)
	var x := int(tile.get("x", -1))
	var y := int(tile.get("y", -1))
	var workable := DetailFormat.tile_is_workable(tile)
	if capacity <= 0.0 or (not remembered and not workable):
		return {}
	# Ground that is only farmed shows no plant until something of ours is on it.
	if not remembered and farm_only(tile):
		return {}
	var name := LandPanelModel.sentence_case(plant_name(tile))
	var art := _plant_art(tile)
	if remembered:
		var seen := LandPanelModel.column("forage", name,
			{"name_short": _plant_short_name(tile), "figure": V.UP_TO % _whole(capacity)})
		seen["thing"] = {"id": "forage", "name": name, "short": _plant_short_name(tile), "art": _plant_art(tile),
			"figure": seen["figure"], "dim": true}
		return seen
	var crew := _card.forage_site_crew(tile)
	var open := _dcc.forage.forage_door_open(tile)
	var rows := _job_rows(SourceForecast.LABOR_KIND_FORAGE, x, y, "", "", false)
	var unstaffed := _band_labor.unstaffed_build_forage(x, y,
		SourceForecast.build_crew_staffed(tile, FP))
	var raising := SourceForecast.build_verb(tile, FP, SourceForecast.SOURCE_KIND_FORAGE, unstaffed)
	var building := _building_words(tile, FP, raising)
	# What is being raised here is named and pictured as itself from the start.
	if building != "" and RungQuotes.held(tile, FP).is_empty():
		name = JobModel.rung_name(raising, tile, FP)
		art = HudObjectVocab.rung_of_verb(raising)
	var builders := _card.forage_builders(tile)
	var note := String(rows["chief"])
	# Builders the figure's own words do not already speak for.
	if building == "" and builders > 0 and builders >= crew:
		building = V.BUILDING
	elif note == "" and building == "" and builders > 0:
		note = V.BUILDERS % builders
	var facts := _dcc.forage.forage_standing_facts(tile) if open else {}
	var standing := "%s %s" % [_whole(float(tile.get("patch_biomass", 0.0))), V.OF % _whole(capacity)]
	var tip_lines: Array[String] = [standing, String(facts.get("hover", "")), _card.forage_site_words(tile)]
	var door := {}
	if open:
		door = {V.ACTION: V.ACT_DOOR, "meta": HudDisclosureVocab.door_meta(
			HudDisclosureVocab.DOOR_KIND_FORAGE, _dcc.forage.forage_subject_key(tile))}
	var rung := RungQuotes.held(tile, FP)
	var made := _with_phase(LandPanelModel.job_column({"id": "forage", "name": name,
		"thing": V.THING_PATCH if rung.is_empty() else RungQuotes.name_of(rung).to_lower(),
		"name_short": _plant_short_name(tile), "crew": crew, "stock": building,
		"amount": _whole(float(tile.get("patch_biomass", 0.0))), "amount_side": V.OF % _whole(capacity),
		"brings": _brings(SourceForecast.LABOR_KIND_FORAGE, x, y, ""),
		"warn": _warn_word(tile, FP, rows),
		"lost": _lost_turns(tile, FP), "kit_short": rows["kit_short"], "note": note,
		"source": _source(SourceForecast.LABOR_KIND_FORAGE, x, y, "", "", V.STANDING % standing),
		"name_action": door, "stepper": rows["stepper"],
		"tooltip": HudFormat.join_tooltip_lines(tip_lines)}), String(tile.get("patch_ecology_phase", "")))
	var item := {"id": "forage", "name": name, "short": _plant_short_name(tile), "art": art,
		"figure": _whole(float(tile.get("patch_biomass", 0.0))), "action": door, "tooltip": made["tooltip"],
		"hover": V.TIP_GATHER % LandPanelModel.lower_first(name)}
	_staffed(item, crew, builders, building, HudObjectVocab.PERSON_GATHER)
	_mark_alert(item, made)
	made["thing"] = item
	return made


## Who is on a thing: the picture becomes their person and the figure counts them.
func _staffed(item: Dictionary, crew: int, builders: int, building: String, person: String) -> void:
	if crew <= 0 and builders <= 0:
		return
	var builds := building != "" and builders >= crew
	item["art"] = HudObjectVocab.PERSON_BUILD if builds else person
	item["figure"] = HudArmyVocab.grouped(crew if crew > 0 else builders)
	item["side"] = V.BUILDING_WORD if builds else V.AT_WORK
	item["hover"] = V.TIP_CHANGE


func _plant_art(tile: Dictionary) -> String:
	var plants := SourceForecast.flora_basket_entries(tile.get("patch_composition", []))
	var species := String(tile.get("patch_committed_species", ""))
	if species == "" and not plants.is_empty():
		species = String(plants[0]["species"])
	return HudObjectVocab.plant(species)


## A stock's phase under its number, quiet; in the hover where that line is taken.
func _with_phase(column: Dictionary, phase: String) -> Dictionary:
	var word := phase.strip_edges().to_lower()
	if word == "":
		return column
	var said := _phase_word(word)
	if String(column["note"]) == "" and (column["stepper"] as Dictionary).is_empty():
		column["note"] = said
		column["note_tone"] = LookStyle.Tone.QUIET
	else:
		column["tooltip"] = HudFormat.join_tooltip_lines([String(column["tooltip"]), said] as Array[String])
	return column


func _phase_word(phase: String) -> String:
	return DetailFormat.ecology_phase_label(phase).trim_prefix("%s " % HudSelectionVocab.RUNG_HAZARD_GLYPH)


## The first of the plants alone, for a column too narrow for `plant_name`.
func _plant_short_name(tile: Dictionary) -> String:
	if String(tile.get("patch_committed_display_name", "")).strip_edges() != "" \
			or not RungQuotes.held(tile, FP).is_empty():
		return ""
	var plants := SourceForecast.flora_basket_entries(tile.get("patch_composition", []))
	return LandPanelModel.sentence_case(String(plants[0]["display_name"])) if plants.size() > 1 else ""


## The crop or rung standing on the patch, else what mostly grows there.
## A patch's one name, which its job and an order's places say too.
static func plant_name(tile: Dictionary) -> String:
	var crop := String(tile.get("patch_committed_display_name", "")).strip_edges()
	var held := RungQuotes.held(tile, FP)
	var rung := RungQuotes.name_of(held) if not held.is_empty() else ""
	if crop != "":
		return crop if rung == "" else "%s %s" % [crop, rung.to_lower()]
	if rung != "":
		return rung
	var plants := SourceForecast.flora_basket_entries(tile.get("patch_composition", []))
	if plants.size() > 1:
		return V.PLANTS_JOIN % [String(plants[0]["display_name"]), String(plants[1]["display_name"]).to_lower()]
	return String(plants[0]["display_name"]) if plants.size() == 1 else V.NAME_PLANTS


func _deposit_ladder() -> Array[Dictionary]:
	var none: Array[Dictionary] = []
	return HudDepositVocab.deposit_ladder(_topbar.deposit_rungs()) if _topbar != null else none


func _deposit_column(working: Dictionary, remembered: bool) -> Dictionary:
	var ladder := _deposit_ladder()
	var tile := HudDepositVocab.tile_of(working)
	var material := HudDepositVocab.material_of(working)
	var name := HudDepositVocab.ground_name(ladder, HudDepositVocab.rung_of(working))
	var id := "deposit:%s" % material
	var capacity := HudDepositVocab.capacity_of(working)
	var called := LandPanelModel.sentence_case(HudLoadoutVocab.material_label(material))
	if remembered:
		var seen := LandPanelModel.column(id, name, {"figure": V.UP_TO % _whole(capacity)})
		seen["thing"] = {"id": id, "name": called, "art": HudObjectVocab.deposit(material),
			"figure": seen["figure"], "dim": true}
		return seen
	var crew := _drawer.deposit_crew(working)
	var open := _dcc.deposit.deposit_door_open(working)
	var rows := _job_rows(HudConst.LABOR_KIND_EXTRACT, tile.x, tile.y, "", material,
		not HudDepositVocab.renews(working))
	var stock := HudDepositVocab.stock_of(working)
	var amount_side: String = V.HERE if stock >= capacity else V.OF % _whole(capacity)
	var lost := -1
	if HudDepositVocab.is_at_risk(working):
		lost = HudDepositVocab.neglect_grace_remaining_of(working)
	# The deposit predicate's: the dig must be able to reach below the peak.
	rows["overdraws"] = bool(rows["overdraws"]) and HudDepositVocab.overdraws(working)
	var note := String(rows["chief"])
	if note == "":
		note = HudDepositVocab.deposit_payoff_clause(
			HudDepositVocab.ladder_entry_of(ladder, HudDepositVocab.rung_of(working)),
			HudDepositVocab.branch_floor_entry(ladder, HudDepositVocab.branch_of(working)))
	var facts := _dcc.deposit.deposit_standing_facts(working) if open else {}
	var tip_lines: Array[String] = [HudDepositVocab.deposit_stock_clause(working),
		"" if HudDepositVocab.is_unopened(working) else HudDepositVocab.deposit_card_tooltip(working),
		String(facts.get("hover", ""))]
	var door := {}
	if open:
		door = {V.ACTION: V.ACT_DOOR, "meta": HudDisclosureVocab.door_meta(
			HudDisclosureVocab.DOOR_KIND_DEPOSIT, _dcc.deposit.deposit_subject_key(working))}
	var made := LandPanelModel.job_column({"id": id, "name": name, "crew": crew, "amount": _whole(stock),
		"thing": LandPanelModel.lower_first(name),
		"amount_side": amount_side,
		"brings": _brings(HudConst.LABOR_KIND_EXTRACT, tile.x, tile.y, "", material), "lost": lost,
		"warn": _warn_word(working, P, rows),
		"source": _source(HudConst.LABOR_KIND_EXTRACT, tile.x, tile.y, "", material,
			V.STOCK_LEFT % [_whole(stock), _whole(capacity)]),
		"kit_short": rows["kit_short"], "note": note, "name_action": door, "stepper": rows["stepper"],
		"tooltip": HudFormat.join_tooltip_lines(tip_lines)})
	var wood := material == V.MATERIAL_WOOD
	var art := HudObjectVocab.deposit(material)
	var raised := _raising(RungLadder.deposit_track(working, ladder, _knowledge(), _labels(),
		HudTileVocab.CREW_DEFAULT, SourceForecast.build_crew_staffed(working, P) > 0, _dcc.reads.assign_band()))
	if not raised.is_empty():
		called = LandPanelModel.sentence_case(String(raised.get(RungLadder.ROW_NAME_KEY, "")))
		art = HudObjectVocab.rung_of_verb(String(raised.get(RungLadder.ROW_IMPROVEMENT_KEY, "")))
	var item := {"id": id, "name": called, "art": art, "figure": _whole(stock),
		"action": door, "tooltip": made["tooltip"],
		"hover": (V.TIP_CUT if wood else V.TIP_DIG) % called.to_lower()}
	_staffed(item, crew, 0, "", HudObjectVocab.PERSON_WOOD if wood else HudObjectVocab.PERSON_STONE)
	_mark_alert(item, made)
	made["thing"] = item
	return made


func _knowledge() -> Dictionary:
	return _topbar.faction_tracks(HudConst.PLAYER_FACTION_ID) if _topbar != null else {}


func _labels() -> Dictionary:
	return _topbar.knowledge_labels() if _topbar != null else {}


func _has_granary(tile: Dictionary) -> bool:
	return HudStorageVocab.is_granary(_band_labor.tile_improvement_at(int(tile.get("x", -1)),
		int(tile.get("y", -1)), V.BRANCH_FOOD_STORES))


func _store_columns(tile: Dictionary) -> Array:
	var sorted := _sort_buildings(tile)
	var out: Array = sorted["columns"]
	if not (sorted["links"] as Array).is_empty():
		out.append(LandPanelModel.column(V.BUILD_ID, V.BUILD, {"links": sorted["links"], "rank": V.RANK_BUILD}))
	return out


## The ground's name, as the hex's heading says it.
func land_heading(tile: Dictionary) -> String:
	return _land_heading(tile)


## What the hex has of ours that stands, is being built or is falling in, and what can be built on it:
## `{standing: [{id, subject, name, art, crew, warn, danger, amount}], choices: [{id, subject, name, art,
## refused}]}`, the choices this hex refuses last.
func hex_buildings(tile: Dictionary) -> Dictionary:
	var sorted := _sort_buildings(tile)
	return {"standing": sorted["standing"], "choices": sorted["choices"]}


func _sort_buildings(tile: Dictionary) -> Dictionary:
	var columns: Array = []
	var links: Array = []
	var standing: Array = []
	var choices: Array = []
	var refused: Array = []
	var x := int(tile.get("x", -1))
	var y := int(tile.get("y", -1))
	for model: Dictionary in _dcc.tile.tile_branch_models(tile):
		var branch := String(model["branch"])
		var sacred := String(model["row_key"]) == DetailFormat.SACRED_GROUND_ROW
		var crew := int(model["crew"])
		var store := _drawer.own_store_at(tile, branch)
		var improvement := _band_labor.tile_improvement_at(x, y, branch)
		var door := {}
		if bool(model["door"]):
			door = {V.ACTION: V.ACT_DOOR, "meta": HudDisclosureVocab.door_meta(
				HudDisclosureVocab.DOOR_KIND_TILE, branch)}
		# Nothing built and nobody on it: something to build, where the hex takes one today.
		if improvement.is_empty() and crew <= 0:
			var refusal: Dictionary = model["refusal"]
			var choice := {"id": branch, "subject": JobReadsTile.tile_job_subject(x, y, branch),
				"art": _choice_art(branch, String(model["verb"])),
				"name": String(model["build_name"]), "refused": "",
				"blocker": "", "why": ""}
			if not door.is_empty():
				links.append({"text": V.a_thing(String(model["build_name"])), "action": door,
					"branch": branch, "tooltip": String(model.get("crew_words", ""))})
				choices.append(choice)
			elif not refusal.is_empty():
				choice["refused"] = HudTileVocab.refusal_hover(refusal)
				choice["blocker"] = RungLadder.refusal_why(refusal)
				refused.append(choice)
			continue
		var name := String(model["row_key"]) if bool(model["store_row"]) and not sacred else String(model["rung_name"])
		var side := name
		var amount := ""
		var amount_side := ""
		var held_line := ""
		var warn := ""
		var lost := -1
		var tip := String(model.get("crew_words", ""))
		if not store.is_empty():
			var held: Dictionary = store["improvement"]
			warn = HudWorkVocab.store_warn_word(held)
			tip = HudWorkVocab.store_card_hover(held, String(store["owner_name"]), float(store["shelf_life"]))
			if int(held.get("store_capacity", 0.0)) > 0:
				amount = HudArmyVocab.grouped(HudWorkVocab.stored_amount(held))
				var capacity := V.OF % _whole(float(held["store_capacity"]))
				amount_side = "%s %s" % [capacity,
					V.UNIT_GOODS if HudWorkVocab.is_goods_store(held) else V.UNIT_FOOD]
				side = "%s %s" % [amount, amount_side]
				held_line = "%s %s" % [amount, capacity]
			if HudWorkVocab.falls_in(held):
				lost = HudWorkVocab.turns_until_lost(held)
		# With hands on it, what it holds stands under them.
		var column := LandPanelModel.job_column({"id": "store:%s" % branch, "name": String(model["row_key"]),
			"crew": crew, "amount": amount, "amount_side": amount_side,
			"note": side if crew > 0 and amount != "" else "",
			"stock": "" if amount != "" else LandPanelModel.lower_first(side), "lost": lost, "warn": warn,
			"keeps_amount": true, "name_action": door, "tooltip": tip,
			"thing": LandPanelModel.lower_first(name)})
		column["name_tooltip"] = HudTileVocab.refusal_hover(model["refusal"]) if door.is_empty() else ""
		var catalog: Array = _topbar.ladder_rungs() if _topbar != null else []
		var rung := HudStorageVocab.pictured_rung(improvement, catalog)
		var raising := HudStorageVocab.raising_rung(improvement, catalog) != ""
		var rungs: Array = HudObjectVocab.RUNG_IDS.get(branch, [""])
		var art := HudObjectVocab.rung(branch, rung if rungs.has(rung) else String(rungs[0]))
		if sacred and rungs.size() > 1 and rung != String(rungs[0]):
			art = _choice_art(branch, String(model["verb"]))
		var item := {"id": "store:%s" % branch, "name": name, "art": art,
			"figure": str(crew) if crew > 0 else "", "under": held_line, "action": door,
			"tooltip": column["tooltip"] if door.is_empty() else HudFormat.join_tooltip_lines(
				[V.AT_WORK_COUNT % crew if crew > 0 else "", tip] as Array[String]),
			"hover": V.TIP_CHANGE if crew > 0 else V.TIP_LOOK_AFTER % name.to_lower(), "dim": raising}
		_mark_alert(item, column)
		column["thing"] = item
		if not door.is_empty() and _dcc.tile.has_store_page(x, y, branch):
			standing.append({"id": branch, "subject": JobReadsTile.tile_job_subject(x, y, branch), "name": name, "art": art, "crew": crew,
				"warn": String(item.get("warn", "")), "danger": bool(item.get("danger", false)),
				"amount": held_line, "dim": raising,
				"unbuilt": HudStorageVocab.is_unbuilt(improvement, catalog)})
		# A monument stands in the row as the ground itself.
		if not sacred:
			columns.append(column)
	return {"columns": columns, "links": links, "standing": standing, "choices": choices + refused}


static func _choice_art(branch: String, verb: String) -> String:
	var art := HudObjectVocab.rung_of_verb(verb)
	if art != "":
		return art
	var rungs: Array = HudObjectVocab.RUNG_IDS.get(branch, [""])
	return HudObjectVocab.rung(branch, String(rungs[0]))


func _sacred_column(tile: Dictionary) -> Dictionary:
	if float(tile.get("belief_weight", 0.0)) <= 0.0:
		return {}
	var bands := _band_labor.current_player_bands()
	var door := {}
	var crew := 0
	for model: Dictionary in _dcc.tile.tile_branch_models(tile):
		if String(model["row_key"]) == DetailFormat.SACRED_GROUND_ROW:
			crew = int(model["crew"])
			if bool(model["door"]):
				door = {V.ACTION: V.ACT_DOOR, "meta": HudDisclosureVocab.door_meta(
					HudDisclosureVocab.DOOR_KIND_TILE, String(model["branch"]))}
	var tip_lines: Array[String] = [DetailFormat.sacred_ground_hover(tile, bands),
		DetailFormat.sacred_sources_sentence(tile)]
	var made := LandPanelModel.column("sacred", V.NAME_SACRED, {
		"side": DetailFormat.sacred_ground_word(float(tile.get("belief_weight", 0.0))),
		"name_action": door, "tooltip": HudFormat.join_tooltip_lines(tip_lines),
		"rank": LandPanelModel.work_rank(false, crew, not door.is_empty())})
	made["thing"] = {"id": "sacred", "name": V.NAME_SACRED, "art": HudObjectVocab.SACRED, "action": door,
		"tooltip": made["tooltip"], "hover": V.TIP_CHANGE if crew > 0 else V.TIP_LOOK % V.NAME_SACRED.to_lower()}
	return made


func _road_columns(tile: Dictionary) -> Array:
	var out: Array = []
	var index := 0
	for road_variant in Array(tile.get("roads", [])):
		if not (road_variant is Dictionary):
			continue
		var road: Dictionary = road_variant
		var side := ""
		var tone := LookStyle.Tone.INK
		if HudRouteVocab.is_keeping_short(road):
			side = HudRouteVocab.ROAD_UNDER_KEPT_WORD
			tone = LookStyle.Tone.DANGER
		var keeper := ""
		if HudRouteVocab.has_keeper(road):
			keeper = _band_labor.band_label_for_id(HudRouteVocab.keeper_band_id_of(road))
		var note := HudRouteVocab.progress_clause(road,
			HudRouteVocab.is_queued(road, _band_labor.road_queue_tiles()))
		var kept := HudRouteVocab.upkeep_value(road, keeper)
		if kept != "":
			kept = "%s %s" % [HudJobVocabRef.KEPT_BY, kept]
		var tip_lines: Array[String] = [HudRouteVocab.bonus_tooltip(road), kept,
			HudRouteVocab.reverting_value(road)]
		var made := LandPanelModel.column("road:%d" % index,
			HudRouteVocab.rung_label(HudRouteVocab.rung_of(road)), {
				"side": side if side != "" else V.NAME_ROAD.to_lower(), "side_tone": tone, "note": note,
				"name_action": {V.ACTION: V.ACT_ROAD, "index": index},
				"tooltip": HudFormat.join_tooltip_lines(tip_lines),
				"rank": V.RANK_DANGER if tone == LookStyle.Tone.DANGER else V.RANK_BUILDABLE})
		var called := HudRouteVocab.rung_label(HudRouteVocab.rung_of(road))
		made["thing"] = {"id": "road:%d" % index, "name": called,
			"art": HudObjectVocab.rung("route", HudRouteVocab.rung_of(road)),
			"action": {V.ACTION: V.ACT_ROAD, "index": index}, "tooltip": made["tooltip"],
			"hover": V.TIP_LOOK % LandPanelModel.lower_first(called), "warn": side, "danger": tone == LookStyle.Tone.DANGER}
		out.append(made)
		index += 1
	return out


func _graze_column(tile: Dictionary, remembered: bool) -> Dictionary:
	var capacity := float(tile.get("graze_capacity", 0.0))
	if capacity <= 0.0:
		return {}
	var shown := _whole(capacity)
	if remembered:
		return LandPanelModel.column("graze", V.NAME_GRAZING, {"figure": V.UP_TO % shown})
	var standing := _whole(float(tile.get("graze_biomass", 0.0)))
	return _with_phase(LandPanelModel.column("graze", V.NAME_GRAZING, {
		"figure": standing, "side": V.OF % shown,
		# Nobody works it: the hex view says its stock alone.
		"source": {"crew": 0, "brings": "", "rounded": "", "danger": "", "warn": "",
			"stock": "%s %s" % [standing, V.OF % shown]}}),
		String(tile.get("graze_ecology_phase", "")))


# ---- bands, wards and parties -------------------------------------------------

func _unit_facts(unit: Dictionary) -> Dictionary:
	if bool(unit.get("is_expedition", false)) and HudConst.is_player_unit(unit):
		return _party_facts(unit)
	var quiet: Array = []
	var painting := HudPaintingVocab.for_band(String(HudFormat.settlement_stage_view(unit)["id"]))
	var people := int(unit.get("size", 0))
	var columns: Array = [_plain("people", V.PEOPLE, str(people))]
	if not HudConst.is_player_unit(unit):
		var faction := int(unit.get("faction", HudConst.NO_FACTION_ID))
		var tile := _selection.tile_info()
		if _band_labor.warn_off().is_hostile(faction):
			quiet.append(_quiet(V.AT_WAR, LookStyle.Tone.DANGER))
		quiet.append(_people_word(faction, Vector2i(int(tile.get("x", -1)), int(tile.get("y", -1)))))
		quiet.append(_quiet(String(HudFormat.settlement_stage_view(unit)["label"]).to_lower()))
		return {"kind": V.KIND_FOREIGN, "heading": HudFormat.band_name(unit), "quiet": quiet,
			"columns": columns, "painting": painting}
	var leader := HudFormat.band_leader_phrase(unit)
	if leader != "":
		quiet.append(_quiet(leader))
	var working := int(unit.get("working_age", 0))
	var idle := _band_labor.people_idle(unit)
	columns.append(LandPanelModel.column("free", V.HANDS_FREE, {"figure": str(idle), "side": V.FREE_OF % working,
		"bar": LandPanelModel.bar(idle, working)}))
	var stats := BandGroupsModel.stats(unit)
	var food: Dictionary = stats["food"]
	columns.append(LandPanelModel.column("food", V.FOOD, {"figure": food["words"],
		"figure_tone": LookStyle.Tone.DANGER if food["critical"] else LookStyle.Tone.INK,
		"rank": V.RANK_DANGER if food["critical"] else V.RANK_PLAIN}))
	var morale: Dictionary = stats["morale"]
	var morale_low: bool = morale["critical"]
	var morale_tone := LookStyle.Tone.DANGER if morale_low else LookStyle.Tone.INK
	columns.append(LandPanelModel.column("morale", V.MORALE, {
		"figure": morale["words"], "figure_tone": morale_tone, "side": morale["trend"],
		"bar": LandPanelModel.bar(morale["value"], 1.0, LookStyle.BAR_NO_MARK, morale_tone),
		"rank": V.RANK_DANGER if morale_low else V.RANK_PLAIN}))
	var output := float(unit.get("output_multiplier", SourceForecast.OUTPUT_FULL))
	var why_morale := output < SourceForecast.OUTPUT_FULL and float(unit.get("discontent_fraction", 0.0)) > 0.0
	columns.append(LandPanelModel.column("output", V.OUTPUT, {
		"figure": V.PERCENT % roundi(output * 100.0),
		"note": V.LOW_MORALE if why_morale else "",
		"note_tone": LookStyle.Tone.DANGER if morale_low else LookStyle.Tone.QUIET,
		# Its usual place, moved up only when morale is what the player has to act on.
		"rank": V.RANK_WARNING if why_morale and morale_low else V.RANK_PLAIN}))
	var verbs: Array = []
	var band_entity := int(unit.get("entity", -1))
	for verb: Dictionary in HudComposeVocab.BAND_VERBS:
		var mission := String(verb[HudComposeVocab.VERB_KEY_MISSION])
		var enabled := _bandpanel.verb_enabled(mission, unit)
		verbs.append(_verb(String(verb[HudComposeVocab.VERB_KEY_TOOLTIP]),
			{V.ACTION: V.ACT_VERB, "mission": mission, "band": band_entity}, enabled,
			"" if enabled else _bandpanel.verb_tooltip(mission, unit),
			_compose.has_verb() and _compose.verb_mission() == mission))
	# Food, morale and hands keep the order a player reads them in; only danger moves forward.
	return {"kind": V.KIND_BAND, "heading": HudFormat.band_name(unit), "quiet": quiet, "columns": columns,
		"verbs": verbs, "painting": painting, V.LAYOUT: V.LAYOUT_CREW, V.STATS: stats,
		V.GROUPS: _work_groups_of(band_entity)}


## The map's groups for `band_entity`; none until the map has read that band.
func _work_groups_of(band_entity: int) -> Array:
	if int(_work.get("band", -1)) != band_entity:
		return []
	return BandGroupsModel.groups(_work.get("kinds", []), String(_work.get("pinned", "")))


func _on_work_groups(data: Dictionary) -> void:
	_work = data
	request_refresh()


## A group's press opens its job panel where it has one, else holds its light on the map.
func _press_kind(kind: String) -> void:
	var band := int(_selection.unit().get("entity", -1))
	if jobs != null and not _dcc.reads.kind_facts("%s%d:%s" % [HudJobVocabRef.KIND_SUBJECT, band, kind]).is_empty():
		jobs.open_kind(band, kind)
	else:
		view.work_kind_pinned.emit(kind)


func _plain(id: String, name: String, figure: String, note: String = "") -> Dictionary:
	return LandPanelModel.column(id, name, {"figure": figure, "note": note})


func _party_facts(party: Dictionary) -> Dictionary:
	var mission := String(party.get("expedition_mission", ""))
	var phase := String(party.get("expedition_phase", "")).strip_edges().to_lower()
	var doing := HudFormat.expedition_phase_label(phase, mission) if phase != "" else ""
	var resolve: Callable = _band_labor.host_label_for_id \
		if mission == HudExpeditionVocab.EXPEDITION_MISSION_STATION else _band_labor.band_label_for_id
	var bound_id := int(party.get("expedition_destination_band", HudConst.NO_BAND_ID))
	var bound_band := _band_labor.player_band_by_band_id(bound_id)
	if bound_band.is_empty():
		bound_band = _band_labor.foreign_band(bound_id)
	var stores: Dictionary = party.get("stores", {})
	var bound := HudFormat.expedition_destination_label(party, resolve)
	var food := _whole(float(stores.get(HudConst.STORE_ITEM_PROVISIONS, 0.0)))
	var parts := PartyPanelModel.parts(party, {"destination": bound,
		"stage": String(HudFormat.settlement_stage_view(bound_band)["id"]), "food": food})
	var home := _band_labor.player_band_by_entity(int(party.get("home_band_entity", -1)))
	var quiet: Array = [_quiet(HudExpeditionVocab.PARTY_FROM_FORMAT % (
		String(party.get("name", "")) if home.is_empty() else HudFormat.band_name(home)))]
	if HudFormat.is_recon_party(party):
		quiet.append(_quiet(DetailFormat.party_mission_label(party,
			_band_labor.sighted_army_name(int(party.get(HudExpeditionVocab.PARTY_FOLLOW_KEY, 0))))))
	quiet.append(_quiet(LandPanelModel.lower_first(doing)))
	var returning := phase == HudExpeditionVocab.EXPEDITION_PHASE_RETURNING
	var verbs: Array = []
	if PartyPanelModel.takes_move(party):
		verbs.append(_verb(V.MOVE, {V.ACTION: V.ACT_PARTY_MOVE}))
	var recall := _verb(HudExpeditionVocab.EXPEDITION_RETURNING_WORD if returning
		else _bandpanel.recall_verb(party), {V.ACTION: V.ACT_RECALL}, not returning,
		HudExpeditionVocab.EXPEDITION_RETURNING_TOOLTIP if returning else "")
	if not returning:
		recall["tooltip"] = _bandpanel.recall_tooltip(party)
	verbs.append(recall)
	return {"kind": V.KIND_PARTY, "heading": PartyPanelModel.heading(party), "quiet": quiet,
		V.LAYOUT: V.LAYOUT_JOB, "parts": parts, "columns": _party_columns(party, mission, bound, food), "verbs": verbs,
		"painting": HudPaintingVocab.for_party(mission)}


## What the party's large view writes out; the small row draws `parts`.
func _party_columns(party: Dictionary, mission: String, bound: String, food: String) -> Array:
	var columns: Array = [_plain("people", V.PEOPLE, str(int(party.get("size", 0))))]
	var station := mission == HudExpeditionVocab.EXPEDITION_MISSION_STATION
	if bound != "":
		columns.append(LandPanelModel.column("bound", V.HOST if station else V.DESTINATION, {"side": bound}))
	if not station:
		var turns := float(party.get("turns_of_food", BandFoodStatus.UNLIMITED_TURNS))
		var low := BandFoodStatus.is_critical(turns)
		columns.append(LandPanelModel.column("provisions", V.PROVISIONS, {"figure": food,
			"side": DetailFormat.food_turns_text(turns),
			"side_tone": LookStyle.Tone.DANGER if low else LookStyle.Tone.INK,
			"rank": V.RANK_DANGER if low else V.RANK_PLAIN}))
	if not PartyPanelModel.carried(party).is_empty():
		columns.append(_plain("cargo", V.CARGO,
			HudCraftingVocab.BATCH_AMOUNT_FORMAT % DetailFormat.shipment_cargo_mass(party),
			PartyPanelModel.carried_words(party)))
	return columns


# ---- armies and battles -------------------------------------------------------

func _army_facts(army: Dictionary) -> Dictionary:
	if String(army.get("side", "")) == HudArmyVocab.SIDE_OWN:
		var columns: Array = [_plain("soldiers", V.SOLDIERS, str(int(army.get("warriors", 0))))]
		if int(army.get("count", 0)) > 1:
			columns.append(_plain("units", V.UNITS, str(int(army["count"]))))
		var status := String(army.get("status", "")).replace(HudArmyVocab.ARMY_TOOLTIP_STATUS_UNDERSCORE,
			HudArmyVocab.ARMY_TOOLTIP_STATUS_SPACE)
		return {"kind": V.KIND_OWN_ARMY, "heading": String(army.get("name", "")),
			"quiet": [] if status == "" else [_quiet(status)], "columns": columns,
			"painting": HudPaintingVocab.for_army(true)}
	var members: Array = army.get(SelectionCardController.FORCE_MEMBERS_KEY, [])
	var is_force := ArmyTree.is_force(members)
	var lead: Dictionary = ArmyTree.force_target(members) if is_force else army
	var unit := int(lead.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))
	var turn := _band_labor.current_turn()
	var camp: Dictionary = _drawer.force_camp(members, _camp.camp_view(army)) if is_force \
		else _camp.camp_view(army)
	var status := HudArmyVocab.enemy_status(lead, turn, String(camp.get(HudArmyVocab.ENEMY_RECON_NAME_KEY, "")))
	var tone := LookStyle.Tone.DANGER if status["tone"] == HudArmyVocab.ENEMY_TONE_DANGER \
		else LookStyle.Tone.QUIET
	var sighted: Array = members if is_force else [army]
	var scouts := String(army.get(HudArmyVocab.SIGHTED_KIND_KEY, "")) == HudArmyVocab.SIGHTED_KIND_SCOUTS
	var verbs: Array = []
	if bool(lead.get("in_sight", true)):
		verbs.append(_said(_verb(V.ATTACK, {V.ACTION: V.ACT_ATTACK, "unit": unit}),
			HudArmyVocab.SIGHTED_CARD_ATTACK_TOOLTIP))
		if not scouts:
			var recon := _drawer.recon_of(lead, unit)
			var following := bool(recon.get(HudArmyVocab.RECON_FOLLOWING_KEY, false))
			var free := bool(recon.get(HudArmyVocab.RECON_FREE_KEY, true))
			if following:
				verbs.append(_said(_verb(HudArmyVocab.ENEMY_BUTTON_RECALL,
					{V.ACTION: V.ACT_RECON_RECALL, "unit": unit}), HudArmyVocab.ENEMY_BUTTON_RECALL_TOOLTIP))
			else:
				verbs.append(_said(_verb(HudArmyVocab.ENEMY_BUTTON_RECON, {V.ACTION: V.ACT_RECON, "unit": unit}, free,
					HudArmyVocab.ENEMY_BUTTON_RECON_NONE_FREE), HudArmyVocab.ENEMY_BUTTON_RECON_TOOLTIP))
	return {"kind": V.KIND_FORCE if is_force else V.KIND_RIVAL,
		"heading": ArmyTree.force_title(members) if is_force else String(army.get(HudArmyVocab.SIGHTED_NAME_KEY, "")),
		"quiet": ([_quiet(V.AT_WAR, LookStyle.Tone.DANGER)] if _band_labor.warn_off().is_hostile(
			int(lead.get("faction", HudConst.NO_FACTION_ID))) else [])
			+ [_quiet(String(status["text"]) if tone == LookStyle.Tone.DANGER
				else LandPanelModel.lower_first(String(status["text"])), tone, String(status["detail"]))],
		"columns": _sighted_columns(sighted, camp, turn), "verbs": verbs,
		"painting": HudPaintingVocab.for_army(false)}


## One sighted unit, or a force's units added together and read off the one that leads it.
func _sighted_columns(units: Array, camp: Dictionary, turn: int) -> Array:
	var lead: Dictionary = units[0]
	var low := 0
	var high := 0
	var strength_low := 0
	var strength_high := 0
	var strength_known := true
	var certainty := 1.0
	var wounded := false
	var tired := false
	var arms := ""
	var readiness := ""
	var seen := 0
	for unit: Dictionary in units:
		low += HudArmyVocab.sighted_low(unit)
		high += HudArmyVocab.sighted_high(unit)
		var scouts := String(unit.get(HudArmyVocab.SIGHTED_KIND_KEY, "")) == HudArmyVocab.SIGHTED_KIND_SCOUTS
		if scouts or not bool(unit.get(HudArmyVocab.SIGHTED_HAS_STRENGTH_KEY, false)):
			strength_known = false
		strength_low += int(unit.get(HudArmyVocab.SIGHTED_STRENGTH_LOW_KEY, 0))
		strength_high += int(unit.get(HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY, 0))
		certainty = minf(certainty, float(unit.get(HudArmyVocab.SIGHTED_CERTAINTY_KEY, 0.0)))
		wounded = wounded or int(unit.get(HudArmyVocab.SIGHTED_WOUNDED_KEY, 0)) > 0
		tired = tired or float(unit.get(HudArmyVocab.SIGHTED_FATIGUE_KEY, 0.0)) > 0.0
		if arms == "" and bool(unit.get(HudArmyVocab.SIGHTED_HAS_WEAPONS_KEY, false)):
			arms = HudArmyVocab.arms_text(unit.get(HudArmyVocab.SIGHTED_WEAPONS_KEY, []))
		if readiness == "":
			readiness = String(unit.get(HudArmyVocab.SIGHTED_READINESS_WORD_KEY, "")).capitalize()
		seen = maxi(seen, int(unit.get(HudArmyVocab.SIGHTED_LAST_SEEN_KEY, turn)))
	var strength := LandPanelModel.column("strength", V.STRENGTH, {"side": V.UNKNOWN,
		"tooltip": HudArmyVocab.ENEMY_STRENGTH_HINT_FORMAT % HudArmyVocab.intel_weapons_tiles})
	if strength_known:
		var mine := int(camp.get(HudArmyVocab.ENEMY_RECON_STRENGTH_KEY, -1))
		strength = LandPanelModel.column("strength", V.STRENGTH, {
			"figure": HudArmyVocab.grouped_range(strength_low, strength_high),
			# A bar says how theirs stands to ours, so there is none without ours.
			"bar": {} if mine < 0
				else LandPanelModel.bar(strength_high, float(maxi(strength_high, mine)), float(mine)),
			"keep_bar_row": true,
			"tooltip": HudArmyVocab.ENEMY_COUNT_EXACT if strength_low >= strength_high
				else HudArmyVocab.ENEMY_COUNT_GUESS,
			"note": "" if mine < 0 else V.RIVAL_STRENGTH % [
				String(camp.get(HudArmyVocab.ENEMY_RECON_NAME_KEY, V.RIVAL_STRENGTH_CAMP)), HudArmyVocab.grouped(mine)]})
	var columns: Array = [strength,
		LandPanelModel.column("soldiers", V.SOLDIERS,
			{"figure": HudArmyVocab.grouped_range(low, high), "note": arms, "keep_bar_row": true})]
	var state := V.STATE
	var word := readiness
	if tired:
		word = HudArmyVocab.READINESS_CHIP_TIRED
	if word != "" or wounded:
		columns.append(LandPanelModel.column("state", state, {"side": word,
			"note": V.WOUNDED if wounded else "", "keep_bar_row": true}))
	var in_sight := bool(lead.get("in_sight", true))
	columns.append(LandPanelModel.column("sure", V.HOW_SURE, {
		"tooltip": HudArmyVocab.SIGHTED_CARD_CERTAINTY_TOOLTIP,
		"pips": {"filled": roundi(clampf(certainty, 0.0, 1.0) * LookStyle.PIP_COUNT), "count": LookStyle.PIP_COUNT},
		"note": V.SEEN_NOW if in_sight else V.SEEN % seen}))
	return columns


func _battle_facts(battle: Dictionary) -> Dictionary:
	return {"kind": V.KIND_BATTLE, "heading": String(battle.get("title", "")),
		"verbs": [_verb(V.SEE_BATTLE, {V.ACTION: V.ACT_BATTLE, "battle": battle})],
		"painting": HudPaintingVocab.for_army(true)}


# ---- herds --------------------------------------------------------------------

func _herd_facts(selected: Dictionary) -> Dictionary:
	var herd_id := String(selected.get("id", ""))
	var live := _band_labor.find_world_herd(herd_id)
	var herd: Dictionary = live if not live.is_empty() else selected
	var species := String(herd.get("species", herd.get("label", "")))
	var phase := String(herd.get("ecology_phase", "")).strip_edges().to_lower()
	var quiet: Array = []
	var predator := DetailFormat.predator_display_name(herd, P, _band_labor.world_herds())
	var starving := RungQuotes.is_enclosed(herd) and PenStatus.is_starving(PenStatus.fed_fraction(herd))
	if predator != "":
		quiet.append(_quiet(V.EATING % _plural_species(predator), LookStyle.Tone.DANGER))
	var biomass := float(herd.get("biomass", 0.0))
	# A thriving herd says so under its number, and not at all under predators or with its feed in danger.
	var thriving := phase == V.PHASE_THRIVING
	if phase != "" and not (thriving and (predator != "" or starving or biomass > 0.0)):
		# Red only for a herd being lost.
		var low := phase == V.PHASE_COLLAPSING
		quiet.append(_quiet(_phase_word(phase).to_lower(),
			LookStyle.Tone.DANGER if low else LookStyle.Tone.QUIET))
	_people_quiet(quiet)
	var columns: Array = []
	var capacity := float(herd.get("carrying_capacity", 0.0))
	var mass := float(herd.get("body_mass", 0.0))
	var head := SourceForecast.animal_count(biomass, mass)
	var cap_head := SourceForecast.animal_count(capacity, mass)
	var crew := _card.herd_site_crew(herd)
	var rows := _job_rows(SourceForecast.LABOR_KIND_HUNT, int(herd.get("x", -1)), int(herd.get("y", -1)),
		herd_id, "", false)
	var workers := _herd_workers(herd, herd_id, crew, rows)
	if not workers.is_empty():
		columns.append(workers)
	if biomass > 0.0:
		var count := head if head != SourceForecast.ANIMAL_COUNT_NONE else roundi(biomass)
		var ceiling := cap_head if head != SourceForecast.ANIMAL_COUNT_NONE else roundi(capacity)
		columns.append(LandPanelModel.column("herd", V.HERD, {"figure": HudArmyVocab.grouped(count),
			"side": V.LAND_FEEDS % HudArmyVocab.grouped(ceiling) if ceiling > 0 else "",
			"side_short": V.LAND_FEEDS_SHORT % HudArmyVocab.grouped(ceiling) if ceiling > 0 else "",
			"bar": LandPanelModel.bar(count, ceiling) if ceiling > 0 else {},
			"note": _phase_word(phase) if thriving and predator == "" and not starving else "",
			"note_tone": LookStyle.Tone.QUIET,
			"rank": V.RANK_WORKED if not workers.is_empty() else LandPanelModel.work_rank(false, 0, true)}))
	var gives := _herd_gives(herd)
	# A herd our hands are on says what it gives; one nobody works, what it could.
	var real := _food_rate(SourceForecast.LABOR_KIND_HUNT, int(herd.get("x", -1)), int(herd.get("y", -1)),
		herd_id) if not workers.is_empty() else 0.0
	var worked := real >= SourceForecast.FOOD_FLOW_MIN
	var food: float = real if worked else gives["food"]
	if food > 0.0 or not (gives["goods"] as Array).is_empty():
		columns.append(LandPanelModel.column("gives", V.GIVES if worked else V.COULD_GIVE, {
			"figure": LandPanelModel.rate(food) if food > 0.0 else "",
			"side": V.FOOD_A_TURN.trim_prefix("%s ") if food > 0.0 else "",
			"note": ", ".join(PackedStringArray(gives["goods"]))}))
	var ferocity := clampf(float(herd.get("ferocity", 0.0)), 0.0, 1.0)
	if ferocity > 0.0:
		columns.append(LandPanelModel.column("fights", V.FIGHTS_BACK, {
			"figure": V.PERCENT % roundi(ferocity * 100.0), "side": V.OF_THE_TIME,
			"bar": LandPanelModel.bar(ferocity, 1.0)}))
	var next := _herd_next(herd)
	if not next.is_empty():
		columns.append(next)
	var verbs: Array = []
	# A worked herd is opened by its workers' name, so the heading line does not say it twice.
	if _dcc.hunt.herd_compose_available(herd) and workers.is_empty():
		var word: String = V.HUNT
		if _dcc.hunt.herd_is_managed(herd):
			word = V.SEND_HERDERS if starving else V.HERDERS
		verbs.append(_verb(word,
			{V.ACTION: V.ACT_HERD, "herd": herd_id}))
	var painting := HudPaintingVocab.for_herd(String(herd.get("label", species)), RungQuotes.is_enclosed(herd))
	# A pen whose animal has no painting stands on its ground's.
	if painting.is_empty() and RungQuotes.is_enclosed(herd):
		painting = HudPaintingVocab.for_land(int(_selection.tile_info().get("terrain_id", -1)))
	return {"kind": V.KIND_HERD, "heading": species, "quiet": quiet, "columns": columns, "verbs": verbs,
		"painting": painting}


## The people on a herd or pen (`{}` when none of our bands holds a row on it): hands, what a pen needs, who
## sends them or what they bring, with the sheet on the name.
func _herd_workers(herd: Dictionary, herd_id: String, crew: int, rows: Dictionary) -> Dictionary:
	var by_need := _need_hunt(herd_id)
	# A row held at no hands is still ours to see and to staff.
	var held := not _bands_on(SourceForecast.LABOR_KIND_HUNT, int(herd.get("x", -1)), int(herd.get("y", -1)),
		herd_id).is_empty()
	if crew <= 0 and not held and not bool(by_need["need"]):
		return {}
	var needed := int(herd.get("herders_needed", 0))
	# The standing summary: too many hunters, a take past the regrowth, an upkeep good short.
	var lines: Array[String] = [_card.herd_site_words(herd),
		String(_dcc.hunt.herd_standing_facts(herd_id).get("hover", ""))]
	var note := String(rows["chief"])
	if needed > 0:
		var needs := V.NEEDS_KEEPERS % needed
		lines.append(needs)
		if note == "":
			note = needs
	var door := {}
	if _dcc.hunt.herd_compose_available(herd):
		door = {V.ACTION: V.ACT_HERD, "herd": herd_id}
	var drift := _drift_words(herd)
	if drift != "":
		lines.append(drift)
	var job := {"id": "workers",
		"name": HudComposeVocab.HERD_CREW_LABEL if _dcc.hunt.herd_is_managed(herd) else HudComposeVocab.HUNT_CREW_LABEL,
		"crew": crew, "held": held, "kit_short": rows["kit_short"], "note": note, "name_action": door,
		"warn": _warn_word(herd, P, rows, SourceForecast.SOURCE_KIND_HERD),
		"stepper": rows["stepper"], "tooltip": HudFormat.join_tooltip_lines(lines),
		"source": _source(SourceForecast.LABOR_KIND_HUNT, int(herd.get("x", -1)), int(herd.get("y", -1)),
			herd_id, "", herd_head_words(herd))}
	# Builders with nobody hunting: the figure is theirs, and says so.
	if crew > 0 and _card.herd_site_hunters(herd) <= 0:
		job["stock"] = V.CREW_BUILDING
		job["state"] = V.STATE_BUILDING
	if bool(by_need["need"]):
		# The sheet's own words for a need row: how many are out, or that it hunts when needed.
		var out := int(by_need["out"])
		job["has_crew"] = crew + out > 0
		job["crew"] = crew + out
		job["stock"] = V.NEED_OUT if out > 0 else V.NEED_WAITING
		job["state"] = V.STATE_NONE
	return LandPanelModel.job_column(job)


## When a herd short of its keeping drifts off, `""` for one that is not.
func _drift_words(herd: Dictionary) -> String:
	var drift := _lost_turns(herd, P)
	if drift < 0:
		return ""
	return V.DRIFTS_NOW if drift == 0 else V.DRIFTS_IN_ONE if drift == 1 else V.DRIFTS_IN % drift


## What a herd needs of its keepers, as lines.
func herd_care_lines(herd: Dictionary) -> Array[String]:
	var lines: Array[String] = []
	var needed := int(herd.get("herders_needed", 0))
	if needed > 0:
		lines.append(V.NEEDS_KEEPERS % needed)
	var drift := _drift_words(herd)
	if drift != "":
		lines.append(drift)
	return lines


## `Grey Wolf Pack` as `grey wolves`.
func _plural_species(species: String) -> String:
	var name := species.trim_suffix(V.PACK_SUFFIX).to_lower()
	return name.trim_suffix("f") + "ves" if name.ends_with("f") else HudLeaderVocab.plural(name)


## Food a turn at the food peak, and what else a kill gives.
func _herd_gives(herd: Dictionary) -> Dictionary:
	var food := LandPanelModel.herd_peak_food(herd, P)
	var goods: Array = []
	for row: Dictionary in SourceForecast.material_payoff_rows(
			herd.get(SourceForecast.FORECAST_MATERIAL_PER_BIOMASS_KEY, [])):
		goods.append(HudLoadoutVocab.material_label(String(row[SourceForecast.MATERIAL_PAYOFF_ID_KEY])).to_lower())
	return {"food": food, "goods": goods}


## Where a pen's feed came from, in plain words (`DetailFormat.pen_feed_value`'s rule: what the pasture did not
## give of what arrived came from stores).
func _feed_source(herd: Dictionary) -> String:
	var pasture := float(herd.get("pen_pasture_fraction", 0.0))
	if pasture >= DetailFormat.PEN_PASTURE_COVERS_ALL - PenStatus.FED_EPSILON:
		return V.FROM_PASTURE
	var pasture_percent := roundi(pasture * HudConst.PROGRESS_PERCENT_SCALE)
	if float(herd.get("fodder_draw", 0.0)) < SourceForecast.FODDER_FLOW_MIN:
		if pasture_percent > 0:
			return V.FROM_PASTURE
		# No source is known yet; only a starving pen has nothing to eat.
		return V.NOTHING_TO_EAT if PenStatus.is_starving(PenStatus.fed_fraction(herd)) else ""
	if pasture_percent <= 0:
		return V.FROM_STORES
	var fed_percent := roundi(PenStatus.fed_fraction(herd) * HudConst.PROGRESS_PERCENT_SCALE)
	return V.FROM_BOTH % [pasture_percent, maxi(0, fed_percent - pasture_percent)]


## The rung above, or a pen's feed once it stands.
func _herd_next(herd: Dictionary) -> Dictionary:
	if RungQuotes.is_enclosed(herd):
		var starving := PenStatus.is_starving(PenStatus.fed_fraction(herd))
		var feed := DetailFormat.pen_feed_value(herd)
		return LandPanelModel.column("pen", V.PEN_FEED, {
			"figure": V.PERCENT % roundi(PenStatus.fed_fraction(herd) * HudConst.PROGRESS_PERCENT_SCALE),
			"side": V.FED, "tooltip": feed, "note": _feed_source(herd),
			"side_tone": LookStyle.Tone.DANGER if starving else LookStyle.Tone.INK,
			"figure_tone": LookStyle.Tone.DANGER if starving else LookStyle.Tone.INK,
			"rank": V.RANK_DANGER if starving else (V.RANK_WARNING
				if PenStatus.fed_fraction(herd) < 1.0 - PenStatus.FED_EPSILON else V.RANK_PLAIN)})
	var quote := RungQuotes.next(herd, P)
	if quote.is_empty() or not RungQuotes.admits(herd, P, quote):
		return {}
	var name := RungQuotes.name_of(quote)
	var food := float(quote.get(RungQuotes.KEY_FOOD_YIELD, 0.0))
	var note := ""
	if RungQuotes.has_trait(quote, RungQuotes.TRAIT_ENCLOSED) and RungQuotes.held(herd, P).is_empty():
		note = V.ONCE_TAMED
	elif food > 0.0:
		# The rung kept up, unlike a job's `with these hands` figure.
		note = V.KEPT_A_TURN
	return LandPanelModel.column("next", V.COULD_BECOME, {
		"figure": name,
		"side": V.RATE_FOOD % LandPanelModel.rate(food) if food > 0.0 else "", "note": note})


# ---- presses ------------------------------------------------------------------

func on_action(action: Dictionary, source: Control) -> void:
	if String(action.get(V.ACTION, "")) == V.ACT_JOB:
		jobs.on_action(action, source)
		return
	if String(action.get(V.ACTION, "")) == V.ACT_PAGE:
		_page = maxi(_page + int(action["direction"]), 0)
		_place()
		return
	match String(action.get(V.ACTION, "")):
		V.ACT_MORE:
			# The heading opens the big view; `N more` opens it at what is on the hex.
			jobs.open_about("" if bool(action.get("toggle", false)) else HudJobVocabRef.SECTION_HERE)
		V.ACT_SELECT:
			_card.choose_name(String(action["kind"]), action.get("payload"))
		V.ACT_PEOPLE:
			_card.press_people(int(action["people"]), action["hex"])
		V.ACT_BUILDINGS:
			jobs.open_buildings(String(action["side"]))
		V.ACT_DOOR:
			_dcc.orders.open_door(String(action["meta"]))
		V.ACT_ROAD:
			_dcc.orders.open_road_job(_selection.tile_info(), int(action["index"]))
		V.ACT_HERD:
			_dcc.orders.open_herd_job(String(action["herd"]))
		V.ACT_KIND:
			_press_kind(String(action["kind"]))
		V.ACT_VERB:
			_press_verb(String(action["mission"]), int(action["band"]))
		V.ACT_PARTY_MOVE:
			_targeting.begin_move_band()
		V.ACT_RECALL:
			_bandpanel.confirm_recall_expedition(_selection.unit())
		V.ACT_ATTACK:
			_drawer.army_attack_requested.emit(int(action["unit"]))
		V.ACT_RECON:
			_drawer.send_recon(_selection.army(), int(action["unit"]))
		V.ACT_RECON_RECALL:
			_camp.recall_recon(int(action["unit"]))
		V.ACT_BATTLE:
			_battles.reopen(int((action["battle"] as Dictionary)["id"]))
		V.ACT_STEP:
			_press_step(action)


func _press_verb(mission: String, band_entity: int) -> void:
	var band := _band_labor.player_band_by_entity(band_entity)
	if band.is_empty() or not _bandpanel.verb_enabled(mission, band):
		return
	if mission == HudComposeVocab.VERB_MISSION_MOVE:
		_bandpanel.dispatch_verb(mission, band)
		return
	_bandpanel.dispatch_verb(mission, band)
	refresh()


func _press_step(action: Dictionary) -> void:
	var band := _band_labor.player_band_by_entity(int(action["band"]))
	if band.is_empty():
		return
	var wanted := clampi(int(action["value"]) + int(action["direction"]) * HudConst.WORKER_STEP,
		int(action["floor"]), int(action["upper"]))
	if wanted == int(action["value"]):
		return
	_bandpanel.set_source_max(band, String(action["kind"]), int(action["x"]), int(action["y"]),
		String(action["herd_id"]), String(action["material"]), wanted)
	refresh()
