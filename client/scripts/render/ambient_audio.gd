class_name AmbientAudio
extends Node
## Island soundscape synthesised in real time; no audio files to license.
## Runs at a lo-fi 22 kHz, which suits the era.
##
## Layers: ocean swell + surf hiss, wind gusts, rain, daytime bird chirps,
## night crickets, an underwater muffle, plus steel-drum style chimes for
## discoveries and whispers.

const RATE := 22050.0

# levels (0..1), set by the game every frame; smoothed internally
var ocean := 0.0
var wind := 0.0
var rain := 0.0
var birds := 0.0
var crickets := 0.0
var underwater := 0.0
var master := 0.6

var _player: AudioStreamPlayer
var _pb: AudioStreamGeneratorPlayback
var _r := 22222
var _t := 0.0
var _lv := PackedFloat32Array([0, 0, 0, 0, 0, 0])   # smoothed levels
var _o := 0.0
var _h := 0.0
var _w := 0.0
var _rl := 0.0
var _uw_l := 0.0
var _uw_r := 0.0
var _cp := 0.0
# bird state
var _bird_wait := 2.0
var _bird_left := 0
var _bird_notes := 0
var _bird_gap := 0
var _bird_f := 3000.0
var _bird_df := 0.0
var _bird_ph := 0.0
var _bird_pan := 0.5
var _bird_len := 1
# chime voices: [freq, phase, age_samples, gain]
var _voices: Array = []
var _pending: Array = []     # [delay_samples, freq, gain]


func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = RATE
	gen.buffer_length = 0.25
	_player = AudioStreamPlayer.new()
	_player.stream = gen
	add_child(_player)
	_player.play()
	_pb = _player.get_stream_playback()


func _noise() -> float:
	_r = (_r * 1103515245 + 12345) & 0x7fffffff
	return float(_r) / 1073741823.5 - 1.0


## Little rising steel-drum arpeggio.
func chime() -> void:
	var notes := [523.25, 659.25, 783.99, 1046.5]
	for i in notes.size():
		_pending.append([int(i * RATE * 0.11), notes[i], 0.22])


func blip() -> void:
	_pending.append([0, 880.0, 0.12])
	_pending.append([int(RATE * 0.08), 1174.7, 0.1])


func _process(_delta: float) -> void:
	if _pb == null:
		return
	var targets := [ocean, wind, rain, birds, crickets, underwater]
	var frames := _pb.get_frames_available()
	var dt := 1.0 / RATE
	for f in frames:
		# smooth levels very gently to avoid clicks
		if f % 64 == 0:
			for k in 6:
				_lv[k] = lerpf(_lv[k], clampf(targets[k], 0.0, 1.0), 0.004)
		_t += dt
		var n := _noise()

		# ocean: slow swell over brown noise + surf hiss
		var sw := 0.55 + 0.45 * sin(_t * 0.35 + sin(_t * 0.13) * 2.0)
		_o += (n - _o) * 0.02
		_h += (n - _h) * 0.25
		var oc := (_o * 2.6 + (n - _h) * 0.12 * sw * sw) * sw * _lv[0]

		# wind: very low rumble with gusts
		_w += (n - _w) * 0.004
		var wd := _w * 7.0 * (0.55 + 0.45 * sin(_t * 0.21 + sin(_t * 0.07) * 3.0)) * _lv[1]

		# rain: bright crackle with occasional drips
		_rl += (n - _rl) * 0.5
		var rn := (n - _rl) * 0.35 * _lv[2]
		if (_r & 2047) == 0:
			rn += 0.25 * _lv[2]

		# crickets: pulsed 4.3 kHz chirps in groups
		var cr := 0.0
		if _lv[4] > 0.01:
			_cp += 4300.0 / RATE
			var group := 1.0 if sin(_t * TAU * 0.9) > 0.35 else 0.0
			cr = sin(_cp * TAU) * maxf(0.0, sin(_t * TAU * 30.0)) * group * 0.15 * _lv[4]

		# birds: short swept whistles
		var bl := 0.0
		var br := 0.0
		if _bird_left > 0:
			_bird_ph += _bird_f / RATE
			_bird_f += _bird_df
			var env := sin(PI * (1.0 - float(_bird_left) / _bird_len))
			var s := sin(_bird_ph * TAU) * env * 0.12 * _lv[3]
			bl = s * (1.0 - _bird_pan)
			br = s * _bird_pan
			_bird_left -= 1
		elif _bird_gap > 0:
			_bird_gap -= 1
			if _bird_gap == 0 and _bird_notes > 0:
				_start_bird_note()
		else:
			_bird_wait -= dt
			if _bird_wait <= 0.0:
				_bird_wait = 1.5 + float(_r % 1000) / 1000.0 * 5.0
				if _lv[3] > 0.05:
					_bird_notes = 2 + (_r % 4)
					_bird_pan = float(_r % 100) / 100.0
					_start_bird_note()

		# chimes
		var ch := 0.0
		if not _pending.is_empty() or not _voices.is_empty():
			ch = _chimes()

		var l := oc + wd + rn + cr + bl + ch
		var r := oc * 0.95 + wd * 1.05 + rn + cr + br + ch
		# underwater: heavy low-pass on everything
		var k := lerpf(1.0, 0.03, _lv[5])
		_uw_l += (l - _uw_l) * k
		_uw_r += (r - _uw_r) * k
		_pb.push_frame(Vector2(clampf(_uw_l * master, -1.0, 1.0), clampf(_uw_r * master, -1.0, 1.0)))


func _start_bird_note() -> void:
	_bird_notes -= 1
	_bird_len = int(RATE * (0.06 + float(_r % 100) / 100.0 * 0.12))
	_bird_left = _bird_len
	_bird_f = 2400.0 + float(_r % 1800)
	_bird_df = (float(_r % 200) - 80.0) / RATE * 20.0
	_bird_gap = int(RATE * 0.05)


func _chimes() -> float:
	var i := 0
	while i < _pending.size():
		var p: Array = _pending[i]
		p[0] -= 1
		if p[0] <= 0:
			_voices.append([float(p[1]), 0.0, 0, float(p[2])])
			_pending.remove_at(i)
		else:
			i += 1
	var out := 0.0
	var j := 0
	while j < _voices.size():
		var v: Array = _voices[j]
		var age: int = v[2]
		var decay := exp(-float(age) / (RATE * 0.35))
		var ph: float = v[1] + float(v[0]) / RATE
		# fundamental + a slightly sharp partial gives the steel-drum shimmer
		out += (sin(ph * TAU) + 0.35 * sin(ph * TAU * 2.76)) * decay * float(v[3])
		v[1] = ph
		v[2] = age + 1
		if decay < 0.002:
			_voices.remove_at(j)
		else:
			j += 1
	return out
