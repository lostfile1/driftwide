class_name Avatar
extends Node3D
## A player's body: either a custom .glb model or the default islander.
##
## Custom models are clamped to the server's height/width/depth limits on
## EVERY client, so nobody can show up as a 300 m giant even with a modded
## client. glTF models face +Z (that's the format's rule, and what Blender
## exports); our characters face -Z, so custom models are turned around. If the .glb has animations named idle/walk/run/swim/jump/wave/
## dance/sit/fly/tread/fish they are used; otherwise the model just bobs.
##
## Faces: custom models change expression through shape keys (blend shapes)
## with these names, or names containing them: happy (joy, smile, fun),
## angry (anger, mad), surprised (surprise, shock), blink (eyes_closed,
## eye_close). Models without them keep their face. The islander has its own.
##
## Fishing: the rod goes in the right hand (a bone named like hand_r,
## RightHand or hand.R), or where the hands would be if there's no such bone.

enum Anim { IDLE, WALK, RUN, SWIM, JUMP, WAVE, DANCE, SIT, FLY, TREAD, FISH, GLIDE, ZIP, PLAY }
const ANIM_NAMES := ["idle", "walk", "run", "swim", "jump", "wave", "dance", "sit", "fly", "tread", "fish", "glide", "zip", "play"]
## if a custom model lacks an animation, try these instead
const ANIM_FALLBACK := {"tread": ["swim", "idle"], "fly": ["jump", "idle"], "run": ["walk"], "swim": ["idle"],
	"idle": ["stand", "breath", "rest", "survey", "wait"], "fish": ["idle", "stand"],
	"glide": ["fly", "jump", "idle"], "zip": ["hang", "climb", "jump", "idle"],
	"play": ["drum", "guitar", "instrument", "idle"]}

enum Face { NORMAL, HAPPY, ANGRY, SURPRISED }
const FACE_KEYS := ["happy", "angry", "surprised", "blink"]
const FACE_ALIASES := {
	"happy": ["happy", "joy", "smile", "fun"],
	"angry": ["angry", "anger", "mad"],
	"surprised": ["surprised", "surprise", "shock"],
	"blink": ["blink", "eyes_closed", "eyesclosed", "eye_close", "eyeclose"],
}
const HAND_BONES := ["hand_r", "hand.r", "righthand", "right_hand", "r_hand", "hand_right", "rhand"]

const SKIN := [Color(0.98, 0.82, 0.68), Color(0.87, 0.66, 0.48), Color(0.68, 0.47, 0.32), Color(0.45, 0.3, 0.2)]
const SHIRT := [Color(0.95, 0.35, 0.3), Color(0.2, 0.7, 0.75), Color(1.0, 0.75, 0.25), Color(0.5, 0.8, 0.35),
	Color(0.85, 0.45, 0.85), Color(0.95, 0.6, 0.3), Color(0.3, 0.5, 0.95), Color(0.95, 0.95, 0.9)]

