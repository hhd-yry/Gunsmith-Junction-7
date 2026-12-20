extends CanvasLayer
## 960 × 540 工位界面。只展示当前订单与验收结果，所有输入由工位处理。

const PAPER := Color("#f2ecda")
const MUTED := Color("#bdb9a9")
const GOLD := Color("#f3be70")
const GOOD := Color("#9fd7b5")
const BAD := Color("#ff9a7b")
const INK := Color("#181b1bf7")
const RULE := Color("#4a4b43")
const MODES := {
	"idle": ["装配", "左键拖装      F  检视      Esc  撤销上一步"],
	"held": ["拿取", "拖到高亮位置松手      右键  取消"],
	"part": ["零件检视", "左键拖动旋转      F  或右键  放回"],
	"frame": ["整枪检视", "左键拖动旋转      右键  拆下一件      F  返回"],
	"busy": ["装配中", "请稍候"],
	"delivered": ["交付完成", "左键拖动旋转      R  重玩本单"],
}

var readout: RichTextLabel
var message: Label
var trading := false
var lot_quality := ""
var needs_service := false
var trial: Dictionary = {}
var build: Dictionary = {}
var _mode_title: Label
var _hint: Label
var _faction: Label
var _reward: Label
var _customer: Label
var _family: Label
var _request: Label
var _progress: Label
var _fill: ColorRect
var _metrics: Control
var _columns: Array[Label] = []
var _notes: Label
var _tip: Label


