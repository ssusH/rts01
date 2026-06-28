extends Node
class_name MapSystem

signal navigation_changed(changed_cells: Array[Vector2i], newly_blocked_cells: Array[Vector2i])
signal terrain_changed
signal tile_entered(actor, cell: Vector2i, tile_id: int, effects: Array)
signal tile_exited(actor, cell: Vector2i, tile_id: int, effects: Array)

const EMPTY_TILE_ID := 0
const FLAG_DESTRUCTIBLE := 1
const LAYER_BASE := "base"
const LAYER_OBSTACLE := "obstacle"
const LAYER_GROUND := "ground"
const MAP_LAYERS := [LAYER_BASE, LAYER_OBSTACLE, LAYER_GROUND]
const EFFECTIVE_LAYER_PRIORITY := [LAYER_GROUND, LAYER_OBSTACLE, LAYER_BASE]
const TILEMAP_NODE_NAMES := {
	LAYER_BASE: "TileMap_Base",
	LAYER_OBSTACLE: "TileMap_Obstacle",
	LAYER_GROUND: "TileMap_Ground"
}
const DEFAULT_TILETYPE_CUSTOM_DATA_LAYER := "瓦片类型"

var world
var current_map_path: String = ""
var current_map_name: String = ""
var current_map_id: String = ""
var current_map_width: int = 0
var current_map_height: int = 0
var tile_definitions: Dictionary = {}
var tileset_config: Dictionary = {}
var tile_ids: Array[int] = []
var _tile_indices: Dictionary = {}
var _legacy_tile_ids: Dictionary = {}
var _tile_ids_by_layer_and_type: Dictionary = {}
var _layer_tile_type_indices: Dictionary = {}
var _layer_visual_tiles: Dictionary = {}
var _tile_type_indices := PackedInt32Array()
var _tile_flags := PackedInt32Array()
var _speed_multipliers := PackedFloat32Array()
var _damage_per_second := PackedFloat32Array()
var _destructible_health: Dictionary = {}
var _terrain_revision: int = 0
var _rng := RandomNumberGenerator.new()

func setup(grid_world, tile_definition_path: String, map_paths: Array[String]) -> bool:
	world = grid_world
	if world == null or not _load_tile_definitions(tile_definition_path):
		return false
	if map_paths.is_empty():
		push_error("[MapSystem] No map paths configured.")
		return false
	_rng.randomize()
	return load_map(map_paths[_rng.randi_range(0, map_paths.size() - 1)])

func load_map(path: String) -> bool:
	if path.ends_with(".tscn") or path.ends_with(".scn"):
		return _load_scene_map(path)
	var data = _load_json_dictionary(path)
	if data == null:
		return false
	var map_width := int(data.get("width", world.width))
	var map_height := int(data.get("height", world.height))
	if map_width <= 0 or map_height <= 0:
		push_error("[MapSystem] Map size must be positive: %s" % path)
		return false
	if map_width > world.width or map_height > world.height:
		push_error("[MapSystem] Map size %dx%d exceeds the navigation grid %dx%d: %s" % [map_width, map_height, world.width, world.height, path])
		return false
	current_map_path = path
	current_map_id = str(data.get("id", path.get_basename().get_file()))
	current_map_name = str(data.get("name", path.get_file()))
	current_map_width = map_width
	current_map_height = map_height
	_reset_tiles()
	if data.has("layers"):
		if not _apply_layer_rows(data.get("layers", {})):
			return false
	else:
		if not _apply_legacy_tile_rows(data.get("tiles", [])):
			return false
	_recompute_all_runtime()
	_apply_tiles_to_world()
	_emit_full_terrain_changed()
	return true

func save_map(path: String = "") -> bool:
	var save_path := path if not path.is_empty() else current_map_path
	if save_path.is_empty():
		push_error("[MapSystem] Cannot save map without a path.")
		return false
	var file := FileAccess.open(save_path, FileAccess.WRITE)
	if file == null:
		push_error("[MapSystem] Cannot open map for writing: %s" % save_path)
		return false
	file.store_string(JSON.stringify(get_map_data(), "\t"))
	return true

