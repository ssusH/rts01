extends RefCounted
class_name GlobalEffectContext

var scene
var combat_manager
var squad_upgrade
var inventory_manager
var equipment_drop_system

func setup(refs: Dictionary) -> void:
	scene = refs.get("scene")
	combat_manager = refs.get("combat_manager")
	squad_upgrade = refs.get("squad_upgrade")
	inventory_manager = refs.get("inventory_manager")
	equipment_drop_system = refs.get("equipment_drop_system")

func refresh(refs: Dictionary) -> void:
	for key in refs.keys():
		match str(key):
			"scene":
				scene = refs[key]
			"combat_manager":
				combat_manager = refs[key]
			"squad_upgrade":
				squad_upgrade = refs[key]
			"inventory_manager":
				inventory_manager = refs[key]
			"equipment_drop_system":
				equipment_drop_system = refs[key]

func get_hero_count() -> int:
	if scene and scene.get("moving_targets") is Array:
		return scene.moving_targets.size()
	if combat_manager and combat_manager.get("heroes") is Array:
		return combat_manager.heroes.size()
	return 0

func get_hero_position(hero_index: int) -> Vector2:
	if scene and scene.get("moving_targets") is Array and hero_index >= 0 and hero_index < scene.moving_targets.size():
		var hero = scene.moving_targets[hero_index]
		if hero is Node2D and is_instance_valid(hero):
			return hero.global_position
	if combat_manager and combat_manager.has_method("get_hero_node"):
		var hero_node = combat_manager.get_hero_node(hero_index)
		if hero_node is Node2D and is_instance_valid(hero_node):
			return hero_node.global_position
	return Vector2.ZERO

func resolve_position(action: Dictionary, event_data: Dictionary) -> Vector2:
	match str(action.get("position", "event")):
		"hero":
			return get_hero_position(int(event_data.get("hero_index", action.get("hero_index", 0))))
		"core":
			if scene and scene.get("core_target") is Node2D and is_instance_valid(scene.core_target):
				return scene.core_target.global_position
			return Vector2.ZERO
		"fixed":
			var value = action.get("value", Vector2.ZERO)
			if value is Array and value.size() >= 2:
				return Vector2(float(value[0]), float(value[1]))
			return value if value is Vector2 else Vector2.ZERO
		_:
			var event_position = event_data.get("position")
			if event_position is Vector2:
				return event_position
			if event_data.has("hero_index"):
				return get_hero_position(int(event_data["hero_index"]))
	return Vector2.ZERO

func add_hero_modifier(hero_index: int, modifiers: Dictionary, source_id: String) -> void:
	if scene and scene.has_method("add_global_effect_hero_modifier"):
		scene.add_global_effect_hero_modifier(hero_index, modifiers, source_id)

func add_all_hero_modifiers(modifiers: Dictionary, source_id: String) -> void:
	var count := get_hero_count()
	for hero_index in range(count):
		add_hero_modifier(hero_index, modifiers, source_id)

func queue_combat_effect(effect: Dictionary) -> void:
	if combat_manager and combat_manager.has_method("queue_combat_effect_data"):
		combat_manager.queue_combat_effect_data(effect)

func queue_monster_status_effect(center: Vector2, radius: float, duration: float, effect_kind: int, target_hero_id: int = -1) -> void:
	if combat_manager and combat_manager.has_method("queue_monster_status_effect"):
		combat_manager.queue_monster_status_effect(center, radius, duration, effect_kind, target_hero_id)

func create_equipment_drop(position: Vector2, tier: int = 0) -> void:
	if scene and scene.has_method("create_equipment_drop"):
		scene.create_equipment_drop(position, tier)

func roll_equipment_drop(chance_multiplier: float, position: Vector2) -> void:
	if scene and scene.has_method("roll_equipment_drop"):
		scene.roll_equipment_drop(chance_multiplier, position)

func add_squad_experience(amount: int) -> void:
	if squad_upgrade and squad_upgrade.has_method("add_experience"):
		squad_upgrade.add_experience(amount)

func heal_hero(hero_index: int, amount: float) -> void:
	if combat_manager and combat_manager.has_method("heal_hero"):
		combat_manager.heal_hero(hero_index, amount)

func heal_all_heroes(amount: float, include_dead: bool = false) -> void:
	if combat_manager and combat_manager.has_method("heal_all_heroes"):
		combat_manager.heal_all_heroes(amount, include_dead)

func reduce_active_cooldowns(hero_index: int, seconds: float, all_heroes: bool = false) -> void:
	if combat_manager and combat_manager.has_method("reduce_hero_active_cooldowns"):
		combat_manager.reduce_hero_active_cooldowns(hero_index, seconds, all_heroes)

func upgrade_inventory_capacity(additional_rows: int = 1, additional_columns: int = 0) -> void:
	if inventory_manager and inventory_manager.has_method("upgrade_capacity"):
		inventory_manager.upgrade_capacity(additional_rows, additional_columns)

func show_feedback(hero_index: int, text: String) -> void:
	if scene and scene.has_method("_on_ultimate_feedback"):
		scene.call("_on_ultimate_feedback", hero_index, text)

