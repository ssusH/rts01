extends Node2D
class_name GPUPathAgentManager

signal damage_number_events(events: Array[Dictionary])
signal monster_killed(experience: int)
signal monster_killed_at(experience: int, position: Vector2)

const SHADER_PATH := "res://scripts/PathfindingSystem/shaders/gpu_agent_step.glsl"
const COMBAT_SHADER_PATH := "res://scripts/PathfindingSystem/shaders/gpu_combat_step.glsl"
const BUILD_MM_SHADER_PATH := "res://scripts/PathfindingSystem/shaders/gpu_build_multimesh.glsl"
const CLEAR_GRID_SHADER_PATH := "res://scripts/PathfindingSystem/shaders/gpu_clear_agent_grid.glsl"
const BUILD_GRID_SHADER_PATH := "res://scripts/PathfindingSystem/shaders/gpu_build_agent_grid.glsl"
const CPU_MANAGER_SCRIPT := preload("res://scripts/PathfindingSystem/BatchPathAgentManager.gd")
const DAMAGE_SCALE := 1000
const MAX_AGENTS_PER_CELL := 64
const MAX_COMBAT_EFFECTS := 64
const COMBAT_EFFECT_STRIDE := 16
const MAX_DAMAGE_NUMBER_EVENTS := 128
const DAMAGE_NUMBER_EVENT_STRIDE := 3
const TYPE_PARAM_STRIDE := 9
const TARGET_TYPE_HERO := 1
const TARGET_TYPE_CORE := 2

var world
var flow_manager
var map_system
var unit_count: int = 1500
var active_count: int = 0
var target_count: int = 1
var type_count: int = 1
var hero_target_count: int = 0

var positions := PackedVector2Array()
var velocities := PackedVector2Array()
var type_ids := PackedInt32Array()
var instance_ids := PackedInt32Array()
var target_ids := PackedInt32Array()
var taunt_target_ids := PackedInt32Array()
var taunt_remaining := PackedFloat32Array()
var silence_remaining := PackedFloat32Array()
var flying_states := PackedInt32Array()
var colors: Array[Color] = []
var monster_configs: Array[Dictionary] = []
var respawn_count: int = 0
var invalid_reset_count: int = 0
var kill_count: int = 0
var spawned_count: int = 0
var kill_counts_by_type: Dictionary = {}
var _next_instance_id: int = 1

var rd: RenderingDevice
var shader: RID
var pipeline: RID
var combat_shader: RID
var combat_pipeline: RID
var build_mm_shader: RID
var build_mm_pipeline: RID
var clear_grid_shader: RID
var clear_grid_pipeline: RID
var build_grid_shader: RID
var build_grid_pipeline: RID
var uniform_sets: Array[RID] = []
var combat_uniform_sets: Array[RID] = []
var build_mm_uniform_sets: Array[RID] = []
var build_grid_uniform_sets: Array[RID] = []
var clear_grid_uniform_set: RID

var buf_pos_x: Array[RID] = []
var buf_pos_y: Array[RID] = []
var buf_vel_x: Array[RID] = []
var buf_vel_y: Array[RID] = []
var buf_type: RID
var buf_field_dirs: RID
var buf_layer_blocked: RID
var buf_target_positions: RID
var buf_target_states: RID
var buf_selected_target_ids: RID
var buf_taunt_target_ids: RID
var buf_taunt_remaining: RID
var buf_silence_remaining: RID
var buf_flying_states: RID
var buf_type_params: RID
var buf_type_colors: RID
var buf_hero_params: RID
var buf_monster_health: RID
var buf_hero_damage_accum: RID
var buf_combat_effects: RID
var buf_damage_number_event_count: RID
var buf_damage_number_events: RID
var buf_damage_number_accum: RID
var buf_multimesh_out: RID
var buf_cell_counts: RID
var buf_cell_agents: RID
var buf_terrain_flags: RID
var buf_terrain_speed: RID
var buf_terrain_damage: RID
var buf_destructible_damage_accum: RID
var cur: int = 0
var frame_seed: int = 1

var _rng := RandomNumberGenerator.new()
var _multimesh_instance: MultiMeshInstance2D
var _multimesh: MultiMesh
var _circle_texture: Texture2D
var _field_dirs := PackedFloat32Array()
var _layer_blocked := PackedInt32Array()
var _target_positions := PackedFloat32Array()
var _target_states := PackedFloat32Array()
var _type_params := PackedFloat32Array()
var _type_colors := PackedFloat32Array()
var _hero_params := PackedFloat32Array()
var _monster_health := PackedFloat32Array()
var _combat_effect_params := PackedFloat32Array()
var _combat_effect_count: int = 0
var _combat_hero_configs: Array[Dictionary] = []
var _combat_ready := false
var _combat_readback_timer := 0.0
var _combat_readback_interval := 0.18
var _damage_number_readback_timer := 0.0
var _damage_number_readback_interval := 0.12
var _gpu_ready := false
var _cpu_fallback: Node2D
var _uploaded_field_revision: int = -1
var _ultimate_preview_active: bool = false
var _ultimate_preview_center := Vector2.ZERO
var _ultimate_preview_radius: float = 0.0
var _uploaded_terrain_revision: int = -1
var _destructible_readback_timer: float = 0.0
var _destructible_readback_interval: float = 0.12
var _target_state_provider := Callable()

func set_map_system(system) -> void:
	map_system = system
	if _cpu_fallback and _cpu_fallback.has_method("set_map_system"):
		_cpu_fallback.set_map_system(system)
	if _gpu_ready:
		_upload_terrain_buffers()

func set_target_state_provider(provider: Callable) -> void:
	_target_state_provider = provider
	if _cpu_fallback and _cpu_fallback.has_method("set_target_state_provider"):
		_cpu_fallback.set_target_state_provider(provider)

func notify_navigation_changed() -> void:
	if not _gpu_ready:
		if _cpu_fallback and _cpu_fallback.has_method("notify_navigation_changed"):
			_cpu_fallback.notify_navigation_changed()
		return
	_upload_blocked_buffer()
	_upload_terrain_buffers()

func get_terrain_damage_per_second(position: Vector2) -> float:
	return map_system.get_damage_per_second(world.world_to_cell(position)) if map_system else 0.0

func is_monster_flying(index: int) -> bool:
	if not _gpu_ready and _cpu_fallback and _cpu_fallback.has_method("is_monster_flying"):
		return _cpu_fallback.is_monster_flying(index)
	return index >= 0 and index < active_count and flying_states[index] != 0

func setup(grid_world, manager, count: int, configs: Array[Dictionary] = [], hero_count: int = 0, spawn_initial: bool = true) -> void:
	world = grid_world
	flow_manager = manager
	monster_configs = _normalize_monster_configs(configs, count)
	unit_count = maxi(count, _get_configured_unit_count(monster_configs))
	active_count = 0
	kill_count = 0
	spawned_count = 0
	_next_instance_id = 1
	kill_counts_by_type.clear()
	target_count = maxi(1, flow_manager.get_target_count())
	type_count = maxi(1, monster_configs.size())
	hero_target_count = clampi(hero_count, 0, target_count)
	_rng.seed = 19
	_resize_arrays(unit_count)
	if spawn_initial:
		active_count = unit_count
		_assign_type_ids()
		for i in range(active_count):
			_spawn_unit(i)
		spawned_count = active_count
	_setup_multimesh()
	_init_gpu()
	if not _gpu_ready:
		push_warning("[GPUPathAgentManager] RenderingDevice unavailable; falling back to CPU simulation.")
		_cpu_fallback = CPU_MANAGER_SCRIPT.new()
		add_child(_cpu_fallback)
		_cpu_fallback.set_map_system(map_system)
		_cpu_fallback.set_target_state_provider(_target_state_provider)
		_cpu_fallback.setup(world, flow_manager, unit_count, monster_configs, hero_target_count, spawn_initial)
		_cpu_fallback.monster_killed.connect(func(experience: int): monster_killed.emit(experience))
		_cpu_fallback.monster_killed_at.connect(func(experience: int, position: Vector2): monster_killed_at.emit(experience, position))
		_multimesh_instance.visible = false
		return
	_upload_static_buffers()
	_upload_agent_buffers()
	_update_multimesh_cpu_full()

func update_units(delta: float) -> void:
	if not _gpu_ready:
		if _cpu_fallback:
			_cpu_fallback.update_units(delta)
			active_count = _cpu_fallback.get_active_count()
			kill_count = _cpu_fallback.kill_count
			spawned_count = _cpu_fallback.spawned_count
			kill_counts_by_type = _cpu_fallback.get_kill_counts_by_type() if _cpu_fallback.has_method("get_kill_counts_by_type") else {}
		return
	if active_count <= 0:
		_multimesh.visible_instance_count = 0
		return
	_upload_field_buffers_if_dirty()
	_upload_terrain_buffers_if_dirty()
	_dispatch_step(delta)

