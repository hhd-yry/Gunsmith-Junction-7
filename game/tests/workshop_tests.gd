extends SceneTree
## 经营场景端到端测试。点击真实控件和三维碰撞体，仅用独立的临时档。
## 带图形运行时可加 -- --shots 生成实际游玩截图到 user://proof-shots。

const Scene := preload("res://scenes/workshop.tscn")
const Session := preload("res://sim/workshop_session.gd")
var game
var checks := 0
var failures := 0
var path := "user://workshop-test-%d-%d.json" % [OS.get_process_id(), Time.get_ticks_usec()]
var capture := "--shots" in OS.get_cmdline_user_args()


func _initialize() -> void:
	call_deferred("_run")


func _frames(count: int) -> void:
	for i in count:
		await process_frame


func _check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		print("FAIL  ", label)


func _shot(title: String) -> void:
	if not capture:
		return
	var folder := ProjectSettings.globalize_path("user://proof-shots")
	DirAccess.make_dir_recursive_absolute(folder)
	await _frames(1 if title == "27-flash" else 6)
	RenderingServer.force_draw()
	var saved := root.get_texture().get_image().save_png(folder.path_join(title + ".png"))
	print("截图 ", title, " ", error_string(saved), " ", folder)


func _start() -> void:
	if is_instance_valid(game):
		game.queue_free()
		await _frames(2)
	game = Scene.instantiate()
	game.campaign_seed = 189
	game.save_path = path
	root.add_child(game)
	await _frames(5)


func _key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = down
		root.push_input(event, true)
	await _frames(4)


func _mouse(point: Vector2, down: bool) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion, true)
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = point
	event.global_position = point
	event.pressed = down
	root.push_input(event, true)


func _click(id: String) -> void:
	var target: Node = game.terminal if game.terminal.visible else game.dock
	if game.proof.visible:
		target = game.proof
	var button := target.find_child(id, true, false) as Button
	if not is_instance_valid(button) or button.disabled or not button.is_visible_in_tree():
		_check(false, "找不到可用按钮 " + id)
		return
	var point := button.get_global_rect().get_center()
	_mouse(point, true)
	await _frames(1)
	_mouse(point, false)
	await _frames(5)


func _install(index: int) -> void:
	var bench = game.bench
	var part = bench._parts_by_slot[bench._slots[index].id]
	bench._debug_mouse = bench._camera.unproject_position(part.global_position)
	await _frames(2)
	_mouse(bench._debug_mouse, true)
	_check(bench._held_part == part, "取件 %d" % index)
	if index == 0:
		await _key(KEY_B)
		_check(not game.terminal.visible, "拖动时禁止切到采购")
	bench._debug_mouse = bench._camera.unproject_position(bench._ghost_nodes[index].global_position)
	await _frames(2)
	_mouse(bench._debug_mouse, false)
	bench._debug_mouse = Vector2.ZERO
	await _frames(48 if index == 8 else 22)
	_check(game.shift.progress == index + 1, "安装并记录进度 %d" % index)


func _remove_last() -> void:
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.pressed = down
		event.button_index = MOUSE_BUTTON_RIGHT
		event.position = Vector2(322, 260)
		root.push_input(event, true)
	await _frames(26)


func _watchdog() -> void:
	push_error("经营流程测试未执行完毕")
	quit(2)


