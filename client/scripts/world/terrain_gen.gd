class_name TerrainGen
extends RefCounted
## Deterministic tropical archipelago. Every client generates the same
## terrain from the server's world_seed, so terrain costs the server no storage.

const CHUNK := 32
const SEA := 0.0
const ABYSS := -60.0

var world_seed: int

# World generation settings, sent by the server ("world_gen") and fixed for
# the life of a world. Set them before any chunk is generated.
var terrain_type := "normal"   # normal | flat | islands | mountains
var hills := 1.0               # land height multiplier
var flat_height := 3.0         # metres above the sea on flat worlds
var rivers := true             # rivers and lakes
var plants := 1.0              # plant density, 0 = none
var landmarks := true          # discoverable landmarks
var _sea_cut := 0.31           # how much of the noise range is sea
var _peak_from := 0.26
var _peak_mul := 9.0


func _init(p_seed: int) -> void:
	world_seed = p_seed


func configure(g: Dictionary) -> void:
	terrain_type = str(g.get("terrain", "normal"))
	hills = clampf(float(g.get("hills", 1.0)), 0.2, 3.0)
	flat_height = clampf(float(g.get("flat_height", 3.0)), 0.5, 40.0)
	rivers = bool(g.get("rivers", true))
	plants = clampf(float(g.get("plants", 1.0)), 0.0, 3.0)
	landmarks = bool(g.get("landmarks", true))
	_sea_cut = 0.31
	_peak_from = 0.26
	_peak_mul = 9.0
	match terrain_type:
		"islands":
			_sea_cut = 0.54      # mostly sea: an archipelago of islands
		"mountains":
			_sea_cut = 0.29
			_peak_from = 0.16    # peaks start lower and climb higher
			_peak_mul = 16.0


## The landmark of a region, or {"ok": false} on worlds without landmarks.
func landmark_for(rx: int, ry: int) -> Dictionary:
	if not landmarks:
		return {"ok": false}
	return Landmarks.for_region(rx, ry, world_seed)


## Noise value -> height before rivers, shared by height() and map_sample().
func _shape(n: float) -> float:
	var land := n - _sea_cut
	if land <= 0.0:
		return land * 60.0
	var h := land * 45.0
	var peak := maxf(land - _peak_from, 0.0) * 7.0
	h += peak * peak * _peak_mul
	return h * hills


## Landmarks (and the spawn island) that can affect this chunk, as local
## offsets relative to the chunk's corner. Computed once per chunk so the
## per-vertex height function never does big-number maths.
func nearby_features(c: Vector2i) -> Array:
	var out: Array = []
	var reg := Landmarks.region_of(c)
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			var lm := landmark_for(reg.x + dx, reg.y + dy)
			if not lm["ok"]:
				continue
			var ox := float((int(lm["cx"]) - c.x) * CHUNK) + float(lm["lx"])
			var oz := float((int(lm["cy"]) - c.y) * CHUNK) + float(lm["lz"])
			if absf(ox) < 140.0 and absf(oz) < 140.0:
				out.append(Vector3(ox, 4.5, oz))
	# spawn island at chunk (0,0), local (16,16)
	var sx := float((0 - c.x) * CHUNK) + 16.0
	var sz := float((0 - c.y) * CHUNK) + 16.0
	if absf(sx) < 220.0 and absf(sz) < 220.0:
		out.append(Vector3(sx, 5.0, sz))
	return out


func _split(c: int, l: float) -> Array:
	var f := floorf(l)
	return [c * CHUNK + int(f), l - f]


# ------------------------------------------------------------ coarse fields
# The smooth, large-scale layers (continents, hills, river networks, lakes,
# moisture) change slowly, so they're evaluated once per chunk on a coarse
# 8 m grid and interpolated. Only the two fine detail layers are evaluated per
# point. That cuts noise work per chunk by roughly 4x. The coarse grid sits
# on a global 8 m lattice, so neighbouring chunks share identical samples and
# stay seamless. Everything is pure maths with no shared state, so chunks
# can be generated on worker threads.

