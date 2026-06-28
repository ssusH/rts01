extends RefCounted
class_name HeroSkillRuntime

signal skill_equipped(hero_index: int, skill_id: String)
signal skill_unequipped(hero_index: int, skill_id: String)
signal skill_upgraded(hero_index: int, skill_id: String, level: int)
signal active_cooldowns_reduced(hero_index: int, seconds: float)
signal hero_attack_started(hero_index: int, skill_id: String)

const BEHAVIOR_RUNNER_SCRIPT := preload("res://scripts/CombatSystem/HeroSkillSystem/HeroSkillBehaviorRunner.gd")
const EFFECT_INSTANT := 0
const EFFECT_DPS := 1
const EFFECT_KIND_TAUNT := 1
const EFFECT_KIND_REMOVE_FLIGHT := 2
const EFFECT_KIND_ADD_FLIGHT := 3
const EFFECT_KIND_SILENCE := 4
const CATEGORY_BASIC := "basic"
const CATEGORY_ACTIVE := "active"
const CATEGORY_PASSIVE := "passive"

var heroes: Array[Node2D] = []
var base_hero_configs: Array[Dictionary] = []
var effective_hero_configs: Array[Dictionary] = []
var combat_manager
var loadouts: Array = []
var runner = BEHAVIOR_RUNNER_SCRIPT.new()
var _last_kill_count: int = 0
var _temporary_modifiers: Array[Dictionary] = []
var _skip_cooldown_after_cast: Dictionary = {}

func setup(hero_nodes: Array[Node2D], configs: Array[Dictionary], manager) -> void:
	heroes = hero_nodes
	base_hero_configs = configs.duplicate(true)
	combat_manager = manager
	_temporary_modifiers.clear()
	_skip_cooldown_after_cast.clear()
	loadouts.clear()
	loadouts.resize(heroes.size())
	for hero_index in range(heroes.size()):
		loadouts[hero_index] = []
		var config := base_hero_configs[hero_index] if hero_index < base_hero_configs.size() else {}
		for skill in config.get("skills", []):
			equip_skill(hero_index, skill, false)
		for skill in config.get("passive_skills", []):
			equip_skill(hero_index, skill, false)
		if not _has_basic_skill(hero_index):
			equip_skill(hero_index, _default_basic_attack(config, hero_index), false)
	_rebuild_effective_configs()
	_last_kill_count = get_total_kill_count()

func update(delta: float) -> void:
	for hero_index in range(loadouts.size()):
		for skill in loadouts[hero_index]:
			skill["cooldown_remaining"] = maxf(0.0, float(skill.get("cooldown_remaining", 0.0)) - delta)
			skill["timer_remaining"] = maxf(0.0, float(skill.get("timer_remaining", 0.0)) - delta)
			_update_basic_attack(hero_index, skill)
			_update_timer_passive(hero_index, skill)
	var killed := get_total_kill_count()
	var kill_delta := maxi(0, killed - _last_kill_count)
	if kill_delta > 0:
		emit_passive_trigger("kill_count", kill_delta)
	_last_kill_count = killed
	_update_temporary_modifiers(delta)
	_rebuild_effective_configs()

func equip_skill(hero_index: int, definition: Dictionary, emit_signal: bool = true) -> bool:
	if hero_index < 0 or hero_index >= loadouts.size() or definition.is_empty():
		return false
	var skill := _make_runtime_skill(definition)
	var skill_id := str(skill.get("id", ""))
	if skill_id.is_empty():
		return false
	unequip_skill(hero_index, skill_id, false)
	if str(skill.get("category", CATEGORY_ACTIVE)) == CATEGORY_BASIC:
		for existing in loadouts[hero_index].duplicate():
			if str(existing.get("category", "")) == CATEGORY_BASIC:
				unequip_skill(hero_index, str(existing.get("id", "")), false)
	loadouts[hero_index].append(skill)
	_rebuild_effective_configs()
	if emit_signal:
		skill_equipped.emit(hero_index, skill_id)
	return true

