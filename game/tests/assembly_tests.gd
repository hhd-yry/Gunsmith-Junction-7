extends SceneTree
## godot --headless --path game --script res://tests/assembly_tests.gd

const Assembly := preload("res://sim/assembly_state.gd")
const Catalog := preload("res://sim/part_catalog.gd")
const Solver := preload("res://sim/ballistics.gd")
const SEQUENCE := [
	"grip", "frame", "trigger", "barrel", "recoil_spring",
	"slide", "firing_pin", "extractor", "magazine",
]

var _kit: Dictionary
var _order: Dictionary
var _balance: Dictionary
var _count := 0
var _failed := 0


func _initialize() -> void:
	_kit = Catalog.load_kit()
	_order = Catalog.read_map(Catalog.ORDER)
	_balance = Solver.load_balance()
	if _kit.is_empty() or _order.is_empty() or _balance.is_empty():
		print("FAIL  工位数据无法加载")
		quit(1)
		return
	var ids: Array = []
	for part in _kit.slots:
		ids.append(part.id)
	if ids != SEQUENCE:
		print("FAIL  套件装配顺序发生变化 ", ids)
		quit(1)
		return
	_test_catalog()
	_test_install_and_undo()
	_test_actual_instance()
	_test_delivery()
	print("装配与套件测试 %d 项，失败 %d 项" % [_count, _failed])
	quit(0 if _failed == 0 else 1)


func _test_catalog() -> void:
	var catalog := Catalog.read_map(Catalog.CATALOG)
	var layout := Catalog.read_map(Catalog.LAYOUT)
	var grip: Dictionary = _kit.slots[0]
	_check("尺寸从毫米换算为米", grip.size.is_equal_approx(Vector3(0.034, 0.076, 0.028)))
	_check("保留有符号偏移", grip.pos.is_equal_approx(Vector3(-0.048, -0.047, 0)))
	_check("空套件无效", Catalog.make_kit({"base": {}, "parts": []}, {}).is_empty())
	var missing := layout.duplicate(true)
	missing.erase("grip")
	_check("拒绝缺少布局", Catalog.make_kit(catalog, missing).is_empty())
	var extra := layout.merged({"unknown": layout.grip})
	_check("拒绝多出的布局", Catalog.make_kit(catalog, extra).is_empty())
	for patch in [{"size_mm": [0, 1, 2]}, {"offset_mm": [0, 1]}, {"size_mm": [1, INF, 3]},
			{"offset_mm": [0, "1", 2]}]:
		var malformed := layout.duplicate(true)
		malformed.grip.merge(patch, true)
		_check("拒绝错误布局 " + str(patch), Catalog.make_kit(catalog, malformed).is_empty())
	for patch in [{"id": "frame"}, {"label": "  "}, {"mass_g": 0}, {"mass_g": NAN}, {"values": []},
			{"values": {"barrel_quality": INF}}, {"values": {"barrel_quality": "1"}}]:
		var malformed := catalog.duplicate(true)
		malformed.parts[0].merge(patch, true)
		_check("拒绝错误零件 " + str(patch), Catalog.make_kit(malformed, layout).is_empty())
	var copied := Catalog.make_kit(catalog, layout)
	copied.slots[0].values.test = true
	copied.base.test = true
	_check("套件不污染源数据", not catalog.parts[0].values.has("test") and not catalog.base.has("test"))


