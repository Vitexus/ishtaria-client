extends SceneTree
## The model packs of the browser build: what a manifest may hold, how models are found by name and what is missing.
## Headless: `make test-asset-packs`.

const PACKS := preload("res://scripts/asset_packs.gd")
var _failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(condition: bool, label: String) -> void:
	if not condition:
		_failures += 1
		printerr("FAIL: ", label)

func _manifest(entry: Dictionary, pack_id := "flora_palm") -> String:
	return JSON.stringify({"version": 2, "packs": {pack_id: entry}})

func _run() -> void:
	var hash := "ab".repeat(32)
	var model := "res://assets/zeroad/flora/palm_date_a.glb"
	var good := {"file": "packs/flora_palm.pck", "bytes": 1000, "sha256": hash, "models": [model]}
	var parsed: Dictionary = PACKS.parse_manifest(_manifest(good))
	_check(parsed.size() == 1 and parsed.flora_palm.path == "user://packs/flora_palm-abababababab.pck", "a valid pack is accepted and cached under a name with its hash")
	_check(PACKS.parse_manifest("not json").is_empty(), "garbage gives no packs")
	_check(PACKS.parse_manifest(JSON.stringify({"version": 1, "packs": {}})).is_empty(), "another version is refused")
	var variants: Array[Dictionary] = []
	for change: Dictionary in [{"file": "../x.pck"}, {"file": "packs/../x.pck"}, {"file": "x.pck"}, {"file": "packs/x.exe"}, {"bytes": 0}, {"bytes": 999999999},
			{"bytes": 10.5}, {"sha256": "abc"}, {"sha256": "zz".repeat(32)}, {"models": []}, {"models": ["res://project.godot"]},
			{"models": ["res://assets/zeroad/flora/../../../x.glb"]}, {"models": ["res://assets/kenney/x.glb"]}]:
		var entry := good.duplicate(true)
		entry.merge(change, true)
		variants.append(entry)
	for entry in variants:
		_check(PACKS.parse_manifest(_manifest(entry)).is_empty(), "a bad entry is dropped: %s" % JSON.stringify(entry))
	_check(PACKS.parse_manifest(_manifest(good, "../evil")).is_empty(), "a pack name that is not a plain file name is dropped")

	var packs: Node = PACKS.new()
	root.add_child(packs)
	_check(not packs.is_missing(model) and packs.missing([model]).is_empty(), "before a manifest nothing is missing (a desktop build)")
	packs._load_manifest(_manifest(good))
	_check(packs.manifest_ready and packs.knows(model), "the manifest tells which models the packs hold")
	_check(packs.resolve_name("palm_date_a") == model and packs.resolve_name("nothing").is_empty(), "a model is found by its plain name")
	var tree := "res://assets/quaternius/trees/Models/tree_3.glb"
	var tower := "res://assets/quaternius/buildings/Models/watch_tower.glb"
	packs._load_manifest(JSON.stringify({"version": 2, "packs": {
		"flora_palm": good, "q_trees_tree_3": {"file": "packs/q_trees_tree_3.pck", "bytes": 10, "sha256": hash, "models": [tree]},
		"q_buildings_watch_tower": {"file": "packs/q_buildings_watch_tower.pck", "bytes": 10, "sha256": hash, "models": [tower]}}}))
	_check(packs.quaternius_prop("watch_tower") == tower and packs.quaternius_prop("tree_3") == "" and packs.quaternius_prop("nothing").is_empty(), "a Quaternius prop is found in its own folder or among the buildings")
	_check(packs.knows(tree) and packs.resolve_name("tree_3").is_empty(), "Quaternius models are not found by the plain name of 0 A.D. ones")
	_check(packs.is_missing(model) and packs.missing([model, "res://x.glb", model]) == [model], "an unmounted model is missing, an unknown path is not, no duplicates")
	_check(packs.progress_of([model]) == 0.0 and packs.progress_of(["res://x.glb"]) == 1.0, "progress is the share of the bytes; nothing to wait for is done")
	_check(not packs.all_failed([model]), "a pack that was not tried has not failed")
	print("asset packs: ", "FAILED (%d)" % _failures if _failures > 0 else "ok")
	quit(1 if _failures > 0 else 0)
