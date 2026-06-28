extends Camera2D
class_name CameraDirector

signal view_transition_started(kind: String, transition_id: int)
signal view_transition_finished(kind: String, transition_id: int)

@export var enable_ground_drag: bool = true
@export var ground_drag_button: int = MOUSE_BUTTON_LEFT
@export var alternate_drag_button: int = MOUSE_BUTTON_MIDDLE
@export var drag_start_threshold: float = 3.0
@export var drag_sensitivity: float = 1.0
@export var enable_wheel_zoom: bool = true
@export var wheel_zoom_step: float = 0.12
@export var min_zoom := Vector2(0.45, 0.45)
@export var max_zoom := Vector2(3.5, 3.5)
@export var default_focus_zoom_multiplier: float = 1.25
@export var default_focus_offset := Vector2(0.0, -24.0)
@export var use_movement_bounds: bool = false
@export var movement_bounds := Rect2(Vector2(-2048.0, -2048.0), Vector2(4096.0, 4096.0))
@export var bounds_margin: float = 80.0

var default_position := Vector2.ZERO
var default_zoom := Vector2.ONE

var _drag_button: int = -1
var _drag_start_screen := Vector2.ZERO
var _drag_start_camera := Vector2.ZERO
var _dragging: bool = false
var _ground_drag_validator := Callable()
var _view_tween: Tween
var _view_transition_id: int = 0
var _active_view_transition_id: int = -1
var _active_view_transition_kind: String = ""
var _rng := RandomNumberGenerator.new()
var _shake_remaining: float = 0.0
var _shake_duration: float = 0.0
var _shake_amplitude: float = 0.0
var _shake_frequency: float = 24.0
var _shake_decay: float = 1.0
var _shake_elapsed_since_sample: float = 0.0
var _shake_sample_interval: float = 0.04
var _last_process_msec: int = 0

func _ready() -> void:
	add_to_group("camera_system")
	_rng.randomize()
	capture_default_view()
	_last_process_msec = Time.get_ticks_msec()
	_clamp_to_bounds()

func capture_default_view(position_override = null, zoom_override = null) -> void:
	default_position = _to_position(position_override, global_position)
	default_zoom = _clamp_zoom(_to_zoom(zoom_override, zoom))
	global_position = _clamp_camera_position(default_position, default_zoom)
	zoom = default_zoom

func set_ground_drag_validator(validator: Callable) -> void:
	_ground_drag_validator = validator

func set_movement_bounds(bounds: Rect2, margin: float = bounds_margin) -> void:
	movement_bounds = bounds.grow(margin)
	use_movement_bounds = true
	_clamp_to_bounds()

func clear_movement_bounds() -> void:
	use_movement_bounds = false

func set_bounds_from_grid_world(grid_world, margin: float = bounds_margin) -> void:
	if grid_world == null:
		return
	var points := PackedVector2Array([
		grid_world.cell_to_world(Vector2i(0, 0)),
		grid_world.cell_to_world(Vector2i(maxi(0, grid_world.width - 1), 0)),
		grid_world.cell_to_world(Vector2i(0, maxi(0, grid_world.height - 1))),
		grid_world.cell_to_world(Vector2i(maxi(0, grid_world.width - 1), maxi(0, grid_world.height - 1)))
	])
	var rect := Rect2(points[0], Vector2.ZERO)
	for point in points:
		rect = rect.expand(point)
	var tile_margin := maxf(grid_world.tile_width, grid_world.tile_height * 2.0)
	set_movement_bounds(rect.grow(tile_margin), margin)

func play_cinematic(kind: String, payload: Dictionary = {}, config: Dictionary = {}) -> void:
	match kind:
		"shake", "camera_shake":
			var shake_config := payload.duplicate(true)
			shake_config.merge(config, true)
			play_shake(shake_config)
		"focus", "camera_focus":
			focus_on_target(payload.get("target", payload.get("position", Vector2.ZERO)), config)
		"zoom_out", "restore", "restore_default", "restore_default_view":
			restore_default_view(config)
		"zoom_to":
			zoom_to(_to_zoom(payload.get("zoom", zoom), zoom), payload.get("center", null), config)

func focus_on_target(target, config: Dictionary = {}) -> int:
	var target_position := _target_position(target)
	var focus_offset: Vector2 = config.get("offset", default_focus_offset)
	var target_zoom := default_zoom * float(config.get("zoom_multiplier", default_focus_zoom_multiplier))
	if config.has("zoom"):
		target_zoom = _to_zoom(config.get("zoom"), target_zoom)
	return _tween_view(target_position + focus_offset, target_zoom, config, "focus")

