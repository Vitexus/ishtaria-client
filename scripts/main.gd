extends Node3D
## Planet preview with a server heightmap and approach to the player location.
## Surface walking is resolved by the authoritative server.

const PLANET_RADIUS := 6371.0 # scene units = km in this preview
const DEFAULT_SERVER_URL := "http://127.0.0.1:7400"
## Written when a release is built (Makefile `build*`, debian/rules): the world the release is meant for, so that a fresh install
## can be played at once. A source checkout has no such file and keeps the local development server.
const RELEASE_SERVER_FILE := "res://release_server.txt"
const DISK_PLAYER_MODEL := preload("res://scripts/disk_player_model.gd")
const LifeOrdinal := preload("res://scripts/life_ordinal.gd")
const UiTheme := preload("res://scripts/ui/ui_theme.gd")
const UiKit := preload("res://scripts/ui/ui_kit.gd")
const PendingActions := preload("res://scripts/ui/pending_actions.gd")
const GroundLayers := preload("res://scripts/ground_layers.gd")
const MIN_SERVER_VERSION := "0.1.0"
const APPROACH_SECONDS := 22.0
## The descent is slowed between the overview altitude and `APPROACH_LINGER_END_KM`: the camera spends `APPROACH_LINGER_SHARE` of the
## flight there, low enough to see a city and its surroundings, before the last descent to the ground.
const APPROACH_LINGER_END_KM := 2.0
const APPROACH_LINGER_SHARE := 0.4
## Stamina at or below which a character in deep water drowns (mirrors the server's `DROWNING_STAMINA`).
const DROWNING_STAMINA := 20.0
## The pitch (radians above the horizon) and the time the camera looks up for a ship of the gods that flies over (an Easter egg).
const SKY_VIEW_PITCH := 0.8
const SKY_VIEW_SECONDS := 22.0
## The first part of the approach (the fall from orbit) and the altitude it ends at; from there the descent is slow,
## looking straight down, so that the plan of a city (streets, walls) can be seen before the landing.
const APPROACH_FALL_SHARE := 0.25
const APPROACH_OVERVIEW_KM := 4.0
const SURFACE_ALTITUDE_M := 120.0
## Slightly below the server reach, so a request made at the edge is not refused.
const HARVEST_REACH_M := 3.6
## How close a character must be to talk to them (the server allows a little more).
const PLACED_REACH_M := 3.5
const TALK_REACH_M := 4.5
## Animals walk about, so these are a little generous; the server checks the reach again.
const ANIMAL_REACH_M := 4.0
const MILK_REACH_M := 3.0
## Server graves allow 3 m; stay a little under so the edge is not refused.
const GRAVE_REACH_M := 2.8
## Reach to read an inscribed structure; the server allows 3 m.
const READ_REACH_M := 2.8
## Within this a boat is boarded (the server allows 8 m).
const VEHICLE_REACH_M := 7.0

static func parse_version(text: String) -> Array[int]:
	return preload("res://scripts/server_history.gd").parse_version(text)

static func compare_versions(a_str: String, b_str: String) -> int:
	return preload("res://scripts/server_history.gd").compare_versions(a_str, b_str)

## The version of this client (`config/version` of the project, kept equal to the package version).
static func client_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0"))

static func is_server_version_compatible(server_ver: String, min_ver: String = MIN_SERVER_VERSION) -> bool:
	return preload("res://scripts/server_history.gd").is_server_version_compatible(server_ver, min_ver)

var _camera: Camera3D
var _yaw := 0.0
var _status: Label
var _server_input: LineEdit
var _feedback: Label
var _disconnect_button: Button
var _reconnect: Timer
var _request: HTTPRequest
var _request_pending := false
## Connect, Test servers and Sign out wait for the server with a spinner.
var _connection_pending := PendingActions.new(self)
var _connected_world := ""
var _server_url := default_server_url()
var _connection_enabled := false
var _connection_generation := 0
var _settings_path := "user://client.cfg"
var _sky: Node
var _language_option: OptionButton
var _language_label: Label
var _address_label: Label
var _connect_button: Button
var _history: Node
var _history_list: ItemList
var _history_test_button: Button
var _history_forget_button: Button
var _packs: Node
var _status_key := "Disconnected"
var _status_args: Array = []
var _status_reason_key := ""
var _status_reason_args: Array = []
var _feedback_key := ""
var _audio: Node
var _hud: CanvasLayer
var _system_messages: CanvasLayer
var _disk_cover: CanvasLayer
var _loading: CanvasLayer
## The furthest the loading bar has got in this approach: a detail disk that is built again must not pull it back.
var _loading_progress := preload("res://scripts/loading_progress.gd").new()
var _session: Node
var _creator: CanvasLayer
## The model a story datadisk draws for its players, fetched when the world announces it.
var _player_model: Node
var _life_ordinal: Node
var _player_button: Button
var _sign_out_button: Button
var _player_profile: Dictionary = {}
var _toast: Node
var _portals: Node
var _escape_menu: Node
var _social: Node
var _remote_players: Node3D
var _trading: Node
var _placed: Node
var _magic: Node
var _achievements: Node
var _achievements_panel: CanvasLayer
var _character_panel: CanvasLayer
var _achievement_toast: CanvasLayer
var _love: Node
var _love_overlay: Node3D
var _sky_ships: Node3D
var _known_spells: Array = []
var _cast_target: Dictionary = {}
var _merchant_name := ""
var _trade_panel: CanvasLayer
var _story: Node
var _dialogue: CanvasLayer
## The character the player is talking to (it is held still, see `hold_npc` of the environment).
var _dialogue_npc := ""
## Set when the player picks the injected apology choice (65000); cleared on the reply.
var _pending_apology := false
## Popup when the character dies permanently (memorial + new character).
var _death_dialog: AcceptDialog
## Soft death during a story quest: dialog confirms revive, not a new character.
var _quest_soft_death := false
var _quest_log: CanvasLayer
## Photo mode: the interface steps aside and the camera comes off the shoulder.
var _photo: CanvasLayer
var _quest_indicator: CanvasLayer
var _tablet: CanvasLayer
var _quest_compass: CanvasLayer
var _minimap: CanvasLayer
var _story_markers: Array = []
## The settlements around the player for the map (`GET /world/settlements`, within 20 km), where they were asked for, and the request.
const SETTLEMENT_REFRESH_M := 5000.0
const SETTLEMENT_MAX := 32
var _settlements: Array = []
var _settlements_at := Vector3.ZERO
var _settlements_request: HTTPRequest
var _settlement_poll := 0.0
var _quest_stages: Dictionary = {}
var _quests_baseline := false
## Quest with an excerpt waiting until the landing settle finishes (auto-start at the water-hole).
var _pending_prologue: Dictionary = {}
## True from the start of a space approach until the camera settle hands control to the player.
var _landing_prologue := false
## A tool the player chose to use from the inventory that is still being put in hand.
var _pending_tool := ""
## A drink was requested and its answer has not arrived yet.
var _drinking := false
## Whether the player chose to show their flag to others (the flag follows the chosen language).
var _share_flag := false
var _flag_check: CheckBox
var _blocking := false
var _block_renew := 0.0
var _friends: CanvasLayer
var _chat: CanvasLayer
var _portal_poll := 0.0
var _player_metres := Vector3.ZERO
var _prompt_elapsed := 0.0
var _swimming := false
## The vehicle (place id) the character is aboard, and its speed and clip as the server announced the prop.
var _vehicle_id := ""
var _vehicle_clip := ""
var _survival: CanvasLayer
var _crafting: CanvasLayer
var _startup_pending := true
var _surface_direction := Vector3.ZERO
var _approach_elapsed := 0.0
## The last part of the landing: the camera flies from the overview above the player to the view behind them (`_settle_into_view`);
## negative when it is not on.
const SETTLE_SECONDS := 3.5
var _settle_elapsed := -1.0
var _settle_from := Transform3D.IDENTITY
var _approach_start := Vector3.ZERO
var _approach_up := Vector3.UP
var _approach_rotation := Quaternion.IDENTITY
var _terrain_material: ShaderMaterial
var _terrain_request: HTTPRequest
var _terrain_loaded := false
var _connection_panel: PanelContainer
var _connection_card: Control
var _connection_commands: GridContainer
var _connection_wordmark: Control
var _connection_close: Button
var _connection_title: Label
var _connection_dividers: Array[Control] = []
var _environment: Node3D
var _environment_request: HTTPRequest
var _rivers_request: HTTPRequest
var _world_metadata: Dictionary = {}
var _water_material: ShaderMaterial
var _controls: Node3D
var _control_settings: Window
var _area_music: Node
var _area_elapsed := 0.0
var _move_elapsed := 0.0

func _install_cursors() -> void:
	var arrow := load("res://assets/branding/cursor_arrow.png") as Texture2D
	if arrow != null:
		Input.set_custom_mouse_cursor(arrow, Input.CURSOR_ARROW, Vector2(3, 2))
	var pointer := load("res://assets/branding/cursor_pointer.png") as Texture2D
	if pointer != null:
		Input.set_custom_mouse_cursor(pointer, Input.CURSOR_POINTING_HAND, Vector2(3, 2))

