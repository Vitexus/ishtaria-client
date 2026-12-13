extends CanvasLayer
## Photo mode. The interface steps aside, the camera comes off the character's shoulder and flies on
## a short leash, and the sun can be carried for the shot.
##
## The sun is moved locally only (`planet_sky.gd` `preview_offset_seconds`). The world's solar clock
## belongs to the server and the Day and Night scrolls turn it for everybody at once; a photograph
## must not do that, so the offset is dropped when the mode closes.
##
## The leash is what keeps this a camera and not a spyglass: in a world where other people walk
## about, a view that could wander off would scout what the character cannot see.

const UiTheme := preload("res://scripts/ui/ui_theme.gd")

## How far the camera may drift from the character, in metres: far enough to step back and climb for
## a composition, not far enough to look over the next hill.
const LEASH_M := 50.0
## Kept above the ground so a shot from low down does not end up inside the planet.
const CLEARANCE_M := 0.4
const MOVE_M_S := 6.0
const FAST_M_S := 20.0
const LOOK_SPEED := 0.0028
const FOV_MIN := 20.0
const FOV_MAX := 110.0
## The sun can be carried half a day either way, which reaches every hour from here.
const TIME_RANGE_S := 43200.0
## Developer mode (`developer/dev_mode` of client.cfg, or `--dev` on the command line): a leash long
## enough to fly across the whole Uruk region and faster flight, for looking at the city from above
## and at any hour of the sun slider. It changes nothing on the server: only the camera flies, and
## the sun stays local to the shot.
const DEV_LEASH_M := 30000.0
const DEV_MOVE_M_S := 30.0
## The top of the spool: Run held in the developer mode winds the flight up to this, so a far place
## is reached in seconds instead of minutes.
const DEV_TOP_M_S := 2000.0
## The spool's time constant (s): holding Run for this long winds the flight from the walking pace
## to `DEV_TOP_M_S` (the speed rises geometrically), and letting it go winds back down three times
## as fast.
const DEV_SPOOL_S := 1.5
## Height kept below the reach: from kilometres up the surface is a thin band and every key press
## is lost against the distance, so the flight stays near the ground it is meant to inspect.
const DEV_CEILING_M := 2000.0
## The detail disk follows the camera once it has flown this far from the last streamed point (km), and
## the planet's radius for the compass (km, as main.gd has it).
const DEV_STREAM_KM := 0.1
const PLANET_RADIUS_KM := 6371.0
var dev_mode := false
## The separate developer mode (F3): the HUD (minimap and compass) stays, and the character is
## carried under the flying camera so a screenshot can be located. Photo mode (F2) hides the HUD and
## leaves the character standing.
var developer := false
var world: Node = null
var _map_coordinates := false
## The dev compass's waypoint (`developer/waypoint_name`, `waypoint_lat`, `waypoint_lon` of client.cfg).
var _waypoint_name := ""
var _waypoint_lat := 0.0
var _waypoint_lon := 0.0
var _waypoint_set := false
var _dev_label: Label

signal closed

var camera: Camera3D
var controls: Node
var environment: Node3D
var sky: Node

var active := false

var _offset := Vector3.ZERO
## How far the developer flight is spooled up, 0 at the walking pace and 1 at `DEV_TOP_M_S`.
var _spool := 0.0
var _yaw := 0.0
var _pitch := -0.15
## The character's place and authoritative target when the developer mode stopped carrying it.
var _carried_avatar := Vector3.ZERO
var _carried_target: Variant = null
var _fov_before := 75.0
var _hidden: Array[CanvasLayer] = []
var _bar: PanelContainer
var _time_slider: HSlider
var _fov_slider: HSlider
var _show_avatar: CheckBox
var _show_atmosphere: CheckBox
var _atmosphere_before := true
var _hint: Label
var _time_label: Label
var _notice_until_ms := 0
## The version of this build and the commit it came from, read once for the developer readout.
var _build_info := ""