func zoom_to(target_zoom: Vector2, center = null, config: Dictionary = {}) -> int:
	var target_position := _to_position(center, global_position)
	return _tween_view(target_position, target_zoom, config, "zoom")

func zoom_at_screen_position(target_zoom: Vector2, screen_position: Vector2, config: Dictionary = {}) -> int:
	var final_zoom := _clamp_zoom(target_zoom)
	var viewport_center := get_viewport_rect().size * 0.5
	var screen_offset := screen_position - viewport_center
	var anchor_world := global_position + screen_offset / _safe_zoom()
	var target_position := anchor_world - screen_offset / _safe_zoom(final_zoom)
	return _tween_view(target_position, final_zoom, config, "zoom")

func zoom_out_to_default(config: Dictionary = {}) -> int:
	return restore_default_view(config)

func restore_default_view(config: Dictionary = {}) -> int:
	return _tween_view(default_position, default_zoom, config, "restore")

func is_view_transition_active(transition_id: int = -1) -> bool:
	if _view_tween == null or not _view_tween.is_running():
		return false
	return transition_id < 0 or _active_view_transition_id == transition_id

func snap_to(position_value, zoom_value = null) -> void:
	_kill_view_tween()
	zoom = _clamp_zoom(_to_zoom(zoom_value, zoom))
	global_position = _clamp_camera_position(_to_position(position_value, global_position), zoom)

func shake(duration: float = 0.24, amplitude: float = 10.0, frequency: float = 28.0, decay: float = 1.0) -> void:
	play_shake({
		"duration": duration,
		"amplitude": amplitude,
		"frequency": frequency,
		"decay": decay
	})

func play_shake(config: Dictionary = {}) -> void:
	_shake_duration = maxf(0.01, float(config.get("duration", 0.24)))
	_shake_remaining = _shake_duration
	_shake_amplitude = maxf(0.0, float(config.get("amplitude", 10.0)))
	_shake_frequency = maxf(1.0, float(config.get("frequency", 28.0)))
	_shake_decay = maxf(0.0, float(config.get("decay", 1.0)))
	_shake_sample_interval = 1.0 / _shake_frequency
	_shake_elapsed_since_sample = _shake_sample_interval

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		_handle_mouse_button(event)
	elif event is InputEventMouseMotion:
		_handle_mouse_motion(event)

func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	var real_delta := float(now - _last_process_msec) / 1000.0
	_last_process_msec = now
	_update_shake(real_delta)
	if _view_tween == null or not _view_tween.is_running():
		_clamp_to_bounds()

func _handle_mouse_button(event: InputEventMouseButton) -> void:
	if enable_wheel_zoom and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
		zoom_at_screen_position(zoom * (1.0 + wheel_zoom_step), event.position, {"duration": 0.08})
		get_viewport().set_input_as_handled()
		return
	if enable_wheel_zoom and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		zoom_at_screen_position(zoom * (1.0 - wheel_zoom_step), event.position, {"duration": 0.08})
		get_viewport().set_input_as_handled()
		return
	if not _is_drag_button(event.button_index):
		return
	if event.pressed:
		if not enable_ground_drag or not _can_begin_ground_drag():
			return
		_drag_button = event.button_index
		_drag_start_screen = event.position
		_drag_start_camera = global_position
		_dragging = false
		return
	if event.button_index == _drag_button:
		if _dragging:
			get_viewport().set_input_as_handled()
		_drag_button = -1
		_dragging = false

func _handle_mouse_motion(event: InputEventMouseMotion) -> void:
	if _drag_button < 0:
		return
	if not _dragging and event.position.distance_to(_drag_start_screen) < drag_start_threshold:
		return
	_dragging = true
	var delta := (event.position - _drag_start_screen) / _safe_zoom() * drag_sensitivity
	global_position = _clamp_camera_position(_drag_start_camera - delta, zoom)
	get_viewport().set_input_as_handled()

func _is_drag_button(button_index: int) -> bool:
	return button_index == ground_drag_button or (alternate_drag_button > 0 and button_index == alternate_drag_button)

func _can_begin_ground_drag() -> bool:
	var hovered_control = get_viewport().gui_get_hovered_control()
	if hovered_control is Control and hovered_control.visible:
		return false
	if _ground_drag_validator.is_valid():
		return bool(_ground_drag_validator.call(get_global_mouse_position()))
	return true

