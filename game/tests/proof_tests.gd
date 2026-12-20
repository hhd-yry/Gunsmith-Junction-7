extends SceneTree
## 试射、修理和交付共用同一张真实订单。仅创建内存会话，不改玩家存档。
const Session := preload("res://sim/workshop_session.gd")
const Proof := preload("res://sim/proof_run.gd")
const SEED := 189
var checks := 0
var failures := 0


func _initialize() -> void:
	_signals()
	_clean_run()
	_recovery()
	_change_parts()
	_low_cash()
	_warranty()
	_migrate_return()
	_repeat_service()
	_reopen()
	print("试射与返修测试 %d 项，失败 %d 项" % [checks, failures])
	quit(1 if failures else 0)


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL  ", label)


func _trial(s: Session) -> Dictionary:
	return s.panel_data()["range"]


func _reload(s: Session) -> bool:
	var fresh := Session.new(SEED + 1)
	var snapshot = JSON.parse_string(JSON.stringify(s.dump_state()))
	return fresh.restore(snapshot) and fresh.panel_data() == s.panel_data() and fresh.order == s.order


func _series(s: Session) -> bool:
	for point in ["0,0", "0,0", "0,0"]:
		if not s.transact("fire", point).ok:
			return false
	return true


func _deliver(s: Session) -> bool:
	var slots := s.book.fitted()
	var mounted := {}
	for part in ["grip", "slide"]:
		mounted[part] = "kit01/" + part if slots[part].is_empty() else slots[part]
	return s.approve(s.order.id, slots.magazine, s.order.reward, mounted).ok


func _signals() -> void:
	for fault in ["magazine", "grip", "slide"]:
		var proof := Proof.new()
		_check(proof.fire(8, -7, fault) and proof.model().signal.is_empty(), "首发不提前公布诊断")
		_check(not proof.fire(0, 0, "") and proof.shots.size() == 1, "同组不能中途替换故障")
		_check(proof.fire(-4, 6, fault) and proof.fire(0, 0, fault), "完成异常试射 " + fault)
		var report := proof.model()
		var trace: Dictionary = report.shots[1]
		match fault:
			"magazine":
				_check(report.shots[0].hit and not trace.hit and trace.score == 0 and report.shots[2].hit, "仅第二格断讯")
			"grip":
				_check(trace.hit and absi(trace.x - trace.aim_x) > 40 and absi(trace.y - trace.aim_y) < 10, "横向漂移以瞄准点为基准")
			"slide":
				_check(trace.hit and absi(trace.y - trace.aim_y) > 40 and absi(trace.x - trace.aim_x) < 10, "纵向漂移以瞄准点为基准")
		_check(report.phase == "diagnose" and not report.signal.is_empty() and report.batch.is_empty(), "显示症状但不泄露批号")
		_check(proof.identify(fault, "lot", false) and proof.model().fee > 0, "诊断后才产生报价")
		proof.invalidate()
		_check(proof.required and proof.phase == "ready" and proof.shots.is_empty() and proof.model().fee == 0, "重装后清除旧报价")


func _clean_run() -> void:
	var s := Session.new(SEED)
	_check(not _trial(s).required and not s.transact("fire", "0,0").ok, "未选件不能试射")
	s.transact("buy", "A-001")
	s.record_progress(8)
	_check(not s.transact("fire", "0,0").ok and not _trial(s).required, "未装齐不占用验收机会")
	s.record_progress(9)
	var before := s.dump_state()
	for raw in ["", "1", ",2", "0,0,0", "0.5,0", "-101,0", "0,101", "61,80", "a,b"]:
		_check(not s.transact("fire", raw).ok and s.dump_state() == before, "拒绝无效靶点 " + raw)
	_check(not s.transact("repair").ok and not s.transact("diagnose", "magazine").ok, "无报告不可维修")
	_check(s.transact("fire", "0,0").ok and _trial(s).phase == "firing" and _trial(s).required, "首发转入验收")
	_check(_trial(s).shots.size() == 1 and _trial(s).shots[0].hit and _reload(s), "中途恢复第一发")
	var changed := s.dump_state()
	changed.book.events.back()[1] = 101
	_check(not s.restore(changed) and _reload(s), "拒绝越界的历史靶点")
	var snapshot := _trial(s)
	snapshot.shots[0].x = 999
	snapshot.shots.clear()
	_check(_trial(s).shots.size() == 1 and _trial(s).shots[0].x != 999, "面板快照不能改写靶纸")
	_check(not _deliver(s) and s.campaign.rep.rust == 0, "未打完不可交付，不算客户拒收")
	_check(s.transact("fire", "0,0").ok and s.transact("fire", "0,0").ok, "补足三发")
	_check(_trial(s).phase == "passed" and not _trial(s).required and _trial(s).bonus == 60, "三发精准报告")
	_check(s.order.reward == 960 and s.book.balance == 580 and _reload(s), "验收加价在交付前不入账")
	_check(not s.transact("fire", "0,0").ok and not s.transact("repair").ok, "合格报告不能重复结算")
	var forged := s.dump_state()
	forged.book.events.append(forged.book.events.back().duplicate(true))
	_check(not s.restore(forged) and s.order.reward == 960 and _reload(s), "拒绝重放第四发且保留原局")
	_check(not s.approve(s.order.id, "A-001", 900).ok, "旧报价不能覆盖验收奖励")
	_check(s.transact("bid", "client|950").ok and s.order.reward == 1010, "谈酬金后保留试射款")
	var design := {"color":"#ef602c", "title":"巡夜", "engraving":"归途"}
	_check(s.transact("finish_apply", JSON.stringify(design)).ok and s.order.reward == 1150, "外观不作废试射报告")
	_check(_trial(s).phase == "passed" and _reload(s) and _deliver(s), "定制和验收同时交付")
	var bill := s.book.summary()
	_check(bill.income == 1090 and bill.range_bonus == 60 and bill.finish == 60, "账单拆分工费和验收款")
	_check(s.book.balance == 1670 and bill.net == 470 and _reload(s), "收入与净额相符，收据可恢复")
	_check(not _deliver(s) and not s.transact("fire", "0,0").ok and s.book.balance == 1670, "交付后不可刷奖励")
	_check(s.transact("choose", "file").ok and s.transact("next").ok, "正常接下一单")
	_check(_trial(s).shots.is_empty() and _trial(s).bonus == 0 and not _trial(s).required and _reload(s), "新订单清空报告")