func _ready() -> void:
	_install_cursors()
	# One theme for every panel and window (scripts/ui/ui_theme.gd). The panels live on their own
	# CanvasLayers, which stop theme inheritance, so it goes into the default theme they all fall back to.
	ThemeDB.get_default_theme().merge_with(UiTheme.get_theme())
	var planet := MeshInstance3D.new()
	planet.name = "Planet"
	var mesh := SphereMesh.new()
	mesh.radius = PLANET_RADIUS
	mesh.height = PLANET_RADIUS * 2.0
	mesh.radial_segments = 512
	mesh.rings = 256
	planet.mesh = mesh
	_terrain_material = ShaderMaterial.new()
	_terrain_material.shader = preload("res://scripts/planet_surface.gdshader")
	planet.material_override = _terrain_material
	# Poly Haven CC0 ground layers for the local detail disk (assets/terrain, credited in the README).
	# Every layer of the catalogue waits in the material; the biomes' table is the default until /world names a ground set.
	GroundLayers.load_textures(_terrain_material)
	GroundLayers.apply(_terrain_material, GroundLayers.table_for("", null))
	_terrain_material.set_shader_parameter("tex_rock_normal", load("res://assets/terrain/gray_rocks/gray_rocks_nor_gl_1k.jpg"))
	# 0 A.D. Persia albedos (CC BY-SA) blended into dry sand/soil and rock — see assets/zeroad/terrain/ (in the base package).
	_terrain_material.set_shader_parameter("tex_sand_persia", load("res://assets/zeroad/terrain/desert_dirt_persia_1.png"))
	_terrain_material.set_shader_parameter("tex_soil_persia", load("res://assets/zeroad/terrain/persia_dirt_plants_01.png"))
	_terrain_material.set_shader_parameter("tex_rock_persia", load("res://assets/zeroad/terrain/desert_cliff_persia_1.png"))
	_terrain_material.set_shader_parameter("persia_blend", 0.35)
	_terrain_material.set_shader_parameter("use_persia_textures", true)
	# The browser build downloads 0 A.D. models by need (asset_packs.gd); desktop builds have them all and the node stays idle.
	_packs = preload("res://scripts/asset_packs.gd").new()
	_packs.name = "AssetPacks"
	add_child(_packs)
	_terrain_material.set_shader_parameter("use_textures", true)
	add_child(planet)
	var ocean := MeshInstance3D.new()
	ocean.name = "Ocean"
	var ocean_mesh := SphereMesh.new()
	ocean_mesh.radius = PLANET_RADIUS
	ocean_mesh.height = PLANET_RADIUS * 2.0
	ocean_mesh.radial_segments = 256
	ocean_mesh.rings = 128
	ocean.mesh = ocean_mesh
	_water_material = ShaderMaterial.new()
	_water_material.shader = preload("res://scripts/planet_surface.gdshader")
	_water_material.set_shader_parameter("water_pass", true)
	ocean.material_override = _water_material
	ocean.visible = false
	add_child(ocean)
	_environment = preload("res://scripts/surface_environment.gd").new()
	_environment.async_detail = true
	_environment.land_material = _terrain_material
	_environment.packs = _packs
	_environment.water_material = _water_material
	add_child(_environment)
	_environment.objects_failed.connect(_on_player_failed)
	_packs.start()

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-35, 40, 0)
	# Scene units are kilometres: cascades cover the walking area (250 m), distant terrain stays unshadowed.
	# Bias values are scaled the same way (Godot's defaults assume metres). Checked on a flat plain at 09:00: 0.0001 and
	# 0.002 gave shadow acne (concentric stripes over the ground), 0.004 and 0.05 are clean with the shadow still attached.
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 0.25
	sun.directional_shadow_blend_splits = true
	sun.shadow_bias = 0.004
	sun.shadow_normal_bias = 0.05
	add_child(sun)
	var moon_light := DirectionalLight3D.new()
	moon_light.light_energy = 0.0
	moon_light.visible = false
	moon_light.shadow_enabled = false
	add_child(moon_light)
	_sky = preload("res://scripts/planet_sky.gd").new()
	_sky.sun = sun
	_sky.moon = moon_light
	add_child(_sky)

	_camera = Camera3D.new()
	_camera.near = 1.0
	_camera.far = PLANET_RADIUS * 10.0
	add_child(_camera)
	_controls = preload("res://scripts/character_controls.gd").new()
	_controls.camera = _camera
	_controls.settings_path = _settings_path
	add_child(_controls)
	_control_settings = preload("res://scripts/control_settings.gd").new()
	_control_settings.controls = _controls
	_control_settings.sky = _sky
	add_child(_control_settings)

	var settings := ConfigFile.new()
	var language := "en"
	if settings.load(_settings_path) == OK:
		var saved_url: Variant = settings.get_value("connection", "server_url", default_server_url())
		if saved_url is String and not _normalize_server_url(saved_url).is_empty():
			_server_url = _normalize_server_url(saved_url)
		var saved_language: Variant = settings.get_value("interface", "language", "en")
		if saved_language is String and saved_language in ["en", "cs"]:
			language = saved_language
		_share_flag = settings.get_value("interface", "share_flag", false) == true
	TranslationServer.set_locale(language)
	_history = preload("res://scripts/server_history.gd").new()
	_history.settings_path = _settings_path
	_history.url_validator = _normalize_server_url
	_history.load_entries()
	_history.changed.connect(_refresh_history_list)
	add_child(_history)
	_audio = preload("res://scripts/interface_audio.gd").new()
	if settings.get_value("display", "fullscreen", false) == true and DisplayServer.get_name() != "headless":
		_control_settings.apply_fullscreen(true)
	_sky.set_light_shafts(settings.get_value("display", "light_shafts", false) == true)
	var saved_sound: Variant = settings.get_value("audio", "interface_sounds", true)
	_audio.enabled = saved_sound if saved_sound is bool else true
	_environment.creature_sounds = _audio.enabled
	add_child(_audio)
	UiKit.audio = _audio
	_controls.footstep.connect(func() -> void: _audio.play("step"))
	_hud = preload("res://scripts/player_hud.gd").new()
	_hud.sky = _sky
	_hud.sound_enabled = _audio.enabled
	_hud.sound_toggled.connect(_on_sound_toggled)
	add_child(_hud)
	_system_messages = preload("res://scripts/system_messages.gd").new()
	add_child(_system_messages)
	_disk_cover = preload("res://scripts/disk_cover.gd").new()
	add_child(_disk_cover)
	_loading = preload("res://scripts/loading_overlay.gd").new()
	add_child(_loading)
	_session = preload("res://scripts/player_session.gd").new()
	_session.profile_changed.connect(_on_player_profile)
	_session.busy_changed.connect(func(busy: bool) -> void:
		if not busy:
			_sync_flag())
	_controls.seat_finder = _find_seat
	_session.position_changed.connect(_on_player_position)
	_session.swimming_changed.connect(_on_swimming_changed)
	_session.vehicle_changed.connect(_on_vehicle_changed)
	_session.vehicle_moved.connect(_on_vehicle_moved)
	_session.stats_changed.connect(_on_player_stats)
	_session.failed.connect(_on_player_failed)
	_session.harvested.connect(_on_harvested)
	_session.npc_struck.connect(_on_npc_struck)
	_session.milked.connect(_on_milked)
	_session.crafted.connect(_on_crafted)
	add_child(_session)
	_toast = preload("res://scripts/action_toast.gd").new()
	add_child(_toast)
	_survival = preload("res://scripts/survival_panel.gd").new()
	_survival.eat_requested.connect(_eat_item)
	_survival.waterskin_requested.connect(_waterskin_action)
	_survival.new_character_requested.connect(_new_character)
	_survival.loot_requested.connect(_loot_item)
	_survival.equip_requested.connect(_equip_item)
	_survival.use_requested.connect(_use_tool)
	_survival.place_requested.connect(_place_item.bind(false))
	_survival.plant_requested.connect(_place_item.bind(true))
	_survival.unequip_requested.connect(func() -> void: _equip_slot("hand", true))
	_survival.unequip_offhand_requested.connect(func() -> void: _equip_slot("offhand", true))
	_survival.unequip_slot_requested.connect(func(slot: String) -> void: _equip_slot(slot, true))
	_survival.drop_requested.connect(_drop_item)
	_session.ground_changed.connect(_environment.refresh_objects)
	_session.blocked.connect(_on_blocked)
	_crafting = preload("res://scripts/crafting_panel.gd").new()
	_crafting.craft_requested.connect(_session.craft.bind(1))
	_crafting.recipes_requested.connect(_session.fetch_recipes)
	_session.recipes_received.connect(_crafting.set_recipes)
	_session.obituary_received.connect(_on_obituary)
	_death_dialog = AcceptDialog.new()
	_death_dialog.title = tr("You have died")
	_death_dialog.ok_button_text = tr("Continue")
	_death_dialog.dialog_hide_on_ok = true
	_death_dialog.confirmed.connect(_on_death_dialog_confirmed)
	add_child(_death_dialog)
	_session.grave_changed.connect(_survival.set_grave)
	_session.busy_changed.connect(_sync_action_busy)
	_session.busy_changed.connect(_crafting.set_busy)
	_session.failed.connect(_on_survival_or_craft_failed)
	_portals = preload("res://scripts/portal_panel.gd").new()
	_portals.build_requested.connect(_session.build_portal)
	_portals.refresh_requested.connect(_session.fetch_portals)
	_portals.details_requested.connect(_session.fetch_portal)
	_portals.deliver_requested.connect(_session.deliver)
	_portals.link_requested.connect(_session.fetch_link)
	_portals.connect_requested.connect(_session.connect_portal)
	_portals.disconnect_requested.connect(_session.disconnect_portal)
	_portals.close_requested.connect(_session.close_portal)
	_session.link_received.connect(_portals.set_link)
	_session.portals_received.connect(_portals.set_portals)
	_session.portal_received.connect(_portals.set_portal)
	_session.portal_received.connect(func(_portal: Dictionary) -> void: _environment.refresh_portals())
	_session.portal_closed.connect(_environment.refresh_portals)
	_session.portal_closed.connect(_session.fetch_portals)
	_session.profile_changed.connect(_portals.set_profile)
	_session.busy_changed.connect(_portals.set_busy)
	_portals.pending.in_flight = func() -> bool: return _session.busy
	_session.failed.connect(_portals.set_feedback)
	add_child(_portals)
	_escape_menu = preload("res://scripts/escape_menu.gd").new()
	_escape_menu.settings_requested.connect(_open_settings_from_menu)
	_escape_menu.quit_requested.connect(func() -> void: get_tree().quit())
	_escape_menu.friends_requested.connect(_open_friends)
	_escape_menu.achievements_requested.connect(_open_achievements)
	_escape_menu.main_menu_requested.connect(_go_to_main_menu)
	add_child(_escape_menu)
	_achievements = preload("res://scripts/achievements_client.gd").new()
	add_child(_achievements)
	_achievements_panel = preload("res://scripts/achievements_panel.gd").new()
	add_child(_achievements_panel)
	_character_panel = preload("res://scripts/character_panel.gd").new()
	add_child(_character_panel)
	_character_panel.achievements_requested.connect(func() -> void:
		_character_panel.close()
		_open_achievements()
	)
	_achievement_toast = preload("res://scripts/achievement_toast.gd").new()
	_achievement_toast.audio = _audio
	add_child(_achievement_toast)
	_achievements.loaded.connect(_achievements_panel.show_data)
	_achievements.loaded.connect(_character_panel.show_data)
	_achievements.unlocked.connect(_achievement_toast.show_achievement)
	_social = preload("res://scripts/social.gd").new()
	add_child(_social)
	_chat = preload("res://scripts/chat_feed.gd").new()
	add_child(_chat)
	_chat.submitted.connect(_on_chat_submitted)
	_social.chat_failed.connect(_on_chat_failed)
	_trading = preload("res://scripts/trading.gd").new()
	add_child(_trading)
	_trade_panel = preload("res://scripts/trade_panel.gd").new()
	add_child(_trade_panel)
	_trade_panel.buy_requested.connect(_trading.buy)
	_trade_panel.sell_requested.connect(_trading.sell)
	_trade_panel.repair_requested.connect(_trading.repair)
	_trade_panel.offer_requested.connect(_trading.offer)
	_trade_panel.accept_requested.connect(_trading.accept)
	_trade_panel.cancel_requested.connect(_trading.cancel)
	_trade_panel.closed.connect(_trading.close_shop)
	_trading.goods_loaded.connect(_on_goods_loaded)
	_trading.exchange_changed.connect(_trade_panel.show_exchange)
	_trading.exchange_ended.connect(_on_exchange_ended)
	_trading.changed.connect(_session.refresh)
	_trading.changed.connect(func() -> void: _audio.play("coins"))
	_trade_panel.pending.in_flight = _trading.is_busy
	_trading.busy_changed.connect(_trade_panel.pending.set_busy)
	_trading.failed.connect(_on_trading_failed)
	_placed = preload("res://scripts/placed_client.gd").new()
	_placed.player_metres = func() -> Vector3: return _player_metres
	add_child(_placed)
	_placed.placed_loaded.connect(_environment.apply_placed)
	_placed.done.connect(_on_placed_done)
	_placed.failed.connect(_on_placed_failed)
	_placed.busy_changed.connect(_sync_action_busy)
	_magic = preload("res://scripts/magic_client.gd").new()
	add_child(_magic)
	_magic.spells_loaded.connect(_on_spells_loaded)
	_magic.cast_done.connect(_on_cast_done)
	_magic.learned.connect(_on_spell_learned)
	_magic.failed.connect(_on_placed_failed)
	_magic.busy_changed.connect(_sync_action_busy)
	_love = preload("res://scripts/love_client.gd").new()
	add_child(_love)
	_love.won.connect(_on_love_won)
	_love_overlay = preload("res://scripts/love_overlay.gd").new()
	_love_overlay.top_level = true
	_environment.add_child(_love_overlay)
	_love_overlay.setup(_love, _environment)
	_sky_ships = preload("res://scripts/sky_ships.gd").new()
	_sky_ships.top_level = true
	# Like the other players: the environment frees unmarked children when it is cleared on connecting.
	_sky_ships.set_meta("persistent", true)
	_environment.add_child(_sky_ships)
	_survival.learn_requested.connect(_learn_scroll)
	_survival.cast_requested.connect(_cast_spell)
	_remote_players = preload("res://scripts/remote_players.gd").new()
	_remote_players.environment = _environment
	# Leaving a server clears the environment's own nodes; the other players are the owner's.
	_remote_players.set_meta("persistent", true)
	# Like the other containers of the environment it is placed in render coordinates, not moved with the node.
	_remote_players.top_level = true
	_environment.add_child(_remote_players)
	_friends = preload("res://scripts/friends_panel.gd").new()
	add_child(_friends)
	_friends.add_requested.connect(_social.request_friend)
	_friends.accept_requested.connect(_social.accept)
	_friends.decline_requested.connect(_social.decline)
	_friends.remove_requested.connect(_social.remove)
	_friends.refresh_requested.connect(_social.refresh)
	_social.friends_changed.connect(_friends.set_friends)
	_social.requests_changed.connect(_friends.set_requests)
	_social.failed.connect(_friends.set_feedback)
	_friends.pending.in_flight = _social.is_busy
	_social.busy_changed.connect(_friends.pending.set_busy)
	_social.event_received.connect(_on_friend_event)
	_story = preload("res://scripts/story_client.gd").new()
	_sky_ships.setup(_environment, _story)
	add_child(_story)
	# Achievements of datadisks are named by the disk's strings.
	_achievements.story = _story
	_achievements_panel.texts = _achievements.text
	_character_panel.texts = _achievements.text
	_achievement_toast.texts = _achievements.text
	_story.strings_changed.connect(func() -> void:
		_achievements_panel.show_data(_achievements.data)
		_character_panel.show_data(_achievements.data)
	)
	_dialogue = preload("res://scripts/dialogue_panel.gd").new()
	_dialogue.story = _story
	_dialogue.music_enabled = _audio.enabled
	_dialogue.voice_enabled = _audio.enabled
	_area_music = preload("res://scripts/area_music.gd").new()
	_area_music.story = _story
	_area_music.enabled = _audio.enabled
	add_child(_area_music)
	_dialogue.area_music = _area_music
	_story.media_ready.connect(_area_music.media_ready)
	var saved_music: Variant = settings.get_value("audio", "music_volume", 1.0)
	var saved_voice: Variant = settings.get_value("audio", "voice_volume", 1.0)
	_dialogue.set_music_volume(float(saved_music) if saved_music is float or saved_music is int else 1.0)
	_dialogue.set_voice_volume(float(saved_voice) if saved_voice is float or saved_voice is int else 1.0)
	_control_settings.bind_dialogue(_dialogue)
	add_child(_dialogue)
	_dialogue.choice_made.connect(_on_dialogue_choice)
	_dialogue.about_requested.connect(_story.fetch_about)
	_dialogue.trade_requested.connect(_on_npc_trade)
	# Answers and "tell me about yourself" go to the story, Trade to the merchants: one spinner waits for both.
	_dialogue.pending.in_flight = func() -> bool: return _story.is_busy() or _trading.is_busy()
	_story.busy_changed.connect(func(_busy: bool) -> void: _dialogue.pending.set_busy(_story.is_busy() or _trading.is_busy()))
	_trading.busy_changed.connect(func(_busy: bool) -> void: _dialogue.pending.set_busy(_story.is_busy() or _trading.is_busy()))
	_story.about_ready.connect(_dialogue.show_about)
	_story.reading_ready.connect(_on_reading_ready)
	_dialogue.closed.connect(_on_dialogue_closed)
	_dialogue.speaking_changed.connect(_environment.set_npc_talking)
	_story.dialogue_changed.connect(_on_dialogue_changed)
	_story.media_ready.connect(_dialogue.media_ready)
	_story.strings_changed.connect(_environment.refresh_npc_names)
	_story.failed.connect(_on_story_failed)
	_environment.npc_text = Callable(_story, "text")
	_environment.fetch_media = Callable(_story, "fetch_media")
	_story.media_ready.connect(_environment.media_ready)
	_quest_log = preload("res://scripts/quest_panel.gd").new()
	_quest_log.story = _story
	add_child(_quest_log)
	_photo = preload("res://scripts/photo_mode.gd").new()
	_photo.camera = _camera
	_photo.controls = _controls
	_photo.environment = _environment
	_photo.sky = _sky
	add_child(_photo)
	_quest_indicator = preload("res://scripts/quest_indicator.gd").new()
	_quest_indicator.story = _story
	_quest_indicator.controls = _controls
	add_child(_quest_indicator)
	_tablet = preload("res://scripts/tablet_panel.gd").new()
	_tablet.story = _story
	_tablet.voice_enabled = _audio.enabled
	_tablet.set_voice_volume(float(saved_voice) if saved_voice is float or saved_voice is int else 1.0)
	_control_settings.bind_tablet(_tablet)
	_story.media_ready.connect(_tablet.media_ready)
	_tablet.closed.connect(func() -> void:
		if _controls.active and not _game_ui_open():
			_controls.capture_mouse()
	)
	add_child(_tablet)
	_story.quests_changed.connect(_on_quests_changed)
	_quest_compass = preload("res://scripts/quest_compass.gd").new()
	_quest_compass.story = _story
	add_child(_quest_compass)
	_story.markers_changed.connect(_quest_compass.set_markers)
	_story.markers_changed.connect(_on_story_markers_changed)
	_environment.npcs_changed.connect(_refresh_minimap_entities)
	_story.strings_changed.connect(_refresh_minimap_entities)
	_minimap = preload("res://scripts/minimap.gd").new()
	var map_settings := ConfigFile.new()
	map_settings.load(_settings_path)
	_minimap.show_coordinates = map_settings.get_value("display", "map_coordinates", false) == true
	_control_settings.minimap = _minimap
	_minimap.set_environment(_environment)
	_environment.props_changed.connect(_refresh_minimap_props)
	_environment.water_changed.connect(_refresh_minimap_water)
	add_child(_minimap)
	_hud.inventory_requested.connect(_survival.open)
	_hud.character_requested.connect(_open_character)
	_hud.connection_requested.connect(_toggle_connection_panel)
	add_child(_survival)
	add_child(_crafting)
	_creator = preload("res://scripts/character_creator.gd").new()
	_creator.submitted.connect(_on_credentials_submitted)
	_creator.language_selected.connect(_on_language_selected)
	_creator.selection_changed.connect(func() -> void: _audio.play("click"))
	_creator.dismissed.connect(_disconnect_server)
	_session.busy_changed.connect(_creator.set_busy)
	_connection_pending.in_flight = _connection_in_flight
	_session.busy_changed.connect(_sync_connection_pending)
	_history.probing_changed.connect(_sync_connection_pending)
	_creator.pending.in_flight = func() -> bool: return _session.busy
	add_child(_creator)
	_player_model = DISK_PLAYER_MODEL.new()
	_player_model.changed.connect(_on_player_model_changed)
	add_child(_player_model)
	_life_ordinal = LifeOrdinal.new()
	add_child(_life_ordinal)
	_life_ordinal.font_changed.connect(func() -> void: _hud.refresh_labels())
	_build_connection_controls()
	# Per-host default (never hardcoded to a public world): desktop `ISHTARIA_SERVER_URL`, browser
	# `window.ISHTARIA_SERVER_URL` from ishtaria-config.js (webserver /etc), then `?server=` on the page.
	var configured_url := OS.get_environment("ISHTARIA_SERVER_URL")
	if not configured_url.is_empty() and not _normalize_server_url(configured_url).is_empty():
		_server_url = _normalize_server_url(configured_url)
	if OS.has_feature("web") and ClassDB.class_exists("JavaScriptBridge"):
		var page_default := web_server_address(
			str(JavaScriptBridge.eval("(typeof window.ISHTARIA_SERVER_URL === 'string' && window.ISHTARIA_SERVER_URL) || ''")),
			str(JavaScriptBridge.eval("window.location.origin"))
		)
		if not page_default.is_empty() and not _normalize_server_url(page_default).is_empty():
			_server_url = _normalize_server_url(page_default)
		# Explicit link wins: `play/?server=https://world.example` or `?server=/` (same-origin proxy).
		var page_server := web_server_address(
			str(JavaScriptBridge.eval("new URLSearchParams(window.location.search).get('server') || ''")),
			str(JavaScriptBridge.eval("window.location.origin"))
		)
		if not page_server.is_empty() and not _normalize_server_url(page_server).is_empty():
			_server_url = _normalize_server_url(page_server)
	# The `ishtaria://play?server=URL` deep link of the web portal's Open the app button is explicit too:
	# it opens the portal's world whatever address is saved. A command-line `--server=URL` (after `--`)
	# still wins over every other source.
	var deep_link_url := server_url_from_deep_link()
	if not deep_link_url.is_empty():
		_server_url = deep_link_url
	var argument_url := server_url_from_arguments()
	if not argument_url.is_empty():
		_server_url = argument_url
	_server_input.text = _server_url
	_reconnect = Timer.new()
	_reconnect.wait_time = 5.0
	_reconnect.one_shot = true
	_reconnect.timeout.connect(_refresh_world)
	add_child(_reconnect)
	_connect_server(false)
	var saved_nickname: Variant = settings.get_value("player", "nickname", "")
	var saved_character: Variant = settings.get_value("player", "character", "")
	if saved_nickname is String and not saved_nickname.is_empty() and saved_character is String and preload("res://scripts/character_catalog.gd").is_valid(saved_character):
		_creator.nickname_input.text = saved_nickname
		_creator.set_selection(saved_character)
	_creator.hide()