func _ready() -> void:
	layer = 6
	var config := ConfigFile.new()
	if config.load("user://client.cfg") == OK:
		dev_mode = config.get_value("developer", "dev_mode", false) == true
		_waypoint_name = str(config.get_value("developer", "waypoint_name", ""))
		_waypoint_lat = float(config.get_value("developer", "waypoint_lat", 0.0))
		_waypoint_lon = float(config.get_value("developer", "waypoint_lon", 0.0))
		_waypoint_set = not _waypoint_name.is_empty() and absf(_waypoint_lat) <= 90.0 and absf(_waypoint_lon) <= 180.0
		_map_coordinates = config.get_value("display", "map_coordinates", false) == true
	dev_mode = dev_mode or OS.get_cmdline_args().has("--dev")
	_build()
	hide()
	set_process(false)
	set_process_input(false)

func _build() -> void:
	_bar = PanelContainer.new()
	_bar.name = "PhotoBar"
	_bar.theme_type_variation = &"FramePanel"
	add_child(_bar)
	get_viewport().size_changed.connect(_fit_bar)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	_bar.add_child(column)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 18)
	column.add_child(row)

	var time_box := VBoxContainer.new()
	row.add_child(time_box)
	_time_label = Label.new()
	_time_label.theme_type_variation = &"MutedLabel"
	_time_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	time_box.add_child(_time_label)
	_time_slider = HSlider.new()
	_time_slider.custom_minimum_size = Vector2(240, 0)
	_time_slider.min_value = -TIME_RANGE_S
	_time_slider.max_value = TIME_RANGE_S
	_time_slider.step = 60.0
	_time_slider.value_changed.connect(_on_time_changed)
	time_box.add_child(_time_slider)

	var fov_box := VBoxContainer.new()
	row.add_child(fov_box)
	var fov_label := Label.new()
	fov_label.theme_type_variation = &"MutedLabel"
	fov_label.text = tr("Field of view")
	fov_box.add_child(fov_label)
	_fov_slider = HSlider.new()
	_fov_slider.custom_minimum_size = Vector2(200, 0)
	_fov_slider.min_value = FOV_MIN
	_fov_slider.max_value = FOV_MAX
	_fov_slider.step = 1.0
	_fov_slider.value_changed.connect(func(value: float) -> void:
		if is_instance_valid(camera):
			camera.fov = value)
	fov_box.add_child(_fov_slider)

	_show_avatar = CheckBox.new()
	_show_avatar.text = tr("Show character")
	_show_avatar.button_pressed = true
	_show_avatar.toggled.connect(_on_avatar_toggled)
	row.add_child(_show_avatar)
	_show_atmosphere = CheckBox.new()
	_show_atmosphere.text = tr("Atmosphere")
	_show_atmosphere.button_pressed = true
	_show_atmosphere.toggled.connect(_on_atmosphere_toggled)
	row.add_child(_show_atmosphere)
	_dev_label = Label.new()
	_dev_label.theme_type_variation = &"MutedLabel"
	_dev_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_dev_label.visible = false
	row.add_child(_dev_label)

	_hint = Label.new()
	_hint.theme_type_variation = &"MutedLabel"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_hint)
	_refresh_hint()

## Anchors alone leave the panel at its default offsets, which puts it off the bottom of the
## screen; the offsets have to be set with them, and again whenever the window changes size.
func _fit_bar() -> void:
	if is_instance_valid(_bar):
		_bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 24)

func _refresh_hint() -> void:
	_hint.text = tr("Walking keys move the camera, the right mouse button looks around, jump and Control rise and sink, run flies faster. The screenshot key takes the picture, Escape leaves.")

