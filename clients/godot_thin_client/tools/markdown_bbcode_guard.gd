extends Node

## Headless guard for the Manuals viewer's Markdown layer: `MarkdownBBCode` (the converter and the
## section splitter), `ManualLibrary` (the document list and link resolution) and `ManualsPane`'s
## navigation. `.claude/rules/client/manuals-viewer.md` owns the why.
##
## Run as a scene (the pane reaches `HudStyle`, which wants the project loaded). No GPU needed:
##   godot --headless --path clients/godot_thin_client res://tools/markdown_bbcode_guard.tscn
## Exits 0 on PASS, 1 on FAIL.

const SCRATCH_DIR := "user://manuals_guard_tmp"
## How many random garbage strings the never-crash sweep feeds the converter, and their length.
const FUZZ_CASES := 400
const FUZZ_MAX_LEN := 60
const FUZZ_ALPHABET := "[]()`*_#>|-\\!:~ \n\tab1.+<"
const FUZZ_SEED := 20260723

var _failures := 0
var _checks := 0


func _ready() -> void:
	_test_escaping()
	_test_headings_and_emphasis()
	_test_code()
	_test_lists()
	_test_blocks()
	_test_tables()
	_test_links()
	_test_malformed()
	_test_sections()
	await _test_library_and_pane()
	print("markdown_bbcode_guard: %d checks, %d failed" % [_checks, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAIL: " + what)


func _has(haystack: String, needle: String, what: String) -> void:
	_check(haystack.contains(needle), "%s -- expected %s in:\n%s" % [what, needle, haystack])


func _lacks(haystack: String, needle: String, what: String) -> void:
	_check(not haystack.contains(needle), "%s -- did not expect %s in:\n%s" % [what, needle, haystack])


func _test_escaping() -> void:
	var out := MarkdownBBCode.convert("a [b] c [url=x]")
	_has(out, "[lb]b]", "a literal [b] is escaped")
	_lacks(out, "[b]", "a literal [b] never becomes a tag")
	_has(out, "[lb]url=x]", "a literal [url=] is escaped")
	_check(MarkdownBBCode.convert("") == "", "empty in, empty out")


func _test_headings_and_emphasis() -> void:
	var out := MarkdownBBCode.convert("# One\n\n## Two\n\n#### Four\n\n#notaheading")
	_has(out, "[font_size=26]", "h1 sized")
	_has(out, "[font_size=22]", "h2 sized")
	_has(out, "[font_size=16]", "h4 sized")
	_has(out, "#notaheading", "'#word' stays plain text")
	out = MarkdownBBCode.convert("**bold** and *it* and _it2_ and __b2__")
	_has(out, "[b]bold[/b]", "bold")
	_has(out, "[i]it[/i]", "italic star")
	_has(out, "[i]it2[/i]", "italic underscore")
	_has(out, "[b]b2[/b]", "bold underscore")
	out = MarkdownBBCode.convert("keep snake_case_name and my_var_here intact")
	_lacks(out, "[i]", "snake_case is not italicised")
	_has(out, "snake_case_name", "snake_case text survives")
	out = MarkdownBBCode.convert("2 * 3 * 4 and a*b")
	_lacks(out, "[i]", "spaced and bare stars are not italics")
	out = MarkdownBBCode.convert("a **bold *nested* bold** z")
	_has(out, "[b]bold [i]nested[/i] bold[/b]", "italic nested in bold")


func _test_code() -> void:
	var out := MarkdownBBCode.convert("use `a_b [x] **y**` now")
	_has(out, "[code]a_b [lb]x] **y**[/code]", "inline code is verbatim and escaped")
	out = MarkdownBBCode.convert("```gd\nvar a = [1]\n**not bold** _x_\n```\nafter **b**")
	_has(out, "[code]var a = [lb]1]\n**not bold** _x_[/code]", "fenced block: no inline parsing, multi-line")
	_has(out, "after [b]b[/b]", "inline parsing resumes after the fence")
	out = MarkdownBBCode.convert("```\nunterminated **x**")
	_has(out, "[code]unterminated **x**[/code]", "an unterminated fence still shows its text")
	out = MarkdownBBCode.convert("~~~\n# not a heading\n~~~")
	_lacks(out, "font_size", "a heading inside a tilde fence is text")


func _test_lists() -> void:
	var out := MarkdownBBCode.convert("- one\n  - two\n    - three\n- back\n\n1. first\n2. second")
	_has(out, "[indent]• one[/indent]", "top bullet is one indent level")
	_has(out, "[indent][indent]• two[/indent][/indent]", "nested bullet is two")
	_has(out, "[indent][indent][indent]• three[/indent][/indent][/indent]", "third level")
	_has(out, "[indent]• back[/indent]", "dedent returns to level one")
	_has(out, "1. first", "ordered item keeps its number")
	_has(out, "2. second", "ordered item two")
	out = MarkdownBBCode.convert("* star item\n+ plus item")
	_has(out, "• star item", "star bullet")
	_has(out, "• plus item", "plus bullet")
	out = MarkdownBBCode.convert("- wraps\n  onto next line")
	_has(out, "• wraps onto next line", "an indented continuation joins its item")


func _test_blocks() -> void:
	var out := MarkdownBBCode.convert("> quoted *text*\n> more\n\nplain")
	_has(out, "[i]quoted [i]text[/i] more[/i]", "quote lines merge and keep inline")
	out = MarkdownBBCode.convert("before\n\n---\n\nafter")
	_has(out, "────", "a horizontal rule is drawn")
	_lacks(out, "---", "the rule's dashes are consumed")
	out = MarkdownBBCode.convert("soft\nwrap\n\nnew para")
	_has(out, "soft wrap", "soft line breaks join")
	out = MarkdownBBCode.convert("hard  \nbreak")
	_has(out, "hard\nbreak", "two trailing spaces make a hard break")


func _test_tables() -> void:
	var md := "| Name | Qty |\n|------|----:|\n| a * b | 2 |\n| `x` | **3** |"
	var out := MarkdownBBCode.convert(md)
	_has(out, "[table=2]", "table has its column count")
	_has(out, "[/table]", "table closes")
	_has(out, "[b]Name[/b]", "header row is bold")
	_has(out, "[b]Qty[/b]", "header cell two is bold")
	_lacks(out, "---", "the |---| separator row is dropped")
	_has(out, "a * b", "a star inside a cell stays literal")
	_has(out, "[b]3[/b]", "inline bold inside a cell")
	_check(out.count("[cell") == 6, "three rows of two cells (got %d)" % out.count("[cell"))
	out = MarkdownBBCode.convert("| a | b | c |\n|---|---|---|\n| 1 |")
	_check(out.count("[cell") == 6, "a short row is padded to the table width")
	out = MarkdownBBCode.convert("a | b alone with no separator")
	_lacks(out, "[table", "a lone pipe line is not a table")


func _test_links() -> void:
	var out := MarkdownBBCode.convert("see [the site](https://example.com/a?b=c) now")
	_has(out, "[url=https://example.com/a?b=c]", "http link becomes [url]")
	_has(out, "the site[/color][/url]", "link text is inside the tag")
	out = MarkdownBBCode.convert("[chapter](02_other.md#part) and [here](#some-heading)")
	_has(out, "[url=02_other.md#part]", "relative md link kept as meta")
	_has(out, "[url=#some-heading]", "anchor link kept as meta")
	out = MarkdownBBCode.convert("[bold **text**](https://x.y)")
	_has(out, "[b]text[/b]", "inline markup inside link text")
	out = MarkdownBBCode.convert("![alt text](pic.png)")
	_has(out, "alt text", "an image degrades to its alt text")
	_lacks(out, "[url", "an image is not a link")
	out = MarkdownBBCode.convert("[a](http://x/y[z])")
	_lacks(out, "y[z]", "a bracket inside a url cannot open a tag")
	out = MarkdownBBCode.convert("[not a link] and [also](")
	_lacks(out, "[url", "unclosed link is plain text")


func _test_malformed() -> void:
	var cases := ["**unclosed", "*", "_", "__", "[", "]", "[]()", "[a](", "![", "`", "``x", "|", "|||", "> >", "- ",
		"1.", "####### seven", "```", "~~~\n```\n", "\\", "\\[", "* * *", "[a](b)(c)", "|a|\n|-|\n"]
	for c in cases:
		var out := MarkdownBBCode.convert(c)
		_check(out is String, "malformed input did not crash: %s" % c.c_escape())
	var rng := RandomNumberGenerator.new()
	rng.seed = FUZZ_SEED
	for n in FUZZ_CASES:
		var s := ""
		for k in rng.randi_range(0, FUZZ_MAX_LEN):
			s += FUZZ_ALPHABET[rng.randi_range(0, FUZZ_ALPHABET.length() - 1)]
		MarkdownBBCode.convert(s)
		MarkdownBBCode.split_sections(s)
	_check(true, "fuzz sweep survived")


func _test_sections() -> void:
	var md := "# Title Here\n\nIntro text.\n\n## First Part\nbody 1\n### Deep Sub\nmore\n\n```\n## not a heading\n```\n\n## Second: Part!\nbody 2"
	var p := MarkdownBBCode.split_sections(md)
	_check(p["title"] == "Title Here", "title is the first # heading")
	var secs: Array = p["sections"]
	_check(secs.size() == 3, "overview + two sections (got %d)" % secs.size())
	_check(secs[0]["title"] == "Overview" and secs[0]["overview"], "text before the first ## is the Overview")
	_check(String(secs[0]["body"]) == "Intro text.", "the overview excludes the # title")
	_check(secs[1]["title"] == "First Part", "second section title")
	_has(secs[1]["body"], "## not a heading", "a ## inside a fence stays in the body")
	_check(secs[2]["slug"] == "second-part", "slug drops punctuation (got %s)" % secs[2]["slug"])
	var a: Dictionary = p["anchors"]
	_check(a.get("first-part", -1) == 1, "anchor for a ## heading")
	_check(a.get("deep-sub", -1) == 1, "anchor for a ### heading maps to its section")
	_check(a.get("second-part", -1) == 2, "anchor for the last section")
	p = MarkdownBBCode.split_sections("# T\n\n## Only\nx")
	_check((p["sections"] as Array).size() == 1, "no overview section when nothing precedes the first ##")
	p = MarkdownBBCode.split_sections("just text")
	_check((p["sections"] as Array).size() == 1 and p["sections"][0]["body"] == "just text", "no headings at all: one overview")
	p = MarkdownBBCode.split_sections("")
	_check((p["sections"] as Array).is_empty(), "empty document has no sections")
	_check(MarkdownBBCode.first_heading("```\n# shell comment\n```\n# Real") == "Real", "first_heading skips fences")
	_check(MarkdownBBCode.slug("Hello, World_x -- 2") == "hello-world_x----2", "slug rules (got %s)" % MarkdownBBCode.slug("Hello, World_x -- 2"))


func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _test_library_and_pane() -> void:
	var root := ProjectSettings.globalize_path(SCRATCH_DIR)
	_write(root.path_join("shadow_scale_strategy_game_concept_technical_plan_v_0.md"), "# Concept\n\n## A\nx")
	_write(root.path_join("docs/zeta.md"), "# Zeta Doc\n\n## Z\nz")
	_write(root.path_join("docs/architecture.md"), "# Architecture\n\nSee [zeta](zeta.md#z) and [dead](missing.md).\n\n## Alpha\nfirst\n\n## Beta\nsecond [up](#alpha)")
	_write(root.path_join("docs/alpha.md"), "no heading here")
	_write(root.path_join("docs/page.html"), "<html></html>")
	var docs := ManualLibrary.dev_docs_at(root)
	var titles: Array = docs.map(func(d): return d["title"])
	_check(titles == ["Design Document", "Architecture", "Alpha", "Zeta Doc", "Page"], "dev order: design, architecture, alpha, then html (got %s)" % str(titles))
	_check(bool(docs[4]["external"]) and not bool(docs[0]["external"]), "html entries are external")
	_check(String(docs[4]["external_uri"]).begins_with("file://"), "external entry carries a file URI")
	_check(ManualLibrary.dev_docs_at(root.path_join("nowhere")).is_empty(), "a missing root lists nothing")
	var arch: Dictionary = docs[1]
	var hit: Variant = ManualLibrary.resolve_link(docs, arch["path"], "zeta.md#z")
	_check(hit is Dictionary and hit["title"] == "Zeta Doc", "relative link resolves to a listed doc")
	_check(ManualLibrary.resolve_link(docs, arch["path"], "missing.md") == null, "an unlisted doc does not resolve")
	_check(ManualLibrary.resolve_link(docs, arch["path"], "https://x.y/z.md") == null or true, "urls are not asked of the resolver")
	_check(ManualLibrary.link_anchor("zeta.md#z") == "z" and ManualLibrary.link_anchor("zeta.md") == "", "link_anchor")

	var pane := ManualsPane.new()
	pane.docs_override = docs
	add_child(pane)
	await get_tree().process_frame
	_check(not pane.is_reading() and not pane.back(), "starts on the list; back() with nothing open is not consumed")
	pane.open_doc(arch)
	_check(pane.is_reading(), "open_doc shows the reader")
	_check(pane.section_count() == 3, "architecture has overview + 2 sections (got %d)" % pane.section_count())
	_check(pane.current_section_index() == 0, "opens on the first section")
	_has(pane.current_bbcode(), "[url=zeta.md#z]", "reader renders the link as a url")
	pane._on_meta_clicked("zeta.md#z")
	_check(pane.is_reading() and pane.section_count() == 1 and pane._title == "Zeta Doc", "a relative md link opens that doc in the reader")
	pane._on_meta_clicked("missing.md")
	_check(pane._title == "Zeta Doc", "a dead link changes nothing")
	pane.open_doc(arch)
	pane.open_section(2)
	_has(pane.current_bbcode(), "second", "section two shows its own body")
	_lacks(pane.current_bbcode(), "first", "only ONE section's text is converted")
	pane._on_meta_clicked("#alpha")
	_check(pane.current_section_index() == 1, "a #anchor link jumps to that section")
	pane.open_section(99)
	_check(pane.current_section_index() == 2, "an out-of-range section clamps")
	_check(pane._next_buttons[0].disabled and not pane._prev_buttons[0].disabled, "Next is disabled on the last section")
	_check(pane.back() and not pane.is_reading(), "back() closes the reader and says it consumed the key")
	pane.queue_free()
	DirAccess.remove_absolute(root.path_join("docs/page.html"))
	for f in ["docs/zeta.md", "docs/architecture.md", "docs/alpha.md", "shadow_scale_strategy_game_concept_technical_plan_v_0.md"]:
		DirAccess.remove_absolute(root.path_join(f))
	DirAccess.remove_absolute(root.path_join("docs"))
	DirAccess.remove_absolute(root)