## The title screen and server window: the Ishtaria wordmark over a framed clay card in the middle
## of the dimmed scene, so the planet keeps turning behind it. It scrolls when the window is short.
func _build_connection_controls() -> void:
	var layer := CanvasLayer.new()
	# Above the HUD and the game panels, below the character creator and the ESC menu.
	layer.layer = 6
	add_child(layer)
	var panel := PanelContainer.new()
	_connection_panel = panel
	panel.name = "ConnectionPanel"
	layer.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	# Only the card takes the pointer: the HUD buttons around it stay usable, as before.
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var veil := UiKit.backdrop(0.6)
	veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(veil)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(scroll)
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(center)
	var holder := VBoxContainer.new()
	holder.add_theme_constant_override("separation", 6)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(holder)
	var wordmark := load("res://assets/branding/wordmark.png") as Texture2D
	if wordmark != null:
		var title_image := TextureRect.new()
		title_image.name = "Wordmark"
		title_image.texture = wordmark
		title_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		title_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		title_image.custom_minimum_size = Vector2(0, 64)
		holder.add_child(title_image)
		_connection_wordmark = title_image
	var column := UiKit.framed_panel(holder, 10)
	_connection_card = column.get_parent()

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 10)
	column.add_child(title_row)
	var emblem := load("res://assets/branding/emblem.png") as Texture2D
	if emblem != null:
		var logo := TextureRect.new()
		logo.texture = emblem
		logo.custom_minimum_size = Vector2(44, 44)
		logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		title_row.add_child(logo)
	var title := Label.new()
	title.text = "Ishtaria"
	title.theme_type_variation = &"HeaderLabel"
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 24)
	title_row.add_child(title)
	_connection_title = title
	_language_label = Label.new()
	_language_label.text = "Language"
	_language_label.theme_type_variation = &"MutedLabel"
	_language_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_row.add_child(_language_label)
	_language_option = OptionButton.new()
	_language_option.name = "Language"
	_language_option.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_language_option.custom_minimum_size = Vector2(150, 40)
	_language_option.add_icon_item(preload("res://assets/kenney/flag-pack/GB.png"), "English")
	_language_option.add_icon_item(preload("res://assets/kenney/flag-pack/CZ.png"), "Čeština")
	_language_option.add_theme_constant_override("icon_max_width", 30)
	_language_option.select(1 if TranslationServer.get_locale() == "cs" else 0)
	_language_option.item_selected.connect(_on_language_selected)
	title_row.add_child(_language_option)
	_connection_close = UiKit.icon_button(preload("res://assets/kenney/game-icons/cross.png"), "back")
	_connection_close.name = "CloseConnection"
	_connection_close.pressed.connect(_toggle_connection_panel)
	title_row.add_child(_connection_close)
	_connection_dividers.append(UiKit.divider())
	column.add_child(_connection_dividers[-1])

	_status = Label.new()
	_status.name = "ConnectionStatus"
	_status.theme_type_variation = &"GoldLabel"
	_status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_status.text = "Disconnected"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.y = 24
	column.add_child(_status)

	var address_label := Label.new()
	_address_label = address_label
	address_label.text = "Server"
	address_label.theme_type_variation = &"MutedLabel"
	column.add_child(address_label)
	_server_input = LineEdit.new()
	_server_input.name = "ServerAddress"
	_server_input.placeholder_text = default_server_url()
	_server_input.tooltip_text = "Server URL"
	_server_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_server_input.custom_minimum_size.y = 40
	_server_input.text_submitted.connect(_on_server_submitted)
	column.add_child(_server_input)
	_history_list = ItemList.new()
	_history_list.name = "ServerHistory"
	_history_list.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_history_list.custom_minimum_size.y = 78
	_history_list.max_text_lines = 1
	_history_list.item_selected.connect(_on_history_selected)
	_history_list.item_activated.connect(func(_index: int) -> void: _connect_server())
	column.add_child(_history_list)
	var history_commands := HFlowContainer.new()
	history_commands.add_theme_constant_override("h_separation", 8)
	history_commands.add_theme_constant_override("v_separation", 4)
	history_commands.alignment = FlowContainer.ALIGNMENT_END
	column.add_child(history_commands)
	_history_test_button = UiKit.button("", &"GhostButton")
	_history_test_button.name = "TestServers"
	_connection_pending.register(_history_test_button, "TestServers", _on_history_test_pressed, true)
	history_commands.add_child(_history_test_button)
	_history_forget_button = UiKit.button("", &"GhostButton")
	_history_forget_button.name = "ForgetServer"
	_history_forget_button.pressed.connect(_on_history_forget_pressed)
	history_commands.add_child(_history_forget_button)
	_connection_dividers.append(UiKit.divider())
	column.add_child(_connection_dividers[-1])

	var connect_button := UiKit.button("Connect", &"PrimaryButton", "confirmation")
	_connect_button = connect_button
	connect_button.name = "Connect"
	connect_button.custom_minimum_size = Vector2(0, 50)
	_connection_pending.register(connect_button, "Connect", _connect_server, true)
	column.add_child(connect_button)
	var commands := GridContainer.new()
	_connection_commands = commands
	commands.add_theme_constant_override("h_separation", 8)
	commands.add_theme_constant_override("v_separation", 8)
	column.add_child(commands)
	_player_button = UiKit.button("Player")
	_player_button.pressed.connect(_open_player)
	_disconnect_button = UiKit.button("Disconnect", &"", "back")
	_disconnect_button.name = "Disconnect"
	_disconnect_button.disabled = true
	_disconnect_button.pressed.connect(_on_disconnect_pressed)
	_sign_out_button = UiKit.button("Sign out", &"", "back")
	_sign_out_button.disabled = true
	_connection_pending.register(_sign_out_button, "SignOut", _session.sign_out, true)
	var controls_button := UiKit.button("Controls")
	controls_button.pressed.connect(_control_settings.open)
	for button: Button in [_player_button, controls_button, _disconnect_button, _sign_out_button]:
		button.custom_minimum_size.y = 40
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		commands.add_child(button)
	_flag_check = CheckBox.new()
	_flag_check.name = "ShareFlag"
	_flag_check.button_pressed = _share_flag
	_flag_check.toggled.connect(_on_share_flag_toggled)
	column.add_child(_flag_check)
	_feedback = Label.new()
	_feedback.name = "ValidationError"
	_feedback.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_feedback.custom_minimum_size.y = 24
	_feedback.add_theme_color_override("font_color", UiTheme.CARNELIAN.lightened(0.25))
	column.add_child(_feedback)
	get_viewport().size_changed.connect(_fit_connection_panel)
	_fit_connection_panel()
	_update_translations()

## The card is 560 px wide and narrower on a small window; its four commands go in two columns
## when four do not fit in one row. A low window (640x480) drops the wordmark, the dividers and
## some padding so the whole card stays above the HUD without scrolling.
func _fit_connection_panel() -> void:
	if not is_instance_valid(_connection_card):
		return
	var screen := get_viewport().get_visible_rect().size
	var compact := screen.y < 620.0
	_connection_card.custom_minimum_size.x = clampf(screen.x - 32.0, 280.0, 560.0)
	_connection_commands.columns = 4 if screen.x >= 600.0 else 2
	# A narrow window keeps the name in the wordmark above the card only.
	_language_label.visible = screen.x >= 480.0
	_connection_title.visible = screen.x >= 480.0 or compact
	_connection_close.visible = _connection_enabled
	if is_instance_valid(_connection_wordmark):
		_connection_wordmark.visible = not compact
	for line in _connection_dividers:
		line.visible = not compact
	_connection_card.add_theme_stylebox_override("panel", UiTheme.framed_style(Color(UiTheme.CLAY, 0.94), UiTheme.GOLD, 14.0 if compact else 28.0))
	_connection_card.get_child(0).add_theme_constant_override("separation", 5 if compact else 10)
	_history_list.custom_minimum_size.y = 40 if compact else 78
	_connect_button.custom_minimum_size.y = 40 if compact else 50
	_feedback.custom_minimum_size.y = 0 if compact else 24

func _on_language_selected(index: int) -> void:
	if index < 0 or index > 1:
		return
	_audio.play("click")
	var language: String = ["en", "cs"][index]
	TranslationServer.set_locale(language)
	var settings := ConfigFile.new()
	settings.load(_settings_path)
	settings.set_value("interface", "language", language)
	if settings.save(_settings_path) != OK:
		_set_feedback("Could not save language preference")
	_update_translations()
	_sync_flag()

## The flag a player shows: none unless they chose to, otherwise that of their language.
func _desired_flag() -> Variant:
	if not _share_flag:
		return null
	return "CZ" if TranslationServer.get_locale() == "cs" else "GB"

func _on_share_flag_toggled(enabled: bool) -> void:
	_share_flag = enabled
	_audio.play("click")
	var settings := ConfigFile.new()
	settings.load(_settings_path)
	settings.set_value("interface", "share_flag", enabled)
	if settings.save(_settings_path) != OK:
		_set_feedback("Could not save language preference")
	_sync_flag()

## Tells the server which flag to show, when it differs from the one it has (opt-in only).
func _sync_flag() -> void:
	if _session == null or _session.token().is_empty() or _session.busy or _player_profile.is_empty():
		return
	if _player_profile.get("flag") == _desired_flag():
		return
	_session.set_flag(_desired_flag())

func _on_sound_toggled(enabled: bool) -> void:
	_audio.set_enabled(enabled)
	_environment.creature_sounds = enabled
	_area_music.enabled = enabled
	_dialogue.set_music_enabled(enabled)
	_dialogue.set_voice_enabled(enabled)
	if _tablet != null:
		_tablet.set_voice_enabled(enabled)
	_audio.play("click")
	var settings := ConfigFile.new()
	settings.load(_settings_path)
	settings.set_value("audio", "interface_sounds", enabled)
	if settings.save(_settings_path) != OK:
		_set_feedback("Could not save sound preference")

func _on_disconnect_pressed() -> void:
	_audio.play("back")
	_disconnect_server()

## ESC menu: leave the world and open the connection screen to pick another server.
func _go_to_main_menu() -> void:
	_escape_menu.close()
	_audio.play("back")
	_controls.release_mouse()
	_disconnect_server()
	_connection_panel.show()
	_fit_connection_panel()
	UiKit.open_animated(_connection_card)
	_history.probe_all()

const CREDENTIALS := preload("res://scripts/credential_store.gd")
## The password of the sign-in in flight, kept only until the server answers, to store it in the system keyring.
var _pending_password := ""
var _pending_remember := false

func _on_credentials_submitted(nickname: String, password: String, character: String, create: bool) -> void:
	_pending_password = password
	_pending_remember = _creator.remember_check.visible and _creator.remember_check.button_pressed
	if CREDENTIALS.available():
		var settings := ConfigFile.new()
		settings.load(_settings_path)
		settings.set_value("player", "remember_password", _pending_remember)
		if settings.save(_settings_path) != OK:
			_set_feedback("Could not save player preference")
	_session.submit(nickname, password, character, create)

## After a successful sign-in: keeps the password in the keyring when asked to, forgets it otherwise.
func _remember_password(nickname: String) -> void:
	if _pending_remember:
		if not CREDENTIALS.store(_session.server_url, nickname, _pending_password):
			_set_feedback("Could not save the password")
	else:
		CREDENTIALS.forget(_session.server_url, nickname)
	_pending_password = ""
	_pending_remember = false

func _open_player() -> void:
	if _connected_world.is_empty():
		_set_feedback("Connect to a server first")
		return
	_audio.play("click")
	var settings := ConfigFile.new()
	settings.load(_settings_path)
	var nickname: Variant = settings.get_value("player", "nickname", "")
	var character: Variant = settings.get_value("player", "character", preload("res://scripts/character_catalog.gd").DEFAULT_CHARACTER)
	var remembered := CREDENTIALS.lookup(_session.server_url, nickname) if nickname is String else ""
	var remember: bool = settings.get_value("player", "remember_password", true) == true
	_creator.show_setup(nickname if nickname is String else "", character if character is String else "", nickname == "", remembered, remember)
	_startup_pending = false

func _new_character() -> void:
	_survival.hide()
	_crafting.hide()
	_creator.show_setup("", preload("res://scripts/character_catalog.gd").NEW_CHARACTER_DEFAULT, true)

func _on_player_stats(stats: Dictionary) -> void:
	if _player_profile.is_empty():
		return
	var profile := _player_profile.duplicate(true)
	profile.stats = stats
	_on_player_profile(profile)

func _on_player_profile(profile: Dictionary) -> void:
	if _drinking and not profile.is_empty():
		_drinking = false
		_toast.show_toast(tr("You drink fresh water"))
		_audio.play("confirmation")
	if profile.is_empty():
		_environment.auth_token = ""
		_set_render_origin(Vector3.ZERO)
		_controls.stop()
		_control_settings.hide()
		_connection_panel.show()
		_surface_direction = Vector3.ZERO
		_environment.show_region(Vector3.ZERO)
		_approach_elapsed = 0.0
		_settle_elapsed = -1.0
		_sky.set_altitude(PLANET_RADIUS * 2000.0)
		var signed_out := not _player_profile.is_empty()
		_player_profile = {}
		if is_instance_valid(_sign_out_button):
			_sign_out_button.disabled = true
		_hud.clear_player()
		_survival.set_profile({})
		_crafting.set_profile({})
		_social.stop()
		_trading.stop()
		_placed.stop()
		_magic.stop()
		_achievements.stop()
		_achievements_panel.hide()
		if is_instance_valid(_love):
			_love.stop()
		_trade_panel.hide()
		_remote_players.stop()
		_story.stop()
		_dialogue.close()
		_quest_log.hide()
		_character_panel.hide()
		_quest_indicator.set_quests([])
		if _tablet != null:
			_tablet.hide()
		_quest_stages = {}
		_quests_baseline = false
		_pending_prologue = {}
		_landing_prologue = false
		_chat.clear()
		_friends.hide()
		if signed_out and not _connected_world.is_empty() and not _session.server_url.is_empty():
			_open_player()
		return
	if not _hud.set_player(profile):
		_session.configure(_server_url)
		_on_player_failed("Invalid player profile")
		return
	var was_empty := _player_profile.is_empty()
	var identity_changed: bool = was_empty or profile.get("life", {}).get("uuid", "") != _player_profile.get("life", {}).get("uuid", "") or profile.username != _player_profile.username
	var playable_changed: bool = was_empty or profile.character != _player_profile.character or str(profile.get("story_model", "")) != str(_player_profile.get("story_model", ""))
	var previous_metres := _player_metres
	var previous_level := 0
	if not was_empty and profile.get("life", {}).get("uuid", "") == _player_profile.get("life", {}).get("uuid", ""):
		previous_level = int(_player_profile.get("stats", {}).get("level", 0))
	_player_profile = profile.duplicate(true)
	_character_panel.set_profile(_player_profile)
	_environment.auth_token = _session.token()
	_controls.set_sitting(profile.get("sitting") == true)
	var in_hand: Variant = profile.get("equipment", {}).get("hand")
	_controls.set_held(in_hand if in_hand is String else "")
	_story.player_name = str(profile.get("username", ""))
	_remember_position(profile.get("position"))
	# Story teleport / quest checkpoint: snap the avatar when the server moved us far.
	var teleported := not was_empty and previous_metres != Vector3.ZERO and _player_metres != Vector3.ZERO and previous_metres.distance_to(_player_metres) > 200.0
	if teleported and _controls.active:
		_controls.stop()
		_start_approach(profile.get("position"))
		_environment.refresh_objects()
		_story.load_quests()
		_toast.show_toast(tr("The road carries you onward"), 3.5)
		_audio.play("confirmation")
	if previous_level > 0 and int(profile.get("stats", {}).get("level", 0)) > previous_level:
		_toast.show_toast(tr("Level %s reached!") % int(profile.stats.level), 4.0)
		_audio.play("fanfare")
		_controls.glow(10.0)
	_survival.set_profile(profile)
	_crafting.set_profile(profile)
	_sync_flag()
	if not _pending_tool.is_empty() and profile.get("equipment", {}).get("hand") == _pending_tool:
		_pending_tool = ""
		_work_with_tool()
	_sign_out_button.disabled = false
	if not _social.is_running() and not _session.token().is_empty():
		_social.start(_session.server_url, _session.token())
	_trade_panel.set_profile(profile)
	if not _trading.is_running() and not _session.token().is_empty():
		_trading.start(_session.server_url, _session.token())
	if not _placed.is_running() and not _session.token().is_empty():
		_placed.start(_session.server_url, _session.token())
	if not _magic.is_running() and not _session.token().is_empty():
		_magic.start(_session.server_url, _session.token())
	if not _achievements.is_running() and not _session.token().is_empty():
		_achievements.start(_session.server_url, _session.token())
	if is_instance_valid(_love) and not _love.is_running() and not _session.token().is_empty():
		_love.start(_session.server_url, _session.token())
	if not _remote_players.is_running() and not _session.token().is_empty():
		_remote_players.start(_session.server_url, _session.token(), str(profile.get("username", "")))
	if not _story.is_running() and not _session.token().is_empty():
		# Auto-start quests arrive on the first poll; hold the tablet until landing settle.
		if was_empty or identity_changed:
			_landing_prologue = true
		_story.start_session(_session.server_url, _session.token())
		_sky_ships.refresh()
	if playable_changed:
		_apply_story_playable(profile)
	if not identity_changed:
		if playable_changed:
			var settings := ConfigFile.new()
			settings.load(_settings_path)
			settings.set_value("player", "character", profile.character)
			settings.save(_settings_path)
			_creator.set_selection(profile.character)
			_toast.show_toast(tr("Your story continues in another body"), 4.0)
			_audio.play("confirmation")
		return
	_set_render_origin(Vector3.ZERO)
	_controls.stop()
	if not _start_approach(profile.get("position")):
		_surface_direction = Vector3.ZERO
		_approach_elapsed = 0.0
		_settle_elapsed = -1.0
		_landing_prologue = false
		_sky.set_altitude(PLANET_RADIUS * 2000.0)
		_connection_panel.show()
		_set_feedback("Player position unavailable")
		_flush_pending_prologue()
	else:
		_connection_panel.hide()
		_set_feedback("")
	var settings := ConfigFile.new()
	settings.load(_settings_path)
	settings.set_value("player", "nickname", profile.username)
	settings.set_value("player", "character", profile.character)
	if settings.save(_settings_path) != OK:
		_set_feedback("Could not save player preference")
	if not _pending_password.is_empty():
		_remember_password(profile.username)
	_creator.set_selection(profile.character)
	_creator.password_input.clear()
	_creator.hide()
	_audio.play("confirmation")

func _on_player_failed(message: String) -> void:
	_pending_password = ""
	_pending_remember = false
	_drinking = false
	if _controls.active and not _game_ui_open():
		_toast.show_toast(tr(message))
	_creator.set_feedback(message)
	_set_feedback(message)
	if message == "Surface objects unavailable":
		_environment.objects_loaded = false
	if message in ["Movement unavailable", "Surface objects unavailable"]:
		_connection_panel.show()
		_controls.release_mouse()

func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_update_translations()
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT and is_instance_valid(_controls):
		_controls.release_mouse()

func _translated(message: String, arguments: Array) -> String:
	return tr(message) if arguments.is_empty() else tr(message) % arguments

func _update_translations() -> void:
	if not is_instance_valid(_feedback):
		return
	_language_label.text = tr("Language")
	_flag_check.text = tr("Show my flag to other players")
	_flag_check.tooltip_text = tr("Only a picture next to your name; the game is translated by your own language choice.")
	_address_label.text = tr("Server")
	_connection_close.tooltip_text = tr("Close")
	_connect_button.text = tr("Connect")
	_disconnect_button.text = tr("Disconnect")
	_player_button.text = tr("Player")
	_sign_out_button.text = tr("Sign out")
	_history_test_button.text = tr("Test servers")
	_history_forget_button.text = tr("Forget server")
	_history_list.tooltip_text = tr("Servers you connected to")
	_refresh_history_list()
	_language_option.select(1 if TranslationServer.get_locale() == "cs" else 0)
	_server_input.tooltip_text = tr("Server URL")
	_language_option.tooltip_text = tr("Language")
	var arguments := _status_args
	if not _status_reason_key.is_empty():
		arguments = [_translated(_status_reason_key, _status_reason_args)]
	_status.text = _translated(_status_key, arguments)
	_feedback.text = tr(_feedback_key) if not _feedback_key.is_empty() else ""

func _set_status(message: String, arguments: Array = []) -> void:
	_status_key = message
	_status_args = arguments
	_status_reason_key = ""
	_status_reason_args = []
	_update_translations()

func _set_feedback(message: String) -> void:
	if not message.is_empty() and message != _feedback_key:
		_audio.play("error")
	_feedback_key = message
	_update_translations()

