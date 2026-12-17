class_name MiniMap
extends Control
## Mini map in the top-right corner, north up, you in the middle.
## The land is drawn on a worker thread from the world seed (no server
## traffic); the server adds which chunks are charted, where the plots are,
## and what people have changed: buildings (in their colours), reshaped and
## painted ground (a small "map_req" every few hundred metres travelled, and
## again soon after anything nearby is built or dug).
## M cycles the zoom: 192 m, 384 m, 768 m across, then hidden.

signal wants_data(center: Vector2i, radius: int)

const SIZE := 176.0                     # on-screen size in pixels
const PX := 144                         # samples per side in the drawn image
const HALF := 72
const VIEW := 96                        # samples visible across (the rest is margin)
const MPP := [2, 4, 8]                  # metres per sample
const DATA_R := 16                      # chunks each way asked from the server
const REASK := 4                        # chunks moved before asking again
const SLACK := 20                       # samples you can drift before redrawing
const FOG := Color(0.16, 0.2, 0.26)
const GOLD := Color(1.0, 0.75, 0.2)
const FRAME := Color(0.25, 0.85, 0.85)

var gen: TerrainGen
var zoom := 1                           # 0-2, or 3 = hidden
var spots: Array = []
var landmarks: Array = []
var players: Array = []                 # [[name, chunk, local Vector3, is_me, yaw]]

var _me_c := Vector2i.ZERO
var _me_l := Vector3(16, 0, 16)
var _yaw := 0.0

var _base: Image
var _tex: ImageTexture
var _job := -1
var _job_out := {}
var _img_x := 0                         # absolute metres the image is centred on
var _img_z := 0
var _img_zoom := -1
var _pending_x := 0
var _pending_z := 0
var _pending_zoom := -1
var _epoch := 0                         # bumped on reset: drops renders of a previous world

var _charted := PackedByteArray()
var _charted_c := Vector2i(1 << 30, 0)
var _charted_r := DATA_R
var _plots: Array = []
var _changes := {}                      # chunk -> [built, height, paint] PackedByteArrays (may be empty)
var _hs := PackedFloat32Array()         # generated heights and moisture behind the image
var _ms := PackedFloat32Array()
var _asked_c := Vector2i(1 << 30, 0)
var _asked_at := -100.0
var _refresh := false                   # something changed nearby: ask again soon

# ground paints, as world_chunk.gd's MATERIALS (0 natural, 9 cleared = natural)
const PAINT := [Color(0, 0, 0), Color(0.95, 0.88, 0.62), Color(0.55, 0.72, 0.3), Color(0.25, 0.55, 0.2),
	Color(0.62, 0.47, 0.3), Color(0.5, 0.47, 0.44), Color(0.66, 0.64, 0.6), Color(0.2, 0.2, 0.22), Color(0.72, 0.42, 0.3)]


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	custom_minimum_size = Vector2(SIZE, SIZE)
	size = Vector2(SIZE, SIZE)


func reset() -> void:
	_epoch += 1
	_base = null
	_tex = null
	_img_zoom = -1
	_charted = PackedByteArray()
	_plots = []
	_changes = {}
	_asked_c = Vector2i(1 << 30, 0)


## Something was built, removed, repainted or dug at chunk c: if that's on
## the map, ask the server for the latest soon (at most every 2 seconds).
func mark_changed(c: Vector2i) -> void:
	if maxi(absi(c.x - _me_c.x), absi(c.y - _me_c.y)) <= DATA_R:
		_refresh = true


func set_zoom(z: int) -> void:
	zoom = clampi(z, 0, 3)
	visible = zoom < 3


func zoom_name() -> String:
	return "hidden" if zoom >= 3 else "%d m across" % (VIEW * int(MPP[zoom]))


