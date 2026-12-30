class_name World
extends Node3D
## Streams chunks around the player and keeps coordinates small.
##
## Floating origin: chunk coordinates are integers; `origin` is the chunk
## sitting at the scene's (0,0,0). Every 3D node in the world lives under
## this node, and when the player wanders more than 256 m from the scene
## origin everything is shifted back. Floats therefore never hold large
## numbers, so physics and rendering are as precise a billion chunks out as
## they are at spawn.

signal chunk_status_changed(c: Vector2i, uncharted: bool)
signal changed(c: Vector2i)   # something was built, removed, repainted or dug here (for the minimap)

const CHUNK := 32.0
const REBASE_DIST := 256.0
const BUILD_BUDGET_MS := 4

# chunk generation runs on worker threads; only node creation is on the main thread
var _jobs := {}         # Vector2i -> {"task": id, "uncharted": bool, "out": {}}
var _max_jobs := 2
var _fcache := {}       # Vector2i -> [features, fields] for chunks that aren't loaded (main thread only)

var gen: TerrainGen
var net: NetClient
var origin := Vector2i.ZERO
var view_radius := 5
var server_view := 5         # the most the server sends; view_radius can be lower
var plant_detail := 1.0      # share of plants drawn (performance setting)

var chunks := {}        # Vector2i -> WorldChunk
var status := {}        # Vector2i -> "open" | "uncharted"
var pieces := {}        # Vector2i -> Array of piece dicts
var requested := {}     # Vector2i -> time requested (msec)
var claims := {}        # Vector2i -> {owner, mine, can} for claimed chunks
var edits := {}         # Vector2i -> {"h": PackedInt32Array(289) cm, "p": PackedInt32Array(289)}
var _dirty := {}        # chunks whose ground needs rebuilding after edits
var _last_rebuild := {} # Vector2i -> msec
var show_claims := false
var _req_cooldown := 0.0


func setup(p_seed: int, p_net: NetClient, radius: int) -> void:
	_finish_jobs()
	gen = TerrainGen.new(p_seed)
	_max_jobs = clampi(OS.get_processor_count() - 1, 2, 6)
	net = p_net
	view_radius = clampi(radius, 2, 10)
	server_view = view_radius
	PS2Mat.ensure()
	PropMeshes.ensure()


## Performance settings. Distance never exceeds what the server sends.
func set_view_distance(level: int) -> void:
	view_radius = server_view if level >= 2 else mini(server_view, 3 + level)


func set_plant_detail(v: float) -> void:
	if is_equal_approx(v, plant_detail):
		return
	plant_detail = clampf(v, 0.1, 1.0)
	for c in chunks:
		if int(_dirty.get(c, 0)) < 1:
			_dirty[c] = 1   # plants only


func jobs_running() -> int:
	return _jobs.size()


func _finish_jobs() -> void:
	for c in _jobs:
		WorkerThreadPool.wait_for_task_completion(int(_jobs[c]["task"]))
	_jobs.clear()


func _exit_tree() -> void:
	_finish_jobs()


## Features + coarse fields for a chunk, cached, for height queries outside
## loaded chunks (teleports, brushes at the edge of view).
func _gen_ctx(c: Vector2i) -> Array:
	if not _fcache.has(c):
		if _fcache.size() > 64:
			_fcache.clear()
		_fcache[c] = [gen.nearby_features(c), gen.fields_for(c)]
	return _fcache[c]


func has_edits_near(c: Vector2i) -> bool:
	if edits.is_empty():
		return false
	for dx in [-1, 0, 1]:
		for dz in [-1, 0, 1]:
			if edits.has(c + Vector2i(dx, dz)):
				return true
	return false


func clear_all() -> void:
	_finish_jobs()
	_fcache.clear()
	for c in chunks:
		chunks[c].queue_free()
	chunks.clear()
	status.clear()
	pieces.clear()
	requested.clear()
	claims.clear()
	edits.clear()
	_dirty.clear()


# ------------------------------------------------------------ coordinates

func chunk_to_local(c: Vector2i, p: Vector3) -> Vector3:
	return Vector3(float(c.x - origin.x) * CHUNK + p.x, p.y, float(c.y - origin.y) * CHUNK + p.z)


## Returns [chunk: Vector2i, local: Vector3] for a scene-space position.
func local_to_chunk(pos: Vector3) -> Array:
	var sx := floori(pos.x / CHUNK)
	var sz := floori(pos.z / CHUNK)
	var c := origin + Vector2i(sx, sz)
	return [c, Vector3(pos.x - sx * CHUNK, pos.y, pos.z - sz * CHUNK)]


