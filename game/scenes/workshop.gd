extends Node
## 经营场景。终端和工位互斥，跨场景只保留可序列化的业务状态。

const Session := preload("res://sim/workshop_session.gd")
const Storage := preload("res://sim/shift_save.gd")
const Terminal := preload("res://ui/trade_panel.gd")
const ModPanel := preload("res://ui/mod_panel.gd")
const RangePanel := preload("res://ui/range_panel.gd")
const Dock := preload("res://ui/shift_dock.gd")
const Bench := preload("res://scenes/main.tscn")
const Audio := preload("res://ui/bench_audio.gd")

var save_path := Storage.DEFAULT_PATH
var previous_path := ""
@export var campaign_seed := 0
var shift: Session
var terminal := Terminal.new()
var dock := Dock.new()
var proof := RangePanel.new()
var mods := ModPanel.new()
var _from_mods := "shop"
var _sound := Audio.new()
var bench
var _store: Storage
var _page := "shop"
var _save_problem := false
var _read_only := false


func _ready() -> void:
	shift = Session.new(campaign_seed)
	add_child(_sound)
	add_child(terminal)
	add_child(dock)
	add_child(proof)
	add_child(mods)
	mods.action.connect(_mods_action)
	proof.action.connect(_range_action)
	dock.hide()
	terminal.action.connect(_trade)
	dock.navigate.connect(_navigate)
	var notice := _resume()
	if shift.book.settled:
		_page = "ledger"
	elif not shift.book.selected_id.is_empty():
		_page = "stock"
	_open(_page, notice)


func _resume() -> String:
	if save_path.is_empty():
		return ""
	_store = Storage.new(save_path)
	var source := _store
	if not source.has_data():
		var paths := Storage.older_paths() if save_path == Storage.DEFAULT_PATH else [previous_path]
		for path in paths:
			if path.is_empty():
				continue
			source = Storage.new(path)
			if source.has_data():
				break
	if not source.has_data():
		return ""
	var fallback := false
	for snapshot in source.load_candidates():
		if shift.restore(snapshot):
			if shift.campaign.day == 0:
				return "已继承原工单与库存。完成后接下一单，开始《回程票》。"
			var title := "已从备份恢复" if fallback or not source.last_error.is_empty() else "已继续上次进度"
			return "%s   ·   第 %d 单   ·   装配 %d / 9" % [title, shift.book.round_no, shift.progress]
		fallback = true
	if source != _store:
		return "旧版存档无法读取，已保留原文件。本次使用独立新档。"
	# 不覆盖无法识别的旧档。仍可在内存中体验完整流程。
	_read_only = true
	_save_problem = true
	return "存档无法读取，已保留原文件。本次试玩不会覆盖旧档。"


func _persist() -> void:
	if _store != null and not _read_only:
		_save_problem = not _store.save(shift.dump_state())
	if is_instance_valid(bench) and dock.visible:
		_update_dock()


func _update_dock() -> void:
	dock.render(shift.panel_data(), shift.selected(), shift.progress > shift.issued_count and not shift.book.needs_service, _save_problem)


func _open(tab: String, notice := "") -> void:
	if tab == "mods" and not mods.visible:
		_from_mods = "bench" if is_instance_valid(bench) else _page
	if tab != "mods":
		mods.leave()
	if tab == "range" and (shift.book.studio == null or (shift.book.settled and shift.book.trial.phase != "passed")):
		tab = "ledger"
		notice = "本单没有试射记录。"
	proof.hide()
	var from_bench := is_instance_valid(bench)
	if from_bench:
		bench.set_process_unhandled_input(false)
		bench.set_physics_process(false)
		# 退出工位即释放三维场景，避免终端后面继续渲染或同时存在两套工位。
		bench.queue_free()
		bench = null
	dock.hide()
	Input.set_default_cursor_shape(Input.CURSOR_ARROW)
	_page = tab
	if shift.book.settled and tab in ["shop", "stock"]:
		_page = "ledger"
	if shift.campaign.day == 0 and tab in ["radio", "standing", "finish", "mods"]:
		_page = "ledger"
		notice = "下一单开启《回程票》后可查看电台和声望。"
	if _save_problem:
		notice += "   本轮未存档。"
	if _page == "mods":
		terminal.leave()
		if from_bench:
			# 等上一个工位的纹理与文字释放后，再创建独立的三维预览。
			await get_tree().process_frame
			if _page != "mods" or not is_inside_tree():
				return
		mods.present(shift.panel_data(), notice)
	elif _page == "range":
		terminal.leave()
		proof.present(shift.panel_data(), notice)
	else:
		terminal.present(shift.panel_data(), _page, notice)


func _mods_action(kind: String, id: String) -> void:
	if not mods.visible:
		return
	if kind == "modify":
		var result := shift.transact("modify", id)
		if result.ok:
			_persist()
		_sound.play_cue("place" if result.ok else "reject")
		var note: String = result.message
		if _save_problem:
			note += " 本轮未存档。"
		mods.present(shift.panel_data(), note)
		return
	var tab := _from_mods if kind == "back" else kind
	if tab == "bench":
		_to_bench()
	else:
		_open(tab)


