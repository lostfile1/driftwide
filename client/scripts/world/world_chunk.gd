class_name WorldChunk
extends Node3D
## One 32 x 32 m piece of the world: terrain, water, plants, landmark and
## the building pieces players have placed here.
##
## The procedural base (heights, moisture, plant spots) is computed once and
## cached; player terrain edits (height offsets + ground paint per vertex,
## from World) are layered on top. Sculpting only rebuilds the "Ground"
## node from the caches, which is cheap.

const RES := 16          # cells per side
const CELL := 2.0        # metres per cell (chunky, PS2-style terrain)
const N := RES + 3       # base grid with a one-vertex margin (for normals)

## Ground paints. 0 = natural (procedural colours and wild plants).
const MATERIALS := ["Natural", "Sand", "Grass", "Lush Grass", "Dirt Path", "Rock", "Stone Path", "Black Sand", "Clay", "Cleared"]
const PAINTABLE := 8     # materials 1..8 are paints; 9 = natural ground with the plants cleared
const CLEARED := 9
const MATERIAL_COLORS := [Color.WHITE, Color(0.95, 0.87, 0.62), Color(0.52, 0.7, 0.3), Color(0.2, 0.52, 0.2),
	Color(0.55, 0.42, 0.28), Color(0.5, 0.47, 0.44), Color(0.7, 0.68, 0.63), Color(0.2, 0.19, 0.2), Color(0.76, 0.46, 0.3)]

var coord: Vector2i
var uncharted := false
var pieces_root: Node3D
var piece_nodes := {}    # id -> StaticBody3D
var landmark: Dictionary = {}
var world: World
var _gen: TerrainGen
var _features: Array = []
var _base := PackedFloat32Array()    # N*N procedural heights
var _moist := PackedFloat32Array()   # 17*17 moisture
var _props: Array = []               # procedural plant spots
var _fields: TerrainGen.ChunkFields
var _ground: Node3D
var _plants: Node3D
var _any_edits := false

static var _water_mesh: PlaneMesh


## The expensive, pure part of making a chunk: procedural heights, moisture,
## plant spots. Safe to run on a worker thread (touches no scene or shared
## state); the result is handed to build() on the main thread.
static func compute(gen: TerrainGen, c: Vector2i, is_uncharted: bool) -> Dictionary:
	var features: Array = [] if is_uncharted else gen.nearby_features(c)
	var fields: TerrainGen.ChunkFields = null if is_uncharted else gen.fields_for(c)
	var base := PackedFloat32Array()
	base.resize(N * N)
	for j in N:
		for i in N:
			var lx := (i - 1) * CELL
			var lz := (j - 1) * CELL
			base[j * N + i] = gen.uncharted_height(c, lx, lz) if is_uncharted else gen.height(c, lx, lz, features, fields)
	var moist := PackedFloat32Array()
	moist.resize((RES + 1) * (RES + 1))
	var props: Array = []
	if not is_uncharted:
		for j in RES + 1:
			for i in RES + 1:
				moist[j * (RES + 1) + i] = fields.sample(TerrainGen.F_MOIST, i * CELL, j * CELL)
		props = gen.props_for(c, features, fields)
	return {"c": c, "uncharted": is_uncharted, "features": features, "fields": fields, "base": base, "moist": moist, "props": props}


func build(gen: TerrainGen, c: Vector2i, is_uncharted: bool, p_world: World, data: Dictionary = {}) -> void:
	if data.is_empty():
		data = compute(gen, c, is_uncharted)
	coord = c
	uncharted = is_uncharted
	world = p_world
	_gen = gen
	name = "C_%d_%d" % [c.x, c.y]
	_features = data["features"]
	_fields = data["fields"]
	_base = data["base"]
	_moist = data["moist"]
	_props = data["props"]
	rebuild_ground()
	pieces_root = Node3D.new()
	pieces_root.name = "Pieces"
	add_child(pieces_root)
	if not uncharted:
		_build_landmark(gen)


## Base height of vertex (i, j), 0..16, without edits.
func base_at(i: int, j: int) -> float:
	return _base[(j + 1) * N + (i + 1)]


## Height offset (m) and paint at vertex (i, j) of this chunk; i, j may be -1..17.
func _edit(i: int, j: int) -> Vector2:
	if uncharted or world == null or not _any_edits:
		return Vector2.ZERO
	return world.vertex_edit(coord.x * RES + i, coord.y * RES + j)


