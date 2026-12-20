extends RefCounted
## 多货源报价和议价规则。输入为开单时行情和此前还价，调用本身不改库存、现金或声望。

const Catalog := preload("res://sim/part_catalog.gd")
const RULES := "res://data/deals.json"
const PARTS := ["magazine", "grip", "slide"]
const SOURCES := ["standard", "market", "abbey"]

var _rules := Catalog.read_map(RULES)
var _trade := Catalog.read_map("res://data/trade.json")
var _tiers: Array = Catalog.read_map("res://data/market.json").tiers


## 前两条弹匣报价由交易簿生成。这里按固定顺序补齐其余七条，避免改变旧档批号。
func extra_offers(prices: Dictionary, round_no: int, rep: Dictionary) -> Array:
	if round_no < 1:
		return []
	var lots: Array = _trade.market.lots
	var first := posmod(int(prices.get("lot", round_no - 1)), lots.size())
	var salvage := int(prices.get("salvage", _trade.salvage))
	var fee := int(prices.get("fee", _trade.market.fee))
	var factory := int(prices.get("standard", _trade.standard.price))
	var bazaar := int(prices.get("market", lots[first].price))
	var rows := []
	for part: String in PARTS:
		var spec: Dictionary = _rules.parts[part]
		var lot: Dictionary = lots[(first + int(spec.get("lot_shift", 0))) % lots.size()]
		for source: String in SOURCES:
			if not spec.has(source):
				continue
			var terms: Dictionary = spec[source]
			var vendor: Dictionary = _rules.vendors[source]
			var loose := source == "market"
			var handmade := source == "abbey"
			var change := bazaar - int(_trade.market.lots[0].price) if loose else factory - int(_trade.standard.price)
			var price := int(terms.price) + _scaled(change, terms.sensitivity)
			if handmade:
				price -= int(terms.standing_step) * _tier(int(rep.get(vendor.faction, 0)))
				if part == "magazine":
					price = maxi(price, factory + 25)
			rows.append({
				"id": "%s%s-%03d" % [vendor.prefix, spec.suffix, round_no],
				"name": vendor.name if handmade else _trade[source].name,
				"part": part, "label": spec.label, "source": source, "price": price,
				"clue": lot.clue if loose else (vendor.clue if handmade else _trade.standard.clue),
				"fee": _scaled(fee, spec.fee_pct) if loose else 0,
				"quality": "unknown" if loose else "pass", "_good": lot.good if loose else true,
				"salvage": _scaled(salvage, spec.salvage_pct), "credit": false,
			})
	return rows


func premium(part: String, source: String) -> int:
	return int(_rules.parts.get(part, {}).get(source, {}).get("premium", 0))


func _tier(points: int) -> int:
	if points < 0:
		return -1
	if points < _tiers[0]:
		return 0
	return 1 if points < _tiers[1] else 2


## 报价取到五的倍数，玩家议价则保留每一信用点。
static func _scaled(value: int, percent: int) -> int:
	return 5 * roundi(value * percent / 500.0)


## price 是当前可成交价，accepted 表示对方已接受玩家报价。
## 还价时 ok 也为真，调用方须将这次有效尝试记入历史，避免读档重置次数。
func negotiate(side: String, base: int, score: int, round_no: int, previous: Dictionary,
		amount: int, source: String = "standard") -> Dictionary:
	var buying := side == "buy"
	if side not in ["buy", "sell"] or (buying and source not in SOURCES) or round_no < 1 or base < 1 or base > 9999:
		return _result(false, "这份报价已经失效", base, 0)
	var rules: Dictionary = _rules.negotiation
	var limit: int = rules.counter_pct.size()
	if not previous.is_empty() and (not _number(previous.get("price")) or not _number(previous.get("count"))
			or not previous.get("closed") is bool or not previous.get("accepted") is bool):
		return _result(false, "无法核对上次还价", base, 0)
	var count := int(previous.get("count", 0))
	var best := int(previous.get("price", base))
	var direction := -1 if buying else 1
	var prior := (best - base) * direction
	if count > limit or prior < 0 or best <= 0 or prior > floori(base * float(rules.max_room) / 100.0):
		return _result(false, "无法核对上次还价", base, 0)
	if count == limit or previous.get("closed", false):
		return _result(false, "本次议价已结束", best, count, true, previous.get("accepted", false))
	if amount < 1 or amount > 9999:
		return _result(false, "请报 1 至 9999 的整数", best, count)
	var wanted := (amount - base) * direction
	if wanted < 0:
		var warning := "采购不能高于原价" if buying else "酬金不能低于原约"
		return _result(false, warning, best, count)

	# 双向议价都以原始价格为基数，避免对上轮还价反复套用优惠。
	var rate := int(_rules.vendors[source].room) if buying else int(rules.customer_room)
	rate += int(rules.day_shift[(round_no - 1) % rules.day_shift.size()])
	rate += roundi(clampi(score, -5, 10) * 0.6)
	rate = clampi(rate, int(rules.min_room), int(rules.max_room))
	var room := floori(base * rate / 100.0)
	count += 1
	if wanted <= room or wanted <= prior:
		var deal := base + direction * maxi(prior, wanted)
		return _result(true, "对方同意，锁定 %d 信用点" % deal, deal, count, true, true)

	# 适度试探会换来让步。过于悬殊的出价只消耗轮次，不会冲掉之前更好的条件。
	if wanted <= 3 * room:
		var step := floori(room * float(rules.counter_pct[count - 1]) / 100.0)
		var concession := maxi(1, step - floori((wanted - room) / 6.0))
		best = base + direction * maxi(prior, concession)
	var closed := count == limit
	var message := "对方还价 %d，还可出价 %d 次" % [best, limit - count]
	if wanted > 3 * room:
		message = "差价太大，对方坚持 %d" % best
	if closed:
		message = "议价结束，最终报价 %d" % best
	return _result(true, message, best, count, closed)


static func _number(value: Variant) -> bool:
	return (value is int or value is float) and value > 0 and value <= 9999 and int(value) == value


static func _result(ok: bool, message: String, price: int, count: int,
		closed := false, accepted := false) -> Dictionary:
	return {"ok": ok, "message": message, "price": price, "count": count,
		"closed": closed, "accepted": accepted}
