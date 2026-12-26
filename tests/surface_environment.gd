extends SceneTree

const SURFACE := preload("res://scripts/surface_environment.gd")
const SHADER := preload("res://scripts/planet_surface.gdshader")
var _checks := 0
var _failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error(message)

## The worker-thread disk: identical to the synchronous one, slid (not jumped) while it is computed,
## and a build that was asked for and superseded never reaches the scene. Whether a water mesh comes
## with the land one depends on whether the disk holds any water, so it is not counted here:
## `_test_pond` checks a disk that does, and dry ground raises none at all.
func _test_async_detail(surface: Node3D) -> void:
	surface.show_region(Vector3.FORWARD)
	var expected: PackedVector3Array = surface.detail.get_child(0).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	surface.async_detail = true
	surface.show_region(Vector3.FORWARD)
	_check(surface._detail_pending, "An asynchronous build is pending until the worker has finished")
	surface.show_region(Vector3.FORWARD)
	for _frame in 600:
		if not surface._detail_pending:
			break
		await process_frame
	_check(not surface._detail_pending and surface.detail.get_child_count() >= 1, "The asynchronous build arrives with a land mesh")
	var arrived: PackedVector3Array = surface.detail.get_child(0).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	_check(arrived == expected, "The asynchronous disk has exactly the vertices of the synchronous one")
	var moved: Array = surface._origin_metres.duplicate()
	moved = [6371001.0, 0.0, 0.0] if moved.size() != 3 else moved
	surface.set_render_origin(moved)
	surface.set_render_origin([])
	_check(surface._detail_pending, "Moving the origin twice leaves only the last build pending")
	for _frame in 600:
		if not surface._detail_pending:
			break
		await process_frame
	_check(not surface._detail_pending and surface.detail.position == Vector3.ZERO and surface.detail.get_child_count() >= 1, "A superseded build is dropped and the disk is back at its own origin")
	surface.async_detail = false
	surface.show_region(Vector3.FORWARD)

## A pond of a landscape patch is water for the client as it is for the server: the surface is announced where the
## water stands above the ground, and nowhere else. The water mesh stays a flat plane over the bowl (not a sheet
## ramping down the bank into the bed).
func _test_pond(surface: Node3D) -> void:
	var point := [0.0, 0.0, -1.0]
	var size := 200
	var grid := PackedFloat32Array()
	var water := PackedFloat32Array()
	grid.resize(size * size)
	grid.fill(-20.0)
	water.resize(size * size)
	water.fill(-4.0)
	var height_m: float = surface.elevation64_base(point) * 1000.0
	var saved: Array = surface._terrain_patches
	var patch := {"place": "pond", "anchor": [0.0, 0.0, -6371.0], "anchor_height_m": height_m, "extent": [400.0, 400.0], "offset": [0.0, 0.0], "feather": 60.0, "axes": surface._terrain_axes(point), "heightmap_url": "", "water_url": "", "clear_url": "", "grid": grid, "water_grid": water, "clear_image": null, "width": size, "height": size}
	surface._terrain_patches = [patch]
	var metres := [0.0, 0.0, -6371000.0 - height_m]
	var level: float = surface.water_surface_km(metres)
	_check(is_finite(level) and absf(level * 1000.0 - (height_m - 0.4)) < 0.01, "The surface of a pond is announced 40 cm under the anchor height")
	surface.show_region(Vector3(0, 0, -1))
	_check(surface.detail.get_child_count() == 2, "A pond patch builds land and water meshes")
	var water_mesh: ArrayMesh = surface.detail.get_child(1).mesh
	var water_arrays := water_mesh.surface_get_arrays(0)
	var water_verts: PackedVector3Array = water_arrays[Mesh.ARRAY_VERTEX]
	var water_uv2: PackedVector2Array = water_arrays[Mesh.ARRAY_TEX_UV2]
	var water_tris: PackedInt32Array = water_arrays[Mesh.ARRAY_INDEX]
	_check(water_tris.size() > 0 and water_tris.size() < surface.detail.get_child(0).mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size(), "Water only keeps cells that touch the pond")
	var wet_radii: Array[float] = []
	for index in water_verts.size():
		if water_uv2[index].y > -50.0:
			# Absolute radius from the planet centre (render origin is the patch anchor).
			var absolute: Vector3 = water_verts[index] + Vector3(0, 0, -6371.0)
			wet_radii.append(absolute.length())
	_check(wet_radii.size() > 8, "The pond has wet water vertices")
	if not wet_radii.is_empty():
		var lo: float = wet_radii.min()
		var hi: float = wet_radii.max()
		# A flat pond surface: wet verts share one radius within a few centimetres (not the 2 m bowl).
		_check(hi - lo < 0.05, "Water over a carved bowl stays a flat plane (spread %.3f km)" % (hi - lo))
	surface._terrain_patches = []
	_check(not is_finite(surface.water_surface_km(metres)) or absf(surface.water_surface_km(metres) * 1000.0 - (height_m - 0.4)) > 0.01, "Without the patch there is no pond")
	surface._terrain_patches = [patch.duplicate()]
	grid.fill(0.0)
	surface._terrain_patches[0].grid = grid
	_check(not is_finite(surface.water_surface_km(metres)), "Water below the ground is not a surface")
	surface._terrain_patches = saved

