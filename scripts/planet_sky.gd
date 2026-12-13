extends Node

const SURFACE_SKIES := ["day", "morning", "night", "alien", "space"]
const SPACE_SKIES := ["band", "dark", "day", "galaxy", "nebula"]
## Share of the daytime ambient light left at night from starlight alone, tinted blue.
## Moonlight above the horizon adds on top through `moon` and this floor.
const NIGHT_AMBIENT := 0.08
const NIGHT_AMBIENT_COLOR := Color(0.42, 0.52, 0.86)
const MOON_AMBIENT := 0.10
const MOON_LIGHT_COLOR := Color(0.72, 0.78, 0.92)
const MOON_LIGHT_ENERGY := 0.22
## Depth fog of the local view in kilometres: clear within the walking area, fully hazy at the detail rim.
const AERIAL_BEGIN_KM := 0.25
const AERIAL_END_KM := 2.4
const AERIAL_DENSITY := 0.55
const DEFAULTS := {
	"skybox": "day", "space_skybox": "galaxy",
	"sun_color": [1.0, 0.95, 0.85], "sun_energy": 1.2,
	"ambient_color": [0.7, 0.78, 0.84], "ambient_energy": 0.45,
	"fog_color": [0.72, 0.84, 0.85], "fog_density": 0.000025,
	"sky_energy": 1.0,
}

var sun: DirectionalLight3D
var moon: DirectionalLight3D
var environment: Environment
var material: ShaderMaterial
var surface_blend := 0.0
var _settings: Dictionary = {}
## Volumetric light shafts (client preference, costs frame time); only in the local surface view.
var light_shafts := false
## Photo and developer modes can temporarily clear atmospheric perspective for aerial views.
var atmosphere_enabled := true
var _local_view := false
var sun_direction := Vector3.RIGHT
var moon_direction := Vector3.LEFT
var sun_elevation_degrees := 90.0
var moon_elevation_degrees := -90.0
var moon_illumination := 0.0
var daylight := 1.0
var _solar: Dictionary = {}
## The sky of the world (`solar` of GET /world): the tilt of the axis in degrees (NAN: today's slowly changing one), the turn of the
## planet against the stars in seconds and the precession of the star field in degrees. Today's Earth until the server says otherwise.
const EARTH_SIDEREAL_DAY := 86164.0905
const J2000_OBLIQUITY := 23.4393
var _tilt := NAN
var _sidereal_day := EARTH_SIDEREAL_DAY
var _precession := 0.0
var _sync_ticks := 0
var _observer := Vector3.UP
var _altitude_m := 0.0
var _clock_checked := -INF
var _clock_observer := Vector3.ZERO
var _clock_day := false
var _clock_transition := -1.0

func _ready() -> void:
	environment = load("res://assets/kenney/basic-scene/scenes/main-environment.tres").duplicate(true)
	environment.background_mode = Environment.BG_SKY
	environment.sky = Sky.new()
	environment.sky.process_mode = Sky.PROCESS_MODE_REALTIME
	material = ShaderMaterial.new()
	material.shader = preload("res://scripts/planet_sky.gdshader")
	environment.sky.sky_material = material
	var world_environment := WorldEnvironment.new()
	world_environment.environment = environment
	add_child(world_environment)
	apply_atmosphere({})

func apply_atmosphere(data: Variant) -> bool:
	if not data is Dictionary:
		return false
	var settings := DEFAULTS.duplicate(true)
	settings.merge(data, true)
	if not settings.skybox in SURFACE_SKIES or not settings.space_skybox in SPACE_SKIES:
		return false
	for key in ["sun_color", "ambient_color", "fog_color"]:
		var values: Variant = settings[key]
		if not values is Array or values.size() != 3:
			return false
		for value in values:
			if not (value is float or value is int) or not is_finite(float(value)) or value < 0.0 or value > 1.0:
				return false
	for key in ["sun_energy", "ambient_energy", "sky_energy", "fog_density"]:
		var value: Variant = settings[key]
		var maximum := 0.02 if key == "fog_density" else (16.0 if key == "sun_energy" else 8.0)
		if not (value is float or value is int) or not is_finite(float(value)) or value < 0.0 or value > maximum:
			return false
	if settings == _settings:
		return true
	_settings = settings
	material.set_shader_parameter("orbit_panorama", load("res://assets/kenney/skyboxes-space/Skyboxes/skybox-space-%s.png" % settings.space_skybox))
	material.set_shader_parameter("surface_panorama", load("res://assets/kenney/skyboxes/Skyboxes/skybox-%s.png" % settings.skybox))
	material.set_shader_parameter("surface_energy", settings.sky_energy)
	material.set_shader_parameter("night_panorama", load("res://assets/kenney/skyboxes/Skyboxes/skybox-night.png"))
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = _color(settings.ambient_color)
	environment.ambient_light_energy = settings.ambient_energy
	environment.fog_light_color = _color(settings.fog_color)
	environment.fog_density = settings.fog_density
	if is_instance_valid(sun):
		sun.light_color = _color(settings.sun_color)
		sun.light_energy = settings.sun_energy
	if not _solar.is_empty():
		_update_solar(_solar_now())
	return true

