extends Node2D
class_name MapView

const DEFAULT_TILESET_TEXTURE := "res://assets/MapTile/spritesheet.png"
const DEFAULT_TILESET_PATH := "res://assets/MapTile/map.tres"
const DEFAULT_SOURCE_ID := 0
const LAYER_BASE := "base"
const LAYER_OBSTACLE := "obstacle"
const LAYER_GROUND := "ground"
const DEFAULT_ATLAS_TILE_SIZE := Vector2i(32, 32)
const DEFAULT_TILETYPE_CUSTOM_DATA_LAYER := "瓦片类型"

var map_system
var world

var _tile_sets: Dictionary = {}
var _tile_candidates: Dictionary = {}
var _custom_data_layer_indices: Dictionary = {}
var _tile_layers: Dictionary = {}
var _map_seed: int = 1
var _last_map_path: String = ""

func setup(system) -> void:
	map_system = system
	world = system.world if system else null
	if map_system and not map_system.terrain_changed.is_connected(_on_terrain_changed):
		map_system.terrain_changed.connect(_on_terrain_changed)
	_last_map_path = map_system.current_map_path if map_system else ""
	_map_seed = randi()
	_rebuild_tilemap()
	queue_redraw()

func _on_terrain_changed() -> void:
	if map_system and map_system.current_map_path != _last_map_path:
		_last_map_path = map_system.current_map_path
		_map_seed = randi()
	_rebuild_tilemap()
	queue_redraw()

func _draw() -> void:
	if world == null or map_system == null:
		return
	_draw_grid()
	for cell in _all_cells():
		if map_system.is_destructible(cell):
			var definition: Dictionary = map_system.get_destructible_definition(cell)
			var center: Vector2 = world.cell_to_world(cell)
			var max_health := maxf(1.0, float(definition.get("health", 100.0)))
			var ratio := clampf(map_system.get_destructible_health(cell) / max_health, 0.0, 1.0)
			draw_line(center + Vector2(-10.0, -7.0), center + Vector2(-10.0 + 20.0 * ratio, -7.0), Color(0.95, 0.28, 0.16), 2.0)

func _rebuild_tilemap() -> void:
	if world == null or map_system == null:
		return
	for layer in _tile_layers.values():
		layer.clear()
	for map_layer_id in map_system.get_map_layers():
		for cell in _all_cells():
			var tile_id: int = map_system.get_tile_id(cell, map_layer_id)
			if tile_id == MapSystem.EMPTY_TILE_ID:
				continue
			var visual_tile: Dictionary = map_system.get_visual_tile(cell, map_layer_id) if map_system.has_method("get_visual_tile") else {}
			if not visual_tile.is_empty():
				var visual_layer := _get_visual_tile_layer(map_layer_id, visual_tile.get("tile_set", null))
				visual_layer.set_cell(
					cell,
					int(visual_tile.get("source_id", DEFAULT_SOURCE_ID)),
					visual_tile.get("atlas_coords", Vector2i.ZERO),
					int(visual_tile.get("alternative_tile", 0))
				)
				continue
			var definition: Dictionary = map_system.get_tile_definition(cell, map_layer_id)
			var tileset_path := _tileset_path(definition)
			var tiletype := str(definition.get("tiletype", ""))
			var choice := _pick_tile_candidate(cell, map_layer_id, tile_id, tileset_path, tiletype)
			if choice.is_empty():
				continue
			var tile_layer := _get_tile_layer(map_layer_id, tileset_path)
			tile_layer.set_cell(cell, int(choice["source_id"]), choice["atlas_coords"], int(choice.get("alternative_tile", 0)))

func _get_tile_layer(layer_id: String, tileset_path: String) -> TileMapLayer:
	var key := _layer_key(layer_id, tileset_path)
	if _tile_layers.has(key):
		return _tile_layers[key]
	var layer := TileMapLayer.new()
	layer.name = "TileMap_%s" % layer_id.capitalize()
	if _tile_layers.has(layer.name):
		layer.name = "TileMap_%s_%d" % [layer_id.capitalize(), _tile_layers.size()]
	layer.tile_set = _load_tileset(tileset_path)
	layer.position = world.origin
	layer.z_index = _layer_z_index(layer_id)
	layer.y_sort_enabled = false
	add_child(layer)
	_tile_layers[key] = layer
	return layer

