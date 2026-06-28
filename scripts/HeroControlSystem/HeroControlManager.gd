extends Node2D
class_name HeroControlManager

signal ultimate_feedback(hero_index: int, text: String)
signal ultimate_cast(hero_index: int, center: Vector2, radius: float, damage: float, name: String)
signal active_skill_cast(hero_index: int, active_slot: int, center: Vector2, radius: float, damage: float, name: String)

const TIME_STOP_SCALE := 0.0

var world
var heroes: Array[Node2D] = []
var selected_index: int = -1
var keyboard_speed: float = 170.0
var command_speed: float = 230.0
var pick_radius: float = 30.0
var drag_min_distance: float = 8.0
var hero_configs: Array[Dictionary] = []
var camera_system: Node
var selection_focus_config := {
	"duration": 0.22,
	"zoom_multiplier": 1.22,
	"offset": Vector2(0.0, -24.0)
}
var selection_restore_config := {
	"duration": 0.25
}

var _resolve_position := Callable()
var _active_skill_cooldown_provider := Callable()
var _hero_energy_provider := Callable()
var _hero_action_provider := Callable()
var _hero_action_consumer := Callable()
var _hero_alive_provider := Callable()
var _command_targets := PackedVector2Array()
var _has_command := PackedByteArray()
var _ultimate_cooldowns := PackedFloat32Array()
var _dragging: bool = false
var _keyboard_move_action_active: bool = false
var _keyboard_move_waiting_for_release: bool = false
var _drag_start := Vector2.ZERO
var _drag_position := Vector2.ZERO
var _aiming_move: bool = false
var _move_aim_index: int = -1
var _move_pointer_down: bool = false
var _aiming_ultimate: bool = false
var _aiming_index: int = -1
var _aiming_active_slot: int = -1
var _aim_pointer_down: bool = false
var _normal_time_scale: float = 1.0
var _time_stop_active: bool = false
var _manual_pause_active: bool = false
var _external_input_blocked: bool = false
var _camera_mouse_input_blocked: bool = false
var _camera_focus_transition_id: int = -1

func setup(grid_world, hero_nodes: Array[Node2D], resolve_position: Callable, configs: Array[Dictionary] = []) -> void:
	world = grid_world
	heroes = hero_nodes
	_resolve_position = resolve_position
	hero_configs = configs
	selected_index = -1
	_external_input_blocked = false
	_command_targets.resize(heroes.size())
	_has_command.resize(heroes.size())
	_has_command.fill(0)
	_ultimate_cooldowns.resize(heroes.size())
	_ultimate_cooldowns.fill(0.0)

func set_active_skill_cooldown_provider(provider: Callable) -> void:
	_active_skill_cooldown_provider = provider

func set_hero_energy_provider(provider: Callable) -> void:
	_hero_energy_provider = provider

func set_hero_action_provider(provider: Callable) -> void:
	_hero_action_provider = provider

func set_hero_action_consumer(consumer: Callable) -> void:
	_hero_action_consumer = consumer

func set_hero_alive_provider(provider: Callable) -> void:
	_hero_alive_provider = provider

func set_camera_system(system: Node) -> void:
	if camera_system != null and is_instance_valid(camera_system) and camera_system.has_signal("view_transition_finished"):
		var old_callable := Callable(self, "_on_camera_view_transition_finished")
		if camera_system.is_connected("view_transition_finished", old_callable):
			camera_system.disconnect("view_transition_finished", old_callable)
	camera_system = system
	if camera_system != null and is_instance_valid(camera_system) and camera_system.has_signal("view_transition_finished"):
		var finished_callable := Callable(self, "_on_camera_view_transition_finished")
		if not camera_system.is_connected("view_transition_finished", finished_callable):
			camera_system.connect("view_transition_finished", finished_callable)

func is_camera_mouse_input_blocked() -> bool:
	return _camera_mouse_input_blocked

func update(delta: float) -> void:
	if heroes.is_empty() or _external_input_blocked:
		return
	_update_ultimate_cooldowns(delta)
	_update_keyboard_move(delta)
	_update_command_move(delta)

func has_selected() -> bool:
	return selected_index >= 0 and selected_index < heroes.size() and _is_hero_alive(selected_index)

