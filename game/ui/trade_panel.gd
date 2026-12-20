extends CanvasLayer
## 交易终端只接收可公开的信息。交易、结算和工位切换均由场景协调器处理。

signal action(kind: String, id: String)

const FinishPanel := preload("res://ui/finish_panel.gd")
const PARTS := {"magazine": "弹匣", "grip": "握把", "slide": "套筒"}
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
var _campaign: Dictionary
var _studio: Dictionary
var _build: Dictionary
var _trial: Dictionary
var _part := "magazine"
var _channel := 0
var _locked := false
var confirming := false
var bidding := false
var _bid_target := ""
var _input_box: LineEdit
var _bid_error: Label


func _ready() -> void:
	layer = 20
	hide()


func present(model: Dictionary, tab: String, notice: String) -> void:
	confirming = false
	if tab != _tab or model.settled or _model.get("round_no") != model.round_no:
		bidding = false
		_bid_target = ""
	if _tab != tab or _model.get("round_no") != model.round_no:
		_page = 0
	var upcoming: Dictionary = model.get("campaign", {})
	var new_day: bool = _model.get("round_no") != model.round_no or _campaign.get("day") != upcoming.get("day")
	if new_day or _model.get("settled", false) and not model.settled:
		_part = "magazine"
	# 换日调至回信后续所在频道，交付时只在新增报道后改台。其余时候保留手动选台。
	var just_settled: bool = model.settled and not _model.get("settled", false)
	if new_day or (just_settled and _campaign.get("channels") != upcoming.get("channels")):
		_channel = int(upcoming.get("featured_channel", 0))
	_model = model
	_campaign = upcoming
	_studio = model.get("studio", {})
	_build = model.get("build", {})
	_trial = model.get("range", {})
	_tab = tab
	if model.settled and tab in ["shop", "stock"]:
		_tab = "ledger"
	if (tab == "story" and not _pending()) or (_campaign.is_empty() and tab in ["radio", "standing"]):
		_tab = "ledger"
	if tab == "finish" and _studio.is_empty():
		_tab = "ledger"
	_notice = notice
	_chosen = {}
	for row in model.stock:
		if row.id == model.selected_id:
			_chosen = row
			break
	_locked = _chosen.get("credit", false)
	_redraw()
	show()


func leave() -> void:
	hide()
	if is_instance_valid(_screen):
		_screen.queue_free()
		_screen = null


func _redraw() -> void:
	if _screen != null:
		_screen.hide()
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
	if bidding:
		_bid_dialog()
		return
	match _tab:
		"shop": _shop()
		"stock": _inventory()
		"finish": _finish()
		"ledger": _ledger()
		"radio": _radio()
		"standing": _standing()
		"story": _story()
	_footer()


func _pending() -> bool:
	return _model.settled and not _campaign.get("story", {}).is_empty()


func _finish() -> void:
	var panel := FinishPanel.new()
	panel.name = "FinishPanel"
	panel.position = Vector2(26, 132)
	panel.size = Vector2(908, 313)
	_screen.add_child(panel)
	panel.action.connect(action.emit)
	panel.present(_model, _notice)


