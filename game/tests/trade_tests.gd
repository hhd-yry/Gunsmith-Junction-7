extends SceneTree
## godot --headless --path game --script res://tests/trade_tests.gd

const Book := preload("res://sim/trade_book.gd")
const Catalog := preload("res://sim/part_catalog.gd")

var _count := 0
var _failed := 0


func _initialize() -> void:
	_test_rules()
	_test_quotes()
	_test_rework()
	_test_credit()
	_test_save()
	_test_ten_orders()
	print("交易簿测试 %d 项，失败 %d 项" % [_count, _failed])
	quit(0 if _failed == 0 else 1)


func _test_rules() -> void:
	var rules := Catalog.read_map(Book.RULES)
	_check("原始价格表", Book.valid_rules(rules))
	for patch in [{"opening": -1}, {"opening": true}, {"version": 0}, {"credit": {}},
			{"salvage": 310}, {"salvage": INF}, {"standard": {"price": "620"}}]:
		_check("拒绝错误价格表 " + str(patch), not Book.valid_rules(rules.merged(patch, true)))
	for patch in [{"good": "false"}, {"clue": " "}, {"price": 339.5}, {"price": 600}]:
		var malformed := rules.duplicate(true)
		malformed.market.lots[0].merge(patch, true)
		_check("拒绝错误批次 " + str(patch), not Book.valid_rules(malformed))
	rules.market.lots.clear()
	_check("批次不能为空", not Book.valid_rules(rules))


func _test_quotes() -> void:
	var book := Book.new()
	var rows := book.offers()
	_check("第一单初始状态", book.round_no == 1 and book.balance == 1200 and not book.settled
			and book.stock().is_empty() and book.selected_id.is_empty() and rows.size() == 2)
	_check("认证件公开结果", rows[0].id == "A-001" and rows[0].quality == "pass" and rows[0].fee == 0)
	_check("未检散货只显示线索", rows[1].id == "B-001" and rows[1].quality == "unknown"
			and not rows[1].clue.is_empty() and not rows[1].has("_good"))
	rows[1].quality = "pass"
	rows[1].price = 0
	_check("报价副本与内部隔离", book.offers()[1].quality == "unknown" and book.offers()[1].price == 340)
	_check("无货不可结算或跳单", not book.settle(1, 900).ok and not book.next_order().ok)
	_check("拒绝未知批次", not book.buy("X").ok and not book.test_lot("X").ok and not book.recycle("X").ok)
	_check("认证件不重复检测", not book.test_lot("A-001").ok and book.balance == 1200)
	_check("购买前可付费检测", book.test_lot("B-001").ok and book.balance == 1140 and book.offers()[1].quality == "fail")
	_check("买入立即扣款并沿用检测结果", book.buy("B-001").ok and book.selected_id == "B-001"
			and book.balance == 800 and book.stock()[0].quality == "fail")
	_check("买后不可重复付费或复制", not book.test_lot("B-001").ok and not book.buy("B-001").ok
			and book.balance == 800 and book.stock().size() == 1)
	_check("回收清空选用", book.recycle("B-001").ok and book.selected_id == "" and book.balance == 920)
	_check("已回收件不可再用", not book.recycle("B-001").ok and not book.buy("B-001").ok
			and not book.select_lot("B-001").ok and book.balance == 920)
	_check("收支未交付也计账", book.summary() == {"opening": 1200, "purchases": 340,
			"fees": 60, "recycled": 120, "income": 0, "net": -280, "closing": 920})
	_check("回收后可继续交付", book.buy("A-001").ok and book.settle(1, 900).ok and book.balance == 1200)
	_check("本单账目相符", _balanced(book))


func _test_rework() -> void:
	var book := Book.new()
	_check("未经检测可买入", book.buy("B-001").ok and book.stock()[0].quality == "unknown")
	_check("拒收揭示次品，未扣额外费用", not book.settle(1, 900).ok and book.stock()[0].quality == "fail"
			and not book.settled and book.balance == 860 and book.ledger().size() == 1)
	var before := book.dump_state()
	_check("反复交次品不会再次入账", not book.settle(1, 900).ok and book.dump_state() == before)
	_check("恢复拒收记录", _roundtrip(book))
	_check("返工可改选，次品仍可选用", book.buy("A-001").ok and book.select_lot("B-001").ok
			and not book.selected_good() and book.select_lot("A-001").ok and book.selected_good())
	_check("拒绝错单和坏报酬", not book.settle(2, 900).ok and not book.settle(1, 0).ok and book.balance == 240)
	_check("结算只消耗所选件", book.settle(1, 900).ok and book.stock().size() == 1
			and book.stock()[0].id == "B-001" and book.consumed_id == "A-001" and book.selected_id == "" and book.balance == 1140)
	var paid := book.dump_state()
	_check("结算锁定账簿", not book.settle(1, 900).ok and not book.recycle("B-001").ok
			and not book.select_lot("B-001").ok and book.dump_state() == paid and _roundtrip(book))
	_check("跨单保留库存和余额", book.next_order().ok and book.round_no == 2 and book.balance == 1140
			and book.stock()[0].quality == "fail" and book.consumed_id == "" and book.ledger().is_empty() and book.summary().net == 0)
	_check("上一单剩货可回收", book.recycle("B-001").ok and book.summary().recycled == 120)
	_check("第二单散货买后检测合格", book.buy("B-002").ok and book.test_lot("B-002").ok
			and book.stock()[0].quality == "pass" and book.summary().fees == 60)
	_check("隔单提交旧单号无效", not book.settle(1, 900).ok and book.settle(2, 900).ok and _balanced(book))