## Opens the mode: the interface goes away and the camera takes up the character's own view, so the
## first frame of photo mode looks exactly like the last frame of the game.
func open(ui_root: Node, dev := false) -> void:
	if active or not is_instance_valid(camera) or controls == null:
		return
	active = true
	developer = dev
	if controls.has_method("set_photo_mode_stationary"):
		controls.set_photo_mode_stationary(not developer)
	world = ui_root
	if is_instance_valid(controls.avatar):
		_carried_avatar = controls.avatar.position
	_carried_target = controls.get("_position_target")
	_hidden.clear()
	if not developer:
		for child in ui_root.get_children():
			if child is CanvasLayer and child != self and (child as CanvasLayer).visible:
				_hidden.append(child)
				(child as CanvasLayer).visible = false
	elif world != null and world.get("_minimap") != null:
		# The map and its coordinates stay readable, so a screenshot can be placed exactly.
		world._minimap.set_show_coordinates(true)
	_spool = 0.0
	_atmosphere_before = bool(sky.get("atmosphere_enabled")) if sky != null else true
	_show_atmosphere.set_pressed_no_signal(_atmosphere_before)
	_on_atmosphere_toggled(_atmosphere_before)
	_take_over_view()
	_fov_before = camera.fov
	_fov_slider.set_value_no_signal(camera.fov)
	_time_slider.set_value_no_signal(0.0)
	_show_avatar.set_pressed_no_signal(true)
	_on_avatar_toggled(true)
	_on_time_changed(0.0)
	_refresh_hint()
	if is_instance_valid(_dev_label):
		_dev_label.visible = developer or dev_mode
	show()
	_fit_bar.call_deferred()
	set_process(true)
	set_process_input(true)
	# The cursor stays free, because the bar's sliders and the character switch have to be
	# reachable the whole time the mode is open; looking around is the right button held down.
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

## Leaves the mode and puts back everything it borrowed: the sun, the field of view, the character
## and every window that was open when it started.
func close() -> void:
	if not active:
		return
	active = false
	set_process(false)
	set_process_input(false)
	if controls != null and controls.has_method("set_photo_mode_stationary"):
		controls.set_photo_mode_stationary(false)
	hide()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if sky != null:
		sky.preview_offset_seconds = 0.0
		if sky.has_method("set_atmosphere_enabled"):
			sky.set_atmosphere_enabled(_atmosphere_before)
	if is_instance_valid(camera):
		camera.fov = _fov_before
	_on_avatar_toggled(true)
	for layer: CanvasLayer in _hidden:
		if is_instance_valid(layer):
			layer.visible = true
	_hidden.clear()
	if (developer or dev_mode) and environment != null and controls != null:
		environment.show_region(controls.direction)
	if developer and controls != null:
		# Give the character back exactly where it stood: the developer camera carried it along.
		if is_instance_valid(controls.avatar):
			controls.avatar.position = _carried_avatar
		if _carried_target is Vector3:
			controls.set("_position_target", _carried_target)
	_carried_target = null
	if is_instance_valid(_dev_label):
		_dev_label.visible = false
	if developer and world != null and world.get("_minimap") != null:
		world._minimap.set_show_coordinates(_map_coordinates)
	developer = false
	closed.emit()

func _on_time_changed(value: float) -> void:
	if sky != null:
		sky.preview_offset_seconds = value
	var shift := int(round(value / 60.0))
	var sign_text := "+" if shift >= 0 else "-"
	_time_label.text = "%s  %s%d:%02d" % [tr("Time of day"), sign_text, absi(shift) / 60, absi(shift) % 60]

func _on_avatar_toggled(shown: bool) -> void:
	if controls != null and is_instance_valid(controls.avatar):
		controls.avatar.visible = shown or not active

func _on_atmosphere_toggled(enabled: bool) -> void:
	if sky != null and sky.has_method("set_atmosphere_enabled"):
		sky.set_atmosphere_enabled(enabled)

## Mouse look and its button. Handled before the interface (`_input`), not in `_unhandled_input`:
## the developer mode keeps the HUD on screen, and a Control under the pointer (a datadisk cover,
## a panel) would otherwise swallow the right button and the camera would never take the mouse.
func _input(event: InputEvent) -> void:
	if not active:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if event.pressed else Input.MOUSE_MODE_VISIBLE
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_yaw += event.relative.x * LOOK_SPEED
		_pitch = clampf(_pitch - event.relative.y * LOOK_SPEED, -1.5, 1.5)
		get_viewport().set_input_as_handled()

