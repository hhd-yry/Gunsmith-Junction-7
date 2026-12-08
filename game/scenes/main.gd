extends Node3D
## 从零组装：枪械模板 + 按顺序装入零件。
##
## 流程：
##   - 玩家面前悬浮一个半透明的"空枪框架"，每个槽位代表一个待装零件
##   - 台面上散放着零件方块，每个都带名字标签
##   - 当前该装的槽位会高亮，点对应的零件 → 飞入槽位 → 变成实体
##   - 顺序错了会有提示；右键撤销上一步
##   - 9 个零件全部装完 → 装配完成
##
## 本文件只负责表现与交互。物理计算在 sim/ballistics.gd。

const TEMPLATE_SCALE := 3.0
const TEMPLATE_DISTANCE := 1.55
const TEMPLATE_LIFT := 0.20
const PLACE_TIME := 0.28
const BENCH_TOP_Y := 0.95
const HIGHLIGHT_COLOR := Color(1.0, 0.78, 0.32)

## 手枪的基础参数：自由枪机、手枪弹、精度基线比步枪差
const PISTOL_BASE := {
	"action": "blowback",
	"barrel_length_mm": 0.0,
	"barrel_quality": 0.0,
	"trigger_weight_g": 3000.0,
	"mount_rigidity": 0.9,
	"total_mass_g": 0.0,
	"velocity_base_fps": 950.0,
	"velocity_gain_per_mm": 1.6,
	"velocity_saturation_mm": 300.0,
	"ammo_base_moa": 3.0,
}

var _camera: Camera3D
var _balance: Dictionary = {}
var _template_basis: Basis
var _template_origin: Vector3
var _slots: Array = []
var _ghost_nodes: Array[MeshInstance3D] = []
var _ghost_materials: Array[StandardMaterial3D] = []
var _parts_by_slot: Dictionary = {}
var _current_index := 0
var _complete := false
var _busy := false
var _hovered: Node3D = null
var _readout: RichTextLabel
var _message: Label


func _ready() -> void:
	_balance = Ballistics.load_balance()
	_slots = _pistol_slots()
	_build_environment()
	_build_room()
	_build_workbench()
	_build_lights()
	_build_camera()
	_build_template()
	_build_bench_parts()
	_build_hud()
	_refresh_all()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


# ── 模板数据 ────────────────────────────────────────────────

## 9mm 击针手枪，按装配顺序排列。
## pos / size 是真实尺寸（米），显示时乘以 TEMPLATE_SCALE。
func _pistol_slots() -> Array:
	return [
		{
			"id": "grip", "label": "握把",
			"pos": Vector3(-0.048, -0.055, 0.0), "size": Vector3(0.034, 0.085, 0.028),
			"color": Color(0.24, 0.25, 0.23), "mass_g": 60.0, "values": {},
		},
		{
			"id": "frame", "label": "套筒座",
			"pos": Vector3(0.0, 0.0, 0.0), "size": Vector3(0.14, 0.032, 0.026),
			"color": Color(0.30, 0.30, 0.31), "mass_g": 180.0, "values": {},
		},
		{
			"id": "trigger", "label": "扳机组",
			"pos": Vector3(-0.008, -0.030, 0.0), "size": Vector3(0.026, 0.026, 0.014),
			"color": Color(0.20, 0.20, 0.22), "mass_g": 45.0,
			"values": {"trigger_weight_g": 2500.0},
		},
		{
			"id": "barrel", "label": "枪管",
			"pos": Vector3(0.050, 0.020, 0.0), "size": Vector3(0.105, 0.018, 0.018),
			"color": Color(0.42, 0.42, 0.44), "mass_g": 130.0,
			"values": {"barrel_length_mm": 114.0, "barrel_quality": 0.88},
		},
		{
			"id": "recoil_spring", "label": "复进簧",
			"pos": Vector3(0.048, 0.002, 0.0), "size": Vector3(0.078, 0.012, 0.012),
			"color": Color(0.62, 0.55, 0.36), "mass_g": 25.0, "values": {},
		},
		{
			"id": "slide", "label": "套筒",
			"pos": Vector3(0.030, 0.040, 0.0), "size": Vector3(0.195, 0.030, 0.028),
			"color": Color(0.36, 0.36, 0.38), "mass_g": 280.0, "values": {},
		},
		{
			"id": "firing_pin", "label": "击针",
			"pos": Vector3(-0.040, 0.040, 0.0), "size": Vector3(0.048, 0.008, 0.008),
			"color": Color(0.58, 0.58, 0.60), "mass_g": 12.0, "values": {},
		},
		{
			"id": "extractor", "label": "抽壳钩",
			"pos": Vector3(0.110, 0.040, 0.012), "size": Vector3(0.020, 0.010, 0.006),
			"color": Color(0.58, 0.58, 0.60), "mass_g": 10.0, "values": {},
		},
		{
			"id": "magazine", "label": "弹匣",
			"pos": Vector3(-0.048, -0.075, 0.0), "size": Vector3(0.026, 0.080, 0.020),
			"color": Color(0.22, 0.23, 0.21), "mass_g": 90.0, "values": {},
		},
	]


