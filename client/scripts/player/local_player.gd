class_name LocalPlayer
extends CharacterBody3D
## The player you control: walking, swimming, third-person camera, emotes,
## and the "swim at your own risk" stamina in Uncharted Waters.

signal blackout
signal entered_uncharted(is_uncharted: bool)

const WALK := 5.0
const RUN := 9.5
const SWIM := 3.6
const JUMP := 7.0
const GRAVITY := 20.0
const SWIM_LINE := -1.0        # scene y where the player starts swimming
const UNCHARTED_STAMINA_SECS := 75.0
const SWIM_EXIT := 0.6        # must rise this far above SWIM_LINE to stop swimming (hysteresis)
const FLY := 12.0
const FLY_FAST := 22.0          # stays under the server's speed check
const DOUBLE_TAP := 0.3

var world: World
var net: NetClient
var avatar: Avatar
var input_enabled := true
var swimming := false
var swim_line := SWIM_LINE     # this frame's: the sea's, or higher in a pool (water pieces)
var flying := false
var allow_flight := true
var mouse_sens := 0.004
var invert_y := false
var _last_jump := -10.0
var stamina := 1.0
var in_uncharted := false
var emote := -1
var fishing := false             # set by the fishing controller; moving stops it
var face_choice := 0             # an expression picked with 4 / 5 / 6
var _face_left := 0.0            # ...for this many more seconds
var anim: int = Avatar.Anim.IDLE

var cam_yaw: Node3D
var cam_pitch: Node3D
var arm: SpringArm3D
var camera: Camera3D
var first_person := true   # players start in first person; V switches
var _send_t := 0.0
var _blackout_sent := false
var _zoom := 4.5
var _stride := 0.0             # metres walked since the last footstep
var _bob := 0.0                # walking bob phase
var _fall_speed := 0.0         # downward speed just before touching down
var _was_on_floor := true
var _was_swimming := false
var _move_x := 0.0             # sideways input, for the flight tilt
var seat: Node3D = null        # the piece you're sitting on (bench, chair, hammock...)
var seat_offset := Vector3.ZERO  # where on it, in the piece's own space
const SIT_DROP := 0.42         # body origin sits this far below the seat surface

# Gliding: hold jump while falling (with some air under you) to open the glider
const GLIDE := 10.0            # forward speed (m/s); stays under the server's walking limit
const GLIDE_FAST := 12.5
const GLIDE_SINK := 2.0        # metres per second it sinks
var gliding := false
var music_mode := false        # at an instrument: number keys play notes, not emotes or faces

# Ziplines: press F at a Zipline Post to ride to its partner post
const ZIP_HANG := 2.05         # feet hang this far below the cable
var zipping := false
var _zip := {}                 # a, b (cable ends, scene space), sag, len, t


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.8
	cs.shape = cap
	cs.position.y = 0.9
	add_child(cs)
	floor_snap_length = 0.4
	floor_max_angle = deg_to_rad(50)

	avatar = Avatar.new()
	add_child(avatar)

	cam_yaw = Node3D.new()
	cam_yaw.position.y = 1.6
	add_child(cam_yaw)
	cam_pitch = Node3D.new()
	cam_pitch.rotation.x = -0.25
	cam_yaw.add_child(cam_pitch)
	arm = SpringArm3D.new()
	arm.spring_length = _zoom
	arm.margin = 0.3
	arm.add_excluded_object(get_rid())
	cam_pitch.add_child(arm)
	camera = Camera3D.new()
	camera.fov = 65
	camera.far = 400
	camera.near = 0.1
	arm.add_child(camera)
	camera.current = true
	arm.spring_length = 0.0 if first_person else _zoom
	avatar.visible = not first_person


