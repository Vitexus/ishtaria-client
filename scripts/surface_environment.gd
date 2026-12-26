extends Node3D

signal objects_failed(message: String)
## The characters were replaced (loaded or cleared); the minimap lists them again.
signal npcs_changed
## The props of the region changed (loaded, cleared or a datadisk model arrived); the minimap
## draws their roads and buildings again.
signal props_changed
## The baked water picture changed (a new region was shown or the world was cleared).
signal water_changed

const RADIUS := 6371.0
const BIOMES := ["ocean", "lake", "river", "beach", "grassland", "forest", "mountain", "snow"]
const MAX_OBJECTS := 512
## How often the routes of walking animals are asked for again; a route covers a minute at least.
const ANIMAL_REFRESH_S := 30.0
const MAX_WAYPOINTS := 40
const PORTAL_MODEL := "res://assets/kenney/survival-kit/Models/GLB format/structure-metal-doorway.glb"
const PORTAL_STATES := ["building", "open", "closed"]
## Scale of the gate model: the model is half a metre tall, so the portal is four metres tall.
const PORTAL_SCALE_M := 8.0
## Player death memorials (Kenney headstone / monument / mausoleum): four metres of height.
const MEMORIAL_SCALE_M := 4.0
## Default detail disk (km) without a datadisk landscape patch. Large enough to walk and to
## hide the coarse globe underfoot; small enough that the mesh stays fine (~5.5 m cells).
const DETAIL_RADIUS := 0.7
## Cap when a landscape patch (Uruk's 6 km floodplain) would otherwise demand a huge disk.
const DETAIL_RADIUS_MAX := 2.4
## Outer band (km) where the detail mesh eases toward the unpatched planet so its rim does not
## stand as a floating plateau with a hard shadow over the coarse globe.
const DETAIL_EDGE_FEATHER := 0.08
const DETAIL_SEGMENTS := 128
## Upper bound when the disk grows with a patch (keeps rebuild cost bounded).
const DETAIL_SEGMENTS_MAX := 192
## Spacing of the disk's vertices around its centre (m). The grid is dense where the player stands and wider towards
## the rim, so a canal a few metres wide is not lost between two vertices of a city's 2.4 km disk (25 m if uniform).
const DETAIL_SPACING_M := 3.5
## How far the developer flight must move before the scenery around it is fetched again (km):
## the ground follows every hundred metres, but a city is large and clearing and rebuilding it
## at the spool's top speed would only flicker.
const DEV_OBJECTS_KM := 0.3
## The same for a character on foot or in a boat. The server sends the objects that can be worked, sat on or collided with
## only for some 230 m around the point asked for, so they are fetched again well before the character gets there.
const WALK_OBJECTS_KM := 0.1
const MEMORIALS := preload("res://scripts/survival_panel.gd")
const CHARACTERS := preload("res://scripts/character_catalog.gd")
const FACE := preload("res://scripts/character_face.gd")
const MAX_NPCS := 64
## How far a character's name is drawn (metres). Names are for the people around you; beyond this
## the crowd is scenery, and drawing every name of the region turns a market into a wall of text.
const NAME_VIEW_M := 35.0
## At most this many names at once, the nearest first. A market holds dozens of characters inside
## `NAME_VIEW_M`, and their names overlap long before the distance runs out. Perspective is left to
## size them: shrinking with distance is what keeps the ones behind legible, which is why a
## `fixed_size` label (one size for all) was tried here and makes the pile worse, not better.
const NAME_SHOWN_MAX := 6
## How often that is reconsidered. A walking pace does not need it every frame, and this file
## already does plenty per frame.
const NAME_REFRESH_S := 0.25
const MAX_PROPS := 3000
## Kenney kits whose models the server's generated places are built from.
## Models with a light: where the lamp hangs (model units, scaled like the model).
const LAMP_MODELS := {"graveyard.lightpost-single": [0.0, 1.1, 0.25]}
## Gas lamps: a dim, warm, slightly flickering flame; halogen-strong lights blow out the pale gravestones.
const LAMP_RANGE_M := 7.0
## The scene is in kilometres and Godot's omni falloff is pow(distance, -attenuation) in scene units, so the
## energy is tiny: 3e-6 = intensity 3.0 at one metre (0.75 at two, 0.08 at six) with attenuation 2.
const LAMP_ENERGY := 3.0e-6
const LAMP_FLICKER := 0.07
const PROP_KITS := {"graveyard": "graveyard-kit", "town": "fantasy-town-kit", "castle": "castle-kit", "retro": "retro-fantasy-kit", "pirate": "pirate-kit", "survival": "survival-kit/Models/GLB format", "food": "food-kit/Models/GLB format", "quaternius": "", "zeroad": ""}
## What the minimap draws of the generated places: the road modules of the towns and the
## structural props (walls, roofs, stalls, fountains, towers, crypts, fences, quaternius
## buildings). Trees, graves and other small scenery stay off the map. Mirrors the models
## that `ishtaria-server/src/scenery.rs` generates.
const ROAD_MODELS := ["town.road"]
const BUILDING_KEYWORDS := ["wall", "roof", "chimney", "stall", "fountain", "tower", "crypt", "fence", "structure", "house", "barracks", "castle", "fortress", "temple"]
## The baked region picture covers this many metres around the centre when no landscape patch
## is loaded; with a patch (Uruk) it grows to the patch so the minimap can show the city and river.
const WATER_MAP_PIXELS := 256
const WATER_MAP_EXTENT_M := 420.0
const WATER_MAP_EXTENT_MAX_M := 3500.0
## Water on the minimap: the same colour the map legend shows.
## The largest side of a footprint the minimap draws as a building: a wall, a precinct, a palace court or a market is none, the map
## picture of the place shows those.
const MAP_MAX_FOOTPRINT_M := 60.0
const WATER_MAP_COLOR := Color(0.18, 0.45, 0.65, 0.92)
## Built / tilled ground from a datadisk clear mask (streets, houses, fields).
const SETTLEMENT_MAP_COLOR := Color(0.55, 0.52, 0.42, 0.75)
## NPC health / hostility bar (metres). Billboard meshes are sized in km — see `_attach_health_bar`.
const HEALTH_BAR_LENGTH_M := 0.5
const HEALTH_BAR_HEIGHT_M := 0.04
const HEALTH_BAR_ABOVE_HEAD_M := 0.20
## Share of a walking cycle a foot stands on the ground, and the poses sampled to find the stride
## (the same as the player's avatar, `character_controls.gd`).
const NPC_STANCE_SHARE := 0.6
const NPC_PACE_SAMPLES := 24

var heightmap := PackedFloat32Array():
	set(value):
		_stop_detail_work()
		heightmap = value
var heightmap_size := 0
var environment: Dictionary = {}
var catalog: Array[Dictionary] = []
var placements: Array[Dictionary] = []
## Fish circling around their place: {"node", "radius", "speed", "phase"} with the radius in model units.
var _swimmers: Array[Dictionary] = []
## Land animals walking along the waypoints the server sent: {"id", "node", "placement", "player", "route", "walking"}
## with the route as [unix milliseconds, x, y, z] in metres.
var _walkers: Array[Dictionary] = []
## Animals that have a voice (CC0 recordings in assets/cc0-sounds/animals/): model id -> sounds. One of the animals
## within CALL_RANGE_KM calls now and then, positioned at the animal (scene units are kilometres).
const CREATURE_CALLS := {
	"animal.duck": ["duck_1", "duck_2", "duck_3", "duck_4", "duck_5"],
	"animal.goose": ["goose_1", "goose_2", "goose_3", "goose_4"],
	"animal.falcon": ["falcon_1", "falcon_2"],
}
const CALL_RANGE_KM := 0.12
var creature_sounds := true
var _voiced: Array[Dictionary] = []
var _call_wait := 4.0
## Faster than this (m/s) an animal is running, not walking (a struck herbivore fleeing).
const ANIMAL_RUN_M_S := 3.0
## Server clock minus the local clock, in milliseconds.
var _clock_offset_ms := 0.0
var _animals_request: HTTPRequest
var _animals_elapsed := 0.0
var land_material: ShaderMaterial
var water_material: ShaderMaterial
var detail: Node3D
## Decorative grass tufts around the region centre (see grass_cover.gd).
var grass: Node3D
var grass_cover := preload("res://scripts/grass_cover.gd").new(self)
var objects: Node3D
var memorials: Node3D
## Characters of story datadisks, standing near the player.
var npcs: Node3D
## Buildings, fences, ships and other props of towns, graveyards and harbours.
var props: Node3D
## The vehicle a character is aboard, and where it is drawn instead of where the server announced it.
var _followed_vehicle := ""
var _followed_metres: Array = []
var _followed_heading := Vector3.ZERO
## Lamps of the generated places: warm lights (and glowing bulbs) that burn at night.
var lamps: Node3D
## Things that characters built or planted: {"node", "entry"} for each.
var placed: Node3D
var _placed_entries: Array[Dictionary] = []
## Items dropped on the ground nearby (server `loot` list).
var loot: Node3D
var _loot_entries: Array[Dictionary] = []
var _prop_entries: Array = []
var _lamp_positions: Array = []
var _night := 0.0
var _lit_materials := {}
var _lamp_time := 0.0
var _prop_scenes: Dictionary = {}
## Model footprints in model units, by scene path or datadisk media URL: the x and z extents of
## the meshes, so the minimap can draw a rectangle of the real size.
var _prop_footprints: Dictionary = {}
## Buildings that datadisks bring (`disk:<disk>:<path>`): the models fetched so far, and the
## placements waiting for a model that is still being downloaded.
var _structure_models: Dictionary = {}
var _structure_waiting: Dictionary = {}
## Footprints (model units) of the fetched datadisk buildings, by their media URL.
var _structure_footprints: Dictionary = {}
## The minimap's baked water: the picture of streams, lakes and the sea around the region's
## centre, with the tangent frame it was drawn in. Empty when the world has no region yet.
## Keys: texture (ImageTexture), centre (Vector3, world metres), tangent, forward (Vector3),
## metres_per_pixel (float).
var water_map: Dictionary = {}
## The picture of a landscape patch's place that the minimap draws (houses, streets, canals, walls), placed like `water_map`.
var patch_map: Dictionary = {}
## Turns a translation key into text (set by the game once the story is loaded).
var npc_text := Callable()
## Asks the story client for a media file (a character model); answered through `media_ready`.
var fetch_media := Callable()
var _npc_entries: Array = []
## Characters of the story that walk along the waypoints the server sent: {"id", "index" (of _npc_entries and the
## children of `npcs`), "route", "walking", "player" (the animation player of its model, or null)}.
var _npc_walkers: Array[Dictionary] = []
## Characters that walk after the player (an escorted companion), and where each is: the client walks them, the server only
## says where they start; their places are kept across the lists, which would otherwise put them somewhere new every time.
var _followers: Array[Dictionary] = []
var _follow_state: Dictionary = {}
## Where the player stands (metres from the planet's centre), set by the owner each frame.
var follow_target := Vector3.ZERO
const FOLLOW_STOP_M := 2.4
const FOLLOW_SNAP_M := 80.0
const FOLLOW_MAX_SPEED_M_S := 5.0
## Characters the player talks to: id -> {"released_at": 0 while the conversation is on, otherwise when it ended (msec), "home": the
## orientation before it}. They stand still and face the player; afterwards they go on to where they were going (see `hold_npc`).
var _held_npcs: Dictionary = {}
## A released character waits for the server's next route (it goes on from where it stood), but no longer than this.
const HOLD_RELEASE_MS := 4000
var portals: Node3D
var target := Vector3.ZERO
var server_url := ""
## Bearer token for `/world/objects` so the server can unlock Easter-egg clips; empty for guests.
var auth_token := ""
var objects_loaded := false
## The model packs of the browser build (asset_packs.gd); null in tests and where nothing is downloaded.
var packs: Node
## A `/world/objects` answer that waits for the packs of its models, and the resources it needs from them.
var _pending_objects: Variant = null
var _pending_art: Array[String] = []
var _art_check_queued := false
## The answer is drawn without the models that are still on their way; it is drawn again when more of them arrive.
var _deferred_objects: Variant = null
var _deferred_art: Array[String] = []
var _deferred_queued := false
## How many packs of the nearest models the first scene waits for, and for how long at most (seconds).
const GATE_PACKS := 8
const GATE_SECONDS := 6.0
const REDRAW_SECONDS := 4.0
## Positions (metres) whose objects were already read only to learn which models the places need, and the queue of the next ones.
var _prefetched := {}
var _prefetch_queue: Array[Array] = []
var _prefetch_request: HTTPRequest
## Soft ambient one-shots while an NPC stands (not gated by the server).
const COMMON_GESTURES := ["Point", "Sad", "Happy", "Salute"]
var _origin_metres: Array = []
## Where the player will stand (metres from the planet's centre) while the planet is still drawn from space and the render
## origin is not yet there: the first detail disk is built around it, not around the centre of the planet. A disk whose
## vertices are 6371 km from its own origin has float precision of about half a metre and, shown close up, was black polygons
## and noise until a second disk (14 s later) replaced it. Cleared when the render origin is set (`set_render_origin`).
var _landing_anchor: Array = []
## The anchor of the disk being computed.
var _building_anchor: Array = []
var _models: Dictionary = {}
var _objects_request: HTTPRequest
## Where the developer flight last fetched the scenery (unit vector), or zero before the first fetch.
var _streamed_objects := Vector3.ZERO
## Drop/pickup asked for a refresh while a region fetch was already in flight.
var _objects_refresh_pending := false
## Landscape patches of datadisk places (ADR 0013): their metadata arrives with the region,
## their 16-bit height and water grids are downloaded directly (Godot would load them as half
## floats and lose the decimetre step) and replace the base terrain inside their rectangle.
var _terrain_patches: Array = []
var _terrain_requests: Dictionary = {}
var _region_generation := 0
var _scenes: Dictionary = {}
var _detail_vertices := PackedVector3Array()
## Radius (km) and segment count of the detail disk last built; grow with landscape patches.
var _detail_radius := DETAIL_RADIUS
var _detail_segments := DETAIL_SEGMENTS
## The grid of `_detail_vertices` (centre, radius in km, segments): the disk being computed may already use another one,
## and the shown disk stays until it is replaced, so ground lookups must use the grid the vertices were built on.
var _shown_unit := Vector3.ZERO
var _shown_radius := DETAIL_RADIUS
var _shown_segments := DETAIL_SEGMENTS
## Computes the detail disk on a worker thread (the game); the tests leave it off and get the mesh at once.
var async_detail := false
var _detail_generation := 0
var _detail_pending := false
## Rows of the detail disk the worker has computed and the rows it has to (read by the main thread for the loading bar).
var _detail_rows := 0
## Bands of the grass and of the water picture finished (see `detail_fraction`); counted under the mutex.
var _detail_grass_done := 0
var _detail_grass_total := 0
var _detail_water_done := 0
var _detail_water_total := 0
## How many bands have said how much work they have, of the grass and of the water picture.
var _detail_grass_bands := 0
var _detail_water_bands := 0
var _detail_parts := 1
var _detail_mutex := Mutex.new()
## Landscape rasters being decoded on workers (their tasks, and how many have not reported back yet).
var _decode_tasks: Array = []
var _decoding := 0
## A detail disk that waits for the rest of the landscape patches' files (see `_build_detail`).
var _detail_deferred := false
## Patch files asked for in the current wait, and the rows decoded of them (counted under the mutex).
var _patch_files := 0
var _decode_done := 0
var _decode_total := 0
var _detail_rows_total := 1
var _detail_tasks: Array = []
var _detail_anchor: Array = []
var _memorial_entries: Array = []
var _portal_entries: Array = []
var _portal_request: HTTPRequest
var _memorial_request: HTTPRequest
var _memorial_elapsed := 0.0
var _name_elapsed := 0.0

func _exit_tree() -> void:
	_stop_detail_work()
	for id: int in _decode_tasks:
		WorkerThreadPool.wait_for_task_completion(id)
	_decode_tasks.clear()

## Whether the local detail disk, or a landscape patch it is built from, is still on its way.
func is_detail_pending() -> bool:
	return _detail_pending or _detail_deferred or _decoding > 0 or not _terrain_requests.is_empty()

## How far the files of the landscape patches are (0 to 1): downloaded and decoded; 1 when none is awaited.
func patch_fraction() -> float:
	var waiting := _terrain_requests.size() + _decoding
	if waiting == 0 or _patch_files == 0:
		return 1.0
	_detail_mutex.lock()
	var decoded := float(_decode_done) / float(maxi(_decode_total, 1))
	_detail_mutex.unlock()
	return clampf((float(_patch_files - waiting) + float(_decoding) * decoded) / float(_patch_files), 0.0, 1.0)

## Changes whenever the detail disk is computed anew.
func detail_generation() -> int:
	return _detail_generation

## How far the detail disk is (0 to 1); 1 when none is being computed, 0 while it waits for the patches. The worker
## counts rows, grass cell columns and rows of the water picture.
func detail_fraction() -> float:
	if not _detail_pending:
		return 0.0 if (_detail_deferred or _decoding > 0 or not _terrain_requests.is_empty()) else 1.0
	# What each part costs on one core: rows 3.6 s, grass 22 s, water 14 s; the last two are shared by `parts` workers.
	_detail_mutex.lock()
	# The totals grow as the bands start, so until all have, a share counts only for the bands that did (the first of
	# them used to report the part as nearly done, and the bar then stood still).
	var grass := float(_detail_grass_done) / float(maxi(_detail_grass_total, 1)) if _detail_grass_total > 0 else 0.0
	var water := float(_detail_water_done) / float(maxi(_detail_water_total, 1)) if _detail_water_total > 0 else 0.0
	grass *= minf(float(_detail_grass_bands) / float(maxi(_detail_parts, 1)), 1.0)
	water *= minf(float(_detail_water_bands) / float(maxi(_detail_parts, 1)), 1.0)
	_detail_mutex.unlock()
	var rows := clampf(float(_detail_rows) / float(maxi(_detail_rows_total, 1)), 0.0, 1.0)
	return 0.95 * (0.3 * rows + 0.45 * grass + 0.25 * water)

## Worker: one band of the water picture. Each band writes only its own slot of `bands`.
func _water_band(part: int, unit: Vector3, tangent: Vector3, forward: Vector3, extent_m: float, generation: int, parts: int, bands: Array) -> void:
	bands[part] = _bake_water_image(unit, tangent, forward, extent_m, generation, part, parts, _detail_note.bind(2))

## Worker: one band of the grass tufts.
func _grass_band(part: int, unit: Vector3, anchor: Array, lush_field: Dictionary, generation: int, parts: int, bands: Array) -> void:
	bands[part] = grass_cover.compute(unit, anchor, lush_field, part, parts, generation, _detail_note.bind(1))

## How many bands the detail disk's grass and water picture are split into: half the cores, so that the main thread
## (drawing, input) and the other threads of the process keep theirs while the world is being prepared.
func _detail_workers() -> int:
	return clampi(OS.get_processor_count() / 2, 1, 6)

## Worker: units of work (grass cell columns, rows of the water picture) found (`total`) and finished (`done`).
## `which` comes last: it is bound to the callable, and bound arguments follow the ones of the call.
func _detail_note(total: int, done: int, which: int) -> void:
	_detail_mutex.lock()
	if which == 1:
		_detail_grass_total += total
		_detail_grass_bands += 1 if total > 0 else 0
		_detail_grass_done += done
	else:
		_detail_water_total += total
		_detail_water_bands += 1 if total > 0 else 0
		_detail_water_done += done
	_detail_mutex.unlock()

## Drops any detail disk still being computed and waits for its worker: the workers read the heightmap,
## environment and landscape patches, so those may only change while none runs. The worker looks at the
## generation once per row, so a superseded disk ends within a row instead of being computed to the end
## (a landscape patch of a city used to hold the main thread for half a minute here).
func _stop_detail_work() -> void:
	_detail_generation += 1
	_detail_pending = false
	for id: int in _detail_tasks:
		WorkerThreadPool.wait_for_task_completion(id)
	_detail_tasks.clear()

func _ready() -> void:
	if packs != null and OS.has_feature("web") and not packs.manifest_ready:
		# The catalogue names models of packs: it is read when the manifest says what the packs hold.
		packs.manifest_loaded.connect(func() -> void: load_catalog("res://assets/world_objects.json"), CONNECT_ONE_SHOT)
	else:
		load_catalog("res://assets/world_objects.json")
	if packs != null:
		packs.mounted.connect(_on_art_changed)
		packs.failed.connect(_on_art_changed)
	detail = Node3D.new()
	add_child(detail)
	detail.top_level = true
	grass = Node3D.new()
	grass.name = "Grass"
	add_child(grass)
	grass.top_level = true
	objects = Node3D.new()
	add_child(objects)
	objects.top_level = true
	memorials = Node3D.new()
	add_child(memorials)
	memorials.top_level = true
	npcs = Node3D.new()
	add_child(npcs)
	npcs.top_level = true
	props = Node3D.new()
	add_child(props)
	props.top_level = true
	lamps = Node3D.new()
	add_child(lamps)
	lamps.top_level = true
	portals = Node3D.new()
	add_child(portals)
	portals.top_level = true
	placed = Node3D.new()
	add_child(placed)
	placed.top_level = true
	loot = Node3D.new()
	loot.name = "Loot"
	add_child(loot)
	loot.top_level = true

func _process(delta: float) -> void:
	# The last awaited file may have failed, which builds nothing by itself.
	if _detail_deferred and _terrain_requests.is_empty() and _decoding == 0:
		_build_detail()
	fill_structures()
	_swim()
	_wander(delta)
	_creature_calls(delta)
	_walk_npcs(delta)
	_follow_player(delta)
	_face_held(delta)
	_animals_elapsed += delta
	if _animals_elapsed >= ANIMAL_REFRESH_S:
		_animals_elapsed = 0.0
		_request_animals()
	_flicker_lamps(delta)
	_name_elapsed += delta
	if _name_elapsed >= NAME_REFRESH_S:
		_name_elapsed = 0.0
		_show_near_names()
	_memorial_elapsed += delta
	if _memorial_elapsed >= 5.0:
		_memorial_elapsed = 0.0
		_request_memorials()
		refresh_portals()

## Draws a character's name only while the player is near enough to care who it is. Distances are
## taken in global space, where the scene is in kilometres.
func _show_near_names() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var eye := camera.global_position
	var reach := NAME_VIEW_M / 1000.0
	var near: Array[Array] = []
	for index in npcs.get_child_count():
		var placement := npcs.get_child(index) as Node3D
		if placement == null:
			continue
		var label := placement.get_node_or_null("Name") as Label3D
		if label == null:
			continue
		var distance := placement.global_position.distance_to(eye)
		label.visible = false
		if distance <= reach:
			near.append([distance, label])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for entry: Array in near.slice(0, NAME_SHOWN_MAX):
		(entry[1] as Label3D).visible = true

## A scene of the catalogue is bundled, or (browser build) is a model of a pack that is downloaded when it is needed.
func _scene_known(scene: String) -> bool:
	return ResourceLoader.exists(scene, "PackedScene") or (packs != null and packs.knows(scene))

func load_catalog(path: String) -> bool:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary or parsed.get("version") != 1 or not parsed.get("objects") is Array:
		return false
	var validated: Array[Dictionary] = []
	var identifiers := {}
	for entry: Variant in parsed.objects:
		if not entry is Dictionary or not entry.get("id") is String or not entry.get("scene") is String or not entry.get("biomes") is Array:
			return false
		if entry.id.is_empty() or identifiers.has(entry.id) or not entry.scene.begins_with("res://") or not _scene_known(entry.scene):
			return false
		for biome: Variant in entry.biomes:
			if not biome is String or not biome in BIOMES:
				return false
		for key in ["weight", "scale_m", "max_slope"]:
			var value: Variant = entry.get(key)
			if not (value is float or value is int) or not is_finite(float(value)) or value <= 0 or value > 1000:
				return false
		identifiers[entry.id] = entry
		if entry.has("animation") and (not entry.animation is String or entry.animation.is_empty() or entry.animation.length() > 40):
			return false
		if entry.has("swim_radius_m"):
			var radius: Variant = entry.swim_radius_m
			if not (radius is float or radius is int) or not is_finite(float(radius)) or radius <= 0 or radius > 50:
				return false
		if entry.has("metallic"):
			var metallic: Variant = entry.metallic
			if not (metallic is float or metallic is int) or not is_finite(float(metallic)) or metallic < 0 or metallic > 1:
				return false
		# Nose along +Z (default; Quaternius and 0 A.D. fauna) or -Z: wander turns with this.
		if entry.has("face_z") and entry.face_z != 1 and entry.face_z != -1:
			return false
		validated.append(entry)
	if validated.is_empty() or validated.size() > 512:
		return false
	catalog = validated
	_models = identifiers
	_scenes.clear()
	return true