func is_uncharted(c: Vector2i) -> bool:
	return status.get(c, "") == "uncharted"


func ground_height(c: Vector2i, lx: float, lz: float) -> float:
	if is_uncharted(c):
		return gen.uncharted_height(c, lx, lz)
	if chunks.has(c):
		return chunks[c].height_at(gen, lx, lz)
	var ctx := _gen_ctx(c)
	return gen.height(c, lx, lz, ctx[0], ctx[1])


# ------------------------------------------------------------ terrain edits
# Vertices are addressed globally: vertex (gx, gz) sits at chunk
# (gx div 16, gz div 16), 2 m apart. Edge vertices belong to two (corners
# to four) chunks and every copy is kept identical.

const VRES := 16
const VN := 17


static func _vertex_owners(gx: int, gz: int) -> Array:
	var out: Array = []
	var cx := HNoise.fdiv(gx, VRES)
	var cz := HNoise.fdiv(gz, VRES)
	var i := gx - cx * VRES
	var j := gz - cz * VRES
	var xs := [[cx, i]]
	if i == 0:
		xs.append([cx - 1, VRES])
	var zs := [[cz, j]]
	if j == 0:
		zs.append([cz - 1, VRES])
	for x in xs:
		for z in zs:
			out.append([Vector2i(x[0], z[0]), int(z[1]) * VN + int(x[1])])
	return out


## Height offset (m) and paint for a global vertex.
func vertex_edit(gx: int, gz: int) -> Vector2:
	for o in _vertex_owners(gx, gz):
		var e = edits.get(o[0])
		if e != null:
			var k: int = o[1]
			return Vector2(float(e["h"][k]) / 100.0, float(e["p"][k]))
	return Vector2.ZERO


## Procedural height of a global vertex (no edits).
func vertex_base(gx: int, gz: int) -> float:
	var cx := HNoise.fdiv(gx, VRES)
	var cz := HNoise.fdiv(gz, VRES)
	var c := Vector2i(cx, cz)
	var i := gx - cx * VRES
	var j := gz - cz * VRES
	if chunks.has(c):
		return chunks[c].base_at(i, j)
	var ctx := _gen_ctx(c)
	return gen.height(c, i * 2.0, j * 2.0, ctx[0], ctx[1])


func vertex_height(gx: int, gz: int) -> float:
	return vertex_base(gx, gz) + vertex_edit(gx, gz).x


## Cheap ground height at a scene position: bilinear between the (edited)
## terrain vertices, matching the rendered mesh closely.
func fast_height(pos: Vector3) -> float:
	var cl := local_to_chunk(pos)
	var c: Vector2i = cl[0]
	var lp: Vector3 = cl[1]
	var fx := lp.x / 2.0
	var fz := lp.z / 2.0
	var i := clampi(int(fx), 0, VRES - 1)
	var j := clampi(int(fz), 0, VRES - 1)
	var tx := fx - i
	var tz := fz - j
	var gx := c.x * VRES + i
	var gz := c.y * VRES + j
	var a := vertex_height(gx, gz)
	var b := vertex_height(gx + 1, gz)
	var cc := vertex_height(gx, gz + 1)
	var d := vertex_height(gx + 1, gz + 1)
	return lerpf(lerpf(a, b, tx), lerpf(cc, d, tx), tz)


func vertex_chunk(gx: int, gz: int) -> Vector2i:
	return Vector2i(HNoise.fdiv(gx, VRES), HNoise.fdiv(gz, VRES))


## Scene position of a global vertex at height y.
func vertex_to_local(gx: int, gz: int, y: float) -> Vector3:
	var c := vertex_chunk(gx, gz)
	return chunk_to_local(c, Vector3((gx - c.x * VRES) * 2.0, y, (gz - c.y * VRES) * 2.0))


