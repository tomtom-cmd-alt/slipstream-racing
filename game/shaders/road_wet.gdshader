shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Wet asphalt for the generated track meshes. Real PBR texture set (albedo / normal /
// ORM) + a real puddle mask. `wetness` (driven by WeatherController) darkens albedo,
// drops roughness toward a mirror-like 0.06 so SSR reflects the sky and cars, flattens
// the normal map where water pools, and adds animated rain ripples when it is raining.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D puddle_tex : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float rain_ripples : hint_range(0.0, 1.0) = 0.0;
uniform float puddle_scale = 0.045;
uniform float puddle_bias = 0.55;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;
uniform float uv_tiling = 1.0;
uniform float base_roughness = 1.0;
uniform vec3 tint : source_color = vec3(1.0, 1.0, 1.0);

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec2 ripple(vec2 p, float t) {
	// sum of a few travelling wave trains; cheap and tile-free
	vec2 r = vec2(0.0);
	r += vec2(sin(p.x * 31.0 + t * 9.0), cos(p.y * 27.0 + t * 7.0)) * 0.5;
	r += vec2(sin((p.x + p.y) * 19.0 - t * 6.0), cos((p.x - p.y) * 23.0 + t * 8.0)) * 0.3;
	r += vec2(sin(p.y * 53.0 - t * 11.0), cos(p.x * 47.0 + t * 10.0)) * 0.2;
	return r;
}

void fragment() {
	vec2 uv = UV * uv_tiling;
	vec3 alb = texture(albedo_tex, uv).rgb * tint;
	vec3 orm = texture(orm_tex, uv).rgb;
	vec3 nrm = texture(normal_tex, uv).rgb;

	// non-uniform wetness: puddle mask in world space so puddles stay put on the road
	float mask = texture(puddle_tex, world_pos.xz * puddle_scale + vec2(0.37, 0.11)).r;
	float wet_local = clamp(wetness * (puddle_bias + (1.0 - puddle_bias + 0.45) * mask), 0.0, 1.0);
	float puddle = smoothstep(0.72, 0.97, wet_local);

	alb *= mix(1.0, 0.52, wet_local);
	float rough = mix(orm.g * base_roughness, mix(0.28, 0.06, puddle), wet_local);
	float ao = orm.r;

	vec2 rip = ripple(world_pos.xz, TIME) * 0.035 * rain_ripples * (1.0 - puddle * 0.6);
	nrm.xy += rip;
	nrm = normalize(nrm * 2.0 - 1.0);

	ALBEDO = alb;
	ROUGHNESS = clamp(rough, 0.04, 1.0);
	METALLIC = orm.b * (1.0 - wet_local);
	SPECULAR = mix(0.5, 0.65, wet_local);
	AO = ao;
	AO_LIGHT_AFFECT = 0.5;
	NORMAL_MAP = nrm * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = normal_strength * mix(1.0, 0.35, puddle);
}