## Called every frame with where you are and which way the camera faces.
func update_me(c: Vector2i, local: Vector3, yaw: float) -> void:
	_me_c = c
	_me_l = local
	_yaw = yaw
	if not visible or gen == null:
		return
	var mpp: int = MPP[zoom]
	var ax := c.x * 32 + int(local.x)
	var az := c.y * 32 + int(local.z)
	var limit := SLACK * mpp
	if _img_zoom != zoom or absi(ax - _img_x) > limit or absi(az - _img_z) > limit:
		_start_job(ax, az)
	# charted land and plots: ask again after moving a few chunks, or every 20 s
	var now := Time.get_ticks_msec() / 1000.0
	if maxi(absi(c.x - _asked_c.x), absi(c.y - _asked_c.y)) >= REASK or now - _asked_at > 20.0 \
			or (_refresh and now - _asked_at > 2.0):
		_refresh = false
		_asked_c = c
		_asked_at = now
		wants_data.emit(c, DATA_R)


func _start_job(ax: int, az: int) -> void:
	if _job >= 0:
		return   # one at a time; the next frame starts the new one
	_job_out = {}
	var out := _job_out
	var g := gen
	var mpp: int = MPP[zoom]
	_pending_x = ax
	_pending_z = az
	_pending_zoom = zoom
	out["epoch"] = _epoch
	_job = WorkerThreadPool.add_task(func() -> void:
		out["img"] = MiniMap.render(g, ax, az, mpp, out), false, "minimap")


static func colour(h: float, m: float) -> Color:
	if h < 0.0:
		return Color(0.3, 0.68, 0.75).lerp(Color(0.1, 0.27, 0.48), clampf(-h / 12.0, 0.0, 1.0))
	if h < 1.6:
		return Color(0.95, 0.88, 0.62)
	if h < 24.0:
		return Color(0.62, 0.72, 0.32).lerp(Color(0.18, 0.5, 0.2), m)
	if h < 36.0:
		return Color(0.52, 0.47, 0.42)
	return Color(0.3, 0.26, 0.26)


static func relief_for(mpp: int) -> float:
	return 0.1 if mpp <= 2 else (0.07 if mpp <= 4 else 0.05)


## Pure: terrain colours with hill shading. Safe on a worker thread.
## The generated heights and moisture go into out["h"] / out["m"] too.
static func render(g: TerrainGen, cx: int, cz: int, mpp: int, out: Dictionary = {}) -> PackedByteArray:
	var hs := PackedFloat32Array()
	hs.resize(PX * PX)
	var ms := PackedFloat32Array()
	ms.resize(PX * PX)
	var ox := cx - HALF * mpp
	var oz := cz - HALF * mpp
	var feats := g.features_in_area(ox, oz, ox + PX * mpp, oz + PX * mpp)
	for j in PX:
		for i in PX:
			var s := g.map_sample(ox + i * mpp, oz + j * mpp, feats)
			hs[j * PX + i] = s.x
			ms[j * PX + i] = s.y
	out["h"] = hs
	out["m"] = ms
	var rgb := PackedByteArray()
	rgb.resize(PX * PX * 3)
	var relief := relief_for(mpp)
	for j in PX:
		for i in PX:
			var h := hs[j * PX + i]
			var m := ms[j * PX + i]
			var col := colour(h, m)
			if h >= 0.0 and i > 0 and j > 0:
				col = col * clampf(1.0 + (hs[(j - 1) * PX + i - 1] - h) * relief, 0.72, 1.25)
			var k := (j * PX + i) * 3
			rgb[k] = int(clampf(col.r, 0.0, 1.0) * 255.0)
			rgb[k + 1] = int(clampf(col.g, 0.0, 1.0) * 255.0)
			rgb[k + 2] = int(clampf(col.b, 0.0, 1.0) * 255.0)
	return rgb