func apply_environment(data: Variant, expected_sha256: String, expected_seed: String) -> bool:
	_stop_detail_work()
	if not data is Dictionary or data.get("version") != 3 or data.get("heightmap_sha256") != expected_sha256 or data.get("seed") != expected_seed:
		return false
	var size: Variant = data.get("face_size")
	if not (size is float or size is int) or size < 1 or size > 64 or float(size) != floorf(float(size)):
		return false
	var count := int(size) * int(size) * 6
	for key in ["elevation_m", "water_m", "downstream", "flow", "biomes"]:
		if not data.get(key) is Array or data[key].size() != count:
			return false
		for value: Variant in data[key]:
			if not (value is float or value is int) or not is_finite(float(value)) or float(value) != floorf(float(value)):
				return false
	for index in count:
		if data.biomes[index] < 0 or data.biomes[index] > 7 or data.elevation_m[index] < -8000 or data.elevation_m[index] > 8000 or data.water_m[index] < -8001 or data.water_m[index] > 8000 or data.downstream[index] < -1 or data.downstream[index] >= count or data.downstream[index] == index or data.flow[index] < 1 or data.flow[index] > count:
			return false
	environment = data.duplicate(true)
	_clear_objects()
	var atlas := Image.create(int(size) * 6, int(size), false, Image.FORMAT_RGBAF)
	for face in 6:
		for row in int(size):
			for column in int(size):
				var index := face * int(size) * int(size) + row * int(size) + column
				atlas.set_pixel(face * int(size) + column, row, Color((data.water_m[index] + 8000.0) / 16000.0, data.biomes[index] / 7.0, 0, 1))
	var texture := ImageTexture.create_from_image(atlas)
	for material in [land_material, water_material]:
		material.set_shader_parameter("environment_map", texture)
		material.set_shader_parameter("has_environment", true)
	_build_rivers()
	show_region(target)
	return true

func clear_world() -> void:
	_stop_detail_work()
	_detail_deferred = false
	_patch_files = 0
	_terrain_patches = []
	_update_patch_water()
	_river_segments.clear()
	_river_cells.clear()
	environment.clear()
	heightmap = PackedFloat32Array()
	target = Vector3.ZERO
	_streamed_objects = Vector3.ZERO
	server_url = ""
	_origin_metres.clear()
	_landing_anchor = []
	_building_anchor = []
	_detail_anchor = []
	placements.clear()
	_clear_placed()
	_clear_loot()
	for child in get_children():
		# Nodes of the owner that live under the environment (such as the other players) stay.
		if child != detail and child != grass and child != objects and child != memorials and child != portals and child != npcs and child != props and child != lamps and child != placed and child != loot and not child.has_meta("persistent"):
			remove_child(child)
			child.queue_free()
	_clear_region()
	for material in [land_material, water_material]:
		material.set_shader_parameter("has_environment", false)
		material.set_shader_parameter("detail_direction", Vector3.ZERO)

func cube_point(face: int, horizontal: float, vertical: float) -> Vector3:
	var point: Vector3
	match face:
		0: point = Vector3(1, vertical, -horizontal)
		1: point = Vector3(-1, vertical, horizontal)
		2: point = Vector3(horizontal, 1, -vertical)
		3: point = Vector3(horizontal, -1, vertical)
		4: point = Vector3(horizontal, vertical, 1)
		_: point = Vector3(-horizontal, vertical, -1)
	return Vector3(
		point.x * sqrt(1.0 - point.y * point.y / 2.0 - point.z * point.z / 2.0 + point.y * point.y * point.z * point.z / 3.0),
		point.y * sqrt(1.0 - point.x * point.x / 2.0 - point.z * point.z / 2.0 + point.x * point.x * point.z * point.z / 3.0),
		point.z * sqrt(1.0 - point.x * point.x / 2.0 - point.y * point.y / 2.0 + point.x * point.x * point.y * point.y / 3.0))

func coordinates(direction: Vector3) -> Vector3:
	var mapped := _coordinates64([direction.x, direction.y, direction.z])
	return Vector3(mapped[0], mapped[1], mapped[2])

func _coordinates64(direction: Array) -> Array:
	var radius := sqrt(float(direction[0]) * direction[0] + float(direction[1]) * direction[1] + float(direction[2]) * direction[2])
	var point: Array = [float(direction[0]) / radius, float(direction[1]) / radius, float(direction[2]) / radius]
	var magnitude: Array = [absf(point[0]), absf(point[1]), absf(point[2])]
	var face: int
	var pair: Array
	if magnitude[0] >= magnitude[1] and magnitude[0] >= magnitude[2]:
		face = 0 if point[0] >= 0 else 1
		pair = [-point[2] if face == 0 else point[2], point[1]]
	elif magnitude[1] >= magnitude[2]:
		face = 2 if point[1] >= 0 else 3
		pair = [point[0], -point[2] if face == 2 else point[2]]
	else:
		face = 4 if point[2] >= 0 else 5
		pair = [point[0] if face == 4 else -point[0], point[1]]
	var squared: Array = [float(pair[0]) * pair[0], float(pair[1]) * pair[1]]
	var result: Array = [0.0, 0.0]
	for axis in 2:
		var coefficient: float = 3.0 + 2.0 * (squared[axis] - squared[1 - axis])
		result[axis] = signf(pair[axis]) * sqrt(maxf(0.5 * (coefficient - sqrt(maxf(coefficient * coefficient - 24.0 * squared[axis], 0.0))), 0.0))
	return [face, clampf((result[0] + 1.0) * 0.5, 0, 1), clampf((1.0 - result[1]) * 0.5, 0, 1)]

func elevation(direction: Vector3) -> float:
	return elevation64([direction.x, direction.y, direction.z])

## Reads the server's height strip: a binary P5 PGM, maxval 65535, big-endian, six faces of `face_size`
## square samples. Returns the heights in metres (sample x 0.25 - 8000), or an empty array if the bytes
## are not that strip.
func parse_strip(body: PackedByteArray, face_size: int) -> PackedFloat32Array:
	var tokens := PackedStringArray()
	var cursor := 0
	while tokens.size() < 4 and cursor < body.size():
		var byte := body[cursor]
		if byte == 35:
			while cursor < body.size() and body[cursor] != 10:
				cursor += 1
		elif byte <= 32:
			cursor += 1
		else:
			var start := cursor
			while cursor < body.size() and body[cursor] > 32:
				cursor += 1
			tokens.append(body.slice(start, cursor).get_string_from_ascii())
	cursor += 1
	var width := face_size * 6
	if tokens.size() < 4 or tokens[0] != "P5" or tokens[1] != str(width) or tokens[2] != str(face_size) or tokens[3] != "65535":
		return PackedFloat32Array()
	var count := width * face_size
	if body.size() - cursor != count * 2:
		return PackedFloat32Array()
	var metres := PackedFloat32Array()
	metres.resize(count)
	for index in count:
		metres[index] = float(body[cursor + 2 * index] * 256 + body[cursor + 2 * index + 1]) * 0.25 - 8000.0
	return metres

## The strip's samples in metres (16-bit PGM from the server, relief already in), `heightmap_size` a face.
## Base elevation in kilometres from the planet heightmap, without landscape patches.
func elevation64_base(direction: Array) -> float:
	if heightmap.is_empty():
		return 0.0
	var mapped := _coordinates64(direction)
	var size := heightmap_size
	var stride := size * 6
	var horizontal := clampf(mapped[1] * size - 0.5, 0, size - 1)
	var vertical := clampf(mapped[2] * size - 0.5, 0, size - 1)
	var column := int(horizontal)
	var row := int(vertical)
	var offset := int(mapped[0]) * size
	var upper := lerpf(heightmap[row * stride + offset + column], heightmap[row * stride + offset + mini(column + 1, size - 1)], horizontal - column)
	var lower := lerpf(heightmap[mini(row + 1, size - 1) * stride + offset + column], heightmap[mini(row + 1, size - 1) * stride + offset + mini(column + 1, size - 1)], horizontal - column)
	return lerpf(upper, lower, vertical - row) / 1000.0

func elevation64(direction: Array) -> float:
	# The landscape patches look the ground up by a unit direction. A point in metres (the camera's) must be reduced to one, or the
	# patch is missed and the ground comes out as the coarse base map: the camera is then lifted by the difference (17 m in Uruk) and
	# cannot look level until it is moved far away.
	var metres := elevation64_base(direction) * 1000.0
	var length := sqrt(float(direction[0]) * direction[0] + float(direction[1]) * direction[1] + float(direction[2]) * direction[2])
	if length <= 0.0:
		return metres / 1000.0
	var unit: Array = [float(direction[0]) / length, float(direction[1]) / length, float(direction[2]) / length]
	# A coarse river's channel is carved where no landscape patch replaces the ground (the server's `height`).
	if (not _river_segments.is_empty() or not _disk_segments.is_empty()) and not _terrain_covers(unit):
		return (metres - _river_carve_m(unit)) / 1000.0
	var patched := metres + _terrain_offset_m(unit, metres)
	if not _disk_segments.is_empty():
		patched -= _patch_carve_m(unit)
	return patched / 1000.0

func environment_index(direction: Vector3) -> int:
	var mapped := coordinates(direction)
	var size := int(environment.face_size)
	return int(mapped.x) * size * size + mini(int(mapped.z * size), size - 1) * size + mini(int(mapped.y * size), size - 1)

func _cell_direction(index: int) -> Vector3:
	var size := int(environment.face_size)
	return cube_point(index / (size * size), (index % size + 0.5) * 2.0 / size - 1.0, 1.0 - (int(index / size) % size + 0.5) * 2.0 / size)

## Coarse rivers (biome 2 cells, as the server's `movement::Rivers`): a channel on the great circle from a cell's centre to
## the centre of the cell downstream, carved RIVER_BED_M deep on that line and easing to nothing `reach` metres from it;
## the water stands RIVER_LEVEL_M below the uncarved ground. The detail disk and the map draw this water where the server
## walks it; the ribbon below shows it from afar.
const RIVER_BED_M := 2.0
const RIVER_LEVEL_M := 0.6
const RIVER_MIN_FLOW := 18
const RIVER_REACH_PER_FLOW_M := 10.0
const RIVER_REACH_MIN_M := 12.0
const RIVER_REACH_MAX_M := 90.0
const RIVER_INDEX_STEP_M := 5000.0
## Where the water's edge lies as a share of the carved reach (RIVER_BED_M * (1 - smoothstep) == RIVER_LEVEL_M).
const RIVER_WATER_SHARE := 0.63

var _river_segments: Array = []
## The rivers a datadisk tells (`rivers` of GET /world): {points: unit directions of the course, widths_m}. They are carved
## and drawn like the coarse rivers, as the server's `movement::disk_river_carve` has them.
var _disk_rivers: Array = []
## The water of a river is this part of its carved reach wide, as the server has it (`DISK_RIVER_WATER_SHARE`).
const DISK_RIVER_REACH_PER_WIDTH := 1.0 / 1.3
## What a datadisk may tell (the server's limits): its narrowest and widest water, how many rivers and points.
## A metre is the width of the smallest irrigation ditch of the Early Dynastic canal networks.
const DISK_RIVER_WIDTH_MIN_M := 1.0
const DISK_RIVER_WIDTH_MAX_M := 400.0
const DISK_RIVERS_MAX := 6000
const DISK_RIVER_POINTS_MAX := 200000
## Cells of the grid that files the segments of those rivers: a cube face in this many parts (about 5 km each).
const DISK_RIVER_GRID := 2048
## The same for built canals (rivers with a `bed_m`): cells about 80 m across, for the many short runs of a city.
const DISK_CANAL_GRID := 131072
const DISK_CANAL_BED_MIN_M := 0.8
const DISK_CANAL_BED_MAX_M := 4.0
var _disk_rivers_key := ""
var _disk_segments: Array = []
var _disk_river_cells: Dictionary = {}
var _disk_canal_cells: Dictionary = {}
var _disk_widest_canal_reach_m := 0.0
## A probe looks this far over a cell edge for a channel (the widest reach of any segment).
var _disk_widest_reach_m := DISK_RIVER_WIDTH_MAX_M * DISK_RIVER_REACH_PER_WIDTH
var _river_cells: Dictionary = {}
var _rivers_material: ShaderMaterial = null

## A cube-sphere point in double precision, as the server's `cube_point`.
func _cube_point64(face: int, horizontal: float, vertical: float) -> Array:
	var cube: Array
	match face:
		0: cube = [1.0, vertical, -horizontal]
		1: cube = [-1.0, vertical, horizontal]
		2: cube = [horizontal, 1.0, -vertical]
		3: cube = [horizontal, -1.0, vertical]
		4: cube = [horizontal, vertical, 1.0]
		_: cube = [-horizontal, vertical, -1.0]
	var point := []
	for axis in 3:
		var first: float = float(cube[(axis + 1) % 3]) * float(cube[(axis + 1) % 3])
		var second: float = float(cube[(axis + 2) % 3]) * float(cube[(axis + 2) % 3])
		point.append(float(cube[axis]) * sqrt(1.0 - first / 2.0 - second / 2.0 + first * second / 3.0))
	return _unit64(point)

func _unit64(point: Array) -> Array:
	var length := sqrt(float(point[0]) * point[0] + float(point[1]) * point[1] + float(point[2]) * point[2])
	return [float(point[0]) / length, float(point[1]) / length, float(point[2]) / length]

func _environment_cell64(direction: Array) -> int:
	var mapped := _coordinates64(direction)
	var size := int(environment.face_size)
	return int(mapped[0]) * size * size + mini(int(float(mapped[2]) * size), size - 1) * size + mini(int(float(mapped[1]) * size), size - 1)

func _river_centre(index: int) -> Array:
	var size := int(environment.face_size)
	return _cube_point64(index / (size * size), (float(index % size) + 0.5) * 2.0 / size - 1.0, 1.0 - (float(int(index / size) % size) + 0.5) * 2.0 / size)

## Files every coarse river segment under the environment cells it crosses.
func _index_rivers() -> void:
	_river_segments.clear()
	_river_cells.clear()
	for index in environment.biomes.size():
		var downstream := int(environment.downstream[index])
		if int(environment.biomes[index]) != 2 or int(environment.flow[index]) < RIVER_MIN_FLOW or downstream < 0:
			continue
		var from := _river_centre(index)
		var to := _river_centre(downstream)
		var reach := clampf(RIVER_REACH_PER_FLOW_M * sqrt(float(environment.flow[index])), RIVER_REACH_MIN_M, RIVER_REACH_MAX_M)
		var segment := _river_segments.size()
		var chord := sqrt(pow(float(to[0]) - from[0], 2) + pow(float(to[1]) - from[1], 2) + pow(float(to[2]) - from[2], 2))
		var samples := maxi(1, int(ceil(chord * RADIUS * 1000.0 / RIVER_INDEX_STEP_M)))
		for step in samples + 1:
			var t := float(step) / samples
			var cell := _environment_cell64(_unit64([lerpf(from[0], to[0], t), lerpf(from[1], to[1], t), lerpf(from[2], to[2], t)]))
			var listed: PackedInt32Array = _river_cells.get(cell, PackedInt32Array())
			if listed.is_empty() or listed[listed.size() - 1] != segment:
				listed.append(segment)
				_river_cells[cell] = listed
		_river_segments.append([from, to, reach])

## Takes the rivers of the world's datadisks (GET /world/rivers: `[{id, points: [[latitude, longitude, width_m], ...]}]`),
## checked, files them in a grid and draws them. They replace those of a world visited before.
func set_disk_rivers(rivers: Variant) -> void:
	var lines: Array = []
	var total := 0
	if rivers is Array and rivers.size() <= DISK_RIVERS_MAX:
		for river: Variant in rivers:
			if not river is Dictionary or not river.get("points") is Array:
				continue
			var points: Array = river.points
			total += points.size()
			if points.size() < 2 or points.size() > 4000 or total > DISK_RIVER_POINTS_MAX:
				break
			var units: Array = []
			var widths: Array = []
			var valid := true
			for point: Variant in points:
				if not point is Array or point.size() != 3:
					valid = false
					break
				var latitude: Variant = point[0]
				var longitude: Variant = point[1]
				var width: Variant = point[2]
				if not (latitude is float or latitude is int) or not (longitude is float or longitude is int) or not (width is float or width is int):
					valid = false
					break
				if absf(float(latitude)) > 90.0 or absf(float(longitude)) > 180.0 or float(width) < DISK_RIVER_WIDTH_MIN_M or float(width) > DISK_RIVER_WIDTH_MAX_M:
					valid = false
					break
				var lat := deg_to_rad(float(latitude))
				var lon := deg_to_rad(float(longitude))
				units.append([cos(lat) * cos(lon), sin(lat), -cos(lat) * sin(lon)])
				widths.append(float(width))
			if valid:
				var bed: Variant = river.get("bed_m")
				var built: bool = (bed is float or bed is int) and float(bed) >= DISK_CANAL_BED_MIN_M and float(bed) <= DISK_CANAL_BED_MAX_M
				lines.append({"points": units, "widths_m": widths, "bed_m": float(bed) if built else 0.0})
	var key := "%d:%d:%d" % [lines.size(), total, lines.filter(func(line: Dictionary) -> bool: return line.bed_m > 0.0).size()]
	if lines.size() > 0:
		key += ":%s" % [lines[0].points[0]]
	if key == _disk_rivers_key:
		return
	_disk_rivers_key = key
	_disk_rivers = lines
	_disk_segments.clear()
	_disk_river_cells.clear()
	_disk_canal_cells.clear()
	_disk_widest_reach_m = 0.0
	_disk_widest_canal_reach_m = 0.0
	for line: Dictionary in _disk_rivers:
		var points: Array = line.points
		var widths: Array = line.widths_m
		var built: bool = line.bed_m > 0.0
		var bed_m: float = line.bed_m if built else RIVER_BED_M
		var grid := DISK_CANAL_GRID if built else DISK_RIVER_GRID
		var cells: Dictionary = _disk_canal_cells if built else _disk_river_cells
		var step_m := 20.0 if built else RIVER_INDEX_STEP_M * 0.5
		for index in points.size() - 1:
			var from: Array = points[index]
			var to: Array = points[index + 1]
			var reach := (float(widths[index]) + float(widths[index + 1])) / 2.0 * DISK_RIVER_REACH_PER_WIDTH
			var segment := _disk_segments.size()
			if built:
				_disk_widest_canal_reach_m = maxf(_disk_widest_canal_reach_m, reach)
			else:
				_disk_widest_reach_m = maxf(_disk_widest_reach_m, reach)
			var chord := sqrt(pow(float(to[0]) - from[0], 2) + pow(float(to[1]) - from[1], 2) + pow(float(to[2]) - from[2], 2))
			var samples := maxi(1, int(ceil(chord * RADIUS * 1000.0 / step_m)))
			for step in samples + 1:
				var t := float(step) / samples
				var bucket := _river_bucket(_unit64([lerpf(from[0], to[0], t), lerpf(from[1], to[1], t), lerpf(from[2], to[2], t)]), grid)
				var listed: PackedInt32Array = cells.get(bucket, PackedInt32Array())
				if listed.is_empty() or listed[listed.size() - 1] != segment:
					listed.append(segment)
					cells[bucket] = listed
			_disk_segments.append([from, to, reach, bed_m, built])
	if environment != null and not environment.is_empty():
		_build_rivers()

## The cell of a grid over a cube face that files the segments of the datadisk's rivers or canals.
func _river_bucket(direction: Array, grid: int) -> int:
	var mapped := _coordinates64(direction)
	var cell_h := mini(int(float(mapped[1]) * grid), grid - 1)
	var cell_v := mini(int(float(mapped[2]) * grid), grid - 1)
	return int(mapped[0]) * grid * grid + cell_v * grid + cell_h

## The segments of one grid filed around a unit direction, as far as their widest channel reaches.
func _disk_candidates(direction: Array, cells: Dictionary, grid: int, widest_m: float, found: Array) -> void:
	if cells.is_empty():
		return
	var reference := [0.0, 1.0, 0.0] if absf(float(direction[1])) < 0.9 else [1.0, 0.0, 0.0]
	var east := _unit64([reference[1] * direction[2] - reference[2] * direction[1], reference[2] * direction[0] - reference[0] * direction[2], reference[0] * direction[1] - reference[1] * direction[0]])
	var north := [direction[1] * east[2] - direction[2] * east[1], direction[2] * east[0] - direction[0] * east[2], direction[0] * east[1] - direction[1] * east[0]]
	var probe := widest_m / (RADIUS * 1000.0)
	var buckets := [_river_bucket(direction, grid)]
	for pair in [[east, 1.0], [east, -1.0], [north, 1.0], [north, -1.0]]:
		var axis: Array = pair[0]
		var sign: float = pair[1]
		var bucket := _river_bucket(_unit64([float(direction[0]) + axis[0] * probe * sign, float(direction[1]) + axis[1] * probe * sign, float(direction[2]) + axis[2] * probe * sign]), grid)
		if not buckets.has(bucket):
			buckets.append(bucket)
	for bucket: int in buckets:
		for segment_index: int in cells.get(bucket, PackedInt32Array()):
			found.append(segment_index)

## Metres the datadisk's rivers and canals carve into the ground in a unit direction (0 away from every one): the server's
## `movement::disk_carve`. Without `natural` only the built canals count.
func _disk_river_carve_m(direction: Array, natural: bool = true) -> float:
	if _disk_segments.is_empty():
		return 0.0
	var found: Array = []
	if natural:
		_disk_candidates(direction, _disk_river_cells, DISK_RIVER_GRID, _disk_widest_reach_m, found)
	_disk_candidates(direction, _disk_canal_cells, DISK_CANAL_GRID, _disk_widest_canal_reach_m, found)
	var deepest := 0.0
	for segment_index: int in found:
		var segment: Array = _disk_segments[segment_index]
		var from: Array = segment[0]
		var to: Array = segment[1]
		var along := [float(to[0]) - from[0], float(to[1]) - from[1], float(to[2]) - from[2]]
		var offset := [float(direction[0]) - from[0], float(direction[1]) - from[1], float(direction[2]) - from[2]]
		var length_squared: float = along[0] * along[0] + along[1] * along[1] + along[2] * along[2]
		if length_squared <= 0.0:
			continue
		var t := clampf((offset[0] * along[0] + offset[1] * along[1] + offset[2] * along[2]) / length_squared, 0.0, 1.0)
		var nearest := _unit64([from[0] + along[0] * t, from[1] + along[1] * t, from[2] + along[2] * t])
		var distance := sqrt(pow(float(direction[0]) - nearest[0], 2) + pow(float(direction[1]) - nearest[1], 2) + pow(float(direction[2]) - nearest[2], 2)) * RADIUS * 1000.0
		var reach: float = segment[2]
		if distance >= reach:
			continue
		var x := distance / reach
		deepest = maxf(deepest, float(segment[3]) * (1.0 - x * x * (3.0 - 2.0 * x)))
	return deepest

## Metres the rivers (the coarse map's and the datadisk's) carve into the ground in a unit direction.
func _river_carve_m(direction: Array) -> float:
	return maxf(_coarse_river_carve_m(direction), _disk_river_carve_m(direction))

## Metres the coarse rivers carve into the ground in a unit direction (0 away from every river).
func _coarse_river_carve_m(direction: Array) -> float:
	if _river_segments.is_empty():
		return 0.0
	var reference := [0.0, 1.0, 0.0] if absf(float(direction[1])) < 0.9 else [1.0, 0.0, 0.0]
	var east := _unit64([reference[1] * direction[2] - reference[2] * direction[1], reference[2] * direction[0] - reference[0] * direction[2], reference[0] * direction[1] - reference[1] * direction[0]])
	var north := [direction[1] * east[2] - direction[2] * east[1], direction[2] * east[0] - direction[0] * east[2], direction[0] * east[1] - direction[1] * east[0]]
	var probe := RIVER_REACH_MAX_M / (RADIUS * 1000.0)
	var cells := [_environment_cell64(direction)]
	for pair in [[east, 1.0], [east, -1.0], [north, 1.0], [north, -1.0]]:
		var axis: Array = pair[0]
		var sign: float = pair[1]
		var cell := _environment_cell64(_unit64([float(direction[0]) + axis[0] * probe * sign, float(direction[1]) + axis[1] * probe * sign, float(direction[2]) + axis[2] * probe * sign]))
		if not cells.has(cell):
			cells.append(cell)
	var deepest := 0.0
	for cell: int in cells:
		for segment_index in _river_cells.get(cell, PackedInt32Array()):
			var segment: Array = _river_segments[segment_index]
			var from: Array = segment[0]
			var to: Array = segment[1]
			var along := [float(to[0]) - from[0], float(to[1]) - from[1], float(to[2]) - from[2]]
			var offset := [float(direction[0]) - from[0], float(direction[1]) - from[1], float(direction[2]) - from[2]]
			var t := clampf((offset[0] * along[0] + offset[1] * along[1] + offset[2] * along[2]) / (along[0] * along[0] + along[1] * along[1] + along[2] * along[2]), 0.0, 1.0)
			var nearest := _unit64([from[0] + along[0] * t, from[1] + along[1] * t, from[2] + along[2] * t])
			var distance := sqrt(pow(float(direction[0]) - nearest[0], 2) + pow(float(direction[1]) - nearest[1], 2) + pow(float(direction[2]) - nearest[2], 2)) * RADIUS * 1000.0
			var reach: float = segment[2]
			if distance >= reach:
				continue
			var x := distance / reach
			deepest = maxf(deepest, RIVER_BED_M * (1.0 - x * x * (3.0 - 2.0 * x)))
	return deepest

## Whether a landscape patch's rectangle covers a unit direction (its ground replaces the strip there).
func _terrain_covers(direction: Array) -> bool:
	for patch: Dictionary in _terrain_patches:
		if not _terrain_local(patch, direction).is_empty():
			return true
	return false

## Whether a datadisk's canal runs through the patch here: the first patch covering the direction has no clearing mask
## (no streets, houses or fields of its own), as the server's `patch_lets_rivers_through`.
func _terrain_lets_rivers_through(direction: Array) -> bool:
	for patch: Dictionary in _terrain_patches:
		if not _terrain_local(patch, direction).is_empty():
			return String(patch.get("clear_url", "")) == ""
	return false

## What a landscape patch lets the datadisk carve into its ground, as the server's `patch_carve`: built canals (a `bed_m`)
## always, its natural rivers only across a plain patch, nothing where the patch has water of its own.
func _patch_carve_m(direction: Array) -> float:
	var carve := _disk_river_carve_m(direction, _terrain_lets_rivers_through(direction))
	if carve > 0.0 and is_finite(_terrain_water_m(direction)):
		return 0.0
	return carve

