class_name PropMeshes
## Procedural low-poly tropical plants and rocks, built once at startup.
## Everything uses vertex colours, the PS2 way.

enum { PALM, BANANA, JUNGLE_TREE, BAMBOO, HIBISCUS, ROCK, FERN, FLOWERS, MONSTERA, COUNT }

## Which props get a solid trunk collider, and its radius.
const COLLIDE := {PALM: 0.25, JUNGLE_TREE: 0.6, BAMBOO: 0.35, ROCK: 0.9, BANANA: 0.2}

static var meshes: Array = []


static func ensure() -> void:
	if not meshes.is_empty():
		return
	meshes.resize(COUNT)
	meshes[PALM] = _palm()
	meshes[BANANA] = _banana()
	meshes[JUNGLE_TREE] = _jungle_tree()
	meshes[BAMBOO] = _bamboo()
	meshes[HIBISCUS] = _hibiscus()
	meshes[ROCK] = _rock()
	meshes[FERN] = _fern()
	meshes[FLOWERS] = _flowers()
	meshes[MONSTERA] = _monstera()


# ------------------------------------------------------------------ helpers

static func tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	var n := (b - a).cross(c - a).normalized()
	for v in [a, b, c]:
		st.set_color(col)
		st.set_normal(n)
		st.set_uv(Vector2(v.x + v.z, v.y) * 0.5)
		st.add_vertex(v)


static func quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	tri(st, a, b, c, col)
	tri(st, a, c, d, col)


## Tapered prism from p0 to p1.
static func prism(st: SurfaceTool, p0: Vector3, p1: Vector3, r0: float, r1: float, sides: int, col0: Color, col1: Color) -> void:
	var axis := (p1 - p0).normalized()
	var side := axis.cross(Vector3.FORWARD if absf(axis.y) > 0.9 else Vector3.UP).normalized()
	var up := side.cross(axis).normalized()
	for i in sides:
		var a0 := TAU * i / sides
		var a1 := TAU * (i + 1) / sides
		var d0 := side * cos(a0) + up * sin(a0)
		var d1 := side * cos(a1) + up * sin(a1)
		var shade := 0.85 + 0.15 * cos(a0)
		quad(st, p0 + d0 * r0, p0 + d1 * r0, p1 + d1 * r1, p1 + d0 * r1, col0.lerp(col1, 0.5) * shade)


