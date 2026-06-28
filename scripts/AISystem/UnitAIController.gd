extends Node
class_name UnitAIController

signal state_changed(previous_state: String, next_state: String)

const CONTEXT_SCRIPT := preload("res://scripts/AISystem/AIContext.gd")
const ACTIONS_SCRIPT := preload("res://scripts/AISystem/AIActions.gd")
const FACTORY_SCRIPT := preload("res://scripts/AISystem/AIStateMachineFactory.gd")

@export var enabled: bool = true
@export var tick_interval: float = 0.1
@export var actor_path: NodePath
@export var ai_state_machine: String = "basic_combat"
@export var ai_state_machine_path: String = ""
@export var ai_detection_range: float = 260.0
@export var team_id: String = ""

var unit_config: Dictionary = {}
var callbacks = {}
var actor
var context
var actions
var state_machine
var _tick_elapsed: float = 0.0
var _last_state: String = ""

func _ready() -> void:
	if actor == null and not actor_path.is_empty():
		actor = get_node_or_null(actor_path)
	if actor == null:
		actor = get_parent()
	if unit_config.is_empty():
		var config := {
			"ai_state_machine": ai_state_machine,
			"ai_state_machine_path": ai_state_machine_path,
			"ai_detection_range": ai_detection_range,
			"team_id": team_id
		}
		setup(config, actor, callbacks)

func setup(config: Dictionary, source_actor = null, action_callbacks = {}) -> void:
	unit_config = config.duplicate(true)
	if not unit_config.has("ai_state_machine"):
		unit_config["ai_state_machine"] = ai_state_machine
	if not unit_config.has("ai_state_machine_path") and not ai_state_machine_path.is_empty():
		unit_config["ai_state_machine_path"] = ai_state_machine_path
	if not unit_config.has("ai_detection_range"):
		unit_config["ai_detection_range"] = ai_detection_range
	if not unit_config.has("team_id") and not team_id.is_empty():
		unit_config["team_id"] = team_id
	actor = source_actor if source_actor != null else actor
	callbacks = action_callbacks
	actions = ACTIONS_SCRIPT.new()
	context = CONTEXT_SCRIPT.new()
	context.setup(self, actor, unit_config, actions, callbacks)
	var machine_type := str(unit_config.get("ai_state_machine_path", ""))
	if machine_type.is_empty():
		machine_type = str(unit_config.get("ai_state_machine", "basic_combat"))
	state_machine = FACTORY_SCRIPT.create(machine_type, context)
	state_machine.start("idle")
	_last_state = state_machine.current_state_id

func _process(delta: float) -> void:
	if not enabled or state_machine == null:
		return
	_tick_elapsed += delta
	if _tick_elapsed < maxf(0.0, tick_interval):
		return
	var step := _tick_elapsed
	_tick_elapsed = 0.0
	state_machine.tick(step)
	if state_machine.current_state_id != _last_state:
		state_changed.emit(_last_state, state_machine.current_state_id)
		_last_state = state_machine.current_state_id

func get_current_state() -> String:
	return state_machine.current_state_id if state_machine != null else ""

func force_state(state_id: String) -> void:
	if state_machine != null:
		state_machine.transition_to(state_id)
