class_name Wildlife
extends Node
## The collection journal's critters: shells and crabs on the beaches, fish
## in the shallows, flowers inland, birds overhead. Where they live comes
## from the world seed, so everybody finds the same parrot in the same
## place. A few only show up at night, and a few only live far from the
## middle of the world, for the people who keep swimming.
##
## Critters are only made for the chunks right around you and hang off
## their chunk's node, so they ride along with the floating origin.

const RADIUS := 2               # chunks around you that get critters
const SLOTS := 4                # chances of a critter per chunk
const ANIMATE_RANGE := 60.0

# hab: where it lives. shore = the wet sand line, water = the shallows,
# land = inland, sky = flying over land, sea_sky = flying over the shore.
# w = how common; min = only this far (m) from the middle of the world.
const SPECIES := [
	{"id": "cowrie", "name": "Cowrie", "cat": "shell", "hab": "shore", "w": 6, "col": Color(0.95, 0.85, 0.7)},
	{"id": "conch", "name": "Conch", "cat": "shell", "hab": "shore", "w": 5, "col": Color(1.0, 0.7, 0.6)},
	{"id": "starfish", "name": "Starfish", "cat": "shell", "hab": "shore", "w": 5, "col": Color(1.0, 0.45, 0.3)},
	{"id": "sand_dollar", "name": "Sand Dollar", "cat": "shell", "hab": "shore", "w": 2, "col": Color(0.92, 0.9, 0.8)},
	{"id": "hermit_crab", "name": "Hermit Crab", "cat": "shell", "hab": "shore", "w": 2, "col": Color(0.85, 0.35, 0.25)},
	{"id": "golden_cowrie", "name": "Golden Cowrie", "cat": "shell", "hab": "shore", "w": 3, "min": 3000.0, "col": Color(1.4, 1.1, 0.4)},
	{"id": "glass_nautilus", "name": "Glass Nautilus", "cat": "shell", "hab": "shore", "w": 3, "min": 300000.0, "col": Color(0.7, 1.3, 1.4)},
	{"id": "clownfish", "name": "Clownfish", "cat": "fish", "hab": "water", "w": 6, "col": Color(1.0, 0.5, 0.1)},
	{"id": "blue_tang", "name": "Blue Tang", "cat": "fish", "hab": "water", "w": 6, "col": Color(0.2, 0.4, 1.0)},
	{"id": "parrotfish", "name": "Parrotfish", "cat": "fish", "hab": "water", "w": 3, "col": Color(0.3, 0.9, 0.6)},
	{"id": "sea_turtle", "name": "Sea Turtle", "cat": "fish", "hab": "water", "w": 2, "col": Color(0.35, 0.5, 0.3)},
	{"id": "manta_ray", "name": "Manta Ray", "cat": "fish", "hab": "water", "w": 3, "min": 3000.0, "col": Color(0.25, 0.25, 0.32)},
	{"id": "coelacanth", "name": "Coelacanth", "cat": "fish", "hab": "water", "w": 3, "min": 30000.0, "col": Color(0.3, 0.35, 0.55)},
	{"id": "hibiscus", "name": "Hibiscus", "cat": "flower", "hab": "land", "w": 6, "col": Color(1.0, 0.25, 0.3)},
	{"id": "plumeria", "name": "Plumeria", "cat": "flower", "hab": "land", "w": 6, "col": Color(1.0, 0.95, 0.75)},
	{"id": "orchid", "name": "Orchid", "cat": "flower", "hab": "land", "w": 2, "col": Color(0.8, 0.5, 1.0)},
	{"id": "bird_of_paradise", "name": "Bird of Paradise", "cat": "flower", "hab": "land", "w": 2, "col": Color(1.0, 0.6, 0.1)},
	{"id": "moonflower", "name": "Moonflower", "cat": "flower", "hab": "land", "w": 3, "night": true, "col": Color(1.3, 1.3, 1.4)},
	{"id": "rafflesia", "name": "Rafflesia", "cat": "flower", "hab": "land", "w": 3, "min": 3000.0, "col": Color(0.75, 0.2, 0.15)},
	{"id": "seagull", "name": "Seagull", "cat": "bird", "hab": "sea_sky", "w": 6, "col": Color(0.95, 0.95, 0.95)},
	{"id": "parrot", "name": "Parrot", "cat": "bird", "hab": "sky", "w": 5, "col": Color(0.2, 0.8, 0.3)},
	{"id": "toucan", "name": "Toucan", "cat": "bird", "hab": "sky", "w": 2, "col": Color(0.15, 0.15, 0.18)},
	{"id": "hummingbird", "name": "Hummingbird", "cat": "bird", "hab": "sky", "w": 2, "col": Color(0.3, 0.9, 0.9)},
	{"id": "night_heron", "name": "Night Heron", "cat": "bird", "hab": "sea_sky", "w": 3, "night": true, "col": Color(0.45, 0.5, 0.6)},
	{"id": "albatross", "name": "Albatross", "cat": "bird", "hab": "sea_sky", "w": 3, "min": 30000.0, "col": Color(0.98, 0.98, 0.95)},
]
const CATS := ["bird", "fish", "shell", "flower"]
const CAT_NAMES := {"bird": "Birds", "fish": "Fish", "shell": "Shells & crabs", "flower": "Flowers"}
const REACH := {"bird": 14.0, "fish": 6.0, "shell": 3.0, "flower": 3.0}