func get_map_data() -> Dictionary:
	var layers := {}
	for layer_id in MAP_LAYERS:
		layers[layer_id] = _serialize_layer_rows(layer_id)
	return {
		"id": current_map_id,
		"name": current_map_name,
		"width": current_map_width if current_map_width > 0 else world.width,
		"height": current_map_height if current_map_height > 0 else world.height,
		"layers": layers
	}

func get_map_layers() -> Array[String]:
	var result: Array[String] = []
	for layer_id in MAP_LAYERS:
		result.append(layer_id)
	return result

func is_valid_layer(layer_id: String) -> bool:
	return MAP_LAYERS.has(layer_id)

func get_terrain_revision() -> int:
	return _terrain_revision

func get_tile_type_indices_copy() -> PackedInt32Array:
	return _tile_type_indices.duplicate()

func get_tile_flags_copy() -> PackedInt32Array:
	return _tile_flags.duplicate()

func get_speed_multipliers_copy() -> PackedFloat32Array:
	return _speed_multipliers.duplicate()

func get_damage_per_second_copy() -> PackedFloat32Array:
	return _damage_per_second.duplicate()

func get_tile_definition(cell: Vector2i, layer_id: String = "") -> Dictionary:
	return tile_definitions.get(get_tile_id(cell, layer_id), {})

func get_tile_definition_by_id(tile_id: int) -> Dictionary:
	return tile_definitions.get(tile_id, {})

func get_destructible_definition(cell: Vector2i) -> Dictionary:
	var layer_id := _find_destructible_layer(cell)
	return get_tile_definition(cell, layer_id) if not layer_id.is_empty() else {}

func get_tileset_config() -> Dictionary:
	return tileset_config

func get_tile_id(cell: Vector2i, layer_id: String = "") -> int:
	if not world.is_inside(cell):
		return EMPTY_TILE_ID
	if layer_id.is_empty():
		return tile_ids[_tile_type_indices[world.index(cell)]]
	if not _layer_tile_type_indices.has(layer_id):
		return EMPTY_TILE_ID
	var layer_indices: PackedInt32Array = _layer_tile_type_indices[layer_id]
	return tile_ids[layer_indices[world.index(cell)]]

func get_layer_tile_ids(cell: Vector2i) -> Dictionary:
	var result := {}
	for layer_id in MAP_LAYERS:
		result[layer_id] = get_tile_id(cell, layer_id)
	return result

func get_speed_multiplier(cell: Vector2i) -> float:
	return _speed_multipliers[world.index(cell)] if world.is_inside(cell) else 1.0

func get_damage_per_second(cell: Vector2i) -> float:
	return _damage_per_second[world.index(cell)] if world.is_inside(cell) else 0.0

func get_enter_effects(cell: Vector2i) -> Array:
	return _get_tile_effects(cell, "on_enter")

func get_exit_effects(cell: Vector2i) -> Array:
	return _get_tile_effects(cell, "on_exit")

func notify_tile_entered(actor, cell: Vector2i) -> void:
	if not world.is_inside(cell):
		return
	var effects := get_enter_effects(cell)
	if not effects.is_empty():
		tile_entered.emit(actor, cell, get_tile_id(cell), effects)

func notify_tile_exited(actor, cell: Vector2i) -> void:
	if not world.is_inside(cell):
		return
	var effects := get_exit_effects(cell)
	if not effects.is_empty():
		tile_exited.emit(actor, cell, get_tile_id(cell), effects)

func is_destructible(cell: Vector2i) -> bool:
	return world.is_inside(cell) and (_tile_flags[world.index(cell)] & FLAG_DESTRUCTIBLE) != 0

func get_destructible_health(cell: Vector2i) -> float:
	return float(_destructible_health.get(world.index(cell), 0.0)) if world.is_inside(cell) else 0.0

func damage_destructible(cell: Vector2i, damage: float) -> bool:
	if damage <= 0.0 or not is_destructible(cell):
		return false
	var idx: int = world.index(cell)
	var remaining := float(_destructible_health.get(idx, 0.0)) - damage
	if remaining > 0.0:
		_destructible_health[idx] = remaining
		return false
	return not _destroy_destructible_indices([idx]).is_empty()

