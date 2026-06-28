extends RefCounted
class_name HeroSkillBehaviorRunner

var _custom_handlers: Dictionary = {}

func register_node_handler(node_type: String, handler: Callable) -> void:
	if not node_type.is_empty() and handler.is_valid():
		_custom_handlers[node_type] = handler

func execute(runtime, hero_index: int, skill: Dictionary, context: Dictionary = {}) -> bool:
	var state := {
		"source": runtime.get_hero_position(hero_index),
		"source_target": runtime.get_hero_node(hero_index),
		"cast_position": context.get("cast_position", runtime.get_hero_position(hero_index)),
		"target_position": context.get("target_position", Vector2.ZERO),
		"target": context.get("target"),
		"has_target": context.has("target_position")
	}
	var nodes: Array = runtime.get_skill_behavior_nodes(skill)
	if _uses_structured_nodes(nodes):
		_run_structured_nodes.call_deferred(runtime, hero_index, skill, state, nodes)
		return not nodes.is_empty()
	var executed := false
	for node in nodes:
		if not node is Dictionary:
			continue
		if int(node.get("min_level", 1)) > int(skill.get("level", 1)):
			continue
		var node_type := str(node.get("type", ""))
		if not _execute_action_node(runtime, hero_index, skill, node, state):
			return false
		executed = _action_counts_as_execution(node_type) or executed
	return executed

func _uses_structured_nodes(nodes: Array) -> bool:
	for node in nodes:
		if node is Dictionary and (node.has("success_actions") or node.has("failure_actions") or node.has("condition")):
			return true
	return false

func _run_structured_nodes(runtime, hero_index: int, skill: Dictionary, state: Dictionary, nodes: Array) -> void:
	for node in nodes:
		if not node is Dictionary:
			continue
		if int(node.get("min_level", 1)) > int(skill.get("level", 1)):
			continue
		if node.has("type"):
			if not _execute_action_node(runtime, hero_index, skill, node, state):
				return
			continue
		var passed := _evaluate_condition(runtime, hero_index, skill, node.get("condition", {"op": "always"}), state)
		var actions: Array = node.get("success_actions" if passed else "failure_actions", [])
		for action in actions:
			if not action is Dictionary:
				continue
			if not _execute_structured_action(runtime, hero_index, skill, action, state):
				return
		var wait_seconds := maxf(0.0, _resolve_number(skill, node.get("duration", 0.0), 0.0))
		if wait_seconds > 0.0 and runtime.combat_manager and runtime.combat_manager is Node:
			await runtime.combat_manager.get_tree().create_timer(wait_seconds).timeout

func _execute_structured_action(runtime, hero_index: int, skill: Dictionary, action: Dictionary, state: Dictionary) -> bool:
	var node: Dictionary = action.get("params", {}).duplicate(true)
	node["type"] = str(action.get("name", ""))
	return _execute_action_node(runtime, hero_index, skill, node, state)

