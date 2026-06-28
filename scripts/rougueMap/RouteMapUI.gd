extends Control
class_name RouteMapUI

# 路线地图绘制控件，同时负责把节点业务接入存档、战斗、遗物、英雄和装备数据。
const NODE_RADIUS := 28.0
const CURRENT_NODE_RADIUS := 40.0
const FONT_SIZE := 14
const BATTLE_SCENE_PATH := "res://scenes/LevelChallengeSystem/BattleLevel.tscn"
const HERO_CONFIG_PATH := "res://assets/JsonData/HeroSystem/heroes.json"
const EQUIPMENT_CONFIG_PATH := "res://assets/JsonData/CombatSystem/equipment.json"
const GLOBAL_EFFECT_CONFIG_PATH := "res://assets/JsonData/GlobalEffectSystem/global_effects.json"
const LEVEL_CONFIG_PATH := "res://assets/JsonData/LevelChallengeSystem/levels.json"
const EVENT_LEAVE_RELIC_ID := "sealed_standard_seed"
const EVENT_DEFINITIONS := [
	{
		"id": "recruit_hero",
		"handler": "_event_recruit_hero",
		"conditions": [
			{"stat": "hero_count", "op": "lt", "value": 5}
		]
	},
	{
		"id": "rare_weapon",
		"handler": "_event_rare_weapon",
		"conditions": [
			{"stat": "equipment_count", "op": "lt", "value": 20}
		]
	},
	{
		"id": "hero_leaves_for_relic",
		"handler": "_event_hero_leaves_for_relic",
		"conditions": [
			{"stat": "hero_count", "op": "gt", "value": 1}
		]
	}
]

@export var map_manager: RoguelikeMap
@export var node_count := 15

var _generator: MapGenerator = MapGenerator.new()
var _node_rects: Dictionary = {}
var _font: Font
var _rng := RandomNumberGenerator.new()
var _suppress_map_save := false
var _input_locked := false
var _modal_layer: CanvasLayer
var _modal_overlay: ColorRect
var _restart_button: Button

var _hero_defs: Array = []
var _equipment_defs: Array = []
var _global_effect_defs: Array = []
var _level_defs: Array = []

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	_rng.randomize()
	_font = get_theme_default_font()
	if not _font:
		_font = ThemeDB.fallback_font
	if not _font:
		_font = SystemFont.new()

	_load_config_data()
	_setup_modal_layer()
	_setup_restart_button()

	map_manager = RoguelikeMap.new()
	add_child(map_manager)
	map_manager.map_updated.connect(_on_map_updated)
	map_manager.reached_end.connect(_on_reached_end)
	map_manager.combat_event.connect(_on_combat_event)
	map_manager.rest_event.connect(_on_rest_event)
	map_manager.event_triggered.connect(_on_event_triggered)
	map_manager.treasure_event.connect(_on_treasure_event)

	_load_or_generate_map()
	_consume_pending_route_results()

func _load_config_data() -> void:
	_hero_defs = _load_json_array(HERO_CONFIG_PATH)
	_equipment_defs = _load_json_array(EQUIPMENT_CONFIG_PATH)
	_global_effect_defs = _load_json_array(GLOBAL_EFFECT_CONFIG_PATH)
	_level_defs = _load_json_array(LEVEL_CONFIG_PATH)

func _load_json_array(path: String) -> Array:
	if not FileAccess.file_exists(path):
		push_warning("[RouteMapUI] Config not found: %s" % path)
		return []
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_warning("[RouteMapUI] Cannot open config: %s" % path)
		return []
	var parsed = JSON.parse_string(file.get_as_text())
	return parsed if parsed is Array else []

func _load_or_generate_map() -> void:
	_ensure_save()
	var state := _get_route_state()
	var saved_map: Dictionary = state.get("map_data", {})
	_suppress_map_save = true
	if _saved_map_uses_current_edge_rules(saved_map) and map_manager.restore_from_save_data(saved_map):
		_suppress_map_save = false
		queue_redraw()
		return
	_generate_new_map()
	_suppress_map_save = false
	_save_route_state()

func _generate_new_map() -> void:
	var map_data := _generator.generate_random_map("random_%d" % Time.get_unix_time_from_system(), node_count)
	map_manager.init_map(map_data)