## The dry ground of a patch is land even below sea level (Uruk's floodplain lies at -3 m on dry steppe), as the
## server walks it; only over the coarse sea it stays under water.
func _test_sunken_patch(surface: Node3D) -> void:
	var point := [0.0, 0.0, -1.0]
	var size := 32
	var grid := PackedFloat32Array()
	var water := PackedFloat32Array()
	grid.resize(size * size)
	water.resize(size * size)
	water.fill(-32768.0)
	var saved: Array = surface._terrain_patches
	surface._terrain_patches = [{"place": "floodplain", "anchor": [0.0, 0.0, -6371.0], "anchor_height_m": -3.0, "extent": [400.0, 400.0], "offset": [0.0, 0.0], "feather": 60.0, "axes": surface._terrain_axes(point), "heightmap_url": "", "water_url": "", "clear_url": "", "grid": grid, "water_grid": water, "clear_image": null, "width": size, "height": size}]
	var index: int = surface.environment_index(Vector3(0, 0, -1))
	var biome: Variant = surface.environment.biomes[index]
	var metres := [0.0, 0.0, -6371000.0 + 3.0]
	surface.environment.biomes[index] = 3.0
	_check(not is_finite(surface.water_surface_km(metres)), "A patch's dry floodplain below sea level over dry land is not water")
	_check(not surface._minimap_water_at(point), "The map shows no water on a dry floodplain below sea level")
	surface.environment.biomes[index] = 0.0
	var level: float = surface.water_surface_km(metres)
	_check(is_finite(level) and absf(level) < 1.0e-9, "Over the coarse sea a patch's ground below 0 m is under the sea")
	_check(surface._minimap_water_at(point), "The map shows the sea over a sunken patch on the coast")
	surface.environment.biomes[index] = biome
	surface._terrain_patches = saved

## A coarse river is the server's carved channel (`a_coarse_river_is_a_carved_channel_of_water_the_client_draws`):
## 2 m deep on its line, its water 0.6 m below the bank, dry 100 m aside, and gone under a landscape patch.
func _test_coarse_river(surface: Node3D) -> void:
	var index: int = surface.environment_index(Vector3(1, 0, 0))
	var saved := [surface.environment.biomes[index], surface.environment.flow[index], surface.environment.downstream[index], surface.environment.biomes[index + 1]]
	surface.environment.biomes[index] = 2.0
	surface.environment.flow[index] = 49.0
	surface.environment.downstream[index] = float(index + 1)
	surface.environment.biomes[index + 1] = 3.0
	surface._index_rivers()
	var centre: Array = surface._river_centre(index)
	var base: float = surface.elevation64_base(centre) * 1000.0
	_check(absf(surface._river_carve_m(centre) - 2.0) < 1.0e-6, "A coarse river is carved 2 m deep on its line")
	_check(absf(base - surface.elevation64(centre) * 1000.0 - 2.0) < 1.0e-4, "The ground follows the carved channel")
	var metres := [centre[0] * (6371000.0 + base - 2.0), centre[1] * (6371000.0 + base - 2.0), centre[2] * (6371000.0 + base - 2.0)]
	var level: float = surface.water_surface_km(metres)
	_check(is_finite(level) and absf(level * 1000.0 - (base - 0.6)) < 1.0e-4, "The river's water stands 0.6 m below the bank")
	_check(surface._minimap_water_at(centre), "The map shows the coarse river")
	var aside: Array = surface._unit64([centre[0], centre[1] + 100.0 / 6371000.0, centre[2]])
	_check(surface._river_carve_m(aside) == 0.0 and not surface._minimap_water_at(aside), "100 m aside the steppe is dry")
	var saved_patches: Array = surface._terrain_patches
	surface._terrain_patches = [{"place": "over", "anchor": [centre[0] * 6371.0, centre[1] * 6371.0, centre[2] * 6371.0], "anchor_height_m": base, "extent": [400.0, 400.0], "offset": [0.0, 0.0], "feather": 50.0, "axes": surface._terrain_axes(centre), "heightmap_url": "", "water_url": "", "clear_url": "", "grid": null, "water_grid": null, "clear_image": null, "width": 0, "height": 0}]
	_check(not is_finite(surface._river_level_m(centre)), "A landscape patch replaces a coarse river")
	surface._terrain_patches = saved_patches
	surface.environment.biomes[index] = saved[0]
	surface.environment.flow[index] = saved[1]
	surface.environment.downstream[index] = saved[2]
	surface.environment.biomes[index + 1] = saved[3]
	surface._index_rivers()