func apply_solar(data: Variant) -> bool:
	if not data is Dictionary or data.get("version") != 1:
		return false
	for key in ["unix_seconds", "sidereal_day_seconds", "angular_radius_degrees", "moon_angular_radius_degrees", "moon_illumination"]:
		var value: Variant = data.get(key)
		if not (value is float or value is int) or not is_finite(float(value)):
			return false
	if data.unix_seconds < 0 or data.unix_seconds > 7258118400 or data.sidereal_day_seconds < 3600.0 or data.sidereal_day_seconds > 400000.0 or data.angular_radius_degrees < 0.26 or data.angular_radius_degrees > 0.28:
		return false
	for key in ["obliquity_degrees", "precession_degrees"]:
		var sky_value: Variant = data.get(key)
		if sky_value != null and (not (sky_value is float or sky_value is int) or not is_finite(float(sky_value))):
			return false
	var tilt: Variant = data.get("obliquity_degrees")
	if tilt != null and (tilt < 0.0 or tilt > 60.0):
		return false
	var before := [_tilt, _sidereal_day, _precession]
	_tilt = float(tilt) if tilt != null else NAN
	_sidereal_day = float(data.sidereal_day_seconds)
	_precession = float(data.get("precession_degrees", 0.0))
	if not _solar_consistent(data):
		_tilt = before[0]
		_sidereal_day = before[1]
		_precession = before[2]
		return false
	return _accept_solar(data)

func _solar_consistent(data: Dictionary) -> bool:
	if data.moon_angular_radius_degrees < 0.24 or data.moon_angular_radius_degrees > 0.30 or data.moon_illumination < 0.0 or data.moon_illumination > 1.0:
		return false
	var values: Variant = data.get("direction")
	if not values is Array or values.size() != 3:
		return false
	for value: Variant in values:
		if not (value is float or value is int) or not is_finite(float(value)):
			return false
	var direction := Vector3(values[0], values[1], values[2])
	if absf(direction.length() - 1.0) > 0.0001 or direction.distance_to(solar_direction(data.unix_seconds)) > 0.0001:
		return false
	var moon_values: Variant = data.get("moon_direction")
	if not moon_values is Array or moon_values.size() != 3:
		return false
	for value: Variant in moon_values:
		if not (value is float or value is int) or not is_finite(float(value)):
			return false
	var moon_dir := Vector3(moon_values[0], moon_values[1], moon_values[2])
	var expected_moon: Dictionary = lunar_state(data.unix_seconds)
	if absf(moon_dir.length() - 1.0) > 0.0001 or moon_dir.distance_to(expected_moon.direction) > 0.0001:
		return false
	if absf(data.moon_angular_radius_degrees - expected_moon.angular_radius_degrees) > 0.0001:
		return false
	if absf(data.moon_illumination - expected_moon.illumination) > 0.0001:
		return false
	return true

func _accept_solar(data: Dictionary) -> bool:
	_solar = data.duplicate(true)
	_sync_ticks = Time.get_ticks_msec()
	material.set_shader_parameter("solar_enabled", true)
	material.set_shader_parameter("sun_radius", deg_to_rad(data.angular_radius_degrees))
	material.set_shader_parameter("moon_radius", deg_to_rad(data.moon_angular_radius_degrees))
	_update_solar(data.unix_seconds)
	return true

