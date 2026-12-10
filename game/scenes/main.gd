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

const TEMPLATE_SCALE := 2.2
const TEMPLATE_DISTANCE := 1.55
const TEMPLATE_LIFT := 0.34
const PLACE_TIME := 0.28
const BENCH_TOP_Y := 0.95
const HIGHLIGHT_COLOR := Color(1.0, 0.78, 0.32)
const GUN_INSPECT_DISTANCE := 1.30
const GUN_INSPECT_SCALE := 1.2
const GUN_INSPECT_TIME := 0.25
const GUN_ROTATE_SENSITIVITY := 0.007
const HELD_DISTANCE := 1.05
const SLOT_SNAP_PIXELS := 110.0
const PART_FOCUS_DISTANCE := 0.80
const PART_FOCUS_SIZE := 0.15
const PART_ROTATE_SENSITIVITY := 0.007
const FOCUS_TIME := 0.22
const PICK_FALLBACK_PIXELS := 16.0

enum Mode { IDLE, PART_FOCUS, FRAME_FOCUS }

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
var _gun_root: Node3D
var _gun_body: StaticBody3D
var _gun_rest_transform: Transform3D
var _gun_tween: Tween = null
var _mode: Mode = Mode.IDLE
var _focus_part: Node3D = null
var _pressed := false
var _press_moved := false
var _held_part: Node3D = null
## 仅用于自动化测试：设置后覆盖真实鼠标位置，方便脚本驱动交互
var _debug_mouse = null
var _pick_marker: MeshInstance3D = null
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
var _info_panel: PanelContainer
var _info_label: RichTextLabel
var _order: Dictionary = {}
var _delivered := false


func _ready() -> void:
	_balance = Ballistics.load_balance()
	_order = _load_order()
	_slots = _pistol_slots()
	_build_environment()
	_build_room()
	_build_workbench()
	_build_lights()
	_build_camera()
	_build_pick_marker()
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
			"pos": Vector3(-0.048, -0.047, 0.0), "size": Vector3(0.034, 0.076, 0.028),
			"color": Color(0.31, 0.26, 0.19), "mass_g": 55.0, "values": {},
		},
		{
			"id": "frame", "label": "套筒座",
			"pos": Vector3(0.0, 0.0, 0.0), "size": Vector3(0.14, 0.032, 0.026),
			"color": Color(0.39, 0.39, 0.41), "mass_g": 180.0, "values": {},
		},
		{
			"id": "trigger", "label": "扳机组",
			"pos": Vector3(-0.008, -0.030, 0.0), "size": Vector3(0.026, 0.026, 0.014),
			"color": Color(0.17, 0.21, 0.30), "mass_g": 45.0,
			"values": {"trigger_weight_g": 2500.0},
		},
		{
			"id": "barrel", "label": "枪管",
			"pos": Vector3(0.050, 0.020, 0.0), "size": Vector3(0.105, 0.018, 0.018),
			"color": Color(0.56, 0.56, 0.59), "mass_g": 130.0,
			"values": {"barrel_length_mm": 114.0, "barrel_quality": 0.88},
		},
		{
			"id": "recoil_spring", "label": "复进簧",
			"pos": Vector3(0.030, 0.002, 0.0), "size": Vector3(0.078, 0.012, 0.012),
			"color": Color(0.74, 0.60, 0.26), "mass_g": 25.0, "values": {},
		},
		{
			"id": "slide", "label": "套筒",
			"pos": Vector3(0.030, 0.040, 0.0), "size": Vector3(0.195, 0.030, 0.028),
			"color": Color(0.30, 0.33, 0.36), "mass_g": 280.0, "values": {},
		},
		{
			"id": "firing_pin", "label": "击针",
			"pos": Vector3(-0.040, 0.040, 0.0), "size": Vector3(0.048, 0.008, 0.008),
			"color": Color(0.78, 0.78, 0.81), "mass_g": 12.0, "values": {},
		},
		{
			"id": "extractor", "label": "抽壳钩",
			"pos": Vector3(0.110, 0.040, 0.012), "size": Vector3(0.020, 0.010, 0.006),
			"color": Color(0.62, 0.44, 0.26), "mass_g": 10.0, "values": {},
		},
		{
			"id": "magazine", "label": "弹匣",
			"pos": Vector3(-0.048, -0.050, 0.0), "size": Vector3(0.026, 0.070, 0.020),
			"color": Color(0.24, 0.31, 0.24), "mass_g": 80.0, "values": {},
		},
	]


# ── 交互 ───────────────────────────────────────────────────

