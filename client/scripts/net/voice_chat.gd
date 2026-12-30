class_name VoiceChat
extends Node
## Proximity voice chat: hold Y to talk, and players within 40 m hear you,
## quieter the further away they are.
##
## The microphone only runs while you hold the key. Your voice is squeezed to
## 12,000 samples a second and 4 bits a sample (IMA ADPCM: about 6 KB a
## second, phone-call quality, which suits the look) and goes through the
## server, which passes it to the players near you and keeps nothing.

const RATE := 12000
const FRAME := 1200             # samples a message: a tenth of a second
const HEAR := 40.0
const BUS := "VoiceMic"

const STEPS := [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45,
	50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307,
	337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552,
	1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484,
	7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385,
	24623, 27086, 29794, 32767]
const INDEX := [-1, -1, -1, -1, 2, 4, 6, 8, -1, -1, -1, -1, 2, 4, 6, 8]

var net: NetClient
var player: LocalPlayer
var ui: GameUI
var players_ref: Callable      # -> {id: RemotePlayer}
var allowed := false           # the server has voice on (and you may chat)
var volume := 0.8              # how loud others are (0: don't play voices)
var talking := false

var _mic: AudioStreamPlayer
var _capture: AudioEffectCapture
var _pending := PackedFloat32Array()
var _src_pos := 0.0            # resampling: where we are between input samples
var _acc := 0.0
var _acc_n := 0
var _speakers := {}            # id -> {"player": AudioStreamPlayer3D, "last": seconds}


func _ready() -> void:
	var bus := AudioServer.get_bus_index(BUS)
	if bus < 0:
		AudioServer.add_bus()
		bus = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus, BUS)
		AudioServer.add_bus_effect(bus, AudioEffectCapture.new())
		AudioServer.set_bus_mute(bus, true)   # captured, never played back to you
	_capture = AudioServer.get_bus_effect(bus, 0) as AudioEffectCapture
	_mic = AudioStreamPlayer.new()
	_mic.stream = AudioStreamMicrophone.new()
	_mic.bus = BUS
	add_child(_mic)


func _process(_delta: float) -> void:
	var want := allowed and player != null and player.input_enabled and Input.is_action_pressed("talk")
	if want != talking:
		talking = want
		if talking:
			_pending.clear()
			_capture.clear_buffer()
			_mic.play()
		else:
			_flush(true)
			_mic.stop()
		if ui:
			ui.set_talking(talking)
	if talking:
		_take_mic()
	_tidy_speakers()


## Mic frames at the mix rate (stereo) -> 12 kHz mono, sent a tenth of a second at a time.
func _take_mic() -> void:
	var n := _capture.get_frames_available()
	if n <= 0:
		return
	var buf := _capture.get_buffer(n)
	var step := AudioServer.get_mix_rate() / RATE
	for f in buf:
		_acc += (f.x + f.y) * 0.5
		_acc_n += 1
		_src_pos += 1.0
		if _src_pos >= step:
			_src_pos -= step
			_pending.append(_acc / _acc_n)   # average of the samples since the last one: a gentle low-pass
			_acc = 0.0
			_acc_n = 0
	_flush(false)


func _flush(all: bool) -> void:
	while _pending.size() >= FRAME or (all and _pending.size() > 0):
		var take := mini(FRAME, _pending.size())
		var chunk := _pending.slice(0, take)
		_pending = _pending.slice(take)
		net.send({"t": "voice", "d": Marshalls.raw_to_base64(encode(chunk))})


# ------------------------------------------------------------ hearing others

