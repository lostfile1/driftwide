class_name SkyCycle
extends Node
## Shared day/night cycle and weather.
##
## The server sends its world clock; every client derives time of day from
## it, so everyone on a server watches the same sunset. Weather is
## deterministic too: the world_seed and the clock decide when it rains, with no
## extra network traffic.

const RAIN_SLOT_SECS := 900.0   # weather can change every 15 minutes
const RAIN_CHANCE := 22         # percent of slots with rain

const DAY_TOP := Color(0.18, 0.5, 0.92)
const DAY_HORIZON := Color(0.62, 0.82, 0.88)
const DUSK_TOP := Color(0.28, 0.3, 0.62)
const DUSK_HORIZON := Color(1.0, 0.56, 0.36)
const NIGHT_TOP := Color(0.02, 0.03, 0.1)
const NIGHT_HORIZON := Color(0.07, 0.1, 0.2)
const RAIN_GREY := Color(0.42, 0.46, 0.5)

var sun: DirectionalLight3D
var moon: DirectionalLight3D
var env: Environment
var sky_mat: ProceduralSkyMaterial
var rain_fx: CPUParticles3D
var day_len := 2400.0
var world_seed := 0

var daylight := 1.0
var dusk := 0.0
var rain := 0.0
var weather := ""              # admin override: "" (automatic), "clear" or "rain"
var hour := 8.0
## A plot can fix the time of day while you're inside it (-1 = follow the
## world clock). The sky eases over to it in a couple of seconds.
var lock_hour := -1.0
var _lock_mix := 0.0
var _last_lock := 12.0
var fog_color := DAY_HORIZON


func setup(p_sun: DirectionalLight3D, p_env: Environment, p_sky: ProceduralSkyMaterial, parent3d: Node3D) -> void:
	sun = p_sun
	env = p_env
	sky_mat = p_sky
	moon = DirectionalLight3D.new()
	moon.light_color = Color(0.55, 0.65, 1.0)
	moon.light_energy = 0.0
	moon.shadow_enabled = false
	parent3d.add_child(moon)
	rain_fx = _make_rain()
	parent3d.add_child(rain_fx)


func _make_rain() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = 900
	p.lifetime = 0.9
	p.local_coords = false
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(22, 1, 22)
	p.direction = Vector3(0.08, -1, 0.04)
	p.spread = 3.0
	p.initial_velocity_min = 22.0
	p.initial_velocity_max = 26.0
	p.gravity = Vector3(0, -9.8, 0)
	var q := QuadMesh.new()
	q.size = Vector2(0.03, 0.7)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(0.8, 0.88, 1.0, 0.45)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	q.material = m
	p.mesh = q
	p.emitting = false
	return p


func raining_target(world_time: float) -> float:
	if weather == "clear":
		return 0.0
	if weather == "rain":
		return 1.0
	var slot := int(floor(world_time / RAIN_SLOT_SECS))
	return 1.0 if HNoise.hash32(slot, 77, world_seed) % 100 < RAIN_CHANCE else 0.0


func update(world_time: float, player_pos: Vector3, delta: float) -> void:
	# new worlds start mid-morning
	var phase := fposmod(world_time / day_len + 0.3, 1.0)
	if lock_hour >= 0.0:
		_last_lock = lock_hour
	_lock_mix = move_toward(_lock_mix, 1.0 if lock_hour >= 0.0 else 0.0, delta / 2.5)
	if _lock_mix > 0.0:
		var target := _last_lock / 24.0
		phase = fposmod(phase + wrapf(target - phase, -0.5, 0.5) * smoothstep(0.0, 1.0, _lock_mix), 1.0)
	hour = phase * 24.0
	var ang := (phase - 0.25) * TAU          # 0 at sunrise, PI/2 at noon
	var elev := sin(ang)
	daylight = smoothstep(-0.12, 0.25, elev)
	dusk = clampf(1.0 - absf(elev) / 0.32, 0.0, 1.0)
	rain = move_toward(rain, raining_target(world_time), delta / 20.0)

	sun.rotation = Vector3(-ang, deg_to_rad(-35.0), 0)
	sun.light_energy = 1.15 * daylight * (1.0 - rain * 0.45)
	sun.light_color = Color(1.0, 0.93, 0.8).lerp(Color(1.0, 0.58, 0.32), dusk)
	sun.visible = daylight > 0.01
	moon.rotation = Vector3(-ang + PI, deg_to_rad(-35.0), 0)
	moon.light_energy = 0.28 * (1.0 - daylight)

	var top := NIGHT_TOP.lerp(DAY_TOP, daylight).lerp(DUSK_TOP, dusk * 0.7)
	var horizon := NIGHT_HORIZON.lerp(DAY_HORIZON, daylight).lerp(DUSK_HORIZON, dusk * 0.8)
	var grey := RAIN_GREY * (0.35 + 0.65 * daylight)
	top = top.lerp(grey * 0.9, rain * 0.8)
	horizon = horizon.lerp(grey, rain * 0.8)
	sky_mat.sky_top_color = top
	sky_mat.sky_horizon_color = horizon
	sky_mat.ground_horizon_color = horizon
	sky_mat.ground_bottom_color = horizon * 0.6
	fog_color = horizon

	env.ambient_light_color = Color(0.14, 0.17, 0.32).lerp(Color(0.55, 0.62, 0.7), daylight).lerp(Color(0.6, 0.45, 0.4), dusk * 0.4)
	env.ambient_light_energy = 0.9 - rain * 0.2

	rain_fx.global_position = player_pos + Vector3(0, 14, 0)
	rain_fx.emitting = rain > 0.05
	if "amount_ratio" in rain_fx:   # Godot 4.2+
		rain_fx.set("amount_ratio", clampf(rain, 0.05, 1.0))


func clock_text() -> String:
	var h := int(hour)
	var m := int((hour - h) * 60.0)
	var icon := "night" if daylight < 0.3 else ("dusk" if dusk > 0.5 else "day")
	return "%02d:%02d %s%s" % [h, m, icon, ", raining" if rain > 0.3 else ""]
