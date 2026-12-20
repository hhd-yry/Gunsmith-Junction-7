extends SceneTree
## 独立验证完整报价表、自由出价、还价与价格下限。

const Deals := preload("res://sim/deal_rules.gd")
const Market := preload("res://sim/market.gd")

var _rules := Deals.new()
var _checks := 0
var _failures := 0


func _initialize() -> void:
	_catalog()
	_buy()
	_sell()
	_limits()
	print("议价规则测试 %d 项，失败 %d 项" % [_checks, _failures])
	quit(1 if _failures else 0)


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("FAIL  ", label)


func _catalog() -> void:
	var prices := Market.new().quote(35, 1)
	var rows := _rules.extra_offers(prices, 1, {})
	var ids := []
	var amounts := []
	var fees := []
	var premiums := []
	var valid := true
	for row in rows:
		ids.append(row.id)
		amounts.append(row.price)
		fees.append(row.fee)
		premiums.append(_rules.premium(row.part, row.source))
		valid = valid and not row.clue.is_empty() and not row.credit and not row.name.is_empty()
		if row.source == "market":
			valid = valid and row.quality == "unknown" and row.fee > 0
		else:
			valid = valid and row.quality == "pass" and row._good and row.fee == 0
	_check(valid, "每份报价保留来源、线索和检测状态")
	_check(ids == ["D-001","AG-001","BG-001","DG-001","AS-001","BS-001","DS-001"], "三品类七条新增报价")
	_check(amounts == [690,150,90,195,250,155,315], "开张牌价")
	_check(fees == [0,0,20,0,0,35,0], "检测按品类收费")
	_check(premiums == [120,190,190,255,300,300,390], "手作与升级加酬")
	_check(_rules.premium("magazine","standard") == 0 and _rules.premium("magazine","market") == 0
			and _rules.premium("magazine","credit") == 0, "基础弹匣、赊领不加价")
	_check(_rules.premium("other","unknown") == 0, "未知品类不能产生补贴")
	_check(rows[2]._good and rows[5]._good and rows[2].clue != rows[5].clue, "同日两类散货各有线索")
	var changed := _rules.extra_offers(prices.merged({"lot":2}, true), 1001, {})
	_check(not changed[2]._good and changed[5]._good and changed[2].id == "BG-1001", "散货独立取批且单号不截断")
	_check(changed[2].quality == "unknown" and rows[2].price == changed[2].price, "同等行情下报价不泄露隐藏质量")
	var trusted := _rules.extra_offers(prices, 1, {"abbey":6})
	_check(trusted[0].price == 670 and trusted[3].price == 185 and trusted[6].price == 305, "修道院声望降低手作货价")
	_check(trusted[1] == rows[1] and trusted[2] == rows[2], "手作优惠不影响其余货源")
	rows[0].price = 0
	_check(_rules.extra_offers(prices, 1, {})[0].price == 690, "返回报价相互隔离")
	_check(_rules.extra_offers(prices, 0, {}).is_empty(), "拒绝无效工单")


