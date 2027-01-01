class_name AboutData
extends RefCounted

## **What `JobModelAbout` is written from**: the card's own line producers and chips, a rival army's facts, a
## force's units and the things on the hex, read off the controllers the card reads.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")
const V = preload("res://src/scripts/ui/hud/hud_land_panel_vocab.gd")

var _card: SelectionCardController = null
var _drawer: SubjectDrawerController = null
var _selection: HudSelectionState = null
var _band_labor: HudBandLaborState = null
var _camp: CampStoryController = null


func setup(parts: Dictionary) -> void:
	_card = parts["card"]
	_drawer = parts["drawer"]
	_selection = parts["selection"]
	_band_labor = parts["band_labor"]
	_camp = parts["camp"]


## `facts` is the panel's; `names` the things on the hex; `climate` the panel's words for a climate chip's text.
func gather(facts: Dictionary, names: Array, climate: Callable) -> Dictionary:
	# The big view writes every column and every quiet word, so it reads the facts as columns.
	var written := facts.duplicate()
	written.erase(V.LAYOUT)
	var panel := LandPanelModel.build(written, (facts.get("columns", []) as Array).size())
	var ctx := DetailFormat.Context.new()
	var card: Dictionary = _drawer.about_lines(ctx)
	var lines: Array = card["lines"]
	var tile := _selection.tile_info()
	var rows: Array = []
	var said: Array = []
	var units: Array = []
	var plants: Array = []
	match _selection.subject():
		HudSelectionState.SUBJECT_LAND:
			rows = _ground_rows(tile, climate)
			said = [HudRouteVocab.ROAD_ROW, HudRouteVocab.ROAD_UPKEEP_ROW, HudRouteVocab.ROAD_REVERTING_ROW,
				V.BUILD]
			if not (card["plant_lines"] as Array).is_empty() and lines.has(card["plant_lines"][0]):
				plants = _plants(tile)
			# A remembered hex's stocks are the columns' "up to" and nothing more.
			if _card.tile_contents_unseen(tile):
				said += [HudFloraVocab.FORAGING_KEY, HudFloraVocab.GRAZING_KEY]
		HudSelectionState.SUBJECT_HERD:
			said = J.ABOUT_HERD_SAID
			lines = _danger_lines(lines, _selection.herd())
		HudSelectionState.SUBJECT_UNIT:
			# Coordinates are not something the player reads.
			said = [HudSelectionVocab.POSITION_ROW.trim_suffix(":")]
			if String(_selection.unit().get("expedition_phase", "")) == HudExpeditionVocab.EXPEDITION_PHASE_AWAITING:
				rows.append(JobModelAbout.row("", HudExpeditionVocab.EXPEDITION_AWAITING_CALLOUT))
			if _card.tile_contents_unseen(tile):
				rows.append(_unseen_row())
		HudSelectionState.SUBJECT_ARMY:
			var army := _selection.army()
			if String(army.get("side", "")) == HudArmyVocab.SIDE_OWN:
				lines = HudArmyVocab.own_card_lines(army)
				# The heading, the quiet words and the columns say every one of these.
				said = [HudArmyVocab.SIGHTED_CARD_NAME_KEY, HudArmyVocab.SIGHTED_CARD_WARRIORS_KEY,
					HudArmyVocab.OWN_CARD_UNITS_KEY, HudArmyVocab.SIGHTED_CARD_STATUS_KEY]
			else:
				var members: Array = army.get(SelectionCardController.FORCE_MEMBERS_KEY, [])
				var is_force := ArmyTree.is_force(members)
				rows = _force_rows(army, members) if is_force else _army_rows(army)
				if is_force:
					units = _unit_rows(members)
	return {"panel": panel, "arts": _arts(), "lines": lines, "tips": ctx.row_tooltips, "said": said,
		"plant_lines": card["plant_lines"], "facts": rows, "plants": plants, "units": units,
		"here": _here(names)}


## The picture of a column that stands for a thing of its own, by column id.
func _arts() -> Dictionary:
	if _selection.subject() == HudSelectionState.SUBJECT_LAND:
		return {"graze": HudObjectVocab.goods("fodder")}
	if _selection.subject() != HudSelectionState.SUBJECT_HERD:
		return {}
	var herd := _selection.herd()
	return {"herd": HudObjectVocab.animal(String(herd.get("species", herd.get("label", ""))))}