func _edited(i: int, j: int) -> float:
	return _base[(j + 1) * N + (i + 1)] + _edit(i, j).x


## Smooth height (with edits) anywhere in the chunk.
func height_at(gen: TerrainGen, lx: float, lz: float) -> float:
	var base := gen.uncharted_height(coord, lx, lz) if uncharted else gen.height(coord, lx, lz, _features, _fields)
	return base + delta_at(lx, lz)


## Edit offset at a local position, interpolated between vertices.
func delta_at(lx: float, lz: float) -> float:
	if uncharted or world == null or not _any_edits:
		return 0.0
	var fx := clampf(lx / CELL, 0.0, RES)
	var fz := clampf(lz / CELL, 0.0, RES)
	var i := mini(int(fx), RES - 1)
	var j := mini(int(fz), RES - 1)
	var tx := fx - i
	var tz := fz - j
	var a := _edit(i, j).x
	var b := _edit(i + 1, j).x
	var c := _edit(i, j + 1).x
	var d := _edit(i + 1, j + 1).x
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


func paint_at(lx: float, lz: float) -> int:
	return int(_edit(clampi(roundi(lx / CELL), 0, RES), clampi(roundi(lz / CELL), 0, RES)).y)


## (Re)build terrain mesh, collision, water and plants from the caches plus
## the current edits. Pieces, landmark and plot lines are untouched.
func rebuild_ground() -> void:
	if _ground:
		_ground.queue_free()
	# most chunks are untouched: skip all edit lookups for them
	_any_edits = world != null and world.has_edits_near(coord)
	_ground = Node3D.new()
	_ground.name = "Ground"
	add_child(_ground)
	_build_terrain()
	rebuild_plants()


## Rebuild only the wild plants (after clearing or regrowing): cheap.
func rebuild_plants() -> void:
	if uncharted:
		return
	if _plants:
		_plants.queue_free()
	_any_edits = world != null and world.has_edits_near(coord)
	_plants = Node3D.new()
	_plants.name = "Plants"
	add_child(_plants)
	_build_props()


func _build_terrain() -> void:
	var hs := PackedFloat32Array()
	hs.resize(N * N)
	var paint := PackedInt32Array()
	paint.resize(N * N)
	var min_h := INF
	for j in N:
		for i in N:
			var e := _edit(i - 1, j - 1)
			var h := _base[j * N + i] + e.x
			hs[j * N + i] = h
			paint[j * N + i] = int(e.y)
			if i >= 1 and j >= 1 and i <= RES + 1 and j <= RES + 1:
				min_h = minf(min_h, h)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var vn := RES + 1
	for j in vn:
		for i in vn:
			var h := hs[(j + 1) * N + (i + 1)]
			var hl := hs[(j + 1) * N + i]
			var hr := hs[(j + 1) * N + i + 2]
			var hd := hs[j * N + i + 1]
			var hu := hs[(j + 2) * N + i + 1]
			var nrm := Vector3(hl - hr, 2.0 * CELL, hd - hu).normalized()
			var lx := i * CELL
			var lz := j * CELL
			verts.append(Vector3(lx, h, lz))
			norms.append(nrm)
			uvs.append(Vector2(lx, lz) / 4.0)
			var jit := HNoise.h01(coord.x * RES + i, coord.y * RES + j, _gen.world_seed ^ 0xABC)
			var pm := paint[(j + 1) * N + (i + 1)]
			if uncharted:
				cols.append(Color(0.12, 0.16, 0.2) * (0.9 + jit * 0.2))
			elif pm > 0 and pm != CLEARED and pm < MATERIAL_COLORS.size():
				var mc: Color = MATERIAL_COLORS[pm]
				if pm == 6:  # stone path: cobbled look
					jit = HNoise.h01(coord.x * RES + i, coord.y * RES + j, 77) * 1.6 - 0.3
				cols.append(mc * (0.9 + jit * 0.2))
			else:
				cols.append(_gen.color_for(h, nrm.y, _moist[j * vn + i], jit))
	for j in RES:
		for i in RES:
			var a := j * vn + i
			var b := a + 1
			var c := a + vn
			var d := c + 1
			if (i + j) % 2 == 0:
				idx.append_array([a, c, b, b, c, d])
			else:
				idx.append_array([a, c, d, a, d, b])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = PS2Mat.terrain
	_ground.add_child(mi)

	var faces := PackedVector3Array()
	faces.resize(idx.size())
	for k in idx.size():
		faces[k] = verts[idx[k]]
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	var body := StaticBody3D.new()
	body.set_meta("terrain", true)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	_ground.add_child(body)

	if min_h < 0.6:
		var water := MeshInstance3D.new()
		if _water_mesh == null:
			_water_mesh = PlaneMesh.new()   # one shared mesh for every chunk's water
			_water_mesh.size = Vector2(32, 32)
			_water_mesh.subdivide_width = 7
			_water_mesh.subdivide_depth = 7
		water.mesh = _water_mesh
		water.position = Vector3(16, TerrainGen.SEA, 16)
		water.material_override = PS2Mat.storm_water if uncharted else PS2Mat.water
		_ground.add_child(water)