## A datadisk river is clipped exactly at a landscape patch that has a clearing mask: it is drawn
## up to the patch edge on both sides and not under it, so it meets the patch's own water without a gap.
func _test_river_clipping(surface: Node3D) -> void:
	var saved: Array = surface._terrain_patches
	var point: Array = surface._unit64([1.0, 0.0, 0.0])
	var axes: Array = surface._terrain_axes(point)
	var across := Vector3(axes[0][0], axes[0][1], axes[0][2])
	var middle := Vector3(point[0], point[1], point[2])
	var patch := {"place": "blocking", "anchor": [middle.x * 6371.0, middle.y * 6371.0, middle.z * 6371.0], "anchor_height_m": 0.0, "extent": [400.0, 400.0], "offset": [0.0, 0.0], "feather": 50.0, "axes": axes, "heightmap_url": "", "water_url": "", "clear_url": "res://clear.png", "grid": null, "water_grid": null, "clear_image": null, "width": 0, "height": 0}
	surface._terrain_patches = [patch]
	var start := (middle - across * 0.0005).normalized()
	var end := (middle + across * 0.0005).normalized()
	var length_m := start.angle_to(end) * 6371000.0
	var piece: Array = surface._patch_interval(patch, start, end)
	var span_m: float = (float(piece[1]) - float(piece[0])) * length_m
	_check(piece[0] < piece[1] and absf(span_m - 400.0) < 20.0, "The patch blocks a river over its own width, not more")
	var pieces: Array = surface._river_pieces(start, end, true)
	_check(pieces.size() == 2 and float(pieces[0][0]) == 0.0 and absf(float(pieces[-1][1]) - 1.0) < 0.000001, "The river is drawn up to the patch edge on both sides")
	_check(absf(float(pieces[0][1]) - float(piece[0])) < 0.000001 and absf(float(pieces[1][0]) - float(piece[1])) < 0.000001, "The river's pieces meet the patch exactly")
	_check(surface._river_pieces(start, end, false) == pieces, "A coarse river is cut at the patch edge too")
	var inner_start := (middle - across * 0.00002).normalized()
	var inner_end := (middle + across * 0.00002).normalized()
	_check(surface._river_pieces(inner_start, inner_end, true).is_empty(), "A river under the patch draws nothing")
	patch["clear_url"] = ""
	surface._terrain_patches = [patch]
	_check(surface._river_pieces(start, end, true).size() == 1, "A plain patch lets the canal through, as the server does")
	_check(surface._river_pieces(start, end, false).size() == 2, "A plain patch still replaces the ground of a coarse river")
	# A built canal is carved inside a patch with streets of its own; a natural river is not.
	patch["clear_url"] = "res://clear.png"
	surface._terrain_patches = [patch]
	var course := []
	for unit: Vector3 in [start, end]:
		course.append([rad_to_deg(asin(unit.y)), rad_to_deg(atan2(-unit.z, unit.x)), 8.0])
	surface.set_disk_rivers([{"id": "test:river", "points": course}])
	_check(surface._patch_carve_m(point) == 0.0, "A natural river does not cut a city's streets")
	surface.set_disk_rivers([{"id": "test:canal", "points": course, "bed_m": 1.5}])
	_check(absf(surface._patch_carve_m(point) - 1.5) < 0.01, "A built canal is carved to its own depth inside a city")
	surface.set_disk_rivers([])
	surface._terrain_patches = saved

## Grass is decorative and deterministic: the same place grows the same tufts, only grassy ground grows any.
func _test_grass(surface: Node3D) -> void:
	surface.show_region(Vector3.FORWARD)
	var first := _grass_signature(surface)
	surface.show_region(Vector3.FORWARD)
	_check(first[0] > 0, "Forest ground grows grass tufts")
	_check(first == _grass_signature(surface), "The same region grows exactly the same grass")
	var forest_count: int = first[0]
	surface.environment.biomes.fill(3)
	surface.show_region(Vector3.FORWARD)
	_check(_grass_signature(surface)[0] == 0, "Beaches grow no grass")
	surface.environment.biomes.fill(4)
	surface.show_region(Vector3.FORWARD)
	_check(_grass_signature(surface)[0] > forest_count, "Grassland is thicker than forest floor")
	surface.environment.biomes.fill(5)
	surface.show_region(Vector3.FORWARD)

## The developer flight fetches the scenery around it, but not at every step of the ground: a
## city is asked for again only after `DEV_OBJECTS_KM` of flight.
func _test_dev_stream(surface: Node3D) -> void:
	surface._streamed_objects = Vector3.ZERO
	_check(surface._objects_needed(Vector3.RIGHT), "The first scenery fetch of the flight always happens")
	surface._streamed_objects = Vector3.RIGHT
	var half: float = surface.DEV_OBJECTS_KM * 0.5 / surface.RADIUS
	_check(not surface._objects_needed(Vector3(cos(half), sin(half), 0.0)), "Half the distance does not fetch the scenery again")
	var twice: float = surface.DEV_OBJECTS_KM * 2.0 / surface.RADIUS
	_check(surface._objects_needed(Vector3(cos(twice), sin(twice), 0.0)), "Beyond the distance the scenery is fetched again")
	var walked: float = surface.WALK_OBJECTS_KM * 1.5 / surface.RADIUS
	_check(surface._objects_needed(Vector3(cos(walked), sin(walked), 0.0), surface.WALK_OBJECTS_KM), "A walker gets the scenery again long before the flight would")
	_check(surface.WALK_OBJECTS_KM <= 0.1, "A walker never leaves the 230 m the server sends working objects for")
	surface._streamed_objects = Vector3.ZERO
	# The workers report through a callable that has the part bound to it.
	surface._detail_grass_total = 0
	surface._detail_grass_done = 0
	surface._detail_water_total = 0
	surface._detail_note.bind(1).call(40, 0)
	surface._detail_note.bind(1).call(0, 1)
	_check(surface._detail_grass_total == 40 and surface._detail_grass_done == 1 and surface._detail_water_total == 0, "The grass workers' work is counted as grass")

## [tufts, checksum of every transform] of the grass under the region.
func _grass_signature(surface: Node3D) -> Array:
	var count := 0
	var sum := 0.0
	for chunk in surface.grass.get_children():
		var buffer: PackedFloat32Array = chunk.multimesh.buffer
		count += buffer.size() / 16
		for value in buffer:
			sum += value
	return [count, snappedf(sum, 0.0001)]

