extends Node3D
## M0 灰盒场景：固定视角工位 + 零件拾取旋转观察。
##
## 设计约束（已确认）：
##   - 不做角色移动，摄像机固定。玩家不出工坊。
##   - 交互只有一种：鼠标左键按住零件 → 拖动旋转观察 → 松开归位。
##
## 本文件不包含任何模拟逻辑——求解器在 sim/ 下，与场景无关。

const ROTATE_SENSITIVITY := 0.012
const PICK_LIFT := 0.05
const HIGHLIGHT_ENERGY := 0.45
const HIGHLIGHT_COLOR := Color(1.0, 0.78, 0.32)
const BENCH_TOP_Y := 0.95

var _camera: Camera3D
var _hovered: Node3D = null
var _held: Node3D = null
var _held_origin: Transform3D
var _dragging := false


func _ready() -> void:
	_build_environment()
	_build_room()
	_build_workbench()
	_build_parts()
	_build_lights()
	_build_camera()
	_build_hud()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


# ── 交互 ───────────────────────────────────────────────────

func _physics_process(_delta: float) -> void:
	if _dragging:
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
		if key.pressed and not key.echo and key.keycode == KEY_F11:
			_toggle_fullscreen()
			return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_try_pick()
		else:
			_release()
	elif event is InputEventMouseMotion and _dragging and _held != null:
		var motion := event as InputEventMouseMotion
		_spin(motion.relative)


func _toggle_fullscreen() -> void:
	var mode := DisplayServer.window_get_mode()
	if mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)


func _try_pick() -> void:
	var target := _raycast_part()
	if target == null:
		return
	_held = target
	_held_origin = target.global_transform
	_dragging = true
	_set_highlight(_held, false)
	Input.set_default_cursor_shape(Input.CURSOR_DRAG)

	# 轻微抬起，读起来像"拿起来了"
	var lifted := _held_origin
	lifted.origin.y += PICK_LIFT
	_held.global_transform = lifted


func _release() -> void:
	if _held == null:
		return
	_held.global_transform = _held_origin
	_held = null
	_dragging = false
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)


func _spin(relative: Vector2) -> void:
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

	# 台后工具墙
	_add_box(Vector3(0.0, 1.65, -3.72), Vector3(3.0, 1.1, 0.06), Color(0.30, 0.28, 0.25))
	# 墙上的工具剪影（纯占位）
	for i in range(5):
		var x := -1.1 + i * 0.55
		_add_box(Vector3(x, 1.75, -3.66), Vector3(0.06, 0.42, 0.03), Color(0.19, 0.18, 0.16))


func _build_parts() -> void:
	# 全部占位件。真实部件会从 data/parts/*.json 加载。
	var steel := Color(0.42, 0.42, 0.44)
	var polymer := Color(0.26, 0.27, 0.24)
	var brass := Color(0.72, 0.58, 0.24)

	_spawn_part("机匣", Vector3(-0.10, 0.0, -2.45), Vector3(0.62, 0.09, 0.10), steel)
	_spawn_part("枪管", Vector3(0.55, 0.0, -2.30), Vector3(0.46, 0.04, 0.05), steel)
	_spawn_part("枪托", Vector3(-0.75, 0.0, -2.72), Vector3(0.28, 0.11, 0.08), polymer)
	_spawn_part("弹匣", Vector3(0.22, 0.0, -2.92), Vector3(0.06, 0.14, 0.05), polymer)
	_spawn_part("瞄具", Vector3(-0.42, 0.0, -2.90), Vector3(0.19, 0.06, 0.06), steel)
	_spawn_part("枪机", Vector3(0.85, 0.0, -2.85), Vector3(0.17, 0.04, 0.04), steel)
	_spawn_part("弹壳", Vector3(1.05, 0.0, -2.35), Vector3(0.05, 0.05, 0.05), brass)


func _build_lights() -> void:
	var key := DirectionalLight3D.new()
	key.name = "KeyLight"
	key.rotation_degrees = Vector3(-58.0, -35.0, 0.0)
	key.light_energy = 1.7
	key.shadow_enabled = true
	add_child(key)

	var bench_lamp := OmniLight3D.new()
	bench_lamp.name = "BenchLamp"
	bench_lamp.position = Vector3(0.0, 2.5, -2.45)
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
	_camera.position = Vector3(0.0, 1.52, -1.12)
	_camera.fov = 68.0
	_camera.near = 0.05
	add_child(_camera)
	_camera.look_at(Vector3(0.0, 0.92, -2.55), Vector3.UP)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "HUD"
	add_child(layer)

	var hint := Label.new()
	hint.text = "左键按住零件拖动旋转  ·  松开归位  ·  F11 全屏"
	hint.position = Vector2(24, 22)
	hint.add_theme_color_override("font_color", Color(0.88, 0.84, 0.76))
	hint.add_theme_font_size_override("font_size", 16)
	layer.add_child(hint)


# ── 工具函数 ────────────────────────────────────────────────

func _spawn_part(
	label: String,
	position: Vector3,
	size: Vector3,
	color: Color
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
