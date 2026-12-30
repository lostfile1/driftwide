class_name Pieces
## The building catalog: 64 pieces in 7 categories. Each piece is described
## as a few simple shapes and built into a low-poly, vertex-coloured mesh.
## Origin = bottom centre. Walls run along X and are 0.2 m thick in Z.
##
## The index of each entry is what goes over the network, so only ever add
## new pieces at the END of the list (and raise piece_types on the server).

const STEPS := 24                      # rotation steps (15 degrees)
const TEXT_KINDS := [45, 46, 56]
const ZIPLINE := 51
const GUESTBOOK := 55
const PORTAL := 56
const ZIP_ANCHOR := Vector3(0, 3.85, 0)   # where the cable hangs from a Zipline Post
const WATER := Color(0.22, 0.58, 0.72)
const WATER_LAYER := 8                    # physics layer of swimmable water volumes
const NOWALK_LAYER := 2                   # pieces you walk through (water); building tools still see them

const COLORS := [
	Color(0.82, 0.68, 0.45), Color(0.6, 0.45, 0.3), Color(0.38, 0.25, 0.16), Color(0.95, 0.93, 0.86),
	Color(0.95, 0.45, 0.38), Color(0.2, 0.7, 0.7), Color(1.0, 0.82, 0.3), Color(0.35, 0.6, 0.3),
	Color(0.4, 0.45, 0.55), Color(0.78, 0.42, 0.25), Color(0.45, 0.7, 0.95), Color(1.0, 0.5, 0.7),
	Color(0.7, 0.58, 0.9), Color(0.2, 0.2, 0.22), Color(0.6, 0.9, 0.75), Color(1.0, 0.95, 0.78)]
const COLOR_NAMES := ["sand", "driftwood", "dark wood", "white", "coral", "lagoon", "sunflower", "palm",
	"slate", "terracotta", "sky", "hibiscus", "lavender", "charcoal", "mint", "cream"]

const CATEGORIES := ["Structure", "Roofs", "Docks & Beach", "Lights", "Furniture", "Nature", "Signs"]

const STRAW := Color(0.86, 0.72, 0.42)
const WOOD := Color(0.42, 0.29, 0.18)
const STONE := Color(0.5, 0.48, 0.45)
const LEAF := Color(0.22, 0.55, 0.2)
const FLAME := Color(1.6, 1.1, 0.35)
const WARM := Color(1.0, 0.72, 0.38)