func _on_map_updated() -> void:
	_node_rects.clear()
	queue_redraw()
	if not _suppress_map_save:
		_save_route_state()

func _on_reached_end() -> void:
	_show_message("路线完成", "已到达终点，将生成新的随机地图。", Callable(self, "_reset_route_after_end"))

func _setup_restart_button() -> void:
	_restart_button = Button.new()
	_restart_button.text = "重新开始"
	_restart_button.tooltip_text = "创建一个只有随机英雄、主基地和空资源的新存档"
	_restart_button.custom_minimum_size = Vector2(118.0, 38.0)
	_restart_button.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_restart_button.offset_left = -136.0
	_restart_button.offset_top = 14.0
	_restart_button.offset_right = -16.0
	_restart_button.offset_bottom = 52.0
	_restart_button.pressed.connect(_on_restart_pressed)
	add_child(_restart_button)

func _on_restart_pressed() -> void:
	if _input_locked:
		return
	_create_random_restart_save()

func _on_combat_event(event_data: Dictionary) -> void:
	var level_id := _pick_random_level_id()
	var node := map_manager.get_current_node()
	var state := _get_route_state()
	state["pending_battle"] = {
		"node_id": map_manager.current_node_id,
		"node_type": node.node_type if node != null else NodeType.COMBAT,
		"is_elite": bool(event_data.get("is_elite", false)),
		"level_id": level_id,
		"auto_start": true,
		"started_at_unix": int(Time.get_unix_time_from_system())
	}
	state["map_data"] = map_manager.to_save_data()
	_set_route_state(state)
	get_tree().change_scene_to_file(BATTLE_SCENE_PATH)

func _on_rest_event(_event_data: Dictionary) -> void:
	_restore_party_and_core_health()
	_mark_current_node_completed()
	_save_route_state()
	_show_message("恢复点", "所有英雄和主基地生命值已恢复。")

func _on_treasure_event(event_data: Dictionary) -> void:
	var count := maxi(1, int(event_data.get("candidate_count", 3)))
	var candidates := _pick_global_effect_choices(count)
	if candidates.is_empty():
		_mark_current_node_completed()
		_save_route_state()
		_show_message("宝藏", "没有可获得的全局效果。")
		return
	var chosen: Dictionary = candidates[_rng.randi_range(0, candidates.size() - 1)]
	_grant_global_effect(str(chosen.get("id", "")))
	_mark_current_node_completed()
	_save_route_state()
	_show_message("宝藏", "获得全局效果：%s\n%s" % [
		str(chosen.get("relic_name", chosen.get("name", chosen.get("id", "")))),
		str(chosen.get("description", ""))
	])

func _on_event_triggered(_event_data: Dictionary) -> void:
	var event_definition := _pick_available_event_definition()
	if event_definition.is_empty():
		_mark_current_node_completed()
		_save_route_state()
		_show_message("事件", "当前没有满足触发条件的事件。")
		return
	var handler := Callable(self, str(event_definition.get("handler", "")))
	if handler.is_valid():
		handler.call()

func _consume_pending_route_results() -> void:
	var state := _get_route_state()
	var pending_reward: Dictionary = state.get("pending_reward", {})
	if not pending_reward.is_empty() and str(pending_reward.get("type", "")) == "elite_relic_choice":
		_show_relic_choice(
			"精英奖励",
			"选择 1 个全局效果。",
			Callable(self, "_complete_elite_relic_choice").bind(str(pending_reward.get("node_id", map_manager.current_node_id)))
		)
		return

	var battle_result: Dictionary = state.get("battle_result", {})
	if battle_result.is_empty():
		return
	state.erase("battle_result")
	if not bool(battle_result.get("failed", false)):
		_mark_node_completed(str(battle_result.get("node_id", map_manager.current_node_id)))
		_set_route_state(state)
		_save_route_state()
		return
	_set_route_state(state)
	_save_route_state()
	_show_message("战斗失败", "战斗已记录到存档。")