func set_vertex(gx: int, gz: int, h_cm: int, paint: int) -> void:
	# Only plants changed (clearing / regrowing, same height)? Then the
	# chunks just rebuild their plants, which is much cheaper than ground.
	var owners := _vertex_owners(gx, gz)
	var old_h := 0
	var old_p := 0
	var first = edits.get(owners[0][0])
	if first != null:
		old_h = int(first["h"][owners[0][1]])
		old_p = int(first["p"][owners[0][1]])
	var plants_only := old_h == h_cm and (old_p == 0 or old_p == WorldChunk.CLEARED) and (paint == 0 or paint == WorldChunk.CLEARED)
	if not plants_only:
		changed.emit(owners[0][0])
	for o in owners:
		var c: Vector2i = o[0]
		if not edits.has(c):
			var hz := PackedInt32Array()
			hz.resize(VN * VN)
			var pz := PackedInt32Array()
			pz.resize(VN * VN)
			edits[c] = {"h": hz, "p": pz}
		var e: Dictionary = edits[c]
		var ha: PackedInt32Array = e["h"]
		var pa: PackedInt32Array = e["p"]
		ha[o[1]] = h_cm
		pa[o[1]] = paint
		e["h"] = ha   # packed arrays are values: write back
		e["p"] = pa
	if plants_only:
		for o in owners:
			var c: Vector2i = o[0]
			if chunks.has(c) and int(_dirty.get(c, 0)) < 1:
				_dirty[c] = 1
		return
	# rebuild every loaded chunk whose mesh (incl. normal margin) uses this vertex
	for dx in [-1, 0, 1]:
		for dz in [-1, 0, 1]:
			var c := vertex_chunk(gx + dx, gz + dz)
			if chunks.has(c):
				_dirty[c] = 2


func on_terrain(msg: Dictionary) -> void:
	for v in msg.get("v", []):
		set_vertex(int(v[0]), int(v[1]), int(v[2]), int(v[3]))


func _store_edits(c: Vector2i, te) -> void:
	if te is Dictionary and te.get("h") is Array and (te["h"] as Array).size() == VN * VN:
		edits[c] = {"h": PackedInt32Array(te["h"]), "p": PackedInt32Array(te.get("p", []))}
		if (edits[c]["p"] as PackedInt32Array).size() != VN * VN:
			var pz := PackedInt32Array()
			pz.resize(VN * VN)
			edits[c]["p"] = pz
	else:
		edits.erase(c)


func _rebuild_dirty() -> void:
	if _dirty.is_empty():
		return
	var now := Time.get_ticks_msec()
	var done := 0
	for c in _dirty.keys():
		var level := int(_dirty[c])
		if now - int(_last_rebuild.get(c, 0)) < (40 if level == 1 else 120):
			continue
		_dirty.erase(c)
		if chunks.has(c):
			if level == 1:
				chunks[c].rebuild_plants()
			else:
				chunks[c].rebuild_ground()
			_last_rebuild[c] = now
			done += 1
			if done >= 4:
				return


func has_chunk(c: Vector2i) -> bool:
	return chunks.has(c)


# ------------------------------------------------------------ streaming

func update_around(scene_pos: Vector3, delta: float) -> void:
	if gen == null:
		return
	if absf(scene_pos.x) > REBASE_DIST or absf(scene_pos.z) > REBASE_DIST:
		_rebase(Vector2i(floori(scene_pos.x / CHUNK), floori(scene_pos.z / CHUNK)))
		return
	var here: Vector2i = local_to_chunk(scene_pos)[0]
	_rebuild_dirty()
	_request_missing(here, delta)
	_build_some(here)
	_unload_far(here)


func _rebase(shift: Vector2i) -> void:
	origin += shift
	var off := Vector3(shift.x * CHUNK, 0, shift.y * CHUNK)
	for child in get_children():
		if child is Node3D:
			(child as Node3D).position -= off
		if child.has_method("on_origin_shift"):
			child.on_origin_shift(off)


## Jump the origin straight to a far chunk (teleports). Chunk nodes are
## dropped and rebuilt; other nodes get repositioned by their owners.
func recenter(c: Vector2i) -> void:
	for k in chunks:
		chunks[k].queue_free()
	chunks.clear()
	origin = c


func _ring(here: Vector2i, r: int) -> Array:
	var out: Array = []
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			out.append(here + Vector2i(dx, dz))
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return (a - here).length_squared() < (b - here).length_squared())
	return out


func _request_missing(here: Vector2i, delta: float) -> void:
	_req_cooldown -= delta
	if _req_cooldown > 0.0 or net == null:
		return
	var now := Time.get_ticks_msec()
	var want: Array = []
	for c in _ring(here, view_radius):
		if status.has(c):
			continue
		if requested.has(c) and now - int(requested[c]) < 4000:
			continue
		requested[c] = now
		want.append([c.x, c.y])
		if want.size() >= 48:
			break
	if not want.is_empty():
		net.send({"t": "chunks", "chunks": want})
		_req_cooldown = 0.25


