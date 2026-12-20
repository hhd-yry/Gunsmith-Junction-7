extends SubViewportContainer
## 交易页样品与工位共用一套外观。所有修改都挂在当前实物的 Model 下，
## 不写入共享 GLB，不改变碰撞体、透明轮廓或装配数据。

const Catalog := preload("res://sim/part_catalog.gd")
const Art := preload("res://ui/variant_art.gd")
const VARIANT := "VariantArt"
const HOME := Vector2(-0.11, -0.16)
const MARKS := "FinishMarks"
const PAINTED := ["slide", "frame", "grip", "magazine"]
const INK := Color("#102223")
const BRASS := Color("#f5c27b")

var _turntable := Node3D.new()
var _parts := {}
var _base_positions := {}
var _angles := HOME
var _dragging := false
var _design := {}
var _camera: Camera3D
var _extent := Vector3(0.10, 0.08, 0.02)

static func inspection_scale(family: String) -> float:
	return {"carbine": 0.98, "scatter": 1.20}.get(family, 1.45)


static func set_variant_visible(parts: Dictionary, on: bool) -> void:
	if parts.has("frame"):
		var shell := parts.frame.get_node_or_null("Model/" + VARIANT) as MeshInstance3D
		if shell:
			shell.visible = on


static func apply_to(parts: Dictionary, design: Dictionary) -> void:
	var frame: Node3D = parts.frame.get_node("Model") if parts.has("frame") else null
	if frame:
		var prior := frame.get_node_or_null(VARIANT)
		if prior:
			frame.remove_child(prior)
			prior.queue_free()
	var paint: String = design.get("color", "")
	for key in PAINTED:
		if not parts.has(key):
			continue
		var model: Node3D = parts[key].get_node("Model")
		var old := model.get_node_or_null(MARKS)
		if old != null:
			model.remove_child(old)
			old.queue_free()
		_tint(model, key, paint)
		if key == "slide" or key == "frame":
			var caption: String = design.get("title" if key == "slide" else "engraving", "")
			if not caption.is_empty() or not paint.is_empty():
				_inlay(model, key, paint, caption)
	var family: String = design.get("family", "pistol")
	var options: Dictionary = design.get("mods", {})
	if frame and (family in ["carbine", "scatter"] or options.values().any(func(id): return id != "")):
		var form := MeshInstance3D.new()
		form.name = VARIANT
		form.mesh = Art.new().build(design)
		form.position = Vector3(0,0.0115,0)
		form.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		frame.add_child(form)


static func _coat(key: String, paint: String) -> Color:
	var color := Color.from_string(paint, Color("#657383"))
	match key:
		"frame": return color.lerp(INK, 0.48)
		"grip": return color.lerp(INK, 0.72)
		"magazine": return color.lerp(BRASS, 0.40)
	return color


static func _tint(node: Node, key: String, paint: String) -> void:
	if node is MeshInstance3D and node.mesh:
		var mesh := node as MeshInstance3D
		for i in mesh.mesh.get_surface_count():
			var cache := "finish_source_%d" % i
			if not mesh.has_meta(cache):
				if paint.is_empty():
					continue
				var source := mesh.get_active_material(i) as StandardMaterial3D
				if source == null:
					continue
				mesh.set_meta(cache, source)
			var base: StandardMaterial3D = mesh.get_meta(cache)
			if paint.is_empty():
				mesh.set_surface_override_material(i, base)
			else:
				var coat := base.duplicate() as StandardMaterial3D
				coat.albedo_color = _coat(key, paint)
				coat.metallic = 0.18
				coat.roughness = 0.49 if key == "slide" else 0.68
				mesh.set_surface_override_material(i, coat)
	for child in node.get_children():
		_tint(child, key, paint)


static func _inlay(model: Node3D, key: String, paint: String, caption: String) -> void:
	var marks := Node3D.new()
	marks.name = MARKS
	model.add_child(marks)
	var top := key == "slide"
	# 在模型局部坐标里避开边缘倒角和凹纹，正反两面各自排字。
	var center := Vector3(0.024, -0.001, 0.01422) if top else Vector3(0, 0.021, 0.01322)
	var width := 0.078 if top else 0.113
	var light := not paint.is_empty() and _coat(key, paint).get_luminance() > 0.62
	var text_color := Color("#122225") if light else Color("#fff0cb")
	var accent := INK if light else BRASS
	for sign_z in [1.0, -1.0]:
		var side := Node3D.new()
		side.position = center * Vector3(1, 1, sign_z)
		side.rotation.y = 0 if sign_z > 0 else PI
		marks.add_child(side)
		if not caption.is_empty():
			_letter(side, caption, text_color, width, 0.016 if top else 0.014)
		if top:
			for offset in [-1, 1]:
				for x in [0.042, 0.045]:
					_stripe(side, Vector2(x * offset, 0), Vector2(0.0013, 0.013), accent, -0.2)
		else:
			for offset in [-1, 1]:
				_stripe(side, Vector2(0.062 * offset, 0), Vector2.ONE * 0.004, accent, PI / 4.0)


