extends Node3D
## 单笔委托的场景协调器。装配只在接收命令时改变，动画回调只更新视图。

signal progress_changed
signal submitted(accepted: bool, feedback: String)

# 由经营场景注入。独立运行此场景时仍可用全套客户供料做练习。
var shift
var _lot: Dictionary = {}

const Catalog := preload("res://sim/part_catalog.gd")
const Assembly := preload("res://sim/assembly_state.gd")
const Solver := preload("res://sim/ballistics.gd")
const Picking := preload("res://interact/workbench_input.gd")
const View := preload("res://scenes/workbench_view.gd")
const Hud := preload("res://ui/workbench_hud.gd")
const Audio := preload("res://ui/bench_audio.gd")
const FinishView := preload("res://ui/finish_view.gd")
const Guides := preload("res://ui/slot_guides.gd")

const PLACE_TIME := 0.26
const FOCUS_TIME := 0.22
const ROTATION_SPEED := 0.007

enum Mode { IDLE, HELD, PART, FRAME }

var _view := View.new()
var _hud := Hud.new()
var sound: Audio
var _guides := Guides.new()
var _assembly: Assembly
var _slots: Array
var _balance: Dictionary
var _order: Dictionary
var _parts_by_slot: Dictionary
var _instances := {}
var _mode := Mode.IDLE
var _busy := false
var _pressed := false
var _held_part: Node3D
var _focus_part: Node3D
var _hovered: Node3D
var _over_target := false

# 自动化夹具可覆盖指针位置，但仍走普通拾取、安装与交付流程。
var _debug_mouse = null
var _current_index: int:
	get: return _assembly.count
var _complete: bool:
	get: return _assembly.complete
var _delivered: bool:
	get: return _assembly.delivered
var _camera: Camera3D:
	get: return _view.camera
var _gun_root: Node3D:
	get: return _view.gun_root
var _ghost_nodes: Array[Node3D]:
	get: return _view.ghosts
var _readout: RichTextLabel:
	get: return _hud.readout
var _message: Label:
	get: return _hud.message


func _ready() -> void:
	add_child(_hud)
	_hud.add_child(_guides)
	var kit := Catalog.load_kit()
	_balance = Solver.load_balance()
	_order = Catalog.read_map(Catalog.ORDER)
	if kit.is_empty() or kit.slots.size() > View.CELLS.size() or _balance.is_empty():
		_message.text = "工位数据无法载入，请检查套件、布局与数值表。"
		set_physics_process(false)
		set_process_unhandled_input(false)
		push_error(_message.text)
		return
	_slots = kit.slots
	if shift != null:
		_slots = shift.arrange(_slots)
		_order = shift.order
		_lot = shift.selected()
		_hud.trading = true
		_message.position = Vector2(16, 451)
		_message.size = Vector2(672, 34)
		_message.add_theme_font_size_override("font_size", 14)
		if not _lot.is_empty():
			_slots.back().instance_id = _lot.id
	_assembly = Assembly.new(_slots, kit.base)
	add_child(_view)
	if sound == null:
		sound = Audio.new()
		add_child(sound)
	_parts_by_slot = _view.build(_slots, self)
	if shift != null and shift.book.studio != null:
		FinishView.apply_to(_parts_by_slot, shift.book.studio.design.merged(shift.book.build.current))
	for body in _parts_by_slot.values():
		_instances[body.get_meta("slot").instance_id] = body
	if shift != null:
		_restore_job()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_refresh()


func _restore_job() -> void:
	if _lot.is_empty():
		var missing: Node3D = _parts_by_slot[_slots.back().id]
		missing.visible = false
		missing.collision_layer = 0
	for index in shift.progress:
		var slot: Dictionary = _slots[index]
		var part: Node3D = _parts_by_slot[slot.id]
		if not _assembly.install(slot):
			push_error("无法还原装配进度")
			return
		part.collision_layer = 0
		part.reparent(_gun_root, false)
		part.transform = _view.installed_transform(part, index)
		_view.cast_shadow(part, false)
	FinishView.set_variant_visible(_parts_by_slot, _complete)
	if shift.book.settled:
		# 收据已入账。仅复原显示，不能再次请求结算。
		_assembly.submit(_order, _balance)
	if _complete:
		_mode = Mode.FRAME
		_gun_root.global_transform = _inspection_transform()
	if shift.book.needs_service:
		_message.text = "返修原件 %s   ·   按 R 试射诊断，修理或更换后复测。" % _lot.id
	if _lot.is_empty():
		_message.text = "客户提供八件。按 B 采购弹匣，或按 I 从库存选用。"