const FSTEP := 8
const FN := 7                   # samples per side: local -8 .. 40
enum { F_CONT, F_HILLS, F_TRIB, F_R1, F_R2, F_LAKE, F_MOIST, F_COUNT }


class ChunkFields:
	var data := PackedFloat32Array()

	func sample(f: int, lx: float, lz: float) -> float:
		var gx := clampf((lx + 8.0) / 8.0, 0.0, 5.999)
		var gz := clampf((lz + 8.0) / 8.0, 0.0, 5.999)
		var i := int(gx)
		var j := int(gz)
		var tx := gx - i
		var tz := gz - j
		var o := f * 49 + j * 7 + i
		var a := data[o]
		var b := data[o + 1]
		var c := data[o + 7]
		var d := data[o + 8]
		return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)


func fields_for(c: Vector2i) -> ChunkFields:
	var cf := ChunkFields.new()
	cf.data.resize(F_COUNT * FN * FN)
	for j in FN:
		for i in FN:
			var ix := c.x * CHUNK - FSTEP + FSTEP * i
			var iz := c.y * CHUNK - FSTEP + FSTEP * j
			var o := j * FN + i
			cf.data[F_CONT * 49 + o] = HNoise.vnoise(ix, 0.0, iz, 0.0, 2048, world_seed ^ 0x1111)
			cf.data[F_HILLS * 49 + o] = HNoise.vnoise(ix, 0.0, iz, 0.0, 220, world_seed ^ 0x2222)
			cf.data[F_TRIB * 49 + o] = HNoise.vnoise(ix + 1777, 0.0, iz + 919, 0.0, 700, world_seed ^ 0x9B9B)
			cf.data[F_MOIST * 49 + o] = HNoise.vnoise(ix, 0.0, iz, 0.0, 300, world_seed ^ 0x5555)
			# domain warp for rivers and lakes
			var wx := (HNoise.vnoise(ix + 1201, 0.0, iz + 877, 0.0, 600, world_seed ^ 0xB1B1) - 0.5) * 520.0 \
				+ (HNoise.vnoise(ix + 313, 0.0, iz + 91, 0.0, 150, world_seed ^ 0xB3B3) - 0.5) * 70.0
			var wz := (HNoise.vnoise(ix + 659, 0.0, iz + 1489, 0.0, 600, world_seed ^ 0xB2B2) - 0.5) * 520.0 \
				+ (HNoise.vnoise(ix + 47, 0.0, iz + 271, 0.0, 150, world_seed ^ 0xB4B4) - 0.5) * 70.0
			var wix := ix + floori(wx)
			var wiz := iz + floori(wz)
			var wfx := wx - floorf(wx)
			var wfz := wz - floorf(wz)
			cf.data[F_R1 * 49 + o] = HNoise.vnoise(wix + 7919, wfx, wiz + 4513, wfz, 900, world_seed ^ 0x9999)
			cf.data[F_R2 * 49 + o] = HNoise.vnoise(wix + 3301, wfx, wiz + 2203, wfz, 320, world_seed ^ 0x9A9A)
			cf.data[F_LAKE * 49 + o] = HNoise.vnoise(wix + 2591, wfx, wiz + 1153, wfz, 300, world_seed ^ 0xAAAA)
	return cf