func _event_recruit_hero() -> void:
	var hero := _pick_recruitable_hero()
	if hero.is_empty():
		_mark_current_node_completed()
		_save_route_state()
		_show_message("事件", "没有可招募的英雄。")
		return
	var hero_name := str(hero.get("name", hero.get("id", "")))
	_show_choice_dialog("旅人入队", "遇到英雄「%s」，是否让其加入队伍？" % hero_name, [
		{"label": "加入", "callback": Callable(self, "_complete_recruit_hero").bind(hero)},
		{"label": "离开", "callback": Callable(self, "_complete_current_node")}
	])

func _event_rare_weapon() -> void:
	var weapons := _pick_rare_weapon_choices(3)
	if weapons.is_empty():
		_mark_current_node_completed()
		_save_route_state()
		_show_message("事件", "没有可获得的稀有武器。")
		return
	var choices := []
	for weapon in weapons:
		var item: Dictionary = weapon
		choices.append({
			"label": "%s  T%d" % [str(item.get("name", item.get("id", ""))), int(item.get("tier", 1))],
			"description": _equipment_description(item),
			"callback": Callable(self, "_complete_rare_weapon").bind(item)
		})
	_show_choice_dialog("稀有武器", "选择 1 把武器加入背包。", choices)

func _event_hero_leaves_for_relic() -> void:
	var heroes := _get_saved_heroes()
	if heroes.is_empty():
		_grant_global_effect(EVENT_LEAVE_RELIC_ID)
		_mark_current_node_completed()
		_save_route_state()
		_show_message("事件", "队伍中没有英雄离开，获得全局效果：%s" % _global_effect_name(EVENT_LEAVE_RELIC_ID))
		return
	var choices := []
	for hero in heroes:
		var item: Dictionary = hero
		choices.append({
			"label": _saved_hero_name(item),
			"description": "该英雄离开队伍，获得「%s」。" % _global_effect_name(EVENT_LEAVE_RELIC_ID),
			"callback": Callable(self, "_complete_hero_leave_for_relic").bind(str(item.get("instance_id", "")))
		})
	_show_choice_dialog("离队契约", "选择 1 名英雄离开，换取一个特定全局效果。", choices)

func _pick_available_event_definition() -> Dictionary:
	var context := _build_event_condition_context()
	var available := []
	for event_definition in EVENT_DEFINITIONS:
		if event_definition is Dictionary and _conditions_pass(event_definition.get("conditions", []), context):
			available.append(event_definition)
	if available.is_empty():
		return {}
	return available[_rng.randi_range(0, available.size() - 1)].duplicate(true)

func _build_event_condition_context() -> Dictionary:
	return {
		"hero_count": _get_saved_heroes().size(),
		"equipment_count": _get_saved_inventory_equipment_count(),
		"global_effect_count": _get_owned_effect_ids().size()
	}

func _conditions_pass(conditions: Array, context: Dictionary) -> bool:
	for condition in conditions:
		if condition is Dictionary and not _condition_pass(condition, context):
			return false
	return true

func _condition_pass(condition: Dictionary, context: Dictionary) -> bool:
	if condition.has("all"):
		return _conditions_pass(condition.get("all", []), context)
	if condition.has("any"):
		for child in condition.get("any", []):
			if child is Dictionary and _condition_pass(child, context):
				return true
		return false
	if condition.has("not"):
		var negated = condition.get("not")
		return not (negated is Dictionary and _condition_pass(negated, context))

	var stat := str(condition.get("stat", ""))
	if stat.is_empty() or not context.has(stat):
		return false
	var actual = context.get(stat)
	var expected = condition.get("value")
	var op := str(condition.get("op", "eq"))
	match op:
		"eq":
			return actual == expected
		"neq":
			return actual != expected
		"lt":
			return float(actual) < float(expected)
		"lte":
			return float(actual) <= float(expected)
		"gt":
			return float(actual) > float(expected)
		"gte":
			return float(actual) >= float(expected)
		"between":
			return expected is Array and expected.size() >= 2 and float(actual) >= float(expected[0]) and float(actual) <= float(expected[1])
		"in":
			return expected is Array and expected.has(actual)
	return false

func _reset_route_after_end() -> void:
	var state := _get_route_state()
	state.clear()
	_set_route_state(state)
	_generate_new_map()
	_save_route_state()

