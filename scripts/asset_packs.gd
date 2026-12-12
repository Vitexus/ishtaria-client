extends Node
## Model packs of the browser build, downloaded by need. The page starts from a small `index.pck`; each 0 A.D. or Quaternius model
## (tree, animal, fish, building, bridge) is a pack of its own, listed in `asset-packs.json` next to the page (file, size, SHA-256, the resources it holds;
## made by `tools/web-packs.sh`). The game asks for the models of the place the player stands at (priority `URGENT`: the first scene
## waits for them), of the places he is going to (`NEAR`, from the quest markers) and, when nothing else is wanted, of everything
## else (`BACKGROUND`). A pack is kept in the browser's storage as `user://packs/<pack_id>-<hash>.pck`, so the next visit downloads
## nothing, and is mounted with `ProjectSettings.load_resource_pack`. A desktop build has all models in its one package: the
## manifest is never fetched and nothing is ever missing there.

## A pack was mounted (its id).
signal mounted(pack_name: String)
## A pack could not be downloaded after the retries; it is tried again when it is asked for again.
signal failed(pack_name: String)
## The manifest was read: the models of the packs are known (the scene catalogue is read then).
signal manifest_loaded

enum { URGENT, NEAR, BACKGROUND }

const MANIFEST_NAME := "asset-packs.json"
const PACKS_DIR := "user://packs"
const MAX_PACK_BYTES := 268435456
const MAX_PACKS := 1024
const MAX_PARALLEL := 3
const MAX_ATTEMPTS := 3
const RETRY_SECONDS := 2.0
const PACK_FILE := "^packs/[A-Za-z0-9_.-]{1,80}\\.pck$"
const MODEL_PATH := "^res://assets/(zeroad/(bridges|fauna|flora|structures)|quaternius/(nature|trees|animated-animal-pack|animated-fish-bundle|buildings|willow|farm-animals)/Models)/[A-Za-z0-9_.-]{1,80}\\.glb$"

var base_url := ""
var manifest_ready := false
var _packs: Dictionary = {}
## Resource path -> pack, and plain model name (`palm_date_a`) -> resource path.
var _index: Dictionary = {}
var _names: Dictionary = {}
var _queue: Array[String] = []
var _active: Dictionary = {}
var _fetching_manifest := false

## A pack is wanted at the lowest priority number asked for so far.
func _priority_of(pack_id: String) -> int:
	return _packs[pack_id].priority

func start() -> void:
	if manifest_ready or _fetching_manifest or not OS.has_feature("web"):
		return
	if base_url.is_empty():
		base_url = page_base_url()
	_fetching_manifest = true
	var request := HTTPRequest.new()
	request.timeout = 15.0
	add_child(request)
	request.request_completed.connect(_on_manifest.bind(request))
	if request.request(base_url + MANIFEST_NAME) != OK:
		request.queue_free()
		_fetching_manifest = false

## Where the packs of the page lie: the directory of the page itself.
static func page_base_url() -> String:
	if OS.has_feature("web") and ClassDB.class_exists("JavaScriptBridge"):
		var value: Variant = JavaScriptBridge.eval("new URL('.', document.baseURI).href")
		if value is String:
			return value
	return ""