func apply_destructible_damage_accum(damage_accum: PackedInt32Array, damage_scale: int) -> Array[Vector2i]:
	var destroyed_indices: Array[int] = []
	if damage_scale <= 0:
		return []
	for idx_value in _destructible_health.keys():
		var idx := int(idx_value)
		if idx >= damage_accum.size() or damage_accum[idx] <= 0:
			continue
		var remaining := float(_destructible_health[idx]) - float(damage_accum[idx]) / float(damage_scale)
		if remaining <= 0.0:
			destroyed_indices.append(idx)
		else:
			_destructible_health[idx] = remaining
	return _destroy_destructible_indices(destroyed_indices)

func find_destructible_near(cell: Vector2i) -> Vector2i:
	if is_destructible(cell):
		return cell
	for y in range(-1, 2):
		for x in range(-1, 2):
			var neighbor := cell + Vector2i(x, y)
			if is_destructible(neighbor):
				return neighbor
	return Vector2i(-1, -1)

func get_non_empty_cells() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for idx in range(_tile_type_indices.size()):
		var cell: Vector2i = world.cell_from_index(idx)
		for layer_id in MAP_LAYERS:
			if get_tile_id(cell, layer_id) != EMPTY_TILE_ID:
				result.append(cell)
				break
	return result

func get_render_cells(layer_id: String = "") -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for idx in range(_tile_type_indices.size()):
		var cell: Vector2i = world.cell_from_index(idx)
		if layer_id.is_empty():
			for map_layer in MAP_LAYERS:
				if get_tile_id(cell, map_layer) != EMPTY_TILE_ID:
					result.append(cell)
					break
		elif get_tile_id(cell, layer_id) != EMPTY_TILE_ID:
			result.append(cell)
	return result

func set_tile(cell: Vector2i, tile_id, overrides: Dictionary = {}) -> bool:
	var numeric_id := _tile_id_from_source(tile_id)
	return set_layer_tile(cell, _default_layer_for_tile(numeric_id), numeric_id, overrides)

func set_layer_tile(cell: Vector2i, layer_id: String, tile_id, overrides: Dictionary = {}) -> bool:
	var numeric_id := _tile_id_from_source(tile_id)
	if not world.is_inside(cell) or not is_valid_layer(layer_id) or not _tile_indices.has(numeric_id):
		return false
	var was_blocked: bool = world.is_blocked(cell)
	_write_layer_tile(cell, layer_id, numeric_id, overrides)
	_recompute_cell_runtime(cell)
	_apply_tile_to_world(cell)
	_emit_cells_changed([cell], was_blocked)
	return true

func set_region(rect: Rect2i, tile_id, overrides: Dictionary = {}) -> bool:
	var numeric_id := _tile_id_from_source(tile_id)
	return set_layer_region(rect, _default_layer_for_tile(numeric_id), numeric_id, overrides)

func set_layer_region(rect: Rect2i, layer_id: String, tile_id, overrides: Dictionary = {}) -> bool:
	var numeric_id := _tile_id_from_source(tile_id)
	if not is_valid_layer(layer_id) or not _tile_indices.has(numeric_id):
		return false
	var changed_cells: Array[Vector2i] = []
	var newly_blocked_cells: Array[Vector2i] = []
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var cell := Vector2i(x, y)
			if not world.is_inside(cell):
				continue
			var was_blocked: bool = world.is_blocked(cell)
			_write_layer_tile(cell, layer_id, numeric_id, overrides)
			_recompute_cell_runtime(cell)
			_apply_tile_to_world(cell)
			changed_cells.append(cell)
			if not was_blocked and world.is_blocked(cell):
				newly_blocked_cells.append(cell)
	if changed_cells.is_empty():
		return false
	_terrain_revision += 1
	terrain_changed.emit()
	navigation_changed.emit(changed_cells, newly_blocked_cells)
	return true

