extends Node3D
## M0/M1 灰盒场景：俯视工位 + 零件拾取检视 + 实时求解读数。
##
## 交互：
##   - 左键单击零件 → 拿起，同时在右侧预览"装上这个零件后的数据"
##   - 按住左键拖动 → 旋转检视
##   - 右键 / 空格 / Esc → 放下，读数回到基础配置
##
## 设计约束：本文件只负责表现与交互。
## 所有物理计算都在 sim/ballistics.gd 里，那边不引用任何 Node。

const ROTATE_SENSITIVITY := 0.006
const INSPECT_DISTANCE_FACTOR := 2.2
const INSPECT_DISTANCE_MIN := 0.30
const INSPECT_DISTANCE_MAX := 1.40
const INSPECT_TIME := 0.16
const HIGHLIGHT_ENERGY := 0.45
const HIGHLIGHT_COLOR := Color(1.0, 0.78, 0.32)
const BENCH_TOP_Y := 0.95

## 基础装配：没拿起任何零件时，右侧显示的就是这套数据
const BASE_BUILD := {
	"barrel_length_mm": 406.0,
	"gas_system": "carbine",
	"buffer_mass_g": 95.0,
	"suppressor": false,
	"barrel_quality": 0.85,
	"mount_rigidity": 0.85,
	"trigger_weight_g": 2400.0,
	"total_mass_g": 3200.0,
}

var _camera: Camera3D
var _hovered: Node3D = null
var _held: Node3D = null
var _active_tween: Tween = null
var _pressed := false
var _press_moved := false
var _press_target: Node3D = null
var _balance: Dictionary = {}
var _readout: RichTextLabel


func _ready() -> void:
	_balance = Ballistics.load_balance()
	_build_environment()
	_build_room()
	_build_workbench()
	_build_parts()
	_build_lights()
	_build_camera()
	_build_hud()
	_refresh_readout({})
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


# ── 交互 ───────────────────────────────────────────────────

func _physics_process(_delta: float) -> void:
	if _held != null:
		return
	var hit := _raycast_part()
	if hit == _hovered:
		return
	_set_highlight(_hovered, false)
	_hovered = hit
	_set_highlight(_hovered, true)
	Input.set_default_cursor_shape(
		Input.CURSOR_POINTING_HAND if _hovered != null else Input.CURSOR_ARROW
	)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		if key.keycode == KEY_F11:
			_toggle_fullscreen()
		elif key.keycode == KEY_ESCAPE or key.keycode == KEY_SPACE:
			_put_back()
		return

	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_RIGHT:
			if button.pressed:
				_put_back()
			return
		if button.button_index != MOUSE_BUTTON_LEFT:
			return
		if button.pressed:
			_pressed = true
			_press_moved = false
			_press_target = _raycast_part()
		else:
			_on_left_release()
		return

	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if _pressed and motion.relative.length() > 1.0:
			_press_moved = true
		# 只有按住左键时才旋转——鼠标悬停不应该转动零件
		if _held != null and _pressed:
			_spin(motion.relative)


func _on_left_release() -> void:
	if not _pressed:
		return
	_pressed = false

	if _press_moved:
		_press_target = null
		return

	if _press_target != null and _press_target != _held:
		_pick_up(_press_target)

	_press_target = null


func _pick_up(target: Node3D) -> void:
	if _held != null:
		_return_instant(_held)
	_held = target
	_set_highlight(_held, false)
	_hovered = null
	Input.set_default_cursor_shape(Input.CURSOR_DRAG)
	_animate_to(_held, _inspect_transform(_held))
	_refresh_readout(target.get_meta("part_data", {}))


func _put_back() -> void:
	if _held == null:
		return
	var part := _held
	_held = null
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)
	_animate_to(part, part.get_meta("bench_transform"))
	_refresh_readout({})


func _return_instant(part: Node3D) -> void:
	_kill_tween()
	part.global_transform = part.get_meta("bench_transform")


func _animate_to(node: Node3D, target: Transform3D) -> void:
	_kill_tween()
	_active_tween = create_tween()
	_active_tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_active_tween.tween_property(node, "global_transform", target, INSPECT_TIME)


