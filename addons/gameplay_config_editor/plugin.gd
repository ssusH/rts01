@tool
extends EditorPlugin

const CONFIG_ROOT := "res://assets/JsonData"
const FILES := {
	"skills": "CombatSystem/skills.json",
	"equipment": "CombatSystem/equipment.json",
	"heroes": "HeroSystem/heroes.json",
	"monsters": "MonsterSystem/monsters.json",
	"levels": "LevelChallengeSystem/levels.json"
}
const SECTIONS := ["equipment", "heroes", "monsters", "levels"]
const SECTION_LABELS := {
	"skills": "战斗：技能",
	"equipment": "战斗：装备",
	"heroes": "英雄系统",
	"monsters": "怪物系统",
	"levels": "关卡与波次"
}
const SKILL_KINDS := [
	["普通攻击", 0],
	["范围主动技能", 1],
	["持续伤害区域", 2],
	["投射物", 3],
	["被动技能", 4]
]
const AI_STATE_MACHINES := [
	["基础战斗AI", "basic_combat"]
]
const MONSTER_TYPES := [
	["喽啰", "minion"],
	["精英怪", "elite"],
	["Boss", "boss"]
]
const AI_TARGET_TYPES := [
	["当前敌人", "current_enemy"],
	["最近敌人", "nearest_enemy"],
	["自身", "self"],
	["目标位置", "target_position"],
	["敌人脚下", "ground_at_enemy"]
]
const NODE_TYPES := [
	"select_nearest_enemy",
	"require_target",
	"damage_circle",
	"damage_rectangle",
	"projectile",
	"ground_damage_zone",
	"attached_damage_zone",
	"reduce_active_cooldowns",
	"temporary_stat_modifier",
	"clear_active_cooldowns",
	"hero_aura",
	"taunt_self",
	"taunt_selected_hero",
	"remove_flying",
	"add_flying",
	"spawn_monsters"
]

var _datasets: Dictionary = {}
var _dock: VBoxContainer
var _tabs: TabContainer
var _lists: Dictionary = {}
var _forms: Dictionary = {}
var _selected: Dictionary = {}
var _status_label: Label

func _enter_tree() -> void:
	_create_ui()
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _dock)
	_load_files()

func _exit_tree() -> void:
	if _dock:
		remove_control_from_docks(_dock)
		_dock.queue_free()

func _create_ui() -> void:
	_dock = VBoxContainer.new()
	_dock.name = "玩法配置"
	_dock.custom_minimum_size = Vector2(520.0, 680.0)
	_dock.add_theme_constant_override("separation", 8)

	var title := Label.new()
	title.text = "玩法配置编辑器"
	title.add_theme_font_size_override("font_size", 18)
	_dock.add_child(title)

	var root_label := Label.new()
	root_label.text = CONFIG_ROOT
	root_label.tooltip_text = "游戏运行时按系统读取此目录下的 JSON 文件"
	_dock.add_child(root_label)

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 6)
	_dock.add_child(toolbar)
	toolbar.add_child(_make_button("重新读取", _load_files))
	toolbar.add_child(_make_button("校验", _validate_current))
	toolbar.add_child(_make_button("保存全部", _save_files))

	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dock.add_child(_tabs)
	for section in SECTIONS:
		_create_section_tab(section)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dock.add_child(_status_label)

func _create_section_tab(section: String) -> void:
	var tab := VBoxContainer.new()
	tab.name = SECTION_LABELS[section]
	tab.add_theme_constant_override("separation", 6)
	_tabs.add_child(tab)

	var path_label := Label.new()
	path_label.text = FILES[section]
	path_label.add_theme_font_size_override("font_size", 12)
	tab.add_child(path_label)

	var item_list := ItemList.new()
	item_list.custom_minimum_size = Vector2(0.0, 130.0)
	item_list.item_selected.connect(_on_item_selected.bind(section))
	tab.add_child(item_list)
	_lists[section] = item_list

	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 6)
	tab.add_child(toolbar)
	toolbar.add_child(_make_button("新增", _add_item.bind(section)))
	toolbar.add_child(_make_button("复制", _duplicate_item.bind(section)))
	toolbar.add_child(_make_button("删除", _delete_item.bind(section)))

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab.add_child(scroll)

	var form := VBoxContainer.new()
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.add_theme_constant_override("separation", 7)
	scroll.add_child(form)
	_forms[section] = form
	_selected[section] = -1

func _load_files() -> void:
	var loaded := {}
	for section in SECTIONS:
		var path := _path_for(section)
		if not FileAccess.file_exists(path):
			_set_status("读取失败：缺少 %s" % path, true)
			return
		var file := FileAccess.open(path, FileAccess.READ)
		var parsed = JSON.parse_string(file.get_as_text()) if file else null
		if not parsed is Array:
			_set_status("读取失败：%s 的根节点必须是数组。" % path, true)
			return
		loaded[section] = parsed
	_datasets = loaded
	for section in SECTIONS:
		_refresh_section(section)
	_set_status("已按系统读取玩法配置文件。技能配置请使用独立的战斗技能配置编辑器。")

func _save_files() -> void:
	if not _validate_data():
		return
	for section in SECTIONS:
		var file := FileAccess.open(_path_for(section), FileAccess.WRITE)
		if file == null:
			_set_status("保存失败：无法写入 %s" % _path_for(section), true)
			return
		file.store_string(JSON.stringify(_datasets.get(section, []), "\t", false))
		file.close()
	get_editor_interface().get_resource_filesystem().scan_sources()
	_set_status("保存成功。重新运行游戏后生效。")

func _validate_current() -> void:
	if _validate_data():
		_set_status("校验通过。")

