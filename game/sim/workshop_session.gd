extends RefCounted
## 一个班次的业务边界。账簿管库存与收支，装配状态管实物，
## 班次只保存两者之间的绑定和跨单进度。每单最后一个槽由玩家供货。

const Book := preload("res://sim/trade_book.gd")
const Campaign := preload("res://sim/campaign.gd")
const Catalog := preload("res://sim/part_catalog.gd")
const JOBS_PATH := "res://data/orders/workshop.json"
const SUPPLIED_ID := "magazine"
const FINAL_SLOTS := ["grip", "slide", "magazine"]
var legacy_layout := false

var book: Book
var campaign: Campaign
var _jobs: Array = Catalog.read_map(JOBS_PATH).get("jobs", [])
var _base_order := Catalog.read_map(Catalog.ORDER)
var progress := 0
var consumed_id := ""
var issued_count: int
var order: Dictionary


func _init(seed_number := 0, first_round := 1) -> void:
	var kit := Catalog.load_kit()
	assert(not kit.is_empty() and kit.slots.back().id == SUPPLIED_ID)
	issued_count = kit.slots.size() - 1
	campaign = Campaign.new(seed_number if seed_number > 0 else randi_range(1, 2147483647), first_round)
	if first_round == 1:
		campaign.begin({})
	book = Book.new(campaign.prices)
	_update_order()


func _job(round_no: int) -> Dictionary:
	return _jobs[(round_no - 1) % _jobs.size()]


func _update_order() -> void:
	var template := campaign.contract if campaign.day > 0 else _job(book.round_no)
	order = template.duplicate(true)
	order.id = "workshop-%06d" % book.round_no
	order.spec = _base_order.spec.duplicate(true)
	if campaign.day > 0 and book.studio == null:
		book.open_studio(campaign.prices, campaign.client_group(), campaign.rep, int(order.reward), campaign.returned_work())
	_sync_quote()


func _sync_quote() -> void:
	if book.studio != null:
		order.reward = book.studio.reward() + book.trial.bonus + book.build.bonus


func arrange(slots: Array) -> Array:
	var layout := slots.duplicate()
	var selection := book.fitted()
	for key in FINAL_SLOTS:
		for slot in slots:
			if slot.id == key:
				if not legacy_layout and book.studio != null:
					layout.erase(slot)
					layout.append(slot)
				if not selection[key].is_empty():
					slot.instance_id = selection[key]
				break
	return layout


func _index_for(part: String) -> int:
	if not legacy_layout:
		return issued_count + 1 - FINAL_SLOTS.size() + FINAL_SLOTS.find(part)
	var original: Array = Catalog.load_kit().slots
	for i in original.size():
		if original[i].id == part:
			return i
	return issued_count


func _design_record() -> Dictionary:
	if book.studio == null:
		return {}
	return {"design": book.studio.design.duplicate(), "slots": book.fitted(), "paint": book.studio.craft.paint,
		"build": book.build.current.duplicate(true)}


func build_model() -> Dictionary:
	if book.build == null:
		return {}
	var model := book.build.model()
	model.plans = book.plans.duplicate(true)
	return model


func _delivery_lot() -> Dictionary:
	var lot := selected()
	if not lot.is_empty():
		lot.quality = book.delivery_quality()
	return lot


func selected() -> Dictionary:
	if book.settled:
		return {"id": consumed_id, "name": "已交付", "quality": "pass"}
	for lot in book.stock():
		if lot.id == book.selected_id:
			return lot
	return {}


func panel_data() -> Dictionary:
	var model := {
		"balance": book.balance, "round_no": book.round_no, "customer": order.customer,
		"credit_price": book.credit_price,
		"needs_service": book.needs_service,
		"reward": int(order.reward), "selected_id": book.selected_id, "settled": book.settled,
		"can_credit": book.can_credit(), "offers": book.offers(), "stock": book.stock(),
		"summary": book.summary(), "ledger": book.ledger(), "progress": progress,
	}
	if campaign.day > 0:
		model.build = build_model()
		model["range"] = book.trial.model()
		model.campaign = campaign.model()
		model.studio = book.studio.model(book.fitted())
	return model


func record_progress(count: int) -> void:
	if count < progress and book.reopen():
		_sync_quote()
	if book.needs_service and count <= issued_count:
		book.service_return()
	progress = count


