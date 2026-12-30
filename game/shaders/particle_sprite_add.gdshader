shader_type spatial;
render_mode blend_add, depth_draw_opaque, cull_disabled, unshaded, shadows_disabled;
// Additive variant of particle_sprite.gdshader for bright sprites on black (sparks, light glare).
// The visible content is a real photograph/vector asset bound to `albedo_tex`; this shader
// only billboards the quad and fades it over the particle's lifetime using INSTANCE_CUSTOM.w
// (the particle phase written by ParticleProcessMaterial), so no gradient texture resource is needed.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec4 tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float fade_in = 0.08;
uniform float fade_out = 0.55;
uniform float alpha_boost = 1.0;
uniform float soft_depth = 0.0;

varying float life_phase;

void vertex() {
	// camera-facing billboard, keeping per-instance scale and position
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	// particle phase (0 → 1 over the lifetime) is only exposed in vertex()
	life_phase = INSTANCE_CUSTOM.w;
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	float life = life_phase;
	float a = smoothstep(0.0, max(fade_in, 0.001), life) * (1.0 - smoothstep(1.0 - fade_out, 1.0, life));
	ALBEDO = tex.rgb * tint.rgb * COLOR.rgb;
	ALPHA = clamp(tex.a * COLOR.a * a * alpha_boost * tint.a, 0.0, 1.0);
}