func _validate_data() -> bool:
	for section in SECTIONS:
		var ids := {}
		for item in _datasets.get(section, []):
			if not item is Dictionary or str(item.get("id", "")).is_empty():
				_set_status("校验失败：%s 中存在缺少 ID 的条目。" % SECTION_LABELS[section], true)
				return false
			if ids.has(str(item["id"])):
				_set_status("校验失败：%s 中存在重复 ID：%s" % [SECTION_LABELS[section], item["id"]], true)
				return false
			ids[str(item["id"])] = true
	var skill_ids := _make_id_set("skills")
	var equipment_ids := _make_id_set("equipment")
	var hero_ids := _make_id_set("heroes")
	var monster_ids := _make_id_set("monsters")
	for hero in _datasets.get("heroes", []):
		for key in ["portrait_scene_path", "appearance_scene_path"]:
			var resource_path := str(hero.get(key, ""))
			if not resource_path.is_empty() and not FileAccess.file_exists(resource_path) and not ResourceLoader.exists(resource_path):
				_set_status("校验失败：英雄 %s 的场景资源不存在：%s" % [hero.get("id", ""), resource_path], true)
				return false
		if not _validate_resource_path("英雄 %s" % hero.get("id", ""), str(hero.get("ai_state_machine_path", "")), "AI状态机脚本"):
			return false
		if not _validate_references("英雄 %s" % hero.get("id", ""), hero.get("skill_ids", []) + hero.get("passive_skill_ids", []), skill_ids, "技能"):
			return false
		if not _validate_references("英雄 %s" % hero.get("id", ""), hero.get("equipment_ids", []), equipment_ids, "装备"):
			return false
	for monster in _datasets.get("monsters", []):
		var monster_type := _normalize_monster_type(monster.get("monster_type", monster.get("type", "minion")))
		if not _validate_resource_path("怪物 %s" % monster.get("id", ""), str(monster.get("ai_state_machine_path", "")), "AI状态机脚本"):
			return false
		if monster_type == "elite" or monster_type == "boss":
			if not _validate_references("怪物 %s" % monster.get("id", ""), monster.get("skill_ids", []) + monster.get("passive_skill_ids", []), skill_ids, "技能"):
				return false
			if not _validate_references("怪物 %s" % monster.get("id", ""), monster.get("equipment_ids", []), equipment_ids, "装备"):
				return false
	for level in _datasets.get("levels", []):
		if level.get("map_paths", []).is_empty():
			_set_status("校验失败：关卡 %s 至少需要配置一张地图。" % level.get("id", ""), true)
			return false
		for map_path in level.get("map_paths", []):
			if not FileAccess.file_exists(str(map_path)):
				_set_status("校验失败：关卡 %s 的地图不存在：%s" % [level.get("id", ""), map_path], true)
				return false
		if not _validate_references("关卡 %s" % level.get("id", ""), level.get("hero_ids", []), hero_ids, "英雄"):
			return false
		if not _validate_references("关卡 %s" % level.get("id", ""), level.get("monster_ids", []), monster_ids, "怪物"):
			return false
		for wave in level.get("waves", []):
			if str(wave.get("monster_id", "")) not in monster_ids:
				_set_status("校验失败：关卡 %s 的波次引用了不存在的怪物 %s。" % [level.get("id", ""), wave.get("monster_id", "")], true)
				return false
	return true

func _validate_resource_path(owner: String, resource_path: String, label: String) -> bool:
	if resource_path.is_empty():
		return true
	if not FileAccess.file_exists(resource_path) and not ResourceLoader.exists(resource_path):
		_set_status("校验失败：%s 的%s不存在：%s" % [owner, label, resource_path], true)
		return false
	return true

func _refresh_section(section: String) -> void:
	var item_list: ItemList = _lists[section]
	item_list.clear()
	var items: Array = _datasets.get(section, [])
	for item in items:
		item_list.add_item(_item_label(section, item))
	if items.is_empty():
		_selected[section] = -1
		_render_form(section)
		return
	_selected[section] = clampi(int(_selected.get(section, 0)), 0, items.size() - 1)
	item_list.select(int(_selected[section]))
	_render_form(section)

func _refresh_item_label(section: String) -> void:
	var index := int(_selected.get(section, -1))
	var items: Array = _datasets.get(section, [])
	if index < 0 or index >= items.size():
		return
	_lists[section].set_item_text(index, _item_label(section, items[index]))

func _on_item_selected(index: int, section: String) -> void:
	_selected[section] = index
	_render_form(section)

func _render_form(section: String) -> void:
	var form: VBoxContainer = _forms[section]
	_clear_children(form)
	if _current_item(section).is_empty():
		return
	match section:
		"skills":
			_render_skill_form(form, section)
		"equipment":
			_render_equipment_form(form, section)
		"heroes":
			_render_hero_form(form, section)
		"monsters":
			_render_monster_form(form, section)
		"levels":
			_render_level_form(form, section)

func _render_skill_form(form: VBoxContainer, section: String) -> void:
	_add_common_identity(form, section)
	_add_line(form, "技能描述", str(_top(section, "description", "")), func(value): _set_top(section, "description", value))
	_add_option(form, "技能类型", SKILL_KINDS, _top(section, "kind", 1), func(value): _set_top(section, "kind", value))
	_add_option(form, "技能分类", [["普通攻击", "basic"], ["主动技能", "active"], ["被动技能", "passive"]], _top(section, "category", "active"), func(value): _set_top(section, "category", value))
	_add_option(form, "释放方式", [["选择位置", "targeted"], ["直接释放", "direct"]], _top(section, "cast_mode", "targeted"), func(value): _set_top(section, "cast_mode", value))
	_add_option(form, "AI默认目标", AI_TARGET_TYPES, _top(section, "default_target_type", "current_enemy"), func(value): _set_top(section, "default_target_type", value))
	for spec in [
		["冷却时间", "cooldown", 0.0, 120.0, 0.1],
		["能量消耗", "energy_cost", 0.0, 1000.0, 1.0],
		["AI优先级", "ai_priority", -1000.0, 1000.0, 1.0],
		["基础伤害", "damage", 0.0, 5000.0, 1.0],
		["每秒伤害", "damage_per_second", 0.0, 5000.0, 1.0],
		["释放距离", "cast_range", 0.0, 1200.0, 1.0],
		["作用半径", "radius", 0.0, 1200.0, 1.0],
		["持续时间", "duration", 0.0, 60.0, 0.1],
		["技能时停", "time_stop_duration", 0.0, 5.0, 0.05],
		["投射物速度", "projectile_speed", 0.0, 2000.0, 1.0],
		["攻击速度", "attack_speed", 0.0, 20.0, 0.05],
		["最高等级", "max_level", 1.0, 20.0, 1.0]
	]:
		_add_number(form, spec[0], float(_top(section, spec[1], 0.0)), spec[2], spec[3], spec[4], func(value): _set_top(section, spec[1], int(value) if spec[1] == "max_level" else value))
	_render_trigger(form, section)
	_render_number_dictionary(form, section, ["stat_modifiers"], "技能属性修正", _top(section, "stat_modifiers", {}))
	_render_behavior_nodes(form, section, ["behavior_nodes"], "技能行为节点")
	_render_level_upgrades(form, section)