func _run() -> void:
	create_timer(120.0).timeout.connect(_watchdog)
	if "--range-only" in OS.get_cmdline_user_args():
		await _start()
		await _proof_route()
		await _shutdown()
		return
	if "--studio-only" in OS.get_cmdline_user_args():
		await _start()
		await _studio_route()
		await _shutdown()
		return
	await _start()
	_check(game.terminal.visible and game._page == "shop" and game.shift.book.balance == 1200, "开局采购")
	_check(not FileAccess.file_exists(path), "浏览不写档")
	await _shot("01-shop")
	await _click("radio")
	await _shot("01-radio")
	await _click("channel_2")
	await _click("channel_1")
	await _click("channel_0")
	_check(game._page == "radio" and not FileAccess.file_exists(path), "收听不推进也不写档")
	await _click("bench")
	_check(not game.bench._parts_by_slot.magazine.visible and game.bench._parts_by_slot.magazine.collision_layer == 0, "未买不能拿")
	for i in 4:
		await _install(i)
	await _start()
	_check(game.shift.progress == 4 and game.shift.book.balance == 1200, "中途读档")
	await _key(KEY_ESCAPE)
	_check(game.bench._current_index == 4, "关面板不误撤销")
	for i in range(4, 8):
		await _install(i)
	await _key(KEY_T)
	_check(not game.bench._delivered and game.shift.book.ledger().is_empty(), "缺货不能交单")
	await _click("shop")
	await _click("buy_B-001")
	_check(game._page == "stock" and game.shift.book.balance == 860 and game.shift.selected().quality == "unknown", "盲买未测件")
	await _click("bench")
	_check(game.bench._slots.back().instance_id == "B-001", "工位实物绑定采购批号")
	await _install(8)
	await _key(KEY_T)
	_check(game.terminal.visible and game._page == "stock" and not game.shift.book.settled, "拒收返回库存")
	_check(game.shift.book.balance == 860 and game.shift.book.summary().income == 0 and game.shift.selected().quality == "fail", "拒收不收费不发钱")
	await _shot("02-rejected")
	_check(game.shift.campaign.rep.rust == -1, "首次拒收降低声望")
	await _click("replace")
	_check(game._page == "shop" and game.shift.book.balance == 860, "换货入口不自动消费")
	await _start()
	_check(game.shift.progress == 9 and game.shift.selected().quality == "fail", "重启仍保留拒收信息")
	await _click("recycle_B-001")
	_check(game.shift.progress == 8 and game.shift.book.balance == 980 and game.shift.book.stock().is_empty(), "回收只拆末件")
	await _click("shop")
	await _click("buy_A-001")
	_check(game.shift.book.balance == 360 and game.shift.selected().quality == "pass", "改用认证件")
	await _click("bench")
	_check(game.bench._current_index == 8, "保留客户供件")
	await _shot("03-bench")
	await _install(8)
	var session = game.shift
	_check(not session.approve(session.order.id, "B-001", 900).ok, "禁止替换实装批号")
	_check(not session.approve("other", "A-001", 900).ok, "禁止串单")
	_check(not session.approve(session.order.id, "A-001", 901).ok and session.book.balance == 360, "禁止改报酬")
	await _shot("04-ready")
	await _click("submit")
	_check(game._page == "ledger" and session.book.settled and session.book.balance == 1260, "收取首单报酬")
	_check(session.book.summary().net == 60 and session.book.stock().is_empty() and session.consumed_id == "A-001", "扣除两次采购，加回回收款")
	await _shot("05-ledger")
	var forged: Dictionary = session.dump_state()
	forged.consumed = "B-001"
	_check(not Session.new().restore(forged), "拒绝伪造已交付批号")
	await _start()
	_check(game._page == "ledger" and game.shift.book.balance == 1260 and game.shift.book.settled, "结算后读档")
	await _click("bench")
	await _key(KEY_T)
	_check(game.bench._delivered and game.shift.book.balance == 1260 and game.shift.book.ledger().size() == 4, "成品不得重复入账")
	await _key(KEY_N)
	_check(game._page == "story" and game.shift.campaign.pending, "待回信时不能跳过剧情")
	await _shot("05-story")
	await _click("back_ledger")
	await _click("next")
	await _click("choose_file")
	_check(game._page == "ledger" and game.shift.campaign.rep.iron == 2 and game.shift.campaign.rep.rust == -1, "选择改变双方关系")
	await _shot("05-reply")
	await _start()
	_check(game.shift.campaign.answers == ["file"] and not game.shift.campaign.pending, "读档不会重复回信")
	await _key(KEY_N)
	_check(game.shift.progress == 8 and game.shift.book.round_no == 2 and game.shift.book.summary().opening == 1260, "跨单承接")
	_check(game.shift.book.offers()[0].price == 640 and game.shift.book.offers()[1].price == 410, "补货、剧情和声望改变价格")
	await _shot("06-prices")
	await _key(KEY_J)
	_check(game._page == "radio" and game.shift.campaign.model().featured_channel == 1, "电台跳至回信频道")
	await _shot("06-dispatch")
	await _key(KEY_B)
	forged = game.shift.dump_state()
	for event in forged.book.events:
		if event[0] == "settle":
			event[2] += 10
	forged.book.balance += 10
	_check(not Session.new().restore(forged), "拒绝篡改前单酬金")
	await _click("test_B-002")
	_check(game.shift.book.balance == 1200 and game.shift.book.offers()[1].quality == "pass", "先检合格")
	await _shot("06-test")
	await _click("buy_B-002")
	_check(game.shift.selected().quality == "pass" and game.shift.book.balance == 790, "买入沿用检测结果")
	await _start()
	_check(game.shift.selected().quality == "pass" and game.shift.book.summary().fees == 60, "重启保留检测结果和费用")
	await _click("bench")
	await _key(KEY_I)
	_check(game._page == "stock" and game.terminal.visible, "库存快捷键")
	await _key(KEY_L)
	_check(game._page == "ledger" and game.shift.book.summary().net == -470, "账单含未交付支出")
	await _key(KEY_ESCAPE)
	await _install(8)
	await _key(KEY_T)
	_check(game.shift.book.balance == 1600 and game.shift.book.summary().net == 340, "第二单按合同结算")
	await _shot("07-second")
	await _key(KEY_K)
	_check(game._page == "standing" and game.shift.campaign.rep.iron == 4, "凭证齐全提升声望")
	await _shot("07-standing")
	await _click("next")
	_check(game.shift.order.reward == 1060, "第三单含 40 声望酬金")
	await _click("buy_A-003")
	await _click("shop")
	await _click("buy_B-003")
	await _click("test_B-003")
	_check(game.shift.selected().quality == "pass" and game.shift.book.balance == 520, "先买再测")
	await _shot("08-stock")
	await _click("bench")
	await _install(8)
	await _click("stock")
	await _click("select_A-003")
	_check(game.shift.progress == 8 and game.shift.book.stock().size() == 2, "切换批次需重装")
	await _click("bench")
	await _install(8)
	await _click("submit")
	await _click("next")
	await _click("choose_seal")
	await _click("next")
	await _start()
	_check(game.shift.book.stock().size() == 2 and game.shift.book.stock().front().id == "B-003", "余货跨单并读档")
	_check(game.shift.book.needs_service and game.shift.book.selected_id == "A-001", "返修原件与首单批号一致")
	await _shot("08-return")
	await _key(KEY_J)
	await _click("channel_2")
	_check(game.shift.campaign.model().channels[2].items[1].title == "博恩读了两遍收条", "先前拒收记录写进回流报道")
	await _shot("08-feedback")
	await _click("bench")
	await _key(KEY_T)
	_check(not game.shift.book.settled and game.bench._current_index == 9, "返修需实际拆下")
	await _shot("08-service")
	await _remove_last()
	_check(not game.shift.book.needs_service and game.shift.progress == 8, "右键拆下原件")
	await _start()
	_check(not game.shift.book.needs_service and game.shift.progress == 8, "拆检标记可恢复")
	await _click("select_B-003")
	await _click("bench")
	await _install(8)
	await _retest()
	await _key(KEY_T)
	_check(game.shift.book.balance == 2420 and game.shift.book.summary().net == 840 and game.shift.book.stock().is_empty(), "复用库存无需重复采购，旧件归还")
	await _click("next")
	await _click("buy_A-005")
	await _click("bench")
	await _install(8)
	await _key(KEY_T)
	await _click("next")
	await _shot("09-choice")
	await _click("choose_bell")
	await _click("next")
	await _click("buy_A-006")
	await _click("bench")
	await _install(8)
	await _key(KEY_T)
	_check(game.shift.book.balance == 3140 and game.shift.campaign.answers == ["file", "seal", "bell"], "六单剧情结算")
	await _start()
	await _click("radio")
	_check(game.shift.campaign.model().channels[2].items.front().title == "第十三个人", "结局保留")
	await _shot("09-ending")
	await _click("ledger")
	await _click("ask_restart")
	_check(game.terminal.confirming and game.shift.book.balance == 3140, "开新局需要确认")
	await _key(KEY_N)
	await _key(KEY_ESCAPE)
	_check(not game.terminal.confirming and game.shift.book.round_no == 6 and game.shift.book.balance == 3140, "取消重开保留旧单")
	await _click("ask_restart")
	await _click("restart")
	await _start()
	_check(game.shift.book.round_no == 1 and game.shift.book.balance == 1200 and game.shift.progress == 0, "确认后保存新局")
	await _click("test_B-001")
	_check(not game.terminal.find_child("buy_B-001", true, false) and game.shift.book.balance == 1140, "已检出的次品不能误购")
	await _shot("09-screened")
	await _click("buy_A-001")
	await _click("bench")
	await _shot("10-first")
	for i in 9:
		await _install(i)
	await _key(KEY_T)
	_check(game.shift.book.balance == 1420 and game.shift.book.summary().net == 220, "首单避开次品")
	await _shot("11-careful")
	await _click("next")
	await _click("choose_air")
	await _click("next")
	await _click("buy_B-002")
	await _click("shop")
	await _click("buy_A-002")
	await _click("recycle_A-002")
	await _click("shop")
	_check(game.shift.book.balance == 540 and game.shift.book.can_credit() and game.shift.book.credit_price == 700, "现金不足允许按当日价赊领")
	await _shot("12-credit")
	await _click("credit")
	await _start()
	_check(game.shift.selected().id == "C-002" and game.shift.book.balance == 540, "赊领读档未预扣款")
	await _click("bench")
	await _install(8)
	await _click("submit")
	_check(game.shift.book.balance == 650 and game.shift.book.summary().purchases == 1720, "交付时扣赊款一次并发放报酬")
	_check(game.shift.book.stock().size() == 1 and game.shift.book.stock().front().id == "B-002", "赊领未消耗自购库存")
	await _click("next")
	await _click("stock")
	await _click("select_B-002")
	await _click("bench")
	await _install(8)
	await _key(KEY_T)
	await _click("story")
	await _click("choose_bond")
	await _click("next")
	_check(game.shift.campaign.model().channels[2].items[0].title == "小刀把凭条缝进了袖口", "按首次交付经历播报不同新闻")
	await _click("bench")
	await _warranty()
	await _click("submit")
	_check(game.shift.book.settled and game.shift.consumed_id == "A-001" and game.shift.book.summary().purchases == 0, "回流件免费拆检后原样归还")
	await _click("next")
	await _click("buy_A-005")
	await _click("bench")
	await _install(8)
	await _key(KEY_T)
	await _key(KEY_N)
	await _click("choose_roll")
	await _key(KEY_N)
	await _click("buy_A-006")
	await _click("bench")
	await _install(8)
	await _key(KEY_T)
	await _key(KEY_J)
	_check(game.terminal._channel == 0 and game.shift.campaign.model().channels[0].items.front().title == "七年没改过的袖口", "第二条路线自动调到结局新闻")
	await _shot("13-ending")
	var carried: int = game.shift.book.balance
	await _click("next")
	await _start()
	_check(game.shift.campaign.day == 7 and game.shift.book.balance == carried and game.shift.order.customer == "霍尔上尉", "自由经营优先接到高声望阵营工单")
	await _shot("14-free")
	await _click("ledger")
	await _click("ask_restart")
	await _click("restart")
	await _studio_route()
	await _click("ask_restart")
	await _click("restart")
	await _proof_route()
	await _shutdown()