func clear_solar() -> void:
	_solar.clear()
	_clock_checked = -INF
	material.set_shader_parameter("solar_enabled", false)
	var settings := _settings.duplicate(true)
	_settings.clear()
	apply_atmosphere(settings)
	if is_instance_valid(sun):
		sun.light_color = _color(_settings.sun_color)
		sun.light_energy = _settings.sun_energy
		sun.rotation_degrees = Vector3(-35, 40, 0)
	if is_instance_valid(moon):
		moon.light_energy = 0.0
		moon.visible = false
	environment.ambient_light_energy = _settings.ambient_energy

## The tilt of the axis in radians the world has at `days` from J2000.
func _obliquity(days: float) -> float:
	return deg_to_rad(_tilt if is_finite(_tilt) else 23.439 - 0.0000004 * days)

## The turn of the planet against the stars at `days` from J2000, in radians.
func _sidereal(days: float) -> float:
	return deg_to_rad(fposmod(280.46061837 + 360.98564736629 * days * EARTH_SIDEREAL_DAY / _sidereal_day, 360.0))

## Takes a direction of the equator and equinox of the date to the star map (the equator and equinox of J2000), as the star field
## has turned about the pole of the ecliptic by `precession_deg` and the equator has tipped from `obliquity_deg` to J2000's. The sky's
## own coordinates are y at the pole, x at the equinox and -z towards the east, so the equatorial frame is (x, -z, y).
static func precession_basis(obliquity_deg: float, precession_deg: float) -> Basis:
	var to_equatorial := Basis(Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, -1, 0))
	var ecliptic := Basis(Vector3.RIGHT, -deg_to_rad(obliquity_deg))
	var shift := Basis(Vector3.BACK, deg_to_rad(precession_deg))
	var back := Basis(Vector3.RIGHT, deg_to_rad(J2000_OBLIQUITY))
	return to_equatorial.inverse() * (back * shift * ecliptic) * to_equatorial

func solar_direction(seconds: float) -> Vector3:
	var days := seconds / 86400.0 + 2440587.5 - 2451545.0
	var anomaly := deg_to_rad(fposmod(357.528 + 0.9856003 * days, 360.0))
	var longitude := deg_to_rad(fposmod(280.460 + 0.9856474 * days + 1.915 * sin(anomaly) + 0.020 * sin(2.0 * anomaly), 360.0))
	var obliquity := _obliquity(days)
	var ascension := atan2(cos(obliquity) * sin(longitude), cos(longitude))
	var declination := asin(sin(obliquity) * sin(longitude))
	var sidereal := _sidereal(days)
	return Vector3(cos(declination) * cos(ascension - sidereal), sin(declination), -cos(declination) * sin(ascension - sidereal))

## Moon centre direction, angular radius in degrees and lit fraction (0 = new, 1 = full).
func lunar_state(seconds: float) -> Dictionary:
	var days := seconds / 86400.0 + 2440587.5 - 2451545.0
	var obliquity := _obliquity(days)
	var sidereal := _sidereal(days)
	var mean_longitude := deg_to_rad(fposmod(218.316 + 13.176396 * days, 360.0))
	var mean_anomaly := deg_to_rad(fposmod(134.963 + 13.064993 * days, 360.0))
	var argument := deg_to_rad(fposmod(93.272 + 13.229350 * days, 360.0))
	var lambda := mean_longitude + deg_to_rad(6.289) * sin(mean_anomaly)
	var beta := deg_to_rad(5.128) * sin(argument)
	var distance_km := 385001.0 - 20905.0 * cos(mean_anomaly)
	var cos_beta := cos(beta)
	var sin_beta := sin(beta)
	var x := cos_beta * cos(lambda)
	var y := cos_beta * sin(lambda) * cos(obliquity) - sin_beta * sin(obliquity)
	var z := cos_beta * sin(lambda) * sin(obliquity) + sin_beta * cos(obliquity)
	var ascension := atan2(y, x)
	var declination := atan2(z, sqrt(x * x + y * y))
	var local := ascension - sidereal
	var direction := Vector3(cos(declination) * cos(local), sin(declination), -cos(declination) * sin(local))
	var sun_dir := solar_direction(seconds)
	var elongation := acos(clampf(sun_dir.dot(direction), -1.0, 1.0))
	return {
		"direction": direction,
		"angular_radius_degrees": rad_to_deg(asin(1737.4 / distance_km)),
		"illumination": (1.0 - cos(elongation)) * 0.5,
	}