## What the card's chips said of the ground, and what it says of a hex nobody can see.
func _ground_rows(tile: Dictionary, climate: Callable) -> Array:
	var rows: Array = []
	for chip: Dictionary in _card.chip_descriptors(tile):
		var key := String(chip["key"])
		var words := JobModelAbout.clean(String(chip["text"]))
		var tip := JobModelAbout.clean(String(chip["tooltip"]))
		var tone := LookStyle.Tone.INK
		if key == "climate":
			words = String(climate.call(String(chip["text"]).trim_prefix(HudSelectionVocab.CHIP_CLIMATE_LETHAL_PREFIX)))
			if tip != "":
				tone = LookStyle.Tone.DANGER
		elif key == "sight":
			# Said only of ground out of sight; ground nobody has seen has its own sentence below.
			if String(tile.get("visibility_state", "")) in [HudConst.VISIBILITY_UNEXPLORED,
					HudConst.VISIBILITY_ACTIVE]:
				continue
			words = J.ABOUT_SIGHT_LAST
		rows.append(JobModelAbout.row(String(J.ABOUT_CHIPS.get(key, key.capitalize())), words, tip, {}, tone))
	if _card.tile_contents_unseen(tile):
		var state := String(tile.get("visibility_state", ""))
		if state == HudConst.VISIBILITY_UNEXPLORED:
			rows.append(JobModelAbout.row("", HudConst.OCCUPANTS_UNKNOWN_UNEXPLORED))
		else:
			rows.append(_unseen_row())
	return rows


## What a hex out of sight says: that nothing but your own can be seen, where anything of yours stands there.
func _unseen_row() -> Dictionary:
	var alone := _selection.roster_units().is_empty() and _selection.roster_herds().is_empty()
	return JobModelAbout.row("", HudConst.OCCUPANTS_UNKNOWN_REMEMBERED if alone
		else HudConst.OCCUPANTS_UNSEEN_OTHERS_HINT)


## A herd that can hurt nobody says so once, not as a row of noughts for each part of its danger.
func _danger_lines(lines: Array, herd: Dictionary) -> Array:
	for part: String in ["attack", "ferocity", "aggression"]:
		if float(herd.get(part, 0.0)) > 0.0:
			return lines
	var parts := [DetailFormat.DANGER_ATTACK_ROW, DetailFormat.DANGER_FEROCITY_ROW, DetailFormat.DANGER_AGGRESSION_ROW]
	var out: Array = []
	for line: String in lines:
		var key := line.get_slice(DetailFormat.DETAIL_KV_SEPARATOR, 0).strip_edges()
		if key == DetailFormat.DANGER_DERIVED_ROW:
			out.append(key + DetailFormat.DETAIL_KV_SEPARATOR + J.ABOUT_HARMLESS)
		elif not parts.has(key):
			out.append(line)
	return out


func _plants(tile: Dictionary) -> Array:
	var committed := String(tile.get("patch_committed_species", "")).strip_edges()
	var stock := float(tile.get("patch_biomass", 0.0))
	var out: Array = []
	for entry: Dictionary in SourceForecast.flora_basket_entries(tile.get("patch_composition", [])):
		var words := LandPanelModel.sentence_case(String(entry["display_name"]))
		var tags: Array[String] = []
		if String(entry.get("role", "")) != "":
			tags.append(String(entry["role"]))
		if committed != "" and String(entry["species"]) == committed:
			tags.append(J.ABOUT_CROP)
		if not tags.is_empty():
			words = J.ABOUT_SHARE_TAGS % [words, J.ABOUT_JOIN.join(tags)]
		var share := float(entry["share"])
		out.append({"name": words, "art": HudObjectVocab.plant(String(entry["species"])),
			"hay": J.ABOUT_SHARE % int(entry["percent"]), "pasture": share,
			"tooltip": J.ABOUT_STOCK % roundi(share * stock) if stock > 0.0 else ""})
	return out


# ---- somebody else's army -----------------------------------------------------

func _people_row(people: String, level: String) -> Dictionary:
	return JobModelAbout.row(J.ABOUT_PEOPLE, people if level == "" else J.ABOUT_COUNT_WORDS % [people, level])


func _status_row(army: Dictionary, camp_name: String) -> Dictionary:
	var status := HudArmyVocab.enemy_status(army, _band_labor.current_turn(), camp_name)
	var words := String(status["text"])
	if String(status["detail"]) != "":
		words = J.ABOUT_COUNT_WORDS % [words, String(status["detail"])]
	return JobModelAbout.row(J.ABOUT_NOW, words, "", {},
		LookStyle.Tone.DANGER if status["tone"] == HudArmyVocab.ENEMY_TONE_DANGER else LookStyle.Tone.INK)