func get_selected_hero() -> Node2D:
	return heroes[selected_index] if has_selected() else null

func clear_selection() -> void:
	_clear_selection()

func has_command(index: int) -> bool:
	return index >= 0 and index < _has_command.size() and _has_command[index] != 0

func get_command_position(index: int) -> Vector2:
	return _command_targets[index] if index >= 0 and index < _command_targets.size() else Vector2.ZERO

func is_dragging_command() -> bool:
	return is_aiming_move() or (_dragging and has_selected())

func get_drag_position() -> Vector2:
	return get_global_mouse_position() if is_aiming_move() else _drag_position

func is_aiming_move() -> bool:
	return _aiming_move and _move_aim_index >= 0 and _move_aim_index < heroes.size() and _is_hero_alive(_move_aim_index)

func get_move_aim_hero_position() -> Vector2:
	return heroes[_move_aim_index].global_position if is_aiming_move() else Vector2.ZERO

func get_ultimate_cooldown(index: int) -> float:
	return get_active_skill_cooldown(index, 0)

func get_active_skill_cooldown(index: int, active_slot: int = 0) -> float:
	if _active_skill_cooldown_provider.is_valid():
		return float(_active_skill_cooldown_provider.call(index, active_slot))
	return _ultimate_cooldowns[index] if index >= 0 and index < _ultimate_cooldowns.size() else 0.0

func reduce_ultimate_cooldown(index: int, seconds: float) -> void:
	if index >= 0 and index < _ultimate_cooldowns.size() and seconds > 0.0:
		_ultimate_cooldowns[index] = maxf(0.0, _ultimate_cooldowns[index] - seconds)

func is_aiming_ultimate() -> bool:
	return _aiming_ultimate and _aiming_index >= 0 and _aiming_index < heroes.size()

func get_aiming_active_slot() -> int:
	return _aiming_active_slot if is_aiming_ultimate() else -1

func get_ultimate_aim_position() -> Vector2:
	return get_global_mouse_position()

func get_ultimate_aim_radius() -> float:
	return float(_active_skill_config(_aiming_index, _aiming_active_slot).get("radius", 180.0)) if is_aiming_ultimate() else 0.0

func get_ultimate_aim_hero_position() -> Vector2:
	return heroes[_aiming_index].global_position if is_aiming_ultimate() else Vector2.ZERO

func is_ultimate_aim_in_range() -> bool:
	if not is_aiming_ultimate():
		return false
	var config := _active_skill_config(_aiming_index, _aiming_active_slot)
	var attack_range := float(config.get("cast_range", _hero_config(_aiming_index).get("attack_range", 120.0)))
	return heroes[_aiming_index].global_position.distance_squared_to(get_global_mouse_position()) <= attack_range * attack_range

func _unhandled_input(event: InputEvent) -> void:
	if heroes.is_empty() or _external_input_blocked:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_SPACE:
			_toggle_manual_pause()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_ESCAPE and (has_selected() or is_aiming_ultimate() or is_aiming_move()):
			_clear_selection()
			get_viewport().set_input_as_handled()
			return
		if _select_by_number_key(event.keycode):
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_TAB:
			_select_next_hero()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_Q:
			_try_start_ultimate_aim()
			get_viewport().set_input_as_handled()
			return
	if _camera_mouse_input_blocked and (event is InputEventMouseButton or event is InputEventMouseMotion):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if is_aiming_move():
			if event.pressed:
				_move_pointer_down = true
			elif _move_pointer_down:
				_move_pointer_down = false
				_confirm_move_aim(get_global_mouse_position())
			get_viewport().set_input_as_handled()
			return
		if is_aiming_ultimate():
			if event.pressed:
				_aim_pointer_down = true
			elif _aim_pointer_down:
				_aim_pointer_down = false
				_confirm_ultimate_aim(get_global_mouse_position())
			get_viewport().set_input_as_handled()
			return
		if event.pressed:
			_begin_mouse_action(get_global_mouse_position())
		else:
			_finish_mouse_action(get_global_mouse_position())
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed and (has_selected() or is_aiming_ultimate() or is_aiming_move()):
		_clear_selection()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _dragging:
		_drag_position = get_global_mouse_position()