var anim: int = Anim.IDLE
var face: int = Face.NORMAL
var fish_target = null          # Vector3 (scene space) for the bobber, or null: in front of you
var _t := 0.0
var _face_w := {"happy": 0.0, "angry": 0.0, "surprised": 0.0, "blink": 0.0}
var _blink_in := 3.0
var _shapes: Array = []         # custom models: [MeshInstance3D, {face key: blend shape index}]
var _face_parts := {}           # the islander: eyes, brows, mouth and their resting transforms
var _skeleton: Skeleton3D
var _hand_bone := -1
var _rod: MeshInstance3D
var _line: MeshInstance3D
var _bobber: MeshInstance3D
var _glow: CPUParticles3D       # night: the sea sparkles where you swim
var _wing: MeshInstance3D       # the glider, shown while gliding
var _handle: MeshInstance3D     # the zipline trolley, shown while riding one
var _strike := 0.0              # playing an instrument: a note was just played (1 -> 0)
var _strike_side := 1.0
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
	_face_parts = {}
	for side in [-1.0, 1.0]:
		var k := "l" if side < 0.0 else "r"
		_face_parts["eye_" + k] = _box(head, Vector3(0.075 * side, 0.2, -0.162), Vector3(0.055, 0.065, 0.012), Color(0.08, 0.06, 0.05))
		_face_parts["brow_" + k] = _box(head, Vector3(0.075 * side, 0.245, -0.162), Vector3(0.07, 0.018, 0.012), hair.darkened(0.2))
		_box(head, Vector3(0.168 * side, 0.17, 0), Vector3(0.02, 0.08, 0.06), shade)                         # ears
	_box(head, Vector3(0, 0.15, -0.175), Vector3(0.05, 0.06, 0.04), shade)                    # nose
	_face_parts["mouth"] = _box(head, Vector3(0, 0.08, -0.162), Vector3(0.1, 0.022, 0.012), Color(0.55, 0.22, 0.2))
	for key in _face_parts.keys():
		_face_parts[key + "_rest"] = (_face_parts[key] as Node3D).transform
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
func _box(parent: Node3D, at: Vector3, size: Vector3, col: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = at
	var m := PS2Mat.plain.duplicate() as ShaderMaterial
	m.set_shader_parameter("tint", col)
	mi.material_override = m
	parent.add_child(mi)
	return mi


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
	_shapes = []
	_face_parts = {}
	_skeleton = null
	_hand_bone = -1
	_rod = null
	for n in [_line, _bobber, _glow, _wing, _handle]:
		if n != null and is_instance_valid(n):
			(n as Node).queue_free()
	_line = null
	_bobber = null
	_glow = null
	_wing = null
	_handle = null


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
	_find_face_shapes(scene)
	_find_hand(scene)
	set_anim(anim)
	return ""


## Shape keys for expressions, matched by name (see FACE_ALIASES).
func _find_face_shapes(scene: Node) -> void:
	_shapes = []
	for n in scene.find_children("*", "MeshInstance3D", true, false):
		var m := n as MeshInstance3D
		if m.mesh == null or not (m.mesh is ArrayMesh):
			continue
		var am := m.mesh as ArrayMesh
		var found := {}
		for i in am.get_blend_shape_count():
			var nm := String(am.get_blend_shape_name(i)).to_lower()
			for key in FACE_KEYS:
				if found.has(key):
					continue
				for alias in FACE_ALIASES[key]:
					if nm.contains(alias):
						found[key] = i
						break
		if not found.is_empty():
			_shapes.append([m, found])


## The right hand's bone, for holding the fishing rod.
func _find_hand(scene: Node) -> void:
	for n in scene.find_children("*", "Skeleton3D", true, false):
		var sk := n as Skeleton3D
		for i in sk.get_bone_count():
			var nm := sk.get_bone_name(i).to_lower().replace("mixamorig:", "").replace(" ", "")
			for alias in HAND_BONES:
				if nm == alias or nm.ends_with(alias):
					_skeleton = sk
					_hand_bone = i
					return


func set_face(f: int) -> void:
	face = clampi(f, 0, 3)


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
		Anim.GLIDE:
			# hanging under the glider: leaning forward, hands up on the bar
			p["hip_x"] = -0.75
			p["hip_y"] = 0.95 + sin(_t * 1.6) * 0.04
			p["al_x"] = 2.5
			p["ar_x"] = 2.5
			p["al_z"] = -0.25
			p["ar_z"] = 0.25
			p["el_l"] = 0.15
			p["el_r"] = 0.15
			p["ll_x"] = -0.2 + sin(_t * 1.6) * 0.05
			p["lr_x"] = -0.3 - sin(_t * 1.6) * 0.05
			p["kn_l"] = -0.25
			p["kn_r"] = -0.15
		Anim.PLAY:
			# at an instrument: hands forward and down, a hand dips on each note
			var bob := sin(_t * 3.0) * 0.04
			p["al_x"] = 0.9 + bob
			p["ar_x"] = 0.9 - bob
			p["el_l"] = 0.9
			p["el_r"] = 0.9
			p["torso_x"] = 0.12
			if _strike_side > 0.0:
				p["ar_x"] = 0.9 - _strike * 0.5
			else:
				p["al_x"] = 0.9 - _strike * 0.5
		Anim.ZIP:
			# both hands up on the handle, legs dangling and swinging a little
			var sw := sin(_t * 2.4)
			p["al_z"] = -2.75
			p["ar_z"] = 2.75
			p["el_l"] = 0.1
			p["el_r"] = 0.1
			p["torso_z"] = sw * 0.06
			p["ll_x"] = 0.35 + sw * 0.2
			p["lr_x"] = 0.2 - sw * 0.2
			p["kn_l"] = -0.4
			p["kn_r"] = -0.3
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
		Anim.FISH:
			# holding the rod out in front with both hands, waiting
			p["hip_y"] = 0.9 + sin(_t * 1.5) * 0.01
			p["ar_x"] = 0.9 + sin(_t * 1.1) * 0.04
			p["el_r"] = 0.5
			p["al_x"] = 0.75
			p["al_z"] = 0.25
			p["el_l"] = 0.7
			p["torso_x"] = 0.05
		_:
			p["hip_y"] = 0.9 + sin(_t * 1.5) * 0.01   # breathing
	return p


func _process(delta: float) -> void:
	_t += delta
	_strike = maxf(0.0, _strike - delta * 6.0)
	_update_face(delta)
	_update_fishing()
	_update_sea_glow()
	_update_gear()
	if _custom != null:
		if _player == null:
			# no animations in the model: lean it for swimming/flying and bob a little
			var tilt := 0.0
			var bob := 0.0
			match anim:
				Anim.SWIM: tilt = -1.3
				Anim.FLY, Anim.GLIDE: tilt = -0.35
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


# ------------------------------------------------------------ faces

func _update_face(delta: float) -> void:
	# blink every few seconds, quickly
	_blink_in -= delta
	var blink := 0.0
	if _blink_in < 0.0:
		blink = 1.0
		if _blink_in < -0.13:
			_blink_in = randf_range(2.5, 6.0)
	var want := {"happy": 1.0 if face == Face.HAPPY else 0.0, "angry": 1.0 if face == Face.ANGRY else 0.0,
		"surprised": 1.0 if face == Face.SURPRISED else 0.0, "blink": blink}
	var k := 1.0 - exp(-delta * (30.0 if blink > 0.0 else 12.0))
	for key in FACE_KEYS:
		_face_w[key] = lerpf(float(_face_w[key]), float(want[key]), k if key != "blink" else 1.0)
	for entry in _shapes:
		var m: MeshInstance3D = entry[0]
		if not is_instance_valid(m):
			continue
		var idx: Dictionary = entry[1]
		for key in idx:
			m.set_blend_shape_value(int(idx[key]), float(_face_w[key]))
	if not _face_parts.is_empty():
		_islander_face()


## The islander's face: eyes, brows and mouth are little boxes that squash,
## tilt and stretch into expressions.
func _islander_face() -> void:
	var h := float(_face_w["happy"])
	var a := float(_face_w["angry"])
	var s := float(_face_w["surprised"])
	var b := float(_face_w["blink"])
	var eye_y := lerpf(1.0, 0.55, h) * lerpf(1.0, 1.5, s) * lerpf(1.0, 0.12, b)
	for k in ["l", "r"]:
		var side := -1.0 if k == "l" else 1.0
		var eye := _face_parts["eye_" + k] as MeshInstance3D
		var rest: Transform3D = _face_parts["eye_" + k + "_rest"]
		eye.transform = Transform3D(Basis.from_scale(Vector3(1.0, eye_y, 1.0)), rest.origin)
		var brow := _face_parts["brow_" + k] as MeshInstance3D
		var brest: Transform3D = _face_parts["brow_" + k + "_rest"]
		# angry: inner ends down (a frown); surprised: raised high
		brow.transform = Transform3D(Basis(Vector3.BACK, side * 0.5 * a), brest.origin + Vector3(0, -0.015 * a + 0.03 * s + 0.008 * h, 0))
	var mouth := _face_parts["mouth"] as MeshInstance3D
	var mrest: Transform3D = _face_parts["mouth_rest"]
	var mx := lerpf(1.0, 1.45, h) * lerpf(1.0, 0.7, a) * lerpf(1.0, 0.45, s)
	var my := lerpf(1.0, 0.85, h) * lerpf(1.0, 2.8, s)
	mouth.transform = Transform3D(Basis.from_scale(Vector3(mx, my, 1.0)), mrest.origin + Vector3(0, 0.01 * h - 0.012 * a - 0.008 * s, 0))


# ------------------------------------------------------------ fishing

## Where the right hand is, in scene space.
func hand_position() -> Vector3:
	if not _parts.is_empty() and _parts.has("fore_r"):
		return (_parts["fore_r"] as Node3D).global_transform * Vector3(0, -0.27, -0.02)
	if _skeleton != null and is_instance_valid(_skeleton) and _hand_bone >= 0:
		return _skeleton.global_transform * _skeleton.get_bone_global_pose(_hand_bone).origin
	return global_transform * Vector3(0.22, 1.0, -0.3)


func rod_tip() -> Vector3:
	var fwd := -global_transform.basis.z
	fwd.y = 0
	fwd = fwd.normalized()
	return hand_position() + fwd * 1.15 + Vector3.UP * 1.05


func _update_fishing() -> void:
	var on := anim == Anim.FISH and is_inside_tree()
	if not on:
		if _rod:
			_rod.visible = false
			_line.visible = false
			_bobber.visible = false
		return
	if _rod == null:
		_make_rod()
	var hand := hand_position()
	var tip := rod_tip()
	# the rod: a thin pole from the hand to the tip (kept upright, whatever the rig)
	var dir := tip - hand
	var rb := Basis()
	rb.y = dir.normalized()
	rb.x = rb.y.cross(Vector3.FORWARD if absf(rb.y.z) < 0.9 else Vector3.RIGHT).normalized()
	rb.z = rb.x.cross(rb.y).normalized()
	_rod.global_transform = Transform3D(Basis(rb.x, rb.y * dir.length(), rb.z), hand + dir * 0.5)
	var bob: Vector3
	if fish_target != null:
		bob = fish_target
	else:
		var fwd := -global_transform.basis.z
		fwd.y = 0
		bob = global_position + fwd.normalized() * 7.0
		bob.y = TerrainGen.SEA + 0.02
	bob.y += sin(_t * 2.3) * 0.03
	_bobber.global_position = bob
	var im := _line.mesh as ImmediateMesh
	im.clear_surfaces()
	im.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	# a little sag in the line
	for i in 9:
		var f := i / 8.0
		var p := tip.lerp(bob, f) - Vector3(0, sin(f * PI) * 0.4, 0)
		im.surface_add_vertex(p)
	im.surface_end()
	_rod.visible = true
	_line.visible = true
	_bobber.visible = true


func _make_rod() -> void:
	_rod = MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.008
	cm.bottom_radius = 0.018
	cm.height = 1.0
	cm.radial_segments = 5
	cm.rings = 1
	_rod.mesh = cm
	var m := PS2Mat.plain.duplicate() as ShaderMaterial
	m.set_shader_parameter("tint", Color(0.45, 0.3, 0.16))
	_rod.material_override = m
	_rod.top_level = true
	add_child(_rod)
	_line = MeshInstance3D.new()
	_line.mesh = ImmediateMesh.new()
	var lm := StandardMaterial3D.new()
	lm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lm.albedo_color = Color(0.95, 0.95, 0.9)
	_line.material_override = lm
	_line.top_level = true
	# the line and bobber hang off the player, not the body, so you still
	# see them in first person (when your own body is hidden)
	var holder: Node = get_parent() if get_parent() != null else self
	holder.add_child(_line)
	_bobber = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.06
	sm.height = 0.12
	sm.radial_segments = 8
	sm.rings = 4
	_bobber.mesh = sm
	var bm := PS2Mat.plain.duplicate() as ShaderMaterial
	bm.set_shader_parameter("tint", Color(0.95, 0.2, 0.15))
	_bobber.material_override = bm
	_bobber.top_level = true
	holder.add_child(_bobber)


# ------------------------------------------------------------ night swimming

## At night the sea glows blue-green where you swim (everyone sees it).
func _update_sea_glow() -> void:
	var in_water := anim == Anim.SWIM or anim == Anim.TREAD
	var on := in_water and NightLife.night > 0.3 and is_inside_tree()
	if not on:
		if _glow:
			_glow.emitting = false
		return
	if _glow == null:
		_glow = CPUParticles3D.new()
		_glow.top_level = true
		_glow.local_coords = false
		_glow.amount = 48
		_glow.lifetime = 1.8
		_glow.explosiveness = 0.0
		_glow.randomness = 0.8
		_glow.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
		_glow.emission_box_extents = Vector3(0.75, 0.02, 0.75)
		_glow.direction = Vector3(0, 1, 0)
		_glow.spread = 70.0
		_glow.gravity = Vector3(0, -0.15, 0)
		_glow.initial_velocity_min = 0.03
		_glow.initial_velocity_max = 0.18
		var ramp := Gradient.new()
		ramp.offsets = PackedFloat32Array([0.0, 0.2, 1.0])
		ramp.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
		_glow.color_ramp = ramp
		var q := QuadMesh.new()
		q.size = Vector2(0.05, 0.05)
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.vertex_color_use_as_albedo = true
		m.albedo_color = Color(0.35, 1.0, 0.9)
		q.material = m
		_glow.mesh = q
		var holder: Node = get_parent() if get_parent() != null else self
		holder.add_child(_glow)
	# stays at the surface around you; brighter the darker it is
	var at := global_position
	# a swimmer floats with their feet about 0.85 m under the surface (sea or pool)
	_glow.global_position = Vector3(at.x, at.y + 0.88, at.z)
	var m2 := (_glow.mesh as QuadMesh).material as StandardMaterial3D
	m2.albedo_color = Color(0.35, 1.0, 0.9, clampf((NightLife.night - 0.3) * 2.0, 0.0, 1.0))
	_glow.emitting = true


# ------------------------------------------------------------ glider and zipline

## The glider wing and zipline handle. They hang off the avatar's parent (not
## the avatar), so your own show in first person too, and follow its turn.
func _update_gear() -> void:
	var want_wing := anim == Anim.GLIDE
	var want_handle := anim == Anim.ZIP
	if want_wing and _wing == null:
		_wing = _make_wing()
	if want_handle and _handle == null:
		_handle = _make_handle()
	for pair in [[_wing, want_wing], [_handle, want_handle]]:
		var n = pair[0]
		if n == null or not is_instance_valid(n):
			continue
		var mi := n as MeshInstance3D
		mi.visible = bool(pair[1])
		if mi.visible:
			if mi.get_parent() == null:
				var holder: Node = get_parent() if get_parent() != null else self
				holder.add_child(mi)
			mi.transform = transform if get_parent() != null else Transform3D.IDENTITY


static func _gear_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	return m


func _make_wing() -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sail_a := Color(0.95, 0.45, 0.38)
	var sail_b := Color(0.98, 0.95, 0.86)
	var nose := Vector3(0, 2.55, -1.35)
	var tail := Vector3(0, 2.7, 0.75)
	var steps := 6
	for side in [-1.0, 1.0]:
		var tip := Vector3(2.5 * side, 2.3, 0.95)
		for i in steps:
			# striped panels from the keel out to the wingtip
			var a := nose.lerp(tip, float(i) / steps)
			var b := nose.lerp(tip, float(i + 1) / steps)
			var c := tail.lerp(tip, float(i) / steps)
			var d := tail.lerp(tip, float(i + 1) / steps)
			var col := sail_a if i % 2 == 0 else sail_b
			PropMeshes.tri(st, a, b, d, col)
			PropMeshes.tri(st, a, d, c, col * 0.95)
	var bar := Color(0.25, 0.25, 0.28)
	PropMeshes.prism(st, nose, tail, 0.025, 0.025, 4, bar, bar)                                   # keel
	PropMeshes.prism(st, Vector3(-0.45, 1.95, -0.25), Vector3(0.45, 1.95, -0.25), 0.02, 0.02, 4, bar, bar)  # control bar
	PropMeshes.prism(st, Vector3(-0.45, 1.95, -0.25), Vector3(0, 2.62, -0.2), 0.015, 0.015, 4, bar, bar)
	PropMeshes.prism(st, Vector3(0.45, 1.95, -0.25), Vector3(0, 2.62, -0.2), 0.015, 0.015, 4, bar, bar)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _gear_material()
	mi.name = "Glider"
	return mi


func _make_handle() -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var metal := Color(0.35, 0.35, 0.38)
	var grip := Color(0.95, 0.75, 0.25)
	PropMeshes.prism(st, Vector3(-0.32, 2.12, 0), Vector3(0.32, 2.12, 0), 0.03, 0.03, 6, grip, grip)
	PropMeshes.prism(st, Vector3(-0.3, 2.12, 0), Vector3(0, 2.42, 0), 0.015, 0.015, 4, metal, metal)
	PropMeshes.prism(st, Vector3(0.3, 2.12, 0), Vector3(0, 2.42, 0), 0.015, 0.015, 4, metal, metal)
	Pieces.box(st, Vector3(-0.08, 2.4, -0.12), Vector3(0.08, 2.52, 0.12), metal)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _gear_material()
	mi.name = "ZipHandle"
	return mi


## A note was played: one hand dips (alternating), for the islander.
func strike() -> void:
	_strike = 1.0
	_strike_side = -_strike_side