## Height at local position (lx, lz) of chunk c. Pass the chunk's fields
## when you have them; otherwise they're computed (slower).
func height(c: Vector2i, lx: float, lz: float, features: Array, fields: ChunkFields = null) -> float:
	if terrain_type == "flat":
		return flat_height
	if fields == null:
		fields = fields_for(c)
	var sx := _split(c.x, lx)
	var sz := _split(c.y, lz)
	var ix: int = sx[0]
	var fx: float = sx[1]
	var iz: int = sz[0]
	var fz: float = sz[1]
	# continents with the occasional sea; rolling hills; rare mountains
	var cont := fields.sample(F_CONT, lx, lz)
	var hill_n := fields.sample(F_HILLS, lx, lz)
	var det := HNoise.vnoise(ix, fx, iz, fz, 48, world_seed ^ 0x3333)
	var fine := HNoise.vnoise(ix, fx, iz, fz, 12, world_seed ^ 0x4444)
	var n := cont * 0.55 + hill_n * 0.30 + det * 0.11 + fine * 0.04
	var h := _shape(n)
	if rivers and h > -1.0:
		h = _rivers_and_lakes(fields, lx, lz, h)
	for f in features:
		var v: Vector3 = f
		var d := Vector2(lx - v.x, lz - v.z).length()
		if d < 60.0:
			var t := smoothstep(60.0, 20.0, d)
			h = lerpf(h, maxf(h, v.y + 0.02 * d), t)
	return h


## Rivers follow the 0.5 contour of domain-warped noise, so they wind,
## branch and never end abruptly; tributaries appear where a second mask
## allows. Lakes are warped blobs, kept to the lowlands. Water sits at sea
## level, so river beds and lake floors are carved just below it, with
## valleys that widen through hills. All lattice maths stays integer.
func _rivers_and_lakes(fields: ChunkFields, lx: float, lz: float, h: float) -> float:
	var r1 := absf(fields.sample(F_R1, lx, lz) - 0.5)
	var r2 := absf(fields.sample(F_R2, lx, lz) - 0.5)
	var trib := smoothstep(0.45, 0.6, fields.sample(F_TRIB, lx, lz))
	var hc := clampf(h, 0.0, 60.0)
	var carve := maxf(1.0 - smoothstep(0.012, 0.07 + hc * 0.004, r1), (1.0 - smoothstep(0.008, 0.035 + hc * 0.0016, r2)) * trib)
	var lake := smoothstep(0.77, 0.83, fields.sample(F_LAKE, lx, lz)) * (1.0 - smoothstep(16.0, 28.0, h))
	var h2 := lerpf(h, -1.8, carve)
	h2 = lerpf(h2, -3.5, lake)
	return minf(h, h2)


## Height and moisture at one global integer position, for the mini map.
## Same formula as height() with the smooth layers evaluated directly
## (no per-chunk fields) and without the finest detail layer.
## Raised islands (the spawn island and landmarks) whose 60 m reach touches
## the area from (x0, z0) to (x1, z1), in absolute metres, as
## Vector3(x, height, z). Gathered once per mini-map drawing so map_sample()
## raises the same land the real terrain does.
func features_in_area(x0: int, z0: int, x1: int, z1: int) -> Array:
	var out: Array = []
	var pad := 60
	if x1 + pad >= 16 - pad and x0 - pad <= 16 + pad and z1 + pad >= 16 - pad and z0 - pad <= 16 + pad:
		out.append(Vector3(16.0, 5.0, 16.0))   # spawn island: chunk (0,0), local (16,16)
	if not landmarks:
		return out
	var r0 := Landmarks.region_of(Vector2i(floori(float(x0 - pad) / CHUNK), floori(float(z0 - pad) / CHUNK)))
	var r1 := Landmarks.region_of(Vector2i(floori(float(x1 + pad) / CHUNK), floori(float(z1 + pad) / CHUNK)))
	for rx in range(r0.x, r1.x + 1):
		for ry in range(r0.y, r1.y + 1):
			var lm := landmark_for(rx, ry)
			if not lm["ok"]:
				continue
			var ax := float(int(lm["cx"]) * CHUNK) + float(lm["lx"])
			var az := float(int(lm["cy"]) * CHUNK) + float(lm["lz"])
			if ax >= x0 - pad and ax <= x1 + pad and az >= z0 - pad and az <= z1 + pad:
				out.append(Vector3(ax, 4.5, az))
	return out


