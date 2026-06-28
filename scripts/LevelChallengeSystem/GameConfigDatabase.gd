extends RefCounted
class_name GameConfigDatabase

const HERO_COMBAT_RESOLVER := preload("res://scripts/CombatSystem/HeroCombatResolver.gd")
const DEFAULT_CONFIG_ROOT := "res://assets/JsonData"
const MONSTER_TYPE_MINION := "minion"
const MONSTER_TYPE_ELITE := "elite"
const MONSTER_TYPE_BOSS := "boss"
const DATASET_PATHS := {
	"skills": "CombatSystem/skills.json",
	"equipment": "CombatSystem/equipment.json",
	"heroes": "HeroSystem/heroes.json",
	"monsters": "MonsterSystem/monsters.json",
	"levels": "LevelChallengeSystem/levels.json"
}

var config_root: String = DEFAULT_CONFIG_ROOT
var data: Dictionary = {}
var _indexes: Dictionary = {}

func load_config(root: String = DEFAULT_CONFIG_ROOT) -> bool:
	config_root = root.trim_suffix("/")
	data.clear()
	for section in DATASET_PATHS:
		var path := "%s/%s" % [config_root, DATASET_PATHS[section]]
		var entries = _load_json_array(path)
		if entries == null:
			return false
		data[section] = entries
	_rebuild_indexes()
	return _validate()

func reload() -> bool:
	return load_config(config_root)

func get_dataset_path(section: String) -> String:
	return "%s/%s" % [config_root, str(DATASET_PATHS.get(section, ""))]

func get_skill(skill_id: String) -> Dictionary:
	return _get_by_id("skills", skill_id)

func get_equipment(equipment_id: String) -> Dictionary:
	return _get_by_id("equipment", equipment_id)

func get_hero(hero_id: String) -> Dictionary:
	return _get_by_id("heroes", hero_id)

func get_monster(monster_id: String) -> Dictionary:
	return _get_by_id("monsters", monster_id)

func get_resolved_monster(monster_id: String) -> Dictionary:
	return _build_monster_config(monster_id)

func get_level(level_id: String) -> Dictionary:
	return _get_by_id("levels", level_id)

func get_level_choices() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for level in data.get("levels", []):
		result.append({
			"id": str(level.get("id", "")),
			"name": str(level.get("name", level.get("id", "未命名关卡"))),
			"duration_seconds": get_level_duration(str(level.get("id", ""))),
			"map_count": level.get("map_paths", []).size()
		})
	return result

func get_resolved_hero(hero_id: String) -> Dictionary:
	return _build_hero_config(hero_id)

func get_level_duration(level_id: String) -> float:
	return maxf(1.0, float(get_level(level_id).get("duration_seconds", 120.0)))

func get_level_squad_upgrade_config(level_id: String) -> Dictionary:
	return get_level(level_id).get("squad_upgrade", {}).duplicate(true)

func get_level_core_config(level_id: String) -> Dictionary:
	var config: Dictionary = get_level(level_id).get("core", {}).duplicate(true)
	config["health"] = maxf(1.0, float(config.get("health", 1200.0)))
	config["cell"] = _to_vector2i(config.get("cell", [58, 48]))
	return config

func get_level_map_paths(level_id: String) -> Array[String]:
	var result: Array[String] = []
	for path in get_level(level_id).get("map_paths", []):
		result.append(str(path))
	return result

