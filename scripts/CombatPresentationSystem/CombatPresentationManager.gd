extends Node2D
class_name CombatPresentationManager

const EFFECT_INSTANT := 0
const EFFECT_DPS := 1
const DAMAGE_NUMBER_SYSTEM_SCRIPT := preload("res://scripts/CombatPresentationSystem/DamageNumberSystem/DamageNumberSystem.gd")

var default_floating_text := {
	"offset": Vector2(-48.0, -58.0),
	"velocity": Vector2(0.0, -28.0),
	"life": 1.35,
	"font_size": 18,
	"font_color": Color(1.0, 0.93, 0.25),
	"shadow_color": Color(0.0, 0.0, 0.0, 0.85)
}

var default_burst := {
	"life": 0.5,
	"fill_color": Color(1.0, 0.65, 0.12, 0.12),
	"line_color": Color(1.0, 0.82, 0.18, 0.85),
	"line_width": 4.0,
	"segments": 96
}

var default_zone := {
	"fill_color": Color(0.95, 0.32, 0.08, 0.15),
	"line_color": Color(1.0, 0.45, 0.08, 0.75),
	"pulse_color": Color(1.0, 0.75, 0.16, 0.35),
	"line_width": 3.0,
	"pulse_speed": 8.0,
	"segments": 96
}

var default_projectile := {
	"color": Color(0.45, 0.85, 1.0, 0.95),
	"trail_color": Color(0.35, 0.75, 1.0, 0.95),
	"radius_color": Color(0.7, 0.95, 1.0, 0.57),
	"trail_width": 5.0,
	"segments": 32
}

var _floating_texts: Array[Dictionary] = []
var _effects: Array[Dictionary] = []
var _bursts: Array[Dictionary] = []
var _range_indicators: Dictionary = {}
var damage_number_system: Node2D
var camera_system: Node
var _use_unscaled_delta: bool = false
var _last_process_ticks_usec: int = 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	damage_number_system = DAMAGE_NUMBER_SYSTEM_SCRIPT.new()
	damage_number_system.z_index = 20
	add_child(damage_number_system)
	if damage_number_system.has_method("set_use_unscaled_delta"):
		damage_number_system.set_use_unscaled_delta(_use_unscaled_delta)
	_last_process_ticks_usec = Time.get_ticks_usec()

func _process(delta: float) -> void:
	var step := _resolve_process_delta(delta)
	_update_floating_texts(step)
	_update_effects(step)
	_update_bursts(step)
	queue_redraw()

func set_camera_system(system: Node) -> void:
	camera_system = system

func set_use_unscaled_delta(enabled: bool) -> void:
	_use_unscaled_delta = enabled
	_last_process_ticks_usec = Time.get_ticks_usec()
	if damage_number_system and damage_number_system.has_method("set_use_unscaled_delta"):
		damage_number_system.set_use_unscaled_delta(enabled)

func has_active_visuals() -> bool:
	if not _floating_texts.is_empty() or not _effects.is_empty() or not _bursts.is_empty():
		return true
	return damage_number_system != null and damage_number_system.has_method("has_active_numbers") and damage_number_system.has_active_numbers()

func play(kind: String, payload: Dictionary = {}, config: Dictionary = {}) -> void:
	match kind:
		"floating_text":
			play_floating_text(payload.get("target", payload.get("position", Vector2.ZERO)), str(payload.get("text", "")), config)
		"burst":
			play_burst(payload.get("center", Vector2.ZERO), float(payload.get("radius", 1.0)), config)
		"combat_effect":
			play_combat_effect(payload, config)
		"range_indicator":
			set_range_indicator(str(payload.get("id", "")), payload.get("center", Vector2.ZERO), float(payload.get("radius", 1.0)), config)
		"damage_numbers":
			play_damage_numbers(payload.get("events", []))
		"camera_shake", "camera_focus", "camera_zoom_out", "camera_restore", "camera_restore_default":
			play_camera(kind, payload, config)

