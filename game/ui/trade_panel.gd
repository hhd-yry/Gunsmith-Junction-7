extends CanvasLayer
## 交易终端只接收可公开的信息。交易、结算和工位切换均由场景协调器处理。

signal action(kind: String, id: String)

const BG := Color("#0e1b1c")
const PANEL := Color("#192c2c")
const RAISED := Color("#233c3a")
const RULE := Color("#36504d")
const INK := Color("#162222")
const TEXT := Color("#f5efdc")
const DIM := Color("#acc1b9")
const GOLD := Color("#f5c27b")
const GREEN := Color("#91dfbc")
const RED := Color("#ff9c80")
const PAGE_SIZE := 4

var _screen: ColorRect
var _page := 0
var _model: Dictionary
var _tab := ""
var _notice := ""
var _chosen: Dictionary
var _locked := false
var confirming := false


func _ready() -> void:
	layer = 20
	hide()


func present(model: Dictionary, tab: String, notice: String) -> void:
	confirming = false
	if _tab != tab or _model.get("round_no") != model.round_no:
		_page = 0
	_model = model
	_tab = "ledger" if model.settled else tab
	_notice = notice
	_chosen = {}
	for row in model.stock:
		if row.id == model.selected_id:
			_chosen = row
			break
	_locked = _chosen.get("credit", false)
	_redraw()
	show()


func _redraw() -> void:
	if _screen != null:
		remove_child(_screen)
		_screen.queue_free()
	_screen = ColorRect.new()
	_screen.size = Vector2(960, 540)
	_screen.color = BG
	_screen.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_screen)
	if confirming:
		_confirm_restart()
		return
	_header()
	match _tab:
		"shop": _shop()
		"stock": _inventory()
		"ledger": _ledger()
	_footer()