## The surface of a coarse river's water in metres, or NAN where no channel is carved (under a patch too, except a
## datadisk's river or canal inside one).
func _river_level_m(direction: Array) -> float:
	if _river_segments.is_empty() and _disk_segments.is_empty():
		return NAN
	if _terrain_covers(direction):
		if _disk_segments.is_empty():
			return NAN
		var carve := _patch_carve_m(direction)
		if carve <= RIVER_LEVEL_M:
			return NAN
		return (elevation64(direction) * 1000.0 + carve) - RIVER_LEVEL_M
	if _river_carve_m(direction) <= RIVER_LEVEL_M:
		return NAN
	return elevation64_base(direction) * 1000.0 - RIVER_LEVEL_M

## The far-view ribbon of every coarse river, as wide as its water, discarded inside the detail disk (which draws the
## river itself).
func _build_rivers() -> void:
	for child in get_children():
		if child.name == "Rivers":
			remove_child(child)
			child.queue_free()
	_index_rivers()
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var vertices := 0
	var ribbons: Array = _river_segments.duplicate()
	# A built canal of a few metres is seen from the detail disk alone.
	ribbons.append_array(_disk_segments.filter(func(segment: Array) -> bool: return not segment[4]))
	for ribbon_index in ribbons.size():
		var segment: Array = ribbons[ribbon_index]
		var start := Vector3(segment[0][0], segment[0][1], segment[0][2])
		var end := Vector3(segment[1][0], segment[1][1], segment[1][2])
		var sideways := start.cross(end).normalized()
		var width := float(segment[2]) * RIVER_WATER_SHARE / (RADIUS * 1000.0)
		var disk := ribbon_index >= _river_segments.size()
		# A datadisk river is not drawn where a landscape patch replaces the ground (the patch draws
		# its own water), unless the patch is a plain one that lets rivers through. The course is
		# clipped exactly at the patch edge, so the river meets the patch's water without a gap.
		for piece: Array in _river_pieces(start, end, disk):
			var from: float = piece[0]
			var to: float = piece[1]
			# The coarse rivers are cut in sixteen; a datadisk's stream is one piece unless it is long.
			var length_m := start.slerp(end, to).distance_to(start.slerp(end, from)) * RADIUS * 1000.0
			var slices := 16 if not disk else clampi(int(ceil(length_m / 2000.0)), 1, 16)
			for step in slices:
				var first := start.slerp(end, from + (to - from) * float(step) / slices).normalized()
				var second := start.slerp(end, from + (to - from) * float(step + 1) / slices).normalized()
				var corners: Array[Vector3] = []
				for direction in [first - sideways * width, first + sideways * width, second - sideways * width, second + sideways * width]:
					var unit: Vector3 = direction.normalized()
					var water := maxf(elevation64_base([unit.x, unit.y, unit.z]) - RIVER_LEVEL_M / 1000.0, 0.0)
					var sample_index := environment_index(unit)
					if int(environment.biomes[sample_index]) == 1:
						water = maxf(water, environment.water_m[sample_index] / 1000.0)
					corners.append(unit * (RADIUS + water + 0.003))
				for corner in [0, 2, 1, 1, 2, 3]:
					tool.set_normal(corners[corner].normalized())
					tool.add_vertex(corners[corner])
					vertices += 1
	if vertices == 0:
		return
	var rivers := MeshInstance3D.new()
	rivers.name = "Rivers"
	rivers.mesh = tool.commit()
	_rivers_material = ShaderMaterial.new()
	_rivers_material.shader = preload("res://scripts/river_ribbon.gdshader")
	rivers.material_override = _rivers_material
	# A rebuild while the detail disk stands (the patches changed) must keep giving way to it.
	var shown: Variant = land_material.get_shader_parameter("detail_direction")
	if shown != null:
		_rivers_material.set_shader_parameter("detail_direction", shown)
		_rivers_material.set_shader_parameter("detail_discard", land_material.get_shader_parameter("detail_discard"))
	add_child(rivers)

## The visible parts of a river segment as [from, to] fractions, cut exactly at the edges of the landscape
## patches that replace the ground: every patch for a coarse river (none is carved under it, see
## `_river_level_m`), only a patch with a clearing mask for a datadisk river.
func _river_pieces(start: Vector3, end: Vector3, disk: bool) -> Array:
	if _terrain_patches.is_empty():
		return [[0.0, 1.0]]
	var blocked: Array = []
	for patch: Dictionary in _terrain_patches:
		if not disk or String(patch.get("clear_url", "")) != "":
			var piece := _patch_interval(patch, start, end)
			if piece[0] < piece[1]:
				blocked.append(piece)
	if blocked.is_empty():
		return [[0.0, 1.0]]
	blocked.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var merged: Array = []
	for piece: Array in blocked:
		if not merged.is_empty() and piece[0] <= float(merged[-1][1]):
			merged[-1][1] = maxf(float(merged[-1][1]), piece[1])
		else:
			merged.append([piece[0], piece[1]])
	var pieces: Array = []
	var at := 0.0
	for piece: Array in merged:
		if piece[0] > at:
			pieces.append([at, piece[0]])
		at = maxf(at, float(piece[1]))
	if at < 1.0:
		pieces.append([at, 1.0])
	return pieces

## The part of a segment inside a patch's rectangle as [from, to] fractions (Liang-Barsky).
## The patch's local frame is almost linear along a segment, so the straight line in local
## coordinates is exact enough (metres over a few kilometres).
func _patch_interval(patch: Dictionary, start: Vector3, end: Vector3) -> Array:
	var axes: Array = patch.axes
	var axis_x := Vector3(axes[0][0], axes[0][1], axes[0][2])
	var axis_z := Vector3(axes[1][0], axes[1][1], axes[1][2])
	var a := Vector2(RADIUS * 1000.0 * start.dot(axis_x) - float(patch.offset[0]),
		RADIUS * 1000.0 * start.dot(axis_z) - float(patch.offset[1]))
	var b := Vector2(RADIUS * 1000.0 * end.dot(axis_x) - float(patch.offset[0]),
		RADIUS * 1000.0 * end.dot(axis_z) - float(patch.offset[1]))
	var half := Vector2(float(patch.extent[0]) * 0.5, float(patch.extent[1]) * 0.5)
	var d := b - a
	var enter := 0.0
	var leave := 1.0
	var p := [-d.x, d.x, -d.y, d.y]
	var q := [a.x + half.x, half.x - a.x, a.y + half.y, half.y - a.y]
	for i in 4:
		if absf(p[i]) < 0.000001:
			if q[i] < 0.0:
				return [1.0, 0.0]
		else:
			var t: float = q[i] / p[i]
			if p[i] < 0.0:
				enter = maxf(enter, t)
			else:
				leave = minf(leave, t)
	return [enter, leave] if enter < leave else [1.0, 0.0]

func _cancel_objects() -> void:
	_region_generation += 1
	_pending_objects = null
	_deferred_objects = null
	if is_instance_valid(_objects_request):
		_objects_request.cancel_request()
		_objects_request.queue_free()
	_objects_request = null
	if is_instance_valid(_memorial_request):
		_memorial_request.cancel_request()
		_memorial_request.queue_free()
	_memorial_request = null
	if is_instance_valid(_portal_request):
		_portal_request.cancel_request()
		_portal_request.queue_free()
	_portal_request = null

## Portals stay while the objects are replaced; they are cleared with the region.
func _clear_portals() -> void:
	_portal_entries.clear()
	for child in portals.get_children():
		portals.remove_child(child)
		child.queue_free()

## `reuse`: the characters and props stay in place for `apply_npcs` and `apply_props` to keep those that did not change.
func _clear_objects(reuse: bool = false) -> void:
	placements.clear()
	_swimmers.clear()
	_walkers.clear()
	_voiced.clear()
	objects_loaded = false
	_memorial_entries.clear()
	if not reuse:
		_clear_npcs()
		_clear_props()
	_clear_loot()
	for child in memorials.get_children():
		memorials.remove_child(child)
		child.queue_free()
	for child in objects.get_children():
		objects.remove_child(child)
		child.queue_free()

## `keep_detail`: when the region only moves along with the player, the old disk, its grass and the hole it cuts in the
## globe stay until the new disk replaces them (`_finish_detail`). Removing them at once left the player walking over
## the coarse globe, whose 78-km triangles sag up to about 120 m under the real surface, for as long as the new disk took:
## everything then seemed to float and shadows fell far below and away from what cast them.
func _clear_region(clear_objects: bool = true, keep_detail: bool = false) -> void:
	_cancel_objects()
	if clear_objects:
		_clear_objects()
		_clear_portals()
	if keep_detail:
		return
	_detail_vertices.clear()
	for child in detail.get_children():
		detail.remove_child(child)
		child.queue_free()
	for child in grass.get_children():
		grass.remove_child(child)
		child.queue_free()
	land_material.set_shader_parameter("detail_direction", Vector3.ZERO)
	if _rivers_material != null:
		_rivers_material.set_shader_parameter("detail_direction", Vector3.ZERO)
	water_material.set_shader_parameter("detail_direction", Vector3.ZERO)
	water_map = {}
	patch_map = {}
	water_changed.emit()

func show_region(direction: Vector3) -> void:
	target = direction
	var available := direction != Vector3.ZERO and not heightmap.is_empty() and not environment.is_empty()
	_clear_region(not available, available)
	if not available:
		return
	_build_detail()
	_request_objects(direction.normalized())

## Rebuilds the detail disk around a direction. With `with_objects` the scenery of the new region
## is fetched as well (the developer flight): the city and its buildings follow the flying camera,
## not only the ground. Without it the trees and the people stay those the game streamed around
## the character.
func stream_terrain(direction: Vector3, with_objects := true, objects_km := DEV_OBJECTS_KM) -> void:
	if heightmap.is_empty() or environment.is_empty():
		return
	target = direction
	_build_detail()
	if with_objects:
		_stream_objects(direction.normalized(), objects_km)

## Fetches the scenery around the character or the flight, at most every `objects_km` of it. A request still in
## flight for an older place is cancelled: the client judges an answer against the region it now
## stands in, so a stale answer would only be rejected.
func _stream_objects(unit: Vector3, objects_km: float) -> void:
	if server_url.is_empty() or not _objects_needed(unit, objects_km):
		return
	_streamed_objects = unit
	if is_instance_valid(_objects_request):
		_cancel_objects()
	_request_objects(unit)

## Whether the scenery at a direction is worth fetching: the first time, and then only after the
## last fetch is `objects_km` behind.
func _objects_needed(unit: Vector3, objects_km := DEV_OBJECTS_KM) -> bool:
	return _streamed_objects == Vector3.ZERO or _streamed_objects.distance_to(unit) * RADIUS >= objects_km

## How far the patched detail disk reaches (km). Grows with the largest landscape patch so a
## city like Uruk is not cut by a 700 m circle, but stays capped for mesh cost.
func _compute_detail_radius() -> float:
	var radius := DETAIL_RADIUS
	for patch: Dictionary in _terrain_patches:
		var half_km := maxf(float(patch.extent[0]), float(patch.extent[1])) * 0.5 / 1000.0
		# Patches announced for the far view (their rivers painted on the planet) do not widen the local disk.
		var anchor: Variant = patch.get("anchor")
		if anchor is Array and target != Vector3.ZERO:
			var centre := Vector3(anchor[0], anchor[1], anchor[2]).normalized()
			if target.normalized().distance_to(centre) * RADIUS > half_km * 1.5 + DETAIL_RADIUS_MAX:
				continue
		# About 70 % of the half-extent covers the walled city without dragging in the whole floodplain.
		radius = maxf(radius, minf(DETAIL_RADIUS_MAX, half_km * 0.7))
	return radius

func _compute_detail_segments(radius_km: float) -> int:
	var segments := int(round(float(DETAIL_SEGMENTS) * radius_km / DETAIL_RADIUS / 8.0) * 8.0)
	return clampi(segments, DETAIL_SEGMENTS, DETAIL_SEGMENTS_MAX)

## The share of the uniform spacing the grid has at its centre (1: a uniform grid).
static func grid_warp(segments: int, radius_km: float) -> float:
	return clampf(DETAIL_SPACING_M / (2000.0 * radius_km / segments), 0.14, 1.0)

## Where the grid line of `index` lies, in km from the centre of the disk: k*t + (1 - k)*t^3 of the radius.
static func grid_km(index: float, segments: int, radius_km: float) -> float:
	var warp := grid_warp(segments, radius_km)
	var t := index / segments * 2.0 - 1.0
	return radius_km * (warp * t + (1.0 - warp) * t * t * t)

## The inverse of `grid_km`: the (fractional) index of the grid line at `km` from the centre.
static func grid_index(km: float, segments: int, radius_km: float) -> float:
	var warp := grid_warp(segments, radius_km)
	var y := absf(km) / radius_km
	var t := y
	if warp < 1.0:
		# Both bounds lie above the root, from where Newton's method only descends to it.
		t = minf(y / warp, pow(y / (1.0 - warp), 1.0 / 3.0))
		for step in 5:
			t -= (warp * t + (1.0 - warp) * t * t * t - y) / (warp + 3.0 * (1.0 - warp) * t * t)
	return (signf(km) * t + 1.0) * 0.5 * segments

## The point a detail disk is built around: the render origin, or the landing point until the origin is set there.
func _disk_anchor() -> Array:
	if _origin_metres.size() == 3:
		return _origin_metres.duplicate()
	if _landing_anchor.size() == 3:
		return _landing_anchor.duplicate()
	return [0.0, 0.0, 0.0]

## Announces where the player will land, before the disk of the landing is built. The disk is drawn in the frame of the
## present render origin by offsetting its node (`_place_detail_nodes`) and needs no second build once the origin moves there.
func prepare_landing(coordinates_metres: Array) -> void:
	_landing_anchor = coordinates_metres.duplicate() if coordinates_metres.size() == 3 else []

## Puts the detail disk and its grass where their anchor lies relative to the render origin: nowhere to move when they
## are the same, the whole way (km) while the planet is still seen from space.
func _place_detail_nodes() -> void:
	var offset := Vector3.ZERO
	if _detail_anchor.size() == 3:
		var now: Array = _origin_metres if _origin_metres.size() == 3 else [0.0, 0.0, 0.0]
		offset = _position_from(now, _detail_anchor)
	detail.position = offset
	grass.position = offset

## Rebuilds the local detail disk. With `async_detail` the vertices are computed on a worker thread and
## swapped in when ready (the old disk stays, shifted to the new render origin, meanwhile); otherwise the
## mesh is ready when this returns, which is what the headless tests rely on.
func _build_detail() -> void:
	_detail_generation += 1
	if target == Vector3.ZERO or heightmap.is_empty() or environment.is_empty():
		_detail_pending = false
		_detail_deferred = false
		_detail_vertices.clear()
		for child in detail.get_children():
			detail.remove_child(child)
			child.queue_free()
		detail.position = Vector3.ZERO
		for child in grass.get_children():
			grass.remove_child(child)
			child.queue_free()
		return
	# While there is no ground yet, it is computed once, after the last patch file: every file that arrived used to
	# start the computation over, which made the wait longer and the loading bar stand still.
	_detail_deferred = async_detail and _detail_vertices.is_empty() and (_decoding > 0 or not _terrain_requests.is_empty())
	if _detail_deferred:
		_detail_pending = false
		return
	_detail_radius = _compute_detail_radius()
	_detail_segments = _compute_detail_segments(_detail_radius)
	var unit := target.normalized()
	var reference := Vector3.UP if absf(unit.y) < 0.9 else Vector3.RIGHT
	var tangent := reference.cross(unit).normalized()
	var job := {
		"generation": _detail_generation,
		"unit": unit,
		"tangent": tangent,
		"forward": unit.cross(tangent).normalized(),
		"radius": _detail_radius,
		"segments": _detail_segments,
		"feather": maxf(DETAIL_EDGE_FEATHER, _detail_radius * 0.06),
		"anchor": _disk_anchor(),
		"map_extent": _map_extent_m(),
	}
	if not async_detail:
		_detail_pending = false
		_finish_detail(_compute_detail(job))
		return
	_detail_pending = true
	_building_anchor = job.anchor
	_detail_rows = 0
	_detail_rows_total = int(job.segments) + 1
	_detail_mutex.lock()
	_detail_grass_done = 0
	_detail_grass_total = 0
	_detail_water_done = 0
	_detail_water_total = 0
	_detail_grass_bands = 0
	_detail_water_bands = 0
	_detail_parts = _detail_workers()
	_detail_mutex.unlock()
	# A task must be waited for once to release it, so finished ones are collected here, not just forgotten.
	var running: Array = []
	for id: int in _detail_tasks:
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
		else:
			running.append(id)
	_detail_tasks = running
	_detail_tasks.append(WorkerThreadPool.add_task(func() -> void: _finish_detail.call_deferred(_compute_detail(job))))

## Worker-safe: reads the heightmap, environment and landscape patches, writes nothing shared.
func _compute_detail(job: Dictionary) -> Dictionary:
	var unit: Vector3 = job.unit
	var tangent: Vector3 = job.tangent
	var forward: Vector3 = job.forward
	var radius_km: float = job.radius
	var segments: int = job.segments
	var feather: float = job.feather
	var anchor: Array = job.anchor
	var count := (segments + 1) * (segments + 1)
	# The picture of the water does not depend on the rows below, so its bands bake on other workers meanwhile.
	var parts := _detail_workers()
	var water_bands: Array = []
	water_bands.resize(parts)
	var water_group := WorkerThreadPool.add_group_task(_water_band.bind(unit, tangent, forward, float(job.map_extent), int(job.generation), parts, water_bands), parts, -1, true)
	var land := PackedVector3Array()
	var land_normals := PackedVector3Array()
	var land_uv2 := PackedVector2Array()
	var water_vertices := PackedVector3Array()
	var water_uv2 := PackedVector2Array()
	var water_levels := PackedFloat32Array()
	land.resize(count)
	land_normals.resize(count)
	water_vertices.resize(count)
	land_uv2.resize(count)
	water_uv2.resize(count)
	water_levels.resize(count)
	for row in segments + 1:
		_detail_rows = row
		if int(job.generation) != _detail_generation:
			WorkerThreadPool.wait_for_group_task_completion(water_group)
			return {"job": job}
		for column in segments + 1:
			var horizontal := grid_km(column, segments, radius_km)
			var vertical := grid_km(row, segments, radius_km)
			var direction: Array = []
			for axis in 3:
				direction.append(float(unit[axis]) * RADIUS + float(tangent[axis]) * horizontal + float(forward[axis]) * vertical)
			var length64 := sqrt(float(direction[0]) * direction[0] + float(direction[1]) * direction[1] + float(direction[2]) * direction[2])
			for axis in 3:
				direction[axis] /= length64
			var point := Vector3(direction[0], direction[1], direction[2])
			var height := elevation64(direction)
			# Ease the rim toward the unpatched globe so a landscape patch does not read as a floating card.
			var radial := Vector2(horizontal, vertical).length()
			var edge := 1.0
			if feather > 0.0 and radial > radius_km - feather:
				edge = clampf((radius_km - radial) / feather, 0.0, 1.0)
				edge = edge * edge * (3.0 - 2.0 * edge)
				height = lerpf(elevation64_base(direction), height, edge)
			var water_level := _detail_water_km(direction, point, height)
			if edge < 1.0 and is_finite(water_level):
				var base_water := float(environment.water_m[environment_index(point)]) / 1000.0
				water_level = lerpf(base_water, water_level, edge)
			# Wet verts sit on the announced surface (+5 cm in metres avoids z-fighting). Dry verts sit
			# under the land for now; shore quads lift them onto the pond plane below so a triangle
			# from deep water to the bank stays a flat sheet, not a ramp down the bowl.
			var water := (water_level if is_finite(water_level) else height - 0.01) + 0.00005
			var index := row * (segments + 1) + column
			land_normals[index] = point
			land_uv2[index] = Vector2(height, water_level if is_finite(water_level) else -100.0)
			land[index] = _position_from(anchor, [direction[0] * (RADIUS + height) * 1000.0, direction[1] * (RADIUS + height) * 1000.0, direction[2] * (RADIUS + height) * 1000.0])
			water_uv2[index] = Vector2(height, water_level if is_finite(water_level) else -100.0)
			water_levels[index] = water_level if is_finite(water_level) else NAN
			water_vertices[index] = _position_from(anchor, [direction[0] * (RADIUS + water) * 1000.0, direction[1] * (RADIUS + water) * 1000.0, direction[2] * (RADIUS + water) * 1000.0])
	if int(job.generation) != _detail_generation:
		WorkerThreadPool.wait_for_group_task_completion(water_group)
		return {"job": job}
	var lush := _lush_colors(water_levels, segments, radius_km)
	# A disk, not a square: the old axis-aligned patch looked like a huge floating tile from above.
	var indices := PackedInt32Array()
	var water_indices := PackedInt32Array()
	var stride := segments + 1
	for row in segments:
		for column in segments:
			var mid_h := grid_km(column + 0.5, segments, radius_km)
			var mid_v := grid_km(row + 0.5, segments, radius_km)
			if Vector2(mid_h, mid_v).length() > radius_km:
				continue
			var first := row * stride + column
			var quad := PackedInt32Array([first, first + stride, first + 1, first + stride + 1])
			indices.append_array(PackedInt32Array([first, first + stride, first + 1, first + 1, first + stride, first + stride + 1]))
			var plane := NAN
			for corner in quad:
				var level: float = water_levels[corner]
				if is_finite(level):
					plane = level if not is_finite(plane) else maxf(plane, level)
			if not is_finite(plane):
				continue
			# Dry corners of a wet cell sit on the same pond plane and carry its level, so the shader's
			# ground-above-water test cuts the shoreline smoothly across the cell instead of in mesh-sized steps.
			for corner in quad:
				if is_finite(water_levels[corner]):
					continue
				var up: Vector3 = land_normals[corner]
				var water_h := plane + 0.00005
				water_vertices[corner] = _position_from(anchor, [up.x * (RADIUS + water_h) * 1000.0, up.y * (RADIUS + water_h) * 1000.0, up.z * (RADIUS + water_h) * 1000.0])
				water_uv2[corner] = Vector2(water_uv2[corner].x, plane)
			water_indices.append_array(PackedInt32Array([first, first + stride, first + 1, first + 1, first + stride, first + stride + 1]))
	var lush_field := {"colors": lush, "segments": segments, "radius_km": radius_km, "tangent": tangent, "forward": forward}
	var grass_bands: Array = []
	grass_bands.resize(parts)
	var grass_group := WorkerThreadPool.add_group_task(_grass_band.bind(unit, anchor, lush_field, int(job.generation), parts, grass_bands), parts, -1, true)
	WorkerThreadPool.wait_for_group_task_completion(grass_group)
	WorkerThreadPool.wait_for_group_task_completion(water_group)
	if int(job.generation) != _detail_generation:
		return {"job": job}
	var tufts: Dictionary = grass_cover.merge(grass_bands)
	var water_image := _join_water_image(water_bands)
	return {"job": job, "grass": tufts, "water_image": water_image, "lush": lush, "land": land, "normals": land_normals, "uv2": land_uv2, "water": water_vertices, "water_uv2": water_uv2, "indices": indices, "water_indices": water_indices}

## Green cover within this distance of water (full up to LUSH_FULL_M), unless the shader finds a stony shore.
const LUSH_FULL_M := 300.0
const LUSH_EDGE_M := 500.0

## Worker-safe: per vertex of the detail disk how green the ground is (red channel), from its distance to the nearest
## vertex with water (pond, lake, river or sea), by a two-pass chamfer distance over the grid. A disk without water
## stays 0. Beach sand, scree and bare rock are decided later by the shader, which draws them over the green.
func _lush_colors(water_levels: PackedFloat32Array, segments: int, radius_km: float) -> PackedColorArray:
	var stride := segments + 1
	var count := stride * stride
	var line_m := PackedFloat32Array()
	line_m.resize(stride)
	for line in stride:
		line_m[line] = grid_km(line, segments, radius_km) * 1000.0
	var far := 1.0e9
	var steps := PackedFloat32Array()
	steps.resize(count)
	var any_water := false
	for index in count:
		if is_finite(water_levels[index]):
			steps[index] = 0.0
			any_water = true
		else:
			steps[index] = far
	var colors := PackedColorArray()
	colors.resize(count)
	if not any_water:
		colors.fill(Color(0.0, 0.0, 0.0, 1.0))
		return colors
	# Two sweeps, forwards and backwards; the steps are metres of this grid's uneven cells.
	for sweep in [1, -1]:
		for turn_row in stride:
			var row: int = turn_row if sweep > 0 else segments - turn_row
			var behind_row: int = row - sweep
			var has_row := behind_row >= 0 and behind_row <= segments
			var deep := absf(line_m[row] - line_m[behind_row]) if has_row else 0.0
			for turn_column in stride:
				var column: int = turn_column if sweep > 0 else segments - turn_column
				var index := row * stride + column
				var behind: int = column - sweep
				var wide := absf(line_m[column] - line_m[behind]) if behind >= 0 and behind <= segments else 0.0
				var best := steps[index]
				if wide > 0.0:
					best = minf(best, steps[row * stride + behind] + wide)
				if has_row:
					best = minf(best, steps[behind_row * stride + column] + deep)
					if wide > 0.0:
						best = minf(best, steps[behind_row * stride + behind] + Vector2(wide, deep).length())
					var ahead: int = column + sweep
					if ahead >= 0 and ahead <= segments:
						best = minf(best, steps[behind_row * stride + ahead] + Vector2(absf(line_m[ahead] - line_m[column]), deep).length())
				steps[index] = best
	for index in count:
		var metres := steps[index]
		colors[index] = Color(1.0 - smoothstep(LUSH_FULL_M, LUSH_EDGE_M, metres), 0.0, 0.0, 1.0)
	return colors