func _tween_view(target_position: Vector2, target_zoom: Vector2, config: Dictionary = {}, kind: String = "view") -> int:
	_kill_view_tween()
	_view_transition_id += 1
	var transition_id := _view_transition_id
	_active_view_transition_id = transition_id
	_active_view_transition_kind = kind
	view_transition_started.emit(kind, transition_id)
	var duration := maxf(0.0, float(config.get("duration", 0.28)))
	var final_zoom := _clamp_zoom(target_zoom)
	var final_position := _clamp_camera_position(target_position, final_zoom)
	if duration <= 0.0:
		zoom = final_zoom
		global_position = final_position
		_finish_view_transition(kind, transition_id)
		return transition_id
	_view_tween = create_tween()
	_view_tween.set_parallel(true)
	_view_tween.set_trans(int(config.get("transition", Tween.TRANS_SINE)))
	_view_tween.set_ease(int(config.get("ease", Tween.EASE_OUT)))
	if _view_tween.has_method("set_ignore_time_scale"):
		_view_tween.set_ignore_time_scale(bool(config.get("ignore_time_scale", true)))
	_view_tween.tween_property(self, "global_position", final_position, duration)
	_view_tween.tween_property(self, "zoom", final_zoom, duration)
	_view_tween.finished.connect(_finish_view_transition.bind(kind, transition_id))
	return transition_id

func _kill_view_tween() -> void:
	if _view_tween != null and _view_tween.is_running():
		_view_tween.kill()

func _finish_view_transition(kind: String, transition_id: int) -> void:
	if transition_id != _active_view_transition_id:
		return
	_active_view_transition_id = -1
	_active_view_transition_kind = ""
	view_transition_finished.emit(kind, transition_id)

func _update_shake(delta: float) -> void:
	if _shake_remaining <= 0.0:
		if offset != Vector2.ZERO:
			offset = Vector2.ZERO
		return
	_shake_remaining = maxf(0.0, _shake_remaining - maxf(0.0, delta))
	_shake_elapsed_since_sample += maxf(0.0, delta)
	if _shake_remaining <= 0.0:
		offset = Vector2.ZERO
		return
	if _shake_elapsed_since_sample < _shake_sample_interval:
		return
	_shake_elapsed_since_sample = 0.0
	var t := 1.0 - clampf(_shake_remaining / _shake_duration, 0.0, 1.0)
	var strength := _shake_amplitude * pow(1.0 - t, _shake_decay)
	var angle := _rng.randf_range(0.0, TAU)
	offset = Vector2(cos(angle), sin(angle)) * strength

func _clamp_to_bounds() -> void:
	zoom = _clamp_zoom(zoom)
	global_position = _clamp_camera_position(global_position, zoom)

func _clamp_camera_position(position_value: Vector2, zoom_value: Vector2) -> Vector2:
	if not use_movement_bounds:
		return position_value
	var viewport_size := get_viewport_rect().size
	var safe_zoom := Vector2(maxf(0.01, zoom_value.x), maxf(0.01, zoom_value.y))
	var half_visible := Vector2(viewport_size.x / safe_zoom.x, viewport_size.y / safe_zoom.y) * 0.5
	var min_position := movement_bounds.position + half_visible
	var max_position := movement_bounds.end - half_visible
	var result := position_value
	if min_position.x > max_position.x:
		result.x = movement_bounds.get_center().x
	else:
		result.x = clampf(result.x, min_position.x, max_position.x)
	if min_position.y > max_position.y:
		result.y = movement_bounds.get_center().y
	else:
		result.y = clampf(result.y, min_position.y, max_position.y)
	return result

func _clamp_zoom(value: Vector2) -> Vector2:
	return Vector2(
		clampf(value.x, min_zoom.x, max_zoom.x),
		clampf(value.y, min_zoom.y, max_zoom.y)
	)

func _safe_zoom(value: Vector2 = zoom) -> Vector2:
	return Vector2(maxf(0.01, value.x), maxf(0.01, value.y))

func _target_position(target) -> Vector2:
	if target is Node2D and is_instance_valid(target):
		return target.global_position
	return _to_position(target, global_position)

func _to_position(value, fallback: Vector2) -> Vector2:
	if value is Vector2:
		return value
	if value is Node2D and is_instance_valid(value):
		return value.global_position
	return fallback

func _to_zoom(value, fallback: Vector2) -> Vector2:
	if value is Vector2:
		return value
	if typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT:
		return Vector2(float(value), float(value))
	return fallback
