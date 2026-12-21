class_name NightLife
extends Node3D
## After dark: fireflies drifting over the land around you, and sea water
## that glows blue-green where swimmers stir it up (see avatar.gd, which
## asks NightLife.night how dark it is).
##
## Purely for looks, all in the game: nothing goes through the server.
## Fireflies stay over land a little above the ground (not the sea, not
## the mountaintops), hide from the rain and fade out at dawn.

const RADIUS := 34.0            # fireflies within this distance of you
const POINTS := 96              # spots on the land they can appear at
const REFRESH := 2.5            # seconds between re-picking those spots

static var night := 0.0         # 0 by day .. 1 in the dead of night (rain counts too)

var world: World
var player: LocalPlayer
var sky: SkyCycle
var _flies: CPUParticles3D
var _refresh_in := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_flies = CPUParticles3D.new()
	_flies.top_level = true
	_flies.amount = 110
	_flies.lifetime = 7.0
	_flies.preprocess = 7.0
	_flies.explosiveness = 0.0
	_flies.randomness = 1.0
	_flies.local_coords = false
	_flies.emission_shape = CPUParticles3D.EMISSION_SHAPE_POINTS
	_flies.emission_points = PackedVector3Array([Vector3.ZERO])
	_flies.direction = Vector3(0, 0.3, 0)
	_flies.spread = 180.0
	_flies.gravity = Vector3.ZERO
	_flies.initial_velocity_min = 0.08
	_flies.initial_velocity_max = 0.35
	_flies.angular_velocity_min = 0.0
	_flies.angular_velocity_max = 0.0
	# blink: fade up, flicker, fade out
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.15, 0.35, 0.45, 0.6, 0.8, 1.0])
	ramp.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 0.9), Color(1, 1, 1, 0.15),
		Color(1, 1, 1, 1), Color(1, 1, 1, 0.8), Color(1, 1, 1, 0)])
	_flies.color_ramp = ramp
	var q := QuadMesh.new()
	q.size = Vector2(0.07, 0.07)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.billboard_keep_scale = true
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(0.85, 1.0, 0.45)
	m.no_depth_test = false
	q.material = m
	_flies.mesh = q
	_flies.emitting = false
	add_child(_flies)


func _process(delta: float) -> void:
	if sky == null or player == null or world == null:
		return
	var dark := clampf(1.0 - sky.daylight * 1.6, 0.0, 1.0)
	night = dark
	# fireflies keep out of the rain
	var flies_on := dark > 0.25 and sky.rain < 0.3 and not player.swimming
	if flies_on != _flies.emitting:
		_flies.emitting = flies_on
	if not flies_on:
		return
	var m := (_flies.mesh as QuadMesh).material as StandardMaterial3D
	m.albedo_color = Color(0.85, 1.0, 0.45, 1.0) * Color(1, 1, 1, clampf((dark - 0.25) * 2.0, 0.0, 1.0))
	_refresh_in -= delta
	if _refresh_in <= 0.0:
		_refresh_in = REFRESH
		_pick_spots()


## Spots on the land near you, a little above the ground, for fireflies.
func _pick_spots() -> void:
	var here := player.global_position
	var pts := PackedVector3Array()
	var tries := 0
	while pts.size() < POINTS and tries < POINTS * 4:
		tries += 1
		var a := _rng.randf() * TAU
		var r := sqrt(_rng.randf()) * RADIUS
		var p := here + Vector3(cos(a) * r, 0, sin(a) * r)
		var cl := world.local_to_chunk(world.to_local(p))
		var c: Vector2i = cl[0]
		var lp: Vector3 = cl[1]
		if world.is_uncharted(c):
			continue
		var h := world.ground_height(c, lp.x, lp.z)
		if h < TerrainGen.SEA + 0.6 or h > 28.0:
			continue   # not over water, not up on the peaks
		pts.append(Vector3(p.x, h + _rng.randf_range(0.4, 2.2), p.z))
	if pts.is_empty():
		_flies.emitting = false
		return
	_flies.emission_points = pts