## The `--server=URL` (or `--server URL`) user argument, an empty string when absent. User arguments follow `--` on the
## command line; the value is normalized the same way as every other source.
## The address a new install connects to when nothing else has been chosen: the server of the release (see
## `RELEASE_SERVER_FILE`), else the local development server. The saved setting, `ISHTARIA_SERVER_URL` and `--server=` all win over it.
static func default_server_url() -> String:
	if FileAccess.file_exists(RELEASE_SERVER_FILE):
		var bundled := _normalize_server_url(FileAccess.get_file_as_string(RELEASE_SERVER_FILE))
		if not bundled.is_empty():
			return bundled
	return DEFAULT_SERVER_URL

static func server_url_from_arguments() -> String:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg := args[index]
		if arg == "--server" and index + 1 < args.size():
			var normalized := _normalize_server_url(args[index + 1])
			if not normalized.is_empty():
				return normalized
			index += 2
			continue
		if arg.begins_with("--server="):
			var normalized := _normalize_server_url(arg.trim_prefix("--server="))
			if not normalized.is_empty():
				return normalized
		index += 1
		continue
		index += 1
	return ""

## The `ishtaria://` deep link a browser passes to the installed client through the OS (the Open the app
## button of the web portal): `ishtaria://play` only starts the game, `ishtaria://play?server=<URL>`
## (the address percent-encoded the way browsers encode a query value) opens that world, like `--server=URL`.
## Only http(s) addresses survive `_normalize_server_url`, like every other source.
static func deep_link_server(link: String) -> String:
	if not link.begins_with("ishtaria://"):
		return ""
	var query := link.get_slice("?", 1)
	if query.is_empty():
		return ""
	for pair in query.split("&"):
		if not pair.begins_with("server="):
			continue
		var address := pair.trim_prefix("server=").uri_decode()
		if not address.is_empty():
			return _normalize_server_url(address)
	return ""

## The deep link arrives as a plain positional argument (xdg-open and browsers append the URL, not
## after `--`), so every command-line argument is offered to [method deep_link_server].
static func server_url_from_deep_link() -> String:
	for argument in OS.get_cmdline_args():
		var address := deep_link_server(argument)
		if not address.is_empty():
			return address
	return ""

## The server address the page of the web client asks for (`?server=`): an absolute address as it is, a path (`/server`) on the origin
## of the page, anything else (empty, a scheme other than http or https, a protocol-relative `//host`) nothing.
static func web_server_address(parameter: String, origin: String) -> String:
	var value := parameter.strip_edges()
	if value.is_empty() or value.length() > 200:
		return ""
	if value.begins_with("/") and not value.begins_with("//") and origin.begins_with("http"):
		return origin.trim_suffix("/") + value
	if value.begins_with("http://") or value.begins_with("https://"):
		return value
	return ""

static func _normalize_server_url(address: String) -> String:
	var url := address.strip_edges().trim_suffix("/")
	if url.is_empty():
		return ""
	if not url.contains("://"):
		url = "http://" + url
	var pattern := RegEx.new()
	pattern.compile("^https?://(\\[[0-9a-fA-F:]+\\]|[a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?)(?::([0-9]{1,5}))?(/[^\\s?#]*)?$")
	var matched := pattern.search(url)
	if matched == null:
		return ""
	var host := matched.get_string(1)
	if host.begins_with("["):
		var ipv6 := host.trim_prefix("[").trim_suffix("]")
		var groups := ipv6.split(":", false)
		if not ipv6.is_valid_ip_address() or ipv6.contains(":::") or ipv6.count("::") > 1:
			return ""
		if (ipv6.begins_with(":") and not ipv6.begins_with("::")) or (ipv6.ends_with(":") and not ipv6.ends_with("::")):
			return ""
		if (ipv6.contains("::") and groups.size() >= 8) or (not ipv6.contains("::") and groups.size() != 8):
			return ""
		for group in groups:
			if group.length() > 4:
				return ""
	var port := matched.get_string(2)
	if not port.is_empty() and (port.to_int() < 1 or port.to_int() > 65535):
		return ""
	return url

func _on_server_submitted(_text: String) -> void:
	_connect_server()

func _connect_server(save_address := true) -> void:
	if save_address:
		_audio.play("click")
	var url := _normalize_server_url(_server_input.text)
	if url.is_empty():
		_set_feedback("Invalid server address")
		return
	_set_feedback("")
	_disconnect_server()
	_server_url = url
	_session.configure(url)
	_server_input.text = url
	_connection_enabled = true
	_disconnect_button.disabled = false
	_set_status("Connecting to %s", [_server_url])
	_request = HTTPRequest.new()
	_request.timeout = 4.0
	_request.request_completed.connect(_on_world_received.bind(_connection_generation))
	add_child(_request)
	if save_address:
		var settings := ConfigFile.new()
		settings.load(_settings_path)
		settings.set_value("connection", "server_url", _server_url)
		if settings.save(_settings_path) != OK:
			_set_feedback("Could not save server address")
	_refresh_world()

func _toggle_connection_panel() -> void:
	_connection_panel.visible = not _connection_panel.visible
	if _connection_panel.visible:
		_fit_connection_panel()
		UiKit.open_animated(_connection_card)
		_history.probe_all()
	else:
		_history.cancel()

func _history_label(entry: Dictionary) -> String:
	var name: String = entry.server_name if not entry.server_name.is_empty() else entry.url
	var result: Dictionary = _history.result_for(entry.url)
	var state: String = result.get("state", "")
	var parts: Array[String] = [name]
	match state:
		"online":
			parts.append(tr("%d ms") % int(roundf(result.latency_ms)))
		"unreachable":
			parts.append(tr("unreachable"))
		"changed":
			parts.append(tr("different world"))
		"incompatible":
			parts.append(tr("incompatible"))
	if _history.is_unencrypted(entry.url):
		parts.append(tr("unencrypted"))
	return " · ".join(parts)

func _refresh_history_list() -> void:
	if not is_instance_valid(_history_list):
		return
	var selected := ""
	var chosen := _history_list.get_selected_items()
	if not chosen.is_empty():
		selected = _history_list.get_item_metadata(chosen[0])
	_history_list.clear()
	for entry in _history.entries:
		var index: int = _history_list.add_item(_history_label(entry))
		_history_list.set_item_metadata(index, entry.url)
		_history_list.set_item_tooltip(index, entry.url)
		if entry.url == selected:
			_history_list.select(index)
	_history_forget_button.disabled = _history_list.get_selected_items().is_empty()
	_history_test_button.disabled = _history.entries.is_empty()

func _on_history_selected(index: int) -> void:
	_audio.play("click")
	_server_input.text = _history_list.get_item_metadata(index)
	_history_forget_button.disabled = false

## The connection window's requests: the world of the server, the probes of the history, signing out.
func _connection_in_flight() -> bool:
	return _request_pending or _history.is_probing() or _session.busy

func _sync_connection_pending(_value: bool = false) -> void:
	_connection_pending.set_busy(_connection_in_flight())

func _on_history_test_pressed() -> void:
	_audio.play("click")
	_history.probe_all()

func _on_history_forget_pressed() -> void:
	var chosen := _history_list.get_selected_items()
	if chosen.is_empty():
		return
	_audio.play("click")
	_history.forget(_history_list.get_item_metadata(chosen[0]))

func _disconnect_server() -> void:
	if is_instance_valid(_environment_request):
		_environment_request.cancel_request()
		_environment_request.queue_free()
	_environment_request = null
	_world_metadata.clear()
	_sky.clear_solar()
	_environment.clear_world()
	if is_instance_valid(_terrain_request):
		_terrain_request.cancel_request()
		_terrain_request.queue_free()
	_terrain_request = null
	_terrain_loaded = false
	_terrain_material.set_shader_parameter("has_heightmap", false)
	_water_material.set_shader_parameter("has_heightmap", false)
	get_node("Ocean").hide()
	_connected_world = ""
	_startup_pending = true
	_creator.password_input.clear()
	_creator.hide()
	_player_button.disabled = true
	_session.configure("")
	_hud.clear_player()
	_connection_generation += 1
	_connection_enabled = false
	_settlements = []
	_settlements_at = Vector3.ZERO
	_reconnect.stop()
	if is_instance_valid(_request):
		_request.cancel_request()
		_request.queue_free()
	_request = null
	_request_pending = false
	_connected_world = ""
	_disconnect_button.disabled = true
	_system_messages.apply([])
	_disk_cover.dismiss()
	_loading.forget()
	_loading.hide_progress()
	_set_status("Disconnected")

func _refresh_world() -> void:
	if not _connection_enabled or _request_pending:
		return
	_request_pending = true
	var error := _request.request(_server_url + "/world")
	if error != OK:
		_request_pending = false
		_show_disconnected("request error %s", [error])

## Last diagnostic written to stdout; the reconnect timer repeats the same failure, so it is printed once
## until something else happens (a successful connection clears it).
var _last_disconnect_report := ""

## Writes the (untranslated) reason of a failed connection to stdout so it can be copied for diagnostics.
## `detail` is what the server sent that was rejected (e.g. the atmosphere document); it is printed as JSON.
func _report_disconnected(reason: String, arguments: Array, detail: Variant) -> void:
	var text := reason % arguments if not arguments.is_empty() else reason
	var line := "[ishtaria] Server unavailable (%s) | server %s" % [text, _server_url]
	if detail != null:
		line += " | received: " + JSON.stringify(detail)
	if line == _last_disconnect_report:
		return
	_last_disconnect_report = line
	print(line)

func _show_disconnected(reason: String, arguments: Array = [], detail: Variant = null) -> void:
	_report_disconnected(reason, arguments, detail)
	_status_key = "Server unavailable (%s)"
	_status_args = []
	_status_reason_key = reason
	_status_reason_args = arguments
	_update_translations()
	_connected_world = ""
	_system_messages.server_unreachable()
	if _connection_enabled:
		_reconnect.start()

func _on_world_received(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray, generation: int) -> void:
	if generation != _connection_generation or not _connection_enabled:
		return
	_request_pending = false
	_sync_connection_pending()
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		_show_disconnected("network %s / HTTP %s", [result, response_code])
		return
	var json := JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK or not json.data is Dictionary:
		_show_disconnected("invalid response")
		return
	var world: Dictionary = json.data
	if not world.get("server_name") is String or not world.get("ruleset") is String:
		_show_disconnected("invalid world identity")
		return
	var server_version_val: Variant = world.get("server_version", world.get("version"))
	if not server_version_val is String or String(server_version_val).strip_edges().is_empty():
		_show_disconnected("missing server version")
		return
	var server_version: String = String(server_version_val).strip_edges()
	if not is_server_version_compatible(server_version):
		_show_disconnected("server version %s is incompatible (minimum %s)", [server_version, MIN_SERVER_VERSION])
		return
	# A server that announces a minimum client version (older servers do not) gets only clients that meet it.
	var min_client: Variant = world.get("min_client_version")
	if min_client is String and preload("res://scripts/server_history.gd").compare_versions(client_version(), min_client) == -1:
		_show_disconnected("client version %s is too old (server requires %s): update the client", [client_version(), min_client])
		return
	if not _sky.apply_atmosphere(world.get("atmosphere", {})):
		_show_disconnected("invalid atmosphere", [], {"atmosphere": world.get("atmosphere", {})})
		return
	if world.has("solar") and not _sky.apply_solar(world.solar):
		_show_disconnected("invalid atmosphere", [], {"solar": world.solar})
		return
	_last_disconnect_report = ""
	if not world.has("solar"):
		_sky.clear_solar()
	_system_messages.apply(world.get("messages", []))
	_set_status("%s | %s | seed %s", [world.server_name, world.ruleset, world.get("seed", "-")])
	_world_metadata = world.duplicate(true)
	GroundLayers.apply(_terrain_material, GroundLayers.table_for(_disk_ground(world), _disk_ground_layers(world)))
	var given: Array = DISK_PLAYER_MODEL.announced(world.get("datadisks", []))
	_player_model.use(_server_url, given[0], given[1], given[2])
	_life_ordinal.use(_server_url, world.get("datadisks", []))
	_creator.lock_character(_disk_player_character(world))
	_request_rivers(world)
	_load_terrain(world)
	if _terrain_loaded:
		_load_environment()
	_player_button.disabled = false
	_reconnect.start()
	if _connected_world != world.server_name:
		_audio.play("confirmation")
		_connected_world = world.server_name
		_disk_cover.present(_server_url, world.get("datadisks", []))
		_loading.use(_server_url, world.get("datadisks", []))
		_area_music.set_ambient(world.get("datadisks", []))
		if _history.record_connection(_server_url, world) != OK:
			_set_feedback("Could not save server history")
		print("Connected to Ishtaria server %s (version %s): world %s, ruleset %s, seed %s" % [_server_url, server_version, world.server_name, world.ruleset, world.get("seed", "-")])
	if _startup_pending and _player_profile.is_empty():
		_open_player()

## The camera has arrived above the landing site and waits for the world: the bar shows how far the things it needs
## are (terrain strip, environment, scenery, avatar, landscape patches, the local ground), weighted by the time each
## takes (`loading_progress.gd`); the strip counts by the bytes already received.
func _show_loading_progress() -> void:
	var strip := 0.0
	if _terrain_loaded:
		strip = 1.0
	elif is_instance_valid(_terrain_request) and _terrain_request.get_body_size() > 0:
		strip = float(_terrain_request.get_downloaded_bytes()) / float(_terrain_request.get_body_size())
	var ready: bool = not _environment.environment.is_empty()
	# The phase the bar waits on, said in the caption: the first thing still missing.
	var step := ""
	if strip < 1.0:
		step = "terrain"
	elif not ready:
		step = "environment"
	elif not _environment.objects_loaded:
		step = "city"
	elif _environment.is_detail_pending():
		step = "textures"
	elif not is_instance_valid(_controls.avatar):
		step = "character"
	_loading.show_step(step)
	# From the moment the planet is drawn until the world is ready; when that is quick, the bar only runs through.
	if step.is_empty():
		_loading.finish()
		return
	var parts := {
		"strip": strip,
		"environment": 1.0 if ready else 0.0,
		"city": 1.0 if _environment.objects_loaded else 0.9 * _environment.art_fraction(),
		"character": 1.0 if is_instance_valid(_controls.avatar) else 0.0,
		"patches": _environment.patch_fraction() if _environment.objects_loaded else 0.0,
		"ground": _environment.detail_fraction() if ready else 0.0,
	}
	_loading.show_progress(_loading_progress.advance(parts, _environment.detail_generation(), get_process_delta_time()))

## The model of the players arrived (or was withdrawn): everything that draws one is drawn again.
func _on_player_model_changed() -> void:
	_creator.refresh_model()
	_controls.reload_avatar()
	_remote_players.refresh_models()

## Pack look and optional datadisk model from the profile (story `set_playable`, or world default).
func _apply_story_playable(profile: Dictionary) -> void:
	var character: String = str(profile.get("character", ""))
	if character.is_empty() or not preload("res://scripts/character_catalog.gd").is_valid(character):
		return
	var model_url: String = str(profile.get("story_model", ""))
	if not model_url.is_empty() and preload("res://scripts/story_client.gd").valid_media_url(model_url):
		_player_model.use(_server_url, character, model_url, 0.0)
	else:
		var given: Array = DISK_PLAYER_MODEL.announced(_world_metadata.get("datadisks", []))
		if given[0] == character and not str(given[1]).is_empty():
			_player_model.use(_server_url, given[0], given[1], float(given[2]))
		else:
			_player_model.use(_server_url, "", "", 0.0)
	if _controls.active:
		_controls.swap_character(character)
	# When the disk model arrives, `_on_player_model_changed` redraws the avatar.

## The character a datadisk of the world gives every new player; the first disk that says so wins,
## as on the server. Empty when players choose their own look.
func _disk_player_character(world: Dictionary) -> String:
	for disk: Variant in world.get("datadisks", []):
		if disk is Dictionary and disk.get("player_character") is String:
			return disk.player_character
	return ""

## The ground set a datadisk of the world asks for (`ground` of its manifest); the first disk that names a set
## the client knows wins. Empty for the default ground.
func _disk_ground(world: Dictionary) -> String:
	for disk: Variant in world.get("datadisks", []):
		if disk is Dictionary and disk.get("ground") is String and disk.ground in ["alluvial"]:
			return disk.ground
	return ""

## The ground layers a datadisk names per biome (`ground_layers` of its manifest); the first disk that has them wins.
func _disk_ground_layers(world: Dictionary) -> Variant:
	for disk: Variant in world.get("datadisks", []):
		if disk is Dictionary and disk.get("ground_layers") is Dictionary:
			return disk.ground_layers
	return null

func _load_terrain(world: Dictionary) -> void:
	var size: Variant = world.get("face_size")
	if _terrain_loaded or is_instance_valid(_terrain_request) or not (size is int or size is float):
		return
	if size < 1 or size > 1024 or float(size) != floorf(float(size)):
		return
	_terrain_request = HTTPRequest.new()
	# The 16-bit strip of a face-1024 world is about 12.6 MB; the datadisk cover shows the progress.
	_terrain_request.timeout = 180.0
	_terrain_request.max_redirects = 0
	_terrain_request.body_size_limit = 16 * 1024 * 1024
	_terrain_request.request_completed.connect(_on_terrain_received.bind(_connection_generation, int(size)))
	add_child(_terrain_request)
	if _terrain_request.request(_server_url + "/world/heightmap") != OK:
		_terrain_request.queue_free()
		_terrain_request = null

func _on_terrain_received(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, generation: int, face_size: int) -> void:
	if generation != _connection_generation or not _connection_enabled:
		return
	if is_instance_valid(_terrain_request):
		_terrain_request.queue_free()
	_terrain_request = null
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var metres: PackedFloat32Array = _environment.parse_strip(body, face_size)
	if metres.is_empty():
		return
	# The planet shader reads a normalised height: -8000 m is 0, +8000 m is 1.
	var shader_values := PackedFloat32Array()
	shader_values.resize(metres.size())
	for index in metres.size():
		shader_values[index] = clampf((metres[index] + 8000.0) / 16000.0, 0.0, 1.0)
	var image := Image.create_from_data(face_size * 6, face_size, false, Image.FORMAT_RF, shader_values.to_byte_array())
	var texture := ImageTexture.create_from_image(image)
	for material in [_terrain_material, _water_material]:
		material.set_shader_parameter("heightmap", texture)
		material.set_shader_parameter("has_heightmap", true)
	_environment.heightmap = metres
	_environment.heightmap_size = face_size
	get_node("Ocean").show()
	_terrain_loaded = true
	_load_environment()