func play_floating_text(target, text: String, config: Dictionary = {}) -> void:
	if text.is_empty():
		return
	var merged := _merge_config(default_floating_text, config)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", int(merged.get("font_size", 18)))
	label.add_theme_color_override("font_color", merged.get("font_color", Color.WHITE))
	label.add_theme_color_override("font_shadow_color", merged.get("shadow_color", Color.BLACK))
	label.add_theme_constant_override("shadow_offset_x", int(merged.get("shadow_offset_x", 1)))
	label.add_theme_constant_override("shadow_offset_y", int(merged.get("shadow_offset_y", 2)))
	add_child(label)
	var offset: Vector2 = merged.get("offset", Vector2.ZERO)
	var base: Vector2 = _target_position(target) + offset
	var velocity: Vector2 = merged.get("velocity", Vector2.ZERO)
	label.global_position = base
	_floating_texts.append({
		"label": label,
		"target": target,
		"base": base,
		"velocity": velocity,
		"age": 0.0,
		"life": float(merged.get("life", 1.0))
	})

func play_burst(center: Vector2, radius: float, config: Dictionary = {}) -> void:
	if radius <= 0.0:
		return
	var merged := _merge_config(default_burst, config)
	merged["center"] = center
	merged["radius"] = radius
	merged["age"] = 0.0
	_bursts.append(merged)

func play_combat_effect(effect: Dictionary, config: Dictionary = {}) -> void:
	var visual_config: Dictionary = effect.get("presentation", {}).duplicate(true)
	visual_config.merge(config, true)
	var velocity: Vector2 = effect.get("velocity", Vector2.ZERO)
	var duration := float(effect.get("duration", effect.get("remaining", 0.0)))
	var kind := "burst"
	if velocity != Vector2.ZERO:
		kind = "projectile"
	elif int(effect.get("mode", 0)) == EFFECT_DPS and duration > 0.0:
		kind = "zone"
	if kind == "burst":
		var burst_config := effect.duplicate(true)
		burst_config.merge(visual_config, true)
		play_burst(effect.get("center", Vector2.ZERO), float(effect.get("radius", 1.0)), burst_config)
		return
	var base_config := default_projectile if kind == "projectile" else default_zone
	var merged := _merge_config(base_config, visual_config)
	var center: Vector2 = effect.get("center", Vector2.ZERO)
	merged.merge({
		"kind": kind,
		"center": center,
		"previous": center,
		"velocity": velocity,
		"follow_target": effect.get("follow_target"),
		"radius": float(effect.get("radius", 1.0)),
		"age": 0.0,
		"life": maxf(0.45, duration)
	}, true)
	_effects.append(merged)

func set_range_indicator(id: String, center: Vector2, radius: float, config: Dictionary = {}) -> void:
	if id.is_empty() or radius <= 0.0:
		return
	var indicator := config.duplicate(true)
	indicator["center"] = center
	indicator["radius"] = radius
	_range_indicators[id] = indicator

func clear_range_indicator(id: String) -> void:
	_range_indicators.erase(id)

func play_damage_numbers(events: Array[Dictionary]) -> void:
	if damage_number_system and damage_number_system.has_method("push_batch"):
		damage_number_system.push_batch(events)

func play_camera(kind: String, payload: Dictionary = {}, config: Dictionary = {}) -> void:
	if camera_system == null or not is_instance_valid(camera_system):
		return
	match kind:
		"camera_shake":
			var shake_config := payload.duplicate(true)
			shake_config.merge(config, true)
			if camera_system.has_method("play_shake"):
				camera_system.play_shake(shake_config)
		"camera_focus":
			if camera_system.has_method("focus_on_target"):
				camera_system.focus_on_target(payload.get("target", payload.get("position", Vector2.ZERO)), config)
		"camera_zoom_out", "camera_restore", "camera_restore_default":
			if camera_system.has_method("zoom_out_to_default"):
				camera_system.zoom_out_to_default(config)
			elif camera_system.has_method("restore_default_view"):
				camera_system.restore_default_view(config)