## Lumpy low-poly blob (icosahedron-ish) for canopies, bushes and rocks.
static func blob(st: SurfaceTool, c: Vector3, r: Vector3, col: Color, salt: int) -> void:
	var t := (1.0 + sqrt(5.0)) / 2.0
	var v := [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]
	var f := [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
		[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
	var pts: Array = []
	for i in v.size():
		var p: Vector3 = v[i].normalized()
		var j := 0.8 + 0.4 * HNoise.h01(i, salt, 991)
		pts.append(c + Vector3(p.x * r.x, p.y * r.y, p.z * r.z) * j)
	for face in f:
		var a: Vector3 = pts[face[0]]
		var b: Vector3 = pts[face[1]]
		var cc: Vector3 = pts[face[2]]
		var shade := 0.75 + 0.25 * clampf(((a + b + cc) / 3.0 - c).normalized().y, -1.0, 1.0)
		tri(st, a, b, cc, col * shade)


## A drooping leaf strip: base point, horizontal direction, length, width.
static func leaf(st: SurfaceTool, base: Vector3, dir: Vector3, length: float, width: float, lift: float, droop: float, col: Color, segs: int = 4) -> void:
	dir = Vector3(dir.x, 0, dir.z).normalized()
	var side := dir.cross(Vector3.UP).normalized()
	var prev_c := base
	var prev_w := 0.0
	for i in range(1, segs + 1):
		var t := float(i) / segs
		var p := base + dir * length * t + Vector3.UP * (lift * t - droop * t * t)
		var w := width * sin(PI * clampf(t * 0.9 + 0.1, 0.0, 1.0))
		var cshade := col * (0.8 + 0.2 * t)
		quad(st, prev_c - side * prev_w, prev_c + side * prev_w, p + side * w, p - side * w, cshade)
		prev_c = p
		prev_w = w


static func _finish(st: SurfaceTool) -> ArrayMesh:
	st.index()
	return st.commit()


static func _begin() -> SurfaceTool:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


# ------------------------------------------------------------------ plants

static func _palm() -> ArrayMesh:
	var st := _begin()
	var trunk := Color(0.55, 0.42, 0.28)
	var pts: Array = []
	for i in 7:
		var t := float(i) / 6.0
		pts.append(Vector3(sin(t * 1.4) * 1.3, t * 6.5, 0))
	for i in 6:
		prism(st, pts[i], pts[i + 1], 0.24 - i * 0.02, 0.22 - i * 0.02, 5, trunk, trunk * (0.9 + 0.1 * (i % 2)))
	var top: Vector3 = pts[6]
	for i in 8:
		var a := TAU * i / 8.0 + 0.3
		leaf(st, top, Vector3(cos(a), 0, sin(a)), 3.4, 0.45, 0.9, 2.6, Color(0.2, 0.55, 0.15).lerp(Color(0.45, 0.65, 0.2), float(i % 3) / 2.0), 5)
	for i in 3:
		var a := TAU * i / 3.0
		blob(st, top + Vector3(cos(a) * 0.3, -0.25, sin(a) * 0.3), Vector3.ONE * 0.18, Color(0.35, 0.25, 0.12), i)
	return _finish(st)


static func _banana() -> ArrayMesh:
	var st := _begin()
	prism(st, Vector3.ZERO, Vector3(0, 1.8, 0), 0.2, 0.15, 6, Color(0.45, 0.6, 0.3), Color(0.5, 0.65, 0.3))
	for i in 6:
		var a := TAU * i / 6.0
		leaf(st, Vector3(0, 1.6 + 0.1 * (i % 2), 0), Vector3(cos(a), 0, sin(a)), 2.2, 0.55, 1.6, 2.2, Color(0.3, 0.68, 0.22), 4)
	return _finish(st)


static func _jungle_tree() -> ArrayMesh:
	var st := _begin()
	var bark := Color(0.4, 0.32, 0.24)
	prism(st, Vector3.ZERO, Vector3(0.3, 7.5, 0.2), 0.6, 0.35, 6, bark, bark)
	for i in 4:  # buttress roots
		var a := TAU * i / 4.0 + 0.4
		prism(st, Vector3(cos(a) * 1.2, -0.2, sin(a) * 1.2), Vector3(0, 1.4, 0), 0.15, 0.3, 4, bark, bark)
	var g := Color(0.16, 0.45, 0.16)
	blob(st, Vector3(0.3, 8.5, 0.2), Vector3(3.2, 2.0, 3.0), g, 1)
	blob(st, Vector3(-1.6, 7.6, 1.0), Vector3(2.0, 1.4, 2.0), g * 1.1, 2)
	blob(st, Vector3(1.8, 7.8, -1.2), Vector3(2.2, 1.5, 2.0), g * 0.95, 3)
	return _finish(st)


static func _bamboo() -> ArrayMesh:
	var st := _begin()
	for k in 6:
		var a := TAU * k / 6.0
		var base := Vector3(cos(a) * 0.4, 0, sin(a) * 0.4) * (0.6 + 0.4 * (k % 2))
		var hgt := 5.0 + 1.5 * (k % 3)
		var lean := Vector3(cos(a), 0, sin(a)) * 0.5
		for s in 5:
			var p0 := base + lean * (s / 5.0) + Vector3.UP * hgt * s / 5.0
			var p1 := base + lean * ((s + 1) / 5.0) + Vector3.UP * hgt * (s + 1) / 5.0
			prism(st, p0, p1, 0.07, 0.07, 4, Color(0.5, 0.65, 0.25), Color(0.55, 0.7, 0.3))
			if s > 1:
				leaf(st, p1, Vector3(cos(a + s), 0, sin(a + s)), 0.9, 0.12, 0.2, 0.4, Color(0.35, 0.6, 0.2), 2)
	return _finish(st)


static func _hibiscus() -> ArrayMesh:
	var st := _begin()
	blob(st, Vector3(0, 0.7, 0), Vector3(1.0, 0.75, 1.0), Color(0.2, 0.5, 0.18), 7)
	var pinks := [Color(0.95, 0.2, 0.3), Color(1.0, 0.45, 0.6), Color(1.0, 0.6, 0.15)]
	for i in 9:
		var a := TAU * i / 9.0
		var p := Vector3(cos(a) * 0.85, 0.65 + 0.35 * sin(i * 2.1), sin(a) * 0.85)
		var col: Color = pinks[i % 3]
		var o := Vector3(cos(a), 0, sin(a)) * 0.05
		quad(st, p + Vector3(-0.15, 0, -0.15) + o, p + Vector3(0.15, 0, -0.15) + o, p + Vector3(0.15, 0.05, 0.15) + o, p + Vector3(-0.15, 0.05, 0.15) + o, col)
	return _finish(st)


static func _rock() -> ArrayMesh:
	var st := _begin()
	blob(st, Vector3(0, 0.4, 0), Vector3(1.3, 0.9, 1.1), Color(0.52, 0.5, 0.47), 11)
	blob(st, Vector3(0.9, 0.2, 0.5), Vector3(0.6, 0.5, 0.6), Color(0.45, 0.44, 0.42), 12)
	return _finish(st)


static func _fern() -> ArrayMesh:
	var st := _begin()
	for i in 7:
		var a := TAU * i / 7.0
		leaf(st, Vector3(0, 0.05, 0), Vector3(cos(a), 0, sin(a)), 0.9, 0.16, 0.7, 0.8, Color(0.22, 0.55, 0.2), 3)
	return _finish(st)


static func _monstera() -> ArrayMesh:
	var st := _begin()
	for i in 5:
		var a := TAU * i / 5.0
		leaf(st, Vector3(0, 0.05, 0), Vector3(cos(a), 0, sin(a)), 0.8, 0.42, 0.9, 0.7, Color(0.1, 0.42, 0.15), 3)
	return _finish(st)


static func _flowers() -> ArrayMesh:
	var st := _begin()
	var cols := [Color(1, 0.85, 0.2), Color(1, 0.4, 0.5), Color(0.95, 0.95, 1.0), Color(0.7, 0.4, 1.0)]
	for i in 5:
		var a := TAU * i / 5.0
		var p := Vector3(cos(a) * 0.3, 0.0, sin(a) * 0.3)
		prism(st, p, p + Vector3(0, 0.35, 0), 0.015, 0.015, 3, Color(0.3, 0.6, 0.2), Color(0.3, 0.6, 0.2))
		var c: Color = cols[i % 4]
		var t := p + Vector3(0, 0.35, 0)
		quad(st, t + Vector3(-0.07, 0, -0.07), t + Vector3(0.07, 0, -0.07), t + Vector3(0.07, 0, 0.07), t + Vector3(-0.07, 0, 0.07), c)
	return _finish(st)


# ------------------------------------------------------------------ landmarks

static func landmark_mesh(kind: int) -> ArrayMesh:
	var st := _begin()
	var stone := Color(0.45, 0.43, 0.4)
	match kind:
		0:  # Monolith
			prism(st, Vector3.ZERO, Vector3(0, 9, 0), 1.4, 0.9, 4, Color(0.15, 0.14, 0.18), Color(0.2, 0.18, 0.24))
			blob(st, Vector3(0, 9.6, 0), Vector3(0.6, 0.6, 0.6), Color(0.4, 1.0, 0.9) * 1.4, 5)
		1:  # Stone circle
			for i in 9:
				var a := TAU * i / 9.0
				var p := Vector3(cos(a) * 7, 0, sin(a) * 7)
				prism(st, p, p + Vector3(0, 3.2 + (i % 3), 0), 0.6, 0.45, 4, stone, stone)
			blob(st, Vector3(0, 0.3, 0), Vector3(1.5, 0.5, 1.5), stone * 0.9, 6)
		2:  # Great banyan
			var bark := Color(0.42, 0.34, 0.26)
			prism(st, Vector3.ZERO, Vector3(0, 12, 0), 2.2, 1.4, 8, bark, bark)
			for i in 8:
				var a := TAU * i / 8.0
				var root := Vector3(cos(a) * 5, -0.3, sin(a) * 5)
				prism(st, root, Vector3(cos(a) * 1.5, 9, sin(a) * 1.5), 0.2, 0.35, 4, bark, bark)
			blob(st, Vector3(0, 14, 0), Vector3(9, 4, 9), Color(0.14, 0.42, 0.14), 7)
			blob(st, Vector3(4, 12.5, 3), Vector3(5, 2.5, 5), Color(0.18, 0.46, 0.16), 8)
		_:  # Sunken shrine: stepped pyramid with pillars
			for s in 4:
				var r := 6.0 - s * 1.4
				var y0 := s * 1.2
				var y1 := y0 + 1.2
				var c := stone * (0.85 + s * 0.05)
				for q in 4:
					var a := TAU * q / 4.0 + PI / 4.0
					var b := TAU * (q + 1) / 4.0 + PI / 4.0
					var p0 := Vector3(cos(a), 0, sin(a)) * r * 1.414
					var p1 := Vector3(cos(b), 0, sin(b)) * r * 1.414
					quad(st, p0 + Vector3.UP * y0, p1 + Vector3.UP * y0, p1 + Vector3.UP * y1, p0 + Vector3.UP * y1, c)
				var t0 := Vector3(-r, y1, -r)
				quad(st, t0, Vector3(r, y1, -r), Vector3(r, y1, r), Vector3(-r, y1, r), c * 1.05)
			for i in 4:
				var a := TAU * i / 4.0 + PI / 4.0
				var p := Vector3(cos(a), 0, sin(a)) * 2.2 + Vector3.UP * 4.8
				prism(st, p, p + Vector3.UP * 3, 0.3, 0.3, 5, stone, stone)
			blob(st, Vector3(0, 5.6, 0), Vector3(0.5, 0.5, 0.5), Color(1.0, 0.75, 0.3) * 1.4, 9)
	return _finish(st)
