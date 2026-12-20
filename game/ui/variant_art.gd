extends RefCounted
## 可替换的美术外壳，只绘制外部轮廓、通行徽记和饰板。
## 使用图稿坐标绘制平面，再把各色块合成单个顶点着色网格。
const EDGE := Color("#182831")
const DARK := Color("#2a414c")
const STEEL := Color("#657983")
const BAR := Color("#97aba6")
const GOLD := Color("#f3b14f")
const IVORY := Color("#f5e7bf")
const MINT := Color("#6df1c9")
const ORANGE := Color("#f05b32")
const RED := Color("#a4372a")

var _surface := SurfaceTool.new()
var _paint: Color
var _shade: Color


func build(design: Dictionary) -> ArrayMesh:
	_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var family: String = design.get("family", "pistol")
	var natural := Color("#39857f") if family == "carbine" else Color("#c55231")
	_paint = Color.from_string(design.get("color", ""), natural)
	_shade = _paint.lerp(EDGE, 0.42)
	match family:
		"carbine": _line_runner()
		"scatter": _storm()
	var mods: Dictionary = design.get("mods", {})
	_sight(mods.get("sight", ""))
	_trim(mods.get("shell", ""))
	_badge(mods.get("emblem", ""))
	var result := _surface.commit()
	if result != null and result.get_surface_count() > 0:
		var material := StandardMaterial3D.new()
		material.vertex_color_use_as_albedo = true
		material.roughness = 0.57
		material.metallic = 0.16
		result.surface_set_material(0, material)
	return result


func _line_runner() -> void:
	# 巡线车的斜撑、反光条、三枚信号灯。
	_plate(-79, 37, 31, 36, 35, DARK)
	_plate(-72, 37, 7, 40, 37, BAR)
	_plate(-85, 38, 12, 37, 37, _shade)
	_extrude([-177,43, -150,51, -101,51, -82,44, -82,25, -122,25, -139,19, -174,17], 26, _paint)
	_extrude([-172,38, -139,45, -100,45, -100,36, -140,36, -173,29], 27, _shade)
	_beam(Vector2(-169,-21), Vector2(-84,24), 10, 16, STEEL)
	_beam(Vector2(-151,-12), Vector2(-95,18), 3, 18, DARK)
	_extrude([-180,41, -163,44, -151,-14, -157,-25, -166,-25], 32, DARK)
	_beam(Vector2(-181,42), Vector2(-167,-27), 9, 35, EDGE)
	_beam(Vector2(-161,29), Vector2(-154,-7), 5, 33, _paint)
	for x in [-143, -133, -123]:
		_beam(Vector2(x,26), Vector2(x+4,33), 5, 29, GOLD)
	_disc(-83,34,4,40,STEEL)
	_disc(-83,34,2,42,EDGE)

	# 向前延伸的鳍形罩壳。中部留出原工单上的两行文字。
	_extrude([70,23, 102,23, 128,54, 198,54, 204,44, 204,20, 186,9, 137,4, 130,-6, 83,-6, 70,2], 30, DARK)
	_plate(116, 15, 89, 20, 32, _shade)
	_extrude([108,55, 126,60, 184,60, 195,53, 195,15, 185,9, 132,9, 115,16], 36, _paint)
	_plate(151, 42, 80, 18, 38, _shade)
	for i in 6:
		_beam(Vector2(121+i*12,36), Vector2(126+i*12,48), 6, 40, EDGE)
	_plate(164, 21, 50, 6, 38, DARK, 1)
	_plate(164, 21, 43, 2.5, 40, MINT, 0)
	_plate(200, 37, 11, 42, 38, STEEL)
	_plate(199, 38, 5, 31, 40, EDGE, 1)
	_tube(205, 245, 38, 10, STEEL)
	_tube(215, 221, 38, 12, DARK)
	_tube(228, 234, 38, 12, DARK)
	_tube(240, 246, 38, 15, GOLD)
	_tube(246, 263, 38, 15, DARK)
	_tube(263, 264, 38, 9, EDGE)
	_plate(97, 13, 12, 6, 34, GOLD, 1)
	_extrude([46,-5, 79,-5, 94,-50, 84,-56, 55,-54], 22, STEEL)
	_extrude([48,-6, 73,-6, 84,-46, 57,-46], 24, DARK)
	_beam(Vector2(65,-49), Vector2(90,-49), 6, 26, _paint)
	for i in 3:
		_beam(Vector2(57+7*i,-17), Vector2(62+7*i,-37), 3, 26, STEEL)


