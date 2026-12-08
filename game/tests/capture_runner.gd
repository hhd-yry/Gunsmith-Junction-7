extends Node
## 自动化截图夹具。
##
## 加载主场景，用脚本驱动交互，把每一步的画面存成 PNG。
## 目的是让开发者（或 AI）在不亲手操作的情况下，看到游戏真正渲染出来的样子。
##
## 运行方式（必须有窗口，不能用 --headless）：
##   godot --path game res://tests/capture_runner.tscn
##
## 输出目录见 OUT_DIR。

## 截图输出到仓库根目录的 shots/（已在 .gitignore 中）
var _out_dir := ""
var _main: Node3D


func _ready() -> void:
	_out_dir = ProjectSettings.globalize_path("res://").path_join("../shots").simplify_path()
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	_run()


func _run() -> void:
	await _wait(30)
	await _shot("01_idle")

	var camera: Camera3D = _main._camera
	var parts: Dictionary = _main._parts_by_slot

	# ── 悬停：看高亮和名称提示 ──────────────────────────
	var trigger: Node3D = parts.get("trigger")
	if trigger != null:
		await _aim(camera.unproject_position(trigger.global_position))
		await _shot("02_hover_trigger")

	# ── F 键：零件检视 ──────────────────────────────────
	await _key(KEY_F)
	await _shot("03_part_focus")
	await _key(KEY_F)
	await _wait(20)

	# ── 拖拽装入第一个零件（握把 → 槽位 0）──────────────
	var grip: Node3D = parts.get("grip")
	if grip != null:
		var grip_screen := camera.unproject_position(grip.global_position)
		await _aim(grip_screen)
		_press(true)
		await _wait(4)

		var ghost: MeshInstance3D = _main._ghost_nodes[0]
		var slot_screen := camera.unproject_position(ghost.global_position)
		for i in range(1, 11):
			_main._debug_mouse = grip_screen.lerp(slot_screen, float(i) / 10.0)
			await _wait(2)
		await _shot("04_dragging")

		_press(false)
		await _wait(34)
		await _shot("05_placed")

	# ── F 键：整枪检视 ──────────────────────────────────
	var gun_center: Vector3 = _main._gun_body.global_position
	await _aim(camera.unproject_position(gun_center))
	await _key(KEY_F)
	await _shot("06_gun_focus")
	await _key(KEY_F)
	await _wait(20)

	await _shot("07_back_to_idle")
	get_tree().quit()


func _wait(frames: int) -> void:
	for _i in frames:
		await get_tree().process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var path := _out_dir + "/" + name + ".png"
	var err := image.save_png(path)
	if err == OK:
		print("[shot] " + path)
	else:
		push_error("截图保存失败：" + path + " (" + str(err) + ")")


func _aim(screen_pos: Vector2) -> void:
	_main._debug_mouse = screen_pos
	await _wait(8)


func _key(keycode: Key) -> void:
	var down := InputEventKey.new()
	down.keycode = keycode
	down.pressed = true
	Input.parse_input_event(down)
	await _wait(2)

	var up := InputEventKey.new()
	up.keycode = keycode
	up.pressed = false
	Input.parse_input_event(up)
	await _wait(30)


func _press(pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = _main._mouse_position()
	Input.parse_input_event(event)
