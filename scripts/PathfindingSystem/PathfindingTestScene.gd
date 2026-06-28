extends Node2D

const GRID_WORLD_SCRIPT := preload("res://scripts/PathfindingSystem/IsoGridWorld.gd")
const FLOW_MANAGER_SCRIPT := preload("res://scripts/PathfindingSystem/FlowFieldManager.gd")
const BATCH_AGENT_MANAGER_SCRIPT := preload("res://scripts/PathfindingSystem/GPUPathAgentManager.gd")
const HERO_CONTROL_SCRIPT := preload("res://scripts/HeroControlSystem/HeroControlManager.gd")
const LEVEL_MANAGER_SCRIPT := preload("res://scripts/LevelChallengeSystem/LevelChallengeManager.gd")
const COMBAT_MANAGER_SCRIPT := preload("res://scripts/CombatSystem/CombatManager.gd")
const HERO_COMBAT_RESOLVER := preload("res://scripts/CombatSystem/HeroCombatResolver.gd")
const MAP_SYSTEM_SCRIPT := preload("res://scripts/MapSystem/MapSystem.gd")
const MAP_VIEW_SCRIPT := preload("res://scripts/MapSystem/MapView.gd")
const COMBAT_PRESENTATION_SCRIPT := preload("res://scripts/CombatPresentationSystem/CombatPresentationManager.gd")
const CAMERA_SYSTEM_SCRIPT := preload("res://scripts/CameraSystem/CameraDirector.gd")
const SQUAD_UPGRADE_SCRIPT := preload("res://scripts/LevelChallengeSystem/SquadUpgradeSystem.gd")
const INVENTORY_MANAGER_SCRIPT := preload("res://scripts/InventorySystem/InventoryManager.gd")
const EQUIPMENT_DROP_SYSTEM_SCRIPT := preload("res://scripts/InventorySystem/EquipmentDropSystem.gd")
const INVENTORY_HUD_SCRIPT := preload("res://scripts/InventorySystem/InventoryHUD.gd")
const EQUIPMENT_PICKUP_SCRIPT := preload("res://scripts/InventorySystem/EquipmentPickup.gd")
const GLOBAL_EFFECT_LIBRARY_SCRIPT := preload("res://scripts/GlobalEffectSystem/GlobalEffectDefinitionLibrary.gd")
const GLOBAL_EFFECT_MANAGER_SCRIPT := preload("res://scripts/GlobalEffectSystem/GlobalEffectManager.gd")
const GLOBAL_EFFECT_CONTEXT_SCRIPT := preload("res://scripts/GlobalEffectSystem/GlobalEffectContext.gd")
const HERO_BATTLE_APPEARANCE_SCENE := preload("res://assets/characters/hero.tscn")
const ROUTE_MAP_SCENE_PATH := "res://scenes/rougueMap/RouteMapUI.tscn"

const DEFAULT_GRID_WIDTH := 76
const DEFAULT_GRID_HEIGHT := 76
const TILE_WIDTH := 32.0
const TILE_HEIGHT := 16.0
const WAVE_WARNING_SECONDS := 3.0
const HERO_EQUIP_DROP_RADIUS := 46.0
const EQUIPMENT_SLOTS := ["weapon", "armor", "jewelry"]
const MOVE_COMMAND_SLOT := -1
const NO_HELD_COMMAND_SLOT := -9999

@export_range(0, 12, 1) var movable_target_count: int = 3
@export_dir var gameplay_config_root: String = "res://assets/JsonData"
@export var level_id: String = "survival_01"
@export_file("*.json") var tile_definition_path: String = "res://assets/JsonData/MapSystem/tile_types.json"
@export_dir var map_data_dir: String = "res://assets/JsonData/MapSystem/maps"
@export_file("*.tscn") var selected_map_path: String = ""
@export_file("*.json") var global_effect_definition_path: String = "res://assets/JsonData/GlobalEffectSystem/global_effects.json"
@export var selected_global_effect_ids: Array[String] = ["opening_banner", "spoils_contract", "martyr_flame", "skill_forge_marks"]

var world
var flow_manager
var batch_units
var hero_controller
var combat_manager
var level_manager
var map_system
var camera_system: Camera2D
var monster_configs: Array[Dictionary] = []
var _base_hero_configs: Array[Dictionary] = []
var hero_configs: Array[Dictionary] = []

var moving_targets: Array[Node2D] = []
var all_targets: Array[Node2D] = []
var core_target: Node2D
var _label: Label
var _fps_label: Label
var _countdown_label: Label
var _upcoming_label: Label
var _kills_label: Label
var _squad_label: Label
var _level_list_panel: ColorRect
var _map_option: OptionButton
var _map_choices: Array[Dictionary] = []
var _save_slot_option: OptionButton
var _save_summary_label: Label
var _save_choices: Array[Dictionary] = []
var _hero_info_panel: ColorRect
var _hero_info_portrait: TextureRect
var _hero_info_label: Label
var _active_skill_bar: VBoxContainer
var _active_skill_buttons: Array[Button] = []
var _active_skill_bar_hero_index: int = -2
var _active_skill_bar_signature: String = ""
var _held_active_skill_button: Button
var _held_active_skill_slot: int = NO_HELD_COMMAND_SLOT
var _dragging_active_skill_button: bool = false
var _ignored_active_skill_click_slot: int = NO_HELD_COMMAND_SLOT
var _static_map_view: Node2D
var combat_presentation: Node2D
var _ultimate_previous_cooldowns := PackedFloat32Array()
var _level_started: bool = false
var _level_ended: bool = false
var _level_failed: bool = false
var _level_time: float = 0.0
var _wave_states: Array[Dictionary] = []
var squad_upgrade
var inventory_manager
var equipment_drop_system
var _inventory_hud: Control
var _loot_fly_layer: CanvasLayer
var _equipment_compare_popup: ColorRect
var _equipment_compare_label: Label
var _hero_equipment: Array[Dictionary] = []
var _squad_upgrade_overlay: ColorRect
var _squad_upgrade_choices: HBoxContainer
var _squad_upgrade_active: bool = false
var _time_scale_before_squad_upgrade: float = 1.0
var _equipment_drag_time_stop_active: bool = false
var _time_scale_before_equipment_drag: float = 1.0
var _skill_time_stop_active: bool = false
var _time_scale_before_skill: float = 1.0
var _skill_time_stop_remaining: float = 0.0
var _last_unscaled_process_ticks_usec: int = 0
var _hero_portrait_textures: Array = []
var _hero_appearance_scenes: Array = []
var _hero_appearance_nodes: Array[Node2D] = []
var _hero_animation_players: Array[AnimationPlayer] = []
var _hero_previous_positions := PackedVector2Array()
var _hero_attack_remaining := PackedFloat32Array()
var _circle_crop_material: ShaderMaterial
var global_effect_library
var global_effect_manager
var global_effect_context
var _global_effect_hero_modifiers: Array[Dictionary] = []
var _global_effect_checkboxes: Dictionary = {}
var _last_emitted_squad_level: int = 1
var _global_effect_bar: HBoxContainer
var _global_effect_icon_buttons: Dictionary = {}
var _global_effect_popup_overlay: ColorRect
var _global_effect_popup_panel: ColorRect
var _global_effect_popup_title: Label
var _global_effect_popup_description: Label
var _roguelike_pending_battle: Dictionary = {}
var _battle_result_overlay: ColorRect
var _battle_result_title: Label
var _battle_result_stats: VBoxContainer
var _battle_result_confirm_button: Button
var _battle_result_confirmed: bool = false

func _ready() -> void:
	add_to_group("inventory_drop_receivers")
	_hide_authored_map_layers()
	_setup_level()
	_rebuild_world_for_selected_map()
	_setup_global_effect_library()
	_setup_map()
	_setup_camera()
	_setup_static_map_view()
	_setup_combat_presentation()
	_setup_label()
	_setup_level_ui()
	call_deferred("_start_pending_roguelike_battle")

func _process(delta: float) -> void:
	var unscaled_delta := _consume_unscaled_process_delta()
	if _skill_time_stop_active:
		_update_skill_time_stop(unscaled_delta)
	elif _level_started and not _level_ended:
		_level_time += delta
		if global_effect_manager:
			global_effect_manager.update(delta)
		hero_controller.update(delta)
		_update_ultimate_ready_notifications()
		flow_manager.update()
		_update_waves()
		_update_ultimate_preview()
		if not combat_manager.update_agents_and_combat(delta):
			batch_units.update_units(delta)
			combat_manager.update(delta)
		if combat_manager.is_core_destroyed():
			_end_level(true)
		if _level_time >= level_manager.get_duration_seconds():
			_end_level()
	_update_hero_appearance_animations(delta)
	_update_presentation_indicators()
	_update_level_ui()
	_update_label()
	queue_redraw()

func _consume_unscaled_process_delta() -> float:
	var now := Time.get_ticks_usec()
	if _last_unscaled_process_ticks_usec <= 0:
		_last_unscaled_process_ticks_usec = now
		return 0.0
	var delta := float(now - _last_unscaled_process_ticks_usec) / 1000000.0
	_last_unscaled_process_ticks_usec = now
	return clampf(delta, 0.0, 0.1)

func _begin_skill_time_stop(duration: float) -> void:
	if duration <= 0.0:
		return
	if _skill_time_stop_active:
		_skill_time_stop_remaining = maxf(_skill_time_stop_remaining, duration)
		return
	_skill_time_stop_active = true
	_time_scale_before_skill = Engine.time_scale
	_skill_time_stop_remaining = duration
	_last_unscaled_process_ticks_usec = Time.get_ticks_usec()
	Engine.time_scale = 0.0
	if combat_presentation and combat_presentation.has_method("set_use_unscaled_delta"):
		combat_presentation.set_use_unscaled_delta(true)

func _update_skill_time_stop(unscaled_delta: float) -> void:
	_skill_time_stop_remaining = maxf(0.0, _skill_time_stop_remaining - unscaled_delta)
	if combat_manager and combat_manager.has_method("update_active_skill_effects_only"):
		combat_manager.update_active_skill_effects_only(unscaled_delta)
	if _skill_time_stop_remaining <= 0.0:
		_end_skill_time_stop()

func _end_skill_time_stop() -> void:
	if not _skill_time_stop_active:
		return
	_skill_time_stop_active = false
	_skill_time_stop_remaining = 0.0
	if combat_presentation and combat_presentation.has_method("set_use_unscaled_delta"):
		combat_presentation.set_use_unscaled_delta(false)
	Engine.time_scale = _time_scale_before_skill

func _input(event: InputEvent) -> void:
	if _battle_result_overlay and _battle_result_overlay.visible:
		_clear_active_skill_button_hold()
		return
	if _squad_upgrade_active:
		_clear_active_skill_button_hold()
		return
	if _held_active_skill_slot == NO_HELD_COMMAND_SLOT:
		return
	if event is InputEventMouseMotion:
		if not _dragging_active_skill_button and is_instance_valid(_held_active_skill_button):
			if not _held_active_skill_button.get_global_rect().has_point(event.position):
				if _held_active_skill_slot == MOVE_COMMAND_SLOT:
					_dragging_active_skill_button = hero_controller != null and hero_controller.begin_move_pointer_drag()
				else:
					_dragging_active_skill_button = hero_controller != null and hero_controller.begin_active_skill_pointer_drag(_held_active_skill_slot)
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		var released_slot := _held_active_skill_slot
		if _dragging_active_skill_button and hero_controller:
			_ignored_active_skill_click_slot = released_slot
			if released_slot == MOVE_COMMAND_SLOT:
				hero_controller.release_move_pointer_drag(get_global_mouse_position())
			else:
				hero_controller.release_active_skill_pointer_drag(get_global_mouse_position())
			get_viewport().set_input_as_handled()
			call_deferred("_clear_ignored_active_skill_click", released_slot)
		_clear_active_skill_button_hold()

func _exit_tree() -> void:
	if flow_manager:
		flow_manager.cleanup()

func _setup_camera() -> void:
	camera_system = CAMERA_SYSTEM_SCRIPT.new()
	camera_system.name = "CameraDirector"
	camera_system.position = Vector2(660.0, 400.0)
	camera_system.zoom = Vector2(0.78, 0.78)
	camera_system.enabled = true
	camera_system.min_zoom = Vector2(0.58, 0.58)
	camera_system.max_zoom = Vector2(2.4, 2.4)
	camera_system.default_focus_zoom_multiplier = 1.22
	camera_system.set_ground_drag_validator(Callable(self, "_can_camera_ground_drag"))
	add_child(camera_system)
	camera_system.capture_default_view()
	camera_system.set_bounds_from_grid_world(world, 160.0)

func _can_camera_ground_drag(world_position: Vector2) -> bool:
	if _squad_upgrade_active:
		return false
	if _level_list_panel and _level_list_panel.visible:
		return false
	if hero_controller and (hero_controller.has_selected() or hero_controller.is_aiming_ultimate() or hero_controller.is_dragging_command()):
		return false
	for i in range(moving_targets.size()):
		var hero := moving_targets[i]
		if hero and is_instance_valid(hero) and hero.global_position.distance_squared_to(world_position) <= 34.0 * 34.0:
			return false
	return true

func _rebuild_world_for_selected_map() -> void:
	var size := _selected_map_size()
	world = GRID_WORLD_SCRIPT.new(size.x, size.y, TILE_WIDTH, TILE_HEIGHT, Vector2(650.0, -230.0))
	flow_manager = FLOW_MANAGER_SCRIPT.new(world)
	flow_manager.max_rebuilds_per_frame = 1
	flow_manager.target_cell_snap = 2

func _selected_map_size() -> Vector2i:
	var map_paths := _get_selected_map_paths()
	for path in map_paths:
		var metadata := _load_map_metadata(path)
		var width := int(metadata.get("width", 0))
		var height := int(metadata.get("height", 0))
		if width > 0 and height > 0:
			return Vector2i(width, height)
	return Vector2i(DEFAULT_GRID_WIDTH, DEFAULT_GRID_HEIGHT)

func _setup_level(selected_level_id: String = level_id) -> bool:
	if level_manager == null:
		level_manager = LEVEL_MANAGER_SCRIPT.new()
		add_child(level_manager)
	if not level_manager.setup(gameplay_config_root, selected_level_id):
		push_error("[BattleLevel] Failed to load gameplay config.")
		return false
	level_id = selected_level_id
	monster_configs = level_manager.get_monster_configs()
	var saved_hero_configs := _get_saved_hero_configs_for_battle()
	_base_hero_configs = saved_hero_configs if not saved_hero_configs.is_empty() else level_manager.get_hero_configs()
	_global_effect_hero_modifiers.clear()
	_reset_hero_equipment(_base_hero_configs.size())
	_apply_current_save_to_level_setup()
	_rebuild_hero_configs_from_equipment()
	_cache_hero_visual_textures()
	return true