func _execute_action_node(runtime, hero_index: int, skill: Dictionary, node: Dictionary, state: Dictionary) -> bool:
	var node_type := str(node.get("type", ""))
	match node_type:
		"aim_at_cast_position":
			state["target_position"] = state["cast_position"]
			state["has_target"] = true
		"select_nearest_enemy":
			var found = runtime.find_nearest_enemy_position(state["source"], _resolve_number(skill, node.get("range", skill.get("cast_range", 120.0)), float(skill.get("cast_range", 120.0))))
			if found == null:
				return false
			state["target_position"] = found
			state["has_target"] = true
		"require_target":
			if not bool(state.get("has_target", false)):
				return false
		"damage_circle":
			runtime.queue_skill_effect(_circle_effect(runtime, hero_index, skill, node, state))
		"damage_rectangle":
			if not bool(state.get("has_target", false)):
				return false
			runtime.queue_skill_effect(_rectangle_effect(runtime, hero_index, skill, node, state))
		"projectile":
			if not bool(state.get("has_target", false)) and str(node.get("center", "target")) == "target":
				return false
			runtime.queue_skill_effect(_projectile_effect(runtime, hero_index, skill, node, state))
		"damage_zone", "ground_damage_zone":
			runtime.queue_skill_effect(_zone_effect(runtime, hero_index, skill, node, state))
		"attached_damage_zone":
			runtime.queue_skill_effect(_attached_zone_effect(runtime, hero_index, skill, node, state))
		"reduce_active_cooldowns":
			runtime.reduce_active_cooldowns(hero_index, _resolve_number(skill, node.get("seconds", 1.0), 1.0), bool(node.get("all_heroes", false)))
		"temporary_stat_modifier":
			runtime.add_temporary_modifier(hero_index, node.get("modifiers", {}), _resolve_number(skill, node.get("duration", 0.0), 0.0))
		"clear_active_cooldowns":
			runtime.clear_active_cooldowns(hero_index, bool(node.get("all_heroes", false)), str(skill.get("id", "")), bool(node.get("include_current_cast", false)))
		"taunt_self":
			runtime.queue_monster_status_effect(state["source"], _resolve_number(skill, node.get("radius", skill.get("radius", 120.0)), 120.0), _resolve_number(skill, node.get("duration", skill.get("duration", 4.0)), 4.0), runtime.EFFECT_KIND_TAUNT, hero_index)
		"taunt_selected_hero":
			var target_hero: int = runtime.find_nearest_other_hero_index(hero_index, state["cast_position"], _resolve_number(skill, node.get("hero_pick_radius", 56.0), 56.0))
			if target_hero < 0:
				return false
			runtime.queue_monster_status_effect(runtime.get_hero_position(target_hero), _resolve_number(skill, node.get("radius", skill.get("radius", 120.0)), 120.0), _resolve_number(skill, node.get("duration", skill.get("duration", 4.0)), 4.0), runtime.EFFECT_KIND_TAUNT, target_hero)
		"remove_flying":
			runtime.queue_monster_status_effect(_resolve_center(node, state), _resolve_number(skill, node.get("radius", skill.get("radius", 120.0)), 120.0), 0.0, runtime.EFFECT_KIND_REMOVE_FLIGHT)
		"add_flying":
			runtime.queue_monster_status_effect(_resolve_center(node, state), _resolve_number(skill, node.get("radius", skill.get("radius", 120.0)), 120.0), 0.0, runtime.EFFECT_KIND_ADD_FLIGHT)
		"silence_monsters":
			runtime.queue_monster_status_effect(_resolve_center(node, state), _resolve_number(skill, node.get("radius", skill.get("radius", 120.0)), 120.0), _resolve_number(skill, node.get("duration", skill.get("duration", 1.0)), 1.0), runtime.EFFECT_KIND_SILENCE)
		_:
			if _custom_handlers.has(node_type):
				return bool(_custom_handlers[node_type].call(runtime, hero_index, skill, node, state))
	return true

func _action_counts_as_execution(node_type: String) -> bool:
	return not node_type in ["aim_at_cast_position", "select_nearest_enemy", "require_target"]

func _circle_effect(runtime, hero_index: int, skill: Dictionary, node: Dictionary, state: Dictionary) -> Dictionary:
	return {
		"center": _resolve_center(node, state),
		"radius": _resolve_number(skill, node.get("radius", skill.get("radius", 80.0)), 80.0),
		"damage": runtime.resolve_skill_damage(hero_index, skill, _resolve_number(skill, node.get("damage", skill.get("damage", 0.0)), 0.0), node, _resolve_number(skill, node.get("damage_scale", 1.0), 1.0)),
		"duration": 0.0,
		"mode": runtime.EFFECT_INSTANT,
		"shape": "circle",
		"presentation": node.get("presentation", {})
	}

