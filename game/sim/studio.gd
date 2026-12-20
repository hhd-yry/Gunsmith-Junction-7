extends RefCounted
## 单张工单的附加条款。保存供货商的议价和客户的议价互不影响。
const Finishes := preload("res://sim/finish_rules.gd")
const Deals := preload("res://sim/deal_rules.gd")
const CONTACTS := {"market": "rust", "standard": "iron", "abbey": "abbey"}
var rules := Deals.new()
var finishes := Finishes.new()
var first: Dictionary
var design: Dictionary
var client: String
var base_reward: int
var rep: Dictionary
var term: Dictionary = {}
var round_no: int
var premium := 0
var craft: Dictionary


func _init(number: int, original: Dictionary, group: String, reputation: Dictionary, reward: int) -> void:
	first = original.duplicate()
	design = first.duplicate()
	client = group
	rep = reputation.duplicate()
	base_reward = reward
	round_no = number
	craft = finishes.estimate(design, first, client)


func reward() -> int:
	return int(term.get("price", base_reward)) + premium + int(craft.bonus)


func bid(id: String, amount: int, offers: Dictionary) -> Dictionary:
	if amount < 1 or amount > 9999 or (id != "client" and not offers.has(id)):
		return {"ok": false, "message": "请在有效报价上输入 1 至 9999 的整数"}
	var response: Dictionary
	if id == "client":
		response = rules.negotiate("sell", base_reward, rep[client], round_no, term, amount)
		if response.ok:
			term = response
	else:
		var row: Dictionary = offers[id]
		if row.quality == "fail":
			return {"ok": false, "message": "已知次品停止出售"}
		var faction: String = CONTACTS[row.source]
		response = rules.negotiate("buy", row.base, rep[faction], round_no, row.deal, amount, row.source)
		if response.ok:
			row.deal = response
			row.price = response.price
	return response.duplicate(true)


func decorate(value: Variant) -> bool:
	if not finishes.valid(value) or design == value:
		return false
	design = value.duplicate()
	craft = finishes.estimate(design, first, client)
	return true


func model(equipped: Dictionary) -> Dictionary:
	var result := {
		"slots": equipped, "base_reward": base_reward, "contract": int(term.get("price", base_reward)),
		"deal": term.duplicate(true), "premium": premium, "catalog_bonus": premium,
		"initial": first.duplicate(), "faction": client, "design": design.duplicate(),
		"title": design.title, "engraving": design.engraving,
	}
	result.merge(craft)
	return result