func _get_saved_hero_configs_for_battle() -> Array[Dictionary]:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("has_current_save") or not save_manager.has_current_save():
		return []
	if not save_manager.has_method("get_current_hero_configs"):
		return []
	var database = level_manager.database if level_manager != null and level_manager.get("database") != null else null
	return save_manager.get_current_hero_configs(database)

func _setup_global_effect_library() -> void:
	if global_effect_library == null:
		global_effect_library = GLOBAL_EFFECT_LIBRARY_SCRIPT.new()
	if not global_effect_library.load_definitions(global_effect_definition_path):
		push_warning("[BattleLevel] Failed to load global effect config.")

func _setup_global_effect_manager() -> void:
	if global_effect_library == null:
		_setup_global_effect_library()
	if global_effect_context == null:
		global_effect_context = GLOBAL_EFFECT_CONTEXT_SCRIPT.new()
	if global_effect_manager == null:
		global_effect_manager = GLOBAL_EFFECT_MANAGER_SCRIPT.new()
		add_child(global_effect_manager)
		global_effect_manager.effect_added.connect(_on_global_effect_added)
		global_effect_manager.effect_removed.connect(_on_global_effect_removed)
	_refresh_global_effect_context()
	global_effect_manager.setup(global_effect_library, global_effect_context)
	_refresh_global_effect_bar()

func _refresh_global_effect_context() -> void:
	if global_effect_context == null:
		return
	global_effect_context.refresh({
		"scene": self,
		"combat_manager": combat_manager,
		"squad_upgrade": squad_upgrade,
		"inventory_manager": inventory_manager,
		"equipment_drop_system": equipment_drop_system
	})

func add_global_effect_hero_modifier(hero_index: int, modifiers: Dictionary, source_id: String = "") -> void:
	if hero_index < 0 or hero_index >= _base_hero_configs.size() or modifiers.is_empty():
		return
	_global_effect_hero_modifiers.append({
		"hero_index": hero_index,
		"modifiers": modifiers.duplicate(true),
		"source_id": source_id
	})
	_rebuild_hero_configs_from_equipment()

func _apply_global_effect_modifiers(configs: Array[Dictionary]) -> void:
	for entry in _global_effect_hero_modifiers:
		var hero_index := int(entry.get("hero_index", -1))
		if hero_index < 0 or hero_index >= configs.size():
			continue
		var config := configs[hero_index]
		var modifiers: Dictionary = entry.get("modifiers", {})
		for key in modifiers.keys():
			var modifier_name := str(key)
			if modifier_name.ends_with("_multiplier"):
				var stat_name := modifier_name.trim_suffix("_multiplier")
				config[stat_name] = float(config.get(stat_name, 0.0)) * float(modifiers[key])
			elif modifier_name.ends_with("_flat"):
				var stat_name := modifier_name.trim_suffix("_flat")
				config[stat_name] = float(config.get(stat_name, 0.0)) + float(modifiers[key])
			else:
				config[modifier_name] = float(config.get(modifier_name, 0.0)) + float(modifiers[key])
		configs[hero_index] = config

func _setup_targets() -> void:
	moving_targets.clear()
	all_targets.clear()
	_hero_appearance_nodes.clear()
	_hero_animation_players.clear()
	_hero_previous_positions.resize(0)
	_hero_attack_remaining.resize(0)
	core_target = null

	var core_config: Dictionary = level_manager.get_core_config()
	core_target = Node2D.new()
	core_target.name = "CoreTarget"
	core_target.global_position = _resolve_target_position(world.cell_to_world(core_config.get("cell", Vector2i(58, 48))))
	add_child(core_target)

	var hero_count := hero_configs.size()
	if hero_count <= 0:
		hero_count = movable_target_count
	for i in range(hero_count):
		var target := Node2D.new()
		target.name = "HeroTarget%d" % i
		target.global_position = _hero_respawn_position(i)
		_add_hero_appearance(target, i)
		add_child(target)
		moving_targets.append(target)
		all_targets.append(target)

	_hero_previous_positions.resize(moving_targets.size())
	_hero_attack_remaining.resize(moving_targets.size())
	_hero_attack_remaining.fill(0.0)
	for i in range(moving_targets.size()):
		_hero_previous_positions[i] = moving_targets[i].global_position

	all_targets.append(core_target)

	hero_controller = HERO_CONTROL_SCRIPT.new()
	add_child(hero_controller)
	hero_controller.setup(world, moving_targets, Callable(self, "_resolve_target_position"), hero_configs)
	if camera_system:
		hero_controller.set_camera_system(camera_system)
	hero_controller.ultimate_feedback.connect(_on_ultimate_feedback)
	hero_controller.active_skill_cast.connect(_on_active_skill_cast)
	_reset_ultimate_cooldown_tracking()

func _setup_navigation() -> void:
	for type_id in range(monster_configs.size()):
		flow_manager.add_layer(
			type_id,
			_clearance_for_radius(float(monster_configs[type_id].get("radius", 8.0))),
			bool(monster_configs[type_id].get("can_destroy_obstacles", false)),
			map_system
		)
	flow_manager.set_targets(all_targets)

func _setup_map() -> void:
	map_system = MAP_SYSTEM_SCRIPT.new()
	add_child(map_system)
	map_system.navigation_changed.connect(_on_map_navigation_changed)
	if not map_system.setup(world, tile_definition_path, _get_selected_map_paths()):
		push_error("[BattleLevel] Failed to load level map.")
	elif selected_map_path.is_empty():
		selected_map_path = map_system.current_map_path

func _setup_units() -> void:
	batch_units = BATCH_AGENT_MANAGER_SCRIPT.new()
	add_child(batch_units)
	batch_units.set_map_system(map_system)
	var capacity: int = maxi(1, level_manager.get_total_scheduled_monster_count())
	batch_units.setup(world, flow_manager, capacity, monster_configs, moving_targets.size(), false)

func _setup_combat() -> void:
	combat_manager = COMBAT_MANAGER_SCRIPT.new()
	add_child(combat_manager)
	var combat_agents = batch_units.get_active_agent_manager() if batch_units.has_method("get_active_agent_manager") else batch_units
	combat_manager.setup(moving_targets, hero_configs, combat_agents, monster_configs, core_target, level_manager.get_core_config(), Callable(self, "_hero_respawn_position"))
	_apply_saved_roguelike_health_to_combat()
	combat_manager.combat_effect_spawned.connect(_on_combat_effect_spawned)
	combat_manager.active_skill_cooldowns_reduced.connect(_on_active_skill_cooldowns_reduced)
	combat_manager.damage_number_events.connect(_on_damage_number_events)
	combat_manager.hero_died.connect(_on_hero_died)
	combat_manager.hero_attack_started.connect(_on_hero_attack_started)
	combat_manager.monster_killed_at.connect(_on_monster_killed_at_for_inventory)
	combat_manager.hero_skill_upgraded.connect(_on_hero_skill_upgraded_for_global_effects)
	hero_controller.set_active_skill_cooldown_provider(Callable(combat_manager, "get_active_skill_cooldown"))
	hero_controller.set_hero_energy_provider(Callable(combat_manager, "get_hero_energy"))
	hero_controller.set_hero_action_provider(Callable(combat_manager, "get_hero_action_points"))
	hero_controller.set_hero_action_consumer(Callable(combat_manager, "consume_hero_action_point"))
	hero_controller.set_hero_alive_provider(Callable(combat_manager, "is_hero_alive"))
	_setup_squad_upgrade()
	_refresh_global_effect_context()

func _setup_inventory_system() -> void:
	if inventory_manager == null:
		inventory_manager = INVENTORY_MANAGER_SCRIPT.new()
		add_child(inventory_manager)
		inventory_manager.setup(8, 6)
	if equipment_drop_system == null:
		equipment_drop_system = EQUIPMENT_DROP_SYSTEM_SCRIPT.new()
		equipment_drop_system.load_definitions("%s/CombatSystem/equipment.json" % gameplay_config_root.trim_suffix("/"))
	_refresh_global_effect_context()

func _reset_hero_equipment(hero_count: int) -> void:
	_hero_equipment.clear()
	for _i in range(hero_count):
		_hero_equipment.append({
			"weapon": {},
			"armor": {},
			"jewelry": {}
		})

func _rebuild_hero_configs_from_equipment() -> void:
	var configs: Array[Dictionary] = []
	for hero_index in range(_base_hero_configs.size()):
		var config := _base_hero_configs[hero_index].duplicate(true)
		var equipment: Array[Dictionary] = []
		for slot in EQUIPMENT_SLOTS:
			var item: Dictionary = _hero_equipment[hero_index].get(slot, {}) if hero_index < _hero_equipment.size() else {}
			if not item.is_empty():
				equipment.append(item)
		config["equipment"] = equipment
		configs.append(config)
	hero_configs = HERO_COMBAT_RESOLVER.resolve_all(configs)
	_apply_global_effect_modifiers(hero_configs)
	if hero_controller:
		hero_controller.hero_configs = hero_configs
	if combat_manager:
		if combat_manager.skill_runtime:
			combat_manager.skill_runtime.base_hero_configs = hero_configs.duplicate(true)
			combat_manager.skill_runtime._rebuild_effective_configs()
		else:
			combat_manager.apply_skill_hero_configs(hero_configs)

func _setup_squad_upgrade() -> void:
	squad_upgrade = SQUAD_UPGRADE_SCRIPT.new()
	add_child(squad_upgrade)
	var upgrade_config: Dictionary = level_manager.get_squad_upgrade_config()
	squad_upgrade.base_required_experience = maxi(1, int(upgrade_config.get("base_required_experience", squad_upgrade.base_required_experience)))
	squad_upgrade.required_experience_growth = maxi(0, int(upgrade_config.get("required_experience_growth", squad_upgrade.required_experience_growth)))
	squad_upgrade.setup(combat_manager)
	_last_emitted_squad_level = squad_upgrade.squad_level
	combat_manager.monster_killed.connect(squad_upgrade.add_experience)
	squad_upgrade.progress_changed.connect(_on_squad_progress_changed_for_global_effects)
	squad_upgrade.upgrade_choices_ready.connect(_on_squad_upgrade_choices_ready)
	squad_upgrade.upgrade_applied.connect(_on_squad_upgrade_applied)
	squad_upgrade.upgrade_queue_finished.connect(_on_squad_upgrade_queue_finished)

func _setup_label() -> void:
	_label = Label.new()
	_label.position = Vector2(16.0, 16.0)
	_label.add_theme_font_size_override("font_size", 18)
	add_child(_label)

func _setup_static_map_view() -> void:
	_static_map_view = MAP_VIEW_SCRIPT.new()
	_static_map_view.name = "RuntimeMapView"
	_static_map_view.z_index = -100
	add_child(_static_map_view)
	_static_map_view.setup(map_system)

func _setup_combat_presentation() -> void:
	combat_presentation = COMBAT_PRESENTATION_SCRIPT.new()
	combat_presentation.z_index = 80
	add_child(combat_presentation)
	if combat_presentation.has_method("set_camera_system"):
		combat_presentation.set_camera_system(camera_system)

func _setup_level_ui() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "LevelHUD"
	add_child(canvas)
	_loot_fly_layer = CanvasLayer.new()
	_loot_fly_layer.name = "LootFlyLayer"
	_loot_fly_layer.layer = 20
	add_child(_loot_fly_layer)

	_fps_label = Label.new()
	_fps_label.add_theme_font_size_override("font_size", 18)
	_fps_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_fps_label.offset_left = 14.0
	_fps_label.offset_top = 8.0
	_fps_label.offset_right = 140.0
	_fps_label.offset_bottom = 34.0
	canvas.add_child(_fps_label)

	_countdown_label = Label.new()
	_countdown_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_countdown_label.add_theme_font_size_override("font_size", 28)
	_countdown_label.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_countdown_label.offset_top = 10.0
	_countdown_label.offset_bottom = 48.0
	canvas.add_child(_countdown_label)

	_upcoming_label = Label.new()
	_upcoming_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_upcoming_label.add_theme_font_size_override("font_size", 16)
	_upcoming_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_upcoming_label.offset_left = -380.0
	_upcoming_label.offset_top = 16.0
	_upcoming_label.offset_right = -18.0
	_upcoming_label.offset_bottom = 130.0
	canvas.add_child(_upcoming_label)

	_kills_label = Label.new()
	_kills_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_kills_label.add_theme_font_size_override("font_size", 18)
	_kills_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_kills_label.offset_left = -300.0
	_kills_label.offset_top = 136.0
	_kills_label.offset_right = -18.0
	_kills_label.offset_bottom = 170.0
	canvas.add_child(_kills_label)

	_squad_label = Label.new()
	_squad_label.add_theme_font_size_override("font_size", 17)
	_squad_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_squad_label.offset_left = 14.0
	_squad_label.offset_top = 36.0
	_squad_label.offset_right = 320.0
	_squad_label.offset_bottom = 64.0
	canvas.add_child(_squad_label)

	_setup_global_effect_hud(canvas)
	_setup_level_list(canvas)

	_hero_info_panel = ColorRect.new()
	_hero_info_panel.color = Color(0.035, 0.04, 0.05, 0.76)
	_hero_info_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_hero_info_panel.offset_left = 14.0
	_hero_info_panel.offset_top = -286.0
	_hero_info_panel.offset_right = 500.0
	_hero_info_panel.offset_bottom = -14.0
	canvas.add_child(_hero_info_panel)

	_hero_info_portrait = TextureRect.new()
	_hero_info_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_hero_info_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_hero_info_portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hero_info_portrait.material = _get_circle_crop_material()
	_hero_info_portrait.position = Vector2(12.0, 14.0)
	_hero_info_portrait.size = Vector2(82.0, 82.0)
	_hero_info_portrait.visible = false
	_hero_info_panel.add_child(_hero_info_portrait)

	_hero_info_label = Label.new()
	_hero_info_label.add_theme_font_size_override("font_size", 14)
	_hero_info_label.add_theme_color_override("font_color", Color(0.92, 0.94, 0.9))
	_hero_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hero_info_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hero_info_label.offset_left = 12.0
	_hero_info_label.offset_top = 10.0
	_hero_info_label.offset_right = -12.0
	_hero_info_label.offset_bottom = -10.0
	_hero_info_panel.add_child(_hero_info_label)

	_active_skill_bar = VBoxContainer.new()
	_active_skill_bar.add_theme_constant_override("separation", 8)
	_active_skill_bar.visible = false
	canvas.add_child(_active_skill_bar)

	_setup_squad_upgrade_overlay(canvas)
	_setup_equipment_compare_popup(canvas)
	_setup_inventory_hud(canvas)
	_setup_battle_result_overlay(canvas)