func _build_props() -> void:
	PropMeshes.ensure()
	var by_kind := {}
	var detail := world.plant_detail if world else 1.0
	for p in _props:
		var pos: Vector3 = p[1]
		if detail < 1.0 and fposmod(sin(pos.x * 12.9898 + pos.z * 78.233) * 43758.5453, 1.0) > detail:
			continue   # "fewer plants" setting: drop a steady share of them
		if paint_at(pos.x, pos.z) > 0:
			continue   # painted ground has no wild plants
		var y := pos.y + delta_at(pos.x, pos.z)
		if y < 0.3:
			continue   # dug out or flooded
		var k: int = p[0]
		if not by_kind.has(k):
			by_kind[k] = []
		by_kind[k].append([k, Vector3(pos.x, y, pos.z), p[2], p[3]])
	var body: StaticBody3D = null
	for k in by_kind:
		var list: Array = by_kind[k]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = PropMeshes.meshes[k]
		mm.instance_count = list.size()
		for i in list.size():
			var p: Array = list[i]
			var pos: Vector3 = p[1]
			var sc: float = p[3]
			var bas := Basis(Vector3.UP, float(p[2])).scaled(Vector3.ONE * sc)
			mm.set_instance_transform(i, Transform3D(bas, pos - Vector3(0, 0.1, 0)))
			if PropMeshes.COLLIDE.has(k):
				if body == null:
					body = StaticBody3D.new()
					_plants.add_child(body)
				var cs := CollisionShape3D.new()
				var cyl := CylinderShape3D.new()
				cyl.radius = float(PropMeshes.COLLIDE[k]) * sc
				cyl.height = 3.0
				cs.shape = cyl
				cs.position = pos + Vector3(0, 1.4, 0)
				body.add_child(cs)
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = PS2Mat.foliage
		_plants.add_child(mmi)


func _build_landmark(gen: TerrainGen) -> void:
	var lm := gen.landmark_for(HNoise.fdiv(coord.x, Landmarks.REGION), HNoise.fdiv(coord.y, Landmarks.REGION))
	if not lm["ok"] or int(lm["cx"]) != coord.x or int(lm["cy"]) != coord.y:
		return
	landmark = lm
	var lx: float = lm["lx"]
	var lz: float = lm["lz"]
	var node := MeshInstance3D.new()
	node.mesh = PropMeshes.landmark_mesh(int(lm["type"]))
	node.material_override = PS2Mat.foliage
	node.position = Vector3(lx, height_at(gen, lx, lz) - 0.2, lz)
	add_child(node)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var tm: ConcavePolygonShape3D = node.mesh.create_trimesh_shape()
	tm.backface_collision = true
	cs.shape = tm
	body.add_child(cs)
	body.position = node.position
	add_child(body)
	var light := OmniLight3D.new()
	light.light_color = Color(0.5, 1.0, 0.9)
	light.omni_range = 18.0
	light.position = node.position + Vector3(0, 6, 0)
	add_child(light)


func set_pieces(list: Array) -> void:
	for id in piece_nodes.keys():
		piece_nodes[id].queue_free()
	piece_nodes.clear()
	for p in list:
		add_piece(p)


func add_piece(p: Dictionary, pop: bool = false) -> void:
	var id := int(p["id"])
	if piece_nodes.has(id):
		return
	var pos: Array = p["p"]
	var text := str(p.get("tx", ""))
	var node := Pieces.make_node(int(p["k"]), int(p["col"]), int(p["r"]), text, int(p.get("s", 0)), float(p.get("a", 0)))
	node.position = Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
	node.set_meta("piece_id", id)
	node.set_meta("chunk", coord)
	node.set_meta("owner", str(p.get("o", "")))
	node.set_meta("kind", int(p["k"]))
	node.set_meta("col", int(p["col"]))
	node.set_meta("rot", int(p["r"]))
	node.set_meta("text", text)
	node.set_meta("s", int(p.get("s", 0)))
	pieces_root.add_child(node)
	piece_nodes[id] = node
	if pop:
		_pop(node)


