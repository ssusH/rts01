extends RefCounted

const CURRENT_SCHEMA_VERSION := 1
const DEFAULT_INVENTORY_COLUMNS := 8
const DEFAULT_INVENTORY_ROWS := 6
const EQUIPMENT_SLOTS := ["weapon", "armor", "jewelry"]

static func normalize_save_data(source: Dictionary) -> Dictionary:
	var data := source.duplicate(true)
	data["schema_version"] = int(data.get("schema_version", CURRENT_SCHEMA_VERSION))
	data["slot_id"] = str(data.get("slot_id", "slot_%d" % Time.get_unix_time_from_system()))
	data["display_name"] = str(data.get("display_name", data.get("slot_id", "未命名存档")))
	data["created_at_unix"] = int(data.get("created_at_unix", Time.get_unix_time_from_system()))
	data["updated_at_unix"] = int(data.get("updated_at_unix", data.get("created_at_unix", Time.get_unix_time_from_system())))
	data["campaign"] = _normalize_dictionary(data.get("campaign", {}))
	data["run_state"] = _normalize_dictionary(data.get("run_state", {}))
	data["extensions"] = _normalize_dictionary(data.get("extensions", {}))

	var player := _normalize_dictionary(data.get("player", {}))
	player["profile"] = _normalize_dictionary(player.get("profile", {}))
	player["heroes"] = _normalize_heroes(player.get("heroes", []))
	player["inventory"] = _normalize_inventory(player.get("inventory", {}))
	player["global_effects"] = _normalize_global_effects(player.get("global_effects", []))
	player["extensions"] = _normalize_dictionary(player.get("extensions", {}))
	data["player"] = player
	return data

static func make_empty_save(slot_id: String, display_name: String = "") -> Dictionary:
	var now := int(Time.get_unix_time_from_system())
	return normalize_save_data({
		"schema_version": CURRENT_SCHEMA_VERSION,
		"slot_id": slot_id,
		"display_name": display_name if not display_name.is_empty() else slot_id,
		"created_at_unix": now,
		"updated_at_unix": now,
		"campaign": {
			"level_id": "",
			"cleared_levels": [],
			"failed_levels": []
		},
		"player": {
			"profile": {
				"gold": 0,
				"account_level": 1
			},
			"heroes": [],
			"inventory": {
				"columns": DEFAULT_INVENTORY_COLUMNS,
				"rows": DEFAULT_INVENTORY_ROWS,
				"equipment": []
			},
			"global_effects": [],
			"extensions": {}
		},
		"run_state": {},
		"extensions": {}
	})