func _begin_mouse_action(mouse_world: Vector2) -> void:
	var picked := _find_hero_at(mouse_world)
	if picked != -1:
		if has_selected() and picked == selected_index:
			_dragging = true
			_drag_start = mouse_world
			_drag_position = mouse_world
			var viewport := get_viewport()
			if viewport:
				viewport.set_input_as_handled()
			return
		_select_hero(picked)
		return

func _finish_mouse_action(mouse_world: Vector2) -> void:
	if _dragging and has_selected() and mouse_world.distance_to(_drag_start) >= drag_min_distance:
		if not _try_spend_action_point(selected_index):
			_dragging = false
			return
		_set_command(selected_index, mouse_world)
		_clear_selection()
	_dragging = false

func _update_keyboard_move(delta: float) -> void:
	if not has_selected():
		_keyboard_move_action_active = false
		_keyboard_move_waiting_for_release = false
		return
	var input := Vector2.ZERO
	if Input.is_key_pressed(KEY_A):
		input.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		input.x += 1.0
	if Input.is_key_pressed(KEY_W):
		input.y -= 1.0
	if Input.is_key_pressed(KEY_S):
		input.y += 1.0
	if input == Vector2.ZERO:
		_keyboard_move_action_active = false
		_keyboard_move_waiting_for_release = false
		return
	if _keyboard_move_waiting_for_release:
		return
	if not _keyboard_move_action_active:
		if not _try_spend_action_point(selected_index):
			_keyboard_move_waiting_for_release = true
			return
		_keyboard_move_action_active = true
	_has_command[selected_index] = 0
	var hero := heroes[selected_index]
	var speed := _get_move_speed(selected_index)
	hero.global_position = _resolve(hero.global_position + input.normalized() * speed * delta)

func _update_command_move(delta: float) -> void:
	for i in range(heroes.size()):
		if not _is_hero_alive(i):
			_has_command[i] = 0
			continue
		if _has_command[i] == 0:
			continue
		var hero := heroes[i]
		var target := _command_targets[i]
		var to_target := target - hero.global_position
		var max_step := _get_move_speed(i) * delta
		if to_target.length() <= max_step:
			hero.global_position = _resolve(target)
			_has_command[i] = 0
			continue
		hero.global_position = _resolve(hero.global_position + to_target.normalized() * max_step)

func _set_command(index: int, world_position: Vector2) -> void:
	if index < 0 or index >= heroes.size():
		return
	if not _is_hero_alive(index):
		return
	_command_targets[index] = _resolve(world_position)
	_has_command[index] = 1

func _update_ultimate_cooldowns(delta: float) -> void:
	for i in range(_ultimate_cooldowns.size()):
		_ultimate_cooldowns[i] = maxf(_ultimate_cooldowns[i] - delta, 0.0)

func _select_by_number_key(keycode: int) -> bool:
	var index := -1
	if keycode >= KEY_1 and keycode <= KEY_9:
		index = keycode - KEY_1
	elif keycode == KEY_0:
		index = 9
	if index < 0 or index >= heroes.size():
		return false
	if not _is_hero_alive(index):
		return false
	_select_hero(index)
	return true

func _select_next_hero() -> void:
	if heroes.is_empty():
		_clear_selection()
		return
	for offset in range(1, heroes.size() + 1):
		var index := (maxi(selected_index, -1) + offset) % heroes.size()
		if _is_hero_alive(index):
			_select_hero(index)
			return
	_clear_selection()

func _select_hero(index: int) -> void:
	if index < 0 or index >= heroes.size():
		return
	if not _is_hero_alive(index):
		return
	if is_aiming_ultimate():
		_cancel_ultimate_aim(false)
	if is_aiming_move():
		_cancel_move_aim(false)
	selected_index = index
	_keyboard_move_action_active = false
	_keyboard_move_waiting_for_release = false
	_apply_time_stop()
	_focus_camera_on_selected(index)

func _clear_selection() -> void:
	var should_restore_camera := has_selected() or is_aiming_ultimate() or is_aiming_move()
	if is_aiming_ultimate():
		_cancel_ultimate_aim(false)
	if is_aiming_move():
		_cancel_move_aim(false)
	selected_index = -1
	_dragging = false
	_keyboard_move_action_active = false
	_keyboard_move_waiting_for_release = false
	_clear_time_controls()
	if should_restore_camera:
		_restore_camera_default()

