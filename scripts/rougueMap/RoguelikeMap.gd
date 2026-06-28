extends Node
class_name RoguelikeMap

# 显式预加载具体节点脚本，避免依赖 Autoload 名称或全局类注册。
const START_NODE_SCRIPT := preload("res://scripts/rougueMap/NodeTypes/StartNode.gd")
const END_NODE_SCRIPT := preload("res://scripts/rougueMap/NodeTypes/EndNode.gd")
const COMBAT_NODE_SCRIPT := preload("res://scripts/rougueMap/NodeTypes/CombatNode.gd")
const ELITE_NODE_SCRIPT := preload("res://scripts/rougueMap/NodeTypes/EliteNode.gd")
const REST_NODE_SCRIPT := preload("res://scripts/rougueMap/NodeTypes/RestNode.gd")
const EVENT_NODE_SCRIPT := preload("res://scripts/rougueMap/NodeTypes/EventNode.gd")
const TREASURE_NODE_SCRIPT := preload("res://scripts/rougueMap/NodeTypes/TreasureNode.gd")

# 节点和边以 id 为索引保存，方便路线推进时快速查询。
var nodes: Dictionary = {}
var edges: Dictionary = {}
var current_node_id: String = ""
var start_node_id: String = ""
var end_node_ids: Array[String] = []
var map_id: String = ""
var map_name: String = ""

signal node_entered(node_id: String)
signal node_exited(node_id: String)
signal reached_end()
signal map_updated()
signal combat_event(event_data: Dictionary)
signal rest_event(event_data: Dictionary)
signal event_triggered(event_data: Dictionary)
signal treasure_event(event_data: Dictionary)

# 使用生成器或配置表产出的地图数据初始化运行时地图。
func init_map(map_data: Dictionary) -> void:
	nodes.clear()
	edges.clear()
	map_id = str(map_data.get("map_id", ""))
	map_name = str(map_data.get("name", "随机地图"))

	for node_data in map_data.nodes:
		var node = create_node_from_data(node_data)
		nodes[node.id] = node

	for edge_data in map_data.edges:
		var edge = MapEdge.new()
		edge.start_node_id = edge_data.start_node_id
		edge.end_node_id = edge_data.end_node_id
		edge.is_unlocked = bool(edge_data.get("is_unlocked", false))
		edge.is_traveled = bool(edge_data.get("is_traveled", false))
		edges["%s_%s" % [edge.start_node_id, edge.end_node_id]] = edge

	start_node_id = map_data.start_node_id
	current_node_id = start_node_id
	end_node_ids.clear()
	end_node_ids.assign(map_data.end_node_ids)

	initialize_node_states()
	map_updated.emit()

# 根据节点数据创建具体节点实例，并把通用字段和类型专属数据写入节点。
func create_node_from_data(node_data: Dictionary) -> MapNode:
	var ntype := int(node_data.node_type)
	var node: MapNode = null

	match ntype:
		NodeType.START:
			node = START_NODE_SCRIPT.new()
		NodeType.END:
			node = END_NODE_SCRIPT.new()
		NodeType.COMBAT:
			node = COMBAT_NODE_SCRIPT.new()
		NodeType.ELITE:
			node = ELITE_NODE_SCRIPT.new()
		NodeType.REST:
			node = REST_NODE_SCRIPT.new()
		NodeType.EVENT:
			node = EVENT_NODE_SCRIPT.new()
		NodeType.TREASURE:
			node = TREASURE_NODE_SCRIPT.new()
		_:
			node = MapNode.new()

	node.id = node_data.id
	node.node_type = ntype
	node.position = Vector2(node_data.position_x, node_data.position_y)
	node.next_node_ids.clear()
	node.next_node_ids.assign(node_data.next_node_ids)

	var ndata: Dictionary = node_data.node_data
	node.node_data = ndata

	if ntype == NodeType.COMBAT or ntype == NodeType.ELITE:
		if ndata.has("enemy_ids"):
			node.combat_data.enemy_ids = ndata.enemy_ids
		if ndata.has("difficulty"):
			node.combat_data.difficulty = ndata.difficulty
		if ndata.has("rewards"):
			node.combat_data.rewards = ndata.rewards

	if ntype == NodeType.ELITE:
		if ndata.has("elite_bonus"):
			node.elite_bonus = ndata.elite_bonus

	if ntype == NodeType.REST:
		if ndata.has("rest_options"):
			node.rest_options.clear()
			node.rest_options.assign(ndata.rest_options)

	if ntype == NodeType.EVENT:
		if ndata.has("event_id"):
			node.event_data.event_id = ndata.event_id
		if ndata.has("event_type"):
			node.event_data.event_type = ndata.event_type
		if ndata.has("parameters"):
			node.event_data.parameters = ndata.parameters
		if ndata.has("choices"):
			node.event_data.choices = ndata.choices

	if ntype == NodeType.TREASURE:
		if ndata.has("reward_type"):
			node.treasure_data.reward_type = ndata.reward_type
		if ndata.has("candidate_count"):
			node.treasure_data.candidate_count = int(ndata.candidate_count)

	return node

# 重置节点访问状态，将起点设为当前节点，并解锁起点的下一步路线。
func initialize_node_states() -> void:
	for node in nodes.values():
		node.is_visited = false
		node.is_current = false
		node.is_selectable = false

	if nodes.has(start_node_id):
		var start_node = nodes[start_node_id]
		start_node.is_current = true
		start_node.is_visited = true

		for next_node_id in start_node.next_node_ids:
			if nodes.has(next_node_id):
				nodes[next_node_id].is_selectable = true

			var edge_key = "%s_%s" % [start_node_id, next_node_id]
			if edges.has(edge_key):
				edges[edge_key].is_unlocked = true