func update_units_and_combat_gpu(delta: float, hero_health: PackedFloat32Array) -> PackedFloat32Array:
	var target_damage := PackedFloat32Array()
	target_damage.resize(target_count)
	if not _gpu_ready or not _combat_ready:
		update_units(delta)
		return target_damage
	if active_count <= 0:
		_multimesh.visible_instance_count = 0
		return target_damage
	_upload_field_buffers_if_dirty()
	_upload_terrain_buffers_if_dirty()
	_upload_target_positions()
	_upload_hero_params(hero_health)
	_clear_hero_damage_buffer()
	var capture_damage_numbers := _begin_damage_number_capture(delta)
	_dispatch_step_and_combat(delta, capture_damage_numbers)
	_readback_damage_number_events(capture_damage_numbers)

	var raw_damage := rd.buffer_get_data(buf_hero_damage_accum, 0, target_count * 4).to_int32_array()
	for i in range(target_count):
		target_damage[i] = float(raw_damage[i]) / float(DAMAGE_SCALE)

	_combat_readback_timer -= delta
	if _combat_readback_timer <= 0.0:
		_combat_readback_timer = _combat_readback_interval
		_readback_dead_monsters()
	return target_damage

func get_active_agent_manager():
	return _cpu_fallback if not _gpu_ready and _cpu_fallback else self

func get_active_count() -> int:
	if not _gpu_ready and _cpu_fallback and _cpu_fallback.has_method("get_active_count"):
		return _cpu_fallback.get_active_count()
	return active_count

func sync_agent_state_for_cpu_consumers() -> void:
	if not _gpu_ready:
		if _cpu_fallback and _cpu_fallback.has_method("sync_agent_state_for_cpu_consumers"):
			_cpu_fallback.sync_agent_state_for_cpu_consumers()
		return
	_readback_agent_state()

func get_selected_target_id(index: int) -> int:
	if not _gpu_ready and _cpu_fallback and _cpu_fallback.has_method("get_selected_target_id"):
		return int(_cpu_fallback.get_selected_target_id(index))
	return target_ids[index] if index >= 0 and index < active_count else -1

func find_nearest_monster_position(center: Vector2, max_range: float):
	if not _gpu_ready and _cpu_fallback and _cpu_fallback.has_method("find_nearest_monster_position"):
		return _cpu_fallback.find_nearest_monster_position(center, max_range)
	var best_position = null
	var best_distance := max_range * max_range
	for i in range(active_count):
		var distance := center.distance_squared_to(positions[i])
		if distance <= best_distance:
			best_distance = distance
			best_position = positions[i]
	return best_position

func get_kill_counts_by_type() -> Dictionary:
	if not _gpu_ready and _cpu_fallback and _cpu_fallback.has_method("get_kill_counts_by_type"):
		return _cpu_fallback.get_kill_counts_by_type()
	return kill_counts_by_type.duplicate(true)

func set_ultimate_preview(active: bool, center: Vector2 = Vector2.ZERO, radius: float = 0.0) -> void:
	_ultimate_preview_active = active and radius > 0.0
	_ultimate_preview_center = center
	_ultimate_preview_radius = radius if _ultimate_preview_active else 0.0

func push_units_out_of_obstacle(_cells: Array[Vector2i]) -> void:
	if not _gpu_ready:
		if _cpu_fallback:
			_cpu_fallback.push_units_out_of_obstacle(_cells)
		return
	_readback_agent_state()
	_upload_blocked_buffer()
	var moved_indices := PackedInt32Array()
	for i in range(active_count):
		if flying_states[i] != 0:
			continue
		var layer = flow_manager.get_layer(type_ids[i])
		if layer == null:
			continue
		var unit_cell: Vector2i = world.world_to_cell(positions[i])
		if _is_actual_open_cell(unit_cell, layer):
			continue
		var open_cell := _find_nearest_open_cell(unit_cell, layer)
		positions[i] = world.cell_to_world(open_cell)
		velocities[i] = Vector2.ZERO
		moved_indices.append(i)
	if not moved_indices.is_empty():
		_upload_pushed_units(moved_indices)
		_update_multimesh_cpu_full()

func spawn_units(type_id: int, amount: int, center: Vector2, spread: bool = true, distribution: int = 0) -> int:
	if not _gpu_ready:
		if _cpu_fallback and _cpu_fallback.has_method("spawn_units"):
			var created: int = _cpu_fallback.spawn_units(type_id, amount, center, spread, distribution)
			active_count = _cpu_fallback.get_active_count()
			spawned_count = _cpu_fallback.spawned_count
			return created
		return 0
	if amount <= 0 or unit_count <= 0:
		return 0
	var created := 0
	var start_index := active_count
	var clamped_type := clampi(type_id, 0, maxi(0, monster_configs.size() - 1))
	var positions_to_use := _make_spawn_positions(clamped_type, amount, center, spread, distribution)
	for spawn_position in positions_to_use:
		if active_count >= unit_count:
			break
		_spawn_unit_at(active_count, clamped_type, spawn_position)
		if active_count < _monster_health.size():
			_monster_health[active_count] = _monster_max_health(active_count)
		active_count += 1
		created += 1
	spawned_count += created
	if created > 0:
		_upload_spawned_agent_buffers(start_index, created)
		if _combat_ready:
			_upload_spawned_health(start_index, created)
		_update_spawned_multimesh(start_index, created)
	return created

func deactivate_unit(index: int, killed: bool = false) -> void:
	if not _gpu_ready:
		if _cpu_fallback and _cpu_fallback.has_method("deactivate_unit"):
			_cpu_fallback.deactivate_unit(index, killed)
			active_count = _cpu_fallback.get_active_count()
			kill_count = _cpu_fallback.kill_count
			kill_counts_by_type = _cpu_fallback.get_kill_counts_by_type() if _cpu_fallback.has_method("get_kill_counts_by_type") else {}
		return
	if index < 0 or index >= active_count:
		return
	_readback_agent_state()
	_deactivate_unit_local(index, killed)
	_upload_agent_buffers()
	if _combat_ready:
		rd.buffer_update(buf_monster_health, 0, _monster_health.size() * 4, _monster_health.to_byte_array())
		_clear_damage_number_accum_buffer()
	_update_multimesh_cpu_full()

func _deactivate_unit_local(index: int, killed: bool) -> void:
	if killed:
		kill_count += 1
		_add_kill_count_for_type(int(type_ids[index]))
		monster_killed.emit(_monster_experience(index))
		monster_killed_at.emit(_monster_experience(index), positions[index])
	var last := active_count - 1
	if index != last:
		_swap_units(index, last)
	active_count -= 1

func _resize_arrays(count: int) -> void:
	positions.resize(count)
	velocities.resize(count)
	type_ids.resize(count)
	instance_ids.resize(count)
	target_ids.resize(count)
	target_ids.fill(-1)
	taunt_target_ids.resize(count)
	taunt_target_ids.fill(-1)
	taunt_remaining.resize(count)
	silence_remaining.resize(count)
	flying_states.resize(count)
	colors.resize(count)

func _spawn_unit(i: int) -> void:
	var type_id := type_ids[i]
	var config := monster_configs[type_id]
	instance_ids[i] = _allocate_instance_id()
	colors[i] = config.get("color", Color.WHITE)
	positions[i] = _get_spawn_position(type_id)
	velocities[i] = Vector2.ZERO
	target_ids[i] = -1
	taunt_target_ids[i] = -1
	taunt_remaining[i] = 0.0
	silence_remaining[i] = 0.0
	flying_states[i] = 1 if bool(config.get("can_fly", false)) else 0

func _spawn_unit_at(i: int, type_id: int, spawn_position: Vector2) -> void:
	type_ids[i] = type_id
	var config := monster_configs[type_id]
	instance_ids[i] = _allocate_instance_id()
	colors[i] = config.get("color", Color.WHITE)
	positions[i] = spawn_position
	velocities[i] = Vector2.ZERO
	target_ids[i] = -1
	taunt_target_ids[i] = -1
	taunt_remaining[i] = 0.0
	silence_remaining[i] = 0.0
	flying_states[i] = 1 if bool(config.get("can_fly", false)) else 0

func _assign_type_ids() -> void:
	var index := 0
	for type_id in range(type_count):
		var amount := int(monster_configs[type_id].get("count", 0))
		for _n in range(amount):
			if index >= unit_count:
				return
			type_ids[index] = type_id
			index += 1
	while index < unit_count:
		type_ids[index] = index % type_count
		index += 1

