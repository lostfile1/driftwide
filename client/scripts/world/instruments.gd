class_name Instruments
extends Node
## Steel Drum, Ukulele and Bongos. Press F at one to start playing; the
## number keys 1-8 play its notes (a pentatonic scale, so anything you play
## sounds right), and everyone nearby hears them through the server. Walking
## away, F or Esc stops. Also: the rush of waterfalls and fountains.
##
## All the sounds are made up here when the game starts (in the background),
## like the jukebox tunes.

const RATE := 16000
const HEAR := 48.0
const KEYS := 8
const SCALE := [60, 62, 64, 67, 69, 72, 74, 76]   # C major pentatonic, C4 to E5
const WATER_RANGE := 18.0
const MAX_WATER := 3

var world: World
var player: LocalPlayer
var net: NetClient
var ui: GameUI
var playing: Node3D = null      # the instrument piece you're at

static var _notes := {}         # "steel" | "uke" | "bongo" -> Array[AudioStreamWAV]
static var _water: AudioStreamWAV
static var _task := -1
var _pool: Array = []           # AudioStreamPlayer3D, reused
var _sound_t := 0.0


func _ready() -> void:
	if _task < 0 and _notes.is_empty():
		_task = WorkerThreadPool.add_task(_make_all, false, "make instrument sounds")


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


static func _make_all() -> void:
	var made := {"steel": [], "uke": [], "bongo": []}
	for i in KEYS:
		var f := 440.0 * pow(2.0, (float(SCALE[i]) - 69.0) / 12.0)
		made["steel"].append(_wav(_steel(f)))
		made["uke"].append(_wav(_uke(f, i)))
		made["bongo"].append(_wav(_bongo(i)))
	_water = _wav(_rush(), true)
	_notes = made


static func ready_now() -> bool:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	return not _notes.is_empty()


# ------------------------------------------------------------ the sounds

## A steel pan: a few slightly stretched partials, a bright ping, a long ring.
static func _steel(f: float) -> PackedFloat32Array:
	var n := int(RATE * 1.3)
	var buf := PackedFloat32Array()
	buf.resize(n)
	for i in n:
		var t := float(i) / RATE
		var env := minf(1.0, t * 300.0) * exp(-t * 3.2)
		var v := sin(TAU * f * t) + 0.5 * sin(TAU * f * 2.01 * t) * exp(-t * 2.0) + 0.22 * sin(TAU * f * 3.03 * t) * exp(-t * 5.0)
		v += 0.35 * sin(TAU * f * 4.2 * t) * exp(-t * 30.0)
		buf[i] = v * env * (1.0 + 0.06 * sin(TAU * 5.5 * t))
	return buf


## A plucked string (Karplus-Strong): noise in a delay line, softened each pass.
static func _uke(f: float, salt: int) -> PackedFloat32Array:
	var n := int(RATE * 1.1)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var period := maxi(2, int(round(RATE / f)))
	var line := PackedFloat32Array()
	line.resize(period)
	var rng := RandomNumberGenerator.new()
	rng.seed = 900 + salt
	var lp := 0.0
	for k in period:
		lp += (rng.randf_range(-1.0, 1.0) - lp) * 0.6
		line[k] = lp
	var at := 0
	for i in n:
		var nx := (at + 1) % period
		var v := line[at]
		line[at] = (v + line[nx]) * 0.4985
		at = nx
		buf[i] = v * minf(1.0, float(i) / 40.0)
	return buf


## A hand drum: a thump that drops in pitch, with a slap of noise on top.
static func _bongo(i: int) -> PackedFloat32Array:
	var high := i % 2 == 1
	var f0 := (210.0 if not high else 330.0) * (1.0 + 0.09 * floorf(i / 2.0))
	var slap := 0.25 + 0.12 * float(i % 3)
	var n := int(RATE * 0.45)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 77 + i
	var phase := 0.0
	var hp := 0.0
	for k in n:
		var t := float(k) / RATE
		var f := f0 * (1.0 + 0.55 * exp(-t * 45.0))
		phase += TAU * f / RATE
		var noise := rng.randf_range(-1.0, 1.0)
		hp = noise - hp * 0.3
		buf[k] = sin(phase) * exp(-t * (11.0 if not high else 16.0)) + hp * slap * exp(-t * 90.0)
	return buf


## Falling water: rumbling noise that swells and fades, looping.
static func _rush() -> PackedFloat32Array:
	var n := RATE * 3
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5150
	var lp1 := 0.0
	var lp2 := 0.0
	for i in n:
		var w := rng.randf_range(-1.0, 1.0)
		lp1 += (w - lp1) * 0.35
		lp2 += (w - lp2) * 0.05
		var t := float(i) / n
		buf[i] = (lp1 - lp2 * 0.6) * (0.8 + 0.2 * sin(TAU * 3.0 * t) * sin(TAU * 5.0 * t))
	# fade the ends into each other so the loop doesn't click
	var x := 600
	for i in x:
		var a := float(i) / x
		buf[i] = buf[i] * a + buf[n - x + i] * (1.0 - a)
	return buf


