extends Node2D
class_name DamageNumberSystem

const MAX_ACTIVE_NUMBERS := 180
const MAX_ACCEPTED_PER_BATCH := 72
const MIN_FONT_SIZE := 13.0
const MAX_FONT_SIZE := 34.0
const MIN_PEAK_DAMAGE := 1.0
const PEAK_HOLD_SECONDS := 1.2
const PEAK_DECAY_PER_SECOND := 0.54
const HIGH_DAMAGE_RATIO := 0.82
const HIGH_DAMAGE_MINIMUM := 18.0
const HIGH_SHRINK_SECONDS := 0.13
const HIGH_HOLD_SECONDS := 0.12

var _font: Font
var _items: Array[Dictionary] = []
var _peak_damage: float = MIN_PEAK_DAMAGE
var _peak_hold_remaining: float = 0.0
var _rng := RandomNumberGenerator.new()
var _use_unscaled_delta: bool = false
var _last_process_ticks_usec: int = 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_font = ThemeDB.fallback_font
	if not _font:
		_font = SystemFont.new()
	_rng.seed = 98317
	_last_process_ticks_usec = Time.get_ticks_usec()

func _process(delta: float) -> void:
	var step := _resolve_process_delta(delta)
	_update_peak(step)
	_update_items(step)
	queue_redraw()

func set_use_unscaled_delta(enabled: bool) -> void:
	_use_unscaled_delta = enabled
	_last_process_ticks_usec = Time.get_ticks_usec()

func push_batch(events: Array[Dictionary]) -> void:
	if events.is_empty():
		return
	var candidates := events.duplicate(true)
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("damage", 0.0)) > float(b.get("damage", 0.0))
	)
	var accepted := mini(candidates.size(), MAX_ACCEPTED_PER_BATCH)
	for i in range(accepted):
		_refresh_peak(float(candidates[i].get("damage", 0.0)))
	for i in range(accepted):
		_spawn_number(candidates[i])

func clear() -> void:
	_items.clear()
	_peak_damage = MIN_PEAK_DAMAGE
	_peak_hold_remaining = 0.0
	queue_redraw()

func get_active_count() -> int:
	return _items.size()

func has_active_numbers() -> bool:
	return not _items.is_empty()

func get_peak_damage() -> float:
	return _peak_damage

func get_font_size_for_damage(damage: float) -> float:
	var ratio := clampf(damage / maxf(_peak_damage, MIN_PEAK_DAMAGE), 0.0, 1.0)
	return lerpf(MIN_FONT_SIZE, MAX_FONT_SIZE, sqrt(ratio))

func _spawn_number(event: Dictionary) -> void:
	var damage := float(event.get("damage", 0.0))
	if damage <= 0.0:
		return
	var final_size := get_font_size_for_damage(damage)
	var is_high := damage >= HIGH_DAMAGE_MINIMUM and damage >= _peak_damage * HIGH_DAMAGE_RATIO
	var direction := -1.0 if _rng.randi() % 2 == 0 else 1.0
	var origin: Vector2 = event.get("position", Vector2.ZERO)
	origin += Vector2(_rng.randf_range(-7.0, 7.0), _rng.randf_range(-24.0, -16.0))
	var item := {
		"text": _format_damage(damage),
		"damage": damage,
		"origin": origin,
		"position": origin,
		"velocity": Vector2(direction * _rng.randf_range(25.0, 44.0), -_rng.randf_range(42.0, 62.0)),
		"age": 0.0,
		"life": 1.05 if is_high else 0.82,
		"font_size": final_size,
		"initial_scale": _rng.randf_range(1.5, 2.0) if is_high else 1.0,
		"high": is_high,
		"alpha": 1.0
	}
	if _items.size() < MAX_ACTIVE_NUMBERS:
		_items.append(item)
		return
	var replace_index := _find_replacement_index(damage, is_high)
	if replace_index >= 0:
		_items[replace_index] = item

func _find_replacement_index(damage: float, is_high: bool) -> int:
	var best_index := -1
	var best_score := INF
	for i in range(_items.size()):
		var item := _items[i]
		var score := float(item.get("damage", 0.0))
		if bool(item.get("high", false)):
			score += _peak_damage
		score -= float(item.get("age", 0.0)) * 0.5
		if score < best_score:
			best_score = score
			best_index = i
	if best_index < 0:
		return -1
	var incoming_score := damage + (_peak_damage if is_high else 0.0)
	return best_index if incoming_score > best_score else -1

func _update_peak(delta: float) -> void:
	_peak_hold_remaining = maxf(0.0, _peak_hold_remaining - delta)
	if _peak_hold_remaining > 0.0:
		return
	_peak_damage = maxf(MIN_PEAK_DAMAGE, _peak_damage * pow(PEAK_DECAY_PER_SECOND, delta))

func _refresh_peak(damage: float) -> void:
	if damage < _peak_damage:
		return
	_peak_damage = maxf(damage, MIN_PEAK_DAMAGE)
	_peak_hold_remaining = PEAK_HOLD_SECONDS

func _update_items(delta: float) -> void:
	for i in range(_items.size() - 1, -1, -1):
		var item := _items[i]
		item["age"] = float(item.get("age", 0.0)) + delta
		var age := float(item["age"])
		var life := float(item.get("life", 0.82))
		if age >= life:
			_items.remove_at(i)
			continue
		var move_age := age
		if bool(item.get("high", false)):
			move_age = maxf(0.0, age - HIGH_SHRINK_SECONDS - HIGH_HOLD_SECONDS)
		item["position"] = item.get("origin", Vector2.ZERO) + item.get("velocity", Vector2.ZERO) * move_age
		item["alpha"] = 1.0 - clampf(move_age / maxf(0.01, life - HIGH_SHRINK_SECONDS - HIGH_HOLD_SECONDS), 0.0, 1.0)
		_items[i] = item

func _draw() -> void:
	if not _font:
		return
	for item in _items:
		_draw_number(item)

func _draw_number(item: Dictionary) -> void:
	var age := float(item.get("age", 0.0))
	var scale := 1.0
	if bool(item.get("high", false)) and age < HIGH_SHRINK_SECONDS:
		var t := clampf(age / HIGH_SHRINK_SECONDS, 0.0, 1.0)
		scale = lerpf(float(item.get("initial_scale", 1.5)), 1.0, ease(t, -2.0))
	var size := clampi(roundi(float(item.get("font_size", MIN_FONT_SIZE)) * scale), roundi(MIN_FONT_SIZE), roundi(MAX_FONT_SIZE * 2.0))
	var alpha := clampf(float(item.get("alpha", 1.0)), 0.0, 1.0)
	var color := Color(1.0, 0.92, 0.28, alpha)
	if bool(item.get("high", false)):
		color = Color(1.0, 0.38, 0.12, alpha)
	var text := str(item.get("text", "0"))
	var position: Vector2 = item.get("position", Vector2.ZERO)
	var width := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size).x
	var baseline := position - Vector2(width * 0.5, 0.0)
	draw_string(_font, baseline + Vector2(1.5, 2.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, Color(0.0, 0.0, 0.0, alpha * 0.82))
	draw_string(_font, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, size, color)

func _format_damage(damage: float) -> String:
	return String.num(damage, 1) if damage < 10.0 else str(roundi(damage))

func _resolve_process_delta(delta: float) -> float:
	if not _use_unscaled_delta:
		_last_process_ticks_usec = Time.get_ticks_usec()
		return delta
	var now := Time.get_ticks_usec()
	var step := float(now - _last_process_ticks_usec) / 1000000.0
	_last_process_ticks_usec = now
	return clampf(step, 0.0, 0.1)