func _rectangle_effect(runtime, hero_index: int, skill: Dictionary, node: Dictionary, state: Dictionary) -> Dictionary:
	var source: Vector2 = state["source"]
	var direction: Vector2 = state["target_position"] - source
	if direction.length_squared() <= 0.0001:
		direction = Vector2.RIGHT
	return {
		"center": source,
		"radius": _resolve_number(skill, node.get("length", 140.0), 140.0),
		"damage": runtime.resolve_skill_damage(hero_index, skill, _resolve_number(skill, node.get("damage", skill.get("damage", 0.0)), 0.0), node, _resolve_number(skill, node.get("damage_scale", 1.0), 1.0)),
		"duration": 0.0,
		"mode": runtime.EFFECT_INSTANT,
		"shape": "rectangle",
		"direction": direction.normalized(),
		"length": _resolve_number(skill, node.get("length", 140.0), 140.0),
		"width": _resolve_number(skill, node.get("width", 64.0), 64.0),
		"presentation": node.get("presentation", {})
	}

func _projectile_effect(runtime, hero_index: int, skill: Dictionary, node: Dictionary, state: Dictionary) -> Dictionary:
	var source: Vector2 = state["source"]
	var target: Vector2 = _resolve_center(node, state)
	var direction := target - source
	var distance := maxf(direction.length(), 1.0)
	var speed := maxf(1.0, _resolve_number(skill, node.get("speed", skill.get("projectile_speed", 520.0)), 520.0))
	var travel_time := distance / speed
	return {
		"center": source,
		"radius": _resolve_number(skill, node.get("radius", skill.get("radius", 24.0)), 24.0),
		"damage": runtime.resolve_skill_damage(hero_index, skill, _resolve_number(skill, node.get("damage", skill.get("damage", 0.0)), 0.0), node, _resolve_number(skill, node.get("damage_scale", 1.0), 1.0)) / maxf(travel_time, 0.05),
		"duration": travel_time,
		"mode": runtime.EFFECT_DPS,
		"velocity": direction / distance * speed,
		"shape": "circle",
		"presentation": node.get("presentation", {})
	}

func _zone_effect(runtime, hero_index: int, skill: Dictionary, node: Dictionary, state: Dictionary) -> Dictionary:
	return {
		"center": _resolve_center(node, state),
		"radius": _resolve_number(skill, node.get("radius", skill.get("radius", 100.0)), 100.0),
		"damage": runtime.resolve_skill_damage(hero_index, skill, _resolve_number(skill, node.get("damage_per_second", skill.get("damage_per_second", 0.0)), 0.0), node, _resolve_number(skill, node.get("damage_scale", 1.0), 1.0)),
		"duration": _resolve_number(skill, node.get("duration", skill.get("duration", 1.0)), 1.0),
		"mode": runtime.EFFECT_DPS,
		"shape": "circle",
		"presentation": node.get("presentation", {})
	}

func _attached_zone_effect(runtime, hero_index: int, skill: Dictionary, node: Dictionary, state: Dictionary) -> Dictionary:
	var effect := _zone_effect(runtime, hero_index, skill, node, state)
	var follow_target = state.get("target") if str(node.get("attach_to", "source")) == "target" else state.get("source_target")
	if follow_target is Node2D and is_instance_valid(follow_target):
		effect["follow_target"] = follow_target
		effect["center"] = follow_target.global_position
	return effect

func _resolve_center(node: Dictionary, state: Dictionary) -> Vector2:
	match str(node.get("center", "cast")):
		"source":
			return state["source"]
		"target":
			return state["target_position"] if bool(state.get("has_target", false)) else state["cast_position"]
		_:
			return state["cast_position"]

func _evaluate_condition(runtime, hero_index: int, skill: Dictionary, condition, state: Dictionary) -> bool:
	if not condition is Dictionary:
		return true
	match str(condition.get("op", "always")):
		"always":
			return true
		"and":
			for child in condition.get("conditions", []):
				if not _evaluate_condition(runtime, hero_index, skill, child, state):
					return false
			return true
		"or":
			for child in condition.get("conditions", []):
				if _evaluate_condition(runtime, hero_index, skill, child, state):
					return true
			return false
		"not":
			return not _evaluate_condition(runtime, hero_index, skill, condition.get("condition", {"op": "always"}), state)
		"condition":
			return _evaluate_leaf_condition(runtime, hero_index, skill, condition, state)
		_:
			return true

