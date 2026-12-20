extends RefCounted
## 一条记录对应一个真正被安装的实例。顺序表只约束可装位置，不能代替实物。
## 数据不包含场景节点，动画结束也不会再改变进度。

const Solver := preload("res://sim/ballistics.gd")
const Catalog := preload("res://sim/part_catalog.gd")
const Evaluator := preload("res://sim/order_evaluator.gd")

var _required: Array[String] = []
var _installed: Array[Dictionary] = []
var _base: Dictionary
var _receipt: Dictionary = {}

var count: int:
	get: return _installed.size()
var complete: bool:
	get: return count > 0 and count == _required.size()
var delivered: bool:
	get: return not _receipt.is_empty()


func _init(slots: Array, base: Dictionary) -> void:
	_base = base.duplicate(true)
	for slot in slots:
		_required.append(slot.id)


func can_install(part: Dictionary) -> bool:
	if delivered or count >= _required.size():
		return false
	if not part.get("id") is String or part.id != _required[count]:
		return false
	var identity = part.get("instance_id")
	if not identity is String or identity.strip_edges().is_empty():
		return false
	for record in _installed:
		if record.instance_id == identity:
			return false
	var mass = part.get("mass_g")
	return (mass is float or mass is int) and is_finite(mass) and mass > 0 and Catalog.valid_values(part.get("values"))


func install(part: Dictionary) -> bool:
	if not can_install(part):
		return false
	_installed.append(part.duplicate(true))
	return true


func undo() -> String:
	if delivered or count == 0:
		return ""
	var part: Dictionary = _installed.pop_back()
	return part.instance_id


func snapshot(balance: Dictionary) -> Dictionary:
	var build := _base.duplicate(true)
	var mass := 0.0
	for actual in _installed:
		build.merge(actual.values, true)
		mass += float(actual.mass_g)
	build.total_mass_g = mass
	# 未装全时只有重量可以核实，不生成虚假的整枪读数。
	var result := Solver.solve(build, balance) if complete and not balance.is_empty() else {}
	return {"mass": mass, "result": result}


func inspect(order: Dictionary, balance: Dictionary) -> Dictionary:
	if delivered:
		return _receipt.duplicate(true)
	var state := snapshot(balance)
	return {"state": state, "evaluation": Evaluator.evaluate(order, state, complete)}


func submit(order: Dictionary, balance: Dictionary, approve: Callable = Callable()) -> Dictionary:
	# 只有首次通过时才发出收据。拒收后允许返工或再试。
	if delivered:
		return {}
	var report := inspect(order, balance)
	if report.evaluation.status == "passed":
		# 交货前最后一道检查。拒收保留原装配，只有库存扣除与入账成功才封存。
		if approve.is_valid():
			var fitted := {}
			for record in _installed:
				fitted[record.id] = record.instance_id
			var acceptance: Dictionary = approve.call(order.id, _installed.back().instance_id, int(order.reward), fitted)
			if not acceptance.ok:
				report.evaluation.status = "rejected"
				report.evaluation.reason = acceptance.message
				return report
		report.order_id = order.id
		report.reward = int(order.reward)
		_receipt = report.duplicate(true)
	return report
