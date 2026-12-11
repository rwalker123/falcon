class_name SkillTierBar
extends Control

## **A SKILL TIER AS FOUR SEGMENTS** (`docs/plan_battles.md`, "Skill"): the segments up to and including
## the group's tier are lit. Drawn by tier rather than by level because the level's ceiling is a sim
## lever the wire does not carry, and a copy of it here would drift.

var tier: String = HudBattleVocab.SKILL_RAW

func _init() -> void:
	custom_minimum_size = Vector2(HudBattleVocab.SKILL_BAR_WIDTH, HudBattleVocab.SKILL_SEGMENT_HEIGHT)
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_PASS

func _draw() -> void:
	var count := HudBattleVocab.SKILL_TIERS.size()
	var gap := HudBattleVocab.SKILL_SEGMENT_GAP
	var segment_width := (size.x - gap * (count - 1)) / count
	var lit := maxi(HudBattleVocab.SKILL_TIERS.find(tier), 0)
	for i in count:
		var ink := HudStyle.INK_DIM if i <= lit else HudStyle.LINE_SOFT
		draw_rect(Rect2(i * (segment_width + gap), 0.0, segment_width, size.y), ink)
