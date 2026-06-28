extends RefCounted
class_name GlobalEffectDefinitionLibrary

var definitions: Dictionary = {}
var ordered_ids: Array[String] = []

func load_definitions(path: String) -> bool:
	definitions.clear()
	ordered_ids.clear()
	if not FileAccess.file_exists(path):
		push_error("[GlobalEffectDefinitionLibrary] Config not found: %s" % path)
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_error("[GlobalEffectDefinitionLibrary] Cannot open config: %s" % path)
		return false
	var parsed = JSON.parse_string(file.get_as_text())
	if not parsed is Array:
		push_error("[GlobalEffectDefinitionLibrary] Config root must be an array.")
		return false
	for item in parsed:
		if not item is Dictionary:
			continue
		var id := str(item.get("id", ""))
		if id.is_empty():
			continue
		definitions[id] = item.duplicate(true)
		ordered_ids.append(id)
	return not definitions.is_empty()

func has_effect(effect_id: String) -> bool:
	return definitions.has(effect_id)

func get_definition(effect_id: String) -> Dictionary:
	return definitions.get(effect_id, {}).duplicate(true)

func get_all_definitions(include_hidden: bool = true) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for effect_id in ordered_ids:
		var definition: Dictionary = definitions[effect_id]
		if not include_hidden and not bool(definition.get("selectable", true)):
			continue
		result.append(definition.duplicate(true))
	return result