var world: World
var player: LocalPlayer
var net: NetClient
var sky: SkyCycle
var seen := {}                  # species id -> true
var active := true              # the server can turn critters off (/critters off)

var _made := {}                 # chunk -> Array of critter nodes
var _made_on := {}              # chunk -> the WorldChunk node they hang off (chunks get rebuilt)
var _t := 0.0
var _scan_t := 0.0
static var _meshes := {}


static func info(id: String) -> Dictionary:
	for sp in SPECIES:
		if sp["id"] == id:
			return sp
	return {}


func clear() -> void:
	for c in _made:
		for n in _made[c]:
			if is_instance_valid(n):
				n.queue_free()
	_made.clear()
	_made_on.clear()


## Note a critter down in your journal (the server checks it and answers
## with "spotted").
func spot(node: Node3D) -> void:
	var id := str(node.get_meta("sp"))
	if seen.has(id):
		return
	var cl := world.local_to_chunk(world.to_local(node.global_position))
	var c: Vector2i = cl[0]
	var lp: Vector3 = cl[1]
	net.send({"t": "spot", "text": id, "c": [c.x, c.y], "p": [snappedf(lp.x, 0.01), snappedf(lp.y, 0.01), snappedf(lp.z, 0.01)]})


## The critter you're best placed to note down: [node, score] or [null, INF].
## Score is on the same scale as Interactive's, so they can be compared.
func best_target(chest: Vector3, look: Vector3) -> Array:
	var best: Node3D = null
	var best_score := INF
	for c in _made:
		for n in _made[c]:
			if not is_instance_valid(n):
				continue   # its chunk was just rebuilt; the next refresh tidies up
			var node := n as Node3D
			if not node.visible:
				continue
			var reach: float = REACH[str(node.get_meta("cat"))]
			var to := node.global_position - chest
			var dist := to.length()
			if dist > reach:
				continue
			var facing := look.dot(to / maxf(dist, 0.01))
			if facing < 0.55:
				continue   # you have to look at it
			var score := dist / reach * 2.8 * (1.6 - facing)
			if score < best_score:
				best_score = score
				best = node
	return [best, best_score]


func _process(delta: float) -> void:
	if world == null or player == null or world.gen == null:
		return
	if not active:
		if not _made.is_empty():
			clear()
		return
	_t += delta
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = 0.5
		_refresh()
	_animate()