func _header() -> void:
	# 道岔标记与工坊名
	_rect(0, 0, 960, 76, PANEL)
	_rect(26, 19, 38, 38, GOLD)
	_line([Vector2(38, 27), Vector2(38, 49)], INK, 3)
	_line([Vector2(38, 45), Vector2(52, 31), Vector2(52, 27)], INK, 3)
	_text("旧七号道岔", 78, 20, 142, 36, 23)
	_rect(242, 17, 1, 42, RULE)
	_text("工单  %02d" % _model.round_no, 268, 11, 220, 23, 13, DIM)
	_text(_model.customer, 268, 34, 225, 31, 18)
	_text("交付酬金", 518, 11, 136, 23, 13, DIM)
	_text("%d 信用点" % _model.reward, 518, 34, 168, 31, 18)
	_rect(716, 17, 1, 42, RULE)
	_text("工坊余额  /  信用点", 732, 11, 200, 23, 13, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_text(str(_model.balance), 732, 31, 200, 34, 25, GOLD, HORIZONTAL_ALIGNMENT_RIGHT)

	_rect(26, 123, 908, 1, RULE)
	var tabs := {"shop": "采购", "stock": "库存  %d" % _model.stock.size(), "ledger": "账单"}
	var x := 26
	for key in tabs:
		var active: bool = key == _tab
		var tab_button := _button(tabs[key], key, "", x, 81, 108, 40, "tab", _model.settled or active)
		if active:
			tab_button.add_theme_color_override("font_disabled_color", GOLD)
			_rect(x, 121, 108, 3, GOLD)
		x += 110
	var hint := "客户自备 8 件，只需选购 1 个弹匣"
	if _tab == "stock":
		hint = "选用的弹匣将送至工位，未用库存留至下一单"
	elif _tab == "ledger":
		hint = "本单已结算" if _model.settled else "交付后结算酬金"
	var width := 428 if _tab == "ledger" else 562
	_text(hint, 370, 81, width, 40, 14, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	if _tab == "ledger":
		_button("重新开局", "ask_restart", "", 820, 84, 114, 34)


func _confirm_restart() -> void:
	_rect(200, 141, 560, 258, PANEL)
	_rect(200, 141, 560, 3, GOLD)
	_text("重新开局？", 232, 166, 450, 40, 24, GOLD)
	_text("当前第 %d 单，余额 %d 信用点。" % [_model.round_no, _model.balance], 232, 218, 490, 28, 16)
	_text("确认后会覆盖本地进度，清空库存和账单，从第一单开始。", 232, 250, 496, 28, 15, DIM)
	_button("确认重新开局", "restart", "", 232, 316, 218, 49)
	_button("继续当前进度    Esc", "ledger", "", 465, 316, 263, 49, "primary")


func _shop() -> void:
	# 两家报价位置固定，买完左侧后，另一家的按钮不能跳到鼠标下。
	var standard_price := int(_model.get("credit_price", 0))
	var vendors := {}
	for offer in _model.offers:
		vendors[offer.source] = offer
	for source in ["standard", "market"]:
		var x := 26 if source == "standard" else 490
		_rect(x, 144, 444, 243, PANEL)
		_vendor_mark(x + 20, 165, source)
		if not vendors.has(source):
			var sold := "原厂件已售罄" if source == "standard" else "散货已售罄"
			_text(sold, x + 82, 161, 300, 32, 20, DIM)
			_text("下一单补货", x + 83, 193, 250, 23, 14, DIM)
			_rect(x + 20, 229, 404, 1, RULE)
			_text("请在库存中查看已购弹匣", x + 20, 242, 404, 35, 15, DIM)
			continue
		var row: Dictionary = vendors[source]
		if source == "standard":
			standard_price = row.price
		_text(row.name, x + 82, 161, 180, 32, 21)
		_text("批次  " + row.id, x + 83, 193, 170, 23, 14, DIM)
		_text(str(row.price), x + 274, 156, 148, 38, 27, GOLD, HORIZONTAL_ALIGNMENT_RIGHT)
		_text("信用点 / 件", x + 274, 193, 148, 23, 13, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
		_rect(x + 20, 229, 404, 1, RULE)
		_quality(row, x + 20, 244)
		var clue := _text(row.clue, x + 118, 237, 306, 48, 14, TEXT)
		clue.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_text("回收价  %d" % row.salvage, x + 20, 284, 400, 25, 13, DIM)
		if _locked:
			_text("赊领期间暂停采购", x + 20, 323, 404, 44, 14, DIM, HORIZONTAL_ALIGNMENT_CENTER)
			continue
		if row.quality == "unknown":
			_button("检测  −%d" % row.fee, "test", row.id, x + 20, 323, 164, 44, "normal", row.fee > _model.balance)
		else:
			var tested := "原厂认证" if row.source == "standard" else "本批次已检测"
			_text(tested, x + 20, 323, 164, 44, 14, DIM, HORIZONTAL_ALIGNMENT_CENTER)
		var shortfall: bool = row.price > _model.balance
		var title := "余额不足" if shortfall else "购买  −%d" % row.price
		if row.quality == "fail":
			_text("不合格，已停止出售", x + 196, 323, 228, 44, 14, RED, HORIZONTAL_ALIGNMENT_CENTER)
		else:
			_button(title, "buy", row.id, x + 196, 323, 228, 44, "primary", shortfall)
	_selection()
	if _locked:
		_text("本单须使用赊领件，交付时扣除货款", 502, 400, 430, 38, 14, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	elif _model.can_credit:
		var cost := "交付扣 %d" % standard_price if standard_price > 0 else "交付扣货款"
		_button("赊领原厂件  ·  " + cost, "credit", "", 634, 400, 300, 38)
	elif not vendors.has("market") or vendors.market.quality != "unknown":
		_text("本单每个货源只提供一件弹匣", 502, 400, 430, 38, 14, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	else:
		_text("可先检测再购买，检测费单独收取", 502, 400, 430, 38, 14, DIM, HORIZONTAL_ALIGNMENT_RIGHT)


func _selection() -> void:
	if _chosen.is_empty():
		_text("工位尚未选用弹匣", 28, 400, 465, 38, 15, DIM)
	else:
		var title := "工位选用    %s   /   %s" % [_chosen.name, _chosen.id]
		_text(title, 28, 400, 270, 38, 15, GOLD)
		_quality(_chosen, 310, 405)


func _inventory() -> void:
	var stock: Array = _model.stock
	var pages := maxi(1, ceili(float(stock.size()) / PAGE_SIZE))
	_page = clampi(_page, 0, pages - 1)
	_text("来源与批次", 42, 133, 245, 28, 13, DIM)
	_text("品质", 310, 133, 90, 28, 13, DIM)
	_text("购入价", 418, 133, 90, 28, 13, DIM)
	_text("库存操作", 538, 133, 224, 28, 13, DIM)
	if stock.is_empty():
		_text("库存为空，请在采购页选购弹匣", 26, 182, 908, 160, 18, DIM, HORIZONTAL_ALIGNMENT_CENTER)
	for i in mini(PAGE_SIZE, stock.size() - _page * PAGE_SIZE):
		var row: Dictionary = stock[_page * PAGE_SIZE + i]
		var y := 167 + i * 57
		var selected: bool = row.id == _model.selected_id
		_rect(26, y, 908, 53, RAISED if selected else PANEL)
		if selected:
			_rect(26, y, 3, 53, GOLD)
		_text(row.name, 42, y, 130, 53, 16)
		_text(row.id, 178, y, 123, 53, 14, DIM)
		_quality(row, 310, y + 12)
		_text("赊领" if row.credit else str(row.price), 418, y, 94, 53, 15)
		if row.quality == "unknown":
			_button("检测  −%d" % row.fee, "test", row.id, 530, y + 8, 116, 37, "normal", row.fee > _model.balance)
		if row.credit:
			_text("不可回收", 656, y, 124, 53, 13, DIM, HORIZONTAL_ALIGNMENT_CENTER)
		else:
			_button("回收  +%d" % row.salvage, "recycle", row.id, 656, y + 8, 124, 37)
		if selected:
			_text("已选用", 790, y, 128, 53, 15, GOLD, HORIZONTAL_ALIGNMENT_CENTER)
		elif not _locked:
			_button("选用", "select", row.id, 790, y + 8, 128, 37, "primary")
	_selection()
	if pages > 1:
		_button("上一页", "prev_page", "", 666, 401, 90, 37, "normal", _page == 0)
		_text("%d / %d" % [_page + 1, pages], 757, 401, 86, 37, 14, TEXT, HORIZONTAL_ALIGNMENT_CENTER)
		_button("下一页", "next_page", "", 844, 401, 90, 37, "normal", _page == pages - 1)


func _ledger() -> void:
	var summary: Dictionary = _model.summary
	_rect(26, 144, 378, 294, PANEL)
	_text("本单收支", 46, 155, 156, 32, 18)
	_text("信用点", 252, 155, 132, 32, 13, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	var labels := ["期初余额", "采购", "检测", "回收", "交付酬金", "当前余额"]
	var amounts := [summary.opening, -summary.purchases, -summary.fees, summary.recycled, summary.income, summary.closing]
	for i in labels.size():
		var y := 194 + i * 30
		_text(labels[i], 46, y, 188, 28, 14, DIM)
		var value := str(amounts[i]) if i in [0, 5] else _signed(amounts[i])
		_text(value, 232, y, 152, 28, 15, TEXT, HORIZONTAL_ALIGNMENT_RIGHT)
	_rect(46, 383, 338, 1, RULE)
	_text("实际净变动", 46, 391, 158, 37, 16)
	_text(_signed(summary.net), 198, 391, 186, 37, 22, _amount_color(summary.net), HORIZONTAL_ALIGNMENT_RIGHT)

	_rect(418, 144, 516, 294, PANEL)
	_text("本单流水", 438, 155, 179, 32, 18)
	_text("共 %d 笔" % _model.ledger.size(), 711, 155, 203, 32, 13, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_rect(438, 194, 476, 1, RULE)
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(438, 200)
	scroll.size = Vector2(480, 228)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_screen.add_child(scroll)
	var list := Control.new()
	list.custom_minimum_size = Vector2(454, 37 * _model.ledger.size())
	list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll.add_child(list)
	if _model.ledger.is_empty():
		_text("本单还没有交易", 0, 64, 454, 67, 15, DIM, HORIZONTAL_ALIGNMENT_CENTER, list)
	for i in _model.ledger.size():
		var entry: Dictionary = _model.ledger[i]
		var y: int = i * 37
		_text("%02d" % (i + 1), 0, y, 48, 37, 13, DIM, HORIZONTAL_ALIGNMENT_LEFT, list)
		_text(entry.label, 52, y, 294, 37, 14, TEXT, HORIZONTAL_ALIGNMENT_LEFT, list)
		_text(_signed(entry.delta), 344, y, 110, 37, 15, _amount_color(entry.delta), HORIZONTAL_ALIGNMENT_RIGHT, list)
	scroll.set_deferred("scroll_vertical", int(list.custom_minimum_size.y))


func _footer() -> void:
	_rect(0, 455, 960, 85, PANEL)
	_rect(0, 455, 960, 1, RULE)
	var help := "购买后可在库存切换弹匣，也可以先去工位查看。"
	if _tab == "stock":
		help = "回收将移除这件库存，并立即收回标示金额。"
	elif _tab == "ledger":
		help = "可用滚轮查看本单流水。"
	_text("提示" if _notice.is_empty() else "通知", 26, 467, 106, 22, 13, GOLD)
	var width := 528 if _model.settled else 680
	var info := _text(help if _notice.is_empty() else _notice, 26, 488, width, 45, 14)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	if _model.settled:
		_button("返回成品", "bench", "", 570, 474, 154, 47)
		_button("下一单", "next", "", 736, 474, 198, 47, "primary")
	elif _tab == "stock" and _chosen.get("quality", "") == "fail":
		_button("去采购换货", "replace", "", 736, 474, 198, 47, "primary")
	else:
		_button("去工位", "bench", "", 736, 474, 198, 47, "primary" if _model.selected_id != "" else "normal")


func _quality(row: Dictionary, x: int, y: int) -> void:
	var label := "未检测"
	var tint := DIM
	if row.quality == "pass":
		label = "合格"
		tint = GREEN
	elif row.quality == "fail":
		label = "不合格"
		tint = RED
	_rect(x, y, 80, 29, BG.lerp(tint, 0.13))
	_text(label, x, y, 80, 29, 14, tint, HORIZONTAL_ALIGNMENT_CENTER)


func _amount_color(amount: int) -> Color:
	return GREEN if amount > 0 else (RED if amount < 0 else TEXT)


func _signed(amount: int) -> String:
	return "+%d" % amount if amount > 0 else str(amount)


func _activate(kind: String, id: String) -> void:
	if kind == "ask_restart":
		confirming = true
		_redraw()
	elif kind == "replace":
		action.emit("shop", "")
	elif kind == "prev_page" or kind == "next_page":
		_page += 1 if kind == "next_page" else -1
		_redraw()
	else:
		action.emit(kind, id)


func _button(
		title: String, kind: String, id: String, x: int, y: int, w: int, h: int,
		style := "normal", disabled := false
) -> Button:
	var button := Button.new()
	button.name = kind if id.is_empty() else kind + "_" + id
	button.text = title
	button.position = Vector2(x, y)
	button.size = Vector2(w, h)
	button.clip_text = true
	button.disabled = disabled
	button.mouse_default_cursor_shape = Control.CURSOR_ARROW if disabled else Control.CURSOR_POINTING_HAND
	var primary := style == "primary"
	var tab := style == "tab"
	var base := GOLD if primary else (BG if tab else RAISED)
	var foreground := INK if primary else TEXT
	button.add_theme_font_size_override("font_size", 16 if tab or primary else 14)
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var box := StyleBoxFlat.new()
		box.bg_color = base
		box.border_color = RULE
		box.set_border_width_all(0 if tab or primary else 1)
		match state:
			"hover":
				box.bg_color = base.lightened(0.13)
				box.border_color = GOLD
			"pressed":
				box.bg_color = base.darkened(0.22)
			"disabled":
				box.bg_color = BG if tab else PANEL
			"focus":
				box.draw_center = false
				box.border_color = TEXT
				box.set_border_width_all(2)
		button.add_theme_stylebox_override(state, box)
	for color_name in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(color_name, foreground)
	button.add_theme_color_override("font_disabled_color", Color("#849990"))
	button.pressed.connect(_activate.bind(kind, id))
	_screen.add_child(button)
	return button


func _text(
		value: String, x: int, y: int, w: int, h: int, font_size: int, color := TEXT,
		alignment := HORIZONTAL_ALIGNMENT_LEFT, parent: Control = null
) -> Label:
	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.horizontal_alignment = alignment
	label.position = Vector2(x, y)
	label.size = Vector2(w, h)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.text = value
	(parent if parent != null else _screen).add_child(label)
	return label


func _rect(x: int, y: int, w: int, h: int, color: Color) -> void:
	var rect := ColorRect.new()
	rect.position = Vector2(x, y)
	rect.size = Vector2(w, h)
	rect.color = color
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.add_child(rect)


func _line(points: PackedVector2Array, color: Color, width: float) -> void:
	var line := Line2D.new()
	line.points = points
	line.default_color = color
	line.width = width
	line.antialiased = true
	_screen.add_child(line)


func _vendor_mark(x: int, y: int, source: String) -> void:
	var factory := source == "standard"
	var tone := GREEN if factory else GOLD
	_rect(x, y, 48, 48, BG.lerp(tone, 0.13))
	if factory:
		# 铁垒城墙
		_line([Vector2(x+10,y+36), Vector2(x+10,y+13), Vector2(x+16,y+13),
				Vector2(x+16,y+20), Vector2(x+22,y+20), Vector2(x+22,y+13),
				Vector2(x+27,y+13), Vector2(x+27,y+20), Vector2(x+33,y+20),
				Vector2(x+33,y+13), Vector2(x+38,y+13), Vector2(x+38,y+36),
				Vector2(x+10,y+36)], tone, 2)
		_rect(x+21, y+28, 6, 8, tone)
	else:
		# 锈市摊棚
		_line([Vector2(x+9,y+24), Vector2(x+14,y+13), Vector2(x+34,y+13),
				Vector2(x+39,y+24), Vector2(x+9,y+24)], tone, 2)
		_line([Vector2(x+14,y+24), Vector2(x+14,y+36), Vector2(x+34,y+36),
				Vector2(x+34,y+24)], tone, 2)
		_rect(x+24, y+29, 6, 7, tone)