func _type(id: String, content: String) -> void:
	var box := game.terminal.find_child(id, true, false) as LineEdit
	if not box:
		_check(false, "未显示输入框 " + id)
		return
	box.grab_focus()
	box.select_all()
	for i in content.length():
		var input := InputEventKey.new()
		input.unicode = content.unicode_at(i)
		input.pressed = true
		root.push_input(input, true)
	_check(box.text == content, "键盘填写 " + id)
	await _frames(3)


func _bid(value: String) -> void:
	await _type("bid_input", value)
	await _click("submit_bid")


func _studio_route() -> void:
	await _shot("15-new-shop")
	_check(game.shift.book.offers().size() == 9, "三种货源和三类零件")
	await _click("negotiate_A-001")
	await _bid("520")
	_check(game.shift.book.offers()[0].price == 611 and game.shift.book.balance == 1200, "商家还价不扣款")
	await _shot("16-counter")
	await _start()
	await _click("negotiate_A-001")
	await _bid("590")
	_check(game.shift.book.offers()[0].price == 590 and game.shift.book.offers()[0].deal.count == 2, "继续谈价并议定")
	await _click("close_bid")
	await _click("negotiate_client")
	await _bid("1100")
	await _bid("950")
	_check(game.shift.order.reward == 950 and game.shift.book.studio.term.closed, "顾客接受酬金")
	await _shot("17-client")
	await _key(KEY_ESCAPE)
	_check(not game.terminal.bidding and game._page == "shop", "退出议价留在原页")
	await _click("buy_A-001")
	_check(game.shift.book.balance == 610, "按议定成本采购")
	await _click("shop")
	await _click("part_grip")
	await _shot("18-grip")
	await _click("buy_DG-001")
	await _click("shop")
	await _click("part_slide")
	await _click("buy_DS-001")
	_check(game.shift.book.balance == 100 and game.shift.order.reward == 1595, "升级件加付")
	await _click("unselect_DG-001")
	_check(game.shift.order.reward == 1340 and game.shift.book.stock().size() == 3, "恢复免费客供且保留库存")
	await _click("select_DG-001")
	await _shot("19-stock")
	await _key(KEY_C)
	await _click("paint_3")
	await _type("piece_title", "晚班列车")
	await _type("piece_engraving", "给守夜的人")
	await _key(KEY_B)
	_check(game._page == "finish", "编辑文字不触发交易热键")
	await _key(KEY_ESCAPE)
	await _shot("20-preview")
	await _click("apply_finish")
	var s = game.shift
	_check(s.order.reward == 1735 and s.book.studio.craft.fee == 60 and s.book.balance == 100, "定制报价含偏好，验收前未扣工费")
	await _click("bench")
	var bench = game.bench
	_check(bench._slots[6].instance_id == "DG-001" and bench._slots[7].instance_id == "DS-001" and bench._slots[8].instance_id == "A-001", "三个实装批号")
	for i in 9:
		await _install(i)
	await _shot("21-product")
	await _start()
	_check(game.shift.progress == 9 and game.shift.book.studio.design.title == "晚班列车" and game.shift.order.reward == 1735, "成品和议价存档")
	await _click("bench")
	await _click("submit")
	_check(game.shift.book.balance == 1775 and game.shift.book.stock().is_empty(), "扣工费并一次消耗三件")
	_check(game.shift.book.summary().net == 575 and game.shift.book.summary().finish == 60, "净变动与费用")
	await _shot("22-receipt")
	await _click("finish")
	_check(game.terminal.find_child("apply_finish", true, false).disabled, "交付后只读")
	await _click("radio")
	await _click("channel_2")
	_check("晚班列车" in game.shift.campaign.model().channels[2].items.front().title, "成品名字进入电台")
	await _shot("23-broadcast")
	await _click("next")
	await _click("choose_file")
	for day in [2, 3]:
		await _click("next")
		await _click("buy_A-%03d" % day)
		await _click("bench")
		await _install(8)
		await _key(KEY_T)
	await _click("next")
	await _click("choose_bond")
	await _click("next")
	await _start()
	var shop = game.shift.book
	_check(shop.stock().size() == 3 and shop.needs_service and shop.fitted().grip == "DG-001", "旧成品三件实物返店")
	_check(shop.studio.design.engraving == "给守夜的人" and shop.studio.craft.fee == 0 and shop.studio.craft.bonus == 0, "原刻字保留不重复收费")
	await _click("finish")
	await _shot("24-return")
	await _click("bench")
	await _warranty()
	await _key(KEY_T)
	_check(shop.settled and shop.summary().net == game.shift.order.reward and shop.stock().is_empty(), "返修按原件交付，无重复加付")


