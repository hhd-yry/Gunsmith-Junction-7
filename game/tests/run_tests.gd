extends SceneTree
## 求解器无头测试。
##
## 运行方式：
##   godot --headless --path <项目目录> --script res://tests/run_tests.gd
##
## 退出码 0 = 全部通过，1 = 有失败。可直接接进 CI。

const Solver := preload("res://sim/ballistics.gd")

var _count := 0
var _failed := 0
var _balance: Dictionary


func _initialize() -> void:
	print("=== Gunsmith Junction-7 :: 求解器测试 ===")

	_balance = Solver.load_balance()
	if _balance.is_empty():
		print("FATAL: balance.json 读取失败")
		quit(1)
		return

	_test_default_config_is_sane()
	_test_velocity_monotonic()
	_test_velocity_saturation()
	_test_suppressor_overgasses()
	_test_heavier_buffer_undergasses()
	_test_ejection_clock_direction()
	_test_precision_degrades()
	_test_recoil_scales()
	_test_outputs_are_finite()
	_test_warnings_fire()
	_test_blowback_has_no_gas_warnings()
	_test_pistol_overrides()

	print("")
	if _failed == 0:
		print("全部通过（%d 项）" % _count)
		quit(0)
	else:
		print("失败 %d / %d" % [_failed, _count])
		quit(1)


# ── 测试用例 ────────────────────────────────────────────────

func _test_default_config_is_sane() -> void:
	print("\n[默认配置处于合理区间]")
	var r := _solve(_base_gun())
	var velocity := float(r["muzzle_velocity_fps"])
	var cycle := float(r["cycle_index"])
	var clock := float(r["ejection_clock"])
	var moa := float(r["group_moa"])

	_check("初速在 2400–3200 fps", velocity > 2400.0 and velocity < 3200.0, "%.0f" % velocity)
	_check("循环指数接近 1.0", absf(cycle - 1.0) < 0.25, "%.3f" % cycle)
	_check("抛壳钟点接近 3 点", absf(clock - 3.0) < 1.0, "%.2f" % clock)
	_check("精度在 1–3 MOA", moa > 1.0 and moa < 3.0, "%.2f" % moa)


func _test_velocity_monotonic() -> void:
	print("\n[初速随枪管长度单调递增]")
	var v254 := _velocity(254.0)
	var v406 := _velocity(406.0)
	var v610 := _velocity(610.0)

	_check("254mm < 406mm", v254 < v406, "%.0f / %.0f" % [v254, v406])
	_check("406mm < 610mm", v406 < v610, "%.0f / %.0f" % [v406, v610])


func _test_velocity_saturation() -> void:
	print("\n[超过饱和点后增益下降]")
	var v300 := _velocity(300.0)
	var v500 := _velocity(500.0)
	var v700 := _velocity(700.0)
	var v900 := _velocity(900.0)

	var gain_low := v500 - v300
	var gain_high := v900 - v700

	_check("短管段增益 > 超饱和段增益", gain_low > gain_high, "%.1f vs %.1f" % [gain_low, gain_high])


func _test_suppressor_overgasses() -> void:
	print("\n[消音器导致过气]")
	var plain := float(_solve(_base_gun())["cycle_index"])
	var suppressed := float(_solve(_base_gun({"suppressor": true}))["cycle_index"])

	_check("装消音器后循环指数上升", suppressed > plain, "%.3f → %.3f" % [plain, suppressed])


func _test_heavier_buffer_undergasses() -> void:
	print("\n[重缓冲导致欠气]")
	var light := float(_solve(_base_gun({"buffer_mass_g": 70.0}))["cycle_index"])
	var heavy := float(_solve(_base_gun({"buffer_mass_g": 160.0}))["cycle_index"])

	_check("缓冲越重循环指数越低", heavy < light, "%.3f / %.3f" % [light, heavy])


func _test_ejection_clock_direction() -> void:
	print("\n[抛壳时钟方向：过气靠前、欠气靠后]")
	var over := _solve(_base_gun({
		"barrel_length_mm": 254.0,
		"gas_system": "pistol",
		"suppressor": true,
		"buffer_mass_g": 60.0,
	}))
	var under := _solve(_base_gun({
		"barrel_length_mm": 406.0,
		"gas_system": "rifle",
		"buffer_mass_g": 160.0,
	}))

	var over_cycle := float(over["cycle_index"])
	var over_clock := float(over["ejection_clock"])
	var under_clock := float(under["ejection_clock"])

	_check("过气配置 cycle > 1.3", over_cycle > 1.3, "%.3f" % over_cycle)
	_check("过气时抛壳钟点 < 3", over_clock < 3.0, "%.2f" % over_clock)
	_check("欠气时抛壳钟点 > 3", under_clock > 3.0, "%.2f" % under_clock)


func _test_precision_degrades() -> void:
	print("\n[精度随部件品质下降]")
	var good := float(_solve(_base_gun({
		"barrel_quality": 0.95,
		"mount_rigidity": 0.95,
		"trigger_weight_g": 1200.0,
	}))["group_moa"])
	var bad := float(_solve(_base_gun({
		"barrel_quality": 0.30,
		"mount_rigidity": 0.40,
		"trigger_weight_g": 4500.0,
	}))["group_moa"])

	_check("劣质件 MOA 更大", bad > good, "%.2f vs %.2f" % [bad, good])


