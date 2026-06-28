extends Node2D
class_name BatchPathAgentManager

signal monster_killed(experience: int)
signal monster_killed_at(experience: int, position: Vector2)

const TARGET_MOVING := 0
const TARGET_FIXED := 1
const TARGET_TYPE_HERO := 1
const TARGET_TYPE_CORE := 2
const EFFECT_KIND_TAUNT := 1
const EFFECT_KIND_REMOVE_FLIGHT := 2
const EFFECT_KIND_ADD_FLIGHT := 3
const EFFECT_KIND_SILENCE := 4

var world
var flow_manager
var map_system
var unit_count: int = 1200
var active_count: int = 0
var hero_target_count: int = 0
var target_reach_distance: float = 18.0

var positions := PackedVector2Array()
var velocities := PackedVector2Array()
var radii := PackedFloat32Array()
var speeds := PackedFloat32Array()
var layers := PackedInt32Array()
var type_ids := PackedInt32Array()
var instance_ids := PackedInt32Array()
var target_ids := PackedInt32Array()
var taunt_target_ids := PackedInt32Array()
var taunt_remaining := PackedFloat32Array()
var silence_remaining := PackedFloat32Array()
var flying_states := PackedByteArray()
var stalls := PackedFloat32Array()
var colors: Array[Color] = []
var monster_configs: Array[Dictionary] = []

var respawn_count: int = 0
var invalid_reset_count: int = 0
var kill_count: int = 0
var spawned_count: int = 0
var kill_counts_by_type: Dictionary = {}
var _next_instance_id: int = 1

var _rng := RandomNumberGenerator.new()
var _buckets: Dictionary = {}
var _density := PackedFloat32Array()
var _hash_cell_size: float = 52.0
var _steering_budget_per_frame: int = 1200
var _steering_cursor: int = 0
var _target_state_provider := Callable()

var _density_pressure_strength: float = 22.0
var _density_slowdown: float = 0.08
var _separation_strength: float = 95.0
var _wall_repel_strength: float = 48.0
var _stall_escape_strength: float = 34.0

var _multimesh_instance: MultiMeshInstance2D
var _multimesh: MultiMesh
var _circle_texture: Texture2D

func set_map_system(system) -> void:
	map_system = system

func set_target_state_provider(provider: Callable) -> void:
	_target_state_provider = provider

func notify_navigation_changed() -> void:
	pass

func get_terrain_damage_per_second(position: Vector2) -> float:
	return map_system.get_damage_per_second(world.world_to_cell(position)) if map_system else 0.0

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
	hero_target_count = clampi(hero_count, 0, flow_manager.get_target_count())
	_rng.seed = 19
	_density.resize(world.width * world.height)
	_resize_arrays(unit_count)
	if spawn_initial:
		active_count = unit_count
		_assign_type_ids()
		for i in range(active_count):
			_spawn_unit(i)
		spawned_count = active_count
	_setup_multimesh()

func update_units(delta: float) -> void:
	if active_count <= 0:
		return
	_rebuild_hash()
	_rebuild_density_field()
	_tick_runtime_states(delta)

	var update_count: int = mini(_steering_budget_per_frame, active_count)
	for step in range(update_count):
		var i := (_steering_cursor + step) % active_count
		_refresh_unit_velocity(i, delta)
	_steering_cursor = (_steering_cursor + update_count) % maxi(1, active_count)

	var i := 0
	while i < active_count:
		if _integrate_unit(i, delta):
			i += 1
	_update_multimesh()

func push_units_out_of_obstacle(cells: Array[Vector2i]) -> void:
	for i in range(active_count):
		if flying_states[i] != 0:
			continue
		var unit_cell: Vector2i = world.world_to_cell(positions[i])
		var layer = flow_manager.get_layer(layers[i])
		if layer == null or _is_actual_open_cell(unit_cell, layer):
			continue
		var open_cell := _find_nearest_open_cell(unit_cell, layer)
		positions[i] = world.cell_to_world(open_cell)
		velocities[i] = Vector2.ZERO
		stalls[i] = 0.0

func get_active_count() -> int:
	return active_count

func find_nearest_monster_position(center: Vector2, max_range: float):
	var best_position = null
	var best_distance := max_range * max_range
	for i in range(active_count):
		var distance := center.distance_squared_to(positions[i])
		if distance <= best_distance:
			best_distance = distance
			best_position = positions[i]
	return best_position