# Each entry: name, category index, size (for snapping), parts, optional light / text.
# Optional "use": what pressing F does ("door" swings open, "light" and "fire"
# switch off and on, "jukebox" cycles tunes); the server keeps the state.
# Optional "seat": spots you can sit on (press F), in the piece's own space;
# the sitter faces -Z.
# Part shapes: ["box", min, max, colour], ["prism", from, to, r_from, r_to, sides, colour],
# ["wedge", min, max, colour] (rises toward +Z), ["wedge_back", min, max, colour] (rises toward -Z),
# ["cone", base_centre, radius, height, sides, colour], ["blob", centre, radii, colour],
# ["palm"], ["leaves", centre, count, length, colour].
# A colour of 1.0 (a number) means "the piece colour times that"; a Color is fixed.
static var CATALOG := [
	# --- Structure (0-14)
	{"name": "Floor", "cat": 0, "size": Vector3(2, 0.2, 2), "parts": [["box", Vector3(-1, 0, -1), Vector3(1, 0.2, 1), 1.0]]},
	{"name": "Big Floor", "cat": 0, "size": Vector3(4, 0.2, 4), "parts": [["box", Vector3(-2, 0, -2), Vector3(2, 0.2, 2), 1.0]]},
	{"name": "Half Floor", "cat": 0, "size": Vector3(2, 0.2, 1), "parts": [["box", Vector3(-1, 0, -0.5), Vector3(1, 0.2, 0.5), 1.0]]},
	{"name": "Wall", "cat": 0, "size": Vector3(2, 2.6, 0.2), "parts": [["box", Vector3(-1, 0, -0.1), Vector3(1, 2.6, 0.1), 1.0]]},
	{"name": "Half Wall", "cat": 0, "size": Vector3(2, 1.3, 0.2), "parts": [["box", Vector3(-1, 0, -0.1), Vector3(1, 1.3, 0.1), 1.0]]},
	{"name": "Window Wall", "cat": 0, "size": Vector3(2, 2.6, 0.2), "parts": [
		["box", Vector3(-1, 0, -0.1), Vector3(1, 1.0, 0.1), 1.0], ["box", Vector3(-1, 2.0, -0.1), Vector3(1, 2.6, 0.1), 1.0],
		["box", Vector3(-1, 1.0, -0.1), Vector3(-0.55, 2.0, 0.1), 1.0], ["box", Vector3(0.55, 1.0, -0.1), Vector3(1, 2.0, 0.1), 1.0],
		["box", Vector3(-0.6, 0.95, -0.14), Vector3(0.6, 1.02, 0.14), 0.8]]},
	{"name": "Door Frame", "cat": 0, "size": Vector3(2, 2.6, 0.2), "parts": [
		["box", Vector3(-1, 0, -0.1), Vector3(-0.5, 2.6, 0.1), 1.0], ["box", Vector3(0.5, 0, -0.1), Vector3(1, 2.6, 0.1), 1.0],
		["box", Vector3(-0.5, 2.1, -0.1), Vector3(0.5, 2.6, 0.1), 1.0]]},
	{"name": "Wide Arch", "cat": 0, "size": Vector3(2, 2.6, 0.3), "parts": [
		["box", Vector3(-1, 0, -0.15), Vector3(-0.75, 2.6, 0.15), 1.0], ["box", Vector3(0.75, 0, -0.15), Vector3(1, 2.6, 0.15), 1.0],
		["box", Vector3(-0.75, 2.25, -0.15), Vector3(0.75, 2.6, 0.15), 1.0],
		["box", Vector3(-0.75, 1.95, -0.15), Vector3(-0.45, 2.25, 0.15), 0.9], ["box", Vector3(0.45, 1.95, -0.15), Vector3(0.75, 2.25, 0.15), 0.9]]},
	{"name": "Pillar", "cat": 0, "size": Vector3(0.3, 2.6, 0.3), "parts": [["box", Vector3(-0.15, 0, -0.15), Vector3(0.15, 2.6, 0.15), 1.0]]},
	{"name": "Beam", "cat": 0, "size": Vector3(2, 0.25, 0.25), "parts": [["box", Vector3(-1, 0, -0.125), Vector3(1, 0.25, 0.125), 1.0]]},
	{"name": "Fence", "cat": 0, "size": Vector3(2, 1.1, 0.15), "parts": [
		["box", Vector3(-1, 0, -0.07), Vector3(-0.86, 1.1, 0.07), 0.85], ["box", Vector3(0.86, 0, -0.07), Vector3(1, 1.1, 0.07), 0.85],
		["box", Vector3(-1, 0.35, -0.04), Vector3(1, 0.47, 0.04), 1.0], ["box", Vector3(-1, 0.8, -0.04), Vector3(1, 0.92, 0.04), 1.0]]},
	{"name": "Railing", "cat": 0, "size": Vector3(2, 1.0, 0.1), "parts": [
		["box", Vector3(-1, 0.92, -0.06), Vector3(1, 1.0, 0.06), 1.0],
		["box", Vector3(-0.97, 0, -0.03), Vector3(-0.91, 0.92, 0.03), 0.9], ["box", Vector3(-0.53, 0, -0.03), Vector3(-0.47, 0.92, 0.03), 0.9],
		["box", Vector3(-0.03, 0, -0.03), Vector3(0.03, 0.92, 0.03), 0.9], ["box", Vector3(0.47, 0, -0.03), Vector3(0.53, 0.92, 0.03), 0.9],
		["box", Vector3(0.91, 0, -0.03), Vector3(0.97, 0.92, 0.03), 0.9]]},
	{"name": "Stairs", "cat": 0, "size": Vector3(2, 2.6, 2), "parts": [
		["box", Vector3(-1, 0, -1), Vector3(1, 0.52, 1), 1.0], ["box", Vector3(-1, 0.52, -0.6), Vector3(1, 1.04, 1), 0.95],
		["box", Vector3(-1, 1.04, -0.2), Vector3(1, 1.56, 1), 1.0], ["box", Vector3(-1, 1.56, 0.2), Vector3(1, 2.08, 1), 0.95],
		["box", Vector3(-1, 2.08, 0.6), Vector3(1, 2.6, 1), 1.0]]},
	{"name": "Ramp", "cat": 0, "size": Vector3(2, 1.3, 2), "parts": [["wedge", Vector3(-1, 0, -1), Vector3(1, 1.3, 1), 1.0]]},
	{"name": "Ladder", "cat": 0, "size": Vector3(0.8, 2.6, 0.1), "parts": [
		["box", Vector3(-0.4, 0, -0.04), Vector3(-0.32, 2.6, 0.04), 1.0], ["box", Vector3(0.32, 0, -0.04), Vector3(0.4, 2.6, 0.04), 1.0],
		["box", Vector3(-0.32, 0.3, -0.03), Vector3(0.32, 0.36, 0.03), 0.85], ["box", Vector3(-0.32, 0.75, -0.03), Vector3(0.32, 0.81, 0.03), 0.85],
		["box", Vector3(-0.32, 1.2, -0.03), Vector3(0.32, 1.26, 0.03), 0.85], ["box", Vector3(-0.32, 1.65, -0.03), Vector3(0.32, 1.71, 0.03), 0.85],
		["box", Vector3(-0.32, 2.1, -0.03), Vector3(0.32, 2.16, 0.03), 0.85]]},
	# --- Roofs (15-20)
	{"name": "Slope Roof", "cat": 1, "size": Vector3(2.2, 1.2, 2.2), "parts": [["wedge", Vector3(-1.1, 0, -1.1), Vector3(1.1, 1.2, 1.1), 1.0]]},
	{"name": "Steep Roof", "cat": 1, "size": Vector3(2.2, 2.2, 2.2), "parts": [["wedge", Vector3(-1.1, 0, -1.1), Vector3(1.1, 2.2, 1.1), 1.0]]},
	{"name": "Roof Peak", "cat": 1, "size": Vector3(2.2, 1.2, 2.2), "parts": [
		["wedge", Vector3(-1.1, 0, -1.1), Vector3(1.1, 1.2, 0), 1.0], ["wedge_back", Vector3(-1.1, 0, 0), Vector3(1.1, 1.2, 1.1), 0.9]]},
	{"name": "Flat Roof", "cat": 1, "size": Vector3(2.2, 0.3, 2.2), "parts": [
		["box", Vector3(-1.1, 0, -1.1), Vector3(1.1, 0.15, 1.1), 1.0], ["box", Vector3(-1.1, 0.15, -1.1), Vector3(1.1, 0.3, -0.95), 0.85],
		["box", Vector3(-1.1, 0.15, 0.95), Vector3(1.1, 0.3, 1.1), 0.85]]},
	{"name": "Thatch Hut Roof", "cat": 1, "size": Vector3(3.6, 1.8, 3.6), "parts": [["cone", Vector3.ZERO, 1.8, 1.8, 10, STRAW]]},
	{"name": "Thatch Slope", "cat": 1, "size": Vector3(2.4, 1.3, 2.4), "parts": [
		["wedge", Vector3(-1.2, 0, -1.2), Vector3(1.2, 1.3, 1.2), STRAW], ["box", Vector3(-1.2, -0.08, -1.25), Vector3(1.2, 0.08, -1.05), STRAW * 0.8]]},
	# --- Docks & beach (21-27)
	{"name": "Dock Planks", "cat": 2, "size": Vector3(2, 0.15, 4), "parts": [
		["box", Vector3(-1, 0, -2), Vector3(-0.52, 0.15, 2), 1.0], ["box", Vector3(-0.48, 0, -2), Vector3(-0.02, 0.15, 2), 0.92],
		["box", Vector3(0.02, 0, -2), Vector3(0.48, 0.15, 2), 1.0], ["box", Vector3(0.52, 0, -2), Vector3(1, 0.15, 2), 0.92]]},
	{"name": "Dock Post", "cat": 2, "size": Vector3(0.3, 2.5, 0.3), "parts": [["prism", Vector3(0, -1.5, 0), Vector3(0, 1.0, 0), 0.15, 0.14, 6, 1.0]]},
	{"name": "Rope Bridge", "cat": 2, "size": Vector3(1.4, 1.1, 2), "parts": [
		["box", Vector3(-0.6, 0, -0.95), Vector3(0.6, 0.08, -0.55), 1.0], ["box", Vector3(-0.6, 0, -0.45), Vector3(0.6, 0.08, -0.05), 0.92],
		["box", Vector3(-0.6, 0, 0.05), Vector3(0.6, 0.08, 0.45), 1.0], ["box", Vector3(-0.6, 0, 0.55), Vector3(0.6, 0.08, 0.95), 0.92],
		["box", Vector3(-0.7, 1.0, -1), Vector3(-0.66, 1.04, 1), STRAW], ["box", Vector3(0.66, 1.0, -1), Vector3(0.7, 1.04, 1), STRAW]]},
	{"name": "Beach Umbrella", "cat": 2, "size": Vector3(2.4, 2.4, 2.4), "parts": [
		["prism", Vector3.ZERO, Vector3(0, 2.2, 0), 0.04, 0.04, 4, Color(0.95, 0.95, 0.9)], ["cone", Vector3(0, 1.9, 0), 1.2, 0.5, 8, 1.0]]},
	{"name": "Surfboard", "cat": 2, "size": Vector3(0.6, 2.0, 0.15), "parts": [["blob", Vector3(0, 1.0, 0), Vector3(0.28, 1.0, 0.06), 1.0]]},
	{"name": "Hammock", "cat": 2, "size": Vector3(3.2, 1.6, 1), "seat": [Vector3(0, 0.72, 0)], "parts": [
		["prism", Vector3(-1.6, 0, 0), Vector3(-1.6, 1.6, 0), 0.08, 0.07, 5, WOOD], ["prism", Vector3(1.6, 0, 0), Vector3(1.6, 1.6, 0), 0.08, 0.07, 5, WOOD],
		["hammock", 1.0]]},
	{"name": "Fire Pit", "cat": 2, "size": Vector3(1.4, 0.6, 1.4), "use": "fire", "light": [Vector3(0, 0.8, 0), WARM, 10.0], "parts": [["firepit"]]},
	# --- Lights (28-30)
	{"name": "Tiki Torch", "cat": 3, "size": Vector3(0.3, 2.4, 0.3), "use": "fire", "light": [Vector3(0, 2.4, 0), WARM, 9.0], "parts": [
		["prism", Vector3.ZERO, Vector3(0, 1.9, 0), 0.07, 0.06, 5, WOOD], ["prism", Vector3(0, 1.9, 0), Vector3(0, 2.2, 0), 0.12, 0.14, 6, 1.0],
		["blob", Vector3(0, 2.35, 0), Vector3(0.12, 0.2, 0.12), FLAME]]},
	{"name": "Lantern Post", "cat": 3, "size": Vector3(0.4, 2.3, 0.4), "use": "light", "light": [Vector3(0, 2.0, 0), WARM, 10.0], "parts": [
		["box", Vector3(-0.06, 0, -0.06), Vector3(0.06, 1.8, 0.06), 1.0], ["box", Vector3(-0.17, 1.8, -0.17), Vector3(0.17, 2.2, 0.17), FLAME * 0.8],
		["box", Vector3(-0.2, 2.2, -0.2), Vector3(0.2, 2.3, 0.2), 1.0]]},
	{"name": "Hanging Lantern", "cat": 3, "size": Vector3(0.4, 0.8, 0.4), "use": "light", "light": [Vector3(0, 0.25, 0), WARM, 8.0], "parts": [
		["box", Vector3(-0.015, 0.45, -0.015), Vector3(0.015, 0.8, 0.015), Color(0.2, 0.2, 0.2)],
		["box", Vector3(-0.15, 0.05, -0.15), Vector3(0.15, 0.45, 0.15), FLAME * 0.8], ["box", Vector3(-0.18, 0.4, -0.18), Vector3(0.18, 0.48, 0.18), 1.0],
		["box", Vector3(-0.18, 0, -0.18), Vector3(0.18, 0.06, 0.18), 1.0]]},
	# --- Furniture (31-40)
	{"name": "Bench", "cat": 4, "size": Vector3(1.8, 0.5, 0.5), "seat": [Vector3(-0.45, 0.5, 0), Vector3(0.45, 0.5, 0)], "parts": [
		["box", Vector3(-0.9, 0.4, -0.25), Vector3(0.9, 0.5, 0.25), 1.0],
		["box", Vector3(-0.8, 0, -0.2), Vector3(-0.68, 0.4, 0.2), 0.8], ["box", Vector3(0.68, 0, -0.2), Vector3(0.8, 0.4, 0.2), 0.8]]},
	{"name": "Chair", "cat": 4, "size": Vector3(0.6, 1.0, 0.6), "seat": [Vector3(0, 0.5, -0.03)], "parts": [
		["box", Vector3(-0.3, 0.42, -0.3), Vector3(0.3, 0.5, 0.3), 1.0], ["box", Vector3(-0.3, 0.5, 0.22), Vector3(0.3, 1.0, 0.3), 1.0],
		["box", Vector3(-0.28, 0, -0.28), Vector3(-0.22, 0.42, -0.22), 0.8], ["box", Vector3(0.22, 0, -0.28), Vector3(0.28, 0.42, -0.22), 0.8],
		["box", Vector3(-0.28, 0, 0.22), Vector3(-0.22, 0.42, 0.28), 0.8], ["box", Vector3(0.22, 0, 0.22), Vector3(0.28, 0.42, 0.28), 0.8]]},
	{"name": "Table", "cat": 4, "size": Vector3(1.6, 0.8, 1), "parts": [
		["box", Vector3(-0.8, 0.72, -0.5), Vector3(0.8, 0.8, 0.5), 1.0],
		["box", Vector3(-0.72, 0, -0.42), Vector3(-0.64, 0.72, -0.34), 0.8], ["box", Vector3(0.64, 0, -0.42), Vector3(0.72, 0.72, -0.34), 0.8],
		["box", Vector3(-0.72, 0, 0.34), Vector3(-0.64, 0.72, 0.42), 0.8], ["box", Vector3(0.64, 0, 0.34), Vector3(0.72, 0.72, 0.42), 0.8]]},
	{"name": "Bed", "cat": 4, "size": Vector3(1.2, 0.6, 2.1), "seat": [Vector3(0, 0.5, -0.85)], "parts": [
		["box", Vector3(-0.6, 0, -1.05), Vector3(0.6, 0.3, 1.05), WOOD], ["box", Vector3(-0.55, 0.3, -1.0), Vector3(0.55, 0.5, 1.0), 1.0],
		["box", Vector3(-0.4, 0.5, 0.65), Vector3(0.4, 0.62, 0.95), Color(0.97, 0.97, 0.95)]]},
	{"name": "Shelf", "cat": 4, "size": Vector3(1.2, 1.8, 0.4), "parts": [
		["box", Vector3(-0.6, 0, 0.15), Vector3(0.6, 1.8, 0.2), 0.85],
		["box", Vector3(-0.6, 0.05, -0.2), Vector3(0.6, 0.1, 0.2), 1.0], ["box", Vector3(-0.6, 0.65, -0.2), Vector3(0.6, 0.7, 0.2), 1.0],
		["box", Vector3(-0.6, 1.25, -0.2), Vector3(0.6, 1.3, 0.2), 1.0], ["box", Vector3(-0.6, 1.75, -0.2), Vector3(0.6, 1.8, 0.2), 1.0],
		["box", Vector3(-0.6, 0, -0.2), Vector3(-0.55, 1.8, 0.2), 0.9], ["box", Vector3(0.55, 0, -0.2), Vector3(0.6, 1.8, 0.2), 0.9]]},
	{"name": "Rug", "cat": 4, "size": Vector3(2, 0.03, 1.4), "parts": [
		["box", Vector3(-1, 0, -0.7), Vector3(1, 0.02, 0.7), Color(0.95, 0.9, 0.78)], ["box", Vector3(-0.85, 0.01, -0.55), Vector3(0.85, 0.03, 0.55), 1.0]]},
	{"name": "Counter", "cat": 4, "size": Vector3(2, 1.0, 0.7), "parts": [
		["box", Vector3(-1, 0, -0.3), Vector3(1, 0.9, 0.35), 1.0], ["box", Vector3(-1.02, 0.9, -0.35), Vector3(1.02, 1.0, 0.37), Color(0.95, 0.93, 0.86)]]},
	{"name": "Crate", "cat": 4, "size": Vector3(0.8, 0.8, 0.8), "parts": [
		["box", Vector3(-0.4, 0, -0.4), Vector3(0.4, 0.8, 0.4), 1.0], ["box", Vector3(-0.42, 0.35, -0.42), Vector3(0.42, 0.45, 0.42), 0.75]]},
	{"name": "Barrel", "cat": 4, "size": Vector3(0.7, 1.0, 0.7), "parts": [
		["prism", Vector3.ZERO, Vector3(0, 0.5, 0), 0.3, 0.36, 8, 1.0], ["prism", Vector3(0, 0.5, 0), Vector3(0, 1.0, 0), 0.36, 0.3, 8, 1.0],
		["prism", Vector3(0, 0.2, 0), Vector3(0, 0.26, 0), 0.35, 0.35, 8, Color(0.3, 0.3, 0.3)],
		["prism", Vector3(0, 0.74, 0), Vector3(0, 0.8, 0), 0.35, 0.35, 8, Color(0.3, 0.3, 0.3)]]},
	{"name": "Potted Plant", "cat": 4, "size": Vector3(0.6, 1.0, 0.6), "parts": [
		["prism", Vector3.ZERO, Vector3(0, 0.4, 0), 0.18, 0.25, 8, 1.0], ["leaves", Vector3(0, 0.38, 0), 7, 0.6, LEAF]]},
	# --- Nature (41-44)
	{"name": "Palm Tree", "cat": 5, "size": Vector3(1, 7, 1), "parts": [["palm"]]},
	{"name": "Flower Bed", "cat": 5, "size": Vector3(2, 0.4, 1), "parts": [["flowerbed"]]},
	{"name": "Hedge", "cat": 5, "size": Vector3(2, 1.1, 0.8), "parts": [
		["blob", Vector3(-0.5, 0.55, 0), Vector3(0.65, 0.6, 0.45), LEAF], ["blob", Vector3(0.5, 0.55, 0), Vector3(0.65, 0.6, 0.45), LEAF * 1.08]]},
	{"name": "Boulder", "cat": 5, "size": Vector3(2.2, 1.4, 1.8), "parts": [
		["blob", Vector3(0, 0.6, 0), Vector3(1.1, 0.8, 0.9), STONE], ["blob", Vector3(0.7, 0.3, 0.4), Vector3(0.5, 0.4, 0.5), STONE * 0.9]]},
	# --- Signs (45-46)
	# "text": [centre of the writing, unused, writable area of the board (m)]
	# The post stops just inside the board's bottom edge and is thinner than
	# the board, so it never pokes out above or shows through the face.
	{"name": "Sign Post", "cat": 6, "size": Vector3(1.2, 1.75, 0.1), "text": [Vector3(0, 1.45, 0.06), 0.0, Vector2(1.06, 0.5)], "parts": [
		["box", Vector3(-0.05, 0, -0.035), Vector3(0.05, 1.22, 0.035), WOOD], ["box", Vector3(-0.6, 1.15, -0.05), Vector3(0.6, 1.75, 0.05), 1.0]]},
	{"name": "Wall Sign", "cat": 6, "size": Vector3(1.2, 0.6, 0.06), "text": [Vector3(0, 0.3, 0.04), 0.0, Vector2(1.06, 0.5)], "parts": [
		["box", Vector3(-0.6, 0, -0.03), Vector3(0.6, 0.6, 0.03), 1.0]]},
	# --- Interactive (47-49), added later so older pieces keep their numbers
	# A door fills the opening of a Door Frame and swings on its left edge.
	{"name": "Door", "cat": 0, "size": Vector3(1.0, 2.1, 0.1), "use": "door", "parts": [
		["box", Vector3(-0.49, 0, -0.045), Vector3(0.49, 2.08, 0.045), 1.0],
		["box", Vector3(-0.47, 0.3, -0.055), Vector3(0.47, 0.4, 0.055), 0.8], ["box", Vector3(-0.47, 1.68, -0.055), Vector3(0.47, 1.78, 0.055), 0.8],
		["box", Vector3(0.3, 0.98, -0.09), Vector3(0.38, 1.06, 0.09), Color(0.22, 0.2, 0.18)]]},
	{"name": "Jukebox", "cat": 4, "size": Vector3(0.9, 1.5, 0.6), "use": "jukebox", "light": [Vector3(0, 0.9, -0.6), Color(1.0, 0.55, 0.85), 4.0], "parts": [
		["box", Vector3(-0.45, 0, -0.3), Vector3(0.45, 1.2, 0.3), 1.0], ["blob", Vector3(0, 1.2, 0), Vector3(0.45, 0.3, 0.3), 1.0],
		["box", Vector3(-0.34, 0.56, -0.32), Vector3(0.34, 1.08, -0.3), Color(1.5, 0.8, 1.25)],
		["box", Vector3(-0.42, 1.12, -0.33), Vector3(0.42, 1.18, -0.3), FLAME * 0.9],
		["box", Vector3(-0.3, 0.12, -0.32), Vector3(0.3, 0.46, -0.3), Color(0.15, 0.12, 0.1)]]},
	{"name": "Campfire", "cat": 2, "size": Vector3(1.2, 1.0, 1.2), "use": "fire", "light": [Vector3(0, 0.7, 0), WARM, 10.0], "parts": [["campfire"]]},
	# A Photo Frame shows one of your photos (press F on it to choose)
	{"name": "Photo Frame", "cat": 6, "size": Vector3(1.0, 0.8, 0.06), "frame": true, "parts": [
		["box", Vector3(-0.5, 0, -0.03), Vector3(0.5, 0.07, 0.03), 1.0], ["box", Vector3(-0.5, 0.73, -0.03), Vector3(0.5, 0.8, 0.03), 1.0],
		["box", Vector3(-0.5, 0.07, -0.03), Vector3(-0.43, 0.73, 0.03), 1.0], ["box", Vector3(0.43, 0.07, -0.03), Vector3(0.5, 0.73, 0.03), 1.0],
		["box", Vector3(-0.43, 0.07, -0.025), Vector3(0.43, 0.73, 0.0), Color(0.2, 0.18, 0.16)]]},
	# --- Getting around, gardens and visitors (51-56)
	# A Zipline Post links to the nearest post of the SAME colour within 120 m.
	{"name": "Zipline Post", "cat": 2, "size": Vector3(0.6, 4.2, 0.6), "use": "zipline", "parts": [
		["prism", Vector3.ZERO, Vector3(0, 4.0, 0), 0.13, 0.11, 6, 1.0],
		["box", Vector3(-0.3, 3.7, -0.06), Vector3(0.3, 3.82, 0.06), WOOD], ["prism", Vector3(0, 3.85, -0.08), Vector3(0, 3.85, 0.08), 0.1, 0.1, 8, Color(0.3, 0.3, 0.32)],
		["box", Vector3(-0.22, 0.0, -0.22), Vector3(0.22, 0.25, 0.22), STONE]]},
	# Garden pieces grow over real time ("grow": the parts at each stage);
	# "parts" is how they look fully grown (for the catalog and the ghost).
	{"name": "Palm Sapling", "cat": 5, "size": Vector3(1, 7, 1), "use": "garden", "parts": [["palm"]], "grow": [
		[["blob", Vector3(0, 0, 0), Vector3(0.4, 0.12, 0.4), Color(0.32, 0.22, 0.13)], ["leaves", Vector3(0, 0.1, 0), 3, 0.22, LEAF]],
		[["blob", Vector3(0, 0, 0), Vector3(0.4, 0.12, 0.4), Color(0.32, 0.22, 0.13)], ["prism", Vector3.ZERO, Vector3(0.03, 0.7, 0), 0.06, 0.045, 5, Color(0.55, 0.42, 0.28)],
			["leaves", Vector3(0.03, 0.7, 0), 5, 0.55, LEAF]],
		[["prism", Vector3.ZERO, Vector3(0.1, 2.4, 0), 0.12, 0.08, 6, Color(0.55, 0.42, 0.28)], ["leaves", Vector3(0.1, 2.4, 0), 7, 1.2, LEAF]],
		[["palm"]]]},
	{"name": "Flower Seeds", "cat": 5, "size": Vector3(2, 0.4, 1), "use": "garden", "parts": [["flowerbed"]], "grow": [
		[["seedbed", 0]], [["seedbed", 1]], [["seedbed", 2]], [["flowerbed"]]]},
	{"name": "Veggie Patch", "cat": 5, "size": Vector3(2, 0.6, 2), "use": "garden", "parts": [["veggies", 3]], "grow": [
		[["veggies", 0]], [["veggies", 1]], [["veggies", 2]], [["veggies", 3]]]},
	{"name": "Guestbook", "cat": 4, "size": Vector3(0.6, 1.15, 0.5), "use": "guestbook", "parts": [
		["box", Vector3(-0.2, 0, -0.2), Vector3(0.2, 0.06, 0.2), 0.8], ["box", Vector3(-0.05, 0.06, -0.05), Vector3(0.05, 0.9, 0.05), 1.0],
		["wedge_back", Vector3(-0.3, 0.88, -0.22), Vector3(0.3, 1.02, 0.22), 1.0],
		["wedge_back", Vector3(-0.27, 0.99, -0.19), Vector3(-0.01, 1.11, 0.19), Color(0.97, 0.95, 0.88)],
		["wedge_back", Vector3(0.01, 0.99, -0.19), Vector3(0.27, 1.11, 0.19), Color(0.97, 0.95, 0.88)],
		["box", Vector3(-0.012, 1.0, -0.19), Vector3(0.012, 1.12, 0.19), Color(0.55, 0.15, 0.12)]]},
	# A Portal sends you to another Driftwide server (its text is the address).
	{"name": "Portal", "cat": 6, "size": Vector3(2.6, 3.4, 0.6), "use": "portal", "light": [Vector3(0, 1.5, 0), Color(0.45, 0.95, 1.0), 7.0],
		"text": [Vector3(0, 3.14, 0.31), 0.0, Vector2(2.2, 0.3)], "parts": [
		["box", Vector3(-1.3, 0, -0.3), Vector3(-0.9, 2.9, 0.3), 1.0], ["box", Vector3(0.9, 0, -0.3), Vector3(1.3, 2.9, 0.3), 1.0],
		["box", Vector3(-1.4, 2.9, -0.3), Vector3(1.4, 3.4, 0.3), 1.0],
		["box", Vector3(-1.38, 0, -0.32), Vector3(-0.82, 0.25, 0.32), 0.8], ["box", Vector3(0.82, 0, -0.32), Vector3(1.38, 0.25, 0.32), 0.8],
		["box", Vector3(-0.9, 0.05, -0.02), Vector3(0.9, 2.9, 0.02), Color(0.45, 1.3, 1.5)],
		["blob", Vector3(0, 1.45, 0), Vector3(0.55, 0.9, 0.05), Color(0.8, 1.6, 1.7)]]},
	# --- Instruments (57-59): press F to play, number keys 1-8 for notes
	{"name": "Steel Drum", "cat": 4, "size": Vector3(0.9, 1.0, 0.9), "use": "instrument", "instrument": "steel", "parts": [
		["prism", Vector3(0.3, 0, 0), Vector3(0.22, 0.82, 0), 0.025, 0.025, 4, Color(0.3, 0.3, 0.32)],
		["prism", Vector3(-0.15, 0, 0.26), Vector3(-0.11, 0.82, 0.19), 0.025, 0.025, 4, Color(0.3, 0.3, 0.32)],
		["prism", Vector3(-0.15, 0, -0.26), Vector3(-0.11, 0.82, -0.19), 0.025, 0.025, 4, Color(0.3, 0.3, 0.32)],
		["prism", Vector3(0, 0.72, 0), Vector3(0, 0.96, 0), 0.42, 0.43, 14, 1.0],
		["prism", Vector3(0, 0.955, 0), Vector3(0, 0.975, 0), 0.43, 0.4, 14, Color(0.78, 0.78, 0.8)],
		["blob", Vector3(0.18, 0.975, 0), Vector3(0.1, 0.012, 0.08), Color(0.55, 0.55, 0.58)],
		["blob", Vector3(-0.12, 0.975, 0.15), Vector3(0.09, 0.012, 0.08), Color(0.55, 0.55, 0.58)],
		["blob", Vector3(-0.12, 0.975, -0.15), Vector3(0.09, 0.012, 0.08), Color(0.55, 0.55, 0.58)],
		["blob", Vector3(0.0, 0.977, 0), Vector3(0.07, 0.01, 0.07), Color(0.5, 0.5, 0.53)]]},
	{"name": "Ukulele", "cat": 4, "size": Vector3(0.5, 1.0, 0.4), "use": "instrument", "instrument": "uke", "parts": [
		["box", Vector3(-0.18, 0, -0.15), Vector3(0.18, 0.05, 0.15), WOOD], ["box", Vector3(-0.02, 0.05, -0.1), Vector3(0.02, 0.32, -0.06), WOOD],
		["blob", Vector3(0, 0.34, 0), Vector3(0.17, 0.15, 0.06), 1.0], ["blob", Vector3(0, 0.55, 0), Vector3(0.13, 0.12, 0.055), 1.0],
		["blob", Vector3(0, 0.47, 0.05), Vector3(0.045, 0.045, 0.01), Color(0.12, 0.08, 0.05)],
		["box", Vector3(-0.028, 0.62, -0.015), Vector3(0.028, 0.92, 0.025), Color(0.35, 0.22, 0.12)],
		["box", Vector3(-0.045, 0.92, -0.02), Vector3(0.045, 1.0, 0.025), Color(0.3, 0.18, 0.1)],
		["box", Vector3(-0.05, 0.3, 0.04), Vector3(0.05, 0.32, 0.065), Color(0.2, 0.13, 0.08)]]},
	{"name": "Bongos", "cat": 4, "size": Vector3(0.75, 0.78, 0.45), "use": "instrument", "instrument": "bongo", "parts": [
		["box", Vector3(-0.3, 0, -0.18), Vector3(0.32, 0.05, 0.18), WOOD], ["box", Vector3(-0.03, 0.05, -0.03), Vector3(0.03, 0.5, 0.03), WOOD],
		["box", Vector3(-0.18, 0.5, -0.04), Vector3(0.2, 0.55, 0.04), WOOD],
		["prism", Vector3(-0.17, 0.5, 0), Vector3(-0.17, 0.74, 0), 0.1, 0.13, 10, 1.0],
		["prism", Vector3(0.19, 0.5, 0), Vector3(0.19, 0.72, 0), 0.12, 0.16, 10, 1.0],
		["prism", Vector3(-0.17, 0.74, 0), Vector3(-0.17, 0.76, 0), 0.135, 0.135, 10, Color(0.92, 0.86, 0.72)],
		["prism", Vector3(0.19, 0.72, 0), Vector3(0.19, 0.74, 0), 0.165, 0.165, 10, Color(0.92, 0.86, 0.72)]]},
	# --- Water (60-63). "water" parts get the water shader; "nowalk" pieces
	# you pass through; "swim" is the volume you can swim in.
	{"name": "Deep Water", "cat": 5, "size": Vector3(2, 2, 2), "nowalk": true, "swim": [Vector3(-1, 0, -1), Vector3(1, 2, 1)],
		"parts": [["water", Vector3(-1, 0, -1), Vector3(1, 2, 1)]]},
	{"name": "Shallow Water", "cat": 5, "size": Vector3(2, 0.5, 2), "nowalk": true, "swim": [Vector3(-1, 0, -1), Vector3(1, 0.5, 1)],
		"parts": [["water", Vector3(-1, 0, -1), Vector3(1, 0.5, 1)]]},
	{"name": "Waterfall", "cat": 5, "size": Vector3(2, 4, 0.4), "nowalk": true, "spray": [Vector3(0, 0.1, 0.2), 0.7],
		"parts": [["water", Vector3(-1, 0, -0.15), Vector3(1, 4, 0.15)], ["water", Vector3(-1.05, 3.85, -0.2), Vector3(1.05, 4.0, 0.2)]]},
	{"name": "Fountain", "cat": 5, "size": Vector3(2, 1.6, 2), "spray": [Vector3(0, 1.45, 0), 1.0], "parts": [
		["prism", Vector3(0, 0, 0), Vector3(0, 0.45, 0), 1.0, 0.98, 16, 1.0],
		["prism", Vector3(0, 0, 0), Vector3(0, 0.12, 0), 0.9, 0.9, 16, 0.8],
		["water", Vector3(-0.66, 0.12, -0.66), Vector3(0.66, 0.4, 0.66)],
		["prism", Vector3(0, 0.12, 0), Vector3(0, 1.1, 0), 0.14, 0.1, 8, 1.0],
		["prism", Vector3(0, 1.0, 0), Vector3(0, 1.15, 0), 0.32, 0.28, 12, 1.0],
		["water", Vector3(-0.2, 1.1, -0.2), Vector3(0.2, 1.4, 0.2)]]},
]