func _physics_process(_delta: float) -> void:
	# 测试模式：在台面上画出鼠标指向的位置，用来核对拾取有没有偏差
	if _debug_mouse != null:
		_update_pick_marker()

	# 拖拽中的零件跟着鼠标走
	if _held_part != null:
		_held_part.global_position = _held_world_position()
		return

	if _mode != Mode.IDLE:
		return

	var hit := _pick_anything()
	if hit != _hovered:
		_set_highlight(_hovered, false)
		_hovered = hit
		_set_highlight(_hovered, true)
		Input.set_default_cursor_shape(
			Input.CURSOR_POINTING_HAND if hit != null else Input.CURSOR_ARROW
		)
	_refresh_hover_tip()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		if key.keycode == KEY_F11:
			_toggle_fullscreen()
		elif key.keycode == KEY_F:
			_toggle_focus()
		elif key.keycode == KEY_ESCAPE:
			_escape()
		elif key.keycode == KEY_T:
			_deliver()
		elif key.keycode == KEY_P and _debug_mouse != null:
			_debug_autofill()
		return

	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_RIGHT:
			if button.pressed:
				_on_right_click()
			return
		if button.button_index != MOUSE_BUTTON_LEFT:
			return
		if button.pressed:
			_pressed = true
			_press_moved = false
			# 检视中或手上有零件时，左键只用来拖动旋转
			if _mode != Mode.IDLE or _held_part != null:
				return
			var target := _pick_part()
			if target != null:
				_grab_part(target)
		else:
			_on_left_release()
		return

	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if motion.relative.length() > 1.0:
			_press_moved = true
		if not _pressed:
			return
		if _mode == Mode.FRAME_FOCUS:
			_spin_gun(motion.relative)
		elif _mode == Mode.PART_FOCUS:
			_spin_focused_part(motion.relative)


## 右键：框架检视时拆卸最后一个零件；其余情况取消当前动作
func _on_right_click() -> void:
	if _mode == Mode.FRAME_FOCUS:
		_undo()
		return
	if _mode == Mode.PART_FOCUS:
		_exit_part_focus()
		return
	if _held_part != null:
		var part := _held_part
		_held_part = null
		_return_part(part)
		_set_message("")


func _escape() -> void:
	if _mode == Mode.FRAME_FOCUS:
		_exit_frame_focus()
	elif _mode == Mode.PART_FOCUS:
		_exit_part_focus()
	elif _held_part != null:
		_on_right_click()
	else:
		_undo()


## F 键：把鼠标指着的东西拿到屏幕中间检视，再按一次放下
func _toggle_focus() -> void:
	if _mode == Mode.FRAME_FOCUS:
		_exit_frame_focus()
		return
	if _mode == Mode.PART_FOCUS:
		_exit_part_focus()
		return
	if _held_part != null:
		return
	var target := _raycast_part()
	if target == _gun_body:
		_enter_frame_focus()
		return
	var part := _pick_part()
	if part != null:
		_enter_part_focus(part)


func _on_left_release() -> void:
	if not _pressed:
		return
	_pressed = false
	if _held_part == null:
		return
	_try_install(_held_part)


func _grab_part(part: Node3D) -> void:
	_held_part = part
	part.collision_layer = 0
	part.reparent(self, true)
	_hovered = null
	_refresh_hover_tip()
	_set_message("拖到框架对应位置松手装入  ·  右键取消")


func _held_world_position() -> Vector3:
	var mouse := _mouse_position()
	var origin := _camera.project_ray_origin(mouse)
	var normal := _camera.project_ray_normal(mouse)
	return origin + normal * HELD_DISTANCE


func _try_install(part: Node3D) -> void:
	var index := _nearest_slot_index()
	_held_part = null
	_set_highlight(part, false)
	_set_message("")

	if index == -1:
		_return_part(part)
		return
	if index != _current_index:
		_return_part(part)
		_reject(part, "顺序不对：下一步应该装「%s」" % _slots[_current_index].label)
		return
	_place(part, index)


## 鼠标离哪个未装槽位最近（屏幕空间）；超出吸附距离返回 -1
func _nearest_slot_index() -> int:
	var mouse := _mouse_position()
	var best := -1
	var best_distance := SLOT_SNAP_PIXELS
	for i in _slots.size():
		if i < _current_index:
			continue
		var screen := _camera.unproject_position(_ghost_nodes[i].global_position)
		var distance := screen.distance_to(mouse)
		if distance < best_distance:
			best_distance = distance
			best = i
	return best


func _return_part(part: Node3D) -> void:
	_set_highlight(part, false)
	part.reparent(self, true)
	part.collision_layer = 1
	var bench_transform: Transform3D = part.get_meta("bench_transform")
	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(part, "global_transform", bench_transform, PLACE_TIME)


# ── 零件检视（F 键）────────────────────────────────────────

func _enter_part_focus(part: Node3D) -> void:
	if _held_part != null:
		return
	_mode = Mode.PART_FOCUS
	_focus_part = part
	part.collision_layer = 0
	part.reparent(self, true)
	_set_highlight(part, false)
	_hovered = null
	_refresh_hover_tip()

	var cam := _camera.global_transform
	var origin := cam.origin + (-cam.basis.z) * PART_FOCUS_DISTANCE
	var display: Vector3 = part.get_meta("display_size", Vector3.ONE)
	var largest := maxf(display.x, maxf(display.y, display.z))
	var factor := PART_FOCUS_SIZE / maxf(largest, 0.001)
	var basis := Basis(
		cam.basis.x * factor,
		cam.basis.y * factor,
		cam.basis.z * factor
	)

	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(part, "global_transform", Transform3D(basis, origin), FOCUS_TIME)
	_set_message("拖动旋转  ·  F 或右键放下")
	_refresh_readout()