func _load_tile_definitions(path: String) -> bool:
	var data = _load_json_dictionary(path)
	if data == null:
		return false
	tileset_config = data.get("tileset", {}).duplicate(true) if data.get("tileset", {}) is Dictionary else {}
	tile_definitions.clear()
	tile_ids.clear()
	_tile_indices.clear()
	_legacy_tile_ids.clear()
	_tile_ids_by_layer_and_type.clear()
	tile_ids.append(EMPTY_TILE_ID)
	_tile_indices[EMPTY_TILE_ID] = 0
	tile_definitions[EMPTY_TILE_ID] = {
		"id": EMPTY_TILE_ID,
		"layer": LAYER_GROUND,
		"tiletype": "",
		"tilesetpath": "",
		"navigation_cost": 1.0,
		"blocks_navigation": false,
		"destructible": false,
		"health": 0.0,
		"on_enter": [],
		"on_exit": []
	}
	for definition in data.get("tile_types", []):
		if not definition is Dictionary:
			continue
		var tile_id := int(definition.get("id", EMPTY_TILE_ID))
		if tile_id <= EMPTY_TILE_ID:
			continue
		if _tile_indices.has(tile_id):
			push_error("[MapSystem] Duplicate tile type id: %d" % tile_id)
			return false
		_tile_indices[tile_id] = tile_ids.size()
		tile_ids.append(tile_id)
		var normalized: Dictionary = definition.duplicate(true)
		normalized["id"] = tile_id
		normalized["layer"] = _normalize_layer(str(normalized.get("layer", normalized.get("map_layer", LAYER_GROUND))))
		normalized["tiletype"] = str(normalized.get("tiletype", normalized.get("tile_type", "")))
		normalized["tilesetpath"] = str(normalized.get("tilesetpath", normalized.get("tile_set_path", tileset_config.get("tile_set_path", ""))))
		normalized["navigation_cost"] = maxf(0.01, float(normalized.get("navigation_cost", 1.0)))
		normalized["destructible"] = _as_bool(normalized.get("destructible", normalized.get("destructble", false)))
		normalized["health"] = maxf(0.0, float(normalized.get("health", 0.0)))
		normalized["blocks_navigation"] = _as_bool(normalized.get("blocks_navigation", _default_blocks_navigation(normalized)))
		if not normalized.get("on_enter", []) is Array:
			normalized["on_enter"] = [normalized["on_enter"]]
		if not normalized.get("on_exit", []) is Array:
			normalized["on_exit"] = [normalized["on_exit"]]
		tile_definitions[tile_id] = normalized
		var legacy_id := str(definition.get("legacy_id", definition.get("name", "")))
		if not legacy_id.is_empty():
			_legacy_tile_ids[legacy_id] = tile_id
		var layer_and_type_key := _layer_type_key(str(normalized["layer"]), str(normalized["tiletype"]))
		if not str(normalized["tiletype"]).is_empty():
			_tile_ids_by_layer_and_type[layer_and_type_key] = tile_id
	return tile_ids.size() > 1

func _reset_tiles() -> void:
	if current_map_width <= 0:
		current_map_width = world.width
	if current_map_height <= 0:
		current_map_height = world.height
	var count: int = world.width * world.height
	_layer_tile_type_indices.clear()
	_layer_visual_tiles.clear()
	for layer_id in MAP_LAYERS:
		var layer_indices := PackedInt32Array()
		layer_indices.resize(count)
		layer_indices.fill(0)
		_layer_tile_type_indices[layer_id] = layer_indices
		_layer_visual_tiles[layer_id] = {}
	_tile_type_indices.resize(count)
	_tile_type_indices.fill(0)
	_tile_flags.resize(count)
	_tile_flags.fill(0)
	_speed_multipliers.resize(count)
	_speed_multipliers.fill(1.0)
	_damage_per_second.resize(count)
	_damage_per_second.fill(0.0)
	_destructible_health.clear()

func _apply_layer_rows(layers) -> bool:
	if not layers is Dictionary:
		push_error("[MapSystem] Map layers must be an object.")
		return false
	for layer_id in MAP_LAYERS:
		if not layers.has(layer_id):
			continue
		if not _apply_single_layer_rows(layer_id, layers[layer_id]):
			return false
	return true