func _load_environment() -> void:
	if is_instance_valid(_environment_request) or not _environment.environment.is_empty():
		return
	if not _world_metadata.get("sha256") is String or not _world_metadata.get("seed") is String:
		return
	_environment_request = HTTPRequest.new()
	_environment_request.timeout = 8.0
	_environment_request.max_redirects = 0
	_environment_request.body_size_limit = 2 * 1024 * 1024
	_environment_request.request_completed.connect(_on_environment_received.bind(_connection_generation, _world_metadata.sha256, _world_metadata.seed))
	add_child(_environment_request)
	if _environment_request.request(_server_url + "/world/environment") != OK:
		_environment_request.queue_free()
		_environment_request = null

func _on_environment_received(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, generation: int, sha256: String, seed: String) -> void:
	if generation != _connection_generation or not _connection_enabled:
		return
	if is_instance_valid(_environment_request):
		_environment_request.queue_free()
	_environment_request = null
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	if _world_metadata.get("sha256") != sha256 or _world_metadata.get("seed") != seed:
		return
	_environment.server_url = _server_url
	_environment.auth_token = _session.token() if _session != null else ""
	if _environment.apply_environment(JSON.parse_string(body.get_string_from_utf8()), sha256, seed):
		_environment.show_region(_surface_direction)

## The rivers a datadisk tells (the Euphrates, the Tigris and their network): a few hundred kilobytes, fetched once per world
## and carved and drawn like the server's. A world without a datadisk has none and asks for nothing.
## What the rivers on screen were fetched for: the connection, the world's own hash and its datadisks. /world is asked again every five
## seconds and the rivers are some 800 KB of JSON that is parsed and checked on the main thread; doing it each time was a freeze of up to
## 150 ms every five seconds. They are fetched again only when this changes, or when the last attempt failed.
var _rivers_key := ""

func _request_rivers(world: Dictionary) -> void:
	if not world.get("datadisks") is Array or world.datadisks.is_empty():
		if is_instance_valid(_rivers_request):
			_rivers_request.cancel_request()
			_rivers_request.queue_free()
		_rivers_request = null
		if _rivers_key != "none":
			_rivers_key = "none"
			_environment.set_disk_rivers([])
		return
	var key := "%d|%s|%d" % [_connection_generation, str(world.get("sha256", "")), str(world.datadisks).hash()]
	if key == _rivers_key:
		return
	if is_instance_valid(_rivers_request):
		_rivers_request.cancel_request()
		_rivers_request.queue_free()
	_rivers_request = null
	_rivers_key = key
	_rivers_request = HTTPRequest.new()
	_rivers_request.timeout = 30.0
	_rivers_request.max_redirects = 0
	_rivers_request.body_size_limit = 8 * 1024 * 1024
	_rivers_request.request_completed.connect(_on_rivers_received.bind(_connection_generation))
	add_child(_rivers_request)
	if _rivers_request.request(_server_url + "/world/rivers") != OK:
		_rivers_request.queue_free()
		_rivers_request = null
		_rivers_key = ""

func _on_rivers_received(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, generation: int) -> void:
	if generation != _connection_generation or not _connection_enabled:
		return
	if is_instance_valid(_rivers_request):
		_rivers_request.queue_free()
	_rivers_request = null
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_rivers_key = ""
		return
	_environment.set_disk_rivers(JSON.parse_string(body.get_string_from_utf8()))

func _start_approach(position: Variant) -> bool:
	if not position is Dictionary:
		return false
	for axis in ["x", "y", "z"]:
		var value: Variant = position.get(axis)
		if not (value is float or value is int) or not is_finite(float(value)) or absf(float(value)) > 1e12:
			return false
	var point := Vector3(position.x, position.y, position.z)
	if point.length_squared() < 1.0:
		return false
	_set_render_origin(Vector3.ZERO)
	_approach_start = _camera.position
	if _approach_start.length_squared() < 1.0:
		_approach_start = Vector3(0.0, 0.3, 1.0) * PLANET_RADIUS * 3.0
	_surface_direction = point.normalized()
	_approach_up = _camera.basis.y
	_approach_rotation = Quaternion(_approach_start.normalized(), _surface_direction)
	_approach_elapsed = 0.0
	_loading_progress.reset()
	_loading.begin()
	_settle_elapsed = -1.0
	_landing_prologue = true
	_environment.prepare_landing([position.x, position.y, position.z])
	_environment.show_region(_surface_direction)
	if not _player_profile.is_empty():
		_controls.start(_player_profile.character, Vector3(position.x / 1000.0, position.y / 1000.0, position.z / 1000.0), position)
	return true

func _remember_position(position: Variant) -> void:
	if position is Dictionary and (position.get("x") is float or position.get("x") is int) and (position.get("y") is float or position.get("y") is int) and (position.get("z") is float or position.get("z") is int):
		_player_metres = Vector3(position.x, position.y, position.z)

func _item_name(id: String) -> String:
	for item: Variant in _player_profile.get("inventory", {}).get("items", []):
		if item is Dictionary and item.get("item_id") == id:
			return tr(item.get("name", id))
	return tr(id.capitalize().replace("_", " "))

## Toast suffix when a piece wore out; plays the break cue and returns whether it broke
## so callers can skip a competing confirmation click.
func _wear_text(reply: Dictionary, id: String) -> String:
	var wear: Variant = reply.get("wear")
	if wear is Dictionary and wear.broken:
		_audio.play("break")
		return "  ·  " + tr("%s broke!") % _item_name(id)
	return ""

func _wear_broke(reply: Dictionary) -> bool:
	var wear: Variant = reply.get("wear")
	return wear is Dictionary and wear.broken

## The left mouse button acts with the item in the dominant hand: a swing of the axe or sword,
## a kick of the pickaxe. Disk combat clips (Box/Kick/Sweep) also work bare-handed on wildlife.
func _primary_action() -> void:
	# Love minigame: left click throws a heart toward where the camera looks.
	if is_instance_valid(_love) and _love.is_active() and _player_metres != Vector3.ZERO:
		var aim: Vector3 = _player_metres + _controls.heading().normalized() * 14.0
		_love_overlay.set_player_metres(_player_metres)
		_love.throw_at(aim)
		_controls.swing()
		_audio.play("click")
		return
	var hand: Variant = _player_profile.get("equipment", {}).get("hand")
	var bare_strike: bool = (not (hand is String)) and _controls.has_combat_clips()
	if (not (hand is String)) and not bare_strike:
		_toast.show_toast(tr("Nothing in hand"), 1.2)
		_audio.play("warning")
		return
	_controls.swing()
	if hand is String and hand == "fishing_rod":
		_placed.fish()
		return
	# Bare hands, sword or axe: story NPCs first (red hostility bar), then wildlife.
	# Harvestables must not block this — the water-hole is full of trees and game.
	var can_strike: bool = bare_strike or hand == "sword" or hand == "axe"
	if _player_metres != Vector3.ZERO and can_strike:
		var npc: Dictionary = _environment.nearest_npc(_player_metres, TALK_REACH_M)
		if not npc.is_empty():
			_session.strike_npc(str(npc.id))
			return
		var animal: Dictionary = _environment.nearest_animal(_player_metres, ANIMAL_REACH_M)
		if not animal.is_empty():
			_session.butcher(animal.id)
			return
		if bare_strike or hand == "sword":
			_toast.show_toast(tr("Nothing to hit"), 1.0)
			_audio.play("warning")
			return
		# Axe with nothing to hit: fall through to harvest / drink.
	_harvest_nearby()

## "Use" in the inventory: put the tool in hand if it is not, then work with it on whatever is in reach.
func _use_tool(item_id: String) -> void:
	_survival.cancel_pending()
	_survival.hide()
	_crafting.hide()
	_controls.capture_mouse()
	if _player_profile.get("equipment", {}).get("hand") == item_id:
		_pending_tool = ""
		_work_with_tool()
	else:
		_pending_tool = item_id
		_session.equip(item_id)

func _work_with_tool() -> void:
	_controls.swing()
	if _player_profile.get("equipment", {}).get("hand") == "fishing_rod":
		_placed.fish()
		return
	_harvest_nearby()

## The right mouse button raises the shield in the other hand while it is held.
func _secondary_action_started() -> void:
	if not _player_profile.get("equipment", {}).get("offhand") is String:
		_toast.show_toast(tr("No shield in hand"), 1.2)
		_audio.play("warning")
		return
	_blocking = true
	_block_renew = 0.0

func _on_blocked(reply: Dictionary) -> void:
	var offhand: Variant = _player_profile.get("equipment", {}).get("offhand")
	var wear: Variant = reply.get("wear")
	if wear is Dictionary and wear.broken:
		_blocking = false
		_audio.play("break")
		_toast.show_toast(tr("%s broke!") % _item_name(str(offhand)), 2.0)
	elif wear is Dictionary:
		_audio.play("click")

## E picks up a dropped pile, opens a memorial, talks to a character, harvests a crop, or gathers / drinks.
func _interact() -> void:
	# Aboard a boat E gets off at the nearest shore; at a boat it boards.
	if not _vehicle_id.is_empty():
		_session.leave_vehicle()
		_audio.play("click")
		return
	var vehicle: Dictionary = _environment.nearest_vehicle(_player_metres, VEHICLE_REACH_M) if _player_metres != Vector3.ZERO else {}
	if not vehicle.is_empty():
		_session.board_vehicle(str(vehicle.id))
		_audio.play("click")
		return
	# Loose packs on the ground come before crops, gathering and dialogue.
	var pile: Dictionary = _environment.nearest_loot(_player_metres, 3.0) if _player_metres != Vector3.ZERO else {}
	if not pile.is_empty():
		_session.pickup_ground(int(pile.id))
		_audio.play("confirmation")
		return
	var memorial: Dictionary = _environment.nearest_memorial(_player_metres, GRAVE_REACH_M) if _player_metres != Vector3.ZERO else {}
	if not memorial.is_empty():
		_controls.release_mouse()
		_session.grave(str(memorial.id))
		_audio.play("click")
		return
	if _player_metres != Vector3.ZERO and not _story.is_running():
		_harvest_nearby()
		return
	var readable: Dictionary = _environment.nearest_readable(_player_metres, READ_REACH_M) if _player_metres != Vector3.ZERO else {}
	if not readable.is_empty():
		_controls.release_mouse()
		_story.read_place(str(readable.id))
		_audio.play("click")
		return
	var npc: Dictionary = _environment.nearest_npc(_player_metres, TALK_REACH_M) if _player_metres != Vector3.ZERO else {}
	if npc.is_empty():
		var crop := _ripe_crop_nearby()
		if not crop.is_empty():
			_placed.harvest(int(crop.id))
			return
		_harvest_nearby()
		return
	_controls.release_mouse()
	# A merchant talks first and the conversation offers a Trade button that opens the shop. One the player has struck
	# (a red health bar) talks without it: the paid apology that ends the grudge is offered in the conversation only.
	var health: Variant = npc.get("health")
	var angry: bool = health is Dictionary and str(health.get("relation", "")) == "foe"
	_dialogue.shop_npc_id = str(npc.id) if npc.get("shop") is String and _trading.is_running() and not angry else ""
	_story.start(npc.id)

## The player read an inscription; an achievement it earns arrives as an event.
func _on_reading_ready(_place_id: String, card: Dictionary) -> void:
	_controls.release_mouse()
	_dialogue.show_reading(card)
	_story.load_quests()

func _on_dialogue_choice(npc_id: String, seq: int, choice: int) -> void:
	# Server injects apology as choice index 65000 on hostile NPCs.
	_pending_apology = choice == 65000
	_story.choose(npc_id, seq, choice)

## The Trade button of the dialogue panel: a merchant opens its shop; an NPC that scooped ground loot offers that.
func _on_npc_trade(npc_id: String) -> void:
	if not _trading.is_running():
		return
	var merchant: bool = _dialogue.shop_npc_id == npc_id
	_dialogue.close()
	var npc: Dictionary = _environment.nearest_npc(_player_metres, TALK_REACH_M * 2.0) if _player_metres != Vector3.ZERO else {}
	if npc.get("id") == npc_id and npc.get("name_key") is String:
		_merchant_name = str(_story.text(npc.name_key))
	else:
		_merchant_name = tr("Trade")
	if merchant:
		_trading.open_shop(npc_id)
		return
	_trading.open_found(npc_id)

func _on_dialogue_changed(reply: Dictionary) -> void:
	_dialogue.show_reply(reply)
	# The character talks to the player: it stands still and turns to them, and goes on afterwards.
	if reply.open:
		_dialogue_npc = reply.npc_id
	_environment.hold_npc(reply.npc_id, reply.open)
	var flourish: Variant = reply.get("flourish")
	if flourish is Array and not flourish.is_empty():
		_play_flourish(reply.npc_id, flourish)
	# Choices can pay or reward gold and items: refresh the HUD and the inventory.
	_session.refresh()
	_story.load_quests()
	if reply.open:
		_controls.release_mouse()
	elif _pending_apology:
		_pending_apology = false
		_environment.set_npc_health(str(reply.npc_id), 100, 100, "friend")
		_refresh_minimap_entities()
		_toast.show_toast(tr("They accept your apology"), 2.5)
		_audio.play("confirmation")
		_environment.refresh_objects()
	else:
		_pending_apology = false

## Story duel / flourish: alternate NPC and player one-shots without dealing damage.
func _play_flourish(npc_id: String, steps: Array) -> void:
	var delay := 0.0
	for step: Variant in steps:
		if not step is Dictionary or not step.get("clip") is String:
			continue
		var actor := str(step.get("actor", "npc"))
		var clip: String = step.clip
		var wait := delay
		get_tree().create_timer(wait).timeout.connect(func() -> void:
			if actor == "player":
				_controls.play_combat(clip)
			else:
				_environment.play_npc_clip(npc_id, clip)
		, CONNECT_ONE_SHOT)
		delay += 0.85

## A new quest or a new stage: a short note on screen; the log shows the details.
## A brand-new quest with an excerpt opens the clay tablet prologue (including auto-start
## on the first poll after sign-in; the server only attaches excerpt at the start stage).
## Final immortality stages open a clay-tablet epilog (win or epic loss).
func _on_quests_changed(quests: Array) -> void:
	_quest_log.set_quests(quests)
	_quest_indicator.set_quests(quests)
	var first_report := not _quests_baseline
	_quests_baseline = true
	for quest: Dictionary in quests:
		var known: bool = _quest_stages.has(quest.quest)
		var previous: Variant = _quest_stages.get(quest.quest)
		if not known and quest.get("excerpt") is Dictionary:
			_offer_quest_prologue(quest)
		elif not first_report and previous != quest.stage:
			if quest.get("final", false) and _immortality_epilog_key(quest) != "":
				_tablet.present_epilog(str(quest.title_key), _immortality_epilog_key(quest))
				_controls.release_mouse()
				_audio.play("confirmation")
			else:
				_toast.show_toast(tr("Quest updated: %s") % _story.text(quest.title_key), 4.0)
				_audio.play("confirmation")
		_quest_stages[quest.quest] = quest.stage

## Opens the clay tablet now, or after the approach settle if the player is still landing.
func _offer_quest_prologue(quest: Dictionary) -> void:
	if _landing_prologue and not _controls.active:
		_pending_prologue = quest
		return
	_show_quest_prologue(quest)

func _show_quest_prologue(quest: Dictionary) -> void:
	if quest.is_empty() or _tablet == null:
		return
	_pending_prologue = {}
	_landing_prologue = false
	_tablet.present(quest)
	_controls.release_mouse()
	_audio.play("confirmation")

func _flush_pending_prologue() -> void:
	_landing_prologue = false
	if _pending_prologue.is_empty():
		return
	_show_quest_prologue(_pending_prologue)

func _immortality_epilog_key(quest: Dictionary) -> String:
	var id := str(quest.get("quest", ""))
	if id.ends_with("the_search_for_immortality"):
		match str(quest.get("stage", "")):
			"eternal_life":
				return "quest.immortality.epilog.eternal"
			"lose_plant":
				return "quest.immortality.epilog.lose"
			_:
				return ""
	if id.ends_with("the_return_to_uruk") and str(quest.get("stage", "")) == "final_reflection":
		return "quest.return_uruk.epilog"
	return ""

func _on_dialogue_closed() -> void:
	if not _dialogue_npc.is_empty():
		_environment.hold_npc(_dialogue_npc, false)
		_dialogue_npc = ""
	_story.leave()
	_session.refresh()

func _on_story_failed(message: String) -> void:
	_pending_apology = false
	_dialogue.about_failed()
	_toast.show_toast(tr(message))

func _on_story_markers_changed(markers: Array) -> void:
	_story_markers = markers
	# The browser build fetches the models of the places the quests lead to before the player gets there.
	var destinations: Array = []
	for marker: Dictionary in markers:
		destinations.append(marker.position)
	_environment.prefetch_places(destinations)
	_refresh_minimap_entities()

## Whether the answer of `/world/settlements` is a list of settlements the map can draw.
static func valid_settlements(data: Variant) -> bool:
	if not data is Array or data.size() > SETTLEMENT_MAX:
		return false
	for entry: Variant in data:
		if not entry is Dictionary or not entry.get("id") is String or not entry.get("name_key") is String:
			return false
		if not entry.get("position") is Array or entry.position.size() != 3:
			return false
		for axis: Variant in entry.position:
			if not (axis is float or axis is int) or not is_finite(float(axis)) or absf(float(axis)) > 1e12:
				return false
	return true

