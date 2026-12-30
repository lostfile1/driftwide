class_name Interactive
extends Node
## Things you can use by pressing F: sit on benches, chairs, hammocks and
## beds; open doors; switch lamps and fires; play the jukebox. Also keeps
## piece lights alive: lamps glow at night, fires flicker and crackle, and
## jukeboxes play little steel-drum tunes made up on the spot (no audio files).

const USE_REACH := 2.8          # metres from your chest to the thing
const MUSIC_RANGE := 40.0
const CRACKLE_RANGE := 14.0
const MAX_MUSIC := 2            # jukeboxes heard at once (the nearest)
const MAX_CRACKLE := 3
const RATE := 11025             # tunes are lo-fi on purpose
const TUNES := ["Lagoon Shuffle", "Sunset Ferry", "Coral Bounce", "Hammock Time", "Night Market"]

var world: World
var player: LocalPlayer
var net: NetClient
var ui: GameUI
var sky: SkyCycle
var wildlife: Wildlife
var fishing: Fishing
var ziplines: Ziplines
var instruments: Instruments
var my_id := 0
var enabled := true             # off while building, chatting, in menus

var _target: Node3D = null
var _target_seat = null         # Vector3 seat spot when the target is a seat
var _critter: Node3D = null     # a critter for the collection journal, when that's closest
var _scan_t := 0.0
var _sound_t := 0.0
var _t := 0.0

static var _tune_cache := {}     # tune number -> AudioStreamWAV (made on a worker thread)
static var _tune_tasks := {}     # tune number -> worker task id
static var _crackle: AudioStreamWAV
static var _lock := Mutex.new()


## Press F: sit, or use whatever you're next to.
func use() -> void:
	if player == null:
		return
	if player.seat != null:
		player.stand_up()
		return
	if fishing and fishing.state != Fishing.State.NONE:
		fishing.press()       # reel in
		return
	if _critter != null and is_instance_valid(_critter):
		wildlife.spot(_critter)
		return
	if _target == null or not is_instance_valid(_target):
		if fishing and fishing.can_cast():
			fishing.press()   # nothing else in reach, but water: cast
		return
	if _target_seat != null:
		player.sit_on(_target, _target_seat)
		return
	var c: Vector2i = _target.get_meta("chunk")
	match str(Pieces.def(int(_target.get_meta("kind"))).get("use", "")):
		"zipline":
			var ride: Dictionary = ziplines.ride_from(_target) if ziplines else {}
			if ride.is_empty():
				ui.toast("This post has no partner yet: build another Zipline Post in the same colour, within 120 m.")
			else:
				player.start_zip(ride["a"], ride["b"], float(ride["sag"]))
			return
		"guestbook":
			net.send({"t": "gb_get", "c": [c.x, c.y], "id": int(_target.get_meta("piece_id"))})
			return
		"portal":
			var addr := str(_target.get_meta("text", ""))
			if addr != "":
				ui.visitors.ask_portal(addr)
			return
		"instrument":
			if instruments:
				if instruments.playing == _target:
					instruments.stop()
				else:
					instruments.start(_target)
			return
	if bool(Pieces.def(int(_target.get_meta("kind"))).get("frame", false)):
		# a Photo Frame: pick one of your photos for it (the server checks you may)
		ui.postcards.set_meta("frame", [c.x, c.y, int(_target.get_meta("piece_id"))])
		ui.postcards.open_picker()
		return
	net.send({"t": "use", "c": [c.x, c.y], "id": int(_target.get_meta("piece_id"))})


## A "pstate" from the server (after world.on_pstate has updated the piece).
func on_state(msg: Dictionary) -> void:
	if int(msg.get("by", 0)) != my_id:
		return
	var cc: Array = msg["c"]
	var c := Vector2i(int(cc[0]), int(cc[1]))
	if not world.chunks.has(c):
		return
	var found = world.chunks[c].piece_nodes.get(int(msg["id"]))
	if found == null or not is_instance_valid(found):
		return
	var node := found as Node3D
	var s := int(msg.get("s", 0))
	if str(Pieces.def(int(node.get_meta("kind"))).get("use", "")) == "jukebox":
		ui.toast("Jukebox: " + (TUNES[s - 1] if s > 0 and s <= TUNES.size() else "off"))
	if Sfx.inst:
		Sfx.inst._play("snap", -6.0, 0.8)


func _process(delta: float) -> void:
	if world == null or player == null:
		return
	_t += delta
	_update_lights()
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = 0.15
		_scan()
	_sound_t -= delta
	if _sound_t <= 0.0:
		_sound_t = 0.25
		_update_sounds()


# ------------------------------------------------------------ what's in reach

