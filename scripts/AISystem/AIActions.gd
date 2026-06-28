extends RefCounted
class_name AIActions

const TARGET_GROUP := "ai_targetable"
const DEFAULT_TARGET_CURRENT_ENEMY := "current_enemy"
const DEFAULT_TARGET_NEAREST_ENEMY := "nearest_enemy"
const DEFAULT_TARGET_SELF := "self"
const DEFAULT_TARGET_TARGET_POSITION := "target_position"
const DEFAULT_TARGET_GROUND_AT_ENEMY := "ground_at_enemy"

func update_nearest_enemy(context) -> bool:
	var target = find_nearest_enemy(context)
	if target == null:
		context.blackboard["target"] = null
		context.blackboard["target_position"] = Vector2.ZERO
		context.blackboard["has_target"] = false
		return false
	context.blackboard["target"] = target
	context.blackboard["target_position"] = get_target_position(target)
	context.blackboard["has_target"] = true
	return true

func find_nearest_enemy(context):
	var callback_result = context.call_callback("find_nearest_enemy", [context.actor, context.config, context.get_detection_range()])
	if callback_result != null:
		return callback_result
	var actor_node := context.actor as Node
	if actor_node == null or actor_node.get_tree() == null:
		return null
	var origin := get_actor_position(context)
	var best = null
	var best_distance: float = context.get_detection_range() * context.get_detection_range()
	for candidate in actor_node.get_tree().get_nodes_in_group(TARGET_GROUP):
		if candidate == context.actor or not is_enemy(context, candidate) or not is_alive(candidate):
			continue
		var distance := origin.distance_squared_to(get_target_position(candidate))
		if distance <= best_distance:
			best_distance = distance
			best = candidate
	return best

func move_to_current_target(context, delta: float) -> bool:
	if not bool(context.blackboard.get("has_target", false)):
		return false
	var target_position: Vector2 = context.blackboard.get("target_position", Vector2.ZERO)
	var callback_result = context.call_callback("move_to", [context.actor, target_position, delta, context])
	if callback_result != null:
		return bool(callback_result)
	var actor_node := context.actor as Node2D
	if actor_node == null:
		return false
	var direction := target_position - actor_node.global_position
	var stop_distance: float = context.get_seek_stop_distance()
	if direction.length() <= stop_distance:
		return true
	var max_step: float = context.get_move_speed() * delta
	actor_node.global_position += direction.normalized() * minf(max_step, maxf(0.0, direction.length() - stop_distance))
	return true

func stop_moving(context) -> void:
	context.call_callback("stop_moving", [context.actor, context])

func face_current_target(context) -> void:
	if not bool(context.blackboard.get("has_target", false)):
		return
	context.call_callback("face_target", [context.actor, context.blackboard.get("target"), context.blackboard.get("target_position", Vector2.ZERO), context])

func pick_best_usable_skill(context) -> bool:
	var skills := get_active_skills(context)
	var candidates: Array[Dictionary] = []
	for index in range(skills.size()):
		var skill: Dictionary = skills[index]
		var resolved := resolve_skill_target(context, skill)
		if resolved.is_empty():
			continue
		if not can_cast_skill(context, skill, resolved):
			continue
		var candidate := skill.duplicate(true)
		candidate["_ai_slot"] = index
		candidate["_ai_cast_position"] = resolved.get("cast_position", Vector2.ZERO)
		candidate["_ai_target"] = resolved.get("target")
		candidate["_ai_priority"] = int(skill.get("ai_priority", 0))
		candidates.append(candidate)
	if candidates.is_empty():
		context.blackboard["selected_skill"] = {}
		context.blackboard["selected_skill_slot"] = -1
		return false
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("_ai_priority", 0)) > int(b.get("_ai_priority", 0))
	)
	var selected: Dictionary = candidates[0]
	context.blackboard["selected_skill"] = selected
	context.blackboard["selected_skill_slot"] = int(selected.get("_ai_slot", -1))
	context.blackboard["selected_cast_position"] = selected.get("_ai_cast_position", Vector2.ZERO)
	return true

func can_cast_skill(context, skill: Dictionary, resolved_target: Dictionary = {}) -> bool:
	if skill.is_empty() or str(skill.get("category", "active")) == "passive":
		return false
	if float(skill.get("cooldown_remaining", 0.0)) > 0.0:
		return false
	var cooldown_ready = context.call_callback("is_skill_cooldown_ready", [context.actor, skill, context])
	if cooldown_ready != null and not bool(cooldown_ready):
		return false
	var energy_ready = context.call_callback("has_skill_energy", [context.actor, skill, context])
	if energy_ready != null:
		if not bool(energy_ready):
			return false
	elif get_current_energy(context) < get_skill_energy_cost(skill):
		return false
	var cast_position: Vector2 = resolved_target.get("cast_position", context.blackboard.get("target_position", Vector2.ZERO))
	var cast_range := get_skill_cast_range(context, skill)
	if cast_range > 0.0 and get_actor_position(context).distance_to(cast_position) > cast_range:
		return false
	return true

