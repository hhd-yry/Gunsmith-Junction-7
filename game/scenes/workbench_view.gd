extends Node3D
## 工位的三维视图。实体、预览和动画目标都使用同一个槽位布局。

const BENCH_TOP_Y := 0.95
const TEMPLATE_SCALE := 2.4
const TEMPLATE_DISTANCE := 1.55
const TEMPLATE_CENTER := Vector2(321, 117)
const FOCUS_CENTER := Vector2(344, 252)
const HIGHLIGHT_COLOR := Color("#ffbe60")
const SLOT_COLOR := Color("#73ecf5")
const CELLS := [
	Vector2(145, 401), Vector2(344, 401), Vector2(543, 401),
	Vector2(145, 316), Vector2(344, 316), Vector2(543, 316),
	Vector2(145, 232), Vector2(344, 232), Vector2(543, 232),
]

var camera: Camera3D
var gun_root: Node3D
var gun_body: StaticBody3D
var rest: Transform3D
var ghosts: Array[Node3D] = []
var _ghost_materials: Array[StandardMaterial3D] = []


func build(slots: Array, bench: Node3D) -> Dictionary:
	_build_environment()
	_build_room()
	_build_workbench()
	_build_lights()
	_build_camera()
	_build_template(slots)
	var parts := {}
	for i in slots.size():
		var slot: Dictionary = slots[i]
		var display := _display_size(slot.size)
		var surface := Plane(Vector3.UP, BENCH_TOP_Y + display.z * 0.5 + 0.003)
		var pos: Vector3 = surface.intersects_ray(camera.global_position, camera.project_ray_normal(CELLS[i]))
		parts[slot.id] = _spawn_part(bench, slot, pos, display)
	return parts


func installed_transform(part: Node3D, index: int) -> Transform3D:
	var display: Vector3 = part.get_meta("display_size")
	var size: Vector3 = part.get_meta("slot").size
	return Transform3D(Basis.IDENTITY.scaled(size * TEMPLATE_SCALE / display), ghosts[index].position)


func highlight(node: Node3D, hovered: bool, suggested := false) -> void:
	if node == null or node == gun_body:
		return
	_set_all_emission(node, HIGHLIGHT_COLOR, 0.62 if hovered else 0.20, hovered or suggested)


func reject(part: Node3D) -> void:
	_set_all_emission(part, Color("#ff5038"), 0.8, true)


func cast_shadow(part: Node3D, enabled: bool) -> void:
	for mesh in _collect_meshes(part):
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if enabled else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func show_target(index: int, over := false) -> void:
	for i in ghosts.size():
		ghosts[i].visible = i >= index
		var active := i == index
		var tint := Color("#83efb0") if over else SLOT_COLOR
		_ghost_materials[i].no_depth_test = active
		_ghost_materials[i].render_priority = 2 if active else 0
		_ghost_materials[i].albedo_color = Color(tint, 0.82) if active else Color(0.70, 0.88, 0.89, 0.19)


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
	# 深色防滑垫和两道金属压条。桌面延伸至侧栏下方，零件只放在可操作区内。
	_add_box(Vector3(-0.25, 0.88, -2.46), Vector3(2.68, 0.12, 1.43), Color("#75533a"))
	var mat := _add_box(Vector3(-0.25, 0.945, -2.46), Vector3(2.56, 0.01, 1.31), Color("#415451"))
	var grid := ShaderMaterial.new()
	grid.shader = preload("res://art/mat.gdshader")
	mat.mesh.surface_set_material(0, grid)
	for z in [-3.145, -1.775]:
		_add_box(Vector3(-0.25, 0.946, z), Vector3(2.61, 0.012, 0.016), Color("#c69759"))
	_add_box(Vector3(-0.25, 1.47, -3.21), Vector3(2.72, 1.08, 0.08), Color("#28302f"))
	for x in [-1.51, -1.28, 0.65, 0.92]:
		_add_box(Vector3(x, 1.45, -3.158), Vector3(0.022, 0.99, 0.024), Color("#444842"))
	for i in 25:
		_add_box(Vector3(-1.45 + i * 0.1, 0.951, -3.08), Vector3(0.004, 0.001, 0.036 if i % 5 == 0 else 0.018), Color("#c7ac7b"))