static func validate_save_data(data: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	if int(data.get("schema_version", 0)) <= 0:
		errors.append("schema_version 缺失或非法")
	if str(data.get("slot_id", "")).is_empty():
		errors.append("slot_id 缺失")
	var player = data.get("player")
	if not player is Dictionary:
		errors.append("player 必须是 Dictionary")
		return errors
	for hero in player.get("heroes", []):
		if not hero is Dictionary:
			errors.append("heroes 内存在非 Dictionary 项")
			continue
		if str(hero.get("hero_type_id", hero.get("id", ""))).is_empty():
			errors.append("英雄缺少 hero_type_id")
	for item in player.get("inventory", {}).get("equipment", []):
		if not item is Dictionary:
			errors.append("inventory.equipment 内存在非 Dictionary 项")
			continue
		if str(item.get("equipment_id", item.get("id", ""))).is_empty():
			errors.append("背包装备缺少 equipment_id")
	for effect in player.get("global_effects", []):
		if not effect is Dictionary:
			errors.append("global_effects 内存在非 Dictionary 项")
			continue
		if str(effect.get("effect_id", effect.get("id", ""))).is_empty():
			errors.append("全局效果缺少 effect_id")
	return errors

static func _normalize_heroes(source) -> Array:
	var heroes := []
	if not source is Array:
		return heroes
	for value in source:
		if not value is Dictionary:
			continue
		var hero: Dictionary = value.duplicate(true)
		var type_id := str(hero.get("hero_type_id", hero.get("id", "")))
		hero["hero_type_id"] = type_id
		hero["instance_id"] = str(hero.get("instance_id", type_id))
		hero["level"] = maxi(1, int(hero.get("level", 1)))
		hero["experience"] = maxi(0, int(hero.get("experience", 0)))
		hero["attributes"] = _normalize_dictionary(hero.get("attributes", {}))
		hero["equipment"] = _normalize_hero_equipment(hero.get("equipment", {}))
		hero["skills"] = _normalize_skills(hero.get("skills", []))
		hero["metadata"] = _normalize_dictionary(hero.get("metadata", {}))
		heroes.append(hero)
	return heroes

static func _normalize_hero_equipment(source) -> Dictionary:
	var result := {}
	if source is Array:
		for item in source:
			if not item is Dictionary:
				continue
			var slot := str(item.get("slot", ""))
			if EQUIPMENT_SLOTS.has(slot):
				result[slot] = item.duplicate(true)
	elif source is Dictionary:
		for slot in EQUIPMENT_SLOTS:
			var item = source.get(slot, {})
			result[slot] = item.duplicate(true) if item is Dictionary else {}
	for slot in EQUIPMENT_SLOTS:
		if not result.has(slot):
			result[slot] = {}
	return result

static func _normalize_skills(source) -> Array:
	var skills := []
	if not source is Array:
		return skills
	for value in source:
		if not value is Dictionary:
			continue
		var skill: Dictionary = value.duplicate(true)
		var skill_id := str(skill.get("skill_id", skill.get("id", "")))
		if skill_id.is_empty():
			continue
		skill["skill_id"] = skill_id
		skill["level"] = maxi(1, int(skill.get("level", 1)))
		skill["unlocked"] = bool(skill.get("unlocked", true))
		skill["metadata"] = _normalize_dictionary(skill.get("metadata", {}))
		skills.append(skill)
	return skills

static func _normalize_inventory(source) -> Dictionary:
	var inventory := _normalize_dictionary(source)
	inventory["columns"] = maxi(1, int(inventory.get("columns", DEFAULT_INVENTORY_COLUMNS)))
	inventory["rows"] = maxi(1, int(inventory.get("rows", DEFAULT_INVENTORY_ROWS)))
	var equipment := []
	if inventory.get("equipment", []) is Array:
		for value in inventory.get("equipment", []):
			if not value is Dictionary:
				continue
			var item: Dictionary = value.duplicate(true)
			var equipment_id := str(item.get("equipment_id", item.get("id", "")))
			if equipment_id.is_empty():
				continue
			item["equipment_id"] = equipment_id
			item["slot_index"] = maxi(0, int(item.get("slot_index", 0)))
			item["quantity"] = maxi(1, int(item.get("quantity", 1)))
			item["attributes"] = _normalize_dictionary(item.get("attributes", {}))
			item["metadata"] = _normalize_dictionary(item.get("metadata", {}))
			equipment.append(item)
	inventory["equipment"] = equipment
	return inventory

static func _normalize_global_effects(source) -> Array:
	var effects := []
	if not source is Array:
		return effects
	for value in source:
		if not value is Dictionary:
			continue
		var effect: Dictionary = value.duplicate(true)
		var effect_id := str(effect.get("effect_id", effect.get("id", "")))
		if effect_id.is_empty():
			continue
		effect["effect_id"] = effect_id
		effect["stacks"] = maxi(1, int(effect.get("stacks", 1)))
		effect["state"] = _normalize_dictionary(effect.get("state", {}))
		effect["metadata"] = _normalize_dictionary(effect.get("metadata", {}))
		effects.append(effect)
	return effects

static func _normalize_dictionary(value) -> Dictionary:
	return value.duplicate(true) if value is Dictionary else {}
