class_name Avatar
extends Node3D
## A player's body: either a custom .glb model or the default islander.
##
## Custom models are clamped to the server's height/width/depth limits on
## EVERY client, so nobody can show up as a 300 m giant even with a modded
## client. glTF models face +Z (that's the format's rule, and what Blender
## exports); our characters face -Z, so custom models are turned around. If the .glb has animations named idle/walk/run/swim/jump/wave/
## dance/sit they are used; otherwise the model just bobs.

enum Anim { IDLE, WALK, RUN, SWIM, JUMP, WAVE, DANCE, SIT, FLY, TREAD }
const ANIM_NAMES := ["idle", "walk", "run", "swim", "jump", "wave", "dance", "sit", "fly", "tread"]
## if a custom model lacks an animation, try these instead
const ANIM_FALLBACK := {"tread": ["swim", "idle"], "fly": ["jump", "idle"], "run": ["walk"], "swim": ["idle"],
	"idle": ["stand", "breath", "rest", "survey", "wait"]}

const SKIN := [Color(0.98, 0.82, 0.68), Color(0.87, 0.66, 0.48), Color(0.68, 0.47, 0.32), Color(0.45, 0.3, 0.2)]
const SHIRT := [Color(0.95, 0.35, 0.3), Color(0.2, 0.7, 0.75), Color(1.0, 0.75, 0.25), Color(0.5, 0.8, 0.35),
	Color(0.85, 0.45, 0.85), Color(0.95, 0.6, 0.3), Color(0.3, 0.5, 0.95), Color(0.95, 0.95, 0.9)]

var anim: int = Anim.IDLE
var _t := 0.0
var _custom: Node3D
var _player: AnimationPlayer
var _parts := {}   # fallback rig pivots


const HAIR := [Color(0.18, 0.12, 0.08), Color(0.08, 0.07, 0.07), Color(0.85, 0.7, 0.38), Color(0.5, 0.22, 0.12),
	Color(0.36, 0.24, 0.14)]


