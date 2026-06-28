extends Node
class_name CombatManager

signal combat_effect_spawned(effect: Dictionary)
signal active_skill_cooldowns_reduced(hero_index: int, seconds: float)
signal hero_skill_upgraded(hero_index: int, skill_id: String, level: int)
signal monster_killed(experience: int)
signal monster_killed_at(experience: int, position: Vector2)
signal damage_number_events(events: Array[Dictionary])
signal core_destroyed
signal hero_died(hero_index: int)
signal hero_respawned(hero_index: int)
signal hero_attack_started(hero_index: int, skill_id: String)

const HERO_COMBAT_RESOLVER := preload("res://scripts/CombatSystem/HeroCombatResolver.gd")
const HERO_SKILL_RUNTIME_SCRIPT := preload("res://scripts/CombatSystem/HeroSkillSystem/HeroSkillRuntime.gd")
const MONSTER_SKILL_RUNTIME_SCRIPT := preload("res://scripts/CombatSystem/MonsterSkillSystem/MonsterSkillRuntime.gd")
const EFFECT_INSTANT := 0
const EFFECT_DPS := 1
const EFFECT_KIND_DAMAGE := 0
const EFFECT_KIND_TAUNT := 1
const EFFECT_KIND_REMOVE_FLIGHT := 2
const EFFECT_KIND_ADD_FLIGHT := 3
const EFFECT_KIND_SILENCE := 4
const MAX_CPU_DAMAGE_NUMBER_EVENTS_PER_FRAME := 128
const HERO_RESPAWN_SECONDS := 10.0

var heroes: Array[Node2D] = []
var hero_configs: Array[Dictionary] = []
var monster_manager
var monster_configs: Array[Dictionary] = []
var core: Node2D
var core_config: Dictionary = {}
var core_health: float = 0.0
var core_max_health: float = 1.0
var _core_destroyed_emitted: bool = false
var _hero_respawn_position_provider := Callable()

var hero_health := PackedFloat32Array()
var hero_max_health := PackedFloat32Array()
var hero_energy := PackedFloat32Array()
var hero_max_energy := PackedFloat32Array()
var hero_action_points := PackedFloat32Array()
var hero_max_action_points := PackedFloat32Array()
var hero_respawn_remaining := PackedFloat32Array()
var hero_attack_cooldowns := PackedFloat32Array()
var monster_health := PackedFloat32Array()
var monster_max_health := PackedFloat32Array()
var monster_attack_cooldowns := PackedFloat32Array()
var _use_gpu_combat: bool = false
var _known_active_count: int = 0
var _active_effects: Array[Dictionary] = []
var _cpu_damage_number_events: Array[Dictionary] = []
var skill_runtime
var monster_skill_runtime

func setup(hero_nodes: Array[Node2D], hero_unit_configs: Array[Dictionary], agent_manager, agent_configs: Array[Dictionary], core_node: Node2D = null, level_core_config: Dictionary = {}, hero_respawn_position_provider: Callable = Callable()) -> void:
	heroes = hero_nodes
	hero_configs = HERO_COMBAT_RESOLVER.resolve_all(hero_unit_configs)
	monster_manager = agent_manager
	monster_configs = agent_configs
	core = core_node
	core_config = level_core_config.duplicate(true)
	core_max_health = maxf(1.0, float(core_config.get("health", 1200.0)))
	core_health = core_max_health
	_core_destroyed_emitted = false
	_hero_respawn_position_provider = hero_respawn_position_provider
	skill_runtime = HERO_SKILL_RUNTIME_SCRIPT.new()
	skill_runtime.active_cooldowns_reduced.connect(_on_active_cooldowns_reduced)
	skill_runtime.skill_upgraded.connect(_on_skill_upgraded)
	skill_runtime.hero_attack_started.connect(_on_hero_attack_started)
	skill_runtime.setup(heroes, hero_configs, self)
	monster_skill_runtime = MONSTER_SKILL_RUNTIME_SCRIPT.new()
	monster_skill_runtime.setup(monster_manager, monster_configs, self)
	_init_hero_state()
	_init_monster_state()
	if monster_manager and monster_manager.has_signal("damage_number_events"):
		monster_manager.connect("damage_number_events", Callable(self, "_on_monster_damage_number_events"))
	if monster_manager and monster_manager.has_signal("monster_killed"):
		monster_manager.connect("monster_killed", Callable(self, "_on_monster_killed"))
	if monster_manager and monster_manager.has_signal("monster_killed_at"):
		monster_manager.connect("monster_killed_at", Callable(self, "_on_monster_killed_at"))
	if monster_manager and monster_manager.has_method("set_target_state_provider"):
		monster_manager.set_target_state_provider(Callable(self, "get_target_active_states"))
	if monster_manager and monster_manager.has_method("setup_gpu_combat"):
		_use_gpu_combat = monster_manager.setup_gpu_combat(hero_configs)