func clock_state() -> Dictionary:
	if _solar.is_empty():
		return {}
	return _clock_at(_solar.unix_seconds + (Time.get_ticks_msec() - _sync_ticks) / 1000.0)

## The local solar time at any place, as `clock_state` gives it at the observer: the developer
## camera flies away from where the character's clock stands. Includes photo mode's preview
## offset; negative when the sun is not known yet.
func solar_seconds_at(direction: Vector3) -> float:
	if _solar.is_empty() or direction == Vector3.ZERO:
		return -1.0
	var sun := solar_direction(_solar_now())
	var hour_angle := atan2(direction.z, direction.x) - atan2(sun.z, sun.x)
	return fposmod(43200.0 + hour_angle * 86400.0 / TAU, 86400.0)

func _clock_at(seconds: float) -> Dictionary:
	var direction := solar_direction(seconds)
	var hour_angle := atan2(_observer.z, _observer.x) - atan2(direction.z, direction.x)
	var local_seconds := fposmod(43200.0 + hour_angle * 86400.0 / TAU, 86400.0)
	var threshold := sin(deg_to_rad(-0.833))
	var is_day := _observer.dot(direction) >= threshold
	if seconds < _clock_checked or seconds - _clock_checked >= 60.0 or _observer.distance_to(_clock_observer) > 0.0001 or is_day != _clock_day:
		_clock_checked = seconds
		_clock_observer = _observer
		_clock_day = is_day
		_clock_transition = -1.0
		for step in range(1, 289):
			var end := seconds + step * 300.0
			if (_observer.dot(solar_direction(end)) >= threshold) == is_day:
				continue
			var beginning := end - 300.0
			for iteration in 20:
				var middle := (beginning + end) * 0.5
				if (_observer.dot(solar_direction(middle)) >= threshold) == is_day:
					beginning = middle
				else:
					end = middle
			_clock_transition = end
			break
	return {"local_seconds": local_seconds, "day": is_day, "remaining_seconds": maxf(0.0, _clock_transition - seconds) if _clock_transition >= 0.0 else -1.0}

func set_observer(direction: Vector3) -> void:
	_observer = direction.normalized() if direction != Vector3.ZERO else Vector3.UP
	material.set_shader_parameter("local_up", _observer)
	if not _solar.is_empty():
		_update_solar(_solar_now())

func _process(_delta: float) -> void:
	if not _solar.is_empty():
		_update_solar(_solar_now())

## Seconds added to the world's solar clock for the local view only. Photo mode moves the sun with
## it to compose a shot; the clock itself belongs to the server (`worlds.solar_offset_seconds`,
## which only the Day and Night scrolls turn, for everybody at once), so this never leaves the
## client and is dropped when photo mode closes.
var preview_offset_seconds := 0.0

## The moment the sky is drawn for: the server's clock, carried forward by the local one, plus any
## local preview offset.
func _solar_now() -> float:
	return _solar.unix_seconds + (Time.get_ticks_msec() - _sync_ticks) / 1000.0 + preview_offset_seconds