func backoff() -> void:
	_req_cooldown = 1.5


func _build_some(here: Vector2i) -> void:
	var start := Time.get_ticks_msec()
	# 1) turn finished jobs into chunk nodes (main thread, cheap)
	for c in _jobs.keys():
		var job: Dictionary = _jobs[c]
		var task: int = job["task"]
		if not WorkerThreadPool.is_task_completed(task):
			continue
		WorkerThreadPool.wait_for_task_completion(task)
		_jobs.erase(c)
		var data: Dictionary = job["out"]
		var want: bool = status.has(c) and not chunks.has(c) and (status[c] == "uncharted") == bool(job["uncharted"])
		var d: Vector2i = c - here
		if not want or maxi(absi(d.x), absi(d.y)) > view_radius + 1 or data.is_empty():
			continue
		var ch := WorldChunk.new()
		ch.build(gen, c, bool(job["uncharted"]), self, data)
		ch.position = Vector3(float(c.x - origin.x) * CHUNK, 0, float(c.y - origin.y) * CHUNK)
		add_child(ch)
		chunks[c] = ch
		ch.set_pieces(pieces.get(c, []))
		if claims.has(c):
			ch.set_claim(claims[c], gen, show_claims)
		if Time.get_ticks_msec() - start > BUILD_BUDGET_MS:
			break
	# 2) start new jobs for the nearest missing chunks
	if _jobs.size() >= _max_jobs:
		return
	for c in _ring(here, view_radius):
		if chunks.has(c) or _jobs.has(c) or not status.has(c):
			continue
		var unc: bool = status[c] == "uncharted"
		var out := {}
		var g := gen
		var cc: Vector2i = c
		var task := WorkerThreadPool.add_task(func() -> void:
			out.merge(WorldChunk.compute(g, cc, unc)), false, "chunk")
		_jobs[c] = {"task": task, "uncharted": unc, "out": out}
		if _jobs.size() >= _max_jobs:
			return


func _unload_far(here: Vector2i) -> void:
	var drop: Array = []
	for c in chunks:
		var d: Vector2i = c - here
		if maxi(absi(d.x), absi(d.y)) > view_radius + 2:
			drop.append(c)
	for c in drop:
		chunks[c].queue_free()
		chunks.erase(c)
	# forget status far away so memory stays flat on endless journeys
	if status.size() > 4000:
		for c in status.keys():
			var d: Vector2i = c - here
			if maxi(absi(d.x), absi(d.y)) > view_radius + 6:
				status.erase(c)
				pieces.erase(c)
				requested.erase(c)
				claims.erase(c)
				edits.erase(c)


# ------------------------------------------------------------ server data

func on_chunk(msg: Dictionary) -> void:
	var cc: Array = msg["c"]
	var c := Vector2i(int(cc[0]), int(cc[1]))
	var s := str(msg.get("s", "open"))
	var old := str(status.get(c, ""))
	status[c] = s
	pieces[c] = msg.get("p", [])
	requested.erase(c)
	_store_claim(c, msg.get("claim"))
	var had := edits.has(c)
	_store_edits(c, msg.get("te"))
	if chunks.has(c) and (had or edits.has(c)) and old == s:
		_dirty[c] = true
	if chunks.has(c):
		if old != s:
			chunks[c].queue_free()
			chunks.erase(c)
		else:
			chunks[c].set_pieces(pieces[c])
			chunks[c].set_claim(claims.get(c), gen, show_claims)
	chunk_status_changed.emit(c, s == "uncharted")


func on_piece(msg: Dictionary) -> void:
	if msg.get("c") is Array and (msg["c"] as Array).size() == 2:
		changed.emit(Vector2i(int(msg["c"][0]), int(msg["c"][1])))
	var cc: Array = msg["c"]
	var c := Vector2i(int(cc[0]), int(cc[1]))
	var p: Dictionary = msg["piece"]
	if not pieces.has(c):
		pieces[c] = []
	pieces[c].append(p)
	if chunks.has(c):
		chunks[c].add_piece(p, true)


func on_frame(msg: Dictionary) -> void:
	var cc: Array = msg["c"]
	var c := Vector2i(int(cc[0]), int(cc[1]))
	var id := int(msg["id"])
	var photo := str(msg.get("photo", ""))
	for p in pieces.get(c, []):
		if int(p["id"]) == id:
			p["tx"] = photo
	if chunks.has(c):
		chunks[c].set_frame_photo(id, photo)


