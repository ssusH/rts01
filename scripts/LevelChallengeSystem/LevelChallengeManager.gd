extends Node
class_name LevelChallengeManager

const CONFIG_DATABASE_SCRIPT := preload("res://scripts/LevelChallengeSystem/GameConfigDatabase.gd")

@export_dir var config_root: String = CONFIG_DATABASE_SCRIPT.DEFAULT_CONFIG_ROOT
@export var level_id: String = "survival_01"

var database

func setup(root: String = config_root, selected_level_id: String = level_id) -> bool:
	config_root = root
	level_id = selected_level_id
	database = CONFIG_DATABASE_SCRIPT.new()
	if not database.load_config(config_root):
		return false
	if database.get_level(level_id).is_empty():
		push_error("[LevelChallengeManager] Unknown level id: %s" % level_id)
		return false
	return true

func reload() -> bool:
	return setup(config_root, level_id)

func get_monster_configs() -> Array[Dictionary]:
	return database.get_level_monster_configs(level_id) if _ensure_ready() else []

func get_hero_configs() -> Array[Dictionary]:
	if not _ensure_ready():
		return []
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager != null and save_manager.has_method("has_current_save") and save_manager.has_current_save() and save_manager.has_method("get_current_hero_configs"):
		var saved_configs: Array[Dictionary] = save_manager.get_current_hero_configs(database)
		if not saved_configs.is_empty():
			return saved_configs
	return database.get_level_hero_configs(level_id)

func get_wave_configs() -> Array[Dictionary]:
	return database.get_level_wave_configs(level_id) if _ensure_ready() else []

func get_duration_seconds() -> float:
	return database.get_level_duration(level_id) if _ensure_ready() else 120.0

func get_squad_upgrade_config() -> Dictionary:
	return database.get_level_squad_upgrade_config(level_id) if _ensure_ready() else {}

func get_core_config() -> Dictionary:
	return database.get_level_core_config(level_id) if _ensure_ready() else {"health": 1200.0, "cell": Vector2i(58, 48)}

func get_map_paths() -> Array[String]:
	return database.get_level_map_paths(level_id) if _ensure_ready() else []

func get_level_choices() -> Array[Dictionary]:
	return database.get_level_choices() if _ensure_ready() else []

func get_total_monster_count() -> int:
	var total := 0
	for config in get_monster_configs():
		total += int(config.get("count", 0))
	return total

func get_total_scheduled_monster_count() -> int:
	var total := 0
	for wave in get_wave_configs():
		total += int(wave.get("enemy_count", 0)) * maxi(1, int(wave.get("loop_count", 1)))
	return total

func get_hero_config(hero_id: String) -> Dictionary:
	return database.get_resolved_hero(hero_id) if _ensure_ready() else {}

func get_monster_config(monster_id: String) -> Dictionary:
	return database.get_resolved_monster(monster_id) if _ensure_ready() else {}

func get_skill_config(skill_id: String) -> Dictionary:
	return database.get_skill(skill_id) if _ensure_ready() else {}

func _ensure_ready() -> bool:
	return database != null or setup()