func _setup_battle_result_overlay(canvas: CanvasLayer) -> void:
	_battle_result_overlay = ColorRect.new()
	_battle_result_overlay.name = "BattleResultOverlay"
	_battle_result_overlay.color = Color(0.0, 0.0, 0.0, 0.66)
	_battle_result_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_battle_result_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_battle_result_overlay.visible = false
	canvas.add_child(_battle_result_overlay)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(480.0, 360.0)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -240.0
	panel.offset_top = -180.0
	panel.offset_right = 240.0
	panel.offset_bottom = 180.0
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.025, 0.03, 0.04, 0.96)
	style.border_color = Color(0.76, 0.66, 0.42, 0.92)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.content_margin_left = 24.0
	style.content_margin_top = 22.0
	style.content_margin_right = 24.0
	style.content_margin_bottom = 22.0
	panel.add_theme_stylebox_override("panel", style)
	_battle_result_overlay.add_child(panel)

	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 14)
	panel.add_child(layout)

	_battle_result_title = Label.new()
	_battle_result_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_battle_result_title.add_theme_font_size_override("font_size", 30)
	_battle_result_title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.5))
	layout.add_child(_battle_result_title)

	var separator := HSeparator.new()
	layout.add_child(separator)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	layout.add_child(scroll)

	_battle_result_stats = VBoxContainer.new()
	_battle_result_stats.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_battle_result_stats.add_theme_constant_override("separation", 8)
	scroll.add_child(_battle_result_stats)

	_battle_result_confirm_button = Button.new()
	_battle_result_confirm_button.text = "确认"
	_battle_result_confirm_button.custom_minimum_size = Vector2(180.0, 46.0)
	_battle_result_confirm_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_battle_result_confirm_button.add_theme_font_size_override("font_size", 20)
	_battle_result_confirm_button.pressed.connect(_on_battle_result_confirmed)
	layout.add_child(_battle_result_confirm_button)

func _setup_global_effect_hud(canvas: CanvasLayer) -> void:
	_global_effect_bar = HBoxContainer.new()
	_global_effect_bar.name = "RelicBar"
	_global_effect_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	_global_effect_bar.add_theme_constant_override("separation", 8)
	_global_effect_bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_global_effect_bar.offset_left = 360.0
	_global_effect_bar.offset_top = 52.0
	_global_effect_bar.offset_right = -360.0
	_global_effect_bar.offset_bottom = 98.0
	_global_effect_bar.visible = false
	canvas.add_child(_global_effect_bar)

	_global_effect_popup_overlay = ColorRect.new()
	_global_effect_popup_overlay.name = "RelicPopupOverlay"
	_global_effect_popup_overlay.color = Color(0.0, 0.0, 0.0, 0.0)
	_global_effect_popup_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_global_effect_popup_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_global_effect_popup_overlay.visible = false
	_global_effect_popup_overlay.gui_input.connect(_on_global_effect_popup_overlay_input)
	canvas.add_child(_global_effect_popup_overlay)

	_global_effect_popup_panel = ColorRect.new()
	_global_effect_popup_panel.color = Color(0.025, 0.03, 0.04, 0.96)
	_global_effect_popup_panel.custom_minimum_size = Vector2(300.0, 140.0)
	_global_effect_popup_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_global_effect_popup_panel.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			get_viewport().set_input_as_handled()
	)
	_global_effect_popup_overlay.add_child(_global_effect_popup_panel)

	var popup_layout := VBoxContainer.new()
	popup_layout.add_theme_constant_override("separation", 8)
	popup_layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	popup_layout.offset_left = 14.0
	popup_layout.offset_top = 12.0
	popup_layout.offset_right = -14.0
	popup_layout.offset_bottom = -12.0
	_global_effect_popup_panel.add_child(popup_layout)

	_global_effect_popup_title = Label.new()
	_global_effect_popup_title.add_theme_font_size_override("font_size", 19)
	_global_effect_popup_title.add_theme_color_override("font_color", Color(1.0, 0.82, 0.42))
	popup_layout.add_child(_global_effect_popup_title)

	_global_effect_popup_description = Label.new()
	_global_effect_popup_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_global_effect_popup_description.add_theme_font_size_override("font_size", 15)
	_global_effect_popup_description.add_theme_color_override("font_color", Color(0.92, 0.94, 0.9))
	_global_effect_popup_description.size_flags_vertical = Control.SIZE_EXPAND_FILL
	popup_layout.add_child(_global_effect_popup_description)

func _setup_inventory_hud(canvas: CanvasLayer) -> void:
	_setup_inventory_system()
	_inventory_hud = Control.new()
	_inventory_hud.set_script(INVENTORY_HUD_SCRIPT)
	canvas.add_child(_inventory_hud)
	_inventory_hud.setup(inventory_manager)
	_inventory_hud.connect("item_drag_released", Callable(self, "_on_inventory_item_drag_released"))
	_inventory_hud.connect("item_drag_hovered", Callable(self, "_on_inventory_item_drag_hovered"))
	_inventory_hud.connect("item_drag_left_inventory", Callable(self, "_begin_equipment_drag_time_stop"))
	_inventory_hud.connect("item_drag_finished", Callable(self, "_on_inventory_item_drag_finished"))
	_apply_current_save_to_inventory()

func _setup_equipment_compare_popup(canvas: CanvasLayer) -> void:
	_equipment_compare_popup = ColorRect.new()
	_equipment_compare_popup.color = Color(0.025, 0.03, 0.04, 0.96)
	_equipment_compare_popup.visible = false
	_equipment_compare_popup.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_equipment_compare_popup.custom_minimum_size = Vector2(270.0, 156.0)
	canvas.add_child(_equipment_compare_popup)

	_equipment_compare_label = Label.new()
	_equipment_compare_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_equipment_compare_label.add_theme_font_size_override("font_size", 14)
	_equipment_compare_label.add_theme_color_override("font_color", Color(0.92, 0.94, 0.9))
	_equipment_compare_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_equipment_compare_label.offset_left = 12.0
	_equipment_compare_label.offset_top = 10.0
	_equipment_compare_label.offset_right = -12.0
	_equipment_compare_label.offset_bottom = -10.0
	_equipment_compare_popup.add_child(_equipment_compare_label)

func _setup_level_list(canvas: CanvasLayer) -> void:
	_level_list_panel = ColorRect.new()
	_level_list_panel.color = Color(0.025, 0.03, 0.04, 0.92)
	_level_list_panel.set_anchors_preset(Control.PRESET_CENTER)
	_level_list_panel.offset_left = -350.0
	_level_list_panel.offset_top = -340.0
	_level_list_panel.offset_right = 350.0
	_level_list_panel.offset_bottom = 340.0
	canvas.add_child(_level_list_panel)

	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 10)
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layout.offset_left = 18.0
	layout.offset_top = 16.0
	layout.offset_right = -18.0
	layout.offset_bottom = -16.0
	_level_list_panel.add_child(layout)

	var title := Label.new()
	title.text = "选择挑战关卡"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 24)
	layout.add_child(title)

	var separator := HSeparator.new()
	layout.add_child(separator)

	_setup_save_selector(layout)

	var save_separator := HSeparator.new()
	layout.add_child(save_separator)

	_setup_global_effect_selector(layout)

	var level_separator := HSeparator.new()
	layout.add_child(level_separator)

	_setup_map_selector(layout)

	var map_separator := HSeparator.new()
	layout.add_child(map_separator)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	layout.add_child(scroll)

	var choices := VBoxContainer.new()
	choices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choices.add_theme_constant_override("separation", 8)
	scroll.add_child(choices)

	for choice in level_manager.get_level_choices():
		var button := Button.new()
		button.custom_minimum_size = Vector2(0.0, 54.0)
		button.add_theme_font_size_override("font_size", 16)
		button.text = "%s\n持续 %s  地图变体 %d" % [
			str(choice.get("name", choice.get("id", "未命名关卡"))),
			_format_time(float(choice.get("duration_seconds", 0.0))),
			int(choice.get("map_count", 0))
		]
		button.tooltip_text = "开始 %s" % str(choice.get("id", ""))
		button.pressed.connect(_start_level.bind(str(choice.get("id", ""))))
		choices.add_child(button)

func _setup_map_selector(parent: VBoxContainer) -> void:
	var title := Label.new()
	title.text = "选择地图"
	title.add_theme_font_size_override("font_size", 18)
	parent.add_child(title)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(row)

	_map_option = OptionButton.new()
	_map_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_option.custom_minimum_size = Vector2(0.0, 36.0)
	_map_option.item_selected.connect(_on_map_selected)
	row.add_child(_map_option)

	var refresh_button := Button.new()
	refresh_button.text = "刷新"
	refresh_button.custom_minimum_size = Vector2(74.0, 36.0)
	refresh_button.pressed.connect(_refresh_map_selector.bind(true))
	row.add_child(refresh_button)

	_refresh_map_selector(false)

func _refresh_map_selector(reload_preview: bool = false) -> void:
	if _map_option == null:
		return
	_map_choices = _get_available_map_choices()
	if _map_choices.is_empty():
		for path in level_manager.get_map_paths():
			_map_choices.append(_make_map_choice(str(path)))
	_map_option.clear()
	var selected_index := 0
	for i in range(_map_choices.size()):
		var choice: Dictionary = _map_choices[i]
		_map_option.add_item(str(choice.get("label", choice.get("path", ""))))
		if str(choice.get("path", "")) == selected_map_path:
			selected_index = i
	if not _map_choices.is_empty():
		_map_option.select(selected_index)
		selected_map_path = str(_map_choices[selected_index].get("path", ""))
		if reload_preview:
			_load_selected_map_preview()

func _get_available_map_choices() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var dir := DirAccess.open(map_data_dir)
	if dir == null:
		return result
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while not file_name.is_empty():
		if not dir.current_is_dir() and file_name.ends_with(".tscn"):
			result.append(_make_map_choice("%s/%s" % [map_data_dir.trim_suffix("/"), file_name]))
		file_name = dir.get_next()
	dir.list_dir_end()
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("label", "")) < str(b.get("label", ""))
	)
	return result

func _make_map_choice(path: String) -> Dictionary:
	var map_name := path.get_file().get_basename()
	var parsed := _load_map_metadata(path)
	if not parsed.is_empty():
		map_name = str(parsed.get("name", parsed.get("id", map_name)))
	return {
		"path": path,
		"label": "%s  (%s)" % [map_name, path.get_file()]
	}

func _load_map_metadata(path: String) -> Dictionary:
	if path.ends_with(".tscn") or path.ends_with(".scn"):
		return _load_scene_map_metadata(path)
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	var parsed = JSON.parse_string(file.get_as_text()) if file else null
	return parsed if parsed is Dictionary else {}

func _load_scene_map_metadata(path: String) -> Dictionary:
	var packed_scene: PackedScene = load(path) if ResourceLoader.exists(path) else null
	if packed_scene == null:
		return {}
	var scene_root := packed_scene.instantiate()
	if scene_root == null:
		return {}
	var tile_layers := _collect_scene_map_tile_layers(scene_root)
	var used_rect := _combined_scene_map_used_rect(tile_layers)
	scene_root.free()
	if used_rect.size.x <= 0 or used_rect.size.y <= 0:
		return {}
	return {
		"id": path.get_file().get_basename(),
		"name": path.get_file().get_basename(),
		"width": used_rect.size.x,
		"height": used_rect.size.y
	}

func _collect_scene_map_tile_layers(scene_root: Node) -> Array[TileMapLayer]:
	var result: Array[TileMapLayer] = []
	for layer_name in ["TileMap_Base", "TileMap_Obstacle", "TileMap_Ground"]:
		var layer := _find_scene_child_by_name(scene_root, layer_name)
		if layer is TileMapLayer:
			result.append(layer)
	return result

func _combined_scene_map_used_rect(tile_layers: Array[TileMapLayer]) -> Rect2i:
	var has_rect := false
	var combined := Rect2i()
	for tile_layer in tile_layers:
		var rect := tile_layer.get_used_rect()
		if rect.size.x <= 0 or rect.size.y <= 0:
			continue
		if not has_rect:
			combined = rect
			has_rect = true
		else:
			combined = combined.merge(rect)
	return combined

func _find_scene_child_by_name(node: Node, child_name: String) -> Node:
	if node.name == child_name:
		return node
	for child in node.get_children():
		var found := _find_scene_child_by_name(child, child_name)
		if found:
			return found
	return null

func _on_map_selected(index: int) -> void:
	if index < 0 or index >= _map_choices.size():
		return
	selected_map_path = str(_map_choices[index].get("path", ""))
	if not _level_started:
		_load_selected_map_preview()

func _load_selected_map_preview() -> void:
	if map_system == null or selected_map_path.is_empty():
		return
	_rebuild_world_for_selected_map()
	var selected_map_paths: Array[String] = [selected_map_path]
	if not map_system.setup(world, tile_definition_path, selected_map_paths):
		push_error("[BattleLevel] Failed to preview selected map: %s" % selected_map_path)
		return
	if camera_system:
		camera_system.set_bounds_from_grid_world(world, 160.0)
	if _static_map_view:
		_static_map_view.setup(map_system)

func _get_selected_map_paths() -> Array[String]:
	_sync_selected_map_from_option()
	if not selected_map_path.is_empty():
		return [selected_map_path]
	return level_manager.get_map_paths()

func _sync_selected_map_from_option() -> void:
	if _map_option == null or _map_choices.is_empty():
		return
	var index := _map_option.selected
	if index < 0 or index >= _map_choices.size():
		return
	selected_map_path = str(_map_choices[index].get("path", selected_map_path))

func _hide_authored_map_layers() -> void:
	for child in get_children():
		if child.name == "RuntimeMapView":
			continue
		_hide_authored_map_layers_recursive(child)

func _hide_authored_map_layers_recursive(node: Node) -> void:
	if node is TileMapLayer and str(node.name) in ["TileMap_Base", "TileMap_Obstacle", "TileMap_Ground"]:
		node.visible = false
		return
	for child in node.get_children():
		_hide_authored_map_layers_recursive(child)

func _setup_save_selector(parent: VBoxContainer) -> void:
	var title := Label.new()
	title.text = "选择存档"
	title.add_theme_font_size_override("font_size", 18)
	parent.add_child(title)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	parent.add_child(row)

	_save_slot_option = OptionButton.new()
	_save_slot_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_save_slot_option.custom_minimum_size = Vector2(0.0, 36.0)
	_save_slot_option.item_selected.connect(_on_save_slot_selected)
	row.add_child(_save_slot_option)

	var refresh_button := Button.new()
	refresh_button.text = "刷新"
	refresh_button.custom_minimum_size = Vector2(74.0, 36.0)
	refresh_button.pressed.connect(_refresh_save_selector)
	row.add_child(refresh_button)

	_save_summary_label = Label.new()
	_save_summary_label.add_theme_font_size_override("font_size", 13)
	_save_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(_save_summary_label)

	_refresh_save_selector()

