extends Node

signal current_save_changed(slot_id: String, data: Dictionary)
signal save_written(slot_id: String, path: String)
signal save_load_failed(path: String, reason: String)

const SCHEMA := preload("res://scripts/SaveSystem/SaveDataSchema.gd")
const SAVE_DIR := "user://saves"
const SEED_SAVE_DIR := "res://scripts/SaveSystem/TestSaves"
const SAVE_EXTENSION := ".json"
const EQUIPMENT_SLOTS := ["weapon", "armor", "jewelry"]
const ROGUELIKE_MAP_KEY := "roguelike_map"

var current_save_data: Dictionary = {}
var current_save_path: String = ""

func _ready() -> void:
	ensure_save_directory()
	install_seed_saves(false)
	var saves := list_saves()
	if current_save_data.is_empty() and not saves.is_empty():
		load_save_by_slot(str(saves[0].get("slot_id", "")))

func ensure_save_directory() -> bool:
	var error := DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	if error != OK and error != ERR_ALREADY_EXISTS:
		push_error("[SaveGameManager] Cannot create save dir: %s" % SAVE_DIR)
		return false
	return true

func install_seed_saves(overwrite_existing: bool = false) -> int:
	ensure_save_directory()
	var dir := DirAccess.open(SEED_SAVE_DIR)
	if dir == null:
		return 0
	var copied := 0
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while not file_name.is_empty():
		if not dir.current_is_dir() and file_name.ends_with(SAVE_EXTENSION):
			var source_path := "%s/%s" % [SEED_SAVE_DIR, file_name]
			var target_path := "%s/%s" % [SAVE_DIR, file_name]
			if overwrite_existing or not FileAccess.file_exists(target_path):
				var data := _read_json(source_path)
				if not data.is_empty() and save_game(data, str(data.get("slot_id", file_name.get_basename())), false):
					copied += 1
		file_name = dir.get_next()
	dir.list_dir_end()
	return copied

func list_saves() -> Array[Dictionary]:
	ensure_save_directory()
	var result: Array[Dictionary] = []
	var dir := DirAccess.open(SAVE_DIR)
	if dir == null:
		return result
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while not file_name.is_empty():
		if not dir.current_is_dir() and file_name.ends_with(SAVE_EXTENSION):
			var path := "%s/%s" % [SAVE_DIR, file_name]
			var data := _read_json(path)
			if not data.is_empty():
				var normalized := SCHEMA.normalize_save_data(data)
				result.append({
					"slot_id": str(normalized.get("slot_id", file_name.get_basename())),
					"display_name": str(normalized.get("display_name", file_name.get_basename())),
					"updated_at_unix": int(normalized.get("updated_at_unix", 0)),
					"created_at_unix": int(normalized.get("created_at_unix", 0)),
					"hero_count": normalized.get("player", {}).get("heroes", []).size(),
					"relic_count": normalized.get("player", {}).get("global_effects", []).size(),
					"path": path
				})
		file_name = dir.get_next()
	dir.list_dir_end()
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("updated_at_unix", 0)) > int(b.get("updated_at_unix", 0))
	)
	return result

func has_current_save() -> bool:
	return not current_save_data.is_empty()

func create_new_save(slot_id: String, display_name: String = "") -> Dictionary:
	current_save_data = SCHEMA.make_empty_save(_sanitize_slot_id(slot_id), display_name)
	current_save_path = _slot_id_to_path(str(current_save_data.get("slot_id", "")))
	save_current(false)
	current_save_changed.emit(str(current_save_data.get("slot_id", "")), current_save_data.duplicate(true))
	return current_save_data.duplicate(true)

func load_save_by_slot(slot_id: String) -> bool:
	return load_save_at_path(_slot_id_to_path(slot_id))

func load_save_at_path(path: String) -> bool:
	var data := _read_json(path)
	if data.is_empty():
		save_load_failed.emit(path, "empty_or_invalid_json")
		return false
	var normalized := SCHEMA.normalize_save_data(data)
	var errors := SCHEMA.validate_save_data(normalized)
	if not errors.is_empty():
		save_load_failed.emit(path, "; ".join(Array(errors)))
		return false
	current_save_data = normalized
	current_save_path = path
	current_save_changed.emit(str(current_save_data.get("slot_id", "")), current_save_data.duplicate(true))
	return true