func update(delta: float) -> void:
	if monster_manager == null:
		return
	_update_hero_respawns(delta)
	_update_hero_energy_regen(delta)
	_update_hero_action_regen(delta)
	if _use_gpu_combat:
		_update_gpu_combat(delta)
		_update_monster_skill_runtime(delta)
		return
	skill_runtime.update(delta)
	_sync_active_monster_state()
	_tick_cooldowns(delta)
	_update_combat_effects(delta)
	_apply_cpu_combat_effects(delta)
	_apply_terrain_damage_cpu(delta)
	_update_monster_attacks()
	_update_monster_skill_runtime(delta)
	_flush_cpu_damage_number_events()

func update_agents_and_combat(delta: float) -> bool:
	if monster_manager == null:
		return false
	if _use_gpu_combat and monster_manager.has_method("update_units_and_combat_gpu"):
		_update_hero_respawns(delta)
		_update_hero_energy_regen(delta)
		_update_hero_action_regen(delta)
		skill_runtime.update(delta)
		_update_combat_effects(delta)
		_upload_combat_effects()
		var target_damage: PackedFloat32Array = monster_manager.update_units_and_combat_gpu(delta, hero_health)
		_consume_one_shot_effects()
		_apply_target_damage(target_damage)
		_update_monster_skill_runtime(delta)
		return true
	return false

func update_active_skill_effects_only(delta: float) -> void:
	if monster_manager == null or delta <= 0.0:
		return
	if _use_gpu_combat:
		_update_combat_effects(delta)
		_upload_combat_effects()
		var target_damage: PackedFloat32Array = monster_manager.update_combat_gpu(delta, hero_health)
		_consume_one_shot_effects()
		_apply_target_damage(target_damage)
		return
	_sync_active_monster_state()
	_update_combat_effects(delta)
	_apply_cpu_combat_effects(delta)
	_flush_cpu_damage_number_events()

func has_active_combat_effects() -> bool:
	return not _active_effects.is_empty()

func get_hero_health(index: int) -> float:
	return hero_health[index] if index >= 0 and index < hero_health.size() else 0.0

func get_hero_max_health(index: int) -> float:
	return hero_max_health[index] if index >= 0 and index < hero_max_health.size() else 1.0

func get_hero_energy(index: int) -> float:
	return hero_energy[index] if index >= 0 and index < hero_energy.size() else 0.0

func get_hero_max_energy(index: int) -> float:
	return hero_max_energy[index] if index >= 0 and index < hero_max_energy.size() else 1.0

func can_consume_hero_energy(hero_index: int, amount: float) -> bool:
	if amount <= 0.0:
		return true
	return hero_index >= 0 and hero_index < hero_energy.size() and hero_energy[hero_index] >= amount

func consume_hero_energy(hero_index: int, amount: float) -> bool:
	if not can_consume_hero_energy(hero_index, amount):
		return false
	if amount > 0.0:
		hero_energy[hero_index] = maxf(0.0, hero_energy[hero_index] - amount)
	return true

func set_hero_energy(hero_index: int, current: float, maximum: float = -1.0) -> void:
	if hero_index < 0 or hero_index >= hero_energy.size():
		return
	if maximum > 0.0:
		hero_max_energy[hero_index] = maximum
	hero_energy[hero_index] = clampf(current, 0.0, hero_max_energy[hero_index])

func get_hero_energy_regen(index: int) -> float:
	return maxf(0.0, float(_hero_config(index).get("energy_regen", 0.0))) if index >= 0 and index < hero_configs.size() else 0.0

func get_hero_action_points(index: int) -> float:
	return hero_action_points[index] if index >= 0 and index < hero_action_points.size() else 0.0

func get_hero_max_action_points(index: int) -> float:
	return hero_max_action_points[index] if index >= 0 and index < hero_max_action_points.size() else 1.0

func can_consume_hero_action_point(hero_index: int, amount: float = 1.0) -> bool:
	if amount <= 0.0:
		return true
	return hero_index >= 0 and hero_index < hero_action_points.size() and hero_action_points[hero_index] >= amount

func consume_hero_action_point(hero_index: int, amount: float = 1.0) -> bool:
	if not can_consume_hero_action_point(hero_index, amount):
		return false
	if amount > 0.0:
		hero_action_points[hero_index] = maxf(0.0, hero_action_points[hero_index] - amount)
	return true

func set_hero_action_points(hero_index: int, current: float, maximum: float = -1.0) -> void:
	if hero_index < 0 or hero_index >= hero_action_points.size():
		return
	if maximum > 0.0:
		hero_max_action_points[hero_index] = maximum
	hero_action_points[hero_index] = clampf(current, 0.0, hero_max_action_points[hero_index])

func get_hero_action_regen(index: int) -> float:
	return maxf(0.0, float(_hero_config(index).get("action_regen", 0.2))) if index >= 0 and index < hero_configs.size() else 0.0

func get_hero_respawn_remaining(index: int) -> float:
	return hero_respawn_remaining[index] if index >= 0 and index < hero_respawn_remaining.size() else 0.0

func is_hero_alive(index: int) -> bool:
	return index >= 0 and index < hero_health.size() and hero_health[index] > 0.0

func get_core_health() -> float:
	return core_health

func get_core_max_health() -> float:
	return core_max_health

func get_target_count() -> int:
	return heroes.size() + 1

