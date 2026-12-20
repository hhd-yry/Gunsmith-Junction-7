extends SceneTree
## godot --headless --path game --script res://tests/order_tests.gd

const Evaluator := preload("res://sim/order_evaluator.gd")
const ORDER := {
	"id": "test", "customer": "测试客户", "reward": 900.0,
	"spec": {"group_moa_max": 6, "mass_g_max": 950, "velocity_fps_min": 1000, "velocity_fps_max": 1300},
}

var _count := 0
var _failed := 0


func _initialize() -> void:
	_test_boundaries()
	_test_invalid_orders()
	_test_bad_measurements()
	print("订单验收测试 %d 项，失败 %d 项" % [_count, _failed])
	quit(0 if _failed == 0 else 1)


func _test_boundaries() -> void:
	var pending := Evaluator.evaluate(ORDER, {}, false)
	_check("装配中不提前判定", pending.status == "incomplete" and pending.checks.is_empty())
	var accepted := Evaluator.evaluate(ORDER, _state(), true)
	_check("各项恰好达标", accepted.status == "passed" and accepted.checks == [
		{"label": "精度", "actual": 6.0, "unit": "MOA", "limit": "≤ 6.0", "pass": true},
		{"label": "全重", "actual": 950.0, "unit": "g", "limit": "≤ 950", "pass": true},
		{"label": "初速", "actual": 1000.0, "unit": "fps", "limit": "1000–1300", "pass": true},
	])
	_check("初速上限可通过", Evaluator.evaluate(ORDER, _state(1300), true).status == "passed")
	for velocity in [999.99, 1300.01]:
		var outside := Evaluator.evaluate(ORDER, _state(velocity), true)
		_check("按未舍入的初速验收 %s" % velocity, outside.status == "rejected" and not outside.checks[2]["pass"])
	var failed := Evaluator.evaluate(ORDER, _state(1000, 950.1, 6.001), true)
	_check("同时列出全部未达标项", failed.status == "rejected" and failed.checks.size() == 3
			and not failed.checks[0]["pass"] and not failed.checks[1]["pass"] and failed.checks[2]["pass"])
	_check("拒收后可重新验收", Evaluator.evaluate(ORDER, _state(), true).status == "passed")

	for key in ["velocity_fps_min", "velocity_fps_max"]:
		var order := ORDER.duplicate(true)
		order.spec = {key: 1000}
		var passed := Evaluator.evaluate(order, _state(), true)
		_check("单边包含端点 " + key, passed.status == "passed" and passed.checks.size() == 1)
		var bad := _state(999 if key == "velocity_fps_min" else 1001)
		_check("单边越界 " + key, Evaluator.evaluate(order, bad, true).status == "rejected")


func _test_invalid_orders() -> void:
	_invalid("空订单", {}, _state())
	for key in ORDER:
		var missing := ORDER.duplicate(true)
		missing.erase(key)
		_invalid("缺失 " + key, missing, _state())
	for patch in [
		{"id": "  "}, {"customer": 12}, {"customer": ""}, {"reward": true}, {"reward": "900"},
		{"reward": 0}, {"reward": -1}, {"reward": 1.5}, {"reward": INF}, {"spec": []}, {"spec": {}},
		{"spec": {"mass_g_max": 950, "unknown": 1}}, {"spec": {"velocity_fps_min": 2, "velocity_fps_max": 1}},
		{"spec": {"mass_g_max": "950"}}, {"spec": {"mass_g_max": true}}, {"spec": {"group_moa_max": -1}},
		{"spec": {"group_moa_max": NAN}}, {"spec": {"velocity_fps_max": INF}},
	]:
		_invalid("无效订单 " + str(patch), ORDER.merged(patch, true), _state())
	_check("开工前报告订单错误", Evaluator.evaluate({}, {}, false).status == "invalid")


func _test_bad_measurements() -> void:
	for state in [
		{}, {"mass": 950, "result": []}, {"mass": 950, "result": {}},
		_state(NAN), _state(1000, 0), _state(1000, 950, INF), _state("1000"), _state(1000, true),
	]:
		_invalid("数据异常 " + str(state), ORDER, state)


func _state(velocity = 1000, mass = 950, moa = 6) -> Dictionary:
	return {"mass": mass, "result": {"group_moa": moa, "muzzle_velocity_fps": velocity}}


func _invalid(label: String, order: Dictionary, state: Dictionary) -> void:
	var result := Evaluator.evaluate(order, state, true)
	_check(label, result.status == "invalid" and result.checks.is_empty() and not result.reason.is_empty())


func _check(label: String, ok: bool) -> void:
	_count += 1
	if not ok:
		_failed += 1
		print("FAIL  " + label)
