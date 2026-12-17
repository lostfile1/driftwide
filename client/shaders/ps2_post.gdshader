shader_type canvas_item;

// Applied to the low-resolution 3D view when it is scaled up to the window:
// 15-bit colour with ordered dithering (PS2 framebuffer look), a soft
// mid-2000s bloom, and a gentle vignette.

uniform float levels = 32.0;
uniform float dither_amount = 1.0;
uniform float bloom = 0.35;
uniform float saturation = 1.12;

const float BAYER[16] = float[16](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);

void fragment() {
	vec2 px = TEXTURE_PIXEL_SIZE;
	vec3 c = texture(TEXTURE, UV).rgb;
	vec3 blur = texture(TEXTURE, UV + vec2(px.x * 2.0, 0.0)).rgb + texture(TEXTURE, UV - vec2(px.x * 2.0, 0.0)).rgb
		+ texture(TEXTURE, UV + vec2(0.0, px.y * 2.0)).rgb + texture(TEXTURE, UV - vec2(0.0, px.y * 2.0)).rgb;
	blur *= 0.25;
	c += max(blur - vec3(0.72), vec3(0.0)) * bloom * 2.0;
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	c = mix(vec3(l), c, saturation);
	vec2 d = UV - 0.5;
	c *= 1.0 - dot(d, d) * 0.35;
	ivec2 p = ivec2(mod(UV / px, 4.0));
	float t = (BAYER[p.y * 4 + p.x] / 16.0 - 0.5) * dither_amount;
	c = floor(c * (levels - 1.0) + 0.5 + t) / (levels - 1.0);
	COLOR = vec4(clamp(c, 0.0, 1.0), 1.0);
}