func _exit_part_focus() -> void:
	if _focus_part == null:
		return
	var part := _focus_part
	_focus_part = null
	_mode = Mode.IDLE
	part.collision_layer = 1
	var bench_transform: Transform3D = part.get_meta("bench_transform")
	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(part, "global_transform", bench_transform, FOCUS_TIME)
	_set_message("")
	_refresh_readout()


func _spin_focused_part(relative: Vector2) -> void:
	if _focus_part == null:
		return
	var cam_basis := _camera.global_transform.basis
	var rotation := (
		Basis(cam_basis.y, relative.x * PART_ROTATE_SENSITIVITY)
		* Basis(cam_basis.x, relative.y * PART_ROTATE_SENSITIVITY)
	)
	var transform := _focus_part.global_transform
	var scale := transform.basis.get_scale()
	transform.basis = (rotation * transform.basis.orthonormalized()).scaled(scale)
	_focus_part.global_transform = transform


func _place(part: Node3D, index: int) -> void:
	_busy = true
	_set_highlight(part, false)
	_hovered = null
	_set_message("")

	var slot: Dictionary = _slots[index]
	var display: Vector3 = part.get_meta("display_size")
	var slot_size: Vector3 = slot.size
	var target_scale: Vector3 = (slot_size * TEMPLATE_SCALE) / display
	var local := Transform3D(
		Basis.IDENTITY.scaled(target_scale),
		slot.pos * TEMPLATE_SCALE
	)
	var target: Transform3D = _gun_root.global_transform * local

	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(part, "global_transform", target, PLACE_TIME)
	tween.tween_callback(_finish_place.bind(part, index))


func _finish_place(part: Node3D, index: int) -> void:
	part.collision_layer = 0
	part.reparent(_gun_root, true)
	_ghost_nodes[index].visible = false
	_current_index += 1
	_busy = false

	if _current_index >= _slots.size():
		_complete = true
		_set_message("装配完成 —— 按 T 交枪")
		_schedule_finish_focus()
	_refresh_all()


## 装配完成后自动把整枪转成侧视检视态，让玩家看清成品
func _schedule_finish_focus() -> void:
	get_tree().create_timer(0.7).timeout.connect(_finish_focus)


func _undo() -> void:
	if _busy or _current_index == 0:
		return
	_busy = true
	_current_index -= 1
	_complete = false

	var slot: Dictionary = _slots[_current_index]
	var part: Node3D = _parts_by_slot[slot.id]
	part.reparent(self, true)
	var bench_transform: Transform3D = part.get_meta("bench_transform")

	var tween := create_tween()
	tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(part, "global_transform", bench_transform, PLACE_TIME)
	tween.tween_callback(_finish_undo.bind(part, _current_index))


func _finish_undo(part: Node3D, index: int) -> void:
	part.collision_layer = 1
	_ghost_nodes[index].visible = true
	_busy = false
	_refresh_all()


func _reject(part: Node3D, text: String) -> void:
	_set_message(text)
	_set_all_emission(part, Color(1.0, 0.25, 0.15), 1.4, true)
	var tween := create_tween()
	tween.tween_interval(0.25)
	tween.tween_callback(_set_all_emission.bind(part, Color(1.0, 0.25, 0.15), 1.4, false))


func _clear_reject(material: StandardMaterial3D) -> void:
	material.emission_enabled = false


func _raycast_part() -> Node3D:
	# 先找台面零件（第 1 层），再找框架碰撞盒（第 2 层）。
	# 这样框架挡在前面时，台面零件依然点得到。
	var bench := _raycast_layer(1)
	if bench != null:
		return bench
	return _raycast_layer(2)


## 鼠标位置：测试夹具可以覆盖它，从而用脚本驱动交互
func _mouse_position() -> Vector2:
	if _debug_mouse != null:
		return _debug_mouse
	return get_viewport().get_mouse_position()


## 测试用的红色小球：标出鼠标射线落在台面上的位置。
## 截图时如果小球没有落在被高亮的零件中心，就说明拾取有偏差。
func _build_pick_marker() -> void:
	var sphere := SphereMesh.new()
	sphere.radius = 0.020
	sphere.height = 0.040
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color(1.0, 0.15, 0.15)
	material.no_depth_test = true
	sphere.material = material

	_pick_marker = MeshInstance3D.new()
	_pick_marker.name = "PickMarker"
	_pick_marker.mesh = sphere
	_pick_marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_pick_marker.visible = false
	add_child(_pick_marker)


