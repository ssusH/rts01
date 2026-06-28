extends Node
class_name SquadUpgradeSystem

signal progress_changed(level: int, experience: int, required_experience: int)
signal upgrade_choices_ready(choices: Array[Dictionary])
signal upgrade_applied(hero_index: int, skill_id: String, skill_name: String, level: int)
signal upgrade_queue_finished

@export_range(1, 100000, 1) var base_required_experience: int = 100
@export_range(0, 100000, 1) var required_experience_growth: int = 60

var squad_level: int = 1
var experience: int = 0
var pending_upgrades: int = 0
var current_choices: Array[Dictionary] = []
var combat_manager
var _awaiting_choice: bool = false
var _rng := RandomNumberGenerator.new()

func setup(manager) -> void:
	combat_manager = manager
	squad_level = 1
	experience = 0
	pending_upgrades = 0
	current_choices.clear()
	_awaiting_choice = false
	_rng.randomize()
	_emit_progress()

func add_experience(amount: int) -> void:
	if amount <= 0:
		return
	experience += amount
	var required := get_required_experience()
	while experience >= required:
		experience -= required
		squad_level += 1
		pending_upgrades += 1
		required = get_required_experience()
	_emit_progress()
	_offer_next_upgrade()

func get_required_experience() -> int:
	return maxi(1, base_required_experience + (squad_level - 1) * required_experience_growth)

func is_waiting_for_choice() -> bool:
	return _awaiting_choice

func choose_upgrade(choice_index: int) -> bool:
	if not _awaiting_choice or choice_index < 0 or choice_index >= current_choices.size() or combat_manager == null:
		return false
	var choice := current_choices[choice_index]
	if not combat_manager.upgrade_hero_skill(int(choice.get("hero_index", -1)), str(choice.get("skill_id", ""))):
		return false
	_awaiting_choice = false
	current_choices.clear()
	pending_upgrades = maxi(0, pending_upgrades - 1)
	upgrade_applied.emit(
		int(choice.get("hero_index", -1)),
		str(choice.get("skill_id", "")),
		str(choice.get("skill_name", "技能")),
		int(choice.get("next_level", 1))
	)
	if pending_upgrades > 0:
		_offer_next_upgrade()
	else:
		upgrade_queue_finished.emit()
	return true

func _offer_next_upgrade() -> void:
	if _awaiting_choice or pending_upgrades <= 0 or combat_manager == null:
		return
	var candidates: Array[Dictionary] = combat_manager.get_skill_upgrade_candidates()
	if candidates.is_empty():
		pending_upgrades = 0
		upgrade_queue_finished.emit()
		return
	candidates.shuffle()
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("current_level", 1)) < int(b.get("current_level", 1))
	)
	current_choices.clear()
	for i in range(mini(3, candidates.size())):
		current_choices.append(candidates[i])
	_awaiting_choice = true
	upgrade_choices_ready.emit(current_choices)

func _emit_progress() -> void:
	progress_changed.emit(squad_level, experience, get_required_experience())
