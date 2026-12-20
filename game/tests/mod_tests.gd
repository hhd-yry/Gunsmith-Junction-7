extends SceneTree
## 检查真实交易、兼容判定与历史重放，不写入用户存档。
const Session := preload("res://sim/workshop_session.gd")
const Mods := preload("res://sim/mod_catalog.gd")
const SEED := 189
const PATROL := {"family":"carbine", "mods":{"sight":"scope","shell":"fin","emblem":"star"}}
const STORM := {"family":"scatter", "mods":{"sight":"halo","shell":"coil","emblem":"post"}}
var checks := 0
var failures := 0


func _initialize() -> void:
	_rules()
	_catalog()
	_inventory()
	_credit()
	_trial()
	_history()
	_prior_version()
	_warranty()
	print("改装与兼容测试 %d 项，失败 %d 项" % [checks, failures])
	quit(1 if failures else 0)


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL  ", label)


func _plan(family: String, sight := "", shell := "", emblem := "") -> Dictionary:
	return {"family": family, "mods": {"sight": sight, "shell": shell, "emblem": emblem}}


func _apply(s: Session, plan: Dictionary) -> bool:
	return s.transact("modify", JSON.stringify(plan)).ok


func _reload(s: Session) -> bool:
	var copy := Session.new(SEED + 1)
	return copy.restore(JSON.parse_string(JSON.stringify(s.dump_state()))) and copy.order == s.order and copy.panel_data() == s.panel_data()


func _shoot(s: Session, aim := "0,0") -> bool:
	for i in 3:
		if not s.transact("fire", aim).ok:
			return false
	return true


func _deliver(s: Session) -> bool:
	var fitted := s.book.fitted()
	var ids := {}
	for part in ["grip", "slide"]:
		ids[part] = "kit01/" + part if fitted[part].is_empty() else fitted[part]
	return s.approve(s.order.id, fitted.magazine, s.order.reward, ids).ok


func _rules() -> void:
	var iron := Mods.new("iron")
	var rust := Mods.new("rust")
	var q := iron.quote(PATROL)
	_check(q.ok and q.points == 6 and q.budget == 6 and q.zone == 30, "达到点数上限时仍可安装")
	_check(q.fee == 308 and q.bonus == 510 and q.extra == 100, "巡线与铁垒星徽叠加")
	q = rust.quote(STORM)
	_check(q.fee == 287 and q.bonus == 510 and q.zone == 22, "雷雨与锈市邮戳叠加")
	_check(iron.quote(STORM).bonus == 410 and rust.quote(PATROL).bonus == 410, "非偏好委托不加付偏好款")
	_check(iron.current == Mods.DEFAULT and iron.fee == 0 and rust.bonus == 0, "预览报价不改变已选方案")
	for invalid in [null, [], {}, {"family":"pistol","mods":{}}, _plan("other"), _plan("scatter","scope"),
			_plan("pistol","dot","coil"), _plan("carbine","halo"), _plan("pistol","star"),
			_plan("carbine","scope","coil","post"), _plan("scatter","","fin"),
			STORM.merged({"fee":0}), STORM.merged({"mods":{"shell":null,"sight":"","emblem":""}}, true)]:
		_check(not iron.install(invalid).ok and iron.current == Mods.DEFAULT, "拦截错误、跨槽、不兼容或超额方案")
	var plan := STORM.duplicate(true)
	_check(rust.install(plan).ok and not rust.install(plan).ok, "同一配方只应用一次")
	plan.mods.sight = ""
	_check(rust.current == STORM and rust.model().bonus == 510, "不保留外部可改的方案引用")


func _catalog() -> void:
	for family in ["pistol", "carbine", "scatter"]:
		var s := Session.new(SEED)
		if family != "pistol":
			_check(_apply(s, _plan(family)), "切换枪型 " + family)
		var blocked := []
		if family == "carbine":
			blocked = ["B-001","BG-001","DS-001"]
		elif family == "scatter":
			blocked = ["D-001","DG-001","BS-001"]
		var snapshot := s.dump_state()
		for row in s.book.offers():
			var fits: bool = not row.id in blocked
			_check(row.compatible == fits and not row.fit_text.is_empty(), family + " 报价适配 " + row.id)
			if not fits:
				_check(not s.transact("buy", row.id).ok and not s.transact("bid", row.id + "|1").ok, "不兼容不可采购或议价")
				_check(not s.transact("test", row.id).ok, "不兼容不可检测")
		_check(s.dump_state() == snapshot and _reload(s), "拒绝操作不扣费、不消耗次数")
		_check(s.transact("buy","A-001").ok and s.selected().compatible, "原厂批次在各枪型通用")


