extends Control
## 只预览尚未确认的更改。应用后由交易簿保存，验收通过才收取工费。

signal action(kind: String, id: String)
const Preview := preload("res://ui/finish_view.gd")
const Rules := preload("res://sim/finish_rules.gd")
const PAPER := Color("#f5efdc")
const PANEL := Color("#192c2c")
const SUB := Color("#acc1b9")
const GOLD := Color("#f5c27b")
const MINT := Color("#91dfbc")
const INK := Color("#0e1b1c")
var _preview := Preview.new()
var _rules := Rules.new()
var _state: Dictionary
var _draft: Dictionary
var _build: Dictionary
var _sealed := false
var _title: LineEdit
var _engraving: LineEdit
var _buttons: Array[Button] = []
var _apply: Button
var _reset: Button
var _label: Label
var _net: Label
var _line: Label
var _cost: Label


func present(model: Dictionary, _notice: String) -> void:
	_state = model.studio
	_build = model.get("build", {})
	_draft = _state.design.duplicate()
	_sealed = model.settled
	_box(0, 0, 466, 313, PANEL)
	_box(478, 0, 430, 313, PANEL)
	_preview.name = "Product"
	_preview.size = Vector2(466, 242)
	add_child(_preview)
	var heading := "交付留样" if _sealed else "成品预览"
	if not _build.is_empty():
		heading += "   /   " + _build.name
	_text(heading, 15, 6, 262, 26, 14, GOLD)
	_text("拖动旋转   /   双击归位", 300, 6, 151, 26, 12, SUB, true)
	_line = _text("", 16, 245, 435, 30, 15, PAPER)
	_cost = _text("", 16, 276, 280, 28, 14, SUB)
	_net = _text("", 271, 276, 179, 28, 16, MINT, true)
	_text("涂装", 497, 8, 65, 28, 16, PAPER)
	_label = _text("", 568, 8, 321, 28, 14, GOLD, true)
	for i in _rules.data.palette.size():
		var swatch: Dictionary = _rules.data.palette[i]
		var button := _button("paint_%d" % i, "原色" if i == 0 else "", 497 + i*57, 43, 49, 34)
		button.tooltip_text = swatch.name
		button.disabled = _sealed
		button.pressed.connect(_tint.bind(i))
		_buttons.append(button)
	_text("名称", 497, 90, 78, 37, 15, PAPER)
	_text("刻字", 497, 137, 78, 37, 15, PAPER)
	_title = _field("piece_title", _draft.title, "给成品起个名字，最多 8 字", 90, 8)
	_engraving = _field("piece_engraving", _draft.engraving, "留一句话，最多 12 字", 137, 12)
	_text("命名 +25     刻字 +35     符合偏好 +80", 497, 180, 393, 26, 14, MINT)
	_text("交付时收工费    换色 40   /   改刻 20", 497, 206, 395, 25, 13, SUB)
	_reset = _button("restore_finish", "恢复来件", 497, 246, 129, 48)
	_reset.pressed.connect(_restore)
	_apply = _button("apply_finish", "应用方案", 636, 246, 253, 48, true)
	_apply.pressed.connect(_commit)
	_update()


func _field(id: String, content: String, hint: String, y: int, limit: int) -> LineEdit:
	var field := LineEdit.new()
	field.name = id
	field.position = Vector2(567, y)
	field.size = Vector2(322, 37)
	field.max_length = limit
	field.placeholder_text = hint
	field.text = content
	field.editable = not _sealed
	field.add_theme_font_size_override("font_size", 15)
	field.add_theme_color_override("font_color", PAPER)
	field.add_theme_color_override("font_placeholder_color", Color("#95aaa4"))
	field.add_theme_color_override("caret_color", GOLD)
	field.add_theme_stylebox_override("normal", _style(INK))
	field.add_theme_stylebox_override("read_only", _style(INK))
	field.add_theme_stylebox_override("focus", _style(Color.TRANSPARENT, GOLD))
	field.text_changed.connect(_changed)
	field.focus_exited.connect(_sync_fields)
	field.text_submitted.connect(func(_value: String) -> void: field.release_focus())
	add_child(field)
	return field