func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		cam_yaw.rotation.y -= mm.relative.x * mouse_sens
		var dy := mm.relative.y * mouse_sens * (-1.0 if invert_y else 1.0)
		cam_pitch.rotation.x = clampf(cam_pitch.rotation.x - dy, -1.5, 1.4)
	elif event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom = maxf(1.5, _zoom - 0.5)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom = minf(12.0, _zoom + 0.5)
	elif event.is_action_pressed("camera_toggle"):
		first_person = not first_person
		avatar.visible = not first_person
	elif music_mode and event is InputEventKey:
		pass   # the instrument has the number keys (see Instruments)
	elif event.is_action_pressed("emote_wave"):
		emote = Avatar.Anim.WAVE
	elif event.is_action_pressed("emote_dance"):
		emote = Avatar.Anim.DANCE
	elif event.is_action_pressed("emote_sit"):
		emote = Avatar.Anim.SIT
	elif event.is_action_pressed("face_happy"):
		_pick_face(Avatar.Face.HAPPY)
	elif event.is_action_pressed("face_angry"):
		_pick_face(Avatar.Face.ANGRY)
	elif event.is_action_pressed("face_surprised"):
		_pick_face(Avatar.Face.SURPRISED)


## Pull a face for a few seconds (press the same key again to stop).
func _pick_face(f: int) -> void:
	if face_choice == f and _face_left > 0.0:
		_face_left = 0.0
	else:
		face_choice = f
		_face_left = 6.0


## Sounds of moving: footsteps that match the ground, landings, splashes
## and the wind when flying.
func _feel(delta: float, running: bool) -> void:
	var on_floor := is_on_floor()
	var hspeed := Vector2(velocity.x, velocity.z).length()
	if on_floor and not _was_on_floor and not swimming and _fall_speed > 7.0:
		Sfx.play("land", linear_to_db(clampf(_fall_speed / 18.0, 0.3, 1.0)))
		_stride = 0.0
	if swimming and not _was_swimming:
		Sfx.play("splash", -2.0 if _fall_speed > 6.0 else -10.0, 1.1 if _fall_speed < 6.0 else 0.9)
	if on_floor and not swimming and not flying and hspeed > 1.0:
		_stride += hspeed * delta
		var every := 2.7 if running else 1.9
		if _stride >= every:
			_stride = 0.0
			Sfx.play(_step_sound(), -8.0 if running else -11.0)
	elif not on_floor:
		_stride = 1.0   # first step lands soon after touching down
	Sfx.wind(clampf(velocity.length() / FLY_FAST, 0.0, 1.0) if flying else 0.0)
	_was_on_floor = on_floor
	_was_swimming = swimming
	if on_floor:
		_fall_speed = 0.0


## What you're standing on: a built piece (wood), sand, grass or rock.
func _step_sound() -> String:
	for i in get_slide_collision_count():
		var col := get_slide_collision(i)
		if col.get_normal().y > 0.6:
			var who := col.get_collider()
			if who is Node and (who as Node).has_meta("piece_id"):
				return "step_wood"
	var cl := current_chunk()
	var lp: Vector3 = cl[1]
	var h := world.ground_height(cl[0], lp.x, lp.z)
	if h < 1.6:
		return "step_sand"
	if h > 24.0:
		return "step_stone"
	return "step_grass"


## Camera feel: smooth zoom, a little walking bob in first person, and a
## gentle bank into turns while flying.
func _process(delta: float) -> void:
	if arm == null:
		return
	var want_len := 0.0 if first_person else _zoom
	arm.spring_length = lerpf(arm.spring_length, want_len, clampf(delta * 10.0, 0.0, 1.0))
	# (the spring arm places the camera itself every frame, so the bob moves
	# the camera's mount and the bank rolls the arm)
	var hspeed := Vector2(velocity.x, velocity.z).length()
	var bob_y := 0.0
	if first_person and is_on_floor() and not swimming and not flying and hspeed > 1.0:
		_bob += delta * hspeed * 1.6
		bob_y = sin(_bob * 2.0) * 0.035
	cam_yaw.position.y = lerpf(cam_yaw.position.y, 1.6 + bob_y, clampf(delta * 12.0, 0.0, 1.0))
	var roll := -_move_x * 0.08 if flying else 0.0
	arm.rotation.z = lerpf(arm.rotation.z, roll, clampf(delta * 4.0, 0.0, 1.0))


func current_chunk() -> Array:
	return world.local_to_chunk(position)


func teleport(c: Vector2i, p: Vector3) -> void:
	# land on the ground: when no height was given (-9999), and when the
	# height given (say "/goto 50000 0 0") would put you inside a hill
	var ground := world.ground_height(c, p.x, p.z)
	var y := p.y
	if y < -9000.0:
		y = maxf(ground, TerrainGen.SEA) + 1.5
	elif y < ground + 0.1:
		y = ground + 1.5
	var d: Vector2i = c - world.origin
	if maxi(absi(d.x), absi(d.y)) > 6:
		world.recenter(c)
	position = world.chunk_to_local(c, Vector3(p.x, y, p.z))
	velocity = Vector3.ZERO
	stamina = 1.0
	_blackout_sent = false
	seat = null
	zipping = false
	gliding = false


