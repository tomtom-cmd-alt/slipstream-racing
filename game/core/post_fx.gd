class_name PostFX
extends Node
## Builds the WorldEnvironment (AgX tonemap, glow, SSAO/SSIL, SSR, SDFGI, volumetric fog,
## adjustments) with per-feature toggles from the profile settings, and attaches a
## full-screen post pass (chromatic aberration, film grain, vignette, speed blur) to each
## viewport. Works on Forward+; on the Compatibility renderer the unsupported features are
## left off and documented in docs/RENDERING.md.

const POST_SHADER := "res://shaders/post_fx.gdshader"

var environment: Environment
var camera_attributes: CameraAttributesPractical
var post_layers: Array[Dictionary] = []


static func is_compatibility() -> bool:
	return (
		RenderingServer.get_current_rendering_method() == "gl_compatibility"
		or RenderingServer.get_current_rendering_driver_name() == "opengl3"
	)


func build(settings: Dictionary) -> WorldEnvironment:
	environment = Environment.new()
	camera_attributes = CameraAttributesPractical.new()
	var web := is_compatibility()
	var quality := String(settings.get("quality", "high"))
	var high := quality == "high"

	# --- background / sky ----------------------------------------------------------
	environment.background_mode = Environment.BG_SKY
	environment.sky = Sky.new()
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/sky_clouds.gdshader")
	environment.sky.sky_material = sky_mat
	environment.sky.process_mode = Sky.PROCESS_MODE_REALTIME
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_sky_contribution = 1.0
	environment.ambient_light_energy = 1.0
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	# --- tonemap ---------------------------------------------------------------------
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.tonemap_exposure = 1.0
	environment.tonemap_white = 4.0
	camera_attributes.exposure_multiplier = 1.0
	# No auto exposure: the exposure is art-directed per weather preset (weather_presets.json
	# "exposure", e.g. 2.2 at night) so the image does not pump between frames, and because the
	# luminance adaptation measured on the software rasteriser blew every frame out to white.
	camera_attributes.auto_exposure_enabled = false

	# --- glow / bloom ------------------------------------------------------------------
	environment.glow_enabled = bool(settings.get("bloom", true)) and not web
	environment.glow_intensity = 0.35
	environment.glow_strength = 1.0
	environment.glow_bloom = 0.08
	environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	environment.glow_hdr_threshold = 1.1
	environment.glow_hdr_scale = 2.0
	environment.set_glow_level(1, 1.0)
	environment.set_glow_level(2, 0.8)
	environment.set_glow_level(3, 0.6)
	environment.set_glow_level(4, 0.4)
	environment.set_glow_level(5, 0.2)

	# --- SSAO / SSIL --------------------------------------------------------------------
	environment.ssao_enabled = bool(settings.get("ssao", true)) and high and not web
	environment.ssao_radius = 1.0
	environment.ssao_intensity = 2.0
	environment.ssao_power = 1.6
	environment.ssao_detail = 0.5
	environment.ssao_light_affect = 0.0
	environment.ssil_enabled = bool(settings.get("ssil", true)) and high and not web
	environment.ssil_radius = 6.0
	environment.ssil_intensity = 1.2

	# --- SSR -----------------------------------------------------------------------------
	environment.ssr_enabled = bool(settings.get("ssr", true)) and not web
	environment.ssr_max_steps = 64 if high else 32
	environment.ssr_fade_in = 0.2
	environment.ssr_fade_out = 2.5
	environment.ssr_depth_tolerance = 0.2

	# --- SDFGI ----------------------------------------------------------------------------
	environment.sdfgi_enabled = bool(settings.get("sdfgi", true)) and high and not web
	environment.sdfgi_use_occlusion = true
	environment.sdfgi_read_sky_light = true
	environment.sdfgi_bounce_feedback = 0.6
	environment.sdfgi_cascades = 2
	environment.sdfgi_normal_bias = 1.2
	environment.sdfgi_energy = 0.9

	# --- fog (volumetric) -------------------------------------------------------------------
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	environment.volumetric_fog_enabled = bool(settings.get("volumetric_fog", true)) and not web
	environment.volumetric_fog_density = 0.006
	environment.volumetric_fog_albedo = Color(0.75, 0.8, 0.88)
	environment.volumetric_fog_emission = Color(0, 0, 0)
	environment.volumetric_fog_emission_energy = 0.0
	environment.volumetric_fog_anisotropy = 0.55
	environment.volumetric_fog_length = 96.0 if high else 64.0
	environment.volumetric_fog_detail_spread = 2.0
	environment.volumetric_fog_gi_inject = 0.4
	environment.volumetric_fog_ambient_inject = 0.3
	environment.volumetric_fog_sky_affect = 1.0
	environment.volumetric_fog_temporal_reprojection_enabled = true
	environment.fog_density = 0.0008
	environment.fog_light_color = Color(0.78, 0.82, 0.9)
	environment.fog_light_energy = 1.0
	# 0.2: depth fog only hazes the horizon — at 1.0 it replaces the whole sky with the fog colour
	environment.fog_sky_affect = 0.2
	environment.fog_height = 0.0
	environment.fog_height_density = 0.0

	# --- adjustments ---------------------------------------------------------------------------
	environment.adjustment_enabled = true
	environment.adjustment_saturation = 1.05
	environment.adjustment_contrast = 1.04
	environment.adjustment_brightness = 1.0

	# --- depth of field (menus) ------------------------------------------------------------------
	camera_attributes.dof_blur_far_enabled = false
	camera_attributes.dof_blur_far_distance = 60.0
	camera_attributes.dof_blur_far_transition = 20.0
	camera_attributes.dof_blur_near_enabled = false
	camera_attributes.dof_blur_amount = 0.08

	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = environment
	we.camera_attributes = camera_attributes
	return we