func _build_detail_mesh(vertices: PackedVector3Array, normals: PackedVector3Array, uv2: PackedVector2Array, indices: PackedInt32Array, colors := PackedColorArray()) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	if not colors.is_empty():
		arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

## Main thread: takes a computed disk, unless a newer build has been asked for since.
func _finish_detail(result: Dictionary) -> void:
	var job: Dictionary = result.job
	if int(job.generation) != _detail_generation or not is_inside_tree():
		return
	_detail_pending = false
	for child in detail.get_children():
		detail.remove_child(child)
		child.queue_free()
	_detail_anchor = job.anchor
	_place_detail_nodes()
	grass_cover.apply(grass, result.grass)
	var unit: Vector3 = job.unit
	var mesh := _build_detail_mesh(result.land, result.normals, result.uv2, result.indices, result.get("lush", PackedColorArray()))
	_detail_vertices = result.land
	_shown_unit = unit
	_shown_radius = float(job.radius)
	_shown_segments = int(job.segments)
	var local_land := MeshInstance3D.new()
	local_land.mesh = mesh
	var material := land_material.duplicate() as ShaderMaterial
	material.set_shader_parameter("is_detail", true)
	# Texture coordinates are planet-fixed metres, so the (changing) render origin is added back, modulo the tile period.
	material.set_shader_parameter("texture_anchor", Vector3(fposmod(float(job.anchor[0]), 1024.0), fposmod(float(job.anchor[1]), 1024.0), fposmod(float(job.anchor[2]), 1024.0)))
	local_land.material_override = material
	detail.add_child(local_land)
	# Wet cells only when a pond or a river is present. A dry disk used to build the water surface
	# out of the land triangles instead, because an empty index list is invalid for an ArrayMesh:
	# a mesh of up to 37 000 vertices, raised on the main thread and then rasterised every frame
	# for the shader to discard every one of its fragments. Dry ground simply has no water now.
	var water_tris: PackedInt32Array = result.get("water_indices", PackedInt32Array())
	if not water_tris.is_empty():
		var local_water := MeshInstance3D.new()
		local_water.mesh = _build_detail_mesh(result.water, result.normals, result.water_uv2, water_tris)
		var water_detail := ShaderMaterial.new()
		water_detail.shader = preload("res://scripts/local_water.gdshader")
		var anchor: Array = job.anchor
		water_detail.set_shader_parameter("wave_phase", Vector2(fposmod((anchor[0] + anchor[1] * 0.7 + anchor[2] * 0.3) * 0.65, TAU), fposmod((anchor[0] * 0.2 + anchor[1] * 0.5 + anchor[2]) * 0.7, TAU)))
		local_water.material_override = water_detail
		detail.add_child(local_water)
	var discard_radius: float = float(job.radius) * 1.05 / RADIUS
	land_material.set_shader_parameter("detail_direction", unit)
	land_material.set_shader_parameter("detail_discard", discard_radius)
	if _rivers_material != null:
		_rivers_material.set_shader_parameter("detail_direction", unit)
		_rivers_material.set_shader_parameter("detail_discard", discard_radius)
	water_material.set_shader_parameter("detail_direction", unit)
	water_material.set_shader_parameter("detail_discard", discard_radius)
	_apply_water_map(result.water_image, unit, job.tangent, job.forward, float(job.map_extent))

## The water surface (km above the planet's radius) under a point given in metres from the planet's centre, or NAN on
## dry ground: the same rule the water mesh and the server use, so what swims is what is drawn as water.
func water_surface_km(coordinates_metres: Array) -> float:
	var radius := sqrt(float(coordinates_metres[0]) * coordinates_metres[0] + float(coordinates_metres[1]) * coordinates_metres[1] + float(coordinates_metres[2]) * coordinates_metres[2])
	if radius <= 0.0 or heightmap.is_empty() or environment.is_empty():
		return NAN
	var direction: Array = [float(coordinates_metres[0]) / radius, float(coordinates_metres[1]) / radius, float(coordinates_metres[2]) / radius]
	var height := elevation64(direction)
	var level := _detail_water_km(direction, Vector3(direction[0], direction[1], direction[2]), height)
	return level if is_finite(level) and level > height else NAN

func ground_position64(coordinates_metres: Array) -> Vector3:
	var radius := sqrt(float(coordinates_metres[0]) * coordinates_metres[0] + float(coordinates_metres[1]) * coordinates_metres[1] + float(coordinates_metres[2]) * coordinates_metres[2])
	var direction: Array = [float(coordinates_metres[0]) / radius, float(coordinates_metres[1]) / radius, float(coordinates_metres[2]) / radius]
	var height := elevation64(direction)
	var projected: Array = []
	for axis in 3:
		projected.append(direction[axis] * (RADIUS + height) * 1000.0)
	var point := _render_position(projected)
	# While a new disk is computed the old vertices sit in the previous origin's frame: the exact height will do.
	if _detail_vertices.is_empty() or _shown_unit == Vector3.ZERO or _detail_pending or _detail_vertices.size() != (_shown_segments + 1) * (_shown_segments + 1):
		return point
	var up := Vector3(direction[0], direction[1], direction[2])
	var unit := _shown_unit
	var reference := Vector3.UP if absf(unit.y) < 0.9 else Vector3.RIGHT
	var tangent := reference.cross(unit).normalized()
	var forward := unit.cross(tangent).normalized()
	var denominator := up.dot(unit)
	if denominator <= 0:
		return point
	var segments := _shown_segments
	var column := int(floor(grid_index(up.dot(tangent) * RADIUS / denominator, segments, _shown_radius)))
	var row := int(floor(grid_index(up.dot(forward) * RADIUS / denominator, segments, _shown_radius)))
	for sample_row in range(maxi(0, row - 1), mini(segments, row + 2)):
		for sample_column in range(maxi(0, column - 1), mini(segments, column + 2)):
			var first := sample_row * (segments + 1) + sample_column
			for triangle in [[first, first + segments + 1, first + 1], [first + 1, first + segments + 1, first + segments + 2]]:
				var hit: Variant = Geometry3D.ray_intersects_triangle(point + up * 0.002, -up, _detail_vertices[triangle[0]], _detail_vertices[triangle[1]], _detail_vertices[triangle[2]])
				if hit is Vector3 and hit.distance_to(point) < 0.002:
					return hit
	return point

func _request_objects(unit: Vector3) -> void:
	if server_url.is_empty():
		return
	_objects_request = HTTPRequest.new()
	_objects_request.timeout = 8.0
	_objects_request.max_redirects = 0
	_objects_request.body_size_limit = 2 * 1024 * 1024
	_objects_request.request_completed.connect(_on_objects_received.bind(_region_generation))
	add_child(_objects_request)
	var point := unit * RADIUS * 1000.0
	var headers := PackedStringArray()
	if not auth_token.is_empty():
		headers.append("Authorization: Bearer " + auth_token)
	if _objects_request.request(server_url + "/world/objects?x=%.9f&y=%.9f&z=%.9f" % [point.x, point.y, point.z], headers) != OK:
		_cancel_objects()
		objects_failed.emit("Surface objects unavailable")

func _on_objects_received(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, generation: int) -> void:
	if generation != _region_generation:
		return
	if is_instance_valid(_objects_request):
		_objects_request.queue_free()
	_objects_request = null
	if result != HTTPRequest.RESULT_SUCCESS or code != 200 or not apply_objects(JSON.parse_string(body.get_string_from_utf8())):
		objects_failed.emit("Surface objects unavailable")
	if _objects_refresh_pending:
		_objects_refresh_pending = false
		refresh_objects()

func apply_objects(data: Variant, force_art := false) -> bool:
	_pending_objects = null
	_deferred_objects = null
	if environment.is_empty() or not data is Dictionary or data.get("version") != 1 or data.get("heightmap_sha256") != environment.heightmap_sha256 or data.get("seed") != environment.seed:
		return false
	if not data.get("objects") is Array or data.objects.size() > MAX_OBJECTS:
		return false
	var identities := {}
	var accepted: Array = []
	for entry: Variant in data.objects:
		if not entry is Dictionary or not entry.get("id") is String or entry.id.is_empty() or identities.has(entry.id) or not entry.get("model") is String or not _models.has(entry.model):
			return false
		identities[entry.id] = true
		if not entry.get("position") is Array or entry.position.size() != 3:
			return false
		for value: Variant in entry.position:
			if not (value is float or value is int) or not is_finite(float(value)) or absf(value) > 7000000.0:
				return false
		var point := Vector3(entry.position[0] / 1000.0, entry.position[1] / 1000.0, entry.position[2] / 1000.0)
		if point.length() < RADIUS - 8.1 or point.length() > RADIUS + 8.1 or (target != Vector3.ZERO and point.normalized().distance_to(target.normalized()) * RADIUS > _detail_radius * 1.2):
			return false
		for key in ["scale_m", "yaw", "collision_radius_m", "biome"]:
			var value: Variant = entry.get(key)
			if not (value is float or value is int) or not is_finite(float(value)):
				return false
		if entry.scale_m <= 0 or entry.scale_m > 20 or entry.yaw < 0 or entry.yaw > TAU or entry.collision_radius_m < 0 or entry.collision_radius_m > 20 or entry.biome < 0 or entry.biome > 7 or entry.biome != floor(entry.biome):
			return false
		# Farm animals graze wherever their settlement is. An empty biomes list means the
		# model is overlay-only (e.g. Early Dynastic wildlife): the server may place it
		# in any biome, and the catalog does not spawn it from global biome weights.
		# Skip a mismatched biome instead of rejecting the whole region: dry datadisk
		# patches over coarse river/sea cells can still carry beach overlay flora.
		var allowed: Array = _models[entry.model].biomes
		if not ":farm:" in entry.id and not allowed.is_empty() and not BIOMES[int(entry.biome)] in allowed:
			continue
		if entry.has("wander") and _parse_route(entry.wander).is_empty():
			return false
		accepted.append(entry)
	if packs != null:
		# The browser build downloads the models by need: the answer waits for the packs of the models it draws and is then applied.
		var art := _art_of(data, accepted)
		if not art.is_empty() and not force_art:
			# Only the nearest models are waited for, and not for long: the rest is drawn when it arrives.
			var urgent := _nearest_art(accepted, art)
			if urgent.is_empty():
				urgent = art.slice(0, GATE_PACKS)
			_pending_objects = data
			_pending_art = urgent
			packs.request(urgent, packs.URGENT)
			packs.request(art, packs.NEAR)
			get_tree().create_timer(GATE_SECONDS).timeout.connect(_gate_expired.bind(data))
			return true
		if not art.is_empty():
			_deferred_objects = data
			_deferred_art = art
		# Models that could not be had (a pack failed for good) are left out.
		accepted = accepted.filter(func(entry: Dictionary) -> bool: return not packs.is_missing(_models[entry.model].scene))
	_clock_offset_ms = _server_offset(data.get("server_time_ms"))
	_clear_objects(true)
	for entry: Dictionary in accepted:
		_place_object(entry)
	_apply_far(data.get("far"))
	if not apply_memorials(data.get("memorials", [])):
		return false
	apply_npcs(data.get("npcs", []))
	apply_props(data.get("props", []))
	apply_areas(data.get("areas", []))
	apply_loot(data.get("loot", []))
	if not apply_terrains(data.get("terrains", [])):
		return false
	objects_loaded = true
	_start_prefetch()
	return true

## The resources of the packs that an answer of /world/objects draws: the scenes of its objects (`accepted`, or the raw list when
## only the models are wanted) and of its far scenery, and its 0 A.D. props. Only those whose pack is not mounted.
func _art_of(data: Dictionary, entries: Array) -> Array[String]:
	var list: Array[String] = []
	if packs == null:
		return list
	var keys: Array = []
	for entry: Variant in entries:
		if entry is Dictionary and entry.get("model") is String:
			keys.append(entry.model)
	var far: Variant = data.get("far")
	if far is Array:
		for entry: Variant in far:
			if entry is Dictionary and entry.get("model") is String:
				keys.append(entry.model)
	var seen := {}
	for key: String in keys:
		if seen.has(key) or not _models.has(key):
			continue
		seen[key] = true
		var scene: String = _models[key].scene
		if packs.is_missing(scene):
			list.append(scene)
	var props: Variant = data.get("props")
	if props is Array:
		for entry: Variant in props:
			if not entry is Dictionary or not entry.get("model") is String:
				continue
			var path := ""
			if entry.model.begins_with("zeroad."):
				path = packs.resolve_name(entry.model.substr(7))
			elif entry.model.begins_with("quaternius."):
				path = packs.quaternius_prop(entry.model.substr(11))
			if not path.is_empty() and packs.is_missing(path) and not path in list:
				list.append(path)
	return list

## The scenes of `art` that the objects nearest to the player use (at most GATE_PACKS), the props' scenes not among them.
func _nearest_art(entries: Array, art: Array[String]) -> Array[String]:
	var nearest := {}
	for entry: Dictionary in entries:
		var scene: String = _models[entry.model].scene
		if not scene in art:
			continue
		var point := Vector3(entry.position[0], entry.position[1], entry.position[2]).normalized()
		var distance := point.distance_to(target.normalized()) if target != Vector3.ZERO else 0.0
		nearest[scene] = minf(distance, nearest.get(scene, INF))
	var scenes: Array = nearest.keys()
	scenes.sort_custom(func(a: String, b: String) -> bool: return nearest[a] < nearest[b])
	var list: Array[String] = []
	for scene: String in scenes.slice(0, GATE_PACKS):
		list.append(scene)
	return list

## The first scene has waited long enough: it is drawn with what is there.
func _gate_expired(data: Variant) -> void:
	if _pending_objects == null or not is_same(_pending_objects, data):
		return
	_pending_objects = null
	if not apply_objects(data, true):
		objects_failed.emit("Surface objects unavailable")

## A pack was mounted or failed: an answer that waits for its models is applied when they are all there (or cannot be had).
func _on_art_changed(_pack_id: String) -> void:
	if _pending_objects == null and _deferred_objects != null and not _deferred_queued:
		_deferred_queued = true
		get_tree().create_timer(REDRAW_SECONDS).timeout.connect(_redraw_deferred)
	if _pending_objects == null or _art_check_queued:
		return
	_art_check_queued = true
	_check_pending_art.call_deferred()

## Models that were missing from the drawn answer have arrived: it is drawn again with them (one redraw per few seconds).
func _redraw_deferred() -> void:
	_deferred_queued = false
	if _deferred_objects == null or _pending_objects != null or packs == null:
		return
	var data: Variant = _deferred_objects
	var left: Array[String] = packs.missing(_deferred_art)
	if left.size() == _deferred_art.size():
		return
	if not apply_objects(data, true):
		objects_failed.emit("Surface objects unavailable")

func _check_pending_art() -> void:
	_art_check_queued = false
	if _pending_objects == null or packs == null:
		return
	var left: Array[String] = packs.missing(_pending_art)
	if left.is_empty() or packs.all_failed(left):
		var data: Variant = _pending_objects
		_pending_objects = null
		if not apply_objects(data, true):
			objects_failed.emit("Surface objects unavailable")

## How much of the models that the waiting answer needs has arrived (0 when none waits), for the loading bar.
func art_fraction() -> float:
	if packs == null or _pending_objects == null:
		return 0.0
	return packs.progress_of(_pending_art)

## Places the player is going to (server positions in metres, from the quest markers): their objects are read in the background
## only to learn which models they need, and those packs are asked for before the player gets there.
var _prefetch_candidates: Array = []
var _background_started := false

func prefetch_places(positions: Array) -> void:
	_prefetch_candidates = positions.duplicate()
	_start_prefetch()

func _start_prefetch() -> void:
	if packs == null or not packs.manifest_ready or not objects_loaded or server_url.is_empty() or target == Vector3.ZERO:
		return
	for position: Variant in _prefetch_candidates:
		if not position is Array or position.size() != 3:
			continue
		var point := Vector3(float(position[0]), float(position[1]), float(position[2]))
		if not is_finite(point.length()) or point.length() < 1.0:
			continue
		var key := "%d:%d:%d" % [roundi(point.x / 400.0), roundi(point.y / 400.0), roundi(point.z / 400.0)]
		if _prefetched.has(key):
			continue
		_prefetched[key] = true
		# What lies within the detail disk of the player was asked for with the first scene.
		var distance_km := point.normalized().distance_to(target.normalized()) * RADIUS
		if distance_km < _detail_radius:
			continue
		_prefetch_queue.append([distance_km, point])
	_prefetch_queue.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	_next_prefetch()
	if not _background_started:
		_background_started = true
		# Whatever is left is fetched when the player has been playing a while: the quiet time of the connection.
		get_tree().create_timer(20.0).timeout.connect(func() -> void:
			if packs != null:
				packs.request_all(packs.BACKGROUND))

func _next_prefetch() -> void:
	if _prefetch_queue.is_empty() or is_instance_valid(_prefetch_request) or server_url.is_empty():
		return
	var point: Vector3 = _prefetch_queue.pop_front()[1]
	_prefetch_request = HTTPRequest.new()
	_prefetch_request.timeout = 8.0
	_prefetch_request.max_redirects = 0
	_prefetch_request.body_size_limit = 2 * 1024 * 1024
	add_child(_prefetch_request)
	_prefetch_request.request_completed.connect(_on_prefetch_received)
	var headers := PackedStringArray()
	if not auth_token.is_empty():
		headers.append("Authorization: Bearer " + auth_token)
	if _prefetch_request.request(server_url + "/world/objects?x=%.9f&y=%.9f&z=%.9f" % [point.x, point.y, point.z], headers) != OK:
		_prefetch_request.queue_free()
		_prefetch_request = null