func _ready() -> void:
	name = "WorkbenchHUD"
	_build_order()
	var bar := _box(self, Rect2(14, 12, 590, 36), INK)
	_mode_title = _label(bar, Rect2(13, 0, 70, 36), 14, GOLD)
	_box(bar, Rect2(88, 9, 1, 18), RULE)
	_hint = _label(bar, Rect2(103, 0, 402, 36), 13, PAPER)
	_label(bar, Rect2(505, 0, 70, 36), 13, MUTED, HORIZONTAL_ALIGNMENT_RIGHT).text = "F11  全屏"
	set_mode("idle")

	message = _label(self, Rect2(22, 468, 658, 62), 16, GOLD)
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.add_theme_color_override("font_outline_color", Color("#111313"))
	message.add_theme_constant_override("outline_size", 4)

	_tip = _label(self, Rect2(0, 0, 0, 32), 14, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var background := StyleBoxFlat.new()
	background.bg_color = INK
	background.border_width_left = 3
	background.border_color = GOLD
	_tip.add_theme_stylebox_override("normal", background)
	_tip.hide()


func _build_order() -> void:
	var panel := _box(self, Rect2(700, 32, 246, 450), INK)
	_box(panel, Rect2(0, 0, 246, 3), GOLD)
	_faction = _label(panel, Rect2(16, 15, 108, 21), 13, GOLD)
	_reward = _label(panel, Rect2(126, 15, 104, 21), 13, MUTED, HORIZONTAL_ALIGNMENT_RIGHT)
	_customer = _label(panel, Rect2(16, 41, 214, 32), 21, PAPER)
	_family = _label(panel, Rect2(114, 42, 116, 32), 14, GOOD, HORIZONTAL_ALIGNMENT_RIGHT)
	_request = _label(panel, Rect2(16, 80, 214, 48), 14, MUTED)
	_request.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_request.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_box(panel, Rect2(16, 136, 214, 1), RULE)
	_label(panel, Rect2(16, 147, 120, 25), 14, PAPER).text = "装配进度"
	_progress = _label(panel, Rect2(139, 147, 91, 25), 15, PAPER, HORIZONTAL_ALIGNMENT_RIGHT)
	_box(panel, Rect2(16, 179, 214, 4), RULE)
	_fill = _box(panel, Rect2(16, 179, 0, 4), GOLD)

	readout = RichTextLabel.new()
	_place(readout, panel, Rect2(16, 198, 214, 236))
	readout.bbcode_enabled = true
	readout.scroll_active = false
	readout.add_theme_font_size_override("normal_font_size", 14)
	readout.add_theme_font_size_override("bold_font_size", 14)
	readout.add_theme_font_override("bold_font", readout.get_theme_font("normal_font"))
	readout.add_theme_color_override("default_color", PAPER)
	readout.add_theme_constant_override("line_separation", 5)

	_metrics = Control.new()
	_place(_metrics, panel, Rect2(16, 261, 214, 177))
	_box(_metrics, Rect2(0, 0, 214, 1), RULE)
	# 四行，首行为表头，后三行按合同顺序展示。装配未完成时不填估算列。
	for i in 4:
		var y := 10 + 32 * i
		var color := MUTED if i == 0 else PAPER
		_columns.append(_label(_metrics, Rect2(0, y, 52, 25), 13, color))
		_columns.append(_label(_metrics, Rect2(52, y, 53, 25), 13, color, HORIZONTAL_ALIGNMENT_RIGHT))
		_columns.append(_label(_metrics, Rect2(109, y, 105, 25), 13, color, HORIZONTAL_ALIGNMENT_RIGHT))
	_box(_metrics, Rect2(0, 142, 214, 1), RULE)
	_notes = _label(_metrics, Rect2(0, 148, 214, 28), 13, MUTED)


func set_mode(mode: String) -> void:
	var hints: Array = MODES.get(mode, MODES.idle)
	_mode_title.text = hints[0]
	_hint.text = hints[1]
	if trading and mode == "delivered":
		_hint.text = "左键旋转成品      L  查看账单      N  下一单"
	if mode != "idle" and _tip != null:
		_tip.hide()


func show_tip(text: String, anchor: Vector2) -> void:
	if text.is_empty():
		_tip.hide()
		return
	if _tip.text != text:
		_tip.text = text
		var font := _tip.get_theme_font("font")
		var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
		_tip.size.x = minf(ceilf(width) + 26, 670.0)
	var x := clampf(anchor.x - _tip.size.x / 2.0, 8, 690 - _tip.size.x)
	var y := anchor.y - 65 if anchor.y >= 120 else anchor.y + 28
	_tip.position = Vector2(x, clampf(y, 56, 426)).round()
	_tip.show()


func render(
		order: Dictionary, current: int, total: int, next_label: String, state: Dictionary,
		evaluation: Dictionary, delivered: bool, detail: String
) -> void:
	var status := str(evaluation.get("status", "invalid"))
	var complete := total > 0 and current == total and status in ["passed", "rejected"]
	var faction := str(order.get("faction", ""))
	_faction.text = "订单" if faction.is_empty() else "订单  /  " + faction
	_reward.text = "%d 信用点" % int(order.reward) if status != "invalid" and order.has("reward") else ""
	_customer.text = str(order.get("customer", "无有效订单"))
	_customer.size.x = 214 if build.is_empty() else 98
	_family.text = "" if build.is_empty() else "%s   M" % build.name
	_request.text = str(order.get("flavor", ""))
	_progress.text = "%d  /  %d" % [current, total]
	_fill.size.x = roundf(214.0 * clampf(float(current) / maxi(1, total), 0, 1))
	_fill.color = GOOD if delivered else GOLD
	_metrics.visible = detail.is_empty()
	if not detail.is_empty():
		readout.text = _headline("零件检视", GOLD) + "\n" + detail
		return

	if status == "invalid":
		readout.text = _headline("订单无效", BAD) + str(evaluation.get("reason", "请检查订单数据"))
		_metrics.hide()
		return
	if not complete:
		readout.text = _headline("下一步   " + next_label, GOLD) + (
			"尚未装全   ·   已装 %.0f g" % float(state.get("mass", 0)))
	elif delivered:
		readout.text = _headline("已交付", GOOD) + "订单验收通过"
	elif trial.get("required", false):
		match trial.phase:
			"diagnose": readout.text = _headline("试射异常", BAD) + "按 R 查看靶纸，定位故障"
			"repair": readout.text = _headline("故障已定位", BAD) + "R  维修    I  更换库存"
			"firing": readout.text = _headline("试射中", GOLD) + "按 R 继续试射"
			_:
				if trial.get("attempt", 1) == 1 and trial.get("service", false):
					readout.text = _headline("返修待诊断", GOLD) + "按 R 试射三发，排查故障"
				else:
					readout.text = _headline("等待复检", GOLD) + "按 R 试射三发后验收"
	elif needs_service:
		readout.text = _headline("返修  ·  拆检旧件", GOLD) + "右键拆下，重新装入或换货"
	elif trial.get("phase") == "passed":
		readout.text = _headline("试射通过   +%d" % trial.bonus, GOOD) + "R  查看靶纸    T  交付"
	elif trading and lot_quality == "fail":
		readout.text = _headline("库存件不合格", BAD) + "R  试射诊断    I  更换"
	elif status == "rejected":
		var failed := PackedStringArray()
		for check in evaluation.checks:
			if not check["pass"]:
				failed.append(check.label)
		readout.text = _headline("验收未通过", BAD) + "未达标   " + "、".join(failed)
	elif trading and lot_quality == "unknown":
		readout.text = _headline("批次待验", GOLD) + "R  试射    I  检测    T  交付"
	else:
		var tip := "按 T 交付订单" if trial.is_empty() else "R  试射赚加付    T  交付"
		readout.text = _headline("装配完成", GOOD) + tip
	_render_metrics(order, state, evaluation, complete)


func _render_metrics(order: Dictionary, state: Dictionary, evaluation: Dictionary, complete: bool) -> void:
	# 经营工位展示当前方案，独立练习场保留原合同指标。
	if build.has("equipped"):
		_columns[0].text = "改装位"
		_columns[1].text = "点数"
		_columns[2].text = "当前配件"
		for i in 3:
			var part: Dictionary = build.equipped[i]
			var base := 3 * (i + 1)
			_columns[base].text = part.slot
			_columns[base+1].text = str(part.points)
			_columns[base+1].add_theme_color_override("font_color", GOOD if part.points else MUTED)
			_columns[base+2].text = part.label
		_notes.text = "红区 %d%%     改装净额 %+d" % [build.zone,build.bonus-build.fee]
		return
	var checks: Array = evaluation.get("checks", [])
	if not complete and checks.is_empty():
		checks = _requirements(order.get("spec", {}))
	_columns[0].text = "项目"
	_columns[1].text = "估算" if complete else ""
	_columns[2].text = "验收要求"
	for i in 3:
		var index := (i + 1) * 3
		if i >= checks.size():
			for j in 3:
				_columns[index + j].text = ""
			continue
		var item: Dictionary = checks[i]
		var unit := str(item.get("unit", ""))
		_columns[index].text = str(item.label)
		_columns[index + 2].text = "%s %s" % [item.limit, unit]
		var actual := _columns[index + 1]
		actual.text = ""
		if complete:
			var fmt := "%.2f" if unit == "MOA" else "%.0f"
			actual.text = fmt % float(item.actual)
			actual.add_theme_color_override("font_color", GOOD if item["pass"] else BAD)
	if complete:
		var result: Dictionary = state.get("result", {})
		_notes.text = "后坐   %.2f fps" % float(result.recoil_velocity_fps) if result.has("recoil_velocity_fps") else ""
	else:
		_notes.text = "装配完成后显示整枪读数"


## 未完成的装配可以没有验收结果，此时只显示合同规定的上下限。
func _requirements(spec: Dictionary) -> Array:
	var rows := []
	if spec.has("group_moa_max"):
		rows.append({"label": "精度", "unit": "MOA", "limit": "≤ %.1f" % spec.group_moa_max})
	if spec.has("mass_g_max"):
		rows.append({"label": "全重", "unit": "g", "limit": "≤ %.0f" % spec.mass_g_max})
	var low = spec.get("velocity_fps_min")
	var high = spec.get("velocity_fps_max")
	if low != null or high != null:
		var limit: String
		if low != null and high != null:
			limit = "%.0f–%.0f" % [low, high]
		else:
			limit = "≥ %.0f" % low if low != null else "≤ %.0f" % high
		rows.append({"label": "初速", "unit": "fps", "limit": limit})
	return rows


func _headline(text: String, color: Color) -> String:
	return "[font_size=18][color=#%s]%s[/color][/font_size]\n" % [color.to_html(false), text]


func _place(control: Control, parent: Node, rect: Rect2) -> void:
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	control.position = rect.position
	control.size = rect.size
	parent.add_child(control)


func _box(parent: Node, rect: Rect2, color: Color) -> ColorRect:
	var box := ColorRect.new()
	box.color = color
	_place(box, parent, rect)
	return box


func _label(
		parent: Node, rect: Rect2, font_size: int, color: Color,
		alignment := HORIZONTAL_ALIGNMENT_LEFT
) -> Label:
	var label := Label.new()
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.horizontal_alignment = alignment
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	_place(label, parent, rect)
	return label