func _advance(live := true, recall := false) -> Dictionary:
	if not book.settled or campaign.pending:
		return {"ok": false, "message": "请先交付并回复本单来信"}
	if book.round_no + 1 >= campaign.start_round:
		campaign.begin(book.demand, live or recall)
	legacy_layout = false
	var result := book.next_order(campaign.prices, campaign.returned_id, campaign.recurring_return())
	consumed_id = ""
	progress = issued_count + 1 if book.needs_service else issued_count
	_update_order()
	# 第四阶段的历史工单按当时规则重放。新返修单另记收件事件。
	if live and book.needs_service:
		book.receive_return(campaign.inspection_id())
	return result


func transact(kind: String, id: String = "") -> Dictionary:
	var previous := book.fitted()
	var result: Dictionary
	match kind:
		"modify":
			var plan := JSON.new()
			if plan.parse(id) != OK or book.build == null:
				return {"ok":false, "message":"无法读取改装方案"}
			var previous_family: String = book.build.current.family
			result = book.modify(plan.data)
			if result.ok and previous_family != book.build.current.family:
				# 三款枪型使用同一工坊接口。换型后保留公共工序，最后三个选装位重新确认。
				var cap := 0 if legacy_layout else _index_for("grip")
				if progress > cap:
					record_progress(cap)
					result.message += " 请回工位重装。"
		"fire":
			var target := id.split(",")
			if progress != issued_count + 1:
				return {"ok": false, "message": "请先在工位装齐九件"}
			if target.size() != 2 or target[0].length() > 4 or target[1].length() > 4 or not target[0].is_valid_int() or not target[1].is_valid_int():
				return {"ok": false, "message": "无效的纸靶坐标"}
			result = book.fire(int(target[0]), int(target[1]))
		"diagnose": result = book.diagnose(id)
		"repair":
			var part := book.trial.diagnosed
			result = book.repair(book.trial.batch)
			if result.ok:
				record_progress(_index_for(part))
		"bid":
			var pair := id.split("|")
			if pair.size() != 2 or not pair[1].is_valid_int() or pair[1].length() > 4:
				return {"ok": false, "message": "请输入 1 至 9999 的整数报价"}
			result = book.bid(pair[0], int(pair[1]))
		"finish_apply":
			var parsed := JSON.new()
			if parsed.parse(id) != OK:
				return {"ok": false, "message": "无法读取定制方案"}
			result = book.customize(parsed.data)
		"unselect": result = book.unselect(id)
		"buy": result = book.buy(id)
		"test": result = book.test_lot(id)
		"select": result = book.select_lot(id)
		"recycle": result = book.recycle(id)
		"credit": result = book.take_credit()
		"choose": return campaign.choose(id)
		"next": return _advance()
		_: return {"ok": false, "message": "不支持此操作"}
	if not result.ok:
		return result
	_sync_quote()
	var current := book.fitted()
	for part in FINAL_SLOTS:
		if previous[part] != current[part] and progress > _index_for(part):
			record_progress(_index_for(part))
			result.message += "  ·  请重装最后 %d 件" % (issued_count + 1 - progress)
	return result


func approve(order_id: String, instance_id: String, reward: int, installed: Dictionary = {}) -> Dictionary:
	if order_id != order.id or reward != int(order.reward) or progress != issued_count + 1:
		return {"ok": false, "message": "订单或装配进度已改变"}
	if book.settled or instance_id.is_empty() or instance_id != book.selected_id:
		return {"ok": false, "message": "实装批次与库存不符，请重新选货"}
	var slots := book.fitted()
	for part in ["grip", "slide"]:
		var expected: String = slots[part] if not slots[part].is_empty() else "kit01/" + part
		if installed.get(part, "kit01/" + part) != expected:
			return {"ok": false, "message": "升级件与工位不符，请重新选货"}
	# 工坊内部未完成复测时拒绝提交，不产生客户拒收和声望损失。
	if book.trial.required:
		return {"ok": false, "message": "请完成三发试射并通过复测"}
	var actual := _delivery_lot()
	var result: Dictionary = book.settle(book.round_no, reward)
	if result.ok:
		consumed_id = instance_id
		campaign.delivered(actual, _design_record())
	elif actual.quality == "unknown" and not book.selected_good():
		campaign.reject()
	return result


func dump_state() -> Dictionary:
	return {
		"book": book.dump_state(), "progress": progress, "consumed": consumed_id,
		"campaign": campaign.snapshot(),
		"workshop": {"version": 6, "build": book.build.current.duplicate(true) if book.build != null else {},
			"trial": book.trial.model(), "layout": legacy_layout, "parts": book.fitted(), "design": _design_record().get("design", {})},
		"order_id": order.id, "reward": int(order.reward),
	}