static var _cache := {}


static func count() -> int:
	return CATALOG.size()


static func def(kind: int) -> Dictionary:
	return CATALOG[clampi(kind, 0, CATALOG.size() - 1)]


static func piece_name(kind: int) -> String:
	return str(def(kind)["name"])


static func size_of(kind: int) -> Vector3:
	return def(kind)["size"]


static func kinds_in(cat: int) -> Array:
	var out: Array = []
	for i in CATALOG.size():
		if int(CATALOG[i]["cat"]) == cat:
			out.append(i)
	return out


static func _col(spec, c: Color) -> Color:
	if spec is Color:
		return spec
	return c * float(spec)


## True when a piece in state `s` is switched off (lamp or fire out, jukebox silent).
static func is_off(kind: int, s: int) -> bool:
	match str(def(kind).get("use", "")):
		"jukebox":
			return s == 0
		"light", "fire":
			return s == 1
	return false


## The piece's mesh; `off` darkens its glowing parts (anything brighter than
## white, like flames and lamp glass) to cold embers.
static func mesh(kind: int, color_idx: int, off: bool = false, stage: int = -1) -> ArrayMesh:
	var d := def(kind)
	if not d.has("grow"):
		stage = -1
	var key := ((kind * 100 + color_idx) * 2 + (1 if off else 0)) * 5 + stage + 1
	if _cache.has(key):
		return _cache[key]
	PropMeshes.ensure()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c: Color = COLORS[clampi(color_idx, 0, COLORS.size() - 1)]
	var parts: Array = d["parts"] if stage < 0 else d["grow"][clampi(stage, 0, 3)]
	var drawn := 0
	for part in parts:
		if str(part[0]) != "water":
			_part(st, part, c)
			drawn += 1
	if drawn == 0:
		# all water (drawn separately, see water_mesh)
		var empty := ArrayMesh.new()
		_cache[key] = empty
		return empty
	st.index()
	# (the colours are read before they go to the GPU, where they're clamped)
	var arrays := st.commit_to_arrays()
	if off:
		var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		for i in cols.size():
			if cols[i].r > 1.0:
				cols[i] = Color(0.16, 0.12, 0.1)
		arrays[Mesh.ARRAY_COLOR] = cols
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_cache[key] = m
	return m