func _storm() -> void:
	# 雷雨的厚重货舱，金色防撞饰条沿大色块错开。
	_extrude([-130,30, -110,51, -70,52, -63,46, -63,9, -105,-19, -119,-19, -128,5], 35, _shade)
	_extrude([-129,30, -105,46, -75,46, -75,19, -104,5, -119,5], 38, _paint)
	_plate(-92,29,29,16,40,DARK)
	for i in 3:
		_plate(-101+i*9,29,5,9,42,GOLD,1)
	_beam(Vector2(-134,27), Vector2(-120,-20), 10, 42, EDGE)
	_plate(-68,32,11,53,39,STEEL)
	_plate(-69,30,5,22,41,EDGE,1)
	for y in [15, 52]:
		_tube(115, 211, y, 18, DARK)
		_tube(173, 182, y, 19, STEEL)
		_tube(190, 198, y, 21, _paint)
		_tube(206, 218, y, 21, STEEL)
		_tube(218, 219, y, 15, EDGE)
		_tube(219, 220, y, 10, Color("#0b161d"))
	_extrude([103,53, 118,75, 156,75, 167,60, 167,3, 153,-11, 112,-11, 94,2, 94,23, 103,27], 46, _paint)
	_plate(133,34,52,50,48,_shade,7)
	_plate(133,34,44,38,50,DARK,6)
	_disc(133,34,17,52,EDGE)
	_disc(133,34,13,54,GOLD)
	_disc(133,34,9,56,DARK)
	_disc(133,34,5,58,ORANGE)
	_plate(167,33,9,76,47,STEEL)
	for x in [115, 130, 145]:
		_beam(Vector2(x,59), Vector2(x+6,69), 7, 48, IVORY)
	_extrude([49,-2, 108,-2, 118,-15, 110,-30, 58,-30, 49,-21], 35, DARK)
	_plate(84,-14,55,20,37,_paint)
	for i in 4:
		_beam(Vector2(63+i*12,-22), Vector2(67+i*12,-7), 6, 38, _shade)


func _sight(id: String) -> void:
	if id.is_empty():
		return
	_plate(1,56,51,8,24,DARK)
	_plate(1,60,37,5,22,STEEL,1)
	match id:
		"dot":
			_extrude([-17,62, -4,78, 13,78, 17,61], 21, EDGE)
			_plate(2,68,17,6,23,ORANGE,2)
			_disc(7,68,2.3,24,IVORY)
			_plate(9,78,15,4,21,RED,1)
		"halo":
			_plate(1,67,22,13,15,DARK)
			_disc(1,80,20,17,EDGE)
			_disc(1,80,16,19,GOLD)
			_disc(1,80,12,20,DARK)
			_disc(1,80,8,22,Color("#217877"))
			_disc(1,80,4,23,MINT)
			for x in [-23, 25]:
				_plate(x,80,9,7,20,STEEL,1)
		"scope":
			_plate(0,68,25,13,17,DARK)
			_tube(-46, 44, 81, 11, STEEL)
			_tube(-49,-30,81,16,DARK)
			_tube(-40,-34,81,17,GOLD)
			_tube(-50,-49,81,11,MINT)
			_tube(-16,15,81,14,EDGE)
			_tube(23,48,81,18,DARK)
			_tube(42,46,81,19,GOLD)
			_tube(48,49,81,13,MINT)
			_plate(0,96,14,8,18,DARK,1)
			_disc(0,81,8,30,BAR)
			_disc(0,81,5,32,EDGE)


func _trim(id: String) -> void:
	if id.is_empty():
		return
	_plate(-30,39,62,26,31,EDGE,4)
	match id:
		"stripe":
			_plate(-30,39,56,22,33,GOLD)
			for x in [-54,-39,-24]:
				_beam(Vector2(x,29), Vector2(x+10,49), 7, 35, EDGE)
		"fin":
			_plate(-30,39,56,22,33,RED)
			for x in [-45,-32,-19]:
				_extrude([x,31, x+8,31, x-4,56, x-16,65], 38, BAR)
				_beam(Vector2(x+2,35), Vector2(x-8,54), 3, 39, STEEL)
		"coil":
			_plate(-30,39,57,18,32,Color("#237677"))
			for x in [-53,-44,-35,-26,-17,-8]:
				_plate(x,39,5,20,34,MINT,1)
			for x in [-59,-1]:
				_plate(x,39,5,24,34,BAR,1)


