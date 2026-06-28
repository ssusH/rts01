extends Node
class_name GlobalEffectManager

signal effect_added(effect_id: String, definition: Dictionary)
signal effect_removed(effect_id: String)
signal effect_triggered(effect_id: String, trigger_type: String)

const ACTION_EXECUTOR_SCRIPT := preload("res://scripts/GlobalEffectSystem/GlobalEffectActionExecutor.gd")

var library
var context
var active_effects: Dictionary = {}
var _state: Dictionary = {}
var _executor := ACTION_EXECUTOR_SCRIPT.new()
var _rng := RandomNumberGenerator.new()

func _init() -> void:
	_rng.randomize()

func setup(definition_library, effect_context) -> void:
	library = definition_library
	context = effect_context
	active_effects.clear()
	_state.clear()

func activate_effects(effect_ids: Array) -> void:
	for effect_id in effect_ids:
		activate_effect(str(effect_id))

func activate_effect(effect_id: String) -> bool:
	if effect_id.is_empty() or library == null or not library.has_effect(effect_id):
		return false
	if active_effects.has(effect_id):
		return false
	var definition: Dictionary = library.get_definition(effect_id)
	active_effects[effect_id] = definition
	_state[effect_id] = {
		"trigger_progress": {},
		"timers": {},
		"once": {}
	}
	effect_added.emit(effect_id, definition)
	if definition.has("on_activate"):
		_executor.execute_actions(self, effect_id, definition.get("on_activate", []), {"type": "on_activate"})
	return true

func deactivate_effect(effect_id: String) -> void:
	if not active_effects.has(effect_id):
		return
	active_effects.erase(effect_id)
	_state.erase(effect_id)
	effect_removed.emit(effect_id)

func has_effect(effect_id: String) -> bool:
	return active_effects.has(effect_id)

func get_active_effect_ids() -> Array[String]:
	var ids: Array[String] = []
	for effect_id in active_effects.keys():
		ids.append(str(effect_id))
	return ids

func update(delta: float) -> void:
	if delta <= 0.0:
		return
	for effect_id in active_effects.keys():
		var definition: Dictionary = active_effects[effect_id]
		for trigger in definition.get("triggers", []):
			if not trigger is Dictionary or str(trigger.get("type", "")) != "timer":
				continue
			var key := str(trigger.get("key", "timer"))
			var timers: Dictionary = _state[effect_id]["timers"]
			timers[key] = float(timers.get(key, 0.0)) + delta
			var interval := maxf(0.01, float(trigger.get("interval", trigger.get("threshold", 1.0))))
			while float(timers[key]) >= interval:
				timers[key] = float(timers[key]) - interval
				_try_execute_trigger(effect_id, trigger, {"type": "timer", "delta": delta})
			_state[effect_id]["timers"] = timers

func emit_event(trigger_type: String, event_data: Dictionary = {}) -> void:
	var data := event_data.duplicate(true)
	data["type"] = trigger_type
	for effect_id in active_effects.keys():
		var definition: Dictionary = active_effects[effect_id]
		for trigger in definition.get("triggers", []):
			if trigger is Dictionary and str(trigger.get("type", "")) == trigger_type:
				_try_execute_trigger(effect_id, trigger, data)

func _try_execute_trigger(effect_id: String, trigger: Dictionary, event_data: Dictionary) -> void:
	if not _passes_conditions(trigger, event_data):
		return
	if trigger.has("chance") and _rng.randf() > clampf(float(trigger.get("chance", 1.0)), 0.0, 1.0):
		return
	var threshold := int(trigger.get("threshold", 0))
	if threshold > 1:
		var progress_key := str(trigger.get("key", trigger.get("type", "")))
		var progress: Dictionary = _state[effect_id]["trigger_progress"]
		progress[progress_key] = int(progress.get(progress_key, 0)) + int(event_data.get("amount", 1))
		if int(progress[progress_key]) < threshold:
			_state[effect_id]["trigger_progress"] = progress
			return
		progress[progress_key] = int(progress[progress_key]) - threshold
		_state[effect_id]["trigger_progress"] = progress
	if bool(trigger.get("once", false)):
		var once_key := str(trigger.get("key", trigger.get("type", "")))
		var once_state: Dictionary = _state[effect_id]["once"]
		if bool(once_state.get(once_key, false)):
			return
		once_state[once_key] = true
		_state[effect_id]["once"] = once_state
	_executor.execute_actions(self, effect_id, trigger.get("actions", []), event_data)
	effect_triggered.emit(effect_id, str(trigger.get("type", "")))

func _passes_conditions(trigger: Dictionary, event_data: Dictionary) -> bool:
	for condition in trigger.get("conditions", []):
		if not condition is Dictionary:
			continue
		var field := str(condition.get("field", ""))
		var op := str(condition.get("op", "eq"))
		var expected = condition.get("value")
		var actual = event_data.get(field)
		match op:
			"eq":
				if actual != expected:
					return false
			"neq":
				if actual == expected:
					return false
			"gte":
				if float(actual) < float(expected):
					return false
			"lte":
				if float(actual) > float(expected):
					return false
	return true