## Asks the server for the settlements around the player, again once they have walked far enough from where it was last asked.
func _poll_settlements(delta: float) -> void:
	_settlement_poll += delta
	if _settlement_poll < 2.0 or _player_metres == Vector3.ZERO or is_instance_valid(_settlements_request):
		return
	_settlement_poll = 0.0
	if _settlements_at != Vector3.ZERO and _settlements_at.distance_to(_player_metres) < SETTLEMENT_REFRESH_M:
		return
	_settlements_request = HTTPRequest.new()
	_settlements_request.timeout = 60.0
	_settlements_request.max_redirects = 0
	_settlements_request.body_size_limit = 64 * 1024
	_settlements_request.request_completed.connect(_on_settlements.bind(_connection_generation, _player_metres))
	add_child(_settlements_request)
	var query := "?x=%s&y=%s&z=%s" % [str(_player_metres.x), str(_player_metres.y), str(_player_metres.z)]
	if _settlements_request.request(_server_url + "/world/settlements" + query) != OK:
		_settlements_request.queue_free()
		_settlements_request = null

func _on_settlements(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, generation: int, at: Vector3) -> void:
	if is_instance_valid(_settlements_request):
		_settlements_request.queue_free()
	_settlements_request = null
	if generation != _connection_generation or not _connection_enabled:
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		return
	var data: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not valid_settlements(data):
		return
	_settlements_at = at
	_settlements = data
	_refresh_minimap_entities()

func _refresh_minimap_entities() -> void:
	_update_minimap_entities(_story_markers)

func _refresh_minimap_props() -> void:
	if _minimap != null:
		_minimap.set_props(_environment.map_props())

func _refresh_minimap_water() -> void:
	if _minimap != null:
		_minimap.set_water_map(_environment.water_map)
		_minimap.set_patch_map(_environment.patch_map)

func _update_minimap_entities(markers: Array) -> void:
	# Collect entities from NPCs, other players, pickups and quest markers.
	var entities: Array[Dictionary] = []
	
	# Add NPCs from environment: red foe, green escorted friend, grey otherwise.
	if _environment != null and _environment.get("_npc_entries") is Array:
		var npcs: Array = _environment.get("_npc_entries")
		for npc in npcs:
			if npc is Dictionary:
				var position: Variant = npc.get("position")
				if position is Array and position.size() == 3:
					var npc_name: String = _story.text(npc.get("name_key", "")) if _story != null else npc.get("name_key", "")
					var npc_id: String = npc.get("id", "npc_" + str(entities.size()))
					var health: Variant = npc.get("health")
					var relation := str(health.get("relation", "")) if health is Dictionary else ""
					var kind := "neutral"
					if relation == "foe":
						kind = "hostile"
					elif relation == "friend":
						kind = "friendly"
					entities.append({
						"id": npc_id,
						"name": npc_name,
						"kind": kind,
						"position": Vector3(float(position[0]), float(position[1]), float(position[2])),
						"is_quest": false
					})

	# Other players nearby: no PvP, shown as neutral (grey) like townsfolk.
	if _remote_players != null:
		for player_name: Variant in _remote_players.names():
			if not player_name is String:
				continue
			var at: Vector3 = _remote_players.position_of(player_name)
			if at == Vector3.ZERO:
				continue
			entities.append({
				"id": "player:" + player_name,
				"name": player_name,
				"kind": "neutral",
				"position": at,
				"is_quest": false
			})

	# Ground loot and the player's own placed things (snare, campfire, …) as white dots.
	if _environment != null:
		var own_name := str(_player_profile.get("username", ""))
		for loot: Variant in _environment.get("_loot_entries"):
			if not loot is Dictionary:
				continue
			entities.append({
				"id": "loot:%s" % int(loot.id),
				"name": "",
				"kind": "pickup",
				"position": Vector3(float(loot.position_x), float(loot.position_y), float(loot.position_z)),
				"is_quest": false
			})
		for placed: Variant in _environment.get("_placed_entries"):
			if not placed is Dictionary or not placed.get("position") is Array or placed.position.size() != 3:
				continue
			if own_name.is_empty() or str(placed.get("owner", "")) != own_name:
				continue
			entities.append({
				"id": "placed:%s" % int(placed.id),
				"name": "",
				"kind": "pickup",
				"position": Vector3(float(placed.position[0]), float(placed.position[1]), float(placed.position[2])),
				"is_quest": false
			})
	
	# Add story markers (quest places)
	for marker in markers:
		if marker is Dictionary:
			var position: Variant = marker.get("position")
			if position is Array and position.size() == 3:
				var marker_name: String = _story.text(marker.get("name_key", "")) if _story != null else marker.get("name_key", "")
				var marker_id: String = marker.get("id", "marker_" + str(entities.size()))
				var marker_kind: String = marker.get("kind", "quest")
				# Every place a quest points to is a goal of the minimap; a place known from a quest that has
				# moved on is only drawn where it lies.
				var is_quest_marker: bool = marker.get("known") != true
				entities.append({
					"id": marker_id,
					"name": marker_name,
					"kind": marker_kind,
					"position": Vector3(float(position[0]), float(position[1]), float(position[2])),
					"is_quest": is_quest_marker
				})
	
	# The settlements around, unless a quest marker already names the place.
	var named: Dictionary = {}
	for entity: Dictionary in entities:
		named[entity.id] = true
	for settlement: Dictionary in _settlements:
		if named.has(settlement.id):
			continue
		var at: Array = settlement.position
		entities.append({
			"id": settlement.id,
			"name": _story.text(settlement.name_key) if _story != null else settlement.name_key,
			"kind": "place",
			"position": Vector3(float(at[0]), float(at[1]), float(at[2])),
			"is_quest": false
		})

	if _minimap != null:
		_minimap.set_entities(entities)

func _harvest_nearby() -> void:
	if _player_metres == Vector3.ZERO or _session.busy:
		return
	if _controls.sitting:
		_session.stand()
		return
	var target: Dictionary = _environment.nearest_harvestable(_player_metres, HARVEST_REACH_M)
	if target.is_empty():
		var cow: Dictionary = _environment.nearest_animal(_player_metres, MILK_REACH_M)
		if not cow.is_empty() and cow.model == "animal.cow":
			_session.milk(cow.id)
			return
		_drinking = true
		_session.drink()
		return
	# Pickaxe in hand mines a rock; otherwise a rock is for sitting.
	if target.harvest.kind == "rock" and not _hand_is_pickaxe() and not _mines_by_hand(target):
		_session.sit(target.id)
		return
	_controls.face(target.coordinates)
	if _player_profile.get("equipment", {}).get("hand") is String:
		_controls.swing()
	_session.harvest(target.id)

## The rock the character sits on, for the seated pose (see `character_controls.gd`).
func _find_seat() -> Dictionary:
	return _environment.rock_seat(_player_metres, HARVEST_REACH_M)

func _hand_is_pickaxe() -> bool:
	return str(_player_profile.get("equipment", {}).get("hand", "")) in ["pickaxe", "stone_pickaxe"]

const WORKING_TOOLS := ["axe", "pickaxe", "stone_axe", "stone_pickaxe"]

## A character with nothing in hand and no axe or pickaxe in the pack (both broke) works a small
## rock with bare hands, slowly, to get the first stones for a stone tool. Otherwise E sits.
func _mines_by_hand(target: Dictionary) -> bool:
	if not target.harvest.get("bare", false):
		return false
	if str(_player_profile.get("equipment", {}).get("hand", "")) != "":
		return false
	for item: Variant in _player_profile.get("inventory", {}).get("items", []):
		if item is Dictionary and item.get("item_id") in WORKING_TOOLS:
			return false
	return true

## The player's own ripe crop within reach, or an empty dictionary.
func _ripe_crop_nearby() -> Dictionary:
	if _player_metres == Vector3.ZERO:
		return {}
	var thing: Dictionary = _environment.nearest_placed(_player_metres, PLACED_REACH_M)
	if thing.is_empty() or not thing.get("crop") is Dictionary or thing.crop.ripe != true or thing.get("owner") != _player_profile.get("username"):
		return {}
	return thing

## The player's own thing (or crop) within reach that G picks up.
func _own_thing_nearby() -> Dictionary:
	if _player_metres == Vector3.ZERO:
		return {}
	var thing: Dictionary = _environment.nearest_placed(_player_metres, PLACED_REACH_M)
	if thing.is_empty() or thing.get("owner") != _player_profile.get("username"):
		return {}
	return thing

func _pickup_nearby() -> void:
	# G: dropped piles first, then the player's own placed things.
	var pile: Dictionary = _environment.nearest_loot(_player_metres, 3.0) if _player_metres != Vector3.ZERO else {}
	if not pile.is_empty():
		_session.pickup_ground(int(pile.id))
		_audio.play("confirmation")
		return
	var thing := _own_thing_nearby()
	if thing.is_empty():
		_toast.show_toast(tr("Nothing of yours is within reach"), 1.2)
		_audio.play("warning")
		return
	_placed.pickup(int(thing.id))

## Equip / unequip from the inventory: refuse quietly no longer — busy requests get a toast.
func _equip_item(item_id: String) -> void:
	if _session.busy:
		_toast.show_toast(tr("Too many actions"), 1.2)
		_audio.play("warning")
		_survival.cancel_pending()
		return
	_session.equip(item_id)
	if not _session.busy:
		_survival.cancel_pending()

func _equip_slot(slot: String, unequip: bool) -> void:
	if _session.busy:
		_toast.show_toast(tr("Too many actions"), 1.2)
		_audio.play("warning")
		_survival.cancel_pending()
		return
	if unequip:
		_session.unequip(slot)
	if not _session.busy:
		_survival.cancel_pending()

## Eat / loot / drop: same busy guard as equip — a silent no-op looked like a broken Eat button.
func _eat_item(item_id: String) -> void:
	if _session.busy:
		_toast.show_toast(tr("Too many actions"), 1.2)
		_audio.play("warning")
		_survival.cancel_pending()
		return
	_session.eat(item_id)
	if not _session.busy:
		_survival.cancel_pending()

## Fills the waterskin at the water or drinks from it.
func _waterskin_action(action: String) -> void:
	if _session.busy:
		_toast.show_toast(tr("Too many actions"), 1.2)
		_audio.play("warning")
		_survival.cancel_pending()
		return
	_drinking = action == "drink"
	_session.waterskin(action)
	if not _session.busy:
		_survival.cancel_pending()

func _loot_item(grave_id: String, item_id: String) -> void:
	if _session.busy:
		_toast.show_toast(tr("Too many actions"), 1.2)
		_audio.play("warning")
		_survival.cancel_pending()
		return
	_session.loot(grave_id, item_id)
	if not _session.busy:
		_survival.cancel_pending()

func _drop_item(item_id: String) -> void:
	if _session.busy:
		_toast.show_toast(tr("Too many actions"), 1.2)
		_audio.play("warning")
		_survival.cancel_pending()
		return
	_session.drop_item(item_id)
	if not _session.busy:
		_survival.cancel_pending()

## Inventory / craft / place / magic: one combined waiting flag for button hourglasses.
func _sync_action_busy(_value: bool = false) -> void:
	var waiting: bool = _session.busy
	if is_instance_valid(_placed) and _placed.busy:
		waiting = true
	if is_instance_valid(_magic) and _magic.busy:
		waiting = true
	_survival.set_busy(waiting)

## Puts a thing or a seed from the inventory down two metres in front of the character.
## Keeps the inventory open with the Place button spinning until the server answers.
func _place_item(item_id: String, plant: bool) -> void:
	if _player_metres == Vector3.ZERO or not _controls.active:
		_toast.show_toast(tr("Action unavailable"), 1.5)
		_audio.play("warning")
		_survival.cancel_pending()
		return
	if not _placed.is_running():
		_toast.show_toast(tr("Action unavailable"), 1.5)
		_audio.play("warning")
		_survival.cancel_pending()
		return
	if _placed.busy:
		_toast.show_toast(tr("Too many actions"), 1.2)
		_audio.play("warning")
		_survival.cancel_pending()
		return
	var at: Vector3 = _player_metres + _controls.heading() * 2.0
	var sent: bool = _placed.plant(item_id, at, _controls.yaw) if plant else _placed.place(item_id, at, _controls.yaw)
	if not sent:
		_survival.cancel_pending()

func _learn_scroll(item_id: String) -> void:
	if not _magic.learn(item_id):
		_survival.cancel_pending()

func _on_placed_done(kind: String, reply: Dictionary) -> void:
	var wear_note := ""
	var broke := false
	if kind == "fish":
		wear_note = _wear_text(reply, "fishing_rod")
		broke = _wear_broke(reply)
	match kind:
		"place":
			_survival.hide()
			_crafting.hide()
			_controls.capture_mouse()
			var snare: bool = reply.get("object") is Dictionary and reply.object.get("kind") == "snare"
			_toast.show_toast(tr("Stand far from the snare and wait") if snare else tr("Placed"), 2.5 if snare else 1.5)
		"plant":
			_survival.hide()
			_crafting.hide()
			_controls.capture_mouse()
			_toast.show_toast(tr("Planted"), 1.5)
		"pickup", "harvest":
			var parts: Array[String] = []
			for item: Dictionary in reply.items:
				parts.append("%s x %s" % [tr(item.name), item.quantity])
			_toast.show_toast((tr("Harvested: %s") if kind == "harvest" else tr("Picked up: %s")) % ", ".join(parts))
		"fish":
			_toast.show_toast((tr("You caught a fish!") if reply.caught else tr("Nothing bites")) + wear_note, 1.5)
	if not broke:
		_audio.play("confirmation" if kind != "fish" or reply.caught else "click")
	_session.refresh()

func _on_spells_loaded(known: Dictionary) -> void:
	_known_spells = known.get("spells", [])
	_survival.set_spells(known)

func _on_spell_learned(spell_id: String) -> void:
	_toast.show_toast(tr("You learned a new spell!"), 3.0)
	_audio.play("spell")
	_session.refresh()

## Casts a known spell; a bolt is aimed at the nearest animal within its range.
func _cast_spell(spell_id: String) -> void:
	if _player_metres == Vector3.ZERO:
		_survival.cancel_pending()
		return
	for spell: Dictionary in _known_spells:
		if spell.id != spell_id:
			continue
		if spell.effect == "bolt":
			var animal: Dictionary = _environment.nearest_animal(_player_metres, float(spell.range_m))
			if animal.is_empty():
				_toast.show_toast(tr("No target in range"), 1.2)
				_audio.play("warning")
				_survival.cancel_pending()
				return
			_survival.hide()
			_crafting.hide()
			_controls.capture_mouse()
			_cast_target = animal
			if not _magic.cast(spell_id, str(animal.id)):
				_survival.cancel_pending()
		else:
			_cast_target = {}
			if not _magic.cast(spell_id):
				_survival.cancel_pending()
		return
	_survival.cancel_pending()

## The first nine known spells are cast with the number keys.
func _cast_slot(index: int) -> void:
	if index < _known_spells.size():
		_cast_spell(str(_known_spells[index].id))

func _on_cast_done(reply: Dictionary) -> void:
	var name_of: String = str(reply.spell)
	for spell: Dictionary in _known_spells:
		if spell.id == reply.spell:
			name_of = tr(spell.name)
	var text := tr("You cast %s") % name_of
	var strike: Variant = reply.get("strike")
	if strike is Dictionary:
		var counter: Variant = strike.get("counter")
		if counter is Dictionary:
			_on_bitten(reply, counter)
		if strike.state == "depleted":
			var parts: Array[String] = []
			for item: Dictionary in strike.items:
				parts.append("%s x %s" % [tr(item.name), item.quantity])
			text = tr("Harvested: %s") % ", ".join(parts)
		else:
			text = tr("Hit %s / %s") % [int(strike.hits), int(strike.hits_required)]
	_toast.show_toast(text, 1.8)
	_spell_effect(str(reply.effect))
	_audio.play("spell")
	if reply.get("solar") is Dictionary and _sky.apply_solar(reply.solar):
		_toast.show_toast(tr("Dawn breaks" if reply.effect == "day" else "Night falls"), 2.4)
	_session.refresh()
	_environment.refresh_objects()

## A short light: it flies to the animal that a bolt hit, or surrounds the caster.
func _spell_effect(effect: String) -> void:
	if not is_instance_valid(_controls.avatar):
		return
	if effect != "bolt" or _cast_target.is_empty():
		_controls.glow(3.0 if effect == "ward" else 1.5)
		return
	var coordinates: Array = _cast_target.coordinates
	var bolt := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = 0.0003
	mesh.height = 0.0006
	bolt.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(1.0, 0.55, 0.15)
	material.emission_enabled = true
	material.emission = Color(1.0, 0.45, 0.1)
	material.emission_energy_multiplier = 3.0
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bolt.material_override = material
	bolt.top_level = true
	add_child(bolt)
	var up: Vector3 = _controls.direction
	bolt.global_position = _controls.avatar.global_position + up * 0.0012
	var target: Vector3 = _environment.render_position(coordinates) + up * 0.0008
	var tween := create_tween()
	tween.tween_property(bolt, "global_position", target, 0.3)
	tween.tween_callback(bolt.queue_free)

func _on_placed_failed(message: String) -> void:
	_toast.show_toast(tr(message), 1.5)
	_audio.play("warning")
	if is_instance_valid(_survival) and _survival.visible:
		_survival.set_feedback(message)

