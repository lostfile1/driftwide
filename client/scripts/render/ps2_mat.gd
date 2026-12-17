class_name PS2Mat
## Shared PS2-style materials and tiny procedural textures.

const SHADER := preload("res://shaders/ps2.gdshader")
const FOLIAGE := preload("res://shaders/ps2_foliage.gdshader")
const WATER := preload("res://shaders/ps2_water.gdshader")

static var terrain: ShaderMaterial
static var foliage: ShaderMaterial
static var plain: ShaderMaterial
static var glow: ShaderMaterial
static var water: ShaderMaterial
static var storm_water: ShaderMaterial
static var ghost: StandardMaterial3D


static func ensure() -> void:
	if terrain != null:
		return
	terrain = ShaderMaterial.new()
	terrain.shader = FOLIAGE  # double-sided: winding never matters
	terrain.set_shader_parameter("use_texture", true)
	terrain.set_shader_parameter("albedo_tex", _grain_tex(64, 0.78, 1.0, 1))
	terrain.set_shader_parameter("uv_scale", Vector2(1, 1))

	foliage = ShaderMaterial.new()
	foliage.shader = FOLIAGE

	plain = ShaderMaterial.new()
	plain.shader = SHADER

	glow = ShaderMaterial.new()
	glow.shader = FOLIAGE
	glow.set_shader_parameter("emission_boost", 0.9)

	water = ShaderMaterial.new()
	water.shader = WATER
	water.set_shader_parameter("water_tex", _grain_tex(32, 0.0, 1.0, 2))

	storm_water = water.duplicate()
	storm_water.set_shader_parameter("storm", 1.0)

	ghost = StandardMaterial3D.new()
	ghost.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ghost.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ghost.albedo_color = Color(0.5, 1.0, 0.9, 0.45)
	ghost.vertex_color_use_as_albedo = false


## Blocky value-noise texture, nearest filtered.
static func _grain_tex(size: int, lo: float, hi: float, salt: int) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			# 2x2 blocks plus per-pixel grain; tiles seamlessly
			var v := HNoise.h01(x >> 1, y >> 1, salt) * 0.7 + HNoise.h01(x, y, salt + 3) * 0.3
			var g := lerpf(lo, hi, v)
			img.set_pixel(x, y, Color(g, g, g))
	return ImageTexture.create_from_image(img)


## Re-skin an imported glTF scene with PS2 materials, keeping its colours
## and textures but shrinking textures to PS2 sizes (max 128 px).
static func ps2ify(root: Node) -> void:
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var m: MeshInstance3D = mi
		if m.mesh == null:
			continue
		for s in m.mesh.get_surface_count():
			var src := m.get_active_material(s)
			var sm := ShaderMaterial.new()
			sm.shader = FOLIAGE
			if src is BaseMaterial3D:
				var bm: BaseMaterial3D = src
				sm.set_shader_parameter("tint", bm.albedo_color)
				if bm.albedo_texture != null:
					sm.set_shader_parameter("use_texture", true)
					sm.set_shader_parameter("albedo_tex", _shrink(bm.albedo_texture))
					if bm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
						sm.set_shader_parameter("alpha_cut", 0.5)
			m.set_surface_override_material(s, sm)


static func _shrink(tex: Texture2D) -> Texture2D:
	var img := tex.get_image()
	if img == null:
		return tex
	if img.is_compressed():
		if img.decompress() != OK:
			return tex
	var w := img.get_width()
	var h := img.get_height()
	var mx := maxi(w, h)
	if mx > 128:
		var f := 128.0 / mx
		img.resize(maxi(1, int(w * f)), maxi(1, int(h * f)), Image.INTERPOLATE_BILINEAR)
	return ImageTexture.create_from_image(img)