func get_target_position(target_id: int) -> Vector2:
	if target_id >= 0 and target_id < heroes.size() and is_instance_valid(heroes[target_id]):
		return heroes[target_id].global_position
	if target_id == heroes.size() and core != null and is_instance_valid(core):
		return core.global_position
	return Vector2.ZERO

func is_target_active(target_id: int) -> bool:
	if target_id >= 0 and target_id < heroes.size():
		return is_hero_alive(target_id)
	if target_id == heroes.size():
		return not is_core_destroyed()
	return false

func set_hero_health(hero_index: int, current: float, maximum: float = -1.0) -> void:
	if hero_index < 0 or hero_index >= hero_health.size():
		return
	if maximum > 0.0:
		hero_max_health[hero_index] = maximum
	hero_health[hero_index] = clampf(current, 0.0, hero_max_health[hero_index])
	if hero_index < heroes.size() and is_instance_valid(heroes[hero_index]):
		heroes[hero_index].visible = hero_health[hero_index] > 0.0

func set_hero_respawn_remaining(hero_index: int, seconds: float) -> void:
	if hero_index < 0 or hero_index >= hero_respawn_remaining.size():
		return
	hero_respawn_remaining[hero_index] = maxf(0.0, seconds)
	if hero_index < heroes.size() and is_instance_valid(heroes[hero_index]):
		heroes[hero_index].visible = hero_health[hero_index] > 0.0

func set_hero_runtime_state(hero_index: int, current: float, maximum: float = -1.0, respawn_remaining: float = 0.0) -> void:
	set_hero_health(hero_index, current, maximum)
	set_hero_respawn_remaining(hero_index, respawn_remaining)

func set_core_health(current: float, maximum: float = -1.0) -> void:
	if maximum > 0.0:
		core_max_health = maximum
	core_health = clampf(current, 0.0, core_max_health)
	_core_destroyed_emitted = core_health <= 0.0

func get_hero_node(hero_index: int) -> Node2D:
	return heroes[hero_index] if hero_index >= 0 and hero_index < heroes.size() else null

func is_core_destroyed() -> bool:
	return core_health <= 0.0

func get_target_active_states() -> PackedFloat32Array:
	var states := PackedFloat32Array()
	states.resize(heroes.size() + 1)
	for hero_id in range(heroes.size()):
		states[hero_id] = 1.0 if is_hero_alive(hero_id) else 0.0
	states[heroes.size()] = 1.0 if not is_core_destroyed() else 0.0
	return states

func apply_ultimate_damage(center: Vector2, radius: float, damage: float) -> void:
	if monster_manager == null or radius <= 0.0 or damage <= 0.0:
		return
	if not _use_gpu_combat:
		_apply_ultimate_damage_cpu(center, radius, damage)
		return
	queue_combat_effect(center, radius, damage, 0.0)

func cast_active_skill(hero_index: int, center: Vector2) -> void:
	if skill_runtime:
		cast_hero_active_skill(hero_index, 0, center)
		return
	if hero_index < 0 or hero_index >= hero_configs.size():
		return
	var config := _hero_config(hero_index)
	var skill: Dictionary = config.get("active_skill", {})
	if skill.is_empty():
		apply_ultimate_damage(center, float(config.get("ultimate_range", 180.0)), float(config.get("ultimate_damage", 120.0)))
		return
	var kind := int(skill.get("kind", HERO_COMBAT_RESOLVER.SKILL_ACTIVE_AREA))
	var radius := maxf(1.0, float(skill.get("radius", config.get("ultimate_range", 180.0))))
	var damage := float(skill.get("damage", config.get("ultimate_damage", 120.0)))
	var duration := maxf(0.0, float(skill.get("duration", 0.0)))
	if kind == HERO_COMBAT_RESOLVER.SKILL_DAMAGE_ZONE:
		var dps := float(skill.get("damage_per_second", damage))
		queue_combat_effect(center, radius, dps, maxf(0.05, duration), EFFECT_DPS)
	elif kind == HERO_COMBAT_RESOLVER.SKILL_PROJECTILE:
		var hero := heroes[hero_index]
		var direction := center - hero.global_position
		var distance := maxf(direction.length(), 1.0)
		var speed := maxf(1.0, float(skill.get("projectile_speed", 520.0)))
		var travel_time := distance / speed
		queue_combat_effect(hero.global_position, radius, damage / maxf(travel_time, 0.05), travel_time, EFFECT_DPS, direction / distance * speed)
	else:
		queue_combat_effect(center, radius, damage, duration, EFFECT_INSTANT)

func cast_hero_active_skill(hero_index: int, active_slot: int, center: Vector2) -> bool:
	return skill_runtime.cast_active_skill(hero_index, active_slot, center) if skill_runtime else false

func equip_hero_skill(hero_index: int, skill_definition: Dictionary) -> bool:
	return skill_runtime.equip_skill(hero_index, skill_definition) if skill_runtime else false

func unequip_hero_skill(hero_index: int, skill_id: String) -> bool:
	return skill_runtime.unequip_skill(hero_index, skill_id) if skill_runtime else false