func _recovery() -> void:
	var s := Session.new(SEED)
	s.transact("buy", "B-001")
	s.record_progress(9)
	_check(_series(s) and _trial(s).phase == "diagnose" and _reload(s), "散货故障进入诊断")
	_check(not _deliver(s) and not s.transact("repair").ok, "故障不能直交或跳过诊断")
	_check(not s.transact("diagnose", "slide").ok and s.book.balance == 860, "误判不会乱扣修理费")
	_check(not s.transact("diagnose", "other").ok and _trial(s).phase == "diagnose", "非法诊断不能通过")
	_check(s.transact("diagnose", "magazine").ok and _trial(s).phase == "repair" and _reload(s), "定位故障后恢复待修状态")
	_check(s.transact("repair").ok and s.book.balance == 795 and s.book.summary().repairs == 65, "修理按批次扣一次款")
	_check(s.progress == 8 and _trial(s).required and _trial(s).shots.is_empty() and _reload(s), "维修保留装配前八件，等待重装复测")
	_check(not s.transact("repair").ok and not s.transact("fire", "0,0").ok, "禁止重复扣费和跳过重装")
	s.record_progress(9)
	_check(not _deliver(s) and s.campaign.rep.rust == 0, "维修后须复测且不扣客户声望")
	_check(_series(s) and _trial(s).phase == "passed" and _deliver(s), "原件修复后重新验收")
	_check(s.consumed_id == "B-001" and s.book.balance == 1755 and _reload(s), "修复原批号并结清维修账款")


func _change_parts() -> void:
	var s := Session.new(SEED)
	s.transact("buy", "A-001")
	s.record_progress(9)
	_check(_series(s) and s.transact("buy", "AS-001").ok and s.progress == 7, "试射后换套筒")
	_check(_trial(s).required and _trial(s).shots.is_empty() and s.order.reward == 1200 and _reload(s), "换批号撤销验收款并保留升级价")
	s.record_progress(9)
	_check(not _deliver(s) and s.transact("fire", "60,80").ok, "装回后须复测，接收靶沿坐标")
	_check(s.transact("fire", "-60,70").ok and s.transact("fire", "0,-80").ok and _trial(s).bonus == 40, "普通验收奖金")
	_check(_deliver(s) and s.transact("choose", "file").ok and s.transact("next").ok, "完成升级单")
	s.transact("buy", "A-002")
	s.transact("buy", "BG-002")
	s.record_progress(9)
	_check(_series(s) and _trial(s).phase == "diagnose", "未检测选装件也参与验收")
	_check(s.transact("diagnose", "grip").ok and s.transact("unselect", "BG-002").ok, "换回客户供料代替维修")
	_check(s.progress == 6 and _trial(s).required and _trial(s).shots.is_empty() and _reload(s), "更换握把清空原报告")
	s.record_progress(9)
	_check(not _deliver(s) and _series(s) and _deliver(s), "替换后复测可交付")
	_check(s.book.summary().repairs == 0 and s.book.stock().size() == 1 and _reload(s), "未修的旧件留库，不收修理费")