func get_kill_counts_by_type() -> Dictionary:
	return kill_counts_by_type.duplicate(true)

func spawn_units(type_id: int, amount: int, center: Vector2, spread: bool = true, distribution: int = 0) -> int:
	if amount <= 0 or unit_count <= 0:
		return 0
	var created := 0
	var clamped_type := clampi(type_id, 0, maxi(0, monster_configs.size() - 1))
	var positions_to_use := _make_spawn_positions(clamped_type, amount, center, spread, distribution)
	for spawn_position in positions_to_use:
		if active_count >= unit_count:
			break
		_spawn_unit_at(active_count, clamped_type, spawn_position)
		active_count += 1
		created += 1
	spawned_count += created
	_update_multimesh()
	return created

func deactivate_unit(index: int, killed: bool = false) -> void:
	if index < 0 or index >= active_count:
		return
	if killed:
		kill_count += 1
		_add_kill_count_for_type(int(type_ids[index]))
		monster_killed.emit(_monster_experience(index))
		monster_killed_at.emit(_monster_experience(index), positions[index])
	var last := active_count - 1
	if index != last:
		_swap_units(index, last)
	active_count -= 1
	if _steering_cursor >= active_count:
		_steering_cursor = 0
	_update_multimesh()

func _resize_arrays(count: int) -> void:
	positions.resize(count)
	velocities.resize(count)
	radii.resize(count)
	speeds.resize(count)
	layers.resize(count)
	type_ids.resize(count)
	instance_ids.resize(count)
	target_ids.resize(count)
	taunt_target_ids.resize(count)
	taunt_target_ids.fill(-1)
	taunt_remaining.resize(count)
	silence_remaining.resize(count)
	flying_states.resize(count)
	stalls.resize(count)
	colors.resize(count)

func _spawn_unit(i: int) -> void:
	var type_id := type_ids[i]
	var config := monster_configs[type_id]
	instance_ids[i] = _allocate_instance_id()
	radii[i] = float(config.get("radius", 8.0))
	speeds[i] = float(config.get("speed", 100.0))
	layers[i] = type_id
	colors[i] = config.get("color", Color.WHITE)
	positions[i] = _get_spawn_position(type_id)
	velocities[i] = Vector2.ZERO
	target_ids[i] = TARGET_MOVING
	taunt_target_ids[i] = -1
	taunt_remaining[i] = 0.0
	silence_remaining[i] = 0.0
	flying_states[i] = 1 if bool(config.get("can_fly", false)) else 0
	target_ids[i] = _choose_target(i, positions[i])
	stalls[i] = 0.0

func _spawn_unit_at(i: int, type_id: int, spawn_position: Vector2) -> void:
	type_ids[i] = type_id
	var config := monster_configs[type_id]
	instance_ids[i] = _allocate_instance_id()
	radii[i] = float(config.get("radius", 8.0))
	speeds[i] = float(config.get("speed", 100.0))
	layers[i] = type_id
	colors[i] = config.get("color", Color.WHITE)
	positions[i] = spawn_position
	velocities[i] = Vector2.ZERO
	target_ids[i] = TARGET_MOVING
	taunt_target_ids[i] = -1
	taunt_remaining[i] = 0.0
	silence_remaining[i] = 0.0
	flying_states[i] = 1 if bool(config.get("can_fly", false)) else 0
	target_ids[i] = _choose_target(i, positions[i])
	stalls[i] = 0.0

func _assign_type_ids() -> void:
	var index := 0
	for type_id in range(monster_configs.size()):
		var amount := int(monster_configs[type_id].get("count", 0))
		for _n in range(amount):
			if index >= unit_count:
				return
			type_ids[index] = type_id
			index += 1
	while index < unit_count:
		type_ids[index] = index % maxi(1, monster_configs.size())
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
	push_error("[BatchPathAgentManager] Monster configs must be loaded from gameplay config.")
	return []

func _monster_experience(index: int) -> int:
	if index < 0 or index >= type_ids.size():
		return 0
	var type_id := int(type_ids[index])
	return maxi(0, int(monster_configs[type_id].get("experience", 1))) if type_id >= 0 and type_id < monster_configs.size() else 0