static func _part(st: SurfaceTool, p: Array, c: Color) -> void:
	match str(p[0]):
		"box": box(st, p[1], p[2], _col(p[3], c))
		"prism": PropMeshes.prism(st, p[1], p[2], p[3], p[4], p[5], _col(p[6], c), _col(p[6], c))
		"wedge", "wedge_back":
			var a: Vector3 = p[1]
			var b: Vector3 = p[2]
			var col := _col(p[3], c)
			var lo_z := a.z if p[0] == "wedge" else b.z
			var hi_z := b.z if p[0] == "wedge" else a.z
			var l0 := Vector3(a.x, a.y, lo_z)
			var l1 := Vector3(b.x, a.y, lo_z)
			var h0 := Vector3(a.x, b.y, hi_z)
			var h1 := Vector3(b.x, b.y, hi_z)
			var f0 := Vector3(a.x, a.y, hi_z)
			var f1 := Vector3(b.x, a.y, hi_z)
			PropMeshes.quad(st, l0, l1, h1, h0, col)              # slope
			PropMeshes.quad(st, f0, f1, h1, h0, col * 0.8)        # back face
			PropMeshes.tri(st, l0, h0, f0, col * 0.85)            # sides
			PropMeshes.tri(st, l1, f1, h1, col * 0.85)
			PropMeshes.quad(st, l0, l1, f1, f0, col * 0.6)        # bottom
		"cone":
			var base: Vector3 = p[1]
			var r: float = p[2]
			var h: float = p[3]
			var sides: int = p[4]
			var col := _col(p[5], c)
			for i in sides:
				var a0 := TAU * i / sides
				var a1 := TAU * (i + 1) / sides
				PropMeshes.tri(st, base + Vector3(cos(a0) * r, 0, sin(a0) * r), base + Vector3(cos(a1) * r, 0, sin(a1) * r), base + Vector3(0, h, 0), col * (0.85 + 0.15 * (i % 2)))
		"blob": PropMeshes.blob(st, p[1], p[2], _col(p[3], c), 17)
		"leaves":
			var at: Vector3 = p[1]
			var n: int = p[2]
			for i in n:
				var a := TAU * i / n
				PropMeshes.leaf(st, at, Vector3(cos(a), 0, sin(a)), float(p[3]), 0.14, 0.6, 0.5, _col(p[4], c), 3)
		"palm":
			st.append_from(PropMeshes.meshes[PropMeshes.PALM], 0, Transform3D.IDENTITY)
		"hammock":
			var cloth := _col(p[1], c)
			var prev := Vector3(-1.5, 1.4, 0)
			for i in range(1, 9):
				var t := i / 8.0
				var cur := Vector3(-1.5 + 3.0 * t, 1.4 - sin(PI * t) * 0.75, 0)
				PropMeshes.quad(st, prev + Vector3(0, 0, -0.4), cur + Vector3(0, 0, -0.4), cur + Vector3(0, 0, 0.4), prev + Vector3(0, 0, 0.4), cloth * (0.9 + 0.1 * (i % 2)))
				prev = cur
		"firepit":
			for i in 8:
				var a := TAU * i / 8.0
				PropMeshes.blob(st, Vector3(cos(a) * 0.55, 0.12, sin(a) * 0.55), Vector3(0.18, 0.14, 0.18), STONE * (0.9 + 0.1 * (i % 2)), i)
			PropMeshes.prism(st, Vector3(-0.35, 0.08, -0.1), Vector3(0.35, 0.2, 0.1), 0.06, 0.06, 5, WOOD, WOOD)
			PropMeshes.prism(st, Vector3(-0.1, 0.08, -0.35), Vector3(0.1, 0.2, 0.35), 0.06, 0.06, 5, WOOD, WOOD)
			PropMeshes.blob(st, Vector3(0, 0.35, 0), Vector3(0.18, 0.3, 0.18), FLAME, 2)
		"campfire":
			for i in 7:
				var a := TAU * i / 7.0
				PropMeshes.blob(st, Vector3(cos(a) * 0.5, 0.09, sin(a) * 0.5), Vector3(0.14, 0.1, 0.14), STONE * (0.85 + 0.1 * (i % 2)), i + 11)
			for i in 4:
				var a := TAU * i / 4.0 + 0.4
				PropMeshes.prism(st, Vector3(cos(a) * 0.38, 0.03, sin(a) * 0.38), Vector3(cos(a) * 0.05, 0.72, sin(a) * 0.05),
					0.06, 0.04, 5, WOOD * (0.9 + 0.1 * (i % 2)), WOOD)
			PropMeshes.blob(st, Vector3(0, 0.28, 0), Vector3(0.2, 0.3, 0.2), FLAME, 4)
			PropMeshes.blob(st, Vector3(0, 0.55, 0), Vector3(0.1, 0.18, 0.1), Color(1.8, 1.4, 0.5), 5)
		"seedbed":
			# Flower Seeds before they flower: bare soil, then sprouts, then buds
			var g := int(p[1])
			box(st, Vector3(-1, 0, -0.5), Vector3(1, 0.2, 0.5), WOOD)
			box(st, Vector3(-0.95, 0.2, -0.45), Vector3(0.95, 0.24, 0.45), Color(0.3, 0.2, 0.12))
			if g == 0:
				for i in 6:
					box(st, Vector3(-0.8 + 0.3 * i, 0.24, -0.04), Vector3(-0.74 + 0.3 * i, 0.255, 0.04), Color(0.22, 0.14, 0.08))
			for i in (10 if g > 0 else 0):
				var x := -0.8 + 0.18 * i
				var z := -0.2 if i % 2 == 0 else 0.2
				var top := 0.29 if g == 1 else 0.36
				PropMeshes.prism(st, Vector3(x, 0.24, z), Vector3(x, top, z), 0.012, 0.012, 3, LEAF, LEAF)
				if g == 2:
					PropMeshes.blob(st, Vector3(x, top + 0.015, z), Vector3(0.025, 0.035, 0.025), LEAF * 1.2, i)
				else:
					PropMeshes.blob(st, Vector3(x, top, z), Vector3(0.04, 0.012, 0.03), LEAF * 1.15, i)
		"veggies":
			# Veggie Patch: rows of sprouts that fill out into leafy rows with
			# pumpkins and melons
			var g := int(p[1])
			box(st, Vector3(-1, 0, -1), Vector3(1, 0.18, 1), c * 0.9)
			box(st, Vector3(-0.92, 0.18, -0.92), Vector3(0.92, 0.22, 0.92), Color(0.3, 0.2, 0.12))
			for row in 3:
				var z := -0.6 + 0.6 * row
				box(st, Vector3(-0.85, 0.22, z - 0.1), Vector3(0.85, 0.27, z + 0.1), Color(0.26, 0.17, 0.1))
				for i in 5:
					var x := -0.68 + 0.34 * i
					var at := Vector3(x, 0.27, z)
					match g:
						0:
							pass
						1:
							PropMeshes.leaf(st, at, Vector3(1, 0, 0.3), 0.1, 0.05, 0.5, 0.4, LEAF, 2)
							PropMeshes.leaf(st, at, Vector3(-1, 0, -0.3), 0.1, 0.05, 0.5, 0.4, LEAF, 2)
						_:
							var n := 4 if g == 2 else 6
							for k in n:
								var a := TAU * k / n + i
								PropMeshes.leaf(st, at, Vector3(cos(a), 0, sin(a)), 0.16 if g == 2 else 0.24, 0.09, 0.6, 0.45, LEAF * (0.95 + 0.1 * (k % 2)), 2)
							if g == 3 and (i + row) % 2 == 0:
								var crop := Color(1.0, 0.55, 0.15) if row != 1 else Color(0.35, 0.62, 0.25)
								PropMeshes.blob(st, at + Vector3(0.06, 0.08, 0.04), Vector3(0.11, 0.09, 0.11), crop, i + row * 5)
		"flowerbed":
			box(st, Vector3(-1, 0, -0.5), Vector3(1, 0.2, 0.5), WOOD)
			box(st, Vector3(-0.95, 0.2, -0.45), Vector3(0.95, 0.24, 0.45), Color(0.3, 0.2, 0.12))
			for i in 10:
				var x := -0.8 + 0.18 * i
				var z := -0.2 if i % 2 == 0 else 0.2
				var fc: Color = c if i % 3 == 0 else (Color(1, 0.85, 0.2) if i % 3 == 1 else Color(1, 0.95, 0.95))
				PropMeshes.prism(st, Vector3(x, 0.24, z), Vector3(x, 0.38, z), 0.012, 0.012, 3, LEAF, LEAF)
				PropMeshes.blob(st, Vector3(x, 0.4, z), Vector3(0.06, 0.04, 0.06), fc, i)