func _fixture(size: int) -> Dictionary:
	var count := size * size * 6
	var data := {"version":3,"heightmap_sha256":"fixture","seed":"18446744073709551615","face_size":size,"elevation_m":[],"water_m":[],"biomes":[],"downstream":[],"flow":[]}
	for index in count:
		data.elevation_m.append(1000)
		data.water_m.append(-8001)
		data.biomes.append(5)
		data.downstream.append(-1)
		data.flow.append(1)
	return data

func _object_fixture(surface: Node3D, biome: int = 5) -> Dictionary:
	var data := {"version":1,"heightmap_sha256":surface.environment.heightmap_sha256,"seed":surface.environment.seed,"objects":[]}
	var available: Array = surface.catalog.filter(func(entry: Dictionary) -> bool: return surface.BIOMES[biome] in entry.biomes)
	if available.is_empty():
		return data
	for index in 160:
		var direction: Vector3 = (Vector3.FORWARD * surface.RADIUS + Vector3((index % 16 - 8) * 0.012, (int(index / 16) - 5) * 0.012, 0)).normalized()
		var point: Vector3 = direction * (surface.RADIUS + surface.elevation(direction))
		var selected: Dictionary = available[index % available.size()]
		data.objects.append({"id":"%s:fixture:%d" % [data.seed,index],"model":selected.id,"position":[point.x*1000.0,point.y*1000.0,point.z*1000.0],"scale_m":selected.scale_m,"yaw":0.4,"collision_radius_m":0.5,"biome":biome})
	return data

## The browser build downloads models by need: an answer waits for the packs of its models, is applied when they are mounted,
## and leaves out a model whose pack failed for good.
func _test_art_gating(surface: Node3D) -> void:
	var entry: Dictionary = {}
	for candidate: Dictionary in surface.catalog:
		if candidate.id == "zeroad.palm_date_a":
			entry = candidate
	_check(not entry.is_empty(), "The 0 A.D. date palm is in the catalogue")
	if entry.is_empty():
		return
	var packs: Node = preload("res://scripts/asset_packs.gd").new()
	root.add_child(packs)
	packs._load_manifest(JSON.stringify({"version": 2, "packs": {"flora_palm_date_a": {"file": "packs/flora_palm_date_a.pck", "bytes": 1000, "sha256": "ab".repeat(32), "models": [entry.scene]}}}))
	packs._packs.flora_palm_date_a.state = "loading"	# as if it were being downloaded: nothing is fetched here
	surface.packs = packs
	packs.mounted.connect(surface._on_art_changed)
	packs.failed.connect(surface._on_art_changed)
	var direction := Vector3.FORWARD
	var point: Vector3 = direction * (surface.RADIUS + surface.elevation(direction))
	var biome: int = surface.BIOMES.find(entry.biomes[0]) if not entry.biomes.is_empty() else 5
	var data := {"version": 1, "heightmap_sha256": surface.environment.heightmap_sha256, "seed": surface.environment.seed, "objects": [
		{"id": "%s:art:1" % surface.environment.seed, "model": entry.id, "position": [point.x * 1000.0, point.y * 1000.0, point.z * 1000.0], "scale_m": entry.scale_m, "yaw": 0.4, "collision_radius_m": 0.5, "biome": biome}]}
	var before: int = surface.placements.size()
	_check(surface.apply_objects(data) and surface._pending_objects != null and surface.placements.size() == before, "An answer whose model is not downloaded waits and changes nothing")
	_check(surface.art_fraction() == 0.0, "Nothing of the waiting models has arrived")
	packs._packs.flora_palm_date_a.state = "mounted"
	packs.mounted.emit("flora_palm_date_a")
	await process_frame
	await process_frame
	_check(surface._pending_objects == null and surface.placements.size() == 1, "The waiting answer is applied when the pack is mounted")
	packs._packs.flora_palm_date_a.state = "loading"
	_check(surface.apply_objects(data) and surface._pending_objects != null, "A newer answer waits again")
	packs._packs.flora_palm_date_a.state = "failed"
	packs.failed.emit("flora_palm_date_a")
	await process_frame
	await process_frame
	_check(surface._pending_objects == null and surface.placements.is_empty(), "A model whose pack failed for good is left out, the rest is drawn")
	# A scene that waits too long is drawn without the missing model and drawn again when it arrives.
	packs._packs.flora_palm_date_a.state = "loading"
	_check(surface.apply_objects(data) and surface._pending_objects != null, "Another answer waits")
	surface._gate_expired(data)
	_check(surface._pending_objects == null and surface.objects_loaded and surface.placements.is_empty() and surface._deferred_objects != null, "After the limit the scene is drawn without the missing model")
	packs._packs.flora_palm_date_a.state = "mounted"
	surface._deferred_queued = true
	surface._redraw_deferred()
	_check(surface.placements.size() == 1 and surface._deferred_objects == null, "The model is drawn when it has arrived")
	surface.packs = null
	packs.queue_free()