func get_unit_instance_id(index: int) -> int:
	return int(instance_ids[index]) if index >= 0 and index < active_count and index < instance_ids.size() else 0

func is_monster_silenced(index: int) -> bool:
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

func _refresh_unit_velocity(i: int, delta: float) -> void:
	if not _is_valid_vector(positions[i]):
		_spawn_unit(i)
		invalid_reset_count += 1
		return

	var target_id := _choose_target(i, positions[i])
	if target_id < 0:
		velocities[i] = velocities[i].lerp(Vector2.ZERO, clampf(delta * 8.0, 0.0, 1.0))
		return
	target_ids[i] = target_id
	var target_pos: Vector2 = flow_manager.get_target_position(target_id)
	var effective_speed := speeds[i] if flying_states[i] != 0 else speeds[i] * _terrain_speed_multiplier(positions[i])
	if _is_selected_target_in_attack_range(i):
		velocities[i] = velocities[i].lerp(Vector2.ZERO, clampf(delta * 12.0, 0.0, 1.0))
		return
	var desired := Vector2.ZERO
	if flying_states[i] != 0:
		desired = _direct_to_target(target_pos, positions[i], effective_speed)
	else:
		var field = flow_manager.get_field(target_id, layers[i])
		if field:
			desired = field.get_direction(world, positions[i]) * effective_speed
			if not field.is_target_current:
				desired = _blend_direct_target(desired, target_pos, positions[i], effective_speed, 0.45)
	if desired == Vector2.ZERO:
		desired = _direct_to_target(target_pos, positions[i], effective_speed * 0.55)

	var local_density := _sample_density(positions[i])
	if local_density > 0.0:
		desired *= 1.0 / (1.0 + local_density * _density_slowdown)
		desired += _limit_side_pressure(_sample_density_pressure(positions[i]), desired, effective_speed)

	var neighbors := _query_neighbors(positions[i])
	desired += _compute_separation(i, neighbors)
	if flying_states[i] == 0:
		desired += _compute_wall_repel(i, positions[i])
	desired += _compute_stall_escape(i, desired, neighbors.size(), delta)

	if desired.length() > effective_speed:
		desired = desired.normalized() * effective_speed
	velocities[i] = velocities[i].lerp(desired, clampf(delta * 8.0, 0.0, 1.0))
	if velocities[i].length() > effective_speed:
		velocities[i] = velocities[i].normalized() * effective_speed
	if not _is_valid_vector(velocities[i]):
		velocities[i] = Vector2.ZERO

func _integrate_unit(i: int, delta: float) -> bool:
	var next_position := positions[i] + velocities[i] * delta
	if flying_states[i] == 0:
		next_position = _resolve_grid_collision(i, next_position, delta)
	positions[i] = _clamp_position_to_world(next_position)
	return true

func _choose_target(i: int, position: Vector2) -> int:
	if taunt_remaining[i] > 0.0 and _is_target_active(taunt_target_ids[i]):
		return taunt_target_ids[i]
	var mask := int(monster_configs[type_ids[i]].get("target_mask", TARGET_TYPE_HERO | TARGET_TYPE_CORE))
	var best_id := -1
	var best_dist := INF
	for target_id in range(flow_manager.get_target_count()):
		if not _is_target_active(target_id) or (_target_type_mask(target_id) & mask) == 0:
			continue
		var target_pos: Vector2 = flow_manager.get_target_position(target_id)
		var dist := position.distance_squared_to(target_pos)
		if dist < best_dist:
			best_dist = dist
			best_id = target_id
	return best_id

func _is_selected_target_in_attack_range(i: int) -> bool:
	var target_id := target_ids[i]
	if not _is_target_active(target_id):
		return false
	var config := monster_configs[type_ids[i]]
	var attack_range := float(config.get("attack_range", 36.0))
	return positions[i].distance_squared_to(flow_manager.get_target_position(target_id)) <= attack_range * attack_range

func _blend_direct_target(base: Vector2, target: Vector2, position: Vector2, max_speed: float, weight: float) -> Vector2:
	var direct := _direct_to_target(target, position, max_speed)
	return direct if base == Vector2.ZERO else base.lerp(direct, weight)

func _direct_to_target(target: Vector2, position: Vector2, max_speed: float) -> Vector2:
	var to_target := target - position
	if to_target.length_squared() <= 0.0001:
		return Vector2.ZERO
	return to_target.normalized() * max_speed