func _update_pick_marker() -> void:
	if _pick_marker == null or _camera == null:
		return
	var mouse := _mouse_position()
	var from := _camera.project_ray_origin(mouse)
	var to := from + _camera.project_ray_normal(mouse) * 8.0
	var query := PhysicsRayQueryParameters3D.create(from, to, 0xFFFFFFFF)
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		_pick_marker.visible = false
		return
	_pick_marker.visible = true
	_pick_marker.global_position = result["position"]


func _raycast_layer(mask: int) -> Node3D:
	if _camera == null:
		return null
	var mouse := _mouse_position()
	var from := _camera.project_ray_origin(mouse)
	var to := from + _camera.project_ray_normal(mouse) * 8.0
	var query := PhysicsRayQueryParameters3D.create(from, to, mask)
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		return null
	return result.get("collider") as Node3D


## 屏幕空间容错拾取：射线没打中时，取鼠标最近的台面零件。
## 小零件（扳机组、抽壳钩）在屏幕上只有十几像素，靠这个才点得稳。
func _pick_near_mouse() -> Node3D:
	if _camera == null:
		return null
	var mouse := _mouse_position()
	var best: Node3D = null
	var best_distance := PICK_FALLBACK_PIXELS
	for id in _parts_by_slot:
		var part: Node3D = _parts_by_slot[id]
		if part == null or not is_instance_valid(part):
			continue
		if part.collision_layer != 1:
			continue
		var screen := _camera.unproject_position(part.global_position)
		var distance := screen.distance_to(mouse)
		if distance < best_distance:
			best_distance = distance
			best = part
	return best


## 只拾取台面零件（不含整枪框架）
func _pick_part() -> Node3D:
	var hit := _raycast_part()
	if hit != null and hit != _gun_body:
		return hit
	return _pick_near_mouse()


## 拾取鼠标指向的任何可交互对象
func _pick_anything() -> Node3D:
	var hit := _raycast_part()
	if hit != null:
		return hit
	return _pick_near_mouse()


func _set_highlight(node: Node3D, enabled: bool) -> void:
	if node == null:
		return
	_set_all_emission(node, HIGHLIGHT_COLOR, 0.45, enabled)


func _toggle_fullscreen() -> void:
	var mode := DisplayServer.window_get_mode()
	if mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


# ── 整枪检视（F 键）────────────────────────────────────────

func _enter_frame_focus() -> void:
	if _mode != Mode.IDLE:
		return
	_mode = Mode.FRAME_FOCUS
	_hovered = null
	_refresh_hover_tip()

	var cam := _camera.global_transform
	var basis := cam.basis.orthonormalized()
	var origin := cam.origin + (-basis.z) * GUN_INSPECT_DISTANCE
	var scaled := Basis(
		basis.x * GUN_INSPECT_SCALE,
		basis.y * GUN_INSPECT_SCALE,
		basis.z * GUN_INSPECT_SCALE
	)
	_tween_gun(Transform3D(scaled, origin))
	_set_message("拖动旋转  ·  右键拆卸零件  ·  F 放下")


func _exit_frame_focus() -> void:
	if _mode != Mode.FRAME_FOCUS:
		return
	_mode = Mode.IDLE
	_tween_gun(_gun_rest_transform)
	_set_message("")
	_refresh_readout()


func _tween_gun(target: Transform3D) -> void:
	if _gun_tween != null and _gun_tween.is_valid():
		_gun_tween.kill()
	_gun_tween = create_tween()
	_gun_tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_gun_tween.tween_property(_gun_root, "global_transform", target, GUN_INSPECT_TIME)


func _spin_gun(relative: Vector2) -> void:
	if _gun_tween != null and _gun_tween.is_valid():
		_gun_tween.kill()
	var cam_basis := _camera.global_transform.basis
	var rotation := (
		Basis(cam_basis.y, relative.x * GUN_ROTATE_SENSITIVITY)
		* Basis(cam_basis.x, relative.y * GUN_ROTATE_SENSITIVITY)
	)
	var transform := _gun_root.global_transform
	var scale := transform.basis.get_scale()
	transform.basis = (rotation * transform.basis.orthonormalized()).scaled(scale)
	_gun_root.global_transform = transform


# ── 界面刷新 ────────────────────────────────────────────────

func _refresh_all() -> void:
	for i in _ghost_nodes.size():
		var material := _ghost_materials[i]
		if i < _current_index:
			material.albedo_color = Color(0.35, 0.85, 0.50, 0.05)
		elif i == _current_index:
			material.albedo_color = Color(0.35, 0.95, 1.0, 0.42)
		else:
			material.albedo_color = Color(0.35, 0.75, 0.95, 0.08)
	_refresh_readout()
	_refresh_message()