## The default islander: blocky PS2-era proportions, with knees and elbows
## so poses read clearly. Every limb hangs from a pivot at its joint, so
## rotations bend it at the shoulder, elbow, hip or knee. Faces -Z.
func build_default(color_idx: int) -> void:
	_clear()
	var skin: Color = SKIN[color_idx % SKIN.size()]
	var shirt: Color = SHIRT[color_idx % SHIRT.size()]
	var hair: Color = HAIR[(color_idx >> 1) % HAIR.size()]
	var shorts := Color(0.22, 0.3, 0.5).lerp(shirt.darkened(0.4), 0.25)
	var shade := skin.darkened(0.25)
	var sandal := Color(0.45, 0.3, 0.18)

	_parts["hip"] = _pivot(self, Vector3(0, 0.9, 0))
	# torso: shirt, a lighter button strip down the front, waistband
	_parts["torso"] = _limb(_parts["hip"], Vector3(0, 0, 0), Vector3(0.46, 0.58, 0.26), shirt, Vector3(0, 0.31, 0))
	var torso: Node3D = _parts["torso"]
	_box(torso, Vector3(0, 0.33, -0.131), Vector3(0.07, 0.5, 0.01), shirt.lightened(0.35))
	_box(torso, Vector3(0, 0.03, 0), Vector3(0.47, 0.08, 0.27), shorts.darkened(0.15))

	# head with a face (front is -Z) and a mop of hair
	_parts["head"] = _limb(torso, Vector3(0, 0.62, 0), Vector3(0.32, 0.34, 0.32), skin, Vector3(0, 0.17, 0))
	var head: Node3D = _parts["head"]
	_box(head, Vector3(0, 0.02, 0), Vector3(0.14, 0.06, 0.14), shade)                       # neck
	for side in [-1.0, 1.0]:
		_box(head, Vector3(0.075 * side, 0.2, -0.162), Vector3(0.055, 0.065, 0.012), Color(0.08, 0.06, 0.05))   # eyes
		_box(head, Vector3(0.075 * side, 0.245, -0.162), Vector3(0.07, 0.018, 0.012), hair.darkened(0.2))     # brows
		_box(head, Vector3(0.168 * side, 0.17, 0), Vector3(0.02, 0.08, 0.06), shade)                         # ears
	_box(head, Vector3(0, 0.15, -0.175), Vector3(0.05, 0.06, 0.04), shade)                    # nose
	_box(head, Vector3(0, 0.08, -0.162), Vector3(0.1, 0.022, 0.012), Color(0.55, 0.22, 0.2))  # smile
	_box(head, Vector3(0, 0.355, 0.01), Vector3(0.36, 0.08, 0.36), hair)                     # top
	_box(head, Vector3(0, 0.22, 0.17), Vector3(0.35, 0.24, 0.05), hair)                      # back
	_box(head, Vector3(0.17, 0.27, 0.03), Vector3(0.04, 0.14, 0.3), hair)                    # sides
	_box(head, Vector3(-0.17, 0.27, 0.03), Vector3(0.04, 0.14, 0.3), hair)
	_box(head, Vector3(-0.05, 0.305, -0.165), Vector3(0.2, 0.06, 0.04), hair)                # fringe

	# arms: short sleeve, upper arm, elbow, forearm, hand
	for side in [-1.0, 1.0]:
		var key := "l" if side < 0.0 else "r"
		var upper := _limb(torso, Vector3(0.3 * side, 0.55, 0), Vector3(0.13, 0.28, 0.13), skin, Vector3(0, -0.14, 0))
		_box(upper, Vector3(0, -0.07, 0), Vector3(0.155, 0.15, 0.155), shirt)
		var fore := _limb(upper, Vector3(0, -0.28, 0), Vector3(0.12, 0.22, 0.12), skin, Vector3(0, -0.11, 0))
		_box(fore, Vector3(0, -0.26, -0.01), Vector3(0.13, 0.1, 0.11), skin)
		_parts["arm_" + key] = upper
		_parts["fore_" + key] = fore
		# legs: shorts over the thigh, knee, shin, sandal pointing forward
		var thigh := _limb(_parts["hip"], Vector3(0.12 * side, 0, 0), Vector3(0.19, 0.45, 0.19), shorts, Vector3(0, -0.22, 0))
		var shin := _limb(thigh, Vector3(0, -0.45, 0), Vector3(0.15, 0.39, 0.15), skin, Vector3(0, -0.195, 0))
		_box(shin, Vector3(0, -0.42, -0.05), Vector3(0.17, 0.06, 0.29), sandal)
		_parts["leg_" + key] = thigh
		_parts["shin_" + key] = shin

	# flower lei
	var lei := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.17
	tm.outer_radius = 0.24
	tm.rings = 8
	tm.ring_segments = 4
	lei.mesh = tm
	lei.position = Vector3(0, 0.58, 0)
	var lm := PS2Mat.plain.duplicate() as ShaderMaterial
	lm.set_shader_parameter("tint", Color(1.0, 0.45, 0.6))
	lei.material_override = lm
	torso.add_child(lei)
	_pose.clear()


## A box that doesn't move by itself (part of a limb).
func _box(parent: Node3D, at: Vector3, size: Vector3, col: Color) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = at
	var m := PS2Mat.plain.duplicate() as ShaderMaterial
	m.set_shader_parameter("tint", col)
	mi.material_override = m
	parent.add_child(mi)


func _pivot(parent: Node3D, at: Vector3) -> Node3D:
	var p := Node3D.new()
	p.position = at
	parent.add_child(p)
	return p


func _limb(parent: Node3D, at: Vector3, size: Vector3, col: Color, mesh_offset: Vector3) -> Node3D:
	var p := _pivot(parent, at)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = mesh_offset
	var m := PS2Mat.plain.duplicate() as ShaderMaterial
	m.set_shader_parameter("tint", col)
	mi.material_override = m
	p.add_child(mi)
	return p


