shader_type canvas_item;
// Full-screen post pass (one ColorRect per viewport, inside a CanvasLayer). Radial
// chromatic aberration, animated film grain, vignette, and a speed-driven radial blur
// (arcade-style velocity blur centred on the viewport). Every effect has its own toggle
// uniform so the settings menu and the screenshot tour can prove each one.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float chromatic_amount : hint_range(0.0, 0.02) = 0.0025;
uniform float grain_amount : hint_range(0.0, 0.2) = 0.045;
uniform float grain_speed = 1.0;
uniform float vignette_amount : hint_range(0.0, 1.5) = 0.45;
uniform float vignette_softness = 0.6;
uniform float speed_blur : hint_range(0.0, 1.0) = 0.0;
uniform float exposure = 1.0;
uniform float saturation = 1.05;
uniform float contrast = 1.04;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec3 sample_speed_blur(vec2 uv, vec2 center) {
	// 6 taps outward from the centre weighted by speed_blur
	vec3 acc = vec3(0.0);
	float wsum = 0.0;
	for (int i = 0; i < 6; i++) {
		float f = float(i) / 5.0;
		float w = 1.0 - f * 0.6;
		vec2 off = (uv - center) * f * speed_blur * 0.08;
		acc += texture(screen_tex, uv - off).rgb * w;
		wsum += w;
	}
	return acc / wsum;
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 center = vec2(0.5, 0.5);
	vec2 d = uv - center;
	float r = length(d);
	vec3 col;
	if (speed_blur > 0.001) {
		col = sample_speed_blur(uv, center);
	} else {
		col = texture(screen_tex, uv).rgb;
	}
	// chromatic aberration grows with radius
	vec2 shift = d * chromatic_amount * r * 4.0;
	col.r = texture(screen_tex, uv + shift).r * 0.5 + col.r * 0.5;
	col.b = texture(screen_tex, uv - shift).b * 0.5 + col.b * 0.5;
	// tonal adjustments
	col *= exposure;
	float l = dot(col, vec3(0.2126, 0.7152, 0.0722));
	col = mix(vec3(l), col, saturation);
	col = clamp((col - 0.5) * contrast + 0.5, 0.0, 1.0);
	// film grain, luminance modulated (less in bright areas)
	float g = hash12(uv * vec2(1920.0, 1080.0) + vec2(TIME * 60.0 * grain_speed, TIME * 47.0)) - 0.5;
	col += g * grain_amount * (1.0 - l * 0.7);
	// vignette
	float vig = smoothstep(0.85, 0.85 - vignette_softness, r * (1.0 + vignette_amount));
	col *= mix(1.0, vig, clamp(vignette_amount, 0.0, 1.0));
	COLOR = vec4(clamp(col, 0.0, 1.0), 1.0);
}
