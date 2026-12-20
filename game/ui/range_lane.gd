extends Control
## 试射道只负责瞄准与即时反馈。落点和故障均来自工单，动画不参与结算。

signal fired(aim: Vector2)

const CENTER := Vector2(280, 148)
const RADIUS := 94.0
const LANE_SIZE := Vector2(560, 350)
const DARK := Color("#102221")
const AMBER := Color("#ffbf64")
const PAPER := Color("#e9d9b4")
const RATE := 22050
var _shots: Array = []
var _paint := Color("#506961")
var _enabled := false
var _cursor := CENTER
var _pulse := 0.0
var _impact := false
var _warning := 0.0
var _player: AudioStreamPlayer
var _sounds := {}


func _ready() -> void:
	size = LANE_SIZE
	clip_contents = true
	mouse_exited.connect(_leave)
	set_process(false)
	if DisplayServer.get_name() != "headless":
		_player = AudioStreamPlayer.new()
		_player.volume_db = -9.0
		add_child(_player)
		_sounds = {true: _report(true), false: _report(false)}


func present(shots: Array, tint: String, enabled: bool) -> void:
	_shots = shots.duplicate(true)
	_paint = Color.from_string(tint, Color("#506961"))
	_enabled = enabled
	mouse_default_cursor_shape = Control.CURSOR_CROSS if enabled else Control.CURSOR_ARROW
	if shots.is_empty():
		_warning = 0.0
		_pulse = 0.0
		_cursor = CENTER
	queue_redraw()


func _leave() -> void:
	_cursor = CENTER
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if not _enabled:
		return
	if event is InputEventMouseMotion or event is InputEventMouseButton:
		_cursor = event.position
		queue_redraw()
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		pull()


func pull() -> void:
	if not _enabled:
		return
	var aim := (_aim_point() - CENTER) / RADIUS
	if aim.length_squared() > 1.0:
		_warning = 1.2
		set_process(true)
		queue_redraw()
		return
	_warning = 0.0
	var point := (aim * 100.0).round()
	if point.length_squared() > 10000.0:
		point = (aim * 99.0).round()
	fired.emit(point)


func blast(hit: bool) -> void:
	_pulse = 1.0
	_impact = hit
	set_process(true)
	if _player:
		_player.stream = _sounds[hit]
		_player.play()
	queue_redraw()


func _process(delta: float) -> void:
	_pulse = maxf(0.0, _pulse - delta * 3.0)
	_warning = maxf(0.0, _warning - delta)
	if _pulse <= 0 and _warning <= 0:
		set_process(false)
	queue_redraw()


func _draw() -> void:
	_corridor()
	_sheet()
	for i in _shots.size():
		var mark: Dictionary = _shots[i]
		if mark.hit:
			var hole := CENTER + Vector2(mark.x, mark.y) * (RADIUS / 100.0)
			_mark(hole, i)
	_handpiece()
	if _enabled:
		_reticle()
	if _warning > 0 or (not _impact and _pulse > 0):
		var warning := "请瞄准圆靶" if _warning > 0 else "空响"
		_box(212, 11, 136, 25, Color("#2f231cea"))
		draw_string(ThemeDB.fallback_font, Vector2(212, 29), warning, HORIZONTAL_ALIGNMENT_CENTER, 136, 15, AMBER)


func _box(x: float, y: float, w: float, h: float, color: Color) -> void:
	draw_rect(Rect2(x, y, w, h), color)


func _poly(coords: Array, color: Color) -> void:
	var vertices := PackedVector2Array()
	for i in range(0, coords.size(), 2):
		vertices.append(Vector2(coords[i], coords[i + 1]))
	draw_colored_polygon(vertices, color)


func _glow(at: Vector2, radius: float, tint: Color, strength: float) -> void:
	for j in range(9, 0, -1):
		draw_circle(at, radius * j / 9.0, Color(tint, strength * 0.015 * (10 - j)))


