extends SceneTree
## godot --headless --path game --script res://tests/market_tests.gd

const Market := preload("res://sim/market.gd")
const Catalog := preload("res://sim/part_catalog.gd")

var _market := Market.new()
var _checks := 0
var _failed := 0


func _initialize() -> void:
	_test_supply()
	_test_prices()
	_test_standing()
	_test_limits()
	print("行情测试 %d 项，失败 %d 项" % [_checks, _failed])
	quit(1 if _failed else 0)


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failed += 1
		print("FAIL  ", label)


func _test_supply() -> void:
	var first := _market.quote(1, 1)
	_check(first.standard == 620 and first.market == 340 and first.lot == 0
			and first.fee == 60 and first.salvage == 120, "开局与旧牌价一致")
	_check(first == _market.quote(432, 1, {"standard": 1}, {"iron": 8}, {"standard": 40}), "开局不受外部行情扰动")
	_check(_market.quote(1, 0).is_empty(), "拒绝非法单号")
	var count: int = Catalog.read_map(Market.TRADE).market.lots.size()
	var original := _lots(321, 1, count)
	var next := _lots(321, count + 1, count)
	_check(original != next, "下一批货不重复固定顺序")
	_check(original != _lots(123, 1, count), "新种子变化货序")
	var complete := range(count)
	original.sort()
	next.sort()
	_check(original == complete and next == complete, "每轮包含全部货品，不重复或遗漏")
	var rules := Catalog.read_map(Market.RULES)
	var headlines := {}
	for day in range(2, rules.events.size() + 2):
		headlines[_market.quote(23, day).headline] = true
	_check(headlines.size() == rules.events.size(), "首轮新闻池完整轮换")
	var actual := _market.quote(321, 17)
	_check(not actual.has("_good") and not actual.has("good") and not actual.has("quality"), "行情不带真实品质")
	var copy := actual.duplicate(true)
	copy.benefits.iron = ""
	copy.market = 0
	_market.quote(15, 302)
	_check(actual == _market.quote(321, 17) and actual == Market.new().quote(321, 17), "无状态重放，不受调用顺序及返回值修改影响")
	seed(780)
	var predicted := randi()
	seed(780)
	_market.quote(123, 111)
	_check(predicted == randi(), "不扰动游戏的全局随机流")


func _lots(campaign_seed: int, start: int, count: int) -> Array:
	var ids := []
	for i in count:
		ids.append(_market.quote(campaign_seed, i + start).lot)
	return ids


func _test_prices() -> void:
	# 找到上下限之间的报价，分别比较需求和事件影响。
	var day := 2
	while day < 60:
		var candidate := _market.quote(321, day)
		if candidate.standard >= 580 and candidate.market <= 370 and candidate.fee >= 40:
			break
		day += 1
	var normal := _market.quote(321, day)
	var a := _market.quote(321, day, {"standard": 1})
	var b := _market.quote(321, day, {"market": 1})
	var both := _market.quote(321, day, {"standard": 1, "market": 1})
	_check(a.standard == normal.standard + 10 and a.market == normal.market, "原厂补货只影响原厂")
	_check(b.market == normal.market + 10 and b.standard == normal.standard, "散货补货只影响散货")
	_check(both.standard == a.standard and both.market == b.market and both.fee == normal.fee
			and both.salvage == normal.salvage, "同时采购两家各自补货")
	var twice := _market.quote(321, day, {"standard": 2, "market": 1})
	_check(twice.standard == normal.standard + 20 and "原厂+20" in twice.detail, "买入并另赊领一件后如实说明补货量")
	var effect := {"standard": -40, "market": 20, "fee": -10, "reason": "北线通车"}
	var changed := _market.quote(321, day, {}, {}, effect)
	_check(changed.standard == normal.standard - 40 and changed.market == normal.market + 20
			and changed.fee == normal.fee - 10, "剧情只对本单各项目调价")
	_check("北线通车" in changed.detail and changed.lot == normal.lot and changed.headline == normal.headline,
			"行情说明包含剧情原因，批次与当日新闻不变")
	_check(normal == _market.quote(321, day), "临时改价不污染商户原表")
	var standard := {}
	var market := {}
	var fees := {}
	var salvage := {}
	for i in range(2, 24):
		var quote := _market.quote(218, i)
		standard[quote.standard] = true
		market[quote.market] = true
		fees[quote.fee] = true
		salvage[quote.salvage] = true
	_check(standard.size() > 2 and market.size() > 2 and fees.size() > 2 and salvage.size() > 2, "跨单价格、检测与回收均变化")


func _test_standing() -> void:
	var base := _market.quote(151, 7)
	for points in [-5, -1, 0, 2, 3, 5, 6, 10]:
		var expected := -1 if points < 0 else (0 if points < 3 else (1 if points < 6 else 2))
		var iron := _market.quote(151, 7, {}, {"iron": points})
		var rust := _market.quote(151, 7, {}, {"rust": points})
		var abbey := _market.quote(151, 7, {}, {"abbey": points})
		_check(iron.standard == base.standard - 20 * expected and iron.market == base.market
				and iron.fee == base.fee, "铁垒声望 %d 对应原厂报价" % points)
		_check(rust.market == base.market - 20 * expected and rust.standard == base.standard
				and rust.fee == base.fee, "锈市声望 %d 对应散货报价" % points)
		_check(abbey.fee == base.fee - 10 * expected and abbey.market == base.market
				and abbey.standard == base.standard, "修道院声望 %d 对应检测费" % points)
	_check("3 点" in base.benefits.iron and "6 点" in _market.quote(151, 7, {}, {"rust": 4}).benefits.rust
			and "最高优惠" in _market.quote(151, 7, {}, {"abbey": 6}).benefits.abbey, "声望提示下一档或最高档")
	_check(_market.benefit_for("iron", 3) == _market.quote(151, 7, {}, {"iron": 3}).benefits.iron
			and "加价" in _market.benefit_for("rust", -1), "结算后可查看最新优惠，不改变已生效报价")


func _test_limits() -> void:
	var safe := true
	var fits := true
	var worst_cost := 0
	var lowest_price := 1000
	var richest_return := 0
	for cycle in [1, 3081, 2147483647]:
		for day in range(2, 42):
			for pressure in [-80, 0, 80]:
				var effect := {"standard": pressure, "market": -pressure, "fee": -pressure,
						"reason": "临时新闻".repeat(20)}
				for tier in [-5, 0, 3, 6]:
					var rep := {"iron": tier, "rust": 5 - tier, "abbey": 5 - tier}
					var q := _market.quote(cycle, day, {"standard": 1, "market": 1}, rep, effect)
					safe = safe and q.standard <= 720 and q.market > 0 and q.fee > 0 and q.salvage > 0
					safe = safe and q.market + q.fee < q.standard and q.standard is int and q.market is int
					fits = fits and q.headline.length() <= 10 and q.detail.length() <= 88
					for line in q.benefits.values():
						fits = fits and line.length() <= 26
					lowest_price = mini(lowest_price, q.market)
					richest_return = maxi(richest_return, q.salvage)
					worst_cost = maxi(worst_cost, q.standard)
	_check(safe, "行情与极端声望叠加后原厂可负担，散货加检仍便宜")
	_check(lowest_price > richest_return, "跨单最高回收价低于任意采购价")
	_check(worst_cost <= 720, "最低委托报酬足够偿还赊款")
	_check(fits, "各价位、声望档与长消息符合界面字数上限")