func _changed(_value: String) -> void:
	_sync_fields()


func _sync_fields() -> void:
	if not is_inside_tree() or not is_instance_valid(_engraving):
		return
	if _draft.title == _title.text.strip_edges() and _draft.engraving == _engraving.text.strip_edges():
		return
	_draft.title = _title.text.strip_edges()
	_draft.engraving = _engraving.text.strip_edges()
	_update()


func _tint(index: int) -> void:
	_draft.color = _rules.data.palette[index].color
	_update()


func _restore() -> void:
	_draft = _state.initial.duplicate()
	_title.text = _draft.title
	_engraving.text = _draft.engraving
	_update()


func _commit() -> void:
	_sync_fields()
	if not _sealed and not _apply.disabled:
		action.emit("finish_apply", JSON.stringify(_draft))


func _update() -> void:
	var details := _rules.estimate(_draft, _state.initial, _state.faction)
	var valid := _rules.valid(_draft)
	var dirty: bool = _draft != _state.design
	_apply.disabled = not dirty or _sealed or not valid
	_apply.text = "成品已交付" if _sealed else ("应用方案" if dirty else "已应用")
	_reset.disabled = _sealed or _draft == _state.initial
	_label.text = "%s    /    %s" % [details.paint, details.hint]
	_line.text = "《%s》    %s" % [_draft.title if _draft.title else "未命名", _draft.engraving]
	_cost.text = "加付 +%d     工费 −%d" % [details.bonus, details.fee]
	_net.text = "定制净额  %+d" % (details.bonus - details.fee)
	for i in _buttons.size():
		var color: String = _rules.data.palette[i].color
		var selected: bool = _draft.color == color
		var tint := Color.from_string(color, Color("#314444"))
		var border := PAPER if selected else Color.TRANSPARENT
		for state in ["normal", "pressed", "disabled", "hover"]:
			var hover: bool = state == "hover"
			_buttons[i].add_theme_stylebox_override(state, _style(tint, GOLD if hover else border, 3))
	if valid:
		# 预览叠加当前枪型与配件，提交定制时仍只传涂装、名称和刻字。
		if _build.is_empty():
			_preview.display(_draft)
		else:
			_preview.display(_draft.merged({"family": _build.family, "mods": _build.mods}))
	else:
		_line.text = "文字含不支持的字符，请修改后重试。"


func _style(fill: Color, border := Color.TRANSPARENT, width := 1) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(width)
	style.set_content_margin_all(5)
	return style


func _button(id: String, caption: String, x: int, y: int, w: int, h: int, primary := false) -> Button:
	var btn := Button.new()
	btn.name = id
	btn.text = caption
	btn.position = Vector2(x,y)
	btn.size = Vector2(w,h)
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", 15 if primary else 14)
	var bg := GOLD if primary else Color("#27403f")
	for state in ["normal", "hover", "pressed", "disabled"]:
		var fill := bg.lightened(0.11) if state == "hover" else bg
		if state == "disabled":
			fill = Color("#223936")
		btn.add_theme_stylebox_override(state, _style(fill))
		var key := "font_color" if state == "normal" else "font_" + str(state) + "_color"
		btn.add_theme_color_override(key, SUB if state == "disabled" else (INK if primary else PAPER))
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	add_child(btn)
	return btn


func _box(x: int, y: int, w: int, h: int, color: Color) -> void:
	var rect := ColorRect.new()
	rect.color = color
	rect.position = Vector2(x,y)
	rect.size = Vector2(w,h)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(rect)


func _text(value: String, x: int, y: int, w: int, h: int, size_px: int, color: Color, right := false) -> Label:
	var label := Label.new()
	label.text = value
	label.position = Vector2(x,y)
	label.size = Vector2(w,h)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if right:
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.add_theme_font_size_override("font_size", size_px)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.clip_text = true
	add_child(label)
	return label