func _refresh_readout() -> void:
	if _readout == null:
		return

	# 检视零件时，右侧面板切换成该零件的详细信息
	if _mode == Mode.PART_FOCUS and _focus_part != null:
		_readout.text = _detail_text(_focus_part)
		return

	var state := _current_state()
	var result: Dictionary = state["result"]
	var mass: float = state["mass"]

	var lines: Array[String] = []
	lines.append("[color=#c9a227]9mm 击针手枪[/color]")
	lines.append("进度   [b]%d / %d[/b]" % [_current_index, _slots.size()])
	if _current_index < _slots.size():
		lines.append("下一步 [b]%s[/b]" % str(_slots[_current_index].label))
	elif _delivered:
		lines.append("[color=#7fbf7f]已交付[/color]")
	else:
		lines.append("[color=#7fbf7f]装配完成 · 按 T 交枪[/color]")
	lines.append("[color=#5a5a5a]──────────────[/color]")
	lines.append("初速   [b]%.0f[/b] fps" % float(result["muzzle_velocity_fps"]))
	lines.append("精度   [b]%.2f[/b] MOA" % float(result["group_moa"]))
	lines.append("全重   [b]%.0f[/b] g" % mass)
	lines.append("后坐   [b]%.2f[/b] fps" % float(result["recoil_velocity_fps"]))

	if not _order.is_empty():
		lines.append("[color=#5a5a5a]──────────────[/color]")
		lines.append(_order_block())

	_readout.text = "\n".join(lines)


## 当前已装零件求出的整枪结果
func _current_state() -> Dictionary:
	var build := PISTOL_BASE.duplicate()
	var mass := 0.0
	for i in _current_index:
		var slot: Dictionary = _slots[i]
		build.merge(slot.get("values", {}), true)
		mass += float(slot.get("mass_g", 0.0))
	build["total_mass_g"] = mass
	return {"result": Ballistics.solve(build, _balance), "mass": mass}


## 订单验收标准的逐项判定
func _evaluate() -> Array:
	var checks: Array = []
	if _order.is_empty():
		return checks

	var spec: Dictionary = _order.get("spec", {})
	var state := _current_state()
	var result: Dictionary = state["result"]
	var velocity := float(result["muzzle_velocity_fps"])
	var moa := float(result["group_moa"])
	var mass: float = state["mass"]

	if spec.has("group_moa_max"):
		var limit := float(spec["group_moa_max"])
		checks.append(_check_item("精度", moa, "MOA", "≤ %.1f" % limit, moa <= limit))
	if spec.has("mass_g_max"):
		var limit := float(spec["mass_g_max"])
		checks.append(_check_item("全重", mass, "g", "≤ %.0f" % limit, mass <= limit))
	if spec.has("velocity_fps_min") and spec.has("velocity_fps_max"):
		var low := float(spec["velocity_fps_min"])
		var high := float(spec["velocity_fps_max"])
		var ok := velocity >= low and velocity <= high
		checks.append(_check_item("初速", velocity, "fps", "%.0f–%.0f" % [low, high], ok))
	elif spec.has("velocity_fps_min"):
		var low := float(spec["velocity_fps_min"])
		checks.append(_check_item("初速", velocity, "fps", "≥ %.0f" % low, velocity >= low))
	elif spec.has("velocity_fps_max"):
		var high := float(spec["velocity_fps_max"])
		checks.append(_check_item("初速", velocity, "fps", "≤ %.0f" % high, velocity <= high))

	return checks


func _check_item(label: String, actual: float, unit: String, limit: String, ok: bool) -> Dictionary:
	return {"label": label, "actual": actual, "unit": unit, "limit": limit, "pass": ok}


func _order_block() -> String:
	var lines: Array[String] = []
	var customer := str(_order.get("customer", "客户"))
	var faction := str(_order.get("faction", ""))
	lines.append("[color=#c9a227]订单 · %s[/color]" % customer)
	if not faction.is_empty():
		lines.append("[color=#6a6a6a]%s[/color]" % faction)

	for item in _evaluate():
		var mark := "[color=#7fbf7f]✓[/color]" if item["pass"] else "[color=#ff8866]✗[/color]"
		var value := float(item["actual"])
		var shown := "%.2f" % value if str(item["unit"]) == "MOA" else "%.0f" % value
		lines.append("  %s %s [b]%s[/b] %s   %s" % [
			mark, str(item["label"]), shown, str(item["unit"]), str(item["limit"]),
		])
	return "\n".join(lines)


## 订单数据
func _load_order() -> Dictionary:
	const PATH := "res://data/orders/pistol_001.json"
	if not FileAccess.file_exists(PATH):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return parsed if parsed is Dictionary else {}


## 按下 T：交付验收
func _deliver() -> void:
	if not _complete or _delivered:
		return
	_delivered = true

	var passed := true
	for item in _evaluate():
		if not item["pass"]:
			passed = false

	if passed:
		_set_message("交付通过 —— 获得 %d 信用点" % int(_order.get("reward", 0)))
	else:
		_set_message("交付被拒 —— 有不达标的项，见右侧")
	_refresh_readout()