func can_open_terminal() -> bool:
	return not _busy and _mode != Mode.HELD


func _record_progress() -> void:
	if shift != null:
		FinishView.set_variant_visible(_parts_by_slot, _complete)
		shift.record_progress(_current_index)
		progress_changed.emit()


func _pointer() -> Vector2:
	return _debug_mouse if _debug_mouse != null else get_viewport().get_mouse_position()


func _physics_process(_delta: float) -> void:
	if _busy:
		return
	var point := _pointer()
	if _mode == Mode.HELD:
		_held_part.global_position = _camera.project_position(point, 1.05)
		var over := _assembly.can_install(_held_part.get_meta("slot")) and _inside_target(point)
		if _over_target != over:
			_over_target = over
			_view.show_target(_current_index, over)
			_update_guides()
	elif _mode == Mode.IDLE:
		_hover(Picking.pick(_camera, point, _parts_by_slot))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		if not event.pressed or event.echo:
			return
		if event.keycode == KEY_F11:
			var full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)
		elif _delivered and event.keycode == KEY_R and shift == null:
			get_tree().reload_current_scene()
		elif not _busy and not _delivered:
			match event.keycode:
				KEY_F: _toggle_focus()
				KEY_ESCAPE: _cancel(false)
				KEY_T: _deliver()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
		_pressed = false
		if _mode == Mode.HELD and not _busy:
			_drop(_debug_mouse if _debug_mouse != null else event.position)
		return
	if _busy:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT and not _delivered:
			_cancel(true)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			_pressed = true
			if _mode == Mode.IDLE and not _delivered:
				var point: Vector2 = _debug_mouse if _debug_mouse != null else event.position
				var hit := Picking.pick(_camera, point, _parts_by_slot)
				if hit != null and hit != _view.gun_body:
					_grab(hit)
	elif event is InputEventMouseMotion and _pressed:
		if _mode == Mode.FRAME:
			_spin(_gun_root, event.relative)
		elif _mode == Mode.PART:
			_spin(_focus_part, event.relative)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_pressed = false
		if _mode == Mode.HELD:
			_cancel(true)


func _cancel(right_click: bool) -> void:
	_pressed = false
	match _mode:
		Mode.PART: _toggle_focus()
		Mode.FRAME:
			if right_click:
				_undo()
			else:
				_toggle_focus()
		Mode.HELD:
			var part := _held_part
			_held_part = null
			_return(part, "已放回台面")
		Mode.IDLE:
			if not right_click:
				_undo()


func _next_part() -> Node3D:
	if _current_index >= _slots.size():
		return null
	if shift != null and _lot.is_empty() and _current_index == shift.issued_count:
		return null
	return _parts_by_slot[_slots[_current_index].id]


func _hover(part: Node3D) -> void:
	if part == _hovered:
		return
	_view.highlight(_hovered, false, _hovered == _next_part())
	_hovered = part
	_view.highlight(part, true)
	Input.set_default_cursor_shape(Input.CURSOR_POINTING_HAND if part else Input.CURSOR_ARROW)
	if not part:
		_hud.show_tip("", Vector2.ZERO)
		return
	var label: String = "整枪框架" if part == _view.gun_body else part.get_meta("slot").label
	var anchor := Vector2(116, 177) if part == _view.gun_body else _camera.unproject_position(part.global_position)
	_hud.show_tip(label + "    F 检视", anchor)


func _grab(part: Node3D) -> void:
	_hover(null)
	_mode = Mode.HELD
	_held_part = part
	part.collision_layer = 0
	_view.highlight(part, true)
	_hud.set_mode("held")
	_update_guides()
	_message.text = "正在拿取「%s」" % part.get_meta("slot").label


func _inside_target(point: Vector2) -> bool:
	if _complete:
		return false
	return Picking.inside_slot(_camera, _ghost_nodes[_current_index], _slots[_current_index].size, point)