func _update_prompt() -> void:
	var text := ""
	if not _vehicle_id.is_empty() and _controls.active:
		_toast.set_prompt(tr("E: Get off at the shore"))
		return
	if _swimming and _controls.active:
		# Swimming tires; with the stamina low (the server's `DROWNING_STAMINA`) the character drowns until it recovers.
		var stamina := float(_player_profile.get("stats", {}).get("stamina", 100.0))
		if stamina <= DROWNING_STAMINA:
			_toast.set_prompt(tr("You are drowning: get to the shore!"))
		else:
			_toast.set_prompt(tr("You are swimming: it tires you, mind your stamina"))
		return
	if _controls.active and not _game_ui_open() and _environment.objects_loaded and _player_metres != Vector3.ZERO:
		var pile: Dictionary = _environment.nearest_loot(_player_metres, 3.0)
		var memorial: Dictionary = _environment.nearest_memorial(_player_metres, GRAVE_REACH_M)
		var npc: Dictionary = _environment.nearest_npc(_player_metres, TALK_REACH_M) if _story.is_running() else {}
		var readable: Dictionary = _environment.nearest_readable(_player_metres, READ_REACH_M) if _story.is_running() else {}
		var target: Dictionary = _environment.nearest_harvestable(_player_metres, HARVEST_REACH_M)
		var boat: Dictionary = _environment.nearest_vehicle(_player_metres, VEHICLE_REACH_M)
		if not boat.is_empty():
			text = tr("E: Board the boat")
		elif not pile.is_empty():
			text = tr("E: Pick up %s") % tr(str(pile.name))
		elif not memorial.is_empty():
			text = tr("E: Examine grave of %s") % str(memorial.player_name)
		elif not readable.is_empty():
			text = tr("E: Read the inscription")
		elif not npc.is_empty():
			text = tr("E: Talk to %s") % _story.text(npc.name_key)
		elif not _ripe_crop_nearby().is_empty():
			text = tr("E: Harvest crop")
		elif _controls.sitting:
			text = tr("E: Stand up")
		elif not target.is_empty():
			if target.harvest.kind == "tree":
				text = tr("E: Fell tree")
			elif target.harvest.kind == "logs":
				text = tr("E: Take logs")
			elif target.harvest.kind == "fence":
				text = tr("E: Chop down fence")
			elif target.harvest.kind == "rock" and _mines_by_hand(target):
				text = tr("E: Mine by hand")
			elif target.harvest.kind == "rock" and not _hand_is_pickaxe():
				text = tr("E: Sit")
			else:
				text = tr("E: Mine rock")
		else:
			var cow: Dictionary = _environment.nearest_animal(_player_metres, MILK_REACH_M)
			if not cow.is_empty() and cow.model == "animal.cow":
				text = tr("E: Drink milk")
	_toast.set_prompt(text)

func _on_milked(_reply: Dictionary) -> void:
	_toast.show_toast(tr("You drink fresh milk"))
	_audio.play("confirmation")

## 1.0 at the edge of water, falling to 0.0 at WATER_HEARD_M: the nearest water found on rings around the avatar.
const WATER_HEARD_M := 30.0
var _water_sound_clock := 0.0

func _water_nearness() -> float:
	var here: Array = _controls.avatar_metres()
	if here.size() != 3 or not _environment.has_method("water_surface_km"):
		return 0.0
	var up := Vector3(here[0], here[1], here[2]).normalized()
	var east := up.cross(Vector3.UP if absf(up.dot(Vector3.UP)) < 0.95 else Vector3.FORWARD).normalized()
	var north := east.cross(up).normalized()
	for ring in [0.0, 5.0, 12.0, 20.0, WATER_HEARD_M]:
		for step in (1 if ring == 0.0 else 8):
			var angle := TAU * step / 8.0
			var point := [here[0] + (east.x * cos(angle) + north.x * sin(angle)) * ring, here[1] + (east.y * cos(angle) + north.y * sin(angle)) * ring, here[2] + (east.z * cos(angle) + north.z * sin(angle)) * ring]
			if is_finite(_environment.water_surface_km(point)):
				return 1.0 - ring / (WATER_HEARD_M + 6.0)
	return 0.0

## The sound of one swing: axes chop, pickaxes mine, bare hands and anything else only click.
func _tool_sound(tool_id: String) -> String:
	if tool_id.ends_with("pickaxe"):
		return "mine"
	if tool_id.ends_with("axe"):
		return "chop"
	return "click"

func _on_harvested(reply: Dictionary) -> void:
	var counter: Variant = reply.get("counter")
	if counter is Dictionary:
		_on_bitten(reply, counter)
	# A struck animal that does not fight back runs off: fetch the route the server gave it now.
	if reply.get("model") is String and reply.get("state") == "hit" and not counter is Dictionary:
		_environment.refresh_animals()
	var wear_note := _wear_text(reply, str(reply.get("tool", reply.get("weapon", ""))))
	var broke := _wear_broke(reply)
	if reply.state == "depleted":
		var parts: Array[String] = []
		for item: Dictionary in reply.items:
			parts.append("%s x %s" % [tr(item.name), item.quantity])
		var text := tr("Harvested: %s") % ", ".join(parts)
		var ground: Variant = reply.get("ground")
		if ground is Array and not ground.is_empty():
			var left: Array[String] = []
			for item: Dictionary in ground:
				left.append("%s x %s" % [tr(item.name), item.quantity])
			text += " · " + tr("Left on the ground: %s") % ", ".join(left)
		_toast.show_toast(text + _xp_text(reply) + wear_note)
		if not broke:
			_audio.play("confirmation")
		_environment.refresh_objects()
	else:
		_toast.show_toast(tr("Hit %s / %s") % [int(reply.hits), int(reply.hits_required)] + _xp_text(reply) + wear_note, 1.2)
		if not broke:
			var sound := _tool_sound(str(reply.get("tool", "")))
			# The answer usually beats the arm: the blow is heard when the tool lands.
			var delay: float = _controls.impact_delay()
			if delay > 0.0:
				get_tree().create_timer(delay).timeout.connect(func() -> void: _audio.play(sound))
			else:
				_audio.play(sound)

## A blow against a story NPC: red health bar, lasting hostility, optional counter-blow.
func _on_npc_struck(reply: Dictionary) -> void:
	_environment.set_npc_health(str(reply.npc_id), int(reply.health), int(reply.max_health), "foe")
	_refresh_minimap_entities()
	var text := tr("They will remember this")
	if reply.defeated:
		text = tr("They stop fighting")
	var counter: Variant = reply.get("counter")
	if counter is Dictionary:
		if not _controls.play_combat("hit"):
			_controls.play_combat("hit2")
		text += "  ·  " + tr("They strike back: -%s health") % int(counter.damage)
		_audio.play("error")
	else:
		_audio.play("click")
	_toast.show_toast(text, 2.2)

## The animal bit back: say how much it hurt and what the shield or the armour did about it.
func _on_bitten(reply: Dictionary, counter: Dictionary) -> void:
	if not _controls.play_combat("hit"):
		_controls.play_combat("hit2")
	var text := tr("The animal bites you: -%s health") % int(counter.damage)
	if counter.blocked:
		text += "  ·  " + tr("Blocked")
	if int(counter.defense) > 0:
		text += "  ·  " + tr("Armour %s%%") % int(counter.defense)
	var armour_broke := false
	for wear: Variant in counter.wear:
		if wear is Dictionary and wear.get("broken") == true:
			text += "  ·  " + tr("Armour piece broke")
			armour_broke = true
			break
	_toast.show_toast(text, 2.5)
	_audio.play("break" if armour_broke else "error")

## A predator ambushed the hunter at the water-hole (no swing required).
func _on_ambush_event(event: Dictionary) -> void:
	var body: Variant = JSON.parse_string(str(event.get("body", "")))
	var damage := int(body.get("damage", 0)) if body is Dictionary else 0
	if damage <= 0:
		return
	if not _controls.play_combat("hit"):
		_controls.play_combat("hit2")
	var text := tr("A predator ambushes you: -%s health") % damage
	if body is Dictionary and body.get("blocked") == true:
		text += "  ·  " + tr("Blocked")
	_toast.show_toast(text, 2.8)
	_audio.play("error")
	if is_instance_valid(_session):
		_session.refresh()

func _xp_text(reply: Dictionary) -> String:
	var xp: Variant = reply.get("xp")
	return "  ·  " + tr("+%s XP") % int(xp) if (xp is float or xp is int) and xp > 0 else ""

func _on_crafted() -> void:
	_crafting.set_feedback("Crafted")
	_audio.play("confirmation")

## Inventory and crafting share the session failure channel; show it on the open panel.
func _on_survival_or_craft_failed(message: String) -> void:
	if _crafting.visible:
		_crafting.set_feedback(message)
	else:
		_survival.set_feedback(message)

## Background music of the place the player is in, with the level the settings ask for.
func _update_area_music(delta: float) -> void:
	_area_music.volume = _dialogue.music_volume
	_area_elapsed += delta
	if _area_elapsed < 0.25:
		return
	_area_elapsed = 0.0
	_area_music.suppressed = _dialogue.has_own_music()
	if _player_metres == Vector3.ZERO or not _story.is_running():
		_area_music.set_target({}, 0.0)
		return
	var found: Dictionary = _environment.area_at(_player_metres)
	_area_music.set_target(found.get("area", {}), found.get("level", 0.0))

## The server says the character is aboard a vehicle (or no longer): the avatar sits on the water and rows, and the boat
## follows it.
func _on_vehicle_changed(id: String) -> void:
	_vehicle_id = id
	_vehicle_clip = ""
	if id.is_empty():
		_environment.stop_following_vehicle()
		_controls.set_aboard(false)
		return
	_controls.set_aboard(true, _vehicle_clip_of(id))
	_toast.show_toast(tr("You board the boat"), 1.5)

func _vehicle_clip_of(id: String) -> String:
	var vehicle: Dictionary = _environment.vehicle_entry(id)
	var info: Variant = vehicle.get("vehicle")
	if info is Dictionary and info.get("clip") is String:
		return str(info.clip)
	return ""

func _on_vehicle_moved(position: Array) -> void:
	_controls.snap_to(position)
	_remember_position({"x": position[0], "y": position[1], "z": position[2]})
	_surface_direction = _controls.direction
	if _environment.target.distance_to(_surface_direction) * PLANET_RADIUS > 0.10:
		_environment.stream_terrain(_surface_direction, true, _environment.WALK_OBJECTS_KM)

func _on_swimming_changed(swimming: bool) -> void:
	_controls.set_swimming(swimming)
	_audio.set_swimming(swimming)
	if swimming and not _swimming:
		_audio.play("splash")
	if swimming != _swimming:
		_swimming = swimming
		_update_prompt()

func _on_player_position(position: Dictionary, moving: bool, sitting: bool = false) -> void:
	_remember_position(position)
	_controls.set_sitting(sitting)
	if _controls.active and _controls.apply_position(position, moving):
		_surface_direction = _controls.direction
		if _environment.target.distance_to(_surface_direction) * PLANET_RADIUS > 0.10:
			_environment.stream_terrain(_surface_direction, true, _environment.WALK_OBJECTS_KM)

## The last second of the landing: the camera flies from the overview straight above the player (where the descent ended) to the
## view behind them, eased at both ends, and the controls start when it arrives. The pose it flies to is the one the controls give
## the camera, so there is no jump when they take over.
func _settle_into_view(delta: float) -> void:
	_settle_elapsed = minf(_settle_elapsed + delta, SETTLE_SECONDS)
	_controls.update_camera(_environment, _hud.panel, true)
	var goal := _camera.transform
	var share := _settle_elapsed / SETTLE_SECONDS
	var eased := share * share * share * (share * (share * 6.0 - 15.0) + 10.0)
	var turn := _settle_from.basis.get_rotation_quaternion().slerp(goal.basis.get_rotation_quaternion(), eased)
	_camera.transform = Transform3D(Basis(turn), _settle_from.origin.lerp(goal.origin, eased))
	_sky.set_altitude(((_camera.position + _controls.origin).length() - PLANET_RADIUS) * 1000.0, true)
	_sky.set_observer(_controls.direction)
	if _settle_elapsed >= SETTLE_SECONDS:
		_settle_elapsed = -1.0
		_controls.active = true
		_flush_pending_prologue()
		if _tablet == null or not _tablet.visible:
			_controls.capture_mouse()

func _set_render_origin(origin: Vector3) -> void:
	var adjustment: Vector3 = _controls.origin - origin
	_camera.position += adjustment
	if is_instance_valid(_controls.avatar):
		_controls.avatar.position += adjustment
		_controls._position_target += adjustment
	_controls.origin = origin
	for node in [get_node("Planet"), get_node("Ocean"), _environment]:
		node.position = -origin
	_environment.set_render_origin(_controls._anchor_metres if origin != Vector3.ZERO else [])

## Saves a picture and says where it went. In photo mode the bar steps aside for the frame; outside
## it the whole interface does, so a shared picture is of the world and not of the HUD.
func _save_photo() -> void:
	# `await` has to sit on the call itself: inside a conditional expression GDScript refuses the
	# coroutine ("Trying to call an async function without await"), abandons this function, and the
	# picture is saved by the orphaned call with nothing left to say where it went.
	var path := ""
	if _photo.active:
		path = await _photo.shoot()
	else:
		path = await _photo.shoot_plain(self)
	var message := tr("The picture could not be saved") if path.is_empty() else tr("Picture saved to %s") % path
	if _photo.active:
		_photo.notice(message)
	else:
		_toast.show_toast(message, 4.0)

func _game_ui_open() -> bool:
	return _chat.is_typing() or _connection_panel.visible or _trade_panel.visible or _creator.visible or _survival.visible or _crafting.visible or _control_settings.visible or _portals.visible or _friends.visible or _escape_menu.visible or _achievements_panel.visible or _character_panel.visible or _dialogue.visible or _quest_log.visible or (_tablet != null and _tablet.visible)

func _open_friends() -> void:
	_escape_menu.close()
	_controls.release_mouse()
	_friends.open()

## The window of the character: its statistics and a summary of its achievements.
func _open_character() -> void:
	if _session.token().is_empty() or _game_ui_open():
		return
	_controls.release_mouse()
	_achievements.refresh()
	_character_panel.set_profile(_player_profile)
	_character_panel.open()

func _open_achievements() -> void:
	_escape_menu.close()
	_controls.release_mouse()
	_achievements.refresh()
	_achievements_panel.open()

func _on_goods_loaded(goods: Dictionary) -> void:
	_trade_panel.show_goods(goods, _merchant_name)
	_trade_panel.set_feedback("")

func _on_exchange_ended(done: bool) -> void:
	_trade_panel.end_exchange(done)
	if done:
		_toast.show_toast(tr("Trade completed"))  # the coins already sounded when the trading client reported the change
	else:
		_toast.show_toast(tr("Trade ended"))

func _on_trading_failed(message: String) -> void:
	if _trade_panel.visible:
		_trade_panel.set_feedback(message)
	else:
		_toast.show_toast(tr(message))
	_audio.play("error")

## A friend reached a new level: a line in the chat part of the screen for ten seconds.
func _on_friend_event(event: Dictionary) -> void:
	if event.kind == "level_up":
		_chat.add_line(tr("%s reached level %s!") % [event.subject, int(event.level)], Color(1.0, 0.88, 0.45))
		_audio.play("confirmation")
	elif event.kind == "say":
		_chat.add_line("%s: %s" % [event.subject, event.body], Color(1.0, 1.0, 1.0), 14.0)
	elif event.kind == "trade":
		_chat.add_line(tr("%s wants to trade with you: type /trade %s") % [event.subject, event.subject], Color(0.7, 1.0, 0.8), 20.0)
		_audio.play("confirmation")
	elif event.kind == "whisper":
		_chat.add_line(tr("%s whispers: %s") % [event.subject, event.body], Color(0.8, 0.7, 1.0), 20.0)
		_audio.play("confirmation")
	elif event.kind == "solar":
		# Somebody turned the world's clock to dawn or dusk: ask for the sky again.
		_refresh_world()
	elif event.kind == "snare":
		_on_snare_event(event)
	elif event.kind == "hurt":
		_on_ambush_event(event)
	elif event.kind == "escort":
		_on_escort_event(event)
	elif event.kind == "story":
		_on_story_event(event)
	elif event.kind == "love":
		_on_love_event(event)
	elif event.kind == "achievement":
		_achievements.announce(event.subject)
	elif event.kind == "sky_flyover":
		# A character told of the gods' ships: one flies low over the player. Its sound follows the sound setting.
		_sky_ships.sound_enabled = _audio.enabled
		_sky_ships.flyover(str(event.subject), _player_metres, int(event.id))
		# The ship crosses the sky ahead of the player; in a dialogue the camera cannot be turned, so it looks up by itself.
		_controls.lift_view(SKY_VIEW_PITCH, SKY_VIEW_SECONDS)

## Love minigame: hearts / zones / humanization of Enkidu.
func _on_love_event(event: Dictionary) -> void:
	if is_instance_valid(_love):
		_love.apply_event(event)
	match str(event.subject):
		"hit":
			var body: Variant = JSON.parse_string(str(event.get("body", "")))
			var hits := int(body.get("hits", 0)) if body is Dictionary else 0
			var need := int(body.get("hits_to_win", 10)) if body is Dictionary else 10
			_toast.show_toast(tr("Love takes hold (%s/%s)") % [hits, need], 2.0)
			_audio.play("confirmation")
		"won":
			_on_love_won()
		"miss":
			_toast.show_toast(tr("The heart missed the water-hole"), 2.0)
			_audio.play("error")

func _on_love_won() -> void:
	_toast.show_toast(tr("Enkidu's heart softens — he will speak with you"), 4.0)
	_chat.add_line(tr("Enkidu's heart softens — he will speak with you"), Color(1.0, 0.55, 0.7), 16.0)
	_audio.play("fanfare")
	if is_instance_valid(_story):
		_story.load_quests()

## Permanent death: memorial panel, death popup and a warning sound.
func _on_obituary(notice: Dictionary) -> void:
	var cause := ""
	if notice.get("death_cause") is String:
		cause = notice.death_cause
	elif notice.get("cause") is String:
		cause = notice.cause
	_quest_soft_death = false
	_controls.play_death(cause)
	_creator.password_input.clear()
	_creator.hide()
	_survival.show_obituary(notice)
	_environment.refresh_objects()
	_audio.play("warning")
	var name := str(notice.get("name", ""))
	var body := tr("Your journey ends here, %s.") % name
	body += _death_cause_line(cause)
	_death_dialog.title = tr("You have died")
	_death_dialog.dialog_text = body
	_death_dialog.popup_centered(Vector2i(480, 200))
	_controls.release_mouse()