## {id, d}: a tenth of a second of someone nearby talking.
func on_voice(msg: Dictionary) -> void:
	if volume <= 0.0:
		return
	var id := int(msg.get("id", 0))
	var players: Dictionary = players_ref.call() if players_ref.is_valid() else {}
	var who = players.get(id)
	if who == null or not is_instance_valid(who):
		return
	var rp := who as RemotePlayer
	var pcm := decode(Marshalls.base64_to_raw(str(msg.get("d", ""))))
	if pcm.is_empty():
		return
	var sp: Dictionary = _speakers.get(id, {})
	var out := sp.get("player") as AudioStreamPlayer3D
	if out == null or not is_instance_valid(out):
		out = AudioStreamPlayer3D.new()
		out.name = "Voice"
		var gen := AudioStreamGenerator.new()
		gen.mix_rate = RATE
		gen.buffer_length = 0.6
		out.stream = gen
		out.unit_size = 6.0
		out.max_distance = HEAR
		out.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		out.position = Vector3(0, 1.6, 0)
		rp.add_child(out)
		out.play()
		sp = {"player": out}
		_speakers[id] = sp
	out.volume_db = linear_to_db(maxf(volume, 0.001))
	var pb := out.get_stream_playback() as AudioStreamGeneratorPlayback
	if pb == null:
		return
	var frames := PackedVector2Array()
	frames.resize(pcm.size())
	for i in pcm.size():
		frames[i] = Vector2(pcm[i], pcm[i])
	if pb.can_push_buffer(frames.size()):
		pb.push_buffer(frames)
	sp["last"] = Time.get_ticks_msec() / 1000.0
	rp.set_talking(true)


func _tidy_speakers() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	for id in _speakers.keys():
		var sp: Dictionary = _speakers[id]
		var out = sp.get("player")
		if out == null or not is_instance_valid(out):
			_speakers.erase(id)
			continue
		if now - float(sp.get("last", 0.0)) > 0.35:
			var rp := (out as Node).get_parent() as RemotePlayer
			if rp:
				rp.set_talking(false)


func clear() -> void:
	for id in _speakers:
		var out = _speakers[id].get("player")
		if out != null and is_instance_valid(out):
			(out as Node).queue_free()
	_speakers.clear()
	if talking:
		talking = false
		_mic.stop()
		if ui:
			ui.set_talking(false)


# ------------------------------------------------------------ IMA ADPCM

## Floats (-1..1) -> [first sample: int16][step index][0] + 4-bit codes,
## two a byte. Each message stands on its own, so a lost one is just a gap.
static func encode(pcm: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(4 + ((pcm.size() + 1) >> 1))
	var pred := int(clampf(pcm[0], -1.0, 1.0) * 32767.0) if pcm.size() > 0 else 0
	var index := 0
	out.encode_s16(0, pred)
	out[2] = index
	out[3] = 0
	for i in pcm.size():
		var s := int(clampf(pcm[i], -1.0, 1.0) * 32767.0)
		var step: int = STEPS[index]
		var diff := s - pred
		var code := 0
		if diff < 0:
			code = 8
			diff = -diff
		var delta := step >> 3
		if diff >= step:
			code |= 4
			diff -= step
			delta += step
		step >>= 1
		if diff >= step:
			code |= 2
			diff -= step
			delta += step
		step >>= 1
		if diff >= step:
			code |= 1
			delta += step
		pred = clampi(pred - delta if code & 8 else pred + delta, -32768, 32767)
		index = clampi(index + INDEX[code], 0, 88)
		var at := 4 + (i >> 1)
		if i & 1 == 0:
			out[at] = code
		else:
			out[at] = out[at] | (code << 4)
	return out


static func decode(data: PackedByteArray) -> PackedFloat32Array:
	var pcm := PackedFloat32Array()
	if data.size() < 5:
		return pcm
	var pred := data.decode_s16(0)
	var index := clampi(data[2], 0, 88)
	var n := (data.size() - 4) * 2
	pcm.resize(n)
	for i in n:
		var b := data[4 + (i >> 1)]
		var code := (b & 15) if i & 1 == 0 else (b >> 4)
		var step: int = STEPS[index]
		var delta := step >> 3
		if code & 4:
			delta += step
		if code & 2:
			delta += step >> 1
		if code & 1:
			delta += step >> 2
		pred = clampi(pred - delta if code & 8 else pred + delta, -32768, 32767)
		index = clampi(index + INDEX[code], 0, 88)
		pcm[i] = pred / 32768.0
	return pcm