# ── 交互 ───────────────────────────────────────────────────

func _physics_process(_delta: float) -> void:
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
		elif key.keycode == KEY_ESCAPE:
			_undo()
		return

	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if not button.pressed:
			return
		if button.button_index == MOUSE_BUTTON_RIGHT:
			_undo()
		elif button.button_index == MOUSE_BUTTON_LEFT:
			var target := _raycast_part()
			if target != null:
				_try_place(target)


func _try_place(part: Node3D) -> void:
	if _busy or _complete:
		return
	var slot: Dictionary = part.get_meta("slot")
	var expected: Dictionary = _slots[_current_index]
	if slot.id != expected.id:
		_reject(part, "顺序不对：下一步应该装「%s」" % expected.label)
		return
	_place(part, _current_index)


func _place(part: Node3D, index: int) -> void:
	_busy = true
	_set_highlight(part, false)
	_hovered = null
	_set_message("")

	var slot: Dictionary = _slots[index]
	var display: Vector3 = part.get_meta("display_size")
	var slot_size: Vector3 = slot.size
	var target_scale: Vector3 = (slot_size * TEMPLATE_SCALE) / display
	var target_basis := Basis(
		_template_basis.x * target_scale.x,
		_template_basis.y * target_scale.y,
		_template_basis.z * target_scale.z
	)
	var target := Transform3D(target_basis, _slot_world_pos(slot))

	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(part, "global_transform", target, PLACE_TIME)
	tween.tween_callback(_finish_place.bind(part, index))


func _finish_place(part: Node3D, index: int) -> void:
	part.collision_layer = 0
	var label := part.get_node_or_null("Label") as Label3D
	if label != null:
		label.visible = false
	_ghost_nodes[index].visible = false
	_current_index += 1
	_busy = false

	if _current_index >= _slots.size():
		_complete = true
		_set_message("装配完成 —— 一把 9mm 击击手枪")
	_refresh_all()


func _undo() -> void:
	if _busy or _current_index == 0:
		return
	_busy = true
	_current_index -= 1
	_complete = false

	var slot: Dictionary = _slots[_current_index]
	var part: Node3D = _parts_by_slot[slot.id]
	var bench_transform: Transform3D = part.get_meta("bench_transform")

	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(part, "global_transform", bench_transform, PLACE_TIME)
	tween.tween_callback(_finish_undo.bind(part, _current_index))


func _finish_undo(part: Node3D, index: int) -> void:
	part.collision_layer = 1
	var label := part.get_node_or_null("Label") as Label3D
	if label != null:
		label.visible = true
	_ghost_nodes[index].visible = true
	_busy = false
	_refresh_all()


func _reject(part: Node3D, text: String) -> void:
	_set_message(text)
	var mesh_instance := part.get_node_or_null("Mesh") as MeshInstance3D
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	var material := mesh_instance.mesh.material as StandardMaterial3D
	if material == null:
		return
	material.emission_enabled = true
	material.emission = Color(1.0, 0.25, 0.15)
	material.emission_energy_multiplier = 1.4
	var tween := create_tween()
	tween.tween_interval(0.25)
	tween.tween_callback(_clear_reject.bind(material))


func _clear_reject(material: StandardMaterial3D) -> void:
	material.emission_enabled = false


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
	material.emission_energy_multiplier = 0.45


func _toggle_fullscreen() -> void:
	var mode := DisplayServer.window_get_mode()
	if mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


# ── 界面刷新 ────────────────────────────────────────────────

func _refresh_all() -> void:
	for i in _ghost_nodes.size():
		var material := _ghost_materials[i]
		if i < _current_index:
			material.albedo_color = Color(0.40, 0.80, 0.45, 0.05)
		elif i == _current_index:
			material.albedo_color = Color(0.65, 0.85, 1.0, 0.30)
		else:
			material.albedo_color = Color(0.55, 0.72, 0.95, 0.08)
	_refresh_readout()
	_refresh_message()


