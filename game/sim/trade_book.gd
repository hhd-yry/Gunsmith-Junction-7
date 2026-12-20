extends RefCounted
## 工坊交易簿。报价、库存按批号互斥，账单按现金实际发生的委托归集。

const Catalog := preload("res://sim/part_catalog.gd")
const Mods := preload("res://sim/mod_catalog.gd")
var build: Mods
var plans := {}
const Proof := preload("res://sim/proof_run.gd")
var trial := Proof.new()
const Studio := preload("res://sim/studio.gd")
const Finishes := preload("res://sim/finish_rules.gd")
const RULES := "res://data/trade.json"

var _rules: Dictionary
var _book: Dictionary
var studio: Studio
var _optional := {"grip": "", "slide": ""}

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
	studio = null
	build = null
	trial = Proof.new()
	_optional = {"grip": "", "slide": ""}
	_book.issued = {}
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


func open_studio(quote: Dictionary, faction: String, rep: Dictionary, reward: int, returning: Dictionary) -> void:
	studio = Studio.new(round_no, returning.get("design", Finishes.BLANK), faction, rep, reward)
	build = Mods.new(faction, returning.get("build", Mods.DEFAULT), not _book.returned_id.is_empty())
	_book.totals.mods = 0
	_book.totals.mod_bonus = 0
	_book.totals.finish = 0
	_book.totals.repairs = 0
	_book.totals.range_bonus = 0
	for row in studio.rules.extra_offers(quote, round_no, rep):
		row.merge({"base": row.price, "deal": {}, "premium": studio.rules.premium(row.part, row.source)}, true)
		_book.offers[row.id] = row
	for part in _optional:
		var id: String = returning.get("slots", {}).get(part, "")
		if id.is_empty():
			continue
		var old: Dictionary = _book.stock[selected_id].duplicate(true)
		old.merge({"id": id, "part": part, "label": "握把" if part == "grip" else "套筒"}, true)
		_book.stock[id] = old
		_optional[part] = id


func _fits(row: Dictionary) -> bool:
	return build == null or build.fits(row, build.current.family)


func compatible_selection() -> bool:
	for id in fitted().values():
		if not id.is_empty() and (not _book.stock.has(id) or not _fits(_book.stock[id])):
			return false
	return true


func modify(plan: Variant) -> Dictionary:
	if settled or build == null:
		return _deny("本单不能改装")
	var prior := build.current
	var result := build.install(plan)
	if not result.ok:
		return result
	var removed := PackedStringArray()
	var selection := fitted()
	for part in selection:
		var id: String = selection[part]
		if not id.is_empty() and not _fits(_book.stock[id]):
			_choose(part, "")
			removed.append(id)
	if prior.family != build.current.family or prior.mods.sight != build.current.mods.sight or prior.mods.shell != build.current.mods.shell:
		trial.invalidate()
	if not removed.is_empty():
		result.message += " 不适配的 %s 已退回库存。" % "、".join(removed)
	plans[build.current.family] = build.current.duplicate(true)
	return _record(["modify", build.current.duplicate(true)], result.message)


func fitted() -> Dictionary:
	if settled:
		return _book.issued.duplicate()
	return {"magazine": selected_id, "grip": _optional.grip, "slide": _optional.slide}


func _choose(part: String, id: String) -> void:
	trial.invalidate()
	if part == "magazine":
		_book.selected_id = id
	else:
		_optional[part] = id
	if studio != null:
		studio.premium = 0
		for batch in fitted().values():
			if not batch.is_empty():
				studio.premium += int(_book.stock[batch].premium)


func bid(id: String, amount: int) -> Dictionary:
	if settled or studio == null or (_on_credit() and id != "client"):
		return _deny("本单当前不能议价")
	if _book.offers.has(id) and not _fits(_book.offers[id]):
		return _deny("这批货不适配当前枪型，按 M 查看改装方案")
	var result := studio.bid(id, amount, _book.offers)
	if result.ok:
		_record(["bid", id, amount], result.message)
	return result


func customize(value: Variant) -> Dictionary:
	if settled or studio == null or not studio.decorate(value):
		return _deny("方案未改变或文字无效")
	return _record(["finish", studio.design.duplicate()], "已应用到实物。交付成功时结算定制费用和加付金额。")


func unselect(id: String) -> Dictionary:
	if settled or id.is_empty() or not _book.stock.has(id) or not id in _optional.values():
		return _deny("该件不能切换为客户供料")
	_choose(_book.stock[id].part, "")
	return _record(["unselect", id], "已改用客户供料，原件留在库存")