func save_current(emit_signal_after_write: bool = true) -> bool:
	if current_save_data.is_empty():
		return false
	return save_game(current_save_data, str(current_save_data.get("slot_id", "")), emit_signal_after_write)

func save_game(data: Dictionary, slot_id: String = "", emit_signal_after_write: bool = true) -> bool:
	ensure_save_directory()
	var normalized := SCHEMA.normalize_save_data(data)
	var resolved_slot := _sanitize_slot_id(slot_id if not slot_id.is_empty() else str(normalized.get("slot_id", "")))
	normalized["slot_id"] = resolved_slot
	normalized["updated_at_unix"] = int(Time.get_unix_time_from_system())
	var errors := SCHEMA.validate_save_data(normalized)
	if not errors.is_empty():
		push_error("[SaveGameManager] Invalid save: %s" % "; ".join(Array(errors)))
		return false
	var path := _slot_id_to_path(resolved_slot)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("[SaveGameManager] Cannot write save file: %s" % path)
		return false
	file.store_string(JSON.stringify(normalized, "\t"))
	current_save_data = normalized
	current_save_path = path
	if emit_signal_after_write:
		save_written.emit(resolved_slot, path)
	return true

func update_current_from_runtime(runtime: Dictionary) -> bool:
	if current_save_data.is_empty():
		create_new_save("autosave", "自动存档")
	var data := SCHEMA.normalize_save_data(current_save_data)
	var player: Dictionary = data.get("player", {})
	player["heroes"] = _capture_heroes(runtime)
	player["inventory"] = _capture_inventory(runtime.get("inventory_manager"))
	player["global_effects"] = _capture_global_effects(runtime.get("global_effect_manager"), player.get("global_effects", []))
	data["player"] = player
	data["campaign"] = _capture_campaign(data.get("campaign", {}), runtime)
	data["run_state"] = _capture_run_state(runtime)
	current_save_data = data
	return save_current()

func get_current_hero_configs(database) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if current_save_data.is_empty():
		return result
	var heroes: Array = current_save_data.get("player", {}).get("heroes", [])
	for hero in heroes:
		if not hero is Dictionary:
			continue
		var type_id := str(hero.get("hero_type_id", hero.get("id", "")))
		var config: Dictionary = database.get_resolved_hero(type_id) if database != null and database.has_method("get_resolved_hero") else {}
		if config.is_empty():
			config = {"id": type_id, "name": type_id}
		config["save_instance_id"] = str(hero.get("instance_id", type_id))
		config["hero_type_id"] = type_id
		config["level"] = int(hero.get("level", 1))
		config["experience"] = int(hero.get("experience", 0))
		for attr in hero.get("attributes", {}).keys():
			config[str(attr)] = hero.get("attributes", {}).get(attr)
		var metadata: Dictionary = hero.get("metadata", {})
		if bool(metadata.get("suppress_default_skills", false)):
			config["skills"] = []
			config["passive_skills"] = []
		else:
			config["skills"] = _apply_saved_skill_levels(config.get("skills", []), hero.get("skills", []), database)
			config["passive_skills"] = _apply_saved_skill_levels(config.get("passive_skills", []), hero.get("skills", []), database)
		var equipment := []
		for slot in EQUIPMENT_SLOTS:
			var item: Dictionary = hero.get("equipment", {}).get(slot, {})
			if not item.is_empty():
				equipment.append(item.duplicate(true))
		config["equipment"] = equipment
		result.append(config)
	return result