func _apply_single_layer_rows(layer_id: String, rows) -> bool:
	if not rows is Array or rows.size() != current_map_height:
		push_error("[MapSystem] Map layer '%s' must contain exactly %d rows." % [layer_id, current_map_height])
		return false
	for y in range(current_map_height):
		var row = rows[y]
		if not row is Array or row.size() != current_map_width:
			push_error("[MapSystem] Map layer '%s' row %d must contain exactly %d cells." % [layer_id, y, current_map_width])
			return false
		for x in range(current_map_width):
			var source = row[x]
			var tile_id := _tile_id_from_source(source)
			if not _tile_indices.has(tile_id):
				push_error("[MapSystem] Unknown tile type id '%s' at %s (%d, %d)." % [str(tile_id), layer_id, x, y])
				return false
			_write_layer_tile(Vector2i(x, y), layer_id, tile_id, source if source is Dictionary else {})
	return true

func _apply_legacy_tile_rows(rows) -> bool:
	if not rows is Array or rows.size() != current_map_height:
		push_error("[MapSystem] Map tiles must contain exactly %d rows." % current_map_height)
		return false
	for y in range(current_map_height):
		var row = rows[y]
		if not row is Array or row.size() != current_map_width:
			push_error("[MapSystem] Map row %d must contain exactly %d cells." % [y, current_map_width])
			return false
		for x in range(current_map_width):
			var source = row[x]
			var tile_id := _tile_id_from_source(source)
			if not _tile_indices.has(tile_id):
				push_error("[MapSystem] Unknown tile type id '%s' at (%d, %d)." % [str(tile_id), x, y])
				return false
			_write_layer_tile(Vector2i(x, y), _default_layer_for_tile(tile_id), tile_id, source if source is Dictionary else {})
	return true

func _load_scene_map(path: String) -> bool:
	var packed_scene: PackedScene = load(path) if ResourceLoader.exists(path) else null
	if packed_scene == null:
		push_error("[MapSystem] Map scene not found: %s" % path)
		return false
	var scene_root := packed_scene.instantiate()
	if scene_root == null:
		push_error("[MapSystem] Cannot instantiate map scene: %s" % path)
		return false
	var tile_layers := _collect_scene_tile_layers(scene_root)
	if tile_layers.is_empty():
		scene_root.free()
		push_error("[MapSystem] Map scene has no TileMap_Base/TileMap_Obstacle/TileMap_Ground layers: %s" % path)
		return false
	var used_rect := _combined_tilemap_used_rect(tile_layers)
	if used_rect.size.x <= 0 or used_rect.size.y <= 0:
		scene_root.free()
		push_error("[MapSystem] Map scene has no used cells: %s" % path)
		return false
	if used_rect.size.x > world.width or used_rect.size.y > world.height:
		scene_root.free()
		push_error("[MapSystem] Map scene size %dx%d exceeds the navigation grid %dx%d: %s" % [used_rect.size.x, used_rect.size.y, world.width, world.height, path])
		return false
	current_map_path = path
	current_map_id = path.get_file().get_basename()
	current_map_name = path.get_file().get_basename()
	current_map_width = used_rect.size.x
	current_map_height = used_rect.size.y
	_reset_tiles()
	if not _apply_scene_tile_layers(tile_layers, used_rect):
		scene_root.free()
		return false
	scene_root.free()
	_recompute_all_runtime()
	_apply_tiles_to_world()
	_emit_full_terrain_changed()
	return true

func _collect_scene_tile_layers(scene_root: Node) -> Dictionary:
	var result := {}
	for layer_id in MAP_LAYERS:
		var node_name := str(TILEMAP_NODE_NAMES[layer_id])
		var node := _find_child_by_name(scene_root, node_name)
		if node is TileMapLayer:
			result[layer_id] = node
	return result

func _combined_tilemap_used_rect(tile_layers: Dictionary) -> Rect2i:
	var has_rect := false
	var combined := Rect2i()
	for layer_id in MAP_LAYERS:
		if not tile_layers.has(layer_id):
			continue
		var tile_layer: TileMapLayer = tile_layers[layer_id]
		var rect := tile_layer.get_used_rect()
		if rect.size.x <= 0 or rect.size.y <= 0:
			continue
		if not has_rect:
			combined = rect
			has_rect = true
		else:
			combined = combined.merge(rect)
	return combined