func _scan() -> void:
	_target = null
	_target_seat = null
	_critter = null
	if player.seat != null:
		ui.set_use_hint("F or move  Stand up")
		return
	if not enabled:
		ui.set_use_hint("")
		return
	if fishing and fishing.state != Fishing.State.NONE:
		ui.set_use_hint(fishing.hint())
		return
	var chest := player.global_position + Vector3(0, 1.0, 0)
	var fwd := -player.camera.global_basis.z
	fwd.y = 0
	fwd = fwd.normalized()
	var here: Vector2i = player.current_chunk()[0]
	var best_score := INF
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var ch = world.chunks.get(here + Vector2i(dx, dz))
			if ch == null:
				continue
			for node in ch.piece_nodes.values():
				if not is_instance_valid(node):
					continue
				var n := node as Node3D
				var d := Pieces.def(int(n.get_meta("kind")))
				var seat_spot = null
				if d.has("seat"):
					var local := n.global_transform.affine_inverse() * player.global_position
					seat_spot = Pieces.nearest_seat(int(n.get_meta("kind")), local)
				elif not d.has("use") and not d.has("frame"):
					continue
				var at: Vector3
				if seat_spot != null:
					at = n.global_transform * (seat_spot as Vector3)
				else:
					var sz: Vector3 = d["size"]
					at = n.global_position + Vector3(0, minf(sz.y * 0.5, 1.2), 0)
				var to := at - chest
				var dist := to.length()
				if dist > USE_REACH:
					continue
				var flat := Vector3(to.x, 0, to.z)
				var facing: float = fwd.dot(flat.normalized()) if flat.length() > 0.05 else 1.0
				if facing < -0.2:
					continue   # behind you
				var score := dist * (1.6 - facing)
				if score < best_score:
					best_score = score
					_target = n
					_target_seat = seat_spot
	if wildlife:
		var w := wildlife.best_target(chest, -player.camera.global_basis.z)
		if w[0] != null and float(w[1]) < best_score:
			_critter = w[0]
			_target = null
			_target_seat = null
	var h := _hint()
	if h == "" and fishing and fishing.can_cast():
		h = "F  Fish"
	ui.set_use_hint(h)


func _hint() -> String:
	if _critter != null:
		var sp := Wildlife.info(str(_critter.get_meta("sp")))
		if wildlife.seen.has(str(sp.get("id", ""))):
			return "%s  (in your journal)" % str(sp.get("name", ""))
		return "F  Note down: %s" % str(sp.get("name", ""))
	if _target == null:
		return ""
	if _target_seat != null:
		return "F  Sit down"
	var kind := int(_target.get_meta("kind"))
	var s := int(_target.get_meta("s", 0))
	if bool(Pieces.def(kind).get("frame", false)):
		return "F  Choose a photo for this frame"
	match str(Pieces.def(kind).get("use", "")):
		"door":
			return "F  Close the door" if s == 1 else "F  Open the door"
		"light":
			return "F  Switch the lamp on" if s == 1 else "F  Switch the lamp off"
		"fire":
			return "F  Light the fire" if s == 1 else "F  Put the fire out"
		"jukebox":
			if s == 0:
				return "F  Play a tune"
			return "F  Turn the jukebox off" if s >= TUNES.size() else "F  Next tune"
		"zipline":
			return "F  Ride the zipline (Space lets go)"
		"garden":
			var planted := float(_target.get_meta("a", 0.0))
			if Garden.fraction(planted) >= 1.0:
				return "%s  (fully grown)" % Pieces.piece_name(kind)
			return "F  Water it  (%s)" % Garden.time_left_text(planted)
		"guestbook":
			return "F  Read and sign the guestbook"
		"portal":
			return "F  Portal to %s" % str(_target.get_meta("text", "?"))
		"instrument":
			if instruments and instruments.playing == _target:
				return "1-8  play notes    F  stop"
			return "F  Play the %s" % Pieces.piece_name(kind).to_lower()
	return ""


# ------------------------------------------------------------ lights

## Lamps only glow after dark (and fade in with dusk); fires always burn
## and flicker. Far-away lights are switched off to keep frames cheap.
func _update_lights() -> void:
	var night := clampf(1.25 - (sky.daylight if sky else 1.0) * 1.3, 0.0, 1.0)
	var cam := player.camera.global_position
	for body in get_tree().get_nodes_in_group("piece_light"):
		var b := body as Node3D
		var li := b.get_node_or_null("Light") as OmniLight3D
		if li == null:
			continue
		var kind := int(b.get_meta("kind", 0))
		var off := Pieces.is_off(kind, int(b.get_meta("s", 0)))
		var far := b.global_position.distance_squared_to(cam) > 70.0 * 70.0
		var base := float(li.get_meta("base", 1.4))
		var e := base * night
		if str(Pieces.def(kind).get("use", "")) == "fire":
			var ph := float(b.get_instance_id() % 97)
			e = base * maxf(night, 0.25) * (0.82 + 0.12 * sin(_t * 11.0 + ph) + 0.07 * sin(_t * 27.0 + ph * 2.3))
		li.visible = not off and not far and e > 0.02
		li.light_energy = e


