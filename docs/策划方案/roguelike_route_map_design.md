# Roguelike路线地图系统设计

## 1. 系统概述

设计一个类似《杀戮尖塔》的路线选择地图系统，玩家可以在网状地图上选择前进路线，不同节点触发不同游戏内容。系统需要支持灵活的节点类型扩展和地图生成。

## 2. 核心架构

### 2.1 目录结构

```
scripts/
└── Map/
    └── RoguelikeMap/
        ├── RoguelikeMap.gd       # 地图管理器
        ├── MapNode.gd           # 节点基类
        ├── MapEdge.gd           # 节点连接边
        ├── NodeType.gd          # 节点类型枚举
        └── NodeTypes/
            ├── StartNode.gd     # 起点节点
            ├── EndNode.gd       # 终点节点
            ├── CombatNode.gd    # 战斗节点
            ├── EliteNode.gd     # 精英战斗节点
            ├── RestNode.gd      # 恢复点
            └── EventNode.gd     # 事件节点
```

### 2.2 核心类设计

#### 2.2.1 NodeType.gd（节点类型枚举）

```gdscript
class_name NodeType

enum {
    START,      # 起点
    END,        # 终点
    COMBAT,     # 普通战斗
    ELITE,      # 精英战斗
    REST,       # 恢复点
    EVENT       # 事件
}
```

#### 2.2.2 MapNode.gd（节点基类）

```gdscript
class_name MapNode extends Resource

@export var id: String = ""
@export var node_type: int = NodeType.START
@export var position: Vector2 = Vector2.ZERO
@export var is_visited: bool = false
@export var is_current: bool = false
@export var is_selectable: bool = false

# 节点特有的数据，子类可扩展
@export var node_data: Dictionary = {}

# 相邻节点ID列表
@export var next_node_ids: Array[String] = []

# 节点进入时触发的方法
func on_enter() -> void:
    pass

# 节点离开时触发的方法
func on_exit() -> void:
    pass

# 获取节点的可视化资源路径
func get_visual_resource() -> String:
    return "res://assets/Map/Node/default_node.tres"
```

#### 2.2.3 MapEdge.gd（节点连接边）

```gdscript
class_name MapEdge extends Resource

@export var start_node_id: String = ""
@export var end_node_id: String = ""
@export var is_unlocked: bool = false

# 获取边的可视化资源路径
func get_visual_resource() -> String:
    return "res://assets/Map/Edge/default_edge.tres"
```

#### 2.2.4 RoguelikeMap.gd（地图管理器）