func clear_all() -> void:
	for item in _floating_texts:
		var label := item.get("label") as Label
		if label:
			label.queue_free()
	_floating_texts.clear()
	_effects.clear()
	_bursts.clear()
	_range_indicators.clear()
	if damage_number_system and damage_number_system.has_method("clear"):
		damage_number_system.clear()

func _draw() -> void:
	_draw_range_indicators()
	_draw_effects()
	_draw_bursts()

func _draw_range_indicators() -> void:
	for indicator in _range_indicators.values():
		var center: Vector2 = indicator.get("center", Vector2.ZERO)
		var radius := float(indicator.get("radius", 1.0))
		var fill: Color = indicator.get("fill_color", Color(1.0, 0.78, 0.16, 0.0))
		var line: Color = indicator.get("line_color", Color(1.0, 0.78, 0.16, 0.85))
		var width := float(indicator.get("line_width", 2.0))
		var segments := int(indicator.get("segments", 72))
		if fill.a > 0.0:
			draw_circle(center, radius, fill)
		draw_arc(center, radius, 0.0, TAU, segments, line, width)
		if indicator.has("line_from"):
			var from: Vector2 = indicator["line_from"]
			draw_line(from, center, indicator.get("connector_color", Color(line.r, line.g, line.b, 0.45)), float(indicator.get("connector_width", 2.0)))

func _draw_effects() -> void:
	for effect in _effects:
		var center: Vector2 = effect.get("center", Vector2.ZERO)
		var radius := float(effect.get("radius", 1.0))
		var age := float(effect.get("age", 0.0))
		var life := maxf(0.01, float(effect.get("life", 0.45)))
		var t := clampf(age / life, 0.0, 1.0)
		if str(effect.get("kind", "")) == "projectile":
			var previous: Vector2 = effect.get("previous", center)
			var alpha := 1.0 - t
			var trail: Color = effect.get("trail_color", default_projectile["trail_color"])
			var color: Color = effect.get("color", default_projectile["color"])
			var radius_color: Color = effect.get("radius_color", default_projectile["radius_color"])
			trail.a *= alpha
			color.a *= alpha
			radius_color.a *= alpha
			draw_line(previous, center, trail, float(effect.get("trail_width", 5.0)))
			draw_circle(center, maxf(5.0, radius * 0.28), color)
			draw_arc(center, radius, 0.0, TAU, int(effect.get("segments", 32)), radius_color, 2.0)
		else:
			var pulse := 0.5 + 0.5 * sin(age * float(effect.get("pulse_speed", 8.0)))
			var fill: Color = effect.get("fill_color", default_zone["fill_color"])
			var line: Color = effect.get("line_color", default_zone["line_color"])
			var pulse_color: Color = effect.get("pulse_color", default_zone["pulse_color"])
			fill.a += 0.08 * pulse
			draw_circle(center, radius, fill)
			draw_arc(center, radius, 0.0, TAU, int(effect.get("segments", 96)), line, float(effect.get("line_width", 3.0)))
			draw_arc(center, radius * (0.72 + 0.18 * pulse), 0.0, TAU, int(effect.get("segments", 96)), pulse_color, 2.0)

func _draw_bursts() -> void:
	for burst in _bursts:
		var center: Vector2 = burst.get("center", Vector2.ZERO)
		var radius := float(burst.get("radius", 1.0))
		var age := float(burst.get("age", 0.0))
		var life := maxf(0.01, float(burst.get("life", 0.5)))
		var t := clampf(age / life, 0.0, 1.0)
		var fill: Color = burst.get("fill_color", default_burst["fill_color"])
		var line: Color = burst.get("line_color", default_burst["line_color"])
		fill.a *= 1.0 - t
		line.a *= 1.0 - t
		if str(burst.get("shape", "circle")) == "rectangle":
			_draw_rectangle_burst(burst, fill, line, t)
			continue
		draw_circle(center, radius, fill)
		draw_arc(center, radius * (0.25 + 0.75 * t), 0.0, TAU, int(burst.get("segments", 96)), line, float(burst.get("line_width", 4.0)))