## Sit down on a seat piece (press F next to it). Moving or jumping stands up.
func sit_on(node: Node3D, local: Vector3) -> void:
	seat = node
	seat_offset = local
	flying = false
	emote = -1
	velocity = Vector3.ZERO


func stand_up() -> void:
	if seat != null and is_instance_valid(seat) and seat.is_inside_tree():
		var front: Vector3 = seat.global_transform * (seat_offset + Vector3(0, 0, -0.75))
		global_position = Vector3(front.x, seat.global_position.y + 0.05, front.z)
	seat = null
	velocity = Vector3.ZERO


func _physics_process(delta: float) -> void:
	if world == null or world.gen == null:
		return
	var cl := current_chunk()
	var here: Vector2i = cl[0]
	if not world.has_chunk(here):
		velocity = Vector3.ZERO   # wait for the ground to load
		return

	var unc := world.is_uncharted(here)
	if unc != in_uncharted:
		in_uncharted = unc
		entered_uncharted.emit(unc)

	if zipping:
		_ride_zip(delta)
		return

	if seat != null:
		if not is_instance_valid(seat) or not seat.is_inside_tree():
			seat = null   # the seat was removed under you
		elif input_enabled and (Input.get_vector("move_left", "move_right", "move_forward", "move_back").length() > 0.2 \
				or Input.is_action_just_pressed("jump")):
			stand_up()
		else:
			global_position = seat.global_transform * seat_offset - Vector3(0, SIT_DROP, 0)
			velocity = Vector3.ZERO
			avatar.rotation.y = seat.global_rotation.y
			anim = Avatar.Anim.SIT
			avatar.set_anim(anim)
			_update_face(delta)
			_send_state(delta)
			return

	# Swimming uses hysteresis: buoyancy holds you just above SWIM_LINE, so a
	# plain "below the line?" test flipped every few frames (the old jitter).
	var pool := _pool_surface()
	swim_line = maxf(SWIM_LINE, pool - 1.0)
	if position.y < swim_line:
		swimming = true
		flying = false
		gliding = false
	elif position.y > swim_line + SWIM_EXIT or (is_on_floor() and position.y > swim_line - 0.4):
		swimming = false

	# Double-tap jump toggles flight (if this server allows it)
	if input_enabled and Input.is_action_just_pressed("jump") and not swimming:
		var now := Time.get_ticks_msec() / 1000.0
		if now - _last_jump < DOUBLE_TAP and allow_flight:
			flying = not flying
			velocity.y = 0.0
			_last_jump = -10.0
		else:
			_last_jump = now
	if not allow_flight:
		flying = false
	_update_glide()

	var dir := Vector3.ZERO
	_move_x = 0.0
	if input_enabled:
		var iv := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
		_move_x = iv.x
		dir = (cam_yaw.global_basis * Vector3(iv.x, 0, iv.y))
		dir.y = 0
		dir = dir.normalized() * iv.length()
	var running := input_enabled and Input.is_action_pressed("sprint")
	var speed := SWIM if swimming else (RUN if running else WALK)
	if swimming and running:
		speed *= 1.4
	if flying:
		speed = FLY_FAST if running else FLY

	if gliding:
		# always flying forward where you look; W speeds up, S flares, Ctrl dives
		var fwd := -cam_yaw.global_basis.z
		fwd.y = 0
		fwd = fwd.normalized()
		var side := cam_yaw.global_basis.x
		side.y = 0
		var iv2 := Input.get_vector("move_left", "move_right", "move_forward", "move_back") if input_enabled else Vector2.ZERO
		var gs := GLIDE - iv2.y * 2.5
		var sink := GLIDE_SINK + maxf(0.0, iv2.y) * 1.2
		if input_enabled and Input.is_action_pressed("dive"):
			gs = GLIDE_FAST
			sink = 5.5
		var want := fwd * minf(gs, GLIDE_FAST) + side.normalized() * iv2.x * 2.5
		velocity.x = lerpf(velocity.x, want.x, clampf(delta * 2.5, 0.0, 1.0))
		velocity.z = lerpf(velocity.z, want.z, clampf(delta * 2.5, 0.0, 1.0))
		velocity.y = lerpf(velocity.y, -sink, clampf(delta * 3.0, 0.0, 1.0))
		dir = Vector3(velocity.x, 0, velocity.z).normalized()
	else:
		velocity.x = lerpf(velocity.x, dir.x * speed, clampf(delta * 10.0, 0.0, 1.0))
		velocity.z = lerpf(velocity.z, dir.z * speed, clampf(delta * 10.0, 0.0, 1.0))
	if gliding:
		pass
	elif flying:
		var vy := 0.0
		if input_enabled and Input.is_action_pressed("jump"):
			vy = speed * 0.7
		elif input_enabled and Input.is_action_pressed("dive"):
			vy = -speed * 0.7
		velocity.y = lerpf(velocity.y, vy, clampf(delta * 8.0, 0.0, 1.0))
	elif swimming:
		var want_y := (swim_line + 0.15 - position.y) * 3.0
		if input_enabled and Input.is_action_pressed("jump"):
			want_y = 3.0
		elif input_enabled and Input.is_action_pressed("dive"):
			want_y = -3.0
		velocity.y = lerpf(velocity.y, want_y, clampf(delta * 4.0, 0.0, 1.0))
	else:
		if not is_on_floor():
			velocity.y -= GRAVITY * delta
		elif input_enabled and Input.is_action_just_pressed("jump"):
			velocity.y = JUMP
	if not is_on_floor():
		_fall_speed = maxf(0.0, -velocity.y)
	move_and_slide()
	_feel(delta, running)
	# touching down ends flight
	if flying and is_on_floor() and velocity.y <= 0.05 and not (input_enabled and Input.is_action_pressed("jump")):
		flying = false

	if dir.length() > 0.1:
		avatar.rotation.y = lerp_angle(avatar.rotation.y, atan2(-dir.x, -dir.z), clampf(delta * 12.0, 0.0, 1.0))
		emote = -1
		fishing = false

	# Swim at your own risk: Uncharted Waters drain stamina
	if unc:
		stamina = maxf(0.0, stamina - delta / UNCHARTED_STAMINA_SECS * (1.6 if running else 1.0))
		if stamina <= 0.0 and not _blackout_sent:
			_blackout_sent = true
			blackout.emit()
	else:
		stamina = minf(1.0, stamina + delta / 8.0)

	if gliding:
		anim = Avatar.Anim.GLIDE
	elif music_mode:
		anim = Avatar.Anim.PLAY
	elif flying:
		anim = Avatar.Anim.FLY
	elif swimming:
		anim = Avatar.Anim.SWIM if dir.length() > 0.1 else Avatar.Anim.TREAD
	elif not is_on_floor():
		anim = Avatar.Anim.JUMP
	elif dir.length() > 0.1:
		anim = Avatar.Anim.RUN if running else Avatar.Anim.WALK
	elif fishing:
		anim = Avatar.Anim.FISH
	elif emote >= 0:
		anim = emote
	else:
		anim = Avatar.Anim.IDLE
	if not is_on_floor() or swimming or flying:
		fishing = false
	avatar.set_anim(anim)
	_update_face(delta)
	_send_state(delta)