func _get_visual_tile_layer(layer_id: String, tile_set) -> TileMapLayer:
	var resolved_tile_set: TileSet = tile_set if tile_set is TileSet else _load_tileset(DEFAULT_TILESET_PATH)
	var tile_set_key := resolved_tile_set.resource_path if not resolved_tile_set.resource_path.is_empty() else str(resolved_tile_set.get_instance_id())
	var key := _layer_key(layer_id, "scene:%s" % tile_set_key)
	if _tile_layers.has(key):
		return _tile_layers[key]
	var layer := TileMapLayer.new()
	layer.name = "TileMap_%s" % layer_id.capitalize()
	if _tile_layers.has(layer.name):
		layer.name = "TileMap_%s_%d" % [layer_id.capitalize(), _tile_layers.size()]
	layer.tile_set = resolved_tile_set
	layer.position = world.origin
	layer.z_index = _layer_z_index(layer_id)
	layer.y_sort_enabled = false
	add_child(layer)
	_tile_layers[key] = layer
	return layer

func _load_tileset(path: String) -> TileSet:
	var resolved_path := path if not path.is_empty() else DEFAULT_TILESET_PATH
	if _tile_sets.has(resolved_path):
		return _tile_sets[resolved_path]
	var loaded: TileSet = load(resolved_path) if ResourceLoader.exists(resolved_path) else null
	if loaded:
		_tile_sets[resolved_path] = loaded
		return loaded
	var config: Dictionary = map_system.get_tileset_config()
	var tile_set := TileSet.new()
	tile_set.tile_shape = TileSet.TILE_SHAPE_ISOMETRIC
	tile_set.tile_layout = TileSet.TILE_LAYOUT_DIAMOND_DOWN
	tile_set.tile_size = _to_vector2i(config.get("tile_size", [int(world.tile_width), int(world.tile_height)]), Vector2i(int(world.tile_width), int(world.tile_height)))
	var source := TileSetAtlasSource.new()
	source.texture = _load_texture(str(config.get("texture_path", DEFAULT_TILESET_TEXTURE)))
	source.texture_region_size = _to_vector2i(config.get("texture_region_size", DEFAULT_ATLAS_TILE_SIZE), DEFAULT_ATLAS_TILE_SIZE)
	tile_set.add_source(source, int(config.get("source_id", DEFAULT_SOURCE_ID)))
	_tile_sets[resolved_path] = tile_set
	return tile_set

func _pick_tile_candidate(cell: Vector2i, layer_id: String, tile_id: int, tileset_path: String, tiletype: String) -> Dictionary:
	var candidates := _get_tile_candidates(tileset_path, tiletype)
	if candidates.is_empty():
		return {}
	var index := _stable_random_index(cell, layer_id, tile_id, tiletype, candidates.size())
	return candidates[index]

func _get_tile_candidates(tileset_path: String, tiletype: String) -> Array[Dictionary]:
	var key := "%s|%s" % [tileset_path, tiletype]
	if _tile_candidates.has(key):
		return _tile_candidates[key]
	var result: Array[Dictionary] = []
	if tiletype.is_empty():
		_tile_candidates[key] = result
		return result
	var tile_set := _load_tileset(tileset_path)
	var tiletype_layer_id := _custom_data_layer_id(tile_set, tileset_path, _tiletype_custom_data_layer_name())
	var legacy_bool_layer_id := -1
	if tiletype_layer_id < 0:
		legacy_bool_layer_id = _custom_data_layer_id(tile_set, tileset_path, tiletype)
	if tiletype_layer_id < 0 and legacy_bool_layer_id < 0:
		_tile_candidates[key] = result
		push_warning("[MapView] TileSet %s has no tile type CustomDataLayer '%s' and no legacy layer named '%s'." % [tileset_path, _tiletype_custom_data_layer_name(), tiletype])
		return result
	for source_index in range(tile_set.get_source_count()):
		var source_id := tile_set.get_source_id(source_index)
		var source := tile_set.get_source(source_id)
		if not source is TileSetAtlasSource:
			continue
		var atlas_source: TileSetAtlasSource = source
		for tile_index in range(atlas_source.get_tiles_count()):
			var coords := atlas_source.get_tile_id(tile_index)
			var tile_data: TileData = atlas_source.get_tile_data(coords, 0)
			if tile_data and _tile_data_matches_tiletype(tile_data, tiletype, tiletype_layer_id, legacy_bool_layer_id):
				result.append({
					"source_id": source_id,
					"atlas_coords": coords,
					"alternative_tile": 0
				})
	_tile_candidates[key] = result
	if result.is_empty():
		push_warning("[MapView] No tile candidates for tiletype '%s' in %s." % [tiletype, tileset_path])
	return result

