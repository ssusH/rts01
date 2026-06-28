extends RefCounted
class_name AIContext

const STATE_IDLE := "idle"
const STATE_SEEK := "seek"
const STATE_ATTACK := "attack"

var controller: Node
var actor
var config: Dictionary = {}
var actions
var callbacks = {}
var blackboard: Dictionary = {}
var current_state: String = STATE_IDLE

func setup(owner_controller: Node, source_actor, unit_config: Dictionary, ai_actions, action_callbacks = {}) -> void:
	controller = owner_controller
	actor = source_actor
	config = unit_config.duplicate(true)
	actions = ai_actions
	callbacks = action_callbacks
	blackboard = {
		"target": null,
		"target_position": Vector2.ZERO,
		"has_target": false,
		"selected_skill": {},
		"selected_skill_slot": -1,
		"selected_cast_position": Vector2.ZERO
	}

func get_detection_range() -> float:
	return maxf(0.0, float(config.get("ai_detection_range", config.get("detection_range", 260.0))))

func get_seek_stop_distance() -> float:
	return maxf(0.0, float(config.get("ai_seek_stop_distance", config.get("attack_range", 36.0))))

func get_move_speed() -> float:
	return maxf(0.0, float(config.get("move_speed", config.get("speed", 120.0))))

func get_team_id() -> String:
	return str(config.get("team_id", config.get("faction", "")))

func get_target_tags() -> Array:
	var tags = config.get("ai_target_tags", config.get("target_types", []))
	return tags if tags is Array else []

func call_callback(name: String, args: Array = []):
	if callbacks is Dictionary:
		var callable = callbacks.get(name)
		if callable is Callable and callable.is_valid():
			return callable.callv(args)
	if callbacks is Object and callbacks.has_method(name):
		return callbacks.callv(name, args)
	return null