func get_current_hero_equipment(hero_count: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for i in range(hero_count):
		result.append({"weapon": {}, "armor": {}, "jewelry": {}})
	if current_save_data.is_empty():
		return result
	var heroes: Array = current_save_data.get("player", {}).get("heroes", [])
	for i in range(mini(hero_count, heroes.size())):
		if not heroes[i] is Dictionary:
			continue
		for slot in EQUIPMENT_SLOTS:
			var item: Dictionary = heroes[i].get("equipment", {}).get(slot, {})
			result[i][slot] = item.duplicate(true) if not item.is_empty() else {}
	return result

func get_current_global_effect_ids() -> Array[String]:
	var ids: Array[String] = []
	if current_save_data.is_empty():
		return ids
	for effect in current_save_data.get("player", {}).get("global_effects", []):
		if effect is Dictionary:
			var effect_id := str(effect.get("effect_id", effect.get("id", "")))
			if not effect_id.is_empty() and not ids.has(effect_id):
				ids.append(effect_id)
	return ids

func get_current_roguelike_map_state() -> Dictionary:
	if current_save_data.is_empty():
		return {}
	var run_state: Dictionary = current_save_data.get("run_state", {})
	return run_state.get(ROGUELIKE_MAP_KEY, {}).duplicate(true)

func set_current_roguelike_map_state(state: Dictionary, write_immediately: bool = true) -> bool:
	if current_save_data.is_empty():
		create_new_save("autosave", "自动存档")
	var data := SCHEMA.normalize_save_data(current_save_data)
	var run_state: Dictionary = data.get("run_state", {})
	run_state[ROGUELIKE_MAP_KEY] = state.duplicate(true)
	data["run_state"] = run_state
	current_save_data = data
	if write_immediately:
		return save_current()
	return true

func patch_current_roguelike_map_state(patch: Dictionary, write_immediately: bool = true) -> bool:
	var state := get_current_roguelike_map_state()
	for key in patch.keys():
		state[key] = patch[key]
	return set_current_roguelike_map_state(state, write_immediately)

func apply_current_to_inventory_manager(manager) -> void:
	if manager == null or current_save_data.is_empty():
		return
	var inventory: Dictionary = current_save_data.get("player", {}).get("inventory", {})
	if manager.has_method("setup"):
		manager.setup(int(inventory.get("columns", 8)), int(inventory.get("rows", 6)))
	for item in inventory.get("equipment", []):
		if not item is Dictionary:
			continue
		var stored: Dictionary = item.duplicate(true)
		stored["id"] = str(stored.get("id", stored.get("equipment_id", "")))
		stored["stackable"] = false
		stored["slot_size"] = 1
		if manager.has_method("add_item_to_slot"):
			manager.add_item_to_slot(stored, int(stored.get("slot_index", 0)))

func _capture_heroes(runtime: Dictionary) -> Array:
	var result := []
	var base_configs: Array = runtime.get("base_hero_configs", [])
	var current_heroes: Array = current_save_data.get("player", {}).get("heroes", [])
	var hero_equipment: Array = runtime.get("hero_equipment", [])
	var combat_manager = runtime.get("combat_manager")
	var hero_count := maxi(base_configs.size(), current_heroes.size())
	for hero_index in range(hero_count):
		var config: Dictionary = base_configs[hero_index] if hero_index < base_configs.size() and base_configs[hero_index] is Dictionary else {}
		var previous: Dictionary = current_heroes[hero_index] if hero_index < current_heroes.size() and current_heroes[hero_index] is Dictionary else {}
		var type_id := str(config.get("hero_type_id", config.get("id", previous.get("hero_type_id", ""))))
		if type_id.is_empty():
			continue
		var hero := {
			"instance_id": str(previous.get("instance_id", "%s_%d" % [type_id, hero_index])),
			"hero_type_id": type_id,
			"level": int(config.get("level", previous.get("level", 1))),
			"experience": int(config.get("experience", previous.get("experience", 0))),
			"attributes": _capture_attributes(config, previous.get("attributes", {})),
			"equipment": _capture_hero_equipment(hero_equipment[hero_index] if hero_index < hero_equipment.size() else previous.get("equipment", {})),
			"skills": _capture_hero_skills(hero_index, config, combat_manager, previous.get("skills", [])),
			"metadata": previous.get("metadata", {})
		}
		_capture_hero_runtime_health(hero, hero_index, combat_manager)
		result.append(hero)
	return result

func _capture_attributes(config: Dictionary, fallback: Dictionary) -> Dictionary:
	var attributes := fallback.duplicate(true) if fallback is Dictionary else {}
	for key in [
		"health",
		"attack_damage",
		"attack_speed",
		"critical_chance",
		"critical_damage",
		"cooldown_reduction",
		"armor",
		"energy",
		"energy_regen",
		"action_points",
		"action_regen",
		"move_speed",
		"attack_range",
		"physique",
		"intelligence",
		"morality",
		"charm",
		"technique",
		"luck",
		"damage_bonus"
	]:
		if config.has(key):
			attributes[key] = config[key]
	return attributes

func _capture_hero_equipment(source) -> Dictionary:
	var result := {"weapon": {}, "armor": {}, "jewelry": {}}
	if source is Dictionary:
		for slot in EQUIPMENT_SLOTS:
			var item: Dictionary = source.get(slot, {})
			result[slot] = item.duplicate(true) if not item.is_empty() else {}
	return result

func _capture_hero_skills(hero_index: int, config: Dictionary, combat_manager, fallback: Array) -> Array:
	var by_id := {}
	for skill in fallback:
		if skill is Dictionary:
			by_id[str(skill.get("skill_id", skill.get("id", "")))] = skill.duplicate(true)
	if combat_manager != null and combat_manager.has_method("get_equipped_hero_skills"):
		for skill in combat_manager.get_equipped_hero_skills(hero_index):
			if skill is Dictionary:
				by_id[str(skill.get("id", skill.get("skill_id", "")))] = {
					"skill_id": str(skill.get("id", skill.get("skill_id", ""))),
					"level": int(skill.get("level", 1)),
					"unlocked": true,
					"metadata": {}
				}
	else:
		for skill in config.get("skills", []) + config.get("passive_skills", []):
			if skill is Dictionary:
				var skill_id := str(skill.get("id", skill.get("skill_id", "")))
				by_id[skill_id] = {
					"skill_id": skill_id,
					"level": int(skill.get("level", by_id.get(skill_id, {}).get("level", 1))),
					"unlocked": true,
					"metadata": by_id.get(skill_id, {}).get("metadata", {})
				}
	var result := []
	for skill_id in by_id.keys():
		if not str(skill_id).is_empty():
			result.append(by_id[skill_id])
	return result

func _capture_inventory(manager) -> Dictionary:
	var inventory: Dictionary = current_save_data.get("player", {}).get("inventory", {}).duplicate(true)
	if manager == null:
		return inventory
	inventory["columns"] = int(manager.get("columns"))
	inventory["rows"] = int(manager.get("rows"))
	var equipment := []
	var items: Array = manager.get("items")
	for slot_index in range(items.size()):
		var item = items[slot_index]
		if not item is Dictionary or item.is_empty():
			continue
		var stored: Dictionary = item.duplicate(true)
		stored["equipment_id"] = str(stored.get("equipment_id", stored.get("id", "")))
		stored["slot_index"] = slot_index
		stored["quantity"] = int(stored.get("quantity", 1))
		if not stored.has("attributes"):
			stored["attributes"] = {
				"flat_modifiers": stored.get("flat_modifiers", {}),
				"multiplier_modifiers": stored.get("multiplier_modifiers", {})
			}
		if not stored.has("metadata"):
			stored["metadata"] = {}
		equipment.append(stored)
	inventory["equipment"] = equipment
	return inventory

func _capture_global_effects(manager, fallback: Array) -> Array:
	var by_id := {}
	for effect in fallback:
		if effect is Dictionary:
			by_id[str(effect.get("effect_id", effect.get("id", "")))] = effect.duplicate(true)
	if manager != null and manager.has_method("get_active_effect_ids"):
		for effect_id in manager.get_active_effect_ids():
			var id := str(effect_id)
			var item: Dictionary = by_id.get(id, {})
			item["effect_id"] = id
			item["stacks"] = int(item.get("stacks", 1))
			item["state"] = item.get("state", {})
			item["metadata"] = item.get("metadata", {})
			by_id[id] = item
	var result := []
	for effect_id in by_id.keys():
		if not str(effect_id).is_empty():
			result.append(by_id[effect_id])
	return result

func _capture_campaign(source: Dictionary, runtime: Dictionary) -> Dictionary:
	var campaign := source.duplicate(true)
	var level_id := str(runtime.get("level_id", campaign.get("level_id", "")))
	var failed := bool(runtime.get("failed", false))
	campaign["level_id"] = level_id
	var cleared: Array = campaign.get("cleared_levels", [])
	var failed_levels: Array = campaign.get("failed_levels", [])
	if not level_id.is_empty():
		if failed:
			if not failed_levels.has(level_id):
				failed_levels.append(level_id)
		elif not cleared.has(level_id):
			cleared.append(level_id)
	campaign["cleared_levels"] = cleared
	campaign["failed_levels"] = failed_levels
	return campaign

func _capture_run_state(runtime: Dictionary) -> Dictionary:
	var state: Dictionary = current_save_data.get("run_state", {}).duplicate(true)
	state["last_level_id"] = str(runtime.get("level_id", ""))
	state["last_level_failed"] = bool(runtime.get("failed", false))
	state["last_level_time"] = float(runtime.get("level_time", 0.0))
	state["last_kill_count"] = int(runtime.get("kill_count", 0))
	state["last_kill_counts_by_type"] = runtime.get("kill_counts_by_type", {}).duplicate(true) if runtime.get("kill_counts_by_type", {}) is Dictionary else {}
	if runtime.has(ROGUELIKE_MAP_KEY) and runtime.get(ROGUELIKE_MAP_KEY) is Dictionary:
		state[ROGUELIKE_MAP_KEY] = runtime.get(ROGUELIKE_MAP_KEY).duplicate(true)
	var combat_manager = runtime.get("combat_manager")
	if combat_manager != null and combat_manager.has_method("get_core_health"):
		var roguelike_state: Dictionary = state.get(ROGUELIKE_MAP_KEY, {}).duplicate(true)
		roguelike_state["core_health"] = float(combat_manager.get_core_health())
		roguelike_state["core_max_health"] = float(combat_manager.get_core_max_health()) if combat_manager.has_method("get_core_max_health") else float(roguelike_state.get("core_max_health", 1.0))
		state[ROGUELIKE_MAP_KEY] = roguelike_state
	return state

func _capture_hero_runtime_health(hero: Dictionary, hero_index: int, combat_manager) -> void:
	if combat_manager == null or not combat_manager.has_method("get_hero_health"):
		return
	var metadata: Dictionary = hero.get("metadata", {}).duplicate(true)
	metadata["current_health"] = float(combat_manager.get_hero_health(hero_index))
	metadata["max_health"] = float(combat_manager.get_hero_max_health(hero_index)) if combat_manager.has_method("get_hero_max_health") else float(hero.get("attributes", {}).get("health", 1.0))
	if combat_manager.has_method("get_hero_energy"):
		metadata["current_energy"] = float(combat_manager.get_hero_energy(hero_index))
	if combat_manager.has_method("get_hero_max_energy"):
		metadata["max_energy"] = float(combat_manager.get_hero_max_energy(hero_index))
	if combat_manager.has_method("get_hero_action_points"):
		metadata["current_action_points"] = float(combat_manager.get_hero_action_points(hero_index))
	if combat_manager.has_method("get_hero_max_action_points"):
		metadata["max_action_points"] = float(combat_manager.get_hero_max_action_points(hero_index))
	metadata["respawn_remaining"] = float(combat_manager.get_hero_respawn_remaining(hero_index)) if combat_manager.has_method("get_hero_respawn_remaining") else 0.0
	metadata["is_respawning"] = metadata["respawn_remaining"] > 0.0
	hero["metadata"] = metadata

func _apply_saved_skill_levels(base_skills: Array, saved_skills: Array, database) -> Array:
	var saved_by_id := {}
	for saved in saved_skills:
		if saved is Dictionary:
			saved_by_id[str(saved.get("skill_id", saved.get("id", "")))] = saved
	var result: Array[Dictionary] = []
	var seen := {}
	for base in base_skills:
		if not base is Dictionary:
			continue
		var skill: Dictionary = base.duplicate(true)
		var skill_id := str(skill.get("id", skill.get("skill_id", "")))
		if saved_by_id.has(skill_id):
			skill["level"] = int(saved_by_id[skill_id].get("level", skill.get("level", 1)))
		else:
			skill["level"] = int(skill.get("level", 1))
		result.append(skill)
		seen[skill_id] = true
	for skill_id in saved_by_id.keys():
		if seen.has(skill_id):
			continue
		var skill: Dictionary = database.get_skill(str(skill_id)) if database != null and database.has_method("get_skill") else {}
		if skill.is_empty():
			skill = {"id": str(skill_id), "name": str(skill_id)}
		skill["level"] = int(saved_by_id[skill_id].get("level", 1))
		result.append(skill)
	return result

func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	return parsed if parsed is Dictionary else {}

func _slot_id_to_path(slot_id: String) -> String:
	return "%s/%s%s" % [SAVE_DIR, _sanitize_slot_id(slot_id), SAVE_EXTENSION]

func _sanitize_slot_id(slot_id: String) -> String:
	var result := slot_id.strip_edges().to_lower()
	if result.is_empty():
		result = "slot_%d" % Time.get_unix_time_from_system()
	for character in [" ", "/", "\\", ":", "*", "?", "\"", "<", ">", "|"]:
		result = result.replace(character, "_")
	return result
