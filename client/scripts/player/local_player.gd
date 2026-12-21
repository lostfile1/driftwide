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
	if position.y < SWIM_LINE:
		swimming = true
		flying = false
	elif position.y > SWIM_LINE + SWIM_EXIT or (is_on_floor() and position.y > SWIM_LINE - 0.4):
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

	velocity.x = lerpf(velocity.x, dir.x * speed, clampf(delta * 10.0, 0.0, 1.0))
	velocity.z = lerpf(velocity.z, dir.z * speed, clampf(delta * 10.0, 0.0, 1.0))
	if flying:
		var vy := 0.0
		if input_enabled and Input.is_action_pressed("jump"):
			vy = speed * 0.7
		elif input_enabled and Input.is_action_pressed("dive"):
			vy = -speed * 0.7
		velocity.y = lerpf(velocity.y, vy, clampf(delta * 8.0, 0.0, 1.0))
	elif swimming:
		var want_y := (SWIM_LINE + 0.15 - position.y) * 3.0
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

	if flying:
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