func _refresh() -> void:
	var here: Vector2i = player.current_chunk()[0]
	for c in _made.keys():
		var d: Vector2i = c - here
		# gone out of range, unloaded, or rebuilt (a teleport rebuilds every chunk)
		if maxi(absi(d.x), absi(d.y)) > RADIUS + 1 or world.chunks.get(c) != _made_on.get(c):
			for n in _made[c]:
				if is_instance_valid(n):
					n.queue_free()
			_made.erase(c)
			_made_on.erase(c)
	for dx in range(-RADIUS, RADIUS + 1):
		for dz in range(-RADIUS, RADIUS + 1):
			var c := here + Vector2i(dx, dz)
			if not _made.has(c) and world.chunks.has(c):
				_made[c] = _populate(c, world.chunks[c])
				_made_on[c] = world.chunks[c]
	var night := sky != null and sky.daylight < 0.35
	for c in _made:
		for n in _made[c]:
			if is_instance_valid(n) and bool(n.get_meta("night", false)):
				n.visible = night


func _habitat(h: float) -> String:
	if h > TerrainGen.SEA - 0.5 and h < TerrainGen.SEA + 0.9:
		return "shore"
	if h <= TerrainGen.SEA - 1.2 and h > TerrainGen.SEA - 9.0:
		return "water"
	if h >= TerrainGen.SEA + 1.4:
		return "land"
	return ""


func _populate(c: Vector2i, ch: WorldChunk) -> Array:
	var out: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = (world.gen.world_seed * 73856093) ^ (c.x * 19349663) ^ (c.y * 83492791) ^ 0x5eed5
	for slot in SLOTS:
		var roll := rng.randf()
		var lx := rng.randf_range(2.0, 30.0)
		var lz := rng.randf_range(2.0, 30.0)
		var pick := rng.randf()
		var flier := rng.randf() < 0.35
		if roll > 0.5:
			continue
		var h := ch.height_at(world.gen, lx, lz)
		var hab := _habitat(h)
		if hab == "":
			continue
		if flier and hab != "water":
			hab = "sea_sky" if hab == "shore" else "sky"
		var from_middle := Vector2(c.x * 32.0 + lx, c.y * 32.0 + lz).length()
		var options: Array = []
		var total := 0.0
		for sp in SPECIES:
			if sp["hab"] == hab and from_middle >= float(sp.get("min", 0.0)):
				options.append(sp)
				total += float(sp["w"])
		if options.is_empty():
			continue
		var r := pick * total
		var chosen: Dictionary = options[0]
		for sp in options:
			r -= float(sp["w"])
			if r <= 0.0:
				chosen = sp
				break
		var node := _make_node(chosen)
		var y := h
		match str(chosen["cat"]):
			"fish":
				y = lerpf(h, -1.4, 0.5)
			"bird":
				y = maxf(h, TerrainGen.SEA) + 5.0 + rng.randf() * 3.0
		node.position = Vector3(lx, y, lz)
		node.set_meta("home", node.position)
		node.set_meta("phase", rng.randf() * TAU)
		ch.add_child(node)
		out.append(node)
	return out


## A critter to show on its own (the fish you just caught).
func make_display(sp: Dictionary) -> Node3D:
	var n := _make_node(sp)
	for l in n.find_children("*", "OmniLight3D", true, false):
		l.queue_free()
	return n


func _make_node(sp: Dictionary) -> Node3D:
	var root := Node3D.new()
	root.set_meta("sp", sp["id"])
	root.set_meta("cat", sp["cat"])
	root.set_meta("night", bool(sp.get("night", false)))
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = _mesh(sp)
	mi.material_override = PS2Mat.foliage
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
	if sp["cat"] == "bird":
		for side in [-1.0, 1.0]:
			var w := MeshInstance3D.new()
			w.name = "WingL" if side < 0 else "WingR"
			w.mesh = _wing(sp, side)
			w.material_override = PS2Mat.foliage
			root.add_child(w)
	if float(sp.get("min", 0.0)) >= 3000.0 or bool(sp.get("night", false)):
		# the special ones shimmer a little, so you can find them
		var li := OmniLight3D.new()
		li.light_color = (sp["col"] as Color).lightened(0.3)
		li.omni_range = 3.0
		li.light_energy = 0.6
		li.position.y = 0.4
		root.add_child(li)
	return root