func _drop(point: Vector2) -> void:
	var part := _held_part
	_held_part = null
	var actual: Dictionary = part.get_meta("slot")
	var index := _current_index
	_over_target = false
	_view.show_target(index)
	if not _assembly.can_install(actual):
		_return(part, "请先装「%s」，拿到的是「%s」。" % [_slots[index].label, actual.label], true)
		return
	if not _inside_target(point):
		_return(part, "请拖到亮起的轮廓内松手。", true)
		return
	if not _assembly.install(actual):
		_return(part, "零件状态已改变，请重新选择。", true)
		return
	_record_progress()
	_view.highlight(part, false)
	_view.cast_shadow(part, false)
	part.reparent(_gun_root, true)
	sound.play_cue("place")
	_message.text = ""
	_begin_motion()
	var tween := _move(part, _gun_root.global_transform * _view.installed_transform(part, index), PLACE_TIME)
	tween.tween_callback(_finish_install)


func _begin_motion() -> void:
	_busy = true
	_pressed = false
	_hover(null)
	_hud.set_mode("busy")
	_guides.update_guides(Rect2(), Rect2())


func _move(node: Node3D, target: Transform3D, duration: float) -> Tween:
	var tween := create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(node, "global_transform", target, duration)
	return tween


func _finish_install() -> void:
	_mode = Mode.IDLE
	_busy = false
	_refresh()
	if _complete:
		_frame_focus(true)


func _undo() -> void:
	if _busy or _delivered:
		return
	var instance_id := _assembly.undo()
	if instance_id.is_empty():
		_message.text = "还没有可拆卸的零件。"
		return
	var actual: Node3D = _instances[instance_id]
	_record_progress()
	actual.reparent(self, true)
	sound.play_cue("undo")
	_return(actual, "已拆下「%s」" % actual.get_meta("slot").label)


func _return(part: Node3D, feedback: String, rejected := false) -> void:
	_begin_motion()
	_isolate(null)
	if rejected:
		_view.reject(part)
		sound.play_cue("reject")
	if _mode == Mode.FRAME:
		_move(_gun_root, _view.rest, FOCUS_TIME)
	_message.text = feedback
	_over_target = false
	_view.show_target(_current_index)
	var tween := _move(part, part.get_meta("bench_transform"), PLACE_TIME)
	tween.tween_callback(_restored.bind(part))


func _restored(part: Node3D) -> void:
	part.collision_layer = 1
	_view.cast_shadow(part, true)
	_view.highlight(part, false)
	_focus_part = null
	_mode = Mode.IDLE
	_busy = false
	_refresh()


func _toggle_focus() -> void:
	match _mode:
		Mode.HELD: return
		Mode.FRAME: _frame_focus(false)
		Mode.PART: _return(_focus_part, "")
		Mode.IDLE:
			var part := Picking.pick(_camera, _pointer(), _parts_by_slot)
			if not part:
				return
			if part == _view.gun_body:
				_frame_focus(true)
				return
			_begin_motion()
			_mode = Mode.PART
			_focus_part = part
			_isolate(part)
			part.collision_layer = 0
			_view.cast_shadow(part, false)
			_view.highlight(part, false)
			_message.text = ""
			var size: Vector3 = part.get_meta("display_size")
			var scale_factor := 0.36 / size[size.max_axis_index()]
			var target := Transform3D(_camera.global_basis.scaled(Vector3.ONE * scale_factor),
				_camera.project_position(View.FOCUS_CENTER, 0.80))
			_move(part, target, FOCUS_TIME).tween_callback(_focus_ready)


func _frame_focus(enter: bool) -> void:
	_begin_motion()
	_mode = Mode.FRAME if enter else Mode.IDLE
	_isolate(_gun_root if enter else null)
	var target := _view.rest
	if enter:
		target = _inspection_transform()
	_move(_gun_root, target, FOCUS_TIME).tween_callback(_focus_ready)


func _inspection_transform() -> Transform3D:
	var center := _camera.project_position(View.FOCUS_CENTER - Vector2(42, 25), 1.18)
	var zoom := 1.45
	if shift != null and shift.book.build != null:
		zoom = FinishView.inspection_scale(shift.book.build.current.family)
	return Transform3D(_camera.global_basis.scaled(Vector3.ONE * zoom), center)