# ------------------------------------------------------------ sounds

func _update_sounds() -> void:
	var me := player.global_position
	var music: Array = []
	var fires: Array = []
	for body in get_tree().get_nodes_in_group("piece_sound"):
		var b := body as Node3D
		var kind := int(b.get_meta("kind", 0))
		var s := int(b.get_meta("s", 0))
		var d := b.global_position.distance_to(me)
		match str(Pieces.def(kind).get("use", "")):
			"jukebox":
				if s > 0 and d < MUSIC_RANGE:
					music.append([d, b, s])
				else:
					_stop(b, "Music")
			"fire":
				if s == 0 and d < CRACKLE_RANGE:
					fires.append([d, b])
				else:
					_stop(b, "Crackle")
	music.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	fires.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	var vol := Sfx.inst.volume if Sfx.inst else 1.0
	for i in music.size():
		var b: Node3D = music[i][1]
		if i >= MAX_MUSIC:
			_stop(b, "Music")
			continue
		var tune := int(music[i][2])
		var p := b.get_node_or_null("Music") as AudioStreamPlayer3D
		if p == null or int(p.get_meta("tune", 0)) != tune:
			_stop(b, "Music")
			var stream := tune_stream(tune)
			if stream == null:
				continue   # still being made up; try again in a moment
			p = _player3d(b, "Music", stream, 6.0, MUSIC_RANGE)
			p.position = Vector3(0, 1.0, 0)
			p.set_meta("tune", tune)
		p.volume_db = linear_to_db(maxf(vol, 0.001)) - 4.0
	for i in fires.size():
		var b: Node3D = fires[i][1]
		if i >= MAX_CRACKLE:
			_stop(b, "Crackle")
			continue
		var p := b.get_node_or_null("Crackle") as AudioStreamPlayer3D
		if p == null:
			p = _player3d(b, "Crackle", crackle_stream(), 2.5, CRACKLE_RANGE)
			p.position = Vector3(0, 0.4, 0)
		p.volume_db = linear_to_db(maxf(vol, 0.001)) - 8.0


func _player3d(parent: Node3D, n: String, stream: AudioStream, unit: float, range_m: float) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.name = n
	p.stream = stream
	p.unit_size = unit
	p.max_distance = range_m
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	parent.add_child(p)
	# start somewhere in the loop so two campfires don't crackle in step
	p.play(randf() * maxf(stream.get_length() - 0.1, 0.0))
	return p


func _stop(b: Node3D, n: String) -> void:
	var p := b.get_node_or_null(n)
	if p:
		p.queue_free()


# ------------------------------------------------------------ synthesis

## One of the jukebox tunes (1-5): a steel-drum melody on a pentatonic
## scale over a bass line and a shaker, 8 bars, looping. Made from a fixed
## seed, so every player hears the same tune.
static func tune_stream(n: int) -> AudioStreamWAV:
	_lock.lock()
	var done: AudioStreamWAV = _tune_cache.get(n)
	_lock.unlock()
	if done:
		if _tune_tasks.has(n):
			WorkerThreadPool.wait_for_task_completion(_tune_tasks[n])
			_tune_tasks.erase(n)
		return done
	if not _tune_tasks.has(n):
		_tune_tasks[n] = WorkerThreadPool.add_task(_make_tune.bind(n), false, "jukebox tune")
	return null


