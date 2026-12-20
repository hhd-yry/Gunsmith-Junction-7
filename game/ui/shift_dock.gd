extends CanvasLayer
## 工位底栏。持有界面元素，交易操作统一转交给 Workshop。

signal navigate(destination: String)
const GOLD := Color("#f5c27b")
const TEXT := Color("#f5efdc")
const BOX := Color("#213c39")
var _cash: Label
var _lot: Label
var _shop: Button
var _stock: Button
var _submit: Button
var _ledger: Button
var _finish: Button
var _mods: Button
var _range: Button
var _must_test := false


func _ready() -> void:
	layer = 5
	var bar := ColorRect.new()
	bar.color = Color("#112121")
	bar.position = Vector2(0, 489)
	bar.size = Vector2(960, 51)
	add_child(bar)
	_cash = _label(15, 112, GOLD)
	_lot = _label(133, 199, TEXT)
	_shop = _button("shop", 336, 74)
	_stock = _button("stock", 416, 90)
	_mods = _button("mods", 512, 75)
	_mods.text = "改装  M"
	_mods.add_theme_color_override("font_color", Color("#91dfbc"))
	_finish = _button("finish", 593, 75)
	_finish.text = "定制  C"
	_range = _button("range", 674, 78)
	_range.add_theme_color_override("font_color", Color("#91dfbc"))
	_ledger = _button("ledger", 758, 74)
	_submit = _button("submit", 838, 107)


func render(model: Dictionary, lot: Dictionary, completed: bool, save_problem: bool) -> void:
	_cash.text = "余额  %d" % model.balance
	_finish.disabled = not model.has("studio")
	_mods.visible = not model.get("build", {}).is_empty()
	_stock.size.x = 90 if _mods.visible else 171
	var trial: Dictionary = model.get("range", {})
	var passed: bool = trial.get("phase") == "passed"
	_must_test = not model.settled and trial.get("required", false)
	_range.disabled = trial.is_empty() or (model.settled and not passed)
	_range.text = "靶纸  R" if passed else "试射  R"
	_lot.add_theme_color_override("font_color", TEXT)
	if lot.is_empty():
		_lot.text = "弹匣待采购   /   客供 8 件"
	else:
		var grade: String = {"unknown": "未检测", "pass": "合格", "fail": "不合格"}[lot.quality]
		_lot.text = "%s  %s  ·  %s" % [lot.id, lot.name, grade]
		_lot.add_theme_color_override("font_color", Color("#ff9c80") if lot.quality == "fail" else TEXT)
	if save_problem:
		_lot.text = "未存档，请检查保存位置"
		_lot.add_theme_color_override("font_color", Color("#ff9c80"))
	_shop.text = "采购  B"
	_stock.text = "库存 %d   I" % model.stock.size()
	_ledger.text = "账单  L"
	_shop.disabled = model.settled
	_stock.disabled = model.settled
	_submit.disabled = not completed
	_submit.text = "下一单  N" if model.settled else "交付  T"
	if model.settled and not model.get("campaign", {}).get("story", {}).is_empty():
		_submit.text = "回应来信  N"
	if _must_test:
		# 新返修单整件到店，场景可能会在拆检前禁用直接交付，但仍允许试射。
		_submit.disabled = not completed and model.progress != 9
		match trial.phase:
			"firing": _submit.text = "继续试射"
			"diagnose": _submit.text = "故障诊断"
			"repair": _submit.text = "查看维修"
			_: _submit.text = "去试射" if trial.get("attempt", 1) == 1 else "去复检"
	elif model.get("needs_service", false):
		_submit.text = "待拆检"


func _label(x: int, width: int, color: Color) -> Label:
	var label := Label.new()
	label.position = Vector2(x, 489)
	label.size = Vector2(width, 51)
	label.clip_text = true
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", color)
	add_child(label)
	return label


func _button(key: String, x: int, width: int) -> Button:
	var button := Button.new()
	button.name = key
	button.position = Vector2(x, 496)
	button.size = Vector2(width, 37)
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_size_override("font_size", 14)
	var active := key == "submit"
	for state in ["normal", "hover", "pressed", "disabled"]:
		var style := StyleBoxFlat.new()
		var tint := GOLD if active else BOX
		if state == "hover":
			tint = tint.lightened(0.13)
		elif state == "pressed":
			tint = tint.darkened(0.2)
		elif state == "disabled":
			tint = Color("#192d2c")
		style.bg_color = tint
		button.add_theme_stylebox_override(state, style)
		var property := "font_color" if state == "normal" else "font_" + str(state) + "_color"
		button.add_theme_color_override(property, Color("#93aaa4") if state == "disabled" else (Color("#192824") if active else TEXT))
	button.pressed.connect(func() -> void: navigate.emit("range" if key == "submit" and _must_test else key))
	add_child(button)
	return button
