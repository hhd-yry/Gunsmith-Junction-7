extends SceneTree
## godot --headless --path game --script res://tests/save_tests.gd

const Store := preload("res://sim/shift_save.gd")

var _count := 0
var _failed := 0
var _path: String
var _backup: String


func _initialize() -> void:
	# 不触碰玩家默认存档。每次运行只拥有刚刚新建成功的随机测试目录。
	var folder := "user://gj7-save-test-%d-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec(), randi()]
	if DirAccess.make_dir_absolute(folder) != OK:
		print("FAIL  无法创建独立的存档测试目录")
		quit(1)
		return
	_path = folder.path_join("session.json")
	_backup = _path + ".bak"
	_test_round_trip()
	_test_corruption()
	_test_format()
	_test_write_failures()
	for path in [_path, _backup, _path + ".tmp", _backup + ".tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	_check("清理独立目录", DirAccess.remove_absolute(folder) == OK)
	print("存档测试 %d 项，失败 %d 项" % [_count, _failed])
	quit(0 if _failed == 0 else 1)


func _test_round_trip() -> void:
	var store := Store.new(_path)
	_check("新游戏没有存档", not store.has_data() and store.load_candidates().is_empty())
	var original := {"id": 1, "orders": [{"name": "旧七号道岔\n甲", "paid": true, "note": null}], "price": 1.25}
	var input := original.duplicate(true)
	_check("初次保存", store.save(input) and store.has_data())
	_check("保存不改写输入", input == original)
	input.orders[0].name = "已改动"
	var first := Store.new(_path).load_candidates()
	_check("首次即有主备两份", _ids(first) == [1, 1])
	if not first.is_empty():
		_check("中文、换行、布尔、空值及小数往返", first[0].orders == original.orders and first[0].price == 1.25)
		first[0].orders.clear()
		_check("候选相互独立", first.size() == 2 and first[1].orders == original.orders)
	for i in range(2, 7):
		_check("连续写入 %d" % i, store.save({"id": i}))
		_check("最新与前一笔 %d" % i, _ids(Store.new(_path).load_candidates()) == [i, i - 1])
	_check("重复保存保留旧进度", store.save({"id": 6}) and _ids(store.load_candidates()) == [6, 5])
	_check("成功后没有临时文件", not FileAccess.file_exists(_path + ".tmp") and not FileAccess.file_exists(_backup + ".tmp"))


func _test_corruption() -> void:
	var store := Store.new(_path)
	_write(_path + ".tmp", "中断的写入")
	_check("忽略未提交的临时文件", _ids(store.load_candidates()) == [6, 5])
	_write(_path, "{")
	_check("主档截断时只返回备份", _ids(store.load_candidates()) == [5])
	_check("恢复后再保存不会备份坏档", store.save({"id": 7}) and _ids(store.load_candidates()) == [7, 5])
	_write(_backup, "[]")
	_check("单独坏掉的备份不影响主档", _ids(store.load_candidates()) == [7])
	_check("补建丢失的备份", store.save({"id": 7}) and _ids(store.load_candidates()) == [7, 7])
	DirAccess.remove_absolute(_path)
	_check("主档缺失仍可恢复", store.has_data() and _ids(store.load_candidates()) == [7])
	_write(_backup, "{}")
	_check("损坏与首次运行可区分", store.has_data() and store.load_candidates().is_empty() and not store.last_error.is_empty())
	_check("坏档可显式重开", store.save({"id": 8}) and store.last_error.is_empty() and _ids(store.load_candidates()) == [8, 8])


func _test_format() -> void:
	var store := Store.new(_path)
	var header: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_path))
	for version in [1, 3, "2", true, null, 2.5]:
		_write(_path, JSON.stringify(header.merged({"version": version}, true)))
		_check("不兼容版本 " + str(version), _ids(store.load_candidates()) == [8])
	for patch in [{"payload": "{}"}, {"sha256": "不匹配"}, {"sha256": 42}, {"payload": []}]:
		_write(_path, JSON.stringify(header.merged(patch, true)))
		_check("识别外层损坏 " + str(patch), _ids(store.load_candidates()) == [8])
	for payload in ["[]", "null", "{"]:
		var patch := {"payload": payload, "sha256": payload.sha256_text()}
		_write(_path, JSON.stringify(header.merged(patch, true)))
		_check("校验和正确但内容不是字典 " + payload, _ids(store.load_candidates()) == [8])
	_check("恢复主档", store.save({"id": 9}) and _ids(store.load_candidates()) == [9, 8])
	for invalid in [{1: true}, {"x": [INF]}, {"x": NAN}, {"x": Vector3.ZERO}]:
		_check("拒绝非 JSON 值", not store.save(invalid) and not store.last_error.is_empty())
	_check("异常输入不改写主备", _ids(store.load_candidates()) == [9, 8])


func _test_write_failures() -> void:
	var store := Store.new(_path)
	for path in [_path + ".tmp", _backup + ".tmp"]:
		_check("模拟临时文件路径被占用", DirAccess.make_dir_absolute(path) == OK)
		_check("写入失败有错误说明", not store.save({"id": 10}) and not store.last_error.is_empty())
		_check("临时文件失败不破坏旧档", _ids(store.load_candidates()) == [9, 8])
		_check("撤掉测试占位", DirAccess.remove_absolute(path) == OK)
	_check("失败后仍可保存", store.save({"id": 10}) and _ids(store.load_candidates()) == [10, 9])
	# 模拟校验完成后、替换前临时文件意外消失，实际执行平台的改名失败路径。
	for path in [_backup, _path]:
		var previous := store._read(path)
		_check("临时文件消失时替换失败", not store._replace(path, previous) and not store.last_error.is_empty())
		_check("替换失败不会丢失主备", _ids(store.load_candidates()) == [10, 9])


func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_check("写测试样本", false)
		return
	file.store_string(text)
	file.close()


func _ids(candidates: Array) -> Array:
	var result := []
	for entry in candidates:
		result.append(int(entry.get("id", -1)))
	return result


func _check(label: String, ok: bool) -> void:
	_count += 1
	if not ok:
		_failed += 1
		print("FAIL  " + label)