func _refresh_save_selector() -> void:
	if _save_slot_option == null:
		return
	_save_choices = []
	_save_slot_option.clear()
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("list_saves"):
		_save_summary_label.text = "SaveGameManager 未加载"
		return
	_save_choices = save_manager.list_saves()
	if _save_choices.is_empty():
		_save_summary_label.text = "未找到存档文件"
		return
	var selected_index := 0
	var current_slot := str(save_manager.current_save_data.get("slot_id", "")) if save_manager.has_method("has_current_save") and save_manager.has_current_save() else ""
	for i in range(_save_choices.size()):
		var save := _save_choices[i]
		var slot_id := str(save.get("slot_id", ""))
		if slot_id == current_slot:
			selected_index = i
		_save_slot_option.add_item("%s  英雄%d  遗物%d" % [
			str(save.get("display_name", slot_id)),
			int(save.get("hero_count", 0)),
			int(save.get("relic_count", 0))
		])
		_save_slot_option.set_item_metadata(i, slot_id)
	_save_slot_option.select(selected_index)
	_load_save_choice(selected_index)

func _on_save_slot_selected(index: int) -> void:
	_load_save_choice(index)

func _load_save_choice(index: int) -> void:
	if index < 0 or index >= _save_choices.size():
		return
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("load_save_by_slot"):
		return
	var slot_id := str(_save_slot_option.get_item_metadata(index))
	if not save_manager.load_save_by_slot(slot_id):
		_save_summary_label.text = "读取存档失败：%s" % slot_id
		return
	_sync_selected_save_to_scene()
	var save := _save_choices[index]
	_save_summary_label.text = "当前存档：%s\n路径：%s" % [
		str(save.get("display_name", slot_id)),
		str(save.get("path", ""))
	]

func _sync_selected_save_to_scene() -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("has_current_save") or not save_manager.has_current_save():
		return
	var effect_ids: Array[String] = save_manager.get_current_global_effect_ids() if save_manager.has_method("get_current_global_effect_ids") else []
	if not effect_ids.is_empty():
		selected_global_effect_ids = effect_ids
	for effect_id in _global_effect_checkboxes.keys():
		var checkbox: CheckBox = _global_effect_checkboxes[effect_id]
		checkbox.button_pressed = selected_global_effect_ids.has(str(effect_id))
	_apply_current_save_to_inventory()
	if not _level_started:
		_setup_level(level_id)

func _apply_current_save_to_level_setup() -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("has_current_save") or not save_manager.has_current_save():
		return
	if save_manager.has_method("get_current_hero_equipment"):
		_hero_equipment = save_manager.get_current_hero_equipment(_base_hero_configs.size())
	var effect_ids: Array[String] = save_manager.get_current_global_effect_ids() if save_manager.has_method("get_current_global_effect_ids") else []
	if not effect_ids.is_empty():
		selected_global_effect_ids = effect_ids

func _apply_current_save_to_inventory() -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or inventory_manager == null:
		return
	if save_manager.has_method("apply_current_to_inventory_manager") and save_manager.has_method("has_current_save") and save_manager.has_current_save():
		save_manager.apply_current_to_inventory_manager(inventory_manager)

func _setup_global_effect_selector(parent: VBoxContainer) -> void:
	if global_effect_library == null:
		_setup_global_effect_library()
	_global_effect_checkboxes.clear()
	var title := Label.new()
	title.text = "选择遗物（可多选）"
	title.add_theme_font_size_override("font_size", 18)
	parent.add_child(title)

	var relic_scroll := ScrollContainer.new()
	relic_scroll.custom_minimum_size = Vector2(0.0, 158.0)
	relic_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(relic_scroll)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	relic_scroll.add_child(grid)

	for definition in global_effect_library.get_all_definitions(false):
		var effect_id := str(definition.get("id", ""))
		var checkbox := CheckBox.new()
		checkbox.text = "%s  %s" % [
			str(definition.get("relic_name", definition.get("name", effect_id))),
			str(definition.get("description", ""))
		]
		checkbox.tooltip_text = str(definition.get("description", ""))
		checkbox.button_pressed = selected_global_effect_ids.has(effect_id)
		checkbox.add_theme_font_size_override("font_size", 13)
		checkbox.custom_minimum_size = Vector2(300.0, 34.0)
		checkbox.toggled.connect(_on_global_effect_checkbox_toggled.bind(effect_id))
		grid.add_child(checkbox)
		_global_effect_checkboxes[effect_id] = checkbox

func _on_global_effect_checkbox_toggled(pressed: bool, effect_id: String) -> void:
	if pressed:
		if not selected_global_effect_ids.has(effect_id):
			selected_global_effect_ids.append(effect_id)
	else:
		selected_global_effect_ids.erase(effect_id)

func _refresh_global_effect_bar() -> void:
	if _global_effect_bar == null:
		return
	for child in _global_effect_bar.get_children():
		_global_effect_bar.remove_child(child)
		child.queue_free()
	_global_effect_icon_buttons.clear()
	if global_effect_manager == null:
		_global_effect_bar.visible = false
		return
	var active_ids: Array[String] = global_effect_manager.get_active_effect_ids()
	_global_effect_bar.visible = _level_started and not active_ids.is_empty()
	for effect_id in active_ids:
		var definition := _global_effect_definition(effect_id)
		var relic_name := str(definition.get("relic_name", definition.get("name", effect_id)))
		var button := Button.new()
		button.custom_minimum_size = Vector2(42.0, 42.0)
		button.tooltip_text = "%s\n%s" % [relic_name, str(definition.get("description", ""))]
		button.text = relic_name.substr(0, 1)
		button.add_theme_font_size_override("font_size", 19)
		_style_global_effect_icon_button(button, _global_effect_icon_color(effect_id))
		button.pressed.connect(_show_global_effect_popup.bind(effect_id, button))
		_global_effect_bar.add_child(button)
		_global_effect_icon_buttons[effect_id] = button

func _global_effect_definition(effect_id: String) -> Dictionary:
	if global_effect_manager and global_effect_manager.active_effects.has(effect_id):
		return global_effect_manager.active_effects[effect_id]
	if global_effect_library:
		return global_effect_library.get_definition(effect_id)
	return {}

func _style_global_effect_icon_button(button: Button, color: Color) -> void:
	var states := {
		"normal": color,
		"hover": color.lightened(0.12),
		"pressed": color.darkened(0.12),
		"disabled": color.darkened(0.35)
	}
	for state in states.keys():
		var style := StyleBoxFlat.new()
		style.bg_color = states[state]
		style.border_color = Color(1.0, 0.86, 0.42, 0.88)
		style.set_border_width_all(2)
		style.set_corner_radius_all(5)
		button.add_theme_stylebox_override(state, style)
	button.add_theme_color_override("font_color", Color(0.98, 0.96, 0.86))
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	button.add_theme_color_override("font_pressed_color", Color.WHITE)

func _global_effect_icon_color(effect_id: String) -> Color:
	var palette := [
		Color(0.42, 0.18, 0.16, 0.96),
		Color(0.18, 0.34, 0.28, 0.96),
		Color(0.18, 0.27, 0.46, 0.96),
		Color(0.38, 0.28, 0.12, 0.96),
		Color(0.32, 0.22, 0.42, 0.96),
		Color(0.16, 0.38, 0.42, 0.96)
	]
	return palette[absi(hash(effect_id)) % palette.size()]

func _show_global_effect_popup(effect_id: String, source_button: Button) -> void:
	if _global_effect_popup_overlay == null or _global_effect_popup_panel == null:
		return
	var definition := _global_effect_definition(effect_id)
	var relic_name := str(definition.get("relic_name", definition.get("name", effect_id)))
	_global_effect_popup_title.text = relic_name
	_global_effect_popup_description.text = str(definition.get("description", ""))
	_global_effect_popup_panel.size = Vector2(310.0, 142.0)
	var source_rect := source_button.get_global_rect()
	var desired_position := Vector2(source_rect.position.x + source_rect.size.x * 0.5 - _global_effect_popup_panel.size.x * 0.5, source_rect.end.y + 10.0)
	var viewport_size := get_viewport_rect().size
	desired_position.x = clampf(desired_position.x, 8.0, maxf(8.0, viewport_size.x - _global_effect_popup_panel.size.x - 8.0))
	desired_position.y = clampf(desired_position.y, 8.0, maxf(8.0, viewport_size.y - _global_effect_popup_panel.size.y - 8.0))
	_global_effect_popup_panel.position = desired_position
	_global_effect_popup_overlay.visible = true

func _hide_global_effect_popup() -> void:
	if _global_effect_popup_overlay:
		_global_effect_popup_overlay.visible = false

func _on_global_effect_popup_overlay_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_hide_global_effect_popup()

func _setup_squad_upgrade_overlay(canvas: CanvasLayer) -> void:
	_squad_upgrade_overlay = ColorRect.new()
	_squad_upgrade_overlay.color = Color(0.01, 0.015, 0.025, 0.84)
	_squad_upgrade_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_squad_upgrade_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_squad_upgrade_overlay.visible = false
	canvas.add_child(_squad_upgrade_overlay)

	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 18)
	layout.set_anchors_preset(Control.PRESET_CENTER)
	layout.offset_left = -480.0
	layout.offset_top = -190.0
	layout.offset_right = 480.0
	layout.offset_bottom = 190.0
	_squad_upgrade_overlay.add_child(layout)

	var title := Label.new()
	title.text = "小队升级  选择一项技能强化"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	layout.add_child(title)

	_squad_upgrade_choices = HBoxContainer.new()
	_squad_upgrade_choices.add_theme_constant_override("separation", 18)
	_squad_upgrade_choices.alignment = BoxContainer.ALIGNMENT_CENTER
	layout.add_child(_squad_upgrade_choices)

func _on_squad_upgrade_choices_ready(choices: Array[Dictionary]) -> void:
	if _squad_upgrade_overlay == null:
		return
	if not _squad_upgrade_active:
		if hero_controller:
			hero_controller.cancel_all_operations()
			hero_controller.set_external_input_blocked(true)
		_clear_active_skill_button_hold()
		_time_scale_before_squad_upgrade = Engine.time_scale
		Engine.time_scale = 0.0
	_squad_upgrade_active = true
	_squad_upgrade_overlay.visible = true
	for child in _squad_upgrade_choices.get_children():
		_squad_upgrade_choices.remove_child(child)
		child.queue_free()
	for index in range(choices.size()):
		var choice := choices[index]
		var button := _make_squad_upgrade_choice_button(choice)
		button.pressed.connect(_on_squad_upgrade_choice_pressed.bind(index))
		_squad_upgrade_choices.add_child(button)

func _make_squad_upgrade_choice_button(choice: Dictionary) -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(292.0, 240.0)

	var layout := VBoxContainer.new()
	layout.alignment = BoxContainer.ALIGNMENT_CENTER
	layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layout.offset_left = 14.0
	layout.offset_top = 10.0
	layout.offset_right = -14.0
	layout.offset_bottom = -10.0
	button.add_child(layout)

	var hero_index := int(choice.get("hero_index", -1))
	var portrait := TextureRect.new()
	portrait.custom_minimum_size = Vector2(68.0, 68.0)
	portrait.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait.material = _get_circle_crop_material()
	portrait.texture = _hero_portrait_texture(hero_index)
	portrait.visible = portrait.texture != null
	layout.add_child(portrait)

	var label := Label.new()
	label.custom_minimum_size.x = 260.0
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 17)
	label.text = "%s\n%s\nLv.%d -> Lv.%d\n\n%s" % [
		str(choice.get("hero_name", "Hero")),
		str(choice.get("skill_name", "技能")),
		int(choice.get("current_level", 1)),
		int(choice.get("next_level", 2)),
		str(choice.get("description", "提升技能效果"))
	]
	layout.add_child(label)
	return button

func _on_squad_upgrade_choice_pressed(choice_index: int) -> void:
	if squad_upgrade:
		squad_upgrade.choose_upgrade(choice_index)

func _on_squad_upgrade_applied(hero_index: int, _skill_id: String, skill_name: String, level: int) -> void:
	_active_skill_bar_signature = ""
	_on_ultimate_feedback(hero_index, "%s 提升至%d级" % [skill_name, level])

func _on_squad_upgrade_queue_finished() -> void:
	_squad_upgrade_active = false
	if _squad_upgrade_overlay:
		_squad_upgrade_overlay.visible = false
	if hero_controller:
		hero_controller.set_external_input_blocked(false)
	Engine.time_scale = _time_scale_before_squad_upgrade

func _on_hero_died(hero_index: int) -> void:
	if hero_controller and hero_controller.selected_index == hero_index:
		hero_controller.clear_selection()
	if global_effect_manager:
		global_effect_manager.emit_event("hero_died", {
			"hero_index": hero_index,
			"position": moving_targets[hero_index].global_position if hero_index >= 0 and hero_index < moving_targets.size() else Vector2.ZERO
		})

func _on_hero_skill_upgraded_for_global_effects(hero_index: int, skill_id: String, level: int) -> void:
	if global_effect_manager:
		global_effect_manager.emit_event("skill_upgraded", {
			"hero_index": hero_index,
			"skill_id": skill_id,
			"level": level
		})

func _on_squad_progress_changed_for_global_effects(level: int, _experience: int, _required_experience: int) -> void:
	if level <= _last_emitted_squad_level:
		return
	var gained := level - _last_emitted_squad_level
	_last_emitted_squad_level = level
	if global_effect_manager:
		global_effect_manager.emit_event("squad_level_changed", {
			"level": level,
			"amount": gained
		})

func _start_level(selected_level_id: String = level_id) -> void:
	if _level_started:
		return
	_ensure_selected_save_loaded()
	if not _setup_level(selected_level_id):
		return
	_rebuild_world_for_selected_map()
	_apply_current_save_to_inventory()
	_setup_global_effect_manager()
	global_effect_manager.activate_effects(selected_global_effect_ids)
	global_effect_manager.emit_event("before_battle_setup")
	if not map_system.setup(world, tile_definition_path, _get_selected_map_paths()):
		push_error("[BattleLevel] Failed to load selected level map.")
		return
	if camera_system:
		camera_system.set_bounds_from_grid_world(world, 160.0)
	if _static_map_view:
		_static_map_view.setup(map_system)
	_level_started = true
	_level_ended = false
	_level_failed = false
	_battle_result_confirmed = false
	_level_time = 0.0
	if _battle_result_overlay:
		_battle_result_overlay.visible = false
	if _level_list_panel:
		_level_list_panel.visible = false
	_setup_targets()
	_setup_navigation()
	_setup_units()
	_setup_combat()
	global_effect_manager.emit_event("battle_start")
	_refresh_global_effect_bar()
	_prepare_wave_states()