func _on_prefetch_received(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if is_instance_valid(_prefetch_request):
		_prefetch_request.queue_free()
	_prefetch_request = null
	if result == HTTPRequest.RESULT_SUCCESS and code == 200 and packs != null:
		var data: Variant = JSON.parse_string(body.get_string_from_utf8())
		if data is Dictionary and data.get("objects") is Array:
			packs.request(_art_of(data, data.objects), packs.NEAR)
	# One place at a time, a little apart.
	await get_tree().create_timer(1.0).timeout
	_next_prefetch()

func _request_memorials() -> void:
	if server_url.is_empty() or target == Vector3.ZERO or not objects_loaded or is_instance_valid(_memorial_request):
		return
	_memorial_request = HTTPRequest.new()
	_memorial_request.timeout = 4.0
	_memorial_request.max_redirects = 0
	_memorial_request.body_size_limit = 65536
	_memorial_request.request_completed.connect(_on_memorials_received.bind(_region_generation))
	add_child(_memorial_request)
	var point := target.normalized() * RADIUS * 1000.0
	if _memorial_request.request(server_url + "/world/memorials?x=%.9f&y=%.9f&z=%.9f" % [point.x, point.y, point.z]) != OK:
		_memorial_request.queue_free()
		_memorial_request = null

func _on_memorials_received(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, generation: int) -> void:
	if generation != _region_generation:
		return
	if is_instance_valid(_memorial_request):
		_memorial_request.queue_free()
	_memorial_request = null
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		apply_memorials(JSON.parse_string(body.get_string_from_utf8()))

## Requests the portals near the region; also called when a pact changes.
func refresh_portals() -> void:
	if server_url.is_empty() or target == Vector3.ZERO or not objects_loaded or is_instance_valid(_portal_request):
		return
	_portal_request = HTTPRequest.new()
	_portal_request.timeout = 4.0
	_portal_request.max_redirects = 0
	_portal_request.body_size_limit = 65536
	_portal_request.request_completed.connect(_on_portals_received.bind(_region_generation))
	add_child(_portal_request)
	var point := target.normalized() * RADIUS * 1000.0
	if _portal_request.request(server_url + "/world/portals?x=%.9f&y=%.9f&z=%.9f" % [point.x, point.y, point.z]) != OK:
		_portal_request.queue_free()
		_portal_request = null

func _on_portals_received(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, generation: int) -> void:
	if generation != _region_generation:
		return
	if is_instance_valid(_portal_request):
		_portal_request.queue_free()
	_portal_request = null
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		apply_portals(JSON.parse_string(body.get_string_from_utf8()))

## Draws the portals the server reports: under construction, open and closed ruins.
func apply_portals(data: Variant) -> bool:
	if not data is Array or data.size() > 64:
		return false
	for entry: Variant in data:
		if not entry is Dictionary or not entry.get("name") is String or not entry.get("peer") is String or not entry.get("state") in PORTAL_STATES or not entry.get("position") is Array or entry.position.size() != 3:
			return false
		for value: Variant in entry.position:
			if not (value is float or value is int) or not is_finite(float(value)) or absf(value) > 7000000.0:
				return false
		var point := Vector3(entry.position[0], entry.position[1], entry.position[2]) / 1000.0
		if point.length() < RADIUS - 8.1 or point.length() > RADIUS + 8.1:
			return false
	if data == _portal_entries:
		return true
	for child in portals.get_children():
		portals.remove_child(child)
		child.queue_free()
	_portal_entries = data.duplicate(true)
	var scene: PackedScene = load(PORTAL_MODEL)
	for entry: Dictionary in data:
		var placement := Node3D.new()
		placement.name = "Portal_" + String(entry.name).validate_node_name()
		placement.position = _render_position(entry.position)
		var up := Vector3(entry.position[0], entry.position[1], entry.position[2]).normalized()
		placement.quaternion = Quaternion(Vector3.UP, up) * Quaternion(Vector3.UP, float(String(entry.name).hash() % 628) / 100.0)
		placement.scale = Vector3.ONE * PORTAL_SCALE_M / 1000.0
		var model: Node3D = scene.instantiate()
		_tint_portal(model, entry.state)
		placement.add_child(model)
		portals.add_child(placement)
	return true

## Open portals glow, portals under construction are plain metal and ruins are dark.
func _tint_portal(model: Node, state: String) -> void:
	for instance: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		for surface in instance.mesh.get_surface_count():
			var source := instance.get_active_material(surface)
			if not source is StandardMaterial3D:
				continue
			var material := source.duplicate() as StandardMaterial3D
			match state:
				"open":
					material.emission_enabled = true
					material.emission = Color(0.2, 0.8, 1.0)
					material.emission_energy_multiplier = 1.4
				"closed":
					material.albedo_color = Color(0.35, 0.35, 0.38)
			instance.set_surface_override_material(surface, material)

func apply_memorials(data: Variant) -> bool:
	if not data is Array or data.size() > 128:
		return false
	var identities := {}
	for entry: Variant in data:
		if not entry is Dictionary or not entry.get("id") is String or not entry.id.is_valid_int() or int(entry.id) <= 0 or identities.has(entry.id) or not entry.get("player_name") is String or not MEMORIALS.MODELS.has(entry.get("kind")):
			return false
		identities[entry.id] = true
		if not entry.get("position") is Array or entry.position.size() != 3:
			return false
		for value: Variant in entry.position:
			if not (value is float or value is int) or not is_finite(float(value)) or absf(value) > 7000000.0:
				return false
		var point := Vector3(entry.position[0], entry.position[1], entry.position[2]) / 1000.0
		if point.length() < RADIUS - 8.1 or point.length() > RADIUS + 8.1 or (target != Vector3.ZERO and point.normalized().distance_to(target.normalized()) * RADIUS > _detail_radius * 1.02):
			return false
	if data == _memorial_entries:
		return true
	for child in memorials.get_children():
		memorials.remove_child(child)
		child.queue_free()
	_memorial_entries = data.duplicate(true)
	for entry: Dictionary in data:
		var placement := Node3D.new()
		placement.name = "Grave" + entry.id
		placement.position = _render_position(entry.position)
		var up := Vector3(entry.position[0], entry.position[1], entry.position[2]).normalized()
		placement.quaternion = Quaternion(Vector3.UP, up)
		# Kenney graveyard meshes are authored near 1 m; player memorials need to read at a glance.
		placement.scale = Vector3.ONE * MEMORIAL_SCALE_M / 1000.0
		placement.add_child(MEMORIALS.create_memorial(entry.kind))
		memorials.add_child(placement)
	return true

## Characters of the story. A malformed entry is skipped; it never spoils the region.
func apply_npcs(data: Variant) -> bool:
	# A region asked for again lists mostly the same characters. A character that looks the same keeps its node, its model
	# and its animation player: building one costs several milliseconds, and thirty of them stopped the game for a fifth of a
	# second at every refresh while walking.
	var old := {}
	for index in mini(_npc_entries.size(), npcs.get_child_count()):
		old[String(_npc_entries[index].get("id", ""))] = [_npc_entries[index], npcs.get_child(index)]
	for pair: Array in old.values():
		npcs.remove_child(pair[1])
	_npc_entries.clear()
	_npc_walkers.clear()
	_followers.clear()
	var accepted_list: bool = data is Array and data.size() <= MAX_NPCS
	var result := _apply_npcs_listed(data if accepted_list else [], old)
	for pair: Array in old.values():
		if is_instance_valid(pair[1]):
			pair[1].queue_free()
	for id: String in _follow_state.keys():
		var following := false
		for follower: Dictionary in _followers:
			following = following or follower.id == id
		if not following:
			_follow_state.erase(id)
	npcs_changed.emit()
	return accepted_list and result

func _apply_npcs_listed(data: Array, old: Dictionary) -> bool:
	var identities := {}
	for entry: Variant in data:
		if not entry is Dictionary or not entry.get("id") is String or entry.id.is_empty() or identities.has(entry.id) or not entry.get("name_key") is String:
			continue
		if not entry.get("character") is String or not CHARACTERS.is_valid(entry.character) or not entry.get("position") is Array or entry.position.size() != 3:
			continue
		var finite := true
		for value: Variant in entry.position:
			finite = finite and (value is float or value is int) and is_finite(float(value)) and absf(value) <= 7000000.0
		for key in ["yaw", "scale_m"]:
			finite = finite and (entry.get(key) is float or entry.get(key) is int) and is_finite(float(entry[key]))
		if not finite or entry.scale_m <= 0 or entry.scale_m > 6 or entry.yaw < 0 or entry.yaw > TAU:
			continue
		var point := Vector3(entry.position[0], entry.position[1], entry.position[2]) / 1000.0
		if point.length() < RADIUS - 8.1 or point.length() > RADIUS + 8.1:
			continue
		identities[entry.id] = true
		var kept: Variant = old.get(entry.id)
		if kept != null and is_instance_valid(kept[1]) and _same_npc(kept[0], entry):
			if _keep_npc(kept[1], entry, point):
				old.erase(entry.id)
				continue
		var model := CHARACTERS.create_model(entry.character, false)
		if model == null:
			continue
		var placement := Node3D.new()
		placement.name = ("Npc" + entry.id).validate_node_name()
		placement.position = _render_position(entry.position)
		placement.quaternion = Quaternion(Vector3.UP, point.normalized()) * Quaternion(Vector3.UP, entry.yaw)
		placement.scale = Vector3.ONE * (float(entry.scale_m) / 1.8) / 1000.0
		placement.add_child(model)
		_attach_face(model)
		var label := Label3D.new()
		label.name = "Name"
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.pixel_size = 0.006
		label.font_size = 40
		label.outline_size = 12
		# Just above the head, whatever the character pack's proportions.
		var head := CHARACTERS.head_height(model)
		label.position = Vector3(0, head * 1.08, 0)
		label.no_depth_test = false
		label.text = _npc_name(entry.name_key)
		placement.add_child(label)
		_attach_health_bar(placement, entry, head)
		npcs.add_child(placement)
		_npc_entries.append(entry.duplicate(true))
		_register_follower(entry, _npc_entries.size() - 1, placement, _npc_player(model))
		if entry.has("wander"):
			var route := _parse_route(entry.wander)
			if not route.is_empty():
				_npc_walkers.append({
					"id": entry.id,
					"index": _npc_entries.size() - 1,
					"route": route,
					"walking": false,
					"player": _npc_player(model),
					"gesture_until": 0,
					"gesture_clip": "",
				})
		if entry.get("model") != null and fetch_media.is_valid() and preload("res://scripts/story_client.gd").valid_media_url(entry.model) and entry.model.ends_with(".glb"):
			fetch_media.call(entry.model)
	return true

## A character the server says follows the player keeps the place it has walked to, unless the list puts it far from there
## (a new journey, or the player jumped far): then it starts where the list says.
func _register_follower(entry: Dictionary, index: int, placement: Node3D, player: AnimationPlayer) -> void:
	if entry.get("follow") != true:
		return
	var listed := Vector3(entry.position[0], entry.position[1], entry.position[2])
	var held: Vector3 = _follow_state.get(entry.id, listed)
	if held.distance_to(listed) > FOLLOW_SNAP_M:
		held = listed
	_follow_state[entry.id] = held
	_npc_entries[index].position = [held.x, held.y, held.z]
	placement.position = _npc_render_position([held.x, held.y, held.z])
	_followers.append({"id": entry.id, "index": index, "player": player, "moving": false, "running": false})

## Walks the followers to the player and lets them stand beside them: at a pace that grows with the distance, turned the way
## they go (to the player when they stand), with the walking clip while they move and the idle one when they have arrived.
func _follow_player(delta: float) -> void:
	if _followers.is_empty() or follow_target == Vector3.ZERO:
		return
	for follower: Dictionary in _followers:
		var index: int = follower.index
		if index >= npcs.get_child_count() or index >= _npc_entries.size() or _held_npcs.has(follower.id):
			continue
		var node := npcs.get_child(index) as Node3D
		var position: Vector3 = _follow_state.get(follower.id, follow_target)
		var up := position.normalized()
		var to := follow_target - position
		to -= up * to.dot(up)
		var distance := to.length()
		if distance > FOLLOW_SNAP_M:
			position = follow_target
			distance = 0.0
		var speed := 0.0
		if distance > FOLLOW_STOP_M:
			speed = clampf((distance - FOLLOW_STOP_M) * 0.9 + 1.2, 1.2, FOLLOW_MAX_SPEED_M_S)
			var step := minf(speed * delta, distance - FOLLOW_STOP_M)
			# Along the ground at the player's height: they walk the same ground within a few metres.
			position = (position + to / distance * step).normalized() * follow_target.length()
		_follow_state[follower.id] = position
		node.position = _npc_render_position([position.x, position.y, position.z])
		_npc_entries[index].position = [position.x, position.y, position.z]
		if distance > 0.05:
			# Models face +Z, and a basis that looks at a point has -Z pointing there.
			var facing := Basis.looking_at(-(to / distance), position.normalized()).get_rotation_quaternion()
			node.quaternion = node.quaternion.slerp(facing, minf(1.0, delta * (6.0 if speed > 0.0 else 3.0)))
		var moving := speed > 0.0
		var running := speed > 1.55
		if moving != follower.moving or running != follower.running:
			follower.moving = moving
			follower.running = running
			_play_npc(follower.player, speed)

## Two lists name the same character when nothing that shapes its model or its name changed.
func _same_npc(before: Dictionary, after: Dictionary) -> bool:
	for key in ["character", "model", "name_key", "scale_m"]:
		if before.get(key) != after.get(key):
			return false
	return true

## Puts a character that is already built where the new list says, with its route and health; false when it cannot be kept.
func _keep_npc(placement: Node3D, entry: Dictionary, point: Vector3) -> bool:
	var model: Node3D = null
	for child in placement.get_children():
		if child is Node3D and not child is Label3D and child.name != "HealthBar":
			model = child
	if model == null:
		return false
	placement.position = _render_position(entry.position)
	placement.quaternion = Quaternion(Vector3.UP, point.normalized()) * Quaternion(Vector3.UP, entry.yaw)
	var label := placement.get_node_or_null("Name") as Label3D
	if label != null:
		label.text = _npc_name(entry.name_key)
	var held := _npc_entries.size()
	npcs.add_child(placement)
	_npc_entries.append(entry.duplicate(true))
	var head := (label.position.y / 1.08) if label != null else 1.7
	if entry.get("health") != null or placement.get_node_or_null("HealthBar") != null:
		_attach_health_bar(placement, entry, head)
	_register_follower(entry, held, placement, _npc_player(model))
	if entry.has("wander"):
		var route := _parse_route(entry.wander)
		if not route.is_empty():
			_npc_walkers.append({
				"id": entry.id,
				"index": held,
				"route": route,
				"walking": false,
				"player": _npc_player(model),
				"gesture_until": 0,
				"gesture_clip": "",
			})
	return true

## A character model arrived: it replaces the pack character of the NPCs that name it.
## Only the NPCs of the current region are looked at, so a late answer cannot change anything else.
func media_ready(url: String, resource: Resource) -> void:
	if not resource is PackedScene or not url.ends_with(".glb"):
		return
	if _structure_waiting.has(url):
		_structure_ready(url, resource)
		return
	for index in _npc_entries.size():
		if _npc_entries[index].get("model") != url:
			continue
		var placement := npcs.get_child(index)
		var model := (resource as PackedScene).instantiate() as Node3D
		if model == null:
			continue
		for child in placement.get_children():
			if child is Node3D and not child is Label3D and child.name != "HealthBar":
				placement.remove_child(child)
				child.queue_free()
		# A datadisk's model is authored in metres; the pack characters are larger in client units.
		model.scale *= CHARACTERS.GLTF_UNITS_PER_METRE
		placement.add_child(model)
		_attach_face(model)
		# A rigged datadisk model breathes and looks around; one without clips stays as it is.
		var clips := _animate(model, "Idle", String(_npc_entries[index].id))
		for walker in _npc_walkers:
			if walker.index == index:
				walker.player = clips
				walker.walking = false
		var label := placement.get_node_or_null("Name") as Label3D
		var head := CHARACTERS.head_height(model) * model.scale.y
		if label != null:
			label.position = Vector3(0, head * 1.08, 0)
		_attach_health_bar(placement, _npc_entries[index], head)

## Half-metre bar, twenty centimetres above the head: green for a friend (escort), red for a foe.
## Billboard materials keep only the node's origin (Godot drops ancestor scale), and NPC placements
## are scaled to kilometres (~0.001), so mesh sizes are authored in km (metres × 0.001).
func _attach_health_bar(placement: Node3D, entry: Dictionary, head: float) -> void:
	var old := placement.get_node_or_null("HealthBar")
	if old != null:
		placement.remove_child(old)
		old.queue_free()
	var health: Variant = entry.get("health")
	if not health is Dictionary:
		return
	var current: Variant = health.get("current")
	var maximum: Variant = health.get("max")
	var relation := str(health.get("relation", ""))
	if not (current is float or current is int) or not (maximum is float or maximum is int):
		return
	var max_hp := float(maximum)
	if max_hp <= 0.0:
		return
	var ratio := clampf(float(current) / max_hp, 0.0, 1.0)
	# Placement local units → km via placement.scale; 1 m of height above the head in those units.
	var metres_to_local := 0.001 / maxf(placement.scale.x, 0.000001)
	var km := 0.001
	var root := Node3D.new()
	root.name = "HealthBar"
	root.position = Vector3(0, head * 1.08 + HEALTH_BAR_ABOVE_HEAD_M * metres_to_local, 0)
	var bg := MeshInstance3D.new()
	var bg_mesh := BoxMesh.new()
	bg_mesh.size = Vector3(HEALTH_BAR_LENGTH_M * km, HEALTH_BAR_HEIGHT_M * km, HEALTH_BAR_HEIGHT_M * 0.3 * km)
	bg.mesh = bg_mesh
	var bg_mat := StandardMaterial3D.new()
	bg_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bg_mat.albedo_color = Color(0.08, 0.08, 0.1, 0.85)
	bg_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bg_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	bg.material_override = bg_mat
	root.add_child(bg)
	var fill := MeshInstance3D.new()
	var fill_mesh := BoxMesh.new()
	var fill_length := HEALTH_BAR_LENGTH_M * 0.94 * maxf(ratio, 0.02)
	fill_mesh.size = Vector3(fill_length * km, HEALTH_BAR_HEIGHT_M * 0.7 * km, HEALTH_BAR_HEIGHT_M * 0.35 * km)
	fill.mesh = fill_mesh
	# Left-align the fill inside the background while billboarded (offsets also in km).
	fill.position = Vector3(-0.5 * (HEALTH_BAR_LENGTH_M - fill_length) * km, 0, 0.001 * km)
	var fill_mat := StandardMaterial3D.new()
	fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fill_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	if relation == "friend":
		fill_mat.albedo_color = Color(0.28, 0.88, 0.35)
	else:
		fill_mat.albedo_color = Color(0.92, 0.22, 0.2)
	fill.material_override = fill_mat
	root.add_child(fill)
	placement.add_child(root)

## Updates one character's health bar from a server or event payload without rebuilding the region.
func set_npc_health(npc_id: String, current: int, maximum: int, relation: String) -> void:
	var index := -1
	for i in _npc_entries.size():
		var entry_id := str(_npc_entries[i].get("id", ""))
		if entry_id == npc_id:
			index = i
			break
		if ":" in entry_id and entry_id.get_slice(":", 1) == npc_id:
			index = i
			break
		if ":" in npc_id and npc_id.get_slice(":", 1) == entry_id:
			index = i
			break
	if index < 0 or index >= npcs.get_child_count():
		return
	var entry: Dictionary = _npc_entries[index]
	var was_hostile := entry.get("health") is Dictionary and str(entry.health.get("relation", "")) == "foe"
	if current >= maximum and relation != "foe":
		entry.erase("health")
	else:
		entry["health"] = {"current": current, "max": maximum, "relation": relation}
	_npc_entries[index] = entry
	var placement := npcs.get_child(index) as Node3D
	var label := placement.get_node_or_null("Name") as Label3D
	var head := 1.6
	if label != null:
		head = label.position.y / 1.08
	_attach_health_bar(placement, entry, head)
	var is_hostile := relation == "foe" and entry.has("health")
	if was_hostile != is_hostile:
		npcs_changed.emit()

## Applies health fields from a fresh `/world/objects` npc list onto the current characters.
func sync_npc_health(data: Variant) -> void:
	if not data is Array:
		return
	for entry: Variant in data:
		if not entry is Dictionary or not entry.get("id") is String:
			continue
		var health: Variant = entry.get("health")
		if health == null:
			# Apology or healed escort: hide the bar once the server stops announcing it.
			set_npc_health(entry.id, 100, 100, "friend")
			continue
		if not health is Dictionary:
			continue
		var current: Variant = health.get("current")
		var maximum: Variant = health.get("max")
		var relation := str(health.get("relation", "foe"))
		if (current is float or current is int) and (maximum is float or maximum is int):
			set_npc_health(entry.id, int(current), int(maximum), relation)

## Landscape patches the server announces for the region (ADR 0013): their grids are the
## disk's own 16-bit PNGs, fetched apart from `fetch_media` (which would hand over Godot's
## half-float image and lose the decimetre step), and kept while the region keeps naming them.
## Whether the announced landscape patches are the ones already held (the region asks again as the player walks): then
## nothing changes, and above all the worker computing the detail disk is not waited for.
func _same_patches(patches: Array) -> bool:
	if patches.size() != _terrain_patches.size():
		return false
	for index in patches.size():
		var fresh: Dictionary = patches[index]
		var held: Dictionary = _terrain_patches[index]
		for key in ["place", "anchor", "anchor_height_m", "extent", "offset", "feather", "heightmap_url", "water_url", "clear_url", "map_url"]:
			if fresh.get(key) != held.get(key):
				return false
	return true

func apply_terrains(data: Variant) -> bool:
	if not data is Array or data.size() > 8:
		return false
	var patches := []
	for entry: Variant in data:
		if not entry is Dictionary or not entry.get("place") is String or entry.place.is_empty() \
				or not entry.get("position") is Array or entry.position.size() != 3:
			return false
		for value: Variant in entry.position:
			if not (value is float or value is int) or not is_finite(float(value)) or absf(float(value)) > 7000000.0:
				return false
		if not entry.get("height_m") is float or not is_finite(entry.height_m):
			return false
		if not entry.get("extent_m") is Array or entry.extent_m.size() != 2 or not entry.get("offset_m") is Array or entry.offset_m.size() != 2:
			return false
		for key in ["extent_m", "offset_m"]:
			for value: Variant in entry[key]:
				if not (value is float or value is int) or not is_finite(float(value)):
					return false
		if entry.extent_m[0] < 100.0 or entry.extent_m[0] > 10000.0 or entry.extent_m[1] < 100.0 or entry.extent_m[1] > 10000.0:
			return false
		if absf(float(entry.offset_m[0])) > 5000.0 or absf(float(entry.offset_m[1])) > 5000.0:
			return false
		if not entry.get("feather_m") is float or not is_finite(entry.feather_m) or entry.feather_m < 10.0 or entry.feather_m > 500.0:
			return false
		if not entry.get("visible_m") is float or not is_finite(entry.visible_m) or entry.visible_m < 100.0 or entry.visible_m > 5000.0:
			return false
		if not entry.get("heightmap") is String or not preload("res://scripts/story_client.gd").valid_media_url(entry.heightmap) or not entry.heightmap.ends_with(".png"):
			return false
		if entry.get("water") != null and (not entry.water is String or not preload("res://scripts/story_client.gd").valid_media_url(entry.water) or not entry.water.ends_with(".png")):
			return false
		if entry.get("clear") != null and (not entry.clear is String or not preload("res://scripts/story_client.gd").valid_media_url(entry.clear) or not entry.clear.ends_with(".png")):
			return false
		if entry.get("map") != null and (not entry.map is String or not preload("res://scripts/story_client.gd").valid_media_url(entry.map) or not entry.map.ends_with(".png")):
			return false
		var anchor := Vector3(entry.position[0], entry.position[1], entry.position[2]) / 1000.0
		patches.append({
			"place": entry.place,
			"anchor": [anchor.x, anchor.y, anchor.z],
			"anchor_height_m": float(entry.height_m),
			"extent": [float(entry.extent_m[0]), float(entry.extent_m[1])],
			"offset": [float(entry.offset_m[0]), float(entry.offset_m[1])],
			"feather": float(entry.feather_m),
			# The axes turn a unit direction: the anchor is a position, not yet one.
			"axes": _terrain_axes([anchor.normalized().x, anchor.normalized().y, anchor.normalized().z]),
			"heightmap_url": entry.heightmap,
			"water_url": entry.get("water", ""),
			"clear_url": entry.get("clear", ""),
			"map_url": entry.get("map", ""),
			"map_image": null,
			"grid": null,
			"water_grid": null,
			"clear_image": null,
			"width": 0,
			"height": 0
		})
	if _same_patches(patches):
		return true
	_stop_detail_work()
	for patch: Dictionary in patches:
		var old: Dictionary = {}
		for previous: Dictionary in _terrain_patches:
			if previous.place == patch.place:
				old = previous
		if not old.is_empty() and old.heightmap_url == patch.heightmap_url and old.water_url == patch.water_url and old.get("clear_url", "") == patch.clear_url:
			patch.grid = old.grid
			patch.water_grid = old.water_grid
			patch.clear_image = old.get("clear_image")
			if old.get("map_url", "") == patch.map_url:
				patch.map_image = old.get("map_image")
			patch.width = old.width
			patch.height = old.height
	_terrain_patches = patches
	_build_rivers()
	var rebuild := false
	for patch: Dictionary in patches:
		if patch.grid == null:
			_terrain_fetch(patch.heightmap_url)
		else:
			rebuild = true
		if patch.water_url != "" and patch.water_grid == null:
			_terrain_fetch(patch.water_url)
		if patch.clear_url != "" and patch.clear_image == null:
			_terrain_fetch(patch.clear_url)
		if patch.map_url != "" and patch.map_image == null:
			_terrain_fetch(patch.map_url)
	_update_patch_water()
	if rebuild:
		_build_detail()
	return true

## Downloads one terrain grid; the answer is decoded into the patch that asked for it.
func _terrain_fetch(url: String) -> void:
	if server_url.is_empty() or _terrain_requests.has(url) or url.is_empty():
		return
	var request := HTTPRequest.new()
	request.timeout = 15.0
	request.max_redirects = 0
	request.body_size_limit = 4 << 20
	if _terrain_requests.is_empty() and _decoding == 0:
		_patch_files = 0
	_patch_files += 1
	_terrain_requests[url] = request
	add_child(request)
	request.request_completed.connect(_terrain_received.bind(url))
	if request.request(server_url + url) != OK:
		request.queue_free()
		_terrain_requests.erase(url)

func _terrain_received(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, url: String) -> void:
	_stop_detail_work()
	if _terrain_requests.get(url) is HTTPRequest:
		(_terrain_requests[url] as HTTPRequest).queue_free()
		_terrain_requests.erase(url)
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var map_received := false
	for patch: Dictionary in _terrain_patches:
		if url == String(patch.get("map_url", "")):
			var picture := Image.new()
			if picture.load_png_from_buffer(body) != OK or picture.get_width() < 16 or picture.get_height() < 16 or picture.get_width() * picture.get_height() > 4 << 20:
				return
			patch.map_image = picture
			map_received = true
	if map_received:
		# The coarse picture of the minimap leaves the ground of such a patch to the map: baked again without it.
		_publish_patch_map()
		_build_detail()
		return
	var clear_only := false
	for patch: Dictionary in _terrain_patches:
		if url == String(patch.get("clear_url", "")):
			var image := Image.new()
			if image.load_png_from_buffer(body) != OK:
				return
			patch.clear_image = image
			clear_only = true
	if clear_only:
		if async_detail:
			# The detail worker bakes this picture as part of its own job: baking it here froze the main thread.
			_build_detail()
		elif target != Vector3.ZERO:
			var unit := target.normalized()
			var reference := Vector3.UP if absf(unit.y) < 0.9 else Vector3.RIGHT
			var tangent := reference.cross(unit).normalized()
			_bake_water_map(unit, tangent, unit.cross(tangent).normalized())
		return
	if not async_detail:
		_terrain_apply(url, _terrain_decode_png16(body))
		return
	# Decoding a raster of a few million samples in GDScript takes seconds: a worker does it and the grid is
	# applied on the main thread when it is ready, so the picture does not freeze while the client waits.
	if _decoding == 0:
		_detail_mutex.lock()
		_decode_done = 0
		_decode_total = 0
		_detail_mutex.unlock()
	_decoding += 1
	_decode_tasks.append(WorkerThreadPool.add_task(func() -> void: _terrain_decoded.call_deferred(url, _terrain_decode_png16(body))))

func _terrain_decoded(url: String, grid: Array) -> void:
	_decoding = maxi(_decoding - 1, 0)
	if _decoding == 0:
		for id: int in _decode_tasks:
			WorkerThreadPool.wait_for_task_completion(id)
		_decode_tasks.clear()
	if is_inside_tree():
		_terrain_apply(url, grid)

## Puts a decoded raster into the patches that asked for `url` and builds the detail disk from them.
func _terrain_apply(url: String, grid: Array) -> void:
	if grid.is_empty():
		return
	_stop_detail_work()
	for patch: Dictionary in _terrain_patches:
		var water: bool = url == String(patch.water_url)
		if not water and url != String(patch.heightmap_url):
			continue
		if patch.width > 0 and (patch.width != grid[0] or patch.height != grid[1]):
			continue
		patch.width = grid[0]
		patch.height = grid[1]
		if water:
			patch.water_grid = grid[2]
		else:
			patch.grid = grid[2]
	_update_patch_water()
	_build_detail()

## Hands the minimap the map picture of the first landscape patch that has one, placed in the world: the picture's columns run
## east and its rows south in the patch's frame, so the bake frame of the minimap (tangent east, forward north) is its own.
func _publish_patch_map() -> void:
	patch_map = {}
	for patch: Dictionary in _terrain_patches:
		var picture: Variant = patch.get("map_image")
		if not picture is Image:
			continue
		var image: Image = picture
		if not patch.has("map_texture"):
			patch["map_texture"] = ImageTexture.create_from_image(image)
		var anchor := Vector3(patch.anchor[0], patch.anchor[1], patch.anchor[2]) * 1000.0
		var east := Vector3(patch.axes[0][0], patch.axes[0][1], patch.axes[0][2])
		var south := Vector3(patch.axes[1][0], patch.axes[1][1], patch.axes[1][2])
		patch_map = {
			"texture": patch.map_texture,
			"centre": anchor + east * float(patch.offset[0]) + south * float(patch.offset[1]),
			"tangent": east,
			"forward": -south,
			"metres_per_pixel": float(patch.extent[0]) / float(image.get_width()),
		}
		break
	water_changed.emit()

## Whether a landscape patch with a map picture covers a direction: the minimap's coarse picture leaves that ground to the map.
func _patch_map_covers(direction: Array) -> bool:
	for patch: Dictionary in _terrain_patches:
		if patch.get("map_image") is Image and not _terrain_local(patch, direction).is_empty():
			return true
	return false

## A minimal 16-bit greyscale PNG decoder (no interlace): Godot's own loader keeps only a half
## float per pixel and would flatten the decimetre step the patch is built of. One row is the
## PNG filter byte followed by big-endian 16-bit samples; values come back shifted by -32768.
func _terrain_decode_png16(body: PackedByteArray) -> Array:
	if body.size() < 64 or body.slice(0, 8) != PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]):
		return []
	var offset := 8
	var width := 0
	var height := 0
	var depth := 0
	var color := 0
	var interlace := 0
	var compressed := PackedByteArray()
	while offset + 8 <= body.size():
		var length := int(body[offset]) << 24 | int(body[offset + 1]) << 16 | int(body[offset + 2]) << 8 | int(body[offset + 3])
		var kind := body.slice(offset + 4, offset + 8).get_string_from_ascii()
		offset += 8
		if kind == "IHDR":
			var header := body.slice(offset, offset + length)
			width = int(header[0]) << 24 | int(header[1]) << 16 | int(header[2]) << 8 | int(header[3])
			height = int(header[4]) << 24 | int(header[5]) << 16 | int(header[6]) << 8 | int(header[7])
			depth = header[8]
			color = header[9]
			interlace = header[12]
		elif kind == "IDAT":
			compressed.append_array(body.slice(offset, offset + length))
		offset += length + 4
	if depth != 16 or color != 0 or interlace != 0 or width < 16 or height < 16 or width * height > 4 << 20:
		return []
	var stride := width * 2
	# Compression mode 1 is DEFLATE (zlib), matching the PNG IDAT stream.
	var raw := compressed.decompress((stride + 1) * height, 1)
	if raw.size() != (stride + 1) * height:
		return []
	var rows := PackedByteArray()
	rows.resize(stride * height)
	_decode_note(height, 0)
	for row in height:
		if row % 64 == 63:
			_decode_note(0, 64)
		var filter := raw[row * (stride + 1)]
		var source := row * (stride + 1) + 1
		var target := row * stride
		for column in stride:
			var value := int(raw[source + column])
			# PNG unfiltering works on reconstructed bytes: two back is the same channel (bpp = 2).
			var left := int(rows[target + column - 2]) if column >= 2 else 0
			var above := int(rows[target - stride + column]) if row > 0 else 0
			var above_left := int(rows[target - stride + column - 2]) if row > 0 and column >= 2 else 0
			match filter:
				0:
					pass
				1:
					value = (value + left) & 0xFF
				2:
					value = (value + above) & 0xFF
				3:
					value = (value + ((left + above) >> 1)) & 0xFF
				4:
					var distance := left + above - above_left
					var left_miss := absi(distance - left)
					var above_miss := absi(distance - above)
					var corner_miss := absi(distance - above_left)
					var near := left
					if above_miss < left_miss or corner_miss < left_miss:
						near = above if above_miss <= corner_miss else above_left
					value = (value + near) & 0xFF
				_:
					return []
			rows[target + column] = value
	var grid := PackedFloat32Array()
	grid.resize(width * height)
	for pixel in width * height:
		grid[pixel] = float((int(rows[pixel * 2]) << 8 | int(rows[pixel * 2 + 1])) - 32768)
	_decode_note(0, height % 64)
	return [width, height, grid]