func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var surface := SURFACE.new()
	surface.land_material = ShaderMaterial.new()
	surface.land_material.shader = SHADER
	surface.water_material = ShaderMaterial.new()
	surface.water_material.shader = SHADER
	surface.water_material.set_shader_parameter("water_pass", true)
	world.add_child(surface)
	_check(surface.catalog.size() == 337, "All Nature variants, packs, ED waterfowl and the 0 A.D. flora and fauna have validated entries")
	_check(surface.catalog.filter(func(entry: Dictionary) -> bool: return entry.id.begins_with("nature.")).size() == 162, "161 Nature Kit variants plus the reed clump")
	for entry in surface.catalog:
		var scene := load(entry.scene) as PackedScene
		_check(scene != null, entry.id + " loads as a PackedScene")
		var model := scene.instantiate()
		_check(model is Node3D and not model.find_children("*", "MeshInstance3D", true, false).is_empty(), entry.id + " contains real 3D meshes")
		model.free()
	for face in 6:
		for position in [Vector2(-0.7, -0.4), Vector2(0.8, 0.6), Vector2.ZERO]:
			var mapped := surface.coordinates(surface.cube_point(face, position.x, position.y))
			_check(int(mapped.x) == face and absf(mapped.y - (position.x + 1) * 0.5) < 0.00001 and absf(mapped.z - (1 - position.y) * 0.5) < 0.00001, "Cube-sphere inverse preserves face, coordinates and north-up rows")
	var image := Image.create(96, 16, false, Image.FORMAT_L8)
	image.fill(Color(0.5625, 0.5625, 0.5625))
	surface.heightmap = metres_of(image)
	surface.heightmap_size = image.get_height()
	var texture := ImageTexture.create_from_image(image)
	for material in [surface.land_material, surface.water_material]:
		material.set_shader_parameter("heightmap", texture)
		material.set_shader_parameter("has_heightmap", true)
	var data := _fixture(16)
	_check(not surface.apply_environment(data, "another-map", data.seed), "Foreign heightmap checksum is rejected")
	_check(not surface.apply_environment(data, "fixture", "42"), "Foreign seed is rejected without integer precision loss")
	var invalid := data.duplicate(true)
	invalid.biomes[0] = 99
	_check(not surface.apply_environment(invalid, "fixture", data.seed), "Unknown biomes are rejected")
	invalid = data.duplicate(true)
	invalid.downstream[0] = data.biomes.size()
	_check(not surface.apply_environment(invalid, "fixture", data.seed), "Out-of-bounds drainage is rejected")
	_check(surface.apply_environment(data, "fixture", data.seed), "Valid server environment is accepted")
	surface.show_region(Vector3.FORWARD)
	_check(surface.placements.is_empty() and not surface.objects_loaded, "Missing backend objects are not replaced by invented local obstacles")
	_test_dev_stream(surface)
	var objects := _object_fixture(surface)
	_check(surface.apply_objects(objects), "Authoritative object region is accepted")
	_check(surface.placements.size() == 160 and surface.objects_loaded, "Forest streams the server's bounded populated region")
	var original := surface.placements.duplicate(true)
	surface.show_region(Vector3.FORWARD)
	_check(original == surface.placements, "Region refresh retains visible obstacles until their replacement arrives")
	_check(surface.apply_objects(objects) and original == surface.placements, "Repeated server data preserves model, identity, position, scale and rotation")
	await _test_art_gating(surface)
	_check(surface.apply_objects(objects) and original == surface.placements, "Scenery is back after the pack test")
	var invalid_objects := objects.duplicate(true)
	invalid_objects.seed = "wrong"
	_check(not surface.apply_objects(invalid_objects) and surface.placements == original, "Foreign object identity cannot replace the current scene")
	invalid_objects = objects.duplicate(true)
	invalid_objects.objects[0].model = "unknown"
	_check(not surface.apply_objects(invalid_objects), "Unknown object models are rejected")
	invalid_objects = objects.duplicate(true)
	invalid_objects.objects[0].position[0] = INF
	_check(not surface.apply_objects(invalid_objects), "Non-finite object coordinates are rejected")
	invalid_objects = objects.duplicate(true)
	invalid_objects.objects[1].id = invalid_objects.objects[0].id
	_check(not surface.apply_objects(invalid_objects), "Duplicate obstacle identities are rejected")
	var precise: Array = objects.objects[0].position.duplicate()
	precise[0] -= 0.4
	surface.set_render_origin(precise)
	_check(absf(surface.objects.get_child(0).position.x - 0.0004) < 0.0000001, "Obstacle positioning preserves forty centimetres at planet-scale coordinates")
	var vertices: PackedVector3Array = surface.detail.get_child(0).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = surface.detail.get_child(0).mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX]
	# A disk inscribed in the old square: full vertex grid, fewer triangles (about π/4 of the square).
	_check(vertices.size() == 129 * 129 and indices.size() < 128 * 128 * 6 and indices.size() > int(128 * 128 * 6 * 0.7), "Fine detail is a shared-vertex disk, not a floating square tile")
	# Following the player rebuilds the disk on a worker: the old disk must stay until the new one replaces it, or the
	# player stands over the coarse globe (its long triangles sag far below the ground) while the new one is computed.
	surface.async_detail = true
	var kept_children := surface.detail.get_child_count()
	var old_disk := surface.detail.get_child(0)
	surface.show_region((Vector3.FORWARD * surface.RADIUS + Vector3(0.05, 0.0, 0.0)).normalized())
	_check(kept_children > 0 and surface.detail.get_child_count() == kept_children and surface.detail.get_child(0) == old_disk, "Moving the region keeps the old terrain disk until the new one is ready")
	for frame in 600:
		if not surface._detail_pending:
			break
		await process_frame
	_check(not surface._detail_pending and surface.detail.get_child_count() > 0 and surface.detail.get_child(0) != old_disk, "The new terrain disk replaces the old one when it is ready")
	# A rebuild that was stopped (new patches, a bigger disk) must not make ground lookups index the shown
	# vertices with the grid of the disk that was never finished.
	surface._detail_segments = surface._shown_segments + 64
	surface._detail_radius = surface._shown_radius * 2.0
	var ground_point: Vector3 = surface.ground_position64([surface.target.x * surface.RADIUS * 1000.0, surface.target.y * surface.RADIUS * 1000.0, surface.target.z * surface.RADIUS * 1000.0])
	_check(ground_point.is_finite(), "Ground lookups use the grid of the shown disk, not of the next one")
	surface.async_detail = false
	surface.show_region(Vector3.FORWARD)
	_check(is_equal_approx(surface._detail_radius, surface.DETAIL_RADIUS), "Without a landscape patch the detail disk stays at the default radius")
	# A city patch (Uruk is 6 km) widens the disk so the walled precinct is not cut by a 700 m circle.
	surface._terrain_patches = [{"extent": [6000.0, 6000.0], "offset": [0.0, 0.0], "feather": 120.0, "axes": [[1, 0, 0], [0, 0, 1]], "grid": null, "water_grid": null, "width": 0, "height": 0, "anchor_height_m": 0.0, "place": "uruk", "heightmap_url": "", "water_url": "", "clear_url": ""}]
	surface.show_region(Vector3.FORWARD)
	var city_vertices: PackedVector3Array = surface.detail.get_child(0).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	_check(surface._detail_radius > surface.DETAIL_RADIUS + 0.5 and surface._detail_radius <= surface.DETAIL_RADIUS_MAX, "A landscape patch widens the detail disk toward the settlement")
	_check(city_vertices.size() == (surface._detail_segments + 1) * (surface._detail_segments + 1), "A widened disk keeps a shared-vertex grid scaled to its radius")
	var segments: int = surface._detail_segments
	var radius: float = surface._detail_radius
	var middle := segments / 2
	_check((surface.grid_km(middle + 1, segments, radius) - surface.grid_km(middle, segments, radius)) * 1000.0 < 4.6, "A wide disk is still dense at its centre, so narrow canals are drawn")
	var back := true
	for line in [0, 1, middle - 7, middle, middle + 3, segments]:
		back = back and absf(surface.grid_index(surface.grid_km(line, segments, radius), segments, radius) - line) < 0.01
	_check(back and is_equal_approx(surface.grid_km(segments, segments, radius), radius), "The uneven grid reaches the rim and finds its own lines again")
	surface._terrain_patches = []
	surface.show_region(Vector3.FORWARD)
	_check(surface.detail.top_level and surface.detail.get_child(0).material_override.get_shader_parameter("is_detail"), "Detail uses local coordinates without a second planet-scale transform")
	_check(vertices[0].length() < 2.0, "Detail vertices are local, not planet-scale")
	var shifted := precise.duplicate()
	shifted[0] += 0.01
	surface.set_render_origin(shifted)
	var rebased: PackedVector3Array = surface.detail.get_child(0).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	_check(absf((vertices[0].x - rebased[0].x) - 0.00001) < 0.0000001, "Terrain rebase preserves one centimetre without moving its absolute surface")
	surface.set_render_origin([])
	await _test_async_detail(surface)
	_test_grass(surface)
	_test_pond(surface)
	_test_sunken_patch(surface)
	_test_coarse_river(surface)
	_test_river_clipping(surface)
	for placement in surface.placements:
		_check(placement.position.is_finite() and absf(placement.position.length() - (surface.RADIUS + surface.elevation(placement.position) + 0.0005)) < 0.002, "Objects stand on actual terrain")
	# The local relief is generated into the server's strip (ADR 0020, tested in ishtaria-worldgen);
	# an environment of the old run-time relief must not be drawn over it a second time.
	data.version = 2
	_check(not surface.apply_environment(data, "fixture", data.seed), "Version two (run-time relief) is rejected")
	data.version = 3
	_check(surface.apply_environment(JSON.parse_string(JSON.stringify(data)), "fixture", data.seed), "Version three is accepted after real JSON numeric decoding")
	for metre in 1000:
		var point: Array = [6371000.0, float(metre), 0.0]
		var height: float = surface.elevation64(point)
		point[1] += 0.01
		_check(absf(height - surface.elevation64(point)) < 0.000003, "Terrain height remains continuous during centimeter movement")
	data.seed = "43"
	_check(surface.apply_environment(data, "fixture", "43"), "Another seed is accepted with its matching identity")
	surface.show_region(Vector3.FORWARD)
	_check(surface.apply_objects(_object_fixture(surface)), "Object descriptors follow the new server identity")
	_check(original != surface.placements, "Seed changes object placement")
	if DisplayServer.get_name() != "headless":
		await _capture(world, surface, data)
	var lake := data.duplicate(true)
	lake.biomes.fill(1)
	lake.water_m.fill(2000)
	_check(surface.apply_environment(lake, "fixture", "43"), "Lake levels are accepted")
	surface.show_region(Vector3.FORWARD)
	_check(surface.placements.is_empty(), "No objects spawn underwater")
	_check(not surface.water_map.is_empty() and surface.water_map.has("texture"), "A flooded region bakes a water picture for the minimap")
	# Flow rivers on dry floodplain must not paint the whole coarse cell blue (Gilgamesh hunter).
	var river := data.duplicate(true)
	river.biomes.fill(2)
	river.elevation_m.fill(30)
	river.water_m.fill(30)
	_check(surface.apply_environment(river, "fixture", "43"), "A flow river cell is accepted")
	surface.heightmap = metres_of(Image.create(96, 16, false, Image.FORMAT_RF))
	surface.heightmap_size = 16
	# Land at +31 m (the 8-bit pixel 128 this fixture used to stand for).
	surface.heightmap.fill(31.0)
	surface.show_region(Vector3(1, 0, 0))
	_check(not surface._minimap_water_at([1.0, 0.0, 0.0]), "A dry floodplain in a coarse river cell is not water on the minimap")
	# Landscape patches: bilinear sample at the south/east edge must not index past the grid
	# (regression: row+1 / column+1 without clamping → PackedFloat32Array out of bounds).
	var patch_axes: Array = surface._terrain_axes([1.0, 0.0, 0.0])
	var patch_grid := PackedFloat32Array()
	patch_grid.resize(4 * 4)
	for index in patch_grid.size():
		patch_grid[index] = float(index)
	var edge_patch := {
		"place": "edge",
		"grid": patch_grid,
		"water_grid": null,
		"width": 4,
		"height": 4,
		"extent": [40.0, 40.0],
		"offset": [0.0, 0.0],
		"feather": 2.0,
		"anchor_height_m": 1000.0,
		"anchor": [6371000.0, 0.0, 0.0],
		"axes": patch_axes,
	}
	surface._terrain_patches = [edge_patch]
	var rim_ok := true
	var rim_hit := false
	for local_x in [0.0, 19.5, -19.5]:
		for local_z in [0.0, 19.5, -19.5]:
			var direction: Array = [
				1.0 + float(patch_axes[0][0]) * local_x / 6371000.0 + float(patch_axes[1][0]) * local_z / 6371000.0,
				0.0 + float(patch_axes[0][1]) * local_x / 6371000.0 + float(patch_axes[1][1]) * local_z / 6371000.0,
				0.0 + float(patch_axes[0][2]) * local_x / 6371000.0 + float(patch_axes[1][2]) * local_z / 6371000.0,
			]
			var length := sqrt(direction[0] * direction[0] + direction[1] * direction[1] + direction[2] * direction[2])
			direction = [direction[0] / length, direction[1] / length, direction[2] / length]
			if surface._terrain_local(edge_patch, direction).is_empty():
				continue
			rim_hit = true
			var sample: float = surface._terrain_offset_m(direction, 1000.0)
			if not is_finite(sample):
				rim_ok = false
	_check(rim_hit and rim_ok, "Terrain patch height sample at the grid rim stays in bounds")
	surface._terrain_patches = []
	_check(surface._map_prop_kind("town.road") == "road", "Road modules are roads on the map")
	_check(surface._map_prop_kind("town.wall") == "building" and surface._map_prop_kind("quaternius.castle") == "building", "Walls and ready-made buildings are buildings on the map")
	_check(surface._map_prop_kind("disk:gilgamesh:media/models/architecture/uruk_quarter_01.glb") == "building", "Datadisk structures are buildings on the map whatever their model is named")
	_check(surface._map_prop_kind("town.tree").is_empty() and surface._map_prop_kind("retro.barrels").is_empty(), "Trees and crates stay off the map")
	var footprint: Vector2 = surface._kit_footprint(surface.prop_path("town.road"))
	_check(absf(footprint.x - 1.0) < 0.01 and absf(footprint.y - 1.0) < 0.01, "The road tile's footprint is one model unit square")
	for bridge in ["bridge_edge_wooden", "bridge_edge_hele", "broken_rope_bridge_long"]:
		_check(not surface.prop_path("zeroad." + bridge).is_empty(), "The 0 A.D. bridge %s resolves to a bundled model" % bridge)
	_check(surface.prop_path("zeroad.bridge_small").is_empty() and surface.prop_path("zeroad.../x").is_empty(), "Unknown or malformed 0 A.D. models resolve to nothing")
	var prop_region := {"version":1,"heightmap_sha256":surface.environment.heightmap_sha256,"seed":surface.environment.seed,"objects":[],"props":[
		{"id":"p1","model":"town.road","position":[0.0,6371000.0,0.0],"yaw":0.0,"scale_m":2.5},
		{"id":"p2","model":"town.wall","position":[1000.0,6371000.0,0.0],"yaw":0.0,"scale_m":2.5},
	]}
	_check(surface.apply_objects(prop_region), "A region with roads and buildings is accepted")
	var mapped: Array[Dictionary] = surface.map_props()
	_check(mapped.size() == 2 and mapped[0].kind == "road" and mapped[1].kind == "building", "Roads and buildings are mapped for the minimap")
	_check(mapped[0].position == Vector3(0.0, 6371000.0, 0.0), "Prop positions are metres from the planet's centre")
	_check(absf(mapped[0].size.x - 2.5) < 0.01, "The road tile's footprint is scaled to metres")
	var test_url := OS.get_environment("ISHTARIA_ENVIRONMENT_TEST_URL")
	if not test_url.is_empty():
		await _test_http(surface, test_url)
	surface.clear_world()
	_check(surface.environment.is_empty() and surface.heightmap.is_empty() and surface.objects.get_child_count() == 0, "Disconnect clears the entire former world")
	world.queue_free()
	await process_frame
	print("Surface environment: %d checks, %d failures" % [_checks, _failures])
	quit(0 if _failures == 0 else 1)