func _compute_separation(i: int, neighbor_indices: Array[int]) -> Vector2:
	var force := Vector2.ZERO
	var count := 0
	for j in neighbor_indices:
		if j == i:
			continue
		if flying_states[i] != flying_states[j]:
			continue
		var offset: Vector2 = positions[i] - positions[j]
		var dist_sq := offset.length_squared()
		var min_dist: float = radii[i] + radii[j]
		var max_dist := min_dist * 2.35
		if dist_sq <= 0.01 or dist_sq > max_dist * max_dist:
			continue
		var dist := sqrt(dist_sq)
		var t := 1.0 - dist / max_dist
		force += offset / dist * t * t * _separation_strength
		count += 1
		if count >= 10:
			break
	return force

func _compute_wall_repel(i: int, position: Vector2) -> Vector2:
	var cell: Vector2i = world.world_to_cell(position)
	if not world.is_inside(cell):
		return Vector2.ZERO
	var layer = flow_manager.get_layer(layers[i])
	var force := Vector2.ZERO
	var checks := [
		Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)
	]
	for dir in checks:
		if layer and layer.is_blocked(world, cell + dir):
			var from: Vector2 = world.cell_to_world(cell + dir)
			var to: Vector2 = world.cell_to_world(cell)
			var away := to - from
			if away.length_squared() > 0.0001:
				force += away.normalized() * _wall_repel_strength
	return force

func _compute_stall_escape(i: int, desired: Vector2, neighbor_count: int, delta: float) -> Vector2:
	if velocities[i].length() < speeds[i] * 0.08 and neighbor_count > 4:
		stalls[i] = minf(stalls[i] + delta, 2.5)
	else:
		stalls[i] = maxf(stalls[i] - delta * 3.0, 0.0)
	if stalls[i] <= 0.35:
		return Vector2.ZERO
	var base := desired if desired.length_squared() > 0.0001 else Vector2.RIGHT
	var sign := 1.0 if (i + int(Time.get_ticks_msec() / 250)) % 2 == 0 else -1.0
	return base.normalized().orthogonal() * sign * minf(stalls[i], 1.5) * _stall_escape_strength

func _resolve_grid_collision(i: int, next_position: Vector2, delta: float) -> Vector2:
	var layer = flow_manager.get_layer(layers[i])
	var next_cell: Vector2i = world.world_to_cell(next_position)
	if map_system and silence_remaining[i] <= 0.0 and bool(monster_configs[type_ids[i]].get("can_destroy_obstacles", false)):
		var destructible_cell := _find_destructible_hit(next_cell, positions[i], next_position - positions[i])
		if destructible_cell.x >= 0:
			map_system.damage_destructible(destructible_cell, float(monster_configs[type_ids[i]].get("obstacle_damage", 0.0)) * delta)
			velocities[i] *= 0.18
			return positions[i]
	if layer and _is_actual_open_cell(next_cell, layer):
		return next_position

	var current_cell: Vector2i = world.world_to_cell(positions[i])
	var x_cell := Vector2i(next_cell.x, current_cell.y)
	var y_cell := Vector2i(current_cell.x, next_cell.y)
	if layer and _is_actual_open_cell(x_cell, layer):
		return world.cell_to_world(x_cell)
	if layer and _is_actual_open_cell(y_cell, layer):
		return world.cell_to_world(y_cell)
	return positions[i] + velocities[i] * 0.08 * delta

func _find_destructible_hit(next_cell: Vector2i, position: Vector2, travel: Vector2) -> Vector2i:
	if map_system.is_destructible(next_cell):
		return next_cell
	if travel.length_squared() <= 0.0001:
		return Vector2i(-1, -1)
	var forward := travel.normalized()
	var best_cell := Vector2i(-1, -1)
	var best_distance := INF
	for y in range(-1, 2):
		for x in range(-1, 2):
			var candidate := next_cell + Vector2i(x, y)
			if not map_system.is_destructible(candidate):
				continue
			var offset: Vector2 = world.cell_to_world(candidate) - position
			var distance := offset.length_squared()
			if offset.dot(forward) >= 0.0 and distance < best_distance:
				best_distance = distance
				best_cell = candidate
	return best_cell

