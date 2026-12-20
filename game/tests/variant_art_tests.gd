extends SceneTree
## 外壳、三组饰件和动态取景。独立视口不接触玩家存档。
const Finish := preload("res://ui/finish_view.gd")
const DESIGN := {"title": "夜班车", "engraving": "有票就走", "color": "#207b9f"}
const SHELL := "Model/VariantArt"
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ", message)


func _run() -> void:
	var preview := Finish.new()
	preview.size = Vector2(440, 230)
	root.add_child(preview)
	await process_frame
	var frame: Node3D = preview._parts.frame
	_check(not frame.has_node(SHELL), "空白旧档没有附加轮廓")
	var baseline := preview._camera.size
	preview.display(DESIGN.merged({"family": "carbine"}))
	var long_body := frame.get_node(SHELL) as MeshInstance3D
	_check(long_body.mesh.get_aabb().size.x > 0.4, "巡线有独立长轮廓")
	_check(preview._camera.size > baseline, "横向自动取景")
	Finish.set_variant_visible(preview._parts, false)
	_check(not long_body.visible, "零件分散时隐藏外壳")
	Finish.set_variant_visible(preview._parts, true)
	_check(long_body.visible, "完成装配后恢复外壳")
	preview.display(DESIGN.merged({"family": "scatter"}))
	var short_body := frame.get_node(SHELL) as MeshInstance3D
	_check(short_body.mesh.get_aabb().size.x < long_body.mesh.get_aabb().size.x, "雷雨的外壳短于巡线")
	_check(short_body.mesh.get_aabb().size.z > long_body.mesh.get_aabb().size.z, "雷雨有独立宽度")
	_check(not long_body.is_inside_tree(), "旧外壳离开场景")
	var options := {"sight": ["dot", "halo", "scope"], "shell": ["stripe", "fin", "coil"], "emblem": ["star", "seal", "post"]}
	for slot in options:
		for id in options[slot]:
			var selection := {}
			selection[slot] = id
			preview.display(DESIGN.merged({"family": "pistol", "mods": selection}))
			var option := frame.get_node(SHELL) as MeshInstance3D
			_check(option.mesh.get_surface_count() == 1 and option.mesh.get_aabb().size.length() > 0, "可见饰件 " + id)
	_check(preview._turntable.find_children("*", "Label3D", true, false).size() == 4, "改装保留两侧刻字")
	_check(preview._turntable.find_children("VariantArt", "MeshInstance3D", true, false).size() == 1, "切换时无重复饰件")
	preview.display({"family":"pistol", "mods":{"sight":"","shell":"","emblem":""}})
	_check(not frame.has_node(SHELL) and is_equal_approx(preview._camera.size, baseline), "卸下饰件恢复原尺寸")
	preview.queue_free()
	await process_frame
	print("枪型外观测试 %d 项，失败 %d 项" % [checks, failures])
	quit(1 if failures else 0)