```gdscript
class_name RoguelikeMap extends Node

# 地图节点字典
var nodes: Dictionary = {}

# 地图边字典
var edges: Dictionary = {}

# 当前节点ID
var current_node_id: String = ""

# 起点节点ID
var start_node_id: String = ""

# 终点节点ID列表
var end_node_ids: Array[String] = []

# 信号定义
# 节点进入信号
signal node_entered(node_id: String)
# 节点离开信号
signal node_exited(node_id: String)
# 到达终点信号
signal reached_end()

# 初始化地图
func init_map(map_data: Dictionary) -> void:
    # 加载节点
    for node_data in map_data.nodes:
        var node = create_node_from_data(node_data)
        nodes[node.id] = node
    
    # 加载边
    for edge_data in map_data.edges:
        var edge = MapEdge.new()
        edge.start_node_id = edge_data.start_node_id
        edge.end_node_id = edge_data.end_node_id
        edge.is_unlocked = edge_data.is_unlocked
        edges["%s_%s" % [edge.start_node_id, edge.end_node_id]] = edge
    
    # 设置起点
    start_node_id = map_data.start_node_id
    current_node_id = start_node_id
    
    # 设置终点列表
    end_node_ids = map_data.end_node_ids
    
    # 初始化节点状态
    initialize_node_states()

# 根据节点数据创建节点实例
func create_node_from_data(node_data: Dictionary) -> MapNode:
    var node_type = node_data.node_type
    var node = null
    
    match node_type:
        NodeType.START:
            node = load("res://scripts/Map/RoguelikeMap/NodeTypes/StartNode.gd").new()
        NodeType.END:
            node = load("res://scripts/Map/RoguelikeMap/NodeTypes/EndNode.gd").new()
        NodeType.COMBAT:
            node = load("res://scripts/Map/RoguelikeMap/NodeTypes/CombatNode.gd").new()
        NodeType.ELITE:
            node = load("res://scripts/Map/RoguelikeMap/NodeTypes/EliteNode.gd").new()
        NodeType.REST:
            node = load("res://scripts/Map/RoguelikeMap/NodeTypes/RestNode.gd").new()
        NodeType.EVENT:
            node = load("res://scripts/Map/RoguelikeMap/NodeTypes/EventNode.gd").new()
        _:
            node = MapNode.new()
    
    # 设置节点属性
    node.id = node_data.id
    node.node_type = node_data.node_type
    node.position = Vector2(node_data.position_x, node_data.position_y)
    node.node_data = node_data.node_data
    node.next_node_ids = node_data.next_node_ids
    
    return node

# 初始化节点状态
func initialize_node_states() -> void:
    # 重置所有节点状态
    for node in nodes.values():
        node.is_visited = false
        node.is_current = false
        node.is_selectable = false
    
    # 设置起点状态
    if nodes.has(start_node_id):
        var start_node = nodes[start_node_id]
        start_node.is_current = true
        start_node.is_visited = true
        
        # 解锁起点的下一个节点
        for next_node_id in start_node.next_node_ids:
            if nodes.has(next_node_id):
                nodes[next_node_id].is_selectable = true
            
            # 解锁连接边
            var edge_key = "%s_%s" % [start_node_id, next_node_id]
            if edges.has(edge_key):
                edges[edge_key].is_unlocked = true

# 移动到下一个节点
func move_to_node(node_id: String) -> bool:
    # 检查节点是否可选
    if not nodes.has(node_id) or not nodes[node_id].is_selectable:
        return false
    
    # 离开当前节点
    var current_node = nodes[current_node_id]
    current_node.is_current = false
    emit_signal("node_exited", current_node_id)
    
    # 更新当前节点
    current_node_id = node_id
    var next_node = nodes[current_node_id]
    next_node.is_current = true
    next_node.is_visited = true
    next_node.is_selectable = false
    
    # 解锁下一个节点的后续节点
    for next_next_node_id in next_node.next_node_ids:
        if nodes.has(next_next_node_id):
            nodes[next_next_node_id].is_selectable = true
        
        # 解锁连接边
        var edge_key = "%s_%s" % [node_id, next_next_node_id]
        if edges.has(edge_key):
            edges[edge_key].is_unlocked = true
    
    # 触发节点进入事件
    next_node.on_enter()
    emit_signal("node_entered", node_id)
    
    # 检查是否到达终点
    if end_node_ids.has(node_id):
        emit_signal("reached_end")
    
    return true

# 获取当前节点
func get_current_node() -> MapNode:
    return nodes.get(current_node_id, null)

# 获取所有可选节点
func get_selectable_nodes() -> Array[MapNode]:
    var selectable_nodes = []
    for node in nodes.values():
        if node.is_selectable:
            selectable_nodes.append(node)
    return selectable_nodes

# 获取已访问节点
func get_visited_nodes() -> Array[MapNode]:
    var visited_nodes = []
    for node in nodes.values():
        if node.is_visited:
            visited_nodes.append(node)
    return visited_nodes
```

#### 2.2.5 具体节点类型实现

##### StartNode.gd（起点节点）

```gdscript
extends MapNode

func _init() -> void:
    node_type = NodeType.START

func get_visual_resource() -> String:
    return "res://assets/Map/Node/start_node.tres"
```

##### EndNode.gd（终点节点）

```gdscript
extends MapNode

func _init() -> void:
    node_type = NodeType.END

func get_visual_resource() -> String:
    return "res://assets/Map/Node/end_node.tres"
```

##### CombatNode.gd（普通战斗节点）

```gdscript
extends MapNode

# 战斗数据结构
@export var combat_data: Dictionary = {
    "enemy_ids": [],        # 敌人ID列表
    "difficulty": 1,        # 难度系数
    "rewards": []           # 奖励列表
}

func _init() -> void:
    node_type = NodeType.COMBAT

func on_enter() -> void:
    # 触发战斗事件
    var combat_event = {
        "type": "combat_start",
        "enemies": combat_data.enemy_ids,
        "difficulty": combat_data.difficulty,
        "rewards": combat_data.rewards
    }
    # 发送战斗事件给战斗系统
    get_tree().root.emit_signal("combat_event", combat_event)

func get_visual_resource() -> String:
    return "res://assets/Map/Node/combat_node.tres"
```

