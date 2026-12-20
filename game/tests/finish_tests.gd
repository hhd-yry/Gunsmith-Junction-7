extends SceneTree
## 两处画面共用同一组外观数据，隔离测试不读取玩家的存档。

const Finish := preload("res://ui/finish_view.gd")
const Catalog := preload("res://sim/part_catalog.gd")
const Bench := preload("res://scenes/workbench_view.gd")
const SAMPLE := {"color": "#4b927b", "title": "绣河短笺", "engraving": "代我问候南北的故人"}

var _errors := 0
var _count := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, title: String) -> void:
	_count += 1
	if not ok:
		_errors += 1
		print("FAIL ", title)


func _run() -> void:
	create_timer(8).timeout.connect(func() -> void: quit(2))
	var preview := Finish.new()
	preview.size = Vector2(466, 242)
	preview.position = Vector2(77, 96)
	root.add_child(preview)
	await process_frame
	await process_frame
	_check(preview._parts.size() == 9, "预览组装九件模型")
	_check(preview.get_child(0).size == Vector2i(466, 242), "视口适配预览框")
	var model: Node3D = preview._parts.slide.get_node("Model")
	var slide: MeshInstance3D = model.find_children("*", "MeshInstance3D", true, false).front()
	var original: Color = slide.get_active_material(0).albedo_color
	preview.display(SAMPLE)
	await process_frame
	_check(slide.get_active_material(0).albedo_color.is_equal_approx(Color(SAMPLE.color)), "预览应用涂装")
	_check(slide.mesh.surface_get_material(0).albedo_color == original, "原始共享材质未改变")
	var labels := preview._turntable.find_children("*", "Label3D", true, false)
	_check(labels.size() == 4, "两侧各有名称和刻字")
	for label in labels:
		_check(not label.no_depth_test and not label.double_sided, "刻字遵守深度测试并隐藏背面")
	_check(labels.filter(func(node): return node.text == SAMPLE.title).size() == 2, "名称来自订单")
	_check(labels.filter(func(node): return node.text == SAMPLE.engraving).size() == 2, "刻字来自订单")
	_drag(preview)
	preview.display({"color": "#df7557", "title": "江上秋风 7", "engraving": "Junction 007"})
	await process_frame
	_check(preview._turntable.find_children("*", "Label3D", true, false).size() == 4, "改字替换旧内容")
	preview.display({})
	_check(slide.get_active_material(0).albedo_color == original, "清空涂装恢复原色")
	_check(preview._turntable.find_children("*", "Label3D", true, false).is_empty(), "清空刻字")
	preview.queue_free()
	await process_frame
	_bench()
	await process_frame
	await process_frame
	print("涂装预览测试 %d 项，失败 %d 项" % [_count, _errors])
	quit(1 if _errors else 0)


func _drag(preview: Finish) -> void:
	var initial := preview._turntable.basis
	var pos := Vector2(146, 178)
	var press := InputEventMouseButton.new()
	press.position = pos
	press.global_position = pos
	press.pressed = true
	press.button_index = MOUSE_BUTTON_LEFT
	root.push_input(press, true)
	var move := InputEventMouseMotion.new()
	move.relative = Vector2(27, 5)
	move.position = pos + move.relative
	move.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(move, true)
	_check(not preview._turntable.basis.is_equal_approx(initial), "按住鼠标拖动旋转")
	var release := press.duplicate() as InputEventMouseButton
	release.pressed = false
	root.push_input(release, true)
	_check(not preview._dragging, "松手停止旋转")
	press.double_click = true
	root.push_input(press, true)
	_check(preview._turntable.basis.is_equal_approx(initial), "双击复位")
	root.push_input(release, true)


func _bench() -> void:
	var bench := Node3D.new()
	var view := Bench.new()
	root.add_child(bench)
	bench.add_child(view)
	var slots: Array = Catalog.load_kit().slots
	var parts := view.build(slots, bench)
	var sample: MeshInstance3D = view._collect_meshes(parts.slide).front()
	var base_color: Color = sample.get_active_material(0).albedo_color
	var ghost: MeshInstance3D = view._collect_meshes(view.ghosts[5]).front()
	var ghost_color: Color = ghost.get_active_material(0).albedo_color
	Finish.apply_to(parts, SAMPLE)
	view.highlight(parts.slide, true)
	view.highlight(parts.slide, false)
	_check(ghost.get_active_material(0).albedo_color == ghost_color, "透明引导保持原色")
	_check(sample.get_active_material(0).albedo_color.is_equal_approx(Color(SAMPLE.color)), "高亮后恢复涂装")
	var stamp: Label3D = parts.slide.find_children("*", "Label3D", true, false).front()
	var anchor := stamp.global_position
	parts.slide.reparent(view.gun_root, false)
	parts.slide.transform = view.installed_transform(parts.slide, 5)
	_check(not anchor.is_equal_approx(stamp.global_position), "刻字随实物进入成品")
	Finish.apply_to(parts, {})
	_check(sample.get_active_material(0).albedo_color == base_color, "工位清空涂装恢复材质")
	bench.queue_free()
