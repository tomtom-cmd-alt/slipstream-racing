# Rendering — techniques, implementation and evidence

Every image referenced here was produced by the real game running on Godot 4.7.2 **Forward+**
(`scripts/run_tour.sh` → `game/tools/screenshot_tour.gd`), captured from the rendered viewport
and committed under `docs/verification/`. `docs/verification/manifest.json` lists, per image,
the exact state that was active (weather preset, time of day, toggles, camera mode, renderer
and adapter).

**Read this caveat first.** The capture machine has no GPU. Frames are rasterised in software
(Mesa **lavapipe**, an LLVM-based Vulkan driver). That makes the images *real* renders of the real
shaders and scene, but it changes two things: (a) it is slow — about 30 seconds per race frame,
so each capture settles only 1–4 frames — and (b) the driver has to be treated as a ~6 GB memory
budget, so the tour runs one capture group (and one splitscreen layout) per process and most
race captures are 640×360 (the menu captures are 960×540). Frame-rate budgets are therefore
**not** measured here; see `docs/VERIFICATION.md`. Anti-aliasing in particular looks different
from hardware because TAA needs several frames to converge and the tour settles few frames, and
foliage overdraw makes the software frame time dominated by the trees (a frame without props
takes ~3 s, with props ~30 s).

## Art direction summary

Full bible in [ART_DIRECTION.md](ART_DIRECTION.md). AgX view transform, physically based
materials only (every surface has albedo + normal + ORM from a photographed/scanned texture set),
a consistent texel density (road tile 6 m × 6 m of a 1K scan ≈ 170 texel/m, grass/runoff 8 m × 8 m, walls 4 m × 4 m, car bodies 2K sets — the table is in the bible), sky light from real
HDRIs with a ray-marched cloud layer on top, no saturated UI colours bleeding into the 3D view.

## Feature checklist

| # | Requirement | Implementation (file) | Evidence |
|---|---|---|---|
| 1 | Real glTF models, not primitives | Every mesh is a `.glb` from a human author: cars (`game/assets/models/cars/<id>/`), props (`game/assets/models/props/`), track mesh generated from real OSM geometry (`tools/trackgen/`, textures by Poly Haven). `tools/assets/validate_assets.py` fails the build if a script instantiates a primitive mesh as visible geometry (only textured billboard quads for particle sprites are whitelisted, and they carry real photographs). | `render_pbr_cars_props.png`, `car_<id>.png`, `car_<id>_front.png`, `track_<id>_ingame.png` |
| 2 | PBR materials with normal maps | Car and prop GLBs carry `albedo`/`normal`/`orm` textures; the track GLB references `assets/textures/<set>/{albedo,normal,orm}.jpg` (Poly Haven CC0 scans). Normal maps are imported with `compress/normal_map=1`. Road uses `game/shaders/road_wet.gdshader` (albedo + normal + ORM). | `render_pbr_cars_props.png`, `car_*_front.png` |
| 3 | GPU instancing | `game/core/prop_field.gd` — two `MultiMeshInstance3D` per prop type: LOD0 within `near_distance` (110 m) of any camera, LOD2 beyond (Blender-decimated copies of the human-made LOD1: trees 145k → 41k → ~4–8k triangles, produced by `tools/assets/blender_validate.py` through `fetch_assets.py`). `update_lod()` re-buckets instances every 6 frames against every viewport camera; `MultiMesh.visible_instance_count` is the only thing rewritten per bucket. Every prop of one type is one merged mesh (one draw per surface), so a Monza grid carries ~1200 instanced trees, stands, marshals, barriers and poles in a few dozen draw calls. | `render_pbr_cars_props.png` (stands and trees), `track_*_ingame.png` |
| 4 | Cascaded directional shadows | `game/world/RaceWorld.gd` → `DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS`, splits 0.06/0.18/0.45, `max_distance` 260 m, blended splits, bias 0.03 / normal bias 1.2, `light_angular_distance` 0.5° for soft penumbrae. | `render_shadows_cascaded.png` |
| 5 | Global illumination | `Environment.sdfgi_enabled` with 2 cascades, occlusion, sky-light reading, `normal_bias` 1.2 (set in `game/core/post_fx.gd`). Scene shader receives it automatically; the grandstand shot is taken under cover so the bounce light is visible. | `render_gi_sdfgi_grandstand.png` |
| 6 | Volumetric fog + light shafts | `Environment.volumetric_fog_*` (density 0.006 clear → 0.034 storm, length 96 m, temporal reprojection, GI/ambient inject, `sky_affect` 1.0). Sun shafts: `sun.light_volumetric_fog_energy = 1.4`. Headlights: `SpotLight3D.light_volumetric_fog_energy = 2.5` on every car (`_add_headlights`). | `render_volumetric_sun_shafts.png`, `render_volumetric_headlight_shafts.png`, `weather_fog.png` |
| 7 | Volumetric / ray-marched clouds + day–night | `game/shaders/sky_clouds.gdshader` (Sky shader): 8-step ray march through a 1.5–3.6 km slab of fBm density, one sun-shadow sample per step, Henyey-Greenstein-like phase; blended over the real HDRI panorama (`assets/hdri/sky_{clear,golden,overcast,night}.hdr`). Day–night: `game/core/weather_controller.gd` moves the sun (elevation/azimuth from `time_of_day`), dims the sky (`night` uniform), swaps the HDRI per preset and raises `tonemap_exposure` at night. | `render_sky_clouds_clear.png`, `render_sky_clouds_overcast.png`, `weather_night.png`, `weather_goldenhour.png` |
| 8 | Dynamic weather, wet surfaces, SSR, puddles | 7 presets (`game/data/weather_presets.json`: clear, overcast, rain, storm, fog, goldenhour, night) blended over `transition_s`; mid-race schedules per event. `Track.set_wetness()` drives `road_wet.gdshader` (`wetness`, `rain_ripples`, `puddle_tex` mask → roughness/normal flattening, darker albedo). `Environment.ssr_enabled` (64 steps, fade 0.2–2.5, depth tolerance 0.2) gives the wet reflections; rain is a camera-following `GPUParticles3D` box of 2500 streak sprites (`assets/fx/rain.png`). | `weather_rain.png`, `weather_storm.png`, `render_ssr_wet_asphalt.png`, `render_ssr_car_paint.png` |
| 9 | Particles | `game/core/car_effects.gd`: tyre smoke, dust, off-road brake dust, spray, exhaust, impact sparks (additive), finish confetti — all `GPUParticles3D` with real sprite photographs (`assets/fx/`), drawn through `particle_sprite.gdshader` / `particle_sprite_add.gdshader` (billboard in `vertex()`, life-fade via a varying from `INSTANCE_CUSTOM.w`). Rain from the weather controller. | `particles_tire_smoke.png`, `particles_dust.png`, `particles_spray_rain.png`, `particles_sparks.png`, `particles_confetti.png`, `particles_exhaust_brake_dust.png` |
| 10 | Post-processing, toggleable | `game/core/post_fx.gd` builds the `WorldEnvironment`: AgX tonemap (exposure 1.0, white 4.0), glow/bloom (HDR threshold 1.1, soft-light), SSAO (radius 1, intensity 2), SSIL (radius 6), SSR, SDFGI, volumetric fog, adjustments (saturation 1.05, contrast 1.04). `post_fx.gdshader` on a `CanvasLayer` ColorRect per viewport adds chromatic aberration, film grain, vignette and speed blur. DoF via `CameraAttributesPractical` in menus/garage. Every item is switched from Settings → Video and the tour captures each pair. | `post_<feature>_off.png` / `post_<feature>_on.png` for `ssao, ssil, ssr, sdfgi, volumetric_fog, bloom, chromatic_aberration, film_grain, vignette, motion_blur, dof, tonemap_agx` |
| 11 | Anti-aliasing | `PostFX.apply_aa()`: TAA (`Viewport.use_taa_3d`), or MSAA 4× (2× for 3–4 player splitscreen) + FXAA, or none — selectable in Settings. | `antialiasing_taa.png`, `antialiasing_msaa_fxaa.png`, `antialiasing_none.png` |
| 12 | Cameras | `game/core/camera_rig.gd`: chase far/near, hood, bumper, cockpit, look-back, velocity look-ahead, speed-scaled FOV, optional shake. | `render_camera_bumper.png`, `render_camera_cockpit.png` |
| 13 | Splitscreen rendering | `game/core/split_screen.gd`: one `World3D`, N `SubViewport`s (2v, 2h, 1+2, 2×2), per-viewport `CameraRig`, HUD `CanvasLayer`, post layer and LOD set. | `splitscreen_2v_2players.png`, `splitscreen_2h_2players.png`, `splitscreen_3_3players.png`, `splitscreen_4_4players.png` |

