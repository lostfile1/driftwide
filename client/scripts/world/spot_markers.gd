class_name SpotMarkers
extends Node3D
## Floating golden stars with names over every nearby Spot, so shared places
## are visible in the world, not just on the map. Lives under World, and
## positions are recomputed from chunk coordinates each frame, so they stay
## put when the floating origin shifts.

const SHOW_RADIUS := 7      # chunks (~220 m)

var world: World
var spots: Array = []
var _nodes := {}            # id -> Node3D
var _star_mesh: ArrayMesh
var _t := 0.0


func _ready() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# a chunky 5-point star, two-sided, glowing gold
	var outer := 0.7
	var inner := 0.3
	var col := Color(1.4, 1.05, 0.3)
	for k in 10:
		var a0 := PI / 2 + k * PI / 5
		var a1 := PI / 2 + (k + 1) * PI / 5
		var r0 := outer if k % 2 == 0 else inner
		var r1 := outer if (k + 1) % 2 == 0 else inner
		var p0 := Vector3(cos(a0) * r0, sin(a0) * r0, 0)
		var p1 := Vector3(cos(a1) * r1, sin(a1) * r1, 0)
		PropMeshes.tri(st, Vector3(0, 0, 0.12), p0, p1, col)
		PropMeshes.tri(st, Vector3(0, 0, -0.12), p1, p0, col * 0.85)
	_star_mesh = st.commit()


func set_spots(list: Array) -> void:
	spots = list
	for id in _nodes.keys():
		var keep := false
		for s in spots:
			if int(s["id"]) == int(id):
				keep = true
		if not keep:
			_nodes[id].queue_free()
			_nodes.erase(id)


func _make(s: Dictionary) -> Node3D:
	var n := Node3D.new()
	var star := MeshInstance3D.new()
	star.name = "Star"
	star.mesh = _star_mesh
	star.material_override = PS2Mat.glow
	star.position.y = 3.2
	n.add_child(star)
	var l := Label3D.new()
	l.text = "%s\n%s" % [str(s["name"]), str(s.get("owner", ""))]
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.position.y = 4.4
	l.font_size = 56
	l.pixel_size = 0.006
	l.outline_size = 12
	l.modulate = Color(1.0, 0.85, 0.45)
	l.no_depth_test = true            # readable through foliage
	l.fixed_size = false
	l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	n.add_child(l)
	var light := OmniLight3D.new()
	light.position.y = 3.2
	light.light_color = Color(1.0, 0.8, 0.4)
	light.omni_range = 6.0
	n.add_child(light)
	add_child(n)
	return n


func _process(delta: float) -> void:
	if world == null:
		return
	_t += delta
	for s in spots:
		var c: Array = s["c"]
		var p: Array = s["p"]
		var cc := Vector2i(int(c[0]), int(c[1]))
		var d: Vector2i = cc - world.origin
		var near := maxi(absi(d.x), absi(d.y)) <= SHOW_RADIUS + 8
		var id := int(s["id"])
		if not near:
			if _nodes.has(id):
				_nodes[id].visible = false
			continue
		if not _nodes.has(id):
			_nodes[id] = _make(s)
		var n: Node3D = _nodes[id]
		n.visible = true
		n.position = world.chunk_to_local(cc, Vector3(float(p[0]), float(p[1]), float(p[2])))
		var star: Node3D = n.get_node("Star")
		star.rotation.y = _t * 1.2
		star.position.y = 3.2 + sin(_t * 1.6 + id) * 0.15


## World shifts every child on an origin move; markers place themselves each
## frame from chunk coordinates, so the container itself stays at zero.
func on_origin_shift(_off: Vector3) -> void:
	position = Vector3.ZERO