func _corridor() -> void:
	draw_rect(Rect2(Vector2.ZERO, LANE_SIZE), Color("#152628"))
	# 成对的拱肋与灯，沿中央轨道逐渐缩小。
	for mirror in [false, true]:
		draw_set_transform(Vector2(560 if mirror else 0, 0), 0, Vector2(-1 if mirror else 1, 1))
		_poly([0,0, 278,148, 0,350], Color("#304342"))
		_poly([0,304, 280,160, 280,350, 0,350], Color("#47524a"))
		for i in 8:
			draw_line(Vector2(0, 18 + i * 39), CENTER, Color("#132325"), 2.0, true)
		for x in [12, 118, 221]:
			draw_line(Vector2(x, 350), Vector2(280, 160), DARK, 6.0, true)
			draw_line(Vector2(x+4, 350), Vector2(280, 160), Color("#98a188"), 1.5, true)
		for j in range(3, 0, -1):
			var u := 1.0 - pow(0.76, j)
			var x := roundi(280 * u)
			var top := roundi(148 * u)
			var foot := roundi(308 - 148 * u)
			_box(x-26, top-6, 27, foot-top+12, Color("#0f2123"))
			_box(x-13, top, 10, foot-top, Color("#465756"))
			_box(x-4, top, 3, foot-top, Color("#7d8472"))
			_box(x-18, foot-36, 15, 35, Color("#9e623a"))
			for y in range(3):
				_poly([x-18,foot-35+y*11, x-3,foot-30+y*11, x-3,foot-25+y*11, x-18,foot-30+y*11], DARK)
			draw_line(Vector2(x-14,top+2), Vector2(x+70,top-70), DARK, 19, true)
			draw_line(Vector2(x-4,top), Vector2(x+66,top-70), Color("#506764"), 4, true)
			_box(x-12, top+21, 7, 31, Color("#d18c4a"))
			_box(x-11, top+22, 5, 29, Color("#fff8be"))
			_glow(Vector2(x-9, top+36), 36, AMBER, 0.74)
		_box(0, 0, 19, 350, DARK)
		_box(3, 0, 3, 350, Color("#435757"))
		_poly([0,258, 157,209, 157,220, 0,286], Color("#0f1919"))
		draw_line(Vector2(1,259), Vector2(157,209), Color("#89947a"), 3, true)
		_poly([0,0, 138,0, 232,222, 80,285], Color("#ecb0580c"))
	draw_set_transform(Vector2.ZERO)
	# 左侧工位号，右侧三发指示。
	_box(10, 97, 41, 67, DARK)
	_box(12, 99, 37, 63, Color("#bc763a"))
	_box(12, 99, 37, 4, AMBER)
	draw_string(ThemeDB.fallback_font, Vector2(12, 122), "GJ", HORIZONTAL_ALIGNMENT_CENTER, 37, 14, DARK)
	draw_string(ThemeDB.fallback_font, Vector2(12, 151), "07", HORIZONTAL_ALIGNMENT_CENTER, 37, 23, DARK)
	_box(516, 91, 30, 91, Color("#0f2320"))
	_box(518, 93, 26, 87, Color("#42514c"))
	for i in 3:
		var light := Vector2(531, 109 + 27 * i)
		draw_circle(light, 10, DARK)
		var lit := i < _shots.size()
		var hue := Color("#73f6ca") if lit and _shots[i].hit else Color("#ff7355")
		draw_circle(light, 6, hue if lit else Color("#6b7062"))
		if lit:
			_glow(light, 24, hue, 0.9)
	# 头顶吊轨和反射灯。
	_box(0, 0, 560, 7, Color("#111b19"))
	_box(96, 2, 368, 4, Color("#5e7164"))
	_box(167, 0, 226, 15, Color("#0d1b1c"))
	_box(176, 8, 208, 7, Color("#ffcc79"))
	_box(178, 9, 204, 4, Color("#fff8dc"))
	_poly([175,14, 386,14, 485,292, 69,292], Color("#ffdd991b"))
	for i in [205, 355]:
		_box(i-3, 16, 7, 48, DARK)
		_box(i, 16, 2, 48, Color("#916949"))
	for i in 36:
		draw_circle(Vector2((i*1411+17)%559,(i*1457+41)%325), 0.85, Color("#fff6c366"))