## 测试专用：一次性装完剩余零件（仅夹具模式下可用的调试快捷键 P）
func _debug_autofill() -> void:
	if _complete:
		return
	for i in range(_current_index, _slots.size()):
		var slot: Dictionary = _slots[i]
		var part: Node3D = _parts_by_slot[slot.id]
		part.collision_layer = 0
		part.reparent(_gun_root, true)
		var display: Vector3 = part.get_meta("display_size")
		var slot_size: Vector3 = slot.size
		var target_scale: Vector3 = (slot_size * TEMPLATE_SCALE) / display
		var local := Transform3D(Basis.IDENTITY.scaled(target_scale), slot.pos * TEMPLATE_SCALE)
		part.global_transform = _gun_root.global_transform * local
		_ghost_nodes[i].visible = false
	_current_index = _slots.size()
	_complete = true
	_hovered = null
	_schedule_finish_focus()
	_refresh_all()


func _finish_focus() -> void:
	if _mode == Mode.IDLE and _complete:
		_enter_frame_focus()


func _refresh_message() -> void:
	if _message == null:
		return
	if _complete:
		return
	_message.text = ""


func _set_message(text: String) -> void:
	if _message != null:
		_message.text = text


## 零件详细信息，显示在右侧面板
func _detail_text(part: Node3D) -> String:
	var slot: Dictionary = part.get_meta("slot", {})
	if slot.is_empty():
		return ""
	var lines: Array[String] = []
	lines.append("[color=#c9a227]%s[/color]" % str(slot.label))
	lines.append("[color=#5a5a5a]──────────────[/color]")
	lines.append("质量   [b]%d[/b] g" % int(slot.get("mass_g", 0)))
	var values: Dictionary = slot.get("values", {})
	if values.is_empty():
		lines.append("[color=#7a7a7a]无弹道参数影响[/color]")
	else:
		for key in values:
			lines.append("%s  [b]%s[/b]" % [
				_value_label(str(key)),
				_format_value(str(key), values[key]),
			])
	return "\n".join(lines)


## 鼠标悬停时，在零件上方显示名字与 F 提示
func _refresh_hover_tip() -> void:
	if _info_panel == null or _info_label == null:
		return
	if _mode != Mode.IDLE or _held_part != null or _hovered == null:
		_info_panel.visible = false
		return

	var text := ""
	var anchor := _hovered.global_position
	if _hovered == _gun_body:
		text = "整枪框架    [F] 检视"
	else:
		var slot: Dictionary = _hovered.get_meta("slot", {})
		if slot.is_empty():
			_info_panel.visible = false
			return
		text = "%s    [F] 检视" % str(slot.label)

	_info_label.text = text
	_info_panel.visible = true
	_info_panel.reset_size()

	var screen := _camera.unproject_position(anchor)
	var viewport_size := get_viewport().get_visible_rect().size
	var pos := screen + Vector2(0.0, -72.0)
	pos.x = clampf(pos.x - _info_panel.size.x * 0.5, 8.0, viewport_size.x - _info_panel.size.x - 8.0)
	pos.y = clampf(pos.y, 8.0, viewport_size.y - _info_panel.size.y - 8.0)
	_info_panel.position = pos


func _value_label(key: String) -> String:
	match key:
		"barrel_length_mm":
			return "枪管长度"
		"barrel_quality":
			return "枪管品质"
		"trigger_weight_g":
			return "扳机力"
		_:
			return key


func _format_value(key: String, value) -> String:
	match key:
		"barrel_length_mm":
			return "%d mm" % int(value)
		"barrel_quality":
			return "%.2f" % float(value)
		"trigger_weight_g":
			return "%d g" % int(value)
		_:
			return str(value)


# ── 场景搭建 ────────────────────────────────────────────────

func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.10, 0.10, 0.11)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.42, 0.41, 0.40)
	env.ambient_light_energy = 0.65
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 0.9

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
	var bench_pos := Vector3(0.0, 0.0, -2.50)

	_add_box(bench_pos + Vector3(0.0, 0.9, 0.0), Vector3(1.9, 0.1, 0.95), Color(0.36, 0.29, 0.21))
	for offset in [
		Vector3(-0.82, 0.45, -0.38),
		Vector3(0.82, 0.45, -0.38),
		Vector3(-0.82, 0.45, 0.38),
		Vector3(0.82, 0.45, 0.38),
	]:
		_add_box(bench_pos + offset, Vector3(0.08, 0.9, 0.08), Color(0.17, 0.16, 0.15))

	_add_box(Vector3(0.0, 1.55, -3.10), Vector3(1.9, 0.9, 0.06), Color(0.24, 0.22, 0.20))