func _end_level(failed: bool = false) -> void:
	if _level_ended:
		return
	_level_ended = true
	_level_failed = failed
	_battle_result_confirmed = false
	_hide_global_effect_popup()
	_clear_active_skill_button_hold()
	if hero_controller:
		hero_controller.cancel_all_operations()
		hero_controller.set_external_input_blocked(true)
	if _active_skill_bar:
		_active_skill_bar.visible = false
	if _squad_upgrade_overlay:
		_squad_upgrade_overlay.visible = false
	_squad_upgrade_active = false
	if _equipment_drag_time_stop_active:
		_end_equipment_drag_time_stop()
	if _skill_time_stop_active:
		_end_skill_time_stop()
	if _countdown_label:
		_countdown_label.text = "核心被摧毁  挑战失败" if failed else "关卡结束"
	_show_battle_result_overlay(failed)

func _show_battle_result_overlay(failed: bool) -> void:
	if _battle_result_overlay == null or _battle_result_stats == null:
		return
	_battle_result_title.text = "挑战失败" if failed else "战斗胜利"
	_battle_result_confirm_button.disabled = false
	_battle_result_confirm_button.text = "确认"
	for child in _battle_result_stats.get_children():
		_battle_result_stats.remove_child(child)
		child.queue_free()
	var summary := Label.new()
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	summary.add_theme_font_size_override("font_size", 17)
	summary.add_theme_color_override("font_color", Color(0.9, 0.92, 0.86))
	summary.text = "用时 %s    总击败 %d" % [_format_time(_level_time), _get_kill_count()]
	_battle_result_stats.add_child(summary)

	var type_counts := _get_kill_counts_by_type()
	for type_id in range(monster_configs.size()):
		_battle_result_stats.add_child(_make_battle_result_stat_row(
			_wave_type_name(type_id),
			int(type_counts.get(str(type_id), 0))
		))
	if monster_configs.is_empty():
		_battle_result_stats.add_child(_make_battle_result_stat_row("敌人", _get_kill_count()))
	_battle_result_overlay.visible = true

func _make_battle_result_stat_row(enemy_name: String, count: int) -> Control:
	var row := HBoxContainer.new()
	row.custom_minimum_size = Vector2(0.0, 34.0)
	row.add_theme_constant_override("separation", 12)
	var name_label := Label.new()
	name_label.text = enemy_name
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.add_theme_font_size_override("font_size", 18)
	name_label.add_theme_color_override("font_color", Color(0.94, 0.95, 0.9))
	row.add_child(name_label)
	var count_label := Label.new()
	count_label.text = "%d" % count
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	count_label.custom_minimum_size = Vector2(96.0, 0.0)
	count_label.add_theme_font_size_override("font_size", 18)
	count_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.42))
	row.add_child(count_label)
	return row

func _on_battle_result_confirmed() -> void:
	if _battle_result_confirmed:
		return
	_battle_result_confirmed = true
	if _battle_result_confirm_button:
		_battle_result_confirm_button.disabled = true
		_battle_result_confirm_button.text = "保存中..."
	_save_level_result(_level_failed)
	if not _finish_roguelike_battle_if_needed(_level_failed):
		call_deferred("_return_to_roguelike_map")

func _ensure_selected_save_loaded() -> bool:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("has_current_save"):
		return false
	if save_manager.has_current_save():
		return true
	var saves: Array[Dictionary] = save_manager.list_saves() if save_manager.has_method("list_saves") else []
	if saves.is_empty():
		return false
	return save_manager.load_save_by_slot(str(saves[0].get("slot_id", "")))

func _save_level_result(failed: bool) -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("update_current_from_runtime"):
		return
	save_manager.update_current_from_runtime({
		"level_id": level_id,
		"failed": failed,
		"level_time": _level_time,
		"kill_count": _get_kill_count(),
		"kill_counts_by_type": _get_kill_counts_by_type(),
		"base_hero_configs": _base_hero_configs,
		"hero_configs": hero_configs,
		"hero_equipment": _hero_equipment,
		"inventory_manager": inventory_manager,
		"global_effect_manager": global_effect_manager,
		"combat_manager": combat_manager,
		"squad_upgrade": squad_upgrade
	})

func _start_pending_roguelike_battle() -> void:
	if _level_started:
		return
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("get_current_roguelike_map_state"):
		return
	var state: Dictionary = save_manager.get_current_roguelike_map_state()
	var pending: Dictionary = state.get("pending_battle", {})
	if pending.is_empty():
		return
	if pending.get("auto_start", false) != true:
		return
	_roguelike_pending_battle = pending.duplicate(true)
	_start_level(str(pending.get("level_id", level_id)))

func _apply_saved_roguelike_health_to_combat() -> void:
	if combat_manager == null:
		return
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or save_manager.current_save_data.is_empty():
		return
	var heroes: Array = save_manager.current_save_data.get("player", {}).get("heroes", [])
	for hero_index in range(mini(heroes.size(), moving_targets.size())):
		if not heroes[hero_index] is Dictionary:
			continue
		var metadata: Dictionary = heroes[hero_index].get("metadata", {})
		if not metadata.has("current_health"):
			continue
		var max_health := float(metadata.get("max_health", combat_manager.get_hero_max_health(hero_index)))
		var current_health := float(metadata.get("current_health", max_health))
		var respawn_remaining := float(metadata.get("respawn_remaining", 0.0))
		if current_health <= 0.0 and respawn_remaining <= 0.0 and bool(metadata.get("is_respawning", false)):
			respawn_remaining = 0.01
		if combat_manager.has_method("set_hero_runtime_state"):
			combat_manager.set_hero_runtime_state(hero_index, current_health, max_health, respawn_remaining)
		else:
			combat_manager.set_hero_health(hero_index, current_health, max_health)
		if metadata.has("current_energy") and combat_manager.has_method("set_hero_energy"):
			combat_manager.set_hero_energy(
				hero_index,
				float(metadata.get("current_energy", combat_manager.get_hero_energy(hero_index))),
				float(metadata.get("max_energy", combat_manager.get_hero_max_energy(hero_index))) if combat_manager.has_method("get_hero_max_energy") else -1.0
			)
		if metadata.has("current_action_points") and combat_manager.has_method("set_hero_action_points"):
			combat_manager.set_hero_action_points(
				hero_index,
				float(metadata.get("current_action_points", combat_manager.get_hero_action_points(hero_index))),
				float(metadata.get("max_action_points", combat_manager.get_hero_max_action_points(hero_index))) if combat_manager.has_method("get_hero_max_action_points") else -1.0
			)
	var state: Dictionary = save_manager.get_current_roguelike_map_state() if save_manager.has_method("get_current_roguelike_map_state") else {}
	if state.has("core_health"):
		combat_manager.set_core_health(
			float(state.get("core_health", combat_manager.get_core_max_health())),
			float(state.get("core_max_health", combat_manager.get_core_max_health()))
		)

func _finish_roguelike_battle_if_needed(failed: bool) -> bool:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("get_current_roguelike_map_state"):
		return false
	var state: Dictionary = save_manager.get_current_roguelike_map_state()
	var pending: Dictionary = _roguelike_pending_battle if not _roguelike_pending_battle.is_empty() else state.get("pending_battle", {})
	if pending.is_empty():
		return false
	state.erase("pending_battle")
	state["battle_result"] = {
		"node_id": str(pending.get("node_id", "")),
		"node_type": int(pending.get("node_type", NodeType.COMBAT)),
		"is_elite": bool(pending.get("is_elite", false)),
		"level_id": level_id,
		"failed": failed,
		"kill_count": _get_kill_count(),
		"kill_counts_by_type": _get_kill_counts_by_type(),
		"finished_at_unix": int(Time.get_unix_time_from_system())
	}
	if not failed and bool(pending.get("is_elite", false)):
		state["pending_reward"] = {
			"type": "elite_relic_choice",
			"node_id": str(pending.get("node_id", "")),
			"created_at_unix": int(Time.get_unix_time_from_system())
		}
	if save_manager.has_method("set_current_roguelike_map_state"):
		save_manager.set_current_roguelike_map_state(state, true)
	call_deferred("_return_to_roguelike_map")
	return true

func _return_to_roguelike_map() -> void:
	if _skill_time_stop_active:
		_end_skill_time_stop()
	Engine.time_scale = 1.0
	get_tree().change_scene_to_file(ROUTE_MAP_SCENE_PATH)

func _prepare_wave_states() -> void:
	_wave_states.clear()
	for wave in level_manager.get_wave_configs():
		_wave_states.append({
			"config": wave,
			"next_time": float(wave.get("start_time", 0.0)),
			"loops_remaining": maxi(1, int(wave.get("loop_count", 1))),
			"spawning": false,
			"remaining": 0,
			"next_spawn_time": 0.0
		})

func _update_waves() -> void:
	for i in range(_wave_states.size()):
		var state := _wave_states[i]
		var config: Dictionary = state["config"]
		if bool(state.get("spawning", false)):
			_update_interval_wave(state, config)
			_wave_states[i] = state
			continue
		if int(state.get("loops_remaining", 0)) <= 0:
			continue
		if _level_time < float(state.get("next_time", 0.0)):
			continue
		if int(config.get("spawn_mode", 0)) == 0:
			_spawn_wave_units(config, int(config.get("enemy_count", 0)), true)
			state["loops_remaining"] = int(state["loops_remaining"]) - 1
			state["next_time"] = _level_time + float(config.get("loop_interval", 0.0))
		else:
			state["spawning"] = true
			state["remaining"] = int(config.get("enemy_count", 0))
			state["next_spawn_time"] = _level_time
			_update_interval_wave(state, config)
		_wave_states[i] = state

func _update_interval_wave(state: Dictionary, config: Dictionary) -> void:
	var remaining := int(state.get("remaining", 0))
	var interval := maxf(0.01, float(config.get("spawn_interval", 0.2)))
	while remaining > 0 and _level_time >= float(state.get("next_spawn_time", 0.0)):
		_spawn_wave_units(config, 1, false)
		remaining -= 1
		state["next_spawn_time"] = float(state["next_spawn_time"]) + interval
	state["remaining"] = remaining
	if remaining <= 0:
		state["spawning"] = false
		state["loops_remaining"] = int(state.get("loops_remaining", 1)) - 1
		state["next_time"] = _level_time + float(config.get("loop_interval", 0.0))

func _spawn_wave_units(config: Dictionary, amount: int, spread: bool) -> void:
	if amount <= 0 or batch_units == null:
		return
	var type_id := clampi(int(config.get("enemy_type_index", 0)), 0, maxi(0, monster_configs.size() - 1))
	var center_cell := _nearest_open_cell(_to_cell(config.get("spawn_cell", Vector2i(8, 20))))
	var center: Vector2 = world.cell_to_world(center_cell)
	var distribution := int(config.get("burst_distribution", 0))
	batch_units.spawn_units(type_id, amount, center, spread, distribution)

func _on_map_navigation_changed(changed_cells: Array[Vector2i], blocked_cells: Array[Vector2i]) -> void:
	flow_manager.rebuild_layers_for_cells(changed_cells)
	for target in all_targets:
		target.global_position = _resolve_target_position(target.global_position)
	if batch_units:
		batch_units.notify_navigation_changed()
		if not blocked_cells.is_empty():
			batch_units.push_units_out_of_obstacle(blocked_cells)

func _update_label() -> void:
	var state := "等待开始"
	if _level_started and not _level_ended:
		state = "进行中"
	elif _level_ended:
		state = "挑战失败" if _level_failed else "已结束"
	_label.text = "Battle Level\nState: %s\nMap: %s\nEnemies: %d active / %d capacity (%d configured types)\nHeroes: %d selectable / Core: %d\n1-9/Tab selects hero, Q enters bullet-time aim, LMB casts\nWASD moves selected hero; drag mouse to command selected hero\nFlow fields: %d  Terrain cells: %d\nSpawned: %d  Killed: %d  Invalid resets: %d" % [
		state,
		map_system.current_map_name if map_system else "未加载",
		_get_active_enemy_count(),
		batch_units.unit_count if batch_units else level_manager.get_total_scheduled_monster_count(),
		monster_configs.size(),
		moving_targets.size(),
			1 if core_target else 0,
		flow_manager.fields.size(),
		map_system.get_non_empty_cells().size() if map_system else 0,
		batch_units.spawned_count if batch_units else 0,
		_get_kill_count(),
		batch_units.invalid_reset_count if batch_units else 0
	]

func _update_ultimate_preview() -> void:
	if batch_units == null or not batch_units.has_method("set_ultimate_preview"):
		return
	if hero_controller and hero_controller.has_method("is_aiming_ultimate") and hero_controller.is_aiming_ultimate():
		batch_units.set_ultimate_preview(true, hero_controller.get_ultimate_aim_position(), hero_controller.get_ultimate_aim_radius())
	else:
		batch_units.set_ultimate_preview(false)

func _update_presentation_indicators() -> void:
	if combat_presentation == null:
		return
	if hero_controller and hero_controller.has_selected() and hero_controller.selected_index < moving_targets.size():
		var index: int = hero_controller.selected_index
		combat_presentation.play("range_indicator", {
			"id": "hero_attack_range",
			"center": moving_targets[index].global_position,
			"radius": _hero_attack_range(index)
		}, {
			"line_color": Color(1.0, 0.15, 0.12, 0.24),
			"line_width": 2.0,
			"segments": 72
		})
	else:
		combat_presentation.clear_range_indicator("hero_attack_range")

	if hero_controller and hero_controller.has_method("is_aiming_ultimate") and hero_controller.is_aiming_ultimate():
		var center: Vector2 = hero_controller.get_ultimate_aim_position()
		var hero_position: Vector2 = hero_controller.get_ultimate_aim_hero_position()
		var in_range: bool = hero_controller.is_ultimate_aim_in_range()
		var color := Color(1.0, 0.78, 0.16, 0.85) if in_range else Color(1.0, 0.12, 0.1, 0.8)
		combat_presentation.play("range_indicator", {
			"id": "ultimate_aim",
			"center": center,
			"radius": hero_controller.get_ultimate_aim_radius()
		}, {
			"fill_color": Color(color.r, color.g, color.b, 0.13),
			"line_color": color,
			"line_width": 3.0,
			"segments": 96,
			"line_from": hero_position,
			"connector_color": Color(color.r, color.g, color.b, 0.45),
			"connector_width": 2.0
		})
	else:
		combat_presentation.clear_range_indicator("ultimate_aim")

func _reset_ultimate_cooldown_tracking() -> void:
	_ultimate_previous_cooldowns.resize(moving_targets.size())
	for i in range(_ultimate_previous_cooldowns.size()):
		_ultimate_previous_cooldowns[i] = 0.0

func _update_ultimate_ready_notifications() -> void:
	if hero_controller == null:
		return
	if _ultimate_previous_cooldowns.size() != moving_targets.size():
		_reset_ultimate_cooldown_tracking()
	for i in range(moving_targets.size()):
		var remaining: float = hero_controller.get_ultimate_cooldown(i)
		if _ultimate_previous_cooldowns[i] > 0.0 and remaining <= 0.0:
			_on_ultimate_feedback(i, "大招已就绪")
		_ultimate_previous_cooldowns[i] = remaining