func _clear() -> void:
	for c in get_children():
		c.queue_free()
	_parts.clear()
	_custom = null
	_player = null


## Load a binary glTF. Returns "" on success or an error message.
func load_glb(bytes: PackedByteArray, limits: Dictionary) -> String:
	if bytes.size() > int(limits.get("avatar_max_kb", 2048)) * 1024:
		return "file is too large"
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_buffer(bytes, "", state) != OK:
		return "not a valid .glb"
	var scene := doc.generate_scene(state) as Node3D
	if scene == null:
		return "model has no scene"
	var tris := 0
	var aabb := AABB()
	var first := true
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		var m: MeshInstance3D = mi
		if m.mesh == null:
			continue
		for s in m.mesh.get_surface_count():
			var arr := m.mesh.surface_get_arrays(s)
			var ind = arr[Mesh.ARRAY_INDEX]
			var vtx = arr[Mesh.ARRAY_VERTEX]
			tris += int((ind.size() if ind != null else vtx.size()) / 3.0)
		var xf := _xform_to_root(m, scene)
		var box := xf * m.mesh.get_aabb()
		aabb = box if first else aabb.merge(box)
		first = false
	if first:
		scene.free()
		return "model has no meshes"
	if tris > int(limits.get("avatar_max_tris", 12000)):
		scene.free()
		return "model has too many triangles (%d)" % tris
	var h := maxf(aabb.size.y, 0.01)
	var w := maxf(aabb.size.x, 0.01)
	var d := maxf(aabb.size.z, 0.01)
	var s_max := minf(float(limits.get("avatar_max_height", 2.4)) / h, minf(float(limits.get("avatar_max_width", 1.4)) / w, float(limits.get("avatar_max_depth", 1.2)) / d))
	var s_min := float(limits.get("avatar_min_height", 0.6)) / h
	var sc := clampf(1.0, s_min, s_max) if s_min <= s_max else s_max
	_clear()
	# motion: leaned and bobbed by _process; holder: fits the model inside it
	# (scaled, turned to face -Z, feet on the ground, centred). Kept apart so
	# the bob never undoes the fitting.
	var motion := Node3D.new()
	var holder := Node3D.new()
	var b := Basis(Vector3.UP, PI).scaled(Vector3.ONE * sc)
	var foot := Vector3(aabb.get_center().x, aabb.position.y, aabb.get_center().z)
	holder.transform = Transform3D(b, -(b * foot))
	holder.add_child(scene)
	motion.add_child(holder)
	add_child(motion)
	PS2Mat.ps2ify(scene)
	_custom = motion
	var players := scene.find_children("*", "AnimationPlayer", true, false)
	if not players.is_empty():
		_player = players[0] as AnimationPlayer
	set_anim(anim)
	return ""


