extends SceneTree
## Photo mode: the camera takes over the game's own view, the bar stays usable, the sun is moved
## for the picture only, and everything borrowed is given back on the way out.
##
## A native run (`godot4 --path . --script res://tests/photo_mode.gd`) also checks that the mode
## leaves the cursor free; headless has no pointer to capture, so that one check is skipped there.

class StubControls extends Node:
	const RADIUS := 6371.0
	var avatar: Node3D
	var direction := Vector3.UP
	var yaw := 0.0
	var pitch := 0.0
	var origin := Vector3.ZERO
	var ground_surface: Node = null
	var _anchor_metres: Array = [0.0, 0.0, 0.0]
	var _position_target := Vector3.ZERO
	var photo_mode_stationary := false

	func set_photo_mode_stationary(enabled: bool) -> void:
		photo_mode_stationary = enabled

	## The real controls pull the avatar to the acknowledged position and ground it every frame.
	func _process(_delta: float) -> void:
		if avatar == null:
			return
		if (_position_target - avatar.position).length() > 0.004:
			avatar.position = _position_target
		if ground_surface != null and ground_surface.has_method("ground_position64"):
			var absolute: Array = []
			for axis in 3:
				absolute.append(float(_anchor_metres[axis]) + float(avatar.position[axis]) * 1000.0)
			avatar.position = ground_surface.ground_position64(absolute)

class StubEnvironment extends Node3D:
	const RADIUS_KM := 6371.0
	const ELEVATION_KM := 0.017
	var target := Vector3.UP
	var streams := 0

	func elevation64(_absolute: Array) -> float:
		return ELEVATION_KM

	func ground_position64(coordinates_metres: Array) -> Vector3:
		var point := Vector3(coordinates_metres[0], coordinates_metres[1], coordinates_metres[2])
		return (point.normalized() * (RADIUS_KM + ELEVATION_KM) * 1000.0 - Vector3(6371010.0, 0.0, 0.0)) / 1000.0

	func stream_terrain(_direction: Vector3) -> void:
		streams += 1

	func show_region(_direction: Vector3) -> void:
		pass

class StubSky extends Node:
	var preview_offset_seconds := 0.0
	var atmosphere_enabled := true

	func set_atmosphere_enabled(enabled: bool) -> void:
		atmosphere_enabled = enabled

	func solar_seconds_at(_direction: Vector3) -> float:
		return 3600.0

var _failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(condition: bool, description: String) -> void:
	if not condition:
		_failures += 1
		push_error(description)

## The walking actions the camera flies by; the real ones are put in the map by `character_controls`.
func _register_actions() -> void:
	for action in ["walk_forward", "walk_backward", "walk_left", "walk_right", "run", "jump"]:
		if not InputMap.has_action(action):
			InputMap.add_action(action)