func _header() -> void:
	# 道岔标记与工坊名
	_rect(0, 0, 960, 76, PANEL)
	_rect(26, 19, 38, 38, GOLD)
	_line([Vector2(38, 27), Vector2(38, 49)], INK, 3)
	_line([Vector2(38, 45), Vector2(52, 31), Vector2(52, 27)], INK, 3)
	_text("旧七号道岔", 78, 20, 142, 36, 23)
	_rect(242, 17, 1, 42, RULE)
	var number := "工单  %02d" % _model.round_no
	if not _campaign.is_empty():
		if _campaign.day <= _campaign.length:
			number += "    /    %s   %d / %d" % [_campaign.chapter, _campaign.day, _campaign.length]
		else:
			number += "    /    自由经营   第 %d 天" % _campaign.day
	_text(number, 268, 11, 220, 23, 13, DIM)
	_text(_model.customer, 268, 34, 225 if _build.is_empty() else 111, 31, 18)
	if not _build.is_empty():
		_text(_build.name, 381, 34, 125, 31, 15, GREEN)
	_text("交付酬金" if _studio.is_empty() else "交付总酬金", 518, 11, 136, 23, 13, DIM)
	_text("%d 信用点" % _model.reward, 518, 34, 168, 31, 18)
	_rect(716, 17, 1, 42, RULE)
	_text("工坊余额  /  信用点", 732, 11, 200, 23, 13, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_text(str(_model.balance), 732, 31, 200, 34, 25, GOLD, HORIZONTAL_ALIGNMENT_RIGHT)

	_rect(26, 123, 908, 1, RULE)
	var tabs := {"shop": "采购", "stock": "库存  %d" % _model.stock.size()}
	if not _build.is_empty():
		tabs.mods = "改装  M"
	if not _studio.is_empty():
		tabs.finish = "定制  C"
	if not _trial.is_empty():
		tabs.range = "靶纸  R" if _model.settled and _trial.phase == "passed" else "试射  R"
	tabs.ledger = "账单"
	if not _campaign.is_empty():
		tabs.radio = "电台  J"
		tabs.standing = "声望  K"
	if _pending():
		tabs.story = "来信"
	var x := 26
	var tab_width := 79 if not _trial.is_empty() else 88
	if not _build.is_empty():
		tab_width = 72
	for key in tabs:
		var active: bool = key == _tab
		var unavailable: bool = bidding or (_model.settled and key in ["shop", "stock"])
		if key == "range" and _model.settled and _trial.phase != "passed":
			unavailable = true
		var tab_button := _button(tabs[key], key, "", x, 81, tab_width, 40, "tab", unavailable or active)
		if active:
			tab_button.add_theme_color_override("font_disabled_color", GOLD)
			_rect(x, 121, tab_width, 3, GOLD)
		elif key == "mods" and not unavailable:
			tab_button.add_theme_color_override("font_color", GREEN)
		elif key == "range" and not unavailable:
			tab_button.add_theme_color_override("font_color", GOLD if _trial.required else GREEN)
		elif key == "story":
			tab_button.add_theme_color_override("font_color", GOLD)
		x += tab_width + 2
	var hint := "客户自备 8 件，只需选购 1 个弹匣" if _studio.is_empty() else "弹匣必备，握把和套筒可选装"
	var tone := DIM
	if bidding:
		hint = "自由议价   /   Esc 返回"
		tone = GOLD
	elif _tab in ["shop", "stock"] and _trial.get("required", false):
		hint = "按 R 试射，排查故障后复检" if _model.progress == 9 else "先在工位装齐，再按 R 复检"
		tone = GOLD
	elif _tab in ["shop", "stock"] and _model.get("needs_service", false):
		hint = "旧件已到店，可直接去工位拆检"
		tone = GOLD
	elif _tab == "stock" and not _campaign.get("rep_note", "").is_empty():
		hint = _campaign.rep_note
		tone = RED
	elif _tab in ["shop", "stock"] and _trial.get("phase") == "passed":
		hint = "试射已通过   /   交付加付 +%d" % _trial.bonus
		tone = GREEN
	elif _tab == "shop" and _chosen.get("source") == "returned":
		hint = "返修原件已选用，可直接去工位装回"
	elif _tab in ["stock", "shop"] and not _build.is_empty():
		hint = "按 M 改装    /    %s" % _build.wish
	elif _tab == "stock":
		hint = "选用品送至工位，未用库存留至下一单"
	elif _tab == "finish":
		hint = "已交付  /  成品记录" if _model.settled else "外观工坊    /    涂装、刻字与命名"
	elif _tab == "ledger":
		hint = "本单已结算" if _model.settled else "交付后结算酬金"
	elif _tab == "standing":
		hint = "三方声望   /   −5 至 +10"
	elif _tab == "radio":
		hint = "调度记录   /   最新消息在上方"
	elif _tab == "story":
		hint = "工单已结算，等待回复"
	var edge := 798 if _tab == "ledger" else 934
	_text(hint, x + 10, 81, edge - x - 10, 40, 14, tone, HORIZONTAL_ALIGNMENT_RIGHT)
	if _tab == "ledger" and not bidding:
		_button("重新开局", "ask_restart", "", 820, 84, 114, 34)


func _confirm_restart() -> void:
	_rect(200, 141, 560, 258, PANEL)
	_rect(200, 141, 560, 3, GOLD)
	_text("重新开局？", 232, 166, 450, 40, 24, GOLD)
	_text("当前第 %d 单，余额 %d 信用点。" % [_model.round_no, _model.balance], 232, 218, 490, 28, 16)
	_text("将重置库存、改装、定制、账单、声望与剧情。", 232, 250, 496, 28, 15, DIM)
	_button("确认重新开局", "restart", "", 232, 316, 218, 49)
	_button("继续当前进度    Esc", "ledger", "", 465, 316, 263, 49, "primary")


func cancel_bid() -> void:
	if not bidding:
		return
	bidding = false
	_bid_target = ""
	_notice = ""
	_redraw()


func _submit_bid(raw: String) -> void:
	var price := raw.strip_edges()
	if price.length() > 4 or not price.is_valid_int() or int(price) < 1 or price.begins_with("+"):
		_bid_error.text = "请输入 1 至 9999 的整数。"
		_input_box.grab_focus()
		_input_box.select_all()
		return
	action.emit("bid", "%s|%d" % [_bid_target, int(price)])


func _bid_dialog() -> void:
	var client := _bid_target == "client"
	var item: Dictionary = {}
	if not client:
		for offer in _model.offers:
			if offer.id == _bid_target:
				item = offer
				break
		if item.is_empty() or not item.get("compatible", true):
			cancel_bid()
			return
	var deal: Dictionary = _studio.deal if client else item.deal
	var initial := int(_studio.base_reward if client else item.base)
	var current := int(_studio.contract if client else item.price)
	var count := int(deal.get("count", 0))
	var closed := bool(deal.get("closed", false))
	var accepted := bool(deal.get("accepted", false))
	var party := str(_model.customer) if client else str(item.name)
	var caption := "交付委托" if client else ("%s   /   %s" % [item.label, item.id])

	_rect(26, 144, 359, 294, PANEL)
	_rect(26, 144, 3, 294, GOLD)
	_text(party, 48, 158, 172, 37, 21)
	_text(caption, 200, 158, 165, 37, 14, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_rect(48, 206, 317, 1, RULE)
	_text("原始报价", 48, 220, 137, 32, 15, DIM)
	_text(str(initial), 186, 220, 179, 32, 18, TEXT, HORIZONTAL_ALIGNMENT_RIGHT)
	_text("当前委托价" if client else "当前采购价", 48, 259, 148, 42, 17)
	_text(str(current), 195, 259, 170, 42, 28, GOLD, HORIZONTAL_ALIGNMENT_RIGHT)
	_rect(48, 316, 317, 1, RULE)
	var benefit := current - initial if client else initial - current
	_text("酬金提高" if client else "节省货款", 48, 322, 138, 40, 15, DIM)
	_text("%d 信用点" % benefit, 191, 322, 174, 40, 17, GREEN, HORIZONTAL_ALIGNMENT_RIGHT)
	var detail := "零件、改装、定制与试射奖励另计" if client else "还价后需返回采购页购买"
	_text(detail, 48, 376, 316, 40, 14, DIM)

	_rect(399, 144, 535, 294, PANEL)
	_text("商谈酬金" if client else "采购议价", 420, 158, 222, 37, 20, GOLD)
	var state := "剩余 %d 次出价" % maxi(3 - count, 0)
	if closed:
		state = "双方已议定" if accepted else "本次议价结束"
	_text(state, 646, 158, 267, 37, 15, GREEN if closed else DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_rect(420, 206, 493, 1, RULE)
	var message := "输入期望的委托酬金。" if client else "输入你愿意支付的采购价。"
	if not deal.get("message", "").is_empty():
		message = deal.message
	var response := _text(message, 420, 220, 493, 67, 16)
	response.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if not closed:
		_text("我的出价    /    信用点", 420, 289, 485, 30, 14, DIM)
		_input_box = LineEdit.new()
		_input_box.name = "bid_input"
		_input_box.position = Vector2(420, 324)
		_input_box.size = Vector2(299, 48)
		_input_box.placeholder_text = "1 – 9999"
		_input_box.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
		_input_box.add_theme_font_size_override("font_size", 20)
		_input_box.add_theme_color_override("font_color", TEXT)
		_input_box.add_theme_color_override("caret_color", GOLD)
		for style in ["normal", "focus"]:
			var box := StyleBoxFlat.new()
			box.bg_color = BG
			box.border_color = GOLD if style == "focus" else RULE
			box.set_border_width_all(1)
			box.content_margin_left = 12
			_input_box.add_theme_stylebox_override(style, box)
		_screen.add_child(_input_box)
		_input_box.text_submitted.connect(_submit_bid)
		_input_box.grab_focus.call_deferred()
		_button("提出报价", "submit_bid", "", 732, 324, 181, 48, "primary")
		_bid_error = _text("", 420, 376, 490, 38, 14, RED)
	else:
		_text("报价已锁定，可返回查看。", 420, 324, 492, 48, 16, GREEN)
	_rect(0, 455, 960, 85, PANEL)
	_rect(0, 455, 960, 1, RULE)
	var hint := "每次出价后自动保存，离开后保留当前报价和剩余次数。"
	var info := _text(hint if _notice.is_empty() else _notice, 26, 464, 680, 64, 14)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_button("返回采购" if _tab == "shop" else "返回账单", "close_bid", "", 736, 474, 198, 47, "primary" if closed else "normal")


func _shop() -> void:
	if not _campaign.is_empty():
		_rect(26, 131, 908, 36, PANEL)
		_rect(26, 131, 3, 36, GREEN)
		_text("行情", 42, 131, 42, 36, 14, GREEN)
		_text(_campaign.headline, 93, 131, 164, 36, 16)
		_text(_campaign.brief, 262, 131, 656, 36, 14, TEXT, HORIZONTAL_ALIGNMENT_RIGHT)

	var vendors := {}
	for offer in _model.offers:
		if offer.get("part", "magazine") == _part:
			vendors[offer.source] = offer

	# 售罄后保留原位，防止重新排版导致连点误购其他批次。
	if not _studio.is_empty():
		var x := 26
		for part in PARTS:
			var selected: bool = part == _part
			var tab := _button(PARTS[part], "part", part, x, 174, 108, 34, "normal", selected)
			if selected:
				tab.add_theme_color_override("font_disabled_color", GOLD)
				_rect(x, 206, 108, 2, GOLD)
			x += 114
		var tip := "必备件   ·   可采购或使用库存"
		if _part != "magazine":
			tip = "选装件   ·   可免费使用客供件，采购升级可获额外酬金"
		_text(tip, 375, 174, 559, 34, 14, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
		var i := 0
		for source in ["standard", "market", "abbey"]:
			_vendor(source, vendors.get(source, {}), 26 + i * 308, 216, 292)
			i += 1
	else:
		_vendor("standard", vendors.get("standard", {}), 26, 186, 444)
		_vendor("market", vendors.get("market", {}), 490, 186, 444)

	_selection()
	if _locked:
		_text("本单须使用赊领件，交付时扣除货款", 605, 406, 329, 39, 14, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	elif _model.can_credit:
		var price := int(_model.get("credit_price", 0))
		var cost := "交付扣 %d" % price if price > 0 else "交付扣货款"
		_button("赊领原厂弹匣  ·  " + cost, "credit", "", 634, 407, 300, 37)


func _vendor(source: String, row: Dictionary, x: int, y: int, w: int) -> void:
	_rect(x, y, w, 185, PANEL)
	_vendor_mark(x + 13, y + 10, source)
	_rect(x + 13, y + 64, w - 26, 1, RULE)
	if row.is_empty():
		var vendor: String = {"standard": "铁垒原厂", "market": "锈市散货", "abbey": "修道院手作"}[source]
		_text(vendor, x + 72, y + 5, 176, 31, 18, DIM)
		_text("本批售罄", x + 72, y + 34, 176, 23, 14, DIM)
		_text("下一单补货", x + 13, y + 78, w - 26, 52, 16, DIM, HORIZONTAL_ALIGNMENT_CENTER)
		return

	_text(row.name, x + 72, y + 5, w - 154, 31, 18)
	_text(row.id, x + 72, y + 34, 98, 23, 14, DIM)
	_text(str(row.price), x + w - 82, y + 2, 69, 37, 24, GOLD, HORIZONTAL_ALIGNMENT_RIGHT)
	var trend := "信用点"
	var tint := DIM
	var deal: Dictionary = row.get("deal", {})
	if deal.get("count", 0) > 0:
		trend = "原价 %d" % row.base
		tint = GREEN if row.price < row.base else DIM
	elif not _campaign.is_empty() and _part == "magazine" and source in ["standard", "market"]:
		var change := int(_campaign.standard_delta if source == "standard" else _campaign.market_delta)
		trend = "较上单 " + (_signed(change) if change != 0 else "持平")
		tint = _amount_color(-change)
		if _campaign.day == 1:
			trend = "首日报价"
	_text(trend, x + w - 122, y + 34, 109, 23, 13, tint, HORIZONTAL_ALIGNMENT_RIGHT)

	_quality(row, x + 13, y + 74)
	var clue := _text(row.clue, x + 101, y + 66, w - 114, 46, 13, TEXT)
	clue.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var compatible := bool(row.get("compatible", true))
	var fit := str(row.get("fit_text", ""))
	_text("回收 %d" % row.salvage, x + 13, y + 110, 69, 22, 13, DIM)
	if not fit.is_empty():
		_text(fit, x + 83, y + 110, w - 179, 22, 13, GREEN if compatible else RED, HORIZONTAL_ALIGNMENT_CENTER)
	var premium := int(row.get("premium", 0))
	if premium > 0:
		_text("加付 +%d" % premium, x + w - 96, y + 110, 83, 22, 13, GREEN if compatible else DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	if _locked or row.quality == "fail":
		var reason := "赊领期间暂停采购" if _locked else "不合格，已停止出售"
		_text(reason, x + 13, y + 137, w - 26, 37, 14, DIM if _locked else RED, HORIZONTAL_ALIGNMENT_CENTER)
		return
	if row.quality == "unknown":
		_button("检测 −%d" % row.fee, "test", row.id, x + 13, y + 137, 84, 37, "normal", not compatible or row.fee > _model.balance)
	else:
		var status: String = {"standard": "原厂认证", "market": "已检测", "abbey": "工匠认证"}[source]
		_text(status, x + 13, y + 137, 84, 37, 13, DIM, HORIZONTAL_ALIGNMENT_CENTER)
	var left := x + 104
	if not _studio.is_empty():
		var title := "已议定" if deal.get("closed", false) else ("再议" if deal.get("count", 0) > 0 else "议价")
		_button(title, "negotiate", row.id, left, y + 137, 64, 37, "normal", not compatible or deal.get("closed", false))
		left += 71
	var shortfall: bool = row.price > _model.balance
	var buy := "余额不足" if shortfall else "购买 −%d" % row.price
	var button := _button(buy if compatible else "不兼容", "buy", row.id, left, y + 137, x + w - 13 - left, 37, "primary", shortfall or not compatible)
	if not compatible:
		button.add_theme_color_override("font_disabled_color", RED)


func _selection() -> void:
	if _studio.is_empty():
		if _chosen.is_empty():
			_text("工位尚未选用弹匣", 28, 406, 465, 39, 15, DIM)
		else:
			var value := "工位选用    %s   /   %s" % [_chosen.name, _chosen.id]
			_text(value, 28, 406, 270, 39, 15, GOLD)
			_quality(_chosen, 310, 410)
		return
	var x := 26
	_text("工位", x, 406, 46, 39, 14, GOLD)
	x += 58
	for part in PARTS:
		var id: String = _studio.slots[part]
		var tone := TEXT
		if id.is_empty():
			id = "待选" if part == "magazine" else "客供"
			tone = GOLD if part == "magazine" else DIM
		_text(PARTS[part], x, 406, 41, 39, 14, DIM)
		_text(id, x + 42, 406, 105, 39, 14, tone)
		x += 150


func _inventory() -> void:
	var stock: Array = _model.stock
	var pages := maxi(1, ceili(float(stock.size()) / PAGE_SIZE))
	_page = clampi(_page, 0, pages - 1)
	_text("零件", 42, 133, 64, 28, 13, DIM)
	_text("来源与批次" if _build.is_empty() else "来源与批次  /  适配枪型", 122, 133, 171, 28, 13, DIM)
	_text("品质", 303, 133, 80, 28, 13, DIM)
	_text("购入价", 407, 133, 96, 28, 13, DIM)
	_text("库存操作", 538, 133, 224, 28, 13, DIM)
	if stock.is_empty():
		_text("库存为空，请在采购页选购零件", 26, 182, 908, 160, 18, DIM, HORIZONTAL_ALIGNMENT_CENTER)
	for i in mini(PAGE_SIZE, stock.size() - _page * PAGE_SIZE):
		var row: Dictionary = stock[_page * PAGE_SIZE + i]
		var y := 167 + i * 57
		var optional: bool = row.get("part", "magazine") != "magazine"
		var selected: bool = row.id == _model.selected_id or (optional and row.id == _studio.slots[row.part])
		_rect(26, y, 908, 53, RAISED if selected else PANEL)
		if selected:
			_rect(26, y, 3, 53, GOLD)
		_text(row.get("label", "弹匣"), 42, y, 77, 53, 16)
		var fit := str(row.get("fit_text", ""))
		var compatible := bool(row.get("compatible", true))
		_text("%s    %s" % [row.name, row.id], 122, y, 174, 53 if fit.is_empty() else 30, 14, TEXT)
		if not fit.is_empty():
			_text(fit, 122, y + 26, 174, 23, 13, GREEN if compatible else RED)
		_quality(row, 303, y + 12)
		var premium := int(row.get("premium", 0))
		var price := "赊领" if row.credit else str(row.price)
		_text(price, 407, y, 94, 53 if not premium else 30, 15)
		if premium:
			_text("交付 +%d" % premium, 407, y + 27, 117, 23, 13, GREEN)
		if row.quality == "unknown" and row.source == "returned":
			_text("按 R 诊断", 530, y, 116, 53, 14, GOLD, HORIZONTAL_ALIGNMENT_CENTER)
		elif row.quality == "unknown":
			_button("检测  −%d" % row.fee, "test", row.id, 530, y + 8, 116, 37, "normal", not compatible or row.fee > _model.balance)
		if row.source == "returned" or row.credit:
			var label := "客供旧件" if row.source == "returned" else "不可回收"
			_text(label, 656, y, 124, 53, 13, DIM, HORIZONTAL_ALIGNMENT_CENTER)
		else:
			_button("回收  +%d" % row.salvage, "recycle", row.id, 656, y + 8, 124, 37)
		if selected and optional:
			_button("换回客供", "unselect", row.id, 790, y + 8, 128, 37)
		elif selected:
			_text("已选用", 790, y, 128, 53, 15, GOLD, HORIZONTAL_ALIGNMENT_CENTER)
		elif row.quality == "fail":
			_text("不可交付", 790, y, 128, 53, 14, RED, HORIZONTAL_ALIGNMENT_CENTER)
		elif not compatible:
			var button := _button("不兼容", "select", row.id, 790, y + 8, 128, 37, "normal", true)
			button.add_theme_color_override("font_disabled_color", RED)
		elif optional or not _locked:
			_button("选用", "select", row.id, 790, y + 8, 128, 37, "primary")
	_selection()
	if pages > 1:
		_button("上一页", "prev_page", "", 666, 407, 90, 37, "normal", _page == 0)
		_text("%d / %d" % [_page + 1, pages], 757, 407, 86, 37, 14, TEXT, HORIZONTAL_ALIGNMENT_CENTER)
		_button("下一页", "next_page", "", 844, 407, 90, 37, "normal", _page == pages - 1)


func _ledger() -> void:
	var summary: Dictionary = _model.summary
	var compact: bool = _model.settled and not _campaign.is_empty()
	var height := 231 if compact else 294
	_rect(26, 144, 378, height, PANEL)
	_text("本单收支", 46, 155, 156, 32, 18)
	_text("信用点", 252, 155, 132, 32, 13, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	# 期初和当前余额并排，支出与收入各占一列，保留结算后的声望和来信。
	var first := 187 if compact else 197
	var step := 26 if compact else 35
	if not _build.is_empty():
		step = 22 if compact else 29
	_amount_pair("期初余额", summary.opening, 46, first, step, true)
	_amount_pair("当前余额", summary.closing, 226, first, step, true)
	_rect(46, first + step + 3, 338, 1, RULE)
	var row := first + step + 8
	_amount_pair("采购", -summary.purchases, 46, row, step)
	_amount_pair("检测", -summary.fees, 46, row + step, step)
	if not _studio.is_empty():
		_amount_pair("定制工艺", -int(summary.get("finish", 0)), 46, row + 2 * step, step)
	if not _trial.is_empty():
		_amount_pair("返修支出", -int(summary.get("repairs", 0)), 46, row + 3 * step, step)
		_amount_pair("试射奖励", int(summary.get("range_bonus", 0)), 226, row + 2 * step, step)
	if not _build.is_empty():
		_amount_pair("改装工费", -int(summary.get("mods", 0)), 46, row + 4 * step, step)
		_amount_pair("改装加付", int(summary.get("mod_bonus", 0)), 226, row + 3 * step, step)
	_amount_pair("回收", summary.recycled, 226, row, step)
	_amount_pair("交付酬金", summary.income, 226, row + step, step)
	var divider := 332 if compact else 383
	_rect(46, divider, 338, 1, RULE)
	_text("实际净变动", 46, divider + 4, 158, 37, 16)
	_text(_signed(summary.net), 198, divider + 4, 186, 37, 22, _amount_color(summary.net), HORIZONTAL_ALIGNMENT_RIGHT)

	_rect(418, 144, 516, height, PANEL)
	_text("本单流水", 438, 155, 102, 32, 18)
	if not _studio.is_empty() and not _studio.title.is_empty():
		_text("《%s》" % _studio.title, 540, 155, 260, 32, 14, GOLD)
	var spacing := 33 if compact else 38
	var visible_rows := 5 if compact else 6
	var total := "共 %d 笔" % _model.ledger.size()
	if _model.ledger.size() > visible_rows:
		total = "滚轮查看   /   " + total
	_text(total, 743, 155, 171, 32, 13, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_rect(438, 194, 476, 1, RULE)
	var list := _scroll_list(438, 200, 480, visible_rows * spacing, spacing * _model.ledger.size(), true)
	if _model.ledger.is_empty():
		_text("本单还没有交易", 0, 64, 454, 67, 15, DIM, HORIZONTAL_ALIGNMENT_CENTER, list)
	for i in _model.ledger.size():
		var entry: Dictionary = _model.ledger[i]
		var y: int = i * spacing
		_text("%02d" % (i + 1), 0, y, 48, spacing, 13, DIM, HORIZONTAL_ALIGNMENT_LEFT, list)
		_text(entry.label, 52, y, 294, spacing, 14, TEXT, HORIZONTAL_ALIGNMENT_LEFT, list)
		_text(_signed(entry.delta), 344, y, 110, spacing, 15, _amount_color(entry.delta), HORIZONTAL_ALIGNMENT_RIGHT, list)
	if compact:
		_rect(26, 384, 908, 61, PANEL)
		_rect(26, 384, 3, 61, GOLD)
		_text("声望", 46, 387, 70, 27, 14, GREEN)
		_text(_campaign.rep_note, 118, 387, 800, 27, 14)
		var note: String = _campaign.reply
		var label := "回音"
		if _pending():
			label = "来信"
			note = "%s    /    %s" % [_campaign.story.speaker, _campaign.story.title]
		elif note.is_empty():
			label = "行情"
			note = _campaign.headline
		_text(label, 46, 414, 70, 27, 14, GOLD)
		_text(note, 118, 414, 800, 27, 14)


func _amount_pair(label: String, amount: int, x: int, y: int, h: int, balance := false) -> void:
	_text(label, x, y, 68, h, 14, DIM)
	var value := str(amount) if balance else _signed(amount)
	_text(value, x + 68, y, 90, h, 15, TEXT if balance else _amount_color(amount), HORIZONTAL_ALIGNMENT_RIGHT)


func _scroll_list(x: int, y: int, w: int, h: int, content_height: int, bottom := false) -> Control:
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(x, y)
	scroll.size = Vector2(w, h)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_screen.add_child(scroll)
	var list := Control.new()
	list.custom_minimum_size = Vector2(w - 26, content_height)
	list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scroll.add_child(list)
	if bottom:
		scroll.set_deferred("scroll_vertical", content_height)
	return list


func _standing() -> void:
	for i in _campaign.standings.size():
		var faction: Dictionary = _campaign.standings[i]
		var y: int = 140 + i * 102
		_rect(26, y, 908, 92, PANEL)
		var mark: String = {"铁垒": "standard", "锈市": "market"}.get(faction.name, "abbey")
		_vendor_mark(44, y + 22, mark)
		_text(faction.name, 108, y + 14, 119, 34, 18)
		_text(_signed(faction.score), 225, y + 14, 56, 34, 22, _amount_color(faction.score), HORIZONTAL_ALIGNMENT_RIGHT)
		var change := "本单  " + (_signed(faction.delta) if faction.delta != 0 else "无变化")
		_text(change, 109, y + 49, 159, 25, 14, DIM if faction.delta == 0 else _amount_color(faction.delta))
		# 以零为界，负声望向左延伸，正声望向右延伸。
		for step in range(-5, 10):
			var tint := RULE
			if step < 0 and step >= faction.score:
				tint = RED
			elif step >= 0 and step < faction.score:
				tint = GREEN
			_rect(374 + step * 15, y + 27, 12, 14, tint)
		_rect(372, y + 23, 1, 22, TEXT)
		_text("−5", 297, y + 47, 32, 24, 13, DIM)
		_text("0", 366, y + 47, 20, 24, 13, DIM)
		_text("+10", 487, y + 47, 35, 24, 13, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
		_rect(542, y + 20, 1, 52, RULE)
		var benefit := _text(faction.benefit, 561, y + 13, 355, 66, 15, TEXT)
		benefit.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


func _radio() -> void:
	var channels: Array = _campaign.channels
	_channel = clampi(_channel, 0, channels.size() - 1)
	var station: Dictionary = channels[_channel]
	_rect(26, 144, 232, 294, PANEL)
	_text("接收频道", 44, 153, 122, 32, 16, DIM)
	_text("CH  0%d" % (_channel + 1), 163, 153, 77, 32, 15, GREEN, HORIZONTAL_ALIGNMENT_RIGHT)
	# 机械调谐刻度，指针随频道移动。
	for tick in 49:
		var major := tick % 6 == 0
		_rect(46 + tick * 4, 194, 1, 16 if major else 8, DIM if major else RULE)
	_rect(68 + 72 * _channel, 190, 4, 25, GOLD)
	for i in channels.size():
		var channel: Dictionary = channels[i]
		var y := 232 + 67 * i
		var button := _button("0%d     %s" % [i + 1, channel.name], "channel", str(i), 42, y, 200, 54)
		if _channel == i:
			button.add_theme_color_override("font_color", GREEN)
			_rect(42, y, 3, 54, GREEN)
	_rect(272, 144, 662, 294, PANEL)
	_text(station.name, 293, 153, 415, 35, 20, GREEN)
	_text("共 %d 条" % station.items.size(), 717, 153, 196, 35, 14, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	_rect(292, 196, 622, 1, RULE)
	if station.items.is_empty():
		_text("暂未收到消息", 292, 207, 626, 220, 16, DIM, HORIZONTAL_ALIGNMENT_CENTER)
		return
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(292, 207)
	scroll.size = Vector2(626, 220)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_screen.add_child(scroll)
	var feed := VBoxContainer.new()
	feed.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	feed.add_theme_constant_override("separation", 8)
	scroll.add_child(feed)
	for item in station.items:
		var title := "第 %02d 天    /    %s" % [item.day, item.title]
		var color := GOLD if item.day == _campaign.day else DIM
		var heading := _text(title, 0, 0, 596, 25, 15, color, HORIZONTAL_ALIGNMENT_LEFT, feed)
		heading.custom_minimum_size.y = 25
		var message := _text(item.body, 0, 0, 596, 25, 15, TEXT, HORIZONTAL_ALIGNMENT_LEFT, feed)
		message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		message.clip_text = false
		message.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		message.add_theme_constant_override("line_spacing", 4)
		var rule := ColorRect.new()
		rule.custom_minimum_size.y = 1
		rule.color = RULE
		feed.add_child(rule)


func _story() -> void:
	var letter: Dictionary = _campaign.story
	_rect(26, 142, 908, 140, PANEL)
	_rect(26, 142, 3, 140, GOLD)
	_text(letter.title, 48, 151, 570, 39, 21, GOLD)
	_text("发信人    %s" % letter.speaker, 622, 152, 290, 38, 15, DIM, HORIZONTAL_ALIGNMENT_RIGHT)
	var prose := _text(letter.body, 48, 194, 862, 78, 16)
	prose.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	prose.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	for i in letter.choices.size():
		var choice: Dictionary = letter.choices[i]
		var x: int = 26 + 464 * i
		_rect(x, 296, 444, 143, PANEL)
		_button(choice.label, "choose", choice.id, x, 296, 444, 58, "primary")
		var preview := _text(choice.hint, x + 20, 360, 404, 72, 15, TEXT)
		preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


func _footer() -> void:
	_rect(0, 455, 960, 85, PANEL)
	_rect(0, 455, 960, 1, RULE)
	var help := "购买后可在库存切换弹匣，也可以先去工位查看。"
	if not _studio.is_empty():
		help = "每个批次可单独议价。可选件以交付时实际使用的批次计酬。"
	if not _build.is_empty():
		help = "每批可单独议价。不适配的零件无法采购，按 M 查看枪型与改装。"
	if _tab == "stock":
		help = "回收将立即移除库存。换回客供会保留已买的零件。"
	elif _tab == "ledger":
		help = "可用滚轮查看本单流水。"
		if not _build.is_empty():
			help = "委托 %d + 零件 %d + 改装 %d + 定制 %d + 试射 %d    工费 −%d" % [
					_studio.contract, _studio.premium, _build.bonus, _studio.bonus, _trial.get("bonus", 0), _studio.fee + _build.fee]
		elif not _studio.is_empty():
			help = "委托 %d  +  零件 %d  +  定制 %d  +  试射 %d   /   工费 −%d" % [
					_studio.contract, _studio.premium, _studio.bonus, _trial.get("bonus", 0), _studio.fee]
	elif _tab == "finish":
		help = "外观已随成品交付。" if _model.settled else "应用定制后可在工位检视成品，交付通过后结算工艺费。"
	elif _tab == "radio":
		help = "点击左侧频道切换消息，滚轮翻看旧闻。"
	elif _tab == "standing":
		help = "声望由交付与回信改变。已确认的本单报价保持不变。"
	elif _tab == "story":
		help = "点击选项后将自动存档。你也可以先去电台或声望页了解近况。"
	if _tab in ["shop", "stock"] and _trial.get("required", false):
		help = "按 R 进入试射台诊断。维修或更换后，在工位装齐，再试射三发。"
	elif _tab == "stock" and not _trial.is_empty() and _trial.phase != "passed" and not _model.get("needs_service", false):
		help = "装齐后按 R 试射，合格可获加付。普通委托也可直接交付。"
	_text("提示" if _notice.is_empty() else "通知", 26, 467, 106, 22, 13, GOLD)
	var negotiate: bool = not _model.settled and not _studio.is_empty() and _tab in ["shop", "ledger"]
	var inspect: bool = _tab == "stock" and _model.progress == 9 and _trial.get("required", false)
	var width := 528 if _model.settled or negotiate or inspect else 680
	var info := _text(help if _notice.is_empty() else _notice, 26, 488, width, 45, 14)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	if negotiate:
		var closed: bool = _studio.deal.get("closed", false)
		_button("酬金已议定" if closed else "谈酬金", "negotiate", "client", 570, 474, 154, 47, "normal", closed)
	if inspect:
		var inspect_title: String = {"diagnose": "故障诊断", "repair": "查看维修", "firing": "继续试射"}.get(_trial.phase, "去试射")
		_button(inspect_title + "  R", "range_stock", "", 570, 474, 154, 47, "primary")
	if _tab == "story":
		_button("返回账单", "back_ledger", "", 736, 474, 198, 47)
	elif _model.settled:
		_button("返回成品", "bench", "", 570, 474, 154, 47)
		_button("回应来信" if _pending() else "下一单", "next", "", 736, 474, 198, 47, "primary")
	elif _tab == "stock" and _chosen.get("quality", "") == "fail":
		_button("去采购换货", "replace", "", 736, 474, 198, 47, "normal" if inspect else "primary")
	else:
		_button("去工位", "bench", "", 736, 474, 198, 47, "primary" if not inspect and _model.selected_id != "" else "normal")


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
	if kind == "negotiate":
		bidding = true
		_bid_target = id
		_notice = ""
		_redraw()
	elif kind == "submit_bid":
		_submit_bid(_input_box.text)
	elif kind == "close_bid":
		cancel_bid()
	elif kind == "part":
		_part = id
		_notice = ""
		_redraw()
	elif kind == "ask_restart":
		confirming = true
		_redraw()
	elif kind == "range_stock":
		action.emit("range", "")
	elif kind == "replace":
		_part = "magazine"
		action.emit("shop", "")
	elif kind == "story":
		action.emit("next", "")
	elif kind == "back_ledger":
		action.emit("ledger", "")
	elif kind == "channel":
		_channel = int(id)
		_redraw()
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
	if source == "abbey":
		var silver := Color("#b4bee7")
		_rect(x, y, 48, 48, BG.lerp(silver, 0.15))
		_line([Vector2(x+12,y+37), Vector2(x+12,y+20), Vector2(x+24,y+9), Vector2(x+36,y+20),
				Vector2(x+36,y+37), Vector2(x+12,y+37)], silver, 2)
		_rect(x+23, y+18, 2, 19, silver)
		_rect(x+18, y+25, 12, 2, silver)
		return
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
