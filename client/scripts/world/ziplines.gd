class_name Ziplines
extends Node3D
## Zipline cables. Each Zipline Post links to the nearest post painted the
## SAME colour within MAX_LEN metres, so two posts of a colour make a line
## and repainting one re-routes it. Nothing about this goes to the server:
## everyone works out the same cables from the same pieces.

const MAX_LEN := 120.0
const SEGMENTS := 18
const ROPE := Color(0.22, 0.2, 0.18)

var world: World
var _sig := ""
var _posts: Array = []        # [{pos (world space, base), col, node_key}]
var _mesh: MeshInstance3D
var _t := 0.0


func _ready() -> void:
	_mesh = MeshInstance3D.new()
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mesh.material_override = m
	add_child(_mesh)


func _process(delta: float) -> void:
	_t -= delta
	if _t > 0.0 or world == null:
		return
	_t = 1.0
	var posts: Array = []
	var sig := str(world.origin)
	for e in world.all_pieces():
		var p: Dictionary = e[1]
		if int(p["k"]) != Pieces.ZIPLINE:
			continue
		var base: Vector3 = e[2]
		posts.append({"pos": base, "col": int(p["col"])})
		sig += "|%d,%d,%d" % [int(round(base.x * 10)), int(round(base.z * 10)), int(p["col"])] + str(int(round(base.y * 10)))
	if sig == _sig:
		return
	_sig = sig
	_posts = posts
	_redraw()


static func sag_for(length: float) -> float:
	return clampf(length * 0.035, 0.3, 4.0)


## The post `i`'s partner index, or -1.
func _partner_index(i: int) -> int:
	var me: Dictionary = _posts[i]
	var best := -1
	var best_d := MAX_LEN
	for j in _posts.size():
		if j == i or int(_posts[j]["col"]) != int(me["col"]):
			continue
		var d := (_posts[j]["pos"] as Vector3).distance_to(me["pos"])
		if d < best_d and d > 1.0:
			best_d = d
			best = j
	return best


func _redraw() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var done := {}
	var any := false
	for i in _posts.size():
		var j := _partner_index(i)
		if j < 0:
			continue
		var key := "%d-%d" % [mini(i, j), maxi(i, j)]
		if done.has(key):
			continue
		done[key] = true
		var a: Vector3 = (_posts[i]["pos"] as Vector3) + Pieces.ZIP_ANCHOR
		var b: Vector3 = (_posts[j]["pos"] as Vector3) + Pieces.ZIP_ANCHOR
		var sag := sag_for(a.distance_to(b))
		var prev := a
		for k in range(1, SEGMENTS + 1):
			var t := float(k) / SEGMENTS
			var cur := a.lerp(b, t) + Vector3(0, -sag * 4.0 * t * (1.0 - t), 0)
			PropMeshes.prism(st, prev, cur, 0.022, 0.022, 4, ROPE, ROPE)
			prev = cur
		any = true
	_mesh.mesh = st.commit() if any else null


## Where a ride from this post goes: {"a", "b" (global, the cable's ends),
## "sag"} or {} when it has no partner.
func ride_from(post: Node3D) -> Dictionary:
	if post == null or world == null:
		return {}
	var here := world.to_local(post.global_position)
	var col := int(post.get_meta("col", -1))
	var best = null
	var best_d := MAX_LEN
	for e in world.all_pieces():
		var p: Dictionary = e[1]
		if int(p["k"]) != Pieces.ZIPLINE or int(p["col"]) != col:
			continue
		var pos: Vector3 = e[2]
		var d := pos.distance_to(here)
		if d > 1.0 and d < best_d:
			best_d = d
			best = pos
	if best == null:
		return {}
	var a := world.to_global(here + Pieces.ZIP_ANCHOR)
	var b := world.to_global((best as Vector3) + Pieces.ZIP_ANCHOR)
	return {"a": a, "b": b, "sag": sag_for(a.distance_to(b))}