func _normalize_monster_configs(configs: Array[Dictionary], fallback_count: int) -> Array[Dictionary]:
	var normalized: Array[Dictionary] = []
	for config in configs:
		var amount := int(config.get("count", 0))
		normalized.append({
			"id": str(config.get("id", "")),
			"name": str(config.get("name", "Monster%d" % normalized.size())),
			"monster_type": str(config.get("monster_type", "minion")),
			"monster_type_name": str(config.get("monster_type_name", "喽啰")),
			"ai_state_machine": str(config.get("ai_state_machine", "basic_combat")),
			"ai_state_machine_path": str(config.get("ai_state_machine_path", "")),
			"ai_detection_range": maxf(0.0, float(config.get("ai_detection_range", 260.0))),
			"radius": maxf(1.0, float(config.get("radius", 8.0))),
			"speed": maxf(1.0, float(config.get("speed", 100.0))),
			"move_speed": maxf(1.0, float(config.get("move_speed", config.get("speed", 100.0)))),
			"color": config.get("color", Color.WHITE),
			"count": maxi(0, amount),
			"health": maxf(1.0, float(config.get("health", 80.0))),
			"energy": maxf(0.0, float(config.get("energy", 0.0))),
			"energy_regen": maxf(0.0, float(config.get("energy_regen", 0.0))),
			"action_points": maxf(0.0, float(config.get("action_points", 0.0))),
			"action_regen": maxf(0.0, float(config.get("action_regen", 0.0))),
			"armor": maxf(0.0, float(config.get("armor", 0.0))),
			"critical_chance": clampf(float(config.get("critical_chance", 0.0)), 0.0, 1.0),
			"critical_damage": maxf(1.0, float(config.get("critical_damage", 1.5))),
			"cooldown_reduction": clampf(float(config.get("cooldown_reduction", 0.0)), 0.0, 0.9),
			"attack_range": maxf(1.0, float(config.get("attack_range", 36.0))),
			"attack_damage": maxf(0.0, float(config.get("attack_damage", 5.0))),
			"attack_speed": maxf(0.01, float(config.get("attack_speed", 1.0))),
			"skills": config.get("skills", []),
			"passive_skills": config.get("passive_skills", []),
			"active_skill": config.get("active_skill", {}),
			"can_destroy_obstacles": bool(config.get("can_destroy_obstacles", false)),
			"obstacle_damage": maxf(0.0, float(config.get("obstacle_damage", 0.0))),
			"target_mask": _target_mask(config.get("target_types", ["hero", "core"])),
			"can_fly": bool(config.get("can_fly", false)),
			"experience": maxi(0, int(config.get("experience", 1)))
		})
	if not normalized.is_empty():
		return normalized
	push_error("[GPUPathAgentManager] Monster configs must be loaded from gameplay config.")
	return []

func _target_mask(target_types) -> int:
	var mask := 0
	var values: Array = target_types if target_types is Array else ["hero", "core"]
	for target_type in values:
		match str(target_type):
			"hero":
				mask |= TARGET_TYPE_HERO
			"core":
				mask |= TARGET_TYPE_CORE
	return mask if mask != 0 else TARGET_TYPE_CORE

func _monster_experience(index: int) -> int:
	if index < 0 or index >= type_ids.size():
		return 0
	var type_id := int(type_ids[index])
	return maxi(0, int(monster_configs[type_id].get("experience", 1))) if type_id >= 0 and type_id < monster_configs.size() else 0

func get_unit_instance_id(index: int) -> int:
	return int(instance_ids[index]) if index >= 0 and index < active_count and index < instance_ids.size() else 0

func is_monster_silenced(index: int) -> bool:
	if not _gpu_ready and _cpu_fallback and _cpu_fallback.has_method("is_monster_silenced"):
		return _cpu_fallback.is_monster_silenced(index)
	return index >= 0 and index < active_count and index < silence_remaining.size() and silence_remaining[index] > 0.0

func _allocate_instance_id() -> int:
	var value := _next_instance_id
	_next_instance_id += 1
	return value

func _add_kill_count_for_type(type_id: int) -> void:
	var key := str(type_id)
	kill_counts_by_type[key] = int(kill_counts_by_type.get(key, 0)) + 1

func _get_configured_unit_count(configs: Array[Dictionary]) -> int:
	var total := 0
	for config in configs:
		total += int(config.get("count", 0))
	return total

func _init_gpu() -> void:
	rd = RenderingServer.create_local_rendering_device()
	if rd == null:
		rd = RenderingServer.get_rendering_device()
	if rd == null:
		return
	var shader_file := load(SHADER_PATH) as RDShaderFile
	if shader_file == null:
		push_warning("[GPUPathAgentManager] Shader import missing or invalid: %s" % SHADER_PATH)
		return
	shader = rd.shader_create_from_spirv(shader_file.get_spirv())
	if not shader.is_valid():
		return
	pipeline = rd.compute_pipeline_create(shader)
	if not pipeline.is_valid():
		return
	var combat_shader_file := load(COMBAT_SHADER_PATH) as RDShaderFile
	if combat_shader_file:
		combat_shader = rd.shader_create_from_spirv(combat_shader_file.get_spirv())
		if combat_shader.is_valid():
			combat_pipeline = rd.compute_pipeline_create(combat_shader)
	var build_mm_shader_file := load(BUILD_MM_SHADER_PATH) as RDShaderFile
	if build_mm_shader_file == null:
		push_warning("[GPUPathAgentManager] Shader import missing or invalid: %s" % BUILD_MM_SHADER_PATH)
		return
	build_mm_shader = rd.shader_create_from_spirv(build_mm_shader_file.get_spirv())
	if not build_mm_shader.is_valid():
		return
	build_mm_pipeline = rd.compute_pipeline_create(build_mm_shader)
	if not build_mm_pipeline.is_valid():
		return
	var clear_grid_shader_file := load(CLEAR_GRID_SHADER_PATH) as RDShaderFile
	if clear_grid_shader_file == null:
		push_warning("[GPUPathAgentManager] Shader import missing or invalid: %s" % CLEAR_GRID_SHADER_PATH)
		return
	clear_grid_shader = rd.shader_create_from_spirv(clear_grid_shader_file.get_spirv())
	if not clear_grid_shader.is_valid():
		return
	clear_grid_pipeline = rd.compute_pipeline_create(clear_grid_shader)
	if not clear_grid_pipeline.is_valid():
		return
	var build_grid_shader_file := load(BUILD_GRID_SHADER_PATH) as RDShaderFile
	if build_grid_shader_file == null:
		push_warning("[GPUPathAgentManager] Shader import missing or invalid: %s" % BUILD_GRID_SHADER_PATH)
		return
	build_grid_shader = rd.shader_create_from_spirv(build_grid_shader_file.get_spirv())
	if not build_grid_shader.is_valid():
		return
	build_grid_pipeline = rd.compute_pipeline_create(build_grid_shader)
	if not build_grid_pipeline.is_valid():
		return
	var zero_agents := _zero_float_bytes(unit_count)
	buf_pos_x = [rd.storage_buffer_create(unit_count * 4, zero_agents), rd.storage_buffer_create(unit_count * 4, zero_agents)]
	buf_pos_y = [rd.storage_buffer_create(unit_count * 4, zero_agents), rd.storage_buffer_create(unit_count * 4, zero_agents)]
	buf_vel_x = [rd.storage_buffer_create(unit_count * 4, zero_agents), rd.storage_buffer_create(unit_count * 4, zero_agents)]
	buf_vel_y = [rd.storage_buffer_create(unit_count * 4, zero_agents), rd.storage_buffer_create(unit_count * 4, zero_agents)]
	buf_type = rd.storage_buffer_create(unit_count * 4, type_ids.to_byte_array())
	var field_count: int = target_count * type_count * world.width * world.height * 2
	buf_field_dirs = rd.storage_buffer_create(field_count * 4, _zero_float_bytes(field_count))
	var blocked_count: int = type_count * world.width * world.height
	buf_layer_blocked = rd.storage_buffer_create(blocked_count * 4, _zero_int_bytes(blocked_count))
	buf_target_positions = rd.storage_buffer_create(target_count * 2 * 4, _zero_float_bytes(target_count * 2))
	buf_target_states = rd.storage_buffer_create(target_count * 4, _one_float_bytes(target_count))
	buf_selected_target_ids = rd.storage_buffer_create(unit_count * 4, target_ids.to_byte_array())
	buf_taunt_target_ids = rd.storage_buffer_create(unit_count * 4, taunt_target_ids.to_byte_array())
	buf_taunt_remaining = rd.storage_buffer_create(unit_count * 4, taunt_remaining.to_byte_array())
	buf_silence_remaining = rd.storage_buffer_create(unit_count * 4, silence_remaining.to_byte_array())
	buf_flying_states = rd.storage_buffer_create(unit_count * 4, flying_states.to_byte_array())
	buf_type_params = rd.storage_buffer_create(type_count * TYPE_PARAM_STRIDE * 4, _zero_float_bytes(type_count * TYPE_PARAM_STRIDE))
	buf_type_colors = rd.storage_buffer_create(type_count * 4 * 4, _zero_float_bytes(type_count * 4))
	buf_monster_health = rd.storage_buffer_create(unit_count * 4, _zero_float_bytes(unit_count))
	buf_hero_params = rd.storage_buffer_create(maxi(1, hero_target_count) * 5 * 4, _zero_float_bytes(maxi(1, hero_target_count) * 5))
	buf_hero_damage_accum = rd.storage_buffer_create(maxi(1, target_count) * 4, _zero_int_bytes(maxi(1, target_count)))
	buf_combat_effects = rd.storage_buffer_create(MAX_COMBAT_EFFECTS * COMBAT_EFFECT_STRIDE * 4, _zero_float_bytes(MAX_COMBAT_EFFECTS * COMBAT_EFFECT_STRIDE))
	buf_damage_number_event_count = rd.storage_buffer_create(4, _zero_int_bytes(1))
	buf_damage_number_events = rd.storage_buffer_create(MAX_DAMAGE_NUMBER_EVENTS * DAMAGE_NUMBER_EVENT_STRIDE * 4, _zero_float_bytes(MAX_DAMAGE_NUMBER_EVENTS * DAMAGE_NUMBER_EVENT_STRIDE))
	buf_damage_number_accum = rd.storage_buffer_create(unit_count * 4, _zero_float_bytes(unit_count))
	buf_multimesh_out = rd.storage_buffer_create(unit_count * 12 * 4, _zero_float_bytes(unit_count * 12))
	buf_cell_counts = rd.storage_buffer_create(world.width * world.height * 4, _zero_int_bytes(world.width * world.height))
	buf_cell_agents = rd.storage_buffer_create(world.width * world.height * MAX_AGENTS_PER_CELL * 4, _zero_int_bytes(world.width * world.height * MAX_AGENTS_PER_CELL))
	buf_terrain_flags = rd.storage_buffer_create(world.width * world.height * 4, _zero_int_bytes(world.width * world.height))
	buf_terrain_speed = rd.storage_buffer_create(world.width * world.height * 4, _one_float_bytes(world.width * world.height))
	buf_terrain_damage = rd.storage_buffer_create(world.width * world.height * 4, _zero_float_bytes(world.width * world.height))
	buf_destructible_damage_accum = rd.storage_buffer_create(world.width * world.height * 4, _zero_int_bytes(world.width * world.height))
	_build_uniform_sets()
	_gpu_ready = true

