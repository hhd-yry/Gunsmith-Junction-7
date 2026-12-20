extends CanvasLayer
## 靶道与工单共用一份快照。面板只转发输入，靶纸可随时由班次重新显示。
signal action(kind: String, id: String)
const Lane := preload("res://ui/range_lane.gd")
const Proof := preload("res://sim/proof_run.gd")
const BG := Color("#0e1b1c")
const BOX := Color("#192c2c")
const RAISED := Color("#233c3a")
const LINE := Color("#36504d")
const TEXT := Color("#f5efdc")
const MUTED := Color("#acc1b9")
const GOLD := Color("#f5c27b")
const MINT := Color("#91dfbc")
const RED := Color("#ff9c80")
var lane := Lane.new()
var _body: Control


func _ready() -> void:
	layer = 21
	_rect(self, 0, 0, 960, 540, BG)
	_rect(self, 0, 0, 960, 63, BOX)
	_rect(self, 20, 16, 5, 31, GOLD)
	_rect(self, 598, 80, 342, 350, BOX)
	_rect(self, 20, 441, 560, 78, BOX)
	lane.name = "Lane"
	lane.position = Vector2(20, 80)
	add_child(lane)
	lane.fired.connect(func(aim: Vector2) -> void: action.emit("fire", "%d,%d" % [int(aim.x), int(aim.y)]))
	hide()


func present(model: Dictionary, message := "", failed := false) -> void:
	if _body:
		_body.hide()
		_body.queue_free()
	_body = Control.new()
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.size = Vector2(960, 540)
	add_child(_body)
	var trial: Dictionary = model["range"]
	var shots: Array = trial.shots
	var count := shots.size()
	var live: bool = not model.settled and model.progress == 9 and trial.phase in ["ready", "firing"]
	var design: Dictionary = model.studio.design
	var build: Dictionary = model.get("build", {})
	lane.present(shots, design.color, live, build)
	var title := "试射道  07" if not trial.service else "返修道  07"
	_text(title, 37, 10, 148, 42, 24, GOLD)
	var item: String = design.title if not design.title.is_empty() else model.customer + "的委托"
	_text("工单 %02d    /    %s" % [model.round_no, item], 201, 4, 335, 30, 17)
	_text("%s    ·    红区 %d%%" % [build.get("name", "信使手枪"), int(build.get("zone", 20))], 201, 33, 335, 23, 14, MINT)
	_text("第 %02d 组" % trial.attempt, 547, 10, 105, 42, 15, MUTED)
	_text("余额   %d" % model.balance, 655, 10, 128, 42, 16, GOLD)
	_button("返回工位  Esc" if not model.settled else "返回账单  Esc", "back", 788, 12, 152, 39)
	_text("靶纸记录", 616, 87, 140, 35, 18)
	_text("%02d  /  30 环" % trial.score, 773, 87, 147, 35, 18, GOLD, HORIZONTAL_ALIGNMENT_RIGHT)
	for i in 3:
		_shot_row(i, shots[i] if i < count else {})
	var heading := ""
	var detail := ""
	var accent := MINT
	if model.progress < 9:
		heading = "待装配    %d / 9" % model.progress
		detail = "先装齐零件，再开始本组试射。"
		accent = GOLD
		_button("去工位重装" if trial.required else "去工位", "bench", 616, 365, 306, 46, true)
	elif live:
		heading = "复测中" if trial.attempt > 1 else ("返修检查" if trial.service else "三发验收")
		detail = "等准星回稳，再点击靶面或按空格。"
		if count == 0:
			detail = "返修品需排查异常，维修后再打三发。" if trial.service else "合格 +40，三发全中红区再加 20。"
		_button("击发    空格        %d / 3" % count, "shoot", 616, 365, 306, 46, true)
	elif trial.phase == "diagnose":
		heading = "异常    /    " + trial.signal
		detail = "对照下方诊断卡，选择故障件。"
		accent = RED
		for i in 3:
			var part: String = Proof.PARTS[i]
			_button(Proof.LABELS[part], "diag_" + part, 616 + 104*i, 365, 98, 46, false, "diagnose", part)
	elif trial.phase == "repair":
		heading = "待维修    /    %s  %s" % [Proof.LABELS[trial.part], trial.batch]
		detail = "保修原件免费，重装后需复测。" if trial.fee == 0 else "修理后保留批号。也可以用库存换件。"
		accent = RED
		var offer := "免费保修" if trial.fee == 0 else "修理    −%d" % trial.fee
		_button(offer, "repair", 616, 365, 182, 46, true)
		_button("换件  I", "stock", 806, 365, 116, 46)
	elif trial.phase == "passed":
		heading = "验收合格    /    +%d" % trial.bonus
		detail = "已随工单入账，原始靶纸留档。" if model.settled else "交付时结算，换件或拆卸需重测。"
		_button("查看账单" if model.settled else "回工位交付", "ledger" if model.settled else "bench", 616, 365, 306, 46, true)
	_text(heading, 616, 283, 312, 35, 18, accent)
	_text(detail, 616, 319, 315, 29, 15, MUTED)
	_text("诊断卡", 34, 451, 76, 25, 15, GOLD)
	_text("对照每发相对准星的偏差", 110, 451, 426, 25, 14, MUTED)
	for i in 3:
		var part: String = Proof.PARTS[i]
		var x := 34 + i*179
		_text(Proof.HINTS[part], x, 478, 94, 28, 15)
		_text("›   " + Proof.LABELS[part], x + 95, 478, 77, 28, 15, MINT)
		if i < 2:
			_rect(_body, x + 166, 482, 1, 19, LINE)
	var hint := message
	if hint.is_empty():
		if model.settled:
			hint = "已结算的靶纸只供查阅。"
		elif trial.required:
			hint = "本单需要通过三发验收才能交付。"
		else:
			hint = "点击靶面或按空格。首发后需验收合格。"
	_text("提示" if not failed else "请留意", 600, 445, 320, 24, 14, RED if failed else GOLD)
	var note := _text(hint, 600, 471, 340, 50, 15, RED if failed else TEXT)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	show()


