extends RefCounted
## 一个班次的业务边界。账簿管库存与收支，装配状态管实物，
## 班次只保存两者之间的绑定和跨单进度。每单最后一个槽由玩家供货。

const Book := preload("res://sim/trade_book.gd")
const Catalog := preload("res://sim/part_catalog.gd")
const JOBS_PATH := "res://data/orders/workshop.json"
const SUPPLIED_ID := "magazine"

var book := Book.new()
var _jobs: Array = Catalog.read_map(JOBS_PATH).get("jobs", [])
var _base_order := Catalog.read_map(Catalog.ORDER)
var progress := 0
var consumed_id := ""
var issued_count: int
var order: Dictionary


func _init() -> void:
	var kit := Catalog.load_kit()
	assert(not kit.is_empty() and kit.slots.back().id == SUPPLIED_ID)
	issued_count = kit.slots.size() - 1
	_update_order()


func _job(round_no: int) -> Dictionary:
	return _jobs[(round_no - 1) % _jobs.size()]


func _expected_reward(round_no: int) -> int:
	return int(_job(round_no).reward)


func _update_order() -> void:
	var template := _job(book.round_no)
	order = template.duplicate(true)
	order.id = "workshop-%06d" % book.round_no
	order.spec = _base_order.spec.duplicate(true)


func selected() -> Dictionary:
	if book.settled:
		return {"id": consumed_id, "name": "已交付", "quality": "pass"}
	for lot in book.stock():
		if lot.id == book.selected_id:
			return lot
	return {}


func panel_data() -> Dictionary:
	return {
		"balance": book.balance, "round_no": book.round_no, "customer": order.customer,
		"credit_price": book.credit_price,
		"reward": int(order.reward), "selected_id": book.selected_id, "settled": book.settled,
		"can_credit": book.can_credit(), "offers": book.offers(), "stock": book.stock(),
		"summary": book.summary(), "ledger": book.ledger(), "progress": progress,
	}


func transact(kind: String, id: String = "") -> Dictionary:
	var previous: String = book.selected_id
	var result: Dictionary
	match kind:
		"buy": result = book.buy(id)
		"test": result = book.test_lot(id)
		"select": result = book.select_lot(id)
		"recycle": result = book.recycle(id)
		"credit": result = book.take_credit()
		"next": result = book.next_order()
		_: return {"ok": false, "message": "不支持此操作"}
	if not result.ok:
		return result
	if kind == "next":
		consumed_id = ""
		progress = issued_count
		_update_order()
	elif previous != book.selected_id and progress > issued_count:
		# 切换批次只拆下末件。其余装配和原批次的检测记录都保留。
		progress = issued_count
		result.message += "  ·  请重新装入末件"
	return result


func approve(order_id: String, instance_id: String, reward: int) -> Dictionary:
	if order_id != order.id or reward != int(order.reward) or progress != issued_count + 1:
		return {"ok": false, "message": "订单或装配进度已改变"}
	if book.settled or instance_id.is_empty() or instance_id != book.selected_id:
		return {"ok": false, "message": "实装批次与库存不符，请重新选货"}
	var result: Dictionary = book.settle(book.round_no, reward)
	if result.ok:
		consumed_id = instance_id
	return result


func dump_state() -> Dictionary:
	return {
		"book": book.dump_state(), "progress": progress, "consumed": consumed_id,
		"order_id": order.id, "reward": int(order.reward),
	}


func restore(data: Dictionary) -> bool:
	if not data.get("book") is Dictionary or not data.get("consumed") is String:
		return false
	var n = data.get("progress")
	if not (n is int or n is float) or not is_finite(n) or n < 0 or n > issued_count + 1 or int(n) != n:
		return false
	var candidate := Book.new()
	if not candidate.restore(data.book, _expected_reward):
		return false
	var job := _job(candidate.round_no)
	if not data.get("order_id") is String or data.order_id != "workshop-%06d" % candidate.round_no:
		return false
	if not (data.get("reward") is int or data.get("reward") is float) or data.reward != job.reward:
		return false
	if candidate.settled:
		if data.consumed != candidate.consumed_id or n != issued_count + 1 or candidate.summary().income != job.reward:
			return false
	elif not data.consumed.is_empty() or (n > issued_count and candidate.selected_id.is_empty()):
		return false
	book = candidate
	progress = int(n)
	consumed_id = data.consumed
	_update_order()
	return true