func _is_actual_open_cell(cell: Vector2i, layer) -> bool:
	return world.is_inside(cell) and not world.is_blocked(cell) and not layer.is_blocked(world, cell)

func _terrain_speed_multiplier(position: Vector2) -> float:
	return map_system.get_speed_multiplier(world.world_to_cell(position)) if map_system else 1.0

func get_selected_target_id(index: int) -> int:
	return target_ids[index] if index >= 0 and index < active_count else -1

func is_monster_flying(index: int) -> bool:
	return index >= 0 and index < active_count and flying_states[index] != 0

func apply_monster_status_effect(effect: Dictionary) -> void:
	var center: Vector2 = effect.get("center", Vector2.ZERO)
	var radius_sq := pow(float(effect.get("radius", 0.0)), 2)
	var effect_kind := int(effect.get("effect_kind", 0))
	var duration := maxf(0.0, float(effect.get("remaining", effect.get("duration", 0.0))))
	var status_target_id := int(effect.get("status_target_id", -1))
	for i in range(active_count):
		if positions[i].distance_squared_to(center) > radius_sq:
			continue
		match effect_kind:
			EFFECT_KIND_TAUNT:
				if status_target_id >= 0 and status_target_id < hero_target_count and _is_target_active(status_target_id):
					taunt_target_ids[i] = status_target_id
					taunt_remaining[i] = maxf(taunt_remaining[i], duration)
			EFFECT_KIND_REMOVE_FLIGHT:
				flying_states[i] = 0
			EFFECT_KIND_ADD_FLIGHT:
				flying_states[i] = 1
			EFFECT_KIND_SILENCE:
				silence_remaining[i] = maxf(silence_remaining[i], duration)

func _tick_runtime_states(delta: float) -> void:
	for i in range(active_count):
		if taunt_remaining[i] > 0.0:
			taunt_remaining[i] = maxf(0.0, taunt_remaining[i] - delta)
		if taunt_remaining[i] <= 0.0:
			taunt_target_ids[i] = -1
		if silence_remaining[i] > 0.0:
			silence_remaining[i] = maxf(0.0, silence_remaining[i] - delta)

func _is_target_active(target_id: int) -> bool:
	if target_id < 0 or target_id >= flow_manager.get_target_count():
		return false
	if not _target_state_provider.is_valid():
		return true
	var states: PackedFloat32Array = _target_state_provider.call()
	return target_id < states.size() and states[target_id] > 0.5

func _target_type_mask(target_id: int) -> int:
	return TARGET_TYPE_HERO if target_id < hero_target_count else TARGET_TYPE_CORE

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

func _rebuild_hash() -> void:
	_buckets.clear()
	for i in range(active_count):
		if not _is_valid_vector(positions[i]):
			continue
		var key := _hash_key(positions[i])
		if not _buckets.has(key):
			_buckets[key] = []
		_buckets[key].append(i)

func _query_neighbors(position: Vector2) -> Array[int]:
	var cell := _hash_key(position)
	var result: Array[int] = []
	for y in range(cell.y - 1, cell.y + 2):
		for x in range(cell.x - 1, cell.x + 2):
			var key := Vector2i(x, y)
			if _buckets.has(key):
				result.append_array(_buckets[key])
	return result

func _hash_key(position: Vector2) -> Vector2i:
	return Vector2i(floori(position.x / _hash_cell_size), floori(position.y / _hash_cell_size))

func _rebuild_density_field() -> void:
	if _density.size() != world.width * world.height:
		_density.resize(world.width * world.height)
	_density.fill(0.0)
	for i in range(active_count):
		var sample: Vector2 = world.world_to_cell_float(positions[i])
		var x0 := clampi(floori(sample.x), 0, world.width - 1)
		var y0 := clampi(floori(sample.y), 0, world.height - 1)
		var x1 := mini(x0 + 1, world.width - 1)
		var y1 := mini(y0 + 1, world.height - 1)
		var fx := clampf(sample.x - float(x0), 0.0, 1.0)
		var fy := clampf(sample.y - float(y0), 0.0, 1.0)
		_density[world.index(Vector2i(x0, y0))] += (1.0 - fx) * (1.0 - fy)
		_density[world.index(Vector2i(x1, y0))] += fx * (1.0 - fy)
		_density[world.index(Vector2i(x0, y1))] += (1.0 - fx) * fy
		_density[world.index(Vector2i(x1, y1))] += fx * fy