func _shot_row(index: int, shot: Dictionary) -> void:
	var y := 125 + 51 * index
	_rect(_body, 616, y, 306, 1, LINE)
	var tint := MUTED
	var signal_text := "等待击发"
	var value := "—"
	if not shot.is_empty():
		if not shot.hit:
			signal_text = "断讯    /    无落点"
			tint = RED
			value = "0 环"
		else:
			var dx: int = shot.x - shot.aim_x
			var dy: int = shot.y - shot.aim_y
			signal_text = "横 %+03d      纵 %+03d" % [dx, dy]
			tint = RED if absi(dx) > 30 or absi(dy) > 30 else MINT
			value = "%d 环" % shot.score
	_text("0%d" % (index+1), 616, y, 49, 51, 16, MUTED)
	_text(signal_text, 665, y, 192, 51, 16, tint)
	_text(value, 852, y, 70, 51, 16, TEXT, HORIZONTAL_ALIGNMENT_RIGHT)
	if index == 2:
		_rect(_body, 616, y+51, 306, 1, LINE)


func _rect(parent: Node, x: int, y: int, w: int, h: int, color: Color) -> void:
	var rect := ColorRect.new()
	rect.position = Vector2(x,y)
	rect.size = Vector2(w,h)
	rect.color = color
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(rect)


func _text(value: String, x: int, y: int, w: int, h: int, font: int, color := TEXT, align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var label := Label.new()
	label.text = value
	label.position = Vector2(x,y)
	label.size = Vector2(w,h)
	label.clip_text = true
	label.add_theme_font_size_override("font_size", font)
	label.add_theme_color_override("font_color", color)
	label.horizontal_alignment = align
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_body.add_child(label)
	return label


func _button(value: String, key: String, x: int, y: int, w: int, h: int, primary := false, command := "", id := "") -> void:
	var button := Button.new()
	button.name = key
	button.text = value
	button.position = Vector2(x,y)
	button.size = Vector2(w,h)
	button.focus_mode = Control.FOCUS_NONE
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_size_override("font_size", 16)
	for state in ["normal", "hover", "pressed"]:
		var base := GOLD if primary else RAISED
		var style := StyleBoxFlat.new()
		style.bg_color = base.lightened(0.12) if state == "hover" else (base.darkened(0.18) if state == "pressed" else base)
		button.add_theme_stylebox_override(state, style)
		button.add_theme_color_override("font_color" if state == "normal" else "font_" + str(state) + "_color", BG if primary else TEXT)
	if key == "shoot":
		button.pressed.connect(lane.pull)
	else:
		button.pressed.connect(func() -> void: action.emit(command if command else key, id))
	_body.add_child(button)