func _build_lights() -> void:
	var key := DirectionalLight3D.new()
	key.name = "KeyLight"
	key.rotation_degrees = Vector3(-62.0, -35.0, 0.0)
	key.light_energy = 1.05
	key.shadow_enabled = true
	add_child(key)

	var bench_lamp := OmniLight3D.new()
	bench_lamp.name = "BenchLamp"
	bench_lamp.position = Vector3(-0.33, 2.20, -2.35)
	bench_lamp.light_energy = 1.65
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
	camera = Camera3D.new()
	camera.name = "WorkbenchCamera"
	camera.position = Vector3(0.0, 2.30, -1.35)
	camera.fov = 48.0
	camera.near = 0.05
	add_child(camera)
	camera.look_at(Vector3(0.0, 0.92, -2.50), Vector3.UP)


func _build_template(slots: Array) -> void:
	gun_root = Node3D.new()
	gun_root.name = "GunRoot"
	add_child(gun_root)
	rest = Transform3D(camera.global_basis, camera.project_position(TEMPLATE_CENTER, TEMPLATE_DISTANCE))
	gun_root.global_transform = rest
	var bounds := AABB()
	for slot in slots:
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		var preview := _model(slot)
		preview.position = slot.pos * TEMPLATE_SCALE
		preview.scale = Vector3.ONE * TEMPLATE_SCALE
		for mesh in _collect_meshes(preview):
			# 透明轮廓和实物各持有自己的网格，场景重载时互不影响。
			mesh.mesh = mesh.mesh.duplicate()
			for surface in mesh.mesh.get_surface_count():
				mesh.mesh.surface_set_material(surface, material)
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gun_root.add_child(preview)
		ghosts.append(preview)
		_ghost_materials.append(material)
		var extent: Vector3 = slot.size * TEMPLATE_SCALE
		bounds = bounds.merge(AABB(preview.position - extent / 2, extent))

	gun_body = StaticBody3D.new()
	gun_body.name = "GunBody"
	gun_body.collision_layer = 2
	gun_body.collision_mask = 0
	var collision := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = bounds.size + Vector3.ONE * 0.04
	collision.shape = box
	collision.position = bounds.get_center()
	gun_body.add_child(collision)
	gun_root.add_child(gun_body)


func _model(slot: Dictionary) -> Node3D:
	var path := "res://art/models/%s.glb" % str(slot.id)
	if ResourceLoader.exists(path):
		var packed := load(path) as PackedScene
		if packed != null:
			return packed.instantiate()
	push_warning("缺少模型，显示临时轮廓：" + path)
	var fallback := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = slot.size
	box.material = StandardMaterial3D.new()
	fallback.mesh = box
	return fallback


func _display_size(real: Vector3) -> Vector3:
	var scaled := real * 2.6
	var largest := maxf(scaled.x, maxf(scaled.y, scaled.z))
	if largest > 0.27:
		scaled *= 0.27 / largest
	elif largest < 0.145:
		scaled *= 0.145 / maxf(largest, 0.001)
	return scaled


func _spawn_part(bench: Node3D, slot: Dictionary, pos: Vector3, display: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = str(slot.id)
	body.position = pos
	body.rotation.x = -PI * 0.5
	var holder := _model(slot)
	holder.name = "Model"
	holder.scale = display / slot.size
	body.add_child(holder)
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = display
	collision.shape = shape
	body.add_child(collision)
	bench.add_child(body)
	_prepare_part_materials(body)
	body.set_meta("slot", slot)
	body.set_meta("display_size", display)
	body.set_meta("bench_transform", body.global_transform)
	return body


const PART_TINT := 0.58
const PART_METALLIC := 0.12
const PART_ROUGHNESS := 0.64


func _prepare_part_materials(root: Node) -> void:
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
