extends Node
## DSH Vision · Godot 画面捕获夹具
##
## 用 JSON 脚本驱动一段固定交互，把每一步的画面截图落盘，
## 让没有眼睛的 AI（或 CI）能验证游戏渲染与交互是否正常。
##
## 用法（必须有窗口，不能用 --headless）：
##   godot --path <项目> res://addons/dsh_vision/capture_runner.tscn \
##         -- --scenario=res://addons/dsh_vision/scenarios/demo.json \
##            --out=res://shots
##
## 工位场景使用 --fixed-fps 60，drag_part 逐件投放并核对进度，expect 核对状态。
## 截图输出目录必须是可写路径（res:// 在导出包里不可写，但编辑器运行时可以）。

const DEFAULT_SCENARIO := "res://addons/dsh_vision/scenarios/demo.json"
const DEFAULT_OUT := "res://shots"

var _out_dir := ""
var _root: Node = null
var _supports_debug_mouse := false
var _current_mouse := Vector2.ZERO
var _failed := false


func _ready() -> void:
	# 看门狗：无论脚本出什么错，最多 90 秒后强制退出，避免窗口卡死
	get_tree().create_timer(90.0).timeout.connect(_on_watchdog)

	var args := _parse_args(OS.get_cmdline_user_args())
	var scenario_path: String = args.get("scenario", DEFAULT_SCENARIO)
	var out_arg: String = args.get("out", DEFAULT_OUT)

	_out_dir = ProjectSettings.globalize_path(out_arg)
	if DirAccess.make_dir_recursive_absolute(_out_dir) != OK:
		push_error("无法创建截图目录：" + _out_dir)
		get_tree().quit(1)
		return

	var config := _load_json(scenario_path)
	if config.is_empty():
		push_error("无法读取场景脚本：" + scenario_path)
		get_tree().quit(1)
		return

	_apply_window(config)

	var scene_path := str(config.get("scene", ""))
	if scene_path.is_empty():
		push_error("场景脚本缺少 scene 字段")
		get_tree().quit(1)
		return

	var packed := load(scene_path)
	if packed == null:
		push_error("无法加载场景：" + scene_path)
		get_tree().quit(1)
		return

	_root = packed.instantiate()
	add_child(_root)
	_supports_debug_mouse = _has_property(_root, "_debug_mouse")
	print("[dsh] scene=" + scene_path + "  debug_mouse=" + str(_supports_debug_mouse))

	await _run_steps(config.get("steps", []))
	print("[dsh] done -> " + _out_dir)
	get_tree().quit(1 if _failed else 0)


# ── 步骤执行 ────────────────────────────────────────────────

func _run_steps(steps: Array) -> void:
	for step in steps:
		if _failed:
			return
		if not step is Dictionary:
			_fail("步骤格式错误")
			return
		if step.has("wait"):
			await _wait(int(step["wait"]))
		elif step.has("drag_part"):
			await _drag_part(step.drag_part)
		elif step.has("expect"):
			for field in step.expect:
				if _root.get(field) != step.expect[field]:
					_fail("工位状态不符：" + field)
		elif step.has("shot"):
			await _shot(str(step["shot"]))
		elif step.has("mouse"):
			_move_mouse(step["mouse"])
		elif step.has("press"):
			_send_button(str(step["press"]), true)
			await _wait(2)
		elif step.has("release"):
			_send_button(str(step["release"]), false)
			await _wait(2)
		elif step.has("click"):
			await _click(str(step["click"]))
		elif step.has("key_down"):
			_send_key(str(step["key_down"]), true)
			await _wait(2)
		elif step.has("key_up"):
			_send_key(str(step["key_up"]), false)
			await _wait(2)
		elif step.has("quit"):
			return
		else:
			_fail("未知步骤：" + str(step))


func _fail(text: String) -> void:
	_failed = true
	push_error("[dsh] " + text)


func _drag_part(id: String) -> void:
	var start: int = _root._current_index
	if not _root._parts_by_slot.has(id) or start >= _root._slots.size():
		_fail("无效拖放：" + id)
		return
	var part: Node3D = _root._parts_by_slot[id]
	var camera: Camera3D = _root._camera
	_move_mouse(camera.unproject_position(part.global_position))
	await _wait(3)
	_send_button("left", true)
	await _wait(3)
	if _root._held_part != part:
		_fail("拾取失败：" + id)
		return
	_move_mouse(camera.unproject_position(_root._ghost_nodes[start].global_position))
	await _wait(4)
	_send_button("left", false)
	await _wait(22)
	if _root._current_index != start + 1 or part.get_parent() != _root._gun_root:
		_fail("拖放后状态不符：" + id)


func _wait(frames: int) -> void:
	for _i in frames:
		await get_tree().process_frame


func _on_watchdog() -> void:
	push_error("[dsh] 看门狗超时，强制退出")
	get_tree().quit(2)


func _shot(shot_name: String) -> void:
	# 等这一帧真正画完，否则拿到的是上一帧或空白
	if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MINIMIZED:
		RenderingServer.force_draw()
	else:
		await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var path := _out_dir.path_join(shot_name + ".png")
	var err := image.save_png(path)
	if err == OK:
		print("[dsh] shot " + path)
	else:
		_fail("截图保存失败 " + path + " (" + str(err) + ")")


# ── 输入注入 ────────────────────────────────────────────────

func _move_mouse(pos) -> void:
	var point := Vector2(float(pos[0]), float(pos[1]))
	_current_mouse = point
	# 真实光标：让没有覆盖点的普通游戏也能响应。
	# 用动态调用，避免不同 Godot 版本 API 改名导致整个脚本解析失败。
	var viewport := get_viewport()
	if not _supports_debug_mouse and viewport != null and viewport.has_method("warp_mouse"):
		viewport.call("warp_mouse", point)
	# 游戏如果暴露了覆盖点，就精确写入（确定性，不依赖窗口焦点）
	if _supports_debug_mouse:
		_root.set("_debug_mouse", point)


func _send_button(name: String, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT if name == "left" else MOUSE_BUTTON_RIGHT
	event.pressed = pressed
	event.position = _current_mouse
	Input.parse_input_event(event)


func _click(name: String) -> void:
	_send_button(name, true)
	await _wait(2)
	_send_button(name, false)
	await _wait(2)


func _send_key(key_name: String, pressed: bool) -> void:
	var code := OS.find_keycode_from_string(key_name)
	if code == 0:
		push_warning("[dsh] 无法解析键名：" + key_name)
		return
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)


# ── 工具 ────────────────────────────────────────────────────

func _parse_args(args: PackedStringArray) -> Dictionary:
	var out := {}
	for arg in args:
		if not arg.begins_with("--"):
			continue
		var pair := arg.substr(2).split("=", true, 1)
		out[pair[0]] = pair[1] if pair.size() == 2 else "true"
	return out


func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}


func _apply_window(config: Dictionary) -> void:
	var width := int(config.get("width", 0))
	var height := int(config.get("height", 0))
	if width > 0 and height > 0:
		DisplayServer.window_set_size(Vector2i(width, height))


func _has_property(node: Node, property_name: String) -> bool:
	for info in node.get_property_list():
		if str(info.name) == property_name:
			return true
	return false
