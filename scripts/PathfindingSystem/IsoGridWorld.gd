extends RefCounted
class_name IsoGridWorld

## 等距视角逻辑网格。寻路运行在 cell 坐标中，渲染时再转成菱形等距世界坐标。
## 职责：维护网格的阻挡状态、通行代价、坐标转换（cell ↔ world）、邻居查询。

## 8方向邻居偏移数组，用于流场BFS扩散和邻居查询
const DIRS_8 := [
	Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)
]

## 网格宽度（cell列数）
var width: int
## 网格高度（cell行数）
var height: int
## 等距瓦片宽度（菱形水平半径，像素）
var tile_width: float
## 等距瓦片高度（菱形垂直半径，像素）
var tile_height: float
## 网格原点在世界坐标中的位置（左上角cell映射到的世界坐标）
var origin: Vector2
## 阻挡标记数组，一维存储，索引=cell.y*width+cell.x，0=可通行，非0=阻挡
var _blocked: PackedByteArray = PackedByteArray()
## 通行代价数组，一维存储，值越大通过越慢，用于影响流场积分计算
var _costs: PackedFloat32Array = PackedFloat32Array()

## 构造网格世界
## @param grid_width: 网格列数
## @param grid_height: 网格行数
## @param iso_tile_width: 等距瓦片水平半径（像素）
## @param iso_tile_height: 等距瓦片垂直半径（像素）
## @param world_origin: 网格左上角映射到的世界坐标原点
func _init(grid_width: int = 64, grid_height: int = 64, iso_tile_width: float = 32.0, iso_tile_height: float = 16.0, world_origin: Vector2 = Vector2.ZERO) -> void:
	width = grid_width
	height = grid_height
	tile_width = iso_tile_width
	tile_height = iso_tile_height
	origin = world_origin
	_blocked.resize(width * height)
	_costs.resize(width * height)
	for i in range(_costs.size()):
		_costs[i] = 1.0

## 判断cell坐标是否在网格范围内
func is_inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < width and cell.y < height

## 将二维cell坐标转换为一维数组索引
func index(cell: Vector2i) -> int:
	return cell.y * width + cell.x

## 将一维数组索引还原为二维cell坐标
func cell_from_index(idx: int) -> Vector2i:
	return Vector2i(idx % width, idx / width)

## 查询指定cell是否被阻挡（越界视为阻挡）
func is_blocked(cell: Vector2i) -> bool:
	if not is_inside(cell):
		return true
	return _blocked[index(cell)] != 0

## 设置单个cell的阻挡状态
func set_blocked(cell: Vector2i, blocked: bool) -> void:
	if is_inside(cell):
		_blocked[index(cell)] = 1 if blocked else 0

## 批量设置矩形区域内所有cell的阻挡状态
func set_blocked_rect(rect: Rect2i, blocked: bool) -> void:
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			set_blocked(Vector2i(x, y), blocked)

## 批量设置一组cell的阻挡状态
func set_blocked_cells(cells: Array[Vector2i], blocked: bool) -> void:
	for cell in cells:
		set_blocked(cell, blocked)

## 获取指定cell的通行代价（越界返回无穷大）
func get_cost(cell: Vector2i) -> float:
	if not is_inside(cell):
		return INF
	return _costs[index(cell)]

## 设置指定cell的通行代价（最低0.01，避免除零）
func set_cost(cell: Vector2i, cost: float) -> void:
	if is_inside(cell):
		_costs[index(cell)] = maxf(0.01, cost)

## 将网格cell坐标转换为等距世界坐标（菱形等距投影）
## 公式：world_x = (cell.x - cell.y) * tile_width/2, world_y = (cell.x + cell.y) * tile_height/2
func cell_to_world(cell: Vector2i) -> Vector2:
	var x := float(cell.x - cell.y) * tile_width * 0.5
	var y := float(cell.x + cell.y) * tile_height * 0.5
	return origin + Vector2(x, y)

## 将世界坐标转换为最近的网格cell坐标（等距投影逆变换）
func world_to_cell(world_position: Vector2) -> Vector2i:
	var local := world_position - origin
	var cx := local.x / tile_width + local.y / tile_height
	var cy := local.y / tile_height - local.x / tile_width
	return Vector2i(roundi(cx), roundi(cy))

## 将世界坐标转换为连续网格坐标。用于流场双线性采样，避免单位只按离散cell方向移动。
func world_to_cell_float(world_position: Vector2) -> Vector2:
	var local := world_position - origin
	var cx := local.x / tile_width + local.y / tile_height
	var cy := local.y / tile_height - local.x / tile_width
	return Vector2(cx, cy)

## 获取指定cell的8方向邻居列表（仅返回网格内的）
func get_neighbors(cell: Vector2i) -> Array[Vector2i]:
	var neighbors: Array[Vector2i] = []
	for dir in DIRS_8:
		var next: Vector2i = cell + dir
		if is_inside(next):
			neighbors.append(next)
	return neighbors

## 返回阻挡数组的副本（供外部只读使用）
func get_blocked_copy() -> PackedByteArray:
	return _blocked.duplicate()

## 返回通行代价数组的副本。后台流场重建只读快照，避免和主线程地图改动互相等待。
func get_costs_copy() -> PackedFloat32Array:
	return _costs.duplicate()