func _low_cash() -> void:
	var s := Session.new(SEED)
	for batch in ["B-001", "DG-001", "DS-001", "AS-001", "BG-001"]:
		s.transact("buy", batch)
	s.record_progress(9)
	_check(_series(s) and s.transact("diagnose", "magazine").ok and s.book.balance == 10, "现金不足的故障单")
	_check(not s.transact("repair").ok and s.book.balance == 10 and _reload(s), "修理失败不透支")
	_check(s.transact("credit").ok and _trial(s).required and s.progress == 8, "可赊领替代故障件")
	s.record_progress(9)
	_check(_series(s) and _deliver(s) and s.consumed_id == "C-001" and _reload(s), "赊领替换后通过复测并还款")


func _migrate_return() -> void:
	var store = preload("res://sim/shift_save.gd").new("res://tests/fixtures/shift-v4.json")
	var old := Session.new(SEED)
	var loaded: Array = store.load_candidates()
	_check(loaded.size() == 1 and old.restore(loaded[0]) and _reload(old), "第四阶段交回的旧件登记返修后能重读")
	_check(old.book.balance == 2170 and old.progress == 9 and old.campaign.answers == ["file", "bond"], "旧档余额、回信和装配进度不变")
	_check(old.book.studio.design.title == "夜邮" and old.book.studio.design.engraving == "车票留好", "保留旧档外观")
	_check(_trial(old).required and _series(old) and old.transact("diagnose", "magazine").ok and _reload(old), "旧档回流原件可诊断")
	_check(old.transact("repair").ok and old.progress == 8 and _reload(old), "免费维修旧批次")
	old.record_progress(9)
	_check(_series(old) and _deliver(old) and old.book.balance == 3010 and _reload(old), "旧工单在新版完成并按账单入账")


func _repeat_service() -> void:
	var s := Session.new(SEED)
	var history := {}
	for day in range(1,18):
		var name: String = s.order.customer
		if day in [4,13,17]:
			var part := "magazine" if day == 4 else ("slide" if day == 13 else "grip")
			if day > 6:
				_check(history.has(name) and s.book.fitted() == history[name].parts, "常客带回本人原件")
				_check(history[name].title == s.book.studio.design.title and _reload(s), "常客外观和编号可复原")
			_check(_trial(s).service and _series(s) and s.transact("diagnose", part).ok, "返修故障可定位 " + part)
			_check(s.transact("repair").ok and s.book.summary().repairs == 0 and _reload(s), "保修涵盖原选装件")
			s.record_progress(9)
			_check(_series(s) and _deliver(s) and _reload(s), "复检后保留批号并收款")
		else:
			s.transact("buy", "A-%03d" % day)
			if day > 6:
				s.transact("buy", "DS-%03d" % day)
				s.transact("buy", "DG-%03d" % day)
				s.transact("finish_apply", JSON.stringify({"color":"","title":"返程 %d" % day,"engraving":""}))
			s.record_progress(9)
			_check(_deliver(s), "常规单可直接交付 %d" % day)
		history[name] = {"parts":s.book.fitted(), "title":s.book.studio.design.title}
		if s.campaign.pending:
			s.transact("choose", {1:"file",3:"bond",5:"bell"}[day])
		if day < 17:
			s.transact("next")


func _reopen() -> void:
	var s := Session.new(SEED)
	s.transact("buy","A-001")
	s.record_progress(9)
	_check(_series(s) and s.order.reward == 960, "先取得报告")
	s.record_progress(8)
	_check(s.order.reward == 900 and _trial(s).required and _reload(s), "实际拆件后旧报告作废")
	s.record_progress(9)
	_check(not _deliver(s) and _series(s) and _deliver(s) and s.book.balance == 1540 and _reload(s), "复测只加付一次")
	var forged := s.dump_state()
	forged.workshop.trial.shots[0].score = 0
	_check(not s.restore(forged), "篡改靶纸记录会被拒绝")


func _warranty() -> void:
	var s := Session.new(SEED)
	for day in [1, 2, 3]:
		s.transact("buy", "A-%03d" % day)
		s.record_progress(9)
		_check(_deliver(s), "未试射普通单允许直接交付 %d" % day)
		if s.campaign.pending:
			s.transact("choose", "file" if day == 1 else "bond")
		s.transact("next")
	var opening := s.book.balance
	_check(_trial(s).service and _trial(s).required and s.book.selected_id == "A-001" and _reload(s), "旧成品返店强制验收")
	s.record_progress(8)
	s.record_progress(9)
	_check(not _deliver(s) and _trial(s).required, "简单拆装不能跳过返修")
	_check(_series(s) and _trial(s).phase == "diagnose" and s.transact("diagnose", "magazine").ok, "查出返修原件故障")
	_check(s.transact("repair").ok and s.progress == 8 and s.book.balance == opening and _reload(s), "保修工单原件免修理费")
	s.record_progress(9)
	_check(_series(s) and _deliver(s) and s.consumed_id == "A-001", "修复原件并复测交付")
	_check(s.book.summary().repairs == 0 and s.book.balance == opening + s.order.reward and _reload(s), "保修收据重放不多扣费")
