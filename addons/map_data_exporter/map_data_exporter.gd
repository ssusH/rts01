@tool
extends RefCounted

const TILE_DEFINITION_PATH := "res://assets/JsonData/MapSystem/tile_types.json"
const MAP_OUTPUT_DIR := "res://assets/JsonData/MapSystem/maps"
const DEFAULT_CUSTOM_DATA_LAYER := "瓦片类型"
const MAP_LAYERS := ["base", "obstacle", "ground"]
const TILEMAP_NODE_NAMES := {
	"base": "TileMap_Base",
	"obstacle": "TileMap_Obstacle",
	"ground": "TileMap_Ground"
}

var error_message := ""

func export_scene_to_file(scene_path: String, map_name: String) -> Dictionary:
	error_message = ""
	var normalized_scene_path := normalize_res_path(scene_path)
	if normalized_scene_path.is_empty() or not normalized_scene_path.ends_with(".tscn"):
		return _fail("请输入 .tscn 场景路径。")
	if not ResourceLoader.exists(normalized_scene_path):
		return _fail("场景不存在：%s" % normalized_scene_path)
	var clean_map_name := map_name.strip_edges()
	if clean_map_name.is_empty():
		return _fail("请输入地图名。")

	var context := load_tile_context()
	if context.is_empty():
		return _fail(error_message)

	var packed_scene: PackedScene = load(normalized_scene_path)
	if packed_scene == null:
		return _fail("无法读取场景：%s" % normalized_scene_path)
	var scene_root := packed_scene.instantiate()
	if scene_root == null:
		return _fail("无法实例化场景：%s" % normalized_scene_path)

	var map_data := build_map_data(scene_root, clean_map_name, context)
	scene_root.free()
	if map_data.is_empty():
		return _fail(error_message)

	var map_id := make_map_id(clean_map_name, normalized_scene_path)
	map_data["id"] = map_id
	var output_path := "%s/%s.json" % [MAP_OUTPUT_DIR, map_id]
	var file := FileAccess.open(output_path, FileAccess.WRITE)
	if file == null:
		return _fail("无法写入 %s" % output_path)
	file.store_string(JSON.stringify(map_data, "\t", false))
	file.close()
	return {
		"ok": true,
		"output_path": output_path,
		"map_data": map_data
	}

func load_tile_context() -> Dictionary:
	error_message = ""
	if not FileAccess.file_exists(TILE_DEFINITION_PATH):
		error_message = "找不到瓦片类型配置：%s" % TILE_DEFINITION_PATH
		return {}
	var file := FileAccess.open(TILE_DEFINITION_PATH, FileAccess.READ)
	var parsed = JSON.parse_string(file.get_as_text()) if file else null
	if not parsed is Dictionary:
		error_message = "瓦片类型配置根节点必须是对象。"
		return {}
	var tileset_config: Dictionary = parsed.get("tileset", {}) if parsed.get("tileset", {}) is Dictionary else {}
	var custom_data_layer := str(tileset_config.get("custom_data_layer", DEFAULT_CUSTOM_DATA_LAYER))
	var tile_id_by_layer_and_type := {}
	for definition in parsed.get("tile_types", []):
		if not definition is Dictionary:
			continue
		var tile_id := int(definition.get("id", 0))
		var layer_id := str(definition.get("layer", ""))
		var tiletype := str(definition.get("tiletype", ""))
		if tile_id <= 0 or layer_id.is_empty() or tiletype.is_empty():
			continue
		tile_id_by_layer_and_type["%s|%s" % [layer_id, tiletype]] = tile_id
	return {
		"custom_data_layer": custom_data_layer,
		"tile_id_by_layer_and_type": tile_id_by_layer_and_type
	}

func build_map_data(scene_root: Node, map_name: String, tile_context: Dictionary) -> Dictionary:
	error_message = ""
	var tile_layers := {}
	for layer_id in MAP_LAYERS:
		var node_name := str(TILEMAP_NODE_NAMES[layer_id])
		var tile_layer := find_child_by_name(scene_root, node_name)
		if tile_layer == null:
			error_message = "场景中缺少节点 %s。" % node_name
			return {}
		if not tile_layer is TileMapLayer:
			error_message = "节点 %s 不是 TileMapLayer。" % node_name
			return {}
		tile_layers[layer_id] = tile_layer

	var used_rect := combined_used_rect(tile_layers)
	if used_rect.size.x <= 0 or used_rect.size.y <= 0:
		error_message = "三个地图层都没有已绘制瓦片。"
		return {}

	var layers := {}
	for layer_id in MAP_LAYERS:
		var tile_layer: TileMapLayer = tile_layers[layer_id]
		var rows: Array = []
		for y in range(used_rect.position.y, used_rect.end.y):
			var row: Array = []
			for x in range(used_rect.position.x, used_rect.end.x):
				row.append(cell_to_tile_type_id(tile_layer, layer_id, Vector2i(x, y), tile_context))
				if not error_message.is_empty():
					return {}
			rows.append(row)
		layers[layer_id] = rows

	return {
		"id": "",
		"name": map_name,
		"width": used_rect.size.x,
		"height": used_rect.size.y,
		"layers": layers
	}