static func _wav(buf: PackedFloat32Array, loop: bool = false) -> AudioStreamWAV:
	var peak := 0.001
	for v in buf:
		peak = maxf(peak, absf(v))
	var g := 0.85 / peak
	var data := PackedByteArray()
	data.resize(buf.size() * 2)
	for i in buf.size():
		data.encode_s16(i * 2, int(clampf(buf[i] * g, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.data = data
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_end = buf.size()
	return w


# ------------------------------------------------------------ playing

static func kind_of(piece: Node3D) -> String:
	return str(Pieces.def(int(piece.get_meta("kind", 0))).get("instrument", ""))


func start(piece: Node3D) -> void:
	playing = piece
	player.music_mode = true
	player.emote = -1
	ui.toast("Playing the %s: keys 1-8 play notes. Walk away, F or Esc to stop." % Pieces.piece_name(int(piece.get_meta("kind", 0))).to_lower())


func stop() -> void:
	if playing == null:
		return
	playing = null
	player.music_mode = false


## A number key while playing: sound it here, and tell everyone nearby.
func press(n: int) -> void:
	if playing == null or not is_instance_valid(playing) or n < 0 or n >= KEYS:
		return
	_sound(playing, kind_of(playing), n)
	player.avatar.strike()
	var c: Vector2i = playing.get_meta("chunk")
	net.send({"t": "note", "c": [c.x, c.y], "id": int(playing.get_meta("piece_id")), "n": n})


## Someone else played a note: {by, c, id, n}
func on_note(msg: Dictionary) -> void:
	var cc: Array = msg.get("c", [0, 0])
	var c := Vector2i(int(cc[0]), int(cc[1]))
	if not world.chunks.has(c):
		return
	var nodes: Dictionary = world.chunks[c].piece_nodes
	var id := int(msg.get("id", 0))
	if not nodes.has(id):
		return
	var piece: Node3D = nodes[id]
	_sound(piece, kind_of(piece), int(msg.get("n", 0)))
	var by = main_players().get(int(msg.get("by", 0)))
	if by != null and is_instance_valid(by):
		(by as RemotePlayer).avatar.strike()


## Set by main: id -> RemotePlayer
var players_ref: Callable
func main_players() -> Dictionary:
	return players_ref.call() if players_ref.is_valid() else {}


func _sound(piece: Node3D, kind: String, n: int) -> void:
	if not ready_now() or not _notes.has(kind):
		return
	var list: Array = _notes[kind]
	var p: AudioStreamPlayer3D = null
	for q in _pool:
		if not (q as AudioStreamPlayer3D).playing:
			p = q
			break
	if p == null:
		if _pool.size() >= 16:
			p = _pool[0]
			_pool.remove_at(0)
			_pool.append(p)
		else:
			p = AudioStreamPlayer3D.new()
			p.unit_size = 5.0
			p.max_distance = HEAR
			p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
			add_child(p)
			_pool.append(p)
	p.stream = list[clampi(n, 0, list.size() - 1)]
	p.global_position = piece.global_position + Vector3(0, 0.9, 0)
	var vol := Sfx.inst.volume if Sfx.inst else 1.0
	p.volume_db = linear_to_db(maxf(vol, 0.001)) - 2.0
	p.play()


func _process(delta: float) -> void:
	if playing != null:
		var gone := not is_instance_valid(playing) or not playing.is_inside_tree()
		var moved := Input.get_vector("move_left", "move_right", "move_forward", "move_back").length() > 0.2
		if gone or moved or player.swimming or player.flying or \
				playing.global_position.distance_to(player.global_position) > 3.5:
			stop()
	_sound_t -= delta
	if _sound_t <= 0.0:
		_sound_t = 0.5
		_water_sounds()


## The nearest few waterfalls and fountains rush.
func _water_sounds() -> void:
	if player == null or not ready_now():
		return
	var me := player.global_position
	var near: Array = []
	for n in get_tree().get_nodes_in_group("piece_water_sound"):
		var b := n as Node3D
		var d := b.global_position.distance_to(me)
		if d < WATER_RANGE:
			near.append([d, b])
		else:
			var old := b.get_node_or_null("Rush")
			if old:
				old.queue_free()
	near.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	var vol := Sfx.inst.volume if Sfx.inst else 1.0
	for i in near.size():
		var b: Node3D = near[i][1]
		var p := b.get_node_or_null("Rush") as AudioStreamPlayer3D
		if i >= MAX_WATER:
			if p:
				p.queue_free()
			continue
		if p == null:
			p = AudioStreamPlayer3D.new()
			p.name = "Rush"
			p.stream = _water
			p.unit_size = 3.0
			p.max_distance = WATER_RANGE
			p.position = Vector3(0, 0.6, 0)
			b.add_child(p)
			p.play(randf() * 2.5)
		p.volume_db = linear_to_db(maxf(vol, 0.001)) - 10.0