## Server answer to map_req: charted bitmap + plots around a chunk.
func on_map_data(msg: Dictionary) -> void:
	var cc: Array = msg["c"]
	_charted_c = Vector2i(int(cc[0]), int(cc[1]))
	_charted_r = int(msg.get("r", DATA_R))
	_charted = Marshalls.base64_to_raw(str(msg.get("charted", "")))
	_plots = msg.get("plots", [])
	_changes = {}
	for e in msg.get("changes", []):
		if not (e is Array) or (e as Array).size() < 5:
			continue
		var c := _charted_c + Vector2i(int(e[0]), int(e[1]))
		_changes[c] = [Marshalls.base64_to_raw(str(e[2])), Marshalls.base64_to_raw(str(e[3])), Marshalls.base64_to_raw(str(e[4]))]
	_compose()


## true / false, or null outside the data we have (drawn without fog).
func _charted_at(c: Vector2i) -> Variant:
	if _charted.is_empty():
		return null
	var n := 2 * _charted_r + 1
	var ox := c.x - _charted_c.x + _charted_r
	var oy := c.y - _charted_c.y + _charted_r
	if ox < 0 or oy < 0 or ox >= n or oy >= n:
		return null
	var k := oy * n + ox
	return (_charted[k >> 3] >> (k & 7)) & 1 == 1


func _compose() -> void:
	if _base == null:
		return
	var img := _base.duplicate() as Image
	_draw_changes(img)
	if not _charted.is_empty():
		var mpp: int = MPP[_img_zoom]
		for j in PX:
			for i in PX:
				var ax := _img_x + (i - HALF) * mpp
				var az := _img_z + (j - HALF) * mpp
				var c := Vector2i(floori(ax / 32.0), floori(az / 32.0))
				if _charted_at(c) == false:
					img.set_pixel(i, j, img.get_pixel(i, j).lerp(FOG, 0.72))
	_tex = ImageTexture.create_from_image(img)


## People's changes on top of the generated land: reshaped and painted
## ground first, then buildings in their colours.
func _draw_changes(img: Image) -> void:
	if _changes.is_empty() or _hs.size() != PX * PX:
		return
	var mpp: int = MPP[_img_zoom]
	var ox := _img_x - HALF * mpp          # world metres at pixel (0, 0)
	var oz := _img_z - HALF * mpp
	var hs := _hs.duplicate()
	var touched := {}
	for key in _changes:
		var c: Vector2i = key
		var hb: PackedByteArray = _changes[c][1]
		var pb: PackedByteArray = _changes[c][2]
		if hb.size() != 81 and pb.size() != 81:
			continue
		var i0 := maxi(0, floori((c.x * 32 - ox) / float(mpp)))
		var i1 := mini(PX - 1, floori((c.x * 32 + 31 - ox) / float(mpp)))
		var j0 := maxi(0, floori((c.y * 32 - oz) / float(mpp)))
		var j1 := mini(PX - 1, floori((c.y * 32 + 31 - oz) / float(mpp)))
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var lx := float(ox + i * mpp - c.x * 32)
				var lz := float(oz + j * mpp - c.y * 32)
				if lx < 0.0 or lz < 0.0 or lx >= 32.0 or lz >= 32.0:
					continue
				var k := j * PX + i
				if hb.size() == 81:
					hs[k] += _bilinear(hb, lx / 4.0, lz / 4.0) * 0.25
				var paint := 0
				if pb.size() == 81:
					paint = pb[int(round(lz / 4.0)) * 9 + int(round(lx / 4.0))]
				touched[k] = paint
	var relief := relief_for(mpp)
	for k in touched:
		var i: int = k % PX
		var j: int = floori(float(k) / PX)
		var h: float = hs[k]
		var col := colour(h, _ms[k])
		var paint: int = touched[k]
		if h >= 0.0 and paint > 0 and paint < PAINT.size():
			col = PAINT[paint]
		if h >= 0.0 and i > 0 and j > 0:
			col = col * clampf(1.0 + (hs[(j - 1) * PX + i - 1] - h) * relief, 0.72, 1.25)
		img.set_pixel(i, j, Color(clampf(col.r, 0, 1), clampf(col.g, 0, 1), clampf(col.b, 0, 1)))
	# buildings: each 4 m cell with something built, at least a pixel
	for key in _changes:
		var c: Vector2i = key
		var bb: PackedByteArray = _changes[c][0]
		if bb.size() != 64:
			continue
		for cell in 64:
			var v: int = bb[cell]
			if v == 0:
				continue
			var wx := c.x * 32 + (cell % 8) * 4
			var wz := c.y * 32 + (cell >> 3) * 4
			var col: Color = Pieces.COLORS[clampi(v - 1, 0, Pieces.COLORS.size() - 1)]
			col = col.darkened(0.12)
			var pi0 := floori((wx - ox) / float(mpp))
			var pj0 := floori((wz - oz) / float(mpp))
			var span := maxi(1, int(4.0 / mpp))
			for dj in span:
				for di in span:
					var pi := pi0 + di
					var pj := pj0 + dj
					if pi >= 0 and pj >= 0 and pi < PX and pj < PX:
						img.set_pixel(pi, pj, col)


