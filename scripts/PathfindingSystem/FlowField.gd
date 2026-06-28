extends RefCounted
class_name FlowField

## 单个目标和导航层对应的一张流场。单位只需按当前位置读取方向即可移动。
## 算法：Dijkstra BFS 计算积分场（integration field），再对每个cell计算指向最小代价邻居的方向向量。

## 不可达cell的积分值（极大值，表示无法到达目标）
const LARGE_COST := 1.0e20
const DIRS_8 := [
	Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)
]

## 流场对应的目标cell坐标
var target_cell: Vector2i
## 流场对应的导航层ID
var layer_id: int
## 积分场：每个cell到目标的最小累积代价，一维存储
var integration: PackedFloat32Array = PackedFloat32Array()
## 方向场：每个cell的移动方向（指向代价更低的邻居），一维存储
var directions: Array[Vector2i] = []
## 世界坐标方向场：用于单位连续采样，减少格子方向导致的抖动
var world_directions: PackedVector2Array = PackedVector2Array()
## 脏标记：true表示需要重建（障碍变化后标脏）
var is_dirty: bool = true
## 当前流场是否仍指向调用方请求的目标cell。移动目标跨格后，重建前会临时为false。
var is_target_current: bool = true

## 构建流场：先BFS计算积分场，再遍历计算方向场
## @param world: IsoGridWorld实例
## @param layer: NavigationLayer实例（决定哪些cell可通行）
## @param target: 目标cell坐标
func build(world, layer, target: Vector2i) -> void:
	target_cell = target
	layer_id = layer.id
	is_target_current = true
	integration.resize(world.width * world.height)
	directions.resize(world.width * world.height)
	world_directions.resize(world.width * world.height)
	# 初始化：所有cell代价为极大值，方向为零向量
	for i in range(integration.size()):
		integration[i] = LARGE_COST
		directions[i] = Vector2i.ZERO
		world_directions[i] = Vector2.ZERO

	# 确定目标位置
	# 如果目标所在位置的cell被阻挡（目标意外进入了阻挡中），寻找与之最近的可通行cell作为替代目标
	if layer.is_blocked(world, target_cell):
		target_cell = _find_nearest_open_cell(world, layer, target_cell)
	if not world.is_inside(target_cell):
		is_dirty = false
		return

	# 阶段1：Dijkstra BFS 从目标向外扩散，计算每个cell到目标的最小累积代价
	var queue := PackedInt32Array()
	var target_idx: int = world.index(target_cell)
	queue.append(target_idx)
	integration[target_idx] = 0.0
	var read_index := 0

	while read_index < queue.size():
		var cell: Vector2i = world.cell_from_index(queue[read_index])
		read_index += 1
		var base_cost: float = integration[world.index(cell)]

		for dir in DIRS_8:
			var next: Vector2i = cell + dir
			if not world.is_inside(next):
				continue
			if layer.is_blocked(world, next):
				continue
			if _is_diagonal_blocked(world, layer, cell, next):
				continue
			var step_cost: float = world.get_cost(next)
			# 对角线移动代价乘以√2（约1.414），模拟真实距离
			if next.x != cell.x and next.y != cell.y:
				step_cost *= 1.4142
			var new_cost: float = base_cost + step_cost
			var idx: int = world.index(next)
			if new_cost < integration[idx]:
				integration[idx] = new_cost
				queue.append(idx)

	# 阶段2：遍历所有cell，每个cell的方向指向积分值最小的邻居
	for y in range(world.height):
		for x in range(world.width):
			var cell := Vector2i(x, y)
			var idx: int = world.index(cell)
			if integration[idx] >= LARGE_COST or layer.is_blocked(world, cell):
				continue
			var best_dir := Vector2i.ZERO
			var best_cost := integration[idx]
			for dir in DIRS_8:
				var next: Vector2i = cell + dir
				if not world.is_inside(next):
					continue
				if _is_diagonal_blocked(world, layer, cell, next):
					continue
				var next_cost := integration[world.index(next)]
				if next_cost < best_cost:
					best_cost = next_cost
					best_dir = next - cell
			directions[idx] = best_dir
			if best_dir != Vector2i.ZERO:
				var from: Vector2 = world.cell_to_world(cell)
				var to: Vector2 = world.cell_to_world(cell + best_dir)
				world_directions[idx] = (to - from).normalized()

	is_dirty = false

