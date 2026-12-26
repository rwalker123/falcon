class_name WarnSourceNames
extends RefCounted

## **THE HERD'S OWN NAME FOR A SOURCE SENTENCE** (issue #844). An all-`static` store of `{herd id: species label}`,
## filled from the same herd list the HUD already holds (`HudBandLaborState.set_world_herds`) and read by
## `HudWarnVocab.source_noun`, so a card, a sheet, an answer, a promise, a contract, a unit's status and the orb all
## name a herd by its species (`the red deer`) and not by a word that fits every animal. A herd the viewer has not
## seen is the vocab's fallback. Static rather than a model member because its readers include all-`static` vocab
## helpers that hold no reference to the HUD.

static var _labels: Dictionary = {}


static func update(herds: Array) -> void:
	_labels = {}
	for herd in herds:
		if herd is Dictionary:
			var label := String((herd as Dictionary).get("species", (herd as Dictionary).get("label", ""))).strip_edges()
			if label != "":
				_labels[String((herd as Dictionary).get("id", ""))] = label.to_lower()


static func herd_label(herd_id: String) -> String:
	return String(_labels.get(herd_id, ""))


static func reset() -> void:
	_labels = {}