func get_equipped_hero_skills(hero_index: int) -> Array:
	return skill_runtime.get_equipped_skills(hero_index) if skill_runtime else []

func get_active_hero_skills(hero_index: int) -> Array:
	return skill_runtime.get_active_skills(hero_index) if skill_runtime else []

func get_active_skill_cooldown(hero_index: int, active_slot: int = 0) -> float:
	return skill_runtime.get_active_skill_cooldown(hero_index, active_slot) if skill_runtime else 0.0

func get_active_skill_energy_cost(hero_index: int, active_slot: int = 0) -> float:
	return skill_runtime.get_active_skill_energy_cost(hero_index, active_slot) if skill_runtime else 0.0

func get_active_skill_time_stop_duration(hero_index: int, active_slot: int = 0) -> float:
	return skill_runtime.get_active_skill_time_stop_duration(hero_index, active_slot) if skill_runtime else 0.0

func get_skill_upgrade_candidates() -> Array[Dictionary]:
	return skill_runtime.get_skill_upgrade_candidates() if skill_runtime else []

func upgrade_hero_skill(hero_index: int, skill_id: String) -> bool:
	return skill_runtime.upgrade_skill(hero_index, skill_id) if skill_runtime else false

func register_skill_behavior_node(node_type: String, handler: Callable) -> void:
	if skill_runtime:
		skill_runtime.register_behavior_node_handler(node_type, handler)

func emit_hero_passive_trigger(trigger_type: String, amount: int = 1) -> void:
	if skill_runtime:
		skill_runtime.emit_passive_trigger(trigger_type, amount)

func queue_combat_effect(center: Vector2, radius: float, damage: float, duration: float = 0.0, mode: int = EFFECT_INSTANT, velocity: Vector2 = Vector2.ZERO) -> void:
	queue_combat_effect_data({
		"center": center,
		"radius": radius,
		"damage": damage,
		"duration": duration,
		"mode": mode,
		"velocity": velocity
	})

func queue_combat_effect_data(effect_data: Dictionary) -> void:
	var center: Vector2 = effect_data.get("center", Vector2.ZERO)
	var radius := float(effect_data.get("radius", 0.0))
	var damage := float(effect_data.get("damage", 0.0))
	var duration := float(effect_data.get("duration", 0.0))
	var mode := int(effect_data.get("mode", EFFECT_INSTANT))
	var effect_kind := int(effect_data.get("effect_kind", EFFECT_KIND_DAMAGE))
	if radius <= 0.0 or (effect_kind == EFFECT_KIND_DAMAGE and damage <= 0.0):
		return
	var effect := {
		"center": center,
		"radius": radius,
		"damage": damage,
		"remaining": duration,
		"duration": duration,
		"mode": mode,
		"velocity": effect_data.get("velocity", Vector2.ZERO),
		"shape": str(effect_data.get("shape", "circle")),
		"direction": effect_data.get("direction", Vector2.RIGHT),
		"length": float(effect_data.get("length", radius)),
		"width": float(effect_data.get("width", radius * 2.0)),
		"presentation": effect_data.get("presentation", {}),
		"follow_target": effect_data.get("follow_target"),
		"effect_kind": effect_kind,
		"status_target_id": int(effect_data.get("status_target_id", -1)),
		"one_shot": duration <= 0.0
	}
	combat_effect_spawned.emit(effect.duplicate(true))
	if not _use_gpu_combat:
		if effect_kind != EFFECT_KIND_DAMAGE:
			_apply_monster_status_effect_cpu(effect)
			if not bool(effect["one_shot"]):
				_active_effects.append(effect)
		elif mode == EFFECT_INSTANT:
			_apply_combat_effect_damage_cpu(effect, damage)
		else:
			_active_effects.append(effect)
		return
	_active_effects.append(effect)

func queue_monster_status_effect(center: Vector2, radius: float, duration: float, effect_kind: int, target_hero_id: int = -1) -> void:
	queue_combat_effect_data({
		"center": center,
		"radius": radius,
		"damage": 0.0,
		"duration": duration,
		"mode": EFFECT_INSTANT,
		"effect_kind": effect_kind,
		"status_target_id": target_hero_id
	})

func apply_monster_skill_effect(effect: Dictionary) -> bool:
	var damage := float(effect.get("damage", 0.0))
	if damage <= 0.0:
		return false
	if int(effect.get("mode", EFFECT_INSTANT)) == EFFECT_INSTANT and not bool(effect.get("suppress_presentation", false)):
		combat_effect_spawned.emit(effect.duplicate(true))
	var target_types: Array = effect.get("target_types", ["hero", "core"])
	var did_hit := false
	if target_types.has("hero"):
		for hero_index in range(heroes.size()):
			if not is_hero_alive(hero_index):
				continue
			if not _is_position_in_effect(heroes[hero_index].global_position, effect):
				continue
			_apply_target_damage_value(hero_index, damage)
			did_hit = true
	if target_types.has("core") and not is_core_destroyed() and core != null and _is_position_in_effect(core.global_position, effect):
		_apply_target_damage_value(heroes.size(), damage)
		did_hit = true
	return did_hit