func _apply_scene_tile_layers(tile_layers: Dictionary, used_rect: Rect2i) -> bool:
	for layer_id in MAP_LAYERS:
		if not tile_layers.has(layer_id):
			continue
		var tile_layer: TileMapLayer = tile_layers[layer_id]
		var used_cells := tile_layer.get_used_cells()
		for source_cell in used_cells:
			var cell := Vector2i(source_cell.x - used_rect.position.x, source_cell.y - used_rect.position.y)
			if not world.is_inside(cell):
				continue
			var tile_id := _tile_id_from_tilemap_cell(tile_layer, layer_id, source_cell)
			if tile_id == EMPTY_TILE_ID:
				continue
			if not _tile_indices.has(tile_id):
				push_error("[MapSystem] Unknown tile type id '%s' at %s %s in %s." % [str(tile_id), layer_id, str(source_cell), current_map_path])
				return false
			_write_layer_tile(cell, layer_id, tile_id, {})
			_write_visual_tile(cell, layer_id, tile_layer, source_cell)
	return true

func _tile_id_from_tilemap_cell(tile_layer: TileMapLayer, layer_id: String, cell: Vector2i) -> int:
	var tiletype := _tiletype_from_tilemap_cell(tile_layer, cell)
	if tiletype.is_empty():
		return EMPTY_TILE_ID
	var key := _layer_type_key(layer_id, tiletype)
	if _tile_ids_by_layer_and_type.has(key):
		return int(_tile_ids_by_layer_and_type[key])
	push_warning("[MapSystem] No tile definition for layer=%s tiletype=%s. Cell will be ignored." % [layer_id, tiletype])
	return EMPTY_TILE_ID

func _tiletype_from_tilemap_cell(tile_layer: TileMapLayer, cell: Vector2i) -> String:
	var source_id := tile_layer.get_cell_source_id(cell)
	if source_id < 0 or tile_layer.tile_set == null:
		return ""
	var atlas_coords := tile_layer.get_cell_atlas_coords(cell)
	var alternative_tile := tile_layer.get_cell_alternative_tile(cell)
	var source := tile_layer.tile_set.get_source(source_id)
	if not source is TileSetAtlasSource:
		return ""
	var tile_data: TileData = (source as TileSetAtlasSource).get_tile_data(atlas_coords, alternative_tile)
	if tile_data == null:
		return ""
	var layer_id := _tiletype_custom_data_layer_id(tile_layer.tile_set)
	if layer_id < 0:
		return ""
	return str(tile_data.get_custom_data_by_layer_id(layer_id))

func _tiletype_custom_data_layer_id(tile_set: TileSet) -> int:
	var preferred_names: Array[String] = []
	var configured := str(tileset_config.get("custom_data_layer", ""))
	if not configured.is_empty():
		preferred_names.append(configured)
	for fallback_name in ["用户数据", DEFAULT_TILETYPE_CUSTOM_DATA_LAYER]:
		if not preferred_names.has(fallback_name):
			preferred_names.append(fallback_name)
	for layer_name in preferred_names:
		for layer_id in range(tile_set.get_custom_data_layers_count()):
			if tile_set.get_custom_data_layer_name(layer_id) == layer_name:
				return layer_id
	return -1

func _write_visual_tile(cell: Vector2i, layer_id: String, tile_layer: TileMapLayer, source_cell: Vector2i) -> void:
	var visual_tiles: Dictionary = _layer_visual_tiles.get(layer_id, {})
	visual_tiles[world.index(cell)] = {
		"source_id": tile_layer.get_cell_source_id(source_cell),
		"atlas_coords": tile_layer.get_cell_atlas_coords(source_cell),
		"alternative_tile": tile_layer.get_cell_alternative_tile(source_cell),
		"tile_set": tile_layer.tile_set
	}
	_layer_visual_tiles[layer_id] = visual_tiles

func get_visual_tile(cell: Vector2i, layer_id: String) -> Dictionary:
	if not world.is_inside(cell) or not _layer_visual_tiles.has(layer_id):
		return {}
	var visual_tiles: Dictionary = _layer_visual_tiles[layer_id]
	return visual_tiles.get(world.index(cell), {})