func _tiletype_custom_data_layer_name() -> String:
	if map_system:
		return str(map_system.get_tileset_config().get("custom_data_layer", DEFAULT_TILETYPE_CUSTOM_DATA_LAYER))
	return DEFAULT_TILETYPE_CUSTOM_DATA_LAYER

func _tile_data_matches_tiletype(tile_data: TileData, tiletype: String, tiletype_layer_id: int, legacy_bool_layer_id: int) -> bool:
	if tiletype_layer_id >= 0:
		return str(tile_data.get_custom_data_by_layer_id(tiletype_layer_id)) == tiletype
	if legacy_bool_layer_id >= 0:
		return tile_data.get_custom_data_by_layer_id(legacy_bool_layer_id) == true
	return false

func _custom_data_layer_id(tile_set: TileSet, tileset_path: String, layer_name: String) -> int:
	var key := "%s|%s" % [tileset_path, layer_name]
	if _custom_data_layer_indices.has(key):
		return int(_custom_data_layer_indices[key])
	for layer_id in range(tile_set.get_custom_data_layers_count()):
		if tile_set.get_custom_data_layer_name(layer_id) == layer_name:
			_custom_data_layer_indices[key] = layer_id
			return layer_id
	_custom_data_layer_indices[key] = -1
	return -1

func _tileset_path(definition: Dictionary) -> String:
	var path := str(definition.get("tilesetpath", definition.get("tile_set_path", "")))
	if path.is_empty():
		path = str(map_system.get_tileset_config().get("tile_set_path", DEFAULT_TILESET_PATH))
	return path

func _layer_key(layer_id: String, tileset_path: String) -> String:
	return "%s|%s" % [layer_id, tileset_path]

func _layer_z_index(layer_id: String) -> int:
	match layer_id:
		LAYER_BASE:
			return -30
		LAYER_OBSTACLE:
			return -20
		LAYER_GROUND:
			return -10
		_:
			return -5

func _stable_random_index(cell: Vector2i, layer_id: String, tile_id: int, tiletype: String, count: int) -> int:
	if count <= 0:
		return 0
	var hash_value := int(hash("%s:%s:%d:%s:%d:%d" % [_last_map_path, layer_id, tile_id, tiletype, cell.x, cell.y])) ^ _map_seed
	return absi(hash_value) % count

func _all_cells() -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for y in range(world.height):
		for x in range(world.width):
			cells.append(Vector2i(x, y))
	return cells

func _draw_grid() -> void:
	for y in range(0, world.height, 2):
		for x in range(0, world.width, 2):
			var center: Vector2 = world.cell_to_world(Vector2i(x, y))
			var points := _diamond_points(center, 0.5)
			var closed := PackedVector2Array(points)
			closed.append(points[0])
			draw_polyline(closed, Color(0.18, 0.18, 0.18, 0.18), 1.0)

func _diamond_points(center: Vector2, scale: float) -> PackedVector2Array:
	return PackedVector2Array([
		center + Vector2(0, -world.tile_height * scale),
		center + Vector2(world.tile_width * scale, 0),
		center + Vector2(0, world.tile_height * scale),
		center + Vector2(-world.tile_width * scale, 0)
	])

func _load_texture(path: String) -> Texture2D:
	if path.is_empty() or not ResourceLoader.exists(path):
		push_error("[MapView] TileSet texture not found: %s" % path)
		return null
	return load(path)

func _to_vector2i(value, fallback: Vector2i) -> Vector2i:
	if value is Vector2i:
		return value
	if value is Vector2:
		return Vector2i(roundi(value.x), roundi(value.y))
	if value is Array and value.size() >= 2:
		return Vector2i(int(value[0]), int(value[1]))
	return fallback