## Bilinear sample of a 9 × 9 grid of signed bytes at (u, v) in grid units.
static func _bilinear(b: PackedByteArray, u: float, v: float) -> float:
	var i := clampi(floori(u), 0, 7)
	var j := clampi(floori(v), 0, 7)
	var fu := clampf(u - i, 0.0, 1.0)
	var fv := clampf(v - j, 0.0, 1.0)
	var s := func(ii: int, jj: int) -> float:
		var x: int = b[jj * 9 + ii]
		return float(x - 256 if x > 127 else x)
	var top := lerpf(s.call(i, j), s.call(i + 1, j), fu)
	var bot := lerpf(s.call(i, j + 1), s.call(i + 1, j + 1), fu)
	return lerpf(top, bot, fv)


func _process(_delta: float) -> void:
	var parent := get_parent() as Control
	if parent:
		position = Vector2(parent.size.x - SIZE - 14.0, 12.0)
	if _job >= 0 and WorkerThreadPool.is_task_completed(_job):
		WorkerThreadPool.wait_for_task_completion(_job)
		_job = -1
		if _job_out.has("img") and int(_job_out.get("epoch", -1)) == _epoch:
			_base = Image.create_from_data(PX, PX, false, Image.FORMAT_RGB8, _job_out["img"])
			_hs = _job_out.get("h", PackedFloat32Array())
			_ms = _job_out.get("m", PackedFloat32Array())
			_img_x = _pending_x
			_img_z = _pending_z
			_img_zoom = _pending_zoom
			_compose()
	if visible:
		queue_redraw()


func _exit_tree() -> void:
	if _job >= 0:
		WorkerThreadPool.wait_for_task_completion(_job)


## Pixels per metre at the current zoom.
func _scale() -> float:
	return SIZE / float(VIEW * int(MPP[zoom]))


## World (chunk + local metres) -> point on the mini map.
func _to_map(c: Vector2i, lx: float, lz: float) -> Vector2:
	var dx := float((c.x - _me_c.x) * 32) + lx - _me_l.x
	var dz := float((c.y - _me_c.y) * 32) + lz - _me_l.z
	return Vector2(SIZE, SIZE) * 0.5 + Vector2(dx, dz) * _scale()


func _inside(p: Vector2, margin: float = 0.0) -> bool:
	return p.x >= -margin and p.y >= -margin and p.x <= SIZE + margin and p.y <= SIZE + margin