func _build_lights() -> void:
	var key := DirectionalLight3D.new()
	key.name = "KeyLight"
	key.rotation_degrees = Vector3(-62.0, -35.0, 0.0)
	key.light_energy = 1.05
	key.shadow_enabled = true
	add_child(key)

	var bench_lamp := OmniLight3D.new()
	bench_lamp.name = "BenchLamp"
	bench_lamp.position = Vector3(0.0, 2.20, -2.35)
	bench_lamp.light_energy = 2.1
	bench_lamp.light_color = Color(1.0, 0.94, 0.84)
	bench_lamp.omni_range = 3.6
	bench_lamp.shadow_enabled = true
	add_child(bench_lamp)

	var fill := OmniLight3D.new()
	fill.name = "FillLight"
	fill.position = Vector3(0.0, 1.80, -0.90)
	fill.light_energy = 0.8
	fill.light_color = Color(0.80, 0.85, 1.0)
	fill.omni_range = 3.2
	add_child(fill)


func _build_camera() -> void:
	_camera = Camera3D.new()
	_camera.name = "WorkbenchCamera"
	_camera.position = Vector3(0.0, 2.30, -1.35)
	_camera.fov = 48.0
	_camera.near = 0.05
	add_child(_camera)
	_camera.look_at(Vector3(0.0, 0.92, -2.50), Vector3.UP)


func _build_template() -> void:
	var cam := _camera.global_transform
	_template_basis = cam.basis.orthonormalized()
	# 模板浮在镜头正前方偏上，像一块 AR 全息框架
	_template_origin = (
		cam.origin
		+ (-_template_basis.z) * TEMPLATE_DISTANCE
		+ _template_basis.y * TEMPLATE_LIFT
	)

	_gun_root = Node3D.new()
	_gun_root.name = "GunRoot"
	add_child(_gun_root)
	_gun_root.global_transform = Transform3D(_template_basis, _template_origin)
	_gun_rest_transform = _gun_root.global_transform

	var min_bound := Vector3.INF
	var max_bound := -Vector3.INF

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
		_gun_root.add_child(instance)
		instance.transform = _slot_local_transform(slot)

		var center: Vector3 = slot.pos * TEMPLATE_SCALE
		var half: Vector3 = slot.size * TEMPLATE_SCALE * 0.5
		min_bound = min_bound.min(center - half)
		max_bound = max_bound.max(center + half)

		_ghost_nodes.append(instance)
		_ghost_materials.append(material)

	# 整个框架一个碰撞盒：点它可以把整把枪拿起来检视
	_gun_body = StaticBody3D.new()
	_gun_body.name = "GunBody"
	_gun_body.collision_layer = 2
	_gun_body.collision_mask = 0
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = (max_bound - min_bound) + Vector3(0.06, 0.06, 0.06)
	collision.shape = shape
	_gun_body.add_child(collision)
	_gun_body.transform = Transform3D(Basis(), (min_bound + max_bound) * 0.5)
	_gun_root.add_child(_gun_body)


