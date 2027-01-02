extends RefCounted

## What All events holds for a dock, for the chapters that stage events: the model is built as its
## controller builds it, every line chosen in turn so each one's right-hand side is read.

const Model := preload("res://src/scripts/ui/hud/EventLogModel.gd")


static func open(h, dock: EventDockPanel) -> void:
	h._hud.set_event_dock(dock)
	h._hud._eventlog.open()
	await h._settle()


static func close(h) -> void:
	h._hud.close_listing()
	await h._settle()


static func _build(dock: EventDockPanel, chosen: String) -> Model:
	var ctx := Model.Context.new()
	ctx.words = dock.words
	ctx.links_of = dock.links_of
	ctx.all = dock.events()
	return Model.build(dock.visible_events(), ctx, chosen)


static func lines(dock: EventDockPanel) -> Array:
	var out: Array = []
	for turn: Model.Turn in _build(dock, "").turns:
		out.append_array(turn.lines)
	return out


static func details(dock: EventDockPanel) -> Array:
	return lines(dock).map(func(line: Model.Line) -> Model.Detail: return _build(dock, line.key).detail)


## Every string it can draw for the events the dock's settings let through.
static func words(dock: EventDockPanel) -> Array[String]:
	var out: Array[String] = []
	for line: Model.Line in lines(dock):
		out.append(line.text)
	for detail: Model.Detail in details(dock):
		for row: Model.Row in detail.rows:
			out.append_array([row.text, row.detail, row.band])
		for share: Model.Share in detail.shares:
			out.append_array([share.name, share.words])
		for chart: Model.Chart in detail.charts:
			out.append(chart.title)
	return out


## The row that says what the event labelled `label` (as the sim sent it) says, `null` when none does.
static func row_of(dock: EventDockPanel, label: String) -> Model.Row:
	for detail: Model.Detail in details(dock):
		for row: Model.Row in detail.rows:
			if String(row.event["label"]) == label:
				return row
	return null


## The ink its line wears, `absent` when no line holds it.
static func ink_of(dock: EventDockPanel, label: String, absent: Color) -> Color:
	for line: Model.Line in lines(dock):
		if line.events.any(func(event: Dictionary) -> bool: return String(event["label"]) == label):
			if line.tone == LookStyle.Tone.DANGER:
				return LookStyle.DANGER
			return LookStyle.QUIET if line.tone == LookStyle.Tone.QUIET else LookStyle.INK
	return absent


static func links(dock: EventDockPanel, kind: String) -> Array:
	var out: Array = []
	for detail: Model.Detail in details(dock):
		for row: Model.Row in detail.rows:
			out.append_array(row.links.filter(func(link: EventLinks.Link) -> bool: return link.kind == kind))
	return out