func _update_level_ui() -> void:
	if _fps_label:
		_fps_label.text = "FPS: %d" % Engine.get_frames_per_second()
	var remaining: float = level_manager.get_duration_seconds()
	if _level_started:
		remaining = maxf(level_manager.get_duration_seconds() - _level_time, 0.0)
	if _countdown_label:
		_countdown_label.text = ("核心被摧毁  挑战失败" if _level_failed else "关卡结束") if _level_ended else "倒计时 %s" % _format_time(remaining)
	if _upcoming_label:
		_upcoming_label.text = _build_upcoming_text()
	if _kills_label:
		_kills_label.text = "累计消灭：%d" % _get_kill_count()
	if _squad_label:
		_squad_label.text = "小队 Lv.%d  经验 %d/%d" % [
			squad_upgrade.squad_level if squad_upgrade else 1,
			squad_upgrade.experience if squad_upgrade else 0,
			squad_upgrade.get_required_experience() if squad_upgrade else 100
		]
	if _hero_info_label:
		_hero_info_label.text = _build_hero_info_text()
	_update_hero_info_portrait()
	_refresh_active_skill_buttons()
	_update_active_skill_buttons()

func _refresh_active_skill_buttons() -> void:
	if _active_skill_bar == null:
		return
	var hero_index: int = hero_controller.selected_index if hero_controller and hero_controller.has_selected() else -1
	var active_skills: Array = combat_manager.get_active_hero_skills(hero_index) if combat_manager and hero_index >= 0 else []
	var ids: Array[String] = []
	if hero_index >= 0:
		ids.append("move")
	for skill in active_skills:
		ids.append("%s:%s:%d:%.1f" % [
			str(skill.get("id", skill.get("name", "skill"))),
			str(skill.get("cast_mode", "targeted")),
			int(skill.get("level", 1)),
			_skill_energy_cost(skill)
		])
	var signature := "|".join(ids)
	if hero_index == _active_skill_bar_hero_index and signature == _active_skill_bar_signature:
		return
	_active_skill_bar_hero_index = hero_index
	_active_skill_bar_signature = signature
	for child in _active_skill_bar.get_children():
		_active_skill_bar.remove_child(child)
		child.queue_free()
	_active_skill_buttons.clear()
	_active_skill_bar.visible = hero_index >= 0
	if hero_index >= 0:
		var move_button := Button.new()
		move_button.custom_minimum_size = Vector2(166.0, 46.0)
		move_button.toggle_mode = true
		move_button.add_theme_font_size_override("font_size", 14)
		move_button.tooltip_text = "移动\n点击后选择地面位置，或按住拖动到目标位置。"
		_style_move_command_button(move_button)
		move_button.gui_input.connect(_on_active_skill_button_gui_input.bind(MOVE_COMMAND_SLOT, move_button))
		move_button.pressed.connect(_on_active_skill_button_pressed.bind(MOVE_COMMAND_SLOT))
		_active_skill_bar.add_child(move_button)
		_active_skill_buttons.append(move_button)
	for slot in range(active_skills.size()):
		var button := Button.new()
		button.custom_minimum_size = Vector2(166.0, 46.0)
		button.toggle_mode = true
		button.add_theme_font_size_override("font_size", 14)
		button.tooltip_text = "%s\n%s" % [
			str(active_skills[slot].get("name", "主动技能")),
			"消耗能量 %.0f，行动力 1\n%s" % [_skill_energy_cost(active_skills[slot]), str(active_skills[slot].get("description", ""))]
		]
		_style_active_skill_button(button, str(active_skills[slot].get("cast_mode", "targeted")) == "direct")
		button.gui_input.connect(_on_active_skill_button_gui_input.bind(slot, button))
		button.pressed.connect(_on_active_skill_button_pressed.bind(slot))
		_active_skill_bar.add_child(button)
		_active_skill_buttons.append(button)

func _update_active_skill_buttons() -> void:
	if _active_skill_bar == null or not _active_skill_bar.visible or hero_controller == null or combat_manager == null:
		return
	var hero_index: int = hero_controller.selected_index
	if hero_index < 0 or hero_index >= moving_targets.size():
		return
	_active_skill_bar.position = get_viewport_transform() * moving_targets[hero_index].global_position + Vector2(34.0, -24.0)
	var current_action: float = combat_manager.get_hero_action_points(hero_index) if combat_manager.has_method("get_hero_action_points") else 1.0
	var has_action := current_action >= 1.0
	if not _active_skill_buttons.is_empty():
		var move_button := _active_skill_buttons[0]
		move_button.text = "移动\n%s" % ("选择位置" if has_action else "行动力不足")
		move_button.disabled = not has_action
		move_button.button_pressed = hero_controller.is_aiming_move()
	var active_skills: Array = combat_manager.get_active_hero_skills(hero_index)
	for slot in range(active_skills.size()):
		var button_index := slot + 1
		if button_index >= _active_skill_buttons.size():
			break
		var button := _active_skill_buttons[button_index]
		var skill: Dictionary = active_skills[slot]
		var remaining: float = combat_manager.get_active_skill_cooldown(hero_index, slot)
		var energy_cost: float = combat_manager.get_active_skill_energy_cost(hero_index, slot) if combat_manager.has_method("get_active_skill_energy_cost") else _skill_energy_cost(skill)
		var current_energy: float = combat_manager.get_hero_energy(hero_index) if combat_manager.has_method("get_hero_energy") else float(skill.get("energy", 0.0))
		var energy_ready: bool = current_energy >= energy_cost
		var state_text := "冷却 %.1fs" % remaining if remaining > 0.01 else ("可释放" if energy_ready and has_action else ("能量不足" if not energy_ready else "行动力不足"))
		button.text = "%s  Lv.%d\n%s" % [
			str(skill.get("name", "主动技能")),
			int(skill.get("level", 1)),
			"%s  EN %.0f AP 1" % [state_text, energy_cost]
		]
		button.disabled = remaining > 0.01 or not energy_ready or not has_action
		button.button_pressed = hero_controller.is_aiming_ultimate() and hero_controller.get_aiming_active_slot() == slot

func _on_active_skill_button_pressed(active_slot: int) -> void:
	if _ignored_active_skill_click_slot == active_slot:
		_ignored_active_skill_click_slot = NO_HELD_COMMAND_SLOT
		return
	if hero_controller and hero_controller.is_camera_mouse_input_blocked():
		return
	if hero_controller:
		if active_slot == MOVE_COMMAND_SLOT:
			hero_controller.start_move_aim()
		else:
			hero_controller.start_active_skill_aim(active_slot)

func _on_active_skill_button_gui_input(event: InputEvent, active_slot: int, button: Button) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if hero_controller and hero_controller.is_camera_mouse_input_blocked():
			return
		if active_slot != MOVE_COMMAND_SLOT and hero_controller and hero_controller.is_active_skill_direct(active_slot):
			return
		_held_active_skill_button = button
		_held_active_skill_slot = active_slot
		_dragging_active_skill_button = false

func _style_move_command_button(button: Button) -> void:
	var states := {
		"normal": Color(0.1, 0.18, 0.16, 0.96),
		"hover": Color(0.14, 0.25, 0.22, 0.98),
		"pressed": Color(0.18, 0.34, 0.3, 1.0),
		"disabled": Color(0.08, 0.11, 0.1, 0.82)
	}
	for state in states:
		var style := StyleBoxFlat.new()
		style.bg_color = states[state]
		style.border_color = Color(0.26, 0.86, 0.62, 1.0)
		style.set_border_width_all(3)
		style.set_corner_radius_all(5)
		button.add_theme_stylebox_override(state, style)

func _style_active_skill_button(button: Button, direct: bool) -> void:
	if not direct:
		return
	var states := {
		"normal": Color(0.12, 0.16, 0.2, 0.96),
		"hover": Color(0.18, 0.24, 0.3, 0.98),
		"pressed": Color(0.22, 0.3, 0.38, 1.0),
		"disabled": Color(0.1, 0.12, 0.14, 0.82)
	}
	for state in states:
		var style := StyleBoxFlat.new()
		style.bg_color = states[state]
		style.border_color = Color(0.98, 0.68, 0.2, 1.0)
		style.set_border_width_all(3)
		style.set_corner_radius_all(5)
		button.add_theme_stylebox_override(state, style)

func _clear_active_skill_button_hold() -> void:
	_held_active_skill_button = null
	_held_active_skill_slot = NO_HELD_COMMAND_SLOT
	_dragging_active_skill_button = false

func _clear_ignored_active_skill_click(active_slot: int) -> void:
	if _ignored_active_skill_click_slot == active_slot:
		_ignored_active_skill_click_slot = NO_HELD_COMMAND_SLOT

func _build_upcoming_text() -> String:
	if not _level_started:
		return "下一波\n选择关卡后出现"
	if _level_ended:
		return "下一波\n无"
	var previews: Array[Dictionary] = []
	for state in _wave_states:
		var config: Dictionary = state["config"]
		if bool(state.get("spawning", false)) and int(state.get("remaining", 0)) > 0:
			previews.append({
				"time": maxf(0.0, float(state.get("next_spawn_time", _level_time)) - _level_time),
				"type_id": int(config.get("enemy_type_index", 0)),
				"count": int(state.get("remaining", 0))
			})
		elif int(state.get("loops_remaining", 0)) > 0:
			previews.append({
				"time": maxf(0.0, float(state.get("next_time", 0.0)) - _level_time),
				"type_id": int(config.get("enemy_type_index", 0)),
				"count": int(config.get("enemy_count", 0))
			})
	previews.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["time"]) < float(b["time"])
	)
	var lines := ["下一波"]
	for i in range(mini(3, previews.size())):
		var item := previews[i]
		lines.append("%s  %s x%d" % [
			_format_time(float(item["time"])),
			_wave_type_name(int(item["type_id"])),
			int(item["count"])
		])
	if lines.size() == 1:
		lines.append("无")
	return "\n".join(lines)

func _build_hero_info_text() -> String:
	if hero_configs.is_empty():
		return "英雄\n无"
	var index: int = hero_controller.selected_index if hero_controller and hero_controller.has_selected() else -1
	if index < 0 or index >= hero_configs.size():
		var names: Array[String] = []
		for config in hero_configs:
			names.append(str(config.get("name", "Hero")))
		return "英雄\n未选中\n\n可控制目标：%s" % ", ".join(names)
	var config := hero_configs[index]
	var lines: Array[String] = []
	var current_action: float = combat_manager.get_hero_action_points(index) if combat_manager and combat_manager.has_method("get_hero_action_points") else float(config.get("action_points", 1.0))
	var max_action: float = combat_manager.get_hero_max_action_points(index) if combat_manager and combat_manager.has_method("get_hero_max_action_points") else float(config.get("action_points", 1.0))
	lines.append("%s" % str(config.get("name", "Hero")))
	lines.append("生命 %.0f  能量 %.0f  回能 %.1f/s  护甲 %.0f" % [
		float(config.get("health", 0.0)),
		float(config.get("energy", 0.0)),
		float(config.get("energy_regen", 0.0)),
		float(config.get("armor", 0.0))
	])
	lines.append("行动力 %.1f/%.1f  行动力恢复 %.1f/s" % [
		current_action,
		max_action,
		float(config.get("action_regen", 0.2))
	])
	lines.append("攻击 %.0f  攻速 %.2f  射程 %.0f  移速 %.0f" % [
		float(config.get("attack_damage", 0.0)),
		float(config.get("attack_speed", 0.0)),
		float(config.get("attack_range", 0.0)),
		float(config.get("move_speed", 0.0))
	])
	lines.append("暴击 %.0f%%  暴伤 %.0f%%  冷却缩减 %.0f%%" % [
		float(config.get("critical_chance", 0.0)) * 100.0,
		float(config.get("critical_damage", 1.5)) * 100.0,
		float(config.get("cooldown_reduction", 0.0)) * 100.0
	])
	lines.append("专精  体魄 %.0f  智力 %.0f  品德 %.0f  魅力 %.0f  技巧 %.0f  幸运 %.0f" % [
		float(config.get("physique", 0.0)),
		float(config.get("intelligence", 0.0)),
		float(config.get("morality", 0.0)),
		float(config.get("charm", 0.0)),
		float(config.get("technique", 0.0)),
		float(config.get("luck", 0.0))
	])
	lines.append("")
	lines.append("装备栏")
	lines.append("武器：%s" % _equipped_item_name(index, "weapon"))
	lines.append("防具：%s" % _equipped_item_name(index, "armor"))
	lines.append("饰品：%s" % _equipped_item_name(index, "jewelry"))
	lines.append("")
	lines.append("技能")
	lines.append("普通：%s" % _skill_names(config.get("skills", []), HERO_COMBAT_RESOLVER.SKILL_BASIC_ATTACK))
	lines.append("主动：%s" % _active_skill_names(config.get("skills", [])))
	lines.append("被动：%s" % _skill_names(config.get("passive_skills", []), HERO_COMBAT_RESOLVER.SKILL_PASSIVE_STAT))
	return "\n".join(lines)

func _skill_names(skills: Array, kind: int) -> String:
	var names: Array[String] = []
	for skill in skills:
		if int(skill.get("kind", -1)) == kind:
			names.append(str(skill.get("name", "技能")))
	return ", ".join(names) if not names.is_empty() else "无"

func _active_skill_names(skills: Array) -> String:
	var names: Array[String] = []
	for skill in skills:
		var kind := int(skill.get("kind", -1))
		if kind == HERO_COMBAT_RESOLVER.SKILL_ACTIVE_AREA or kind == HERO_COMBAT_RESOLVER.SKILL_DAMAGE_ZONE or kind == HERO_COMBAT_RESOLVER.SKILL_PROJECTILE:
			names.append(str(skill.get("name", "技能")))
	return ", ".join(names) if not names.is_empty() else "无"

func _equipment_names(equipment: Array) -> String:
	var names: Array[String] = []
	for item in equipment:
		names.append(str(item.get("name", "Equipment")))
	return ", ".join(names) if not names.is_empty() else "无"

func _equipped_item_name(hero_index: int, slot: String) -> String:
	if hero_index < 0 or hero_index >= _hero_equipment.size():
		return "空"
	var item: Dictionary = _hero_equipment[hero_index].get(slot, {})
	return str(item.get("name", "空")) if not item.is_empty() else "空"

func _wave_type_name(type_id: int) -> String:
	if type_id >= 0 and type_id < monster_configs.size():
		return str(monster_configs[type_id].get("name", "Enemy%d" % type_id))
	return "Enemy%d" % type_id

func _format_time(seconds: float) -> String:
	var total := maxi(0, ceili(seconds))
	return "%02d:%02d" % [total / 60, total % 60]

func _get_active_enemy_count() -> int:
	if batch_units == null:
		return 0
	if batch_units.has_method("get_active_count"):
		return batch_units.get_active_count()
	return batch_units.unit_count