func _draw() -> void:
	var s := _scale()
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.1, 0.2, 0.25))
	if _tex and _img_zoom == zoom:
		var mpp: int = MPP[zoom]
		var tlx := float(_img_x - HALF * mpp - _me_c.x * 32) - _me_l.x
		var tlz := float(_img_z - HALF * mpp - _me_c.y * 32) - _me_l.z
		var at := Vector2(SIZE, SIZE) * 0.5 + Vector2(tlx, tlz) * s
		draw_texture_rect(_tex, Rect2(at, Vector2.ONE * float(PX * mpp) * s), false)
	# plots: green yours, teal trusted, orange others
	for pl in _plots:
		var tl := _to_map(Vector2i(int(pl[0]), int(pl[1])), 0.0, 0.0)
		if _inside(tl, 32.0 * s):
			var col := Color(0.3, 1.0, 0.55) if int(pl[2]) == 1 else (Color(0.3, 0.9, 1.0) if int(pl[2]) == 2 else Color(1.0, 0.55, 0.3))
			draw_rect(Rect2(tl, Vector2.ONE * 32.0 * s), col, false, 1.5)
	# landmarks you've found
	for e in landmarks:
		var lc: Array = e.get("c", [0, 0])
		var lp: Array = e.get("p", [16, 16])
		var p := _to_map(Vector2i(int(lc[0]), int(lc[1])), float(lp[0]), float(lp[1]))
		if _inside(p):
			draw_colored_polygon(PackedVector2Array([p + Vector2(0, -5), p + Vector2(4, 0), p + Vector2(0, 5), p + Vector2(-4, 0)]), Color(0.5, 1.0, 0.9))
	# Spots: off-map ones are pinned to the edge so you can head for them
	for sp in spots:
		var c: Array = sp["c"]
		var pp: Array = sp["p"]
		var p := _to_map(Vector2i(int(c[0]), int(c[1])), float(pp[0]), float(pp[2]))
		var edge := not _inside(p, -6.0)
		if edge:
			var ctr := Vector2(SIZE, SIZE) * 0.5
			var d := p - ctr
			var k := (SIZE * 0.5 - 7.0) / maxf(absf(d.x), absf(d.y))
			if k > 1.0 or d.length() > SIZE * 6.0:
				continue   # far away Spots aren't pinned
			p = ctr + d * k
		_draw_star(p, 7.0 if not edge else 5.0, Color.BLACK)
		_draw_star(p, 5.5 if not edge else 4.0, GOLD)
	# other players
	for pl in players:
		if pl[3]:
			continue
		var p := _to_map(pl[1], pl[2].x, pl[2].z)
		if _inside(p):
			draw_circle(p, 3.5, Color.BLACK)
			draw_circle(p, 2.5, Color.WHITE)
	# you: an arrow pointing where the camera faces
	var mid := Vector2(SIZE, SIZE) * 0.5
	var f := Vector2(-sin(_yaw), -cos(_yaw))
	var r := Vector2(f.y, -f.x)
	var tri := PackedVector2Array([mid + f * 9, mid - f * 5 + r * 6, mid - f * 2, mid - f * 5 - r * 6])
	draw_colored_polygon(tri, Color(1, 0.3, 0.3))
	draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[3], tri[0]]), Color.BLACK, 1.2)
	# frame, north marker and scale
	var font := get_theme_default_font()
	draw_rect(Rect2(Vector2.ONE, size - Vector2(2, 2)), FRAME, false, 2.0)
	draw_rect(Rect2(Vector2(SIZE * 0.5 - 7, 2), Vector2(14, 15)), Color(0, 0, 0, 0.6))
	draw_string(font, Vector2(SIZE * 0.5 - 5, 14), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 0.9, 0.6))
	var label := "%d m" % (VIEW * int(MPP[zoom]))
	draw_string(font, Vector2(6, SIZE - 6), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.85))


func _draw_star(c: Vector2, r: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for k in 10:
		var a := -PI / 2 + k * PI / 5
		var rr := r if k % 2 == 0 else r * 0.45
		pts.append(c + Vector2(cos(a), sin(a)) * rr)
	draw_colored_polygon(pts, col)
