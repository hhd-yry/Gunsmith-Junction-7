extends Node
## 两次轻敲组成一个工坊提示音，全部在进入场景时合成。

const RATE := 22050

var _player: AudioStreamPlayer
var _cues: Dictionary = {}
var _pending: AudioStreamWAV


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		return
	_player = AudioStreamPlayer.new()
	_cues = {
		"place": _cue(1260.0, 680.0, 0.016, 0.060),
		"reject": _cue(310.0, 196.0, 0.060, 0.105),
		"undo": _cue(510.0, 920.0, 0.026, 0.060),
		"deliver": _cue(659.3, 987.8, 0.085, 0.165),
	}
	_player.volume_db = -15.0
	add_child(_player)
	_player.finished.connect(_play_pending)


func play_cue(event: String) -> void:
	if not _cues.has(event):
		return
	# 连续操作只保留最新提示，等上一个自然衰减完再播放，避免截断波形。
	_pending = _cues[event]
	if not _player.playing:
		_play_pending()


func _play_pending() -> void:
	if _pending == null:
		return
	_player.stream = _pending
	_pending = null
	_player.play()


func _cue(first: float, second: float, delay: float, duration: float) -> AudioStreamWAV:
	var frames := ceili((delay + duration) * RATE) + 1
	var pcm := PackedByteArray()
	pcm.resize(frames * 2)
	for i in frames:
		var t := float(i) / RATE
		var mix := _tap(t, first, duration) + _tap(t - delay, second, duration)
		pcm.encode_s16(i * 2, roundi(mix * 15000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = pcm
	return wav


func _tap(t: float, hz: float, duration: float) -> float:
	if t <= 0.0 or t >= duration:
		return 0.0
	var phase := TAU * hz * t
	var tone := 0.70 * sin(phase) + 0.22 * sin(2.69 * phase) + 0.08 * sin(5.43 * phase)
	var fade := smoothstep(0.0, 0.002, t) * smoothstep(0.0, 0.008, duration - t)
	return tone * fade * exp(-5.0 * t / duration)