func _readiness_row(known: bool, word: String, wounded: int, tired: bool, seen: int) -> Dictionary:
	if not known:
		return JobModelAbout.row(J.ABOUT_READINESS, HudArmyVocab.READINESS_UNKNOWN_WORD,
			HudArmyVocab.readiness_unknown_hint())
	var words: Array[String] = [word]
	var tips: Array[String] = [HudArmyVocab.READINESS_GAUGE_TOOLTIP]
	for chip: Dictionary in HudArmyVocab.readiness_chips(wounded, tired):
		words.append(LandPanelModel.lower_first(String(chip["text"])))
		tips.append(String(chip["tip"]))
	var said := J.ABOUT_JOIN.join(words)
	if seen >= 0 and seen < _band_labor.current_turn():
		said = J.ABOUT_READ % [said, seen]
	return JobModelAbout.row(J.ABOUT_READINESS, said, "\n".join(PackedStringArray(tips)))


## A verb that cannot be pressed says why here; a live one says it on its hover.
func _verb_rows(army: Dictionary, unit: int, in_sight: bool, scouts: bool) -> Array:
	if not in_sight or scouts:
		return []
	var recon := _drawer.recon_of(army, unit)
	if bool(recon.get(HudArmyVocab.RECON_FOLLOWING_KEY, false)) \
			or bool(recon.get(HudArmyVocab.RECON_FREE_KEY, true)):
		return []
	return [JobModelAbout.row(J.ABOUT_RECON, JobModelAbout.clean(HudArmyVocab.ENEMY_BUTTON_RECON_NONE_FREE))]


func _army_rows(army: Dictionary) -> Array:
	var camp: Dictionary = _camp.camp_view(army)
	var scouts := String(army.get(HudArmyVocab.SIGHTED_KIND_KEY, "")) == HudArmyVocab.SIGHTED_KIND_SCOUTS
	var people := String(army.get(HudArmyVocab.SIGHTED_PEOPLE_KEY, "")).strip_edges()
	var rows: Array = [_people_row(people if people != "" else HudArmyVocab.SIGHTED_CARD_PEOPLE_FALLBACK,
		String(army.get(HudArmyVocab.UNIT_LEVEL_WORD_KEY, ""))),
		_status_row(army, String(camp.get(HudArmyVocab.ENEMY_RECON_NAME_KEY, "")))]
	if scouts:
		rows.append(JobModelAbout.row(J.ABOUT_SOLDIERS, J.ABOUT_COUNT_WORDS % [HudArmyVocab.range_text(
			HudArmyVocab.sighted_low(army), HudArmyVocab.sighted_high(army)), HudArmyVocab.ENEMY_COUNT_UNIT_HANDS]))
	else:
		rows.append(_readiness_row(bool(army.get(HudArmyVocab.SIGHTED_HAS_READINESS_KEY, false)),
			String(army.get(HudArmyVocab.SIGHTED_READINESS_WORD_KEY, "")).capitalize(),
			int(army.get(HudArmyVocab.SIGHTED_WOUNDED_KEY, 0)),
			float(army.get(HudArmyVocab.SIGHTED_FATIGUE_KEY, 0.0)) > 0.0,
			int(army.get(HudArmyVocab.SIGHTED_WOUNDED_SEEN_KEY, _band_labor.current_turn()))))
		rows.append_array(_order_rows(army))
	rows.append_array(_verb_rows(army, int(army.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0)),
		bool(army.get("in_sight", true)), scouts))
	return rows


