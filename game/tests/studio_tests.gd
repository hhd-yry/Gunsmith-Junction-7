extends SceneTree
## 库存、批号、附加条款和旧档兼容，均使用内存会话或独立测试数据。
const Session := preload("res://sim/workshop_session.gd")
const Storage := preload("res://sim/shift_save.gd")
const Catalog := preload("res://sim/part_catalog.gd")
const Finishes := preload("res://sim/finish_rules.gd")
const DESIGN := {"color": "#ef602c", "title": "回声 07", "engraving": "记得回家"}
var checks := 0
var failures := 0


func _initialize() -> void:
	_designs()
	_prices()
	_upgrades()
	_credit()
	_legacy()
	print("定制与交易联调测试 %d 项，失败 %d 项" % [checks, failures])
	quit(1 if failures else 0)


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL  ", label)


func _reload(s: Session) -> bool:
	var clone := Session.new(9)
	return clone.restore(JSON.parse_string(JSON.stringify(s.dump_state()))) and clone.panel_data() == s.panel_data()


func _submit(s: Session) -> bool:
	var ids := s.book.fitted()
	var mounted := {}
	for key in ["grip", "slide"]:
		mounted[key] = "kit01/" + key if ids[key].is_empty() else ids[key]
	s.record_progress(9)
	return s.approve(s.order.id, ids.magazine, s.order.reward, mounted).ok


func _designs() -> void:
	var s := Session.new(189)
	var blank := Finishes.BLANK
	var rules := Finishes.new()
	_check(rules.valid(DESIGN) and rules.valid(blank), "支持中英文字与空白来件")
	for patch in [{"title":"123456789"}, {"engraving":"1234567890123"}, {"title": "a\nb"},
			{"color":"#badbad"}, {"title":null}, {"engraving":" 未去空格"}, {"bonus":9000}]:
		var invalid := DESIGN.merged(patch, true)
		_check(not s.transact("finish_apply", JSON.stringify(invalid)).ok and s.order.reward == 900, "拒绝不合法方案")
	_check(not s.transact("finish_apply", "{").ok, "无效文本不影响存档")
	_check(rules.estimate(DESIGN, blank, "rust").bonus == 140, "锈市偏好亮色")
	_check(rules.estimate(DESIGN, blank, "iron").bonus == 60, "非偏好涂装不加色彩奖励")
	_check(rules.estimate(DESIGN.merged({"color":"#315d88"}, true), blank, "iron").bonus == 140, "铁垒偏好")
	_check(rules.estimate(DESIGN.merged({"color":""}, true), blank, "abbey").bonus == 140, "修道院偏好原色刻字")
	_check(rules.estimate(blank, blank, "abbey").bonus == 0, "默认原色不白送奖励")
	_check(s.transact("finish_apply", JSON.stringify(DESIGN)).ok and s.order.reward == 1040, "工艺报价")
	_check(not s.transact("finish_apply", JSON.stringify(DESIGN)).ok and s.book.balance == 1200, "重复应用不计费")
	_check(s.transact("finish_apply", JSON.stringify(blank)).ok and s.order.reward == 900 and _reload(s), "恢复原样撤销工费和加付")
	s.transact("finish_apply", JSON.stringify(DESIGN))
	s.transact("buy","B-001")
	_check(not _submit(s) and s.book.summary().finish == 0 and s.book.balance == 860, "拒收不扣工费")
	s.transact("buy","A-001")
	_check(_submit(s) and s.book.balance == 1220 and s.book.summary().finish == 60, "补交只收一次")
	_check(not s.transact("finish_apply", JSON.stringify(blank)).ok and not s.transact("bid","client|999").ok, "交付封存")
	_check(_reload(s), "恢复定制品收据")
	var changed := s.dump_state()
	changed.workshop.design.title = "被替换"
	_check(not Session.new().restore(changed), "识别实物信息不一致")


func _prices() -> void:
	var s := Session.new(189)
	for raw in ["client|0", "A-001|", "B-001|20.1", "client|10000", "fake|10", "client|900|800"]:
		_check(not s.transact("bid", raw).ok, "无效出价不应成交")
	_check(s.book.ledger().is_empty() and s.book.studio.term.is_empty(), "无效操作未入账")
	for i in 3:
		_check(s.transact("bid", "A-001|1").ok and _reload(s), "激进报价消耗并保存次数")
	var locked: int = s.book.offers()[0].price
	_check(not s.transact("bid", "A-001|600").ok and s.book.offers()[0].price == locked, "三轮封盘")
	_check(s.transact("bid","client|950").ok and s.order.reward == 950, "客户与采购独立计次")
	_check(s.transact("buy","A-001").ok and s.book.balance == 1200-locked, "锁价扣款")
	_check(not s.transact("bid","A-001|570").ok and _submit(s) and _reload(s), "已购买不可事后改价")
	_check(s.book.balance == 1200-locked+950 and s.book.summary().income == 950, "实收与成交价一致")
	var invalid := s.dump_state()
	invalid.book.events[0][2] = -1
	_check(not Session.new().restore(invalid), "拒绝非法历史出价")