func _build_uniform_sets() -> void:
	uniform_sets.clear()
	for b in range(2):
		var w := 1 - b
		uniform_sets.append(rd.uniform_set_create([
			_u(0, buf_pos_x[b]), _u(1, buf_pos_y[b]),
			_u(2, buf_vel_x[b]), _u(3, buf_vel_y[b]),
			_u(4, buf_pos_x[w]), _u(5, buf_pos_y[w]),
			_u(6, buf_vel_x[w]), _u(7, buf_vel_y[w]),
			_u(8, buf_type),
			_u(9, buf_field_dirs),
			_u(10, buf_layer_blocked),
			_u(11, buf_target_positions),
			_u(12, buf_type_params),
			_u(13, buf_cell_counts),
			_u(14, buf_cell_agents),
			_u(15, buf_terrain_flags),
			_u(16, buf_terrain_speed),
			_u(17, buf_destructible_damage_accum),
			_u(18, buf_target_states),
			_u(19, buf_selected_target_ids),
			_u(20, buf_taunt_target_ids),
			_u(21, buf_taunt_remaining),
			_u(22, buf_flying_states),
			_u(23, buf_silence_remaining),
		], shader, 0))
	_build_combat_uniform_sets()
	_build_multimesh_uniform_sets()
	_build_grid_uniform_sets()

func _build_combat_uniform_sets() -> void:
	combat_uniform_sets.clear()
	if not combat_pipeline.is_valid():
		return
	for b in range(2):
		combat_uniform_sets.append(rd.uniform_set_create([
			_u(0, buf_pos_x[b]),
			_u(1, buf_pos_y[b]),
			_u(2, buf_type),
			_u(3, buf_target_positions),
			_u(4, buf_type_params),
			_u(5, buf_hero_params),
			_u(6, buf_monster_health),
			_u(7, buf_hero_damage_accum),
			_u(8, buf_combat_effects),
			_u(9, buf_damage_number_event_count),
			_u(10, buf_damage_number_events),
				_u(11, buf_damage_number_accum),
				_u(12, buf_terrain_damage),
				_u(13, buf_target_states),
				_u(14, buf_selected_target_ids),
				_u(15, buf_taunt_target_ids),
				_u(16, buf_taunt_remaining),
				_u(17, buf_flying_states),
				_u(18, buf_silence_remaining),
		], combat_shader, 0))

func _build_multimesh_uniform_sets() -> void:
	build_mm_uniform_sets.clear()
	if not build_mm_pipeline.is_valid():
		return
	for b in range(2):
		build_mm_uniform_sets.append(rd.uniform_set_create([
			_u(0, buf_pos_x[b]),
			_u(1, buf_pos_y[b]),
			_u(2, buf_type),
			_u(3, buf_type_params),
			_u(4, buf_type_colors),
			_u(5, buf_multimesh_out),
		], build_mm_shader, 0))

func _build_grid_uniform_sets() -> void:
	build_grid_uniform_sets.clear()
	if not build_grid_pipeline.is_valid() or not clear_grid_pipeline.is_valid():
		return
	clear_grid_uniform_set = rd.uniform_set_create([
		_u(0, buf_cell_counts),
	], clear_grid_shader, 0)
	for b in range(2):
		build_grid_uniform_sets.append(rd.uniform_set_create([
			_u(0, buf_pos_x[b]),
			_u(1, buf_pos_y[b]),
			_u(2, buf_cell_counts),
			_u(3, buf_cell_agents),
		], build_grid_shader, 0))

func _u(binding: int, buffer: RID) -> RDUniform:
	var uniform := RDUniform.new()
	uniform.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	uniform.binding = binding
	uniform.add_id(buffer)
	return uniform

func _upload_static_buffers() -> void:
	_upload_blocked_buffer()
	_upload_type_params()
	_upload_terrain_buffers()
	_upload_field_buffers()

func _upload_agent_buffers() -> void:
	var px := PackedFloat32Array()
	var py := PackedFloat32Array()
	var vx := PackedFloat32Array()
	var vy := PackedFloat32Array()
	px.resize(unit_count)
	py.resize(unit_count)
	vx.resize(unit_count)
	vy.resize(unit_count)
	for i in range(unit_count):
		px[i] = positions[i].x
		py[i] = positions[i].y
		vx[i] = velocities[i].x
		vy[i] = velocities[i].y
	rd.buffer_update(buf_pos_x[cur], 0, unit_count * 4, px.to_byte_array())
	rd.buffer_update(buf_pos_y[cur], 0, unit_count * 4, py.to_byte_array())
	rd.buffer_update(buf_vel_x[cur], 0, unit_count * 4, vx.to_byte_array())
	rd.buffer_update(buf_vel_y[cur], 0, unit_count * 4, vy.to_byte_array())
	rd.buffer_update(buf_type, 0, unit_count * 4, type_ids.to_byte_array())
	rd.buffer_update(buf_selected_target_ids, 0, unit_count * 4, target_ids.to_byte_array())
	rd.buffer_update(buf_taunt_target_ids, 0, unit_count * 4, taunt_target_ids.to_byte_array())
	rd.buffer_update(buf_taunt_remaining, 0, unit_count * 4, taunt_remaining.to_byte_array())
	rd.buffer_update(buf_silence_remaining, 0, unit_count * 4, silence_remaining.to_byte_array())
	rd.buffer_update(buf_flying_states, 0, unit_count * 4, flying_states.to_byte_array())

func _upload_field_buffers() -> void:
	var cell_count: int = world.width * world.height
	_field_dirs.resize(target_count * type_count * cell_count * 2)
	for target_id in range(target_count):
		for layer_id in range(type_count):
			var field = flow_manager.get_field(target_id, layer_id)
			var base := (target_id * type_count + layer_id) * cell_count * 2
			if field == null:
				continue
			for i in range(cell_count):
				var dir: Vector2 = field.world_directions[i]
				_field_dirs[base + i * 2] = dir.x
				_field_dirs[base + i * 2 + 1] = dir.y
	rd.buffer_update(buf_field_dirs, 0, _field_dirs.size() * 4, _field_dirs.to_byte_array())
	_uploaded_field_revision = _get_flow_upload_revision()

func _upload_field_buffers_if_dirty() -> void:
	var revision := _get_flow_upload_revision()
	if revision == _uploaded_field_revision:
		return
	_upload_field_buffers()

func _get_flow_upload_revision() -> int:
	if flow_manager and flow_manager.has_method("get_upload_revision"):
		return int(flow_manager.get_upload_revision())
	return -2

func _upload_blocked_buffer() -> void:
	var cell_count: int = world.width * world.height
	_layer_blocked.resize(type_count * cell_count)
	for layer_id in range(type_count):
		var layer = flow_manager.get_layer(layer_id)
		var base := layer_id * cell_count
		for i in range(cell_count):
			_layer_blocked[base + i] = 1 if layer and layer.blocked[i] != 0 else 0
	rd.buffer_update(buf_layer_blocked, 0, _layer_blocked.size() * 4, _layer_blocked.to_byte_array())