func cast_selected_skill(context) -> bool:
	var skill: Dictionary = context.blackboard.get("selected_skill", {})
	if skill.is_empty():
		return false
	var cast_position: Vector2 = context.blackboard.get("selected_cast_position", Vector2.ZERO)
	var slot := int(context.blackboard.get("selected_skill_slot", -1))
	var callback_result = context.call_callback("cast_skill", [context.actor, skill, slot, cast_position, context])
	if callback_result != null:
		return bool(callback_result)
	return false

func resolve_skill_target(context, skill: Dictionary) -> Dictionary:
	var target_type := str(skill.get("default_target_type", DEFAULT_TARGET_CURRENT_ENEMY))
	match target_type:
		DEFAULT_TARGET_SELF:
			return {
				"target": context.actor,
				"cast_position": get_actor_position(context)
			}
		DEFAULT_TARGET_NEAREST_ENEMY:
			update_nearest_enemy(context)
			if not bool(context.blackboard.get("has_target", false)):
				return {}
			return {
				"target": context.blackboard.get("target"),
				"cast_position": context.blackboard.get("target_position", Vector2.ZERO)
			}
		DEFAULT_TARGET_TARGET_POSITION, DEFAULT_TARGET_GROUND_AT_ENEMY, DEFAULT_TARGET_CURRENT_ENEMY:
			if not bool(context.blackboard.get("has_target", false)):
				return {}
			return {
				"target": context.blackboard.get("target"),
				"cast_position": context.blackboard.get("target_position", Vector2.ZERO)
			}
		_:
			var callback_result = context.call_callback("resolve_skill_target", [context.actor, skill, target_type, context])
			return callback_result if callback_result is Dictionary else {}

func get_active_skills(context) -> Array:
	var callback_result = context.call_callback("get_active_skills", [context.actor, context])
	if callback_result is Array:
		return callback_result
	var result := []
	for skill in context.config.get("skills", []):
		if skill is Dictionary and str(skill.get("category", "active")) == "active":
			result.append(skill)
	return result

func get_actor_position(context) -> Vector2:
	var callback_result = context.call_callback("get_actor_position", [context.actor, context])
	if callback_result is Vector2:
		return callback_result
	if context.actor is Node2D:
		return context.actor.global_position
	return Vector2.ZERO

func get_target_position(target) -> Vector2:
	if target is Node2D:
		return target.global_position
	if target is Dictionary:
		var value = target.get("position", target.get("global_position", Vector2.ZERO))
		return value if value is Vector2 else Vector2.ZERO
	if target is Object:
		var value = target.get("global_position")
		return value if value is Vector2 else Vector2.ZERO
	return Vector2.ZERO

func is_enemy(context, candidate) -> bool:
	var callback_result = context.call_callback("is_enemy", [context.actor, candidate, context])
	if callback_result != null:
		return bool(callback_result)
	var candidate_team := _read_string(candidate, "team_id", _read_string(candidate, "faction", ""))
	var own_team: String = context.get_team_id()
	if own_team.is_empty() or candidate_team.is_empty():
		return true
	return own_team != candidate_team

func is_alive(candidate) -> bool:
	if candidate is Dictionary:
		return bool(candidate.get("is_alive", true)) and float(candidate.get("health", 1.0)) > 0.0
	if candidate is Object:
		if candidate.has_method("is_alive"):
			return bool(candidate.call("is_alive"))
		var alive_value = candidate.get("is_alive")
		if alive_value != null:
			return bool(alive_value)
		var health_value = candidate.get("health")
		if health_value != null:
			return float(health_value) > 0.0
	return true

func get_skill_cast_range(context, skill: Dictionary) -> float:
	return maxf(0.0, float(skill.get("cast_range", context.config.get("attack_range", 0.0))))

func get_skill_energy_cost(skill: Dictionary) -> float:
	if skill.has("energy_cost"):
		return maxf(0.0, float(skill.get("energy_cost", 0.0)))
	for cost in skill.get("costs", []):
		if cost is Dictionary and str(cost.get("type", "")) == "energy":
			return maxf(0.0, float(cost.get("amount", 0.0)))
	return 0.0

func get_current_energy(context) -> float:
	var callback_result = context.call_callback("get_energy", [context.actor, context])
	if callback_result != null:
		return float(callback_result)
	return float(context.config.get("energy", 0.0))

func _read_string(source, key: String, fallback: String = "") -> String:
	if source is Dictionary:
		return str(source.get(key, fallback))
	if source is Object:
		var value = source.get(key)
		return str(value) if value != null else fallback
	return fallback
