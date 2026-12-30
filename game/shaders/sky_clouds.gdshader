shader_type sky;
// Volumetric clouds for Sky. A real HDRI panorama (assets/hdri) supplies the captured
// horizon, sun glow and ambient light; a ray-marched cloud layer (8 steps through a slab
// with fBm density, sun-shadowed by one extra sample toward the light) is composited on
// top. WeatherController drives coverage/density/tint; DayNight drives the sun and
// `night` so the same shader serves clear, overcast, storm, fog and night presets.

uniform sampler2D hdri : source_color, filter_linear, repeat_disable;
uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.45;
uniform float cloud_density : hint_range(0.0, 2.0) = 0.7;
uniform float cloud_speed = 0.012;
uniform float cloud_scale = 0.9;
uniform float layer_bottom = 1500.0;
uniform float layer_top = 3600.0;
uniform vec3 cloud_tint : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 shadow_tint : source_color = vec3(0.45, 0.47, 0.52);
uniform float hdri_strength = 1.0;
uniform float night : hint_range(0.0, 1.0) = 0.0;
uniform float flash : hint_range(0.0, 1.0) = 0.0;
uniform float sun_disk = 1.0;
uniform float horizon_fog : hint_range(0.0, 1.0) = 0.0;
uniform vec3 fog_color : source_color = vec3(0.7, 0.73, 0.78);

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), u.x),
			mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm(vec2 p) {
	float a = 0.5;
	float s = 0.0;
	for (int i = 0; i < 5; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + vec2(17.1, 9.3);
		a *= 0.5;
	}
	return s;
}

float density_at(vec3 p, float t) {
	vec2 q = p.xz * cloud_scale * 0.00012 + vec2(t * cloud_speed, t * cloud_speed * 0.6);
	float d = fbm(q + fbm(q * 1.7 + t * 0.003) * 0.9);
	float base = smoothstep(1.0 - cloud_coverage, 1.0 - cloud_coverage + 0.32, d);
	// round the slab edges so the layer has a soft top and bottom
	float h = (p.y - layer_bottom) / (layer_top - layer_bottom);
	float shape = smoothstep(0.0, 0.15, h) * (1.0 - smoothstep(0.55, 1.0, h));
	return base * shape * cloud_density;
}

vec3 panorama(vec3 dir) {
	return texture(hdri, vec2(atan(dir.x, dir.z) * 0.15915494 + 0.5, acos(clamp(dir.y, -1.0, 1.0)) * 0.31830989)).rgb;
}

void sky() {
	vec3 dir = EYEDIR;
	vec3 hd = panorama(dir) * hdri_strength;
	vec3 col = hd;

	if (LIGHT0_ENABLED) {
		float sun_dot = clamp(dot(dir, LIGHT0_DIRECTION), 0.0, 1.0);
		col += LIGHT0_COLOR * LIGHT0_ENERGY * (pow(sun_dot, 220.0) * 12.0 * sun_disk + pow(sun_dot, 8.0) * 0.12);
	}

	if (dir.y > 0.005) {
		float t = TIME;
		float t0 = layer_bottom / dir.y;
		float t1 = layer_top / dir.y;
		float step_len = (t1 - t0) / 8.0;
		float T = 1.0;
		vec3 acc = vec3(0.0);
		float mu = clamp(dot(dir, LIGHT0_DIRECTION), -1.0, 1.0);
		float phase = 0.6 + 0.4 * mu * mu + 0.3 * pow(max(mu, 0.0), 8.0);
		for (int i = 0; i < 8; i++) {
			float tt = t0 + (float(i) + 0.5) * step_len;
			vec3 p = dir * tt + vec3(0.0, 100.0, 0.0);
			float d = density_at(p, t);
			if (d > 0.001) {
				// one-step sun shadow: sample toward the light and darken if dense
				float sun_d = density_at(p + LIGHT0_DIRECTION * (layer_top - layer_bottom) * 0.25, t);
				float light = exp(-sun_d * 1.8);
				vec3 lit = mix(shadow_tint, cloud_tint, light) * (0.45 + 0.55 * max(LIGHT0_ENERGY, 0.0)) * (0.7 + 0.3 * phase);
				lit = mix(lit, lit * 0.25 + vec3(0.02, 0.025, 0.04), night);
				// extinction per metre: 0.0005 keeps broken cloud (coverage 0.38) translucent so the
				// HDRI blue shows through, while overcast presets (coverage ≥ 0.9) still close the sky
				float a = 1.0 - exp(-d * step_len * 0.0005);
				acc += T * a * lit;
				T *= (1.0 - a);
				if (T < 0.02) {
					break;
				}
			}
		}
		float cloud_alpha = 1.0 - T;
		col = mix(col, acc / max(cloud_alpha, 0.001), cloud_alpha);
	}

	// horizon haze for fog presets
	float hz = pow(1.0 - clamp(dir.y, 0.0, 1.0), 8.0);
	col = mix(col, fog_color, hz * horizon_fog);

	// lightning flash and night dimming
	col += vec3(flash) * 0.6 * (0.4 + 0.6 * pow(1.0 - clamp(dir.y, 0.0, 1.0), 2.0));
	col = mix(col, col * 0.018 + vec3(0.004, 0.006, 0.012), night);
	COLOR = col;
}
