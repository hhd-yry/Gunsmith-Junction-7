extends Control
## 高亮角标使用与吸附判断相同的投影包围盒。

var _part := Rect2()
var _target := Rect2()
var _ready_to_drop := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func update_guides(part: Rect2, target: Rect2, can_drop := false) -> void:
	_part = part
	_target = target
	_ready_to_drop = can_drop
	queue_redraw()


func _draw() -> void:
	if _part.has_area():
		_brackets(_part.grow(6), Color("#f6bd63"))
	if _target.has_area():
		_brackets(_target.grow(5), Color("#97efae") if _ready_to_drop else Color("#95eaf2"))


func _brackets(rect: Rect2, color: Color) -> void:
	for x in [-1, 1]:
		for y in [-1, 1]:
			var corner := (rect.get_center() + Vector2(x, y) * rect.size * 0.5).round()
			draw_line(corner, corner - Vector2(7 * x, 0), color, 2)
			draw_line(corner, corner - Vector2(0, 7 * y), color, 2)