func _upload_terrain_buffers() -> void:
	if not buf_terrain_flags.is_valid():
		return
	var cell_count: int = world.width * world.height
	var flags: PackedInt32Array = map_system.get_tile_flags_copy() if map_system else PackedInt32Array()
	var speeds: PackedFloat32Array = map_system.get_speed_multipliers_copy() if map_system else PackedFloat32Array()
	var damage: PackedFloat32Array = map_system.get_damage_per_second_copy() if map_system else PackedFloat32Array()
	if flags.size() != cell_count:
		flags.resize(cell_count)
		flags.fill(0)
	if speeds.size() != cell_count:
		speeds.resize(cell_count)
		speeds.fill(1.0)
	if damage.size() != cell_count:
		damage.resize(cell_count)
		damage.fill(0.0)
	rd.buffer_update(buf_terrain_flags, 0, cell_count * 4, flags.to_byte_array())
	rd.buffer_update(buf_terrain_speed, 0, cell_count * 4, speeds.to_byte_array())
	rd.buffer_update(buf_terrain_damage, 0, cell_count * 4, damage.to_byte_array())
	_uploaded_terrain_revision = map_system.get_terrain_revision() if map_system else 0

func _upload_terrain_buffers_if_dirty() -> void:
	var revision: int = map_system.get_terrain_revision() if map_system else 0
	if revision != _uploaded_terrain_revision:
		_upload_terrain_buffers()

func _readback_destructible_damage(delta: float) -> void:
	if map_system == null or not buf_destructible_damage_accum.is_valid():
		return
	_destructible_readback_timer -= delta
	if _destructible_readback_timer > 0.0:
		return
	_destructible_readback_timer = _destructible_readback_interval
	var cell_count: int = world.width * world.height
	var accumulated := rd.buffer_get_data(buf_destructible_damage_accum, 0, cell_count * 4).to_int32_array()
	rd.buffer_update(buf_destructible_damage_accum, 0, cell_count * 4, _zero_int_bytes(cell_count))
	map_system.apply_destructible_damage_accum(accumulated, DAMAGE_SCALE)

func _dispatch_step(delta: float) -> void:
	_upload_target_positions()
	frame_seed += 7919
	var pc := _make_step_push_constant(delta)
	var cl := rd.compute_list_begin()
	_dispatch_clear_agent_grid(cl)
	rd.compute_list_add_barrier(cl)
	_dispatch_build_agent_grid(cl, cur)
	rd.compute_list_add_barrier(cl)
	rd.compute_list_bind_compute_pipeline(cl, pipeline)
	rd.compute_list_bind_uniform_set(cl, uniform_sets[cur], 0)
	rd.compute_list_set_push_constant(cl, pc, 80)
	rd.compute_list_dispatch(cl, ceili(float(active_count) / 64.0), 1, 1)
	rd.compute_list_add_barrier(cl)
	_dispatch_build_multimesh(cl, 1 - cur)
	rd.compute_list_end()
	rd.submit()
	rd.sync()
	cur = 1 - cur
	_sync_multimesh_from_gpu()
	_readback_destructible_damage(delta)

func _dispatch_step_and_combat(delta: float, capture_damage_numbers: bool = false) -> void:
	frame_seed += 7919
	var next := 1 - cur
	var step_pc := _make_step_push_constant(delta)
	var combat_pc := _make_combat_push_constant(delta, false, Vector2.ZERO, 0.0, 0.0, capture_damage_numbers)
	var cl := rd.compute_list_begin()
	_dispatch_clear_agent_grid(cl)
	rd.compute_list_add_barrier(cl)
	_dispatch_build_agent_grid(cl, cur)
	rd.compute_list_add_barrier(cl)
	rd.compute_list_bind_compute_pipeline(cl, pipeline)
	rd.compute_list_bind_uniform_set(cl, uniform_sets[cur], 0)
	rd.compute_list_set_push_constant(cl, step_pc, 80)
	rd.compute_list_dispatch(cl, ceili(float(active_count) / 64.0), 1, 1)
	rd.compute_list_add_barrier(cl)
	_dispatch_combat_on_list(cl, combat_pc, next)
	rd.compute_list_add_barrier(cl)
	_dispatch_build_multimesh(cl, next)
	rd.compute_list_end()
	rd.submit()
	rd.sync()
	cur = next
	_sync_multimesh_from_gpu()
	_readback_destructible_damage(delta)

func _make_step_push_constant(delta: float) -> PackedByteArray:
	var pc := PackedByteArray()
	pc.resize(80)
	pc.encode_s32(0, active_count)
	pc.encode_s32(4, world.width)
	pc.encode_s32(8, world.height)
	pc.encode_s32(12, world.width * world.height)
	pc.encode_float(16, world.tile_width)
	pc.encode_float(20, world.tile_height)
	pc.encode_float(24, world.origin.x)
	pc.encode_float(28, world.origin.y)
	pc.encode_float(32, delta)
	pc.encode_u32(36, frame_seed)
	pc.encode_s32(40, target_count)
	pc.encode_s32(44, type_count)
	pc.encode_s32(48, hero_target_count)
	pc.encode_s32(52, MAX_AGENTS_PER_CELL)
	return pc

func _dispatch_build_multimesh(cl: int, source_buffer: int) -> void:
	if not build_mm_pipeline.is_valid():
		return
	var pc := PackedByteArray()
	pc.resize(32)
	pc.encode_s32(0, active_count)
	pc.encode_s32(4, type_count)
	pc.encode_s32(8, 1 if _ultimate_preview_active else 0)
	pc.encode_float(16, _ultimate_preview_center.x)
	pc.encode_float(20, _ultimate_preview_center.y)
	pc.encode_float(24, _ultimate_preview_radius)
	rd.compute_list_bind_compute_pipeline(cl, build_mm_pipeline)
	rd.compute_list_bind_uniform_set(cl, build_mm_uniform_sets[source_buffer], 0)
	rd.compute_list_set_push_constant(cl, pc, 32)
	rd.compute_list_dispatch(cl, ceili(float(active_count) / 64.0), 1, 1)

func _dispatch_clear_agent_grid(cl: int) -> void:
	if not clear_grid_pipeline.is_valid():
		return
	var pc := PackedByteArray()
	pc.resize(16)
	pc.encode_s32(0, world.width * world.height)
	rd.compute_list_bind_compute_pipeline(cl, clear_grid_pipeline)
	rd.compute_list_bind_uniform_set(cl, clear_grid_uniform_set, 0)
	rd.compute_list_set_push_constant(cl, pc, 16)
	rd.compute_list_dispatch(cl, ceili(float(world.width * world.height) / 64.0), 1, 1)

func _dispatch_build_agent_grid(cl: int, source_buffer: int) -> void:
	if not build_grid_pipeline.is_valid():
		return
	var pc := PackedByteArray()
	pc.resize(32)
	pc.encode_s32(0, active_count)
	pc.encode_s32(4, world.width)
	pc.encode_s32(8, world.height)
	pc.encode_s32(12, MAX_AGENTS_PER_CELL)
	pc.encode_float(16, world.tile_width)
	pc.encode_float(20, world.tile_height)
	pc.encode_float(24, world.origin.x)
	pc.encode_float(28, world.origin.y)
	rd.compute_list_bind_compute_pipeline(cl, build_grid_pipeline)
	rd.compute_list_bind_uniform_set(cl, build_grid_uniform_sets[source_buffer], 0)
	rd.compute_list_set_push_constant(cl, pc, 32)
	rd.compute_list_dispatch(cl, ceili(float(active_count) / 64.0), 1, 1)

func _upload_target_positions() -> void:
	_target_positions.resize(target_count * 2)
	for target_id in range(target_count):
		var target_position: Vector2 = flow_manager.get_target_position(target_id)
		_target_positions[target_id * 2] = target_position.x
		_target_positions[target_id * 2 + 1] = target_position.y
	rd.buffer_update(buf_target_positions, 0, _target_positions.size() * 4, _target_positions.to_byte_array())
	_upload_target_states()

func _upload_target_states() -> void:
	_target_states.resize(target_count)
	_target_states.fill(1.0)
	if _target_state_provider.is_valid():
		var provided = _target_state_provider.call()
		for target_id in range(mini(target_count, provided.size())):
			_target_states[target_id] = float(provided[target_id])
	rd.buffer_update(buf_target_states, 0, target_count * 4, _target_states.to_byte_array())

func _upload_type_params() -> void:
	_type_params.resize(type_count * TYPE_PARAM_STRIDE)
	_type_colors.resize(type_count * 4)
	for type_id in range(type_count):
		var config := monster_configs[type_id]
		var base := type_id * TYPE_PARAM_STRIDE
		_type_params[base] = float(config.get("speed", 100.0))
		_type_params[base + 1] = float(config.get("radius", 8.0))
		_type_params[base + 2] = float(config.get("attack_range", 36.0))
		_type_params[base + 3] = float(config.get("attack_damage", 5.0))
		_type_params[base + 4] = float(config.get("attack_speed", 1.0))
		_type_params[base + 5] = 1.0 if bool(config.get("can_destroy_obstacles", false)) else 0.0
		_type_params[base + 6] = float(config.get("obstacle_damage", 0.0))
		_type_params[base + 7] = float(config.get("target_mask", TARGET_TYPE_HERO | TARGET_TYPE_CORE))
		_type_params[base + 8] = 1.0 if bool(config.get("can_fly", false)) else 0.0
		var color: Color = config.get("color", Color.WHITE)
		var color_base := type_id * 4
		_type_colors[color_base] = color.r
		_type_colors[color_base + 1] = color.g
		_type_colors[color_base + 2] = color.b
		_type_colors[color_base + 3] = color.a
	rd.buffer_update(buf_type_params, 0, _type_params.size() * 4, _type_params.to_byte_array())
	rd.buffer_update(buf_type_colors, 0, _type_colors.size() * 4, _type_colors.to_byte_array())

