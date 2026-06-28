extends RefCounted
class_name MonsterSkillRuntime

const EFFECT_INSTANT := 0
const EFFECT_DPS := 1
const CATEGORY_ACTIVE := "active"
const CATEGORY_PASSIVE := "passive"
const CATEGORY_BASIC := "basic"
const MONSTER_TYPE_ELITE := "elite"
const MONSTER_TYPE_BOSS := "boss"

var agent_manager
var monster_configs: Array[Dictionary] = []
var combat_manager
var _states: Dictionary = {}
var _active_effects: Array[Dictionary] = []

func setup(manager, configs: Array[Dictionary], combat) -> void:
	agent_manager = manager
	monster_configs = configs
	combat_manager = combat
	_states.clear()
	_active_effects.clear()

func update(delta: float) -> void:
	if agent_manager == null or combat_manager == null or delta <= 0.0:
		return
	_update_active_effects(delta)
	var active_ids := {}
	var active_count := _active_count()
	for agent_index in range(active_count):
		var type_id := _agent_type_id(agent_index)
		if not _uses_skill_runtime(type_id):
			continue
		var instance_id := _agent_instance_id(agent_index)
		active_ids[instance_id] = true
		var state := _state_for_instance(instance_id)
		_tick_state(state, type_id, delta)
		if _is_agent_silenced(agent_index):
			_states[instance_id] = state
			continue
		_update_timer_passives(agent_index, type_id, state)
		_update_active_skills(agent_index, type_id, state)
		_states[instance_id] = state
	for instance_id in _states.keys():
		if not active_ids.has(instance_id):
			_states.erase(instance_id)

func _update_active_skills(agent_index: int, type_id: int, state: Dictionary) -> void:
	var skills := _skills_for_type(type_id, CATEGORY_ACTIVE)
	if skills.is_empty():
		return
	var selected := _selected_target(agent_index)
	for skill in skills:
		if _cooldown_remaining(state, skill) > 0.0:
			continue
		if not _can_pay_skill_cost(state, skill):
			continue
		var cast_position := _resolve_skill_cast_position(agent_index, skill, selected)
		if not _can_cast_skill(agent_index, skill, cast_position, selected):
			continue
		if _execute_skill(agent_index, type_id, state, skill, cast_position, selected):
			_pay_skill_cost(state, skill)
			_set_cooldown(state, skill, _resolved_cooldown(type_id, state, skill))
			return

func _update_timer_passives(agent_index: int, type_id: int, state: Dictionary) -> void:
	for skill in _skills_for_type(type_id, CATEGORY_PASSIVE):
		var trigger: Dictionary = skill.get("trigger", {})
		if str(trigger.get("type", "")) != "timer":
			continue
		var skill_id := _skill_id(skill)
		var timers: Dictionary = state.get("timers", {})
		if float(timers.get(skill_id, 0.0)) > 0.0:
			continue
		var selected := _selected_target(agent_index)
		var cast_position := _resolve_skill_cast_position(agent_index, skill, selected)
		_execute_skill(agent_index, type_id, state, skill, cast_position, selected)
		timers[skill_id] = maxf(0.01, float(trigger.get("value", 1.0)))
		state["timers"] = timers

func _execute_skill(agent_index: int, type_id: int, state: Dictionary, source_skill: Dictionary, cast_position: Vector2, selected_target: Dictionary) -> bool:
	var skill := _make_runtime_skill(source_skill)
	var source := _agent_position(agent_index)
	var skill_state := {
		"source": source,
		"cast_position": cast_position,
		"target_position": selected_target.get("position", cast_position),
		"has_target": bool(selected_target.get("has_target", false)),
		"selected_target": selected_target,
		"runtime_state": state
	}
	var executed := false
	for node in _skill_nodes(skill):
		if not node is Dictionary:
			continue
		if node.has("type"):
			var result := _execute_action_node(agent_index, type_id, state, skill, node, skill_state)
			if result < 0:
				return false
			executed = result > 0 or executed
			continue
		var passed := _evaluate_condition(skill, node.get("condition", {"op": "always"}), skill_state)
		var actions: Array = node.get("success_actions" if passed else "failure_actions", [])
		for action in actions:
			if not action is Dictionary:
				continue
			var action_node: Dictionary = action.get("params", {}).duplicate(true)
			action_node["type"] = str(action.get("name", ""))
			var result := _execute_action_node(agent_index, type_id, state, skill, action_node, skill_state)
			if result < 0:
				return false
			executed = result > 0 or executed
	if not executed and _skill_nodes(skill).is_empty():
		var fallback := {
			"center": skill_state["cast_position"],
			"radius": float(skill.get("radius", 80.0)),
			"damage": _resolve_skill_damage(type_id, state, skill, {}, float(skill.get("damage", 0.0))),
			"shape": "circle",
			"mode": EFFECT_INSTANT,
			"target_types": _target_types_for_agent(agent_index)
		}
		executed = combat_manager.apply_monster_skill_effect(fallback)
	return executed

