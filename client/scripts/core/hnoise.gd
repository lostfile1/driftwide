class_name HNoise
## Integer-lattice hashing and value noise.
##
## Why there are no Far Lands: every sample point is split into an exact
## integer metre (64-bit int) plus a small fraction in [0, 1). The lattice
## cell is found with integer maths and only the in-cell fraction is ever a
## float, so precision is identical at chunk 0 and at chunk 1,000,000,000.
## Rendering stays precise because the world is re-centred on the player
## (floating origin, see world.gd), so floats never hold big numbers.
##
## hash32 must match server/world.go exactly. All products stay below 2^63
## so GDScript's 64-bit ints never overflow.

const M := 0xFFFFFFFF


static func mix32(h: int) -> int:
	h = h ^ (h >> 16)
	h = (h * 0x7feb352d) & M
	h = h ^ (h >> 15)
	h = (h * 0x5bd1e995) & M
	h = h ^ (h >> 16)
	return h


static func hash32(x: int, y: int, sd: int) -> int:
	var h := sd & M
	h = mix32(h ^ (x & M))
	h = mix32(h ^ (y & M) ^ 0x9e3779b9)
	return h


static func h01(x: int, y: int, sd: int) -> float:
	return float(hash32(x, y, sd)) / 4294967295.0


## Floor division for ints (GDScript's / truncates toward zero).
static func fdiv(a: int, b: int) -> int:
	@warning_ignore("integer_division")
	return (a - posmod(a, b)) / b


## Smooth value noise in [0,1]. (ix + fx, iz + fz) is the global position in
## metres; s is the lattice spacing in whole metres.
static func vnoise(ix: int, fx: float, iz: int, fz: float, s: int, sd: int) -> float:
	var gx := fdiv(ix, s)
	var gz := fdiv(iz, s)
	var tx := (float(posmod(ix, s)) + fx) / float(s)
	var tz := (float(posmod(iz, s)) + fz) / float(s)
	tx = tx * tx * (3.0 - 2.0 * tx)
	tz = tz * tz * (3.0 - 2.0 * tz)
	var a := h01(gx, gz, sd)
	var b := h01(gx + 1, gz, sd)
	var c := h01(gx, gz + 1, sd)
	var d := h01(gx + 1, gz + 1, sd)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)
