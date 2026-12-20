extends RefCounted
## 工坊交易簿。报价、库存按批号互斥，账单按现金实际发生的委托归集。

const Catalog := preload("res://sim/part_catalog.gd")
const RULES := "res://data/trade.json"

var _rules: Dictionary
var _book: Dictionary

var balance: int:
	get: return _book.balance
var round_no: int:
	get: return _book.round_no
var selected_id: String:
	get: return _book.selected_id
var consumed_id: String:
	get: return _book.consumed_id
var credit_price: int:
	get: return _book.prices.standard
var demand: Dictionary:
	get: return _book.demand.duplicate()
var needs_service: bool:
	get: return _book.needs_service
var settled: bool:
	get: return _book.settled


func _init(quote: Dictionary = {}) -> void:
	_rules = Catalog.read_map(RULES)
	_book = {"balance": 0, "round_no": 1, "selected_id": "", "consumed_id": "", "settled": false,
			"offers": {}, "stock": {}, "ledger": [], "events": [],
			"totals": {"opening": 0, "purchases": 0, "fees": 0, "recycled": 0, "income": 0}}
	if not valid_rules(_rules):
		_rules = {}
		push_error("采购数据无效")
		return
	_book.balance = int(_rules.opening)
	_open_order(quote)


func _open_order(quote: Dictionary = {}, returned_id := "") -> void:
	# 开单时锁价。旧库存保持当初的买价、回收价和检测报价。
	_book.demand = {"standard": 0, "market": 0}
	_book.returned_id = returned_id
	_book.needs_service = not returned_id.is_empty()
	_book.settled = false
	_book.consumed_id = ""
	_book.ledger.clear()
	_book.totals = {"opening": balance, "purchases": 0, "fees": 0, "recycled": 0, "income": 0}
	_book.offers.clear()
	var lots: Array = _rules.market.lots
	var market: Dictionary = lots[int(quote.get("lot", (round_no - 1) % lots.size()))]
	_book.prices = {"standard": int(quote.get("standard", _rules.standard.price)),
		"market": int(quote.get("market", market.price)), "fee": int(quote.get("fee", _rules.market.fee)),
		"salvage": int(quote.get("salvage", _rules.salvage))}
	var standard := _row("standard", "A", _rules.standard)
	var bargain := _row("market", "B", market)
	_book.offers[standard.id] = standard
	_book.offers[bargain.id] = bargain
	if needs_service:
		var old := standard.duplicate()
		old.merge({"id": returned_id, "source": "returned", "name": "返修原件", "price": 0,
				"clue": "随原工单回店，只限本次返修。", "salvage": 0}, true)
		_book.stock[returned_id] = old
		_book.selected_id = returned_id


func _row(source: String, prefix: String, lot: Dictionary) -> Dictionary:
	return {
		"id": "%s-%03d" % [prefix, round_no], "source": source, "name": _rules[source].name,
		"price": _book.prices.market if source == "market" else credit_price, "clue": lot.clue,
		"fee": _book.prices.fee if source == "market" else 0,
		"quality": "unknown" if source == "market" else "pass",
		"salvage": 0 if source == "credit" else _book.prices.salvage,
		"credit": source == "credit", "_good": lot.good if source == "market" else true,
	}


func offers() -> Array:
	return _visible(_book.offers)


func stock() -> Array:
	return _visible(_book.stock)


func _visible(rows: Dictionary) -> Array:
	var result := rows.values().duplicate(true)
	for row in result:
		row.erase("_good")
	return result


func buy(id: String) -> Dictionary:
	if settled or not _book.offers.has(id):
		return _deny("当前没有这份报价")
	if _on_credit():
		return _deny("请先交付赊领件")
	var row: Dictionary = _book.offers[id]
	if balance < row.price:
		return _deny("余额不足，无法采购")
	_book.offers.erase(id)
	_book.demand[row.source] += 1
	_book.stock[id] = row
	_book.selected_id = id
	_post("purchases", "采购 " + id, -row.price)
	return _record(["buy", id], "已购入并选用 " + id)