##### EliteNode.gd（精英战斗节点）

```gdscript
extends CombatNode

# 精英战斗特有的数据
@export var elite_bonus: Dictionary = {
    "extra_rewards": [],    # 额外奖励
    "boss_like": false      # 是否像Boss一样
}

func _init() -> void:
    node_type = NodeType.ELITE
    combat_data.difficulty = 2  # 默认难度更高

func on_enter() -> void:
    # 增强精英战斗事件
    var combat_event = {
        "type": "elite_combat_start",
        "enemies": combat_data.enemy_ids,
        "difficulty": combat_data.difficulty,
        "rewards": combat_data.rewards + elite_bonus.extra_rewards,
        "is_elite": true,
        "is_boss_like": elite_bonus.boss_like
    }
    # 发送精英战斗事件给战斗系统
    get_tree().root.emit_signal("combat_event", combat_event)

func get_visual_resource() -> String:
    return "res://assets/Map/Node/elite_node.tres"
```

##### RestNode.gd（恢复点节点）

```gdscript
extends MapNode

# 恢复选项
@export var rest_options: Array[Dictionary] = [
    {
        "type": "heal",
        "amount": 50,
        "description": "恢复50点生命值"
    },
    {
        "type": "remove_debuff",
        "description": "移除一个负面效果"
    }
]

func _init() -> void:
    node_type = NodeType.REST

func on_enter() -> void:
    # 触发恢复事件
    var rest_event = {
        "type": "rest_start",
        "options": rest_options
    }
    # 发送恢复事件给玩家系统
    get_tree().root.emit_signal("rest_event", rest_event)

func get_visual_resource() -> String:
    return "res://assets/Map/Node/rest_node.tres"
```

##### EventNode.gd（事件节点）

```gdscript
extends MapNode

# 事件数据
@export var event_data: Dictionary = {
    "event_id": "",       # 事件ID
    "event_type": "",     # 事件类型
    "parameters": {},      # 事件参数
    "choices": []          # 事件选择
}

func _init() -> void:
    node_type = NodeType.EVENT

func on_enter() -> void:
    # 触发事件
    var event = {
        "type": "event_start",
        "event_id": event_data.event_id,
        "event_type": event_data.event_type,
        "parameters": event_data.parameters,
        "choices": event_data.choices
    }
    # 发送事件给事件系统
    get_tree().root.emit_signal("event_triggered", event)

func get_visual_resource() -> String:
    return "res://assets/Map/Node/event_node.tres"

## 3. 地图生成与数据结构

### 3.1 地图数据结构

地图数据采用JSON格式存储，便于编辑和扩展：

```json
{
  "map_id": "map_001",
  "name": "第一章：黑暗森林",
  "nodes": [
    {
      "id": "node_001",
      "node_type": 0,  // NodeType.START
      "position_x": 100,
      "position_y": 300,
      "node_data": {},
      "next_node_ids": ["node_002", "node_003"]
    },
    {
      "id": "node_002",
      "node_type": 2,  // NodeType.COMBAT
      "position_x": 300,
      "position_y": 200,
      "node_data": {
        "enemy_ids": ["enemy_001", "enemy_002"],
        "difficulty": 1,
        "rewards": ["item_001", "gold_50"]
      },
      "next_node_ids": ["node_004"]
    },
    {
      "id": "node_003",
      "node_type": 4,  // NodeType.REST
      "position_x": 300,
      "position_y": 400,
      "node_data": {
        "rest_options": [
          {"type": "heal", "amount": 50},
          {"type": "remove_debuff"}
        ]
      },
      "next_node_ids": ["node_004"]
    },
    {
      "id": "node_004",
      "node_type": 1,  // NodeType.END
      "position_x": 500,
      "position_y": 300,
      "node_data": {},
      "next_node_ids": []
    }
  ],
  "edges": [
    {
      "start_node_id": "node_001",
      "end_node_id": "node_002",
      "is_unlocked": false
    },
    {
      "start_node_id": "node_001",
      "end_node_id": "node_003",
      "is_unlocked": false
    },
    {
      "start_node_id": "node_002",
      "end_node_id": "node_004",
      "is_unlocked": false
    },
    {
      "start_node_id": "node_003",
      "end_node_id": "node_004",
      "is_unlocked": false
    }
  ],
  "start_node_id": "node_001",
  "end_node_ids": ["node_004"]
}
```

### 3.2 随机地图生成器

为了增加游戏的可玩性，可以实现随机地图生成器：

```gdscript
class_name MapGenerator extends Node