## 使用主线程复制出的纯数据快照构建流场。这个入口可以在后台线程运行，
## 避免目标移动或障碍变化时把整张积分场计算卡在_process里。
func build_from_snapshot(snapshot: Dictionary) -> void:
	var width: int = snapshot["width"]
	var height: int = snapshot["height"]
	var tile_width: float = snapshot["tile_width"]
	var tile_height: float = snapshot["tile_height"]
	var origin: Vector2 = snapshot["origin"]
	var costs: PackedFloat32Array = snapshot["costs"]
	var blocked: PackedByteArray = snapshot["blocked"]

	target_cell = snapshot["target"]
	layer_id = snapshot["layer_id"]
	is_target_current = true
	integration.resize(width * height)
	directions.resize(width * height)
	world_directions.resize(width * height)
	for i in range(integration.size()):
		integration[i] = LARGE_COST
		directions[i] = Vector2i.ZERO
		world_directions[i] = Vector2.ZERO

	if _snapshot_is_blocked(width, height, blocked, target_cell):
		target_cell = _snapshot_find_nearest_open_cell(width, height, blocked, target_cell)
	if not _snapshot_is_inside(width, height, target_cell):
		is_dirty = false
		return

	var queue := PackedInt32Array()
	var target_idx := _snapshot_index(width, target_cell)
	queue.append(target_idx)
	integration[target_idx] = 0.0
	var read_index := 0

	while read_index < queue.size():
		var cell: Vector2i = _snapshot_cell_from_index(width, queue[read_index])
		read_index += 1
		var base_cost := integration[_snapshot_index(width, cell)]

		for dir in DIRS_8:
			var next: Vector2i = cell + dir
			if not _snapshot_is_inside(width, height, next):
				continue
			if _snapshot_is_blocked(width, height, blocked, next):
				continue
			if _snapshot_is_diagonal_blocked(width, height, blocked, cell, next):
				continue
			var step_cost := costs[_snapshot_index(width, next)]
			if next.x != cell.x and next.y != cell.y:
				step_cost *= 1.4142
			var new_cost := base_cost + step_cost
			var idx := _snapshot_index(width, next)
			if new_cost < integration[idx]:
				integration[idx] = new_cost
				queue.append(idx)

	for y in range(height):
		for x in range(width):
			var cell := Vector2i(x, y)
			var idx := _snapshot_index(width, cell)
			if integration[idx] >= LARGE_COST or _snapshot_is_blocked(width, height, blocked, cell):
				continue
			var best_dir := Vector2i.ZERO
			var best_cost := integration[idx]
			for dir in DIRS_8:
				var next: Vector2i = cell + dir
				if not _snapshot_is_inside(width, height, next):
					continue
				if _snapshot_is_diagonal_blocked(width, height, blocked, cell, next):
					continue
				var next_cost := integration[_snapshot_index(width, next)]
				if next_cost < best_cost:
					best_cost = next_cost
					best_dir = next - cell
			directions[idx] = best_dir
			if best_dir != Vector2i.ZERO:
				var from := _snapshot_cell_to_world(tile_width, tile_height, origin, cell)
				var to := _snapshot_cell_to_world(tile_width, tile_height, origin, cell + best_dir)
				world_directions[idx] = (to - from).normalized()

	is_dirty = false