func attach_post(viewport: Viewport, settings: Dictionary) -> CanvasLayer:
	var layer := CanvasLayer.new()
	layer.name = "PostFX"
	layer.layer = 50
	var rect := ColorRect.new()
	rect.name = "PostRect"
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load(POST_SHADER)
	mat.set_shader_parameter(
		"chromatic_amount", 0.0025 if bool(settings.get("chromatic", true)) else 0.0
	)
	mat.set_shader_parameter(
		"grain_amount", 0.045 if bool(settings.get("film_grain", true)) else 0.0
	)
	mat.set_shader_parameter(
		"vignette_amount", 0.45 if bool(settings.get("vignette", true)) else 0.0
	)
	mat.set_shader_parameter("speed_blur", 0.0)
	rect.material = mat
	layer.add_child(rect)
	viewport.add_child(layer)
	post_layers.append({"layer": layer, "material": mat})
	return layer


func set_speed_blur(value: float) -> void:
	for p in post_layers:
		(p["material"] as ShaderMaterial).set_shader_parameter(
			"speed_blur", clampf(value, 0.0, 1.0)
		)


func apply_aa(viewport: Viewport, settings: Dictionary) -> void:
	var taa := bool(settings.get("tAA", settings.get("taa", true)))
	if "use_taa_3d" in viewport:
		viewport.set("use_taa_3d", taa)
	elif "use_taa" in viewport:
		viewport.set("use_taa", taa)
	viewport.msaa_3d = (
		Viewport.MSAA_4X if int(settings.get("msaa", 2)) >= 2 else Viewport.MSAA_DISABLED
	)
	if taa:
		viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.screen_space_aa = (
		Viewport.SCREEN_SPACE_AA_FXAA
		if bool(settings.get("fxaa", true))
		else Viewport.SCREEN_SPACE_AA_DISABLED
	)


func set_dof(enabled: bool) -> void:
	camera_attributes.dof_blur_far_enabled = enabled
