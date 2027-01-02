class_name JobReason
extends RefCounted

## **Why nobody would go**, worked out from what the job already gathered: the one true reason of a job
## not yet worked that the forecast sends no hands to, and the control it is about. Data in, a
## Dictionary out: `{}` where someone goes, else `{text, control, word, action}`, `word` and `action`
## being a press that would answer it, both empty with none. Static; makes no nodes.

const J = preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

## What the reason stands under.
const TAKE := "take"
const PRIORITY := "priority"
const KIT := "kit"
## The biomass two figures may differ by and still be the same stock.
const SAME_STOCK := 0.001


static func of(gathered: Dictionary, idle_before: int) -> Dictionary:
	var facts: Dictionary = gathered.get("facts", {})
	var standing := _stock(facts)
	if not standing.is_empty() and float(standing["stock"]) <= float(facts["floor"]) * float(standing["capacity"]) \
			+ SAME_STOCK and float(facts["floor"]) > SourceForecast.FLOOR_MIN:
		return _too_few(facts, standing)
	var answered := not (gathered.get("preview", {}) as Dictionary).is_empty()
	if answered and idle_before <= 0:
		return _no_hands(facts)
	if _nobody_armed(facts):
		return _said(J.NOBODY_ARMED, KIT)
	return _said(J.NOBODY_WOULD_COME, TAKE)


static func _said(text: String, control: String, word: String = "", action: Dictionary = {}) -> Dictionary:
	return {"text": text, "control": control, "word": word, "action": action}


## `{stock, capacity, here, standing}`: what is there and what Take leaves, `here` and `standing` as the
## player counts them. `{}` where the source has no floor.
static func _stock(facts: Dictionary) -> Dictionary:
	if facts.has("herd"):
		var herd: Dictionary = facts["herd"]
		var prefix := HudComposeVocab.BARE_FORECAST_PREFIX
		var capacity := float(herd.get(prefix + SourceForecast.FORECAST_CAPACITY_KEY, 0.0))
		var head := LandPanelController.herd_head_count(herd)
		if capacity <= 0.0 or head <= 0:
			return {}
		var left := SourceForecast.animal_count(float(facts["floor"]) * capacity, float(herd.get("body_mass", 0.0)))
		return {"stock": float(herd.get(prefix + SourceForecast.FORECAST_BIOMASS_KEY, 0.0)), "capacity": capacity,
			"here": str(head), "standing": str(left), "one": head == 1}
	var stock := 0.0
	var most := 0.0
	if facts.has("deposit"):
		if not bool(facts.get("offers_floor", false)):
			return {}
		stock = HudDepositVocab.stock_of(facts["deposit"])
		most = HudDepositVocab.capacity_of(facts["deposit"])
	else:
		var tile: Dictionary = facts.get("take_tile", {})
		var patch := HudComposeVocab.FORAGE_FORECAST_PREFIX
		stock = float(tile.get(patch + SourceForecast.FORECAST_BIOMASS_KEY, 0.0))
		most = float(tile.get(patch + SourceForecast.FORECAST_CAPACITY_KEY, 0.0))
	if most <= 0.0:
		return {}
	return {"stock": stock, "capacity": most, "here": JobModel.number(stock),
		"standing": JobModel.number(float(facts["floor"]) * most), "one": false}


static func _too_few(facts: Dictionary, standing: Dictionary) -> Dictionary:
	var floor_value := float(facts["floor"])
	var word := J.LEAVE_PERCENT % SourceForecast.floor_percent(floor_value)
	var press := ""
	var action := {}
	# The highest preset under this one that would leave something to take.
	var best := -1.0
	for preset: Dictionary in JobModel.floor_choices(floor_value, true):
		var value := float((preset["meta"] as Dictionary)["value"])
		if bool(preset["chosen"]):
			word = String(preset["word"])
		elif value < floor_value and value > best and value * float(standing["capacity"]) < float(standing["stock"]):
			best = value
			press = J.TAKE_PRESS % preset["word"]
			action = preset["meta"]
	var form := J.TOO_FEW_ONE if bool(standing["one"]) else J.TOO_FEW
	return _said(form % [word, standing["standing"], standing["here"]], TAKE, press, action)


## Every hand is busy. Priority is the answer only where raising it would take some.
static func _no_hands(facts: Dictionary) -> Dictionary:
	var priority := String(facts.get("priority", ""))
	if priority == HudWorkVocab.WORK_PRIORITY_HIGH:
		return _said(JobNotes.line(HudComposeVocab.STAFFING_PREVIEW_NOBODY_AT_HIGH), PRIORITY)
	var rows: Array = (facts.get("band", {}) as Dictionary).get("labor_assignments", [])
	var takes := false
	for row: Dictionary in rows:
		takes = takes or (int(row.get("workers", 0)) > 0
			and String(row.get("priority", "")) != HudWorkVocab.WORK_PRIORITY_HIGH)
	var can := {JobNotes.PRIORITY: takes and not bool(facts.get("row_is_chiefs", false))}
	return _said(JobNotes.line(HudComposeVocab.STAFFING_PREVIEW_NOBODY_AT_FORMAT % priority.capitalize(), can),
		PRIORITY)


static func _nobody_armed(facts: Dictionary) -> bool:
	if not facts.has("herd"):
		return false
	if not (facts.get("gate", {}) as Dictionary).is_empty():
		return true
	var view: Dictionary = facts.get("crew_take_view", {})
	return String(view.get("state", "")) == ForecastQuery.STATE_READY \
		and SourceForecast.quarry_is_fought(facts["herd"], HudComposeVocab.BARE_FORECAST_PREFIX) \
		and int((view["answer"] as Dictionary).get(SourceForecast.CREW_TAKE_ARMED_KEY, 1)) == 0
