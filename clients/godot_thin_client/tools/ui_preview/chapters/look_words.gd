extends RefCounted

## THE WORDS AND MARKS OF THE NEW LOOK that no staged frame states: the job's own notes, a dim chosen
## word's mark, a refused rung's words, an empty chart, and the outfit pill behind a big view.
##
## One chapter of the `ui_preview` state walk. Pure claims, no frame: it moves nothing on screen.

## The checkpoints this chapter owes the walk, as a floor (`ui_preview.gd`, `CHAPTER_EXPECTED_CHECKPOINTS`).
const EXPECTED_CHECKPOINTS := 9

const Job := preload("res://src/scripts/ui/hud/hud_job_vocab.gd")

## The `ui_preview` harness node.
var h

func run(harness) -> void:
	h = harness
	_notes_are_the_jobs_own()
	_a_dim_choice_keeps_its_mark()
	_refusals()
	_figures()
	_the_pill_stands_aside()
	await h._settle()


func _said(note: String) -> String:
	var model := JobNotes.say({"sections": [{"lines": [{"text": note}]}]})
	var lines: Array = model["sections"][0]["lines"]
	return "" if lines.is_empty() else String(lines[0]["text"])


func _notes_are_the_jobs_own() -> void:
	var short := _said("⚠ Short 1 worker · no spare hands")
	h._assert_hud("a job's note is its own sentence, not the Work tab's (%s)" % short,
		short == "Short 1 hand. Nobody is free.")
	var fix := _said("Fix: raise this row's Priority · lower another row's Max")
	h._assert_hud("…and gives no advice about a row where nothing here sets it (%s)" % fix,
		not fix.contains("row") and not fix.contains("Fix:"))


func _a_dim_choice_keeps_its_mark() -> void:
	var choices := LookStyle.LookChoices.new()
	h.add_child(choices)
	choices.set_words([{"word": "half", "chosen": true, "enabled": false},
		{"word": "all", "chosen": false, "enabled": false}])
	var chosen := choices.get_child(0) as Button
	var other := choices.get_child(1) as Button
	h._assert_hud("a chosen word that cannot be pressed stays marked, in full ink",
		choices.chosen_word() == "half" and chosen.disabled
			and chosen.get_theme_color("font_disabled_color") == LookStyle.INK
			and other.get_theme_color("font_disabled_color") != LookStyle.INK)
	choices.queue_free()


func _refusals() -> void:
	var gate := HudTileVocab.GATE_SHORT_NO_CREW
	h._assert_hud("a rung refused for want of a crew needs hands first, and says nothing once they are on it",
		JobModel.blocker_words(gate, false) == Job.NEEDS_HANDS
			and JobModel.blocker_words(gate, true) == "")


func _figures() -> void:
	h._assert_hud("a chart of nothing but 0 is not drawn",
		not JobModel.takes_something([0.0, 0.0]) and JobModel.takes_something([0.0, 1.0]))
	# The chart marks where the stock stands with the word alone: the figure is in the heading.
	h._assert_hud("the stock reads `now 100%`, and the chart's mark `now`", Job.NOW % 100 == "now 100%"
		and Job.CHART_NOW == "now")
	h._assert_hud("a split counts hands", HudComposeVocab.SPLIT_STEPPER_LABEL == "Hands")


func _the_pill_stands_aside() -> void:
	var panel := StartingLoadoutPanel.new()
	h.add_child(panel)
	panel.collapse()
	var pill := panel.find_child("LoadoutReopenPill", true, false) as Button
	panel.set_covered(true)
	h._assert_hud("`Outfit the band` is hidden while a big view is open",
		pill != null and not pill.visible and panel.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	panel.set_covered(false)
	h._assert_hud("…and back when it closes", pill != null and pill.visible)
	panel.queue_free()