func _sheet() -> void:
	_box(156, 33, 248, 242, Color("#13211fe3"))
	_box(160, 29, 240, 238, Color("#77553e"))
	_box(164, 33, 232, 230, PAPER)
	_poly([164,248, 396,222, 396,263, 164,263], Color("#705d3414"))
	draw_rect(Rect2(170, 39, 220, 218), Color("#ab936d"), false, 1)
	for x in [205, 355]:
		_box(x-9, 26, 18, 17, DARK)
		_box(x-9, 29, 18, 4, Color("#79867b"))
		draw_circle(Vector2(x, 37), 2.5, AMBER)
	for i in range(10, 0, -1):
		var r := RADIUS * i / 10.0
		var color := DARK if i >= 6 else PAPER
		if i == 5:
			draw_circle(CENTER, r, DARK, true, -1.0, true)
		if i == 2:
			draw_circle(CENTER, r, Color("#c45431"), true, -1.0, true)
		draw_arc(CENTER, r, 0.0, TAU, 96, color, 2.0 if i == 10 else 0.85, true)
	for axis in [Vector2.UP, Vector2.DOWN, Vector2.RIGHT, Vector2.LEFT]:
		draw_line(CENTER+axis*92, CENTER+axis*104, DARK, 2)
		for j in [2,4,6]:
			var p: Vector2 = CENTER+axis*(10.5-j)*9.4
			draw_string(ThemeDB.fallback_font, p+Vector2(-5, 3), str(j), HORIZONTAL_ALIGNMENT_CENTER, 10, 9, DARK if j <= 4 else PAPER)
	for y in [47,246]:
		_box(179, y, 14, 3, Color("#bf6038"))
		_box(367, y, 14, 3, Color("#bf6038"))


func _mark(at: Vector2, index: int) -> void:
	for i in 7:
		var d := Vector2.from_angle(i * TAU / 7 + index)
		draw_line(at, at + d * (5 + ((i+index)*17)%4), PAPER, 1.6)
	draw_circle(at, 5.5, Color("#f89c55"), true, -1, true)
	draw_circle(at, 4, Color("#101716"), true, -1, true)
	var tag := at + Vector2.from_angle(-1.0 + index * TAU/3) * 18
	draw_line(at, tag, Color("#dd7529"), 1.3)
	draw_circle(tag, 8, DARK, true, -1, true)
	draw_string(ThemeDB.fallback_font, tag + Vector2(-7,4), str(index+1), HORIZONTAL_ALIGNMENT_CENTER, 14, 11, AMBER)
	if index == _shots.size()-1 and _impact and _pulse > 0:
		draw_arc(at, 6.0+24.0*(1.0-_pulse), 0, TAU, 40, Color(AMBER, _pulse), 2, true)


# 屏幕上的准星和实际点击采样共用同一偏移。连续抢按会影响精准奖励。
func _aim_point() -> Vector2:
	if not _impact or _pulse <= 0.0:
		return _cursor
	return _cursor + Vector2(9, -43) * _pulse * _pulse


func _reticle() -> void:
	var p := _aim_point()
	if p.distance_to(CENTER) > RADIUS:
		if _warning > 0:
			draw_arc(CENTER, RADIUS, 0.0, TAU, 96, Color("#ff593f"), 3.0, true)
		return
	var gap := 6.0 + _pulse * 12.0
	for axis in [Vector2.UP, Vector2.DOWN, Vector2.RIGHT, Vector2.LEFT]:
		draw_line(p+axis*(gap-1), p+axis*(gap+10), DARK, 4)
		draw_line(p+axis*gap, p+axis*(gap+9), Color("#a2ffe5"), 2)
	draw_circle(p, 2.8, DARK)
	draw_circle(p, 1.6, Color("#c4ffef"))