func cancel_all_operations() -> void:
	_has_command.fill(0)
	_clear_selection()

func set_external_input_blocked(blocked: bool) -> void:
	_external_input_blocked = blocked
	if blocked:
		cancel_all_operations()

func _apply_time_stop() -> void:
	_capture_normal_time_scale()
	_time_stop_active = true
	_refresh_time_scale()

func _toggle_manual_pause() -> void:
	if _manual_pause_active:
		_manual_pause_active = false
	else:
		_capture_normal_time_scale()
		_manual_pause_active = true
	_refresh_time_scale()

func _clear_time_controls() -> void:
	_time_stop_active = false
	_manual_pause_active = false
	_refresh_time_scale()

func _capture_normal_time_scale() -> void:
	if not _time_stop_active and not _manual_pause_active:
		_normal_time_scale = Engine.time_scale

func _refresh_time_scale() -> void:
	if _manual_pause_active:
		Engine.time_scale = 0.0
	elif _time_stop_active:
		Engine.time_scale = TIME_STOP_SCALE
	else:
		Engine.time_scale = _normal_time_scale

func _restore_time() -> void:
	_time_stop_active = false
	_manual_pause_active = false
	Engine.time_scale = _normal_time_scale

func _try_start_ultimate_aim() -> void:
	start_active_skill_aim(0)

func start_move_aim() -> bool:
	if _external_input_blocked or not has_selected():
		return false
	if not _has_action_point(selected_index):
		ultimate_feedback.emit(selected_index, "行动力不足")
		return false
	if is_aiming_ultimate():
		_cancel_ultimate_aim(false)
	if is_aiming_move():
		_cancel_move_aim()
		return false
	_aiming_move = true
	_move_aim_index = selected_index
	_move_pointer_down = false
	_dragging = false
	_apply_time_stop()
	return true

func begin_move_pointer_drag() -> bool:
	if _external_input_blocked or _camera_mouse_input_blocked:
		return false
	if not is_aiming_move():
		if not start_move_aim():
			return false
	_move_pointer_down = true
	return true

func release_move_pointer_drag(mouse_position: Vector2) -> bool:
	if _external_input_blocked or _camera_mouse_input_blocked:
		return false
	if not is_aiming_move() or not _move_pointer_down:
		return false
	_move_pointer_down = false
	return _confirm_move_aim(mouse_position)

func _confirm_move_aim(mouse_position: Vector2) -> bool:
	if not is_aiming_move():
		return false
	var index := _move_aim_index
	if not _try_spend_action_point(index):
		return false
	_set_command(index, mouse_position)
	_clear_selection()
	return true

func _cancel_move_aim(restore_selected_time: bool = true) -> void:
	if not is_aiming_move():
		return
	_aiming_move = false
	_move_aim_index = -1
	_move_pointer_down = false
	if restore_selected_time and has_selected():
		_apply_time_stop()

func is_active_skill_direct(active_slot: int) -> bool:
	return has_selected() and str(_active_skill_config(selected_index, active_slot).get("cast_mode", "targeted")) == "direct"

func cast_direct_active_skill(active_slot: int) -> bool:
	if _external_input_blocked or not has_selected():
		return false
	var index := selected_index
	var config := _active_skill_config(index, active_slot)
	if config.is_empty():
		ultimate_feedback.emit(index, "技能未装备")
		return false
	if str(config.get("cast_mode", "targeted")) != "direct":
		return false
	var remaining := get_active_skill_cooldown(index, active_slot)
	if remaining > 0.0:
		ultimate_feedback.emit(index, "冷却时间剩余%.1f" % remaining)
		return false
	if not _has_enough_energy(index, active_slot):
		ultimate_feedback.emit(index, "能量不足 %.0f/%.0f" % [_get_hero_energy(index), _active_skill_energy_cost(index, active_slot)])
		return false
	if not _has_action_point(index):
		ultimate_feedback.emit(index, "行动力不足")
		return false
	var skill_name := str(config.get("name", "Active Skill"))
	var radius := float(config.get("radius", 0.0))
	var damage := float(config.get("damage", 0.0))
	if not _active_skill_cooldown_provider.is_valid():
		_ultimate_cooldowns[index] = float(config.get("cooldown", 10.0))
	_clear_selection()
	active_skill_cast.emit(index, active_slot, heroes[index].global_position, radius, damage, skill_name)
	ultimate_feedback.emit(index, skill_name)
	return true