func _isolate(subject: Node3D) -> void:
	_gun_root.visible = subject == null or subject == _gun_root
	for part in _instances.values():
		if part.get_parent() == self:
			var missing: bool = shift != null and _lot.is_empty() and part == _parts_by_slot[_slots.back().id]
			part.visible = not missing and (subject == null or subject == part)


func _focus_ready() -> void:
	_busy = false
	_refresh()


func _spin(node: Node3D, delta: Vector2) -> void:
	var camera_basis := _camera.global_basis
	var rotation := Basis(camera_basis.y, delta.x * ROTATION_SPEED) * Basis(camera_basis.x, delta.y * ROTATION_SPEED)
	var scale_before := node.global_basis.get_scale()
	node.global_basis = (rotation * node.global_basis.orthonormalized()).scaled(scale_before)


func _current_state() -> Dictionary:
	return _assembly.snapshot(_balance)


func _evaluate() -> Array:
	return _assembly.inspect(_order, _balance).evaluation.checks


func _deliver() -> void:
	if _busy or _delivered or _mode == Mode.HELD or _mode == Mode.PART:
		return
	if shift != null and shift.book.trial.required:
		_message.text = "本单需完成复测。装齐九件后按 R 进入试射道。"
		return
	if shift != null and shift.book.needs_service:
		_message.text = "旧单请先右键拆下返修原件，再重装。"
		return
	var gate := Callable(shift, "approve") if shift != null else Callable()
	var report := _assembly.submit(_order, _balance, gate)
	match report.evaluation.status:
		"passed":
			_message.text = "交付通过   +%d 信用点" % report.reward
			sound.play_cue("deliver")
			if _mode != Mode.FRAME:
				_frame_focus(true)
		"invalid":
			_message.text = "无法交付   " + report.evaluation.reason
			sound.play_cue("reject")
		"incomplete":
			_message.text = "还缺弹匣，按 B 采购或 I 选用库存。" if not _next_part() else "请先完成装配。"
		"rejected":
			_message.text = "交付被拒   " + report.evaluation.reason
			sound.play_cue("reject")
	_refresh(report)
	if shift != null and report.evaluation.status in ["passed", "rejected"]:
		submitted.emit(_delivered, _message.text)


func _refresh(report: Dictionary = {}) -> void:
	if report.is_empty():
		report = _assembly.inspect(_order, _balance)
	var next := _next_part()
	var next_label: String = next.get_meta("slot").label if next else ""
	if shift != null and not _complete and not next:
		next_label = "采购弹匣  [B]"
		_message.text = "还缺弹匣，按 B 采购或 I 选用库存。"
	_view.show_target(_current_index)
	_update_guides()
	_view.highlight(next, false, _mode == Mode.IDLE)
	var mode_name: String = ["idle", "held", "part", "frame"][_mode]
	_hud.set_mode("delivered" if _delivered else mode_name)
	var detail := ""
	if _mode == Mode.PART:
		var data: Dictionary = _focus_part.get_meta("slot")
		detail = "%s\n质量   %d g\n\n品质   未检测" % [data.label, data.mass_g]
		if shift != null:
			detail = "%s\n质量   %d g\n\n客户供料   已验收" % [data.label, data.mass_g]
			for batch in shift.book.stock():
				if batch.id == data.instance_id:
					var grade: String = {"pass": "合格", "fail": "不合格", "unknown": "未检测"}[batch.quality]
					detail = "%s   %s\n%s\n\n批次质量   %s" % [data.label, batch.id, batch.name, grade]
	_hud.lot_quality = shift.book.delivery_quality() if shift != null else ""
	_hud.needs_service = shift != null and shift.book.needs_service
	_hud.build = shift.build_model() if shift != null else {}
	_hud.trial = shift.book.trial.model() if shift != null and shift.book.studio != null else {}
	_hud.render(_order, _current_index, _slots.size(), next_label, report.state, report.evaluation, _delivered, detail)


func _update_guides() -> void:
	var source := Rect2()
	var target := Rect2()
	if _next_part() and _mode in [Mode.IDLE, Mode.HELD]:
		var part := _next_part()
		if _mode == Mode.IDLE:
			source = Picking.bounds(_camera, part, part.get_meta("display_size"))
		target = Picking.bounds(_camera, _ghost_nodes[_current_index], _slots[_current_index].size)
	_guides.update_guides(source, target, _over_target)