func get_level_hero_configs(level_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for hero_id in get_level(level_id).get("hero_ids", []):
		var hero := _build_hero_config(str(hero_id))
		if not hero.is_empty():
			result.append(hero)
	return result

func get_level_monster_configs(level_id: String) -> Array[Dictionary]:
	var level := get_level(level_id)
	var monster_ids: Array = level.get("monster_ids", [])
	var counts := _get_wave_monster_counts(level)
	var result: Array[Dictionary] = []
	for monster_id_value in monster_ids:
		var monster_id := str(monster_id_value)
		var monster := _build_monster_config(monster_id)
		if monster.is_empty():
			continue
		monster["count"] = int(counts.get(monster_id, 0))
		monster["color"] = Color.from_string(str(monster.get("color", "#FFFFFF")), Color.WHITE)
		result.append(monster)
	return result

func get_level_wave_configs(level_id: String) -> Array[Dictionary]:
	var level := get_level(level_id)
	var monster_ids: Array = level.get("monster_ids", [])
	var result: Array[Dictionary] = []
	for source in level.get("waves", []):
		if not source is Dictionary:
			continue
		var wave: Dictionary = source.duplicate(true)
		var monster_id := str(wave.get("monster_id", ""))
		var type_index := monster_ids.find(monster_id)
		if type_index < 0:
			push_warning("[GameConfigDatabase] Wave references unknown monster '%s'." % monster_id)
			continue
		wave["enemy_type_index"] = type_index
		wave["spawn_cell"] = _to_vector2i(wave.get("spawn_cell", [8, 20]))
		wave["spawn_mode"] = 0 if str(wave.get("spawn_mode", "burst")) == "burst" else 1
		wave["burst_distribution"] = 1 if str(wave.get("burst_distribution", "rectangle")) == "circle" else 0
		wave["enemy_count"] = maxi(1, int(wave.get("enemy_count", 1)))
		wave["loop_count"] = maxi(1, int(wave.get("loop_count", 1)))
		wave["spawn_interval"] = maxf(0.01, float(wave.get("spawn_interval", 0.2)))
		wave["loop_interval"] = maxf(0.0, float(wave.get("loop_interval", 0.0)))
		result.append(wave)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("start_time", 0.0)) < float(b.get("start_time", 0.0))
	)
	return result

func _build_hero_config(hero_id: String) -> Dictionary:
	var hero := get_hero(hero_id)
	if hero.is_empty():
		return {}
	hero["ai_state_machine"] = str(hero.get("ai_state_machine", "basic_combat"))
	hero["ai_state_machine_path"] = str(hero.get("ai_state_machine_path", ""))
	hero["skills"] = _expand_references("skills", hero.get("skill_ids", []))
	hero["passive_skills"] = _expand_references("skills", hero.get("passive_skill_ids", []))
	hero["equipment"] = _expand_references("equipment", hero.get("equipment_ids", []))
	return hero

func _build_monster_config(monster_id: String) -> Dictionary:
	var monster := get_monster(monster_id)
	if monster.is_empty():
		return {}
	var monster_type := _normalize_monster_type(monster.get("monster_type", monster.get("type", MONSTER_TYPE_MINION)))
	monster["monster_type"] = monster_type
	monster["monster_type_name"] = _monster_type_display_name(monster_type)
	monster["ai_state_machine"] = str(monster.get("ai_state_machine", "basic_combat"))
	monster["ai_state_machine_path"] = str(monster.get("ai_state_machine_path", ""))
	if not monster.has("move_speed") and monster.has("speed"):
		monster["move_speed"] = monster["speed"]
	if not monster.has("speed") and monster.has("move_speed"):
		monster["speed"] = monster["move_speed"]
	if _uses_hero_style_combat(monster):
		monster["skills"] = _expand_references("skills", monster.get("skill_ids", []))
		monster["passive_skills"] = _expand_references("skills", monster.get("passive_skill_ids", []))
		monster["equipment"] = _expand_references("equipment", monster.get("equipment_ids", []))
		monster = HERO_COMBAT_RESOLVER.resolve(monster)
		if not monster.has("speed") and monster.has("move_speed"):
			monster["speed"] = monster["move_speed"]
	else:
		monster["skills"] = []
		monster["passive_skills"] = []
		monster["equipment"] = []
	return monster

func _expand_references(section: String, ids: Array) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for id_value in ids:
		var item := _get_by_id(section, str(id_value))
		if not item.is_empty():
			result.append(item)
	return result

func _get_wave_monster_counts(level: Dictionary) -> Dictionary:
	var result := {}
	for wave in level.get("waves", []):
		if not wave is Dictionary:
			continue
		var monster_id := str(wave.get("monster_id", ""))
		result[monster_id] = int(result.get(monster_id, 0)) + int(wave.get("enemy_count", 0)) * maxi(1, int(wave.get("loop_count", 1)))
	return result

func _get_by_id(section: String, id: String) -> Dictionary:
	var index: Dictionary = _indexes.get(section, {})
	return index.get(id, {}).duplicate(true)

func _rebuild_indexes() -> void:
	_indexes.clear()
	for section in ["skills", "equipment", "heroes", "monsters", "levels"]:
		var index := {}
		for item in data.get(section, []):
			if item is Dictionary and not str(item.get("id", "")).is_empty():
				index[str(item["id"])] = item
		_indexes[section] = index