func start_active_skill_aim(active_slot: int) -> bool:
	if _external_input_blocked or not has_selected():
		return false
	if is_aiming_move():
		_cancel_move_aim(false)
	if is_aiming_ultimate():
		if _aiming_active_slot != active_slot:
			_cancel_ultimate_aim(false)
		else:
			_cancel_ultimate_aim()
			return false
	var skill := _active_skill_config(selected_index, active_slot)
	if skill.is_empty():
		ultimate_feedback.emit(selected_index, "技能未装备")
		return false
	if str(skill.get("cast_mode", "targeted")) == "direct":
		return cast_direct_active_skill(active_slot)
	var remaining := get_active_skill_cooldown(selected_index, active_slot)
	if remaining > 0.0:
		ultimate_feedback.emit(selected_index, "冷却时间剩余%.1f" % remaining)
		return false
	if not _has_enough_energy(selected_index, active_slot):
		ultimate_feedback.emit(selected_index, "能量不足 %.0f/%.0f" % [_get_hero_energy(selected_index), _active_skill_energy_cost(selected_index, active_slot)])
		return false
	if not _has_action_point(selected_index):
		ultimate_feedback.emit(selected_index, "行动力不足")
		return false
	_aiming_ultimate = true
	_aiming_index = selected_index
	_aiming_active_slot = active_slot
	_aim_pointer_down = false
	_dragging = false
	_apply_time_stop()
	return true

func begin_active_skill_pointer_drag(active_slot: int) -> bool:
	if _external_input_blocked or _camera_mouse_input_blocked:
		return false
	if not is_aiming_ultimate() or get_aiming_active_slot() != active_slot:
		if not start_active_skill_aim(active_slot):
			return false
	_aim_pointer_down = true
	return true

func release_active_skill_pointer_drag(mouse_position: Vector2) -> bool:
	if _external_input_blocked or _camera_mouse_input_blocked:
		return false
	if not is_aiming_ultimate() or not _aim_pointer_down:
		return false
	_aim_pointer_down = false
	return _confirm_ultimate_aim(mouse_position)

func _confirm_ultimate_aim(mouse_position: Vector2) -> bool:
	if not is_aiming_ultimate():
		return false
	var index := _aiming_index
	var active_slot := _aiming_active_slot
	var config := _active_skill_config(index, active_slot)
	var skill_name := str(config.get("name", "Active Skill"))
	var hero := heroes[index]
	var attack_range := float(config.get("cast_range", _hero_config(index).get("attack_range", 120.0)))
	if hero.global_position.distance_squared_to(mouse_position) > attack_range * attack_range:
		ultimate_feedback.emit(index, "不在可攻击范围内")
		return false
	if not _has_enough_energy(index, active_slot):
		ultimate_feedback.emit(index, "能量不足 %.0f/%.0f" % [_get_hero_energy(index), _active_skill_energy_cost(index, active_slot)])
		return false
	if not _has_action_point(index):
		ultimate_feedback.emit(index, "行动力不足")
		return false
	var radius := float(config.get("radius", 180.0))
	var damage := float(config.get("damage", 0.0))
	if not _active_skill_cooldown_provider.is_valid():
		_ultimate_cooldowns[index] = float(config.get("cooldown", 10.0))
	_clear_selection()
	active_skill_cast.emit(index, active_slot, mouse_position, radius, damage, skill_name)
	ultimate_feedback.emit(index, skill_name)
	return true

func _cancel_ultimate_aim(restore_selected_time: bool = true) -> void:
	if not is_aiming_ultimate():
		return
	_end_ultimate_aim(restore_selected_time)

func _end_ultimate_aim(restore_selected_time: bool = true) -> void:
	_aiming_ultimate = false
	_aiming_index = -1
	_aiming_active_slot = -1
	_aim_pointer_down = false
	if restore_selected_time and has_selected():
		_apply_time_stop()