func unequip_skill(hero_index: int, skill_id: String, emit_signal: bool = true) -> bool:
	if hero_index < 0 or hero_index >= loadouts.size():
		return false
	for i in range(loadouts[hero_index].size() - 1, -1, -1):
		if str(loadouts[hero_index][i].get("id", "")) != skill_id:
			continue
		loadouts[hero_index].remove_at(i)
		_rebuild_effective_configs()
		if emit_signal:
			skill_unequipped.emit(hero_index, skill_id)
		return true
	return false

func cast_active_skill(hero_index: int, active_slot: int, cast_position: Vector2) -> bool:
	if combat_manager and not combat_manager.is_hero_alive(hero_index):
		return false
	var skills := get_active_skills(hero_index)
	if active_slot < 0 or active_slot >= skills.size():
		return false
	var skill: Dictionary = skills[active_slot]
	if float(skill.get("cooldown_remaining", 0.0)) > 0.0:
		return false
	var energy_cost := get_skill_energy_cost(skill)
	if not _can_pay_energy(hero_index, energy_cost):
		return false
	if not _can_pay_action(hero_index, 1.0):
		return false
	if not runner.execute(self, hero_index, skill, {"cast_position": cast_position}):
		return false
	hero_attack_started.emit(hero_index, str(skill.get("id", "")))
	_pay_energy(hero_index, energy_cost)
	_pay_action(hero_index, 1.0)
	var cast_key := _cast_key(hero_index, skill)
	if _skip_cooldown_after_cast.has(cast_key):
		_skip_cooldown_after_cast.erase(cast_key)
		skill["cooldown_remaining"] = 0.0
	else:
		skill["cooldown_remaining"] = _resolved_skill_cooldown(hero_index, skill)
	return true

func get_equipped_skills(hero_index: int) -> Array:
	if hero_index < 0 or hero_index >= loadouts.size() or not loadouts[hero_index] is Array:
		return []
	return loadouts[hero_index]

func get_active_skills(hero_index: int) -> Array:
	var result := []
	for skill in get_equipped_skills(hero_index):
		if str(skill.get("category", "")) == CATEGORY_ACTIVE:
			result.append(skill)
	return result

func get_active_skill_cooldown(hero_index: int, active_slot: int = 0) -> float:
	var skills := get_active_skills(hero_index)
	return float(skills[active_slot].get("cooldown_remaining", 0.0)) if active_slot >= 0 and active_slot < skills.size() else 0.0

func get_active_skill_energy_cost(hero_index: int, active_slot: int = 0) -> float:
	var skills := get_active_skills(hero_index)
	return get_skill_energy_cost(skills[active_slot]) if active_slot >= 0 and active_slot < skills.size() else 0.0

func get_active_skill_time_stop_duration(hero_index: int, active_slot: int = 0) -> float:
	var skills := get_active_skills(hero_index)
	return get_skill_time_stop_duration(skills[active_slot]) if active_slot >= 0 and active_slot < skills.size() else 0.0

func get_skill_energy_cost(skill: Dictionary) -> float:
	if skill.has("energy_cost"):
		return maxf(0.0, float(skill.get("energy_cost", 0.0)))
	for cost in skill.get("costs", []):
		if not cost is Dictionary:
			continue
		if str(cost.get("type", "")) == "energy":
			return maxf(0.0, float(cost.get("amount", 0.0)))
	return 0.0

func get_skill_time_stop_duration(skill: Dictionary) -> float:
	return maxf(0.0, float(skill.get("time_stop_duration", 0.0)))

func get_skill_level(hero_index: int, skill_id: String) -> int:
	var skill := _find_skill(hero_index, skill_id)
	return int(skill.get("level", 0)) if not skill.is_empty() else 0

func get_skill_upgrade_candidates() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for hero_index in range(loadouts.size()):
		for skill in get_equipped_skills(hero_index):
			var preview := get_skill_upgrade_preview(hero_index, str(skill.get("id", "")))
			if not preview.is_empty():
				result.append(preview)
	return result