func _validate() -> bool:
	for section in ["skills", "heroes", "monsters", "levels"]:
		if not data.get(section, []) is Array or data.get(section, []).is_empty():
			push_error("[GameConfigDatabase] Section '%s' must contain at least one item." % section)
			return false
	for level in data.get("levels", []):
		if level.get("map_paths", []).is_empty():
			push_error("[GameConfigDatabase] Level requires at least one map path.")
			return false
		for map_path in level.get("map_paths", []):
			if not FileAccess.file_exists(str(map_path)):
				push_error("[GameConfigDatabase] Map file not found: %s" % map_path)
				return false
		for hero_id in level.get("hero_ids", []):
			if get_hero(str(hero_id)).is_empty():
				push_error("[GameConfigDatabase] Unknown hero id: %s" % hero_id)
				return false
		for monster_id in level.get("monster_ids", []):
			if get_monster(str(monster_id)).is_empty():
				push_error("[GameConfigDatabase] Unknown monster id: %s" % monster_id)
				return false
		for wave in level.get("waves", []):
			if not wave is Dictionary or get_monster(str(wave.get("monster_id", ""))).is_empty():
				push_error("[GameConfigDatabase] Wave references an unknown monster.")
				return false
	for monster in data.get("monsters", []):
		if not monster is Dictionary:
			push_error("[GameConfigDatabase] Monster entries must be dictionaries.")
			return false
		var monster_id := str(monster.get("id", ""))
		var monster_type := _normalize_monster_type(monster.get("monster_type", monster.get("type", MONSTER_TYPE_MINION)))
		if not _is_valid_monster_type(monster_type):
			push_error("[GameConfigDatabase] Monster '%s' has invalid monster_type: %s" % [monster_id, monster.get("monster_type", monster.get("type", ""))])
			return false
		if _uses_hero_style_combat({"monster_type": monster_type}):
			for skill_id in monster.get("skill_ids", []) + monster.get("passive_skill_ids", []):
				if get_skill(str(skill_id)).is_empty():
					push_error("[GameConfigDatabase] Monster '%s' references unknown skill id: %s" % [monster_id, skill_id])
					return false
			for equipment_id in monster.get("equipment_ids", []):
				if get_equipment(str(equipment_id)).is_empty():
					push_error("[GameConfigDatabase] Monster '%s' references unknown equipment id: %s" % [monster_id, equipment_id])
					return false
	for hero in data.get("heroes", []):
		for skill_id in hero.get("skill_ids", []) + hero.get("passive_skill_ids", []):
			if get_skill(str(skill_id)).is_empty():
				push_error("[GameConfigDatabase] Unknown skill id: %s" % skill_id)
				return false
		for equipment_id in hero.get("equipment_ids", []):
			if get_equipment(str(equipment_id)).is_empty():
				push_error("[GameConfigDatabase] Unknown equipment id: %s" % equipment_id)
				return false
	return true

func _to_vector2i(value) -> Vector2i:
	if value is Array and value.size() >= 2:
		return Vector2i(int(value[0]), int(value[1]))
	if value is Dictionary:
		return Vector2i(int(value.get("x", 0)), int(value.get("y", 0)))
	return Vector2i(8, 20)

func _normalize_monster_type(value) -> String:
	match str(value).strip_edges().to_lower():
		"", "minion", "mob", "喽啰":
			return MONSTER_TYPE_MINION
		"elite", "elite_monster", "精英", "精英怪":
			return MONSTER_TYPE_ELITE
		"boss", "leader", "首领":
			return MONSTER_TYPE_BOSS
		_:
			return str(value).strip_edges().to_lower()

func _is_valid_monster_type(value: String) -> bool:
	return value == MONSTER_TYPE_MINION or value == MONSTER_TYPE_ELITE or value == MONSTER_TYPE_BOSS

func _monster_type_display_name(value: String) -> String:
	match value:
		MONSTER_TYPE_ELITE:
			return "精英怪"
		MONSTER_TYPE_BOSS:
			return "首领"
		_:
			return "喽啰"

func _uses_hero_style_combat(monster: Dictionary) -> bool:
	var monster_type := str(monster.get("monster_type", MONSTER_TYPE_MINION))
	return monster_type == MONSTER_TYPE_ELITE or monster_type == MONSTER_TYPE_BOSS

func _load_json_array(path: String):
	if not FileAccess.file_exists(path):
		push_error("[GameConfigDatabase] Config file not found: %s" % path)
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("[GameConfigDatabase] Cannot open config file: %s" % path)
		return null
	var parsed = JSON.parse_string(file.get_as_text())
	if not parsed is Array:
		push_error("[GameConfigDatabase] JSON root must be an array: %s" % path)
		return null
	return parsed