func _order_rows(army: Dictionary) -> Array:
	var followed := int(army.get(HudArmyVocab.SIGHTED_FOLLOWED_KEY, 0))
	var follow := HudArmyVocab.ENEMY_ORDERS_FOLLOW_PROMPT
	if followed == 1:
		follow = HudArmyVocab.ENEMY_ORDERS_FOLLOWED_ONE
	elif followed > 1:
		follow = HudArmyVocab.ENEMY_ORDERS_FOLLOWED_FORMAT % followed
	var stance := J.ABOUT_UNKNOWN
	var stance_tip := ""
	if bool(army.get(HudArmyVocab.SIGHTED_HAS_STANCE_KEY, false)):
		var percent := roundi(clampf(float(army.get(HudArmyVocab.SIGHTED_DEFENCE_KEY, 0.0)), 0.0, 1.0)
			* HudArmyVocab.DEFENCE_PERCENT_SCALE)
		stance = HudArmyVocab.ORDERS_STANCE_FORMAT % percent
		stance_tip = HudArmyVocab.ENEMY_STANCE_TOOLTIP_FORMAT % percent
	var front := J.ABOUT_UNKNOWN
	if bool(army.get(HudArmyVocab.SIGHTED_HAS_FRONT_KEY, false)):
		var key := String(army.get(HudArmyVocab.SIGHTED_FRONT_KEY, ""))
		front = String(HudBattleVocab.FRONT_LABELS.get(key, key))
	var pursuit := J.ABOUT_UNKNOWN
	if bool(army.get(HudArmyVocab.SIGHTED_HAS_PURSUE_KEY, false)):
		pursuit = HudArmyVocab.ORDERS_PURSUE_ON if bool(army.get(HudArmyVocab.SIGHTED_PURSUE_KEY, false)) \
			else HudArmyVocab.ORDERS_PURSUE_OFF
	if stance == J.ABOUT_UNKNOWN and front == J.ABOUT_UNKNOWN and pursuit == J.ABOUT_UNKNOWN:
		return [JobModelAbout.row(J.ABOUT_ORDERS, follow if followed > 0 else J.ORDERS_UNREAD)]
	return [JobModelAbout.row(J.ABOUT_ORDERS, follow),
		JobModelAbout.row(HudArmyVocab.ENEMY_ORDERS_STANCE_LABEL, stance, stance_tip),
		JobModelAbout.row(HudArmyVocab.ENEMY_ORDERS_FRONT_LABEL, front),
		JobModelAbout.row(HudArmyVocab.ENEMY_ORDERS_PURSUE_LABEL, pursuit)]


func _force_rows(army: Dictionary, members: Array) -> Array:
	var lead: Dictionary = ArmyTree.force_target(members)
	var camp: Dictionary = _drawer.force_camp(members, _camp.camp_view(army))
	var total := ArmyTree.force_strength(members)
	var wounded := 0
	var tired := false
	for entry: Dictionary in members:
		if bool(entry.get(HudArmyVocab.SIGHTED_HAS_READINESS_KEY, false)):
			wounded += int(entry.get(HudArmyVocab.SIGHTED_WOUNDED_KEY, 0))
			tired = tired or float(entry.get(HudArmyVocab.SIGHTED_FATIGUE_KEY, 0.0)) > 0.0
	var rows: Array = [_people_row(HudArmyVocab.FORCE_SUBTITLE_FORMAT % [ArmyTree.force_people(members), members.size()], ""),
		_status_row(lead, String(camp.get(HudArmyVocab.ENEMY_RECON_NAME_KEY, "")))]
	var mean := HudArmyVocab.weighted_readiness(members, HudArmyVocab.SIGHTED_READINESS_KEY,
		HudArmyVocab.SIGHTED_HAS_READINESS_KEY, HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY)
	var tier := HudArmyVocab.readiness_tier(clampf(float(mean["value"]), 0.0, 1.0))
	rows.append(_readiness_row(bool(mean["known"]),
		String(HudArmyVocab.READINESS_WORDS[clampi(tier, 0, HudArmyVocab.READINESS_WORDS.size() - 1)]),
		wounded, tired, -1))
	var unit := int(lead.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))
	rows.append_array(_verb_rows(lead, unit, bool(lead.get("in_sight", true)), false))
	return rows