## 根据世界坐标查询该位置的移动方向
## @param world: IsoGridWorld实例
## @param world_position: 单位当前世界坐标
## @return: 归一化的移动方向向量，不可达时返回Vector2.ZERO
func get_direction(world, world_position: Vector2) -> Vector2:
	if world_directions.is_empty():
		return Vector2.ZERO
	var sample: Vector2 = world.world_to_cell_float(world_position)
	var x0 := clampi(floori(sample.x), 0, world.width - 1)
	var y0 := clampi(floori(sample.y), 0, world.height - 1)
	var x1 := mini(x0 + 1, world.width - 1)
	var y1 := mini(y0 + 1, world.height - 1)
	var fx := clampf(sample.x - float(x0), 0.0, 1.0)
	var fy := clampf(sample.y - float(y0), 0.0, 1.0)
	var d00: Vector2 = world_directions[world.index(Vector2i(x0, y0))]
	var d10: Vector2 = world_directions[world.index(Vector2i(x1, y0))]
	var d01: Vector2 = world_directions[world.index(Vector2i(x0, y1))]
	var d11: Vector2 = world_directions[world.index(Vector2i(x1, y1))]
	var dir := d00 * (1.0 - fx) * (1.0 - fy) + d10 * fx * (1.0 - fy) + d01 * (1.0 - fx) * fy + d11 * fx * fy
	if dir.length_squared() > 0.0001:
		return dir.normalized()

	var cell: Vector2i = world.world_to_cell(world_position)
	if not world.is_inside(cell):
		return Vector2.ZERO
	return world_directions[world.index(cell)]

func _is_diagonal_blocked(world, layer, from: Vector2i, to: Vector2i) -> bool:
	if from.x == to.x or from.y == to.y:
		return false
	return layer.is_blocked(world, Vector2i(to.x, from.y)) or layer.is_blocked(world, Vector2i(from.x, to.y))

## 当目标cell被阻挡时，螺旋搜索最近的可通行cell作为替代目标
## @param start: 原始目标cell
## @return: 最近的可通行cell，找不到返回(-1,-1)
func _find_nearest_open_cell(world, layer, start: Vector2i) -> Vector2i:
	var max_radius := maxi(world.width, world.height)
	for radius in range(max_radius):
		for y in range(start.y - radius, start.y + radius + 1):
			for x in range(start.x - radius, start.x + radius + 1):
				var cell := Vector2i(x, y)
				if world.is_inside(cell) and not layer.is_blocked(world, cell):
					return cell
	return Vector2i(-1, -1)

func _snapshot_index(width: int, cell: Vector2i) -> int:
	return cell.y * width + cell.x

func _snapshot_cell_from_index(width: int, idx: int) -> Vector2i:
	return Vector2i(idx % width, idx / width)

func _snapshot_is_inside(width: int, height: int, cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < width and cell.y < height

func _snapshot_is_blocked(width: int, height: int, blocked: PackedByteArray, cell: Vector2i) -> bool:
	if not _snapshot_is_inside(width, height, cell):
		return true
	return blocked[_snapshot_index(width, cell)] != 0

func _snapshot_is_diagonal_blocked(width: int, height: int, blocked: PackedByteArray, from: Vector2i, to: Vector2i) -> bool:
	if from.x == to.x or from.y == to.y:
		return false
	return _snapshot_is_blocked(width, height, blocked, Vector2i(to.x, from.y)) or _snapshot_is_blocked(width, height, blocked, Vector2i(from.x, to.y))

func _snapshot_find_nearest_open_cell(width: int, height: int, blocked: PackedByteArray, start: Vector2i) -> Vector2i:
	var max_radius := maxi(width, height)
	for radius in range(max_radius):
		for y in range(start.y - radius, start.y + radius + 1):
			for x in range(start.x - radius, start.x + radius + 1):
				var cell := Vector2i(x, y)
				if _snapshot_is_inside(width, height, cell) and not _snapshot_is_blocked(width, height, blocked, cell):
					return cell
	return Vector2i(-1, -1)

func _snapshot_cell_to_world(tile_width: float, tile_height: float, origin: Vector2, cell: Vector2i) -> Vector2:
	var x := float(cell.x - cell.y) * tile_width * 0.5
	var y := float(cell.x + cell.y) * tile_height * 0.5
	return origin + Vector2(x, y)
