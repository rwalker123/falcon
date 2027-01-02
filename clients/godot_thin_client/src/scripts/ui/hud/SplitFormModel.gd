class_name SplitFormModel

## The new band's form as data: how many stay and how many go. Static; makes no nodes.

const F = preload("res://src/scripts/ui/hud/hud_form_vocab.gd")


## The home's picture at its settlement stage; a band with none published is a camp.
static func _place(stage: String) -> String:
	return HudObjectVocab.key_of(HudObjectVocab.FAMILY_PLACE, stage) if HudObjectVocab.STAGE_IDS.has(stage) \
		else HudObjectVocab.PLACE_CAMP


static func build(state: Dictionary) -> Dictionary:
	var workers := int(state["workers"])
	var pool := int(state["pool"])
	var blocked := String(state["blocked"])
	var people := int(state["goes_people"])
	var goes := (F.SPLIT_GOES_ONE if workers == 1 else F.SPLIT_GOES) \
		% (F.ONE_PERSON if people == 1 else F.PEOPLE_COUNT % people)
	var taken := BandFormGoods.taken_words(workers, state)
	if taken != "":
		goes += "\n" + taken
	return {"mission": HudComposeVocab.COMPOSE_MISSION_SPLIT, "title": F.TITLE_SPLIT,
		"quiet": F.FROM % String(state["from"]), "blocks": [
			{"kind": "stays", "side": 0, "art": _place(String(state["stage"])), "count": int(state["stays_people"]),
				"words": F.SPLIT_STAYS % String(state["from"]), "tooltip": state["tooltip"]},
			{"kind": "party", "side": 1, "art": HudObjectVocab.PARTY_FOUND, "art_tall": F.SPLIT_ART_HEIGHT,
				"count": workers, "min": HudConst.WORKER_STEP, "max": pool, "words": goes,
				"max_reason": HudComposeVocab.SPLIT_AT_MAX_REASON, "tooltip": state["tooltip"]}],
		"go": {"label": F.GO_SPLIT, "enabled": blocked == "",
			"reason": blocked.get_slice(HudComposeVocab.SPLIT_BLOCKED_SEPARATOR, 0),
			# One reason is printed, the first to fix; the button's hover holds them all.
			"reasons": blocked, "tooltip": HudComposeVocab.SPLIT_BAND_HINT, "meta": &""}}