func _center_shots() -> void:
	for i in 3:
		await _key(KEY_SPACE)
		await _frames(20)
	_check(game.shift.book.trial.shots.size() == 3, "完成三发采样")


func _retest() -> void:
	await _key(KEY_R)
	await _center_shots()
	_check(game.shift.book.trial.phase == "passed" and game.shift.book.trial.bonus == 60, "复测合格并计入附加款")
	await _click("bench")


func _warranty() -> void:
	await _click("submit")
	_check(game.proof.visible and game.shift.book.trial.service, "原件保修从工位进入试射")
	await _center_shots()
	await _click("diag_magazine")
	await _click("repair")
	_check(game.shift.progress == 8 and game.shift.book.summary().repairs == 0, "保修不扣款且实物需重装")
	await _click("bench")
	await _install(8)
	await _retest()


func _proof_route() -> void:
	await _click("range")
	_check(game.proof.visible and not game.terminal.visible, "从采购打开试射台")
	await _key(KEY_SPACE)
	_check(game.shift.book.trial.shots.is_empty(), "装配未完成不能击发")
	await _key(KEY_B)
	await _click("buy_B-001")
	await _click("finish")
	await _click("paint_3")
	await _type("piece_title", "巡夜灯")
	await _type("piece_engraving", "站台尽头")
	await _key(KEY_ESCAPE)
	await _click("apply_finish")
	await _click("bench")
	for i in 9:
		await _install(i)
	await _shot("25-ready")
	await _click("range")
	_check(game.proof.visible and game.bench == null and not game.dock.visible, "工位进入靶道")
	await _shot("26-lane")
	var center: Vector2 = game.proof.lane.position + game.proof.lane.CENTER
	_mouse(center + Vector2(128,0), true)
	_mouse(center + Vector2(128,0), false)
	await _frames(3)
	_check(game.shift.book.trial.shots.is_empty(), "靶外点击不消耗试射次数")
	_mouse(center + Vector2(-8,5), true)
	_mouse(center + Vector2(-8,5), false)
	await _frames(1)
	_check(game.shift.book.trial.shots.size() == 1 and game.shift.book.trial.shots[0].aim_x < 0, "鼠标击发记录相对靶心的落点")
	await _shot("27-flash")
	await _key(KEY_ESCAPE)
	await _key(KEY_T)
	_check(not game.shift.book.settled and game.shift.campaign.rep.rust == 0, "未完成试射不能交单且不扣声望")
	await _start()
	await _key(KEY_R)
	_check(game.shift.book.trial.shots.size() == 1, "读档继续未完成的靶纸")
	await _click("shoot")
	await _key(KEY_SPACE)
	_check(game.shift.book.trial.phase == "diagnose" and not game.shift.book.trial.shots[1].hit, "第二发断讯")
	await _frames(20)
	await _shot("28-diagnose")
	await _click("diag_grip")
	_check(game.shift.book.balance == 860 and game.shift.book.trial.phase == "diagnose", "误判可改选")
	await _click("diag_magazine")
	_check(game.shift.book.trial.phase == "repair" and game.shift.book.trial.fee == 65, "故障与维修报价")
	await _shot("29-repair")
	await _start()
	await _click("range_stock")
	await _click("repair")
	_check(game.shift.progress == 8 and game.shift.book.balance == 795 and game.shift.book.trial.required, "扣一次维修费，去工位复装")
	await _shot("30-rebuild")
	await _click("bench")
	await _install(8)
	await _click("submit")
	_check(game.proof.visible, "装好后提交跳转复测")
	await _center_shots()
	await _frames(22)
	_check(game.shift.book.trial.bonus == 60 and game.shift.order.reward == 1100, "试射、定制与基础报价相加")
	await _shot("31-pass")
	await _click("bench")
	await _key(KEY_T)
	_check(game.shift.book.settled and game.shift.book.balance == 1835 and game.shift.campaign.rep.rust == 2, "试射合格保留质量声望，结算余额正确")
	await _shot("32-final")
	await _start()
	await _click("range")
	await _key(KEY_SPACE)
	_check(game.proof.visible and game.shift.book.balance == 1835 and game.shift.book.trial.shots.size() == 3, "结算后重开只读靶纸")
	await _key(KEY_ESCAPE)
	await _click("next")
	await _click("choose_file")
	for day in [2, 3]:
		await _click("next")
		await _click("buy_A-%03d" % day)
		await _click("bench")
		await _install(8)
		await _key(KEY_T)
	await _click("next")
	await _click("choose_bond")
	await _click("next")
	_check(game.shift.book.trial.service and game.shift.book.selected_id == "B-001", "返修件与首单修复件同批号")
	await _shot("33-service")
	await _click("range_stock")
	await _center_shots()
	await _click("diag_magazine")
	await _frames(20)
	await _shot("34-warranty")
	await _click("repair")
	await _click("bench")
	await _install(8)
	await _retest()
	await _key(KEY_T)
	_check(game.shift.book.summary().repairs == 0 and game.shift.book.summary().net == game.shift.order.reward and game.shift.book.settled, "保留批号与油漆，保修无重复工费")
	await _shot("35-settlement")


func _shutdown() -> void:
	game.queue_free()
	await _frames(3)
	for suffix in ["", ".bak"]:
		var file := ProjectSettings.globalize_path(path + suffix)
		if FileAccess.file_exists(file):
			DirAccess.remove_absolute(file)
	print("经营流程测试 %d 项，失败 %d 项" % [checks, failures])
	quit(1 if failures else 0)