func _process(delta: float) -> void:
	if not active or not is_instance_valid(camera) or controls == null:
		return
	_spool_flight(delta)
	var up := _player_up()
	var forward := _basis_forward(up)
	var right := forward.cross(up).normalized()
	# The same actions the character walks by, so a rebound key moves the camera too
	# (`character_controls.intent` reads them the same way). Up is the jump key; down is Control,
	# which is not a bindable action.
	var step := _speed_m_s() * delta / 1000.0
	var axes := Input.get_vector("walk_left", "walk_right", "walk_forward", "walk_backward")
	var wish := right * axes.x - forward * axes.y
	if Input.is_action_pressed("jump"):
		wish += up
	if Input.is_key_pressed(KEY_CTRL):
		wish -= up
	if wish.length_squared() > 0.0:
		_offset += wish.normalized() * step
	var leash := _leash_m() / 1000.0
	# The developer camera is carried over the ground, so its offset is mostly height. A spherical
	# leash would cancel every key once the height reached it; the reach and the height are bounded
	# separately instead, like a cylinder around the character.
	var flat := _offset - up * _offset.dot(up)
	if flat.length() > leash:
		_offset = flat.normalized() * leash + up * _offset.dot(up)
	var height := _offset.dot(up)
	var ceiling := DEV_CEILING_M / 1000.0 if (developer or dev_mode) else leash
	if absf(height) > ceiling:
		_offset += up * (clampf(height, -ceiling, ceiling) - height)
	_place(up, forward)
	_carry_character()
	_dev_stream()
	_dev_compass()

## In the developer mode the character is carried under the flying camera (standing on the ground
## below it), and the minimap is told where: a screenshot then shows the exact spot. The offset is
## reset so the camera itself does not jump. Photo mode leaves the character where it stands.
func _carry_character() -> void:
	var avatar: Node3D = controls.get("avatar") if controls != null else null
	if not developer or not is_instance_valid(avatar):
		return
	var absolute := _camera_absolute_metres()
	if absolute == Vector3.ZERO:
		return
	var direction := absolute.normalized()
	var local := _ground_scene_position(absolute)
	avatar.position = local
	# The acknowledged target goes with it, or `character_controls` pulls the character back every
	# frame and the camera jumps between two places. `close` gives the target back.
	if controls.get("_position_target") is Vector3:
		controls.set("_position_target", local)
	_offset = camera.position - local
	if world != null and world.get("_minimap") != null:
		world._minimap.set_player_position(_absolute_from_scene(local))
		world._minimap.set_player_orientation(direction, _view_heading(direction))

## The ground under a point of the planet, in the scene's coordinates: exactly where
## `character_controls._ground_avatar` puts the character. Any gap between the two would be added
## to the offset again on every frame and fly the camera up by itself.
func _ground_scene_position(absolute: Vector3) -> Vector3:
	var direction := absolute.normalized()
	if environment != null and environment.has_method("ground_position64"):
		return environment.ground_position64([absolute.x, absolute.y, absolute.z])
	# The ground is read in kilometres (`surface_environment.elevation64`).
	var ground_km := 0.0
	if environment != null and environment.has_method("elevation64"):
		ground_km = environment.elevation64([absolute.x, absolute.y, absolute.z])
	return _scene_from_absolute(direction * (PLANET_RADIUS_KM + ground_km) * 1000.0)

## The dev mode streams the detail disk and the objects around what the view lands on, not around
## the character (the game streams around the character): a city ahead is drawn while it is looked
## at, and only a view of the sky falls back to the ground below the camera.
func _dev_stream() -> void:
	if not (developer or dev_mode) or environment == null or camera == null:
		return
	var absolute := _camera_absolute_metres()
	if absolute == Vector3.ZERO:
		return
	var direction := _aim_direction(absolute)
	if environment.target.distance_to(direction) * PLANET_RADIUS_KM > DEV_STREAM_KM:
		environment.stream_terrain(direction)

## Where the centre of the view meets the surface, as a direction: the camera's forward ray against
## the planet, refined with the ground height at the hit (the surface is not the sea sphere). A view
## that misses the planet - the sky - gives the point straight below the camera.
func _aim_direction(origin: Vector3) -> Vector3:
	var forward := -camera.global_transform.basis.z
	if forward.length_squared() < 0.000001:
		return origin.normalized()
	forward = forward.normalized()
	var radius := PLANET_RADIUS_KM * 1000.0
	var hit: Variant = _ray_sphere(origin, forward, radius)
	if hit == null:
		return origin.normalized()
	var point: Vector3 = hit
	for _round in 2:
		var ground_m := 0.0
		if environment.has_method("elevation64"):
			ground_m = environment.elevation64([point.x, point.y, point.z]) * 1000.0
		var refined: Variant = _ray_sphere(origin, forward, radius + ground_m)
		if refined == null:
			break
		point = refined
	return point.normalized()