## A force's units under their leaders, a made-out one a link to its own army.
func _unit_rows(members: Array) -> Array:
	var rows: Array = []
	for row: Dictionary in ArmyTree.force_rows(members):
		match String(row["kind"]):
			"leader":
				rows.append(JobModelAbout.row(J.ABOUT_LEADER,
					String((row["leader"] as Dictionary).get(HudArmyVocab.CHAIN_NAME_KEY, ""))))
			"unit":
				var army: Dictionary = row["army"]
				var words: Array[String] = []
				if bool(army.get(HudArmyVocab.SIGHTED_HAS_STRENGTH_KEY, false)):
					words.append(HudArmyVocab.grouped_range(int(army.get(HudArmyVocab.SIGHTED_STRENGTH_LOW_KEY, 0)),
						int(army.get(HudArmyVocab.SIGHTED_STRENGTH_HIGH_KEY, 0))))
				else:
					words.append(HudArmyVocab.ENEMY_SOLDIERS_FORMAT % HudArmyVocab.grouped_range(
						HudArmyVocab.sighted_low(army), HudArmyVocab.sighted_high(army)))
				for order: Dictionary in _order_rows(army).slice(1):
					if String(order["value"]) != J.ABOUT_UNKNOWN:
						words.append(LandPanelModel.lower_first(String(order["value"])))
				rows.append(JobModelAbout.row(String(army.get(HudArmyVocab.SIGHTED_NAME_KEY, "")),
					J.ABOUT_JOIN.join(words), HudArmyVocab.SIGHTED_SEE_ARMY_TOOLTIP,
					{V.ACTION: V.ACT_SELECT, "kind": "force_unit",
						"payload": int(army.get(HudArmyVocab.SIGHTED_UNIT_KEY, 0))}))
			_:
				var total := ArmyTree.force_strength(row["armies"])
				rows.append(JobModelAbout.row(HudArmyVocab.FORCE_UNKNOWN_ROW_TITLE,
					HudArmyVocab.grouped_range(int(total["low"]), int(total["high"])) if bool(total["known"])
						else HudArmyVocab.ENEMY_STRENGTH_UNKNOWN, HudArmyVocab.FORCE_UNKNOWN_ROW_TOOLTIP))
	return rows


# ---- here ---------------------------------------------------------------------

## Everything on the hex, each with its figure in a few words, the picked one marked.
func _here(names: Array) -> Array:
	if names.size() <= 1:
		return []
	var rows: Array = []
	for entry: Dictionary in names:
		var words := _figure_words(String(entry["kind"]), entry["action"].get("payload"))
		if bool(entry["lit"]):
			words = J.ABOUT_PICKED if words == "" else J.ABOUT_COUNT_WORDS % [words, J.ABOUT_PICKED]
		# The picked one is no link: it is what the view already shows.
		var row := JobModelAbout.row(String(entry["text"]), words, "", {} if bool(entry["lit"]) else entry["action"])
		row["art"] = _art(String(entry["kind"]), String(entry["text"]))
		rows.append(row)
	return rows


## The picture of a thing on the hex, `""` where its kind has none.
func _art(kind: String, name: String) -> String:
	match kind:
		"unit":
			return HudObjectVocab.PERSON_IDLE
		"herd":
			return HudObjectVocab.animal(name)
		"army":
			return HudObjectVocab.PERSON_GUARD
	return ""


func _figure_words(kind: String, payload: Variant) -> String:
	match kind:
		"unit":
			for unit: Dictionary in _selection.roster_units():
				if int(unit.get("entity", -1)) == int(payload):
					var size := int(unit.get("size", 0))
					var words := J.ABOUT_BAND_WORDS % size if size > 0 else ""
					# Whose band it is, never a press away.
					if HudConst.is_player_unit(unit):
						return words
					var people := FactionMark.faction_name(int(unit.get("faction", HudConst.NO_FACTION_ID)))
					return people if words == "" else J.ABOUT_COUNT_WORDS % [words, people]
		"herd":
			for herd: Dictionary in _selection.roster_herds():
				if String(herd.get("id", "")) == String(payload):
					# Head, as the herd's column counts it; the mass where the species has none.
					var biomass := float(herd.get("biomass", 0.0))
					var head := SourceForecast.animal_count(biomass, float(herd.get("body_mass", 0.0)))
					var count := head if head != SourceForecast.ANIMAL_COUNT_NONE else roundi(biomass)
					return J.ABOUT_HERD_WORDS % HudArmyVocab.grouped(count) if count > 0 else ""
		"army":
			var row: Dictionary = payload
			# A sighted army's count is a range.
			if row.has("warriors_low"):
				return J.ABOUT_ARMY_WORDS % HudArmyVocab.grouped_range(int(row["warriors_low"]), int(row["warriors"]))
			var count := int(row.get("warriors", 0))
			# An emptied guard of ours is still a unit, and says it has none.
			var own := String(row.get("side", "")) == HudArmyVocab.SIDE_OWN
			return J.ABOUT_ARMY_WORDS % HudArmyVocab.grouped(count) if count > 0 or own else ""
		"land":
			return J.ABOUT_LAND
		"battle":
			return J.ABOUT_BATTLE_WORDS
	return ""
