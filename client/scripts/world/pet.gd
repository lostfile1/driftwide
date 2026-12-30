class_name Pet
extends Node3D
## A critter that follows a player around (/pet). Birds flutter beside your
## head and perch on your shoulder when you stand still; a hermit crab or sea
## turtle trundles along behind. Every game animates the pets it sees, so
## there's nothing to send but which pet it is.

var follow: Node3D            # the player (local or remote) it belongs to
var avatar: Avatar            # their avatar, for which way they face
var world: World
var sp := ""
var _bird := false
var _model: Node3D
var _still := 0.0             # how long the owner has stood still
var _last := Vector3.ZERO
var _t := 0.0


static func make(species: String, wildlife: Wildlife, who: Node3D, av: Avatar, w: World) -> Pet:
	var spec := {}
	for s in Wildlife.SPECIES:
		if str(s["id"]) == species:
			spec = s
	if spec.is_empty() or wildlife == null:
		return null
	var p := Pet.new()
	p.sp = species
	p.follow = who
	p.avatar = av
	p.world = w
	p._bird = str(spec["cat"]) == "bird"
	p._model = wildlife.make_display(spec)
	p.add_child(p._model)
	p.top_level = true
	p.name = "Pet"
	return p


func _ready() -> void:
	if follow:
		global_position = follow.global_position + Vector3(0.8, 0.3, 0.8)
		_last = follow.global_position


func _process(delta: float) -> void:
	if follow == null or not is_instance_valid(follow):
		queue_free()
		return
	_t += delta
	var at := follow.global_position
	var moved := (at - _last).length() / maxf(delta, 0.001)
	_last = at
	_still = _still + delta if moved < 0.3 else 0.0
	var av = follow.get("avatar")   # (a custom model can replace it)
	var yaw := (av as Node3D).rotation.y if av != null and is_instance_valid(av) else 0.0
	var basis_y := Basis(Vector3.UP, yaw)
	var target: Vector3
	if _bird:
		if _still > 3.0:
			target = at + basis_y * Vector3(0.24, 1.52, 0.02)    # on your shoulder
		else:
			target = at + basis_y * Vector3(0.75, 1.9 + sin(_t * 2.2) * 0.15, 0.55)
	else:
		target = at + basis_y * Vector3(0.6, 0.0, 1.1)            # just behind you
		if world:
			# stay on the ground when you're flying or gliding
			var cl := world.local_to_chunk(world.to_local(target))
			var lp: Vector3 = cl[1]
			var ground := maxf(world.ground_height(cl[0], lp.x, lp.z), TerrainGen.SEA - 0.4)
			if at.y - ground > 1.5:
				target.y = ground
	var d := target.distance_to(global_position)
	if d > 30.0:
		global_position = target   # fell behind (a teleport): catch up
	else:
		var speed := clampf(d * 3.0, 0.0, 16.0)
		var step := global_position.move_toward(target, speed * delta) - global_position
		global_position += step
		var flat := Vector3(step.x, 0, step.z)
		if flat.length() > 0.004:
			rotation.y = lerp_angle(rotation.y, atan2(-flat.x, -flat.z), clampf(delta * 8.0, 0.0, 1.0))
		elif _bird and _still > 3.0:
			rotation.y = lerp_angle(rotation.y, yaw, clampf(delta * 4.0, 0.0, 1.0))
	_animate(d)


func _animate(d: float) -> void:
	if _model == null:
		return
	if _bird:
		var perched := _still > 3.0 and d < 0.2
		var flap := 0.0 if perched else sin(_t * (18.0 if sp == "hummingbird" else 8.0)) * 0.6
		var wl := _model.get_node_or_null("WingL") as Node3D
		var wr := _model.get_node_or_null("WingR") as Node3D
		if wl and wr:
			wl.rotation.z = -flap - (0.0 if not perched else 0.4)
			wr.rotation.z = flap + (0.0 if not perched else 0.4)
	else:
		# a little waddle while it's catching up
		var walking := d > 0.15
		_model.position.y = absf(sin(_t * 12.0)) * 0.03 if walking else 0.0
		_model.rotation.z = sin(_t * 12.0) * 0.08 if walking else 0.0