func _mesh(sp: Dictionary) -> ArrayMesh:
	var id: String = sp["id"]
	if _meshes.has(id):
		return _meshes[id]
	PropMeshes.ensure()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var col: Color = sp["col"]
	var dark := col.darkened(0.35)
	match str(sp["cat"]):
		"shell":
			match id:
				"starfish":
					PropMeshes.blob(st, Vector3(0, 0.02, 0), Vector3(0.04, 0.02, 0.04), col, 0)
					for k in 5:
						var a := TAU * k / 5.0
						for r in [0.05, 0.09, 0.125]:
							PropMeshes.blob(st, Vector3(cos(a) * r, 0.015, sin(a) * r), Vector3(0.028, 0.015, 0.028), col, k)
				"sand_dollar":
					PropMeshes.prism(st, Vector3.ZERO, Vector3(0, 0.02, 0), 0.1, 0.1, 10, col, col)
				"hermit_crab":
					PropMeshes.blob(st, Vector3(0, 0.08, 0.02), Vector3(0.08, 0.08, 0.08), Color(0.9, 0.8, 0.65), 1)
					PropMeshes.blob(st, Vector3(0, 0.04, -0.07), Vector3(0.06, 0.03, 0.04), col, 2)
				"conch", "glass_nautilus":
					PropMeshes.prism(st, Vector3(0, 0.05, 0.08), Vector3(0, 0.05, -0.12), 0.08, 0.01, 7, col, dark)
				_:
					PropMeshes.blob(st, Vector3(0, 0.04, 0), Vector3(0.09, 0.05, 0.06), col, 3)
		"fish":
			var sz := {"sea_turtle": 2.2, "manta_ray": 3.5, "coelacanth": 3.0}.get(id, 1.0) as float
			if id == "manta_ray":
				PropMeshes.blob(st, Vector3.ZERO, Vector3(0.5, 0.06, 0.3), col, 1)
				Pieces.box(st, Vector3(-0.02, -0.01, 0.25), Vector3(0.02, 0.01, 0.7), dark)
			elif id == "sea_turtle":
				PropMeshes.blob(st, Vector3.ZERO, Vector3(0.28, 0.1, 0.34), col, 1)
				PropMeshes.blob(st, Vector3(0, 0, -0.4), Vector3(0.08, 0.07, 0.1), Color(0.6, 0.65, 0.45), 2)
				for s in [-1.0, 1.0]:
					Pieces.box(st, Vector3(0.22 * s - 0.12, -0.02, -0.2), Vector3(0.22 * s + 0.12, 0.0, -0.08), Color(0.6, 0.65, 0.45))
			else:
				PropMeshes.blob(st, Vector3.ZERO, Vector3(0.05, 0.1, 0.16) * sz, col, 1)
				PropMeshes.prism(st, Vector3(0, 0, 0.13 * sz), Vector3(0, 0, 0.26 * sz), 0.02, 0.09 * sz, 4, dark, col)
				if id == "clownfish":
					Pieces.box(st, Vector3(-0.055, -0.08, -0.03), Vector3(0.055, 0.08, 0.0), Color(1, 1, 1))
		"flower":
			PropMeshes.prism(st, Vector3.ZERO, Vector3(0, 0.5, 0), 0.015, 0.012, 4, Color(0.25, 0.55, 0.2), Color(0.3, 0.6, 0.25))
			PropMeshes.blob(st, Vector3(0.06, 0.18, 0), Vector3(0.07, 0.02, 0.03), Color(0.25, 0.6, 0.22), 7)
			var petals := 5 if id != "bird_of_paradise" else 3
			var big := 1.8 if id == "rafflesia" else 1.0
			for k in petals:
				var a := TAU * k / petals
				PropMeshes.blob(st, Vector3(cos(a) * 0.06 * big, 0.52, sin(a) * 0.06 * big),
					Vector3(0.045, 0.015, 0.045) * big, col, k)
			PropMeshes.blob(st, Vector3(0, 0.53, 0), Vector3(0.025, 0.02, 0.025) * big, Color(1.0, 0.85, 0.3), 9)
		"bird":
			var sz := {"albatross": 1.8, "hummingbird": 0.45, "toucan": 1.1}.get(id, 1.0) as float
			PropMeshes.blob(st, Vector3.ZERO, Vector3(0.08, 0.08, 0.18) * sz, col, 1)
			PropMeshes.blob(st, Vector3(0, 0.05, -0.17) * sz, Vector3(0.06, 0.06, 0.06) * sz, col, 2)
			var beak := Color(1.0, 0.6, 0.1) if id == "toucan" else Color(0.95, 0.75, 0.3)
			PropMeshes.prism(st, Vector3(0, 0.05, -0.22) * sz, Vector3(0, 0.04, -0.3 - (0.12 if id == "toucan" else 0.0)) * sz,
				0.025 * sz, 0.004, 4, beak, beak)
			Pieces.box(st, Vector3(-0.05, -0.01, 0.14) * sz, Vector3(0.05, 0.01, 0.28) * sz, col.darkened(0.15))
	st.index()
	_meshes[id] = st.commit()
	return _meshes[id]


