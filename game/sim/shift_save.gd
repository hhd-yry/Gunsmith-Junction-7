extends RefCounted
## 单进程本地自动存档。只检查外层格式，订单及交易状态由调用方验证。

const VERSION := 2
const DEFAULT_PATH := "user://gj7-shift-v6.json"
const PROOF_PATH := "user://gj7-shift-v5.json"
const STUDIO_PATH := "user://gj7-shift-v4.json"
const PREVIOUS_PATH := "user://gj7-shift-v3.json"
const LEGACY_PATH := "user://gj7-shift-v2.json"

var _path: String
var _error := ""
var last_error: String:
	get:
		return _error


func _init(path: String = DEFAULT_PATH) -> void:
	_path = path
	# Windows 试玩包的存档和游戏一起移动，编辑器和显式测试路径沿用原配置。
	if path in [DEFAULT_PATH, PROOF_PATH, STUDIO_PATH] and not OS.has_feature("editor") and OS.get_name() == "Windows":
		_path = OS.get_executable_path().get_base_dir().path_join("saves").path_join(path.get_file())


static func older_paths() -> Array:
	var paths := []
	var folder := OS.get_executable_path().get_base_dir()
	for path in [PROOF_PATH, STUDIO_PATH]:
		paths.append(path)
		if not OS.has_feature("editor") and OS.get_name() == "Windows" and folder.get_file() == "GJ7-Phase6-Windows":
			var prior := "GJ7-Phase5-Windows" if path == PROOF_PATH else "GJ7-Phase4-Windows"
			paths.append(folder.get_base_dir().path_join(prior).path_join("saves").path_join(path.get_file()))
	paths.append_array([PREVIOUS_PATH, LEGACY_PATH])
	return paths


## 区分首次运行与有存档但全部损坏。临时文件不代表一次已完成的保存。
func has_data() -> bool:
	return FileAccess.file_exists(_path) or FileAccess.file_exists(_path + ".bak")


func load_candidates() -> Array:
	_error = ""
	var result := []
	for path in [_path, _path + ".bak"]:
		var entry := _read(path)
		if not entry.is_empty():
			result.append(entry.snapshot)
		elif path == _path and has_data():
			_error = "主存档不可用，已读取备份"
	if result.is_empty() and has_data():
		_error = "没有可读取的兼容存档"
	return result


func save(snapshot: Dictionary) -> bool:
	_error = ""
	if not _is_json(snapshot):
		return _fail("存档包含无法用 JSON 表示的数据")
	var folder := ProjectSettings.globalize_path(_path.get_base_dir())
	if not DirAccess.dir_exists_absolute(folder) and DirAccess.make_dir_recursive_absolute(folder) != OK:
		return _fail("无法创建存档目录")

	# 对原始 JSON 文本校验，避免重新解析时整数转浮点数影响校验结果。
	var payload := JSON.stringify(snapshot, "", true, true)
	var text := JSON.stringify({"version": VERSION, "payload": payload, "sha256": payload.sha256_text()})
	var current := _read(_path)
	var backup_path := _path + ".bak"
	var backup := _read(backup_path)
	var unchanged: bool = current.get("text", "") == text
	if unchanged and not backup.is_empty():
		return true  # 重复自动保存时保留上一份不同的进度。
	if not unchanged and not _stage(_path, text):
		return false

	# 先建立可读备份。主档已坏时不覆盖原有的好备份，首存则保留两份。
	if not current.is_empty() or backup.is_empty():
		var prior: String = current.get("text", text)
		if prior != backup.get("text", ""):
			if not _stage(backup_path, prior) or not _replace(backup_path, backup):
				_discard_temp(_path)
				return false
	return unchanged or _replace(_path, current)


func _stage(path: String, text: String) -> bool:
	var temp := path + ".tmp"
	if DirAccess.dir_exists_absolute(path) or DirAccess.dir_exists_absolute(temp):
		return _fail("保存路径被目录占用")
	if not _write_checked(temp, text):
		_discard_temp(path)
		return _fail("无法写入或校验临时存档")
	return true


func _replace(path: String, previous: Dictionary) -> bool:
	# 同目录改名。某些平台的替换操作可能已移除目标后才报错。
	if DirAccess.rename_absolute(path + ".tmp", path) == OK:
		return true
	if not previous.is_empty() and not FileAccess.file_exists(path):
		_write_checked(path, previous.text)
	_discard_temp(path)
	return _fail("无法替换存档文件")


func _write_checked(path: String, text: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return ok and _read(path).get("text", "") == text


func _read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var text := file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		return {}
	var header: Dictionary = json.data
	var version = header.get("version")
	var payload = header.get("payload")
	if not (version is float or version is int) or version != VERSION:
		return {}
	if not payload is String or not header.get("sha256") is String or payload.sha256_text() != header.sha256:
		return {}
	if json.parse(payload) != OK or not json.data is Dictionary or not _is_json(json.data):
		return {}
	return {"text": text, "snapshot": json.data}


func _is_json(value: Variant, depth: int = 0) -> bool:
	# 避免循环引用、非有限数值和引擎对象被悄悄转换为字符串。
	if depth > 64:
		return false
	if value is Dictionary:
		for key in value:
			if not key is String or not _is_json(value[key], depth + 1):
				return false
		return true
	if value is Array:
		for item in value:
			if not _is_json(item, depth + 1):
				return false
		return true
	if value is float:
		return is_finite(value)
	return value == null or value is bool or value is int or value is String


func _discard_temp(path: String) -> void:
	if FileAccess.file_exists(path + ".tmp"):
		DirAccess.remove_absolute(path + ".tmp")


func _fail(message: String) -> bool:
	_error = message
	return false