func map_sample(ix: int, iz: int, feats: Array = []) -> Vector2:
	if terrain_type == "flat":
		return Vector2(flat_height, HNoise.vnoise(ix, 0.0, iz, 0.0, 300, world_seed ^ 0x5555))
	var cont := HNoise.vnoise(ix, 0.0, iz, 0.0, 2048, world_seed ^ 0x1111)
	var hill_n := HNoise.vnoise(ix, 0.0, iz, 0.0, 220, world_seed ^ 0x2222)
	var det := HNoise.vnoise(ix, 0.0, iz, 0.0, 48, world_seed ^ 0x3333)
	var n := cont * 0.55 + hill_n * 0.30 + det * 0.11 + 0.02
	var h := _shape(n)
	if rivers and h > -1.0:
		var wx := (HNoise.vnoise(ix + 1201, 0.0, iz + 877, 0.0, 600, world_seed ^ 0xB1B1) - 0.5) * 520.0 \
			+ (HNoise.vnoise(ix + 313, 0.0, iz + 91, 0.0, 150, world_seed ^ 0xB3B3) - 0.5) * 70.0
		var wz := (HNoise.vnoise(ix + 659, 0.0, iz + 1489, 0.0, 600, world_seed ^ 0xB2B2) - 0.5) * 520.0 \
			+ (HNoise.vnoise(ix + 47, 0.0, iz + 271, 0.0, 150, world_seed ^ 0xB4B4) - 0.5) * 70.0
		var wix := ix + floori(wx)
		var wiz := iz + floori(wz)
		var wfx := wx - floorf(wx)
		var wfz := wz - floorf(wz)
		var r1 := absf(HNoise.vnoise(wix + 7919, wfx, wiz + 4513, wfz, 900, world_seed ^ 0x9999) - 0.5)
		var r2 := absf(HNoise.vnoise(wix + 3301, wfx, wiz + 2203, wfz, 320, world_seed ^ 0x9A9A) - 0.5)
		var trib := smoothstep(0.45, 0.6, HNoise.vnoise(ix + 1777, 0.0, iz + 919, 0.0, 700, world_seed ^ 0x9B9B))
		var hc := clampf(h, 0.0, 60.0)
		var carve := maxf(1.0 - smoothstep(0.012, 0.07 + hc * 0.004, r1), (1.0 - smoothstep(0.008, 0.035 + hc * 0.0016, r2)) * trib)
		var lake := smoothstep(0.77, 0.83, HNoise.vnoise(wix + 2591, wfx, wiz + 1153, wfz, 300, world_seed ^ 0xAAAA)) * (1.0 - smoothstep(16.0, 28.0, h))
		var h2 := lerpf(h, -1.8, carve)
		h2 = lerpf(h2, -3.5, lake)
		h = minf(h, h2)
	# the same island-raising as height()
	for f in feats:
		var v: Vector3 = f
		var d := Vector2(float(ix) - v.x, float(iz) - v.z).length()
		if d < 60.0:
			h = lerpf(h, maxf(h, v.y + 0.02 * d), smoothstep(60.0, 20.0, d))
	return Vector2(h, HNoise.vnoise(ix, 0.0, iz, 0.0, 300, world_seed ^ 0x5555))


func moisture(c: Vector2i, lx: float, lz: float, fields: ChunkFields = null) -> float:
	if fields == null:
		fields = fields_for(c)
	return fields.sample(F_MOIST, lx, lz)


func uncharted_height(c: Vector2i, lx: float, lz: float) -> float:
	var sx := _split(c.x, lx)
	var sz := _split(c.y, lz)
	return ABYSS + HNoise.vnoise(sx[0], sx[1], sz[0], sz[1], 24, world_seed ^ 0x6666) * 8.0