## Worker: rows of patch rasters found (`total`) and unfiltered (`done`).
func _decode_note(total: int, done: int) -> void:
	_detail_mutex.lock()
	_decode_total += total
	_decode_done += done
	_detail_mutex.unlock()

## The client's local +X and +Z axes of a patch anchor, mirroring the server's `client_axes`
## (a Rodrigues turn of the world axes about the axis from +Y to the anchor).
func _terrain_axes(up: Array) -> Array:
	var cos_v := clampf(float(up[1]), -1.0, 1.0)
	var axis := [float(up[2]), 0.0, -float(up[0])]
	var norm := sqrt(axis[0] * axis[0] + axis[2] * axis[2])
	if norm < 1.0e-12:
		return [[1.0, 0.0, 0.0], [0.0, 0.0, 1.0]] if cos_v > 0.0 else [[1.0, 0.0, 0.0], [0.0, 0.0, -1.0]]
	var k := [axis[0] / norm, 0.0, axis[2] / norm]
	var sin_v := sqrt(1.0 - cos_v * cos_v)
	var rotate := func(vector: Array) -> Array:
		var cross := [k[1] * vector[2] - k[2] * vector[1], k[2] * vector[0] - k[0] * vector[2], k[0] * vector[1] - k[1] * vector[0]]
		var dot: float = k[0] * float(vector[0]) + k[1] * float(vector[1]) + k[2] * float(vector[2])
		var turned := []
		for axis_index in 3:
			turned.append(vector[axis_index] * cos_v + cross[axis_index] * sin_v + k[axis_index] * dot * (1.0 - cos_v))
		return turned
	return [rotate.call([1.0, 0.0, 0.0]), rotate.call([0.0, 0.0, 1.0])]

## Local metres of a direction from a patch's centre and its blend weight (1.0 in the feathered
## core, easing to 0.0 at the edge), or an empty array outside the patch.
func _terrain_local(patch: Dictionary, direction: Array) -> Array:
	var axes: Array = patch.axes
	var x := 6371000.0 * (float(direction[0]) * float(axes[0][0]) + float(direction[1]) * float(axes[0][1]) + float(direction[2]) * float(axes[0][2])) - float(patch.offset[0])
	var z := 6371000.0 * (float(direction[0]) * float(axes[1][0]) + float(direction[1]) * float(axes[1][1]) + float(direction[2]) * float(axes[1][2])) - float(patch.offset[1])
	var half_x := float(patch.extent[0]) * 0.5
	var half_z := float(patch.extent[1]) * 0.5
	if absf(x) > half_x or absf(z) > half_z:
		return []
	var ease := func(distance: float, edge: float) -> float:
		var weight := clampf((edge - distance) / float(patch.feather), 0.0, 1.0)
		return weight * weight * (3.0 - 2.0 * weight)
	return [x, z, ease.call(absf(x), half_x) * ease.call(absf(z), half_z)]

## How many metres the landscape patches shift the ground in a direction (0.0 without a patch),
## blending the patch over the base terrain across the feather margin.
func _terrain_offset_m(direction: Array, metres: float) -> float:
	for patch: Dictionary in _terrain_patches:
		if patch.grid == null:
			continue
		var local: Array = _terrain_local(patch, direction)
		if local.is_empty() or local[2] == 0.0:
			continue
		var grid: PackedFloat32Array = patch.grid
		var width := int(patch.width)
		var height := int(patch.height)
		var horizontal := clampf((float(local[0]) + float(patch.extent[0]) * 0.5) / float(patch.extent[0]) * width - 0.5, 0.0, width - 1)
		var vertical := clampf((float(local[1]) + float(patch.extent[1]) * 0.5) / float(patch.extent[1]) * height - 0.5, 0.0, height - 1)
		var column := int(horizontal)
		var row := int(vertical)
		# Bilinear corners must stay inside the grid: at the south/east edge, row+1 / column+1
		# would otherwise index past the last sample (PackedFloat32Array out of bounds).
		var corner := func(at_column: int, at_row: int) -> float:
			return float(grid[mini(at_row, height - 1) * width + mini(at_column, width - 1)])
		var west: float = corner.call(column, row)
		var east: float = corner.call(column + 1, row)
		var north: float = corner.call(column, row + 1)
		var south: float = corner.call(column + 1, row + 1)
		var upper: float = west + (east - west) * (horizontal - column)
		var lower: float = north + (south - north) * (horizontal - column)
		var sample: float = upper + (lower - upper) * (vertical - row)
		var patched: float = float(patch.anchor_height_m) + sample * 0.1
		return (patched - metres) * float(local[2])
	return 0.0

## The water surface of a patch in a direction, in metres, or `NAN` where no patch says water.
func _terrain_water_m(direction: Array) -> float:
	for patch: Dictionary in _terrain_patches:
		if patch.water_grid == null:
			continue
		var local: Array = _terrain_local(patch, direction)
		if local.is_empty():
			continue
		var width := int(patch.width)
		var height := int(patch.height)
		var column := int(clampf((float(local[0]) + float(patch.extent[0]) * 0.5) / float(patch.extent[0]) * width, 0.0, width - 1))
		var row := int(clampf((float(local[1]) + float(patch.extent[1]) * 0.5) / float(patch.extent[1]) * height, 0.0, height - 1))
		var level: float = (patch.water_grid as PackedFloat32Array)[row * width + column]
		if level > -32768.0:
			return float(patch.anchor_height_m) + level * 0.1
	return NAN

## Whether a landscape patch covers this direction with dry ground (not its water mask), as the server's
## `patch_dry`: inside the feathered rectangle, with no water grid or a dry pixel of it.
func _terrain_dry(direction: Array) -> bool:
	for patch: Dictionary in _terrain_patches:
		var local: Array = _terrain_local(patch, direction)
		if local.is_empty() or float(local[2]) <= 0.0:
			continue
		if patch.water_grid == null:
			return true
		var width := int(patch.width)
		var height := int(patch.height)
		var column := int(clampf((float(local[0]) + float(patch.extent[0]) * 0.5) / float(patch.extent[0]) * width, 0.0, width - 1))
		var row := int(clampf((float(local[1]) + float(patch.extent[1]) * 0.5) / float(patch.extent[1]) * height, 0.0, height - 1))
		if float((patch.water_grid as PackedFloat32Array)[row * width + column]) <= -32768.0:
			return true
	return false

## Hands the water masks of the announced patches to the planet shader, which paints their rivers and ponds where
## the detail disk does not reach (from the air, while landing, a city's river seen from afar).
func _update_patch_water() -> void:
	if land_material == null:
		return
	var masks: Array[Texture2D] = []
	var axes_x: Array[Vector3] = []
	var axes_z: Array[Vector3] = []
	var rects: Array[Vector4] = []
	for patch: Dictionary in _terrain_patches:
		if patch.water_grid == null or masks.size() >= 4:
			continue
		var grid: PackedFloat32Array = patch.water_grid
		var bytes := PackedByteArray()
		bytes.resize(grid.size())
		for pixel in grid.size():
			bytes[pixel] = 255 if grid[pixel] > -32768.0 else 0
		var image := Image.create_from_data(int(patch.width), int(patch.height), false, Image.FORMAT_R8, bytes)
		if image == null:
			continue
		var texture := ImageTexture.create_from_image(image)
		if texture == null:
			continue
		masks.append(texture)
		axes_x.append(Vector3(patch.axes[0][0], patch.axes[0][1], patch.axes[0][2]))
		axes_z.append(Vector3(patch.axes[1][0], patch.axes[1][1], patch.axes[1][2]))
		rects.append(Vector4(patch.offset[0], patch.offset[1], patch.extent[0], patch.extent[1]))
	land_material.set_shader_parameter("patch_count", masks.size())
	if masks.is_empty():
		return
	# The shader declares fixed-size arrays (patch_water[4] in planet_surface.gdshader): pass every
	# declared slot so no renderer code can index past the end of a shorter array. The shader's
	# patch_count guard hides the extra slots.
	var blank: Texture2D = ImageTexture.create_from_image(Image.create_empty(1, 1, false, Image.FORMAT_R8))
	while masks.size() < 4:
		masks.append(blank)
		axes_x.append(Vector3.RIGHT)
		axes_z.append(Vector3.BACK)
		rects.append(Vector4.ZERO)
	land_material.set_shader_parameter("patch_water", masks)
	land_material.set_shader_parameter("patch_axis_x", axes_x)
	land_material.set_shader_parameter("patch_axis_z", axes_z)
	land_material.set_shader_parameter("patch_rect", rects)

## A model with blend shapes for the eyes and the mouth blinks and talks.
func _attach_face(model: Node3D) -> void:
	var face := FACE.new()
	face.name = "Face"
	model.add_child(face)
	if not face.setup(model):
		model.remove_child(face)
		face.free()

## The character of a conversation starts or stops talking (it has a face to move, or nothing happens).
func set_npc_talking(npc_id: String, talking: bool) -> void:
	for index in _npc_entries.size():
		if _npc_entries[index].id != npc_id:
			continue
		var face := npcs.get_child(index).find_child("Face", true, false)
		if face != null:
			face.talking = talking

## The path of a generated place's model, or an empty string when it is not bundled.
static func prop_path(model: Variant) -> String:
	if not model is String or model.length() > 60:
		return ""
	var parts: PackedStringArray = model.split(".")
	if parts.size() != 2 or not PROP_KITS.has(parts[0]) or not parts[1].is_valid_filename() or parts[1].contains("/") or parts[1].contains("."):
		return ""
	var path := "res://assets/kenney/%s/%s.glb" % [PROP_KITS[parts[0]], parts[1]]
	if parts[0] == "zeroad":
		# 0 A.D. props (CC BY-SA 3.0): bridges, flora, fauna and structures from tools/zeroad-*.py.
		for folder in ["bridges", "flora", "fauna", "structures"]:
			var candidate := "res://assets/zeroad/%s/%s.glb" % [folder, parts[1]]
			if ResourceLoader.exists(candidate):
				path = candidate
				break
	elif parts[0] == "quaternius":
		# A model has a folder of its own, or is one of the ready-made buildings.
		path = "res://assets/quaternius/%s/Models/%s.glb" % [parts[1], parts[1]]
		if not ResourceLoader.exists(path):
			path = "res://assets/quaternius/buildings/Models/%s.glb" % parts[1]
	return path if ResourceLoader.exists(path) else ""

## The media URL of a datadisk building (`disk:<disk>:<path>`), or an empty string.
static func structure_url(model: Variant) -> String:
	if not model is String or model.length() > 160 or not model.begins_with("disk:"):
		return ""
	var parts: PackedStringArray = model.split(":")
	if parts.size() != 3 or parts[1].is_empty() or not parts[2].begins_with("media/models/") or not parts[2].ends_with(".glb"):
		return ""
	var url := "/story/media/%s/%s" % [parts[1], parts[2]]
	return url if preload("res://scripts/story_client.gd").valid_media_url(url) else ""

## Buildings and props of the places nearby. A malformed or unknown entry is skipped.
## Places with background music near the player: id, centre (metres), radius and track.
var areas: Array = []

func apply_areas(data: Variant) -> bool:
	areas = []
	if not data is Array or data.size() > 16:
		return false
	for entry: Variant in data:
		if not entry is Dictionary or not entry.get("id") is String or not entry.get("position") is Array or entry.position.size() != 3:
			return false
		var radius: Variant = entry.get("radius_m")
		var music: Variant = entry.get("music")
		if not (radius is float or radius is int) or radius <= 0 or radius > 6000 or not music is Dictionary or not music.get("loop") is bool or not music.get("title_key") is String or not preload("res://scripts/story_client.gd").valid_media_url(music.get("url")):
			return false
		for value: Variant in entry.position:
			if not (value is float or value is int) or not is_finite(float(value)) or absf(value) > 7000000.0:
				return false
	areas = data.duplicate(true)
	return true

## The area whose music is loudest at a point (metres) with its hearing level, or an empty dictionary.
func area_at(metres: Vector3) -> Dictionary:
	var best := {}
	var best_level := 0.0
	for area: Dictionary in areas:
		var centre := Vector3(area.position[0], area.position[1], area.position[2])
		var level: float = preload("res://scripts/area_music.gd").level_for(centre.distance_to(metres), float(area.radius_m))
		if level > best_level:
			best_level = level
			best = {"area": area, "level": level}
	return best

func apply_props(data: Variant) -> bool:
	# A region that only moves with the player lists mostly the same props again. Those keep their node (and the model
	# already in it): only the new ones are built, the others are not thrown away and instantiated once more.
	var old := {}
	for index in mini(_prop_entries.size(), props.get_child_count()):
		old[_prop_entries[index].get("id")] = [_prop_entries[index], props.get_child(index)]
	for node_pair: Array in old.values():
		props.remove_child(node_pair[1])
	_prop_entries.clear()
	_lamp_positions.clear()
	for lamp in lamps.get_children():
		lamps.remove_child(lamp)
		lamp.queue_free()
	var accepted: bool = data is Array and data.size() <= MAX_PROPS
	if accepted:
		for entry: Variant in data:
			if not entry is Dictionary or not entry.get("id") is String or not entry.get("position") is Array or entry.position.size() != 3:
				continue
			var path := prop_path(entry.get("model"))
			var url := structure_url(entry.get("model"))
			var finite := not path.is_empty() or not url.is_empty()
			for value: Variant in entry.get("position", []):
				finite = finite and (value is float or value is int) and is_finite(float(value)) and absf(value) <= 7000000.0
			for key in ["yaw", "scale_m"]:
				finite = finite and (entry.get(key) is float or entry.get(key) is int) and is_finite(float(entry[key]))
			if not finite or entry.scale_m <= 0.05 or entry.scale_m > 20:
				continue
			var point := Vector3(entry.position[0], entry.position[1], entry.position[2]) / 1000.0
			if point.length() < RADIUS - 8.1 or point.length() > RADIUS + 8.1:
				continue
			var kept: Variant = old.get(entry.id)
			if kept != null and kept[0] == entry and is_instance_valid(kept[1]):
				var node := kept[1] as Node3D
				node.position = _render_position(entry.position)
				props.add_child(node)
				_prop_entries.append(entry.duplicate(true))
				old.erase(entry.id)
				if entry.id == _followed_vehicle:
					_place_followed_vehicle()
				if path != "" and LAMP_MODELS.has(entry.model):
					_add_lamp(entry)
				continue
			var placement := Node3D.new()
			placement.position = _render_position(entry.position)
			placement.quaternion = Quaternion(Vector3.UP, point.normalized()) * Quaternion(Vector3.UP, entry.yaw)
			placement.scale = _prop_scale(entry) / 1000.0
			if not url.is_empty():
				props.add_child(placement)
				_prop_entries.append(entry.duplicate(true))
				_place_structure(placement, url)
				continue
			if not _prop_scenes.has(path):
				_prop_scenes[path] = load(path)
			var model: Node = (_prop_scenes[path] as PackedScene).instantiate()
			if not model is Node3D:
				model.free()
				placement.free()
				continue
			_light_materials(model)
			placement.add_child(model)
			props.add_child(placement)
			_prop_entries.append(entry.duplicate(true))
			if LAMP_MODELS.has(entry.model):
				_add_lamp(entry)
	for node_pair: Array in old.values():
		if is_instance_valid(node_pair[1]):
			node_pair[1].queue_free()
	props_changed.emit()
	return accepted

## Roads and buildings of the generated places for the minimap: the position in metres (from
## the planet's centre), the yaw in radians, and the side lengths of the footprint in metres.
## Props the map does not show (trees, graves, crates, ships) are left out.
func map_props() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for entry: Dictionary in _prop_entries:
		var kind := _map_prop_kind(entry.get("model"))
		if kind.is_empty():
			continue
		var size := _prop_footprint_m(entry)
		if size == Vector2.ZERO:
			continue
		# A wall, a precinct or a whole district is no building: its rectangle of kilometres would cover the map.
		if size.x > MAP_MAX_FOOTPRINT_M or size.y > MAP_MAX_FOOTPRINT_M:
			continue
		result.append({
			"kind": kind,
			"position": Vector3(float(entry.position[0]), float(entry.position[1]), float(entry.position[2])),
			"yaw": float(entry.yaw),
			"size": size,
		})
	return result

## "road", "building" or "": what the minimap draws of a prop's model.
static func _map_prop_kind(model: Variant) -> String:
	if not model is String:
		return ""
	if model in ROAD_MODELS:
		return "road"
	# A datadisk structure is always a building: its model name (`disk:.../<name>.glb`)
	# says nothing about walls, roofs or houses, so the keyword list would miss it.
	if (model as String).begins_with("disk:"):
		return "building"
	for keyword in BUILDING_KEYWORDS:
		if keyword in model:
			return "building"
	return ""

## Metres per model unit of a prop along its x, y and z: `scale_xyz` when the server sends one (a house fitted to its
## plot, each of 0.05..20), else `scale_m` on all three axes.
static func _prop_scale(entry: Dictionary) -> Vector3:
	var all: Variant = entry.get("scale_xyz")
	if all is Array and all.size() == 3:
		var fitted := true
		for value: Variant in all:
			fitted = fitted and (value is float or value is int) and is_finite(float(value)) and value >= 0.05 and value <= 20.0
		if fitted:
			return Vector3(all[0], all[1], all[2])
	return Vector3.ONE * float(entry.scale_m)

## The size of a prop's horizontal footprint in metres, or zero when the model is unknown yet.
func _prop_footprint_m(entry: Dictionary) -> Vector2:
	var units := Vector2.ZERO
	var model: Variant = entry.get("model")
	if model is String and model.begins_with("disk:"):
		units = _structure_footprints.get(structure_url(model), Vector2.ZERO)
	else:
		var path := prop_path(model)
		if not path.is_empty():
			units = _kit_footprint(path)
	if units == Vector2.ZERO:
		return Vector2.ZERO
	var scale := _prop_scale(entry)
	return Vector2(units.x * scale.x, units.y * scale.z)

## The x and z extents of a bundled kit model in model units, by scene path, measured from the
## meshes and cached: the towns are built from a few hundred pieces of a handful of models.
func _kit_footprint(path: String) -> Vector2:
	if _prop_footprints.has(path):
		return _prop_footprints[path]
	var units := Vector2.ZERO
	var scene: Variant = _prop_scenes.get(path)
	if scene == null and ResourceLoader.exists(path, "PackedScene"):
		scene = load(path)
	if scene is PackedScene:
		units = _scene_footprint(scene)
	_prop_footprints[path] = units
	return units

## The x and z extents of all meshes of a scene, in the scene's own units.
static func _scene_footprint(scene: PackedScene) -> Vector2:
	var root := scene.instantiate()
	var aabb := _combined_aabb(root, Transform3D.IDENTITY)
	root.free()
	if aabb == AABB():
		return Vector2.ZERO
	return Vector2(aabb.size.x, aabb.size.z)

static func _combined_aabb(node: Node, parent: Transform3D) -> AABB:
	var result := AABB()
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		result = parent * (node as MeshInstance3D).mesh.get_aabb()
	for child in node.get_children():
		if child is Node3D:
			var child_aabb := _combined_aabb(child, parent * (child as Node3D).transform)
			if child_aabb == AABB():
				continue
			result = child_aabb if result == AABB() else result.merge(child_aabb)
	return result

## Metres the minimap region texture covers from the centre: grows with landscape patches so a
## city like Uruk and its river fit when the big map is zoomed out.
func _map_extent_m() -> float:
	var extent := WATER_MAP_EXTENT_M
	for patch: Dictionary in _terrain_patches:
		extent = maxf(extent, maxf(float(patch.extent[0]), float(patch.extent[1])) * 0.55)
	return minf(extent, WATER_MAP_EXTENT_MAX_M)

## Whether a landscape patch marks this direction as built or tilled ground (minimap city).
func _terrain_cleared(direction: Array) -> bool:
	for patch: Dictionary in _terrain_patches:
		var image: Variant = patch.get("clear_image")
		if not image is Image:
			continue
		var local: Array = _terrain_local(patch, direction)
		if local.is_empty():
			continue
		var clear: Image = image
		var column := int(clampf((float(local[0]) + float(patch.extent[0]) * 0.5) / float(patch.extent[0]) * clear.get_width(), 0.0, clear.get_width() - 1))
		var row := int(clampf((float(local[1]) + float(patch.extent[1]) * 0.5) / float(patch.extent[1]) * clear.get_height(), 0.0, clear.get_height() - 1))
		if clear.get_pixel(column, row).r > 0.5:
			return true
	return false

## Whether the minimap (and the player's eyes) should treat this direction as open water.
## The water surface (km) of the local patch mesh at a vertex, or NAN on dry ground. The server walks the
## same rules (`WalkingTerrain::water_depth`): a river of a landscape patch is water, the rest of a patch is
## dry land (below 0 m too) unless the coarse cell is the sea, and a coarse river cell on a flat plain is
## dry unless water stands at least half a metre above the ground.
func _detail_water_km(direction: Array, point: Vector3, height: float) -> float:
	var patch_water := _terrain_water_m(direction)
	if is_finite(patch_water):
		return patch_water / 1000.0
	var index := environment_index(point)
	var biome := int(environment.biomes[index])
	if _terrain_dry(direction):
		# A canal across a plain patch: its water, unless the dry ground of the patch lies above it.
		var canal := _river_level_m(direction) / 1000.0
		if is_finite(canal) and canal > height:
			return canal
		return 0.0 if biome == 0 else NAN
	# A coarse river runs in its carved channel; where it meets a lake or the sea the higher surface counts.
	var river := _river_level_m(direction) / 1000.0
	var coarse := _coarse_water_km(index, biome, height)
	if is_finite(river) and river > height:
		return maxf(river, coarse) if is_finite(coarse) else river
	return coarse

## The water of the coarse cell (sea, lake or ponding above the coarse ground), or NAN.
func _coarse_water_km(index: int, biome: int, height: float) -> float:
	var water_m: float = float(environment.water_m[index])
	if water_m <= -8001.0:
		return NAN
	if biome != 0 and biome != 1:
		if water_m <= float(environment.elevation_m[index]) or water_m - height * 1000.0 < 0.5:
			return NAN
	return water_m / 1000.0

## Matches `planet_surface.gdshader` water_pass: ocean and lake fill, plus landscape-patch
## rivers. Coarse "river" cells from drainage on a flat plain (Early Dynastic floodplain)
## must not paint the whole 150 km cell blue when the heightmap underfoot is dry land.
func _minimap_water_at(direction: Array) -> bool:
	var height := elevation64(direction)
	var patch_water := _terrain_water_m(direction)
	if is_finite(patch_water):
		return patch_water / 1000.0 + 0.001 > height
	if environment.is_empty():
		return height <= 0.001
	var point := Vector3(float(direction[0]), float(direction[1]), float(direction[2]))
	var index := environment_index(point)
	var biome := int(environment.biomes[index])
	# The rest of a landscape patch is dry land, below sea level too, except over the coarse sea.
	if _terrain_dry(direction):
		var canal := _river_level_m(_unit64(direction)) / 1000.0
		if is_finite(canal) and canal > height:
			return true
		return biome == 0 and 0.001 > height
	var river := _river_level_m(_unit64(direction)) / 1000.0
	if is_finite(river) and river > height:
		return true
	var water_m: float = float(environment.water_m[index])
	if water_m <= -8001.0:
		return false
	# Planet water pass only draws ocean and lake; flow rivers are line meshes, not a flood.
	if biome != 0 and biome != 1:
		var elevation_m: float = float(environment.elevation_m[index])
		# Standing ponding above the coarse ground (a carved channel) still counts.
		if water_m <= elevation_m or water_m - height * 1000.0 < 0.5:
			return false
	return water_m / 1000.0 + 0.001 > height

## The baked region picture (see `water_map`): settlement clear-mask under water where the water
## plane stands above the ground, so the minimap shows the city silhouette and its rivers.
func _bake_water_map(unit: Vector3, tangent: Vector3, forward: Vector3) -> void:
	_apply_water_map(_bake_water_image(unit, tangent, forward, _map_extent_m()), unit, tangent, forward, _map_extent_m())

## Worker-safe: only reads terrain data, and returns the picture.
func _bake_water_image(unit: Vector3, tangent: Vector3, forward: Vector3, extent_m: float, generation := -1, part := 0, parts := 1, notify := Callable()) -> Image:
	var pixels := WATER_MAP_PIXELS
	var step := extent_m * 2.0 / float(pixels)
	# `part` of `parts` bakes a band of rows (an image of just those rows), the bands are joined by `_join_water_image`.
	var first_row := pixels * part / parts
	var last_row := pixels * (part + 1) / parts
	var image := Image.create(pixels, last_row - first_row, false, Image.FORMAT_RGBA8)
	image.fill(Color.TRANSPARENT)
	if notify.is_valid():
		notify.call(last_row - first_row, 0)
	for row in range(first_row, last_row):
		if notify.is_valid():
			notify.call(0, 1)
		# A superseded job (`generation` is the worker's) stops here instead of finishing a picture nobody takes.
		if generation >= 0 and generation != _detail_generation:
			return image
		for column in pixels:
			var horizontal := (float(column) + 0.5 - pixels * 0.5) * step
			# Image row 0 is the top of the map: the `forward` direction of the bake frame.
			var vertical := (pixels * 0.5 - (float(row) + 0.5)) * step
			var direction: Vector3 = (unit * RADIUS + tangent * horizontal / 1000.0 + forward * vertical / 1000.0).normalized()
			var dir := [direction.x, direction.y, direction.z]
			if _patch_map_covers(dir):
				continue
			if _terrain_cleared(dir):
				image.set_pixel(column, row - first_row, SETTLEMENT_MAP_COLOR)
			if _minimap_water_at(dir):
				image.set_pixel(column, row - first_row, WATER_MAP_COLOR)
	return image