func respawn_unit(index: int) -> void:
	deactivate_unit(index, true)

func setup_gpu_combat(hero_configs: Array[Dictionary]) -> bool:
	if not _gpu_ready or not combat_pipeline.is_valid():
		return false
	_combat_hero_configs = hero_configs
	_init_monster_health()
	_upload_hero_params(PackedFloat32Array())
	rd.buffer_update(buf_monster_health, 0, _monster_health.size() * 4, _monster_health.to_byte_array())
	_clear_hero_damage_buffer()
	_clear_damage_number_event_counter()
	_clear_damage_number_accum_buffer()
	_combat_ready = true
	return true

func set_hero_combat_configs_gpu(hero_configs: Array[Dictionary]) -> void:
	_combat_hero_configs = hero_configs

func update_combat_gpu(delta: float, hero_health: PackedFloat32Array) -> PackedFloat32Array:
	var target_damage := PackedFloat32Array()
	target_damage.resize(target_count)
	if not _combat_ready or active_count <= 0:
		return target_damage
	_upload_target_positions()
	_upload_hero_params(hero_health)
	var capture_damage_numbers := _begin_damage_number_capture(delta)
	_dispatch_combat(delta, false, Vector2.ZERO, 0.0, 0.0, capture_damage_numbers)
	_readback_damage_number_events(capture_damage_numbers)

	var raw_damage := rd.buffer_get_data(buf_hero_damage_accum, 0, target_count * 4).to_int32_array()
	for i in range(target_count):
		target_damage[i] = float(raw_damage[i]) / float(DAMAGE_SCALE)
	_clear_hero_damage_buffer()

	_combat_readback_timer -= delta
	if _combat_readback_timer <= 0.0:
		_combat_readback_timer = _combat_readback_interval
		_readback_dead_monsters()
	return target_damage

func apply_ultimate_damage_gpu(center: Vector2, radius: float, damage: float) -> void:
	if not _combat_ready or active_count <= 0 or radius <= 0.0 or damage <= 0.0:
		return
	_clear_damage_number_event_counter()
	_damage_number_readback_timer = _damage_number_readback_interval
	_dispatch_combat(0.0, true, center, radius, damage, true)
	_readback_damage_number_events(true)
	_readback_dead_monsters()

func set_combat_effects_gpu(effects: Array[Dictionary]) -> void:
	if not _gpu_ready or not buf_combat_effects.is_valid():
		return
	_combat_effect_params.resize(MAX_COMBAT_EFFECTS * COMBAT_EFFECT_STRIDE)
	for i in range(_combat_effect_params.size()):
		_combat_effect_params[i] = 0.0
	_combat_effect_count = mini(effects.size(), MAX_COMBAT_EFFECTS)
	for i in range(_combat_effect_count):
		var effect := effects[i]
		var center: Vector2 = effect.get("center", Vector2.ZERO)
		var velocity: Vector2 = effect.get("velocity", Vector2.ZERO)
		var base := i * COMBAT_EFFECT_STRIDE
		_combat_effect_params[base] = center.x
		_combat_effect_params[base + 1] = center.y
		_combat_effect_params[base + 2] = float(effect.get("radius", 0.0))
		_combat_effect_params[base + 3] = float(effect.get("damage", 0.0))
		_combat_effect_params[base + 4] = float(effect.get("mode", 0))
		_combat_effect_params[base + 5] = velocity.x
		_combat_effect_params[base + 6] = velocity.y
		_combat_effect_params[base + 7] = 1.0 if str(effect.get("shape", "circle")) == "rectangle" else 0.0
		var direction: Vector2 = effect.get("direction", Vector2.RIGHT)
		_combat_effect_params[base + 8] = direction.x
		_combat_effect_params[base + 9] = direction.y
		_combat_effect_params[base + 10] = float(effect.get("length", effect.get("radius", 0.0)))
		_combat_effect_params[base + 11] = float(effect.get("width", float(effect.get("radius", 0.0)) * 2.0))
		_combat_effect_params[base + 12] = float(effect.get("effect_kind", 0))
		_combat_effect_params[base + 13] = float(effect.get("status_target_id", -1))
		_combat_effect_params[base + 14] = float(effect.get("remaining", effect.get("duration", 0.0)))
	rd.buffer_update(buf_combat_effects, 0, _combat_effect_params.size() * 4, _combat_effect_params.to_byte_array())

func _dispatch_combat(delta: float, ultimate_active: bool, center: Vector2, radius: float, damage: float, capture_damage_numbers: bool = false) -> void:
	var pc := _make_combat_push_constant(delta, ultimate_active, center, radius, damage, capture_damage_numbers)
	var cl := rd.compute_list_begin()
	_dispatch_combat_on_list(cl, pc, cur)
	rd.compute_list_end()
	rd.submit()
	rd.sync()

func _make_combat_push_constant(delta: float, ultimate_active: bool, center: Vector2, radius: float, damage: float, capture_damage_numbers: bool = false) -> PackedByteArray:
	var pc := PackedByteArray()
	pc.resize(80)
	pc.encode_s32(0, active_count)
	pc.encode_s32(4, hero_target_count)
	pc.encode_s32(8, type_count)
	pc.encode_float(12, delta)
	pc.encode_s32(16, DAMAGE_SCALE)
	pc.encode_s32(20, 1 if ultimate_active else 0)
	pc.encode_float(24, center.x)
	pc.encode_float(28, center.y)
	pc.encode_float(32, radius)
	pc.encode_float(36, damage)
	pc.encode_s32(40, _combat_effect_count)
	pc.encode_s32(44, 1 if capture_damage_numbers else 0)
	pc.encode_s32(48, MAX_DAMAGE_NUMBER_EVENTS)
	pc.encode_s32(52, world.width)
	pc.encode_s32(56, world.height)
	pc.encode_s32(60, target_count)
	pc.encode_float(64, world.tile_width)
	pc.encode_float(68, world.tile_height)
	pc.encode_float(72, world.origin.x)
	pc.encode_float(76, world.origin.y)
	return pc

func _dispatch_combat_on_list(cl: int, pc: PackedByteArray, source_buffer: int) -> void:
	rd.compute_list_bind_compute_pipeline(cl, combat_pipeline)
	rd.compute_list_bind_uniform_set(cl, combat_uniform_sets[source_buffer], 0)
	rd.compute_list_set_push_constant(cl, pc, 80)
	rd.compute_list_dispatch(cl, ceili(float(active_count) / 64.0), 1, 1)

func _init_monster_health() -> void:
	_monster_health.resize(unit_count)
	for i in range(unit_count):
		_monster_health[i] = _monster_max_health(i)

func _monster_max_health(index: int) -> float:
	var type_id := int(type_ids[index]) if index >= 0 and index < type_ids.size() else 0
	if type_id >= 0 and type_id < monster_configs.size():
		return float(monster_configs[type_id].get("health", 80.0))
	return 80.0

func _upload_hero_params(hero_health: PackedFloat32Array) -> void:
	_hero_params.resize(maxi(1, hero_target_count) * 5)
	for hero_id in range(hero_target_count):
		var config := _combat_hero_configs[hero_id] if hero_id < _combat_hero_configs.size() else {}
		var base := hero_id * 5
		var health := hero_health[hero_id] if hero_id < hero_health.size() else 1.0
		_hero_params[base] = float(config.get("gpu_auto_attack_damage", 0.0))
		_hero_params[base + 1] = float(config.get("attack_range", 120.0))
		_hero_params[base + 2] = float(config.get("attack_speed", 1.0))
		_hero_params[base + 3] = float(config.get("health", 200.0))
		_hero_params[base + 4] = 1.0 if health > 0.0 else 0.0
	rd.buffer_update(buf_hero_params, 0, _hero_params.size() * 4, _hero_params.to_byte_array())

func _clear_hero_damage_buffer() -> void:
	rd.buffer_update(buf_hero_damage_accum, 0, maxi(1, target_count) * 4, _zero_int_bytes(maxi(1, target_count)))

func _begin_damage_number_capture(delta: float) -> bool:
	_damage_number_readback_timer -= delta
	if _damage_number_readback_timer > 0.0:
		return false
	_damage_number_readback_timer = _damage_number_readback_interval
	_clear_damage_number_event_counter()
	return true

