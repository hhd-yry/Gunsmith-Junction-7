extends RefCounted
## 一张工单的枪型、装饰槽和试射加付区。只保存选择，费用与兼容性在重放时重算。
const Catalog := preload("res://sim/part_catalog.gd")
const DEFAULT := {"family":"pistol", "mods":{"sight":"", "shell":"", "emblem":""}}
const GROUPS := {"iron":"铁垒", "rust":"锈市", "abbey":"修道院"}
const SLOT_KEYS := ["sight","shell","emblem"]
var data := Catalog.read_map("res://data/mods.json")
var initial: Dictionary
var current: Dictionary
var group: String
var locked: bool
var bonus := 0
var fee := 0
var zone := 20


func _init(faction: String, start: Dictionary = DEFAULT, returning := false) -> void:
	initial = start.duplicate(true)
	current = start.duplicate(true)
	group = faction
	locked = returning
	zone = quote(current).zone


func fit_for(source: String, part: String) -> String:
	return data.sources.get(source, {}).get(part, "all")


func fits(row: Dictionary, family: String) -> bool:
	return family in data.fits[fit_for(row.source, row.part)]


func fit_text(key: String) -> String:
	if key == "all":
		return "通用"
	var names := PackedStringArray()
	for family in data.fits[key]:
		names.append(data.families[family].short)
	return " / ".join(names)


func quote(plan: Variant) -> Dictionary:
	if not plan is Dictionary or plan.size() != 2 or not plan.get("family") is String or not plan.get("mods") is Dictionary:
		return _error("改装方案不完整")
	var family: String = plan.family
	if not data.families.has(family) or plan.mods.size() != SLOT_KEYS.size():
		return _error("未知枪型或槽位")
	if locked and family != initial.family:
		return _error("保修单须保留客户的原枪型")
	var frame: Dictionary = data.families[family]
	var changed: bool = initial.family != family
	var charge := int(frame.cost) if changed else 0
	var income := int(frame.bonus) if changed else 0
	var points := 0
	var radius := int(frame.zone)
	var extra := 0
	var count := 0
	for slot in SLOT_KEYS:
		if not plan.mods.get(slot) is String:
			return _error("非法改装位")
		var key: String = plan.mods[slot]
		if key.is_empty():
			continue
		var item: Dictionary = data.items.get(key, {})
		if item.is_empty() or item.slot != slot:
			return _error("零件与改装位不匹配")
		if not family in data.fits[item.fit]:
			return _error("%s仅适用%s" % [item.name, fit_text(item.fit)])
		count += 1
		points += int(item.points)
		radius += int(item.zone)
		if key == initial.mods[slot]:
			continue
		charge += int(item.fee)
		income += int(item.bonus)
		if item.get("group", "") == group:
			extra += int(data.emblem_bonus)
	if points > frame.budget:
		return _error("需要 %d 点，超出 %s 的 %d 点上限" % [points, frame.short, frame.budget])
	if not locked and family == data.preferred[group] and (changed or count > 0):
		extra += int(data.wish_bonus)
	return {"ok":true, "points":points, "zone":mini(30,radius), "fee":charge,
		"bonus":income + extra, "extra":extra, "name":frame.name, "budget":int(frame.budget)}


func install(plan: Variant) -> Dictionary:
	var price := quote(plan)
	if not price.ok:
		return price
	if current == plan:
		return _error("这套方案已经装上了")
	current = plan.duplicate(true)
	fee = price.fee
	bonus = price.bonus
	zone = price.zone
	return {"ok":true, "message":"已应用%s，工费在交付时结算。" % price.name}


func model() -> Dictionary:
	var result := quote(current)
	result.merge(current.duplicate(true))
	result.initial = initial.duplicate(true)
	result.equipped = []
	for slot in SLOT_KEYS:
		var key: String = current.mods[slot]
		var item: Dictionary = data.items.get(key, {})
		result.equipped.append({"slot":data.slots[slot], "label":item.get("name","空槽"), "points":int(item.get("points",0))})
	result.locked = locked
	result.group = group
	result.preferred = data.preferred[group]
	result.wish = "偏爱" + str(data.families[result.preferred].name)
	return result


static func _error(message: String) -> Dictionary:
	return {"ok":false, "message":message}