func _sample_density(position: Vector2) -> float:
	var cell: Vector2i = world.world_to_cell(position)
	return _density[world.index(cell)] if world.is_inside(cell) else 0.0

func _sample_density_pressure(position: Vector2) -> Vector2:
	var cell: Vector2i = world.world_to_cell(position)
	if not world.is_inside(cell):
		return Vector2.ZERO
	var grad := Vector2(
		_density_at(cell + Vector2i(1, 0)) - _density_at(cell + Vector2i(-1, 0)),
		_density_at(cell + Vector2i(0, 1)) - _density_at(cell + Vector2i(0, -1))
	)
	if grad.length_squared() <= 0.0001:
		return Vector2.ZERO
	var axis_x: Vector2 = world.cell_to_world(cell + Vector2i(1, 0)) - world.cell_to_world(cell)
	var axis_y: Vector2 = world.cell_to_world(cell + Vector2i(0, 1)) - world.cell_to_world(cell)
	var pressure := -(axis_x.normalized() * grad.x + axis_y.normalized() * grad.y)
	return pressure.normalized() * minf(pressure.length(), 4.0) * _density_pressure_strength

func _limit_side_pressure(pressure: Vector2, desired: Vector2, max_speed: float) -> Vector2:
	if pressure.length_squared() <= 0.0001:
		return Vector2.ZERO
	if desired.length_squared() <= 0.0001:
		return pressure.limit_length(max_speed * 0.25)
	var forward := desired.normalized()
	var reverse := pressure.dot(forward)
	if reverse < 0.0:
		pressure -= forward * reverse
	return pressure.limit_length(max_speed * 0.28)

func _density_at(cell: Vector2i) -> float:
	return _density[world.index(cell)] if world.is_inside(cell) else 0.0

func _find_nearest_open_cell(start: Vector2i, layer) -> Vector2i:
	for radius in range(1, maxi(world.width, world.height)):
		for dy in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if abs(dx) != radius and abs(dy) != radius:
					continue
				var cell := start + Vector2i(dx, dy)
				if layer and _is_actual_open_cell(cell, layer):
					return cell
	return start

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
	var tmp_radius := radii[a]
	radii[a] = radii[b]
	radii[b] = tmp_radius
	var tmp_speed := speeds[a]
	speeds[a] = speeds[b]
	speeds[b] = tmp_speed
	var tmp_layer := layers[a]
	layers[a] = layers[b]
	layers[b] = tmp_layer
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
	var tmp_stall := stalls[a]
	stalls[a] = stalls[b]
	stalls[b] = tmp_stall
	var tmp_color := colors[a]
	colors[a] = colors[b]
	colors[b] = tmp_color

func respawn_unit(index: int) -> void:
	deactivate_unit(index, true)

func _clamp_position_to_world(position: Vector2) -> Vector2:
	var cell: Vector2i = world.world_to_cell(position)
	cell.x = clampi(cell.x, 0, world.width - 1)
	cell.y = clampi(cell.y, 0, world.height - 1)
	return position if world.is_inside(world.world_to_cell(position)) else world.cell_to_world(cell)

func _is_valid_vector(value: Vector2) -> bool:
	return not is_nan(value.x) and not is_nan(value.y) and not is_inf(value.x) and not is_inf(value.y)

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
	_update_multimesh()

func _update_multimesh() -> void:
	if not _multimesh:
		return
	_multimesh.visible_instance_count = active_count
	for i in range(active_count):
		var scale := radii[i] * 2.0 / 64.0
		var transform := Transform2D(0.0, Vector2(scale, scale), 0.0, positions[i])
		_multimesh.set_instance_transform_2d(i, transform)
		_multimesh.set_instance_color(i, colors[i])

func _make_circle_texture() -> Texture2D:
	var size := 64
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := Vector2(size * 0.5, size * 0.5)
	var radius := size * 0.46
	for y in range(size):
		for x in range(size):
			var dist := Vector2(x, y).distance_to(center)
			var edge := clampf(radius - dist, 0.0, 1.0)
			var alpha := edge
			if dist < radius - 1.5:
				alpha = 1.0
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	return ImageTexture.create_from_image(image)
