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


func _ready() -> void:
	layer = 5
	var bar := ColorRect.new()
	bar.color = Color("#112121")
	bar.position = Vector2(0, 489)
	bar.size = Vector2(960, 51)
	add_child(bar)
	_cash = _label(17, 140, GOLD)
	_lot = _label(145, 217, TEXT)
	_finish = _button("finish", 366, 94)
	_finish.text = "定制  C"
	_shop = _button("shop", 468, 96)
	_stock = _button("stock", 572, 123)
	_ledger = _button("ledger", 703, 100)
	_submit = _button("submit", 811, 134)


func render(model: Dictionary, lot: Dictionary, completed: bool, save_problem: bool) -> void:
	_cash.text = "余额  %d" % model.balance
	_finish.disabled = not model.has("studio")
	_lot.add_theme_color_override("font_color", TEXT)
	if lot.is_empty():
		_lot.text = "弹匣待采购   /   客供 8 件"
	else:
		var grade: String = {"unknown": "未检测", "pass": "合格", "fail": "不合格"}[lot.quality]
		_lot.text = "%s   %s   ·   %s" % [lot.id, lot.name, grade]
		_lot.add_theme_color_override("font_color", Color("#ff9c80") if lot.quality == "fail" else TEXT)
	if save_problem:
		_lot.text = "本轮尚未存档，请检查保存位置"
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
	if model.get("needs_service", false):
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
	button.pressed.connect(func() -> void: navigate.emit(key))
	add_child(button)
	return button