func _render_trigger(form: VBoxContainer, section: String) -> void:
	_add_heading(form, "被动触发条件")
	var trigger: Dictionary = _top(section, "trigger", {})
	_add_option(form, "触发类型", [["无", ""], ["持续生效", "continuous"], ["每隔 X 秒", "timer"], ["每击杀 X 个敌人", "kill_count"]], trigger.get("type", ""), func(value):
		var next := {} if str(value).is_empty() else {"type": value, "value": float(trigger.get("value", 1.0))}
		_set_top(section, "trigger", next)
		_render_form(section)
	)
	if not trigger.is_empty() and str(trigger.get("type", "")) != "continuous":
		_add_number(form, "触发间隔 / 次数", float(trigger.get("value", 1.0)), 0.01, 10000.0, 0.1, func(value): _set_nested(section, ["trigger", "value"], value))

func _render_level_upgrades(form: VBoxContainer, section: String) -> void:
	_add_heading(form, "每级升级效果")
	var upgrades: Array = _top(section, "level_upgrades", [])
	form.add_child(_make_button("新增等级效果", func():
		upgrades.append({"level": 2, "description": "提升技能效果", "damage_multiplier": 1.0, "damage_flat": 0.0, "cooldown_multiplier": 1.0, "additional_behavior_nodes": []})
		_set_top(section, "level_upgrades", upgrades)
		_render_form(section)
	))
	for upgrade_index in range(upgrades.size()):
		var upgrade: Dictionary = upgrades[upgrade_index]
		var box := _make_group(form, "Lv.%d" % int(upgrade.get("level", 2)))
		box.add_child(_make_button("删除该等级效果", func():
			upgrades.remove_at(upgrade_index)
			_set_top(section, "level_upgrades", upgrades)
			_render_form(section)
		))
		_add_number(box, "生效等级", float(upgrade.get("level", 2)), 2.0, 20.0, 1.0, func(value): _set_nested(section, ["level_upgrades", upgrade_index, "level"], int(value)))
		_add_line(box, "效果说明", str(upgrade.get("description", "")), func(value): _set_nested(section, ["level_upgrades", upgrade_index, "description"], value))
		_add_number(box, "伤害倍率", float(upgrade.get("damage_multiplier", 1.0)), 0.0, 20.0, 0.05, func(value): _set_nested(section, ["level_upgrades", upgrade_index, "damage_multiplier"], value))
		_add_number(box, "额外固定伤害", float(upgrade.get("damage_flat", 0.0)), -5000.0, 5000.0, 1.0, func(value): _set_nested(section, ["level_upgrades", upgrade_index, "damage_flat"], value))
		_add_number(box, "冷却倍率", float(upgrade.get("cooldown_multiplier", 1.0)), 0.0, 10.0, 0.05, func(value): _set_nested(section, ["level_upgrades", upgrade_index, "cooldown_multiplier"], value))
		_render_behavior_nodes(box, section, ["level_upgrades", upgrade_index, "additional_behavior_nodes"], "新增行为节点")

func _render_behavior_nodes(parent: VBoxContainer, section: String, nodes_path: Array, title: String) -> void:
	_add_heading(parent, title)
	var nodes = _get_path(_current_item(section), nodes_path, [])
	if not nodes is Array:
		nodes = []
	parent.add_child(_make_button("新增行为节点", func():
		nodes.append(_node_template("damage_circle"))
		_set_nested(section, nodes_path, nodes)
		_render_form(section)
	))
	for node_index in range(nodes.size()):
		var node: Dictionary = nodes[node_index]
		var box := _make_group(parent, str(node.get("type", "行为节点")))
		box.add_child(_make_button("删除节点", func():
			nodes.remove_at(node_index)
			_set_nested(section, nodes_path, nodes)
			_render_form(section)
		))
		var options: Array = []
		for node_type in NODE_TYPES:
			options.append([node_type, node_type])
		_add_option(box, "节点类型", options, node.get("type", "damage_circle"), func(value):
			nodes[node_index] = _node_template(str(value))
			_set_nested(section, nodes_path, nodes)
			_render_form(section)
		)
		for key in node.keys():
			if str(key) == "type":
				continue
			_render_dynamic_field(box, section, nodes_path + [node_index, key], str(key), node[key])

func _render_dynamic_field(parent: VBoxContainer, section: String, path: Array, label: String, value) -> void:
	if value is bool:
		_add_check(parent, label, value, func(next): _set_nested(section, path, next))
	elif value is int or value is float:
		_add_number(parent, label, float(value), -100000.0, 100000.0, 0.05, func(next): _set_nested(section, path, int(next) if value is int else next))
	elif value is String and label == "center":
		_add_option(parent, label, [["释放位置", "cast"], ["自身位置", "source"], ["目标位置", "target"]], value, func(next): _set_nested(section, path, next))
	elif value is String and label == "attach_to":
		_add_option(parent, label, [["自身", "source"], ["目标", "target"]], value, func(next): _set_nested(section, path, next))
	elif value is String:
		_add_line(parent, label, value, func(next): _set_nested(section, path, next))
	elif value is Dictionary:
		_render_number_dictionary(parent, section, path, label, value)