func _test_http(surface: Node3D, url: String) -> void:
	var loader := HTTPRequest.new()
	loader.timeout = 8.0
	loader.max_redirects = 0
	loader.body_size_limit = 16 * 1024 * 1024
	root.add_child(loader)
	var responses := {}
	for endpoint in ["/world", "/world/heightmap", "/world/environment"]:
		_check(loader.request(url + endpoint) == OK, "Environment HTTP request starts")
		var result: Array = await loader.request_completed
		_check(result[0] == HTTPRequest.RESULT_SUCCESS and result[1] == 200, "Environment HTTP response succeeds: " + endpoint)
		if result[0] != HTTPRequest.RESULT_SUCCESS or result[1] != 200:
			loader.queue_free()
			return
		responses[endpoint] = result[3]
	loader.queue_free()
	var metadata: Dictionary = JSON.parse_string(responses["/world"].get_string_from_utf8())
	var data: Dictionary = JSON.parse_string(responses["/world/environment"].get_string_from_utf8())
	var metres: PackedFloat32Array = surface.parse_strip(responses["/world/heightmap"], metadata.face_size)
	_check(not metres.is_empty(), "HTTP terrain strip decodes")
	_check(metres.size() == metadata.face_size * metadata.face_size * 6, "HTTP terrain samples match identity")
	surface.clear_world()
	surface.heightmap = metres
	surface.heightmap_size = metadata.face_size
	_check(surface.apply_environment(data, metadata.sha256, metadata.seed), "Real persisted HTTP environment is accepted by the renderer")
	for biome in 8:
		_check(data.biomes.has(float(biome)), "Generated world contains " + surface.BIOMES[biome])
	var forest: int = data.biomes.find(5.0)
	if forest >= 0:
		surface.server_url = url
		surface.show_region(surface._cell_direction(forest))
		for frame in 240:
			if surface.objects_loaded:
				break
			await process_frame
		_check(not surface.placements.is_empty(), "HTTP-generated forest contains actual Kenney objects")
		var maximum_error := 0.0
		for placement in surface.placements:
			var point: Array = placement.coordinates
			var radius := sqrt(float(point[0]) * point[0] + float(point[1]) * point[1] + float(point[2]) * point[2])
			maximum_error = maxf(maximum_error, absf(radius - surface.RADIUS * 1000.0 - surface.elevation64(point) * 1000.0))
		_check(maximum_error < 0.001, "All live server object heights match client scalar terrain within one millimetre")
	_check(surface.get_node_or_null("Rivers") != null, "HTTP drainage generates a river mesh")