func spawn_monsters_from_skill(monster_id: String, type_id: int, amount: int, center: Vector2, spread: bool = true, distribution: int = 1) -> int:
	if amount <= 0 or monster_manager == null or not monster_manager.has_method("spawn_units"):
		return 0
	var resolved_type := type_id
	if resolved_type < 0 and not monster_id.is_empty():
		for index in range(monster_configs.size()):
			if str(monster_configs[index].get("id", "")) == monster_id:
				resolved_type = index
				break
	if resolved_type < 0 or resolved_type >= monster_configs.size():
		return 0
	return int(monster_manager.spawn_units(resolved_type, amount, center, spread, distribution))

func _upload_combat_effects() -> void:
	if _use_gpu_combat and monster_manager and monster_manager.has_method("set_combat_effects_gpu"):
		monster_manager.set_combat_effects_gpu(_active_effects)

func _update_combat_effects(delta: float) -> void:
	for i in range(_active_effects.size()):
		var effect := _active_effects[i]
		var velocity: Vector2 = effect.get("velocity", Vector2.ZERO)
		var follow_target = effect.get("follow_target")
		if follow_target is Node2D and is_instance_valid(follow_target):
			effect["center"] = follow_target.global_position
		elif velocity != Vector2.ZERO:
			effect["center"] = effect.get("center", Vector2.ZERO) + velocity * delta
		if not bool(effect.get("one_shot", false)):
			effect["remaining"] = float(effect.get("remaining", 0.0)) - delta
		_active_effects[i] = effect
	for i in range(_active_effects.size() - 1, -1, -1):
		var effect := _active_effects[i]
		if not bool(effect.get("one_shot", false)) and float(effect.get("remaining", 0.0)) <= 0.0:
			_active_effects.remove_at(i)

func _consume_one_shot_effects() -> void:
	for i in range(_active_effects.size() - 1, -1, -1):
		if bool(_active_effects[i].get("one_shot", false)):
			_active_effects.remove_at(i)
	if _use_gpu_combat and monster_manager and monster_manager.has_method("set_combat_effects_gpu"):
		monster_manager.set_combat_effects_gpu(_active_effects)

func _apply_ultimate_damage_now(center: Vector2, radius: float, damage: float) -> void:
	if _use_gpu_combat and monster_manager.has_method("apply_ultimate_damage_gpu"):
		monster_manager.apply_ultimate_damage_gpu(center, radius, damage)
		return
	_apply_ultimate_damage_cpu(center, radius, damage)

func _init_hero_state() -> void:
	hero_health.resize(heroes.size())
	hero_max_health.resize(heroes.size())
	hero_energy.resize(heroes.size())
	hero_max_energy.resize(heroes.size())
	hero_action_points.resize(heroes.size())
	hero_max_action_points.resize(heroes.size())
	hero_respawn_remaining.resize(heroes.size())
	hero_attack_cooldowns.resize(heroes.size())
	for i in range(heroes.size()):
		var config := _hero_config(i)
		hero_max_health[i] = float(config.get("health", 200.0))
		hero_health[i] = hero_max_health[i]
		hero_max_energy[i] = maxf(1.0, float(config.get("energy", 100.0)))
		hero_energy[i] = hero_max_energy[i]
		hero_max_action_points[i] = maxf(1.0, float(config.get("action_points", 1.0)))
		hero_action_points[i] = hero_max_action_points[i]
		hero_respawn_remaining[i] = 0.0
		hero_attack_cooldowns[i] = 0.0

func _init_monster_state() -> void:
	var count: int = monster_manager.unit_count if monster_manager else 0
	monster_health.resize(count)
	monster_max_health.resize(count)
	monster_attack_cooldowns.resize(count)
	_known_active_count = 0

func _update_gpu_combat(delta: float) -> void:
	skill_runtime.update(delta)
	_update_combat_effects(delta)
	_upload_combat_effects()
	var target_damage: PackedFloat32Array = monster_manager.update_combat_gpu(delta, hero_health)
	_consume_one_shot_effects()
	_apply_target_damage(target_damage)

func _update_monster_skill_runtime(delta: float) -> void:
	if monster_skill_runtime:
		if monster_manager and monster_manager.has_method("sync_agent_state_for_cpu_consumers"):
			monster_manager.sync_agent_state_for_cpu_consumers()
		monster_skill_runtime.update(delta)

func _tick_cooldowns(delta: float) -> void:
	for i in range(hero_attack_cooldowns.size()):
		hero_attack_cooldowns[i] = maxf(hero_attack_cooldowns[i] - delta, 0.0)
	for i in range(monster_attack_cooldowns.size()):
		monster_attack_cooldowns[i] = maxf(monster_attack_cooldowns[i] - delta, 0.0)