func _inventory() -> void:
	var s := Session.new(SEED)
	for id in ["B-001","BG-001","DS-001"]:
		_check(s.transact("buy", id).ok, "购入批次 " + id)
	s.record_progress(9)
	var cash := s.book.balance
	_check(_apply(s, PATROL) and s.progress == 6, "换型保留共用装配步骤")
	_check(s.book.selected_id.is_empty() and s.book.stock().size() == 3 and s.book.studio.premium == 0, "不兼容的三件退回库存并撤销加付")
	for row in s.book.stock():
		_check(not row.compatible and not s.transact("select",row.id).ok and not s.transact("test",row.id).ok, "不兼容库存不能选用或检测 " + row.id)
	_check(not s.transact("fire","0,0").ok and not _deliver(s) and s.book.balance == cash and _reload(s), "卸下的批次不能继续试射和结算")
	_check(s.transact("recycle","BG-001").ok and s.book.balance > cash, "闲置不兼容件可回收")
	_check(_apply(s, STORM) and s.transact("select","DS-001").ok and s.transact("select","B-001").ok, "换回适配枪型后手动选回库存")
	_check(s.book.studio.premium == 390 and s.book.stock().size() == 2 and _reload(s), "恢复实际批次对应的升级加付")
	s.record_progress(9)
	_check(_shoot(s) and s.transact("diagnose","magazine").ok and s.transact("repair").ok, "改装品按实装批次维修")
	_check(s.progress == 8 and not s.transact("repair").ok and s.book.summary().repairs == 65 and _reload(s), "维修不可重复扣费")
	s.record_progress(9)
	_check(_shoot(s) and _deliver(s) and s.book.summary().mods == 287 and _reload(s), "修理后保留改装和重测奖励")


func _credit() -> void:
	var s := Session.new(SEED)
	_check(s.transact("buy","D-001").ok and not s.book.can_credit(), "合格库存禁止重复赊领")
	_check(_apply(s, STORM) and s.book.can_credit(), "不适配的合格库存不阻塞赊领")
	_check(s.transact("credit").ok and _apply(s, PATROL) and s.selected().id == "C-001" and _reload(s), "赊领件随换型保留")
	_check(not s.transact("select","D-001").ok and not s.transact("credit").ok, "已赊领后不可替换或再领")
	s.record_progress(9)
	_check(_deliver(s) and s.book.summary().purchases == 1310 and s.book.stock().size() == 1 and _reload(s), "换型后赊款只还一次")


func _trial() -> void:
	# 同一组靶点，第二发相对圆心距离约为 19.92。仅基础雷雨的红区较小。
	for family in ["pistol","carbine","scatter"]:
		var s := Session.new(SEED)
		if family != "pistol":
			_apply(s, _plan(family))
		s.transact("buy","A-001")
		s.record_progress(9)
		var expected := 40 if family == "scatter" else 60
		_check(_shoot(s, "12,0") and s.book.trial.bonus == expected and _reload(s), "红区随枪型改变 " + family)
	var run := Session.new(SEED)
	run.transact("buy","A-001")
	run.record_progress(9)
	_check(_shoot(run) and _apply(run, _plan("pistol","","","star")), "验收通过后更改徽记")
	_check(run.book.trial.bonus == 60 and run.progress == 9 and _reload(run), "仅换徽记保留证书")
	_check(_apply(run, _plan("pistol","dot")) and run.progress == 9 and run.book.trial.required, "更改镜标需复测")
	_check(run.book.trial.shots.is_empty() and not _deliver(run) and _reload(run), "旧靶纸和奖励作废")
	_check(_shoot(run) and _apply(run, _plan("pistol","dot","stripe")) and run.book.trial.required, "改外壳需复测")
	_check(_shoot(run) and _apply(run, STORM) and run.progress == 6 and run.book.trial.required, "换枪型需重装复测")
	run.record_progress(9)
	_check(_shoot(run, "12,0") and run.book.trial.bonus == 60 and _deliver(run), "配件扩大红区后重新计奖")
	_check(run.book.summary().range_bonus == 60 and _reload(run), "多次复测只结一次奖励")