# 清空所有可选状态。每次移动后只允许选择当前节点的下一跳。
func _clear_selectable_nodes() -> void:
	for node in nodes.values():
		node.is_selectable = false

# 移动到一个可选节点，更新访问状态、解锁后续路线，并触发节点事件。
func move_to_node(node_id: String) -> bool:
	if not nodes.has(node_id) or not nodes[node_id].is_selectable:
		return false
	if not nodes.has(current_node_id) or not nodes[current_node_id].next_node_ids.has(node_id):
		return false

	var current_node = nodes[current_node_id]
	current_node.is_current = false
	current_node.on_exit()
	node_exited.emit(current_node_id)
	var traveled_edge_key := "%s_%s" % [current_node_id, node_id]
	if edges.has(traveled_edge_key):
		edges[traveled_edge_key].is_unlocked = true
		edges[traveled_edge_key].is_traveled = true

	current_node_id = node_id
	var next_node = nodes[current_node_id]
	next_node.is_current = true
	next_node.is_visited = true
	next_node.is_selectable = false

	_clear_selectable_nodes()

	for next_next_node_id in next_node.next_node_ids:
		if nodes.has(next_next_node_id):
			nodes[next_next_node_id].is_selectable = true

		var edge_key = "%s_%s" % [node_id, next_next_node_id]
		if edges.has(edge_key):
			edges[edge_key].is_unlocked = true

	node_entered.emit(node_id)

	_emit_game_event(next_node)

	map_updated.emit()

	if end_node_ids.has(node_id):
		reached_end.emit()
		return true

	return true

# 将节点 on_enter 返回的业务事件转成地图管理器信号。
func _emit_game_event(node: MapNode) -> void:
	var event_data := node.on_enter()
	if event_data.is_empty():
		return

	match event_data.type:
		"combat_start", "elite_combat_start":
			combat_event.emit(event_data)
		"rest_start":
			rest_event.emit(event_data)
		"event_start":
			event_triggered.emit(event_data)
		"treasure_start":
			treasure_event.emit(event_data)

func to_save_data() -> Dictionary:
	var node_items := []
	for node in nodes.values():
		node_items.append(_node_to_save_data(node))
	var edge_items := []
	for edge in edges.values():
		edge_items.append({
			"start_node_id": edge.start_node_id,
			"end_node_id": edge.end_node_id,
			"is_unlocked": edge.is_unlocked,
			"is_traveled": edge.is_traveled
		})
	return {
		"map_id": map_id,
		"name": map_name,
		"nodes": node_items,
		"edges": edge_items,
		"start_node_id": start_node_id,
		"end_node_ids": end_node_ids.duplicate(),
		"current_node_id": current_node_id
	}

func restore_from_save_data(saved_map: Dictionary) -> bool:
	if saved_map.is_empty() or not saved_map.get("nodes", []) is Array or not saved_map.get("edges", []) is Array:
		return false
	init_map(saved_map)
	current_node_id = str(saved_map.get("current_node_id", start_node_id))
	for node_data in saved_map.get("nodes", []):
		if not node_data is Dictionary:
			continue
		var node_id := str(node_data.get("id", ""))
		if not nodes.has(node_id):
			continue
		var node = nodes[node_id]
		node.is_visited = bool(node_data.get("is_visited", false))
		node.is_current = bool(node_data.get("is_current", false))
		node.is_selectable = bool(node_data.get("is_selectable", false))
	for edge_data in saved_map.get("edges", []):
		if not edge_data is Dictionary:
			continue
		var edge_key := "%s_%s" % [str(edge_data.get("start_node_id", "")), str(edge_data.get("end_node_id", ""))]
		if edges.has(edge_key):
			edges[edge_key].is_unlocked = bool(edge_data.get("is_unlocked", false))
			edges[edge_key].is_traveled = bool(edge_data.get("is_traveled", false))
	map_updated.emit()
	return nodes.has(current_node_id)

func _node_to_save_data(node: MapNode) -> Dictionary:
	return {
		"id": node.id,
		"node_type": node.node_type,
		"position_x": node.position.x,
		"position_y": node.position.y,
		"node_data": node.node_data.duplicate(true),
		"next_node_ids": node.next_node_ids.duplicate(),
		"is_visited": node.is_visited,
		"is_current": node.is_current,
		"is_selectable": node.is_selectable
	}

# 返回当前所在节点。
func get_current_node() -> MapNode:
	return nodes.get(current_node_id, null)

# 返回当前可以选择前往的节点。
func get_selectable_nodes() -> Array[MapNode]:
	var selectable_nodes: Array[MapNode] = []
	for node in nodes.values():
		if node.is_selectable:
			selectable_nodes.append(node)
	return selectable_nodes

# 返回已经访问过的节点。
func get_visited_nodes() -> Array[MapNode]:
	var visited_nodes: Array[MapNode] = []
	for node in nodes.values():
		if node.is_visited:
			visited_nodes.append(node)
	return visited_nodes

# 返回地图中的所有节点。
func get_all_nodes() -> Array[MapNode]:
	var all_nodes: Array[MapNode] = []
	for node in nodes.values():
		all_nodes.append(node)
	return all_nodes

# 返回地图中的所有路线边。
func get_all_edges() -> Array[MapEdge]:
	var all_edges: Array[MapEdge] = []
	for edge in edges.values():
		all_edges.append(edge)
	return all_edges
