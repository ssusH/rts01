extends RefCounted
class_name HeroCombatResolver

const SKILL_BASIC_ATTACK := 0
const SKILL_ACTIVE_AREA := 1
const SKILL_DAMAGE_ZONE := 2
const SKILL_PROJECTILE := 3
const SKILL_PASSIVE_STAT := 4

static func resolve_all(configs: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for config in configs:
		result.append(resolve(config))
	return result

static func resolve(config: Dictionary) -> Dictionary:
	var resolved := config.duplicate(true)
	var stats := {
		"health": float(resolved.get("health", 200.0)),
		"attack_damage": float(resolved.get("attack_damage", 10.0)),
		"attack_range": float(resolved.get("attack_range", 120.0)),
		"attack_speed": float(resolved.get("attack_speed", 1.0)),
		"move_speed": float(resolved.get("move_speed", 170.0)),
		"critical_chance": float(resolved.get("critical_chance", 0.0)),
		"critical_damage": float(resolved.get("critical_damage", 1.5)),
		"cooldown_reduction": float(resolved.get("cooldown_reduction", 0.0)),
		"armor": float(resolved.get("armor", 0.0)),
		"energy": float(resolved.get("energy", 100.0)),
		"energy_regen": float(resolved.get("energy_regen", 5.0)),
		"action_points": float(resolved.get("action_points", 1.0)),
		"action_regen": float(resolved.get("action_regen", 0.2)),
		"damage_bonus": float(resolved.get("damage_bonus", 0.0))
	}
	for passive in resolved.get("passive_skills", []):
		if int(passive.get("kind", -1)) == SKILL_PASSIVE_STAT:
			_apply_flat_modifiers(stats, passive.get("stat_modifiers", {}))
	for equipment in resolved.get("equipment", []):
		_apply_flat_modifiers(stats, equipment.get("flat_modifiers", {}))
		_apply_multiplier_modifiers(stats, equipment.get("multiplier_modifiers", {}))

	var basic := _find_skill(resolved.get("skills", []), SKILL_BASIC_ATTACK)
	if not basic.is_empty():
		stats["attack_damage"] = float(basic.get("damage", stats["attack_damage"]))
		stats["attack_range"] = float(basic.get("cast_range", stats["attack_range"]))
		stats["attack_speed"] = float(basic.get("attack_speed", stats["attack_speed"]))

	var active := _first_active_skill(resolved)
	resolved.merge(stats, true)
	resolved["attack_damage"] = float(resolved["attack_damage"]) * (1.0 + float(resolved.get("damage_bonus", 0.0)))
	resolved["active_skill"] = active
	resolved["ultimate_name"] = str(active.get("name", resolved.get("ultimate_name", "Ultimate")))
	resolved["ultimate_cooldown"] = float(active.get("cooldown", resolved.get("ultimate_cooldown", 10.0)))
	resolved["ultimate_damage"] = float(active.get("damage", resolved.get("ultimate_damage", 120.0)))
	resolved["ultimate_range"] = float(active.get("radius", resolved.get("ultimate_range", 180.0)))
	resolved["ultimate_cast_range"] = float(active.get("cast_range", resolved.get("attack_range", 120.0)))
	return resolved

static func _first_active_skill(config: Dictionary) -> Dictionary:
	for skill in config.get("skills", []):
		var kind := int(skill.get("kind", -1))
		if kind == SKILL_ACTIVE_AREA or kind == SKILL_DAMAGE_ZONE or kind == SKILL_PROJECTILE:
			return skill
	return {
		"name": str(config.get("ultimate_name", "Ultimate")),
		"kind": SKILL_ACTIVE_AREA,
		"cooldown": float(config.get("ultimate_cooldown", 10.0)),
		"damage": float(config.get("ultimate_damage", 120.0)),
		"cast_range": float(config.get("attack_range", 120.0)),
		"radius": float(config.get("ultimate_range", 180.0)),
		"duration": 0.0,
		"projectile_speed": 0.0
	}

static func _find_skill(skills: Array, kind: int) -> Dictionary:
	for skill in skills:
		if int(skill.get("kind", -1)) == kind:
			return skill
	return {}

static func _apply_flat_modifiers(stats: Dictionary, modifiers: Dictionary) -> void:
	for key in modifiers.keys():
		stats[key] = float(stats.get(key, 0.0)) + float(modifiers[key])

static func _apply_multiplier_modifiers(stats: Dictionary, modifiers: Dictionary) -> void:
	for key in modifiers.keys():
		stats[key] = float(stats.get(key, 0.0)) * float(modifiers[key])