func _capture(world: Node3D, surface: Node3D, data: Dictionary) -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(35, 140, 0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 0.5
	world.add_child(sun)
	var sky := WorldEnvironment.new()
	sky.environment = Environment.new()
	sky.environment.background_mode = Environment.BG_COLOR
	sky.environment.background_color = Color(0.55, 0.72, 0.82)
	sky.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sky.environment.ambient_light_color = Color.WHITE
	sky.environment.ambient_light_energy = 0.65
	world.add_child(sky)
	var camera := Camera3D.new()
	camera.near = 0.001
	camera.far = 20.0
	world.add_child(camera)
	camera.make_current()
	for biome in [5, 7, 6, 1]:
		data.biomes.fill(biome)
		data.water_m.fill(2000 if biome == 1 else -8001)
		_check(surface.apply_environment(data, "fixture", "43"), "Visual fixture applies")
		surface.show_region(Vector3.FORWARD)
		_check(surface.apply_objects(_object_fixture(surface, biome)), "Visual fixture uses authoritative-format object descriptors")
		var height: float = 2.0 if biome == 1 else surface.elevation(Vector3.FORWARD)
		var anchor: Array = [0.0, 0.0, -(surface.RADIUS + height) * 1000.0]
		surface.set_render_origin(anchor)
		var center := Vector3.ZERO
		camera.position = center + Vector3(0.07, 0.0, -0.055)
		camera.look_at(center, Vector3.FORWARD)
		for dimensions in [Vector2i(1600, 900), Vector2i(640, 480), Vector2i(360, 640)]:
			root.get_window().size = dimensions
			await process_frame
			await process_frame
			await RenderingServer.frame_post_draw
			var screenshot := root.get_texture().get_image()
			screenshot.save_png("/tmp/ishtaria-environment-%s-%dx%d.png" % [surface.BIOMES[biome], dimensions.x, dimensions.y])
			var colors := {}
			for row in range(0, screenshot.get_height(), 8):
				for column in range(0, screenshot.get_width(), 8):
					colors[screenshot.get_pixel(column, row).to_html()] = true
			_check(colors.size() > 20, "Native %s renders nonblank assets/water at %s" % [surface.BIOMES[biome], dimensions])

## The 8-bit fixtures of this file as metres: the red channel 0..1 stood for 0..255 of -8000..+8000 m.
func metres_of(image: Image) -> PackedFloat32Array:
	var metres := PackedFloat32Array()
	for y in image.get_height():
		for x in image.get_width():
			metres.append(roundf(image.get_pixel(x, y).r * 255.0) * 16000.0 / 255.0 - 8000.0)
	return metres