static func _letter(side: Node3D, caption: String, tint: Color, width: float, height: float) -> void:
	var label := Label3D.new()
	label.name = "Inscription"
	label.font = ThemeDB.fallback_font
	label.font_size = 48
	label.text = caption
	var bounds := label.font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size)
	label.pixel_size = minf(width / maxf(bounds.x, 1.0), height / label.font_size)
	label.modulate = tint
	label.outline_modulate = Color("#081619bb") if tint.r > 0.5 else Color("#ffe6be88")
	label.outline_size = 3
	label.double_sided = false
	label.shaded = false
	label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	side.add_child(label)


static func _stripe(side: Node3D, pos: Vector2, dimensions: Vector2, tint: Color, angle: float) -> void:
	var quad := QuadMesh.new()
	quad.size = dimensions
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = tint
	var mark := MeshInstance3D.new()
	mark.mesh = quad
	mark.material_override = material
	mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mark.position = Vector3(pos.x, pos.y, 0)
	mark.rotation.z = angle
	side.add_child(mark)


func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	var view := SubViewport.new()
	view.own_world_3d = true
	view.transparent_bg = true
	view.msaa_3d = Viewport.MSAA_4X
	view.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(view)
	var mat := Backdrop.new()
	mat.show_behind_parent = true
	mat.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(mat)
	mat.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var camera := Camera3D.new()
	_camera = camera
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.194
	camera.near = 0.01
	camera.far = 2
	camera.position.z = 0.5
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#c3cfcd")
	env.ambient_light_energy = 0.62
	camera.environment = env
	view.add_child(camera)
	_lamp(view, Vector3(-34, -31, 0), Color("#ffecd5"), 1.25)
	_lamp(view, Vector3(-42, 130, 0), Color("#bde6f8"), 1.65)
	view.add_child(_turntable)
	var kit := Catalog.load_kit()
	for slot in kit.slots:
		var source := load("res://art/models/%s.glb" % slot.id) as PackedScene
		var part := Node3D.new()
		part.name = slot.id
		_base_positions[slot.id] = slot.pos
		var model := source.instantiate()
		model.name = "Model"
		part.add_child(model)
		_turntable.add_child(part)
		_parts[slot.id] = part
	resized.connect(_turn)
	display(_design)


func _lamp(parent: SubViewport, angles: Vector3, tint: Color, power: float) -> void:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = angles
	light.light_color = tint
	light.light_energy = power
	parent.add_child(light)


func display(design: Dictionary) -> void:
	_design = design.duplicate()
	if not _parts.is_empty():
		apply_to(_parts, _design)
		var family: String = design.get("family", "pistol")
		var w: float = {"carbine": 0.46, "scatter": 0.37}.get(family, 0.21)
		var x: float = 0.040 if family in ["carbine", "scatter"] else 0.029
		var has_sight := str(design.get("mods", {}).get("sight", "")) != ""
		var center := Vector3(x, 0.007 if has_sight else -0.006, 0)
		_extent = Vector3(w * 0.5, 0.097 if has_sight else 0.08, 0.029)
		for id in _parts:
			_parts[id].position = _base_positions[id] - center
		_turn()


func _turn() -> void:
	_turntable.basis = Basis(Vector3.RIGHT, _angles.x) * Basis(Vector3.UP, _angles.y)
	if _camera and size.x > 0:
		var inverse := _turntable.basis.transposed()
		var w := _extent.dot(inverse.x.abs()) * size.y / size.x
		var h := _extent.dot(inverse.y.abs())
		_camera.size = maxf(0.194, maxf(w, h) * 2.22)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if event.double_click:
			_angles = HOME
			_turn()
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_angles.x = clampf(_angles.x + event.relative.y * 0.009, -1.42, 1.42)
		_angles.y = wrapf(_angles.y + event.relative.x * 0.009, -PI, PI)
		_turn()
		accept_event()


class Backdrop extends Control:
	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), INK)
		var center := size * 0.5
		for x in range(int(center.x) % 24, int(size.x), 24):
			draw_line(Vector2(x, 0), Vector2(x, size.y), Color("#1a3130"))
		for y in range(int(center.y) % 24, int(size.y), 24):
			draw_line(Vector2(0, y), Vector2(size.x, y), Color("#1a3130"))
		for sx in [-1, 1]:
			for sy in [-1, 1]:
				var p := center + (center - Vector2(11, 11)) * Vector2(sx, sy)
				draw_line(p, p - Vector2(13 * sx, 0), Color("#88aaa0"), 2.0)
				draw_line(p, p - Vector2(0, 13 * sy), Color("#88aaa0"), 2.0)