func _test_recoil_scales() -> void:
	print("\n[后坐符合动量守恒的单调性]")
	var short_velocity := float(_solve(_base_gun({"barrel_length_mm": 254.0}))["recoil_velocity_fps"])
	var long_velocity := float(_solve(_base_gun({"barrel_length_mm": 610.0}))["recoil_velocity_fps"])
	var heavy_gun := float(_solve(_base_gun({"total_mass_g": 5000.0}))["recoil_velocity_fps"])
	var light_gun := float(_solve(_base_gun({"total_mass_g": 2500.0}))["recoil_velocity_fps"])

	_check("长管初速更高 → 后坐更大", long_velocity > short_velocity, "%.2f vs %.2f" % [short_velocity, long_velocity])
	_check("枪越重 → 后坐越小", heavy_gun < light_gun, "%.2f vs %.2f" % [heavy_gun, light_gun])


func _test_outputs_are_finite() -> void:
	print("\n[极端输入不产生 NaN / Inf]")
	var cases := [
		_base_gun({"barrel_length_mm": 0.0, "buffer_mass_g": 0.0, "total_mass_g": 0.0}),
		_base_gun({"barrel_length_mm": 100000.0, "buffer_mass_g": 100000.0}),
		_base_gun({"barrel_quality": -5.0, "mount_rigidity": 99.0, "trigger_weight_g": -100.0}),
	]
	var keys := [
		"muzzle_velocity_fps",
		"cycle_index",
		"ejection_clock",
		"group_moa",
		"recoil_velocity_fps",
	]
	var ok := true
	for gun in cases:
		var result := _solve(gun)
		for key in keys:
			var value := float(result[key])
			if is_nan(value) or is_inf(value):
				ok = false
				print("    → %s 产生非法值：%s" % [key, str(value)])

	_check("所有输出均为有限数", ok)


func _test_warnings_fire() -> void:
	print("\n[故障警告]")
	var over := _solve(_base_gun({
		"barrel_length_mm": 254.0,
		"gas_system": "pistol",
		"suppressor": true,
		"buffer_mass_g": 60.0,
	}))
	var under := _solve(_base_gun({
		"barrel_length_mm": 406.0,
		"gas_system": "rifle",
		"buffer_mass_g": 160.0,
	}))
	var normal := _solve(_base_gun())

	_check("过气配置产生 OVERGASSED", (over["warnings"] as Array).has("OVERGASSED"), str(over["warnings"]))
	_check("欠气配置产生 UNDERGASSED", (under["warnings"] as Array).has("UNDERGASSED"), str(under["warnings"]))
	_check("正常配置无警告", (normal["warnings"] as Array).is_empty(), str(normal["warnings"]))


func _test_blowback_has_no_gas_warnings() -> void:
	print("\n[自由枪机不产生导气警告]")
	var r := _solve(_pistol_gun())
	var cycle := float(r["cycle_index"])
	var warnings: Array = r["warnings"]

	_check("自由枪机循环指数为 1.0", absf(cycle - 1.0) < 0.001, "%.3f" % cycle)
	_check("自由枪机不报 OVERGASSED", not warnings.has("OVERGASSED"), str(warnings))
	_check("自由枪机不报 UNDERGASSED", not warnings.has("UNDERGASSED"), str(warnings))


func _test_pistol_overrides() -> void:
	print("\n[枪械参数覆盖全局默认值]")
	var r := _solve(_pistol_gun())
	var velocity := float(r["muzzle_velocity_fps"])
	var moa := float(r["group_moa"])

	_check("9mm 手枪初速在 1000–1300 fps", velocity > 1000.0 and velocity < 1300.0, "%.0f" % velocity)
	_check("手枪 MOA 高于步枪基线", moa > 3.0, "%.2f" % moa)


# ── 工具 ────────────────────────────────────────────────────

func _pistol_gun() -> Dictionary:
	return {
		"action": "blowback",
		"barrel_length_mm": 114.0,
		"barrel_quality": 0.88,
		"trigger_weight_g": 2500.0,
		"mount_rigidity": 0.9,
		"total_mass_g": 830.0,
		"velocity_base_fps": 950.0,
		"velocity_gain_per_mm": 1.6,
		"velocity_saturation_mm": 300.0,
		"ammo_base_moa": 3.0,
	}

func _base_gun(overrides := {}) -> Dictionary:
	var gun := {
		"barrel_length_mm": 406.0,
		"gas_system": "carbine",
		"buffer_mass_g": 95.0,
		"suppressor": false,
		"barrel_quality": 0.85,
		"mount_rigidity": 0.85,
		"trigger_weight_g": 2400.0,
		"total_mass_g": 3200.0,
	}
	gun.merge(overrides, true)
	return gun


func _solve(gun: Dictionary) -> Dictionary:
	return Solver.solve(gun, _balance)


func _velocity(barrel_mm: float) -> float:
	return float(_solve(_base_gun({"barrel_length_mm": barrel_mm}))["muzzle_velocity_fps"])


func _check(name: String, ok: bool, detail := "") -> void:
	_count += 1
	if ok:
		print("  PASS  " + name)
	else:
		_failed += 1
		print("  FAIL  " + name + ("" if detail.is_empty() else "  → " + detail))