func _refresh_readout() -> void:
	if _readout == null:
		return

	var build := PISTOL_BASE.duplicate()
	var mass := 0.0
	for i in _current_index:
		var slot: Dictionary = _slots[i]
		build.merge(slot.get("values", {}), true)
		mass += float(slot.get("mass_g", 0.0))
	build["total_mass_g"] = mass

	var result := Ballistics.solve(build, _balance)
	var velocity := float(result["muzzle_velocity_fps"])
	var moa := float(result["group_moa"])
	var recoil := float(result["recoil_velocity_fps"])

	var lines: Array[String] = []
	lines.append("[color=#c9a227]9mm 击针手枪[/color]")
	lines.append("进度   [b]%d / %d[/b]" % [_current_index, _slots.size()])
	if _current_index < _slots.size():
		lines.append("下一步 [b]%s[/b]" % str(_slots[_current_index].label))
	else:
		lines.append("[color=#7fbf7f]装配完成[/color]")
	lines.append("[color=#5a5a5a]──────────────[/color]")
	lines.append("初速   [b]%.0f[/b] fps" % velocity)
	lines.append("精度   [b]%.2f[/b] MOA" % moa)
	lines.append("全重   [b]%.0f[/b] g" % mass)
	lines.append("后坐   [b]%.2f[/b] fps" % recoil)

	_readout.text = "\n".join(lines)


func _refresh_message() -> void:
	if _message == null:
		return
	if _complete:
		return
	_message.text = ""


func _set_message(text: String) -> void:
	if _message != null:
		_message.text = text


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
	_camera = Camera3D.new()
	_camera.name = "WorkbenchCamera"
	_camera.position = Vector3(0.0, 2.60, -1.60)
	_camera.fov = 55.0
	_camera.near = 0.05
	add_child(_camera)
	_camera.look_at(Vector3(0.0, 0.95, -2.55), Vector3.UP)


func _build_template() -> void:
	var cam := _camera.global_transform
	_template_basis = cam.basis.orthonormalized()
	# 模板浮在镜头正前方偏上，像一块 AR 全息框架
	_template_origin = (
		cam.origin
		+ (-_template_basis.z) * TEMPLATE_DISTANCE
		+ _template_basis.y * TEMPLATE_LIFT
	)

	var root := Node3D.new()
	root.name = "GunTemplate"
	add_child(root)

	for slot in _slots:
		var mesh := BoxMesh.new()
		mesh.size = slot.size * TEMPLATE_SCALE
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.albedo_color = Color(0.55, 0.72, 0.95, 0.08)
		mesh.material = material

		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(instance)
		instance.global_transform = Transform3D(_template_basis, _slot_world_pos(slot))

		_ghost_nodes.append(instance)
		_ghost_materials.append(material)


func _build_bench_parts() -> void:
	# 3 × 3 摆在台面上
	var positions := [
		Vector3(-0.85, 0.0, -2.20), Vector3(0.0, 0.0, -2.20), Vector3(0.85, 0.0, -2.20),
		Vector3(-0.85, 0.0, -2.60), Vector3(0.0, 0.0, -2.60), Vector3(0.85, 0.0, -2.60),
		Vector3(-0.85, 0.0, -3.00), Vector3(0.0, 0.0, -3.00), Vector3(0.85, 0.0, -3.00),
	]

	for i in _slots.size():
		var slot: Dictionary = _slots[i]
		var display := _display_size(slot.size)
		var body := _spawn_part(slot, positions[i], display)
		_parts_by_slot[slot.id] = body


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)

	var hint := Label.new()
	hint.text = "左键点击零件装入框架  ·  右键撤销上一步  ·  F11 全屏"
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

	_message = Label.new()
	_message.position = Vector2(24, 500)
	_message.add_theme_color_override("font_color", Color(1.0, 0.55, 0.35))
	_message.add_theme_font_size_override("font_size", 15)
	layer.add_child(_message)


# ── 工具函数 ────────────────────────────────────────────────

func _slot_world_pos(slot: Dictionary) -> Vector3:
	return _template_origin + _template_basis * (slot.pos * TEMPLATE_SCALE)


## 台面上的展示尺寸：把最大边归一到 0.10 米，保证可点击
func _display_size(real: Vector3) -> Vector3:
	var largest := maxf(real.x, maxf(real.y, real.z))
	var k := clampf(0.10 / maxf(largest, 0.001), 0.7, 2.2)
	return real * k


func _spawn_part(slot: Dictionary, position: Vector3, display: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = str(slot.id)
	body.position = Vector3(position.x, BENCH_TOP_Y + display.y * 0.5 + 0.005, position.z)

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	var box := BoxMesh.new()
	box.size = display
	var material := StandardMaterial3D.new()
	material.albedo_color = slot.get("color", Color(0.4, 0.4, 0.4))
	material.roughness = 0.55
	material.metallic = 0.3
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	box.material = material
	mesh_instance.mesh = box
	body.add_child(mesh_instance)

	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = display
	collision.shape = shape
	body.add_child(collision)

	var label := Label3D.new()
	label.name = "Label"
	label.text = str(slot.label)
	label.font_size = 32
	label.pixel_size = 0.0055
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.outline_size = 10
	label.outline_modulate = Color(0.04, 0.04, 0.05)
	label.modulate = Color(0.93, 0.91, 0.84)
	label.position = Vector3(0.0, display.y * 0.5 + 0.055, 0.0)
	body.add_child(label)

	add_child(body)

	body.set_meta("slot", slot)
	body.set_meta("display_size", display)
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