func _create_random_restart_save() -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("create_new_save"):
		_show_message("重新开始", "SaveGameManager 未加载。")
		return
	if _hero_defs.is_empty():
		_show_message("重新开始", "没有可用英雄配置。")
		return

	var hero_def: Dictionary = _hero_defs[_rng.randi_range(0, _hero_defs.size() - 1)].duplicate(true)
	var hero_name := str(hero_def.get("name", hero_def.get("id", "Hero")))
	var slot_id := "run_%d" % Time.get_ticks_usec()
	save_manager.create_new_save(slot_id, "随机地图 %s" % Time.get_datetime_string_from_system(false, true))

	var data: Dictionary = save_manager.current_save_data.duplicate(true)
	var max_health := float(hero_def.get("health", 1.0))
	data["campaign"] = {
		"level_id": "",
		"cleared_levels": [],
		"failed_levels": []
	}
	data["player"] = {
		"profile": {
			"gold": 0,
			"account_level": 1
		},
		"heroes": [_make_restart_save_hero(hero_def, max_health)],
		"inventory": {
			"columns": 8,
			"rows": 6,
			"equipment": []
		},
		"global_effects": [],
		"extensions": {}
	}
	data["run_state"] = {}
	save_manager.save_game(data, str(data.get("slot_id", slot_id)))

	_suppress_map_save = true
	_generate_new_map()
	_suppress_map_save = false
	var core_health := _get_default_core_health()
	save_manager.set_current_roguelike_map_state({
		"map_data": map_manager.to_save_data(),
		"completed_node_ids": [],
		"core_health": core_health,
		"core_max_health": core_health
	}, true)
	_show_message("重新开始", "已创建新存档。\n初始英雄：%s" % hero_name)

func _make_restart_save_hero(hero_def: Dictionary, max_health: float) -> Dictionary:
	var hero_id := str(hero_def.get("id", ""))
	return {
		"instance_id": "%s_%d" % [hero_id, Time.get_ticks_usec()],
		"hero_type_id": hero_id,
		"level": 1,
		"experience": 0,
		"attributes": {
			"health": max_health,
			"attack_damage": float(hero_def.get("attack_damage", 0.0)),
			"attack_range": float(hero_def.get("attack_range", 0.0)),
			"attack_speed": float(hero_def.get("attack_speed", 1.0)),
			"move_speed": float(hero_def.get("move_speed", 0.0))
		},
		"equipment": {"weapon": {}, "armor": {}, "jewelry": {}},
		"skills": [],
		"metadata": {
			"current_health": max_health,
			"max_health": max_health,
			"respawn_remaining": 0.0,
			"is_respawning": false,
			"suppress_default_skills": true,
			"source": "restart"
		}
	}

func _get_default_core_health() -> float:
	if not _level_defs.is_empty() and _level_defs[0] is Dictionary:
		return float(_level_defs[0].get("core", {}).get("health", 1600.0))
	return 1600.0

func _complete_current_node() -> void:
	_mark_current_node_completed()
	_save_route_state()

func _complete_recruit_hero(hero: Dictionary) -> void:
	_add_hero_to_save(hero)
	_complete_current_node()

func _complete_rare_weapon(item: Dictionary) -> void:
	_add_equipment_to_inventory(item)
	_complete_current_node()

func _complete_hero_leave_for_relic(instance_id: String) -> void:
	_remove_hero_from_save(instance_id)
	_grant_global_effect(EVENT_LEAVE_RELIC_ID)
	_complete_current_node()

func _invoke_relic_choice(on_choice: Callable, effect_id: String) -> void:
	if on_choice.is_valid():
		on_choice.call(effect_id)

func _complete_elite_relic_choice(effect_id: String, node_id: String) -> void:
	_grant_global_effect(effect_id)
	var state := _get_route_state()
	state.erase("pending_reward")
	state.erase("battle_result")
	var completed: Array = state.get("completed_node_ids", [])
	if not completed.has(node_id):
		completed.append(node_id)
	state["completed_node_ids"] = completed
	_set_route_state(state)
	_save_route_state()

func _draw() -> void:
	if not map_manager:
		return
	_draw_edges()
	_draw_nodes()

