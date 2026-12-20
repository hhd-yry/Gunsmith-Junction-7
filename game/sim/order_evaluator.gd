extends RefCounted
## 订单预览和交付共用同一判定。调用方仅在 passed 后记录交付。

const CONDITIONS := ["group_moa_max", "mass_g_max", "velocity_fps_min", "velocity_fps_max"]


static func evaluate(order: Dictionary, state: Dictionary, complete: bool) -> Dictionary:
	var error := _validate_order(order)
	if not error.is_empty():
		return _outcome("invalid", error)
	if not complete:
		return _outcome("incomplete", "装配完成后验收")

	if not state.get("result") is Dictionary or not _positive(state.get("mass")):
		return _outcome("invalid", "装配数据无效")
	var result: Dictionary = state["result"]
	if not _positive(result.get("group_moa")) or not _positive(result.get("muzzle_velocity_fps")):
		return _outcome("invalid", "检测数据无效")

	var checks := _checks(order["spec"], state["mass"], result["group_moa"], result["muzzle_velocity_fps"])
	if checks.is_empty():
		return _outcome("invalid", "订单缺少验收条件")
	for item in checks:
		if not item["pass"]:
			return _outcome("rejected", "有不达标的项，见右侧", checks)
	return _outcome("passed", "", checks)


static func _validate_order(order: Dictionary) -> String:
	for key in ["id", "customer"]:
		if not order.get(key) is String or order[key].strip_edges().is_empty():
			return "订单编号或客户无效"
	# JSON 数字以浮点数读入。只接受能按整数信用点展示的奖励。
	var reward = order.get("reward")
	if not _positive(reward) or int(reward) != reward:
		return "订单奖励无效"
	if not order.get("spec") is Dictionary or order["spec"].is_empty():
		return "订单缺少验收条件"
	var spec: Dictionary = order["spec"]
	for key in spec:
		if key not in CONDITIONS:
			return "订单含不支持的验收条件"
		if not _positive(spec[key]):
			return "订单验收数值无效"
	if spec.get("velocity_fps_min", 0.0) > spec.get("velocity_fps_max", INF):
		return "订单初速范围无效"
	return ""


static func _positive(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(value) and value > 0


static func _checks(spec: Dictionary, mass: float, moa: float, velocity: float) -> Array:
	var checks: Array = []
	if spec.has("group_moa_max"):
		var limit := float(spec["group_moa_max"])
		checks.append(_check_item("精度", moa, "MOA", "≤ %.1f" % limit, moa <= limit))
	if spec.has("mass_g_max"):
		var limit := float(spec["mass_g_max"])
		checks.append(_check_item("全重", mass, "g", "≤ %.0f" % limit, mass <= limit))
	if spec.has("velocity_fps_min") and spec.has("velocity_fps_max"):
		var low := float(spec["velocity_fps_min"])
		var high := float(spec["velocity_fps_max"])
		var ok := velocity >= low and velocity <= high
		checks.append(_check_item("初速", velocity, "fps", "%.0f–%.0f" % [low, high], ok))
	elif spec.has("velocity_fps_min"):
		var low := float(spec["velocity_fps_min"])
		checks.append(_check_item("初速", velocity, "fps", "≥ %.0f" % low, velocity >= low))
	elif spec.has("velocity_fps_max"):
		var high := float(spec["velocity_fps_max"])
		checks.append(_check_item("初速", velocity, "fps", "≤ %.0f" % high, velocity <= high))
	return checks


static func _check_item(label: String, actual: float, unit: String, limit: String, ok: bool) -> Dictionary:
	return {"label": label, "actual": actual, "unit": unit, "limit": limit, "pass": ok}


static func _outcome(status: String, reason: String, checks: Array = []) -> Dictionary:
	return {"status": status, "checks": checks, "reason": reason}