func _buy() -> void:
	var first := _rules.negotiate("buy",620,0,1,{},520)
	_check(first.ok and not first.accepted and not first.closed and first.count == 1 and first.price == 611, "原厂首轮还价")
	var before := first.duplicate()
	var second := _rules.negotiate("buy",620,0,1,first,591)
	_check(second.ok and second.closed and second.accepted and second.count == 2 and second.price == 591, "任意整数出价且成交锁价")
	_check(first == before, "上次还价不被修改")
	_check(second == _rules.negotiate("buy",620,0,1,JSON.parse_string(JSON.stringify(first)),591), "读档后价格不变")
	var locked := _rules.negotiate("buy",620,0,1,second,580)
	_check(not locked.ok and locked.price == 591 and locked.count == 2, "成交后不能反复议价")
	_check(_rules.negotiate("buy",620,0,1,{},620).accepted, "可按原价成交")
	var extreme := _rules.negotiate("buy",620,0,1,first,1)
	_check(extreme.ok and extreme.count == 2 and extreme.price == first.price and not extreme.closed, "报价过低消耗一次但保留最优价")
	var last := _rules.negotiate("buy",620,0,1,extreme,520)
	_check(last.price < first.price and last.closed and not last.accepted and last.count == 3, "三轮未达成一致，仍能接受最终还价")
	_check(not _rules.negotiate("buy",620,0,1,last,615).ok, "禁止第四次议价")
	_check(_rules.negotiate("buy",620,0,1,first,620).price == 611, "不因重新出价而损失已有让利")
	_check(_rules.negotiate("buy",620,0,1,{},550,"market").accepted
			and not _rules.negotiate("buy",620,0,1,{},550,"abbey").accepted, "不同货源容许的让价不同")
	_check(_rules.negotiate("buy",620,6,1,{},550).accepted
			and not _rules.negotiate("buy",620,-2,1,{},550).accepted, "较高声望改善采购条件")
	_check(_rules.negotiate("buy",620,0,2,{},568).accepted
			and not _rules.negotiate("buy",620,0,3,{},568).accepted, "不同工单的议价空间不同")
	for amount in [-3,0,621,10000]:
		var invalid := _rules.negotiate("buy",620,0,1,first,amount)
		_check(not invalid.ok and invalid.count == 1 and invalid.price == 611, "无效采购报价不消耗次数 %d" % amount)
	var fake := first.merged({"price":5}, true)
	_check(not _rules.negotiate("buy",620,0,1,fake,15).ok, "拒绝越界的上次还价")
	_check(not _rules.negotiate("buy",620,0,1,{"count":"x"},100).ok, "拒绝无法读取的历史")
	_check(not _rules.negotiate("buy",620,0,1,{},550,"credit").ok, "赊领不可议价")


func _sell() -> void:
	var ask := _rules.negotiate("sell",900,0,1,{},1100)
	_check(ask.ok and not ask.closed and not ask.accepted and ask.price == 904, "委托人还价")
	var sale := _rules.negotiate("sell",900,0,1,ask,951)
	_check(sale.ok and sale.accepted and sale.closed and sale.price == 951, "委托人接受整数酬金")
	_check(not _rules.negotiate("sell",900,0,1,sale,957).ok, "酬金不能二次锁定")
	_check(not _rules.negotiate("sell",900,0,1,{},899).ok, "拒绝低于原约的酬金")
	var hold := {}
	for i in 3:
		hold = _rules.negotiate("sell",900,0,1,hold,9999)
	_check(hold.closed and hold.price == 900 and hold.count == 3 and not hold.accepted, "漫天要价只保留原酬金")
	_check(_rules.negotiate("sell",900,10,1,{},1000).accepted and not _rules.negotiate("sell",900,-5,1,{},1000).accepted, "高声望获得更大酬金空间")
	_check(not _rules.negotiate("other",900,0,1,{},900).ok, "拒绝未知方向")


func _limits() -> void:
	var safe := true
	var positive := true
	var stable := true
	for factory in [500,620,720]:
		for bazaar in [220,340,410]:
			for rating in [-5,0,3,6,10]:
				for day in range(1,7):
					var prices := {"standard":factory,"market":bazaar,"lot":day,"fee":80,"salvage":160}
					var rows := _rules.extra_offers(prices, day, {"abbey":rating})
					for row in rows:
						var floor_price := floori(row.price * 0.8)
						safe = safe and row.salvage < floor_price
						if row.part != "magazine":
							positive = positive and _rules.premium(row.part,row.source) > row.price + row.fee
						var result := {}
						var best: int = row.price
						for percent in [75,80,85]:
							var bid := roundi(row.price * percent / 100.0)
							result = _rules.negotiate("buy",row.price,rating,day,result,bid,row.source)
							stable = stable and result.ok and result.price <= best and result.price >= floor_price
							best = result.price
							if result.closed:
								break
	_check(safe, "极端行情下最大折扣仍贵于回收价")
	_check(positive, "升级附加费覆盖单件采购和检测费")
	_check(stable, "跨声望和供货来源，最优价不回退且不叠加折扣")