## The picture of the whole map from the bands `_bake_water_image` baked, top to bottom.
static func _join_water_image(bands: Array) -> Image:
	var image := Image.create(WATER_MAP_PIXELS, WATER_MAP_PIXELS, false, Image.FORMAT_RGBA8)
	image.fill(Color.TRANSPARENT)
	var top := 0
	for band: Variant in bands:
		if band is Image:
			image.blit_rect(band, Rect2i(0, 0, band.get_width(), band.get_height()), Vector2i(0, top))
			top += band.get_height()
	return image

func _apply_water_map(image: Image, unit: Vector3, tangent: Vector3, forward: Vector3, extent_m: float) -> void:
	var step := extent_m * 2.0 / float(WATER_MAP_PIXELS)
	water_map = {
		"texture": ImageTexture.create_from_image(image),
		"centre": unit * (RADIUS + elevation64([unit.x, unit.y, unit.z])) * 1000.0,
		"tangent": tangent,
		"forward": forward,
		"metres_per_pixel": step,
	}
	water_changed.emit()

## A datadisk building is drawn when its model is here; until then the placement stays empty.
func _place_structure(placement: Node3D, url: String) -> void:
	if _structure_models.has(url):
		_queue_fill(placement, _structure_models[url])
		return
	var first := not _structure_waiting.has(url)
	if first:
		_structure_waiting[url] = []
	# Placements of an earlier region may be gone by now.
	_structure_waiting[url] = _structure_waiting[url].filter(func(node: Variant) -> bool: return is_instance_valid(node))
	_structure_waiting[url].append(placement)
	if first and fetch_media.is_valid():
		fetch_media.call(url)

func _fill_structure(placement: Node3D, scene: PackedScene) -> void:
	var model := scene.instantiate() as Node3D
	if model != null:
		_light_materials(model)
		placement.add_child(model)

## Buildings are put into the world a few milliseconds a frame: a region holds up to a few thousand of them and filling
## them all at once stopped the game for seconds each time the region moved with the player.
const FILL_BUDGET_US := 3000
var _fill_queue: Array = []

func _queue_fill(placement: Node3D, scene: PackedScene) -> void:
	_fill_queue.append([placement, scene])

## Fills queued placements until the frame's budget is spent (`all`: until the queue is empty).
func fill_structures(all: bool = false) -> void:
	var started := Time.get_ticks_usec()
	while not _fill_queue.is_empty():
		if not all and Time.get_ticks_usec() - started > FILL_BUDGET_US:
			return
		var job: Array = _fill_queue.pop_front()
		if is_instance_valid(job[0]) and (job[0] as Node).get_child_count() == 0:
			_fill_structure(job[0], job[1])

## A building model arrived: it fills the placements that waited for it.
func _structure_ready(url: String, scene: PackedScene) -> void:
	_structure_models[url] = scene
	_structure_footprints[url] = _scene_footprint(scene)
	for placement: Variant in _structure_waiting.get(url, []):
		if is_instance_valid(placement):
			_queue_fill(placement, scene)
	_structure_waiting.erase(url)
	props_changed.emit()

## Some kit models (Retro Fantasy barrels, crates, shrubs and trees) are authored unshaded, so they would
## keep their daylight colour at night. Their materials are replaced by lit copies, one per original.
func _light_materials(model: Node) -> void:
	for instance: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		for surface in instance.mesh.get_surface_count():
			var source := instance.get_active_material(surface)
			if not source is BaseMaterial3D or source.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED:
				continue
			if not _lit_materials.has(source):
				var lit := source.duplicate() as BaseMaterial3D
				lit.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
				_lit_materials[source] = lit
			instance.set_surface_override_material(surface, _lit_materials[source])

## A lamp post gets a light at its head; it only burns while it is night.
func _add_lamp(entry: Dictionary) -> void:
	var head: Array = LAMP_MODELS[entry.model]
	var scale_m := float(entry.scale_m)
	var point := Vector3(entry.position[0], entry.position[1], entry.position[2])
	var up := point.normalized()
	var turn := Quaternion(Vector3.UP, up) * Quaternion(Vector3.UP, entry.yaw)
	var offset := turn * Vector3(head[0], head[1], head[2]) * scale_m
	var position := [point.x + offset.x, point.y + offset.y, point.z + offset.z]
	var light := OmniLight3D.new()
	light.omni_range = LAMP_RANGE_M / 1000.0
	light.omni_attenuation = 2.0
	light.light_color = Color(1.0, 0.6, 0.26)
	light.set_meta("phase", float(_lamp_positions.size()) * 1.7)
	light.shadow_enabled = false
	var bulb := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.07 * scale_m / 1000.0
	sphere.height = sphere.radius * 2.0
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.albedo_color = Color(1.0, 0.66, 0.3)
	sphere.material = glow
	bulb.mesh = sphere
	bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	light.add_child(bulb)
	light.position = _render_position(position)
	lamps.add_child(light)
	_lamp_positions.append(position)
	_apply_night(light)

## How dark it is (0 = day, 1 = night); the lamps fade in with the dusk.
func set_night(amount: float) -> void:
	var clamped := clampf(amount, 0.0, 1.0)
	if is_equal_approx(clamped, _night):
		return
	_night = clamped
	for light in lamps.get_children():
		_apply_night(light)

## The flame of a gas lamp wavers a little; each lamp has its own phase.
func _flicker_lamps(delta: float) -> void:
	_lamp_time += delta
	if _night <= 0.02:
		return
	for light: OmniLight3D in lamps.get_children():
		var phase: float = light.get_meta("phase", 0.0)
		var wave := sin(_lamp_time * 7.0 + phase) * 0.6 + sin(_lamp_time * 13.0 + phase * 2.0) * 0.4
		light.light_energy = LAMP_ENERGY * _night * (1.0 + LAMP_FLICKER * wave)

func _apply_night(light: Node) -> void:
	(light as OmniLight3D).light_energy = LAMP_ENERGY * _night
	(light as OmniLight3D).visible = _night > 0.02

## Things that characters put into the world: campfires, benches, tents and crops. The list is what
## the server says; an entry with an unknown model or a strange value is skipped, never drawn.
## Datadisk models (`disk:…`) wait for media like town structures.
func apply_placed(data: Variant) -> bool:
	_clear_placed()
	if not data is Array or data.size() > 500:
		npcs_changed.emit()
		return false
	for entry: Variant in data:
		if not entry is Dictionary or not (entry.get("id") is float or entry.get("id") is int) or not entry.get("kind") is String or not entry.get("position") is Array or entry.position.size() != 3:
			continue
		var path := prop_path(entry.get("model"))
		var url := structure_url(entry.get("model"))
		var finite := not path.is_empty() or not url.is_empty()
		for value: Variant in entry.position:
			finite = finite and (value is float or value is int) and is_finite(float(value)) and absf(value) <= 7000000.0
		for key in ["yaw", "scale"]:
			finite = finite and (entry.get(key) is float or entry.get(key) is int) and is_finite(float(entry[key]))
		if not finite or entry.scale <= 0.05 or entry.scale > 10 or entry.yaw < 0 or entry.yaw > 6.3:
			continue
		var point := Vector3(entry.position[0], entry.position[1], entry.position[2]) / 1000.0
		if point.length() < RADIUS - 8.1 or point.length() > RADIUS + 8.1:
			continue
		var placement := Node3D.new()
		placement.name = "Placed%d" % int(entry.id)
		placement.position = _render_position(entry.position)
		placement.quaternion = Quaternion(Vector3.UP, point.normalized()) * Quaternion(Vector3.UP, entry.yaw)
		# Crops are small food models; they are drawn larger so that a field can be seen.
		var factor := 2.5 if String(entry.model).begins_with("food.") else 1.0
		placement.scale = Vector3.ONE * float(entry.scale) * factor / 1000.0
		if not url.is_empty():
			placed.add_child(placement)
			_placed_entries.append(entry.duplicate(true))
			_place_structure(placement, url)
			continue
		if not _prop_scenes.has(path):
			_prop_scenes[path] = load(path)
		var model: Node = (_prop_scenes[path] as PackedScene).instantiate()
		if not model is Node3D:
			model.free()
			placement.free()
			continue
		_light_materials(model)
		placement.add_child(model)
		placed.add_child(placement)
		_placed_entries.append(entry.duplicate(true))
	npcs_changed.emit()
	return true

func _clear_placed() -> void:
	_placed_entries.clear()
	for child in placed.get_children():
		placed.remove_child(child)
		child.queue_free()

## Loose packs lying on the ground. Drawn as floating item icons (same km scale as NPC labels).
func apply_loot(data: Variant) -> void:
	_clear_loot()
	if not data is Array or data.size() > 200:
		npcs_changed.emit()
		return
	var icons := preload("res://scripts/item_icons.gd")
	for entry: Variant in data:
		if not entry is Dictionary or not (entry.get("id") is float or entry.get("id") is int):
			continue
		if not entry.get("item_id") is String or not entry.get("name") is String:
			continue
		var pos_ok := true
		for key in ["position_x", "position_y", "position_z"]:
			if not (entry.get(key) is float or entry.get(key) is int) or not is_finite(float(entry[key])):
				pos_ok = false
				break
		if not pos_ok:
			continue
		var metres := [float(entry.position_x), float(entry.position_y), float(entry.position_z)]
		var point := Vector3(metres[0], metres[1], metres[2]) / 1000.0
		if point.length() < RADIUS - 8.1 or point.length() > RADIUS + 8.1:
			continue
		var up := point.normalized()
		var marker := Node3D.new()
		marker.name = "Loot%d" % int(entry.id)
		# Scene units are kilometres; scale like remote players so icon metres become km.
		marker.scale = Vector3.ONE * 0.001
		marker.position = _render_position(metres) + up * 0.00035
		marker.quaternion = Quaternion(Vector3.UP, up)
		var sprite := Sprite3D.new()
		sprite.texture = icons.texture(entry.item_id)
		if sprite.texture == null:
			# Missing bake: still show a clay tile so the pile is findable.
			var image := Image.create(32, 32, false, Image.FORMAT_RGBA8)
			image.fill(Color(0.72, 0.55, 0.32, 0.95))
			sprite.texture = ImageTexture.create_from_image(image)
		sprite.pixel_size = 0.012
		sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		sprite.shaded = false
		sprite.double_sided = true
		sprite.no_depth_test = false
		sprite.position = Vector3(0, 0.45, 0)
		marker.add_child(sprite)
		loot.add_child(marker)
		_loot_entries.append(entry.duplicate(true))
	npcs_changed.emit()

func _clear_loot() -> void:
	_loot_entries.clear()
	if not is_instance_valid(loot):
		return
	for child in loot.get_children():
		loot.remove_child(child)
		child.queue_free()

## The nearest dropped pile within reach of a position in metres.
func nearest_loot(player_metres: Vector3, reach_m: float) -> Dictionary:
	var best := {}
	var best_distance := INF
	for entry: Dictionary in _loot_entries:
		var at := Vector3(float(entry.position_x), float(entry.position_y), float(entry.position_z))
		var distance := player_metres.distance_to(at)
		if distance <= reach_m and distance < best_distance:
			best = entry
			best_distance = distance
	return best

## The nearest structure of a datadisk that can be read (an inscribed tablet: the prop's `readable`) within reach;
## its id is the place id the server reads it by.
func nearest_readable(player_metres: Vector3, reach_m: float) -> Dictionary:
	var best := {}
	var best_distance := INF
	for entry: Dictionary in _prop_entries:
		if entry.get("readable") != true:
			continue
		var at := Vector3(float(entry.position[0]), float(entry.position[1]), float(entry.position[2]))
		var distance := player_metres.distance_to(at)
		if distance <= reach_m and distance < best_distance:
			best = entry
			best_distance = distance
	return best

## The nearest vehicle (a boat of a datadisk: the prop's `vehicle`) within reach; its id is the place id the server boards it by.
func nearest_vehicle(player_metres: Vector3, reach_m: float) -> Dictionary:
	var best := {}
	var best_distance := INF
	for entry: Dictionary in _prop_entries:
		if not entry.get("vehicle") is Dictionary:
			continue
		var at := Vector3(float(entry.position[0]), float(entry.position[1]), float(entry.position[2]))
		var distance := player_metres.distance_to(at)
		if distance <= reach_m and distance < best_distance:
			best = entry
			best_distance = distance
	return best

## The vehicle a character is aboard follows them: its model is drawn under the avatar (absolute metres) and turned to
## where it goes (`heading`, a direction in the planet's frame), whatever position the server last announced for it.
func follow_vehicle(id: String, metres: Array, heading: Vector3) -> void:
	_followed_vehicle = id
	_followed_metres = metres
	_followed_heading = heading
	_place_followed_vehicle()

## The prop entry of a vehicle by its place id, empty when it is not announced.
func vehicle_entry(id: String) -> Dictionary:
	for entry: Dictionary in _prop_entries:
		if entry.get("id") == id:
			return entry
	return {}

func stop_following_vehicle() -> void:
	_followed_vehicle = ""

func _place_followed_vehicle() -> void:
	if _followed_vehicle.is_empty() or _followed_metres.size() != 3:
		return
	for index in mini(_prop_entries.size(), props.get_child_count()):
		if _prop_entries[index].get("id") != _followed_vehicle:
			continue
		var node := props.get_child(index) as Node3D
		node.position = _render_position(_followed_metres)
		var up := Vector3(_followed_metres[0], _followed_metres[1], _followed_metres[2]).normalized()
		var base := Quaternion(Vector3.UP, up)
		var local := base.inverse() * _followed_heading
		if Vector2(local.x, local.z).length() > 0.001:
			node.quaternion = base * Quaternion(Vector3.UP, atan2(local.x, local.z))
		return

## The nearest player memorial (headstone / monument / mausoleum) within reach, for examine / loot.
func nearest_memorial(player_metres: Vector3, reach_m: float) -> Dictionary:
	var best := {}
	var best_distance := INF
	for entry: Dictionary in _memorial_entries:
		if not entry.get("position") is Array or entry.position.size() != 3:
			continue
		var at := Vector3(float(entry.position[0]), float(entry.position[1]), float(entry.position[2]))
		var distance := player_metres.distance_to(at)
		if distance <= reach_m and distance < best_distance:
			best = entry
			best_distance = distance
	return best

## The nearest thing that characters put into the world within reach of a position in metres.
func nearest_placed(player_metres: Vector3, reach_m: float) -> Dictionary:
	var best := {}
	var best_distance := INF
	for entry: Dictionary in _placed_entries:
		var distance := player_metres.distance_to(Vector3(entry.position[0], entry.position[1], entry.position[2]))
		if distance <= reach_m and distance < best_distance:
			best = entry
			best_distance = distance
	return best

func _clear_props() -> void:
	_prop_entries.clear()
	_lamp_positions.clear()
	for lamp in lamps.get_children():
		lamps.remove_child(lamp)
		lamp.queue_free()
	for child in props.get_children():
		props.remove_child(child)
		child.queue_free()

func _npc_name(key: String) -> String:
	return str(npc_text.call(key)) if npc_text.is_valid() else key

## Names are translated when the story strings arrive or the language changes.
func refresh_npc_names() -> void:
	for index in _npc_entries.size():
		var label := npcs.get_child(index).get_node_or_null("Name") as Label3D
		if label != null:
			label.text = _npc_name(_npc_entries[index].name_key)

func _clear_npcs() -> void:
	_npc_entries.clear()
	_npc_walkers.clear()
	npcs_changed.emit()
	for child in npcs.get_children():
		npcs.remove_child(child)
		child.queue_free()

## Briefly sends an NPC to a point (metres from the planet's centre) at a run, then lets wander resume.
## Used when wild Enkidu tears a snare; `seconds` is how long they stay at the point.
func rush_npc(npc_id: String, metres: Array, seconds: float = 3.5) -> void:
	if metres.size() != 3 or seconds <= 0.0 or seconds > 20.0:
		return
	var index := -1
	for i in _npc_entries.size():
		var id := str(_npc_entries[i].get("id", ""))
		if id == npc_id or id.ends_with(":" + npc_id):
			index = i
			break
	if index < 0 or index >= npcs.get_child_count():
		return
	var held_id := str(_npc_entries[index].id)
	hold_npc(held_id, true)
	var node := npcs.get_child(index) as Node3D
	var home := node.position
	var target := _render_position(metres)
	var tween := create_tween()
	tween.tween_property(node, "position", target, 0.9).set_trans(Tween.TRANS_SINE)
	var player := _npc_player(node)
	if player != null:
		_play_npc(player, 4.0)
	tween.tween_interval(seconds)
	tween.tween_property(node, "position", home, 1.2).set_trans(Tween.TRANS_SINE)
	tween.tween_callback(func() -> void:
		hold_npc(held_id, false)
	)

## The nearest character within reach of a server position in metres.
func nearest_npc(player_metres: Vector3, reach_m: float) -> Dictionary:
	var best := {}
	var best_distance := INF
	for entry: Dictionary in _npc_entries:
		var distance := player_metres.distance_to(Vector3(entry.position[0], entry.position[1], entry.position[2]))
		if distance <= reach_m and distance < best_distance:
			best = entry
			best_distance = distance
	return best

func set_render_origin(coordinates_metres: Array) -> void:
	_origin_metres = coordinates_metres.duplicate()
	for index in placements.size():
		objects.get_child(index).position = _render_position(placements[index].coordinates)
	for index in _memorial_entries.size():
		memorials.get_child(index).position = _render_position(_memorial_entries[index].position)
	for index in _portal_entries.size():
		portals.get_child(index).position = _render_position(_portal_entries[index].position)
	for index in _npc_entries.size():
		npcs.get_child(index).position = _npc_render_position(_npc_entries[index].position)
	for index in _prop_entries.size():
		props.get_child(index).position = _render_position(_prop_entries[index].position)
	_place_followed_vehicle()
	for index in _placed_entries.size():
		placed.get_child(index).position = _render_position(_placed_entries[index].position)
	for index in _lamp_positions.size():
		lamps.get_child(index).position = _render_position(_lamp_positions[index])
	_landing_anchor = []
	# The disk of the landing was already built around this point: nothing to rebuild, only to place.
	var anchor: Array = _origin_metres if _origin_metres.size() == 3 else [0.0, 0.0, 0.0]
	var covered := (_building_anchor == anchor) if _detail_pending else (_detail_anchor == anchor)
	if not covered:
		_build_detail()
	# Until a rebuilt disk arrives the old one is slid into the new origin's frame instead of jumping.
	_place_detail_nodes()

## Where a point (metres from the planet's centre) is in the scene, relative to the render origin.
func render_position(metres: Array) -> Vector3:
	return _render_position(metres)

## Where a character stands: the server's route and home heights come from the height map (waypoints up to 18 m apart, joined
## by straight lines), but the ground is drawn as the triangles of the detail disk, so a character left at the server's height
## walks sunk in a rise or hangs over a dip. As the player's avatar does, a character is set on the drawn ground. One that the
## server holds clearly off the ground (a stair, a roof, a bridge deck: more than a metre from it) stays where it was told.
func _npc_render_position(metres: Array) -> Vector3:
	var point := _render_position(metres)
	if _origin_metres.size() != 3:
		return point
	var grounded := ground_position64(metres)
	if grounded.is_finite() and grounded.distance_to(point) <= 0.001:
		return grounded
	return point

func _render_position(metres: Array) -> Vector3:
	var anchor: Array = _origin_metres if _origin_metres.size() == 3 else [0.0, 0.0, 0.0]
	return _position_from(anchor, metres)

func _position_from(anchor: Array, metres: Array) -> Vector3:
	return Vector3((float(metres[0]) - anchor[0]) / 1000.0, (float(metres[1]) - anchor[1]) / 1000.0, (float(metres[2]) - anchor[2]) / 1000.0)

## Plays the looping animation `name` (with or without the armature prefix) of an animated model.
## Every object starts at its own moment so a herd or a shoal does not move in step.
## Returns the animation player, or null when the model has none.
func _animate(model: Node, animation_name: String, identity: String) -> AnimationPlayer:
	var players := model.find_children("*", "AnimationPlayer", true, false)
	if players.is_empty():
		return null
	var player: AnimationPlayer = players[0]
	_play_clip(player, animation_name, identity)
	return player

func _play_clip(player: AnimationPlayer, animation_name: String, identity: String) -> void:
	for candidate in player.get_animation_list():
		# Exact, glTF "Armature|Idle", or Blender-style "Idle_Armature".
		if (
			candidate == animation_name
			or candidate.ends_with("|" + animation_name)
			or candidate.begins_with(animation_name + "_")
		):
			var animation := player.get_animation(candidate)
			animation.loop_mode = Animation.LOOP_LINEAR
			player.play(candidate)
			var hash := identity.hash()
			player.seek(float(hash % 1000) / 1000.0 * animation.length, true)
			player.speed_scale = 0.9 + float(hash % 21) / 100.0
			return

## The server's clock minus ours, from a reply's `server_time_ms` (zero when it has none).
func _server_offset(server_time: Variant) -> float:
	if server_time is float or server_time is int:
		return float(server_time) - Time.get_unix_time_from_system() * 1000.0
	return 0.0

## Waypoints [unix milliseconds, x, y, z] of a walking animal; empty when they are not valid.
func _parse_route(data: Variant) -> Array:
	if not data is Array or data.size() < 2 or data.size() > MAX_WAYPOINTS:
		return []
	var route := []
	var previous := -INF
	for waypoint: Variant in data:
		if not waypoint is Array or waypoint.size() != 4:
			return []
		for index in 4:
			var value: Variant = waypoint[index]
			if not (value is float or value is int) or not is_finite(float(value)) or (index > 0 and absf(value) > 7000000.0):
				return []
		if float(waypoint[0]) < previous:
			return []
		previous = float(waypoint[0])
		route.append([float(waypoint[0]), float(waypoint[1]), float(waypoint[2]), float(waypoint[3])])
	return route

## Where a route puts an animal at `time_ms` (metres) and its velocity (metres per second).
func _route_sample(route: Array, time_ms: float) -> Array:
	var first: Array = route[0]
	if time_ms <= first[0]:
		return [Vector3(first[1], first[2], first[3]), Vector3.ZERO]
	for index in range(1, route.size()):
		var next: Array = route[index]
		if time_ms <= next[0]:
			var start: Array = route[index - 1]
			var span: float = next[0] - start[0]
			var from := Vector3(start[1], start[2], start[3])
			var to := Vector3(next[1], next[2], next[3])
			if span <= 0.0:
				return [to, Vector3.ZERO]
			return [from.lerp(to, (time_ms - start[0]) / span), (to - from) / (span / 1000.0)]
	var last: Array = route[route.size() - 1]
	return [Vector3(last[1], last[2], last[3]), Vector3.ZERO]

## Every few seconds one animal within hearing calls, as a one-shot 3D sound under it (it frees itself).
func _creature_calls(delta: float) -> void:
	if _voiced.is_empty() or not creature_sounds:
		return
	_call_wait -= delta
	if _call_wait > 0.0:
		return
	_call_wait = randf_range(3.0, 9.0)
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var near: Array[Dictionary] = []
	var kept: Array[Dictionary] = []
	for voiced in _voiced:
		if is_instance_valid(voiced.node):
			kept.append(voiced)
			if voiced.node.global_position.distance_to(camera.global_position) <= CALL_RANGE_KM:
				near.append(voiced)
	_voiced = kept
	if near.is_empty():
		return
	var chosen: Dictionary = near[randi() % near.size()]
	var names: Array = CREATURE_CALLS[chosen.model]
	var player := AudioStreamPlayer3D.new()
	player.stream = load("res://assets/cc0-sounds/animals/%s.ogg" % names[randi() % names.size()])
	player.unit_size = 0.01
	player.max_distance = CALL_RANGE_KM
	player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	player.volume_db = -4.0
	player.pitch_scale = randf_range(0.9, 1.1)
	player.finished.connect(player.queue_free)
	chosen.node.add_child(player)
	player.play()

## Walks the land animals along their routes: they turn towards where they go and play the
## walking clip while they move and the idle one while they stand.
func _wander(delta: float) -> void:
	if _walkers.is_empty():
		return
	var now := Time.get_unix_time_from_system() * 1000.0 + _clock_offset_ms
	for walker in _walkers:
		var node: Node3D = walker.node
		if not is_instance_valid(node):
			continue
		var sample := _route_sample(walker.route, now)
		var metres: Vector3 = sample[0]
		var velocity: Vector3 = sample[1]
		node.position = _render_position([metres.x, metres.y, metres.z])
		var placement: Dictionary = walker.placement
		placement.coordinates = [metres.x, metres.y, metres.z]
		placement.position = metres / 1000.0
		var walking := velocity.length() > 0.05
		if walking:
			var up := metres.normalized()
			var forward := (velocity - up * velocity.dot(up)).normalized()
			# Basis.looking_at points -Z at the target. face_z=+1 (most Quaternius / 0 A.D. /
			# Hyper3D) faces +Z → look at -forward; face_z=-1 (0 A.D. lion / lioness) faces -Z.
			var look := -forward if float(walker.get("face_z", 1.0)) > 0.0 else forward
			var facing := Basis.looking_at(look, up).get_rotation_quaternion()
			node.quaternion = node.quaternion.slerp(facing, minf(1.0, delta * 5.0))
		# A struck animal runs off at several metres a second: gallop where the model can, else a quick walk.
		var running := velocity.length() > ANIMAL_RUN_M_S
		if walking != walker.walking or running != bool(walker.get("running", false)):
			walker.walking = walking
			walker.running = running
			if walker.player != null:
				var gallop: bool = running and _npc_has_clip(walker.player, "Gallop")
				_play_clip(walker.player, ("Gallop" if gallop else "Walk") if walking else "Idle", walker.id)
				if walking:
					walker.player.speed_scale = 1.0 if gallop or not running else 2.5