func test_lot(id: String) -> Dictionary:
	if settled or not (_book.offers.has(id) or _book.stock.has(id)):
		return _deny("当前没有这个批次")
	var row: Dictionary = _book.offers.get(id, _book.stock.get(id))
	if row.quality != "unknown":
		return _deny("已有检测结果，无需重复付费")
	if balance < row.fee:
		return _deny("余额不足，无法检测")
	_post("fees", "检测 " + id, -row.fee)
	row.quality = "pass" if row._good else "fail"
	return _record(["test", id], id + (" 检测合格" if row._good else " 检测不合格"))


func select_lot(id: String) -> Dictionary:
	if settled or not _book.stock.has(id):
		return _deny("当前没有这件库存")
	if id == selected_id:
		return _deny("已选用该批次")
	if _on_credit():
		return _deny("本单必须交付赊领件")
	_book.selected_id = id
	return _record(["select", id], "已选用 " + id)


func recycle(id: String) -> Dictionary:
	if settled or not _book.stock.has(id):
		return _deny("当前没有这件库存")
	var row: Dictionary = _book.stock[id]
	if row.credit:
		return _deny("赊领件不可回收")
	if row.source == "returned":
		return _deny("返修件属于客户，不可回收")
	# 原厂报价只有一份，不能卖掉最后的保底件后又因现金太多而无法赊领。
	if not _book.offers.has("A-%03d" % round_no) and not _has_certified_except(id):
		if balance + row.salvage >= credit_price:
			return _deny("本单原厂件已售罄，需保留可交付的库存")
	_book.stock.erase(id)
	if selected_id == id:
		_book.selected_id = ""
	_post("recycled", "回收 " + id, row.salvage)
	return _record(["recycle", id], "已回收 " + id)


func _has_certified_except(excluded: String) -> bool:
	for row in _book.stock.values():
		if row.id != excluded and row.quality == "pass":
			return true
	return false


func _on_credit() -> bool:
	return _book.stock.has(selected_id) and _book.stock[selected_id].credit


func can_credit() -> bool:
	return not settled and not _rules.is_empty() and balance < credit_price and not _has_certified_except("")


func take_credit() -> Dictionary:
	if not can_credit():
		return _deny("余额不足以购买原厂件且没有已知合格库存时可赊领")
	var row := _row("credit", "C", _rules.credit)
	_book.demand.standard += 1
	_book.stock[row.id] = row
	_book.selected_id = row.id
	return _record(["credit"], "已领 " + row.id + "，交付时扣款")


func selected_good() -> bool:
	return _book.stock.has(selected_id) and _book.stock[selected_id]._good


func service_return() -> bool:
	if settled or not needs_service:
		return false
	_book.needs_service = false
	_book.events.append(["service", _book.returned_id])
	return true


func settle(order_no: int, reward: int) -> Dictionary:
	if settled or order_no != round_no or reward <= 0 or not _money(reward) or not _money(balance + reward):
		return _deny("委托已结算或单据无效")
	if not _book.stock.has(selected_id):
		return _deny("请先选用一件库存")
	if needs_service:
		return _deny("返修件尚未拆检，请先拆下末件")
	var row: Dictionary = _book.stock[selected_id]
	if not row._good:
		if row.quality == "unknown":
			row.quality = "fail"
			_book.events.append(["reject", selected_id])
		return _deny(row.id + " 未通过验收，请更换批次")
	if row.credit:
		if balance + reward < row.price:
			return _deny("报酬不足以结清赊款")
		_post("purchases", "结清赊领 " + row.id, -row.price)
	_post("income", "委托报酬", reward)
	_book.consumed_id = selected_id
	_book.stock.erase(selected_id)
	# 换上新件时也必须把旧件一并归还客户。
	_book.stock.erase(_book.returned_id)
	_book.selected_id = ""
	_book.settled = true
	return _record(["settle", order_no, reward], "已收款 %d 信用点" % reward)


func next_order(quote: Dictionary = {}, returned_id := "") -> Dictionary:
	if not settled:
		return _deny("请先完成当前委托")
	_book.round_no += 1
	_open_order(quote, returned_id)
	return _record(["next"], "已接第 %d 单" % round_no)


func summary() -> Dictionary:
	var result: Dictionary = _book.totals.duplicate()
	result["net"] = balance - result.opening
	result["closing"] = balance
	return result