func _draw_edges() -> void:
	for edge in map_manager.get_all_edges():
		var src = map_manager.nodes.get(edge.start_node_id)
		var dst = map_manager.nodes.get(edge.end_node_id)
		if not src or not dst:
			continue
		var color: Color
		var width: float
		if edge.get("is_traveled"):
			color = Color(0.18, 0.72, 1.0, 0.95)
			width = 5.0
		elif src.is_visited and dst.is_selectable:
			color = Color(0.36, 0.74, 1.0, 0.76)
			width = 3.0
		else:
			color = Color(0.48, 0.50, 0.54, 0.54)
			width = 1.5
		draw_line(src.position, dst.position, color, width, true)

func _draw_nodes() -> void:
	for node in map_manager.get_all_nodes():
		var pos := node.position
		var base_color := node.get_display_color()
		var fill_color: Color
		var border_color: Color
		var border_width := 2.0
		var radius := NODE_RADIUS
		if node.is_current:
			radius = CURRENT_NODE_RADIUS
			fill_color = Color.RED
			border_color = Color.WHITE
			border_width = 5.0
		elif node.is_selectable:
			fill_color = base_color.darkened(0.3)
			border_color = Color(0.3, 0.7, 1.0)
			border_width = 2.5
		elif node.is_visited:
			fill_color = base_color.darkened(0.5)
			border_color = base_color.darkened(0.3)
		else:
			fill_color = Color(0.2, 0.2, 0.2)
			border_color = Color(0.15, 0.15, 0.15)

		draw_circle(pos, radius, fill_color)
		draw_arc(pos, radius, 0, TAU, 32, border_color, border_width, true)

		var label := node.get_display_name()
		if _font:
			draw_string(_font, pos + Vector2(-FONT_SIZE * 0.9, FONT_SIZE * 0.35), label, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, Color.WHITE)

		_node_rects[node.id] = Rect2(pos - Vector2(radius, radius), Vector2(radius * 2, radius * 2))

func _get_node_id_at_position(local_position: Vector2) -> String:
	if not map_manager:
		return ""
	for node in map_manager.get_all_nodes():
		var radius := CURRENT_NODE_RADIUS if node.is_current else NODE_RADIUS
		if local_position.distance_to(node.position) <= radius:
			return node.id
	return ""

func _try_move_by_click(local_position: Vector2) -> void:
	if _input_locked or not map_manager:
		return
	var node_id := _get_node_id_at_position(local_position)
	if node_id.is_empty():
		return
	if map_manager.move_to_node(node_id):
		accept_event()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_try_move_by_click(event.position)

func _input(event: InputEvent) -> void:
	if _input_locked:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_try_move_by_click(get_local_mouse_position())
	if event is InputEventKey and event.keycode == KEY_R and event.pressed:
		_generate_new_map()
		_save_route_state()

func _setup_modal_layer() -> void:
	_modal_layer = CanvasLayer.new()
	_modal_layer.name = "RouteMapModalLayer"
	add_child(_modal_layer)
	_modal_overlay = ColorRect.new()
	_modal_overlay.color = Color(0.0, 0.0, 0.0, 0.58)
	_modal_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_modal_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_overlay.visible = false
	_modal_layer.add_child(_modal_overlay)

func _show_message(title: String, body: String, on_close: Callable = Callable()) -> void:
	_show_choice_dialog(title, body, [{"label": "确定", "callback": on_close}])

func _show_relic_choice(title: String, body: String, on_choice: Callable) -> void:
	var relics := _pick_global_effect_choices(3)
	var choices := []
	for relic in relics:
		var item: Dictionary = relic
		choices.append({
			"label": str(item.get("relic_name", item.get("name", item.get("id", "")))),
			"description": str(item.get("description", "")),
			"callback": Callable(self, "_invoke_relic_choice").bind(on_choice, str(item.get("id", "")))
		})
	if choices.is_empty():
		choices.append({"label": "跳过", "callback": Callable()})
	_show_choice_dialog(title, body, choices)