func get_skill_upgrade_preview(hero_index: int, skill_id: String) -> Dictionary:
	var skill := _find_skill(hero_index, skill_id)
	if skill.is_empty():
		return {}
	var level := int(skill.get("level", 1))
	var max_level := maxi(1, int(skill.get("max_level", 1)))
	if level >= max_level:
		return {}
	var next_level := level + 1
	var upgrade := _find_level_upgrade(skill, next_level)
	var hero_config := base_hero_configs[hero_index] if hero_index >= 0 and hero_index < base_hero_configs.size() else {}
	return {
		"hero_index": hero_index,
		"hero_name": str(hero_config.get("name", "Hero %d" % (hero_index + 1))),
		"skill_id": str(skill.get("id", skill_id)),
		"skill_name": str(skill.get("name", skill_id)),
		"category": str(skill.get("category", "")),
		"current_level": level,
		"next_level": next_level,
		"max_level": max_level,
		"description": str(upgrade.get("description", "提升技能效果"))
	}

func upgrade_skill(hero_index: int, skill_id: String) -> bool:
	var skill := _find_skill(hero_index, skill_id)
	if skill.is_empty():
		return false
	var level := int(skill.get("level", 1))
	if level >= maxi(1, int(skill.get("max_level", 1))):
		return false
	skill["level"] = level + 1
	_refresh_runtime_skill_level_effects(skill)
	_rebuild_effective_configs()
	skill_upgraded.emit(hero_index, skill_id, int(skill["level"]))
	return true

func get_skill_behavior_nodes(skill: Dictionary) -> Array:
	return skill.get("_resolved_behavior_nodes", skill.get("behavior_nodes", []))

func get_hero_position(hero_index: int) -> Vector2:
	return heroes[hero_index].global_position if hero_index >= 0 and hero_index < heroes.size() else Vector2.ZERO

func get_hero_node(hero_index: int) -> Node2D:
	return heroes[hero_index] if hero_index >= 0 and hero_index < heroes.size() else null

func find_nearest_enemy_position(center: Vector2, max_range: float):
	return combat_manager.find_nearest_monster_position(center, max_range) if combat_manager else null

func resolve_damage(hero_index: int, base_damage: float, scale: float = 1.0) -> float:
	var config := effective_hero_configs[hero_index] if hero_index >= 0 and hero_index < effective_hero_configs.size() else {}
	var damage := maxf(0.0, base_damage * scale * float(config.get("damage_multiplier", 1.0)))
	if randf() < clampf(float(config.get("critical_chance", 0.0)), 0.0, 1.0):
		damage *= maxf(1.0, float(config.get("critical_damage", 1.5)))
	return damage

func resolve_skill_damage(hero_index: int, skill: Dictionary, base_damage: float, node: Dictionary = {}, scale: float = 1.0) -> float:
	var level_offset := maxi(0, int(skill.get("level", 1)) - 1)
	var leveled_base := base_damage + float(skill.get("_level_damage_flat", 0.0))
	leveled_base += float(node.get("damage_per_level", 0.0)) * level_offset
	var leveled_scale := scale * float(skill.get("_level_damage_multiplier", 1.0))
	leveled_scale *= pow(float(node.get("damage_multiplier_per_level", 1.0)), level_offset)
	return resolve_damage(hero_index, leveled_base, leveled_scale)

func queue_skill_effect(effect: Dictionary) -> void:
	if combat_manager:
		combat_manager.queue_combat_effect_data(effect)

func queue_monster_status_effect(center: Vector2, radius: float, duration: float, effect_kind: int, target_hero_id: int = -1) -> void:
	if combat_manager:
		combat_manager.queue_monster_status_effect(center, radius, duration, effect_kind, target_hero_id)

func find_nearest_other_hero_index(source_hero_index: int, center: Vector2, max_range: float) -> int:
	var best := -1
	var best_distance := max_range * max_range
	for hero_index in range(heroes.size()):
		if hero_index == source_hero_index or (combat_manager and not combat_manager.is_hero_alive(hero_index)):
			continue
		var distance := center.distance_squared_to(get_hero_position(hero_index))
		if distance <= best_distance:
			best_distance = distance
			best = hero_index
	return best

func register_behavior_node_handler(node_type: String, handler: Callable) -> void:
	runner.register_node_handler(node_type, handler)