func _run() -> void:
	_register_actions()
	var ui_root := Node.new()
	root.add_child(ui_root)
	var other := CanvasLayer.new()
	ui_root.add_child(other)

	var avatar := Node3D.new()
	root.add_child(avatar)
	var camera := Camera3D.new()
	root.add_child(camera)
	# The scene is in kilometres: the game camera stands two metres up and five metres behind.
	camera.position = Vector3(0.0, 0.002, 0.005)
	camera.look_at(avatar.position, Vector3.UP)
	camera.fov = 75.0
	var placed := camera.position
	var aimed := -camera.basis.z

	var controls := StubControls.new()
	controls.avatar = avatar
	var sky := StubSky.new()
	root.add_child(controls)
	root.add_child(sky)

	var photo := preload("res://scripts/photo_mode.gd").new()
	photo.camera = camera
	photo.controls = controls
	photo.sky = sky
	photo.dev_mode = false
	ui_root.add_child(photo)

	photo.open(ui_root)
	await process_frame
	await process_frame
	_check(photo.active, "the mode opens")
	_check(controls.photo_mode_stationary, "photo mode keeps the player at the current position")
	_check(not other.visible, "the rest of the interface steps aside")
	# The bar carries sliders and a switch, so the pointer has to stay the player's. Headless has no
	# pointer to capture and always reads back VISIBLE, so only a native run can tell.
	if DisplayServer.get_name() != "headless":
		_check(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "the cursor stays free for the bar")
	_check(camera.position.distance_to(placed) < 0.000001, "the camera keeps the game's place: %s against %s" % [camera.position, placed])
	_check((-camera.basis.z).dot(aimed) > 0.9999, "the camera keeps the game's direction: %s against %s" % [-camera.basis.z, aimed])

	photo._time_slider.value = 3600.0
	_check(sky.preview_offset_seconds == 3600.0, "the time slider carries the sun for the picture: %f" % sky.preview_offset_seconds)
	photo._fov_slider.value = 30.0
	_check(camera.fov == 30.0, "the field of view follows its slider: %f" % camera.fov)
	photo._show_atmosphere.button_pressed = false
	_check(not sky.atmosphere_enabled, "the atmosphere can be hidden for a clear aerial view")

	photo._show_avatar.button_pressed = false
	_check(not avatar.visible, "the character can be left out of the picture")

	# `notice` is called without `await`, so it must not be a coroutine: a coroutine is refused and
	# the player is never told where the picture went.
	var hint: String = photo._hint.text
	photo.notice("Picture saved to /tmp/x.png")
	_check(photo._hint.text == "Picture saved to /tmp/x.png", "the bar says where the picture went: %s" % photo._hint.text)

	photo.close()
	await process_frame
	_check(not photo.active, "the mode closes")
	_check(not controls.photo_mode_stationary, "closing photo mode restores player movement")
	_check(other.visible, "the interface comes back")
	_check(avatar.visible, "the character comes back")
	_check(sky.preview_offset_seconds == 0.0, "the world's own sun is put back: %f" % sky.preview_offset_seconds)
	_check(sky.atmosphere_enabled, "the atmosphere is restored when photo mode closes")
	_check(camera.fov == 75.0, "the field of view is put back: %f" % camera.fov)
	photo.open(ui_root)
	await process_frame
	_check(photo._hint.text == hint, "a reopened bar shows the hint again, not the last message")
	photo.close()

	# The developer mode (F3): the HUD stays, the character is carried under the flying camera and
	# the bar reads coordinates, height and time. The character's own controls must not pull it
	# back, or the camera jumps between two places every frame.
	controls.origin = Vector3(6371.01, 0.0, 0.0)
	controls._anchor_metres = [6371010.0, 0.0, 0.0]
	controls.avatar.position = Vector3.ZERO
	controls._position_target = Vector3.ZERO
	controls.direction = Vector3.RIGHT
	camera.position = Vector3(0.002, 0.0, 0.0)
	photo.open(ui_root, true)
	await process_frame
	await process_frame
	_check(not controls.photo_mode_stationary, "developer mode keeps carrying the player with the camera")
	_check(photo._dev_label.visible, "the developer readout is shown")
	var camera_track: Array[Vector3] = []
	for frame in 5:
		await process_frame
		camera_track.append(camera.position)
	var jumped := 0.0
	for frame in range(1, camera_track.size()):
		jumped = maxf(jumped, camera_track[frame].distance_to(camera_track[frame - 1]))
	_check(jumped < 0.000001, "the developer camera holds its place instead of jumping (%.6f km)" % jumped)
	_check(camera.position.distance_to(Vector3(0.002, 0.0, 0.0)) < 0.05, "the developer camera stays over the carried character (%s)" % camera.position)
	_check(controls.avatar.position.is_equal_approx(controls._position_target), "the carried character stays on its target")
	var readout: String = photo._dev_label.text
	_check(readout.contains("N") and readout.contains("E"), "the developer readout shows coordinates: " + readout)
	_check(readout.contains(" m"), "the developer readout shows the height: " + readout)
	_check(readout.contains("01:00"), "the developer readout shows the solar time: " + readout)
	# The version of the build, and the commit it came from when the checkout has git.
	var version := str(ProjectSettings.get_setting("application/config/version", "0.0.0"))
	var build: String = photo._build_label()
	_check(build.begins_with(version), "the build label starts with the version: " + build)
	_check(readout.contains(build), "the developer readout shows the build: " + readout)
	var commit: String = photo._git_commit()
	if not commit.is_empty():
		_check(build.contains(commit), "the build label carries the last commit: " + build)
	# Far above the ground the walking camera's 5 km far plane would clip the whole surface away;
	# the flight is also kept below its ceiling so the ground stays in reach.
	camera.near = 0.0002
	camera.far = 5.0
	photo._offset = controls.direction * 10.0
	await process_frame
	await process_frame
	_check(camera.far > 55.0, "high flight widens the far plane: %f" % camera.far)
	_check(camera.near > 0.001, "high flight pushes the near plane out: %f" % camera.near)
	_check(photo._offset.length() <= 2.01, "the flight stays under its ceiling: %f" % photo._offset.length())
	photo.close()
	_check(controls.avatar.position == Vector3.ZERO and controls._position_target == Vector3.ZERO, "closing gives the character back where it stood")

	# The carried character must stand exactly where the controls ground it, also on raised
	# terrain: a gap between the two was added to the offset on every frame, so the camera flew up
	# by itself until the ceiling, where the descending keys could no longer reach it.
	var environment := StubEnvironment.new()
	root.add_child(environment)
	controls.ground_surface = environment
	photo.environment = environment
	controls.avatar.position = Vector3.ZERO
	controls._position_target = Vector3.ZERO
	camera.position = Vector3(0.002, 0.0, 0.0)
	photo.open(ui_root, true)
	await process_frame
	await process_frame
	var opened_height: float = photo._offset.dot(controls.direction)
	for frame in 10:
		await process_frame
	var held_height: float = photo._offset.dot(controls.direction)
	_check(absf(held_height - opened_height) < 0.0001, "the developer camera does not climb by itself (%f -> %f)" % [opened_height, held_height])
	_check(environment.streams > 0, "the developer flight streams the region around the camera")

	# What is streamed follows the view: the aim ray against the planet, refined with the ground
	# height, and the ground below only when the view misses it (the sky).
	var high := Vector3(6371710.0, 0.0, 0.0)
	camera.basis = Basis.looking_at(Vector3.DOWN, Vector3.RIGHT)
	var straight_down: Vector3 = photo._aim_direction(high)
	_check(straight_down.distance_to(high.normalized()) < 0.000001, "a view straight down aims below: %s" % straight_down)
	camera.basis = Basis.looking_at(Vector3(-100.0, 1000.0, 0.0), Vector3.BACK)
	var shallow: Vector3 = photo._aim_direction(high)
	_check(shallow.distance_to(high.normalized()) * photo.PLANET_RADIUS_KM > 1.0, "a shallow view aims far ahead: %.3f km" % (shallow.distance_to(high.normalized()) * photo.PLANET_RADIUS_KM))
	camera.basis = Basis.looking_at(Vector3.UP, Vector3.RIGHT)
	var sky_aim: Vector3 = photo._aim_direction(high)
	_check(sky_aim.distance_to(high.normalized()) < 0.000001, "a view of the sky falls back to the ground below: %s" % sky_aim)

	# It rises with the jump key and comes back down with Control.
	Input.action_press("jump")
	for frame in 60:
		await process_frame
	Input.action_release("jump")
	var risen: float = photo._offset.dot(controls.direction)
	var ctrl := InputEventKey.new()
	ctrl.keycode = KEY_CTRL
	ctrl.physical_keycode = KEY_CTRL
	ctrl.pressed = true
	Input.parse_input_event(ctrl)
	for frame in 120:
		await process_frame
	ctrl.pressed = false
	Input.parse_input_event(ctrl)
	var descended: float = photo._offset.dot(controls.direction)
	_check(risen > opened_height + 0.001, "the jump key flies the developer camera up (%f -> %f)" % [opened_height, risen])
	_check(descended < risen - 0.001, "Control brings the developer camera back down (%f -> %f)" % [risen, descended])

	# Run spools the flight up while it is held, and lets it down when it is released.
	Input.action_press("run")
	var base_speed: float = photo._speed_m_s()
	for frame in 30:
		await process_frame
	var fast_speed: float = photo._speed_m_s()
	for frame in 60:
		await process_frame
	var fastest_speed: float = photo._speed_m_s()
	Input.action_release("run")
	for frame in 60:
		await process_frame
	var slowed_speed: float = photo._speed_m_s()
	_check(base_speed < fast_speed and fast_speed < fastest_speed, "holding run spools the developer flight up (%f -> %f -> %f)" % [base_speed, fast_speed, fastest_speed])
	_check(fastest_speed > photo.DEV_MOVE_M_S * 8.0, "the spool reaches a long-crossing speed (%f m/s)" % fastest_speed)
	_check(slowed_speed < fastest_speed, "letting run go winds the flight back down (%f -> %f)" % [fastest_speed, slowed_speed])
	photo.close()
	controls.ground_surface = null

	if _failures > 0:
		push_error("%d photo mode checks failed" % _failures)
	else:
		print("Photo mode checks passed")
	quit(1 if _failures > 0 else 0)