func _show_choice_dialog(title: String, body: String, choices: Array) -> void:
	_input_locked = true
	_modal_overlay.visible = true
	for child in _modal_overlay.get_children():
		_modal_overlay.remove_child(child)
		child.queue_free()

	var panel := ColorRect.new()
	panel.color = Color(0.035, 0.04, 0.052, 0.97)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -390.0
	panel.offset_top = -210.0
	panel.offset_right = 390.0
	panel.offset_bottom = 210.0
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_overlay.add_child(panel)

	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 14)
	layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layout.offset_left = 22.0
	layout.offset_top = 18.0
	layout.offset_right = -22.0
	layout.offset_bottom = -18.0
	panel.add_child(layout)

	var title_label := Label.new()
	title_label.text = title
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_label.add_theme_font_size_override("font_size", 26)
	layout.add_child(title_label)

	var body_label := Label.new()
	body_label.text = body
	body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body_label.add_theme_font_size_override("font_size", 16)
	body_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(body_label)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	layout.add_child(row)

	for choice in choices:
		if not choice is Dictionary:
			continue
		var button := Button.new()
		button.custom_minimum_size = Vector2(210.0, 76.0)
		button.text = "%s%s" % [
			str(choice.get("label", "选择")),
			("\n%s" % str(choice.get("description", ""))) if not str(choice.get("description", "")).is_empty() else ""
		]
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.pressed.connect(func() -> void:
			var callback: Callable = choice.get("callback", Callable())
			_close_modal()
			if callback.is_valid():
				callback.call()
		)
		row.add_child(button)

func _close_modal() -> void:
	for child in _modal_overlay.get_children():
		_modal_overlay.remove_child(child)
		child.queue_free()
	_modal_overlay.visible = false
	_input_locked = false

func _ensure_save() -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or not save_manager.has_method("has_current_save"):
		return
	if save_manager.has_current_save():
		return
	if save_manager.has_method("create_new_save"):
		save_manager.create_new_save("autosave", "自动存档")

func _get_route_state() -> Dictionary:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager != null and save_manager.has_method("get_current_roguelike_map_state"):
		return save_manager.get_current_roguelike_map_state()
	return {}

func _saved_map_uses_current_edge_rules(saved_map: Dictionary) -> bool:
	if saved_map.is_empty() or not saved_map.get("nodes", []) is Array:
		return false
	for node_data in saved_map.get("nodes", []):
		if not node_data is Dictionary:
			return false
		var node_type := int(node_data.get("node_type", NodeType.COMBAT))
		if node_type == NodeType.END:
			continue
		var next_ids: Array = node_data.get("next_node_ids", [])
		if next_ids.size() < 1 or next_ids.size() > 2:
			return false
	return true

func _set_route_state(state: Dictionary) -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager != null and save_manager.has_method("set_current_roguelike_map_state"):
		save_manager.set_current_roguelike_map_state(state, true)

func _save_route_state() -> void:
	var state := _get_route_state()
	if map_manager:
		state["map_data"] = map_manager.to_save_data()
	if not state.has("completed_node_ids"):
		state["completed_node_ids"] = []
	_set_route_state(state)

func _mark_current_node_completed() -> void:
	_mark_node_completed(map_manager.current_node_id if map_manager else "")

func _mark_node_completed(node_id: String) -> void:
	if node_id.is_empty():
		return
	var state := _get_route_state()
	var completed: Array = state.get("completed_node_ids", [])
	if not completed.has(node_id):
		completed.append(node_id)
	state["completed_node_ids"] = completed
	_set_route_state(state)

func _pick_random_level_id() -> String:
	if _level_defs.is_empty():
		return "survival_01"
	var level: Dictionary = _level_defs[_rng.randi_range(0, _level_defs.size() - 1)]
	return str(level.get("id", "survival_01"))

func _pick_global_effect_choices(count: int) -> Array:
	var owned := _get_owned_effect_ids()
	var candidates := []
	for effect in _global_effect_defs:
		if not effect is Dictionary:
			continue
		var effect_id := str(effect.get("id", ""))
		if effect_id.is_empty() or owned.has(effect_id) or not bool(effect.get("selectable", true)):
			continue
		candidates.append(effect)
	if candidates.is_empty():
		for effect in _global_effect_defs:
			if effect is Dictionary and not str(effect.get("id", "")).is_empty():
				candidates.append(effect)
	return _pick_unique(candidates, count)