func _render_equipment_form(form: VBoxContainer, section: String) -> void:
	_add_common_identity(form, section)
	_render_number_dictionary(form, section, ["flat_modifiers"], "固定属性加成", _top(section, "flat_modifiers", {}))
	_render_number_dictionary(form, section, ["multiplier_modifiers"], "属性倍率", _top(section, "multiplier_modifiers", {}))

func _render_number_dictionary(parent: VBoxContainer, section: String, path: Array, title: String, values: Dictionary) -> void:
	_add_heading(parent, title)
	var box := VBoxContainer.new()
	parent.add_child(box)
	for key_value in values.keys():
		var key := str(key_value)
		var row := HBoxContainer.new()
		box.add_child(row)
		var key_edit := LineEdit.new()
		key_edit.text = key
		key_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(key_edit)
		var spin := SpinBox.new()
		spin.min_value = -100000.0
		spin.max_value = 100000.0
		spin.step = 0.05
		spin.value = float(values[key])
		row.add_child(spin)
		spin.value_changed.connect(func(value): _set_nested(section, path + [key], value))
		row.add_child(_make_button("删除", func():
			values.erase(key)
			_set_nested(section, path, values)
			_render_form(section)
		))
		key_edit.text_submitted.connect(func(next_key):
			if next_key.is_empty() or next_key == key:
				return
			values[next_key] = values.get(key, 0.0)
			values.erase(key)
			_set_nested(section, path, values)
			_render_form(section)
		)
	parent.add_child(_make_button("新增属性", func():
		var key := _unique_dictionary_key(values, "attribute")
		values[key] = 0.0
		_set_nested(section, path, values)
		_render_form(section)
	))

func _render_hero_form(form: VBoxContainer, section: String) -> void:
	_add_common_identity(form, section)
	_add_resource_path(form, "头像场景", str(_top(section, "portrait_scene_path", "")), func(value): _set_top(section, "portrait_scene_path", value))
	_add_resource_path(form, "造型场景", str(_top(section, "appearance_scene_path", "")), func(value): _set_top(section, "appearance_scene_path", value))
	_add_option(form, "AI状态机", AI_STATE_MACHINES, _top(section, "ai_state_machine", "basic_combat"), func(value): _set_top(section, "ai_state_machine", value))
	_add_resource_path(form, "AI状态机脚本", str(_top(section, "ai_state_machine_path", "")), func(value): _set_top(section, "ai_state_machine_path", value), PackedStringArray(["*.gd ; GDScript"]))
	_add_number(form, "AI索敌范围", float(_top(section, "ai_detection_range", 260.0)), 0.0, 5000.0, 1.0, func(value): _set_top(section, "ai_detection_range", value))
	for spec in [
		["基础攻击力", "attack_damage", 0.0, 5000.0, 1.0],
		["攻击速度", "attack_speed", 0.01, 20.0, 0.05],
		["暴击率", "critical_chance", 0.0, 1.0, 0.01],
		["暴击伤害", "critical_damage", 1.0, 10.0, 0.05],
		["冷却缩减", "cooldown_reduction", 0.0, 0.9, 0.01],
		["护甲", "armor", 0.0, 10000.0, 1.0],
		["能量", "energy", 1.0, 10000.0, 1.0],
		["能量恢复速度", "energy_regen", 0.0, 1000.0, 0.1],
		["行动力", "action_points", 1.0, 1000.0, 1.0],
		["行动力恢复速度", "action_regen", 0.0, 100.0, 0.1],
		["移动速度", "move_speed", 1.0, 1000.0, 1.0],
		["攻击范围", "attack_range", 0.0, 1200.0, 1.0],
		["生命值", "health", 1.0, 100000.0, 1.0]
	]:
		_add_number(form, spec[0], float(_top(section, spec[1], 0.0)), spec[2], spec[3], spec[4], func(value): _set_top(section, spec[1], value))
	for spec in [
		["体魄", "physique"],
		["智力", "intelligence"],
		["品德", "morality"],
		["魅力", "charm"],
		["技巧", "technique"],
		["幸运", "luck"]
	]:
		_add_number(form, spec[0], float(_top(section, spec[1], 0.0)), 0.0, 1000.0, 1.0, func(value): _set_top(section, spec[1], value))
	_render_reference_checks(form, section, "普通与主动技能", "skill_ids", "skills", func(item): return str(item.get("category", "")) != "passive")
	_render_reference_checks(form, section, "被动技能", "passive_skill_ids", "skills", func(item): return str(item.get("category", "")) == "passive")
	_render_reference_checks(form, section, "装备", "equipment_ids", "equipment")