func _get_kill_count() -> int:
	if batch_units == null:
		return 0
	var active_manager = batch_units.get_active_agent_manager() if batch_units.has_method("get_active_agent_manager") else batch_units
	if active_manager and active_manager.get("kill_count") != null:
		return int(active_manager.get("kill_count"))
	if batch_units.get("kill_count") != null:
		return int(batch_units.kill_count)
	return 0

func _get_kill_counts_by_type() -> Dictionary:
	if batch_units == null:
		return {}
	var active_manager = batch_units.get_active_agent_manager() if batch_units.has_method("get_active_agent_manager") else batch_units
	if active_manager and active_manager.has_method("get_kill_counts_by_type"):
		return active_manager.get_kill_counts_by_type()
	if batch_units.has_method("get_kill_counts_by_type"):
		return batch_units.get_kill_counts_by_type()
	return {}

func _draw() -> void:
	_draw_wave_warnings()
	for i in range(moving_targets.size()):
		if combat_manager and not combat_manager.is_hero_alive(i):
			continue
		var has_action: bool = combat_manager == null or not combat_manager.has_method("get_hero_action_points") or combat_manager.get_hero_action_points(i) >= 1.0
		_draw_hero_target(moving_targets[i].global_position, Color(0.62, 0.14, 0.12), hero_controller and hero_controller.selected_index == i, has_action)
		if combat_manager:
			_draw_health_bar(moving_targets[i].global_position + Vector2(0.0, -34.0), combat_manager.get_hero_health(i), combat_manager.get_hero_max_health(i))
			_draw_energy_bar(moving_targets[i].global_position + Vector2(0.0, -25.0), combat_manager.get_hero_energy(i), combat_manager.get_hero_max_energy(i))
		if hero_controller and hero_controller.has_command(i):
			_draw_command(moving_targets[i].global_position, hero_controller.get_command_position(i), Color(1.0, 0.25, 0.15, 0.9))
	if core_target:
		_draw_core(core_target.global_position)
		if combat_manager:
			_draw_health_bar(core_target.global_position + Vector2(0.0, -42.0), combat_manager.get_core_health(), combat_manager.get_core_max_health())
	if hero_controller and hero_controller.is_dragging_command():
		var hero: Node2D = hero_controller.get_selected_hero()
		if hero:
			_draw_command(hero.global_position, hero_controller.get_drag_position(), Color(1.0, 0.9, 0.25, 0.85))

func _draw_wave_warnings() -> void:
	if not _level_started or _level_ended:
		return
	for state in _wave_states:
		if bool(state.get("spawning", false)) or int(state.get("loops_remaining", 0)) <= 0:
			continue
		var time_left := float(state.get("next_time", 0.0)) - _level_time
		if time_left < 0.0 or time_left > WAVE_WARNING_SECONDS:
			continue
		var config: Dictionary = state["config"]
		var center_cell := _nearest_open_cell(_to_cell(config.get("spawn_cell", Vector2i(8, 20))))
		var center: Vector2 = world.cell_to_world(center_cell)
		var count := int(config.get("enemy_count", 1))
		var t := 1.0 - clampf(time_left / WAVE_WARNING_SECONDS, 0.0, 1.0)
		var max_radius := _wave_warning_radius(count)
		var radius := maxf(2.0, max_radius * (1.0 - t))
		var color := Color(1.0, 0.58, 0.08, 0.25 + 0.55 * t)
		draw_arc(center, radius, 0.0, TAU, 96, color, 4.0)
		draw_circle(center, 3.0 + 5.0 * t, Color(1.0, 0.28, 0.08, 0.25 + 0.45 * t))

func _wave_warning_radius(enemy_count: int) -> float:
	return clampf(30.0 + sqrt(float(maxi(1, enemy_count))) * 7.0, 42.0, 260.0)

func _resolve_target_position(position: Vector2) -> Vector2:
	var start: Vector2i = world.world_to_cell(position)
	if world.is_inside(start) and not world.is_blocked(start):
		return position
	start.x = clampi(start.x, 0, world.width - 1)
	start.y = clampi(start.y, 0, world.height - 1)
	if not world.is_blocked(start):
		return world.cell_to_world(start)
	for radius in range(1, maxi(world.width, world.height)):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if abs(dx) != radius and abs(dy) != radius:
					continue
				var cell := start + Vector2i(dx, dy)
				if world.is_inside(cell) and not world.is_blocked(cell):
					return world.cell_to_world(cell)
	return world.cell_to_world(Vector2i(0, 0))

func _movable_target_cell(index: int) -> Vector2i:
	var cell := Vector2i(42 + (index % 3) * 6, 24 + (index / 3) * 8)
	return _nearest_open_cell(cell)

func _hero_respawn_position(index: int) -> Vector2:
	var center: Vector2i = world.world_to_cell(core_target.global_position) if core_target else Vector2i(58, 48)
	var preferred := [
		Vector2i(-4, -2), Vector2i(-2, -4), Vector2i(2, -4),
		Vector2i(4, -2), Vector2i(-4, 2), Vector2i(4, 2)
	]
	var start: Vector2i = center + preferred[index % preferred.size()]
	if _is_safe_hero_spawn_cell(start):
		return world.cell_to_world(start)
	for radius in range(1, maxi(world.width, world.height)):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if abs(dx) != radius and abs(dy) != radius:
					continue
				var cell := start + Vector2i(dx, dy)
				if _is_safe_hero_spawn_cell(cell):
					return world.cell_to_world(cell)
	return world.cell_to_world(_nearest_open_cell(center))

func _nearest_open_cell(start: Vector2i) -> Vector2i:
	if world == null or world.width <= 0 or world.height <= 0:
		return Vector2i.ZERO
	var clamped := Vector2i(clampi(start.x, 0, world.width - 1), clampi(start.y, 0, world.height - 1))
	if world.is_inside(clamped) and not world.is_blocked(clamped):
		return clamped
	for radius in range(1, maxi(world.width, world.height)):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if abs(dx) != radius and abs(dy) != radius:
					continue
				var cell := clamped + Vector2i(dx, dy)
				if world.is_inside(cell) and not world.is_blocked(cell):
					return cell
	return clamped

func _to_cell(value, fallback: Vector2i = Vector2i.ZERO) -> Vector2i:
	if value is Vector2i:
		return value
	if value is Vector2:
		return Vector2i(roundi(value.x), roundi(value.y))
	if value is Array and value.size() >= 2:
		return Vector2i(int(value[0]), int(value[1]))
	return fallback

func _is_safe_hero_spawn_cell(cell: Vector2i) -> bool:
	if not world.is_inside(cell) or world.is_blocked(cell):
		return false
	if map_system == null:
		return true
	return map_system.get_speed_multiplier(cell) >= 0.999 and map_system.get_damage_per_second(cell) <= 0.0

func _clearance_for_radius(radius: float) -> int:
	return maxi(0, roundi(radius / 8.0) - 1)

func _draw_target(position: Vector2, color: Color, selected: bool) -> void:
	var points := PackedVector2Array([
		position + Vector2(0.0, -20.0),
		position + Vector2(18.0, 16.0),
		position + Vector2(-18.0, 16.0)
	])
	draw_colored_polygon(points, color)
	var closed := PackedVector2Array(points)
	closed.append(points[0])
	draw_polyline(closed, Color.BLACK, 2.0)
	if selected:
		draw_arc(position, 28.0, 0.0, TAU, 40, Color(1.0, 0.92, 0.2), 3.0)

func _draw_core(position: Vector2) -> void:
	draw_circle(position, 27.0, Color(0.12, 0.38, 0.95))
	draw_arc(position, 27.0, 0.0, TAU, 48, Color(0.72, 0.9, 1.0), 3.0)
	draw_arc(position, 34.0, 0.0, TAU, 48, Color(0.18, 0.55, 1.0, 0.72), 2.0)

func _draw_hero_target(position: Vector2, color: Color, selected: bool, has_action: bool = false) -> void:
	if has_action:
		draw_circle(position, 31.0, Color(1.0, 0.78, 0.2, 0.16))
		draw_arc(position, 27.0, 0.0, TAU, 48, Color(1.0, 0.86, 0.28, 0.74), 3.0)
	draw_circle(position, 22.0, color)
	draw_arc(position, 22.0, 0.0, TAU, 40, Color.BLACK, 2.0)
	if selected:
		draw_arc(position, 28.0, 0.0, TAU, 40, Color(1.0, 0.92, 0.2), 3.0)

func _cache_hero_visual_textures() -> void:
	_hero_portrait_textures.clear()
	_hero_appearance_scenes.clear()
	for config in hero_configs:
		var portrait_path := str(config.get("portrait_scene_path", config.get("portrait_path", "")))
		var appearance_path := str(config.get("appearance_scene_path", config.get("appearance_path", portrait_path)))
		var portrait_scene := _load_hero_scene(portrait_path)
		_hero_portrait_textures.append(_texture_from_hero_scene(portrait_scene))
		_hero_appearance_scenes.append(_load_hero_scene(appearance_path))

func _load_hero_scene(path: String) -> PackedScene:
	if path.is_empty():
		return null
	var scene := ResourceLoader.load(path, "PackedScene") as PackedScene
	if scene == null:
		push_warning("[BattleLevel] Failed to load hero scene: %s" % path)
	return scene

func _texture_from_hero_scene(scene: PackedScene) -> Texture2D:
	if scene == null:
		return null
	var instance := scene.instantiate()
	var sprite := _find_first_sprite(instance)
	var result: Texture2D = null
	if sprite and sprite.texture:
		result = _sprite_texture(sprite)
	instance.free()
	return result

func _sprite_texture(sprite: Sprite2D) -> Texture2D:
	if sprite.region_enabled:
		var atlas := AtlasTexture.new()
		atlas.atlas = sprite.texture
		atlas.region = sprite.region_rect
		return atlas
	return sprite.texture

func _hero_portrait_texture(hero_index: int) -> Texture2D:
	if hero_index >= 0 and hero_index < _hero_portrait_textures.size():
		return _hero_portrait_textures[hero_index]
	return null

func _add_hero_appearance(target: Node2D, hero_index: int) -> void:
	var appearance := HERO_BATTLE_APPEARANCE_SCENE.instantiate() as Node2D
	if appearance == null:
		return
	appearance.name = "Appearance"
	var sprite := _find_first_sprite(appearance)
	if sprite:
		var size := _sprite_visual_size(sprite)
		appearance.scale = Vector2(40.0 / maxf(1.0, size.x), 40.0 / maxf(1.0, size.y))
	if appearance is CanvasItem:
		appearance.z_index = 1
	target.add_child(appearance)
	var player := _find_first_animation_player(appearance)
	_hero_appearance_nodes.append(appearance)
	_hero_animation_players.append(player)
	if player:
		_play_hero_animation(player, "idle")

func _update_hero_appearance_animations(delta: float) -> void:
	for hero_index in range(mini(moving_targets.size(), _hero_animation_players.size())):
		var target := moving_targets[hero_index]
		var player := _hero_animation_players[hero_index]
		if target == null or player == null:
			continue
		if _hero_previous_positions.size() <= hero_index:
			continue
		if combat_manager and not combat_manager.is_hero_alive(hero_index):
			_hero_previous_positions[hero_index] = target.global_position
			continue
		var attack_remaining := _hero_attack_remaining[hero_index] if hero_index < _hero_attack_remaining.size() else 0.0
		if attack_remaining > 0.0:
			_hero_attack_remaining[hero_index] = maxf(0.0, attack_remaining - delta)
			_hero_previous_positions[hero_index] = target.global_position
			continue
		var moved := target.global_position.distance_squared_to(_hero_previous_positions[hero_index]) > 0.01
		_play_hero_animation(player, "move" if moved else "idle")
		_hero_previous_positions[hero_index] = target.global_position

func _on_hero_attack_started(hero_index: int, _skill_id: String) -> void:
	if hero_index < 0 or hero_index >= _hero_animation_players.size():
		return
	var player := _hero_animation_players[hero_index]
	if player == null:
		return
	_play_hero_animation(player, "attack", true)
	if hero_index < _hero_attack_remaining.size():
		_hero_attack_remaining[hero_index] = _hero_animation_length(player, "attack", 0.3)

func _play_hero_animation(player: AnimationPlayer, animation_name: String, restart: bool = false) -> void:
	if player == null or not player.has_animation(animation_name):
		return
	if not restart and player.current_animation == animation_name and player.is_playing():
		return
	player.play(animation_name)

func _hero_animation_length(player: AnimationPlayer, animation_name: String, fallback: float) -> float:
	if player == null or not player.has_animation(animation_name):
		return fallback
	var animation := player.get_animation(animation_name)
	return maxf(0.01, animation.length) if animation else fallback

func _update_hero_info_portrait() -> void:
	if _hero_info_portrait == null or _hero_info_label == null:
		return
	var hero_index: int = hero_controller.selected_index if hero_controller else -1
	var portrait := _hero_portrait_texture(hero_index)
	_hero_info_portrait.texture = portrait
	_hero_info_portrait.visible = portrait != null
	var has_action: bool = combat_manager == null or not combat_manager.has_method("get_hero_action_points") or combat_manager.get_hero_action_points(hero_index) >= 1.0
	_hero_info_portrait.modulate = Color(1.35, 1.25, 0.82, 1.0) if has_action else Color(0.62, 0.62, 0.62, 1.0)
	_hero_info_label.offset_left = 106.0 if portrait != null else 12.0

func _get_circle_crop_material() -> ShaderMaterial:
	if _circle_crop_material == null:
		var shader := Shader.new()
		shader.code = """
shader_type canvas_item;

void fragment() {
	vec2 offset = UV - vec2(0.5);
	if (dot(offset, offset) > 0.25) {
		discard;
	}
	COLOR = texture(TEXTURE, UV) * COLOR;
}
"""
		_circle_crop_material = ShaderMaterial.new()
		_circle_crop_material.shader = shader
	return _circle_crop_material

func _find_first_sprite(root: Node) -> Sprite2D:
	if root is Sprite2D:
		return root
	for child in root.get_children():
		var found := _find_first_sprite(child)
		if found:
			return found
	return null

func _find_first_animation_player(root: Node) -> AnimationPlayer:
	if root is AnimationPlayer:
		return root
	for child in root.get_children():
		var found := _find_first_animation_player(child)
		if found:
			return found
	return null

func _sprite_visual_size(sprite: Sprite2D) -> Vector2:
	if sprite.region_enabled:
		return sprite.region_rect.size
	if sprite.texture:
		return sprite.texture.get_size()
	return Vector2(40.0, 40.0)

func _draw_command(from: Vector2, to: Vector2, color: Color) -> void:
	draw_line(from, to, color, 2.0)
	draw_arc(to, 10.0, 0.0, TAU, 24, color, 2.0)

func _hero_attack_range(index: int) -> float:
	if index >= 0 and index < hero_configs.size():
		return float(hero_configs[index].get("attack_range", 120.0))
	return 120.0

