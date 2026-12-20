extends CanvasLayer
## 试装只改草稿。应用后由工单统一处理库存、复测、报价和存档。
signal action(kind: String, id: String)
const Mods := preload("res://sim/mod_catalog.gd")
const Product := preload("res://ui/finish_view.gd")
const BG := Color("#0e1b1c")
const PANEL := Color("#192c2c")
const LIGHT := Color("#233c3a")
const INK := Color("#162222")
const PAPER := Color("#f5efdc")
const GOLD := Color("#f5c27b")
const GREEN := Color("#91dfbc")
const MUTED := Color("#acc1b9")
const RED := Color("#ff9c80")
var _root: Control
var _ui: Control
var _preview: Product
var _model: Dictionary
var _rules: Mods
var _installed: Dictionary
var draft: Dictionary
var _notice := ""


func _ready() -> void:
	layer = 22
	hide()


func leave() -> void:
	hide()
	if is_instance_valid(_root):
		remove_child(_root)
		_root.queue_free()
		_root = null
		_preview = null
		_ui = null


func present(model: Dictionary, notice := "") -> void:
	_model = model
	var state: Dictionary = model.build
	_rules = Mods.new(state.group, state.initial, state.locked)
	_installed = {"family":state.family, "mods":state.mods.duplicate()}
	draft = _installed.duplicate(true)
	_notice = notice
	if not is_instance_valid(_root):
		_root = ColorRect.new()
		_root.color = BG
		_root.size = Vector2(960,540)
		add_child(_root)
		_preview = Product.new()
		_preview.position = Vector2(20,138)
		_preview.size = Vector2(448,239)
		_root.add_child(_preview)
	_refresh()
	show()


func _switch_family(key: String) -> void:
	if draft.family == key:
		return
	draft.family = key
	var cleared := PackedStringArray()
	for slot in Mods.SLOT_KEYS:
		var id: String = draft.mods[slot]
		if id != "" and not key in _rules.data.fits[_rules.data.items[id].fit]:
			cleared.append(_rules.data.items[id].name)
			draft.mods[slot] = ""
	_notice = "" if cleared.is_empty() else "已从预览移除不适配的" + "、".join(cleared)
	_refresh()


func _apply() -> void:
	if not _model.settled and draft != _installed and _rules.quote(draft).ok:
		action.emit("modify", JSON.stringify(draft))


func _pick(slot: String, id: String) -> void:
	draft.mods[slot] = id
	_notice = ""
	_refresh()


func _reset(last: bool) -> void:
	draft = _model.build.plans[draft.family].duplicate(true) if last else _model.build.initial.duplicate(true)
	_notice = "已调出该枪型上次应用的方案" if last else "已恢复这张工单的初始方案"
	_refresh()


func _conflicts() -> PackedStringArray:
	var ids := PackedStringArray()
	for row in _model.stock:
		if row.id in _model.studio.slots.values() and not _rules.fits(row, draft.family):
			ids.append(row.id)
	return ids