## Vertex colour, PS2-style hand-painted look.
func color_for(h: float, slope_y: float, moist: float, jitter: float) -> Color:
	var col: Color
	if h < -3.0:
		col = Color(0.55, 0.62, 0.55).lerp(Color(0.2, 0.32, 0.4), clampf(-h / 30.0, 0.0, 1.0))
	elif h < 1.6:
		col = Color(0.96, 0.88, 0.62)
	elif h < 24.0:
		col = Color(0.62, 0.7, 0.3).lerp(Color(0.16, 0.52, 0.18), moist)
		col = col.lerp(Color(0.85, 0.8, 0.55), clampf((2.6 - h) / 1.0, 0.0, 1.0))
	elif h < 36.0:
		col = Color(0.5, 0.45, 0.4)
	else:
		col = Color(0.28, 0.24, 0.24)
	if slope_y < 0.72 and h > 1.0:
		col = col.lerp(Color(0.48, 0.42, 0.36), clampf((0.72 - slope_y) * 5.0, 0.0, 1.0))
	return col * (0.92 + jitter * 0.16)


## Deterministic scatter: tropical plants. Returns [type, local Vector3, yaw, scale].
func props_for(c: Vector2i, features: Array, fields: ChunkFields = null) -> Array:
	var out: Array = []
	if plants <= 0.0:
		return out
	if fields == null:
		fields = fields_for(c)
	var base_x := c.x * CHUNK
	var base_z := c.y * CHUNK
	# big plants on a 4 m grid
	for gx in range(0, CHUNK, 4):
		for gz in range(0, CHUNK, 4):
			var hv := HNoise.hash32(base_x + gx, base_z + gz, world_seed ^ 0x7777)
			var roll := float((hv >> 16) & 1023) / 1023.0 / plants   # density scales every chance
			if roll >= 0.25:
				continue   # no plant here whatever the ground: skip the height maths
			var lx := gx + float(hv & 255) / 255.0 * 3.5
			var lz := gz + float((hv >> 8) & 255) / 255.0 * 3.5
			var h := height(c, lx, lz, features, fields)
			if h < 0.4 or _near_feature(lx, lz, features, 14.0):
				continue
			var m := moisture(c, lx, lz, fields)
			var kind := -1
			if h < 3.0:
				if roll < 0.22: kind = PropMeshes.PALM
			elif h < 22.0:
				if m > 0.5:
					if roll < 0.07: kind = PropMeshes.JUNGLE_TREE
					elif roll < 0.15: kind = PropMeshes.BANANA
					elif roll < 0.19: kind = PropMeshes.BAMBOO
					elif roll < 0.25: kind = PropMeshes.PALM
				else:
					if roll < 0.08: kind = PropMeshes.PALM
					elif roll < 0.14: kind = PropMeshes.HIBISCUS
			elif h < 34.0:
				if roll < 0.06: kind = PropMeshes.ROCK
			if kind >= 0:
				var yaw := float((hv >> 26) & 63) / 63.0 * TAU
				var sc := 0.8 + float(hv % 97) / 97.0 * 0.5
				out.append([kind, Vector3(lx, h, lz), yaw, sc])
	# ground cover on a 2 m grid
	for gx in range(0, CHUNK, 2):
		for gz in range(0, CHUNK, 2):
			var hv := HNoise.hash32(base_x + gx, base_z + gz, world_seed ^ 0x8888)
			var roll := float(hv & 1023) / 1023.0 / plants
			if roll > 0.2:
				continue
			var lx := gx + float((hv >> 10) & 255) / 255.0 * 1.8
			var lz := gz + float((hv >> 18) & 255) / 255.0 * 1.8
			var h := height(c, lx, lz, features, fields)
			if h < 1.4 or h > 24.0:
				continue
			var m := moisture(c, lx, lz, fields)
			var kind := PropMeshes.FERN if m > 0.45 and roll < 0.12 else PropMeshes.FLOWERS
			if kind == PropMeshes.FLOWERS and roll > 0.08:
				kind = PropMeshes.MONSTERA if m > 0.55 else -1
			if kind >= 0:
				out.append([kind, Vector3(lx, h, lz), float(hv >> 26) / 63.0 * TAU, 0.8 + roll * 2.0])
	return out


func _near_feature(lx: float, lz: float, features: Array, r: float) -> bool:
	for f in features:
		var v: Vector3 = f
		if Vector2(lx - v.x, lz - v.z).length() < r:
			return true
	return false
