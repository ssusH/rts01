extends RefCounted
class_name NavigationLayer

## 不同单位体积对应不同导航层。半径越大，障碍膨胀越多，窄路越难通过。
## 职责：对基础网格的阻挡数据按单位半径做膨胀（dilation），生成该体积单位专用的阻挡图。

## 导航层唯一标识，与单位类型对应
var id: int
## 单位半径（cell数），用于障碍膨胀：障碍周围radius_cells范围内的cell也标记为阻挡
var radius_cells: int
## 可破坏障碍对具备挖掘能力的单位仅是移动碰撞，不参与最短路规划。
var ignores_destructible_obstacles: bool
var map_system
## 膨胀后的阻挡数组，一维存储，与IsoGridWorld._blocked同尺寸，0=可通行，非0=阻挡
var blocked: PackedByteArray = PackedByteArray()

## @param layer_id: 导航层ID
## @param clearance_cells: 单位半径（cell数），决定障碍膨胀范围
func _init(layer_id: int = 0, clearance_cells: int = 0, ignore_destructible: bool = false, terrain_system = null) -> void:
	id = layer_id
	radius_cells = clearance_cells
	ignores_destructible_obstacles = ignore_destructible
	map_system = terrain_system

## 从基础网格全量重建本层的阻挡数据
## 遍历所有cell，对每个阻挡cell做膨胀标记
func rebuild_from_world(world) -> void:
	blocked.resize(world.width * world.height)
	blocked.fill(0)

	for y in range(world.height):
		for x in range(world.width):
			var cell := Vector2i(x, y)
			if _is_planning_obstacle(world, cell):
				_mark_blocked_area(world, cell)

## 增量重建：根据变化的cell集合重建附近的膨胀阻挡数据。
## 不能简单把区域置 0，因为其他障碍的膨胀范围可能重叠；必须清理后从基础阻挡重新扫描。
func rebuild_cells_from_world(world, cells: Array[Vector2i]) -> void:
	if blocked.size() != world.width * world.height:
		rebuild_from_world(world)
		return

	var dirty_rect := _cells_to_rect(cells)
	var clear_rect := _clamp_rect(_grow_rect(dirty_rect, radius_cells + 1), world)
	var scan_rect := _clamp_rect(_grow_rect(dirty_rect, radius_cells * 2 + 1), world)

	for y in range(clear_rect.position.y, clear_rect.position.y + clear_rect.size.y):
		for x in range(clear_rect.position.x, clear_rect.position.x + clear_rect.size.x):
			blocked[world.index(Vector2i(x, y))] = 0

	for y in range(scan_rect.position.y, scan_rect.position.y + scan_rect.size.y):
		for x in range(scan_rect.position.x, scan_rect.position.x + scan_rect.size.x):
			var cell := Vector2i(x, y)
			if _is_planning_obstacle(world, cell):
				_mark_blocked_area_in_rect(world, cell, clear_rect)


## 查询本层中指定cell是否阻挡（越界视为阻挡）
func is_blocked(world, cell: Vector2i) -> bool:
	if not world.is_inside(cell):
		return true
	return blocked[world.index(cell)] != 0

func _is_planning_obstacle(world, cell: Vector2i) -> bool:
	if not world.is_blocked(cell):
		return false
	return not (ignores_destructible_obstacles and map_system and map_system.is_destructible(cell))

## 以center为中心，将radius_cells范围内的cell标记为阻挡（全量重建用）
func _mark_blocked_area(world, center: Vector2i) -> void:
	for oy in range(-radius_cells, radius_cells + 1):
		for ox in range(-radius_cells, radius_cells + 1):
			var cell := center + Vector2i(ox, oy)
			if world.is_inside(cell):
				blocked[world.index(cell)] = 1

func _mark_blocked_area_in_rect(world, center: Vector2i, limit_rect: Rect2i) -> void:
	for oy in range(-radius_cells, radius_cells + 1):
		for ox in range(-radius_cells, radius_cells + 1):
			var cell := center + Vector2i(ox, oy)
			if world.is_inside(cell) and limit_rect.has_point(cell):
				blocked[world.index(cell)] = 1

func _cells_to_rect(cells: Array[Vector2i]) -> Rect2i:
	if cells.is_empty():
		return Rect2i()
	var min_x := cells[0].x
	var max_x := cells[0].x
	var min_y := cells[0].y
	var max_y := cells[0].y
	for cell in cells:
		min_x = mini(min_x, cell.x)
		max_x = maxi(max_x, cell.x)
		min_y = mini(min_y, cell.y)
		max_y = maxi(max_y, cell.y)
	return Rect2i(Vector2i(min_x, min_y), Vector2i(max_x - min_x + 1, max_y - min_y + 1))

func _grow_rect(rect: Rect2i, amount: int) -> Rect2i:
	return Rect2i(rect.position - Vector2i(amount, amount), rect.size + Vector2i(amount * 2, amount * 2))

func _clamp_rect(rect: Rect2i, world) -> Rect2i:
	var x0 := clampi(rect.position.x, 0, world.width)
	var y0 := clampi(rect.position.y, 0, world.height)
	var x1 := clampi(rect.position.x + rect.size.x, 0, world.width)
	var y1 := clampi(rect.position.y + rect.size.y, 0, world.height)
	return Rect2i(Vector2i(x0, y0), Vector2i(maxi(0, x1 - x0), maxi(0, y1 - y0)))