func _draw_health_bar(position: Vector2, health: float, max_health: float) -> void:
	var width := 52.0
	var height := 6.0
	var ratio := clampf(health / maxf(max_health, 0.01), 0.0, 1.0)
	var bg := Rect2(position - Vector2(width * 0.5, height * 0.5), Vector2(width, height))
	var fg := Rect2(bg.position, Vector2(width * ratio, height))
	draw_rect(bg, Color(0.08, 0.08, 0.08, 0.86), true)
	draw_rect(fg, Color(0.1, 0.9, 0.25, 0.95), true)
	draw_rect(bg, Color.BLACK, false, 1.0)

func _draw_energy_bar(position: Vector2, energy: float, max_energy: float) -> void:
	var width := 52.0
	var height := 5.0
	var ratio := clampf(energy / maxf(max_energy, 0.01), 0.0, 1.0)
	var bg := Rect2(position - Vector2(width * 0.5, height * 0.5), Vector2(width, height))
	var fg := Rect2(bg.position, Vector2(width * ratio, height))
	draw_rect(bg, Color(0.05, 0.05, 0.08, 0.86), true)
	draw_rect(fg, Color(0.24, 0.62, 1.0, 0.95), true)
	draw_rect(bg, Color.BLACK, false, 1.0)

func _skill_energy_cost(skill: Dictionary) -> float:
	if skill.has("energy_cost"):
		return maxf(0.0, float(skill.get("energy_cost", 0.0)))
	for cost in skill.get("costs", []):
		if cost is Dictionary and str(cost.get("type", "")) == "energy":
			return maxf(0.0, float(cost.get("amount", 0.0)))
	return 0.0

func _hero_ultimate_cooldown(hero_index: int) -> float:
	if hero_index >= 0 and hero_index < hero_configs.size():
		return maxf(0.01, float(hero_configs[hero_index].get("ultimate_cooldown", 10.0)))
	return 10.0

func _on_ultimate_feedback(hero_index: int, text: String) -> void:
	if hero_index < 0 or hero_index >= moving_targets.size():
		return
	if combat_presentation:
		combat_presentation.play("floating_text", {
			"target": moving_targets[hero_index],
			"text": text
		})

func _on_active_skill_cast(hero_index: int, active_slot: int, center: Vector2, radius: float, damage: float, _name: String) -> void:
	var time_stop_duration := _active_skill_time_stop_duration(hero_index, active_slot)
	if combat_manager:
		if combat_manager.has_method("cast_hero_active_skill"):
			if not combat_manager.cast_hero_active_skill(hero_index, active_slot, center):
				_on_ultimate_feedback(hero_index, "技能暂不可释放")
			else:
				_begin_skill_time_stop(time_stop_duration)
			return
		combat_manager.apply_ultimate_damage(center, radius, damage)
	if combat_presentation:
		combat_presentation.play("burst", {
			"center": center,
			"radius": radius
		})
	_begin_skill_time_stop(time_stop_duration)

func _active_skill_time_stop_duration(hero_index: int, active_slot: int) -> float:
	if combat_manager and combat_manager.has_method("get_active_skill_time_stop_duration"):
		return combat_manager.get_active_skill_time_stop_duration(hero_index, active_slot)
	return 0.0

func _on_combat_effect_spawned(effect: Dictionary) -> void:
	if combat_presentation:
		combat_presentation.play("combat_effect", effect)

func _on_damage_number_events(events: Array[Dictionary]) -> void:
	if combat_presentation:
		combat_presentation.play("damage_numbers", {"events": events})

func _on_active_skill_cooldowns_reduced(hero_index: int, seconds: float) -> void:
	if hero_controller:
		hero_controller.reduce_ultimate_cooldown(hero_index, seconds)

func _on_inventory_item_drag_released(item: Dictionary, source_index: int, screen_position: Vector2) -> void:
	var hero_index := _hero_index_at_screen_position(screen_position)
	if hero_index < 0:
		_hide_equipment_compare_popup()
		return
	if _equip_inventory_item_to_hero(hero_index, source_index, item):
		_on_ultimate_feedback(hero_index, "已装备 %s" % str(item.get("name", "装备")))
	_hide_equipment_compare_popup()

func _begin_equipment_drag_time_stop() -> void:
	if _equipment_drag_time_stop_active:
		return
	_equipment_drag_time_stop_active = true
	_time_scale_before_equipment_drag = Engine.time_scale
	Engine.time_scale = 0.0

func _on_inventory_item_drag_finished() -> void:
	_hide_equipment_compare_popup()
	_end_equipment_drag_time_stop()

func _end_equipment_drag_time_stop() -> void:
	if not _equipment_drag_time_stop_active:
		return
	_equipment_drag_time_stop_active = false
	Engine.time_scale = _time_scale_before_equipment_drag

func _on_inventory_item_drag_hovered(item: Dictionary, screen_position: Vector2) -> void:
	var hero_index := _hero_index_at_screen_position(screen_position)
	if hero_index < 0:
		_hide_equipment_compare_popup()
		return
	var slot := str(item.get("slot", ""))
	if not EQUIPMENT_SLOTS.has(slot):
		_hide_equipment_compare_popup()
		return
	var current: Dictionary = _hero_equipment[hero_index].get(slot, {}) if hero_index < _hero_equipment.size() else {}
	_show_equipment_compare_popup(hero_index, item, current, screen_position)

func _show_equipment_compare_popup(hero_index: int, candidate: Dictionary, current: Dictionary, screen_position: Vector2) -> void:
	if _equipment_compare_popup == null or _equipment_compare_label == null:
		return
	var slot := str(candidate.get("slot", ""))
	var lines: Array[String] = []
	lines.append("%s：%s" % [_equipment_slot_name(slot), str(candidate.get("name", "装备"))])
	lines.append("替换：%s" % (str(current.get("name", "空")) if not current.is_empty() else "空"))
	lines.append("属性变化")
	var changes := _equipment_compare_lines(candidate, current)
	if changes.is_empty():
		lines.append("无变化")
	else:
		lines.append_array(changes)
	_equipment_compare_label.text = "\n".join(lines)
	_equipment_compare_popup.size = Vector2(280.0, 168.0)
	var desired_position := screen_position + Vector2(18.0, 14.0)
	var viewport_size := get_viewport_rect().size
	desired_position.x = clampf(desired_position.x, 8.0, maxf(8.0, viewport_size.x - _equipment_compare_popup.size.x - 8.0))
	desired_position.y = clampf(desired_position.y, 8.0, maxf(8.0, viewport_size.y - _equipment_compare_popup.size.y - 8.0))
	_equipment_compare_popup.position = desired_position
	_equipment_compare_popup.visible = true

func _hide_equipment_compare_popup() -> void:
	if _equipment_compare_popup:
		_equipment_compare_popup.visible = false

func _equipment_compare_lines(candidate: Dictionary, current: Dictionary) -> Array[String]:
	var lines: Array[String] = []
	var candidate_flat: Dictionary = candidate.get("flat_modifiers", {})
	var current_flat: Dictionary = current.get("flat_modifiers", {})
	var flat_keys := {}
	for key in candidate_flat.keys():
		flat_keys[str(key)] = true
	for key in current_flat.keys():
		flat_keys[str(key)] = true
	for key in flat_keys.keys():
		var delta := float(candidate_flat.get(key, 0.0)) - float(current_flat.get(key, 0.0))
		if is_zero_approx(delta):
			continue
		lines.append("%s %s%.1f" % [_attribute_name(key), "+" if delta > 0.0 else "", delta])
	var candidate_multi: Dictionary = candidate.get("multiplier_modifiers", {})
	var current_multi: Dictionary = current.get("multiplier_modifiers", {})
	var multi_keys := {}
	for key in candidate_multi.keys():
		multi_keys[str(key)] = true
	for key in current_multi.keys():
		multi_keys[str(key)] = true
	for key in multi_keys.keys():
		var delta_percent := (float(candidate_multi.get(key, 1.0)) - float(current_multi.get(key, 1.0))) * 100.0
		if is_zero_approx(delta_percent):
			continue
		lines.append("%s %s%.1f%%" % [_attribute_name(key), "+" if delta_percent > 0.0 else "", delta_percent])
	return lines

func _equipment_slot_name(slot: String) -> String:
	match slot:
		"weapon":
			return "武器"
		"armor":
			return "防具"
		"jewelry":
			return "饰品"
	return slot

func _attribute_name(attribute: String) -> String:
	match attribute:
		"attack_damage":
			return "攻击"
		"attack_range":
			return "射程"
		"attack_speed":
			return "攻速"
		"health":
			return "生命"
		"critical_chance":
			return "暴击"
		"critical_damage":
			return "暴伤"
		"cooldown_reduction":
			return "冷却缩减"
		"armor":
			return "护甲"
		"energy":
			return "能量"
		"energy_regen":
			return "能量恢复"
		"action_points":
			return "行动力"
		"action_regen":
			return "行动力恢复"
		"move_speed":
			return "移速"
		"physique":
			return "体魄"
		"intelligence":
			return "智力"
		"morality":
			return "品德"
		"charm":
			return "魅力"
		"technique":
			return "技巧"
		"luck":
			return "幸运"
	return attribute

func _hero_index_at_screen_position(screen_position: Vector2) -> int:
	var best_index := -1
	var best_distance := HERO_EQUIP_DROP_RADIUS * HERO_EQUIP_DROP_RADIUS
	for i in range(moving_targets.size()):
		if combat_manager and not combat_manager.is_hero_alive(i):
			continue
		var hero_screen_position: Vector2 = get_viewport_transform() * moving_targets[i].global_position
		var distance := screen_position.distance_squared_to(hero_screen_position)
		if distance <= best_distance:
			best_distance = distance
			best_index = i
	return best_index

func _equip_inventory_item_to_hero(hero_index: int, source_index: int, item: Dictionary) -> bool:
	if inventory_manager == null or hero_index < 0 or hero_index >= _hero_equipment.size() or item.is_empty():
		return false
	var slot := str(item.get("slot", ""))
	if not EQUIPMENT_SLOTS.has(slot):
		if _inventory_hud and _inventory_hud.has_method("_on_item_rejected"):
			_inventory_hud.call("_on_item_rejected", item, "invalid_slot")
		return false
	var current: Dictionary = inventory_manager.get_item(source_index)
	if current.is_empty() or str(current.get("instance_id", "")) != str(item.get("instance_id", "")):
		return false
	var removed: Dictionary = inventory_manager.remove_item(source_index)
	if removed.is_empty():
		return false
	var replaced: Dictionary = _hero_equipment[hero_index].get(slot, {})
	_hero_equipment[hero_index][slot] = removed
	if not replaced.is_empty():
		inventory_manager.add_item_to_slot(replaced, source_index)
	_rebuild_hero_configs_from_equipment()
	return true

func _on_monster_killed_at_for_inventory(_experience: int, position: Vector2) -> void:
	roll_equipment_drop(1.0, position)
	if global_effect_manager:
		global_effect_manager.emit_event("monster_killed", {
			"amount": 1,
			"experience": _experience,
			"position": position
		})

func roll_equipment_drop(chance_multiplier: float = 1.0, drop_position = null) -> void:
	_setup_inventory_system()
	if equipment_drop_system == null:
		return
	var item: Dictionary = equipment_drop_system.roll_drop(chance_multiplier)
	if item.is_empty():
		return
	var position: Vector2 = drop_position if drop_position is Vector2 else (core_target.global_position if core_target else Vector2.ZERO)
	_spawn_equipment_pickup(item, position)

func create_equipment_drop(drop_position = null, tier: int = 0) -> void:
	_setup_inventory_system()
	if equipment_drop_system == null or not equipment_drop_system.has_method("create_random_drop"):
		return
	var item: Dictionary = equipment_drop_system.create_random_drop(tier)
	if item.is_empty():
		return
	var position: Vector2 = drop_position if drop_position is Vector2 else (core_target.global_position if core_target else Vector2.ZERO)
	_spawn_equipment_pickup(item, position)

func _spawn_equipment_pickup(item: Dictionary, position: Vector2) -> void:
	var pickup := Area2D.new()
	pickup.set_script(EQUIPMENT_PICKUP_SCRIPT)
	pickup.global_position = position
	pickup.z_index = 95
	add_child(pickup)
	pickup.setup(item)
	pickup.pickup_clicked.connect(_on_equipment_pickup_clicked)

func _on_equipment_pickup_clicked(pickup) -> void:
	if pickup == null or not is_instance_valid(pickup):
		return
	_setup_inventory_system()
	var item: Dictionary = pickup.item
	if inventory_manager == null or not inventory_manager.add_item(item):
		return
	var start_position: Vector2 = get_viewport().get_canvas_transform() * pickup.global_position
	pickup.queue_free()
	_play_loot_fly_to_inventory(item, start_position)

func _play_loot_fly_to_inventory(item: Dictionary, start_position: Vector2) -> void:
	if _loot_fly_layer == null or _inventory_hud == null:
		return
	var end_position: Vector2 = _inventory_hud.get_backpack_button_screen_center()
	var flyer := Polygon2D.new()
	flyer.polygon = PackedVector2Array([
		Vector2(0.0, -13.0),
		Vector2(12.0, 10.0),
		Vector2(-12.0, 10.0)
	])
	flyer.color = _equipment_tier_color(int(item.get("tier", 1)))
	flyer.position = start_position
	_loot_fly_layer.add_child(flyer)
	var tween := create_tween()
	tween.set_trans(Tween.TRANS_CUBIC)
	tween.set_ease(Tween.EASE_OUT)
	var arc_height := maxf(72.0, start_position.distance_to(end_position) * 0.18)
	tween.tween_method(func(t: float) -> void:
		if not is_instance_valid(flyer):
			return
		var curved := start_position.lerp(end_position, t)
		curved.y -= sin(t * PI) * arc_height
		flyer.position = curved
		flyer.scale = Vector2.ONE * lerpf(1.0, 0.35, t)
		flyer.modulate.a = lerpf(1.0, 0.35, t)
	, 0.0, 1.0, 0.48)
	tween.finished.connect(func() -> void:
		if is_instance_valid(flyer):
			flyer.queue_free()
	)

func _equipment_tier_color(tier: int) -> Color:
	match tier:
		2:
			return Color(0.58, 0.9, 0.68)
		3:
			return Color(0.55, 0.72, 1.0)
		4:
			return Color(1.0, 0.72, 0.32)
	return Color(0.92, 0.92, 0.86)

func _on_global_effect_added(effect_id: String, definition: Dictionary) -> void:
	_refresh_global_effect_bar()
	if not _level_started:
		return
	var relic_name := str(definition.get("relic_name", definition.get("name", effect_id)))
	if moving_targets.size() > 0:
		_on_ultimate_feedback(0, "获得遗物：%s" % relic_name)

func _on_global_effect_removed(_effect_id: String) -> void:
	_refresh_global_effect_bar()
	_hide_global_effect_popup()
