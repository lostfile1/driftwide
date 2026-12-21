class_name Fishing
extends Node
## Fishing: stand at the water's edge (on land, a dock, or wading in the
## shallows), look out over the water and press F to cast. Wait for a bite: when the bobber
## ducks under, press F again quickly to reel it in. Catches are the same
## fish as the collection journal's (with the far-out ones only far out),
## and new ones go into your journal. Moving, jumping or swimming packs up.
##
## The rod and bobber are drawn by the avatar (avatar.gd), so everyone sees
## you fishing; this only runs your own cast.

enum State { NONE, CAST, WAIT, BITE }

const CAST_TIME := 0.7
const BITE_WINDOW := 1.4
const MIN_DEPTH := 0.3          # water at least this deep where the bobber lands
const NEAREST := 2              # metres in front of you to start looking for water...
const FARTHEST := 21            # ...and how far (the server allows a bobber up to 22 m away)

var world: World
var player: LocalPlayer
var net: NetClient
var ui: GameUI
var wildlife: Wildlife
var state: int = State.NONE
var _shown: Node3D = null       # the fish you just caught, held up for a moment
var _shown_t := 0.0

var _spot = null                # Vector3: water in front of you, if any (refreshed by can_cast)
var _bob := Vector3.ZERO        # where the bobber lands (scene space)
var _from := Vector3.ZERO
var _t := 0.0
var _wait := 0.0


## Is there water in front of you to cast into? (Also remembers where.)
func can_cast() -> bool:
	_spot = null
	if player == null or player.seat != null or player.swimming or player.flying or not player.is_on_floor():
		return false
	var fwd := -player.camera.global_basis.z
	fwd.y = 0
	if fwd.length() < 0.1:
		return false
	fwd = fwd.normalized()
	var here := player.global_position
	# the nearest water deep enough, straight ahead (beaches shelve gently,
	# so it can be a good way out)
	for i in range(NEAREST, FARTHEST + 1):
		var p := here + fwd * float(i)
		var cl := world.local_to_chunk(world.to_local(p))
		var c: Vector2i = cl[0]
		var lp: Vector3 = cl[1]
		if world.ground_height(c, lp.x, lp.z) < TerrainGen.SEA - MIN_DEPTH:
			_spot = Vector3(p.x, TerrainGen.SEA + 0.02, p.z)
			return true
	return false


## What F does right now, for the hint under the crosshair.
func hint() -> String:
	match state:
		State.WAIT:
			return "Waiting for a bite...   F  Reel in"
		State.BITE:
			return "F  Reel in now!"
	return ""


## F: cast, reel in early, or land the fish.
func press() -> void:
	match state:
		State.NONE:
			if can_cast():
				_cast()
		State.WAIT:
			ui.toast("Nothing on the line yet.")
			_stop()
		State.BITE:
			_land()


func _cast() -> void:
	state = State.CAST
	player.fishing = true
	player.emote = -1
	_t = 0.0
	_from = player.avatar.rod_tip()
	_bob = _spot
	player.avatar.fish_target = _from
	Sfx.play("snap", -8.0, 0.55)      # the whip of the cast


func _stop() -> void:
	state = State.NONE
	if player:
		player.fishing = false
		player.avatar.fish_target = null


func _process(delta: float) -> void:
	_hold_up(delta)
	if state == State.NONE or player == null:
		return
	if not player.fishing:
		_stop()           # you moved, jumped or went for a swim
		return
	_t += delta
	match state:
		State.CAST:
			# an arc out over the water
			var f := clampf(_t / CAST_TIME, 0.0, 1.0)
			var p := _from.lerp(_bob, f)
			p.y += sin(f * PI) * 2.0
			player.avatar.fish_target = p
			if f >= 1.0:
				Sfx.play("splash", -14.0, 1.6)
				state = State.WAIT
				_wait = randf_range(4.0, 12.0)
				_t = 0.0
		State.WAIT:
			player.avatar.fish_target = _bob
			# a nibble or two before the real bite
			if absf(_wait - _t - 1.5) < 0.05 and randf() < 0.5:
				player.avatar.fish_target = _bob - Vector3(0, 0.05, 0)
			if _t >= _wait:
				state = State.BITE
				_t = 0.0
				Sfx.play("splash", -8.0, 2.2)
		State.BITE:
			# the bobber ducks under and jerks about
			player.avatar.fish_target = _bob - Vector3(0, 0.14 + sin(_t * 30.0) * 0.04, 0)
			if _t >= BITE_WINDOW:
				ui.toast("It got away...")
				state = State.WAIT
				_wait = randf_range(4.0, 10.0)
				_t = 0.0


## Which fish took the bait: the journal's fish, by how common they are,
## with the far-out species only far from the middle of the world.
func _land() -> void:
	var cl := world.local_to_chunk(world.to_local(_bob))
	var c: Vector2i = cl[0]
	var lp: Vector3 = cl[1]
	var from_middle := Vector2(float(c.x) * 32.0 + lp.x, float(c.y) * 32.0 + lp.z).length()
	var options: Array = []
	var total := 0.0
	for sp in Wildlife.SPECIES:
		if sp["cat"] == "fish" and from_middle >= float(sp.get("min", 0.0)):
			options.append(sp)
			total += float(sp["w"])
	var r := randf() * total
	var chosen: Dictionary = options[0]
	for sp in options:
		r -= float(sp["w"])
		if r <= 0.0:
			chosen = sp
			break
	Sfx.play("splash", -6.0, 1.2)
	net.send({"t": "catch", "text": chosen["id"], "c": [c.x, c.y],
		"p": [snappedf(lp.x, 0.01), snappedf(lp.y, 0.01), snappedf(lp.z, 0.01)]})
	_stop()


## The server's answer to a catch.
func on_caught(msg: Dictionary) -> void:
	var sp := Wildlife.info(str(msg.get("sp", "")))
	var name_ := str(sp.get("name", "a fish"))
	if bool(msg.get("new", false)):
		ui.toast("You caught a %s! New in your journal (%d of %d)" % [name_, int(msg.get("n", 0)), int(msg.get("of", 0))])
	else:
		ui.toast("You caught a %s  (%d so far), and let it go." % [name_, int(msg.get("count", 1))])
	_show_catch(sp)


## Hold the fish up over your head for a couple of seconds, wriggling.
func _show_catch(sp: Dictionary) -> void:
	if wildlife == null or player == null or sp.is_empty():
		return
	if _shown and is_instance_valid(_shown):
		_shown.queue_free()
	_shown = wildlife.make_display(sp)
	_shown.top_level = true
	player.add_child(_shown)
	_shown_t = 2.4


func _hold_up(delta: float) -> void:
	if _shown == null or not is_instance_valid(_shown):
		return
	_shown_t -= delta
	if _shown_t <= 0.0 or player == null:
		_shown.queue_free()
		_shown = null
		return
	var at := player.avatar.hand_position() + Vector3(0, 0.45, 0)
	_shown.global_position = at
	_shown.rotation = Vector3(0, player.avatar.global_rotation.y + PI * 0.5, sin(_shown_t * 14.0) * 0.35)
	_shown.scale = Vector3.ONE * clampf((2.4 - _shown_t) * 6.0, 0.2, 1.0) * clampf(_shown_t * 4.0, 0.0, 1.0)