func _kill_tween() -> void:
	if _active_tween != null and _active_tween.is_valid():
		_active_tween.kill()
	_active_tween = null


## 拖动开始时若零件还在飞入途中，直接落到检视位，避免和补间打架。
func _snap_to_inspect() -> void:
	if _held == null:
		return
	if _active_tween == null or not _active_tween.is_valid():
		return
	_kill_tween()
	var anchor := _inspect_transform(_held)
	_held.global_transform = Transform3D(_held.global_transform.basis, anchor.origin)


func _inspect_transform(node: Node3D) -> Transform3D:
	var size: Vector3 = node.get_meta("size", Vector3(0.3, 0.3, 0.3))
	var largest := maxf(size.x, maxf(size.y, size.z))
	var distance := clampf(
		largest * INSPECT_DISTANCE_FACTOR,
		INSPECT_DISTANCE_MIN,
		INSPECT_DISTANCE_MAX
	)
	var cam := _camera.global_transform
	var forward := -cam.basis.z
	return Transform3D(node.global_transform.basis, cam.origin + forward * distance)


func _spin(relative: Vector2) -> void:
	_snap_to_inspect()
	var cam_basis := _camera.global_transform.basis
	var rotation := (
		Basis(cam_basis.y, relative.x * ROTATE_SENSITIVITY)
		* Basis(cam_basis.x, relative.y * ROTATE_SENSITIVITY)
	)
	var transform := _held.global_transform
	transform.basis = (rotation * transform.basis).orthonormalized()
	_held.global_transform = transform


func _raycast_part() -> Node3D:
	if _camera == null:
		return null
	var mouse := get_viewport().get_mouse_position()
	var from := _camera.project_ray_origin(mouse)
	var to := from + _camera.project_ray_normal(mouse) * 8.0
	var query := PhysicsRayQueryParameters3D.create(from, to)
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		return null
	return result.get("collider") as Node3D


func _set_highlight(node: Node3D, enabled: bool) -> void:
	if node == null:
		return
	var mesh_instance := node.get_node_or_null("Mesh") as MeshInstance3D
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	var material := mesh_instance.mesh.material as StandardMaterial3D
	if material == null:
		return
	material.emission_enabled = enabled
	material.emission = HIGHLIGHT_COLOR
	material.emission_energy_multiplier = HIGHLIGHT_ENERGY


func _toggle_fullscreen() -> void:
	var mode := DisplayServer.window_get_mode()
	if mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


# ── 读数面板 ────────────────────────────────────────────────

func _refresh_readout(part_data: Dictionary) -> void:
	if _readout == null:
		return

	var build := BASE_BUILD.duplicate()
	var title := "基础装配"
	if not part_data.is_empty():
		build.merge(part_data.get("values", {}), true)
		title = "预览：" + str(part_data.get("label", "零件"))

	var result := Ballistics.solve(build, _balance)
	var velocity := float(result["muzzle_velocity_fps"])
	var cycle := float(result["cycle_index"])
	var clock := float(result["ejection_clock"])
	var moa := float(result["group_moa"])
	var recoil := float(result["recoil_velocity_fps"])
	var warnings: Array = result["warnings"]

	var lines: Array[String] = []
	lines.append("[color=#c9a227]%s[/color]" % title)
	lines.append("初速   [b]%.0f[/b] fps" % velocity)
	lines.append("循环   [b]%.2f[/b]  %s" % [cycle, _cycle_label(cycle)])
	lines.append("抛壳   [b]%.1f[/b] 点  %s" % [clock, _clock_label(clock)])
	lines.append("精度   [b]%.2f[/b] MOA" % moa)
	lines.append("后坐   [b]%.2f[/b] fps" % recoil)

	if warnings.is_empty():
		lines.append("[color=#7fbf7f]状态正常[/color]")
	else:
		for warning in warnings:
			lines.append("[color=#ff8866]⚠ %s[/color]" % _warning_label(str(warning)))

	_readout.text = "\n".join(lines)


func _cycle_label(cycle: float) -> String:
	if cycle > 1.30:
		return "[color=#ff8866]过气[/color]"
	if cycle < 0.70:
		return "[color=#66aaff]欠气[/color]"
	return "[color=#7fbf7f]正常[/color]"