func _wing(sp: Dictionary, side: float) -> ArrayMesh:
	var key := "%s_w%d" % [sp["id"], int(side)]
	if _meshes.has(key):
		return _meshes[key]
	var sz := {"albatross": 1.8, "hummingbird": 0.45, "toucan": 1.1}.get(sp["id"], 1.0) as float
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var col: Color = (sp["col"] as Color).darkened(0.1)
	var a := Vector3(0, 0, -0.08) * sz
	var b := Vector3(0.38 * side, 0, 0.0) * sz
	var c := Vector3(0, 0, 0.1) * sz
	PropMeshes.quad(st, a, b, c, c, col)
	PropMeshes.quad(st, c, c, b, a, col)
	st.index()
	_meshes[key] = st.commit()
	return _meshes[key]


## Fish circle their home, birds wheel overhead flapping, crabs scuttle,
## flowers nod. Only critters near the camera move.
func _animate() -> void:
	var cam := player.camera.global_position
	for c in _made:
		for n in _made[c]:
			if not is_instance_valid(n):
				continue   # its chunk was just rebuilt; the next refresh tidies up
			var node := n as Node3D
			if not node.visible:
				continue
			if node.global_position.distance_squared_to(cam) > ANIMATE_RANGE * ANIMATE_RANGE:
				continue
			var home: Vector3 = node.get_meta("home")
			var ph := float(node.get_meta("phase"))
			match str(node.get_meta("cat")):
				"fish":
					var a := _t * 0.5 + ph
					node.position = home + Vector3(cos(a) * 2.2, sin(_t * 1.3 + ph) * 0.15, sin(a) * 2.2)
					node.rotation.y = PI - a   # nose along the circle
				"bird":
					var a := _t * 0.35 + ph
					node.position = home + Vector3(cos(a) * 4.5, sin(_t * 0.9 + ph) * 0.4, sin(a) * 4.5)
					node.rotation.y = PI - a
					node.rotation.z = -0.25   # banking into the turn
					var flap := sin(_t * (18.0 if str(node.get_meta("sp")) == "hummingbird" else 7.0) + ph) * 0.6
					var wl := node.get_node_or_null("WingL") as Node3D
					var wr := node.get_node_or_null("WingR") as Node3D
					if wl and wr:
						wl.rotation.z = -flap
						wr.rotation.z = flap
				"shell":
					if str(node.get_meta("sp")) == "hermit_crab":
						var s := fposmod(_t * 0.25 + ph, 2.0)
						node.position = home + Vector3(clampf(s, 0.0, 1.0) - clampf(s - 1.0, 0.0, 1.0), 0, 0) * 0.8
				"flower":
					node.rotation.z = sin(_t * 1.1 + ph) * 0.06