func _find_child_by_name(node: Node, child_name: String) -> Node:
	if node.name == child_name:
		return node
	for child in node.get_children():
		var found := _find_child_by_name(child, child_name)
		if found:
			return found
	return null

func _tile_id_from_source(source) -> int:
	if source == null:
		return EMPTY_TILE_ID
	if source is Dictionary:
		return _tile_id_from_source(source.get("id", source.get("type", EMPTY_TILE_ID)))
	if source is int or source is float:
		return int(source)
	var raw := str(source)
	if raw.is_valid_int():
		return int(raw)
	return int(_legacy_tile_ids.get(raw, EMPTY_TILE_ID))

func _layer_type_key(layer_id: String, tiletype: String) -> String:
	return "%s|%s" % [layer_id, tiletype]

func _write_layer_tile(cell: Vector2i, layer_id: String, tile_id: int, overrides: Dictionary) -> void:
	var idx: int = world.index(cell)
	var layer_indices: PackedInt32Array = _layer_tile_type_indices[layer_id]
	layer_indices[idx] = int(_tile_indices[tile_id])
	_layer_tile_type_indices[layer_id] = layer_indices
	var definition: Dictionary = tile_definitions[tile_id]
	if _as_bool(definition.get("destructible", false)):
		_destructible_health[idx] = maxf(1.0, float(overrides.get("health", definition.get("health", 100.0))))

func _recompute_all_runtime() -> void:
	for idx in range(_tile_type_indices.size()):
		_recompute_cell_runtime(world.cell_from_index(idx))

func _recompute_cell_runtime(cell: Vector2i) -> void:
	var idx: int = world.index(cell)
	var effective_tile_id := _effective_tile_id(cell)
	_tile_type_indices[idx] = int(_tile_indices[effective_tile_id])
	var blocks_navigation := false
	var navigation_cost := 1.0
	var speed_multiplier := 1.0
	var damage_per_second := 0.0
	var has_destructible := false
	var destructible_default_health := 100.0
	for layer_id in MAP_LAYERS:
		var definition: Dictionary = get_tile_definition(cell, layer_id)
		blocks_navigation = blocks_navigation or _as_bool(definition.get("blocks_navigation", false))
		navigation_cost = maxf(navigation_cost, maxf(0.01, float(definition.get("navigation_cost", 1.0))))
		speed_multiplier = minf(speed_multiplier, clampf(float(definition.get("speed_multiplier", 1.0)), 0.01, 1.0))
		damage_per_second += maxf(0.0, float(definition.get("damage_per_second", 0.0)))
		if _as_bool(definition.get("destructible", false)):
			has_destructible = true
			destructible_default_health = maxf(1.0, float(definition.get("health", 100.0)))
	_tile_flags[idx] = FLAG_DESTRUCTIBLE if has_destructible else 0
	_speed_multipliers[idx] = speed_multiplier
	_damage_per_second[idx] = damage_per_second
	if has_destructible:
		if not _destructible_health.has(idx):
			_destructible_health[idx] = destructible_default_health
	else:
		_destructible_health.erase(idx)

func _apply_tiles_to_world() -> void:
	for idx in range(_tile_type_indices.size()):
		_apply_tile_to_world(world.cell_from_index(idx))

func _apply_tile_to_world(cell: Vector2i) -> void:
	var blocks_navigation := false
	var navigation_cost := 1.0
	for layer_id in MAP_LAYERS:
		var definition: Dictionary = get_tile_definition(cell, layer_id)
		blocks_navigation = blocks_navigation or _as_bool(definition.get("blocks_navigation", false))
		navigation_cost = maxf(navigation_cost, maxf(0.01, float(definition.get("navigation_cost", 1.0))))
	world.set_blocked(cell, blocks_navigation)
	world.set_cost(cell, navigation_cost)