# 生成随机地图
gunc generate_random_map(map_id: String, width: int, height: int, node_count: int) -> Dictionary:
    var map_data = {
        "map_id": map_id,
        "name": "随机地图",
        "nodes": [],
        "edges": [],
        "start_node_id": "",
        "end_node_ids": []
    }
    
    # 生成节点
    var node_types = [NodeType.COMBAT, NodeType.ELITE, NodeType.REST, NodeType.EVENT]
    var positions = generate_node_positions(width, height, node_count)
    
    for i in range(node_count):
        var node = {
            "id": "node_%03d" % (i + 1),
            "node_type": 0 if i == 0 else node_types[randi() % node_types.size()],
            "position_x": positions[i].x,
            "position_y": positions[i].y,
            "node_data": generate_node_data(i),
            "next_node_ids": []
        }
        map_data.nodes.append(node)
    
    # 设置起点和终点
    map_data.start_node_id = map_data.nodes[0].id
    map_data.end_node_ids = [map_data.nodes[-1].id]
    
    # 生成边（单向连接）
    generate_edges(map_data, width, height)
    
    return map_data

# 生成节点位置
gunc generate_node_positions(width: int, height: int, count: int) -> Array[Vector2]:
    # 实现节点位置生成算法
    pass

# 生成节点数据
gunc generate_node_data(index: int) -> Dictionary:
    # 根据节点类型生成相应数据
    pass

# 生成边
gunc generate_edges(map_data: Dictionary, width: int, height: int) -> void:
    # 实现边生成算法
    pass
```

## 4. 扩展机制

### 4.1 添加新节点类型

系统设计支持轻松添加新的节点类型：

1. 创建新的节点类，继承自MapNode或现有节点类型
2. 在NodeType枚举中添加新类型
3. 在RoguelikeMap.create_node_from_data()中注册新类型

示例：添加商店节点

```gdscript
# 1. 创建ShopNode.gd
extends MapNode

@export var shop_items: Array[Dictionary] = []

func _init() -> void:
    node_type = NodeType.SHOP  # 假设已在枚举中添加

func on_enter() -> void:
    var shop_event = {
        "type": "shop_open",
        "items": shop_items
    }
    get_tree().root.emit_signal("shop_event", shop_event)

func get_visual_resource() -> String:
    return "res://assets/Map/Node/shop_node.tres"

# 2. 在NodeType.gd中添加枚举值
# enum {
#     START,      # 起点
#     END,        # 终点
#     COMBAT,     # 普通战斗
#     ELITE,      # 精英战斗
#     REST,       # 恢复点
#     EVENT,      # 事件
#     SHOP        # 商店
# }

# 3. 在RoguelikeMap.gd中注册
# match node_type:
#     NodeType.SHOP:
#         node = load("res://scripts/Map/RoguelikeMap/NodeTypes/ShopNode.gd").new()
```

### 4.2 节点数据扩展

每个节点都有node_data字典，可以根据需要扩展数据结构：

```gdscript
# 战斗节点扩展示例
var combat_node_data = {
    "enemy_ids": ["enemy_001", "enemy_002"],
    "difficulty": 1,
    "rewards": ["item_001", "gold_50"],
    "environment_effects": ["poison_fog", "darkness"],  # 扩展：环境效果
    "special_rules": ["no_healing"]  # 扩展：特殊规则
}
```

## 5. 与其他系统的集成

### 5.1 与战斗系统集成

```gdscript
# 战斗系统中监听战斗事件
func _ready() -> void:
    get_tree().root.connect("combat_event", self, "_on_combat_event")