## The first point where a ray meets a sphere centred on the planet, or null when it misses.
static func _ray_sphere(origin: Vector3, direction: Vector3, radius: float) -> Variant:
	var b := origin.dot(direction)
	var c := origin.length_squared() - radius * radius
	var discriminant := b * b - c
	if discriminant < 0.0:
		return null
	var distance := -b - sqrt(discriminant)
	if distance < 0.0:
		return null
	return origin + direction * distance

## The developer readout in the photo bar: the version and last commit of the build, the coordinates
## under the camera, its height above the sea, the local solar time, and - when client.cfg sets a
## waypoint - where it lies from here.
func _dev_compass() -> void:
	if not (developer or dev_mode) or not is_instance_valid(_dev_label) or camera == null:
		return
	var absolute := _camera_absolute_metres()
	var up := absolute.normalized() if absolute != Vector3.ZERO else Vector3.UP
	var lat := asin(clampf(up.y, -1.0, 1.0))
	var lon := atan2(-up.z, up.x)
	var parts: Array[String] = [_build_label(), "%.3f %s  %.3f %s" % [absf(rad_to_deg(lat)), "N" if lat >= 0.0 else "S",
		absf(rad_to_deg(lon)), "E" if lon >= 0.0 else "W"]]
	parts.append("%d m" % int(round(absolute.length() - PLANET_RADIUS_KM * 1000.0)))
	var seconds := _solar_seconds(up)
	if seconds >= 0.0:
		parts.append("%02d:%02d" % [int(seconds / 3600.0), int(seconds / 60.0) % 60])
	if _waypoint_set:
		var lat0 := deg_to_rad(_waypoint_lat)
		var dlon := deg_to_rad(_waypoint_lon) - lon
		var bearing := fposmod(rad_to_deg(atan2(sin(dlon) * cos(lat0),
			cos(lat) * sin(lat0) - sin(lat) * cos(lat0) * cos(dlon))), 360.0)
		var distance_km := acos(clampf(sin(lat) * sin(lat0) + cos(lat) * cos(lat0) * cos(dlon), -1.0, 1.0)) * PLANET_RADIUS_KM
		var north := (Vector3.UP - up * Vector3.UP.dot(up)).normalized()
		var east := north.cross(up)
		var heading := _view_heading(up)
		var view := rad_to_deg(atan2(heading.dot(east), heading.dot(north)))
		var relative := fposmod(bearing - view + 180.0, 360.0) - 180.0
		var arrows := ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"]
		var arrow: String = arrows[int(round(fposmod(relative, 360.0) / 45.0)) % 8]
		parts.append("%s %.1f km %s" % [_waypoint_name, distance_km, arrow])
	_dev_label.text = "  ·  ".join(parts)

## The version of this build and the commit it came from, as the developer readout shows them:
## `0.6.3 (abc1234)`. Read once; an exported build has no git and keeps only the version.
func _build_label() -> String:
	if _build_info.is_empty():
		var version := str(ProjectSettings.get_setting("application/config/version", "0.0.0"))
		var commit := _git_commit()
		_build_info = version if commit.is_empty() else "%s (%s)" % [version, commit]
	return _build_info

## The short hash of the checkout's last commit, or empty when there is no git to ask (an exported
## build) or the platform cannot run a process (the web build).
func _git_commit() -> String:
	if OS.has_feature("web"):
		return ""
	var output: Array = []
	var code := OS.execute("git", ["-C", ProjectSettings.globalize_path("res://"), "rev-parse", "--short", "HEAD"], output, true)
	if code != 0 or output.is_empty():
		return ""
	return str(output[0]).strip_edges()

## The local solar time at the camera, including the time slider's offset; negative when unknown.
func _solar_seconds(up: Vector3) -> float:
	if sky == null or not sky.has_method("solar_seconds_at"):
		return -1.0
	return sky.solar_seconds_at(up)

