extends RefCounted
## 开单时按固定种子、上单采购和当前剧情计算报价。行情计算只读价格，不读取批次品质。
## 同一输入始终返回相同价格和批次，无须保存随机数状态。

const Catalog := preload("res://sim/part_catalog.gd")
const RULES := "res://data/market.json"
const TRADE := "res://data/trade.json"
const LABELS := {"standard": "原厂", "market": "散货", "fee": "检测", "salvage": "回收"}

var _rules := Catalog.read_map(RULES)
var _base: Dictionary
var _lots := PackedInt32Array()


func _init() -> void:
	var trade := Catalog.read_map(TRADE)
	_base = {"standard": int(trade.standard.price), "fee": int(trade.market.fee), "salvage": int(trade.salvage)}
	for lot in trade.market.lots:
		_lots.append(int(lot.price))


func quote(
		campaign_seed: int, day: int, demand: Dictionary = {}, rep: Dictionary = {}, effect: Dictionary = {}
) -> Dictionary:
	if day < 1:
		return {}
	var lot := _draw(campaign_seed, "lots", day - 1, _lots.size(), true)
	var prices := _base.duplicate()
	prices.market = _lots[lot]
	var result := prices.duplicate()
	result.lot = lot
	var event: Dictionary = _rules.opening
	var restock := PackedStringArray()
	if day == 1:
		# 第一次开张时锁定教学批次，顾客和商家都按旧牌价交易。
		rep = {}
		effect = {}
	else:
		var events: Array = _rules.events
		event = events[_draw(campaign_seed, "news", day - 2, events.size())]
		for key in prices:
			var bounds: Array = _rules.neutral_bounds[key]
			var extra := int(event[key])
			if key != "salvage":
				extra += int(effect.get(key, 0))
			# 先限制中性报价，再结算声望。即便遇到限价，玩家仍能享受整档优惠。
			var raw := int(prices[key]) + extra
			var neutral := clampi(raw, int(bounds[0]), int(bounds[1]))
			result[key] = neutral
			if key in ["standard", "market"] and demand.get(key, 0) > 0:
				# 卖出、回收后又赊领时原厂要补两件。展示限价内实际增加的货款。
				raw += int(demand[key]) * int(_rules.restock)
				result[key] = clampi(raw, int(bounds[0]), int(bounds[1]))
				if result[key] > neutral:
					restock.append("%s+%d" % [LABELS[key], result[key] - neutral])
	result.benefits = {}
	for faction in _rules.benefits:
		var benefit: Dictionary = _rules.benefits[faction]
		var tier := _tier(int(rep.get(faction, 0)))
		var target: String = benefit.target
		result[target] -= tier * int(benefit.step)
		result.benefits[faction] = _benefit_text(benefit, tier)
	result.headline = event.headline
	result.detail = _detail(event.detail, prices, result, restock, effect)
	return result


## 每一组洗牌仅使用本组自己的随机流。新闻数量改变不干扰货源，重开面板也不会刷新。
static func _draw(campaign_seed: int, stream: String, index: int, count: int, fix_first := false) -> int:
	var position := index % count
	var start := index - position
	var rng := RandomNumberGenerator.new()
	rng.seed = ("%d/%s/%d" % [campaign_seed, stream, start]).hash()
	var first := 1 if fix_first and start == 0 else 0
	var deck := range(count)
	for i in range(count - 1, first, -1):
		var j := rng.randi_range(first, i)
		var tmp: int = deck[i]
		deck[i] = deck[j]
		deck[j] = tmp
	return deck[position]


func _tier(points: int) -> int:
	if points < 0:
		return -1
	if points < _rules.tiers[0]:
		return 0
	return 1 if points < _rules.tiers[1] else 2


func benefit_for(key: String, score: int) -> String:
	return _benefit_text(_rules.benefits[key], _tier(score))


func _benefit_text(benefit: Dictionary, tier: int) -> String:
	var label: String = benefit.label
	var step := int(benefit.step)
	if tier < 0:
		return "%s加价 %d · 0 点取消加价" % [label, step]
	if tier == 2:
		return "%s减 %d · 最高优惠" % [label, step * tier]
	var current := "无优惠" if tier == 0 else "减 %d" % step
	return "%s%s · %d 点减 %d" % [label, current, _rules.tiers[tier], step * (tier + 1)]


func _detail(text: String, base: Dictionary, prices: Dictionary, restock: PackedStringArray, effect: Dictionary) -> String:
	if not restock.is_empty():
		text += "上单补货 " + "、".join(restock) + "。"
	var deltas := PackedStringArray()
	for key in LABELS:
		if prices[key] != base[key]:
			deltas.append("%s%+d" % [LABELS[key], prices[key] - base[key]])
	var change := "较牌价 " + " / ".join(deltas) + "。" if not deltas.is_empty() else ""
	var reason: String = effect.get("reason", "").strip_edges().trim_suffix("。")
	if not reason.is_empty():
		var space := 88 - text.length() - change.length() - 1
		text += (reason if reason.length() <= space else reason.left(space - 1) + "…") + "。"
	return text + change
