extends RefCounted

## **A city of twelve wards and what they need**: nine have a chief's proposal (five to sow, four to dig, two
## of them for one hex), one of those is promised away, three are low on morale.

const PEOPLE := "Corvasi"
const CITY_ID := 9
const CITY_NAME := "Reedwater"
const FIRST_ENTITY := 900
const FIRST_BAND := 9000
const WARDS := 12
const PROPOSING := 9
const SOWING := 5
const LOW := 3
const IDLE := 3
const HANDS := 10
const PROMISED_BAND := FIRST_BAND + 2
const SHARED_TILE := Vector2i(20, 20)
const SOW_PHRASE := "Sow a farm"
const DIG_PHRASE := "Dig a storage pit"
const FREE_PART := "hands free"
const LOW_PART := "low on morale"
const ANSWERED_PART := "question"
const SUBJECT := 4
const LOW_MORALE := 0.05

const NAMES: Array[String] = ["Ashfell", "Brackwater", "Thornhollow", "Windmere", "Stonereach",
	"Foxhollow", "Millstone", "Redbank", "Longmeadow", "Elderfen", "Hollin", "Otterby"]


static func wards() -> Array:
	var bands: Array = []
	for i in WARDS:
		var low := i >= PROPOSING
		var band := {"faction": 0, "entity": FIRST_ENTITY + i, "band_id": FIRST_BAND + i, "size": 40,
			"name": NAMES[i], "turns_of_food": 999.0, "activity": "forage", "current_x": 30 + i,
			"current_y": 20, "working_age": HANDS, "idle_workers": 0 if low else IDLE,
			"city_id": CITY_ID, "city_name": CITY_NAME, "morale": LOW_MORALE if low else 0.9,
			"output_multiplier": 0.5 if low else 1.0, "last_emigrated": 2 if low else 0,
			"chief_proposals": []}
		if not low:
			var sow := i < SOWING
			var tile := SHARED_TILE if i < 2 else Vector2i(30 + i, 21)
			band["chief_proposals"] = [{"build_key": "k%d@%d,%d" % [i, tile.x, tile.y],
				"rung": "plant:farm" if sow else "food_stores:storage_pit",
				"branch": "plant" if sow else "food_stores", "verb": "sow" if sow else "dig",
				"phrase": SOW_PHRASE if sow else DIG_PHRASE, "has_tile": true, "tile_x": tile.x,
				"tile_y": tile.y, "food_saved": 0.4 + i * 0.1, "idle": IDLE, "idle_turns": 2,
				"escalation": 0, "keep_raises": [], "text": "%s's chief proposes work." % NAMES[i]}]
		bands.append(band)
	return bands


## The bands an `Approve all` reaches: every proposing one but the promised.
static func approved_ids() -> Array:
	return range(FIRST_BAND, FIRST_BAND + PROPOSING).filter(func(id: int) -> bool: return id != PROMISED_BAND)


static func question_row() -> Dictionary:
	return {"kind": HudAttentionVocab.ATTENTION_KIND_DECISION, "blocking": true, "label": "A question at the fire",
		"detail": "The elders ask who keeps the seed.", "severity": HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL,
		"x": -1, "y": -1}


static func first_danger() -> Dictionary:
	return {"kind": HudAttentionVocab.ATTENTION_KIND_STARVING, "label": "%s starving" % NAMES[0],
		"detail": "2 turns", "severity": HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL, "x": 30, "y": 20,
		"owner": FIRST_ENTITY}


static func answered() -> Dictionary:
	return {"kind": HudAttentionVocab.ATTENTION_KIND_DECISION, "label": "A question at the fire",
		"detail": "Keep the seed", HudAttentionVocab.ATTENTION_PANEL_SUBJECT: SUBJECT}