func _range_action(kind: String, id := "") -> void:
	if not proof.visible:
		return
	match kind:
		"back", "bench":
			if shift.book.settled:
				_open("ledger")
			else:
				_to_bench()
		"stock", "ledger": _open(kind)
		"fire", "diagnose", "repair":
			var result := shift.transact(kind, id)
			if result.ok:
				_persist()
			var notice: String = result.message
			if _save_problem:
				notice += "   本轮未存档。"
			proof.present(shift.panel_data(), notice, not result.ok or _save_problem)
			if result.ok and kind == "fire":
				proof.lane.blast(shift.book.trial.shots.back().hit)
			else:
				_sound.play_cue("place" if result.ok else "reject")


func _to_bench() -> void:
	mods.leave()
	proof.hide()
	terminal.leave()
	if _page in ["finish", "mods"]:
		# 待预览视口释放，再建立工位，两个场景不会同时占用模型资源。
		await get_tree().process_frame
		if terminal.visible or mods.visible or proof.visible:
			return
	# 从真实库存重建，不复用已切换批次的碰撞体或过期检测信息。
	bench = Bench.instantiate()
	bench.shift = shift
	bench.sound = _sound
	bench.progress_changed.connect(_persist)
	bench.submitted.connect(_on_submission)
	add_child(bench)
	_update_dock()
	dock.show()


func _trade(kind: String, id: String = "") -> void:
	if not terminal.visible:
		return
	match kind:
		"shop", "stock", "ledger", "radio", "standing", "finish", "range", "mods":
			_open(kind)
			return
		"next":
			if shift.campaign.pending:
				_open("story")
				return
		"bench":
			_to_bench()
			return
		"restart":
			if _page == "ledger" and terminal.confirming:
				var fresh := Session.new(campaign_seed)
				if _store != null and (_read_only or not _store.save(fresh.dump_state())):
					_open("ledger", "无法保存新进度，已保留当前工单。")
					return
				shift = fresh
				_save_problem = false
				_open("shop", "已重新开局。第一单从空工位开始。")
			return
	var result := shift.transact(kind, id)
	if result.ok:
		_sound.play_cue("undo" if kind == "recycle" else "place")
		_persist()
		if kind == "next":
			_page = "shop"
			if shift.book.needs_service:
				_page = "stock"
				result.message = "返修品 %s 已到店。按 R 试射，定位后修理或换件，复测合格再交付。" % shift.book.selected_id
			else:
				result.message += "。客户已预装八件。按 J 查看今日电台和行情。"
		elif kind == "choose":
			_page = "ledger"
		elif kind in ["buy", "select", "credit"]:
			_page = "stock"
	else:
		_sound.play_cue("reject")
	_open(_page, result.message)


func _on_submission(accepted: bool, feedback: String) -> void:
	_persist()
	if accepted:
		var notice := "交付通过，报酬已入账。未用的库存会保留到下一单。"
		if shift.book.studio != null:
			var bill = shift.book.studio
			var built := shift.book.build
			notice = "委托 %d + 零件 %d + 改装 %d + 定制 %d + 试射 %d  /  工费 −%d" % [
				bill.term.get("price", bill.base_reward), bill.premium, built.bonus,
				bill.craft.bonus, shift.book.trial.bonus, bill.craft.fee + built.fee]
		_open("ledger", notice)
	else:
		_open("stock", feedback + "。请更换该批次或改用客户供料。")


func _navigate(destination: String) -> void:
	if terminal.visible or not is_instance_valid(bench) or not bench.can_open_terminal():
		return
	if destination == "submit":
		if shift.book.settled:
			_next()
		else:
			bench._deliver()
	elif destination in ["shop", "stock", "ledger", "radio", "standing", "finish", "range", "mods"]:
		_open(destination)


func _next() -> void:
	if not shift.book.settled:
		return
	if not terminal.visible:
		_open("ledger")
	_trade("next")


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if terminal.visible and terminal.bidding:
		if event.keycode == KEY_ESCAPE:
			terminal.cancel_bid()
			get_viewport().set_input_as_handled()
		return
	var field := get_viewport().gui_get_focus_owner()
	if terminal.visible and field is LineEdit:
		if event.keycode == KEY_ESCAPE:
			field.release_focus()
			get_viewport().set_input_as_handled()
		return
	if terminal.visible and terminal.confirming:
		if event.keycode == KEY_ESCAPE:
			_open("ledger")
			get_viewport().set_input_as_handled()
		return
	if mods.visible and event.keycode in [KEY_ESCAPE, KEY_M]:
		_mods_action("back", "")
		get_viewport().set_input_as_handled()
		return
	if proof.visible and event.keycode in [KEY_SPACE, KEY_ESCAPE, KEY_R]:
		if event.keycode == KEY_SPACE:
			proof.lane.pull()
		else:
			_range_action("back")
		get_viewport().set_input_as_handled()
		return
	var tab: String = {KEY_M: "mods", KEY_R: "range", KEY_B: "shop", KEY_I: "stock", KEY_L: "ledger", KEY_J: "radio", KEY_K: "standing", KEY_C: "finish"}.get(event.keycode, "")
	if not tab.is_empty():
		if terminal.visible or proof.visible or mods.visible:
			_open(tab)
		else:
			_navigate(tab)
	elif event.keycode == KEY_N and shift.book.settled:
		_next()
	elif terminal.visible and event.keycode == KEY_ESCAPE:
		if _page == "story":
			_open("ledger")
		else:
			_to_bench()
	elif (terminal.visible or proof.visible or mods.visible) and event.keycode == KEY_F11:
		var full := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if full else DisplayServer.WINDOW_MODE_FULLSCREEN)
	else:
		return
	get_viewport().set_input_as_handled()
