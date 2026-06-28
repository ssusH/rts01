extends Area2D
class_name EquipmentPickup

signal pickup_clicked(pickup: EquipmentPickup)

var item: Dictionary = {}
var _phase: float = 0.0

func setup(item_data: Dictionary) -> void:
	item = item_data.duplicate(true)
	queue_redraw()

func _ready() -> void:
	input_pickable = true
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 18.0
	shape.shape = circle
	add_child(shape)

func _process(delta: float) -> void:
	_phase += delta * 4.0
	queue_redraw()

func _input_event(_viewport: Viewport, event: InputEvent, _shape_idx: int) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		pickup_clicked.emit(self)
		get_viewport().set_input_as_handled()

func _draw() -> void:
	var color := _tier_color(int(item.get("tier", 1)))
	var glow_alpha := 0.18 + sin(_phase) * 0.06
	draw_circle(Vector2.ZERO, 24.0, Color(color.r, color.g, color.b, glow_alpha))
	draw_arc(Vector2.ZERO, 22.0, 0.0, TAU, 48, Color(color.r, color.g, color.b, 0.55), 2.0)
	var points := PackedVector2Array([
		Vector2(0.0, -16.0),
		Vector2(15.0, 12.0),
		Vector2(-15.0, 12.0)
	])
	draw_colored_polygon(points, color)
	draw_polyline(PackedVector2Array([points[0], points[1], points[2], points[0]]), Color(0.03, 0.035, 0.04, 0.95), 2.0)

func _tier_color(tier: int) -> Color:
	match tier:
		2:
			return Color(0.58, 0.9, 0.68)
		3:
			return Color(0.55, 0.72, 1.0)
		4:
			return Color(1.0, 0.72, 0.32)
	return Color(0.92, 0.92, 0.86)
