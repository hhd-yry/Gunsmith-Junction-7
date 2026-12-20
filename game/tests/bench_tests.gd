extends SceneTree
## 旧七号道岔 · 工位回归检查。
## 先用 Godot 4.7 导入 game，再用 --headless --fixed-fps 60 --script 运行。
## 只操作临时场景实例。所有输入走主场景的 _unhandled_input，不移动系统指针。
## 每条断言描述期望行为。退出码 1 代表有断言未通过。

var bench
var checks := 0
var failures := 0
var correct_picks := 0
var wrong_picks := 0

func _initialize() -> void:
	call_deferred("_run")

func _wait_frames(n: int) -> void:
	for i in n:
		await process_frame

func _fresh() -> void:
	if is_instance_valid(bench):
		bench.queue_free()
		await process_frame
	bench = load("res://scenes/main.tscn").instantiate()
	root.add_child(bench)
	bench._debug_mouse = Vector2.ZERO
	await _wait_frames(5)

func _check(label: String, passed: bool, detail: String) -> void:
	checks += 1
	if not passed:
		failures += 1
	print("PASS" if passed else "FAIL", " | ", label, " | ", detail)

func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = code
	bench._unhandled_input(event)

func _mouse(down: bool, button := MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.pressed = down
	event.button_index = button
	event.position = bench._debug_mouse
	bench._unhandled_input(event)

func _target(index: int) -> Vector2:
	return bench._camera.unproject_position(bench._ghost_nodes[index].global_position)

func _drag(id: String, index: int, y_offset := 0.0, wait_after := 22, blocked := false) -> void:
	var part = bench._parts_by_slot[id]
	bench._debug_mouse = bench._camera.unproject_position(part.global_position)
	await _wait_frames(2)
	_mouse(true)
	if blocked:
		_check("动画中禁止第二次拾取", bench._held_part == null, id)
	elif bench._held_part == part:
		correct_picks += 1
	else:
		wrong_picks += 1
		print("拾取未命中 ", id, "，鼠标位置 ", bench._debug_mouse)
	bench._debug_mouse = _target(index) + Vector2(0, y_offset)
	await _wait_frames(2)
	_mouse(false)
	await _wait_frames(wait_after)

func _assemble() -> void:
	for i in bench._slots.size():
		await _drag(bench._slots[i].id, i)
	await _wait_frames(60)

func _watchdog() -> void:
	push_error("没有完成全部检查，请检查运行日志。")
	quit(2)

func _run() -> void:
	create_timer(50.0).timeout.connect(_watchdog)
	await _fresh()
	print("视口 ", root.get_visible_rect().size, "，首尾槽中心 ", _target(0), " / ", _target(8))
	_check("空工位不显示虚假结果", "尚未装全" in bench._readout.get_parsed_text() and bench._evaluate().is_empty(), "")
	for part in bench._parts_by_slot.values():
		var center: Vector2 = bench._camera.unproject_position(part.global_position)
		var model = part.get_node("Model")
		_check("零件已导入且位于操作区 " + str(part.name),
			not model is MeshInstance3D and center.x < 670 and center.y <= 450, str(center))
	var grip = bench._parts_by_slot.grip
	bench._debug_mouse = bench._camera.unproject_position(grip.global_position)
	_mouse(true)
	_mouse(true, MOUSE_BUTTON_RIGHT)
	_mouse(false, MOUSE_BUTTON_RIGHT)
	_mouse(false)
	await _wait_frames(23)
	_check("右键取消不记进度", bench._current_index == 0 and grip.collision_layer == 1, "")
	var barrel = bench._parts_by_slot.barrel
	bench._debug_mouse = bench._camera.unproject_position(barrel.global_position)
	_key(KEY_F)
	await _wait_frames(19)
	var details: String = bench._readout.get_parsed_text()
	_check("检视隔离实物并隐藏品质", not grip.visible and "未检测" in details and "0.88" not in details, details)
	_mouse(true)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(40, -22)
	var prev: Basis = barrel.global_basis
	bench._unhandled_input(motion)
	_mouse(false)
	_check("检视允许旋转", not barrel.global_basis.is_equal_approx(prev), "")
	_key(KEY_ESCAPE)
	await _wait_frames(23)
	_check("检视归位恢复台面", grip.visible and barrel.collision_layer == 1 and barrel.global_transform.is_equal_approx(barrel.get_meta("bench_transform")), "")
	await _drag("grip", 0, 180)
	_check("位置太远不吸附", bench._current_index == 0 and grip.collision_layer == 1, "")
	_key(KEY_T)
	_check("未装完时阻止交付", not bench._delivered, str(bench._delivered))
	await _assemble()
	_check("逐件拖装，无自动补齐", bench._complete and bench._current_index == 9 and wrong_picks == 0,
		"进度 %d，正确拾取 %d" % [bench._current_index, correct_picks])
	print("完整状态 ", bench._current_state(), "，验收 ", bench._evaluate())
	_mouse(true, MOUSE_BUTTON_RIGHT)
	_mouse(false, MOUSE_BUTTON_RIGHT)
	await _wait_frames(23)
	_check("完整成品交付前可以返工", bench._current_index == 8 and not bench._complete and bench._parts_by_slot.magazine.collision_layer == 1, "")
	await _drag("magazine", 8)
	await _wait_frames(26)
	var baseline: Dictionary = bench._current_state().duplicate(true)
	_key(KEY_T)
	_check("标准订单交付成功", bench._delivered and "交付通过" in bench._message.text, bench._message.text)
	_mouse(true, MOUSE_BUTTON_RIGHT)
	_mouse(false, MOUSE_BUTTON_RIGHT)
	await _wait_frames(23)
	_check("终态不能拆回已交付物", bench._complete and bench._current_index == 9,
		"进度 %d，已交付 %s" % [bench._current_index, bench._delivered])

	_key(KEY_T)
	_check("再次提交不会生成新收据", bench._assembly.submit(bench._order, bench._balance).is_empty(), "")
	current_scene = bench
	_key(KEY_R)
	await _wait_frames(12)
	bench = current_scene
	_check("R 重开不保留上单状态", is_instance_valid(bench) and not bench._delivered and bench._current_index == 0, "")

	await _fresh()
	await _drag("grip", 0)
	_key(KEY_ESCAPE)
	await _wait_frames(23)
	_check("未交付前用 Esc 撤销正确安装的首件", bench._current_index == 0 and
		bench._parts_by_slot.grip.get_parent() == bench and bench._parts_by_slot.grip.collision_layer == 1,
		"进度 %d，握把归属 %s" % [bench._current_index, bench._parts_by_slot.grip.get_parent().name])
	await _drag("grip", 0)
	_check("撤销后可以重新安装", bench._current_index == 1 and bench._parts_by_slot.grip.get_parent() == bench._gun_root,
		"进度 %d" % bench._current_index)

	await _fresh()
	await _drag("magazine", 0)
	_check("错误零件放入当前高亮槽不推进", bench._current_index == 0,
		"进度 %d，显示质量 %s，零件归属 %s" % [bench._current_index, bench._current_state().mass,
		bench._parts_by_slot["magazine"].get_parent().name])
	_key(KEY_ESCAPE)
	await _wait_frames(23)
	_check("取消后错件在台面可再次拾取", bench._parts_by_slot["magazine"].get_parent() == bench and
		bench._parts_by_slot["magazine"].collision_layer == 1, str(bench._parts_by_slot["magazine"].get_parent().name))

	await _fresh()
	for i in bench._slots.size():
		var source_index: int = i
		if i == 0:
			source_index = 8
		elif i == 8:
			source_index = 0
		await _drag(bench._slots[source_index].id, i)
	await _wait_frames(60)
	_key(KEY_T)
	_check("首尾零件互换后不能按正常成品交付", not bench._delivered,
		"与标准数值完全相同 %s，进度 %d，%s" % [baseline == bench._current_state(), bench._current_index, bench._message.text])

	await _fresh()
	await _drag("grip", 0, 6.0)
	_check("正确零件落在高亮中心下方 6 像素仍应吸附", bench._current_index == 1, bench._message.text)

	await _fresh()
	await _drag("grip", 0, 0.0, 2)
	await _drag("frame", 0, 0.0, 28, true)
	_check("动画期间重复投向同一槽不跳步", bench._current_index == 1 and bench._ghost_nodes[1].visible,
		"进度 %d，第二个槽仍显示 %s" % [bench._current_index, bench._ghost_nodes[1].visible])

	await _fresh()
	await _assemble()
	var original: Dictionary = bench._order.duplicate(true)
	bench._order.spec.mass_g_max = 1.0
	_key(KEY_T)
	_check("临时收紧上限后拒收，保持可返工", not bench._delivered and "拒" in bench._message.text,
		"%s，已交付 %s" % [bench._message.text, bench._delivered])
	bench._order = original
	_key(KEY_T)
	_check("恢复原合同后能再次正常提交", bench._delivered and "交付通过" in bench._message.text, bench._message.text)

	await _fresh()
	await _assemble()
	bench._order = {}
	_key(KEY_T)
	_check("缺失订单阻止交付", not bench._delivered, bench._message.text)
	print("汇总：%d 项，%d 项通过，%d 项未通过。命中 %d 次，未命中 %d 次。" %
		[checks, checks - failures, failures, correct_picks, wrong_picks])
	quit(1 if failures or wrong_picks else 0)