func _update_hero_attacks() -> void:
	for hero_id in range(heroes.size()):
		if hero_health[hero_id] <= 0.0 or hero_attack_cooldowns[hero_id] > 0.0:
			continue
		var config := _hero_config(hero_id)
		var attack_range := float(config.get("attack_range", 120.0))
		var damage := _resolve_hero_outgoing_damage(config, float(config.get("attack_damage", 10.0)))
		var did_hit := false
		var hero_pos := heroes[hero_id].global_position
		var monster_id := 0
		while monster_id < _active_monster_count():
			if monster_health[monster_id] <= 0.0:
				monster_id += 1
				continue
			var monster_pos: Vector2 = monster_manager.positions[monster_id]
			if hero_pos.distance_squared_to(monster_pos) > attack_range * attack_range:
				monster_id += 1
				continue
			monster_health[monster_id] -= damage
			_queue_cpu_damage_number(monster_pos, damage)
			did_hit = true
			if monster_health[monster_id] <= 0.0:
				_kill_monster(monster_id)
				continue
			monster_id += 1
		if did_hit:
			hero_attack_cooldowns[hero_id] = _attack_interval(config)

func _update_monster_attacks() -> void:
	for monster_id in range(_active_monster_count()):
		if monster_attack_cooldowns[monster_id] > 0.0:
			continue
		var config := _monster_config_for_agent(monster_id)
		var attack_range := float(config.get("attack_range", 36.0))
		var damage := float(config.get("attack_damage", 5.0))
		var monster_pos: Vector2 = monster_manager.positions[monster_id]
		var target_id: int = monster_manager.get_selected_target_id(monster_id) if monster_manager.has_method("get_selected_target_id") else _find_hero_in_range(monster_pos, attack_range)
		if target_id < 0 or target_id >= heroes.size() + 1:
			continue
		var target_position := heroes[target_id].global_position if target_id < heroes.size() else core.global_position
		if monster_pos.distance_squared_to(target_position) > attack_range * attack_range:
			continue
		_apply_target_damage_value(target_id, damage)
		monster_attack_cooldowns[monster_id] = _attack_interval(config)

func _apply_ultimate_damage_cpu(center: Vector2, radius: float, damage: float) -> void:
	_apply_combat_effect_damage_cpu({
		"center": center,
		"radius": radius,
		"shape": "circle"
	}, damage)

func _apply_cpu_combat_effects(delta: float) -> void:
	for effect in _active_effects:
		if bool(effect.get("one_shot", false)):
			continue
		if int(effect.get("effect_kind", EFFECT_KIND_DAMAGE)) == EFFECT_KIND_DAMAGE:
			_apply_combat_effect_damage_cpu(effect, float(effect.get("damage", 0.0)) * delta)
		else:
			_apply_monster_status_effect_cpu(effect)

func _apply_terrain_damage_cpu(delta: float) -> void:
	if delta <= 0.0 or not monster_manager.has_method("get_terrain_damage_per_second"):
		return
	var monster_id := 0
	while monster_id < _active_monster_count():
		if monster_manager.has_method("is_monster_flying") and monster_manager.is_monster_flying(monster_id):
			monster_id += 1
			continue
		var damage := float(monster_manager.get_terrain_damage_per_second(monster_manager.positions[monster_id])) * delta
		if damage <= 0.0:
			monster_id += 1
			continue
		monster_health[monster_id] -= damage
		_queue_cpu_damage_number(monster_manager.positions[monster_id], damage)
		if monster_health[monster_id] <= 0.0:
			_kill_monster(monster_id)
			continue
		monster_id += 1

func _apply_combat_effect_damage_cpu(effect: Dictionary, damage: float) -> void:
	if damage <= 0.0:
		return
	var monster_id := 0
	while monster_id < _active_monster_count():
		if monster_health[monster_id] <= 0.0:
			monster_id += 1
			continue
		var monster_pos: Vector2 = monster_manager.positions[monster_id]
		if not _is_position_in_effect(monster_pos, effect):
			monster_id += 1
			continue
		monster_health[monster_id] -= damage
		_queue_cpu_damage_number(monster_pos, damage)
		if monster_health[monster_id] <= 0.0:
			_kill_monster(monster_id)
			continue
		monster_id += 1

func _apply_monster_status_effect_cpu(effect: Dictionary) -> void:
	if monster_manager and monster_manager.has_method("apply_monster_status_effect"):
		monster_manager.apply_monster_status_effect(effect)

func _is_position_in_effect(position: Vector2, effect: Dictionary) -> bool:
	var center: Vector2 = effect.get("center", Vector2.ZERO)
	if str(effect.get("shape", "circle")) == "rectangle":
		var direction: Vector2 = effect.get("direction", Vector2.RIGHT)
		if direction.length_squared() <= 0.0001:
			direction = Vector2.RIGHT
		direction = direction.normalized()
		var offset := position - center
		var forward := offset.dot(direction)
		var sideways := absf(offset.dot(Vector2(-direction.y, direction.x)))
		return forward >= 0.0 and forward <= float(effect.get("length", 1.0)) and sideways <= float(effect.get("width", 1.0)) * 0.5
	var radius := float(effect.get("radius", 0.0))
	return center.distance_squared_to(position) <= radius * radius

func find_nearest_monster_position(center: Vector2, max_range: float):
	if monster_manager == null:
		return null
	if monster_manager.has_method("find_nearest_monster_position"):
		return monster_manager.find_nearest_monster_position(center, max_range)
	var best_position = null
	var best_distance := max_range * max_range
	for monster_id in range(_active_monster_count()):
		var position: Vector2 = monster_manager.positions[monster_id]
		var distance := center.distance_squared_to(position)
		if distance <= best_distance:
			best_distance = distance
			best_position = position
	return best_position