func _execute_action_node(agent_index: int, type_id: int, state: Dictionary, skill: Dictionary, node: Dictionary, skill_state: Dictionary) -> int:
	var node_type := str(node.get("type", ""))
	var source: Vector2 = skill_state["source"]
	var cast_position: Vector2 = skill_state["cast_position"]
	var target_position: Vector2 = skill_state["target_position"]
	var has_target := bool(skill_state.get("has_target", false))
	var selected_target: Dictionary = skill_state.get("selected_target", {})
	match node_type:
		"select_nearest_enemy":
			var found := _find_nearest_target(source, _resolve_number(skill, node.get("range", skill.get("cast_range", 160.0)), 160.0))
			if found.is_empty():
				return -1
			skill_state["target_position"] = found.get("position", target_position)
			skill_state["selected_target"] = found
			skill_state["has_target"] = true
			return 0
		"require_target":
			return 0 if has_target else -1
		"damage_circle":
			var effect := _circle_effect(agent_index, skill, node, source, cast_position, target_position, has_target)
			return 1 if combat_manager.apply_monster_skill_effect(effect) else 0
		"damage_rectangle":
			if not has_target:
				return -1
			var effect := _rectangle_effect(agent_index, skill, node, source, target_position)
			return 1 if combat_manager.apply_monster_skill_effect(effect) else 0
		"projectile":
			if not has_target and str(node.get("center", "target")) == "target":
				return -1
			_active_effects.append(_projectile_effect(agent_index, skill, node, state, source, cast_position, target_position, has_target))
			return 1
		"damage_zone", "ground_damage_zone":
			_active_effects.append(_zone_effect(agent_index, skill, node, state, cast_position, target_position, has_target))
			return 1
		"attached_damage_zone":
			_active_effects.append(_attached_zone_effect(agent_index, skill, node, state, cast_position, target_position, selected_target, has_target))
			return 1
		"temporary_stat_modifier":
			_add_temporary_modifier(state, node.get("modifiers", {}), _resolve_number(skill, node.get("duration", skill.get("duration", 1.0)), 1.0))
			return 1
		"spawn_monsters":
			var center := _resolve_center(node, source, cast_position, target_position, has_target)
			var amount := maxi(1, int(_resolve_number(skill, node.get("amount", 1.0), 1.0)))
			return 1 if combat_manager.spawn_monsters_from_skill(str(node.get("monster_id", "")), int(node.get("type_id", -1)), amount, center, bool(node.get("spread", true)), int(node.get("distribution", 1))) > 0 else 0
		_:
			return 0

func _evaluate_condition(skill: Dictionary, condition, skill_state: Dictionary) -> bool:
	if not condition is Dictionary:
		return true
	match str(condition.get("op", "always")):
		"always":
			return true
		"and":
			for child in condition.get("conditions", []):
				if not _evaluate_condition(skill, child, skill_state):
					return false
			return true
		"or":
			for child in condition.get("conditions", []):
				if _evaluate_condition(skill, child, skill_state):
					return true
			return false
		"not":
			return not _evaluate_condition(skill, condition.get("condition", {"op": "always"}), skill_state)
		"condition":
			return _evaluate_leaf_condition(skill, condition, skill_state)
		_:
			return true

func _evaluate_leaf_condition(skill: Dictionary, condition: Dictionary, skill_state: Dictionary) -> bool:
	var params: Dictionary = condition.get("params", {})
	match str(condition.get("name", "")):
		"has_target":
			return bool(skill_state.get("has_target", false))
		"target_in_range":
			if not bool(skill_state.get("has_target", false)):
				return false
			var range := _resolve_number(skill, params.get("range", skill.get("cast_range", 120.0)), 120.0)
			var source: Vector2 = skill_state["source"]
			var target_position: Vector2 = skill_state["target_position"]
			return source.distance_squared_to(target_position) <= range * range
		"skill_level_at_least":
			return int(skill.get("level", 1)) >= int(_resolve_number(skill, params.get("level", 1.0), 1.0))
		"energy_at_least":
			var state: Dictionary = skill_state.get("runtime_state", {})
			return float(state.get("energy", 0.0)) >= _resolve_number(skill, params.get("amount", 0.0), 0.0)
		"random_chance":
			return randf() < clampf(_resolve_number(skill, params.get("chance", 0.5), 0.5), 0.0, 1.0)
		_:
			return true