func _history() -> void:
	var s := Session.new(SEED)
	_check(not s.transact("modify","{").ok and not s.transact("modify","null").ok, "非法输入不建配方")
	_check(_apply(s, PATROL) and _apply(s, STORM) and _reload(s), "多种配方可同时记忆")
	var exposed := s.build_model()
	exposed.plans.carbine.mods.emblem = ""
	exposed.mods.sight = ""
	_check(s.build_model().plans.carbine == PATROL and s.book.build.current == STORM, "面板操作不污染已存配方")
	var fresh := s.dump_state()
	var forged := fresh.duplicate(true)
	forged.workshop.build.family = "pistol"
	_check(not s.restore(forged) and s.dump_state() == fresh, "拒绝实物和历史不符的枪型")
	forged = fresh.duplicate(true)
	forged.book.events[0][1].mods.shell = "coil"
	_check(not s.restore(forged) and s.dump_state() == fresh, "重放时拒绝超限的旧配方")
	forged = fresh.duplicate(true)
	forged.book.events.append(["buy","D-001"])
	_check(not s.restore(forged) and s.dump_state() == fresh, "重放时拒绝不兼容采购")
	_check(_apply(s, Mods.DEFAULT) and s.order.reward == 900 and s.book.build.fee == 0, "撤回原样不收取工费")
	_check(s.book.ledger().is_empty() and s.book.balance == 1200 and _reload(s), "改装选择不提前影响账单")


func _prior_version() -> void:
	var store = preload("res://sim/shift_save.gd").new("res://tests/fixtures/shift-v5.json")
	var s := Session.new(SEED)
	var saved: Array = store.load_candidates()
	_check(saved.size() == 1 and s.restore(saved[0]) and _reload(s), "读取前一版本的在途试射")
	_check(s.book.trial.shots.size() == 1 and s.book.balance == 795 and s.book.studio.design.title == "末班车", "维修、试射和定制均保留")
	_check(s.book.build.current == Mods.DEFAULT and s.transact("fire","0,0").ok and s.transact("fire","0,0").ok and _reload(s), "原型保留旧靶纸")
	_check(_apply(s, STORM) and s.progress == 6 and s.book.trial.required and _reload(s), "旧存档改换枪型须装配和复测")
	s.record_progress(9)
	_check(_shoot(s) and _deliver(s) and s.book.balance == 2058 and _reload(s), "升级后可交单且不重复收取维修费用")


func _warranty() -> void:
	var s := Session.new(SEED)
	_check(s.transact("bid","A-001|590").ok and s.transact("buy","A-001").ok, "议价后按成交价采购")
	_check(_apply(s,PATROL) and _apply(s,STORM) and not _apply(s,STORM), "替换配方后不可重复提交")
	_check(s.transact("bid","client|950").ok and s.order.reward == 1460, "改装加付与客户议价独立")
	var design := {"color":"#ef602c","title":"回信","engraving":"出发"}
	_check(s.transact("finish_apply",JSON.stringify(design)).ok and s.order.reward == 1600, "保留定制与偏好款")
	s.record_progress(9)
	_check(_shoot(s) and s.order.reward == 1660 and s.book.balance == 610, "交付前仅扣采购款")
	_check(not s.approve(s.order.id,"A-001",1600).ok and _deliver(s), "拒绝旧报价，按最终成交单结算")
	var bill := s.book.summary()
	_check(bill.mods == 287 and bill.mod_bonus == 510 and bill.income == 1090 and bill.range_bonus == 60, "改装款、工费与其他收支分别列账")
	_check(s.book.balance == 1923 and bill.net == 723 and _reload(s), "只收最后一份改装费")
	_check(not _deliver(s) and not _apply(s,PATROL) and s.book.balance == 1923, "交付后不能刷收入或改配方")
	_check(s.transact("choose","file").ok and s.transact("next").ok, "切入下一张工单")
	_check(s.book.build.current == Mods.DEFAULT and s.build_model().plans.scatter == STORM and _reload(s), "跨单记住配方，未自动扣款")
	for day in [2,3]:
		s.transact("buy", "A-%03d" % day)
		s.record_progress(9)
		_check(_deliver(s), "常规客户直接交付 %d" % day)
		if day == 3:
			s.transact("choose","bond")
		s.transact("next")
	_check(s.book.build.locked and s.book.build.current == STORM and s.book.studio.design == design, "返修保留原枪型、配件和刻字")
	_check(not _apply(s, PATROL) and s.book.build.fee == 0 and s.book.build.bonus == 0 and _reload(s), "原件不重复计价，保修不可更换枪型")
	_check(_shoot(s) and s.transact("diagnose","magazine").ok and s.transact("repair").ok, "返修原件免费检查")
	_check(not s.transact("repair").ok and s.book.summary().repairs == 0 and _reload(s), "不可重复保修")
	s.record_progress(9)
	_check(_shoot(s) and _deliver(s) and s.book.summary().mods == 0 and s.book.summary().mod_bonus == 0 and _reload(s), "返修复测后原方案无重复费用或奖励")