func _handpiece() -> void:
	var aim := (_aim_point()-CENTER).limit_length(RADIUS) if _enabled else Vector2.ZERO
	var kick := pow(_pulse, 3) * (1.0 if _impact else 0.12)
	var top := (Vector2(304, 228) if _enabled else Vector2(332, 245)) + aim * Vector2(0.78, 0.6) + Vector2(7,-22)*kick
	var flash := clampf((_pulse - 0.72) / 0.28, 0.0, 1.0) if _impact else 0.0
	if flash > 0:
		_glow(top, 110, AMBER, flash*1.5)
		for i in 7:
			var d := Vector2.from_angle(i*0.52-3.5)
			var length := (30+((i+3)*47)%55) * flash
			var a := top + d*length
			draw_colored_polygon(PackedVector2Array([top+d.orthogonal()*10, a, top-d.orthogonal()*10]), Color("#ffbe53"))
		draw_circle(top, 22*flash, Color("#fffad1"))
	var shadow := Color("#101d20")
	var side := _paint.darkened(0.45)
	var lit := _paint.lightened(0.29).lerp(AMBER, flash)
	draw_set_transform(top, -0.15 - aim.x * 0.0015 - 0.1 * kick)
	# 手套和护腕，随击发动画一同抬起。
	_poly([-6,81, 26,58, 60,60, 87,80, 104,116, 175,211, 27,236, -22,135], shadow)
	_poly([11,88, 52,66, 78,77, 101,120, 72,149, 5,159, -16,126], Color("#76503d"))
	_poly([-17,96, -8,79, 25,66, 44,81, 5,94, 14,134, -12,125], Color("#a56e50"))
	_poly([68,76, 81,84, 91,105, 86,115, 68,96], Color("#bb8762"))
	_poly([1,103, 39,96, 66,91, 83,121, 24,165], Color("#392b28"))
	_poly([2,150, 101,114, 158,180, 37,236], Color("#2f4440"))
	_poly([0,148, 101,111, 111,125, 6,164], Color("#59675b"))
	_poly([7,164, 111,125, 114,132, 10,171], Color("#1b2b2e"))
	# 顶面斜切、侧面、尾部。
	_poly([-19,3, 16,1, 61,61, 62,101, 55,108, 3,108, -14,61], shadow)
	_poly([-16,9, 15,6, 50,72, -3,76], side)
	_poly([-19,1, 14,1, 22,7, 59,56, 59,83, 49,93, 3,94, -19,28], _paint)
	_poly([-19,3, -13,-2, 13,-2, 48,51, 39,59, -2,59], lit)
	_poly([-13,2, 11,2, 39,49, 3,49], _paint)
	_poly([-20,3, -3,58, 0,90, -19,28], side)
	_poly([14,0, 19,4, 58,56, 45,56], side)
	for i in 4:
		var u := i * 4.0
		draw_line(Vector2(-12-u*0.32, 36-u), Vector2(-8-u*0.3, 60-u), shadow, 2)
	_poly([-3,57, 5,50, 47,50, 59,57, 59,83, 50,94, 3,94], _paint.darkened(0.2))
	_poly([0,60, 6,55, 47,55, 55,60, 55,80, 48,87, 5,87], shadow)
	_box(7, 62, 41, 20, Color("#304144"))
	_box(10, 65, 35, 5, Color("#51625d"))
	for x in [13,42]:
		draw_circle(Vector2(x,76), 2, AMBER)
	_box(-6, -8, 10, 11, shadow)
	_box(-4, -7, 6, 5, AMBER)
	_poly([-3,51, -3,37, 11,37, 15,45, 27,45, 27,37, 45,37, 49,52], shadow)
	for x in [4,36]:
		draw_circle(Vector2(x,43), 3, Color("#8bffcb"))
	draw_set_transform(Vector2.ZERO)


func _report(hit: bool) -> AudioStreamWAV:
	var frames := ceili(RATE * (0.39 if hit else 0.12))
	var pcm := PackedByteArray()
	pcm.resize(frames * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = 704
	var rumble := 0.0
	for i in frames:
		var t := float(i) / RATE
		var noise := rng.randf_range(-1.0, 1.0)
		rumble = lerpf(rumble, noise, 0.21)
		var sound := (noise + sin(TAU * 915 * t)) * exp(-76*t) * 0.28
		if hit:
			sound += 1.6 * rumble * exp(-14*t) + 0.65 * sin(TAU * (142 - 321*t) * t) * exp(-27*t)
			sound += 0.13 * noise * exp(-550*absf(t-0.087))
		pcm.encode_s16(2*i, roundi(28000 * clampf(sound, -1.0, 1.0)))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = pcm
	return wav