static func _make_tune(n: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9000 + n * 131
	var bpm: float = [112.0, 96.0, 128.0, 84.0, 118.0][(n - 1) % 5]
	var root: float = [261.63, 220.0, 293.66, 196.0, 246.94][(n - 1) % 5]
	var steps := [0, 2, 4, 7, 9, 12, 14, 16]          # major pentatonic, two octaves
	var chords := [[0, 4, 7], [5, 9, 12], [7, 11, 14], [0, 4, 7]]   # I IV V I
	var beat := 60.0 / bpm
	var bars := 8
	var total := int(beat * 4.0 * bars * RATE)
	var buf := PackedFloat32Array()
	buf.resize(total)
	var pans := {}     # each pitch is synthesised once, then mixed in wherever it plays
	var basses := {}
	# melody: eighth notes, a random walk over the scale with some rests;
	# bars 5-8 repeat bars 1-4 with a different ending, like a real tune
	var phrase: Array = []
	var deg := 2
	for i in 32:
		if rng.randf() < 0.22 and i % 8 != 0:
			phrase.append(-1)
			continue
		deg = clampi(deg + rng.randi_range(-2, 2), 0, steps.size() - 1)
		phrase.append(deg)
	var notes: Array = phrase.duplicate()
	for i in 32:
		notes.append(phrase[i] if i < 24 else clampi(int(phrase[i]) if int(phrase[i]) >= 0 else 0, 0, 2))
	notes[63] = 0
	for i in notes.size():
		var dg := int(notes[i])
		if dg < 0:
			continue
		if not pans.has(dg):
			pans[dg] = _pan_note(root * pow(2.0, steps[dg] / 12.0), minf(beat * 0.9, 0.55))
		_mix(buf, int(i * beat * 0.5 * RATE), pans[dg], 0.32)
	# bass on beats 1 and 3, shaker on the off-beats
	for bar in bars:
		var chord: Array = chords[bar % 4]
		for b in 4:
			var at := int((bar * 4 + b) * beat * RATE)
			if b % 2 == 0:
				var semis: int = chord[0 if b == 0 else 2]
				if not basses.has(semis):
					basses[semis] = _bass_note(root * 0.5 * pow(2.0, semis / 12.0), minf(beat * 1.6, 1.0))
				_mix(buf, at, basses[semis], 0.3)
			_add_shaker(buf, at + int(beat * 0.5 * RATE), rng, 0.07)
	var wav := _to_wav(buf, true)
	_lock.lock()
	_tune_cache[n] = wav
	_lock.unlock()


static func _mix(buf: PackedFloat32Array, at: int, note: PackedFloat32Array, amp: float) -> void:
	for i in mini(note.size(), buf.size() - at):
		buf[at + i] += note[i] * amp


## Steel pan: a few inharmonic partials with a quick, bright decay.
static func _pan_note(f: float, secs: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(int(secs * RATE))
	for i in out.size():
		var t := float(i) / RATE
		var env := minf(t * 400.0, 1.0) * exp(-t * 5.5)
		out[i] = (sin(TAU * f * t) + 0.45 * sin(TAU * f * 2.0 * t) * exp(-t * 6.0) + 0.2 * sin(TAU * f * 2.92 * t) * exp(-t * 14.0)) * env
	return out


static func _bass_note(f: float, secs: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(int(secs * RATE))
	for i in out.size():
		var t := float(i) / RATE
		out[i] = (sin(TAU * f * t) + 0.25 * sin(TAU * f * 2.0 * t)) * minf(t * 200.0, 1.0) * exp(-t * 2.2)
	return out


static func _add_shaker(buf: PackedFloat32Array, at: int, rng: RandomNumberGenerator, amp: float) -> void:
	var n := mini(int(0.06 * RATE), buf.size() - at)
	var prev := 0.0
	for i in n:
		var t := float(i) / RATE
		var w := rng.randf_range(-1.0, 1.0)
		var hp := w - prev      # crude high-pass: hissy, not rumbly
		prev = w
		buf[at + i] += hp * exp(-t * 70.0) * amp


## A campfire: soft low roar with random pops, 3 seconds, looping.
static func crackle_stream() -> AudioStreamWAV:
	if _crackle:
		return _crackle
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var buf := PackedFloat32Array()
	buf.resize(RATE * 3)
	var lp := 0.0
	for i in buf.size():
		lp += (rng.randf_range(-1.0, 1.0) - lp) * 0.04
		buf[i] = lp * 0.5
	for k in 46:
		var at := rng.randi_range(0, buf.size() - 400)
		var a := rng.randf_range(0.15, 0.55)
		var pop_len := rng.randi_range(40, 260)
		for i in pop_len:
			buf[at + i] += rng.randf_range(-1.0, 1.0) * a * exp(-float(i) / (pop_len * 0.25))
	_crackle = _to_wav(buf, true)
	return _crackle


static func _to_wav(buf: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var peak := 0.001
	for v in buf:
		peak = maxf(peak, absf(v))
	var g := 0.9 / peak
	var data := PackedByteArray()
	data.resize(buf.size() * 2)
	for i in buf.size():
		data.encode_s16(i * 2, int(clampf(buf[i] * g, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_end = buf.size()
	return w


## The server's answer to watering: "grow" (it worked; for everyone nearby)
## or "grown" (just for you: fully grown, or watered too recently).
func on_grow(msg: Dictionary) -> void:
	Garden.sync(float(msg.get("now", 0)))
	var planted := float(msg.get("a", 0))
	match str(msg.get("t", "")):
		"grow":
			if int(msg.get("by", 0)) != my_id:
				return
			ui.toast("Watered! It's " + Garden.time_left_text(planted) + ".")
			Sfx.play("splash", -8.0, 1.3)
		"grown":
			if bool(msg.get("full", false)):
				ui.toast("This one's fully grown.")
			else:
				var mins := ceili(float(msg.get("wait", 0)) / 60.0)
				ui.toast("Already watered. It can have more in %d min (%s)." % [mins, Garden.time_left_text(planted)])
