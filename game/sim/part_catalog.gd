extends RefCounted
## 模型工具与工位共享一个布局。原始 JSON 仅在此处换算为 Godot 坐标。

const CATALOG := "res://data/parts/pistol_001.json"
const LAYOUT := "res://data/parts/pistol_layout.json"
const ORDER := "res://data/orders/pistol_001.json"


static func read_map(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


static func load_kit() -> Dictionary:
	return make_kit(read_map(CATALOG), read_map(LAYOUT))


static func valid_values(values: Variant) -> bool:
	if not values is Dictionary:
		return false
	for value in values.values():
		if not (value is int or value is float) or not is_finite(value):
			return false
	return true


static func make_kit(catalog: Dictionary, layout: Dictionary) -> Dictionary:
	if not catalog.get("base") is Dictionary or not catalog.get("parts") is Array:
		return {}
	var slots: Array[Dictionary] = []
	var seen := {}
	for definition in catalog.parts:
		if not definition is Dictionary:
			return {}
		var id = definition.get("id")
		if not id is String or id.strip_edges().is_empty() or seen.has(id) or not layout.get(id) is Dictionary:
			return {}
		var shape: Dictionary = layout[id]
		if not _triple(shape.get("size_mm")) or not _triple(shape.get("offset_mm")):
			return {}
		var part: Dictionary = definition.duplicate(true)
		part.size = _meters(shape.size_mm)
		part.pos = _meters(shape.offset_mm)
		if minf(part.size.x, minf(part.size.y, part.size.z)) <= 0.0:
			return {}
		if not part.get("label") is String or part.label.strip_edges().is_empty() or not valid_values(part.get("values")):
			return {}
		var mass = part.get("mass_g")
		if not (mass is int or mass is float) or not is_finite(mass) or mass <= 0:
			return {}
		# 当前套件每类只有一个实例，实例编号独立于槽位名。
		part.instance_id = "kit01/" + id
		seen[id] = true
		slots.append(part)
	if slots.is_empty() or slots.size() != layout.size():
		return {}
	return {"slots": slots, "base": catalog.base.duplicate(true)}


static func _triple(values: Variant) -> bool:
	if not values is Array or values.size() != 3:
		return false
	for value in values:
		if not (value is float or value is int) or not is_finite(value):
			return false
	return true


static func _meters(values: Array) -> Vector3:
	return Vector3(values[0], values[1], values[2]) * 0.001