func restore(data: Dictionary) -> bool:
	if not data.get("book") is Dictionary or not data.get("consumed") is String:
		return false
	var n = data.get("progress")
	if not (n is int or n is float) or not is_finite(n) or n < 0 or n > issued_count + 1 or int(n) != n:
		return false
	var saved: Dictionary = data.book
	if saved.size() != 6 or not saved.get("events") is Array or not _integer(saved.get("round_no"), 1, 2147483646):
		return false
	# 二阶段旧档完整保留当前合同及历史报价，在下一单再进入新章节。
	var start := int(saved.round_no) + 1
	var seed_number := campaign.seed_value
	var replies: Array = []
	if data.has("campaign"):
		if not data.campaign is Dictionary:
			return false
		var meta: Dictionary = data.campaign
		if not _integer(meta.get("seed"), 1, 2147483647) or not _integer(meta.get("first"), 1, start):
			return false
		if not meta.get("answers") is Array or not meta.get("rep") is Dictionary:
			return false
		seed_number = int(meta.seed)
		start = int(meta.first)
		replies = meta.answers
	var candidate = get_script().new(seed_number, start)
	for event in saved.events:
		if not event is Array or not candidate._replay(event, replies):
			return false
	var restored: Book = candidate.book
	var run: Campaign = candidate.campaign
	if data.has("campaign") and not run.matches(data.campaign):
		return false
	if not restored.matches(saved) or not data.get("order_id") is String or data.order_id != candidate.order.id:
		return false
	if not _integer(data.get("reward"), 1, 1000000) or data.reward != candidate.order.reward:
		return false
	if restored.settled:
		if data.consumed != restored.consumed_id or n != issued_count + 1:
			return false
	elif not data.consumed.is_empty() or (n > issued_count and restored.selected_id.is_empty()):
		return false
	if restored.needs_service and (n != issued_count + 1 or restored.selected_id != run.returned_id):
		return false
	if data.has("workshop"):
		var stamp = data.workshop
		if not stamp is Dictionary or not _integer(stamp.get("version"), 4, 6) or not stamp.get("layout") is bool:
			return false
		if not stamp.get("parts") is Dictionary or not stamp.get("design") is Dictionary:
			return false
		if stamp.parts != restored.fitted() or stamp.design != candidate._design_record().get("design", {}):
			return false
		if stamp.version == 6:
			var expected: Dictionary = restored.build.current if restored.build != null else {}
			if not stamp.get("build") is Dictionary or stamp.build != expected:
				return false
		if stamp.version >= 5:
			# JSON 读档后数值为浮点型，嵌套字典的判等需统一数值类型。
			var proof := restored.trial.model()
			if not stamp.get("trial") is Dictionary or (stamp.trial != proof and stamp.trial != JSON.parse_string(JSON.stringify(proof))):
				return false
			if not restored.trial.shots.is_empty() and n <= issued_count:
				return false
		legacy_layout = stamp.layout
	else:
		legacy_layout = true
	if restored.needs_service and not restored.trial.service:
		restored.receive_return(restored.selected_id)
	book = restored
	campaign = run
	progress = int(n)
	consumed_id = data.consumed
	_update_order()
	return true


func _replay(event: Array, replies: Array) -> bool:
	if event.is_empty() or not event[0] is String:
		return false
	if event[0] in ["next", "recall"]:
		var recall: bool = event[0] == "recall"
		return event.size() == 1 and _advance(false, recall).ok and recall == campaign.recurring_return()
	if event[0] == "warranty" and (event.size() != 2 or event[1] != campaign.inspection_id()):
		return false
	if event[0] == "settle":
		if event.size() != 3 or not _integer(event[2], 1, 1000000) or event[2] != order.reward:
			return false
		var lot := _delivery_lot()
		if not book.replay_entry(event):
			return false
		consumed_id = lot.id
		campaign.delivered(lot, _design_record())
		if campaign.pending and replies.size() > campaign.answers.size():
			var choice = replies[campaign.answers.size()]
			return choice is String and campaign.choose(choice).ok
		return true
	if not book.replay_entry(event):
		return false
	_sync_quote()
	if event[0] == "reject":
		campaign.reject()
	return true


static func _integer(value: Variant, low: int, high: int) -> bool:
	return (value is int or value is float) and is_finite(value) and value >= low and value <= high and int(value) == value
