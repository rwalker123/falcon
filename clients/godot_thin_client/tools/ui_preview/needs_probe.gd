extends RefCounted

## **How a chapter reads and presses what needs the player**: the rows the producers handed over, the
## needs read from them, and `Needs you` opened over them.

const Reads := preload("res://src/scripts/ui/hud/NeedsReads.gd")
const Model := preload("res://src/scripts/ui/hud/NeedsModel.gd")
const Need := preload("res://src/scripts/ui/hud/Need.gd")
const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")


static func controller(hud: Node) -> NeedsController:
	return hud._needs


## The producers' rows as they were handed over, to hand back with `set_rows`. No check reads them: the player
## never sees these.
static func handed_over(hud: Node) -> Array:
	return controller(hud)._rows


## The rows that are news: `Needs you` leaves them to All events. For a check of what a producer hands over, which
## says nothing of what the player sees.
static func news_rows(hud: Node) -> Array:
	return handed_over(hud).filter(func(row: Dictionary) -> bool: return V.NEWS_KINDS.has(String(row.get("kind", ""))))


## **What `Needs you` shows**, one row a need, in its order: the producer's row with the words the player reads.
## A folded need is one row. News is not there, nor is anything the model dropped.
static func rows(hud: Node) -> Array:
	var ctx := Reads.Context.new()
	ctx.bands = hud._band_labor.player_bands()
	ctx.grid_width = hud._band_labor.grid_width()
	ctx.wraps = hud._band_labor.wrap_horizontal()
	var out: Array = []
	for need: Need in controller(hud).needs():
		if need.group == V.Group.ANSWERED:
			continue
		var row := {"kind": need.kind}
		for raw: Dictionary in handed_over(hud):
			var read := Reads.needs([raw], [], ctx)
			if not read.is_empty() and read[0].key == need.key:
				row = raw.duplicate()
				break
		row["label"] = need.title
		row["detail"] = need.detail
		out.append(row)
	return out


static func answered(hud: Node) -> Array:
	return controller(hud)._answered


static func set_rows(hud: Node, next: Array) -> void:
	controller(hud).set_rows(next, controller(hud)._answered)


## A question must be answered before the turn can end.
static func blocks(hud: Node) -> bool:
	return controller(hud).needs().any(func(need: Need) -> bool: return need.group == V.Group.BLOCKING)


static func open(hud: Node) -> void:
	controller(hud).open_view()


static func close(hud: Node) -> void:
	controller(hud).close_view()
	controller(hud).close_panel()


static func view(hud: Node) -> NeedsView:
	return controller(hud).view


## Show the first need whose title holds `part`, answering it.
static func choose(hud: Node, part: String) -> Need:
	for need in controller(hud).needs():
		if need.title.contains(part):
			controller(hud).view.picked.emit(need.key)
			return need
	return null


## One entry per producer row, news included: `{label, detail, jump, button, need}`. `need` is null for news,
## and pressing `button` opens the need as its link does.
static func entries(hud: Node, of: Variant = null) -> Array:
	var ctx := Reads.Context.new()
	ctx.bands = hud._band_labor.player_bands()
	ctx.grid_width = hud._band_labor.grid_width()
	ctx.wraps = hud._band_labor.wrap_horizontal()
	var out: Array = []
	for row_variant in (rows(hud) if of == null else of as Array):
		var row: Dictionary = row_variant
		var read := Reads.needs([row], [], ctx)
		var need: Need = null if read.is_empty() else read[0]
		var button := Button.new()
		button.visible = false
		if need != null:
			button.pressed.connect(func() -> void: controller(hud).open_need(need))
		hud.add_child(button)
		out.append({"label": String(row.get("label", "")), "detail": String(row.get("detail", "")),
			"jump": "" if need == null else need.open_word, "button": button, "need": need})
	return out


## Every word drawn under `root`.
static func words(root: Node) -> String:
	var out := PackedStringArray()
	for node in root.find_children("*", "", true, false):
		if (node is Label or node is Button) and (node as Control).is_visible_in_tree():
			out.append(String(node.get("text")))
	return "\n".join(out)