func _update_active_effects(delta: float) -> void:
	for effect_index in range(_active_effects.size() - 1, -1, -1):
		var effect := _active_effects[effect_index]
		var velocity: Vector2 = effect.get("velocity", Vector2.ZERO)
		if effect.has("follow_instance_id"):
			var source_index := _find_agent_index_by_instance(int(effect.get("follow_instance_id", -1)))
			if source_index >= 0:
				effect["center"] = _agent_position(source_index)
		elif effect.has("follow_target_id"):
			var target_id := int(effect.get("follow_target_id", -1))
			if combat_manager.is_target_active(target_id):
				effect["center"] = combat_manager.get_target_position(target_id)
		elif velocity != Vector2.ZERO:
			effect["center"] = effect.get("center", Vector2.ZERO) + velocity * delta
		if int(effect.get("mode", EFFECT_INSTANT)) == EFFECT_DPS:
			var dps := float(effect.get("damage", 0.0))
			if dps > 0.0:
				var frame_effect := effect.duplicate(true)
				frame_effect["damage"] = dps * delta
				combat_manager.apply_monster_skill_effect(frame_effect)
		effect["remaining"] = float(effect.get("remaining", 0.0)) - delta
		if float(effect.get("remaining", 0.0)) <= 0.0:
			_active_effects.remove_at(effect_index)
		else:
			_active_effects[effect_index] = effect

func _circle_effect(agent_index: int, skill: Dictionary, node: Dictionary, source: Vector2, cast_position: Vector2, target_position: Vector2, has_target: bool) -> Dictionary:
	return {
		"source_agent_index": agent_index,
		"center": _resolve_center(node, source, cast_position, target_position, has_target),
		"radius": _resolve_number(skill, node.get("radius", skill.get("radius", 80.0)), 80.0),
		"damage": _resolve_skill_damage(_agent_type_id(agent_index), _state_for_instance(_agent_instance_id(agent_index)), skill, node, _resolve_number(skill, node.get("damage", skill.get("damage", 0.0)), 0.0)),
		"shape": "circle",
		"mode": EFFECT_INSTANT,
		"target_types": _target_types_for_agent(agent_index)
	}

func _rectangle_effect(agent_index: int, skill: Dictionary, node: Dictionary, source: Vector2, target_position: Vector2) -> Dictionary:
	var direction := target_position - source
	if direction.length_squared() <= 0.0001:
		direction = Vector2.RIGHT
	return {
		"source_agent_index": agent_index,
		"center": source,
		"radius": _resolve_number(skill, node.get("length", 140.0), 140.0),
		"damage": _resolve_skill_damage(_agent_type_id(agent_index), _state_for_instance(_agent_instance_id(agent_index)), skill, node, _resolve_number(skill, node.get("damage", skill.get("damage", 0.0)), 0.0)),
		"shape": "rectangle",
		"direction": direction.normalized(),
		"length": _resolve_number(skill, node.get("length", 140.0), 140.0),
		"width": _resolve_number(skill, node.get("width", 64.0), 64.0),
		"mode": EFFECT_INSTANT,
		"target_types": _target_types_for_agent(agent_index)
	}

func _projectile_effect(agent_index: int, skill: Dictionary, node: Dictionary, state: Dictionary, source: Vector2, cast_position: Vector2, target_position: Vector2, has_target: bool) -> Dictionary:
	var target := _resolve_center(node, source, cast_position, target_position, has_target)
	var direction := target - source
	var distance := maxf(direction.length(), 1.0)
	var speed := maxf(1.0, _resolve_number(skill, node.get("speed", skill.get("projectile_speed", 520.0)), 520.0))
	var travel_time := distance / speed
	return {
		"source_agent_index": agent_index,
		"center": source,
		"radius": _resolve_number(skill, node.get("radius", skill.get("radius", 24.0)), 24.0),
		"damage": _resolve_skill_damage(_agent_type_id(agent_index), state, skill, node, _resolve_number(skill, node.get("damage", skill.get("damage", 0.0)), 0.0)) / maxf(travel_time, 0.05),
		"remaining": travel_time,
		"mode": EFFECT_DPS,
		"velocity": direction / distance * speed,
		"shape": "circle",
		"target_types": _target_types_for_agent(agent_index)
	}