## The animation player of a character's model: the pack characters name it, a datadisk's model has its own.
func _npc_player(model: Node) -> AnimationPlayer:
	var named := model.get_node_or_null("CharacterAnimation") as AnimationPlayer
	if named != null:
		return named
	var players := model.find_children("*", "AnimationPlayer", true, false)
	return players[0] if not players.is_empty() else null

## Metres per second a character's walking clip shows at its own speed, measured once per model the
## way the player's avatar is (`character_controls._bind_animation`): the distance a foot slides back
## while it stands, over the share of the cycle it stands. Pack models walk between about 1 m/s
## (Kenney) and 2.3 m/s (Quaternius); 1 m/s when the clip cannot be measured.
func _npc_walk_pace(player: AnimationPlayer, clip: String) -> float:
	if player.has_meta("walk_pace_m_s"):
		return player.get_meta("walk_pace_m_s")
	var pace := 1.0
	var model := player.get_node_or_null(player.root_node) as Node3D
	var animation := player.get_animation(clip)
	var skeletons: Array = model.find_children("*", "Skeleton3D", true, false) if model != null else []
	if model != null and model.is_inside_tree() and not skeletons.is_empty() and animation.length > 0.1:
		var skeleton := skeletons[0] as Skeleton3D
		var to_model := model.global_transform.affine_inverse() * skeleton.global_transform
		# Scene units are kilometres; the model's own scale turns its units into them.
		var metres_per_unit := model.global_transform.basis.x.length() * 1000.0
		var playing := player.current_animation
		var position := player.current_animation_position if not playing.is_empty() else 0.0
		var stride := 0.0
		for bone in skeleton.get_bone_count():
			if not skeleton.get_bone_name(bone).to_lower().contains("foot"):
				continue
			var low := Vector3.INF
			var high := -Vector3.INF
			for sample in NPC_PACE_SAMPLES:
				player.play(clip)
				player.seek(animation.length * float(sample) / float(NPC_PACE_SAMPLES), true)
				var point := to_model * skeleton.get_bone_global_pose(bone).origin
				low = low.min(point)
				high = high.max(point)
			var reach := (high - low) * metres_per_unit
			stride = maxf(stride, maxf(reach.x, reach.z))
		if not playing.is_empty():
			player.play(playing)
			player.seek(position, true)
		if stride > 0.1:
			pace = clampf(stride / (NPC_STANCE_SHARE * animation.length), 0.5, 4.0)
	player.set_meta("walk_pace_m_s", pace)
	return pace

## Plays Idle, Walk or Run for a character from ground speed (m/s). Walk plays at the pace measured
## from its clip; Run is authored near 2.2 m/s. Falls back to Walk when Run is missing (elderly models).
func _play_npc(player: AnimationPlayer, speed_m_s: float) -> void:
	if player == null:
		return
	var wanted := "idle"
	if speed_m_s > 1.55:
		wanted = "run"
	elif speed_m_s > 0.05:
		wanted = "walk"
	var clip := _npc_clip(player, wanted)
	if clip.is_empty() and wanted == "run":
		wanted = "walk"
		clip = _npc_clip(player, wanted)
	if clip.is_empty():
		return
	var reference := 2.2 if wanted == "run" else 1.0
	if wanted == "walk":
		reference = _npc_walk_pace(player, clip)
	var scale := 1.0 if wanted == "idle" else clampf(speed_m_s / reference, 0.35, 1.85)
	player.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	player.speed_scale = scale
	if player.current_animation != clip:
		player.play(clip, 0.2)

func _npc_clip(player: AnimationPlayer, wanted: String) -> String:
	for candidate in player.get_animation_list():
		var lower := String(candidate).to_lower()
		if lower == wanted or lower.ends_with("|" + wanted):
			return String(candidate)
	return ""

## Walks the characters that walk along their routes: they turn towards where they go and play the walking
## clip while they move and the idle one while they stand. Their entry follows them, so that talking to them,
## the minimap and the next render origin all find them where they are.
func _walk_npcs(delta: float) -> void:
	if _npc_walkers.is_empty():
		return
	var now := Time.get_unix_time_from_system() * 1000.0 + _clock_offset_ms
	var ticks := Time.get_ticks_msec()
	for walker in _npc_walkers:
		var index: int = walker.index
		if index >= npcs.get_child_count() or index >= _npc_entries.size():
			continue
		if _held_npcs.has(walker.id):
			walker.gesture_until = 0
			walker.gesture_clip = ""
			continue	# it talks to the player: it stands (`_face_held`)
		var node := npcs.get_child(index) as Node3D
		var sample := _route_sample(walker.route, now)
		var metres: Vector3 = sample[0]
		var velocity: Vector3 = sample[1]
		node.position = _npc_render_position([metres.x, metres.y, metres.z])
		_npc_entries[index].position = [metres.x, metres.y, metres.z]
		var speed := velocity.length()
		var walking := speed > 0.05
		if walking:
			walker.gesture_until = 0
			walker.gesture_clip = ""
			var up := metres.normalized()
			var forward := (velocity - up * velocity.dot(up)).normalized()
			# Models face +Z, and a basis that looks at a point has -Z pointing there.
			var facing := Basis.looking_at(-forward, up).get_rotation_quaternion()
			node.quaternion = node.quaternion.slerp(facing, minf(1.0, delta * 5.0))
		var gesturing := int(walker.gesture_until) > ticks
		if gesturing and not walking:
			continue
		if walker.gesture_until != 0 and not gesturing and not walking:
			walker.gesture_until = 0
			walker.gesture_clip = ""
			_play_npc(walker.player, 0.0)
		if walking != walker.walking or walking:
			walker.walking = walking
			_play_npc(walker.player, speed if walking else 0.0)
			if not walking:
				_maybe_npc_gesture(walker, _npc_entries[index])

## The player starts or ends a conversation with a character. While it lasts the character stands still and turns to the player (the server
## stops the clock of its walk too, so it is where the client sees it); afterwards a walking character goes on to where it was going (the
## routes are asked for again, they go on from where it stood) and one that only stood turns back.
func hold_npc(npc_id: String, held: bool) -> void:
	if held:
		if _held_npcs.has(npc_id):
			_held_npcs[npc_id].released_at = 0
			return
		var home := Quaternion.IDENTITY
		for index in _npc_entries.size():
			if _npc_entries[index].id == npc_id and index < npcs.get_child_count():
				home = (npcs.get_child(index) as Node3D).quaternion
		_held_npcs[npc_id] = {"released_at": 0, "home": home}
	elif _held_npcs.has(npc_id) and _held_npcs[npc_id].released_at == 0:
		_held_npcs[npc_id].released_at = Time.get_ticks_msec()
		_request_animals()

## Turns the characters in conversation to the player (and the released ones that only stood back to where they looked).
func _face_held(delta: float) -> void:
	if _held_npcs.is_empty():
		return
	for npc_id: String in _held_npcs.keys():
		var hold: Dictionary = _held_npcs[npc_id]
		var index := -1
		for candidate in _npc_entries.size():
			if _npc_entries[candidate].id == npc_id:
				index = candidate
		if index < 0 or index >= npcs.get_child_count():
			_held_npcs.erase(npc_id)
			continue
		var node := npcs.get_child(index) as Node3D
		var entry: Dictionary = _npc_entries[index]
		var walker: Variant = _npc_walker(npc_id)
		if walker != null and walker.walking:
			walker.walking = false
			_play_npc(walker.player, 0.0)
		var released: int = hold.released_at
		if released == 0:
			var metres := Vector3(entry.position[0], entry.position[1], entry.position[2])
			if target != Vector3.ZERO and metres != Vector3.ZERO:
				var up := metres.normalized()
				var toward := target * metres.length() - metres
				var forward := toward - up * toward.dot(up)
				if forward.length() > 0.01:
					# Models face +Z, and a basis that looks at a point has -Z pointing there.
					var facing := Basis.looking_at(-forward.normalized(), up).get_rotation_quaternion()
					node.quaternion = node.quaternion.slerp(facing, minf(1.0, delta * 6.0))
		elif walker == null:
			# A character that only stood turns back and is let go.
			node.quaternion = node.quaternion.slerp(hold.home, minf(1.0, delta * 6.0))
			if node.quaternion.angle_to(hold.home) < 0.03:
				_held_npcs.erase(npc_id)
		elif Time.get_ticks_msec() - released > HOLD_RELEASE_MS:
			_held_npcs.erase(npc_id)	# the server did not answer: it goes on by the route it has

func _npc_walker(npc_id: String) -> Variant:
	for walker in _npc_walkers:
		if walker.id == npc_id:
			return walker
	return null

## Plays a one-shot clip on an NPC model (duel flourish or Easter egg). Returns false when missing.
func play_npc_clip(npc_id: String, clip: String) -> bool:
	var player: AnimationPlayer = null
	var walker: Variant = _npc_walker(npc_id)
	if walker != null:
		player = walker.player
	else:
		for index in _npc_entries.size():
			if _npc_entries[index].id == npc_id and index < npcs.get_child_count():
				player = _npc_player(npcs.get_child(index))
				break
	if player == null or clip.is_empty():
		return false
	var name := _npc_clip(player, clip.to_lower())
	if name.is_empty():
		# Egg clips keep their authored capitalisation (`Twerk`).
		for candidate in player.get_animation_list():
			if String(candidate) == clip or String(candidate).ends_with("|" + clip):
				name = String(candidate)
				break
	if name.is_empty():
		return false
	player.get_animation(name).loop_mode = Animation.LOOP_NONE
	player.speed_scale = 1.0
	player.play(name, 0.12)
	if walker != null:
		walker.gesture_clip = name
		walker.gesture_until = Time.get_ticks_msec() + int(maxf(player.current_animation_length, 0.3) * 1000.0)
	return true

## Rare ambient or unlocked egg while the character stands still.
func _maybe_npc_gesture(walker: Dictionary, entry: Dictionary) -> void:
	if walker.player == null or int(walker.gesture_until) > Time.get_ticks_msec():
		return
	var slot := int(Time.get_unix_time_from_system() / 17.0)
	var roll: int = absi(("%s:%s" % [entry.id, slot]).hash()) % 100
	var eggs: Array = entry.get("unlocked_eggs", []) if entry.get("unlocked_eggs") is Array else []
	var pick := ""
	if roll < 4 and not eggs.is_empty():
		pick = str(eggs[abs(("%s:egg:%s" % [entry.id, slot]).hash()) % eggs.size()])
	elif roll < 12:
		var common: Array[String] = []
		for name in COMMON_GESTURES:
			if not _npc_clip(walker.player, name.to_lower()).is_empty() or _npc_has_clip(walker.player, name):
				common.append(name)
		if not common.is_empty():
			pick = common[abs(("%s:soft:%s" % [entry.id, slot]).hash()) % common.size()]
	if not pick.is_empty():
		play_npc_clip(entry.id, pick)

func _npc_has_clip(player: AnimationPlayer, clip: String) -> bool:
	for candidate in player.get_animation_list():
		if String(candidate) == clip or String(candidate).ends_with("|" + clip):
			return true
	return false

## Fetches the animals' routes at once (a struck animal runs off); the periodic refresh does the same.
func refresh_animals() -> void:
	_request_animals()

## Asks the server for the routes of the animals again, without rebuilding the region.
func _request_animals() -> void:
	if server_url.is_empty() or target == Vector3.ZERO or not objects_loaded or (_walkers.is_empty() and _npc_walkers.is_empty()) or is_instance_valid(_animals_request):
		return
	_animals_request = HTTPRequest.new()
	_animals_request.timeout = 8.0
	_animals_request.max_redirects = 0
	_animals_request.body_size_limit = 2 * 1024 * 1024
	_animals_request.request_completed.connect(_on_animals_received.bind(_region_generation))
	add_child(_animals_request)
	var point := target.normalized() * RADIUS * 1000.0
	var headers := PackedStringArray()
	if not auth_token.is_empty():
		headers.append("Authorization: Bearer " + auth_token)
	if _animals_request.request(server_url + "/world/objects?x=%.9f&y=%.9f&z=%.9f" % [point.x, point.y, point.z], headers) != OK:
		_animals_request.queue_free()
		_animals_request = null

func _on_animals_received(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, generation: int) -> void:
	if is_instance_valid(_animals_request):
		_animals_request.queue_free()
	_animals_request = null
	if generation != _region_generation or result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not data is Dictionary or data.get("version") != 1 or data.get("heightmap_sha256") != environment.get("heightmap_sha256") or data.get("seed") != environment.get("seed") or not data.get("objects") is Array:
		return
	_clock_offset_ms = _server_offset(data.get("server_time_ms"))
	var routes := {}
	for entry: Variant in data.objects:
		if entry is Dictionary and entry.get("id") is String and entry.has("wander"):
			var route := _parse_route(entry.wander)
			if not route.is_empty():
				routes[entry.id] = route
	for walker in _walkers:
		if routes.has(walker.id):
			walker.route = routes[walker.id]
	if data.get("npcs") is Array:
		var walks := {}
		for entry: Variant in data.npcs:
			if entry is Dictionary and entry.get("id") is String and entry.has("wander"):
				var route := _parse_route(entry.wander)
				if not route.is_empty():
					walks[entry.id] = route
		for walker in _npc_walkers:
			if walks.has(walker.id):
				walker.route = walks[walker.id]
				if _held_npcs.has(walker.id) and _held_npcs[walker.id].released_at != 0:
					_held_npcs.erase(walker.id)	# the new route goes on from where it stood
		sync_npc_health(data.npcs)

## The nearest walking animal within reach of a server position in metres.
func nearest_animal(player_metres: Vector3, reach_m: float) -> Dictionary:
	var best := {}
	var best_distance := INF
	for walker in _walkers:
		var coordinates: Array = walker.placement.coordinates
		var distance := player_metres.distance_to(Vector3(coordinates[0], coordinates[1], coordinates[2]))
		if distance <= reach_m and distance < best_distance:
			best = walker.placement
			best_distance = distance
	return best

## Moves fish around their anchor and turns them along their path.
func _swim() -> void:
	if _swimmers.is_empty():
		return
	var seconds := Time.get_ticks_msec() / 1000.0
	for swimmer in _swimmers:
		var node: Node3D = swimmer.node
		if not is_instance_valid(node):
			continue
		var radius: float = swimmer.radius
		var angle: float = swimmer.phase + seconds * swimmer.speed / radius
		node.position = Vector3(cos(angle), 0.0, sin(angle)) * radius
		node.rotation.y = atan2(-sin(angle), cos(angle))

## What an object can be harvested for, or an empty dictionary for scenery.
func _harvest_info(data: Variant) -> Dictionary:
	if data is Dictionary and data.get("kind") in ["tree", "rock", "logs", "fence"] and data.get("tool") is String and (data.get("hits") is int or data.get("hits") is float):
		return {"kind": data.kind, "tool": data.tool, "hits": int(data.hits), "bare": data.get("bare") == true}
	return {}

## The nearest harvestable object within reach of a server position in metres.
func nearest_harvestable(player_metres: Vector3, reach_m: float) -> Dictionary:
	var best := {}
	var best_distance := INF
	for placement: Dictionary in placements:
		if placement.harvest.is_empty():
			continue
		var coordinates: Array = placement.coordinates
		var distance := player_metres.distance_to(Vector3(coordinates[0], coordinates[1], coordinates[2]))
		if distance <= reach_m + float(placement.collision_radius_m) and distance < best_distance:
			best = placement
			best_distance = distance
	# A wooden fence is a prop, not a placement: it is measured from its middle and reaches as far as its ends.
	for entry: Dictionary in _prop_entries:
		var harvest := _harvest_info(entry.get("harvest"))
		if harvest.is_empty():
			continue
		var reach := float(entry.get("collision_radius_m", 0.0))
		var at: Array = entry.position
		var distance := player_metres.distance_to(Vector3(at[0], at[1], at[2]))
		if distance <= reach_m + reach and distance < best_distance:
			best = {"id": entry.id, "coordinates": at, "harvest": harvest, "collision_radius_m": reach}
			best_distance = distance
	return best

## The seat a sitting character takes on the nearest rock: the top of the rock above its middle, in global coordinates, or an
## empty dictionary when no rock is within reach (the character then sits where it stands).
func rock_seat(player_metres: Vector3, reach_m: float) -> Dictionary:
	var best := {}
	var best_distance := INF
	for placement: Dictionary in placements:
		if placement.harvest.is_empty() or placement.harvest.get("kind") != "rock":
			continue
		var coordinates: Array = placement.coordinates
		var distance := player_metres.distance_to(Vector3(coordinates[0], coordinates[1], coordinates[2]))
		if distance <= reach_m + float(placement.collision_radius_m) and distance < best_distance:
			best = placement
			best_distance = distance
	if best.is_empty():
		return {}
	var node := objects.get_node_or_null(NodePath(String(best.id).validate_node_name())) as Node3D
	if node == null or not node.is_inside_tree():
		return {}
	var box := _combined_aabb(node, Transform3D.IDENTITY)
	if box == AABB():
		return {}
	# A little under the highest point: the rocks are lumpy and the seat is the broad part of the top.
	var local_top := Vector3(box.position.x + box.size.x * 0.5, box.position.y + box.size.y * 0.92, box.position.z + box.size.z * 0.5)
	return {"top": node.global_transform * local_top, "id": best.id}

## Requests the objects again, for example after a tree was felled or an item dropped.
func refresh_objects() -> void:
	if server_url.is_empty() or target == Vector3.ZERO:
		return
	if is_instance_valid(_objects_request):
		_objects_refresh_pending = true
		return
	_request_objects(target.normalized())

## Most far objects the client takes from one region (the server sends at most 1800).
const FAR_MAX := 2500
## Per model id the meshes of its scene with their transform inside the model, for the far ring.
var _far_parts_cache := {}

## The ring of static scenery beyond the near objects (`far` of /world/objects): trees, rocks and shrubs drawn as
## one MultiMesh per mesh of a model, with no shadows, collision or harvest, out to the edge of the detail disk. As the
## player walks they appear at the edge as small things and grow; the near list takes them over as real objects.
func _apply_far(data: Variant) -> void:
	if not data is Array or data.size() > FAR_MAX or target == Vector3.ZERO:
		return
	var limit_km := _detail_radius * 0.97
	var groups := {}
	for entry: Variant in data:
		if not entry is Dictionary or not entry.get("model") is String or not _models.has(entry.model) or not entry.get("position") is Array or entry.position.size() != 3:
			continue
		var valid := true
		for value: Variant in entry.position:
			valid = valid and (value is float or value is int) and is_finite(float(value)) and absf(value) <= 7000000.0
		var scale_m: Variant = entry.get("scale_m")
		var yaw: Variant = entry.get("yaw")
		if not valid or not (scale_m is float or scale_m is int) or not (yaw is float or yaw is int) or scale_m <= 0 or scale_m > 20:
			continue
		var point := Vector3(entry.position[0] / 1000.0, entry.position[1] / 1000.0, entry.position[2] / 1000.0)
		if point.length() < RADIUS - 8.1 or point.length() > RADIUS + 8.1 or point.normalized().distance_to(target.normalized()) * RADIUS > limit_km:
			continue
		if not groups.has(entry.model):
			groups[entry.model] = []
		groups[entry.model].append(entry)
	for model_key: String in groups:
		var parts := _far_parts(model_key)
		var list: Array = groups[model_key]
		for part: Dictionary in parts:
			var multimesh := MultiMesh.new()
			multimesh.transform_format = MultiMesh.TRANSFORM_3D
			multimesh.mesh = part.mesh
			multimesh.instance_count = list.size()
			for index in list.size():
				var entry: Dictionary = list[index]
				var up := Vector3(entry.position[0], entry.position[1], entry.position[2]).normalized()
				var basis := Basis(Quaternion(Vector3.UP, up) * Quaternion(Vector3.UP, float(entry.yaw))) * Basis.from_scale(Vector3.ONE * float(entry.scale_m) / 1000.0)
				var lift := Vector3(0.0, float(entry.get("ground_offset_m", 0.0)) / float(entry.scale_m), 0.0)
				var placed := Transform3D(basis, _render_position(entry.position)) * Transform3D(Basis(), lift) * (part.transform as Transform3D)
				multimesh.set_instance_transform(index, placed)
			var instance := MultiMeshInstance3D.new()
			instance.name = "Far_%s" % model_key.validate_node_name()
			instance.multimesh = multimesh
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			objects.add_child(instance)

## The meshes of a model (static ones only) and where each sits inside the model, cached.
func _far_parts(model_key: String) -> Array:
	if _far_parts_cache.has(model_key):
		return _far_parts_cache[model_key]
	var parts: Array = []
	var selected: Dictionary = _models[model_key]
	if not _scenes.has(selected.id):
		_scenes[selected.id] = load(selected.scene)
	if selected.has("animation") or selected.has("swim_radius_m") or not _scenes[selected.id] is PackedScene:
		_far_parts_cache[model_key] = parts
		return parts
	var root: Node = _scenes[selected.id].instantiate()
	var meshes := root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		meshes.append(root)
	for mesh_instance: MeshInstance3D in meshes:
		if mesh_instance.mesh == null or mesh_instance.skin != null:
			continue
		var transform := mesh_instance.transform if mesh_instance != root else Transform3D()
		var parent := mesh_instance.get_parent()
		while parent != null and parent != root and mesh_instance != root:
			if parent is Node3D:
				transform = (parent as Node3D).transform * transform
			parent = parent.get_parent()
		if mesh_instance != root and root is Node3D:
			transform = (root as Node3D).transform * transform
		var mesh: Mesh = mesh_instance.mesh
		parts.append({"mesh": mesh, "transform": transform})
	root.free()
	_far_parts_cache[model_key] = parts
	return parts

func _place_object(entry: Dictionary) -> void:
	var selected: Dictionary = _models[entry.model]
	if not _scenes.has(selected.id):
		_scenes[selected.id] = load(selected.scene)
	var model: Node = _scenes[selected.id].instantiate()
	if not model is Node3D:
		model.free()
		return
	if selected.has("metallic"):
		var meshes := model.find_children("*", "MeshInstance3D", true, false)
		if model is MeshInstance3D:
			meshes.append(model)
		for mesh_instance: MeshInstance3D in meshes:
			for surface in mesh_instance.mesh.get_surface_count():
				var source := mesh_instance.get_active_material(surface)
				if source is StandardMaterial3D:
					var material := source.duplicate() as StandardMaterial3D
					material.metallic = selected.metallic
					mesh_instance.set_surface_override_material(surface, material)
	var swimmer: Node3D = null
	var player: AnimationPlayer = null
	if selected.has("animation"):
		player = _animate(model, selected.animation, entry.id)
		if selected.has("swim_radius_m"):
			swimmer = Node3D.new()
			swimmer.name = "Swimmer"
	var placement := Node3D.new()
	placement.name = entry.id.validate_node_name()
	placement.position = _render_position(entry.position)
	var point := Vector3(entry.position[0] / 1000.0, entry.position[1] / 1000.0, entry.position[2] / 1000.0)
	placement.quaternion = Quaternion(Vector3.UP, point.normalized()) * Quaternion(Vector3.UP, entry.yaw)
	placement.scale = Vector3.ONE * entry.scale_m / 1000.0
	# Vertical placement offset in metres (negative sinks into the ground). 0 A.D. figs and
	# similar trees put only root tips at Y=0; the solid flare sits ~2 m higher and floats
	# unless the server sends a deep enough ground_offset_m.
	var ground_offset: float = entry.get("ground_offset_m", 0.0)
	if ground_offset != 0.0:
		model.position.y = ground_offset / float(entry.scale_m)
	if swimmer != null:
		swimmer.add_child(model)
		placement.add_child(swimmer)
		var hash: int = String(entry.id).hash()
		# Fish swim at 0.3 to 0.9 metres per second on a circle; the radius is in model units.
		var speed := 0.3 + float(hash % 7) * 0.1
		_swimmers.append({"node": swimmer, "radius": float(selected.swim_radius_m) / float(entry.scale_m), "speed": speed / float(entry.scale_m), "phase": float(hash % 628) / 100.0})
	else:
		placement.add_child(model)
	objects.add_child(placement)
	if CREATURE_CALLS.has(str(selected.id)):
		_voiced.append({"node": placement, "model": str(selected.id)})
	var record := {"id":entry.id,"model":selected.id,"position":point,"coordinates":entry.position.duplicate(),"scale":placement.scale,"rotation":placement.quaternion,"biome":BIOMES[int(entry.biome)],"collision_radius_m":entry.collision_radius_m,"harvest":_harvest_info(entry.get("harvest"))}
	placements.append(record)
	if entry.has("wander"):
		_walkers.append({
			"id": entry.id,
			"node": placement,
			"placement": record,
			"player": player,
			"route": _parse_route(entry.wander),
			"walking": false,
			"face_z": float(selected.get("face_z", 1.0)),
		})