## The direction the view looks in, tangent to the ground: the minimap's arrow of the dev camera.
func _view_heading(up: Vector3) -> Vector3:
	var forward := -camera.global_transform.basis.z
	forward -= up * forward.dot(up)
	if forward.length_squared() < 0.000001:
		return up.cross(Vector3.RIGHT).normalized()
	return forward.normalized()

## The run key winds the flight up while it is held and lets it back down when it is released: a
## short hop stays precise, and a long crossing gathers speed instead of crawling.
func _spool_flight(delta: float) -> void:
	if (developer or dev_mode) and Input.is_action_pressed("run"):
		_spool = minf(_spool + delta / DEV_SPOOL_S, 1.0)
	else:
		_spool = maxf(_spool - 3.0 * delta / DEV_SPOOL_S, 0.0)

## How fast the camera flies: the dev mode spools up with Run held, photo mode is simply faster.
func _speed_m_s() -> float:
	if developer or dev_mode:
		return DEV_MOVE_M_S * pow(DEV_TOP_M_S / DEV_MOVE_M_S, _spool)
	return FAST_M_S if Input.is_action_pressed("run") else MOVE_M_S

## How far the camera may drift from the character: the dev mode lets it cross the whole region.
func _leash_m() -> float:
	return DEV_LEASH_M if developer or dev_mode else LEASH_M

## Takes the game camera's place, so the first frame of photo mode is the last frame of the game.
## The character's own yaw and pitch cannot simply be copied: `character_controls` turns the camera
## around the character by a surface tangent, this flies it by a basis of its own, and the two do
## not agree. Reading the direction back out of the camera is what makes them agree.
func _take_over_view() -> void:
	_offset = Vector3.ZERO
	if not is_instance_valid(controls.avatar):
		return
	_offset = camera.position - controls.avatar.position
	var leash := _leash_m() / 1000.0
	if _offset.length() > leash:
		_offset = _offset.normalized() * leash
	var up := _player_up()
	var reference := up.cross(Vector3.RIGHT if absf(up.dot(Vector3.RIGHT)) < 0.9 else Vector3.UP).normalized()
	var north := up.cross(reference).normalized()
	var aim := -camera.basis.z
	_pitch = clampf(asin(clampf(aim.dot(up), -1.0, 1.0)), -1.5, 1.5)
	var flat := (aim - up * aim.dot(up))
	if flat.length_squared() > 0.0:
		flat = flat.normalized()
		_yaw = atan2(flat.dot(reference), flat.dot(north))

## The character's own up, so flying stays sensible on a sphere.
func _player_up() -> Vector3:
	if is_instance_valid(controls.avatar) and controls.direction != Vector3.ZERO:
		return controls.direction.normalized()
	return Vector3.UP

func _basis_forward(up: Vector3) -> Vector3:
	var reference := up.cross(Vector3.RIGHT if absf(up.dot(Vector3.RIGHT)) < 0.9 else Vector3.UP).normalized()
	var north := up.cross(reference).normalized()
	var flat := (north * cos(_yaw) + reference * sin(_yaw)).normalized()
	return (flat * cos(_pitch) + up * sin(_pitch)).normalized()

func _place(up: Vector3, forward: Vector3) -> void:
	if not is_instance_valid(controls.avatar):
		return
	camera.position = controls.avatar.position + _offset
	_lift_above_ground(up)
	camera.look_at(camera.position + forward, up)
	_fit_clip_planes()

## The walking camera keeps a 5 km far plane (`character_controls.update_camera`). The developer
## mode flies far beyond it, and while photo mode is open those planes are not refreshed: the surface
## is clipped away and only space remains. Widened with the altitude, they are the game's near the ground.
func _fit_clip_planes() -> void:
	if camera == null:
		return
	var altitude_km := maxf(_camera_absolute_metres().length() / 1000.0 - PLANET_RADIUS_KM, 0.0)
	camera.near = maxf(0.0002, altitude_km * 0.001)
	camera.far = maxf(5.0, altitude_km * 30.0)