## The packs of a manifest that are valid: a plain file pack_id under packs/, a plausible size, a SHA-256 and models of the
## 0 A.D. folders. Anything else is dropped.
static func parse_manifest(text: String) -> Dictionary:
	var result := {}
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary or parsed.get("version") != 2 or not parsed.get("packs") is Dictionary or parsed.packs.size() > MAX_PACKS:
		return result
	var file_check := RegEx.create_from_string(PACK_FILE)
	var model_check := RegEx.create_from_string(MODEL_PATH)
	for pack_id: Variant in parsed.packs:
		var entry: Variant = parsed.packs[pack_id]
		if not pack_id is String or pack_id.is_empty() or pack_id.length() > 80 or not pack_id.is_valid_filename() or not entry is Dictionary:
			continue
		var file: Variant = entry.get("file")
		var size: Variant = entry.get("bytes")
		var hash: Variant = entry.get("sha256")
		var models: Variant = entry.get("models")
		if not file is String or file_check.search(file) == null:
			continue
		if not (size is float or size is int) or size <= 0 or size > MAX_PACK_BYTES or float(int(size)) != float(size):
			continue
		if not hash is String or hash.length() != 64 or not hash.is_valid_hex_number(false):
			continue
		if not models is Array or models.is_empty() or models.size() > 8:
			continue
		var valid := true
		for model: Variant in models:
			valid = valid and model is String and model_check.search(model) != null
		if valid:
			result[pack_id] = {"file": file, "bytes": int(size), "sha256": hash.to_lower(), "models": models.duplicate(),
				"path": "%s/%s-%s.pck" % [PACKS_DIR, pack_id, hash.substr(0, 12).to_lower()]}
	return result

func _on_manifest(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, request: HTTPRequest) -> void:
	request.queue_free()
	_fetching_manifest = false
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	_load_manifest(body.get_string_from_utf8())

## Takes a manifest (also from tests): the index of models, and every pack already in the browser's storage is mounted.
func _load_manifest(text: String) -> void:
	var parsed := parse_manifest(text)
	if parsed.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(PACKS_DIR)
	_packs.clear()
	_index.clear()
	_names.clear()
	for pack_id: String in parsed:
		var entry: Dictionary = parsed[pack_id]
		entry.state = "idle"
		entry.priority = BACKGROUND
		entry.attempts = 0
		entry.done_bytes = 0
		_packs[pack_id] = entry
		for model: String in entry.models:
			_index[model] = pack_id
			if model.begins_with("res://assets/zeroad/"):
				_names[model.get_file().get_basename()] = model
	manifest_ready = true
	manifest_loaded.emit()
	for pack_id: String in _packs:
		var entry: Dictionary = _packs[pack_id]
		if FileAccess.file_exists(entry.path) and _file_size(entry.path) == entry.bytes:
			_mount(pack_id)
	_forget_old_versions()
	_pump()

## True when the path is a model of a pack that is not mounted yet.
func is_missing(path: String) -> bool:
	return _index.has(path) and _packs[_index[path]].state != "mounted"

## Whether a path belongs to a pack of the manifest at all (mounted or not).
func knows(path: String) -> bool:
	return _index.has(path)

## Resource path of a 0 A.D. model by its plain pack_id (`palm_date_a`), or an empty string.
func resolve_name(model_name: String) -> String:
	return _names.get(model_name, "")

## Resource path of a Quaternius prop (`quaternius.<name>` of a generated place): a model of its own folder or one of the buildings.
func quaternius_prop(prop_name: String) -> String:
	for candidate in ["res://assets/quaternius/%s/Models/%s.glb" % [prop_name, prop_name], "res://assets/quaternius/buildings/Models/%s.glb" % prop_name]:
		if _index.has(candidate):
			return candidate
	return ""

## The resources of `paths` whose packs are not mounted.
func missing(paths: Array) -> Array[String]:
	var list: Array[String] = []
	for path: Variant in paths:
		if path is String and is_missing(path) and not path in list:
			list.append(path)
	return list

## True when every one of the paths has a pack that failed for good (it is tried again by the next `request`).
func all_failed(paths: Array) -> bool:
	for path: Variant in paths:
		if not path is String or not _index.has(path) or _packs[_index[path]].state != "failed":
			return false
	return true

## Asks for the packs of `paths` at `priority` (URGENT, NEAR or BACKGROUND); a pack already asked for at a lower number keeps it.
func request(paths: Array, priority: int) -> void:
	for path: Variant in paths:
		if not path is String or not _index.has(path):
			continue
		var pack_id: String = _index[path]
		var entry: Dictionary = _packs[pack_id]
		if entry.state == "mounted":
			continue
		if entry.state == "failed":
			entry.state = "idle"
			entry.attempts = 0
		entry.priority = mini(entry.priority, priority)
		if entry.state == "idle":
			entry.state = "queued"
			_queue.append(pack_id)
	_pump()

