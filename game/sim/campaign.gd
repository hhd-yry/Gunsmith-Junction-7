extends RefCounted
## 章节由已发生的交易和答复驱动。浏览、读档、检视不会推进时间或重抽行情。

const Catalog := preload("res://sim/part_catalog.gd")
const Market := preload("res://sim/market.gd")
const SCRIPT := "res://data/campaign.json"
const HISTORY := 24
var script_data := Catalog.read_map(SCRIPT)
var market := Market.new()
var seed_value: int
var start_round: int
var day := 0
var rep := {"iron": 0, "rust": 0, "abbey": 0}
var answers: Array[String] = []
var contract: Dictionary = {}
var prices: Dictionary = {}
var returned_id := ""
var rep_note := ""
var reply := ""
var pending := false
var _job: Dictionary = {}
var _before: Dictionary = {}
var _yesterday: Dictionary = {}
var _dispatch: Dictionary = {}
var _sold := {}
var _works := {}
# 自由经营每位常客只保留最近一件实物，不随经营天数累积历史副本。
var _last_delivery := {}
var _recall := {}


func client_group() -> String:
	return _job.get("rep", "")


func returned_work() -> Dictionary:
	if not _recall.is_empty():
		return _recall.work.duplicate(true)
	return _works.get(int(_job.get("return_day", 0)), {}).duplicate(true)


func recurring_return() -> bool:
	return not _recall.is_empty()


func inspection_id() -> String:
	if recurring_return():
		var slots: Dictionary = _recall.work.slots
		var order := ["slide", "grip"] if day % 8 == 5 else ["grip", "slide"]
		for part in order:
			if not slots[part].is_empty():
				return slots[part]
	return returned_id

var _service_log := {}
var _queue: Array = []
var _channels := []
var _rejected := false
var _bonus := 0
var _featured := 0


func _init(seed_number: int, first_round: int) -> void:
	seed_value = seed_number
	start_round = first_round
	for channel in script_data.channels:
		_channels.append({"name": channel, "items": []})


func _format(line: String) -> String:
	return line.replace("{lot}", _sold.get(1, ""))


func _publish(article: Dictionary) -> void:
	var column: Array = _channels[int(article.channel)].items
	column.push_front({"day": day, "title": _format(article.title), "body": _format(article.body)})
	if column.size() > HISTORY:
		column.pop_back()


func begin(demand: Dictionary, allow_return := false) -> void:
	_recall = {}
	day += 1
	rep_note = ""
	reply = ""
	_featured = 0
	_rejected = false
	_before = rep.duplicate()
	_yesterday = prices
	prices = market.quote(seed_value, day, demand, rep, _dispatch.get("effect", {}))
	var jobs: Array = script_data.jobs
	if day <= jobs.size():
		_job = jobs[day - 1]
	else:
		_job = _next_customer()
	returned_id = _sold.get(int(_job.get("return_day", 0)), "")
	var points: int = rep[_job.rep]
	_bonus = 80 if points >= 6 else (40 if points >= 3 else 0)
	contract = {"customer": _job.customer, "faction": _job.faction, "reward": int(_job.reward) + _bonus,
		"flavor": _format(_job.flavor)}
	# 先让自由经营的六位客人轮一遍。之后每四单安排一次回访。
	var first_visit: int = jobs.size() + script_data.repeat.size() + 1
	if allow_return and day >= first_visit and (day - first_visit) % 4 == 0 and _last_delivery.has(_job.customer):
		_recall = _last_delivery[_job.customer]
		returned_id = _recall.id
		contract.reward = 320 + _bonus
		contract.flavor = "第 %d 单的旧货，试射纸上的印子有点怪。" % _recall.day
		_publish({"channel": 0, "title": "%s拿着旧收据回店" % _job.customer,
			"body": "上回是第 %d 单，批号 %s。老客保修，请把复测靶纸留在账上。" % [_recall.day, returned_id]})
	else:
		for article in _job.news:
			_publish(article)
	if _job.has("return_note"):
		var status: String = _service_log[int(_job.return_day)]
		_publish(_job.return_note[status])
	var returning := returned_work()
	if not returning.is_empty() and not returning.design.title.is_empty():
		_publish({"channel": 0, "title": "《%s》回来了" % returning.design.title,
			"body": "旧收据上的 %s 和这次送回的批号对得上。柜台灯一开，就认出了那层%s。" % [returned_id, returning.paint]})
	_publish({"channel": 0, "title": prices.headline, "body": prices.detail})
	if not _dispatch.is_empty():
		_publish(_dispatch.news)
		_featured = int(_dispatch.news.channel)
	_dispatch = {}


func _next_customer() -> Dictionary:
	# 信誉好的委托方优先。尽量错开同一阵营，同轮每位客户都能排到。
	if _queue.is_empty():
		_queue = script_data.repeat.duplicate()
	var best := 0
	var priority := -100
	for i in _queue.size():
		var key: String = _queue[i].rep
		var score := int(rep[key]) - (20 if key == _job.rep else 0)
		if score > priority:
			best = i
			priority = score
	return _queue.pop_at(best)