## The same clearance `character_controls.update_camera` keeps: the scene is in kilometres and the
## ground is read in metres from the planet's centre.
func _lift_above_ground(up: Vector3) -> void:
	if environment == null or not environment.has_method("elevation64"):
		return
	var absolute := _camera_absolute_metres()
	var radius := absolute.length() / 1000.0
	var point := absolute.normalized() if absolute != Vector3.ZERO else up
	var ground: float = maxf(0.0, environment.elevation64([absolute.x, absolute.y, absolute.z]))
	var floor_km: float = controls.RADIUS + ground + CLEARANCE_M / 1000.0
	if radius < floor_km:
		camera.position += point * (floor_km - radius)

## The absolute metres of the render origin's anchor, or an empty array when the scene is not drawn
## around one (a stub in tests, or the orbital view before landing).
func _anchor_metres() -> Array:
	if controls == null:
		return []
	var anchor: Variant = controls.get("_anchor_metres")
	var origin: Variant = controls.get("origin")
	if origin is Vector3 and origin != Vector3.ZERO and anchor is Array and anchor.size() == 3:
		return anchor
	return []

## The camera in absolute planet metres. While the scene is drawn around a render origin near the
## character, `camera.position` is only an offset from it; the planet direction is read from the sum.
func _camera_absolute_metres() -> Vector3:
	var anchor := _anchor_metres()
	if anchor.is_empty():
		return camera.position * 1000.0
	return Vector3(float(anchor[0]), float(anchor[1]), float(anchor[2])) + camera.position * 1000.0

## The inverse: a point of the planet as the scene draws it around the render origin.
func _scene_from_absolute(metres: Vector3) -> Vector3:
	var anchor := _anchor_metres()
	if anchor.is_empty():
		return metres / 1000.0
	return Vector3((metres.x - float(anchor[0])) / 1000.0, (metres.y - float(anchor[1])) / 1000.0, (metres.z - float(anchor[2])) / 1000.0)

## And back: a scene point in absolute metres from the planet's centre.
func _absolute_from_scene(position: Vector3) -> Vector3:
	var anchor := _anchor_metres()
	if anchor.is_empty():
		return position * 1000.0
	return Vector3(float(anchor[0]) + position.x * 1000.0, float(anchor[1]) + position.y * 1000.0, float(anchor[2]) + position.z * 1000.0)

## Saves what the camera sees, without the bar. Returns the path, or an empty string.
func shoot() -> String:
	var was := _bar.visible
	_bar.visible = false
	var path := await _capture()
	_bar.visible = was
	return path

## Says something on the hint line for a moment: where the picture went, or that it could not be
## saved. The game's own messages share a layer with the interaction prompt, which has no place in
## a photograph, so that whole layer stays hidden and the bar carries the word instead.
func notice(text: String, seconds := 4.0) -> void:
	if not active:
		return
	_hint.text = text
	# No `await` here: the caller does not await this, and Godot refuses to start a coroutine that
	# nobody awaits. A later notice pushes the deadline out, so only the last one puts the hint back.
	_notice_until_ms = Time.get_ticks_msec() + int(seconds * 1000.0)
	get_tree().create_timer(seconds).timeout.connect(_clear_notice)

func _clear_notice() -> void:
	if active and Time.get_ticks_msec() >= _notice_until_ms:
		_refresh_hint()

## A picture with no interface and no mode: everything is hidden for the one frame it takes.
func shoot_plain(ui_root: Node) -> String:
	var hidden: Array[CanvasLayer] = []
	for child in ui_root.get_children():
		if child is CanvasLayer and (child as CanvasLayer).visible:
			hidden.append(child)
			(child as CanvasLayer).visible = false
	var path := await _capture()
	for layer: CanvasLayer in hidden:
		if is_instance_valid(layer):
			layer.visible = true
	return path

func _capture() -> String:
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	if image == null:
		return ""
	var folder := _folder()
	if DirAccess.make_dir_recursive_absolute(folder) != OK and not DirAccess.dir_exists_absolute(folder):
		return ""
	var path := folder.path_join("ishtaria-%s.png" % Time.get_datetime_string_from_system(false, false).replace(":", "").replace("-", "").replace("T", "-"))
	return path if image.save_png(path) == OK else ""

## The system pictures folder, so a photograph can be found again. Godot's `user://` is where
## nobody looks.
func _folder() -> String:
	var pictures := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	if pictures.is_empty():
		pictures = OS.get_user_data_dir()
	return pictures.path_join("Ishtaria")