func _destroy_destructible_indices(indices: Array[int]) -> Array[Vector2i]:
	var changed_cells: Array[Vector2i] = []
	for idx in indices:
		if not _destructible_health.has(idx):
			continue
		var cell: Vector2i = world.cell_from_index(idx)
		var layer_id := _find_destructible_layer(cell)
		if layer_id.is_empty():
			_destructible_health.erase(idx)
			continue
		_destructible_health.erase(idx)
		_write_layer_tile(cell, layer_id, EMPTY_TILE_ID, {})
		_recompute_cell_runtime(cell)
		_apply_tile_to_world(cell)
		changed_cells.append(cell)
	if not changed_cells.is_empty():
		_terrain_revision += 1
		terrain_changed.emit()
		navigation_changed.emit(changed_cells, [])
	return changed_cells

func _get_tile_effects(cell: Vector2i, key: String) -> Array:
	if not world.is_inside(cell):
		return []
	var result: Array = []
	for layer_id in MAP_LAYERS:
		var effects = get_tile_definition(cell, layer_id).get(key, [])
		if effects is Array:
			result.append_array(effects)
		elif effects != null:
			result.append(effects)
	return result

func _effective_tile_id(cell: Vector2i) -> int:
	for layer_id in EFFECTIVE_LAYER_PRIORITY:
		var tile_id := get_tile_id(cell, layer_id)
		if tile_id != EMPTY_TILE_ID:
			return tile_id
	return get_tile_id(cell, LAYER_BASE)

func _find_destructible_layer(cell: Vector2i) -> String:
	if not world.is_inside(cell):
		return ""
	for layer_id in EFFECTIVE_LAYER_PRIORITY:
		if _as_bool(get_tile_definition(cell, layer_id).get("destructible", false)):
			return layer_id
	return ""

func _default_layer_for_tile(tile_id: int) -> String:
	return str(tile_definitions.get(tile_id, {}).get("layer", LAYER_GROUND))

func _normalize_layer(layer_id: String) -> String:
	if is_valid_layer(layer_id):
		return layer_id
	match layer_id:
		"地基层":
			return LAYER_BASE
		"阻挡层":
			return LAYER_OBSTACLE
		"地面层":
			return LAYER_GROUND
		_:
			return LAYER_GROUND

func _default_blocks_navigation(definition: Dictionary) -> bool:
	var tiletype := str(definition.get("tiletype", ""))
	return _as_bool(definition.get("destructible", definition.get("destructble", false))) or str(definition.get("layer", "")) == LAYER_OBSTACLE or tiletype.contains("阻挡")

func _as_bool(value) -> bool:
	if value is bool:
		return value
	if value is int or value is float:
		return float(value) != 0.0
	var text := str(value).to_lower()
	return text == "true" or text == "1" or text == "yes" or text == "on"

func _serialize_layer_rows(layer_id: String) -> Array:
	var rows: Array = []
	var map_width: int = current_map_width if current_map_width > 0 else int(world.width)
	var map_height: int = current_map_height if current_map_height > 0 else int(world.height)
	for y in range(map_height):
		var row: Array = []
		for x in range(map_width):
			row.append(get_tile_id(Vector2i(x, y), layer_id))
		rows.append(row)
	return rows

func _emit_full_terrain_changed() -> void:
	_terrain_revision += 1
	terrain_changed.emit()
	var changed_cells: Array[Vector2i] = []
	var blocked_cells: Array[Vector2i] = []
	for idx in range(_tile_type_indices.size()):
		var cell: Vector2i = world.cell_from_index(idx)
		changed_cells.append(cell)
		if world.is_blocked(cell):
			blocked_cells.append(cell)
	navigation_changed.emit(changed_cells, blocked_cells)

func _emit_cells_changed(changed_cells: Array[Vector2i], was_blocked: bool) -> void:
	_terrain_revision += 1
	terrain_changed.emit()
	var newly_blocked_cells: Array[Vector2i] = []
	if changed_cells.size() == 1 and not was_blocked and world.is_blocked(changed_cells[0]):
		newly_blocked_cells.append(changed_cells[0])
	navigation_changed.emit(changed_cells, newly_blocked_cells)

func _load_json_dictionary(path: String):
	if not FileAccess.file_exists(path):
		push_error("[MapSystem] Map data not found: %s" % path)
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	var parsed = JSON.parse_string(file.get_as_text()) if file else null
	if not parsed is Dictionary:
		push_error("[MapSystem] JSON root must be an object: %s" % path)
		return null
	return parsed
