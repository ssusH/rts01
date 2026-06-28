extends RefCounted
class_name MapGenerator

# 随机路线地图生成器。产出的是纯 Dictionary 数据，再由 RoguelikeMap 实例化为节点对象。
const COLUMN_COUNT := 5
const COLUMN_WIDTH := 200
const ROW_HEIGHT := 120
const VERTICAL_MARGIN := 60
const MAX_OUTGOING_EDGES := 2

var _rng := RandomNumberGenerator.new()

# 生成一张从左到右推进的随机路线图。
func generate_random_map(map_id: String, node_count: int) -> Dictionary:
	_rng.randomize()

	var safe_node_count: int = clampi(node_count, COLUMN_COUNT, _max_supported_node_count())
	var map_data := {
		"map_id": map_id,
		"name": "随机地图",
		"nodes": [],
		"edges": [],
		"start_node_id": "",
		"end_node_ids": []
	}

	var column_node_counts := _distribute_nodes_to_columns(safe_node_count)
	var positions := _generate_positions(column_node_counts)

	var node_index := 0
	for col in range(COLUMN_COUNT):
		for row in range(column_node_counts[col]):
			var nid := "node_%03d" % (node_index + 1)
			var ntype: int
			var ndata: Dictionary

			if col == 0:
				ntype = NodeType.START
				ndata = {}
			elif col == COLUMN_COUNT - 1:
				ntype = NodeType.END
				ndata = {}
			else:
				ntype = _random_node_type()
				ndata = _generate_node_data(ntype)

			var node := {
				"id": nid,
				"node_type": ntype,
				"position_x": positions[node_index].x,
				"position_y": positions[node_index].y,
				"node_data": ndata,
				"next_node_ids": []
			}
			map_data.nodes.append(node)
			node_index += 1

	map_data.start_node_id = map_data.nodes[0].id
	map_data.end_node_ids = [map_data.nodes[-1].id]

	_generate_edges(map_data, column_node_counts)

	return map_data

# 将总节点数分配到固定列数中。中间列受前一列 2 倍分支上限约束，保证后续连边时所有节点可达。
func _distribute_nodes_to_columns(total: int) -> Array:
	var counts := []
	counts.resize(COLUMN_COUNT)
	for i in range(COLUMN_COUNT):
		counts[i] = 0

	counts[0] = 1
	counts[COLUMN_COUNT - 1] = 1

	var middle_cols := COLUMN_COUNT - 2
	for col in range(1, COLUMN_COUNT - 1):
		counts[col] = 1

	var remaining: int = total - 2 - middle_cols
	for col in range(1, COLUMN_COUNT - 1):
		if remaining <= 0:
			break
		var capacity: int = int(counts[col - 1]) * MAX_OUTGOING_EDGES
		var addable: int = maxi(0, capacity - int(counts[col]))
		var added: int = mini(addable, remaining)
		counts[col] += added
		remaining -= added

	return counts

# 根据每列节点数生成地图坐标。列决定 x，行决定 y，并加入少量纵向随机偏移。
func _generate_positions(column_node_counts: Array) -> Array:
	var positions := []

	for col in range(COLUMN_COUNT):
		var count: int = column_node_counts[col]
		var x := 100 + col * COLUMN_WIDTH
		var total_height := (count - 1) * ROW_HEIGHT
		var start_y := 400 - total_height / 2.0

		for row in range(count):
			var y := start_y + row * ROW_HEIGHT
			y += _rng.randf_range(-VERTICAL_MARGIN * 0.3, VERTICAL_MARGIN * 0.3)
			positions.append(Vector2(x, y))

	return positions

# 随机挑选中间层节点类型。普通战斗出现概率更高。
func _random_node_type() -> int:
	var types := [NodeType.COMBAT, NodeType.COMBAT, NodeType.COMBAT, NodeType.ELITE, NodeType.REST, NodeType.EVENT, NodeType.TREASURE]
	return types[_rng.randi() % types.size()]

# 为不同类型节点生成对应业务数据，后续由具体 MapNode 子类消费。
func _generate_node_data(ntype: int) -> Dictionary:
	match ntype:
		NodeType.COMBAT:
			return {
				"enemy_ids": ["enemy_%03d" % _rng.randi_range(1, 5)],
				"difficulty": _rng.randi_range(1, 3),
				"rewards": ["gold_%d" % _rng.randi_range(20, 50)]
			}
		NodeType.ELITE:
			return {
				"enemy_ids": ["elite_%03d" % _rng.randi_range(1, 3)],
				"difficulty": _rng.randi_range(2, 4),
				"rewards": ["gold_%d" % _rng.randi_range(50, 100), "rare_item"],
				"elite_bonus": {
					"extra_rewards": ["relic_%03d" % _rng.randi_range(1, 5)],
					"boss_like": false
				}
			}
		NodeType.REST:
			return {
				"rest_options": [
					{"type": "heal", "amount": _rng.randi_range(30, 60), "description": "恢复生命值"},
					{"type": "remove_debuff", "description": "移除一个负面效果"}
				]
			}
		NodeType.EVENT:
			return {
				"event_id": "event_%03d" % _rng.randi_range(1, 10),
				"event_type": "random",
				"parameters": {},
				"choices": []
			}
		NodeType.TREASURE:
			return {
				"reward_type": "global_effect",
				"candidate_count": 3
			}
	return {}

# 连接相邻两列。每个节点只连到后续 1 到 2 个节点，并用按行连续分段的方式避免连线相交。
func _generate_edges(map_data: Dictionary, column_node_counts: Array) -> void:
	var nodes: Array = map_data.nodes
	var node_offset := 0

	for col in range(COLUMN_COUNT - 1):
		var current_count: int = column_node_counts[col]
		var next_count: int = column_node_counts[col + 1]
		var next_offset := node_offset + current_count

		if next_count == 0:
			node_offset = next_offset
			continue

		var targets_by_source: Array = _build_non_crossing_targets(current_count, next_count)
		for i in range(current_count):
			var src_id: String = nodes[node_offset + i].id
			for target_index in targets_by_source[i]:
				var dst_id: String = nodes[next_offset + int(target_index)].id
				nodes[node_offset + i].next_node_ids.append(dst_id)
				map_data.edges.append({
					"start_node_id": src_id,
					"end_node_id": dst_id,
					"is_unlocked": false,
					"is_traveled": false
				})

		node_offset = next_offset

func _build_non_crossing_targets(current_count: int, next_count: int) -> Array:
	var result: Array = []
	if current_count <= 0 or next_count <= 0:
		return result
	for i in range(current_count):
		var targets: Array[int] = []
		if next_count >= current_count:
			var start: int = int(floor(float(i) * float(next_count) / float(current_count)))
			var end: int = int(floor(float(i + 1) * float(next_count) / float(current_count))) - 1
			end = maxi(start, end)
			for target_index in range(start, mini(end, start + MAX_OUTGOING_EDGES - 1) + 1):
				targets.append(target_index)
		else:
			targets.append(int(floor(float(i) * float(next_count) / float(current_count))))
		result.append(targets)
	return result

func _max_supported_node_count() -> int:
	var total := 2
	var previous_count := 1
	for _col in range(1, COLUMN_COUNT - 1):
		previous_count *= MAX_OUTGOING_EDGES
		total += previous_count
	return total