## Your expression: one you picked (4 / 5 / 6), or happy while waving or
## dancing, else your normal face.
func _update_face(delta: float) -> void:
	_face_left = maxf(0.0, _face_left - delta)
	var f: int = Avatar.Face.NORMAL
	if _face_left > 0.0:
		f = face_choice
	elif anim == Avatar.Anim.WAVE or anim == Avatar.Anim.DANCE:
		f = Avatar.Face.HAPPY
	avatar.set_face(f)


func _send_state(delta: float) -> void:
	_send_t += delta
	if _send_t >= 0.1 and net != null:
		_send_t = 0.0
		var cl := current_chunk()
		var here: Vector2i = cl[0]
		var lp: Vector3 = cl[1]
		net.send({"t": "state", "c": [here.x, here.y], "p": [snappedf(lp.x, 0.01), snappedf(lp.y, 0.01), snappedf(lp.z, 0.01)],
			"yaw": snappedf(avatar.rotation.y, 0.01), "anim": int(anim), "face": avatar.face})


# ------------------------------------------------------------ gliding

## Hold jump while falling, with a few metres of air under you, to open the
## glider; let go (or land, or hit water) to fold it.
func _update_glide() -> void:
	if flying or swimming or seat != null or is_on_floor():
		gliding = false
		return
	var held := input_enabled and Input.is_action_pressed("jump")
	if gliding:
		if not held:
			gliding = false
		return
	if input_enabled and Input.is_action_just_pressed("jump") and velocity.y < -1.0 and _air_below() > 2.5:
		gliding = true
		Sfx.play("snap", -10.0, 0.6)


