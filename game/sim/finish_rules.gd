extends RefCounted
## 报价与外观编辑共用的工艺规则。只对有变化的工序收一次费用。
const Catalog := preload("res://sim/part_catalog.gd")
const BLANK := {"color": "", "title": "", "engraving": ""}
var data := Catalog.read_map("res://data/finishes.json")


func valid(value: Variant) -> bool:
	if not value is Dictionary or value.size() != BLANK.size():
		return false
	for key in BLANK:
		if not value.get(key) is String:
			return false
		var field: String = value[key]
		if field != field.strip_edges() or field.length() > (8 if key == "title" else 12):
			return false
		for i in field.length():
			var code := field.unicode_at(i)
			if code < 32 or code in [127, 8232, 8233] or (code >= 8234 and code <= 8238):
				return false
	for swatch in data.palette:
		if swatch.color == value.color:
			return true
	return false


func estimate(design: Dictionary, initial: Dictionary, faction: String) -> Dictionary:
	var tint := 0
	for i in data.palette.size():
		if data.palette[i].color == design.color:
			tint = i
	var request: Dictionary = data.requests[faction]
	var fee := 0
	var bonus := 0
	if design.title != initial.title and not design.title.is_empty():
		bonus += int(data.name_bonus)
	if design.color != initial.color:
		fee += int(data.paint_cost)
	if design.engraving != initial.engraving:
		fee += int(data.inscription_cost)
		if not design.engraving.is_empty():
			bonus += int(data.inscription_bonus)
	var matches_style: bool = float(tint) in request.colors and (tint != 0 or not design.engraving.is_empty())
	if matches_style and (design.color != initial.color or (tint == 0 and design.engraving != initial.engraving)):
		bonus += int(data.style_bonus)
	return {"fee": fee, "bonus": bonus, "paint": data.palette[tint].name, "hint": request.hint, "match": matches_style}
