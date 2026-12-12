extends RefCounted
class_name ManualLibrary

## **Which documents the Manuals pane can show, and how to read one** (`.claude/rules/client/manuals-viewer.md`).
##
## Two tiers with different lifetimes, and the split is the whole design:
##   - the PLAYER MANUAL, `res://manual/*.md` -- ships in every export (`export_presets.cfg`'s
##     `include_filter`), always listed;
##   - the DEVELOPER DOCS, the design document and `docs/` of the repo this client was run from --
##     present only when that repo is on disk, so the group silently disappears in a shipped build.
##
## All static and stateless. An entry is `{id, group, title, path, external, source}`: `id` is the
## path (unique across groups), `external` marks an entry that opens in the browser instead of
## rendering, `source` is `"player"` or `"dev"`.

const GROUP_PLAYER := "Player Manual"
const GROUP_DEV := "Developer Docs"
const SOURCE_PLAYER := "player"
const SOURCE_DEV := "dev"

const MANUAL_DIR := "res://manual"
## The repo root relative to the Godot project (`clients/godot_thin_client/`).
const REPO_ROOT_FROM_PROJECT := "../../"
const DOCS_DIR := "docs"
const DESIGN_DOC_FILE := "shadow_scale_strategy_game_concept_technical_plan_v_0.md"
const DESIGN_DOC_TITLE := "Design Document"
const ARCHITECTURE_FILE := "architecture.md"
const MARKDOWN_EXT := "md"
const HTML_EXT := "html"
const FILE_URI_PREFIX := "file://"


## The repo root on disk when this client runs from a checkout, else `""`. `docs/` existing is the
## test -- an export has no such directory beside it, and then the Developer group must not appear.
static func repo_root() -> String:
	var root := ProjectSettings.globalize_path("res://").path_join(REPO_ROOT_FROM_PROJECT).simplify_path()
	if DirAccess.dir_exists_absolute(root.path_join(DOCS_DIR)):
		return root
	return ""


## The player manual, ordered by filename (`NN_slug.md`). Title is the first `# ` heading, else the
## filename without its number and extension.
static func player_docs() -> Array:
	return _docs_in(MANUAL_DIR, GROUP_PLAYER, SOURCE_PLAYER)


## The developer docs, or `[]` when the repo is not on disk. The design document, then
## `architecture.md`, then the rest of `docs/*.md` alphabetically, then `docs/*.html` (external).
static func dev_docs() -> Array:
	var root := repo_root()
	if root == "":
		return []
	return dev_docs_at(root)


## `dev_docs` for an explicit root -- the seam the headless test drives with a fixture tree.
static func dev_docs_at(root: String) -> Array:
	var out: Array = []
	var design := root.path_join(DESIGN_DOC_FILE)
	if FileAccess.file_exists(design):
		out.append(_entry(design, GROUP_DEV, SOURCE_DEV, DESIGN_DOC_TITLE, false))
	var docs_dir := root.path_join(DOCS_DIR)
	var md_files := _sorted_files(docs_dir, MARKDOWN_EXT)
	if md_files.has(ARCHITECTURE_FILE):
		md_files.erase(ARCHITECTURE_FILE)
		md_files.insert(0, ARCHITECTURE_FILE)
	for f in md_files:
		var path := docs_dir.path_join(f)
		out.append(_entry(path, GROUP_DEV, SOURCE_DEV, "", false))
	for f in _sorted_files(docs_dir, HTML_EXT):
		out.append(_entry(docs_dir.path_join(f), GROUP_DEV, SOURCE_DEV, _humanize(f), true))
	return out


## Everything, player group first. Each entry also carries `external_uri` when it opens in a browser.
static func all_docs() -> Array:
	return player_docs() + dev_docs()


## The file's text, or `""` if it cannot be read (the viewer then says so; it never throws).
static func read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	return f.get_as_text()


## Resolve a Markdown link target, written in the document `from_path`, to one of `docs`'s entries.
## Matches the normalised path first, then falls back to a unique basename, so `../architecture.md`
## and a bare `architecture.md` both land. `null` when nothing in the list matches.
static func resolve_link(docs: Array, from_path: String, target: String) -> Variant:
	var clean := target
	var hash_at := clean.find("#")
	if hash_at >= 0:
		clean = clean.substr(0, hash_at)
	if clean == "" or clean.get_extension().to_lower() != MARKDOWN_EXT:
		return null
	var joined := from_path.get_base_dir().path_join(clean).simplify_path()
	for d in docs:
		if String(d["path"]).simplify_path() == joined:
			return d
	var base := clean.get_file()
	var hit: Variant = null
	for d in docs:
		if String(d["path"]).get_file() == base:
			if hit != null:
				return null   # ambiguous basename: refuse rather than guess
			hit = d
	return hit


## The anchor part of a link (`doc.md#slug` -> `slug`), `""` if none.
static func link_anchor(target: String) -> String:
	var hash_at := target.find("#")
	return target.substr(hash_at + 1) if hash_at >= 0 else ""


# ---- internals ---------------------------------------------------------------------------------

static func _docs_in(dir_path: String, group: String, source: String) -> Array:
	var out: Array = []
	for f in _sorted_files(dir_path, MARKDOWN_EXT):
		out.append(_entry(dir_path.path_join(f), group, source, "", false))
	return out


## File names (not paths) in `dir_path` with `ext`, sorted. `DirAccess` listing works inside an
## exported .pck as well as on disk; an unreadable directory is simply empty.
static func _sorted_files(dir_path: String, ext: String) -> PackedStringArray:
	var out := PackedStringArray()
	var d := DirAccess.open(dir_path)
	if d == null:
		return out
	for f in d.get_files():
		# A pck may list a remapped/".import" artifact beside a resource; only the real extension counts.
		if f.get_extension().to_lower() == ext:
			out.append(f)
	out.sort()
	return out


static func _entry(path: String, group: String, source: String, forced_title: String, external: bool) -> Dictionary:
	var title := forced_title
	if title == "" and not external:
		title = MarkdownBBCode.first_heading(read_text(path))
	if title == "":
		title = _humanize(path.get_file())
	var entry := {
		"id": path, "group": group, "source": source, "title": title,
		"path": path, "external": external,
	}
	if external:
		# `file:///home/..` on POSIX, `file:///C:/..` on Windows -- the third slash is the root's.
		entry["external_uri"] = FILE_URI_PREFIX + ("" if path.begins_with("/") else "/") + path
	return entry


## `01_getting_started.md` -> `Getting started`; `plan_foo_bar.md` -> `Plan foo bar`.
static func _humanize(file_name: String) -> String:
	var base := file_name.get_basename()
	var k := 0
	while k < base.length() and base[k] >= "0" and base[k] <= "9":
		k += 1
	if k > 0 and k < base.length() and base[k] == "_":
		base = base.substr(k + 1)
	base = base.replace("_", " ").replace("-", " ").strip_edges()
	return base.substr(0, 1).to_upper() + base.substr(1) if base != "" else file_name