func apply_skill_hero_configs(configs: Array[Dictionary]) -> void:
	hero_configs = configs
	for i in range(mini(hero_configs.size(), hero_max_health.size())):
		var previous_max := hero_max_health[i]
		var next_max := maxf(1.0, float(hero_configs[i].get("health", previous_max)))
		if not is_equal_approx(previous_max, next_max):
			hero_max_health[i] = next_max
			if hero_health[i] > 0.0:
				hero_health[i] = clampf(hero_health[i] + next_max - previous_max, 0.0, next_max)
		var previous_energy_max := hero_max_energy[i] if i < hero_max_energy.size() else 0.0
		var next_energy_max := maxf(1.0, float(hero_configs[i].get("energy", previous_energy_max)))
		if not is_equal_approx(previous_energy_max, next_energy_max):
			hero_max_energy[i] = next_energy_max
			hero_energy[i] = clampf(hero_energy[i] + next_energy_max - previous_energy_max, 0.0, next_energy_max)
		var previous_action_max := hero_max_action_points[i] if i < hero_max_action_points.size() else 0.0
		var next_action_max := maxf(1.0, float(hero_configs[i].get("action_points", previous_action_max)))
		if not is_equal_approx(previous_action_max, next_action_max):
			hero_max_action_points[i] = next_action_max
			hero_action_points[i] = clampf(hero_action_points[i] + next_action_max - previous_action_max, 0.0, next_action_max)
	if monster_manager and monster_manager.has_method("set_hero_combat_configs_gpu"):
		monster_manager.set_hero_combat_configs_gpu(hero_configs)

func heal_hero(hero_index: int, amount: float, include_dead: bool = false) -> float:
	if amount <= 0.0 or hero_index < 0 or hero_index >= hero_health.size():
		return 0.0
	if hero_health[hero_index] <= 0.0 and not include_dead:
		return 0.0
	var previous := hero_health[hero_index]
	hero_health[hero_index] = min(hero_health[hero_index] + amount, hero_max_health[hero_index])
	return hero_health[hero_index] - previous

func heal_all_heroes(amount: float, include_dead: bool = false) -> float:
	var total := 0.0
	for hero_index in range(hero_health.size()):
		total += heal_hero(hero_index, amount, include_dead)
	return total

func reduce_hero_active_cooldowns(hero_index: int, seconds: float, all_heroes: bool = false) -> void:
	if skill_runtime:
		skill_runtime.reduce_active_cooldowns(hero_index, seconds, all_heroes)

func get_total_kill_count() -> int:
	return int(monster_manager.kill_count) if monster_manager and monster_manager.get("kill_count") != null else 0

func _on_active_cooldowns_reduced(hero_index: int, seconds: float) -> void:
	active_skill_cooldowns_reduced.emit(hero_index, seconds)

func _on_skill_upgraded(hero_index: int, skill_id: String, level: int) -> void:
	hero_skill_upgraded.emit(hero_index, skill_id, level)

func _on_hero_attack_started(hero_index: int, skill_id: String) -> void:
	hero_attack_started.emit(hero_index, skill_id)

func _on_monster_killed(experience: int) -> void:
	monster_killed.emit(experience)

func _on_monster_killed_at(experience: int, position: Vector2) -> void:
	monster_killed_at.emit(experience, position)

func _on_monster_damage_number_events(events: Array[Dictionary]) -> void:
	damage_number_events.emit(events)

func _queue_cpu_damage_number(position: Vector2, damage: float) -> void:
	if damage <= 0.0 or _cpu_damage_number_events.size() >= MAX_CPU_DAMAGE_NUMBER_EVENTS_PER_FRAME:
		return
	_cpu_damage_number_events.append({"position": position, "damage": damage})

func _flush_cpu_damage_number_events() -> void:
	if _cpu_damage_number_events.is_empty():
		return
	damage_number_events.emit(_cpu_damage_number_events)
	_cpu_damage_number_events = []

func _apply_target_damage(target_damage: PackedFloat32Array) -> void:
	for target_id in range(mini(target_damage.size(), heroes.size() + 1)):
		_apply_target_damage_value(target_id, target_damage[target_id])

func _apply_target_damage_value(target_id: int, damage: float) -> void:
	if damage <= 0.0:
		return
	if target_id < heroes.size():
		if not is_hero_alive(target_id):
			return
		hero_health[target_id] = maxf(hero_health[target_id] - _resolve_hero_incoming_damage(target_id, damage), 0.0)
		if hero_health[target_id] <= 0.0:
			_kill_hero(target_id)
		return
	if target_id == heroes.size() and not is_core_destroyed():
		core_health = maxf(core_health - damage, 0.0)
		if core_health <= 0.0 and not _core_destroyed_emitted:
			_core_destroyed_emitted = true
			core_destroyed.emit()

