extends RefCounted
## 纸靶采用游戏内无量纲坐标。固定偏移让同一份工单重放出同一组故障痕迹。
const PARTS := ["magazine", "grip", "slide"]
const LABELS := {"magazine": "弹匣", "grip": "握把", "slide": "套筒"}
const FEES := {"magazine": 65, "grip": 35, "slide": 50}
const TIGHT := 20
const JITTER := [Vector2i(-5, 7), Vector2i(7, -6), Vector2i(3, 4)]
const HINTS := {"magazine": "第二格断讯", "grip": "横向漂移", "slide": "纵向漂移"}

var service := false
var started := false
var phase := "ready"
var shots: Array = []
var bonus := 0
var attempt := 1
var diagnosed := ""
var batch := ""
var fee := 0
var _fault := ""
var required: bool:
	get: return (service or started) and phase != "passed"


func invalidate() -> void:
	if not shots.is_empty():
		attempt += 1
	shots.clear()
	phase = "ready"
	_fault = ""
	bonus = 0
	batch = ""
	diagnosed = ""
	fee = 0


func fire(x: int, y: int, fault: String, zone := TIGHT) -> bool:
	if not phase in ["ready", "firing"] or absi(x) > 100 or absi(y) > 100 or x*x + y*y > 10000:
		return false
	if phase == "firing" and fault != _fault:
		return false
	started = true
	_fault = fault
	var index := shots.size()
	var delta: Vector2i = JITTER[index]
	if fault == "grip":
		delta.x += [-44, 55, -53][index]
	if fault == "slide":
		delta.y += [48, -54, 53][index]
	var hit := fault != "magazine" or index != 1
	shots.append({"x": x + delta.x, "y": y + delta.y, "hit": hit,
		"aim_x": x, "aim_y": y, "score": maxi(0, 10 - floori(Vector2(x + delta.x, y + delta.y).length() / 10.0)) if hit else 0})
	if shots.size() < 3:
		phase = "firing"
	elif not fault.is_empty():
		phase = "diagnose"
	else:
		phase = "passed"
		bonus = 60
		for point in shots:
			if point.x * point.x + point.y * point.y > zone * zone:
				bonus = 40
	return true


func identify(part: String, id: String, warranty: bool) -> bool:
	if phase != "diagnose" or part != _fault or id.is_empty():
		return false
	diagnosed = part
	batch = id
	fee = 0 if warranty else FEES[part]
	phase = "repair"
	return true


func model() -> Dictionary:
	var total := 0
	for point in shots:
		total += int(point.score)
	return {
		"required": required, "service": service, "phase": phase, "shots": shots.duplicate(true),
		"bonus": bonus, "attempt": attempt, "score": total, "part": diagnosed, "batch": batch, "fee": fee,
		"signal": HINTS.get(_fault, "信号稳定") if shots.size() == 3 else "",
	}