func _move(faction: String, amount: int) -> void:
	rep[faction] = clampi(rep[faction] + amount, -5, 10)


func reject() -> void:
	if day == 0 or _rejected:
		return
	_rejected = true
	_move(_job.rep, -1)
	rep_note = "首次拒收  ·  %s %s" % [script_data.factions[_job.rep], _change()]


func _change() -> String:
	return "%+d" % (rep[_job.rep] - _before[_job.rep])


func delivered(lot: Dictionary, work: Dictionary = {}) -> void:
	if day == 0:
		return
	if day <= script_data.jobs.size():
		_sold[day] = lot.id
		if not work.is_empty():
			_works[day] = work.duplicate(true)
	if day > script_data.jobs.size() and not work.is_empty():
		_last_delivery[_job.customer] = {"id": lot.id, "work": work.duplicate(true), "day": day}
	var checked: bool = lot.quality == "pass"
	if day <= script_data.jobs.size():
		_service_log[day] = "rework" if _rejected else ("checked" if checked else "untested")
	var note := "凭证齐全" if checked else "未检交付"
	if _rejected:
		note = "拒收后补交"
	_move(_job.rep, 2 if checked and not _rejected else 1)
	rep_note = "%s  ·  %s %s" % [note, script_data.factions[_job.rep], _change()]
	if _bonus:
		rep_note += "  ·  含声望酬金 +%d" % _bonus
	if not work.is_empty():
		var title: String = work.design.title
		if not title.is_empty():
			_publish({"channel": 2, "title": "工坊出品  ·  《%s》" % title,
				"body": "%s带走了%s的《%s》，收据上写着 %s。%s" % [
					contract.customer, work.paint, title, lot.id,
					"刻字是「%s」。" % work.design.engraving if not work.design.engraving.is_empty() else ""]})
			_featured = 2
	pending = _job.has("story")
	for ending in _job.get("endings", []):
		if ending.choice in answers:
			_publish(ending)
			_featured = int(ending.channel)
			reply = "《%s》完  ·  %s    按 J 收听结局" % [script_data.title, ending.title]


func choose(id: String) -> Dictionary:
	if pending:
		for option in _job.story.choices:
			if option.id != id:
				continue
			var changes := PackedStringArray()
			for key in option.rep:
				var before: int = rep[key]
				_move(key, int(option.rep[key]))
				changes.append("%s%+d" % [script_data.factions[key], rep[key] - before])
			rep_note += "  ·  回信 " + "  ".join(changes)
			answers.append(id)
			pending = false
			reply = _format(option.reply)
			_dispatch = option
			return {"ok": true, "message": "回信已发出，下一单可从电台听到后续。"}
	return {"ok": false, "message": "这封信已回复或选项无效"}


func _question() -> Dictionary:
	if not pending:
		return {}
	var story: Dictionary = _job.story
	var selections := []
	for option in story.choices:
		selections.append({"id": option.id, "label": option.label, "hint": option.hint})
	return {"speaker": story.speaker, "title": story.title, "body": _format(story.body), "choices": selections}


func model() -> Dictionary:
	if day == 0:
		return {}
	var standings := []
	for key in rep:
		standings.append({"name": script_data.factions[key], "score": rep[key],
			"delta": rep[key] - _before[key], "benefit": market.benefit_for(key, rep[key])})
	var brief := _format(_job.brief)
	if recurring_return():
		brief = "%s送回第 %d 单的成品 %s。保修后请带上新靶纸。" % [_job.customer, _recall.day, returned_id]
	if _bonus > 0:
		brief += "  ·  声望酬金 +%d" % _bonus
	return {
		"day": day, "headline": prices.headline, "detail": prices.detail, "featured_channel": _featured,
		"chapter": script_data.title, "length": script_data.jobs.size(),
		"standard_delta": prices.standard - _yesterday.get("standard", prices.standard),
		"market_delta": prices.market - _yesterday.get("market", prices.market),
		"standings": standings, "rep_note": rep_note, "channels": _channels.duplicate(true),
		"story": _question(), "reply": reply, "brief": brief,
	}


func snapshot() -> Dictionary:
	# 只保存重放输入和核对信息，行情、新闻、回流批次与声望由重放生成。
	return {"version": 3, "seed": seed_value, "first": start_round, "answers": answers.duplicate(),
			"rep": rep.duplicate(), "day": day, "pending": pending}


func matches(data: Dictionary) -> bool:
	if not data.get("pending") is bool or pending != data.pending or data.answers.size() != answers.size():
		return false
	if not (data.get("version") is float or data.get("version") is int) or data.version != 3:
		return false
	if not (data.get("day") is float or data.get("day") is int) or data.day != day or data.rep.size() != rep.size():
		return false
	for key in rep:
		var score = data.rep.get(key)
		if not (score is int or score is float) or score != rep[key]:
			return false
	return true
