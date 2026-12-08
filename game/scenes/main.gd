extends Node3D
## M0 灰盒场景：工位 + 占位枪 + 第一人称自由视角。
##
## 目的只有一个：验证"第一人称蹲工位"的基础观感与移动手感。
## 本文件不包含任何模拟逻辑——求解器在 sim/ 下，与场景无关。
##
## 操作：WASD 移动，Shift 加速，鼠标转视角，Esc 释放鼠标。

const MOVE_SPEED := 2.0
const RUN_MULTIPLIER := 1.8
const MOUSE_SENSITIVITY := 0.0022
const PITCH_LIMIT_DEG := 85.0
const EYE_HEIGHT := 1.55
const ROOM_HALF := 4.0
const WALL_HEIGHT := 3.2

var _camera: Camera3D
var _yaw := 0.0
var _pitch := 0.0


func _ready() -> void:
	_build_environment()
	_build_room()
	_build_workbench()
	_build_placeholder_gun()
	_build_lights()
	_build_camera()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		_yaw -= motion.relative.x * MOUSE_SENSITIVITY
		_pitch = clampf(
			_pitch - motion.relative.y * MOUSE_SENSITIVITY,
			-deg_to_rad(PITCH_LIMIT_DEG),
			deg_to_rad(PITCH_LIMIT_DEG)
		)
		_apply_look()
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and key.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _process(delta: float) -> void:
	if _camera == null:
		return

	var input := Vector2.ZERO
	if Input.is_key_pressed(KEY_W):
		input.y += 1.0
	if Input.is_key_pressed(KEY_S):
		input.y -= 1.0
	if Input.is_key_pressed(KEY_A):
		input.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		input.x += 1.0
	if input == Vector2.ZERO:
		return

	input = input.normalized()
	var speed := MOVE_SPEED * (RUN_MULTIPLIER if Input.is_key_pressed(KEY_SHIFT) else 1.0)

	var basis := _camera.global_transform.basis
	var forward := -basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var right := basis.x
	right.y = 0.0
	right = right.normalized()

	var next := _camera.global_position + (right * input.x + forward * input.y) * speed * delta
	var limit := ROOM_HALF - 0.4
	next.x = clampf(next.x, -limit, limit)
	next.z = clampf(next.z, -limit, limit)
	next.y = EYE_HEIGHT
	_camera.global_position = next


func _apply_look() -> void:
	_camera.rotation = Vector3(_pitch, _yaw, 0.0)


# ── 场景搭建 ────────────────────────────────────────────────

func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.035, 0.035, 0.045)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.34, 0.33, 0.31)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)


func _build_room() -> void:
	var floor_color := Color(0.14, 0.13, 0.12)
	var wall_color := Color(0.20, 0.19, 0.17)

	_add_box(Vector3(0.0, -0.05, 0.0), Vector3(ROOM_HALF * 2.0, 0.1, ROOM_HALF * 2.0), floor_color)
	_add_box(Vector3(0.0, WALL_HEIGHT * 0.5, -ROOM_HALF), Vector3(ROOM_HALF * 2.0, WALL_HEIGHT, 0.1), wall_color)
	_add_box(Vector3(-ROOM_HALF, WALL_HEIGHT * 0.5, 0.0), Vector3(0.1, WALL_HEIGHT, ROOM_HALF * 2.0), wall_color)
	_add_box(Vector3(ROOM_HALF, WALL_HEIGHT * 0.5, 0.0), Vector3(0.1, WALL_HEIGHT, ROOM_HALF * 2.0), wall_color)
	_add_box(Vector3(0.0, WALL_HEIGHT, 0.0), Vector3(ROOM_HALF * 2.0, 0.1, ROOM_HALF * 2.0), Color(0.10, 0.10, 0.09))


func _build_workbench() -> void:
	var bench_top := Color(0.26, 0.22, 0.17)
	var bench_leg := Color(0.15, 0.14, 0.13)
	var bench_pos := Vector3(0.0, 0.0, -2.6)

	_add_box(bench_pos + Vector3(0.0, 0.9, 0.0), Vector3(2.8, 0.1, 1.1), bench_top)
	for offset in [
		Vector3(-1.3, 0.45, -0.45),
		Vector3(1.3, 0.45, -0.45),
		Vector3(-1.3, 0.45, 0.45),
		Vector3(1.3, 0.45, 0.45),
	]:
		_add_box(bench_pos + offset, Vector3(0.09, 0.9, 0.09), bench_leg)

	# 台面后的工具墙
	_add_box(Vector3(0.0, 1.6, -3.7), Vector3(2.8, 1.0, 0.06), Color(0.17, 0.16, 0.14))


func _build_placeholder_gun() -> void:
	var gun := Node3D.new()
	gun.name = "PlaceholderGun"
	gun.position = Vector3(0.0, 0.98, -2.55)
	gun.rotation_degrees = Vector3(0.0, 14.0, 0.0)
	add_child(gun)

	var steel := Color(0.17, 0.17, 0.18)
	var polymer := Color(0.10, 0.11, 0.09)

	_add_box(Vector3(0.0, 0.02, 0.0), Vector3(0.62, 0.09, 0.10), steel, gun)
	_add_box(Vector3(0.42, 0.03, 0.0), Vector3(0.44, 0.035, 0.045), steel, gun)
	_add_box(Vector3(-0.30, -0.02, 0.0), Vector3(0.26, 0.10, 0.07), polymer, gun)
	_add_box(Vector3(-0.02, -0.09, 0.0), Vector3(0.07, 0.17, 0.05), polymer, gun)
	_add_box(Vector3(0.04, -0.11, 0.0), Vector3(0.05, 0.13, 0.04), steel, gun)
	_add_box(Vector3(0.10, 0.09, 0.0), Vector3(0.18, 0.05, 0.05), steel, gun)


func _build_lights() -> void:
	var key := DirectionalLight3D.new()
	key.name = "KeyLight"
	key.rotation_degrees = Vector3(-52.0, -38.0, 0.0)
	key.light_energy = 1.15
	key.shadow_enabled = true
	add_child(key)

	var bench_lamp := OmniLight3D.new()
	bench_lamp.name = "BenchLamp"
	bench_lamp.position = Vector3(0.0, 2.55, -2.45)
	bench_lamp.light_energy = 2.4
	bench_lamp.light_color = Color(1.0, 0.92, 0.78)
	bench_lamp.omni_range = 6.0
	bench_lamp.shadow_enabled = true
	add_child(bench_lamp)


func _build_camera() -> void:
	_camera = Camera3D.new()
	_camera.name = "PlayerCamera"
	_camera.position = Vector3(0.0, EYE_HEIGHT, 1.1)
	_camera.fov = 75.0
	_camera.near = 0.05
	add_child(_camera)
	_apply_look()


func _add_box(
	position: Vector3,
	size: Vector3,
	color: Color,
	parent: Node3D = null
) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size

	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.92
	box.material = material

	var instance := MeshInstance3D.new()
	instance.mesh = box
	instance.position = position
	if parent == null:
		parent = self
	parent.add_child(instance)
	return instance
