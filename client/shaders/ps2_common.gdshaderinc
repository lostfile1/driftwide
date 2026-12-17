// PS2-era look, shared by every 3D material:
//  - vertices snapped to a low virtual resolution (the wobble)
//  - affine texture mapping (the warp)
//  - per-vertex Gouraud lighting and per-vertex fog
//  - nearest-filtered low-res textures

global uniform vec4 ps2_fog_color;
global uniform float ps2_fog_near;
global uniform float ps2_fog_far;
global uniform float ps2_snap;

uniform sampler2D albedo_tex : source_color, filter_nearest, repeat_enable;
uniform bool use_texture = false;
uniform vec4 tint : source_color = vec4(1.0);
uniform vec2 uv_scale = vec2(1.0);
uniform float alpha_cut = 0.0;
uniform float emission_boost = 0.0;

varying vec3 affine_uv;
varying float fog_amt;

void vertex() {
	vec4 view_pos = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec4 clip = PROJECTION_MATRIX * view_pos;
	vec2 grid = vec2(ps2_snap * VIEWPORT_SIZE.x / VIEWPORT_SIZE.y, ps2_snap) * 0.5;
	if (clip.w > 0.0 && ps2_snap > 0.0) {
		clip.xy = round(clip.xy / clip.w * grid) / grid * clip.w;
	}
	POSITION = clip;
	// interpolating (uv*w, w) perspective-correctly and dividing gives
	// screen-linear (affine) uvs, like PS1/PS2 hardware without correction
	affine_uv = vec3(UV * uv_scale * clip.w, clip.w);
	fog_amt = clamp((-view_pos.z - ps2_fog_near) / max(ps2_fog_far - ps2_fog_near, 0.001), 0.0, 1.0);
}

void fragment() {
	vec2 uv = affine_uv.xy / affine_uv.z;
	vec4 c = COLOR * tint;
	if (use_texture) {
		c *= texture(albedo_tex, uv);
	}
	if (c.a < alpha_cut) {
		discard;
	}
	ALBEDO = c.rgb * (1.0 - fog_amt);
	EMISSION = ps2_fog_color.rgb * fog_amt + c.rgb * emission_boost * (1.0 - fog_amt);
}