func emit_passive_trigger(trigger_type: String, amount: int = 1) -> void:
	if amount <= 0:
		return
	for hero_index in range(loadouts.size()):
		if combat_manager and not combat_manager.is_hero_alive(hero_index):
			continue
		for skill in get_equipped_skills(hero_index):
			if str(skill.get("category", "")) != CATEGORY_PASSIVE:
				continue
			var trigger: Dictionary = skill.get("trigger", {})
			if str(trigger.get("type", "")) != trigger_type:
				continue
			skill["trigger_progress"] = int(skill.get("trigger_progress", 0)) + amount
			var threshold := maxi(1, int(trigger.get("value", 1)))
			while int(skill["trigger_progress"]) >= threshold:
				skill["trigger_progress"] = int(skill["trigger_progress"]) - threshold
				runner.execute(self, hero_index, skill)

func reduce_active_cooldowns(source_hero_index: int, seconds: float, all_heroes: bool = false) -> void:
	if seconds <= 0.0:
		return
	var first := 0 if all_heroes else source_hero_index
	var last := loadouts.size() if all_heroes else source_hero_index + 1
	for hero_index in range(first, last):
		var changed := false
		for skill in get_active_skills(hero_index):
			skill["cooldown_remaining"] = maxf(0.0, float(skill.get("cooldown_remaining", 0.0)) - seconds)
			changed = true
		if changed:
			active_cooldowns_reduced.emit(hero_index, seconds)

func clear_active_cooldowns(source_hero_index: int, all_heroes: bool = false, current_skill_id: String = "", include_current_cast: bool = false) -> void:
	var first := 0 if all_heroes else source_hero_index
	var last := loadouts.size() if all_heroes else source_hero_index + 1
	for hero_index in range(first, last):
		for skill in get_active_skills(hero_index):
			skill["cooldown_remaining"] = 0.0
	if include_current_cast and not current_skill_id.is_empty():
		_skip_cooldown_after_cast[_cast_key(source_hero_index, {"id": current_skill_id})] = true

func add_temporary_modifier(hero_index: int, modifiers: Dictionary, duration: float) -> void:
	if hero_index < 0 or hero_index >= loadouts.size() or modifiers.is_empty() or duration <= 0.0:
		return
	_temporary_modifiers.append({
		"hero_index": hero_index,
		"modifiers": modifiers.duplicate(true),
		"remaining": duration
	})
	_rebuild_effective_configs()

func get_total_kill_count() -> int:
	return combat_manager.get_total_kill_count() if combat_manager else 0

func _update_basic_attack(hero_index: int, skill: Dictionary) -> void:
	if combat_manager and not combat_manager.is_hero_alive(hero_index):
		return
	if str(skill.get("category", "")) != CATEGORY_BASIC or float(skill.get("cooldown_remaining", 0.0)) > 0.0:
		return
	var did_attack := runner.execute(self, hero_index, skill)
	if did_attack:
		hero_attack_started.emit(hero_index, str(skill.get("id", "")))
	var config := effective_hero_configs[hero_index] if hero_index < effective_hero_configs.size() else {}
	var attack_speed := maxf(0.01, float(config.get("attack_speed", 1.0)))
	skill["cooldown_remaining"] = 1.0 / attack_speed if did_attack else 0.12

func _update_timer_passive(hero_index: int, skill: Dictionary) -> void:
	if combat_manager and not combat_manager.is_hero_alive(hero_index):
		return
	if str(skill.get("category", "")) != CATEGORY_PASSIVE:
		return
	var trigger: Dictionary = skill.get("trigger", {})
	if str(trigger.get("type", "")) != "timer" or float(skill.get("timer_remaining", 0.0)) > 0.0:
		return
	runner.execute(self, hero_index, skill)
	skill["timer_remaining"] = maxf(0.01, float(trigger.get("value", 1.0)))

func _rebuild_effective_configs() -> void:
	effective_hero_configs = base_hero_configs.duplicate(true)
	for hero_index in range(effective_hero_configs.size()):
		effective_hero_configs[hero_index]["damage_multiplier"] = float(effective_hero_configs[hero_index].get("damage_multiplier", 1.0))
	for source_index in range(loadouts.size()):
		for skill in get_equipped_skills(source_index):
			if str(skill.get("category", "")) != CATEGORY_PASSIVE:
				continue
			for node in _behavior_actions_for_passive_stats(skill):
				if str(node.get("type", "")) == "hero_aura":
					_apply_hero_aura(source_index, node)
	for item in _temporary_modifiers:
		_apply_stat_modifiers(int(item.get("hero_index", -1)), item.get("modifiers", {}))
	if combat_manager:
		combat_manager.apply_skill_hero_configs(effective_hero_configs)