## A quick springy "pop" when a piece is placed. Only the visible parts
## scale: physics bodies mustn't be scaled.
func _pop(node: Node3D) -> void:
	for ch in node.get_children():
		if ch is MeshInstance3D or ch is Label3D:
			var vis := ch as Node3D
			var base := vis.scale
			vis.scale = base * 0.55
			var tw := vis.create_tween()
			tw.tween_property(vis, "scale", base * 1.08, 0.09).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			tw.tween_property(vis, "scale", base, 0.1).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)


func repaint_piece(id: int, col: int) -> void:
	if not piece_nodes.has(id):
		return
	var node: Node3D = piece_nodes[id]
	var mi := node.get_node_or_null("Mesh") as MeshInstance3D
	if mi:
		var k := int(node.get_meta("kind"))
		mi.mesh = Pieces.mesh(k, col, Pieces.is_off(k, int(node.get_meta("s", 0))), int(node.get_meta("stage", -1)))
	var wmi := node.get_node_or_null("WaterMesh") as MeshInstance3D
	if wmi:
		wmi.mesh = Pieces.water_mesh(k, col)
	node.set_meta("col", col)


## A Photo Frame got a new picture.
func set_frame_photo(id: int, photo: String) -> void:
	if not piece_nodes.has(id):
		return
	var node: Node3D = piece_nodes[id]
	node.set_meta("text", photo)
	var pic := node.get_node_or_null("Picture") as MeshInstance3D
	if pic and Photos.inst:
		Photos.inst.show_on(pic, photo)


## An interactive piece changed state (door opened, lamp switched off...).
func set_piece_state(id: int, s: int) -> void:
	if not piece_nodes.has(id):
		return
	var node: Node3D = piece_nodes[id]
	node.set_meta("s", s)
	Pieces.apply_state(node, int(node.get_meta("kind")), int(node.get_meta("col")), s, true)


## Plot outline: a coloured line around the chunk's edge, hugging the ground.
var _claim_lines: MeshInstance3D

func set_claim(info, gen: TerrainGen, visible_now: bool) -> void:
	if _claim_lines:
		_claim_lines.queue_free()
		_claim_lines = null
	if info == null or uncharted:
		return
	var col := Color(0.3, 1.0, 0.6) if bool(info.get("can", false)) else Color(1.0, 0.45, 0.3)
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINES)
	var pts: Array = []
	for i in 17:
		pts.append(Vector2(i * 2.0, 0.0))
	for i in range(1, 17):
		pts.append(Vector2(32.0, i * 2.0))
	for i in range(15, -1, -1):
		pts.append(Vector2(i * 2.0, 32.0))
	for i in range(15, -1, -1):
		pts.append(Vector2(0.0, i * 2.0))
	for k in pts.size() - 1:
		var a: Vector2 = pts[k]
		var b: Vector2 = pts[k + 1]
		for lift in [0.25, 0.9]:
			im.surface_set_color(col)
			im.surface_add_vertex(Vector3(a.x, maxf(height_at(gen, a.x, a.y), 0.0) + lift, a.y))
			im.surface_set_color(col)
			im.surface_add_vertex(Vector3(b.x, maxf(height_at(gen, b.x, b.y), 0.0) + lift, b.y))
	im.surface_end()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	_claim_lines = MeshInstance3D.new()
	_claim_lines.mesh = im
	_claim_lines.material_override = m
	_claim_lines.visible = visible_now
	add_child(_claim_lines)


func show_claim(v: bool) -> void:
	if _claim_lines:
		_claim_lines.visible = v


func remove_piece(id: int) -> void:
	if piece_nodes.has(id):
		piece_nodes[id].queue_free()
		piece_nodes.erase(id)


## A garden piece was watered: it counts as planted earlier now.
func set_planted(id: int, planted: float) -> void:
	if not piece_nodes.has(id):
		return
	var node: Node3D = piece_nodes[id]
	node.set_meta("a", planted)
	if Pieces.update_growth(node, int(node.get_meta("kind")), int(node.get_meta("col"))):
		_pop(node)
