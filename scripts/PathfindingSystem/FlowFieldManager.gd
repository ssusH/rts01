extends RefCounted
class_name FlowFieldManager

const FLOW_FIELD_SCRIPT := preload("res://scripts/PathfindingSystem/FlowField.gd")
const NAV_LAYER_SCRIPT := preload("res://scripts/PathfindingSystem/NavigationLayer.gd")

var world
var layers: Dictionary = {}
var fields: Dictionary = {}
var max_rebuilds_per_frame: int = 1
var target_cell_snap: int = 2

var _targets: Array = []
var _target_cells: Array[Vector2i] = []
var _field_keys: Array[String] = []
var _dirty_queue: Array[String] = []
var _queued_dirty: Dictionary = {}
var _field_generation: Dictionary = {}
var _generation: int = 0
var _upload_revision: int = 0
var _worker := Thread.new()
var _worker_running: bool = false
var _worker_done: bool = false
var _worker_result: Dictionary = {}
var _worker_mutex := Mutex.new()

func _init(grid_world = null) -> void:
	world = grid_world

func add_layer(layer_id: int, clearance_cells: int, ignore_destructible: bool = false, map_system = null) -> void:
	var layer = NAV_LAYER_SCRIPT.new(layer_id, clearance_cells, ignore_destructible, map_system)
	if world:
		layer.rebuild_from_world(world)
	layers[layer_id] = layer
	_register_missing_fields()
	invalidate_all()

func set_targets(targets: Array) -> void:
	_targets = targets
	_target_cells.resize(_targets.size())
	for i in range(_targets.size()):
		_target_cells[i] = _get_target_cell(i)
	_register_missing_fields()
	invalidate_all()

func update() -> void:
	if not world:
		return
	_refresh_target_cells()
	_collect_worker_result()
	if not _worker_running:
		_start_next_rebuild()

func get_field(target_id: int, layer_id: int):
	if not fields.has(_make_key(target_id, layer_id)):
		_register_field(target_id, layer_id)
	return fields.get(_make_key(target_id, layer_id))

func get_target_position(target_id: int) -> Vector2:
	if target_id < 0 or target_id >= _targets.size() or not is_instance_valid(_targets[target_id]):
		return Vector2.ZERO
	return _targets[target_id].global_position

func get_target_count() -> int:
	return _targets.size()

func get_layer(layer_id: int):
	return layers.get(layer_id)

func get_upload_revision() -> int:
	return _upload_revision

func rebuild_layers() -> void:
	for layer in layers.values():
		layer.rebuild_from_world(world)
	invalidate_all()

func rebuild_layers_for_cells(cells: Array[Vector2i]) -> void:
	for layer in layers.values():
		layer.rebuild_cells_from_world(world, cells)
	invalidate_all()

func invalidate_all() -> void:
	_generation += 1
	for key in _field_keys:
		_mark_field_dirty(key)

func cleanup() -> void:
	if _worker_running:
		_worker.wait_to_finish()
		_worker_running = false

func _refresh_target_cells() -> void:
	for i in range(_targets.size()):
		var cell := _get_target_cell(i)
		if i >= _target_cells.size():
			_target_cells.append(cell)
		if _target_cells[i] == cell:
			continue
		_target_cells[i] = cell
		_generation += 1
		for layer_id in layers.keys():
			_mark_field_dirty(_make_key(i, layer_id))

func _register_missing_fields() -> void:
	for target_id in range(_targets.size()):
		for layer_id in layers.keys():
			_register_field(target_id, layer_id)

func _register_field(target_id: int, layer_id: int) -> void:
	if target_id < 0 or target_id >= _targets.size() or not layers.has(layer_id):
		return
	var key := _make_key(target_id, layer_id)
	if fields.has(key):
		return
	var field = FLOW_FIELD_SCRIPT.new()
	field.build(world, layers[layer_id], _target_cells[target_id])
	fields[key] = field
	_field_keys.append(key)
	_field_generation[key] = _generation

func _get_target_cell(target_id: int) -> Vector2i:
	if target_id < 0 or target_id >= _targets.size() or not is_instance_valid(_targets[target_id]):
		return Vector2i.ZERO
	return _snap_target_cell(world.world_to_cell(_targets[target_id].global_position))

func _make_key(target_id: int, layer_id: int) -> String:
	return "%d_%d" % [target_id, layer_id]

func _snap_target_cell(cell: Vector2i) -> Vector2i:
	if target_cell_snap <= 1:
		return cell
	return Vector2i(
		int(round(float(cell.x) / float(target_cell_snap))) * target_cell_snap,
		int(round(float(cell.y) / float(target_cell_snap))) * target_cell_snap
	)

func _mark_field_dirty(key: String) -> void:
	var field = fields.get(key)
	if field == null:
		return
	field.is_dirty = true
	field.is_target_current = false
	_field_generation[key] = _generation
	if _queued_dirty.has(key):
		return
	_queued_dirty[key] = true
	_dirty_queue.append(key)

func _start_next_rebuild() -> void:
	while not _dirty_queue.is_empty():
		var key: String = _dirty_queue.pop_front()
		_queued_dirty.erase(key)
		var field = fields.get(key)
		if field == null or not field.is_dirty:
			continue
		var parts: PackedStringArray = key.split("_")
		var target_id := int(parts[0])
		var layer_id := int(parts[1])
		if target_id < 0 or target_id >= _target_cells.size() or not layers.has(layer_id):
			continue
		var snapshot := _make_build_snapshot(key, target_id, layer_id)
		_worker_done = false
		_worker_result = {}
		_worker_running = true
		_worker.start(Callable(self, "_thread_build_field").bind(snapshot))
		return

func _collect_worker_result() -> void:
	if not _worker_running:
		return
	_worker_mutex.lock()
	var done := _worker_done
	var result := _worker_result
	_worker_mutex.unlock()
	if not done:
		return
	_worker.wait_to_finish()
	_worker_running = false
	var key: String = result.get("key", "")
	if key == "" or not fields.has(key):
		return
	if _field_generation.get(key, -1) != result.get("generation", -2):
		_mark_field_dirty(key)
		return
	fields[key] = result["field"]
	_upload_revision += 1

func _make_build_snapshot(key: String, target_id: int, layer_id: int) -> Dictionary:
	var layer = layers[layer_id]
	return {
		"key": key,
		"generation": _field_generation.get(key, _generation),
		"width": world.width,
		"height": world.height,
		"tile_width": world.tile_width,
		"tile_height": world.tile_height,
		"origin": world.origin,
		"costs": world.get_costs_copy(),
		"blocked": layer.blocked.duplicate(),
		"target": _target_cells[target_id],
		"layer_id": layer_id
	}

func _thread_build_field(snapshot: Dictionary) -> void:
	var field = FLOW_FIELD_SCRIPT.new()
	field.build_from_snapshot(snapshot)
	_worker_mutex.lock()
	_worker_result = {
		"key": snapshot["key"],
		"generation": snapshot["generation"],
		"field": field
	}
	_worker_done = true
	_worker_mutex.unlock()