func on_pstate(msg: Dictionary) -> void:
	var cc: Array = msg["c"]
	var c := Vector2i(int(cc[0]), int(cc[1]))
	var id := int(msg["id"])
	var s := int(msg.get("s", 0))
	for p in pieces.get(c, []):
		if int(p["id"]) == id:
			p["s"] = s
	if chunks.has(c):
		chunks[c].set_piece_state(id, s)


## A garden piece was watered ("grow"): it counts as planted earlier.
func on_grow(msg: Dictionary) -> void:
	Garden.sync(float(msg.get("now", 0)))
	var cc: Array = msg["c"]
	var c := Vector2i(int(cc[0]), int(cc[1]))
	var id := int(msg["id"])
	var a := float(msg.get("a", 0))
	for p in pieces.get(c, []):
		if int(p["id"]) == id:
			p["a"] = a
	if chunks.has(c):
		chunks[c].set_planted(id, a)


var _grow_t := 0.0

## Every so often, garden pieces that have reached a new stage are redrawn.
func _check_gardens(delta: float) -> void:
	_grow_t -= delta
	if _grow_t > 0.0:
		return
	_grow_t = 20.0
	for n in get_tree().get_nodes_in_group("garden"):
		var body := n as Node3D
		if body and body.is_inside_tree() and body.has_meta("kind"):
			Pieces.update_growth(body, int(body.get_meta("kind")), int(body.get_meta("col")))


func on_repaint(msg: Dictionary) -> void:
	if msg.get("c") is Array and (msg["c"] as Array).size() == 2:
		changed.emit(Vector2i(int(msg["c"][0]), int(msg["c"][1])))
	var cc: Array = msg["c"]
	var c := Vector2i(int(cc[0]), int(cc[1]))
	var id := int(msg["id"])
	var col := int(msg["col"])
	for p in pieces.get(c, []):
		if int(p["id"]) == id:
			p["col"] = col
	if chunks.has(c):
		chunks[c].repaint_piece(id, col)


func on_claim(msg: Dictionary) -> void:
	var cc: Array = msg["c"]
	var c := Vector2i(int(cc[0]), int(cc[1]))
	_store_claim(c, msg.get("claim"))
	if chunks.has(c):
		chunks[c].set_claim(claims.get(c), gen, show_claims)


func _store_claim(c: Vector2i, info) -> void:
	if info is Dictionary:
		claims[c] = info
	else:
		claims.erase(c)


func can_build(c: Vector2i) -> bool:
	if is_uncharted(c) or not status.has(c):
		return false
	return not claims.has(c) or bool(claims[c].get("can", false))


func set_show_claims(v: bool) -> void:
	show_claims = v
	for c in chunks:
		chunks[c].show_claim(v)


## Every loaded piece as [chunk, piece dict, scene position].
func all_pieces() -> Array:
	var out: Array = []
	for c in pieces:
		for p in pieces[c]:
			var pp: Array = p["p"]
			out.append([c, p, chunk_to_local(c, Vector3(float(pp[0]), float(pp[1]), float(pp[2])))])
	return out


func on_unpiece(msg: Dictionary) -> void:
	if msg.get("c") is Array and (msg["c"] as Array).size() == 2:
		changed.emit(Vector2i(int(msg["c"][0]), int(msg["c"][1])))
	var cc: Array = msg["c"]
	var c := Vector2i(int(cc[0]), int(cc[1]))
	var id := int(msg["id"])
	if pieces.has(c):
		pieces[c] = pieces[c].filter(func(p: Dictionary) -> bool: return int(p["id"]) != id)
	if chunks.has(c):
		chunks[c].remove_piece(id)


## Landmark the player is standing next to (or {}).
func landmark_near(scene_pos: Vector3, radius: float) -> Dictionary:
	var here: Vector2i = local_to_chunk(scene_pos)[0]
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var c := here + Vector2i(dx, dz)
			if not chunks.has(c):
				continue
			var lm: Dictionary = chunks[c].landmark
			if lm.is_empty():
				continue
			var lp := chunk_to_local(c, Vector3(float(lm["lx"]), 0, float(lm["lz"])))
			if Vector2(lp.x - scene_pos.x, lp.z - scene_pos.z).length() < radius:
				return lm
	return {}


func _process(delta: float) -> void:
	_check_gardens(delta)