static func box(st: SurfaceTool, a: Vector3, b: Vector3, c: Color) -> void:
	var p := [Vector3(a.x, a.y, a.z), Vector3(b.x, a.y, a.z), Vector3(b.x, a.y, b.z), Vector3(a.x, a.y, b.z),
		Vector3(a.x, b.y, a.z), Vector3(b.x, b.y, a.z), Vector3(b.x, b.y, b.z), Vector3(a.x, b.y, b.z)]
	var faces := [[4, 5, 6, 7, 1.0], [0, 3, 2, 1, 0.6], [0, 1, 5, 4, 0.8], [2, 3, 7, 6, 0.85], [1, 2, 6, 5, 0.9], [3, 0, 4, 7, 0.75]]
	for f in faces:
		PropMeshes.quad(st, p[f[0]], p[f[1]], p[f[2]], p[f[3]], c * float(f[4]))


static func rot_to_yaw(rot: int) -> float:
	return rot * TAU / STEPS


const TEXT_PIXEL := 0.004            # metres per text pixel on signs
const TEXT_SIZES := [40, 34, 28, 24, 20, 17, 14, 12]


## The biggest font size at which `text` fits inside `area` (metres) on a
## sign, wrapping at words and splitting words that are too long.
static func fit_font_size(text: String, area: Vector2) -> int:
	var font := ThemeDB.fallback_font
	if font == null:
		return 24
	var w := area.x / TEXT_PIXEL
	var h := area.y / TEXT_PIXEL
	var flags := TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_GRAPHEME_BOUND | TextServer.BREAK_ADAPTIVE
	for fs in TEXT_SIZES:
		var sz := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, w, fs, -1, flags)
		if sz.y <= h and sz.x <= w + 1.0:
			return fs
	return TEXT_SIZES[TEXT_SIZES.size() - 1]