func _render_monster_form(form: VBoxContainer, section: String) -> void:
	_add_common_identity(form, section)
	var monster_type := _normalize_monster_type(_top(section, "monster_type", _top(section, "type", "minion")))
	_add_option(form, "怪物分类", MONSTER_TYPES, monster_type, func(value):
		_set_top(section, "monster_type", value)
		_refresh_item_label(section)
		_render_form(section)
	)
	_add_option(form, "AI状态机", AI_STATE_MACHINES, _top(section, "ai_state_machine", "basic_combat"), func(value): _set_top(section, "ai_state_machine", value))
	_add_resource_path(form, "AI状态机脚本", str(_top(section, "ai_state_machine_path", "")), func(value): _set_top(section, "ai_state_machine_path", value), PackedStringArray(["*.gd ; GDScript"]))
	_add_number(form, "AI索敌范围", float(_top(section, "ai_detection_range", 260.0)), 0.0, 5000.0, 1.0, func(value): _set_top(section, "ai_detection_range", value))
	for spec in [
		["碰撞半径", "radius", 1.0, 128.0, 0.5],
		["移动速度", "speed", 1.0, 1000.0, 1.0],
		["生命值", "health", 1.0, 100000.0, 1.0],
		["攻击范围", "attack_range", 1.0, 1000.0, 1.0],
		["攻击力", "attack_damage", 0.0, 5000.0, 1.0],
		["攻击速度", "attack_speed", 0.01, 20.0, 0.05],
		["经验值", "experience", 0.0, 10000.0, 1.0]
	]:
		_add_number(form, spec[0], float(_top(section, spec[1], 0.0)), spec[2], spec[3], spec[4], func(value): _set_top(section, spec[1], int(value) if spec[1] == "experience" else value))
	_add_check(form, "可破坏阻挡地形", bool(_top(section, "can_destroy_obstacles", false)), func(value): _set_top(section, "can_destroy_obstacles", value))
	_add_number(form, "每秒破坏伤害", float(_top(section, "obstacle_damage", 0.0)), 0.0, 100000.0, 1.0, func(value): _set_top(section, "obstacle_damage", value))
	_add_check(form, "可飞行", bool(_top(section, "can_fly", false)), func(value): _set_top(section, "can_fly", value))
	_add_heading(form, "可攻击目标类型")
	var target_types: Array = _top(section, "target_types", ["hero", "core"])
	_add_check(form, "英雄", target_types.has("hero"), func(value): _set_monster_target_type(section, "hero", value))
	_add_check(form, "主基地 / 核心", target_types.has("core"), func(value): _set_monster_target_type(section, "core", value))
	_add_color(form, "显示颜色", Color.from_string(str(_top(section, "color", "#FFFFFF")), Color.WHITE), func(value): _set_top(section, "color", value.to_html(false)))
	if monster_type == "elite" or monster_type == "boss":
		_render_elite_monster_pages(form, section)
	else:
		var hint := Label.new()
		hint.text = "喽啰只使用基础属性、移动和普通攻击。技能配置只对精英怪和 Boss 生效。"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		form.add_child(hint)

func _render_elite_monster_pages(form: VBoxContainer, section: String) -> void:
	var pages := TabContainer.new()
	pages.custom_minimum_size = Vector2(0.0, 360.0)
	pages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.add_child(pages)

	var stats_page := VBoxContainer.new()
	stats_page.name = "精英属性"
	stats_page.add_theme_constant_override("separation", 7)
	pages.add_child(stats_page)
	for spec in [
		["护甲", "armor", 0.0, 10000.0, 1.0],
		["暴击率", "critical_chance", 0.0, 1.0, 0.01],
		["暴击伤害", "critical_damage", 1.0, 10.0, 0.05],
		["冷却缩减", "cooldown_reduction", 0.0, 0.9, 0.01],
		["伤害加成", "damage_bonus", 0.0, 20.0, 0.01],
		["能量", "energy", 0.0, 10000.0, 1.0],
		["能量恢复速度", "energy_regen", 0.0, 1000.0, 0.1]
	]:
		_add_number(stats_page, spec[0], float(_top(section, spec[1], 0.0)), spec[2], spec[3], spec[4], func(value): _set_top(section, spec[1], value))

	var skills_page := VBoxContainer.new()
	skills_page.name = "技能配置"
	skills_page.add_theme_constant_override("separation", 7)
	pages.add_child(skills_page)
	_render_reference_checks(skills_page, section, "普通与主动技能", "skill_ids", "skills", func(item): return str(item.get("category", "")) != "passive")
	_render_reference_checks(skills_page, section, "被动技能", "passive_skill_ids", "skills", func(item): return str(item.get("category", "")) == "passive")

	var equipment_page := VBoxContainer.new()
	equipment_page.name = "装备与修正"
	equipment_page.add_theme_constant_override("separation", 7)
	pages.add_child(equipment_page)
	_render_reference_checks(equipment_page, section, "装备", "equipment_ids", "equipment")

func _render_level_form(form: VBoxContainer, section: String) -> void:
	_add_common_identity(form, section)
	_add_number(form, "持续时长", float(_top(section, "duration_seconds", 120.0)), 1.0, 3600.0, 1.0, func(value): _set_top(section, "duration_seconds", value))
	var core: Dictionary = _top(section, "core", {"health": 1200.0, "cell": [58, 48]})
	var core_cell: Array = core.get("cell", [58, 48])
	_add_heading(form, "主基地 / 核心")
	_add_number(form, "核心生命值", float(core.get("health", 1200.0)), 1.0, 10000000.0, 10.0, func(value): _set_nested(section, ["core", "health"], value))
	_add_number(form, "核心格子 X", float(core_cell[0]), 0.0, 10000.0, 1.0, func(value): _set_nested(section, ["core", "cell", 0], int(value)))
	_add_number(form, "核心格子 Y", float(core_cell[1]), 0.0, 10000.0, 1.0, func(value): _set_nested(section, ["core", "cell", 1], int(value)))
	_add_heading(form, "小队升级经验")
	_add_number(form, "初始升级经验", float(_get_path(_current_item(section), ["squad_upgrade", "base_required_experience"], 100)), 1.0, 100000.0, 1.0, func(value): _set_nested(section, ["squad_upgrade", "base_required_experience"], int(value)))
	_add_number(form, "每级经验增长", float(_get_path(_current_item(section), ["squad_upgrade", "required_experience_growth"], 60)), 0.0, 100000.0, 1.0, func(value): _set_nested(section, ["squad_upgrade", "required_experience_growth"], int(value)))
	_render_map_paths(form, section)
	_render_reference_checks(form, section, "出战英雄", "hero_ids", "heroes")
	_render_reference_checks(form, section, "可用怪物", "monster_ids", "monsters")
	_render_waves(form, section)

func _render_map_paths(form: VBoxContainer, section: String) -> void:
	_add_heading(form, "随机地图文件")
	var paths: Array = _top(section, "map_paths", [])
	for path_index in range(paths.size()):
		var row := HBoxContainer.new()
		var edit := LineEdit.new()
		edit.text = str(paths[path_index])
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.text_changed.connect(func(value): _set_nested(section, ["map_paths", path_index], value))
		row.add_child(edit)
		var browse := Button.new()
		browse.text = "选择"
		browse.pressed.connect(_open_resource_picker.bind(edit, PackedStringArray(["*.json ; 地图 JSON"])))
		row.add_child(browse)
		row.add_child(_make_button("删除", func():
			paths.remove_at(path_index)
			_set_top(section, "map_paths", paths)
			_render_form(section)
		))
		form.add_child(row)
	form.add_child(_make_button("新增地图", func():
		paths.append("")
		_set_top(section, "map_paths", paths)
		_render_form(section)
	))