func _refresh() -> void:
	if is_instance_valid(_ui):
		_root.remove_child(_ui)
		_ui.queue_free()
	_ui = Control.new()
	_ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.size = Vector2(960,540)
	_root.add_child(_ui)
	_preview.display(_model.studio.design.merged(draft, true))
	var data := _rules.data
	var family: Dictionary = data.families[draft.family]
	var price := _rules.quote(draft)
	var sealed: bool = _model.settled
	var different := draft != _installed
	var wanted: String = data.families[_model.build.preferred].name
	var wish := "保修单保留原枪型" if _model.build.locked else "偏爱%s  +%d" % [wanted, int(data.wish_bonus)]
	var emblem := ""
	for id in data.items:
		if data.items[id].get("group") == _model.build.group:
			emblem = data.items[id].name
	_block(0,0,960,60,PANEL)
	_block(20,15,5,29,GOLD)
	_text("改装台",37,8,105,44,24,GOLD)
	_text("工单 %02d   /   %s" % [_model.round_no,_model.customer],153,10,204,40,16,PAPER)
	var detail_text := wish + "    ·    " + emblem + "  +%d" % int(data.emblem_bonus)
	if _model.build.locked:
		detail_text = "保修单保留原枪型    ·    原装配件不重复计费"
	elif _model.build.preferred == "pistol":
		detail_text = "信使加装任一件 +%d    ·    %s +%d" % [data.wish_bonus, emblem, data.emblem_bonus]
	_text(detail_text,365,10,414,40,15,GREEN)
	_btn("back", "返回  Esc", 814,12,126,36,false,false, _nav.bind("back"))
	var index := 0
	for key in data.families:
		var card: Dictionary = data.families[key]
		var denied: bool = sealed or (_model.build.locked and key != draft.family)
		var x := 20 + index * 310
		var label: String = card.name
		if _model.build.preferred == key and not _model.build.locked:
			label += "   ★"
		_btn("family_" + key, label, x, 72, 300, 54, draft.family == key, denied, _switch_family.bind(key), card.note)
		index += 1
	_text("拖动旋转    /    双击归位",48,146,245,24,13,MUTED)
	_text("已交付" if sealed else ("试装预览" if different else "已应用"),332,146,110,24,14,GOLD,true)
	_block(20,383,448,55,PANEL)
	_text("改装点",32,392,65,36,14,MUTED)
	var used := 0
	for id in draft.mods.values():
		if id != "":
			used += int(data.items[id].points)
	var limit := int(family.budget)
	for i in limit:
		_block(98+i*14,402,10,16, (RED if used > limit else GOLD) if i < used else Color("#344e49"))
	_text("%d / %d" % [used,limit],203,392,67,36,15,RED if used > limit else PAPER)
	_text("试射红区   %s" % (str(price.zone) + "%" if price.ok else "—"),260,392,192,36,16,GREEN,true)
	_block(484,138,456,300,PANEL)
	for i in 3:
		var slot: String = Mods.SLOT_KEYS[i]
		var y := 145 + i*96
		var selected: String = draft.mods[slot]
		var note := "原厂配置"
		if not selected.is_empty():
			var option: Dictionary = data.items[selected]
			note = "%s    /    工费 %d    加付 %d" % [option.name,option.fee,option.bonus]
			if option.zone > 0:
				note += "    红区 +%d" % option.zone
			if _rules.initial.mods[slot] == selected:
				note = "%s    /    原件沿用" % option.name
		_text("0%d   %s" % [i+1,data.slots[slot]],498,y,96,26,15,GOLD)
		_text(note,595,y,330,26,14,MUTED,true)
		var items := [""]
		for id in data.items:
			if data.items[id].slot == slot:
				items.append(id)
		for j in items.size():
			var id: String = items[j]
			var item: Dictionary = data.items.get(id, {})
			var fits: bool = id == "" or draft.family in data.fits[item.fit]
			var label := "不安装" if id == "" else str(item.name)
			var detail := "0 点" if id == "" else ("%d 点" % item.points if fits else "不适配")
			var hover := "恢复空槽" if id == "" else "适用  " + _rules.fit_text(item.fit)
			var button := _btn("mod_" + slot + "_" + ("none" if id == "" else id), label + "\n" + detail,
					498+j*108, y+30, 102, 53, selected == id, sealed or not fits, _pick.bind(slot,id), hover)
			button.add_theme_font_size_override("font_size", 14)
	_block(0,450,960,90,PANEL)
	var fee := int(price.get("fee", 0))
	var income := int(price.get("bonus", 0))
	var money := "改装费 %d     加付 +%d     净额 %+d" % [-fee,income,income-fee]
	_text(money if price.ok else price.message,20,457,533,33,17,GOLD if price.ok else RED)
	var hint := _notice
	var removed := _conflicts()
	var retest: bool = not _model["range"].shots.is_empty() and (draft.family != _installed.family or draft.mods.shell != _installed.mods.shell or draft.mods.sight != _installed.mods.sight)
	if not removed.is_empty():
		hint = "应用后退回库存    " + "、".join(removed)
	elif sealed:
		hint = "本单已交付，改装记录仅供查阅。"
	elif hint.is_empty():
		hint = "选择配件试装。交付时按最终方案结算。"
		if draft.family != _installed.family and _model.progress > 6:
			hint = "换型后需回工位重装。改装费在交付时结算。"
	if retest:
		hint = ("退回库存  " + "、".join(removed) + "    " if not removed.is_empty() else "") + "应用后需重新试射。"
	_text(hint,20,492,520,35,14,RED if not removed.is_empty() or retest else MUTED)
	if sealed:
		_btn("ledger","返回账单",745,470,195,48,true,false,_nav.bind("ledger"))
		return
	_btn("reset_plan","还原",535,466,86,55,false,false,_reset.bind(false))
	_btn("recall_plan","上次方案",628,466,107,55,false,not _model.build.plans.has(draft.family),_reset.bind(true))
	if different:
		_btn("apply_mods","应用方案",744,466,196,55,true,not price.ok,_apply)
	else:
		_btn("shop","采购  B",744,466,92,55,false,false,_nav.bind("shop"))
		_btn("bench","去工位",844,466,96,55,true,false,_nav.bind("bench"))


func _nav(key: String) -> void:
	action.emit(key, "")


func _block(x:int,y:int,w:int,h:int,color:Color) -> void:
	var rect := ColorRect.new()
	rect.position = Vector2(x,y)
	rect.size = Vector2(w,h)
	rect.color = color
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(rect)


func _text(value:String,x:int,y:int,w:int,h:int,font:int,tint:Color,right := false) -> void:
	var label := Label.new()
	label.text = value
	label.position = Vector2(x,y)
	label.size = Vector2(w,h)
	label.clip_text = true
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if right else HORIZONTAL_ALIGNMENT_LEFT
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size",font)
	label.add_theme_color_override("font_color",tint)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(label)


func _btn(key:String,value:String,x:int,y:int,w:int,h:int,active:bool,disabled:bool,cb:Callable,tip := "") -> Button:
	var button := Button.new()
	button.name = key
	button.text = value
	button.position = Vector2(x,y)
	button.size = Vector2(w,h)
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.disabled = disabled
	button.tooltip_text = tip
	button.add_theme_font_size_override("font_size",16)
	for state in ["normal","hover","pressed","disabled"]:
		var style := StyleBoxFlat.new()
		var color := GOLD if active else LIGHT
		style.bg_color = color.lightened(0.10) if state == "hover" else color
		if disabled and not active:
			style.bg_color = Color("#132423")
		button.add_theme_stylebox_override(state,style)
		var text_color := INK if active else (Color("#829d94") if disabled else PAPER)
		button.add_theme_color_override("font_color" if state == "normal" else "font_"+str(state)+"_color",text_color)
	button.pressed.connect(cb)
	_ui.add_child(button)
	return button