func _badge(id: String) -> void:
	if id.is_empty():
		return
	_disc(-49,-49,15,32,EDGE)
	match id:
		"star":
			_disc(-49,-49,13,34,RED)
			var points := []
			for i in 10:
				var r := 12 if i%2 == 0 else 5
				points.append(-49 + sin(i*PI/5)*r)
				points.append(-49 + cos(i*PI/5)*r)
			_extrude(points, 36, GOLD)
		"seal":
			_disc(-49,-49,13,34,IVORY)
			_disc(-49,-49,10,35,Color("#435187"))
			_plate(-49,-49,5,21,36,IVORY,1)
			_plate(-49,-47,16,5,37,IVORY,1)
			_disc(-49,-47,2.5,38,GOLD)
		"post":
			_plate(-49,-49,25,22,34,IVORY,1)
			_disc(-54,-49,6,35,RED)
			for y in [-55,-49,-43]:
				_plate(-43,y,10,2.6,36,DARK,0)


func _beam(a: Vector2, b: Vector2, width: float, depth: float, color: Color) -> void:
	var n := (b-a).normalized().orthogonal() * width * 0.5
	_extrude([a.x+n.x,a.y+n.y, b.x+n.x,b.y+n.y, b.x-n.x,b.y-n.y, a.x-n.x,a.y-n.y], depth, color)


func _plate(x: float, y: float, w: float, h: float, depth: float, color: Color, corner := 2.0) -> void:
	var l := x - w * 0.5
	var r := x + w * 0.5
	var t := y + h * 0.5
	var b := y - h * 0.5
	var c := minf(corner, minf(w,h)*0.4)
	if c == 0:
		_extrude([l,b, r,b, r,t, l,t], depth, color)
	else:
		_extrude([l+c,b, r-c,b, r,b+c, r,t-c, r-c,t, l+c,t, l,t-c, l,b+c], depth, color)


func _disc(x: float, y: float, radius: float, depth: float, color: Color) -> void:
	var outline := []
	for i in 12:
		var point := Vector2.from_angle(TAU*i/12.0) * radius
		outline.append(x + point.x)
		outline.append(y + point.y)
	_extrude(outline, depth, color)


func _extrude(values: Array, depth: float, color: Color) -> void:
	var path := PackedVector2Array()
	for i in range(0, values.size(), 2):
		path.append(Vector2(values[i], values[i+1]))
	if Geometry2D.is_polygon_clockwise(path):
		path.reverse()
	var indices := Geometry2D.triangulate_polygon(path)
	var front := PackedVector3Array()
	var back := PackedVector3Array()
	for point in path:
		front.append(Vector3(point.x, point.y, depth*0.5))
		back.append(Vector3(point.x, point.y, -depth*0.5))
	for i in range(0, indices.size(), 3):
		var a := indices[i]
		var b := indices[i+1]
		var c := indices[i+2]
		_face(front[a], front[c], front[b], color)
		_face(back[a], back[b], back[c], color)
	for i in path.size():
		var j := (i+1)%path.size()
		_face(front[i], front[j], back[j], color)
		_face(back[j], back[i], front[i], color)


func _tube(left: float, right: float, y: float, radius: float, color: Color) -> void:
	for i in 12:
		var a := Vector2.from_angle(TAU*i/12.0) * radius
		var b := Vector2.from_angle(TAU*(i+1)/12.0) * radius
		var p := Vector3(left, y+a.x, a.y)
		var q := Vector3(left, y+b.x, b.y)
		var r := Vector3(right, y+b.x, b.y)
		var s := Vector3(right, y+a.x, a.y)
		_face(p, s, q, color)
		_face(q, s, r, color)
		_face(p, q, Vector3(left,y,0), color)
		_face(r, s, Vector3(right,y,0), color)


func _face(a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	_surface.set_normal((c-a).cross(b-a).normalized())
	_surface.set_color(color.srgb_to_linear())
	for p: Vector3 in [a,b,c]:
		_surface.add_vertex(p * 0.001)
