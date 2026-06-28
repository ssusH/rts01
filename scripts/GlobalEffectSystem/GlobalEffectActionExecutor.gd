extends RefCounted
class_name GlobalEffectActionExecutor

func execute_actions(manager, effect_id: String, actions: Array, event_data: Dictionary) -> void:
	for action in actions:
		if not action is Dictionary:
			continue
		_execute_action(manager, effect_id, action, event_data)

func _execute_action(manager, effect_id: String, action: Dictionary, event_data: Dictionary) -> void:
	var context = manager.context
	match str(action.get("type", "")):
		"add_hero_stat_modifier":
			var modifiers: Dictionary = action.get("modifiers", {})
			match str(action.get("target", "event_hero")):
				"all_heroes":
					context.add_all_hero_modifiers(modifiers, effect_id)
				_:
					context.add_hero_modifier(int(event_data.get("hero_index", action.get("hero_index", 0))), modifiers, effect_id)
		"queue_damage_effect":
			var center: Vector2 = context.resolve_position(action, event_data)
			context.queue_combat_effect({
				"center": center,
				"radius": float(action.get("radius", 100.0)),
				"damage": float(action.get("damage", 0.0)),
				"duration": float(action.get("duration", 0.0)),
				"mode": 1 if str(action.get("mode", "instant")) == "dps" else 0,
				"shape": str(action.get("shape", "circle")),
				"presentation": action.get("presentation", {})
			})
		"apply_monster_status":
			context.queue_monster_status_effect(
				context.resolve_position(action, event_data),
				float(action.get("radius", 120.0)),
				float(action.get("duration", 0.0)),
				int(action.get("effect_kind", 1)),
				int(event_data.get("hero_index", action.get("target_hero_id", -1)))
			)
		"grant_equipment":
			context.create_equipment_drop(context.resolve_position(action, event_data), int(action.get("tier", 0)))
		"roll_equipment_drop":
			context.roll_equipment_drop(float(action.get("chance_multiplier", 1.0)), context.resolve_position(action, event_data))
		"add_squad_experience":
			context.add_squad_experience(int(action.get("amount", 0)))
		"heal_hero":
			context.heal_hero(int(event_data.get("hero_index", action.get("hero_index", 0))), float(action.get("amount", 0.0)))
		"heal_all_heroes":
			context.heal_all_heroes(float(action.get("amount", 0.0)), bool(action.get("include_dead", false)))
		"reduce_active_cooldowns":
			context.reduce_active_cooldowns(
				int(event_data.get("hero_index", action.get("hero_index", 0))),
				float(action.get("seconds", 0.0)),
				bool(action.get("all_heroes", false))
			)
		"upgrade_inventory_capacity":
			context.upgrade_inventory_capacity(int(action.get("additional_rows", 1)), int(action.get("additional_columns", 0)))
		"grant_global_effect":
			manager.activate_effect(str(action.get("effect_id", "")))
		"floating_text":
			context.show_feedback(int(event_data.get("hero_index", action.get("hero_index", 0))), str(action.get("text", "")))
		_:
			push_warning("[GlobalEffectActionExecutor] Unknown action type: %s" % str(action.get("type", "")))