func _render_waves(form: VBoxContainer, section: String) -> void:
	_add_heading(form, "怪物波次")
	var waves: Array = _top(section, "waves", [])
	form.add_child(_make_button("新增波次", func():
		waves.append(_wave_template())
		_set_top(section, "waves", waves)
		_render_form(section)
	))
	for wave_index in range(waves.size()):
		var wave: Dictionary = waves[wave_index]
		var box := _make_group(form, "%s  %s" % [str(wave.get("id", "wave")), str(wave.get("monster_id", ""))])
		box.add_child(_make_button("删除波次", func():
			waves.remove_at(wave_index)
			_set_top(section, "waves", waves)
			_render_form(section)
		))
		_add_line(box, "波次 ID", str(wave.get("id", "")), func(value): _set_nested(section, ["waves", wave_index, "id"], value))
		_add_option(box, "怪物", _reference_options("monsters"), wave.get("monster_id", ""), func(value): _set_nested(section, ["waves", wave_index, "monster_id"], value))
		for spec in [
			["开始时间", "start_time", 0.0, 3600.0, 0.1],
			["敌人数量", "enemy_count", 1.0, 100000.0, 1.0],
			["出生格 X", "spawn_x", 0.0, 1000.0, 1.0],
			["出生格 Y", "spawn_y", 0.0, 1000.0, 1.0],
			["逐个生成间隔", "spawn_interval", 0.01, 60.0, 0.01],
			["循环次数", "loop_count", 1.0, 1000.0, 1.0],
			["循环间隔", "loop_interval", 0.0, 3600.0, 0.1]
		]:
			var value := float(wave.get(spec[1], 0.0))
			if spec[1] == "spawn_x":
				value = float(wave.get("spawn_cell", [8, 20])[0])
			elif spec[1] == "spawn_y":
				value = float(wave.get("spawn_cell", [8, 20])[1])
			_add_number(box, spec[0], value, spec[2], spec[3], spec[4], func(next):
				if spec[1] == "spawn_x" or spec[1] == "spawn_y":
					var cell: Array = wave.get("spawn_cell", [8, 20]).duplicate()
					cell[0 if spec[1] == "spawn_x" else 1] = int(next)
					_set_nested(section, ["waves", wave_index, "spawn_cell"], cell)
				else:
					_set_nested(section, ["waves", wave_index, spec[1]], int(next) if spec[1] in ["enemy_count", "loop_count"] else next)
			)
		_add_option(box, "生成模式", [["一次性生成", "burst"], ["间隔生成", "interval"]], wave.get("spawn_mode", "burst"), func(value): _set_nested(section, ["waves", wave_index, "spawn_mode"], value))
		_add_option(box, "一次性分布", [["矩形", "rectangle"], ["圆形", "circle"]], wave.get("burst_distribution", "rectangle"), func(value): _set_nested(section, ["waves", wave_index, "burst_distribution"], value))

func _render_reference_checks(parent: VBoxContainer, section: String, title: String, key: String, source_section: String, filter: Callable = Callable()) -> void:
	_add_heading(parent, title)
	var selected_ids: Array = _top(section, key, [])
	for source in _reference_items(source_section):
		if filter.is_valid() and not bool(filter.call(source)):
			continue
		var id := str(source.get("id", ""))
		var check := CheckBox.new()
		check.text = "%s  [%s]" % [str(source.get("name", id)), id]
		check.button_pressed = id in selected_ids
		check.toggled.connect(func(enabled):
			if enabled and id not in selected_ids:
				selected_ids.append(id)
			elif not enabled:
				selected_ids.erase(id)
			_set_top(section, key, selected_ids)
		)
		parent.add_child(check)

func _add_common_identity(parent: VBoxContainer, section: String) -> void:
	_add_line(parent, "ID", str(_top(section, "id", "")), func(value):
		_set_top(section, "id", value)
		_refresh_item_label(section)
	)
	_add_line(parent, "名称", str(_top(section, "name", "")), func(value):
		_set_top(section, "name", value)
		_refresh_item_label(section)
	)

func _add_heading(parent: VBoxContainer, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 16)
	parent.add_child(label)

func _add_line(parent: VBoxContainer, label_text: String, value: String, callback: Callable) -> void:
	var row := _make_row(parent, label_text)
	var edit := LineEdit.new()
	edit.text = value
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_changed.connect(callback)
	row.add_child(edit)