func _clock_label(clock: float) -> String:
	if clock < 2.0:
		return "[color=#ff8866]偏前[/color]"
	if clock > 4.0:
		return "[color=#66aaff]偏后[/color]"
	return "[color=#7fbf7f]正常[/color]"


func _warning_label(code: String) -> String:
	match code:
		"OVERGASSED":
			return "导气过量：抛壳过猛、后坐增大"
		"UNDERGASSED":
			return "导气不足：抛壳无力、可能卡壳"
		"POOR_PRECISION":
			return "精度不足：弹着群过大"
		"INVALID_INPUT":
			return "装配参数非法"
		_:
			return code


# ── 场景搭建 ────────────────────────────────────────────────

func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.10, 0.10, 0.11)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.60, 0.56)
	env.ambient_light_energy = 1.15
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)


func _build_room() -> void:
	_add_box(Vector3(0.0, -0.05, 0.0), Vector3(8.0, 0.1, 8.0), Color(0.24, 0.23, 0.21))
	_add_box(Vector3(0.0, 1.6, -4.0), Vector3(8.0, 3.2, 0.1), Color(0.32, 0.31, 0.28))
	_add_box(Vector3(-4.0, 1.6, 0.0), Vector3(0.1, 3.2, 8.0), Color(0.32, 0.31, 0.28))
	_add_box(Vector3(4.0, 1.6, 0.0), Vector3(0.1, 3.2, 8.0), Color(0.32, 0.31, 0.28))
	_add_box(Vector3(0.0, 3.2, 0.0), Vector3(8.0, 0.1, 8.0), Color(0.20, 0.20, 0.19))


func _build_workbench() -> void:
	var bench_pos := Vector3(0.0, 0.0, -2.6)

	_add_box(bench_pos + Vector3(0.0, 0.9, 0.0), Vector3(3.0, 0.1, 1.2), Color(0.46, 0.37, 0.27))
	for offset in [
		Vector3(-1.4, 0.45, -0.5),
		Vector3(1.4, 0.45, -0.5),
		Vector3(-1.4, 0.45, 0.5),
		Vector3(1.4, 0.45, 0.5),
	]:
		_add_box(bench_pos + offset, Vector3(0.09, 0.9, 0.09), Color(0.22, 0.21, 0.19))

	_add_box(Vector3(0.0, 1.65, -3.72), Vector3(3.0, 1.1, 0.06), Color(0.30, 0.28, 0.25))


func _build_parts() -> void:
	var steel := Color(0.42, 0.42, 0.44)
	var polymer := Color(0.26, 0.27, 0.24)
	var brass := Color(0.72, 0.58, 0.24)
	var dark := Color(0.20, 0.20, 0.22)

	var row_a := -2.30
	var row_b := -2.90

	_spawn_part("短枪管", Vector3(-1.05, 0.0, row_a), Vector3(0.28, 0.05, 0.05), steel, {
		"label": "短枪管 254mm",
		"values": {"barrel_length_mm": 254.0, "barrel_quality": 0.85},
	})
	_spawn_part("长枪管", Vector3(-0.35, 0.0, row_a), Vector3(0.50, 0.05, 0.05), steel, {
		"label": "长枪管 610mm",
		"values": {"barrel_length_mm": 610.0, "barrel_quality": 0.85},
	})
	_spawn_part("劣质枪管", Vector3(0.35, 0.0, row_a), Vector3(0.40, 0.05, 0.05), dark, {
		"label": "劣质枪管（锈市翻新）",
		"values": {"barrel_length_mm": 406.0, "barrel_quality": 0.30},
	})
	_spawn_part("消音器", Vector3(1.05, 0.0, row_a), Vector3(0.22, 0.07, 0.07), dark, {
		"label": "土制消音器",
		"values": {"suppressor": true},
	})

	_spawn_part("轻缓冲", Vector3(-1.05, 0.0, row_b), Vector3(0.10, 0.10, 0.10), polymer, {
		"label": "轻缓冲 60g",
		"values": {"buffer_mass_g": 60.0},
	})
	_spawn_part("重缓冲", Vector3(-0.35, 0.0, row_b), Vector3(0.13, 0.13, 0.13), polymer, {
		"label": "重缓冲 160g",
		"values": {"buffer_mass_g": 160.0},
	})
	_spawn_part("竞赛扳机", Vector3(0.35, 0.0, row_b), Vector3(0.12, 0.05, 0.08), brass, {
		"label": "竞赛扳机 1200g",
		"values": {"trigger_weight_g": 1200.0},
	})
	_spawn_part("军规扳机", Vector3(1.05, 0.0, row_b), Vector3(0.12, 0.05, 0.08), steel, {
		"label": "军规扳机 3500g",
		"values": {"trigger_weight_g": 3500.0},
	})


