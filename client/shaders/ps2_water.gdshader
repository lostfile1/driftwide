shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_opaque, specular_disabled;

// Tropical lagoon water with vertex waves. "storm" > 0 turns it into the
// dark, heaving sea of Uncharted Waters.

global uniform vec4 ps2_fog_color;
global uniform float ps2_fog_near;
global uniform float ps2_fog_far;
global uniform float ps2_snap;
global uniform float ps2_light;

uniform sampler2D water_tex : source_color, filter_nearest, repeat_enable;
uniform vec4 shallow : source_color = vec4(0.25, 0.85, 0.85, 0.72);
uniform vec4 deep : source_color = vec4(0.1, 0.45, 0.7, 0.85);
uniform float storm = 0.0;

varying vec3 affine_uv;
varying float fog_amt;
varying float crest;

void vertex() {
	// wave periods divide the 32 m chunk size, so water meshes of
	// neighbouring chunks line up seamlessly using only local coordinates
	vec3 w = VERTEX;
	float amp = mix(0.12, 0.9, storm);
	float k = 6.2831853 / 16.0;
	float wave = sin(w.x * k + TIME * 1.3) * cos(w.z * k + TIME * 1.1);
	VERTEX.y += wave * amp;
	crest = wave * 0.5 + 0.5;
	vec4 view_pos = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 clip = PROJECTION_MATRIX * view_pos;
	vec2 grid = vec2(ps2_snap * VIEWPORT_SIZE.x / VIEWPORT_SIZE.y, ps2_snap) * 0.5;
	if (clip.w > 0.0 && ps2_snap > 0.0) {
		clip.xy = round(clip.xy / clip.w * grid) / grid * clip.w;
	}
	POSITION = clip;
	vec2 uv = (w.xz * 0.0625) + vec2(TIME * 0.02, TIME * 0.013);
	affine_uv = vec3(uv * clip.w, clip.w);
	fog_amt = clamp((-view_pos.z - ps2_fog_near) / max(ps2_fog_far - ps2_fog_near, 0.001), 0.0, 1.0);
}

void fragment() {
	vec2 uv = affine_uv.xy / affine_uv.z;
	float t = texture(water_tex, uv).r;
	vec4 base = mix(shallow, deep, clamp(1.0 - crest * 0.6, 0.0, 1.0));
	base = mix(base, vec4(0.08, 0.12, 0.18, 0.92), storm);
	vec3 col = base.rgb + vec3(t * 0.25) * (1.0 - storm * 0.6);
	col *= mix(0.22, 1.0, ps2_light);   // unshaded water still darkens at night
	ALBEDO = mix(col, ps2_fog_color.rgb, fog_amt);
	ALPHA = mix(base.a, 1.0, fog_amt);
}
