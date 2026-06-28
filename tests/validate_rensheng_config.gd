extends SceneTree

const GameConfigDatabase := preload("res://scripts/LevelChallengeSystem/GameConfigDatabase.gd")
const CombatManagerScript := preload("res://scripts/CombatSystem/CombatManager.gd")
const HeroSkillRuntimeScript := preload("res://scripts/CombatSystem/HeroSkillSystem/HeroSkillRuntime.gd")
const HeroSkillBehaviorRunnerScript := preload("res://scripts/CombatSystem/HeroSkillSystem/HeroSkillBehaviorRunner.gd")
const MonsterSkillRuntimeScript := preload("res://scripts/CombatSystem/MonsterSkillSystem/MonsterSkillRuntime.gd")
const AIStateScript := preload("res://scripts/AISystem/AIState.gd")
const AIContextScript := preload("res://scripts/AISystem/AIContext.gd")
const AIActionsScript := preload("res://scripts/AISystem/AIActions.gd")
const AIStateMachineScript := preload("res://scripts/AISystem/AIStateMachine.gd")
const BasicCombatStateMachineScript := preload("res://scripts/AISystem/BasicCombatStateMachine.gd")
const AIStateMachineFactoryScript := preload("res://scripts/AISystem/AIStateMachineFactory.gd")
const UnitAIControllerScript := preload("res://scripts/AISystem/UnitAIController.gd")
const GameplayConfigEditorPluginScript := preload("res://addons/gameplay_config_editor/plugin.gd")
const SkillConfigEditorPluginScript := preload("res://addons/skill_config_editor/plugin.gd")
const BatchPathAgentManagerScript := preload("res://scripts/PathfindingSystem/BatchPathAgentManager.gd")
const GPUPathAgentManagerScript := preload("res://scripts/PathfindingSystem/GPUPathAgentManager.gd")

class FakeMonsterAgentManager:
	var positions := PackedVector2Array()
	var type_ids := PackedInt32Array()
	var target_ids := PackedInt32Array()
	var silence_remaining := PackedFloat32Array()
	var sync_count := 0

	func _init() -> void:
		positions = PackedVector2Array([Vector2.ZERO])
		type_ids = PackedInt32Array([0])
		target_ids = PackedInt32Array([0])
		silence_remaining = PackedFloat32Array([0.0])

	func get_active_count() -> int:
		return 1

	func get_selected_target_id(index: int) -> int:
		return target_ids[index] if index >= 0 and index < target_ids.size() else -1

	func get_unit_instance_id(index: int) -> int:
		return index + 1

	func sync_agent_state_for_cpu_consumers() -> void:
		sync_count += 1

class FakeMonsterSkillCombat:
	var hit_count := 0
	var last_effect: Dictionary = {}

	func is_target_active(target_id: int) -> bool:
		return target_id == 0

	func get_target_position(target_id: int) -> Vector2:
		return Vector2(96.0, 0.0) if target_id == 0 else Vector2.ZERO

	func get_target_count() -> int:
		return 1

	func apply_monster_skill_effect(effect: Dictionary) -> bool:
		hit_count += 1
		last_effect = effect.duplicate(true)
		return true

func _init() -> void:
	var database := GameConfigDatabase.new()
	if not database.load_config():
		push_error("Gameplay config failed to load.")
		quit(1)
		return

	var hero := database.get_resolved_hero("001")
	if hero.is_empty():
		push_error("刃生配置不存在。")
		quit(1)
		return

	if not _validate_crusher_elite_ai(database):
		quit(1)
		return

	if not _validate_crusher_monster_skill_runtime(database):
		quit(1)
		return

	if not _validate_ai_state_machine():
		quit(1)
		return

	print("玩法配置与AI系统校验通过。刃生技能：%s / %s" % [_skill_names(hero.get("skills", [])), _skill_names(hero.get("passive_skills", []))])
	quit(0)

func _contains_skill_ids(skills: Array, required_ids: Array) -> bool:
	var found := {}
	for skill in skills:
		if skill is Dictionary:
			found[str(skill.get("id", ""))] = true
	for skill_id in required_ids:
		if not found.has(str(skill_id)):
			push_error("缺少技能引用：%s" % skill_id)
			return false
	return true

func _skill_names(skills: Array) -> String:
	var names: Array[String] = []
	for skill in skills:
		if skill is Dictionary:
			names.append(str(skill.get("name", skill.get("id", ""))))
	return "、".join(names)

func _find_skill(skills: Array, skill_id: String) -> Dictionary:
	for skill in skills:
		if skill is Dictionary and str(skill.get("id", "")) == skill_id:
			return skill
	return {}