func _test_credit() -> void:
	var book := Book.new()
	_check("余额充足不赊领", not book.can_credit() and not book.take_credit().ok)
	_check("余额低但有认证件不赊领", book.buy("A-001").ok and not book.can_credit())
	_check("不能因回收最后保底件而卡单", not book.recycle("A-001").ok and book.balance == 580)
	_check("有其他库存可进下一单", book.buy("B-001").ok and book.test_lot("B-001").ok
			and book.select_lot("A-001").ok and book.settle(1, 900).ok and book.next_order().ok)
	_check("账面未知的好件不泄露质量", book.buy("B-002").ok and book.buy("A-002").ok
			and book.recycle("A-002").ok and book.balance == 260 and book.can_credit())
	_check("赊领无前置扣款", book.take_credit().ok and book.balance == 260 and book.selected_id == "C-002")
	_check("无法回收或重复赊领", not book.recycle("C-002").ok and not book.can_credit() and not book.take_credit().ok)
	_check("赊领后检测仍要付费", book.test_lot("B-002").ok and book.stock()[1].quality == "pass" and book.balance == 200)
	_check("检测合格也不能逃单", not book.select_lot("B-002").ok and book.selected_id == "C-002" and _roundtrip(book))
	_check("不足以清账时不透支", not book.settle(2, 100).ok and book.balance == 200 and not book.settled)
	_check("随交付结清一次", book.settle(2, 900).ok and not book.settle(2, 900).ok
			and book.balance == 480 and book.summary().purchases == 1560 and _balanced(book))
	_check("下一单不能透支购买", book.next_order().ok and not book.buy("A-003").ok and book.balance == 480)
	_check("保留上单检测结果与货款", not book.test_lot("B-002").ok and not book.can_credit()
			and book.select_lot("B-002").ok and book.settle(3, 900).ok and book.summary().net == 900)
	_check("跨单赊领和库存均可恢复", _roundtrip(book))


func _test_save() -> void:
	var book := Book.new()
	book.buy("A-001")
	var before := book.dump_state()
	var copy := book.dump_state()
	copy.events[0][1] = "X"
	book.stock()[0].quality = "fail"
	book.ledger()[0].delta = 0
	_check("存档、库存、流水均为独立副本", book.dump_state() == before and book.stock()[0].quality == "pass" and _balanced(book))
	for patch in [
		{"version": 0}, {"extra": 1}, {"balance": 999}, {"balance": true}, {"round_no": 1.5},
		{"selected_id": "B-001"}, {"settled": 1}, {"events": "buy"}, {"events": [null]}, {"events": [[]]},
		{"events": [[0]]}, {"events": [["next"]]}, {"events": [["buy", 1]]}, {"events": [["unknown", "A-001"]]},
		{"events": [["buy", "A-001"], ["buy", "A-001"]]}, {"events": [["buy", "A-001"], ["reject", "A-001"]]},
		{"events": [["buy", "A-001"], ["settle", 1, "900"]]},
	]:
		_check("坏档不污染当前账簿 " + str(patch), not book.restore(before.merged(patch, true)) and book.dump_state() == before)
	_check("同一存档反复载入不重复扣款", book.restore(before) and book.restore(before) and book.balance == 580 and _balanced(book))


func _test_ten_orders() -> void:
	var careful := Book.new()
	var blind := Book.new()
	var jobs: Array = Catalog.read_map("res://data/orders/workshop.json").get("jobs", [])
	if jobs.is_empty():
		_check("缺少轮换委托", false)
		return
	for i in range(1, 11):
		var reward := int(jobs[(i - 1) % jobs.size()].reward)
		var market := "B-%03d" % i
		var standard := "A-%03d" % i
		var ok: bool = careful.test_lot(market).ok and blind.buy(market).ok
		var good: bool = careful.offers()[1].quality == "pass"
		ok = ok and careful.buy(market if good else standard).ok
		if not good:
			ok = ok and not blind.settle(i, reward).ok and blind.recycle(market).ok and blind.buy(standard).ok
		ok = ok and careful.settle(i, reward).ok and blind.settle(i, reward).ok
		_check("连续委托第 %d 单" % i, ok and _balanced(careful) and _balanced(blind))
		if i < 10:
			careful.next_order()
			blind.next_order()
	_check("同一批次序列下先检提高结余", careful.balance > blind.balance)
	_check("十单账簿可恢复", _roundtrip(careful) and _roundtrip(blind))
	print("十单后余额  先检 %d  盲买并回收次品 %d" % [careful.balance, blind.balance])


func _balanced(book: Book) -> bool:
	var bill := book.summary()
	var net := 0
	for row in book.ledger():
		net += row.delta
	return net == bill.net and bill.opening + net == book.balance and bill.closing == book.balance \
			and bill.income + bill.recycled - bill.purchases - bill.fees == net


func _roundtrip(book: Book) -> bool:
	var restored := Book.new()
	var parsed = JSON.parse_string(JSON.stringify(book.dump_state()))
	return restored.restore(parsed) and restored.dump_state() == book.dump_state() \
			and restored.ledger() == book.ledger() and restored.summary() == book.summary() \
			and restored.offers() == book.offers() and restored.stock() == book.stock() \
			and restored.consumed_id == book.consumed_id


func _check(label: String, ok: bool) -> void:
	_count += 1
	if not ok:
		_failed += 1
		print("FAIL  " + label)