func _pick_recruitable_hero() -> Dictionary:
	var owned := {}
	for hero in _get_saved_heroes():
		owned[str(hero.get("hero_type_id", ""))] = true
	var candidates := []
	for hero in _hero_defs:
		if hero is Dictionary and not owned.has(str(hero.get("id", ""))):
			candidates.append(hero)
	if candidates.is_empty():
		candidates = _hero_defs.duplicate(true)
	if candidates.is_empty():
		return {}
	return candidates[_rng.randi_range(0, candidates.size() - 1)].duplicate(true)

func _pick_rare_weapon_choices(count: int) -> Array:
	var candidates := []
	for item in _equipment_defs:
		if not item is Dictionary:
			continue
		if str(item.get("slot", "")) == "weapon" and int(item.get("tier", 1)) >= 2 and bool(item.get("drop_enabled", true)):
			candidates.append(item)
	return _pick_unique(candidates, count)

func _pick_unique(source: Array, count: int) -> Array:
	var pool := source.duplicate(true)
	var result := []
	while not pool.is_empty() and result.size() < count:
		var index := _rng.randi_range(0, pool.size() - 1)
		result.append(pool[index])
		pool.remove_at(index)
	return result

func _get_owned_effect_ids() -> Array:
	var ids := []
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager != null and save_manager.has_method("get_current_global_effect_ids"):
		for effect_id in save_manager.get_current_global_effect_ids():
			ids.append(str(effect_id))
	return ids

func _grant_global_effect(effect_id: String) -> void:
	if effect_id.is_empty():
		return
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or save_manager.current_save_data.is_empty():
		return
	var data: Dictionary = save_manager.current_save_data.duplicate(true)
	var player: Dictionary = data.get("player", {})
	var effects: Array = player.get("global_effects", [])
	for effect in effects:
		if effect is Dictionary and str(effect.get("effect_id", effect.get("id", ""))) == effect_id:
			effect["stacks"] = int(effect.get("stacks", 1)) + 1
			save_manager.save_game(data, str(data.get("slot_id", "")))
			return
	effects.append({"effect_id": effect_id, "stacks": 1, "state": {}, "metadata": {"source": "roguelike_map"}})
	player["global_effects"] = effects
	data["player"] = player
	save_manager.save_game(data, str(data.get("slot_id", "")))

func _restore_party_and_core_health() -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or save_manager.current_save_data.is_empty():
		return
	var data: Dictionary = save_manager.current_save_data.duplicate(true)
	var player: Dictionary = data.get("player", {})
	var heroes: Array = player.get("heroes", [])
	for hero in heroes:
		if not hero is Dictionary:
			continue
		var metadata: Dictionary = hero.get("metadata", {})
		var max_health := float(metadata.get("max_health", hero.get("attributes", {}).get("health", 1.0)))
		metadata["current_health"] = max_health
		metadata["max_health"] = max_health
		metadata["respawn_remaining"] = 0.0
		metadata["is_respawning"] = false
		hero["metadata"] = metadata
	player["heroes"] = heroes
	data["player"] = player
	save_manager.current_save_data = data
	var state := _get_route_state()
	state["core_health"] = float(state.get("core_max_health", 1600.0))
	state["core_max_health"] = float(state.get("core_max_health", 1600.0))
	save_manager.set_current_roguelike_map_state(state, true)

func _add_hero_to_save(hero_def: Dictionary) -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or save_manager.current_save_data.is_empty():
		return
	var data: Dictionary = save_manager.current_save_data.duplicate(true)
	var player: Dictionary = data.get("player", {})
	var heroes: Array = player.get("heroes", [])
	var hero_id := str(hero_def.get("id", ""))
	var max_health := float(hero_def.get("health", 1.0))
	heroes.append({
		"instance_id": "%s_%d" % [hero_id, Time.get_ticks_usec()],
		"hero_type_id": hero_id,
		"level": 1,
		"experience": 0,
		"attributes": {
			"health": max_health,
			"attack_damage": float(hero_def.get("attack_damage", 0.0)),
			"attack_range": float(hero_def.get("attack_range", 0.0)),
			"attack_speed": float(hero_def.get("attack_speed", 1.0)),
			"move_speed": float(hero_def.get("move_speed", 0.0))
		},
		"equipment": {"weapon": {}, "armor": {}, "jewelry": {}},
		"skills": _make_saved_skills(hero_def),
		"metadata": {"current_health": max_health, "max_health": max_health, "source": "roguelike_event"}
	})
	player["heroes"] = heroes
	data["player"] = player
	save_manager.save_game(data, str(data.get("slot_id", "")))