## How far it is to whatever's under you (up to 6 m).
func _air_below() -> float:
	var space := get_world_3d().direct_space_state
	var from := global_position + Vector3(0, 0.2, 0)
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3(0, -6.2, 0), 1)
	q.exclude = [get_rid()]
	var hit := space.intersect_ray(q)
	var cl := current_chunk()
	var lp: Vector3 = cl[1]
	var ground := world.ground_height(cl[0], lp.x, lp.z)
	var d := 6.0
	if not hit.is_empty():
		d = from.y - (hit["position"] as Vector3).y
	d = minf(d, global_position.y - maxf(ground, TerrainGen.SEA))
	return d


# ------------------------------------------------------------ ziplines

## Hook onto a cable from `a` to `b` (scene space, the cable's ends) with
## `sag` metres of droop in the middle.
func start_zip(a: Vector3, b: Vector3, sag: float) -> void:
	var length := a.distance_to(b)
	if length < 2.0:
		return
	seat = null
	flying = false
	gliding = false
	emote = -1
	zipping = true
	_zip = {"a": a, "b": b, "sag": sag, "len": length, "t": 0.0}
	Sfx.play("snap", -6.0, 0.7)


func zip_point(t: float) -> Vector3:
	var a: Vector3 = _zip["a"]
	var b: Vector3 = _zip["b"]
	return a.lerp(b, t) + Vector3(0, -float(_zip["sag"]) * 4.0 * t * (1.0 - t), 0)


func _ride_zip(delta: float) -> void:
	var a: Vector3 = _zip["a"]
	var b: Vector3 = _zip["b"]
	var length := float(_zip["len"])
	# faster downhill, never stalls uphill; stays under the server's limit
	var speed := clampf(7.0 + (a.y - b.y) / length * 18.0, 4.0, 12.0)
	var t := float(_zip["t"])
	var before := zip_point(t)
	t = minf(1.0, t + speed * delta / length)
	_zip["t"] = t
	var at := zip_point(t)
	var step := at - before
	global_position = at - Vector3(0, ZIP_HANG, 0)
	velocity = step / maxf(delta, 0.001)
	var flat := Vector3(step.x, 0, step.z)
	if flat.length() > 0.001:
		avatar.rotation.y = atan2(-flat.x, -flat.z)
	Sfx.wind(clampf(speed / 14.0, 0.0, 1.0))
	anim = Avatar.Anim.ZIP
	avatar.set_anim(anim)
	_update_face(delta)
	_send_state(delta)
	var let_go := input_enabled and Input.is_action_just_pressed("jump")
	if t >= 1.0 or let_go:
		zipping = false
		Sfx.wind(0.0)
		if t >= 1.0:
			# step off just before the far post
			var back := (a - b)
			back.y = 0
			global_position += back.normalized() * 0.9
			velocity = Vector3.ZERO
		_last_jump = -10.0   # letting go isn't half of a double-tap


## The surface of any water pieces you're in (stacked ones count as one
## pool), or -INF when there are none.
func _pool_surface() -> float:
	var space := get_world_3d().direct_space_state
	var q := PhysicsPointQueryParameters3D.new()
	q.collide_with_areas = true
	q.collide_with_bodies = false
	q.collision_mask = Pieces.WATER_LAYER
	var top := -INF
	for up in [0.3, 1.3, 2.3]:
		q.position = global_position + Vector3(0, float(up), 0)
		for hit in space.intersect_point(q, 4):
			var area := hit["collider"] as Area3D
			if area:
				top = maxf(top, area.global_position.y + float(area.get_meta("top", 0.0)))
	return top
