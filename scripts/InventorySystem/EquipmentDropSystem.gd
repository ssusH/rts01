extends RefCounted
class_name EquipmentDropSystem

@export_range(0.0, 1.0, 0.00001) var drop_chance: float = 0.0016

var equipment_definitions: Array[Dictionary] = []
var tier_weights := {
	1: 62.0,
	2: 26.0,
	3: 10.0,
	4: 2.0
}

var _rng := RandomNumberGenerator.new()

func _init() -> void:
	_rng.randomize()

func load_definitions(path: String) -> bool:
	equipment_definitions.clear()
	if not FileAccess.file_exists(path):
		push_error("[EquipmentDropSystem] Equipment config not found: %s" % path)
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("[EquipmentDropSystem] Cannot open equipment config: %s" % path)
		return false
	var parsed = JSON.parse_string(file.get_as_text())
	if not parsed is Array:
		push_error("[EquipmentDropSystem] Equipment config root must be an array.")
		return false
	for item in parsed:
		if item is Dictionary and not str(item.get("id", "")).is_empty():
			equipment_definitions.append(item)
	return not equipment_definitions.is_empty()

func roll_drop(chance_multiplier: float = 1.0) -> Dictionary:
	if equipment_definitions.is_empty():
		return {}
	if _rng.randf() > clampf(drop_chance * chance_multiplier, 0.0, 1.0):
		return {}
	return create_random_drop()

func create_random_drop(tier: int = 0) -> Dictionary:
	if equipment_definitions.is_empty():
		return {}
	var target_tier := tier if tier > 0 else _roll_tier()
	var candidates := _items_for_tier(target_tier)
	if candidates.is_empty():
		candidates = equipment_definitions
	var item: Dictionary = candidates[_rng.randi_range(0, candidates.size() - 1)].duplicate(true)
	item["instance_id"] = "%s_%d" % [str(item.get("id", "equipment")), Time.get_ticks_usec()]
	item["stackable"] = false
	item["slot_size"] = 1
	return item

func _roll_tier() -> int:
	var total := 0.0
	for value in tier_weights.values():
		total += float(value)
	var pick := _rng.randf_range(0.0, total)
	var cursor := 0.0
	for tier in tier_weights.keys():
		cursor += float(tier_weights[tier])
		if pick <= cursor:
			return int(tier)
	return 1

func _items_for_tier(tier: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for item in equipment_definitions:
		if bool(item.get("drop_enabled", true)) and int(item.get("tier", 1)) == tier:
			result.append(item)
	return result