## Asks for everything that is not there yet, when nothing more urgent waits.
func request_all(priority: int = BACKGROUND) -> void:
	request(_index.keys(), priority)

## Share (0 to 1) of the bytes of the packs of `paths` that has arrived; 1 when there is nothing to wait for.
func progress_of(paths: Array) -> float:
	var total := 0
	var have := 0
	var seen := {}
	for path: Variant in paths:
		if not path is String or not _index.has(path) or seen.has(_index[path]):
			continue
		seen[_index[path]] = true
		var entry: Dictionary = _packs[_index[path]]
		total += entry.bytes
		have += entry.bytes if entry.state == "mounted" else entry.done_bytes
	return 1.0 if total <= 0 else clampf(float(have) / float(total), 0.0, 1.0)

## True when something is queued or being downloaded.
func is_busy() -> bool:
	return not _queue.is_empty() or not _active.is_empty()

func _pump() -> void:
	while _active.size() < MAX_PARALLEL and not _queue.is_empty():
		var best := 0
		for index in _queue.size():
			if _priority_of(_queue[index]) < _priority_of(_queue[best]):
				best = index
		var pack_id: String = _queue[best]
		_queue.remove_at(best)
		_download(pack_id)

func _download(pack_id: String) -> void:
	var entry: Dictionary = _packs[pack_id]
	entry.state = "loading"
	entry.done_bytes = 0
	var request := HTTPRequest.new()
	request.download_file = entry.path + ".part"
	add_child(request)
	_active[pack_id] = request
	request.request_completed.connect(_on_downloaded.bind(pack_id, request))
	if request.request(base_url + entry.file) != OK:
		_active.erase(pack_id)
		request.queue_free()
		_retry_or_fail(pack_id)

func _on_downloaded(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray, pack_id: String, request: HTTPRequest) -> void:
	_active.erase(pack_id)
	request.queue_free()
	var entry: Dictionary = _packs[pack_id]
	var part: String = entry.path + ".part"
	var good: bool = result == HTTPRequest.RESULT_SUCCESS and code == 200 and _file_size(part) == entry.bytes and FileAccess.get_sha256(part) == entry.sha256
	if good and DirAccess.rename_absolute(part, entry.path) == OK and _mount(pack_id):
		_pump()
		return
	DirAccess.remove_absolute(part)
	DirAccess.remove_absolute(entry.path)
	_retry_or_fail(pack_id)

func _mount(pack_id: String) -> bool:
	var entry: Dictionary = _packs[pack_id]
	if not ProjectSettings.load_resource_pack(entry.path, true):
		return false
	entry.state = "mounted"
	entry.done_bytes = entry.bytes
	mounted.emit(pack_id)
	return true

func _retry_or_fail(pack_id: String) -> void:
	var entry: Dictionary = _packs[pack_id]
	entry.attempts += 1
	if entry.attempts >= MAX_ATTEMPTS:
		entry.state = "failed"
		failed.emit(pack_id)
		_pump()
		return
	entry.state = "idle"
	await get_tree().create_timer(RETRY_SECONDS).timeout
	if entry.state == "idle":
		entry.state = "queued"
		_queue.append(pack_id)
	_pump()

## Packs of an older build (another hash) are no use any more; they would only fill the browser's storage.
func _forget_old_versions() -> void:
	var directory := DirAccess.open(PACKS_DIR)
	if directory == null:
		return
	var keep := {}
	for pack_id: String in _packs:
		keep[_packs[pack_id].path.get_file()] = true
	for entry in directory.get_files():
		if not keep.has(entry):
			directory.remove(entry)

func _process(_delta: float) -> void:
	for pack_id: String in _active:
		_packs[pack_id].done_bytes = mini((_active[pack_id] as HTTPRequest).get_downloaded_bytes(), _packs[pack_id].bytes)

static func _file_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	var length := file.get_length()
	file.close()
	return length