func _zone_effect(agent_index: int, skill: Dictionary, node: Dictionary, state: Dictionary, cast_position: Vector2, target_position: Vector2, has_target: bool) -> Dictionary:
	return {
		"source_agent_index": agent_index,
		"center": _resolve_center(node, _agent_position(agent_index), cast_position, target_position, has_target),
		"radius": _resolve_number(skill, node.get("radius", skill.get("radius", 100.0)), 100.0),
		"damage": _resolve_skill_damage(_agent_type_id(agent_index), state, skill, node, _resolve_number(skill, node.get("damage_per_second", skill.get("damage_per_second", 0.0)), 0.0)),
		"remaining": _resolve_number(skill, node.get("duration", skill.get("duration", 1.0)), 1.0),
		"mode": EFFECT_DPS,
		"shape": "circle",
		"target_types": _target_types_for_agent(agent_index)
	}

func _attached_zone_effect(agent_index: int, skill: Dictionary, node: Dictionary, state: Dictionary, cast_position: Vector2, target_position: Vector2, selected_target: Dictionary, has_target: bool) -> Dictionary:
	var effect := _zone_effect(agent_index, skill, node, state, cast_position, target_position, has_target)
	if str(node.get("attach_to", "source")) == "target" and bool(selected_target.get("has_target", false)):
		effect["follow_target_id"] = int(selected_target.get("target_id", -1))
	else:
		effect["follow_instance_id"] = _agent_instance_id(agent_index)
	return effect

func _resolve_center(node: Dictionary, source: Vector2, cast_position: Vector2, target_position: Vector2, has_target: bool) -> Vector2:
	match str(node.get("center", "cast")):
		"source":
			return source
		"target":
			return target_position if has_target else cast_position
		_:
			return cast_position

func _resolve_skill_cast_position(agent_index: int, skill: Dictionary, selected_target: Dictionary) -> Vector2:
	var source := _agent_position(agent_index)
	match str(skill.get("default_target_type", "current_enemy")):
		"self":
			return source
		_:
			return selected_target.get("position", source)

func _can_cast_skill(agent_index: int, skill: Dictionary, cast_position: Vector2, selected_target: Dictionary) -> bool:
	if str(skill.get("category", CATEGORY_ACTIVE)) == CATEGORY_PASSIVE:
		return false
	if str(skill.get("cast_mode", "targeted")) != "direct":
		if not bool(selected_target.get("has_target", false)):
			return false
		var cast_range := maxf(0.0, float(skill.get("cast_range", 0.0)))
		if cast_range > 0.0 and _agent_position(agent_index).distance_squared_to(cast_position) > cast_range * cast_range:
			return false
	return true

func _selected_target(agent_index: int) -> Dictionary:
	var target_id := -1
	if agent_manager and agent_manager.has_method("get_selected_target_id"):
		target_id = int(agent_manager.get_selected_target_id(agent_index))
	if target_id < 0 or not combat_manager.is_target_active(target_id):
		return {}
	return {
		"has_target": true,
		"target_id": target_id,
		"position": combat_manager.get_target_position(target_id)
	}

func _find_nearest_target(source: Vector2, max_range: float) -> Dictionary:
	var best := {}
	var best_distance := max_range * max_range
	for target_id in range(combat_manager.get_target_count()):
		if not combat_manager.is_target_active(target_id):
			continue
		var position: Vector2 = combat_manager.get_target_position(target_id)
		var distance: float = source.distance_squared_to(position)
		if distance <= best_distance:
			best_distance = distance
			best = {"has_target": true, "target_id": target_id, "position": position}
	return best

