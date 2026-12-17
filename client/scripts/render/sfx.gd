class_name Sfx
extends Node
## Little sound effects, synthesised at start-up (no audio files), in the
## same spirit as the ambient audio: building thunks, snaps, footsteps on
## sand, grass, wood and stone, splashes, landings and the wind when flying.
## Anything can call Sfx.play("place") once the node exists.

static var inst: Sfx

const RATE := 22050
const VOICES := 8

var volume := 1.0               # master for effects (0..1)
var _clips := {}
var _pool: Array[AudioStreamPlayer] = []
var _next := 0
var _wind: AudioStreamPlayer
var _wind_level := 0.0
var _last := {}                 # clip -> time, to stop machine-gunning
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	inst = self
	_rng.seed = 7
	_clips["place"] = _make(0.11, 0.6, func(t: float, n: float) -> float:
		var f := lerpf(190.0, 105.0, minf(t / 0.08, 1.0))
		return (sin(TAU * f * t) * 0.8 + n * 0.5 * exp(-t * 300.0)) * exp(-t * 32.0))
	_clips["snap"] = _make(0.045, 0.0, func(t: float, n: float) -> float:
		return (sin(TAU * 1400.0 * t) * 0.5 + n * 0.3) * exp(-t * 110.0))
	_clips["remove"] = _make(0.16, 0.35, func(t: float, n: float) -> float:
		var f := lerpf(320.0, 140.0, t / 0.16)
		return (n * 0.7 + sin(TAU * f * t) * 0.35) * exp(-t * 22.0))
	_clips["paint"] = _make(0.14, 0.08, func(t: float, n: float) -> float:
		return n * 0.6 * sin(PI * t / 0.14))
	_clips["step_grass"] = _make(0.075, 0.3, func(t: float, n: float) -> float:
		return n * exp(-t * 55.0))
	_clips["step_sand"] = _make(0.12, 0.12, func(t: float, n: float) -> float:
		return n * 0.8 * sin(PI * minf(t / 0.02, 1.0) * 0.5) * exp(-t * 26.0))
	_clips["step_wood"] = _make(0.09, 0.5, func(t: float, n: float) -> float:
		return (sin(TAU * 150.0 * t) * 0.7 + sin(TAU * 310.0 * t) * 0.25 + n * 0.3 * exp(-t * 400.0)) * exp(-t * 40.0))
	_clips["step_stone"] = _make(0.05, 0.85, func(t: float, n: float) -> float:
		return n * exp(-t * 120.0))
	_clips["splash"] = _make(0.5, 0.35, func(t: float, n: float) -> float:
		return n * minf(t / 0.012, 1.0) * exp(-t * 7.0))
	_clips["land"] = _make(0.14, 0.4, func(t: float, n: float) -> float:
		return (sin(TAU * lerpf(95.0, 60.0, t / 0.14) * t) * 0.9 + n * 0.4 * exp(-t * 200.0)) * exp(-t * 24.0))
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_pool.append(p)
	_wind = AudioStreamPlayer.new()
	_wind.stream = _make_wind()
	_wind.volume_db = -80.0
	add_child(_wind)


## Makes a mono 16-bit clip from fn(t, noise). `tone` sets how bright the
## noise is (0 = deep rumble, 1 = bright hiss) via a one-pole filter.
func _make(secs: float, tone: float, fn: Callable) -> AudioStreamWAV:
	var n := int(secs * RATE)
	var data := PackedByteArray()
	data.resize(n * 2)
	var lp := 0.0
	var a := clampf(0.05 + tone * 0.9, 0.0, 1.0)
	for i in n:
		var t := float(i) / RATE
		var white := _rng.randf() * 2.0 - 1.0
		lp += (white - lp) * a
		var v := clampf(float(fn.call(t, lp)), -1.0, 1.0)
		# 4 ms fade at the end so nothing clicks
		v *= minf(1.0, float(n - i) / (0.004 * RATE))
		data.encode_s16(i * 2, int(v * 30000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	return w


## Two seconds of soft, slowly swelling noise that loops seamlessly.
func _make_wind() -> AudioStreamWAV:
	var n := RATE * 2
	var data := PackedByteArray()
	data.resize(n * 2)
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var white := _rng.randf() * 2.0 - 1.0
		lp += (white - lp) * 0.08
		lp2 += (lp - lp2) * 0.2
		var swell := 0.65 + 0.35 * sin(TAU * float(i) / n)   # one full swell per loop
		var edge := minf(1.0, minf(float(i), float(n - i)) / (0.05 * RATE))   # crossfade-safe ends
		data.encode_s16(i * 2, int(clampf(lp2 * 3.0 * swell * edge, -1.0, 1.0) * 26000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = n
	return w


static func play(clip: String, gain_db: float = 0.0, pitch: float = 1.0) -> void:
	if inst:
		inst._play(clip, gain_db, pitch)


func _play(clip: String, gain_db: float, pitch: float) -> void:
	if not _clips.has(clip) or volume <= 0.001:
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - float(_last.get(clip, -1.0)) < 0.035:
		return
	_last[clip] = now
	var p := _pool[_next]
	_next = (_next + 1) % VOICES
	p.stream = _clips[clip]
	p.pitch_scale = pitch * randf_range(0.93, 1.07)
	p.volume_db = gain_db + linear_to_db(volume)
	p.play()


## Wind while flying: 0 = silent, 1 = full speed.
static func wind(level: float) -> void:
	if inst:
		inst._wind_level = clampf(level, 0.0, 1.0)


func _process(delta: float) -> void:
	if _wind == null:
		return
	var target := _wind_level * volume
	var cur := db_to_linear(_wind.volume_db) if _wind.playing else 0.0
	cur = move_toward(cur, target * 0.5, delta * 0.8)
	if cur > 0.001:
		if not _wind.playing:
			_wind.play()
		_wind.volume_db = linear_to_db(cur)
		_wind.pitch_scale = 0.8 + _wind_level * 0.5
	elif _wind.playing:
		_wind.stop()