func _add_resource_path(parent: VBoxContainer, label_text: String, value: String, callback: Callable, filters: PackedStringArray = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp, *.svg ; 图片资源"])) -> void:
	var row := _make_row(parent, label_text)
	var edit := LineEdit.new()
	edit.text = value
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text_changed.connect(callback)
	row.add_child(edit)
	var browse := Button.new()
	browse.text = "选择"
	browse.tooltip_text = "从项目资源中选择文件"
	browse.pressed.connect(_open_resource_picker.bind(edit, filters))
	row.add_child(browse)

func _open_resource_picker(edit: LineEdit, filters: PackedStringArray = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp, *.svg ; 图片资源"])) -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_RESOURCES
	dialog.filters = filters
	if edit.text.begins_with("res://"):
		dialog.current_path = edit.text
	dialog.file_selected.connect(func(path):
		edit.text = path
		dialog.queue_free()
	)
	dialog.canceled.connect(dialog.queue_free)
	_dock.add_child(dialog)
	dialog.popup_centered_ratio(0.8)

func _add_number(parent: VBoxContainer, label_text: String, value: float, minimum: float, maximum: float, step: float, callback: Callable) -> void:
	var row := _make_row(parent, label_text)
	var spin := SpinBox.new()
	spin.min_value = minimum
	spin.max_value = maximum
	spin.step = step
	spin.value = value
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spin.value_changed.connect(callback)
	row.add_child(spin)

func _add_check(parent: VBoxContainer, label_text: String, value: bool, callback: Callable) -> void:
	var check := CheckBox.new()
	check.text = label_text
	check.button_pressed = value
	check.toggled.connect(callback)
	parent.add_child(check)

func _add_color(parent: VBoxContainer, label_text: String, value: Color, callback: Callable) -> void:
	var row := _make_row(parent, label_text)
	var picker := ColorPickerButton.new()
	picker.color = value
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.color_changed.connect(callback)
	row.add_child(picker)

func _add_option(parent: VBoxContainer, label_text: String, options: Array, value, callback: Callable) -> void:
	var row := _make_row(parent, label_text)
	var option := OptionButton.new()
	option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for entry in options:
		option.add_item(str(entry[0]))
		option.set_item_metadata(option.item_count - 1, entry[1])
		if entry[1] == value:
			option.select(option.item_count - 1)
	option.item_selected.connect(func(index): callback.call(option.get_item_metadata(index)))
	row.add_child(option)

func _make_row(parent: VBoxContainer, label_text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size.x = 132.0
	row.add_child(label)
	parent.add_child(row)
	return row

func _make_group(parent: VBoxContainer, title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		margin.add_theme_constant_override(side, 7)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	_add_heading(box, title)
	return box

func _make_button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(callback)
	return button

func _add_item(section: String) -> void:
	var items: Array = _datasets.get(section, [])
	var item := _new_item_template(section)
	item["id"] = _unique_item_id(items, str(item["id"]))
	items.append(item)
	_datasets[section] = items
	_selected[section] = items.size() - 1
	_refresh_section(section)

func _duplicate_item(section: String) -> void:
	var items: Array = _datasets.get(section, [])
	var index := int(_selected.get(section, -1))
	if index < 0 or index >= items.size():
		return
	var item: Dictionary = items[index].duplicate(true)
	item["id"] = _unique_item_id(items, "%s_copy" % str(item.get("id", "item")))
	item["name"] = "%s Copy" % str(item.get("name", item["id"]))
	items.append(item)
	_datasets[section] = items
	_selected[section] = items.size() - 1
	_refresh_section(section)

func _delete_item(section: String) -> void:
	var items: Array = _datasets.get(section, [])
	var index := int(_selected.get(section, -1))
	if index < 0 or index >= items.size():
		return
	items.remove_at(index)
	_datasets[section] = items
	_selected[section] = mini(index, items.size() - 1)
	_refresh_section(section)

func _new_item_template(section: String) -> Dictionary:
	match section:
		"skills":
			return {"id": "new_skill", "name": "新技能", "description": "填写技能效果说明。", "kind": 1, "category": "active", "cast_mode": "targeted", "cooldown": 8.0, "energy_cost": 25.0, "ai_priority": 0, "default_target_type": "current_enemy", "damage": 100.0, "damage_per_second": 0.0, "cast_range": 160.0, "radius": 120.0, "duration": 0.0, "time_stop_duration": 1.2, "projectile_speed": 0.0, "attack_speed": 1.0, "trigger": {}, "stat_modifiers": {}, "behavior_nodes": [{"type": "damage_circle", "center": "cast", "radius": 120.0, "damage": 100.0}], "max_level": 1, "level_upgrades": []}
		"equipment":
			return {"id": "new_equipment", "name": "New Equipment", "flat_modifiers": {}, "multiplier_modifiers": {}}
		"heroes":
			return {"id": "new_hero", "name": "New Hero", "portrait_scene_path": "", "appearance_scene_path": "", "ai_state_machine": "basic_combat", "ai_state_machine_path": "", "ai_detection_range": 260.0, "attack_damage": 10.0, "attack_speed": 1.0, "critical_chance": 0.05, "critical_damage": 1.5, "cooldown_reduction": 0.0, "armor": 0.0, "energy": 100.0, "energy_regen": 5.0, "action_points": 1.0, "action_regen": 0.2, "move_speed": 170.0, "attack_range": 120.0, "health": 200.0, "physique": 1.0, "intelligence": 1.0, "morality": 1.0, "charm": 1.0, "technique": 1.0, "luck": 1.0, "skill_ids": [], "passive_skill_ids": [], "equipment_ids": []}
		"monsters":
			return {"id": "new_monster", "name": "New Monster", "monster_type": "minion", "ai_state_machine": "basic_combat", "ai_state_machine_path": "", "ai_detection_range": 260.0, "radius": 8.0, "speed": 100.0, "color": "#FFFFFF", "health": 80.0, "attack_range": 36.0, "attack_damage": 8.0, "attack_speed": 0.8, "can_destroy_obstacles": false, "obstacle_damage": 0.0, "target_types": ["hero", "core"], "can_fly": false, "experience": 1, "armor": 0.0, "critical_chance": 0.0, "critical_damage": 1.5, "cooldown_reduction": 0.0, "damage_bonus": 0.0, "energy": 0.0, "energy_regen": 0.0, "skill_ids": [], "passive_skill_ids": [], "equipment_ids": []}
		_:
			return {"id": "new_level", "name": "New Level", "duration_seconds": 120.0, "core": {"health": 1200.0, "cell": [58, 48]}, "map_paths": [], "hero_ids": [], "monster_ids": [], "squad_upgrade": {"base_required_experience": 100, "required_experience_growth": 60}, "waves": []}

func _node_template(type: String) -> Dictionary:
	match type:
		"select_nearest_enemy":
			return {"type": type, "range": 160.0}
		"require_target", "clear_active_cooldowns":
			return {"type": type}
		"damage_rectangle":
			return {"type": type, "length": 140.0, "width": 64.0, "damage": 100.0}
		"projectile":
			return {"type": type, "center": "cast", "radius": 24.0, "damage": 100.0, "speed": 520.0}
		"ground_damage_zone":
			return {"type": type, "center": "cast", "radius": 100.0, "damage_per_second": 30.0, "duration": 5.0}
		"attached_damage_zone":
			return {"type": type, "attach_to": "source", "radius": 100.0, "damage_per_second": 30.0, "duration": 5.0}
		"reduce_active_cooldowns":
			return {"type": type, "seconds": 1.0, "all_heroes": false}
		"temporary_stat_modifier":
			return {"type": type, "modifiers": {"attack_speed_multiplier": 1.25}, "duration": 5.0}
		"hero_aura":
			return {"type": type, "radius": 180.0, "damage_multiplier": 1.1, "include_self": false}
		"taunt_self":
			return {"type": type, "radius": 160.0, "duration": 5.0}
		"taunt_selected_hero":
			return {"type": type, "hero_pick_radius": 56.0, "radius": 170.0, "duration": 5.0}
		"remove_flying":
			return {"type": type, "center": "cast", "radius": 150.0}
		"add_flying":
			return {"type": type, "center": "cast", "radius": 150.0}
		"spawn_monsters":
			return {"type": type, "monster_id": "", "amount": 3, "spread": true, "distribution": 1, "center": "source"}
		_:
			return {"type": "damage_circle", "center": "cast", "radius": 100.0, "damage": 100.0}

func _wave_template() -> Dictionary:
	var monsters: Array = _datasets.get("monsters", [])
	return {"id": "new_wave", "start_time": 0.0, "monster_id": str(monsters[0].get("id", "")) if not monsters.is_empty() else "", "enemy_count": 10, "spawn_cell": [8, 20], "spawn_mode": "burst", "burst_distribution": "circle", "spawn_interval": 0.2, "loop_count": 1, "loop_interval": 5.0}

func _set_monster_target_type(section: String, target_type: String, enabled: bool) -> void:
	var target_types: Array = _top(section, "target_types", ["hero", "core"]).duplicate()
	if enabled and not target_types.has(target_type):
		target_types.append(target_type)
	elif not enabled:
		target_types.erase(target_type)
	_set_top(section, "target_types", target_types)

func _item_label(section: String, item: Dictionary) -> String:
	var prefix := ""
	if section == "monsters":
		prefix = "%s  " % _monster_type_name(str(item.get("monster_type", item.get("type", "minion"))))
	return "%s%s  [%s]" % [prefix, str(item.get("name", item.get("id", "未命名"))), str(item.get("id", ""))]

func _normalize_monster_type(value) -> String:
	match str(value).strip_edges().to_lower():
		"", "minion", "mob", "喽啰":
			return "minion"
		"elite", "elite_monster", "精英", "精英怪":
			return "elite"
		"boss", "leader", "首领":
			return "boss"
		_:
			return "minion"

func _monster_type_name(value: String) -> String:
	match _normalize_monster_type(value):
		"elite":
			return "精英怪"
		"boss":
			return "Boss"
		_:
			return "喽啰"

func _top(section: String, key: String, fallback):
	return _current_item(section).get(key, fallback)

func _set_top(section: String, key: String, value) -> void:
	var items: Array = _datasets.get(section, [])
	var index := int(_selected.get(section, -1))
	if index < 0 or index >= items.size():
		return
	items[index][key] = value
	_datasets[section] = items

func _set_nested(section: String, path: Array, value) -> void:
	var items: Array = _datasets.get(section, [])
	var index := int(_selected.get(section, -1))
	if index < 0 or index >= items.size():
		return
	var item: Dictionary = items[index]
	_assign_path(item, path, value)
	items[index] = item
	_datasets[section] = items

func _assign_path(container, path: Array, value) -> void:
	if path.size() == 1:
		container[path[0]] = value
		return
	var child = container.get(path[0], {}) if container is Dictionary else container[path[0]]
	_assign_path(child, path.slice(1), value)
	container[path[0]] = child

func _get_path(container, path: Array, fallback):
	var current = container
	for key in path:
		if current is Dictionary:
			if not current.has(key):
				return fallback
			current = current[key]
		elif current is Array and int(key) >= 0 and int(key) < current.size():
			current = current[int(key)]
		else:
			return fallback
	return current

func _current_item(section: String) -> Dictionary:
	var items: Array = _datasets.get(section, [])
	var index := int(_selected.get(section, -1))
	return items[index] if index >= 0 and index < items.size() else {}

func _reference_options(section: String) -> Array:
	var result: Array = []
	for item in _datasets.get(section, []):
		var label := _item_label(section, item) if section == "monsters" else "%s  [%s]" % [str(item.get("name", "")), str(item.get("id", ""))]
		result.append([label, str(item.get("id", ""))])
	return result

func _make_id_set(section: String) -> Dictionary:
	var result := {}
	for item in _reference_items(section):
		result[str(item.get("id", ""))] = true
	return result

func _reference_items(section: String) -> Array:
	if _datasets.has(section):
		return _datasets.get(section, [])
	if not FILES.has(section):
		return []
	var path := _path_for(section)
	if not FileAccess.file_exists(path):
		return []
	var file := FileAccess.open(path, FileAccess.READ)
	var parsed = JSON.parse_string(file.get_as_text()) if file else null
	return parsed if parsed is Array else []

func _validate_references(owner: String, ids: Array, existing_ids: Dictionary, label: String) -> bool:
	for id_value in ids:
		if str(id_value) not in existing_ids:
			_set_status("校验失败：%s 引用了不存在的%s %s。" % [owner, label, id_value], true)
			return false
	return true

func _unique_item_id(items: Array, base: String) -> String:
	var candidate := base
	var suffix := 2
	while items.any(func(item): return str(item.get("id", "")) == candidate):
		candidate = "%s_%d" % [base, suffix]
		suffix += 1
	return candidate

func _unique_dictionary_key(values: Dictionary, base: String) -> String:
	var candidate := base
	var suffix := 2
	while values.has(candidate):
		candidate = "%s_%d" % [base, suffix]
		suffix += 1
	return candidate

func _path_for(section: String) -> String:
	return "%s/%s" % [CONFIG_ROOT, FILES[section]]

func _clear_children(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()

func _set_status(text: String, is_error: bool = false) -> void:
	_status_label.text = text
	_status_label.add_theme_color_override("font_color", Color(1.0, 0.35, 0.3) if is_error else Color(0.55, 0.9, 0.62))