func _test_install_and_undo() -> void:
	var slots: Array = _kit.slots
	var empty := Assembly.new([], {})
	_check("空槽位表不可完成", not empty.complete and not empty.install(slots[0]))
	var bench := Assembly.new(slots, _kit.base)
	_check("空工位无可撤销项", bench.undo() == "" and bench.snapshot(_balance).mass == 0)
	_check("空零件不改变进度", not bench.install({}) and bench.count == 0)
	_check("错序零件不改变进度", not bench.install(slots[1]) and bench.count == 0)
	for patch in [{"id": "unknown"}, {"id": 123}, {"instance_id": ""}, {"instance_id": "  "}, {"mass_g": -1},
			{"values": {"barrel_quality": NAN}}, {"values": {"barrel_quality": false}}]:
		var bad: Dictionary = slots[0].merged(patch, true)
		_check("拒绝非法实例 " + str(patch), not bench.can_install(bad) and not bench.install(bad) and bench.count == 0)
	_check("首件可装入", bench.install(slots[0]) and bench.count == 1)
	var duplicate: Dictionary = slots[1].merged({"instance_id": slots[0].instance_id}, true)
	_check("槽位正确也不能复用在装实例", not bench.install(duplicate) and bench.count == 1)
	var partial := bench.submit(_order, _balance)
	_check("未装全只累计重量", partial.state.mass == slots[0].mass_g and partial.state.result.is_empty())
	_check("未装全提交不会封存", partial.evaluation.status == "incomplete" and not bench.delivered)
	for i in range(1, slots.size()):
		_check("顺序安装 " + SEQUENCE[i], bench.install(slots[i]) and bench.count == i + 1)
	_check("九件完成后不能再装", bench.complete and not bench.install(slots[0]))
	_check("实装总重来自九个零件", bench.snapshot(_balance).mass == 817.0)
	for i in range(slots.size() - 1, -1, -1):
		_check("逆序返还 " + SEQUENCE[i], bench.undo() == slots[i].instance_id and bench.count == i)
	_check("拆空后读数清零", not bench.complete and bench.snapshot(_balance) == {"mass": 0.0, "result": {}})


func _test_actual_instance() -> void:
	var stock := Assembly.new(_kit.slots, _kit.base)
	var custom := Assembly.new(_kit.slots, _kit.base)
	for part in _kit.slots:
		stock.install(part)
		if part.id == "barrel":
			var actual: Dictionary = part.duplicate(true)
			actual.instance_id = "test/replacement"
			actual.mass_g += 20
			actual.values.barrel_quality = 0.25
			_check("同类型替换件可安装", custom.install(actual))
			# 模拟调用方接着修改库存字典，已装记录应保持独立。
			actual.mass_g = part.mass_g
			actual.values.barrel_quality = part.values.barrel_quality
		else:
			custom.install(part)
	var expected := stock.snapshot(_balance)
	var observed := custom.snapshot(_balance)
	_check("采用装入时的实物质量", observed.mass == expected.mass + 20)
	_check("嵌套属性按安装时快照求值", observed.result.group_moa > expected.result.group_moa)


func _test_delivery() -> void:
	var bench := Assembly.new(_kit.slots, _kit.base)
	var last: Dictionary = _kit.slots.back()
	for part in _kit.slots:
		if part != last:
			bench.install(part)
	var heavy := last.merged({"mass_g": _order.spec.mass_g_max, "instance_id": "test/heavy"}, true)
	_check("同槽位换入超重件", bench.install(heavy))
	var refused := bench.submit(_order, _balance)
	_check("拒收不产生收据", refused.evaluation.status == "rejected" and not refused.has("reward") and not bench.delivered)
	_check("返工拆下实际实例并装回原件", bench.undo() == heavy.instance_id and bench.install(last))
	_check("缺失订单不能交付", bench.submit({}, _balance).evaluation.status == "invalid" and not bench.delivered)
	_check("缺失数值表不能交付", bench.submit(_order, {}).evaluation.status == "invalid" and not bench.delivered)
	var preview := bench.inspect(_order, _balance)
	_check("预览通过尚未交付", preview.evaluation.status == "passed" and not bench.delivered)
	var receipt := bench.submit(_order, _balance)
	_check("重交同一订单成功", bench.delivered and receipt.order_id == _order.id and receipt.reward == _order.reward)
	_check("交付结果与预览一致", receipt.state == preview.state and receipt.evaluation == preview.evaluation)
	_check("封存后不能再拆装", bench.undo() == "" and not bench.install(last) and bench.complete)
	_check("重复交付无第二份收据", bench.submit(_order, _balance).is_empty())
	receipt.evaluation.checks.clear()
	var saved := bench.inspect({}, {})
	_check("外部修改不污染收据", saved.evaluation == preview.evaluation)
	saved.state.result.clear()
	_check("读取收据也返回独立副本", bench.inspect({}, {}).state == preview.state)


func _check(label: String, ok: bool) -> void:
	_count += 1
	if not ok:
		_failed += 1
		print("FAIL  " + label)
