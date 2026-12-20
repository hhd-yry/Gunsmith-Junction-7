extends SceneTree
## 章节、价格、声望和旧档迁移。使用第二阶段发布源码真实写出的两单存档。

const Session := preload("res://sim/workshop_session.gd")
const Storage := preload("res://sim/shift_save.gd")
const Scene := preload("res://scenes/workshop.tscn")
const FIXTURE := "res://tests/fixtures/shift-v2.json"
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL  ", label)


func _run() -> void:
	create_timer(50).timeout.connect(func() -> void: quit(2))
	_compare_routes()
	_reputation()
	_restore_failures()
	_all_paths()
	await _v2()
	print("剧情与声望测试 %d 项，失败 %d 项" % [checks, failures])
	quit(1 if failures else 0)


func _finish(s: Session) -> bool:
	if s.book.needs_service:
		s.record_progress(8)
	elif s.selected().is_empty():
		if not s.transact("buy", "A-%03d" % s.book.round_no).ok:
			return false
	s.record_progress(9)
	if s.book.trial.service:
		for i in 3:
			if not s.transact("fire", "0,0").ok:
				return false
		if not s.transact("diagnose", "magazine").ok or not s.transact("repair").ok:
			return false
		s.record_progress(9)
		for i in 3:
			if not s.transact("fire", "0,0").ok:
				return false
	return s.approve(s.order.id, s.book.selected_id, s.order.reward).ok


func _same_after_reload(s: Session) -> bool:
	var c := Session.new(4)
	if not c.restore(JSON.parse_string(JSON.stringify(s.dump_state()))):
		return false
	return c.panel_data() == s.panel_data() and c.selected() == s.selected() and c.order == s.order


func _compare_routes() -> void:
	var left := Session.new(189)
	var right := Session.new(189)
	_check(left.panel_data() == right.panel_data(), "同种子开局")
	_check(not left.transact("choose", "file").ok, "不允许提前回复")
	_check(_finish(left) and _finish(right), "同样购买标准件并交货")
	_check(left.campaign.pending and not left.transact("next").ok, "不能越过待回信直接开单")
	_check(_same_after_reload(left), "读档保留待回信状态")
	_check(not left.transact("choose", "bell").ok and left.campaign.pending, "错误选项不改变状态")
	_check(left.transact("choose", "file").ok and right.transact("choose", "air").ok, "同单分支")
	_check(left.book.balance == right.book.balance and left.book.balance == 1480, "选择不回写历史账单")
	_check(left.campaign.rep.iron == 2 and left.campaign.rep.rust == 1 and right.campaign.rep.rust == 4, "结算和选择共同改变声望")
	_check(not left.transact("choose", "air").ok and left.campaign.answers == ["file"], "回信只能作出一次")
	_check(not left.approve(left.order.id, left.consumed_id, left.order.reward).ok and left.campaign.rep.rust == 1, "重复交单不刷声望")
	_check(_same_after_reload(left) and _same_after_reload(right), "回信后重放一致")
	left.transact("next")
	right.transact("next")
	var a := left.campaign.prices
	var b := right.campaign.prices
	print("同一首单    查档 %d / %d    电台 %d / %d" % [a.standard, a.market, b.standard, b.market])
	_check(a.headline == b.headline and a.lot == b.lot, "对照组天气、批次一致")
	_check(a.standard == 640 and b.standard == 700 and a.market == 380 and b.market == 320, "仅回信不同导致报价分化")
	_check(left.campaign.model().channels[1].items[0].title == "北岸人员查档回执", "次日铁垒回电")
	_check(right.campaign.model().channels[0].items[0].title == "北岸听众回电", "另一条回电")
	var exposed := left.panel_data()
	exposed.campaign.channels[0].items.clear()
	exposed.offers[0].price = 0
	_check(not left.panel_data().campaign.channels[0].items.is_empty() and left.book.credit_price == 640, "界面快照与实际报价隔离")
	_check(_same_after_reload(left), "在新单重开不重抽行情")
	_check(left.transact("buy", "B-002").ok and left.transact("buy", "A-002").ok and _finish(left), "留下上单库存")
	var carry: Dictionary = left.book.stock().front()
	left.transact("next")
	_check(left.book.stock().front() == carry and left.book.offers()[1].id == "B-003", "旧件沿用入库价格和批号")
	_check(left.order.reward == 1060 and left.campaign.rep.iron == 4, "三点声望档有酬金加成")
	_check(left.transact("select", "B-002").ok and _finish(left) and left.campaign.rep.iron == 5, "未测合格交付仅加一点")
	_check(left.transact("choose","bond").ok and left.transact("next").ok, "进入返修日")
	_check(left.book.selected_id == "A-001" and left.book.needs_service and left.progress == 9, "取回同一批次")
	_check(not left.transact("recycle","A-001").ok and not left.approve(left.order.id, "A-001", left.order.reward).ok, "不可出售客户旧件或跳过返修")
	_check(_same_after_reload(left), "待拆检可恢复")
	left.record_progress(8)
	_check(_same_after_reload(left), "已拆未装可恢复")
	_check(_finish(left) and left.book.summary().purchases == 0 and left.consumed_id == "A-001", "无须再次付费即可原件交付")


