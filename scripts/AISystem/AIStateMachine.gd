extends RefCounted
class_name AIStateMachine

var context
var states: Dictionary = {}
var current_state_id: String = ""

func setup(ai_context) -> void:
	context = ai_context

func add_state(state) -> void:
	if state == null or state.state_id.is_empty():
		return
	states[state.state_id] = state

func start(initial_state: String = "idle") -> void:
	current_state_id = initial_state
	context.current_state = current_state_id
	var state = states.get(current_state_id)
	if state != null:
		state.enter("")

func tick(delta: float) -> void:
	if current_state_id.is_empty():
		start()
	var state = states.get(current_state_id)
	if state == null:
		return
	var next_state: String = state.tick(delta)
	if next_state.is_empty() or next_state == current_state_id:
		return
	transition_to(next_state)

func transition_to(next_state: String) -> void:
	if not states.has(next_state):
		return
	var previous := current_state_id
	var previous_state = states.get(previous)
	if previous_state != null:
		previous_state.exit(next_state)
	current_state_id = next_state
	context.current_state = next_state
	var state = states.get(current_state_id)
	if state != null:
		state.enter(previous)