func _skills_for_type(type_id: int, category: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if type_id < 0 or type_id >= monster_configs.size():
		return result
	var config := monster_configs[type_id]
	var keys := ["skills"] if category != CATEGORY_PASSIVE else ["passive_skills"]
	for key in keys:
		for source in config.get(key, []):
			if source is Dictionary and str(source.get("category", CATEGORY_ACTIVE)) == category:
				result.append(source)
	return result

func _skill_nodes(skill: Dictionary) -> Array:
	return skill.get("_resolved_behavior_nodes", skill.get("behavior_nodes", []))

func _make_runtime_skill(definition: Dictionary) -> Dictionary:
	var skill := definition.duplicate(true)
	skill["id"] = _skill_id(skill)
	skill["category"] = str(skill.get("category", CATEGORY_ACTIVE))
	skill["level"] = clampi(int(skill.get("level", 1)), 1, maxi(1, int(skill.get("max_level", 1))))
	var damage_multiplier := 1.0
	var damage_flat := 0.0
	var cooldown_multiplier := 1.0
	var resolved_nodes: Array = skill.get("behavior_nodes", []).duplicate(true)
	for upgrade in skill.get("level_upgrades", []):
		if not upgrade is Dictionary or int(upgrade.get("level", 0)) > int(skill["level"]):
			continue
		damage_multiplier *= float(upgrade.get("damage_multiplier", 1.0))
		damage_flat += float(upgrade.get("damage_flat", 0.0))
		cooldown_multiplier *= float(upgrade.get("cooldown_multiplier", 1.0))
		for node in upgrade.get("additional_behavior_nodes", []):
			if node is Dictionary:
				resolved_nodes.append(node.duplicate(true))
	skill["_level_damage_multiplier"] = damage_multiplier
	skill["_level_damage_flat"] = damage_flat
	skill["resolved_cooldown"] = float(skill.get("cooldown", 0.0)) * cooldown_multiplier
	skill["_resolved_behavior_nodes"] = resolved_nodes
	return skill

func _resolve_skill_damage(type_id: int, state: Dictionary, skill: Dictionary, node: Dictionary, base_damage: float) -> float:
	var config := monster_configs[type_id] if type_id >= 0 and type_id < monster_configs.size() else {}
	var level_offset := maxi(0, int(skill.get("level", 1)) - 1)
	var damage := base_damage + float(skill.get("_level_damage_flat", 0.0)) + float(node.get("damage_per_level", 0.0)) * level_offset
	damage *= float(skill.get("_level_damage_multiplier", 1.0))
	damage *= pow(float(node.get("damage_multiplier_per_level", 1.0)), level_offset)
	damage *= float(config.get("damage_multiplier", 1.0)) * (1.0 + float(config.get("damage_bonus", 0.0)))
	damage *= _state_multiplier(state, "damage_multiplier", 1.0)
	damage *= _state_multiplier(state, "skill_damage_multiplier", 1.0)
	if randf() < clampf(float(config.get("critical_chance", 0.0)), 0.0, 1.0):
		damage *= maxf(1.0, float(config.get("critical_damage", 1.5)))
	return maxf(0.0, damage)

func _resolved_cooldown(type_id: int, state: Dictionary, skill: Dictionary) -> float:
	var config := monster_configs[type_id] if type_id >= 0 and type_id < monster_configs.size() else {}
	var reduction := clampf(float(config.get("cooldown_reduction", 0.0)) + _state_additive(state, "cooldown_reduction", 0.0), 0.0, 0.9)
	var multiplier := _state_multiplier(state, "skill_cooldown_multiplier", 1.0)
	return maxf(0.0, float(skill.get("resolved_cooldown", skill.get("cooldown", 0.0))) * multiplier * (1.0 - reduction))

func _resolve_number(skill: Dictionary, value, fallback: float = 0.0) -> float:
	if value is int or value is float:
		return float(value)
	if value is String and str(value).is_valid_float():
		return float(value)
	return fallback

func _state_for_instance(instance_id: int) -> Dictionary:
	if not _states.has(instance_id):
		_states[instance_id] = {"cooldowns": {}, "timers": {}, "temporary_modifiers": []}
	return _states[instance_id]

func _tick_state(state: Dictionary, type_id: int, delta: float) -> void:
	var config := monster_configs[type_id] if type_id >= 0 and type_id < monster_configs.size() else {}
	var max_energy := maxf(0.0, float(config.get("energy", 0.0)))
	if not state.has("energy"):
		state["energy"] = max_energy
	state["energy"] = clampf(float(state.get("energy", max_energy)) + maxf(0.0, float(config.get("energy_regen", 0.0))) * delta, 0.0, max_energy)
	var cooldowns: Dictionary = state.get("cooldowns", {})
	for key in cooldowns.keys():
		cooldowns[key] = maxf(0.0, float(cooldowns[key]) - delta)
	state["cooldowns"] = cooldowns
	var timers: Dictionary = state.get("timers", {})
	for key in timers.keys():
		timers[key] = maxf(0.0, float(timers[key]) - delta)
	state["timers"] = timers
	var modifiers: Array = state.get("temporary_modifiers", [])
	for index in range(modifiers.size() - 1, -1, -1):
		var modifier: Dictionary = modifiers[index]
		modifier["remaining"] = float(modifier.get("remaining", 0.0)) - delta
		if float(modifier["remaining"]) <= 0.0:
			modifiers.remove_at(index)
		else:
			modifiers[index] = modifier
	state["temporary_modifiers"] = modifiers

func _add_temporary_modifier(state: Dictionary, modifiers: Dictionary, duration: float) -> void:
	if modifiers.is_empty() or duration <= 0.0:
		return
	var list: Array = state.get("temporary_modifiers", [])
	list.append({"modifiers": modifiers.duplicate(true), "remaining": duration})
	state["temporary_modifiers"] = list

func _state_multiplier(state: Dictionary, key: String, fallback: float) -> float:
	var result := fallback
	for item in state.get("temporary_modifiers", []):
		if not item is Dictionary:
			continue
		var modifiers: Dictionary = item.get("modifiers", {})
		if modifiers.has(key):
			result *= float(modifiers[key])
	return result

func _state_additive(state: Dictionary, key: String, fallback: float) -> float:
	var result := fallback
	for item in state.get("temporary_modifiers", []):
		if not item is Dictionary:
			continue
		var modifiers: Dictionary = item.get("modifiers", {})
		if modifiers.has(key):
			result += float(modifiers[key])
	return result

func _cooldown_remaining(state: Dictionary, skill: Dictionary) -> float:
	return float(state.get("cooldowns", {}).get(_skill_id(skill), 0.0))

func _set_cooldown(state: Dictionary, skill: Dictionary, value: float) -> void:
	var cooldowns: Dictionary = state.get("cooldowns", {})
	cooldowns[_skill_id(skill)] = value
	state["cooldowns"] = cooldowns

func _can_pay_skill_cost(state: Dictionary, skill: Dictionary) -> bool:
	var cost := maxf(0.0, float(skill.get("energy_cost", 0.0)))
	return cost <= 0.0 or float(state.get("energy", 0.0)) >= cost

func _pay_skill_cost(state: Dictionary, skill: Dictionary) -> void:
	var cost := maxf(0.0, float(skill.get("energy_cost", 0.0)))
	if cost > 0.0:
		state["energy"] = maxf(0.0, float(state.get("energy", 0.0)) - cost)

func _skill_id(skill: Dictionary) -> String:
	return str(skill.get("id", skill.get("name", "skill"))).to_snake_case()

func _uses_skill_runtime(type_id: int) -> bool:
	if type_id < 0 or type_id >= monster_configs.size():
		return false
	var monster_type := str(monster_configs[type_id].get("monster_type", "minion"))
	return monster_type == MONSTER_TYPE_ELITE or monster_type == MONSTER_TYPE_BOSS

func _active_count() -> int:
	return agent_manager.get_active_count() if agent_manager and agent_manager.has_method("get_active_count") else 0

func _agent_position(agent_index: int) -> Vector2:
	return agent_manager.positions[agent_index] if agent_manager and agent_index >= 0 and agent_index < agent_manager.positions.size() else Vector2.ZERO

func _agent_type_id(agent_index: int) -> int:
	return int(agent_manager.type_ids[agent_index]) if agent_manager and agent_index >= 0 and agent_index < agent_manager.type_ids.size() else 0

func _target_types_for_agent(agent_index: int) -> Array:
	var type_id := _agent_type_id(agent_index)
	if type_id >= 0 and type_id < monster_configs.size():
		var target_types = monster_configs[type_id].get("target_types", ["hero", "core"])
		return target_types if target_types is Array else ["hero", "core"]
	return ["hero", "core"]

func _agent_instance_id(agent_index: int) -> int:
	if agent_manager and agent_manager.has_method("get_unit_instance_id"):
		return int(agent_manager.get_unit_instance_id(agent_index))
	return agent_index + 1

func _find_agent_index_by_instance(instance_id: int) -> int:
	for agent_index in range(_active_count()):
		if _agent_instance_id(agent_index) == instance_id:
			return agent_index
	return -1

func _is_agent_silenced(agent_index: int) -> bool:
	if agent_manager and agent_manager.has_method("is_monster_silenced"):
		return bool(agent_manager.is_monster_silenced(agent_index))
	if agent_manager and agent_index >= 0 and agent_index < agent_manager.silence_remaining.size():
		return float(agent_manager.silence_remaining[agent_index]) > 0.0
	return false