func _reputation() -> void:
	var run := Session.new(189)
	run.transact("buy", "B-001")
	run.record_progress(9)
	var payment := run.book.balance
	var locked := run.campaign.prices.duplicate(true)
	for i in 3:
		run.approve(run.order.id, "B-001", 900)
	_check(run.book.balance == payment and run.campaign.rep.rust == -1 and not run.campaign.pending, "次品拒收只扣一次，不提前来信")
	_check(locked == run.campaign.prices and run.book.stock()[0].quality == "fail", "拒收不刷新行情")
	_check(_same_after_reload(run), "拒收状态可恢复")
	run.transact("buy", "A-001")
	_check(_finish(run) and run.campaign.rep.rust == 0, "补交后恢复一点")
	_check(run.transact("choose", "file").ok and _same_after_reload(run), "补交后的剧情与声望一致")


func _restore_failures() -> void:
	var run := Session.new(189)
	_finish(run)
	run.transact("choose", "file")
	run.transact("next")
	_finish(run)
	var pristine := run.dump_state()
	for patch in [{"answers":["other"]}, {"answers":[]}, {"answers":["file","roll"]}, {"answers":[null]},
			{"rep":{"iron":10,"rust":1,"abbey":0}}, {"version":4}, {"day":9}, {"first":0},
			{"pending":true}, {"seed":0}, {"seed":"189"}]:
		var bad := pristine.duplicate(true)
		bad.campaign.merge(patch, true)
		_check(not run.restore(bad) and run.dump_state() == pristine, "无效章节不污染当前局 " + str(patch))
	var altered := pristine.duplicate(true)
	altered.book.events.insert(2, ["service", "A-001"])
	_check(not run.restore(altered), "拒绝伪造的拆检记录")


func _all_paths() -> void:
	for flags in 8:
		var run := Session.new(4200 + flags)
		var route := ["air" if flags & 1 else "file", "seal" if flags & 2 else "bond", "bell" if flags & 4 else "roll"]
		var ok := true
		var previous := 1200
		var branch := 0
		var customers := {}
		var days := 120 if flags == 0 else 12
		for day in range(1, days + 1):
			if day >= 7 and day <= 12:
				customers[run.order.customer] = true
			if not _finish(run):
				ok = false
				break
			var bill := run.book.summary()
			ok = ok and bill.opening == previous and bill.closing == previous + bill.net
			previous = bill.closing
			if run.campaign.pending:
				ok = ok and run.transact("choose", route[branch]).ok
				branch += 1
			if day == 6:
				var channel := 2 if flags & 4 else 0
				var latest: Dictionary = run.campaign.model().channels[channel].items[0]
				var ending := "第十三个人" if flags & 4 else "七年没改过的袖口"
				_check(latest.title == ending and run.campaign.model().featured_channel == channel and _same_after_reload(run), "回信组合与结局 " + str(flags))
			if day < days:
				ok = ok and run.transact("next").ok
		var journal_ok := true
		for col in run.campaign.model().channels:
			journal_ok = journal_ok and col.items.size() <= 24
		_check(customers.size() == 6, "不同声望路线都能见到自由经营的全部六名顾客")
		_check(ok and journal_ok and run.campaign.answers == route and _same_after_reload(run), "结局后运行至第 %d 单，存读档一致 / %d" % [days, flags])


func _v2() -> void:
	var previous := FileAccess.get_file_as_string(FIXTURE)
	var path := "user://migrate-test-%d-%d.json" % [OS.get_process_id(), Time.get_ticks_usec()]
	for step in 3:
		var game = Scene.instantiate()
		game.save_path = path
		game.previous_path = FIXTURE
		game.campaign_seed = 189
		root.add_child(game)
		await process_frame
		var s: Session = game.shift
		if step == 0:
			_check(s.book.round_no == 2 and s.book.balance == 700 and s.progress == 8 and s.order.reward == 760, "读取二阶段原始存档，保留原价和进度")
			_check(s.campaign.day == 0 and s.selected().id == "B-002" and s.selected().quality == "pass", "旧检测结果与实物未变")
			_check(not FileAccess.file_exists(path), "尚未操作时不写任何文件")
			game._trade("recycle", "B-001")
			_check(FileAccess.file_exists(path) and s.book.balance == 820, "首次操作只写独立新档")
		elif step == 1:
			_check(s.campaign.day == 0 and s.book.balance == 820 and _finish(s) and s.book.balance == 1580, "继续旧工单并按原报酬结算")
			game._trade("next")
			_check(s.campaign.day == 1 and s.order.customer == "小刀" and s.book.round_no == 3, "下一单开新章且不重置总单号")
		else:
			_check(s.campaign.day == 1 and s.book.balance == 1580 and s.book.offers()[0].id == "A-003", "新档优先且不重复导入")
			_check(_finish(s) and s.transact("choose","air").ok and s.transact("next").ok and _same_after_reload(s), "迁移后行情和来信重放")
		game.queue_free()
		await process_frame
	_check(previous == FileAccess.get_file_as_string(FIXTURE), "旧档逐字节不变")
	for suffix in ["", ".bak"]:
		var target := ProjectSettings.globalize_path(path + suffix)
		if FileAccess.file_exists(target):
			DirAccess.remove_absolute(target)