func _kill_hero(hero_index: int) -> void:
	if hero_index < 0 or hero_index >= heroes.size():
		return
	hero_respawn_remaining[hero_index] = HERO_RESPAWN_SECONDS
	heroes[hero_index].visible = false
	hero_died.emit(hero_index)

func _update_hero_respawns(delta: float) -> void:
	for hero_index in range(heroes.size()):
		if is_hero_alive(hero_index) or hero_respawn_remaining[hero_index] <= 0.0:
			continue
		hero_respawn_remaining[hero_index] = maxf(0.0, hero_respawn_remaining[hero_index] - delta)
		if hero_respawn_remaining[hero_index] > 0.0:
			continue
		if _hero_respawn_position_provider.is_valid():
			heroes[hero_index].global_position = _hero_respawn_position_provider.call(hero_index)
		hero_health[hero_index] = hero_max_health[hero_index]
		hero_energy[hero_index] = hero_max_energy[hero_index]
		hero_action_points[hero_index] = hero_max_action_points[hero_index]
		heroes[hero_index].visible = true
		hero_respawned.emit(hero_index)

func _update_hero_energy_regen(delta: float) -> void:
	if delta <= 0.0:
		return
	for hero_index in range(hero_energy.size()):
		if not is_hero_alive(hero_index):
			continue
		if hero_energy[hero_index] >= hero_max_energy[hero_index]:
			continue
		var regen := get_hero_energy_regen(hero_index)
		if regen <= 0.0:
			continue
		hero_energy[hero_index] = minf(hero_max_energy[hero_index], hero_energy[hero_index] + regen * delta)

func _update_hero_action_regen(delta: float) -> void:
	if delta <= 0.0:
		return
	for hero_index in range(hero_action_points.size()):
		if not is_hero_alive(hero_index):
			continue
		if hero_action_points[hero_index] >= hero_max_action_points[hero_index]:
			continue
		var regen := get_hero_action_regen(hero_index)
		if regen <= 0.0:
			continue
		hero_action_points[hero_index] = minf(hero_max_action_points[hero_index], hero_action_points[hero_index] + regen * delta)

func _find_hero_in_range(monster_pos: Vector2, attack_range: float) -> int:
	var best := -1
	var best_dist := INF
	var range_sq := attack_range * attack_range
	for hero_id in range(heroes.size()):
		if hero_health[hero_id] <= 0.0:
			continue
		var dist := monster_pos.distance_squared_to(heroes[hero_id].global_position)
		if dist <= range_sq and dist < best_dist:
			best_dist = dist
			best = hero_id
	return best

func _kill_monster(monster_id: int) -> void:
	var active_before := _active_monster_count()
	if monster_id < 0 or monster_id >= active_before:
		return
	var last := active_before - 1
	if monster_id != last:
		monster_health[monster_id] = monster_health[last]
		monster_max_health[monster_id] = monster_max_health[last]
		monster_attack_cooldowns[monster_id] = monster_attack_cooldowns[last]
	monster_health[last] = 0.0
	monster_max_health[last] = 0.0
	monster_attack_cooldowns[last] = 0.0
	_known_active_count = maxi(0, active_before - 1)
	if monster_manager and monster_manager.has_method("deactivate_unit"):
		monster_manager.deactivate_unit(monster_id, true)
	elif monster_manager and monster_manager.has_method("respawn_unit"):
		monster_manager.respawn_unit(monster_id)

func _sync_active_monster_state() -> void:
	var active := _active_monster_count()
	if active <= _known_active_count:
		_known_active_count = active
		return
	for i in range(_known_active_count, active):
		var config := _monster_config_for_agent(i)
		monster_max_health[i] = float(config.get("health", 80.0))
		monster_health[i] = monster_max_health[i]
		monster_attack_cooldowns[i] = 0.0
	_known_active_count = active

func _active_monster_count() -> int:
	if monster_manager and monster_manager.has_method("get_active_count"):
		return monster_manager.get_active_count()
	return monster_manager.unit_count if monster_manager else 0

func _hero_config(index: int) -> Dictionary:
	if index >= 0 and index < hero_configs.size():
		return hero_configs[index]
	return {}

func _monster_config_for_agent(index: int) -> Dictionary:
	var type_id := 0
	if monster_manager and index >= 0 and index < monster_manager.type_ids.size():
		type_id = int(monster_manager.type_ids[index])
	if type_id >= 0 and type_id < monster_configs.size():
		return monster_configs[type_id]
	return {}

func _attack_interval(config: Dictionary) -> float:
	var attack_speed := maxf(0.01, float(config.get("attack_speed", 1.0)))
	return 1.0 / attack_speed

func _resolve_hero_outgoing_damage(config: Dictionary, base_damage: float) -> float:
	var damage := maxf(0.0, base_damage)
	if randf() < clampf(float(config.get("critical_chance", 0.0)), 0.0, 1.0):
		damage *= maxf(1.0, float(config.get("critical_damage", 1.5)))
	return damage

func _resolve_hero_incoming_damage(hero_index: int, base_damage: float) -> float:
	var config := _hero_config(hero_index)
	var armor := maxf(0.0, float(config.get("armor", 0.0)))
	return maxf(0.0, base_damage) * 100.0 / (100.0 + armor)