func _build_bench_parts() -> void:
	# 3 × 3 摆在台面上
	var positions := [
		Vector3(-0.55, 0.0, -2.20), Vector3(0.0, 0.0, -2.20), Vector3(0.55, 0.0, -2.20),
		Vector3(-0.55, 0.0, -2.50), Vector3(0.0, 0.0, -2.50), Vector3(0.55, 0.0, -2.50),
		Vector3(-0.55, 0.0, -2.80), Vector3(0.0, 0.0, -2.80), Vector3(0.55, 0.0, -2.80),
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
	hint.text = "悬停查看 · F 检视/放下 · 拖零件到框架装入 · 右键拆卸 · F11 全屏"
	hint.position = Vector2(22, 14)
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.add_theme_color_override("font_color", Color(0.88, 0.84, 0.76))
	hint.add_theme_font_size_override("font_size", 12)
	layer.add_child(hint)

	var panel := PanelContainer.new()
	panel.position = Vector2(700, 58)
	panel.custom_minimum_size = Vector2(246, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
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
	_readout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_readout.add_theme_font_size_override("normal_font_size", 13)
	_readout.add_theme_color_override("default_color", Color(0.85, 0.83, 0.78))
	panel.add_child(_readout)

	_message = Label.new()
	_message.position = Vector2(24, 500)
	_message.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_message.add_theme_color_override("font_color", Color(1.0, 0.55, 0.35))
	_message.add_theme_font_size_override("font_size", 15)
	layer.add_child(_message)

	_info_panel = PanelContainer.new()
	_info_panel.visible = false
	_info_panel.custom_minimum_size = Vector2(110, 0)
	_info_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var info_style := StyleBoxFlat.new()
	info_style.bg_color = Color(0.06, 0.06, 0.07, 0.94)
	info_style.border_color = Color(0.55, 0.45, 0.25)
	info_style.set_border_width_all(1)
	info_style.set_content_margin_all(8)
	_info_panel.add_theme_stylebox_override("panel", info_style)
	layer.add_child(_info_panel)

	_info_label = RichTextLabel.new()
	_info_label.bbcode_enabled = true
	_info_label.fit_content = true
	_info_label.scroll_active = false
	_info_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_info_label.add_theme_font_size_override("normal_font_size", 13)
	_info_label.add_theme_color_override("default_color", Color(0.92, 0.90, 0.84))
	_info_panel.add_child(_info_label)


# ── 工具函数 ────────────────────────────────────────────────

func _slot_local_transform(slot: Dictionary) -> Transform3D:
	return Transform3D(Basis(), slot.pos * TEMPLATE_SCALE)


## 台面上的展示尺寸：整体放大 2.4 倍，最大边夹在 0.16–0.28 米之间。
## 下限保证小零件（扳机组、抽壳钩）也看得清、点得到。
func _display_size(real: Vector3) -> Vector3:
	var scaled := real * 2.6
	var largest := maxf(scaled.x, maxf(scaled.y, scaled.z))
	if largest > 0.28:
		scaled *= 0.28 / largest
	elif largest < 0.16:
		scaled *= 0.16 / maxf(largest, 0.001)
	return scaled


func _spawn_part(slot: Dictionary, position: Vector3, display: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = str(slot.id)
	body.position = Vector3(position.x, BENCH_TOP_Y + display.y * 0.5 + 0.005, position.z)

	# 模型按真实尺寸建模（1 单位 = 1 米）。台面上放大到 display，
	# 装入框架时 body 再乘 (slot.size * TEMPLATE_SCALE / display)，
	# 两级缩放相乘正好等于 TEMPLATE_SCALE。
	var slot_size: Vector3 = slot.size
	var scale_factor := Vector3(
		display.x / maxf(slot_size.x, 0.0001),
		display.y / maxf(slot_size.y, 0.0001),
		display.z / maxf(slot_size.z, 0.0001)
	)

	var holder := Node3D.new()
	holder.name = "Model"
	holder.scale = scale_factor
	body.add_child(holder)

	var model_path := "res://art/models/%s.glb" % str(slot.id)
	var loaded := false
	if ResourceLoader.exists(model_path):
		var packed := load(model_path) as PackedScene
		if packed != null:
			holder.add_child(packed.instantiate())
			loaded = true

	if not loaded:
		# 尚未交付的部件退回占位方块
		var mesh_instance := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = slot_size
		var material := StandardMaterial3D.new()
		material.albedo_color = slot.get("color", Color(0.4, 0.4, 0.4))
		material.roughness = 0.55
		material.metallic = 0.3
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		box.material = material
		mesh_instance.mesh = box
		holder.add_child(mesh_instance)

	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = display
	collision.shape = shape
	body.add_child(collision)

	add_child(body)

	_prepare_part_materials(body)

	body.set_meta("slot", slot)
	body.set_meta("display_size", display)
	body.set_meta("bench_transform", body.global_transform)
	return body


## 临时调色：把交付模型的材质压暗、降金属度。
## 交付件目前用的还是占位色（偏亮、金属度 0.35），在工位强光下会发白；
## 等贴图阶段由建模方最终确定后，这里会删掉。
const PART_TINT := 0.28
const PART_METALLIC := 0.12
const PART_ROUGHNESS := 0.64


func _prepare_part_materials(root: Node) -> void:
	var tinted := 0
	for mesh_instance in _collect_meshes(root):
		if mesh_instance.mesh == null:
			continue
		for surface in mesh_instance.mesh.get_surface_count():
			var source := mesh_instance.mesh.surface_get_material(surface)
			if source == null:
				continue
			var material := source.duplicate() as StandardMaterial3D
			if material == null:
				push_warning("[tint] 材质不是 StandardMaterial3D：" + source.get_class())
				continue
			material.albedo_color = Color(
				material.albedo_color.r * PART_TINT,
				material.albedo_color.g * PART_TINT,
				material.albedo_color.b * PART_TINT,
				material.albedo_color.a
			)
			material.metallic = PART_METALLIC
			material.roughness = PART_ROUGHNESS
			material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
			mesh_instance.set_surface_override_material(surface, material)
			tinted += 1


## 递归收集节点下所有 MeshInstance3D（.glb 实例通常是多层嵌套）
func _collect_meshes(root: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if root is MeshInstance3D:
		out.append(root as MeshInstance3D)
	for child in root.get_children():
		out.append_array(_collect_meshes(child))
	return out


## 设置部件所有表面的自发光（悬停高亮 / 错误反馈）。
## 先把材质复制成 surface override，避免污染共享的模型材质资源。
func _set_all_emission(root: Node, color: Color, energy: float, enabled: bool) -> void:
	for mesh_instance in _collect_meshes(root):
		if mesh_instance.mesh == null:
			continue
		for surface in mesh_instance.mesh.get_surface_count():
			var material := mesh_instance.get_surface_override_material(surface) as StandardMaterial3D
			if material == null:
				var source := mesh_instance.mesh.surface_get_material(surface) as StandardMaterial3D
				if source == null:
					continue
				material = source.duplicate() as StandardMaterial3D
				mesh_instance.set_surface_override_material(surface, material)
			material.emission_enabled = enabled
			material.emission = color
			material.emission_energy_multiplier = energy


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