static func make_node(kind: int, color_idx: int, rot: int, text: String = "", s: int = 0, planted: float = 0.0) -> StaticBody3D:
	var body := StaticBody3D.new()
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var stage := -1
	if def(kind).has("grow"):
		stage = Garden.stage(planted)
		body.set_meta("stage", stage)
		body.set_meta("a", planted)
		body.add_to_group("garden")
	mi.mesh = mesh(kind, color_idx, is_off(kind, s), stage)
	mi.material_override = PS2Mat.foliage
	body.add_child(mi)
	var d := def(kind)
	var cs := CollisionShape3D.new()
	var solid: ArrayMesh = mi.mesh
	if solid == null or solid.get_surface_count() == 0:
		solid = water_mesh(kind, color_idx)   # all water: the tools still need something to aim at
	var tm: ConcavePolygonShape3D = solid.create_trimesh_shape() if solid else ConcavePolygonShape3D.new()
	tm.backface_collision = true
	cs.shape = tm
	cs.name = "Shape"
	body.add_child(cs)
	if bool(d.get("nowalk", false)):
		body.collision_layer = NOWALK_LAYER
	add_water(body, kind, color_idx)
	body.rotation.y = rot_to_yaw(rot)
	if d.has("light"):
		var li: Array = d["light"]
		var light := OmniLight3D.new()
		light.position = li[0]
		light.light_color = li[1]
		light.omni_range = li[2]
		light.light_energy = 1.4
		light.name = "Light"
		light.visible = not is_off(kind, s)
		light.set_meta("base", light.light_energy)
		body.add_child(light)
		body.add_to_group("piece_light")
	if str(d.get("use", "")) in ["fire", "jukebox"]:
		body.add_to_group("piece_sound")
	if bool(d.get("frame", false)):
		# the picture: filled in from the photo id (the piece's text) when it arrives
		var pic := MeshInstance3D.new()
		pic.name = "Picture"
		var qm := QuadMesh.new()
		qm.size = Vector2(0.84, 0.64)
		pic.mesh = qm
		pic.position = Vector3(0, 0.4, 0.004)
		body.add_child(pic)
		if Photos.inst:
			Photos.inst.show_on(pic, text)
	if str(d.get("use", "")) == "door":
		body.set_meta("door", float(s))
		if s == 1:
			_set_door(body, 1.0)
	if d.has("text") and text != "":
		var tx: Array = d["text"]
		var area: Vector2 = tx[2] if tx.size() > 2 else Vector2(1.0, 0.5)
		var l := Label3D.new()
		l.text = text
		l.position = tx[0]
		l.pixel_size = TEXT_PIXEL
		l.width = area.x / TEXT_PIXEL
		l.font_size = fit_font_size(text, area)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.modulate = Color(0.12, 0.08, 0.04)
		l.outline_size = 0
		l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		body.add_child(l)
		var back := l.duplicate() as Label3D   # readable from both sides
		back.position.z = -back.position.z
		back.rotation.y = PI
		body.add_child(back)
	return body