func _clear_damage_number_event_counter() -> void:
	if buf_damage_number_event_count.is_valid():
		rd.buffer_update(buf_damage_number_event_count, 0, 4, _zero_int_bytes(1))

func _clear_damage_number_accum_buffer() -> void:
	if buf_damage_number_accum.is_valid():
		rd.buffer_update(buf_damage_number_accum, 0, unit_count * 4, _zero_float_bytes(unit_count))

func _readback_damage_number_events(captured: bool) -> void:
	if not captured or not buf_damage_number_event_count.is_valid() or not buf_damage_number_events.is_valid():
		return
	var raw_count := rd.buffer_get_data(buf_damage_number_event_count, 0, 4).to_int32_array()
	if raw_count.is_empty():
		return
	var count := mini(maxi(0, raw_count[0]), MAX_DAMAGE_NUMBER_EVENTS)
	if count <= 0:
		return
	var raw_events := rd.buffer_get_data(buf_damage_number_events, 0, count * DAMAGE_NUMBER_EVENT_STRIDE * 4).to_float32_array()
	var events: Array[Dictionary] = []
	for i in range(count):
		var base := i * DAMAGE_NUMBER_EVENT_STRIDE
		var damage := float(raw_events[base + 2])
		if damage <= 0.0:
			continue
		events.append({
			"position": Vector2(raw_events[base], raw_events[base + 1]),
			"damage": damage
		})
	if not events.is_empty():
		damage_number_events.emit(events)

func _readback_dead_monsters() -> void:
	if active_count <= 0:
		return
	_monster_health = rd.buffer_get_data(buf_monster_health, 0, unit_count * 4).to_float32_array()
	var health_changed := false
	for i in range(active_count):
		if _monster_health[i] <= 0.0:
			health_changed = true
			break
	if health_changed:
		_readback_agent_state()
	else:
		_readback_positions()
		return
	var i := 0
	while i < active_count:
		if _monster_health[i] > 0.0:
			i += 1
			continue
		_deactivate_unit_local(i, true)
	_upload_agent_buffers()
	rd.buffer_update(buf_monster_health, 0, _monster_health.size() * 4, _monster_health.to_byte_array())
	_clear_damage_number_accum_buffer()
	_update_multimesh_cpu_full()

func _readback_positions() -> void:
	if active_count <= 0:
		return
	var px := rd.buffer_get_data(buf_pos_x[cur], 0, active_count * 4).to_float32_array()
	var py := rd.buffer_get_data(buf_pos_y[cur], 0, active_count * 4).to_float32_array()
	for i in range(active_count):
		positions[i] = Vector2(px[i], py[i])

func _readback_agent_state() -> void:
	if active_count <= 0:
		return
	var px := rd.buffer_get_data(buf_pos_x[cur], 0, active_count * 4).to_float32_array()
	var py := rd.buffer_get_data(buf_pos_y[cur], 0, active_count * 4).to_float32_array()
	var vx := rd.buffer_get_data(buf_vel_x[cur], 0, active_count * 4).to_float32_array()
	var vy := rd.buffer_get_data(buf_vel_y[cur], 0, active_count * 4).to_float32_array()
	var selected := rd.buffer_get_data(buf_selected_target_ids, 0, active_count * 4).to_int32_array()
	var taunt_targets := rd.buffer_get_data(buf_taunt_target_ids, 0, active_count * 4).to_int32_array()
	var taunt_times := rd.buffer_get_data(buf_taunt_remaining, 0, active_count * 4).to_float32_array()
	var silence_times := rd.buffer_get_data(buf_silence_remaining, 0, active_count * 4).to_float32_array()
	var flight := rd.buffer_get_data(buf_flying_states, 0, active_count * 4).to_int32_array()
	for i in range(active_count):
		positions[i] = Vector2(px[i], py[i])
		velocities[i] = Vector2(vx[i], vy[i])
		target_ids[i] = selected[i]
		taunt_target_ids[i] = taunt_targets[i]
		taunt_remaining[i] = taunt_times[i]
		silence_remaining[i] = silence_times[i]
		flying_states[i] = flight[i]

func _upload_spawned_agent_buffers(start_index: int, created: int) -> void:
	if created <= 0:
		return
	var px := PackedFloat32Array()
	var py := PackedFloat32Array()
	var vx := PackedFloat32Array()
	var vy := PackedFloat32Array()
	var types := PackedInt32Array()
	var selected := PackedInt32Array()
	var taunt_targets := PackedInt32Array()
	var taunt_times := PackedFloat32Array()
	var silence_times := PackedFloat32Array()
	var flight := PackedInt32Array()
	px.resize(created)
	py.resize(created)
	vx.resize(created)
	vy.resize(created)
	types.resize(created)
	selected.resize(created)
	taunt_targets.resize(created)
	taunt_times.resize(created)
	silence_times.resize(created)
	flight.resize(created)
	for n in range(created):
		var i := start_index + n
		px[n] = positions[i].x
		py[n] = positions[i].y
		vx[n] = velocities[i].x
		vy[n] = velocities[i].y
		types[n] = type_ids[i]
		selected[n] = target_ids[i]
		taunt_targets[n] = taunt_target_ids[i]
		taunt_times[n] = taunt_remaining[i]
		silence_times[n] = silence_remaining[i]
		flight[n] = flying_states[i]
	var offset := start_index * 4
	var size := created * 4
	rd.buffer_update(buf_pos_x[cur], offset, size, px.to_byte_array())
	rd.buffer_update(buf_pos_y[cur], offset, size, py.to_byte_array())
	rd.buffer_update(buf_vel_x[cur], offset, size, vx.to_byte_array())
	rd.buffer_update(buf_vel_y[cur], offset, size, vy.to_byte_array())
	rd.buffer_update(buf_type, offset, size, types.to_byte_array())
	rd.buffer_update(buf_selected_target_ids, offset, size, selected.to_byte_array())
	rd.buffer_update(buf_taunt_target_ids, offset, size, taunt_targets.to_byte_array())
	rd.buffer_update(buf_taunt_remaining, offset, size, taunt_times.to_byte_array())
	rd.buffer_update(buf_silence_remaining, offset, size, silence_times.to_byte_array())
	rd.buffer_update(buf_flying_states, offset, size, flight.to_byte_array())

func _upload_spawned_health(start_index: int, created: int) -> void:
	if created <= 0:
		return
	var health := PackedFloat32Array()
	health.resize(created)
	for n in range(created):
		health[n] = _monster_health[start_index + n]
	rd.buffer_update(buf_monster_health, start_index * 4, created * 4, health.to_byte_array())
	rd.buffer_update(buf_damage_number_accum, start_index * 4, created * 4, _zero_float_bytes(created))

func _upload_pushed_units(moved_indices: PackedInt32Array) -> void:
	var px := PackedFloat32Array()
	var py := PackedFloat32Array()
	px.resize(unit_count)
	py.resize(unit_count)
	for i in range(unit_count):
		px[i] = positions[i].x
		py[i] = positions[i].y
	rd.buffer_update(buf_pos_x[cur], 0, unit_count * 4, px.to_byte_array())
	rd.buffer_update(buf_pos_y[cur], 0, unit_count * 4, py.to_byte_array())
	var zero := PackedFloat32Array([0.0]).to_byte_array()
	for i in moved_indices:
		rd.buffer_update(buf_vel_x[cur], i * 4, 4, zero)
		rd.buffer_update(buf_vel_y[cur], i * 4, 4, zero)

func _setup_multimesh() -> void:
	_circle_texture = _make_circle_texture()
	_multimesh = MultiMesh.new()
	_multimesh.transform_format = MultiMesh.TRANSFORM_2D
	_multimesh.use_colors = true
	var quad := QuadMesh.new()
	quad.size = Vector2(64.0, 64.0)
	_multimesh.mesh = quad
	_multimesh.instance_count = unit_count
	_multimesh.visible_instance_count = active_count
	_multimesh_instance = MultiMeshInstance2D.new()
	_multimesh_instance.texture = _circle_texture
	_multimesh_instance.multimesh = _multimesh
	add_child(_multimesh_instance)

func _sync_multimesh_from_gpu() -> void:
	_resize_multimesh_to_active()
	if active_count <= 0:
		return
	var mm_buffer := rd.buffer_get_data(buf_multimesh_out, 0, active_count * 12 * 4).to_float32_array()
	_multimesh.set_buffer(mm_buffer)

func _update_multimesh_cpu_full() -> void:
	_resize_multimesh_to_active()
	for i in range(active_count):
		_update_multimesh_instance_from_cpu(i)

func _update_spawned_multimesh(start_index: int, created: int) -> void:
	_resize_multimesh_to_active()
	for i in range(start_index, mini(start_index + created, active_count)):
		_update_multimesh_instance_from_cpu(i)

func _resize_multimesh_to_active() -> void:
	if _multimesh.instance_count != active_count:
		_multimesh.instance_count = active_count
	_multimesh.visible_instance_count = active_count

