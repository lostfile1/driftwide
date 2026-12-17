class_name Landmarks
## Landmark placement. Must match landmarkFor() in server/world.go exactly,
## because the server checks that a player is really standing next to a
## landmark before recording the discovery.

const REGION := 8
const SYL := ["ka", "lo", "ma", "nu", "pe", "ri", "sa", "ta", "va", "wi", "ho", "le", "mo", "na", "ke", "lu"]
const TYPES := ["Monolith", "Stone Circle", "Great Banyan", "Sunken Shrine"]


static func for_region(rx: int, ry: int, sd: int) -> Dictionary:
	var M := HNoise.M
	var h0 := HNoise.hash32(rx, ry, sd ^ 0x51ED27)
	if h0 % 100 >= 45:
		return {"ok": false}
	var h1 := HNoise.hash32(rx, ry, (sd + 1) & M)
	var lm := {"ok": true, "rx": rx, "ry": ry}
	lm["cx"] = rx * REGION + (h1 % REGION)
	lm["cy"] = ry * REGION + ((h1 >> 8) % REGION)
	lm["lx"] = 4.0 + float((h1 >> 16) % 24)
	lm["lz"] = 4.0 + float((h1 >> 24) % 24)
	var t := HNoise.hash32(rx, ry, (sd + 2) & M) % 4
	lm["type"] = t
	var hn := HNoise.hash32(rx, ry, (sd + 3) & M)
	var n := 2 + (hn % 2)
	var s := ""
	for i in n:
		s += SYL[(hn >> (4 * i + 1)) & 15]
	lm["name"] = s.substr(0, 1).to_upper() + s.substr(1) + " " + TYPES[t]
	return lm


static func region_of(chunk: Vector2i) -> Vector2i:
	return Vector2i(HNoise.fdiv(chunk.x, REGION), HNoise.fdiv(chunk.y, REGION))