func combined_used_rect(tile_layers: Dictionary) -> Rect2i:
	var has_rect := false
	var combined := Rect2i()
	for layer_id in MAP_LAYERS:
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

func cell_to_tile_type_id(tile_layer: TileMapLayer, layer_id: String, cell: Vector2i, tile_context: Dictionary) -> int:
	var source_id := tile_layer.get_cell_source_id(cell)
	if source_id < 0:
		return 0
	var atlas_coords := tile_layer.get_cell_atlas_coords(cell)
	var alternative_tile := tile_layer.get_cell_alternative_tile(cell)
	var tile_set := tile_layer.tile_set
	if tile_set == null:
		error_message = "%s 没有配置 TileSet。" % tile_layer.name
		return 0
	var tiletype := tiletype_from_tileset(tile_set, source_id, atlas_coords, alternative_tile, str(tile_context["custom_data_layer"]))
	if tiletype.is_empty():
		error_message = "%s 的格子 %s 没有配置 CustomDataLayer '%s'。" % [tile_layer.name, str(cell), tile_context["custom_data_layer"]]
		return 0
	var key := "%s|%s" % [layer_id, tiletype]
	var tile_id_by_layer_and_type: Dictionary = tile_context["tile_id_by_layer_and_type"]
	if not tile_id_by_layer_and_type.has(key):
		error_message = "tile_types.json 中没有 layer=%s, tiletype=%s 的数字 id。" % [layer_id, tiletype]
		return 0
	return int(tile_id_by_layer_and_type[key])

func tiletype_from_tileset(tile_set: TileSet, source_id: int, atlas_coords: Vector2i, alternative_tile: int, custom_data_layer: String) -> String:
	var custom_layer_id := custom_data_layer_id(tile_set, custom_data_layer)
	if custom_layer_id < 0:
		return ""
	var source := tile_set.get_source(source_id)
	if not source is TileSetAtlasSource:
		return ""
	var atlas_source: TileSetAtlasSource = source
	var tile_data := atlas_source.get_tile_data(atlas_coords, alternative_tile)
	if tile_data == null:
		return ""
	return str(tile_data.get_custom_data_by_layer_id(custom_layer_id))

func custom_data_layer_id(tile_set: TileSet, layer_name: String) -> int:
	for layer_id in range(tile_set.get_custom_data_layers_count()):
		if tile_set.get_custom_data_layer_name(layer_id) == layer_name:
			return layer_id
	return -1

func find_child_by_name(node: Node, child_name: String) -> Node:
	if node.name == child_name:
		return node
	for child in node.get_children():
		var found := find_child_by_name(child, child_name)
		if found:
			return found
	return null

func make_map_id(map_name: String, scene_path: String) -> String:
	var raw := map_name.strip_edges().to_lower()
	var result := ""
	for i in range(raw.length()):
		var code := raw.unicode_at(i)
		var text := raw.substr(i, 1)
		if (code >= 97 and code <= 122) or (code >= 48 and code <= 57):
			result += text
		elif code == 95 or code == 45:
			result += text
		elif code > 127:
			result += text
		elif not result.ends_with("_"):
			result += "_"
	result = trim_separator_edges(result)
	if result.is_empty():
		result = scene_path.get_file().get_basename()
	return result

func trim_separator_edges(value: String) -> String:
	var result := value.strip_edges()
	while result.begins_with("_") or result.begins_with("-"):
		result = result.substr(1)
	while result.ends_with("_") or result.ends_with("-"):
		result = result.substr(0, result.length() - 1)
	return result

func normalize_res_path(path: String) -> String:
	var text := path.strip_edges()
	if text.begins_with("res://"):
		return text
	if text.is_absolute_path():
		return ProjectSettings.localize_path(text)
	return text

func _fail(message: String) -> Dictionary:
	error_message = message
	return {
		"ok": false,
		"error": message
	}