func _row(source: String, prefix: String, lot: Dictionary) -> Dictionary:
	return {
		"id": "%s-%03d" % [prefix, round_no], "source": source, "name": _rules[source].name,
		"part": "magazine", "label": "弹匣", "premium": 0, "deal": {},
		"base": _book.prices.market if source == "market" else credit_price,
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
		if build != null:
			row.compatible = _fits(row)
			row.fit_text = build.fit_text(build.fit_for(row.source, row.part))
	return result


func buy(id: String) -> Dictionary:
	if settled or not _book.offers.has(id):
		return _deny("当前没有这份报价")
	if _on_credit():
		return _deny("请先交付赊领件")
	var row: Dictionary = _book.offers[id]
	if not _fits(row):
		return _deny("这批货不适配当前枪型，未扣款")
	if studio != null and row.quality == "fail":
		return _deny("这批货未通过检测，已停止出售")
	if balance < row.price:
		return _deny("余额不足，无法采购")
	_book.offers.erase(id)
	if _book.demand.has(row.source):
		_book.demand[row.source] += 1
	_book.stock[id] = row
	_choose(row.part, id)
	_post("purchases", "采购 " + id, -row.price)
	return _record(["buy", id], "已购入并选用 " + id)


func test_lot(id: String) -> Dictionary:
	if settled or not (_book.offers.has(id) or _book.stock.has(id)):
		return _deny("当前没有这个批次")
	var row: Dictionary = _book.offers.get(id, _book.stock.get(id))
	if not _fits(row):
		return _deny("这批货不适配当前枪型，未收检测费")
	if row.source == "returned":
		return _deny("客户返修件请按 R 试射诊断")
	if row.quality != "unknown":
		return _deny("已有检测结果，无需重复付费")
	if balance < row.fee:
		return _deny("余额不足，无法检测")
	_post("fees", "检测 " + id, -row.fee)
	row.quality = "pass" if row._good else "fail"
	return _record(["test", id], id + (" 检测合格" if row._good else " 检测不合格"))


func select_lot(id: String) -> Dictionary:
	return _select_lot(id, false)


func _select_lot(id: String, replay: bool) -> Dictionary:
	if settled or not _book.stock.has(id):
		return _deny("当前没有这件库存")
	if not _fits(_book.stock[id]):
		return _deny("该批次不适配当前枪型，请换件或按 M 改装")
	var part: String = _book.stock[id].part
	# 第三阶段曾允许重选已知瑕疵弹匣。历史记录可重放，实际交付仍需通过品质检查。
	var old_selection := replay and part == "magazine"
	if studio != null and _book.stock[id].quality == "fail" and not old_selection:
		return _deny("已确认不合格的零件不能重新选用")
	if id == fitted()[part]:
		return _deny("已选用该批次")
	if _on_credit() and part == "magazine":
		return _deny("本单必须交付赊领件")
	_choose(part, id)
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
	if fitted()[row.part] == id:
		_choose(row.part, "")
	_book.stock.erase(id)
	_post("recycled", "回收 " + id, row.salvage)
	return _record(["recycle", id], "已回收 " + id)


func _has_certified_except(excluded: String) -> bool:
	for row in _book.stock.values():
		if row.part == "magazine" and row.id != excluded and row.quality == "pass" and _fits(row):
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
	_choose("magazine", row.id)
	return _record(["credit"], "已领 " + row.id + "，交付时扣款")


func selected_good() -> bool:
	return _book.stock.has(selected_id) and _bad_batch().is_empty()


func _bad_batch() -> String:
	for id in fitted().values():
		if not id.is_empty() and not _book.stock[id]._good:
			return id
	return ""


func delivery_quality() -> String:
	var result := "pass"
	for id in fitted().values():
		if id.is_empty() or not _book.stock.has(id):
			continue
		var quality: String = _book.stock[id].quality
		if quality == "fail":
			return quality
		if quality == "unknown":
			result = quality
	return result


func receive_return(id: String) -> Dictionary:
	if settled or studio == null or not needs_service or trial.service or not _book.stock.has(id) or _book.stock[id].source != "returned":
		return _deny("没有待登记的返修委托")
	trial.service = true
	_book.stock[id]._good = false
	_book.stock[id].quality = "unknown"
	return _record(["warranty", id], "已登记返修品，请试射核对故障")


func fire(x: int, y: int) -> Dictionary:
	if settled or studio == null or not _book.stock.has(selected_id):
		return _deny("当前没有可以试射的成品")
	var bad := _bad_batch()
	var fault: String = "" if bad.is_empty() else _book.stock[bad].part
	if not compatible_selection():
		return _deny("实装零件不适配，无法试射")
	if not trial.fire(x, y, fault, build.zone):
		return _deny("请瞄准纸靶，或先处理本组记录")
	var text := "已记录第 %d 发" % trial.shots.size()
	if trial.phase == "passed":
		for id in fitted().values():
			if not id.is_empty():
				_book.stock[id].quality = "pass"
		text = "复核合格，交付时另付 %d 信用点" % trial.bonus
	elif trial.phase == "diagnose":
		text = "发现异常。对照纸靶和记录，选择有问题的零件。"
	return _record(["fire", x, y], text)


func diagnose(part: String) -> Dictionary:
	if settled or not Proof.PARTS.has(part):
		return _deny("请选择待排查的部位")
	var id: String = fitted()[part]
	if not trial.identify(part, id, _book.stock.get(id, {}).get("source") == "returned"):
		return _deny("与本组迹象不符，未扣费。请对照下方诊断卡。")
	_book.stock[id].quality = "fail"
	return _record(["diagnose", part], "%s %s 已定位，可修理或换件。" % [Proof.LABELS[part], id])


func repair(id: String) -> Dictionary:
	if settled or trial.phase != "repair" or trial.batch != id or _bad_batch() != id or not _book.stock.has(id):
		return _deny("请先完成本批次的故障诊断")
	if balance < trial.fee:
		return _deny("余额不足，可换用库存、改回客供件或赊领弹匣。")
	var part: String = trial.diagnosed
	_post("repairs", ("保修 " if trial.fee == 0 else "维修 ") + id, -trial.fee)
	_book.stock[id]._good = true
	_book.stock[id].quality = "pass"
	trial.invalidate()
	return _record(["repair", id], "%s %s 已修复。请回工位重装，再按 R 复测。" % [Proof.LABELS[part], id])


func reopen() -> bool:
	if settled or trial.shots.is_empty():
		return false
	trial.invalidate()
	_book.events.append(["reopen"])
	return true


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
	if trial.required:
		return _deny("请完成试射和故障复检，再交付本单")
	if not compatible_selection():
		return _deny("实装零件不适配，请检查库存")
	var mod_fee := build.fee if build != null else 0
	var mod_bonus := build.bonus if build != null else 0
	if studio != null and reward != studio.reward() + trial.bonus + mod_bonus:
		return _deny("报价已更新，请重新确认委托")
	var bad := _bad_batch()
	if not bad.is_empty():
		var faulty: Dictionary = _book.stock[bad]
		if faulty.quality == "unknown":
			faulty.quality = "fail"
			_book.events.append(["reject", bad])
		return _deny("%s %s 未通过验收" % [faulty.label, bad])
	var row: Dictionary = _book.stock[selected_id]
	var fee: int = studio.craft.fee if studio != null else 0
	if balance + reward < fee + mod_fee + (row.price if row.credit else 0):
		return _deny("酬金不足以结清本单费用")
	if row.credit:
		_post("purchases", "结清赊领 " + row.id, -row.price)
	if fee > 0:
		_post("finish", "定制工费", -fee)
	if mod_fee:
		_post("mods", "改装工费", -mod_fee)
	_post("income", "委托报酬", reward - trial.bonus - mod_bonus)
	if mod_bonus:
		_post("mod_bonus", "枪型与改装", mod_bonus)
	if trial.bonus:
		_post("range_bonus", "试射验收", trial.bonus)
	_book.issued = fitted()
	_book.consumed_id = selected_id
	for id in _book.issued.values():
		_book.stock.erase(id)
	# 换上新件时也必须把旧件一并归还客户。
	for id in _book.stock.keys():
		if _book.stock[id].source == "returned":
			_book.stock.erase(id)
	_book.selected_id = ""
	_book.settled = true
	return _record(["settle", order_no, reward], "已收款 %d 信用点" % reward)


func next_order(quote: Dictionary = {}, returned_id := "", recall := false) -> Dictionary:
	if not settled:
		return _deny("请先完成当前委托")
	_book.round_no += 1
	_open_order(quote, returned_id)
	return _record(["recall" if recall else "next"], "已接第 %d 单" % round_no)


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
		"modify": return event.size() == 2 and modify(event[1]).ok
		"reopen": return event.size() == 1 and reopen()
		"fire":
			if event.size() != 3:
				return false
			for n in event.slice(1):
				if not (n is float or n is int) or not is_finite(n) or absf(n) > 100.0 or int(n) != n:
					return false
			return fire(int(event[1]), int(event[2])).ok
		"next": return event.size() == 1 and next_order().ok
		"credit": return event.size() == 1 and take_credit().ok
		"finish": return event.size() == 2 and customize(event[1]).ok
		"bid": return event.size() == 3 and event[1] is String and _money(event[2]) and bid(event[1], int(event[2])).ok
		"settle":
			if event.size() != 3 or not _money(event[1]) or not _money(event[2]):
				return false
			return settle(int(event[1]), int(event[2])).ok
	if event.size() != 2 or not event[1] is String:
		return false
	var id: String = event[1]
	match event[0]:
		"warranty": return receive_return(id).ok
		"diagnose": return diagnose(id).ok
		"repair": return repair(id).ok
		"service": return id == _book.returned_id and service_return()
		"buy": return buy(id).ok
		"test": return test_lot(id).ok
		"select": return _select_lot(id, true).ok
		"unselect": return unselect(id).ok
		"recycle": return recycle(id).ok
		"reject":
			if settled or not _book.stock.has(selected_id) or id != _bad_batch() or not _book.stock.has(id) or _book.stock[id].quality != "unknown":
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
