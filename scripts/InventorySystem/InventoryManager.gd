extends Node
class_name InventoryManager

signal inventory_changed()
signal item_added(item: Dictionary, slot_index: int)
signal item_rejected(item: Dictionary, reason: String)
signal item_moved(from_index: int, to_index: int)
signal item_discarded(item: Dictionary)
signal capacity_changed(columns: int, rows: int)

@export_range(1, 32, 1) var columns: int = 8
@export_range(1, 32, 1) var rows: int = 6

var items: Array[Dictionary] = []

func setup(initial_columns: int = 8, initial_rows: int = 6) -> void:
	columns = maxi(1, initial_columns)
	rows = maxi(1, initial_rows)
	_resize_slots(get_capacity())
	capacity_changed.emit(columns, rows)
	inventory_changed.emit()

func get_capacity() -> int:
	return columns * rows

func get_used_slots() -> int:
	var used := 0
	for item in items:
		if not item.is_empty():
			used += 1
	return used

func get_empty_slots() -> int:
	return maxi(0, get_capacity() - get_used_slots())

func is_full() -> bool:
	return get_used_slots() >= get_capacity()

func add_item(item: Dictionary) -> bool:
	return add_item_to_slot(item, _first_empty_slot())

func add_item_to_slot(item: Dictionary, slot_index: int) -> bool:
	if item.is_empty():
		item_rejected.emit(item, "empty_item")
		return false
	if slot_index < 0 or slot_index >= get_capacity():
		item_rejected.emit(item, "inventory_full")
		return false
	if not items[slot_index].is_empty():
		item_rejected.emit(item, "slot_occupied")
		return false
	var stored := item.duplicate(true)
	stored["stackable"] = false
	stored["slot_size"] = 1
	if str(stored.get("instance_id", "")).is_empty():
		stored["instance_id"] = "%s_%d" % [str(stored.get("id", "item")), Time.get_ticks_usec()]
	items[slot_index] = stored
	item_added.emit(stored, slot_index)
	inventory_changed.emit()
	return true

func remove_item(slot_index: int) -> Dictionary:
	if slot_index < 0 or slot_index >= items.size():
		return {}
	var removed := items[slot_index]
	items[slot_index] = {}
	inventory_changed.emit()
	return removed

func discard_item(slot_index: int) -> Dictionary:
	var removed := remove_item(slot_index)
	if not removed.is_empty():
		item_discarded.emit(removed)
	return removed

func move_item(from_index: int, to_index: int) -> bool:
	if from_index < 0 or from_index >= items.size() or to_index < 0 or to_index >= items.size():
		return false
	if from_index == to_index:
		return true
	if items[from_index].is_empty() or not items[to_index].is_empty():
		return false
	items[to_index] = items[from_index]
	items[from_index] = {}
	item_moved.emit(from_index, to_index)
	inventory_changed.emit()
	return true

func get_item(slot_index: int) -> Dictionary:
	if slot_index < 0 or slot_index >= items.size():
		return {}
	return items[slot_index].duplicate(true)

func upgrade_capacity(additional_rows: int = 1, additional_columns: int = 0) -> void:
	rows = maxi(1, rows + additional_rows)
	columns = maxi(1, columns + additional_columns)
	_resize_slots(get_capacity())
	capacity_changed.emit(columns, rows)
	inventory_changed.emit()

func set_capacity(new_columns: int, new_rows: int) -> bool:
	var new_capacity := maxi(1, new_columns) * maxi(1, new_rows)
	if new_capacity < get_used_slots():
		return false
	columns = maxi(1, new_columns)
	rows = maxi(1, new_rows)
	_resize_slots(new_capacity)
	capacity_changed.emit(columns, rows)
	inventory_changed.emit()
	return true

func _first_empty_slot() -> int:
	for i in range(items.size()):
		if items[i].is_empty():
			return i
	return -1

func _resize_slots(size: int) -> void:
	while items.size() < size:
		items.append({})
	while items.size() > size:
		items.remove_at(items.size() - 1)
