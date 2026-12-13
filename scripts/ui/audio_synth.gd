class_name AudioSynth
extends Node

var _players: Array[AudioStreamPlayer] = []
var _streams: Dictionary = {}
var _master_volume: float = 0.8
var _muted: bool = false

func _ready() -> void:
	for _i in range(6):
		var p := AudioStreamPlayer.new()
		p.volume_db = _compute_volume_db()
		add_child(p)
		_players.append(p)
	_generate_sounds()

func set_master_volume(linear: float) -> void:
	_master_volume = clampf(linear, 0.0, 1.0)
	var db := _compute_volume_db()
	for p in _players:
		p.volume_db = db

func set_muted(muted: bool) -> void:
	_muted = muted
	if _muted:
		for p in _players:
			if p.playing:
				p.stop()

func _compute_volume_db() -> float:
	if _master_volume <= 0.001:
		return -80.0
	return -8.0 + linear_to_db(_master_volume)

func play(sfx_name: String) -> void:
	if _muted or _master_volume <= 0.001:
		return
	if not _streams.has(sfx_name):
		return
	for p in _players:
		if not p.playing:
			p.stream = _streams[sfx_name]
			p.play()
			return
	_players[0].stream = _streams[sfx_name]
	_players[0].play()

func _generate_sounds() -> void:
	_streams["jump"] = _make_sweep(240.0, 520.0, 0.14, 0.35)
	_streams["land"] = _make_sweep(180.0, 85.0, 0.11, 0.35)
	_streams["pickup"] = _make_sweep(440.0, 720.0, 0.10, 0.30)
	_streams["drop"] = _make_sweep(300.0, 170.0, 0.10, 0.25)
	_streams["hurt"] = _make_sweep(220.0, 90.0, 0.22, 0.45)
	_streams["pull"] = _make_sweep(340.0, 620.0, 0.12, 0.28)
	_streams["craft_ok"] = _make_sweep(380.0, 860.0, 0.25, 0.35)
	_streams["craft_fail"] = _make_sweep(260.0, 120.0, 0.25, 0.35)
	_streams["collapse_warn"] = _make_sweep(520.0, 260.0, 0.45, 0.40)
	_streams["warp_start"] = _make_sweep(180.0, 640.0, 0.55, 0.40)
	_streams["warp_done"] = _make_sweep(320.0, 960.0, 0.45, 0.38)
	_streams["module_snap"] = _make_sweep(520.0, 780.0, 0.065, 0.22)
	_streams["module_rotate"] = _make_sweep(460.0, 640.0, 0.055, 0.18)
	_streams["module_remove"] = _make_sweep(420.0, 240.0, 0.075, 0.18)
	_streams["bottle_load"] = _make_sweep(360.0, 680.0, 0.11, 0.22)
	_streams["circuit_ready"] = _make_sweep(540.0, 880.0, 0.14, 0.20)
	_streams["weapon_break"] = _make_sweep(300.0, 75.0, 0.28, 0.30)

func _make_sweep(f0: float, f1: float, duration: float, amp: float) -> AudioStreamWAV:
	var rate := 22050
	var count := int(rate * duration)
	var data := PackedByteArray()
	data.resize(count * 2)
	var phase := 0.0
	for i in range(count):
		var t := float(i) / float(maxi(count, 1))
		var freq := lerpf(f0, f1, t)
		phase += TAU * freq / float(rate)
		var env := sin(PI * t) # smooth fade in/out
		var sample := clampf(sin(phase) * env * amp, -1.0, 1.0)
		var val := int(sample * 32767.0)
		data[i * 2] = val & 0xFF
		data[i * 2 + 1] = (val >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.data = data
	return wav
