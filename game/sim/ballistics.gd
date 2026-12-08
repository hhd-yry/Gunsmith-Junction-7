class_name Ballistics
extends RefCounted
## 弹道与自动循环求解器。
##
## 铁律：本文件不引用任何 Node、不播放音效、不碰场景树。
## 给定一份装配配置和一份数值表，返回一份可测试的结果字典。
##
## 输入 gun 字典（缺省字段有默认值）：
##   barrel_length_mm : float   枪管长度（毫米）
##   gas_system       : String  pistol / carbine / mid / rifle
##   gas_port_mm      : float   导气孔距弹膛距离（毫米），优先于 gas_system
##   buffer_mass_g    : float   缓冲组件质量（克）
##   suppressor       : bool    是否装消音器
##   barrel_quality   : float   枪管真实品质 0..1
##   mount_rigidity   : float   镜座刚性 0..1
##   trigger_weight_g : float   扳机力（克）
##   total_mass_g     : float   全枪质量（克）
##
## 输出：
##   muzzle_velocity_fps / cycle_index / ejection_clock /
##   group_moa / recoil_velocity_fps / gas_index / warnings

const BALANCE_PATH := "res://data/balance.json"

## 常见导气系统相对弹膛的位置（毫米）。真实枪械是区间，这里取代表值。
const GAS_SYSTEM_MM := {
	"pistol": 100.0,
	"carbine": 178.0,
	"mid": 254.0,
	"rifle": 330.0,
}


static func load_balance() -> Dictionary:
	var text := FileAccess.get_file_as_string(BALANCE_PATH)
	if text.is_empty():
		push_error("无法读取数值表：" + BALANCE_PATH)
		return {}
	var parsed = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed
	push_error("数值表格式错误：" + BALANCE_PATH)
	return {}


static func solve(gun: Dictionary, balance: Dictionary) -> Dictionary:
	var ball: Dictionary = balance.get("ballistics", {})
	var gas: Dictionary = balance.get("gas", {})
	var prec: Dictionary = balance.get("precision", {})
	var ammo: Dictionary = balance.get("ammo", {})

	# 自动方式：gas（导气） / blowback（自由枪机） / recoil（管退）
	var action := str(gun.get("action", "gas"))

	# ── 初速 ──────────────────────────────────────────────
	# 枪与弹药可以覆盖全局默认值：手枪弹的初速基线远低于步枪弹
	var barrel_mm := float(gun.get("barrel_length_mm", 406.0))
	var saturation_mm := float(gun.get("velocity_saturation_mm", ball.get("velocity_saturation_mm", 620.0)))
	var saturation_factor := float(ball.get("velocity_saturation_factor", 0.15))
	var effective_mm := (
		minf(barrel_mm, saturation_mm)
		+ maxf(0.0, barrel_mm - saturation_mm) * saturation_factor
	)
	var velocity := (
		float(gun.get("velocity_base_fps", ball.get("velocity_base_fps", 2200.0)))
		+ float(gun.get("velocity_gain_per_mm", ball.get("velocity_gain_per_mm", 1.35))) * effective_mm
	)

	# ── 导气与循环 ────────────────────────────────────────
	var clock_center := float(gas.get("ejection_clock_center", 3.0))
	var clock_unit := float(gas.get("ejection_clock_per_cycle_unit", 4.0))
	var gas_index := 0.0
	var cycle_index := 1.0
	var ejection_clock := clock_center

	if action == "gas":
		var reference_port := float(gas.get("gas_port_reference_mm", 178.0))
		var port_mm := _resolve_gas_port(gun, reference_port)
		# 导气孔越靠近弹膛，弹头经过时压力越高 → 气量越大
		var pressure_ratio := clampf(reference_port / maxf(port_mm, 40.0), 0.30, 2.50)
		var suppressor_bonus := (
			float(gas.get("suppressor_gas_bonus", 0.35))
			if bool(gun.get("suppressor", false))
			else 0.0
		)
		gas_index = pressure_ratio * (1.0 + suppressor_bonus)

		var reference_buffer := float(gas.get("buffer_mass_reference_g", 95.0))
		var buffer_mass := float(gun.get("buffer_mass_g", reference_buffer))
		cycle_index = gas_index / maxf(buffer_mass / reference_buffer, 0.05)

		# 过气 → 抛壳靠前（1–2 点）；欠气 → 抛壳靠后（5–6 点）；3 点为理想
		ejection_clock = clampf(
			clock_center - (cycle_index - 1.0) * clock_unit,
			1.0,
			7.0
		)
	# 自由枪机 / 管退式没有导气环节：循环由弹簧与套筒质量决定，
	# 不参与导气诊断，直接视为正常。后续 M1 再补独立的循环模型。

	# ── 精度 ──────────────────────────────────────────────
	var barrel_quality := clampf(float(gun.get("barrel_quality", 0.8)), 0.0, 1.0)
	var mount_rigidity := clampf(float(gun.get("mount_rigidity", 0.8)), 0.0, 1.0)
	var trigger_g := float(gun.get("trigger_weight_g", 2500.0))

	var moa := float(gun.get("ammo_base_moa", prec.get("ammo_base_moa", 1.1)))
	moa += float(prec.get("barrel_quality_term_moa", 2.4)) * (1.0 - barrel_quality)
	moa += float(prec.get("mount_rigidity_term_moa", 1.2)) * (1.0 - mount_rigidity)
	moa += float(prec.get("trigger_weight_penalty_moa_per_kg", 0.35)) * (trigger_g / 1000.0)

	# ── 后坐 ──────────────────────────────────────────────
	var gun_mass_g := maxf(float(gun.get("total_mass_g", 3200.0)), 500.0)
	var bullet_mass := float(ammo.get("bullet_mass_g", 3.4))
	var charge_mass := float(ammo.get("charge_mass_g", 1.5))
	var gas_velocity := float(ammo.get("gas_velocity_fps", 4000.0))
	var projectile_momentum := bullet_mass * velocity
	var gas_momentum := charge_mass * gas_velocity
	var recoil_fps := (projectile_momentum + gas_momentum) / gun_mass_g

	return {
		"muzzle_velocity_fps": velocity,
		"gas_index": gas_index,
		"cycle_index": cycle_index,
		"ejection_clock": ejection_clock,
		"group_moa": moa,
		"recoil_velocity_fps": recoil_fps,
		"warnings": _collect_warnings(action, cycle_index, moa, balance),
	}


static func _resolve_gas_port(gun: Dictionary, fallback: float) -> float:
	if gun.has("gas_port_mm"):
		return float(gun["gas_port_mm"])
	var system := str(gun.get("gas_system", "carbine"))
	return float(GAS_SYSTEM_MM.get(system, fallback))


static func _collect_warnings(
	action: String,
	cycle_index: float,
	moa: float,
	balance: Dictionary
) -> Array[String]:
	var gas: Dictionary = balance.get("gas", {})
	var prec: Dictionary = balance.get("precision", {})
	var out: Array[String] = []

	if is_nan(cycle_index) or is_nan(moa):
		out.append("INVALID_INPUT")
		return out

	# 只有导气式才有过气/欠气的问题
	if action == "gas":
		if cycle_index > float(gas.get("overgassed_threshold", 1.30)):
			out.append("OVERGASSED")
		elif cycle_index < float(gas.get("undergassed_threshold", 0.70)):
			out.append("UNDERGASSED")

	if moa > float(prec.get("poor_precision_threshold_moa", 3.0)):
		out.append("POOR_PRECISION")

	return out