func _on_combat_event(event: Dictionary) -> void:
    match event.type:
        "combat_start":
            # 启动普通战斗
            start_combat(event.enemies, event.difficulty, event.rewards)
        "elite_combat_start":
            # 启动精英战斗
            start_elite_combat(event.enemies, event.difficulty, event.rewards, event.is_boss_like)
```

### 5.2 与事件系统集成

```gdscript
# 事件系统中监听事件
func _ready() -> void:
    get_tree().root.connect("event_triggered", self, "_on_event_triggered")

func _on_event_triggered(event: Dictionary) -> void:
    # 处理事件
    EventSystem.process_event(event)
```

### 5.3 与UI系统集成

```gdscript
# 路线地图UI控制
class_name RouteMapUI extends Control

@export var map_manager: RoguelikeMap

func _ready() -> void:
    # 监听地图事件
    map_manager.connect("node_entered", self, "_on_node_entered")
    map_manager.connect("node_exited", self, "_on_node_exited")
    map_manager.connect("reached_end", self, "_on_reached_end")
    
    # 初始化UI
    update_map_display()

func update_map_display() -> void:
    # 更新节点和边的显示状态
    for node in map_manager.nodes.values():
        update_node_display(node)
    
    for edge in map_manager.edges.values():
        update_edge_display(edge)

func update_node_display(node: MapNode) -> void:
    # 更新单个节点的显示
    pass

func update_edge_display(edge: MapEdge) -> void:
    # 更新单条边的显示
    pass

func _on_node_selected(node_id: String) -> void:
    # 处理节点选择
    map_manager.move_to_node(node_id)

func _on_node_entered(node_id: String) -> void:
    # 更新当前节点显示
    pass

func _on_node_exited(node_id: String) -> void:
    # 更新已离开节点显示
    pass

func _on_reached_end() -> void:
    # 显示到达终点界面
    pass
```

## 6. 示例用法

### 6.1 加载和使用地图

```gdscript
# 在游戏管理器中使用路线地图
class_name GameManager extends Node

var route_map: RoguelikeMap

func _ready() -> void:
    # 创建地图管理器
    route_map = RoguelikeMap.new()
    add_child(route_map)
    
    # 加载地图数据
    var map_data = JSONLoader.load_json("res://assets/Map/route_maps/chapter_1.json")
    route_map.init_map(map_data)
    
    # 监听地图事件
    route_map.connect("node_entered", self, "_on_node_entered")
    route_map.connect("reached_end", self, "_on_reached_end")

func _on_node_entered(node_id: String) -> void:
    print("进入节点：", node_id)

func _on_reached_end() -> void:
    print("到达终点，章节完成！")
    # 处理章节完成逻辑
```

### 6.2 节点选择流程

```
1. 玩家在UI中选择可选节点
2. UI调用map_manager.move_to_node(node_id)
3. RoguelikeMap检查节点是否可选
4. 离开当前节点，更新状态
5. 进入新节点，触发on_enter()方法
6. 新节点发送相应事件（战斗、事件、恢复等）
7. 相关系统处理事件
8. 解锁新的可选节点
9. 更新UI显示
```

## 7. 性能与优化

### 7.1 节点数量限制
- 建议每张地图的节点数量控制在20-50个之间
- 过多节点会增加UI渲染和玩家选择的复杂度

### 7.2 懒加载机制
- 只在需要时加载节点的资源
- 对于复杂节点（如战斗节点），可以延迟加载战斗数据

### 7.3 缓存机制
- 缓存已生成的地图数据
- 缓存常用的节点资源

## 8. 测试与调试

### 8.1 测试场景
- 创建专门的测试场景用于测试路线地图系统
- 支持手动设置节点状态和测试不同节点类型

### 8.2 调试工具
- 添加调试功能，显示节点ID、类型和连接关系
- 支持快速跳转到任意节点
- 提供节点数据查看功能

## 9. 未来扩展方向

1. **动态节点生成**：根据玩家进度和选择动态生成后续节点
2. **节点连锁反应**：某些节点的选择会影响后续节点的类型和内容
3. **多人协作**：支持多人游戏中的路线选择协作
4. **节点定制化**：允许玩家通过游戏内机制定制节点内容
5. **地图主题化**：根据不同章节或主题生成不同风格的地图

---

**文档版本**：1.0.0
**最后更新**：2026-05-10