func _validate_crusher_elite_ai(database) -> bool:
	var crusher: Dictionary = database.get_resolved_monster("crusher")
	if crusher.is_empty():
		push_error("牛头配置不存在。")
		return false
	if str(crusher.get("monster_type", "")) != "elite":
		push_error("牛头必须配置为精英怪。")
		return false
	if str(crusher.get("ai_state_machine", "")) != "basic_combat":
		push_error("牛头未配置基础战斗AI状态机。")
		return false
	if not _contains_skill_ids(crusher.get("skills", []), ["earth_breaker"]):
		return false

	var earth_breaker := _find_skill(crusher.get("skills", []), "earth_breaker")
	if earth_breaker.is_empty():
		push_error("牛头未解析出裂地重击技能。")
		return false
	if float(earth_breaker.get("ai_priority", 0.0)) <= 0.0:
		push_error("裂地重击缺少AI优先级。")
		return false
	if float(earth_breaker.get("cast_range", 0.0)) <= 0.0:
		push_error("裂地重击缺少施法距离。")
		return false
	if str(earth_breaker.get("default_target_type", "")).is_empty():
		push_error("裂地重击缺少默认目标类型。")
		return false

	var actions = AIActionsScript.new()
	var context = AIContextScript.new()
	var actor := Node2D.new()
	var target := Node2D.new()
	actor.global_position = Vector2.ZERO
	target.global_position = Vector2(96.0, 0.0)
	var callbacks := {
		"find_nearest_enemy": func(_actor, _config, _range):
			return target
	}
	context.setup(actor, actor, crusher, actions, callbacks)
	actions.update_nearest_enemy(context)
	var picked := actions.pick_best_usable_skill(context)
	var selected: Dictionary = context.blackboard.get("selected_skill", {})
	actor.free()
	target.free()
	if not picked:
		push_error("牛头AI未能选择可用技能。")
		return false
	if str(selected.get("id", "")) != "earth_breaker":
		push_error("牛头AI未优先选择裂地重击：%s" % selected.get("id", ""))
		return false
	return true

func _validate_crusher_monster_skill_runtime(database) -> bool:
	var crusher: Dictionary = database.get_resolved_monster("crusher")
	var manager := FakeMonsterAgentManager.new()
	var skill_combat := FakeMonsterSkillCombat.new()
	var runtime = MonsterSkillRuntimeScript.new()
	runtime.setup(manager, [crusher], skill_combat)

	var combat_manager = CombatManagerScript.new()
	combat_manager.monster_manager = manager
	combat_manager.monster_skill_runtime = runtime
	combat_manager._update_monster_skill_runtime(0.1)
	combat_manager.free()

	if manager.sync_count != 1:
		push_error("怪物技能运行前未同步怪物目标状态。")
		return false
	if skill_combat.hit_count != 1:
		push_error("牛头怪物技能运行时未释放裂地重击。")
		return false
	if str(skill_combat.last_effect.get("shape", "")) != "circle":
		push_error("裂地重击未生成圆形技能效果。")
		return false
	return true

func _validate_ai_state_machine() -> bool:
	var actions = AIActionsScript.new()
	var context = AIContextScript.new()
	var actor := Node2D.new()
	var target := Node2D.new()
	actor.global_position = Vector2.ZERO
	target.global_position = Vector2(48.0, 0.0)
	var cast_count := {"value": 0}
	var callbacks := {
		"find_nearest_enemy": func(_actor, _config, _range):
			return target,
		"cast_skill": func(_actor, _skill, _slot, _cast_position, _context):
			cast_count["value"] = int(cast_count["value"]) + 1
			return true
	}
	context.setup(actor, actor, {
		"ai_state_machine": "basic_combat",
		"ai_detection_range": 260.0,
		"speed": 120.0,
		"energy": 100.0,
		"skills": [{
			"id": "test_ai_skill",
			"name": "测试AI技能",
			"category": "active",
			"cooldown_remaining": 0.0,
			"energy_cost": 0.0,
			"cast_range": 80.0,
			"ai_priority": 10,
			"default_target_type": "current_enemy"
		}]
	}, actions, callbacks)
	var machine = AIStateMachineFactoryScript.create("basic_combat", context)
	if machine == null:
		push_error("基础AI状态机创建失败。")
		return false
	machine.start()
	if machine.current_state_id != "idle":
		push_error("基础AI状态机初始状态错误：%s" % machine.current_state_id)
		return false
	machine.tick(0.1)
	if machine.current_state_id != "seek":
		push_error("基础AI状态机未从待机进入索敌：%s" % machine.current_state_id)
		return false
	machine.tick(0.1)
	if machine.current_state_id != "attack":
		push_error("基础AI状态机未从索敌进入攻击：%s" % machine.current_state_id)
		return false
	machine.tick(0.1)
	if int(cast_count["value"]) != 1:
		push_error("基础AI状态机未执行技能施法。")
		actor.free()
		target.free()
		return false
	actor.free()
	target.free()
	return true