func _upgrades() -> void:
	var s := Session.new(189)
	s.transact("buy","A-001")
	s.record_progress(9)
	_check(s.transact("buy","AS-001").ok and s.progress == 7, "换套筒保留前七件")
	_check(s.transact("buy","AG-001").ok and s.progress == 6, "换握把保留前六件")
	s.record_progress(9)
	_check(not s.approve(s.order.id, "A-001", s.order.reward, {"grip":"AG-001","slide":"DS-001"}).ok and not s.book.settled, "错用批次不得交付")
	_check(s.transact("unselect","AS-001").ok and s.order.reward == 1090 and s.progress == 7, "换回客户套筒只撤销套筒附加款")
	_check(_submit(s) and s.book.stock().size() == 1 and s.book.stock()[0].id == "AS-001", "只消耗实装的两件")
	s.transact("choose","file")
	s.transact("next")
	s.transact("select","AS-001")
	_check(s.progress == 7 and s.book.studio.premium == 300 and _reload(s), "旧货跨日选装有加付")
	s.transact("buy","A-002")
	_check(s.transact("buy","BG-002").ok, "购买未知握把")
	var available := s.book.balance
	_check(not _submit(s) and not s.book.settled and s.book.balance == available, "选装件有问题时整单拒收")
	_check(s.book.delivery_quality() == "fail" and s.book.stock().size() == 3 and _reload(s), "拒收时三件都在，保留品质记录")
	_check(s.transact("unselect","BG-002").ok and _submit(s) and _reload(s), "换回客供握把可重新交付")
	_check(s.book.stock().size() == 1 and s.book.stock()[0].quality == "fail", "瑕疵件未被消耗")


func _credit() -> void:
	var s := Session.new(189)
	s.transact("buy","DG-001")
	s.transact("buy","DS-001")
	s.transact("buy","BG-001")
	_check(s.book.balance == 600 and s.book.can_credit(), "选装认证件不会阻止赊领弹匣")
	_check(s.transact("credit").ok and not s.transact("unselect","C-001").ok, "赊领件不可撤销")
	_check(s.transact("select","DG-001").ok and s.book.selected_id == "C-001", "赊领时可切换自有选装件")
	_check(_submit(s) and _reload(s) and s.book.balance == 600+900+255+390-620, "赊领扣款与升级件加付同时结算")


func _legacy() -> void:
	var old := Storage.new("res://tests/fixtures/shift-v3-reselect.json").load_candidates()
	var previous := Session.new()
	_check(old.size() == 1 and previous.restore(old[0]) and _reload(previous), "兼容第三阶段重选不合格弹匣的旧档")
	_check(previous.book.balance == 180 and previous.selected().quality == "fail" and not _submit(previous), "迁移不改变品控和余额")
	_check(previous.transact("select", "A-001").ok and not previous.transact("select", "B-001").ok, "新操作拦截不合格件")
	_check(_submit(previous) and _reload(previous), "更换合格件后可继续交付和存读")

	var store := Storage.new("res://tests/fixtures/shift-v3.json")
	var s := Session.new()
	var candidates := store.load_candidates()
	_check(candidates.size() == 1 and s.restore(candidates[0]), "读取第三阶段原始存档")
	_check(s.campaign.answers == ["file"] and s.progress == 5 and s.book.balance == 1040, "保留选择、进度和余额")
	_check(s.arrange(Catalog.load_kit().slots)[0].id == "grip" and s.selected().quality == "pass", "旧工单按原装配顺序继续")
	_check(s.book.offers().size() == 8 and _reload(s), "补齐七份报价后可再次存读")
	_check(s.transact("finish_apply",JSON.stringify(DESIGN)).ok and _submit(s) and s.transact("next").ok, "旧工单加入定制后可正常交付")
	_check(not s.legacy_layout and s.arrange(Catalog.load_kit().slots)[6].id == "grip" and _reload(s), "新工单切换到新版顺序")