func _xform_to_root(n: Node3D, root: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != root:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


func set_anim(a: int) -> void:
	anim = a
	if _player == null:
		return
	var want: String = ANIM_NAMES[clampi(a, 0, ANIM_NAMES.size() - 1)]
	var names: Array = [want]
	names.append_array(ANIM_FALLBACK.get(want, []))
	for wanted in names:
		for name_ in _player.get_animation_list():
			if name_.to_lower().contains(wanted):
				if _player.current_animation != name_:
					_player.play(name_, 0.25)
				return
	if _player.current_animation == "" and _player.get_animation_list().size() > 0:
		_player.play(_player.get_animation_list()[0])


# Pose of the default islander: target values are worked out each frame for
# the current animation, then the real joints ease toward them, so switching
# between walking, swimming, flying and emotes blends instead of snapping.
#
# Directions (the islander faces -Z):
#   leg/arm _x > 0 swings the limb forward; knee (kn) < 0 bends the shin back;
#   elbow (el) > 0 bends the forearm forward and up;
#   al_z < 0 raises the LEFT arm out to the side, ar_z > 0 the RIGHT arm.
var _pose := {}
const JOINTS := ["hip_y", "hip_x", "torso_x", "torso_z", "al_x", "al_z", "ar_x", "ar_z", "el_l", "el_r",
	"ll_x", "lr_x", "kn_l", "kn_r"]


func _target_pose() -> Dictionary:
	var p := {"hip_y": 0.9, "hip_x": 0.0, "torso_x": 0.0, "torso_z": 0.0, "al_x": 0.0, "al_z": -0.06,
		"ar_x": 0.0, "ar_z": 0.06, "el_l": 0.15, "el_r": 0.15, "ll_x": 0.0, "lr_x": 0.0, "kn_l": 0.0, "kn_r": 0.0}
	match anim:
		Anim.WALK, Anim.RUN:
			var run := anim == Anim.RUN
			var s := sin(_t * (13.0 if run else 8.0)) * (1.0 if run else 0.6)
			p["ll_x"] = s
			p["lr_x"] = -s
			# the knee bends while that leg swings through behind you
			p["kn_l"] = -maxf(0.0, -s) * (1.1 if run else 0.7) - 0.05
			p["kn_r"] = -maxf(0.0, s) * (1.1 if run else 0.7) - 0.05
			p["al_x"] = -s * 0.8
			p["ar_x"] = s * 0.8
			p["el_l"] = 1.2 if run else 0.35
			p["el_r"] = 1.2 if run else 0.35
			p["torso_x"] = -0.2 if run else 0.0
			p["hip_y"] = 0.9 + absf(s) * 0.04 - (0.04 if run else 0.0)
		Anim.SWIM:
			# front crawl: the whole body lies flat at the waterline
			p["hip_x"] = -1.4
			p["hip_y"] = 0.75
			var st := _t * 3.5
			p["al_x"] = -1.6 + sin(st) * 1.6
			p["ar_x"] = -1.6 + sin(st + PI) * 1.6
			p["el_l"] = 0.3 + maxf(0.0, sin(st)) * 0.5
			p["el_r"] = 0.3 + maxf(0.0, sin(st + PI)) * 0.5
			p["ll_x"] = sin(_t * 9.0) * 0.3
			p["lr_x"] = -sin(_t * 9.0) * 0.3
			p["kn_l"] = -0.15
			p["kn_r"] = -0.15
		Anim.TREAD:
			# upright, sculling arms out to the sides, cycling legs, gentle bob
			p["hip_y"] = 0.85 + sin(_t * 2.2) * 0.05
			p["al_z"] = -0.7 - sin(_t * 3.0) * 0.3
			p["ar_z"] = 0.7 + sin(_t * 3.0) * 0.3
			p["al_x"] = 0.3
			p["ar_x"] = 0.3
			p["el_l"] = 0.6
			p["el_r"] = 0.6
			p["ll_x"] = 0.3 + sin(_t * 3.0) * 0.45
			p["lr_x"] = 0.3 - sin(_t * 3.0) * 0.45
			p["kn_l"] = -0.5 - maxf(0.0, sin(_t * 3.0)) * 0.6
			p["kn_r"] = -0.5 - maxf(0.0, -sin(_t * 3.0)) * 0.6
		Anim.FLY:
			# leaning into the wind, arms out like wings, legs trailing
			p["hip_x"] = -0.35
			p["hip_y"] = 0.9 + sin(_t * 2.0) * 0.08
			p["al_z"] = -1.2 - sin(_t * 2.0) * 0.08
			p["ar_z"] = 1.2 + sin(_t * 2.0) * 0.08
			p["el_l"] = 0.1
			p["el_r"] = 0.1
			p["ll_x"] = -0.15 + sin(_t * 2.0) * 0.06
			p["lr_x"] = -0.3 - sin(_t * 2.0) * 0.06
			p["kn_l"] = -0.35
			p["kn_r"] = -0.2
		Anim.JUMP:
			# arms flung up and out, one knee tucked
			p["al_z"] = -2.2
			p["ar_z"] = 2.2
			p["al_x"] = 0.3
			p["ar_x"] = 0.3
			p["el_l"] = 0.35
			p["el_r"] = 0.35
			p["ll_x"] = 0.7
			p["kn_l"] = -1.2
			p["lr_x"] = 0.1
			p["kn_r"] = -0.45
		Anim.WAVE:
			p["ar_z"] = 2.5 + sin(_t * 10.0) * 0.35
			p["el_r"] = 0.35
		Anim.DANCE:
			var b := sin(_t * 6.0)
			p["hip_y"] = 0.88 + absf(b) * 0.1
			p["torso_z"] = b * 0.25
			p["al_z"] = -2.0 - b * 0.6
			p["ar_z"] = 2.0 - b * 0.6
			p["el_l"] = 0.7
			p["el_r"] = 0.7
			p["kn_l"] = -0.25 - maxf(0.0, b) * 0.35
			p["kn_r"] = -0.25 - maxf(0.0, -b) * 0.35
			p["ll_x"] = maxf(0.0, b) * 0.2
			p["lr_x"] = maxf(0.0, -b) * 0.2
		Anim.SIT:
			# thighs forward, shins straight down, hands on knees
			p["hip_y"] = 0.47
			p["ll_x"] = 1.5
			p["lr_x"] = 1.5
			p["kn_l"] = -1.5
			p["kn_r"] = -1.5
			p["al_x"] = 0.55
			p["ar_x"] = 0.55
			p["el_l"] = 0.5
			p["el_r"] = 0.5
		_:
			p["hip_y"] = 0.9 + sin(_t * 1.5) * 0.01   # breathing
	return p


func _process(delta: float) -> void:
	_t += delta
	if _custom != null:
		if _player == null:
			# no animations in the model: lean it for swimming/flying and bob a little
			var tilt := 0.0
			var bob := 0.0
			match anim:
				Anim.SWIM: tilt = -1.3
				Anim.FLY: tilt = -0.35
				Anim.WALK, Anim.RUN: bob = absf(sin(_t * (12.0 if anim == Anim.RUN else 8.0))) * 0.06
				Anim.DANCE: bob = absf(sin(_t * 6.0)) * 0.15
				Anim.TREAD: bob = sin(_t * 2.2) * 0.05
			var k := 1.0 - exp(-delta * 10.0)
			_custom.rotation.x = lerpf(_custom.rotation.x, tilt, k)
			_custom.position.y = lerpf(_custom.position.y, bob + (0.6 if anim == Anim.SWIM else 0.0), k)
		return
	if _parts.is_empty():
		return
	var target := _target_pose()
	var blend := 1.0 - exp(-delta * 14.0)
	for j in JOINTS:
		_pose[j] = lerpf(float(_pose.get(j, target[j])), float(target[j]), blend)
	var hip: Node3D = _parts["hip"]
	var torso: Node3D = _parts["torso"]
	var al: Node3D = _parts["arm_l"]
	var ar: Node3D = _parts["arm_r"]
	var ll: Node3D = _parts["leg_l"]
	var lr: Node3D = _parts["leg_r"]
	hip.position.y = _pose["hip_y"]
	hip.rotation = Vector3(_pose["hip_x"], 0, 0)
	torso.rotation = Vector3(_pose["torso_x"], 0, _pose["torso_z"])
	al.rotation = Vector3(_pose["al_x"], 0, _pose["al_z"])
	ar.rotation = Vector3(_pose["ar_x"], 0, _pose["ar_z"])
	ll.rotation = Vector3(_pose["ll_x"], 0, 0)
	lr.rotation = Vector3(_pose["lr_x"], 0, 0)
	if _parts.has("fore_l"):
		(_parts["fore_l"] as Node3D).rotation = Vector3(_pose["el_l"], 0, 0)
		(_parts["fore_r"] as Node3D).rotation = Vector3(_pose["el_r"], 0, 0)
		(_parts["shin_l"] as Node3D).rotation = Vector3(_pose["kn_l"], 0, 0)
		(_parts["shin_r"] as Node3D).rotation = Vector3(_pose["kn_r"], 0, 0)