## Shaders

| Shader | Type | Purpose |
|---|---|---|
| `game/shaders/sky_clouds.gdshader` | Sky | HDRI panorama + sun disk/glow + ray-marched cloud slab + horizon haze + night/lightning. |
| `game/shaders/road_wet.gdshader` | Spatial | Road albedo/normal/ORM with wetness-driven roughness, darkening, ripple normal perturbation and a puddle mask. |
| `game/shaders/particle_sprite.gdshader` | Spatial (billboard) | Textured sprite with life fade-in/out and soft depth. |
| `game/shaders/particle_sprite_add.gdshader` | Spatial (additive) | Same for sparks/exhaust glows. |
| `game/shaders/post_fx.gdshader` | Canvas | Chromatic aberration, animated film grain, vignette, radial speed blur, exposure/saturation/contrast. |

No shader synthesises an asset: every colour/albedo input is a sampled texture from a human
author; the only procedural terms are lighting maths (fBm density for the cloud *shape*, ripple
normal offsets, grain noise) over those textures and HDRIs.

## Web build (GitHub Pages)

The web export runs `gl_compatibility` (WebGL 2.0), which does not support SDFGI, SSAO/SSIL,
SSR, volumetric fog or glow. `PostFX.build()` detects the renderer (`is_compatibility()`) and
disables those effects instead of failing; the sky shader, wet-road shader, particles, the
`post_fx` canvas shader, shadows (2 splits, 120 m), MSAA/FXAA and the day–night/weather logic
remain, together with the cascaded directional shadows. The pages shell (`game/export/web_shell.html`) adds a click-to-start audio gate, a
fullscreen button. The build is exported **without threads** (`variant/thread_support=false`): the threads build needs SharedArrayBuffer and cross-origin isolation, which GitHub Pages does not provide (a `coi-serviceworker` workaround was tried and did not take control on the Pages CDN), so the single-threaded engine is used instead. The web build is verified by a successful export and by loading the deployed page in a
headless browser (`docs/VERIFICATION.md`); it was not rendered on this machine (no browser
GPU), so there is **no web screenshot**.

## Performance budgets

Targets (`docs/ARCHITECTURE.md` §8): 60 fps at 1080p, high preset, 1 player, 12 cars, TAA, on a
mid-range discrete GPU (GTX 1660 / RX 5600 class); splitscreen 4-up at 0.8 × 3D scale.
The capture machine cannot measure frame time meaningfully (software rasteriser), so the
budgets are stated as design targets and the only measurements provided are software
(`docs/verification/perf/`, labelled as such). Hardware verification is pending — see
`docs/VERIFICATION.md` "Not verified".