func _draw_rectangle_burst(burst: Dictionary, fill: Color, line: Color, t: float) -> void:
	var center: Vector2 = burst.get("center", Vector2.ZERO)
	var direction: Vector2 = burst.get("direction", Vector2.RIGHT)
	if direction.length_squared() <= 0.0001:
		direction = Vector2.RIGHT
	direction = direction.normalized()
	var side := Vector2(-direction.y, direction.x)
	var length := float(burst.get("length", burst.get("radius", 1.0)))
	var half_width := float(burst.get("width", 1.0)) * 0.5
	var points := PackedVector2Array([
		center - side * half_width,
		center + direction * length - side * half_width,
		center + direction * length + side * half_width,
		center + side * half_width
	])
	draw_colored_polygon(points, fill)
	var closed := PackedVector2Array(points)
	closed.append(points[0])
	draw_polyline(closed, line, float(burst.get("line_width", 4.0)) * (0.5 + 0.5 * t))

func _update_floating_texts(delta: float) -> void:
	for i in range(_floating_texts.size() - 1, -1, -1):
		var item := _floating_texts[i]
		var label := item.get("label") as Label
		item["age"] = float(item.get("age", 0.0)) + delta
		var t := float(item["age"]) / maxf(float(item.get("life", 1.0)), 0.01)
		if t >= 1.0:
			if label:
				label.queue_free()
			_floating_texts.remove_at(i)
			continue
		var base: Vector2 = item.get("base", Vector2.ZERO)
		var velocity: Vector2 = item.get("velocity", Vector2.ZERO)
		if label:
			label.global_position = base + velocity * float(item["age"])
			label.modulate.a = 1.0 - t
		_floating_texts[i] = item

func _update_effects(delta: float) -> void:
	for i in range(_effects.size() - 1, -1, -1):
		var effect := _effects[i]
		var center: Vector2 = effect.get("center", Vector2.ZERO)
		var velocity: Vector2 = effect.get("velocity", Vector2.ZERO)
		effect["previous"] = center
		var follow_target = effect.get("follow_target")
		if follow_target is Node2D and is_instance_valid(follow_target):
			effect["center"] = follow_target.global_position
		else:
			effect["center"] = center + velocity * delta
		effect["age"] = float(effect.get("age", 0.0)) + delta
		if float(effect["age"]) >= float(effect.get("life", 0.45)):
			_effects.remove_at(i)
			continue
		_effects[i] = effect

func _update_bursts(delta: float) -> void:
	for i in range(_bursts.size() - 1, -1, -1):
		var burst := _bursts[i]
		burst["age"] = float(burst.get("age", 0.0)) + delta
		if float(burst["age"]) >= float(burst.get("life", 0.5)):
			_bursts.remove_at(i)
			continue
		_bursts[i] = burst

func _resolve_process_delta(delta: float) -> float:
	if not _use_unscaled_delta:
		_last_process_ticks_usec = Time.get_ticks_usec()
		return delta
	var now := Time.get_ticks_usec()
	var step := float(now - _last_process_ticks_usec) / 1000000.0
	_last_process_ticks_usec = now
	return clampf(step, 0.0, 0.1)

func _target_position(target) -> Vector2:
	if target is Node2D and is_instance_valid(target):
		return target.global_position
	if target is Vector2:
		return target
	return Vector2.ZERO

func _merge_config(base: Dictionary, override: Dictionary) -> Dictionary:
	var merged := base.duplicate(true)
	for key in override.keys():
		merged[key] = override[key]
	return merged