func ledger() -> Array:
	return _book.ledger.duplicate(true)


func _post(category: String, label: String, delta: int) -> void:
	_book.balance += delta
	_book.totals[category] += absi(delta)
	_book.ledger.append({"label": label, "delta": delta})


func _record(event: Array, message: String) -> Dictionary:
	_book.events.append(event)
	return {"ok": true, "message": message}


func _deny(message: String) -> Dictionary:
	return {"ok": false, "message": message}


## 存档只保留操作与校验字段，库存、质量及收支全部由规则重新推导。
func dump_state() -> Dictionary:
	return {"version": _rules.get("version", 0), "balance": balance, "round_no": round_no,
			"selected_id": selected_id, "settled": settled, "events": _book.events.duplicate(true)}


func restore(data: Dictionary, reward_for_order: Callable = Callable()) -> bool:
	if _rules.is_empty() or data.size() != 6 or not data.get("events") is Array:
		return false
	if not _money(data.get("version")) or data.version != _rules.version:
		return false
	if not _money(data.get("balance")) or not _money(data.get("round_no")):
		return false
	if not data.get("selected_id") is String or not data.get("settled") is bool:
		return false
	# 在独立账簿中重放，任一步不合法都不影响正在玩的班次。
	var candidate = get_script().new()
	for event in data.events:
		if not event is Array or not candidate.replay_entry(event):
			return false
		if event[0] == "settle" and reward_for_order.is_valid():
			if event[2] != reward_for_order.call(candidate.round_no):
				return false
	if not candidate.matches(data):
		return false
	_book = candidate._book
	return true


func matches(data: Dictionary) -> bool:
	return _money(data.get("version")) and data.version == _rules.version \
		and _money(data.get("round_no")) and round_no == data.round_no \
		and _money(data.get("balance")) and balance == data.balance \
		and data.get("selected_id") is String and data.selected_id == selected_id \
		and data.get("settled") is bool and data.settled == settled


func replay_entry(event: Array) -> bool:
	if event.is_empty() or not event[0] is String:
		return false
	match event[0]:
		"next": return event.size() == 1 and next_order().ok
		"credit": return event.size() == 1 and take_credit().ok
		"settle":
			if event.size() != 3 or not _money(event[1]) or not _money(event[2]):
				return false
			return settle(int(event[1]), int(event[2])).ok
	if event.size() != 2 or not event[1] is String:
		return false
	var id: String = event[1]
	match event[0]:
		"service": return id == _book.returned_id and service_return()
		"buy": return buy(id).ok
		"test": return test_lot(id).ok
		"select": return select_lot(id).ok
		"recycle": return recycle(id).ok
		"reject":
			if id != selected_id or not _book.stock.has(id) or selected_good() or _book.stock[id].quality != "unknown":
				return false
			_book.stock[id].quality = "fail"
			_book.events.append(["reject", id])
			return true
	return false


## 兼容 JSON 读入的浮点整数，限制在可无损往返的整数范围内。
static func _money(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(value) and value >= 0 and value <= 9007199254740991 and value == int(value)


static func _text(value: Variant) -> bool:
	return value is String and not value.strip_edges().is_empty()


static func valid_rules(rules: Dictionary) -> bool:
	for key in ["version", "opening", "salvage"]:
		if not _money(rules.get(key)):
			return false
	if rules.version < 1 or rules.salvage < 1:
		return false
	for key in ["standard", "market", "credit"]:
		if not rules.get(key) is Dictionary or not _text(rules[key].get("name")):
			return false
	if not _text(rules.standard.get("clue")) or not _text(rules.credit.get("clue")):
		return false
	if not _money(rules.standard.get("price")) or not _money(rules.market.get("fee")) or rules.market.fee < 1:
		return false
	if not rules.market.get("lots") is Array or rules.market.lots.is_empty():
		return false
	for lot in rules.market.lots:
		if not lot is Dictionary or not _text(lot.get("clue")) or not lot.get("good") is bool:
			return false
		if not _money(lot.get("price")) or lot.price <= rules.salvage or lot.price + rules.market.fee >= rules.standard.price:
			return false
	return true