func _make_saved_skills(hero_def: Dictionary) -> Array:
	var result := []
	for skill_id in hero_def.get("skill_ids", []) + hero_def.get("passive_skill_ids", []):
		result.append({"skill_id": str(skill_id), "level": 1, "unlocked": true, "metadata": {}})
	return result

func _remove_hero_from_save(instance_id: String) -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or save_manager.current_save_data.is_empty():
		return
	var data: Dictionary = save_manager.current_save_data.duplicate(true)
	var player: Dictionary = data.get("player", {})
	var heroes: Array = player.get("heroes", [])
	for i in range(heroes.size() - 1, -1, -1):
		if heroes[i] is Dictionary and str(heroes[i].get("instance_id", "")) == instance_id:
			heroes.remove_at(i)
			break
	player["heroes"] = heroes
	data["player"] = player
	save_manager.save_game(data, str(data.get("slot_id", "")))

func _add_equipment_to_inventory(item_def: Dictionary) -> void:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or save_manager.current_save_data.is_empty():
		return
	var data: Dictionary = save_manager.current_save_data.duplicate(true)
	var player: Dictionary = data.get("player", {})
	var inventory: Dictionary = player.get("inventory", {"columns": 8, "rows": 6, "equipment": []})
	var equipment: Array = inventory.get("equipment", [])
	var capacity := int(inventory.get("columns", 8)) * int(inventory.get("rows", 6))
	var used := {}
	for item in equipment:
		if item is Dictionary:
			used[int(item.get("slot_index", 0))] = true
	var slot_index := -1
	for i in range(capacity):
		if not used.has(i):
			slot_index = i
			break
	if slot_index < 0:
		inventory["rows"] = int(inventory.get("rows", 6)) + 1
		slot_index = capacity
	var stored := item_def.duplicate(true)
	stored["id"] = str(stored.get("id", ""))
	stored["equipment_id"] = str(stored.get("equipment_id", stored.get("id", "")))
	stored["instance_id"] = "%s_%d" % [stored.get("equipment_id", "weapon"), Time.get_ticks_usec()]
	stored["slot_index"] = slot_index
	stored["quantity"] = 1
	stored["attributes"] = {
		"flat_modifiers": stored.get("flat_modifiers", {}),
		"multiplier_modifiers": stored.get("multiplier_modifiers", {})
	}
	stored["metadata"] = {"source": "roguelike_event"}
	equipment.append(stored)
	inventory["equipment"] = equipment
	player["inventory"] = inventory
	data["player"] = player
	save_manager.save_game(data, str(data.get("slot_id", "")))

func _get_saved_heroes() -> Array:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or save_manager.current_save_data.is_empty():
		return []
	return save_manager.current_save_data.get("player", {}).get("heroes", []).duplicate(true)

func _get_saved_inventory_equipment_count() -> int:
	var save_manager := get_node_or_null("/root/SaveGameManager")
	if save_manager == null or save_manager.current_save_data.is_empty():
		return 0
	var equipment: Array = save_manager.current_save_data.get("player", {}).get("inventory", {}).get("equipment", [])
	return equipment.size()

func _saved_hero_name(hero: Dictionary) -> String:
	var hero_type_id := str(hero.get("hero_type_id", ""))
	for hero_def in _hero_defs:
		if hero_def is Dictionary and str(hero_def.get("id", "")) == hero_type_id:
			return str(hero_def.get("name", hero_type_id))
	return hero_type_id

func _global_effect_name(effect_id: String) -> String:
	for effect in _global_effect_defs:
		if effect is Dictionary and str(effect.get("id", "")) == effect_id:
			return str(effect.get("relic_name", effect.get("name", effect_id)))
	return effect_id

func _equipment_description(item: Dictionary) -> String:
	var parts := []
	for key in item.get("flat_modifiers", {}).keys():
		parts.append("%s +%s" % [str(key), str(item.get("flat_modifiers", {})[key])])
	for key in item.get("multiplier_modifiers", {}).keys():
		parts.append("%s x%s" % [str(key), str(item.get("multiplier_modifiers", {})[key])])
	return "；".join(parts)