func _apply_hero_aura(source_index: int, node: Dictionary) -> void:
	if combat_manager and not combat_manager.is_hero_alive(source_index):
		return
	var source := get_hero_position(source_index)
	var radius_sq := pow(float(node.get("radius", 180.0)), 2)
	for hero_index in range(effective_hero_configs.size()):
		if combat_manager and not combat_manager.is_hero_alive(hero_index):
			continue
		if hero_index == source_index and not bool(node.get("include_self", false)):
			continue
		if source.distance_squared_to(get_hero_position(hero_index)) > radius_sq:
			continue
		var config := effective_hero_configs[hero_index]
		config["attack_damage"] = float(config.get("attack_damage", 0.0)) + float(node.get("attack_damage_flat", 0.0))
		config["damage_multiplier"] = float(config.get("damage_multiplier", 1.0)) * float(node.get("damage_multiplier", 1.0))
		effective_hero_configs[hero_index] = config

func _apply_stat_modifiers(hero_index: int, modifiers: Dictionary) -> void:
	if hero_index < 0 or hero_index >= effective_hero_configs.size():
		return
	var config := effective_hero_configs[hero_index]
	for key in modifiers.keys():
		var modifier_name := str(key)
		if modifier_name.ends_with("_multiplier"):
			var stat_name := modifier_name.trim_suffix("_multiplier")
			config[stat_name] = float(config.get(stat_name, 0.0)) * float(modifiers[key])
		elif modifier_name.ends_with("_flat"):
			var stat_name := modifier_name.trim_suffix("_flat")
			config[stat_name] = float(config.get(stat_name, 0.0)) + float(modifiers[key])
		else:
			config[modifier_name] = float(config.get(modifier_name, 0.0)) + float(modifiers[key])
	effective_hero_configs[hero_index] = config

