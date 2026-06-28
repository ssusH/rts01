class_name NodeType

# 路线地图中的节点类型枚举，供生成器、运行时状态和 UI 统一使用。
enum {
	START,
	END,
	COMBAT,
	ELITE,
	REST,
	EVENT,
	TREASURE
}

# 返回节点类型在地图 UI 上显示的中文名称。
static func get_display_name(type: int) -> String:
	match type:
		START:
			return "起点"
		END:
			return "终点"
		COMBAT:
			return "战斗"
		ELITE:
			return "精英"
		REST:
			return "恢复"
		EVENT:
			return "事件"
		TREASURE:
			return "宝藏"
	return "未知"

# 返回节点类型对应的基础显示颜色。
static func get_display_color(type: int) -> Color:
	match type:
		START:
			return Color.GREEN
		END:
			return Color.RED
		COMBAT:
			return Color.ORANGE
		ELITE:
			return Color.PURPLE
		REST:
			return Color.CYAN
		EVENT:
			return Color.YELLOW
		TREASURE:
			return Color(1.0, 0.78, 0.22)
	return Color.GRAY