func _find_hero_at(world_position: Vector2) -> int:
	var best := -1
	var best_dist := pick_radius * pick_radius
	for i in range(heroes.size()):
		if not _is_hero_alive(i):
			continue
		var dist := heroes[i].global_position.distance_squared_to(world_position)
		if dist <= best_dist:
			best_dist = dist
			best = i
	return best

func _focus_camera_on_selected(index: int) -> void:
	if camera_system == null or not is_instance_valid(camera_system):
		return
	if index < 0 or index >= heroes.size():
		return
	if camera_system.has_method("focus_on_target"):
		_lock_camera_mouse_input()
		var transition_id = camera_system.focus_on_target(heroes[index], selection_focus_config)
		_camera_focus_transition_id = int(transition_id) if typeof(transition_id) == TYPE_INT else -1
		if camera_system.has_method("is_view_transition_active") and not camera_system.is_view_transition_active(_camera_focus_transition_id):
			_unlock_camera_mouse_input()

func _restore_camera_default() -> void:
	_unlock_camera_mouse_input()
	if camera_system == null or not is_instance_valid(camera_system):
		return
	if camera_system.has_method("zoom_out_to_default"):
		camera_system.zoom_out_to_default(selection_restore_config)
	elif camera_system.has_method("restore_default_view"):
		camera_system.restore_default_view(selection_restore_config)

func _lock_camera_mouse_input() -> void:
	_camera_mouse_input_blocked = true

func _unlock_camera_mouse_input() -> void:
	_camera_mouse_input_blocked = false
	_camera_focus_transition_id = -1

func _on_camera_view_transition_finished(kind: String, transition_id: int) -> void:
	if kind != "focus" or transition_id != _camera_focus_transition_id:
		return
	_unlock_camera_mouse_input()

func _resolve(position: Vector2) -> Vector2:
	if _resolve_position.is_valid():
		return _resolve_position.call(position)
	return position

func _get_move_speed(index: int) -> float:
	return float(_hero_config(index).get("move_speed", keyboard_speed))

func _is_hero_alive(index: int) -> bool:
	return not _hero_alive_provider.is_valid() or bool(_hero_alive_provider.call(index))

func _get_hero_energy(index: int) -> float:
	return float(_hero_energy_provider.call(index)) if _hero_energy_provider.is_valid() else float(_hero_config(index).get("energy", 0.0))

func _get_hero_action_points(index: int) -> float:
	return float(_hero_action_provider.call(index)) if _hero_action_provider.is_valid() else float(_hero_config(index).get("action_points", 0.0))

func _has_action_point(index: int) -> bool:
	return _get_hero_action_points(index) >= 1.0

func _try_spend_action_point(index: int) -> bool:
	if not _has_action_point(index):
		ultimate_feedback.emit(index, "行动力不足")
		return false
	if _hero_action_consumer.is_valid():
		var consumed := bool(_hero_action_consumer.call(index, 1.0))
		if not consumed:
			ultimate_feedback.emit(index, "行动力不足")
		return consumed
	return true

func _active_skill_energy_cost(hero_index: int, active_slot: int) -> float:
	var skill := _active_skill_config(hero_index, active_slot)
	if skill.has("energy_cost"):
		return maxf(0.0, float(skill.get("energy_cost", 0.0)))
	for cost in skill.get("costs", []):
		if cost is Dictionary and str(cost.get("type", "")) == "energy":
			return maxf(0.0, float(cost.get("amount", 0.0)))
	return 0.0

func _has_enough_energy(hero_index: int, active_slot: int) -> bool:
	return _get_hero_energy(hero_index) >= _active_skill_energy_cost(hero_index, active_slot)

func _hero_config(index: int) -> Dictionary:
	if index >= 0 and index < hero_configs.size():
		return hero_configs[index]
	return {}

func _active_skill_config(hero_index: int, active_slot: int) -> Dictionary:
	var found := 0
	var config := _hero_config(hero_index)
	for skill in config.get("skills", []):
		if str(skill.get("category", "")) != "active":
			continue
		if found == active_slot:
			return skill
		found += 1
	if active_slot == 0:
		return config.get("active_skill", {})
	return {}

func _exit_tree() -> void:
	_restore_time()