func _update_solar(seconds: float) -> void:
	sun_direction = solar_direction(seconds)
	var lunar: Dictionary = lunar_state(seconds)
	moon_direction = lunar.direction
	moon_illumination = lunar.illumination
	sun_elevation_degrees = rad_to_deg(asin(clampf(_observer.dot(sun_direction), -1.0, 1.0)))
	moon_elevation_degrees = rad_to_deg(asin(clampf(_observer.dot(moon_direction), -1.0, 1.0)))
	daylight = smoothstep(-6.0, 6.0, sun_elevation_degrees)
	var moonlight := smoothstep(-0.833, 8.0, moon_elevation_degrees) * moon_illumination * (1.0 - daylight)
	material.set_shader_parameter("sun_direction", sun_direction)
	material.set_shader_parameter("moon_direction", moon_direction)
	material.set_shader_parameter("moon_illumination", moon_illumination)
	material.set_shader_parameter("moon_radius", deg_to_rad(lunar.angular_radius_degrees))
	material.set_shader_parameter("daylight", daylight)
	material.set_shader_parameter("sun_elevation", sun_elevation_degrees)
	var anomaly := deg_to_rad(fposmod(357.528 + 0.9856003 * (seconds / 86400.0 + 2440587.5 - 2451545.0), 360.0))
	var distance_au := 1.00014 - 0.01671 * cos(anomaly) - 0.00014 * cos(2.0 * anomaly)
	material.set_shader_parameter("sun_radius", deg_to_rad(0.2666 / distance_au))
	material.set_shader_parameter("sidereal_angle", _sidereal(seconds / 86400.0 + 2440587.5 - 2451545.0))
	material.set_shader_parameter("precession", precession_basis(rad_to_deg(_obliquity(seconds / 86400.0 + 2440587.5 - 2451545.0)), _precession))
	var warmth := smoothstep(0.0, 15.0, sun_elevation_degrees)
	var color := Color(1.0, 0.38, 0.12).lerp(_color(_settings.sun_color), warmth)
	material.set_shader_parameter("sun_color", color)
	var night_floor := NIGHT_AMBIENT + MOON_AMBIENT * moonlight
	environment.ambient_light_energy = _settings.ambient_energy * lerpf(0.012, lerpf(night_floor, 1.0, daylight), surface_blend)
	environment.ambient_light_color = NIGHT_AMBIENT_COLOR.lerp(_color(_settings.ambient_color), daylight)
	environment.fog_light_color = Color(0.02, 0.03, 0.06).lerp(_color(_settings.fog_color), daylight)
	if is_instance_valid(sun):
		var reference := Vector3.UP if absf(sun_direction.y) < 0.99 else Vector3.RIGHT
		sun.basis = Basis.looking_at(-sun_direction, reference)
		sun.light_color = _color(_settings.sun_color).lerp(color, surface_blend)
		sun.light_energy = _settings.sun_energy * lerpf(1.0, smoothstep(-0.833, 1.0, sun_elevation_degrees), surface_blend)
	if is_instance_valid(moon):
		var moon_up := Vector3.UP if absf(moon_direction.y) < 0.99 else Vector3.RIGHT
		moon.basis = Basis.looking_at(-moon_direction, moon_up)
		moon.light_color = MOON_LIGHT_COLOR
		moon.light_energy = MOON_LIGHT_ENERGY * moonlight * surface_blend
		moon.visible = moon.light_energy > 0.001

func _color(values: Array) -> Color:
	return Color(values[0], values[1], values[2])

func set_altitude(altitude_m: float, local_view := false) -> void:
	_altitude_m = maxf(0.0, altitude_m)
	surface_blend = 1.0 - smoothstep(8000.0, 30000.0, altitude_m)
	material.set_shader_parameter("surface_blend", surface_blend)
	material.set_shader_parameter("horizon_dip", acos(6371000.0 / (6371000.0 + _altitude_m)))
	environment.fog_enabled = atmosphere_enabled and local_view and float(_settings.fog_density) > 0.0
	_local_view = local_view
	_apply_light_shafts()
	# Atmospheric perspective: the server's fog colour tints the far end of the detail disk (scene units are
	# kilometres), so distant relief turns lighter and bluer without hiding the walking area or the sky.
	environment.fog_mode = Environment.FOG_MODE_DEPTH
	environment.fog_depth_begin = AERIAL_BEGIN_KM
	environment.fog_depth_end = AERIAL_END_KM
	environment.fog_depth_curve = 1.6
	environment.fog_density = AERIAL_DENSITY
	environment.fog_aerial_perspective = 0.35
	environment.fog_sky_affect = 0.0

func set_light_shafts(enabled: bool) -> void:
	light_shafts = enabled
	_apply_light_shafts()

func set_atmosphere_enabled(enabled: bool) -> void:
	atmosphere_enabled = enabled
	environment.fog_enabled = enabled and _local_view and float(_settings.get("fog_density", 0.0)) > 0.0
	_apply_light_shafts()

## Gentle volumetric haze lit by the sun, in kilometres like the rest of the scene; fades with daylight.
func _apply_light_shafts() -> void:
	var active := atmosphere_enabled and light_shafts and _local_view and not _settings.is_empty()
	environment.volumetric_fog_enabled = active
	if not active:
		return
	environment.volumetric_fog_density = 0.6 * daylight
	environment.volumetric_fog_albedo = _color(_settings.fog_color)
	environment.volumetric_fog_anisotropy = 0.7
	environment.volumetric_fog_length = 1.2
	environment.volumetric_fog_detail_spread = 2.0
	environment.volumetric_fog_ambient_inject = 0.3
	environment.volumetric_fog_sky_affect = 0.0