func _build_lights() -> void:
	var key := DirectionalLight3D.new()
	key.name = "KeyLight"
	key.rotation_degrees = Vector3(-62.0, -35.0, 0.0)
	key.light_energy = 1.7
	key.shadow_enabled = true
	add_child(key)

	var bench_lamp := OmniLight3D.new()
	bench_lamp.name = "BenchLamp"
	bench_lamp.position = Vector3(0.0, 2.45, -2.45)
	bench_lamp.light_energy = 3.4
	bench_lamp.light_color = Color(1.0, 0.94, 0.84)
	bench_lamp.omni_range = 7.5
	bench_lamp.shadow_enabled = true
	add_child(bench_lamp)

	var fill := OmniLight3D.new()
	fill.name = "FillLight"
	fill.position = Vector3(0.0, 1.9, -0.8)
	fill.light_energy = 1.6
	fill.light_color = Color(0.85, 0.88, 1.0)
	fill.omni_range = 6.0
	add_child(fill)


func _build_camera() -> void:
	# 俯视工作台：约 60° 俯角，保留一点透视，不是垂直俯视
	_camera = Camera3D.new()
	_camera.name = "WorkbenchCamera"
	_camera.position = Vector3(0.0, 2.60, -1.60)
	_camera.fov = 55.0
	_camera.near = 0.05
	add_child(_camera)
	_camera.look_at(Vector3(0.0, 0.95, -2.55), Vector3.UP)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)

	var hint := Label.new()
	hint.text = "左键单击零件拿起  ·  按住左键拖动旋转  ·  右键放下  ·  F11 全屏"
	hint.position = Vector2(24, 20)
	hint.add_theme_color_override("font_color", Color(0.88, 0.84, 0.76))
	hint.add_theme_font_size_override("font_size", 14)
	layer.add_child(hint)

	var panel := PanelContainer.new()
	panel.position = Vector2(686, 52)
	panel.custom_minimum_size = Vector2(250, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.07, 0.08, 0.85)
	style.border_color = Color(0.35, 0.31, 0.24)
	style.set_border_width_all(1)
	style.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", style)
	layer.add_child(panel)

	_readout = RichTextLabel.new()
	_readout.bbcode_enabled = true
	_readout.fit_content = true
	_readout.scroll_active = false
	_readout.add_theme_font_size_override("normal_font_size", 15)
	_readout.add_theme_color_override("default_color", Color(0.85, 0.83, 0.78))
	panel.add_child(_readout)


# ── 工具函数 ────────────────────────────────────────────────

func _spawn_part(
	label: String,
	position: Vector3,
	size: Vector3,
	color: Color,
	part_data: Dictionary = {}
) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.position = Vector3(position.x, BENCH_TOP_Y + size.y * 0.5 + 0.005, position.z)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	var box := BoxMesh.new()
	box.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.55
	material.metallic = 0.35 if color.b > 0.3 else 0.0
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	box.material = material
	mesh_instance.mesh = box
	body.add_child(mesh_instance)

	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape
	body.add_child(collision)

	add_child(body)

	body.set_meta("size", size)
	body.set_meta("part_data", part_data)
	body.set_meta("bench_transform", body.global_transform)
	return body


func _add_box(position: Vector3, size: Vector3, color: Color) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size

	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.9
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	box.material = material

	var instance := MeshInstance3D.new()
	instance.mesh = box
	instance.position = position
	add_child(instance)
	return instance