func _update_multimesh_instance_from_cpu(i: int) -> void:
	if i < 0 or i >= active_count:
		return
	var type_id := clampi(type_ids[i], 0, maxi(0, monster_configs.size() - 1))
	var radius: float = float(monster_configs[type_id].get("radius", 8.0))
	var scale: float = radius * 2.0 / 64.0
	_multimesh.set_instance_transform_2d(i, Transform2D(0.0, Vector2(scale, scale), 0.0, positions[i]))
	_multimesh.set_instance_color(i, colors[i])

func _make_circle_texture() -> Texture2D:
	var size := 64
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size * 0.5, size * 0.5)
	var radius := size * 0.46
	for y in range(size):
		for x in range(size):
			var dist := Vector2(x, y).distance_to(center)
			var alpha := 1.0 if dist < radius - 1.5 else clampf(radius - dist, 0.0, 1.0)
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	return ImageTexture.create_from_image(image)

func _get_spawn_position(type_id: int) -> Vector2:
	if bool(monster_configs[type_id].get("can_fly", false)):
		return world.cell_to_world(_random_spawn_cell())
	for attempt in range(96):
		var spawn_cell := _random_spawn_cell()
		var layer = flow_manager.get_layer(type_id)
		if layer and _is_actual_open_cell(spawn_cell, layer):
			return world.cell_to_world(spawn_cell) + Vector2(_rng.randf_range(-7.0, 7.0), _rng.randf_range(-7.0, 7.0))
	return world.cell_to_world(_find_nearest_open_cell(_random_spawn_cell(), flow_manager.get_layer(type_id)))

func _make_spawn_positions(type_id: int, amount: int, center: Vector2, spread: bool, distribution: int) -> PackedVector2Array:
	var result := PackedVector2Array()
	var radius := float(monster_configs[type_id].get("radius", 8.0))
	var spacing := maxf(radius * 2.35, 14.0)
	if not spread:
		for i in range(amount):
			result.append(_resolve_spawn_position(type_id, center))
		return result
	if distribution == 1:
		return _make_circle_spawn_positions(type_id, amount, center, spacing)
	var columns := maxi(1, ceili(sqrt(float(amount))))
	var rows := ceili(float(amount) / float(columns))
	var index := 0
	for y in range(rows):
		for x in range(columns):
			if index >= amount:
				return result
			var offset := Vector2(
				(float(x) - float(columns - 1) * 0.5) * spacing,
				(float(y) - float(rows - 1) * 0.5) * spacing
			)
			result.append(_resolve_spawn_position(type_id, center + offset))
			index += 1
	return result

func _make_circle_spawn_positions(type_id: int, amount: int, center: Vector2, spacing: float) -> PackedVector2Array:
	var result := PackedVector2Array()
	if amount <= 0:
		return result
	result.append(_resolve_spawn_position(type_id, center))
	var ring := 1
	while result.size() < amount:
		var ring_radius := spacing * float(ring)
		var slots := maxi(6, ceili(TAU * ring_radius / spacing))
		for slot in range(slots):
			if result.size() >= amount:
				break
			var angle := TAU * float(slot) / float(slots)
			var offset := Vector2(cos(angle), sin(angle)) * ring_radius
			result.append(_resolve_spawn_position(type_id, center + offset))
		ring += 1
	return result

func _resolve_spawn_position(type_id: int, position: Vector2) -> Vector2:
	var cell: Vector2i = world.world_to_cell(position)
	if bool(monster_configs[type_id].get("can_fly", false)):
		if world.is_inside(cell):
			return position
		cell.x = clampi(cell.x, 0, world.width - 1)
		cell.y = clampi(cell.y, 0, world.height - 1)
		return world.cell_to_world(cell)
	var layer = flow_manager.get_layer(type_id)
	if layer and _is_actual_open_cell(cell, layer):
		return position
	cell.x = clampi(cell.x, 0, world.width - 1)
	cell.y = clampi(cell.y, 0, world.height - 1)
	var open_cell := _find_nearest_open_cell(cell, layer)
	return world.cell_to_world(open_cell) + Vector2(_rng.randf_range(-4.0, 4.0), _rng.randf_range(-4.0, 4.0))

func _random_spawn_cell() -> Vector2i:
	var min_x := clampi(4, 0, maxi(0, world.width - 1))
	var max_x := clampi(18, min_x, maxi(0, world.width - 1))
	var min_y := clampi(8, 0, maxi(0, world.height - 1))
	var max_y := clampi(world.height - 8, min_y, maxi(0, world.height - 1))
	return Vector2i(_rng.randi_range(min_x, max_x), _rng.randi_range(min_y, max_y))

func _swap_units(a: int, b: int) -> void:
	var tmp_pos := positions[a]
	positions[a] = positions[b]
	positions[b] = tmp_pos
	var tmp_vel := velocities[a]
	velocities[a] = velocities[b]
	velocities[b] = tmp_vel
	var tmp_type := type_ids[a]
	type_ids[a] = type_ids[b]
	type_ids[b] = tmp_type
	var tmp_instance := instance_ids[a]
	instance_ids[a] = instance_ids[b]
	instance_ids[b] = tmp_instance
	var tmp_target := target_ids[a]
	target_ids[a] = target_ids[b]
	target_ids[b] = tmp_target
	var tmp_taunt_target := taunt_target_ids[a]
	taunt_target_ids[a] = taunt_target_ids[b]
	taunt_target_ids[b] = tmp_taunt_target
	var tmp_taunt_remaining := taunt_remaining[a]
	taunt_remaining[a] = taunt_remaining[b]
	taunt_remaining[b] = tmp_taunt_remaining
	var tmp_silence_remaining := silence_remaining[a]
	silence_remaining[a] = silence_remaining[b]
	silence_remaining[b] = tmp_silence_remaining
	var tmp_flying := flying_states[a]
	flying_states[a] = flying_states[b]
	flying_states[b] = tmp_flying
	var tmp_color := colors[a]
	colors[a] = colors[b]
	colors[b] = tmp_color
	if a < _monster_health.size() and b < _monster_health.size():
		var tmp_health := _monster_health[a]
		_monster_health[a] = _monster_health[b]
		_monster_health[b] = tmp_health

func _find_nearest_open_cell(start: Vector2i, layer) -> Vector2i:
	if layer and _is_actual_open_cell(start, layer):
		return start
	var clamped := Vector2i(
		clampi(start.x, 0, world.width - 1),
		clampi(start.y, 0, world.height - 1)
	)
	if layer and _is_actual_open_cell(clamped, layer):
		return clamped
	for radius in range(1, maxi(world.width, world.height)):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if abs(dx) != radius and abs(dy) != radius:
					continue
				var cell := clamped + Vector2i(dx, dy)
				if layer and _is_actual_open_cell(cell, layer):
					return cell
	return clamped

func _is_actual_open_cell(cell: Vector2i, layer) -> bool:
	return world.is_inside(cell) and not world.is_blocked(cell) and not layer.is_blocked(world, cell)

func _zero_float_bytes(count: int) -> PackedByteArray:
	var arr := PackedFloat32Array()
	arr.resize(count)
	return arr.to_byte_array()

func _one_float_bytes(count: int) -> PackedByteArray:
	var arr := PackedFloat32Array()
	arr.resize(count)
	arr.fill(1.0)
	return arr.to_byte_array()

func _zero_int_bytes(count: int) -> PackedByteArray:
	var arr := PackedInt32Array()
	arr.resize(count)
	return arr.to_byte_array()

func _exit_tree() -> void:
	if rd == null:
		return
	for rid in uniform_sets:
		if rid.is_valid():
			rd.free_rid(rid)
	for rid in combat_uniform_sets:
		if rid.is_valid():
			rd.free_rid(rid)
	for rid in build_mm_uniform_sets:
		if rid.is_valid():
			rd.free_rid(rid)
	for rid in build_grid_uniform_sets:
		if rid.is_valid():
			rd.free_rid(rid)
	if clear_grid_uniform_set.is_valid():
		rd.free_rid(clear_grid_uniform_set)
	for arr in [buf_pos_x, buf_pos_y, buf_vel_x, buf_vel_y]:
		for rid in arr:
			if rid.is_valid():
				rd.free_rid(rid)
	for rid in [buf_type, buf_field_dirs, buf_layer_blocked, buf_target_positions, buf_target_states, buf_selected_target_ids, buf_taunt_target_ids, buf_taunt_remaining, buf_silence_remaining, buf_flying_states, buf_type_params, buf_type_colors, buf_hero_params, buf_monster_health, buf_hero_damage_accum, buf_combat_effects, buf_damage_number_event_count, buf_damage_number_events, buf_damage_number_accum, buf_multimesh_out, buf_cell_counts, buf_cell_agents, buf_terrain_flags, buf_terrain_speed, buf_terrain_damage, buf_destructible_damage_accum, build_grid_pipeline, build_grid_shader, clear_grid_pipeline, clear_grid_shader, build_mm_pipeline, build_mm_shader, combat_pipeline, combat_shader, pipeline, shader]:
		if rid.is_valid():
			rd.free_rid(rid)
	rd = null