func _death_cause_line(cause: String) -> String:
	match cause:
		"hostile_player", "creature":
			return "\n" + tr("You were slain in combat.")
		"fall", "falling_tree":
			return "\n" + tr("You fell to your death.")
		"drowning":
			return "\n" + tr("You drowned.")
		"starvation", "exhaustion", "dehydration":
			return "\n" + tr("Your strength failed you.")
		_:
			if cause.is_empty():
				return ""
			return "\n" + tr("Cause: %s") % tr(cause)

func _on_death_dialog_confirmed() -> void:
	if _quest_soft_death:
		_quest_soft_death = false
		_controls.clear_death()
		if _controls.active and not _game_ui_open():
			_controls.capture_mouse()
		return
	_survival.show()

## Story quest checkpoint: death or fail returns to the quest start / fail_restart place.
## When `cause` is set (lion, fall, …), show the funeral notice first — soft-restart is not silent.
func _on_story_event(event: Dictionary) -> void:
	if str(event.subject) != "quest_restart":
		return
	var payload: Variant = JSON.parse_string(str(event.get("body", "")))
	var cause := ""
	if payload is Dictionary and payload.get("cause") is String:
		cause = str(payload.cause)
	_session.refresh()
	_story.load_quests()
	if cause.is_empty():
		_toast.show_toast(tr("The quest returns to its beginning — try again"), 4.5)
		_audio.play("error")
		return
	_quest_soft_death = true
	_controls.play_death(cause)
	_audio.play("warning")
	var body := tr("You have died") + _death_cause_line(cause)
	body += "\n\n" + tr("The quest returns to its beginning — try again")
	_death_dialog.title = tr("You have died")
	_death_dialog.dialog_text = body
	_death_dialog.popup_centered(Vector2i(480, 220))
	_controls.release_mouse()

## Escort Šamḫat: fierce animals threaten her; failure restarts the quest checkpoint.
func _on_escort_event(event: Dictionary) -> void:
	match str(event.subject):
		"started":
			_toast.show_toast(tr("Protect Šamḫat on the road"), 3.0)
			_chat.add_line(tr("Protect Šamḫat on the road"), Color(0.9, 0.85, 0.6), 14.0)
			_audio.play("confirmation")
		"ended":
			_toast.show_toast(tr("Šamḫat is safe now"), 2.5)
			_audio.play("click")
		"threatened":
			_toast.show_toast(tr("A predator threatens Šamḫat — drive it off!"), 3.5)
			_chat.add_line(tr("A predator threatens Šamḫat — drive it off!"), Color(1.0, 0.55, 0.4), 14.0)
			_audio.play("error")
		"protected":
			_toast.show_toast(tr("Šamḫat is safe — the beast fled"), 2.5)
			_audio.play("confirmation")
		"hurt":
			_toast.show_toast(tr("Šamḫat is hurt — protect her!"), 2.5)
			_audio.play("error")
			var hurt_body: Variant = JSON.parse_string(str(event.get("body", "")))
			if hurt_body is Dictionary and (hurt_body.get("health") is float or hurt_body.get("health") is int):
				_environment.set_npc_health("shamhat", int(hurt_body.health), 100, "friend")
				_environment.set_npc_health("gilgamesh:shamhat", int(hurt_body.health), 100, "friend")
		"failed":
			_toast.show_toast(tr("The quest returns to its beginning — try again"), 4.5)
			_chat.add_line(tr("The quest returns to its beginning — try again"), Color(1.0, 0.45, 0.4), 16.0)
			_audio.play("error")
			var body: Variant = JSON.parse_string(str(event.get("body", "")))
			var as_player := false
			var companion := ""
			if body is Dictionary:
				as_player = body.get("as_player") == true
				if body.get("companion") is String:
					companion = str(body.companion)
			if as_player:
				_controls.play_combat("die")
			elif not companion.is_empty():
				var local := companion
				if ":" in companion:
					local = companion.get_slice(":", 1)
				if not _environment.play_npc_clip(companion, "Die"):
					_environment.play_npc_clip(local, "Die")
				_environment.set_npc_health(companion, 100, 100, "friend")
				_environment.set_npc_health(local, 100, 100, "friend")
			_session.refresh()
			_story.load_quests()

## Hunter snare sequence: stand clear, wildlife approaches, wild Enkidu ruins the trap.
func _on_snare_event(event: Dictionary) -> void:
	match str(event.subject):
		"armed":
			_toast.show_toast(tr("Stand far from the snare and wait"), 3.0)
			_audio.play("click")
		"too_close":
			_toast.show_toast(tr("Too close — the herd will not come"), 2.5)
			_audio.play("error")
		"animal":
			_toast.show_toast(tr("Wildlife approaches the snare…"), 3.0)
			_audio.play("confirmation")
			_chat.add_line(tr("Wildlife approaches the snare…"), Color(0.85, 0.95, 0.7), 12.0)
		"animal_fled":
			_toast.show_toast(tr("The animal fled — you were too close"), 2.5)
			_audio.play("error")
		"ruined":
			_toast.show_toast(tr("Wild Enkidu tore the snare — the catch fled"), 4.0)
			_chat.add_line(tr("Wild Enkidu tore the snare — the catch fled"), Color(1.0, 0.75, 0.45), 16.0)
			_audio.play("error")
			var body: Variant = JSON.parse_string(str(event.get("body", "")))
			if body is Dictionary:
				var coords: Array = []
				for key in ["x", "y", "z"]:
					var value: Variant = body.get(key)
					if value is float or value is int:
						coords.append(float(value))
				if coords.size() == 3:
					_environment.rush_npc("enkidu", coords, 4.0)
			if is_instance_valid(_placed):
				_placed.poll()
			_session.refresh()
			if is_instance_valid(_story):
				_story.load_quests()

## A line written in the chat box: `/w name text` whispers, anything else is said aloud.
func _on_chat_submitted(text: String) -> void:
	var own := str(_player_profile.get("username", ""))
	if text.begins_with("/trade "):
		var other := text.substr(7).strip_edges()
		_controls.release_mouse()
		_trading.trade_with(other)
		return
	if text.begins_with("/w "):
		var parts := text.substr(3).strip_edges().split(" ", false, 1)
		if parts.size() < 2:
			_chat.add_line(tr("Message not sent"), Color(1.0, 0.6, 0.5))
		else:
			_social.whisper(parts[0], parts[1].strip_edges())
			_chat.add_line(tr("You whisper to %s: %s") % [parts[0], parts[1].strip_edges()], Color(0.8, 0.7, 1.0), 14.0)
	else:
		_social.say(text)
		_chat.add_line("%s: %s" % [own, text], Color(0.9, 0.95, 1.0), 14.0)
	if _controls.active and not _game_ui_open():
		_controls.capture_mouse()

func _on_chat_failed(message: String) -> void:
	_chat.add_line(tr(message), Color(1.0, 0.6, 0.5))

func _open_settings_from_menu() -> void:
	_control_settings.recapture = false
	_control_settings.open()

## ESC closes the panel in front, or opens the menu; pressing it again returns to the game.
func _escape_pressed() -> void:
	if _photo.active:
		_photo.close()
		_controls.capture_mouse()
		return
	if _chat.is_typing():
		_chat.close_input()
		return
	# The big map is left with ESC, like a panel; the menu opens on the next press.
	if _minimap != null and _minimap.is_big_mode() and not _escape_menu.visible and not _control_settings.visible and not _game_ui_open():
		_minimap.toggle_visibility()
		return
	_controls.release_mouse()
	if _control_settings.visible:
		return # the settings dialog closes itself
	if _escape_menu.visible:
		_escape_menu.close()
	elif _achievements_panel.visible:
		_achievements_panel.close()
	elif _character_panel.visible:
		_character_panel.close()
	elif _survival.visible:
		_survival.hide()
	elif _crafting.visible:
		_crafting.hide()
	elif _portals.visible:
		_portals.hide()
	elif _trade_panel.visible:
		_trade_panel.close_window()
	elif _friends.visible:
		_friends.hide()
	elif _dialogue.visible:
		_dialogue.close()
	elif _quest_log.visible:
		_quest_log.hide()
	elif _tablet != null and _tablet.visible:
		_tablet.hide_tablet()
	else:
		_escape_menu.open(_server_url if _connection_enabled else "")

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		if not event.echo:
			_escape_pressed()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F3 and _controls.active and not _game_ui_open() and _environment.objects_loaded:
		# The developer mode: the HUD stays (map and compass) and the character follows the camera.
		if _photo.active:
			_photo.close()
			_controls.capture_mouse()
		else:
			_photo.open(self, true)
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.PHOTO_MODE) and _controls.active and not _game_ui_open() and _environment.objects_loaded:
		if event.pressed and not event.echo:
			if _photo.active:
				_photo.close()
				_controls.capture_mouse()
			else:
				_photo.open(self)
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.SCREENSHOT) and _controls.active:
		if event.pressed and not event.echo:
			_save_photo()
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.INVENTORY) and _controls.active and not _game_ui_open():
		if event.pressed and not event.echo:
			_controls.release_mouse()
			_survival.open()
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.CRAFTING) and _controls.active and not _game_ui_open():
		if event.pressed and not event.echo:
			_controls.release_mouse()
			_crafting.open()
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.CHARACTER) and _controls.active and not _game_ui_open() and not _session.token().is_empty():
		if event.pressed and not event.echo:
			_open_character()
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.QUEST_LOG) and _controls.active and not _game_ui_open() and _story.is_running():
		if event.pressed and not event.echo:
			_controls.release_mouse()
			_story.load_quests()
			_quest_log.open()
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.CHAT) and _controls.active and not _game_ui_open() and _social.is_running():
		if event.pressed and not event.echo:
			_controls.release_mouse()
			_chat.open_input()
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.FRIENDS) and _controls.active and not _game_ui_open() and not _session.token().is_empty():
		if event.pressed and not event.echo:
			_controls.release_mouse()
			_friends.open()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and _controls.active and not _game_ui_open() and _magic.is_running() and not _known_spells.is_empty() and _controls.spell_slot(event) >= 0:
		if event.pressed and not event.echo:
			_cast_slot(_controls.spell_slot(event))
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.PICKUP) and _controls.active and not _game_ui_open() and _placed.is_running():
		if event.pressed and not event.echo:
			_pickup_nearby()
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.PORTALS) and _controls.active and not _game_ui_open():
		if event.pressed and not event.echo:
			_controls.release_mouse()
			_portals.open()
		get_viewport().set_input_as_handled()
	elif _controls.matches_action(event, _controls.INTERACT) and _controls.active and not _game_ui_open() and _environment.objects_loaded and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if event.pressed and not event.echo:
			_interact()
		get_viewport().set_input_as_handled()
	elif _controls.is_jump_event(event) and _controls.active and not _game_ui_open() and _environment.objects_loaded and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if event.pressed and not event.echo:
			_controls.queue_jump()
		get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if not _controls.active or _game_ui_open() or not _environment.objects_loaded:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if _controls.matches_action(event, _controls.MINIMAP):
			_minimap.toggle_visibility()
			get_viewport().set_input_as_handled()
		elif _minimap and _minimap.is_big_mode():
			if event.keycode == KEY_PLUS or event.keycode == KEY_EQUAL:
				_minimap.zoom_in()
				get_viewport().set_input_as_handled()
			elif event.keycode == KEY_MINUS:
				_minimap.zoom_out()
				get_viewport().set_input_as_handled()
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_controls.look(event.relative)
	elif event is InputEventMouseButton and not event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		_blocking = false
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				_controls.capture_mouse()
			elif event.button_index == MOUSE_BUTTON_LEFT:
				_primary_action()
			else:
				_secondary_action_started()
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			if _minimap and _minimap.is_big_mode():
				_minimap.zoom_in()
				get_viewport().set_input_as_handled()
			else:
				_controls.zoom(-event.factor)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if _minimap and _minimap.is_big_mode():
				_minimap.zoom_out()
				get_viewport().set_input_as_handled()
			else:
				_controls.zoom(event.factor)

func _process(delta: float) -> void:
	_audio.update_wind(delta, _controls.active)
	_water_sound_clock -= delta
	if _water_sound_clock <= 0.0:
		_water_sound_clock = 0.5
		_audio.set_water_nearness(_water_nearness() if _controls.active and not _swimming else 0.0)
	_environment.follow_target = _player_metres
	_environment.set_night(1.0 - _sky.daylight)
	if not _vehicle_id.is_empty() and _controls.active:
		_environment.follow_vehicle(_vehicle_id, _controls.avatar_metres(), _controls.heading())
	if _blocking:
		if not _controls.active or _game_ui_open() or not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
			_blocking = false
		else:
			_block_renew -= delta
			if _block_renew <= 0.0 and not _session.busy:
				_block_renew = 1.5
				_session.block()
	_portal_poll += delta
	if _portal_poll >= 10.0:
		_portal_poll = 0.0
		if _portals.visible and not _session.busy:
			_session.fetch_portals()
	if _controls.active:
		if _game_ui_open() or not _environment.objects_loaded:
			_controls.release_mouse()
		if not _photo.active:
			_controls.update_camera(_environment, _hud.panel)
		_sky.set_altitude(((_camera.position + _controls.origin).length() - PLANET_RADIUS) * 1000.0, true)
		_sky.set_observer(_controls.direction)
		_update_area_music(delta)
		_poll_settlements(delta)
		if _player_metres != Vector3.ZERO:
			_quest_compass.update_view(_player_metres, _controls.direction, _controls.heading())
			_minimap.set_player_position(_player_metres)
			_minimap.set_player_orientation(_controls.direction, _controls.heading())
		_prompt_elapsed += delta
		if _prompt_elapsed >= 0.25:
			_prompt_elapsed = 0.0
			_update_prompt()
			# Other players and walking NPCs move; keep their minimap dots in place.
			_refresh_minimap_entities()
		# Photo mode takes the controls away from the character, so it must stop reporting moves:
		# the server counts a character that has not confirmed a move for a while as not holding
		# the controls and leaves it out of ambushes (combat.rs, CONTROL_SECONDS). Without this the
		# player could lose the character for good while composing a picture, with nothing to answer with.
		if _photo.active:
			_move_elapsed = 0.0
		else:
			_move_elapsed += delta
			if _move_elapsed >= 0.1:
				# Keep the remainder of the tick, and retry next frame when the last request is still in flight, so the
				# rate stays 10 a second; zeroing here made a busy tick cost a whole further 0.1 s (acks every 120 ms).
				_move_elapsed = minf(_move_elapsed, 0.2)
				if _session.move(_controls.jump_direction if _controls.jump_pending else _controls.intent(), _controls.jump_pending, _controls.jump_running if _controls.jump_pending else _controls.running()):
					_controls.jump_pending = false
					_move_elapsed -= 0.1
		return
	_area_music.set_target({}, 0.0)
	if _surface_direction == Vector3.ZERO:
		_loading.hide_progress()
		_camera.near = 1.0
		_camera.far = PLANET_RADIUS * 10.0
		_yaw += delta * 0.1
		_camera.position = Vector3(sin(_yaw), 0.3, cos(_yaw)) * PLANET_RADIUS * 3.0
		_camera.look_at(Vector3.ZERO)
		_sky.set_altitude(PLANET_RADIUS * 2000.0)
		_sky.set_observer(_camera.position.normalized())
		return
	if _settle_elapsed >= 0.0:
		_settle_into_view(delta)
		return
	_approach_elapsed = minf(_approach_elapsed + delta, APPROACH_SECONDS)
	_show_loading_progress()
	var time_share := _approach_elapsed / APPROACH_SECONDS
	var fall := smoothstep(0.0, 1.0, minf(time_share / APPROACH_FALL_SHARE, 1.0))
	var linger_end := APPROACH_FALL_SHARE + APPROACH_LINGER_SHARE
	var linger := smoothstep(0.0, 1.0, clampf((time_share - APPROACH_FALL_SHARE) / APPROACH_LINGER_SHARE, 0.0, 1.0))
	var descent := smoothstep(0.0, 1.0, clampf((time_share - linger_end) / (1.0 - linger_end), 0.0, 1.0))
	var rotation := Quaternion.IDENTITY.slerp(_approach_rotation, fall)
	var surface_height := maxf(_environment.elevation(_surface_direction), 0.0)
	if not _environment.environment.is_empty():
		var index: int = _environment.environment_index(_surface_direction)
		surface_height = maxf(surface_height, _environment.environment.water_m[index] / 1000.0)
	var start_altitude := maxf(_approach_start.length() - PLANET_RADIUS - surface_height, APPROACH_OVERVIEW_KM)
	var altitude := lerpf(start_altitude, APPROACH_OVERVIEW_KM, fall)
	if time_share > APPROACH_FALL_SHARE:
		altitude = lerpf(APPROACH_OVERVIEW_KM, APPROACH_LINGER_END_KM, linger)
	if time_share > linger_end:
		altitude = lerpf(APPROACH_LINGER_END_KM, SURFACE_ALTITUDE_M / 1000.0, descent)
	var distance := PLANET_RADIUS + surface_height + altitude
	var direction := _surface_direction if _approach_elapsed == APPROACH_SECONDS else rotation * _approach_start.normalized()
	_camera.position = direction * distance
	_camera.near = maxf(0.001, (distance - PLANET_RADIUS - surface_height) * 0.01)
	_camera.far = maxf(50.0, (distance - PLANET_RADIUS) * 4.0)
	_camera.look_at(Vector3.ZERO, rotation * _approach_up)
	_sky.set_altitude((distance - PLANET_RADIUS) * 1000.0)
	_sky.set_observer(direction)
	if _approach_elapsed == APPROACH_SECONDS and _terrain_loaded and not _environment.environment.is_empty() and _environment.objects_loaded and not _environment.is_detail_pending() and is_instance_valid(_controls.avatar):
		# The view behind the character is not switched to: the camera flies there (`_settle_into_view`) and only then do the controls start.
		_set_render_origin(_controls.avatar.position)
		_settle_from = _camera.transform
		_settle_elapsed = 0.0