func _evaluate_leaf_condition(runtime, hero_index: int, skill: Dictionary, condition: Dictionary, state: Dictionary) -> bool:
	var params: Dictionary = condition.get("params", {})
	match str(condition.get("name", "")):
		"has_target":
			return bool(state.get("has_target", false))
		"target_in_range":
			if not bool(state.get("has_target", false)):
				return false
			var range := _resolve_number(skill, params.get("range", skill.get("cast_range", 120.0)), 120.0)
			return state["source"].distance_squared_to(state["target_position"]) <= range * range
		"skill_level_at_least":
			return int(skill.get("level", 1)) >= int(_resolve_number(skill, params.get("level", 1.0), 1.0))
		"energy_at_least":
			return runtime.combat_manager and runtime.combat_manager.has_method("get_hero_energy") and runtime.combat_manager.get_hero_energy(hero_index) >= _resolve_number(skill, params.get("amount", 0.0), 0.0)
		"action_at_least":
			return runtime.combat_manager and runtime.combat_manager.has_method("get_hero_action_points") and runtime.combat_manager.get_hero_action_points(hero_index) >= _resolve_number(skill, params.get("amount", 1.0), 1.0)
		"hero_health_ratio_below":
			if not runtime.combat_manager or not runtime.combat_manager.has_method("get_hero_health") or not runtime.combat_manager.has_method("get_hero_max_health"):
				return false
			var max_health := maxf(0.01, runtime.combat_manager.get_hero_max_health(hero_index))
			return runtime.combat_manager.get_hero_health(hero_index) / max_health < _resolve_number(skill, params.get("ratio", 0.5), 0.5)
		"random_chance":
			return randf() < clampf(_resolve_number(skill, params.get("chance", 0.5), 0.5), 0.0, 1.0)
		_:
			return false

func _resolve_number(skill: Dictionary, value, fallback: float = 0.0) -> float:
	if value is Dictionary:
		match str(value.get("source", "literal")):
			"skill_param":
				return _skill_param_number(skill, str(value.get("name", "")), float(value.get("fallback", fallback)))
			"skill_level":
				return float(skill.get("level", 1))
			"expression":
				return _resolve_number_expression(skill, str(value.get("expression", "")), float(value.get("fallback", fallback)))
			_:
				return float(value.get("value", fallback))
	if value is int or value is float:
		return float(value)
	if value is String and str(value).is_valid_float():
		return float(value)
	if value is String:
		return _resolve_number_expression(skill, str(value), fallback)
	return fallback

func _skill_param_number(skill: Dictionary, param_name: String, fallback: float = 0.0) -> float:
	for item in skill.get("extra_params", []):
		if item is Dictionary and str(item.get("name", "")) == param_name:
			return _resolve_number(skill, item.get("value", fallback), fallback)
	return fallback

func _resolve_number_expression(skill: Dictionary, expression_text: String, fallback: float = 0.0) -> float:
	var expression := expression_text.strip_edges()
	if expression.is_empty():
		return fallback
	expression = _replace_skill_param_calls(skill, expression, "获取技能参数（", "）")
	expression = _replace_skill_param_calls(skill, expression, "获取技能参数(", ")")
	expression = expression.replace("获取技能等级（）", str(float(skill.get("level", 1))))
	expression = expression.replace("获取技能等级()", str(float(skill.get("level", 1))))
	var evaluator := Expression.new()
	if evaluator.parse(expression, []) != OK:
		return fallback
	var result = evaluator.execute([], null, false)
	if evaluator.has_execute_failed():
		return fallback
	if result is int or result is float:
		return float(result)
	if result is String and str(result).is_valid_float():
		return float(result)
	return fallback

func _replace_skill_param_calls(skill: Dictionary, expression: String, open_token: String, close_token: String) -> String:
	var result := expression
	var start := result.find(open_token)
	while start >= 0:
		var name_start := start + open_token.length()
		var end := result.find(close_token, name_start)
		if end < 0:
			break
		var param_name := result.substr(name_start, end - name_start)
		var value_text := str(_skill_param_number(skill, param_name, 0.0))
		result = result.substr(0, start) + value_text + result.substr(end + close_token.length())
		start = result.find(open_token, start + value_text.length())
	return result