func _behavior_actions_for_passive_stats(skill: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for node in get_skill_behavior_nodes(skill):
		if not node is Dictionary:
			continue
		if node.has("type"):
			result.append(node)
			continue
		for list_key in ["success_actions", "failure_actions"]:
			for action in node.get(list_key, []):
				if not action is Dictionary:
					continue
				var params: Dictionary = action.get("params", {}).duplicate(true)
				params["type"] = str(action.get("name", ""))
				result.append(params)
	return result

func _update_temporary_modifiers(delta: float) -> void:
	for i in range(_temporary_modifiers.size() - 1, -1, -1):
		var item := _temporary_modifiers[i]
		item["remaining"] = float(item.get("remaining", 0.0)) - delta
		if float(item["remaining"]) <= 0.0:
			_temporary_modifiers.remove_at(i)
		else:
			_temporary_modifiers[i] = item

func _cast_key(hero_index: int, skill: Dictionary) -> String:
	return "%d:%s" % [hero_index, str(skill.get("id", ""))]

func _can_pay_energy(hero_index: int, amount: float) -> bool:
	if amount <= 0.0:
		return true
	return combat_manager and combat_manager.has_method("can_consume_hero_energy") and combat_manager.can_consume_hero_energy(hero_index, amount)

func _pay_energy(hero_index: int, amount: float) -> bool:
	if amount <= 0.0:
		return true
	return combat_manager and combat_manager.has_method("consume_hero_energy") and combat_manager.consume_hero_energy(hero_index, amount)

func _can_pay_action(hero_index: int, amount: float) -> bool:
	if amount <= 0.0:
		return true
	return combat_manager and combat_manager.has_method("can_consume_hero_action_point") and combat_manager.can_consume_hero_action_point(hero_index, amount)

func _pay_action(hero_index: int, amount: float) -> bool:
	if amount <= 0.0:
		return true
	return combat_manager and combat_manager.has_method("consume_hero_action_point") and combat_manager.consume_hero_action_point(hero_index, amount)

func _resolved_skill_cooldown(hero_index: int, skill: Dictionary) -> float:
	var config := effective_hero_configs[hero_index] if hero_index >= 0 and hero_index < effective_hero_configs.size() else {}
	var reduction := clampf(float(config.get("cooldown_reduction", 0.0)), 0.0, 0.9)
	return maxf(0.0, float(skill.get("resolved_cooldown", skill.get("cooldown", 0.0))) * (1.0 - reduction))

func _find_skill(hero_index: int, skill_id: String) -> Dictionary:
	for skill in get_equipped_skills(hero_index):
		if str(skill.get("id", "")) == skill_id:
			return skill
	return {}

func _has_basic_skill(hero_index: int) -> bool:
	for skill in get_equipped_skills(hero_index):
		if str(skill.get("category", "")) == CATEGORY_BASIC:
			return true
	return false

func _default_basic_attack(config: Dictionary, hero_index: int) -> Dictionary:
	var attack_range := float(config.get("attack_range", 120.0))
	var damage := float(config.get("attack_damage", 10.0))
	return {
		"id": "default_basic_attack_%d" % hero_index,
		"name": "普通攻击",
		"description": "由英雄基础属性自动生成的普通攻击。",
		"kind": 0,
		"category": CATEGORY_BASIC,
		"cast_mode": "targeted",
		"damage": damage,
		"cast_range": attack_range,
		"ai_priority": 0,
		"default_target_type": "current_enemy",
		"attack_speed": float(config.get("attack_speed", 1.0)),
		"behavior_nodes": [
			{
				"type": "select_nearest_enemy",
				"range": attack_range
			},
			{
				"type": "damage_circle",
				"center": "target",
				"radius": maxf(18.0, minf(42.0, attack_range * 0.18)),
				"damage": damage
			}
		],
		"max_level": 1,
		"level_upgrades": []
	}

func _find_level_upgrade(skill: Dictionary, target_level: int) -> Dictionary:
	for upgrade in skill.get("level_upgrades", []):
		if upgrade is Dictionary and int(upgrade.get("level", 0)) == target_level:
			return upgrade
	return {}

func _refresh_runtime_skill_level_effects(skill: Dictionary) -> void:
	var level := maxi(1, int(skill.get("level", 1)))
	var damage_multiplier := 1.0
	var damage_flat := 0.0
	var cooldown_multiplier := 1.0
	var resolved_nodes: Array = skill.get("behavior_nodes", []).duplicate(true)
	for upgrade in skill.get("level_upgrades", []):
		if not upgrade is Dictionary or int(upgrade.get("level", 0)) > level:
			continue
		damage_multiplier *= float(upgrade.get("damage_multiplier", 1.0))
		damage_flat += float(upgrade.get("damage_flat", 0.0))
		cooldown_multiplier *= float(upgrade.get("cooldown_multiplier", 1.0))
		for node in upgrade.get("additional_behavior_nodes", []):
			if node is Dictionary:
				resolved_nodes.append(node.duplicate(true))
	skill["_level_damage_multiplier"] = damage_multiplier
	skill["_level_damage_flat"] = damage_flat
	skill["resolved_cooldown"] = float(skill.get("cooldown", 0.0)) * cooldown_multiplier
	skill["_resolved_behavior_nodes"] = resolved_nodes

func _make_runtime_skill(definition: Dictionary) -> Dictionary:
	var skill := definition.duplicate(true)
	skill["id"] = str(skill.get("id", skill.get("name", "skill"))).to_snake_case()
	skill["category"] = str(skill.get("category", CATEGORY_ACTIVE))
	skill["ai_priority"] = int(skill.get("ai_priority", 0))
	skill["default_target_type"] = str(skill.get("default_target_type", "current_enemy"))
	if not skill.has("cast_range"):
		skill["cast_range"] = float(skill.get("attack_range", 0.0))
	skill["cooldown_remaining"] = 0.0
	skill["timer_remaining"] = float(skill.get("trigger", {}).get("value", 0.0))
	skill["trigger_progress"] = 0
	skill["level"] = clampi(int(skill.get("level", 1)), 1, maxi(1, int(skill.get("max_level", 1))))
	skill["max_level"] = maxi(1, int(skill.get("max_level", 1)))
	_refresh_runtime_skill_level_effects(skill)
	return skill