# ------------------------------------------------------------ interactive pieces

## Door swing: 0 = closed, 1 = open (90 degrees, hinged on the left edge).
static func _set_door(body: Node3D, amount: float) -> void:
	var b := Basis(Vector3.UP, amount * PI * 0.5)
	var hinge := Vector3(-0.5, 0, 0)
	var t := Transform3D(b, hinge - b * hinge)
	for n in ["Mesh", "Shape"]:
		var ch := body.get_node_or_null(n) as Node3D
		if ch:
			ch.transform = t


## Shows a new state on a piece that's already in the world.
static func apply_state(body: Node3D, kind: int, color_idx: int, s: int, animate: bool) -> void:
	var d := def(kind)
	match str(d.get("use", "")):
		"door":
			var from := float(body.get_meta("door", 1.0 - float(s)))
			var to := float(s)
			body.set_meta("door", to)
			if animate:
				var tw := body.create_tween()
				tw.tween_method(func(v: float) -> void: _set_door(body, v), from, to, 0.35) \
					.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			else:
				_set_door(body, to)
		_:
			var off := is_off(kind, s)
			var mi := body.get_node_or_null("Mesh") as MeshInstance3D
			if mi:
				mi.mesh = mesh(kind, color_idx, off)
			var li := body.get_node_or_null("Light") as OmniLight3D
			if li:
				li.visible = not off


## The seat spot (in the piece's own space) nearest to `local_pos`, or null.
static func nearest_seat(kind: int, local_pos: Vector3):
	var seats: Array = def(kind).get("seat", [])
	var best = null
	var best_d := INF
	for sp in seats:
		var dd := (sp as Vector3).distance_squared_to(local_pos)
		if dd < best_d:
			best_d = dd
			best = sp
	return best


## A garden piece may have grown since it was made: show its current stage.
## Returns true when it changed.
static func update_growth(body: Node3D, kind: int, color_idx: int) -> bool:
	var stage := Garden.stage(float(body.get_meta("a", 0.0)))
	if stage == int(body.get_meta("stage", -1)):
		return false
	body.set_meta("stage", stage)
	var mi := body.get_node_or_null("Mesh") as MeshInstance3D
	if mi:
		mi.mesh = mesh(kind, color_idx, false, stage)
		var cs := body.get_node_or_null("Shape") as CollisionShape3D
		if cs:
			var tm: ConcavePolygonShape3D = mi.mesh.create_trimesh_shape()
			tm.backface_collision = true
			cs.shape = tm
	return true


# ------------------------------------------------------------ water

static var _water_cache := {}
static var _water_mat: ShaderMaterial

## The see-through water of a piece (its "water" parts), or null if it has none.
## Tinted a little by the piece's colour.
static func water_mesh(kind: int, color_idx: int) -> ArrayMesh:
	var key := kind * 100 + color_idx
	if _water_cache.has(key):
		return _water_cache[key]
	var c: Color = COLORS[clampi(color_idx, 0, COLORS.size() - 1)]
	var tint := c.lerp(WATER, 0.72)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var any := false
	for part in def(kind)["parts"]:
		if str(part[0]) == "water":
			box(st, part[1], part[2], tint)
			any = true
	var m: ArrayMesh = st.commit() if any else null
	_water_cache[key] = m
	return m


## Rippling on top, streaming down the sides (waterfalls), see-through.
static func water_material() -> ShaderMaterial:
	if _water_mat:
		return _water_mat
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode blend_mix, cull_disabled, unshaded, depth_draw_never;
varying vec3 wpos;
varying vec3 wnorm;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wnorm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	float side = 1.0 - abs(wnorm.y);
	float rip = sin(wpos.x * 2.3 + TIME * 1.4) * sin(wpos.z * 2.1 - TIME * 1.1) * 0.5 + 0.5;
	float lane = sin(wpos.x * 6.0 + wpos.z * 6.0) * 0.5 + 0.5;
	float flow = smoothstep(0.55, 1.0, fract(wpos.y * 0.9 + TIME * 1.8 + lane * 0.4));
	float pat = mix(rip, flow, side);
	ALBEDO = COLOR.rgb * (0.82 + 0.38 * pat);
	ALPHA = mix(0.55, 0.78, side) + pat * 0.08;
}
"""
	_water_mat = ShaderMaterial.new()
	_water_mat.shader = sh
	return _water_mat


## Water bits for a piece's node: the see-through mesh, a volume you can swim
## in, and spray.
static func add_water(body: StaticBody3D, kind: int, color_idx: int) -> void:
	var d := def(kind)
	var wm := water_mesh(kind, color_idx)
	if wm:
		var w := MeshInstance3D.new()
		w.name = "WaterMesh"
		w.mesh = wm
		w.material_override = water_material()
		w.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		body.add_child(w)
	if d.has("swim"):
		var vol: Array = d["swim"]
		var a: Vector3 = vol[0]
		var b: Vector3 = vol[1]
		var area := Area3D.new()
		area.name = "Swim"
		area.collision_layer = WATER_LAYER
		area.collision_mask = 0
		area.monitoring = false
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = b - a
		cs.shape = bs
		cs.position = (a + b) * 0.5
		area.add_child(cs)
		area.set_meta("top", b.y)
		body.add_child(area)
	if d.has("spray"):
		var sp: Array = d["spray"]
		var strength := float(sp[1])
		var fx := CPUParticles3D.new()
		fx.name = "Spray"
		fx.position = sp[0]
		fx.amount = int(24 * strength) + 8
		fx.lifetime = 0.9
		fx.direction = Vector3(0, 1, 0)
		fx.spread = 25.0 if strength >= 1.0 else 70.0
		fx.initial_velocity_min = 1.2 * strength
		fx.initial_velocity_max = 2.6 * strength
		fx.gravity = Vector3(0, -6.0, 0)
		var q := QuadMesh.new()
		q.size = Vector2(0.06, 0.06)
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.albedo_color = Color(0.9, 0.97, 1.0, 0.75)
		q.material = m
		fx.mesh = q
		body.add_child(fx)
		body.add_to_group("piece_water_sound")


## For ghosts and copies: the piece's mesh, or its water if it's all water.
static func preview_mesh(kind: int, color_idx: int) -> ArrayMesh:
	var m := mesh(kind, color_idx)
	if m.get_surface_count() == 0:
		var w := water_mesh(kind, color_idx)
		if w:
			return w
	return m
